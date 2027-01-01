# Campaign saved-results checks (Godot only)

Godot runs `campaign.gd` through `parity_campaign.gd` and `hunter_scenarios.gd`, playing seeded runs with the scripted player and writing one record per click. `node/saved_campaign.js` checks those fresh Godot outputs byte-for-byte against the reviewed Brotli-compressed baselines under `saved/`. When a seeded run differs from its saved baseline, `saved_campaign.js` invokes `node/compare_campaign.js` to stop at the first step and field that differ, printing both saved and current values with no numeric tolerance (numbers compare in canonical form: keys sorted, nulls omitted, integers plain, other numbers as IEEE hex).

- PC: `tools\pc\parity.bat` (runs rules parity, the `SAVED_CAMPAIGN_SELFTEST=1` shape self-test, and `node/saved_campaign.js check 1 30`).
- Linux / CI: `GODOT=... sh godot/campaign/test/run_campaign_checks.sh [first] [last]`.
- Live files:
  - `run_campaign_checks.sh`: checks table checksums (`reseal_tables.gd -- check`), runs `node/saved_campaign.js check`, runs the `SAVED_CAMPAIGN_SELFTEST=1` shape self-test, and runs `hunter_read_test.gd` and `map_readonly_test.gd`.
  - `parity_campaign.gd`: Godot scripted campaign driver that writes per-step JSONL records for seeded runs.
  - `node/saved_campaign.js`: runs `parity_campaign.gd` and `hunter_scenarios.gd`, compares against `saved/` (or refreshes baselines with `update`), and formats diffs.
  - `node/compare_campaign.js`: step-by-step JSONL diff tool invoked by `saved_campaign.js` when a seeded run changes.

## Other campaign checks

- `hunter_scenarios.gd`: the Hunter scenarios (Eclipse comeback, Hullbreakers loot and towed ship, Glasswrights honed, Chorus feeding and gloat, beat-teaching, weaknesses found in battle, pronouns, every faction's warning line), compared against `saved/hunter.txt.br` by `saved_campaign.js`.
- `hunter_read_test.gd` and `map_readonly_test.gd`: prove campaign views and the sector map only read state and never mutate or resolve a Hunter on draw.
- `arc_hook_test.gd`: the story arc hook (off, on with no arc file, on with a test card).
- `save_test.gd`: atomic saves, the backup, and a damaged save loading the backup.

## When a record is written

- Once at the start (the title screen), then after every click the scripted player makes, and after every simulated reload.
- The record is written after the click's whole effect, including every screen it opens.

## What every record holds

| Field | What it is |
|---|---|
| `act`, `arg` | the click (or `reload`, `start`, `end`) |
| `acts` | every button on the screen now, in order, with enabled or disabled state |
| `rng` | the state of the game's PRNG (mulberry32, `RNG_S`), the only random stream the campaign rules use |
| `run` | the whole run object except its map (fleet, ships, captains, credits, relics, boons, reward chain, stats, reserve, ...) |
| `map` | the sector map (nodes with their encounter, seed, reward, shipyard stock; edges; condition; region; biome) |
| `meta` | the profile (renown, unlocks, mastery, favour, variants, stats, options) except the telemetry log |
| `saved` | the saved copy of the run (which also checks when saves happen) |
| `t` | screen transients that can change what happens next (reward config, patron reward, relic choice, wrecks, boon and refit offers, aspect offer, open event id and options, shipyard node, picked admiral and faction, run options, progression tab, ship id counter `UID`, run-ended flag, and battle-in-progress state) |

Each part is stored in full when it changes and as a 16-hex SHA-256 every step.

## What is left out, on purpose

- **Telemetry** (`META.tel`): excluded from the state hash.
- **The page and toast text**: buttons and state fields are compared; prose is covered by targeted UI/story checks.
- **Presentation**: decorative showcase scenes, the 3D map, toasts, and sounds.
- **Real battles**: `parity_campaign.gd` uses the deterministic stub battle (`stub_start`, `stub_resolve` in `campaign.gd`). The battle rules have their own saved-results test under `godot/rules/test/`.
