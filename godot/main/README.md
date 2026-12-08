# godot/main: the game as one program (G2)

`main.tscn` is the project's main scene. It owns the title screen, the settings, the quick battle and the hand-off between the campaign (G3, `godot/campaign/`) and the battle scene (G2, `godot/scenes/battle/`). This file is the contract with the campaign. A change to it lands here in the same commit.

## The campaign

G3's `res://campaign/campaign.gd` holds the rules of a run and its screens as data. `campaign_host.gd` runs it inside the game:
- It validates the campaign and battle tables before reading the save or opening a screen. Missing or invalid data returns to the title with a message, including in release builds.
- `battle_setup(run, cfg)` builds the real battle through the rules API and returns its `B`. A failed setup never publishes a battle page.
- On `battle_requested`, it plays that battle in the battle scene (`main.play_api(api, opts)`), then calls `campaign.finish_battle("win" | "loss" | "retreat", api.R.B)`.
- When the campaign shows the title page again, the host hands back to main's title screen.

### Drawing the screens: G3's UI

When `res://ui/campaign/campaign_ui.gd` exists, the host uses it:

```gdscript
# res://ui/campaign/campaign_ui.gd (G3)
extends CanvasLayer
func bind(campaign) -> void    # draw campaign.page and campaign.modal_d now and on campaign.changed;
                               # a click calls campaign.act(act, arg); show and clear campaign.toasts
```

- The host hides the UI (`visible = false`) while a battle plays.
- If that file is ever missing, `campaign_fallback_ui.gd` draws each screen as its title, its facts and one button per act.
- The host sets `hide_on_battle = true` on G3's UI when the UI has that property.

### Bot runs

`--bot-runs N` plays whole runs headless, title to end screen:
- Battles: real battles decide every fight, with the game's own AI on both sides (api.ai_activate is sim3d's player bot).
- Choices: `--bot-policy smart` (the default) spends like a sensible player. At a yard it repairs, buys the dearest hull that fits, upgrades, then fits modules. On the map it heads for a yard when the fleet is under 4 ships or holds 300+ credits. It tows salvage and keeps prizes when there is room. `--bot-policy random` uses the G3 parity weights instead, which rarely buy hulls.
- Summary per run: `result` (win, loss, unfinished or crashed), `sector`, `battles`, `clicks`, `errors`, `game_s`, plus:
  - `log`: one line per battle (sector, kind, faction, objective, result, rounds, ships left on each side, the fleet going in), to compare with `node sim3d.js campaign`;
  - `pressed` and `offered`: button counts.
  - each battle line's `pace`: the enemy's share of each round in game seconds (`enemy_s_mean`, `enemy_s_max`, `rounds`, `movement`). Measure it at real speed (`--fast 1` with Godot's `--fixed-fps 60`): at `--fast 40` every frame is 40 game frames long and the numbers are noise.
- `--run-timeout S` (default 600 real seconds): a run that overruns prints `[botrun] HANG {...}` with where it stood (page, battle phase, round, flags, idle time), writes the report and quits with exit code 2 Its `verdict` says `slow` when the battle had moved inside its 60 s softlock window (the run was still playing) and `stalled` otherwise (issue 3197).
- Rules turns (the bot's move, the enemy's step) run on the worker pool at high priority, so death cuts, hull geometry and shield skins on the low-priority lanes never hold a turn (issue 3197: seed 1000 battle 10 softlocked that way).
- Bot battles bake fitted shield skins on a worker and install them as they finish (issue 3197): the headless load builds every ship in one main-thread call, and a cold bake there froze the game for seconds a hull.

## Battles: `start_battle` and `play_api`

`play_api(api, opts)` plays a battle the campaign host already set up. `start_battle(run, cfg, opts)` sets one up and plays it, for anything else that needs a battle.

```gdscript
var result: Dictionary = await main.start_battle(run, cfg)            # a player battle
var result: Dictionary = await main.start_battle(run, cfg, {"bot": true})   # both sides on AI (bot runs)
```

- `run`: the campaign run dictionary, as rules/API.md `new_battle` takes it (admiral, fac, sector, fleet of ships, relics, boons, flagUid ...).
- `cfg`: the battle config (kind, fac, col, seed, obj, shape, map, dep, arch, mod; enemies optional once G1 generates fleets).
- While the battle plays, main hides the campaign's visible children and shows them again afterwards.
- With `bot`, the battle also returns at once when it ends (no end card).
- In a campaign battle, the top bar offers Retreat (except against a sector flagship), and the menu has no Quit to title.
- Without `bot`, the battle ends on its Victory or Defeat card. The player presses Continue, then the result comes back.

`result` holds:

| Field | Meaning |
|---|---|
| `result` | `"win"`, `"loss"`, `"retreat"`, `"quit"` (quick battle), `"softlock"` (bot stall), `"load_error"` (bot battle could not start), `"save_quit"` (campaign Save and quit), `"recovery_quit"` (player returns to the title after a stop), or `"closing"` (the game closed before starting the fight) |
| `rounds` | rounds played |
| `killed`, `lost` | enemy ships destroyed, player ships lost |
| `errors` | Array of strings: rules functions not ported yet, softlocks |
| `secs` | how long the battle took |
| `view` | the final `api.view()` |
| `api` | the battle's rules API object (`godot/rules/battle_api.gd`), still holding the final rules state `api.R.B` |

Use `api` to run the campaign's after-battle rules exactly as campaign_run.js does from `B` (hull damage, ships lost, captures, salvage, XP). Read it straight away: main frees the battle scene right after `start_battle` returns, but `api` stays valid as long as you hold it.

The player watchdog counts real time only while automatic work is pending. Planning, deployment and open choices can wait. After 60 seconds with no progress, the battle explains the stop and offers Return to title. `recovery_quit` does not settle the fight or write the live state. Continue uses the last checkpoint already on disk.

## Settings

Main keeps the settings in `user://settings.json` and passes them to every battle:
- `volume` (0..1) and `sound`;
- `speed` (1 normal, 0.45 fast);
- `ai` (`veteran` or `standard`);
- `reduce_flashing` and `shake` (passed on to G4 fx);
- `tips`, `fullscreen` and `quality`.
- `movement` (`cinematic`, the default, or `brisk`): how ships move (R50, below);
- `taa`: Temporal AA on Max and High (off by default).

The campaign reads them from `main.settings`. A campaign screen changes one with `main.settings[key] = value`, then `main.save_settings()`.

## Headless test: whole runs with both sides on AI

```
godot --headless --path godot -- --bot-runs 50 --fast 40 --report report.json
```

- With the campaign in the build, each run is a full campaign run. Without it, each run is one sector 1 battle.
- The exit code is 0 when every run had 0 errors and 0 softlocks.
- PC job: `tools/pc/jobs/g2_checks.bat`.

## Ship movement (R50)

`ship_view.gd` moves a ship along the rules' path in one of two ways:
- **Cinematic** (default), a flown move (issue 505; R76 read by its purpose, R189): `play_glide` slides the hull along one smooth curve through the rules' hexes, speed built and bled on eased ramps, and flies the heading on its own: every rules turn is a spin at the ship's own turn-in-place rate, started by one pair of turning jets and stopped by the opposite pair (a turn before the run first, then the burn; a corner turn centred on the hull's passage; the final facing begun while the hull brakes). Sidesteps and back-offs hold the heading and slide. The main drive (G4's engine level through `set_engine`) follows the forward push (a hard burn to gain speed, a low hot glow while coasting); the bow's retro jets brake, aft jets stop a back-off, matched side jets push sideways. No banking: ShipView never writes the hull's roll. Size runs past battleship (dreadnoughts and bosses are slower again). Spec: contrib/opus/briefs/movement_spec.md. The older rest-to-rest segments (`battle.gd _move_segments`, `play_moves`) survive only as `--movement segments`.
- **Brisk**: the earlier motion (eased burn, eased facing); strike craft always move this way.

Pace: a flown move takes as long as its own ramps and spins need at the battle's pace (capped at 7 s); the battle waits on `burning()`. `busy()` is true while a move runs: it tells G4's hit reaction that G2 is steering the ship, so fx adds its yaw kick and drift only at rest. Rules outcomes are the same in both modes.

Easing (R55, segments mode only): every segment thrusts up, coasts, then brakes for as long as it thrust up (sine ramps, nothing snaps to rest) and ends in a slight settle, a small overshoot the jets correct. The jets follow the burn the segment is in, so they fire through the whole of it: along the direction of travel while speed builds, against it while it bleeds. `--flip-burn` (test): straight runs of 3+ hexes on cruisers and bigger burn out, flip end for end, brake on the main drive and flip back.

`--maneuver straight|turn|side|back` with `--move-frames` picks that maneuver; `--cls Dreadnought,Cruiser` picks your ships by class (default: the biggest and the smallest).

## Test and capture switches (after `--`)

| Switch | What it does |
|---|---|
| `--movement cinematic\|brisk` | overrides the setting for this launch |
| `--move-frames <dir>` | the player's biggest and smallest ship each make a long burn with a turn from a fixed camera; a JPG per rendered frame (with Godot's `--fixed-fps 30`) through the settle, a folder per ship |
| `--sheet-check` | builds the ship sheet for every ship on the board and prints `[sheet] N ships` |
| `--title-shot <png>` | the title with its decorative battle faded in, saved, then quit |
| `--window WxH` | an exact window size for capture jobs (the project starts maximised) |
| `--no-showcase` | no decorative battle behind the title |
| `--pace-report` (with `--bot`) | at the battle's end, prints its report with the enemy's time per round by event kind, then quits |
| `--trace-bot` | prints the round, phase, active ship and busy flags twice a second (softlock hunting) |
| `--bot-fac <faction\|random>` (with `--bot-runs`) | the player faction for bot runs; `random` follows `--seed`. Without it the bot always plays the Sunward Crusade (id `voidsworn`) |

Every battle result (and each bot-run battle line) carries `pace`: the enemy's share of each round in game seconds (`enemy_s_mean`, `enemy_s_max`). Measure it at real speed (`--fast 1` with Godot's `--fixed-fps 60`).

## Name and type faces

`godot/ui/battle/brand.gd` holds the game's name (`TITLE`), the title-screen line (`TAGLINE`) and the faces for every G2 screen: Michroma for the wordmark, Big Shoulders Display for headings and section heads, Barlow for body text and Azeret Mono for figures, the same faces as G3's campaign map (lore round 5: the blackletter is retired). The game is "Embers of the Hollow Sun" (lore round 8, Oct 27); renaming it is a one-line change there; the title fits any length on one line and the window title follows.

## Vetoable calls (G2, Oct 27)

Technical calls made without Ryan; any of them can be reversed.
- Movement defaults to Cinematic (real spaceship motion, Oct 27); a move takes the same time as Brisk. Segments stop between a turn and a run (rotate first, then burn) rather than blending them.
- The main drive idles at a pilot glow (G4 engine level 0.35) at rest and while coasting; the full plume only while it pushes.
- Jets are drawn by the scene (additive puffs, about 5% of the hull's length, left in space where fired).
- Enemy volleys hold the battle for the browser's own volley length at the B2 pace, while G4's longer effects play on over the next volley; your own first volley at normal speed plays in full; a killing volley waits for its impacts; deaths hold half their length at most on the enemy's turn (big hulls 0.8 s at least).
- The title's decorative battle on open maps builds in slices after the menu paints and uses High without MSAA or TAA, even on Max. Low keeps the static sky. The browser's map showcase is not carried over (G3's 3D map replaces it).
- The concept-art hulls toggle is not carried over (Godot has the game hulls only). Temporal AA is a setting, off by default.
- The ship sheet leaves out the enemy reach line (it needs a threat pass per hover; R shows the threat map).
- The ambient bed plays at the browser's levels: room tone 0.032 over the synth bed.
- The round budget: past 5 s of a round's enemy time the rest of its turn speeds up smoothly (to 0.3 of the pace by 9 s), so the 20-ship sector 3 fight's worst round is about 12 s (Oct 31; was 8 s to 0.35 by 13 s). An ordinary 8 s enemy round now plays in about 7.3 s.
- Under the round budget a killing volley lets go halfway to its last impact and a big hull's death hold shrinks.
- The new game name (Embers of the Hollow Sun) shows on the title, the window title and the exe properties, but the exe file stays Voidsworn.exe and saves stay in the old Voidsworn user folder (project.godot pins custom_user_dir_name), so nothing Ryan has saved is lost.

### First launch note for Windows playtesters

The playtest build is unsigned. Windows may say it does not recognize `Voidsworn.exe` or show an unknown publisher before the game opens. Keep SmartScreen on. Use only a build shared directly by the team, and contact the team if you cannot verify where the file came from or Windows blocks it. [Microsoft's SmartScreen guidance](https://learn.microsoft.com/windows/apps/package-and-deploy/smartscreen-reputation)
