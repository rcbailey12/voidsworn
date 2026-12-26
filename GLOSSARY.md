# Glossary

The words this project uses, so every agent and skill names things the same way (issue 1658). Definitions only: rules
and their reasons live in `docs/RULEBOOK.md`, standing rulings in `contrib/opus/findings/R<n>.md` (RULEBOOK 2.15).

## The game

- **Embers of the Hollow Sun**: the game. The repo is still named voidsworn.
- **Faction id** (game id): the code name of a faction in Godot code, both rules tables, saves and tests. Since R590 it
  matches the display name.
- **Faction stem**: the old faction id that asset files and asset-pipeline data keep (ship codes, `faction_looks.json`,
  `cues.json`, the ship manifest, portrait and wreck folders, `tools/blender/kits/`, `user://voidsworn_*`). Code maps a
  game id to its stem with `FactionIds.stem()` and back with `FactionIds.canon()` (`godot/rules/faction_ids.gd`); old saves
  migrate through `godot/campaign/save_rename.gd`.
- **Display name**: what the player reads. It may change (contrib/opus/compute/rename_map_final.md).

| Faction id | Stem | Display name |
| --- | --- | --- |
| `sunward` | `voidsworn` | Sunward Crusade |
| `hullbreakers` | `corsair` | Ashfall Hullbreakers |
| `glasswrights` | `ithar` | the Glasswrights |
| `eclipse` | `deathless` | Eclipse |
| `chorus` | `chorus` | the Chorus |
| `meridian` | `hegemony` | Meridian Directorate |

- **Rules**: the Godot battle and campaign logic (`godot/rules`, `godot/campaign`) and their table files. The only rules
  source since R405.
- **Browser rules** (also "the JS twin"): the frozen root files data.js, core.js, battle.js and the campaign files.
  History, not a source.
- **Saved results**: the reviewed Godot outputs every rules change is compared with (battles, campaign runs, Hunter
  scenarios with code prefix `hunter_`, saved as `hunter.txt.br`). A change that moves them updates them in the same pull
  request.
- **Hunter**: the sector rival commander (replaced Nemesis on screen under R575). Since R589 the code says it too: keys
  `hunter`, `hunters`, `hunterClock` and constants `HUNTER`, `HUNTER_FAC`; old saves load through
  `godot/campaign/save_rename.gd`. Portrait asset ids `nem_<fac>_<n>` and `godot/portraits/nemesis/` stay.
- **Cut-in**: the short cinematic close-up the battle shows on key attacks (setting: key moments, all attacks, off).
- **Breach anchor**: a marked point on a hull where breaks, tears and boarding effects start, beside the hard points.
- **Hard point**: a marked mount on a hull for a weapon, engine or effect, matched to the ship's weapon slots.

## Ships

- **Concept**: the approved picture of a ship design (Ryan's pick, listed in docs/ship_pipeline/FLEET.md).
- **Build sheet**: the written and drawn plan a ship is built from in Blender: parts, routes, paint stack, budget.
- **Part kit**: the shared Blender parts a faction's ships are built from, so one fix reaches every ship.
- **Stages**: sheet built, paint proof, installed in game, Ryan accepted. Each picture says which stage it shows.

## Checks and pictures

- **Look bench**: a fixed-camera capture of ships and effects on the PC, for before and after comparisons.
- **Player path**: the recording of Battles 1 to 3 on the installed build with a fresh profile and player defaults, the
  acceptance check for visual and teaching changes (RULEBOOK 12.6).
- **All checks**: the one GitHub check mark to read on a pull request.

## The board and the PC

- **Board** owns the job board, reviews and merges (RULEBOOK 2.1). HANDOFF.md section 0 names the current occupant.
- **Seat**: an AI worker (Opus, Codex, Muse, Neon, Artoo) with its own role (RULEBOOK 2.6).
- **Job board**: the open GitHub issues; the label says which seat has each job.
- **Lane**: one of the PC's job queues (lanes C to L are code only).
- **Pin**: a full 40-character commit a PC job runs, never a branch tip.
- **Attempt folder**: one run of a PC job, `voidsworn_test\<job>\out_<stamp>_<n>`.
- **Relay**: sending an attempt's results off the PC to the private relay repo, so the job can free its checkouts.
- **tools_live**: the installed copy of the PC tools that jobs run from.
- **Decision card** carries a non-urgent pick for Ryan in a chat batch with the Board's choice and a current labelled picture (RULEBOOK 1.8). "Pick Sheet" is the retired format.

## Voice (UI-BIBLE-LOCK-1, issue 4581)

The canonical player-facing terms, locked under RYAN_DECISION UI-BIBLE-LOCK-1 (Dec 25 2026, picks 1A 2A 3A 4A 5A).
`tools/ci/ui_voice_lint.js` fails on any string that uses a non-canonical word in game code or the tables.

| Thing | Canonical | Never |
| --- | --- | --- |
| Fighter group | `Wing` | squadron, strike craft, fighter group |
| Chance to hit | `Aim` for the stat, `to hit` for a final percent | accuracy |
| Hull plating | `Armor` | armour |
| Reach on the board | `speed` for the stat, `movement` for what is spent | movement point |
| Fleet limit | `CP` on a pill, `command points` in a sentence | fleet cap |
| Weapon arc | `In arc` | "4 bear", "N bear" |
| Multiplier | `+40%`, `-25%` | raw decimal (`+0.4`, `-0.25`) |
| Hunter timer | `Hunter clock` | Nemesis clock, Hunt timer |
| Shield refill | `recharge` | regeneration, "of pool", shield power |
| Ship pronoun | `it` | she, her |
| Credits token tone | `money` (UI tone) | gold, coin; "pay" as a token name (the word "pay" in prose is fine, e.g. "battle pay") |

Punctuation: ASCII only. No em dash (`\u2014`), en dash (`\u2013`), Unicode minus (`\u2212`), curly quote (`\u2018\u2019\u201c\u201d`)
or semicolon in player prose. Percentages display with `%` (never a raw decimal).
