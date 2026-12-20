# Godot balance simulator

Run from the repo root with the Godot 4 console executable.

```text
godot --headless --path godot --script res://rules/sim/balance_sim.gd -- campaign 10
godot --headless --path godot --script res://rules/sim/balance_sim.gd -- campaignrewards 10
godot --headless --path godot --script res://rules/sim/balance_sim.gd -- fmatrix 6
godot --headless --path godot --script res://rules/sim/balance_sim.gd -- run 2
```

On Windows, double-click `tools\pc\balance_sim.bat` for the default campaign or run
`tools\pc\balance_sim.bat fmatrix 6 nopause` from a terminal. It uses `GODOT_EXE`, the PC bundle's
`godot_path.txt`, or `godot.exe` on PATH, in that order.

In battle modes the number is battles per faction in each cell. The two campaign battle modes report one row per player faction in
each sector and encounter cell, with rounds, hull left, ships lost, and simulated presentation time. The rewards mode
also reports what it carried from earlier stops. The player ability line shows uses per battle and total uses by
ability id, including automatic replacement launches. An omitted ability fired zero times in that row. Faction
matrix prints the `FM` and `FID` JSON lines for existing report consumers. The default activation
schedule is alternating. In the battle modes, pass `--classic` after the count to exercise the classic bot.
`FM.exchange` records the total credited hull damage dealt by each side, including wings, for each ordered matchup.
Divide `dealt` by `taken` for the player-side damage exchange ratio.
`FM.enemy_ai` holds the enemy tactics counts below for each enemy faction, with its number of battles.
`FM.fades` counts attempts with post-fire movement left and successful retreats, split by faction and side.

- Each campaign battle prints a `TRIAL` JSON line before its cell summary. The record carries the player faction,
  difficulty, cell (mode, sector, encounter kind, and column), seed, arm, and player `abilities_fired` by id.
  The `terminal_reason` field records `completed_win`, `completed_loss`, `bot_concession`, `timeout`, or `engine_error`.
  The current bot plays to a rules outcome or the round cap. `bot_concession` is reserved for an explicit bot exit.
  An engine error during a trial prints the row and stops the run with a failure exit.
- `TRIAL` and `RUN` records also count what the enemy ships did. `enemy_abilities_fired` is uses by ability id, with
  automatic reloads and replacement launches included. `enemy_ai` has `ram_attempts` (a legal ram the enemy chose),
  `ram_hits` (rams that struck), `spinal_fires` (the nova ability), `heavy_fires` (volleys from `HEAVY_GUNS` in
  `sim_battle.gd`), `ship_hits` (shots landed on player ships) and `rear_hits` (the part of those on the stern).
  Wings are left out, as attackers and as targets. Divide `rear_hits` by `ship_hits` for the rear share.
- Set `PAIRSEED` to an integer, and reuse the same filters and sample count in both arms. The simulator starts
  each trial at that seed plus its one-based index, before fleet or reward draws. Each player faction starts the
  same sequence. `SEED` sets the initial stream when running without pairing. The row records the actual unsigned
  32-bit RNG state at trial entry in either case.
- Set `SIM_ARM` to label the run. It defaults to `single`. For a paired comparison, give the control and treatment
  distinct labels and save each successful run's output as a UTF-8 log. Run
  `node godot/rules/sim/compare_trials.js <control-log> <treatment-log>` from the repo root. It checks that every
  faction, difficulty, cell, and seed occurs exactly once in each log. Each log needs one `TRIALS_COMPLETE <count>`
  footer after the last trial, with the planned count (factions times cells times battles per cell). Missing or
  extra trials, mismatched keys, duplicates, and engine-error trials fail the comparison. Each `PAIRED` row gives
  the number of pairs and the mean treatment-minus-control change in wins, timeouts, concessions, and hull left
  (percentage points), rounds, ships lost, and uses by ability id. The enemy counts are compared too when every
  row in both logs has them.
- Set `PFACTION` to `voidsworn`, `corsair`, `ithar`, `deathless`, `chorus`, or `hegemony` to report just that
  player faction in `campaign` or `campaignrewards`. The sim uses the campaign's faction hull equivalents for
  the fixed sector fleets and keeps the reference admiral, Vex, unless `SIM_BUILD` sets an admiral.
- `CSEC=1,3` selects campaign sectors. `ONLY_BOSS=1` selects the sector 1 and 3 boss cells and the sector 1
  elite comparison in either campaign mode. In matrix mode, `FROWS` and `FCOLS` select player and enemy
  factions by ID. `CPT` sets fleet command points and `NOADM=1` uses the reference no-admiral setup.
- Every mode uses the tuned battle and campaign defaults from issue 4049, including the Sector 3 adjustment
  for power-based cells. Existing scripts may leave `BALANCE_PACK` unset or pass an empty value, `0`, `off`,
  `false`, `1` or `pkg3a`. The text playtest also accepts these values with `start --balance-pack`.
  They all select the same rules. Other values stop the run before play. New states store no switch.
  See [the balance playbook](../../../docs/playbooks/balance.md) for the rules.
- `AI=standard`, `CAP=0`, `BOTCMD=0`, and `BOTBRACE=0` select the rules or bot options from the prior sim.
  `PACE_OLD=1` changes the timing estimate. `CATS=1` prints a timing breakdown in plain campaign mode.
- Set `SIM_BUILD` to an absolute JSON file path for a build comparison. Apply the same fixture in both arms with
  the item under test changed. For example, use an empty object in the control arm and `{"relics":["lattice"]}`
  in the other. The fields are `relics`, `refits` (each goes on the first compatible ship), `admiral`, and the
  run's `lineage` and `mastery` fields. The simulator applies the fixture after synthetic reward carry, before battle.
  Set `SIM_BUILD` in both arms so both have a designated flagship. Use `CAP=0` to hold enemy fleet power scaling fixed.

Wait times are estimates from the legacy report model. Use the individual `TRIAL` rows to identify the seeds where a
player ability fired. The Godot rules and campaign tables supply the battle and reward effects.

## Full campaigns

`run N` plays N campaigns per faction and difficulty. It starts each run on a new profile, rotates the faction's
admirals in table order, and uses the Muse baseline for routes, battle tactics, rewards, repairs and spending. The
Sector 3 yard preference, market picks and Eclipse core restoration follow the late-run harness. Routes, battles,
rewards and purchases use the Godot campaign's actions.

The Godot campaign uses the encounter already assigned to each boss node and presents the Sector 3 story choice.
The story choice uses the event scorer. The bot declines the optional Chorus core offer.

- The default grid covers all six factions on Standard and Veteran, with seeds 1 through N in each cell.
  `PFACTION` and `AI` narrow the grid. `PAIRSEED` sets the seed offset and takes precedence over `SEED`.
  For example, `PAIRSEED=120` with `run 120` plays seeds 121 through 240. Admiral rotation stays aligned to seed 1
  when the work is split. `SIM_ARM` labels each record.
- Each `RUN` JSON line gives the faction, difficulty, admiral, seed, arm, terminal reason, sector reached, battles
  and bosses fought, retreats, battle timeouts, shop buys by kind and player abilities fired by id. The two boss
  currency fields are captured on entry to the Sector 3 boss and are null if it was never reached.
- A retreat lowers a node's priority. The bot concedes if it would enter the same node after three retreats.
  A non-boss battle timeout resolves as a retreat. A boss timeout ends the run with reason `timeout`. The
  summary divides wins by all planned runs in each cell and counts campaign losses by sector, with separate
  columns for concessions, terminal timeouts and engine errors.
- Save each arm through `RUNS_COMPLETE <count>`. The same `compare_trials.js` command checks full-run logs
  for the planned count, completion marker and matching faction, difficulty, admiral and seed keys. Its
  `PAIRED_RUN` rows summarize deltas by faction and difficulty.
- Set `COHORT=playtest_unlock` to play with the game's playtest switch on, the way the installed build opens: every
  admiral, the Legacy hulls and every hull variant count as owned. Unset, or `COHORT=fresh`, is a new profile with
  nothing unlocked. Admirals rotate the same way in both. Admiral tree picks stay empty in both, because picks are made
  between runs. Each record names its `cohort`. One log holds one cohort. Two logs may hold different ones, and the
  comparison then names both under `cohorts`.

## Economy ledger

Each `RUN` record carries an `economy` object. It books every change to the run's one purse (`currency` is credits, or
biomass for the Chorus) by sector and source. `start + income - spend` equals `end` exactly in each sector and for the
whole run. Every amount comes from the price or payout the campaign states, never from what the purse moved by. A
price is booked once the purchase shows in the fleet, stock or counters, even if the purse did not move. Any
difference is listed under `unexplained` with its action, and the run then fails with exit code 1 after
`RUNS_COMPLETE`. `compare_trials.js` refuses such a log too.

| `income` | What it holds |
| --- | --- |
| `battle_pay` | Pay for a win, with salvage and sector bonuses, partial wins and clean extraction counted in |
| `map_spoils` | The extra credits a map stop offers as its reward |
| `kill_biomass` | Chorus kills |
| `cullet` | Glasswright ships lost in a win |
| `salvage` | Wrecks broken up, and the Hullbreakers' wreck scrap |
| `events` | Event payouts and vault fights |
| `other` | Repair stop stipends, short protocol offers, ships sold, faction verbs, and money won back from a Hunter |

| `spend` | What it holds |
| --- | --- |
| `replace_ships` | Hulls bought while a lost ship has not been made good, and every Eclipse core restored |
| `new_ships` | Hulls bought with no loss outstanding |
| `repair` | Shipyard repairs |
| `upgrades` | Marks and refits |
| `rerolls` | Protocol rerolls |
| `market` | Sector 3 salvage pieces and command points |
| `events` | Event prices |
| `other` | Faction verbs, and what a Hunter takes in a raid |

- Any ship that joins the fleet makes good one loss, even a free one. The replacement line counts ships, not command
  points, so a frigate replaced by a cruiser books the whole cruiser price.
- An event that takes a price and then returns it books both, under `events`.
- Each sector also has `ships_lost`, `hunter` and `boss`. The last two are null if that fight never happened. Otherwise
  they hold the number of `fights` and the result of the `first`. A boss fight the Hunter joins counts as the boss, with
  `with_hunter` true.
- `s3_boss` holds the `funds`, `ships`, `slots_filled` and `slots` on entry to the last boss, or null.

When every record in both logs has a ledger, each `PAIRED_RUN` row adds an `economy` object with the control, the
treatment and the change. Money is the mean over the runs that reached the sector. Older logs still compare as before.
For a baseline with no second arm, print one table from any number of complete run logs:

```text
node godot/rules/sim/compare_trials.js --summary <run-log> [<run-log> ...]
```

The dead-ship share is `replace_ships` over all Sector 3 income, pooled over the runs that got there. It can pass 100%,
because a fleet also spends what it carried into the sector.

## Persona matrix and decision counts

These options apply to `run N`. With `PERSONA` unset or set to `baseline` and `DECISION_LOG` unset or set
to `0`, the existing Muse policy and output stay unchanged. Each pilot gets the same seed and admiral
schedule and starts with a fresh profile. Only the simulator's private, per-campaign RNG supplies mistakes.
Changing a decision can still change subsequent game draws.

| PERSONA | What it tests |
| --- | --- |
| baseline | Reference Muse policy |
| novice | No Brace, noisy targets and facing, missed abilities and Commands, expensive hulls |
| casual | Smaller mistakes, conservative routes, early repairs under 75% hull |
| tactician | Coordinated fire, arcs, timing and cost-efficient hulls |
| shark | Edge and range play, early withdrawals, selling weak ships, flagship refits and core consumption |
| brawler | Elite fights, close weapons, torpedoes and rams |
| kiter | Standoff, long guns, evasion and movement left for a fade |
| capital | Large hulls and Mk upgrades, selling escorts to make room |
| swarm | Cheap hulls, carriers and wing bonuses |
| gambler | Risky events, rerolls, high-rank rewards and core consumption ahead of repairs |
| turtle | Safer routes, cover, board edges and frequent Brace |

`PERSONA=matrix` runs all eleven rows, including the reference. The count is **per pilot, faction and
difficulty**. The footer covers the whole grid. A default `run 1` matrix is 132 campaigns. Start small.
Run this example in PowerShell from the repository root with the Godot console path in `GODOT_EXE`.

```powershell
$env:PFACTION = "voidsworn"
$env:AI = "veteran"
$env:PAIRSEED = "0"
$env:PERSONA = "matrix"
$env:DECISION_LOG = "1"
& $env:GODOT_EXE --headless --path godot --script res://rules/sim/balance_sim.gd -- run 1 |
    Out-File -Encoding utf8 "$env:TEMP\pilots.log"
node godot/rules/sim/persona_report.js "$env:TEMP\pilots.log"
```

Pass one or more complete UTF-8 logs to `persona_report.js`, or pipe one log on stdin. Use disjoint seeds,
factions, difficulties or pilots when splitting work. The report refuses duplicate campaigns, engine errors,
invalid counts and incomplete logs. Use `compare_trials.js` for two single-pilot arms with distinct `SIM_ARM`
labels. Its keys intentionally omit the pilot, so a matrix needs the persona report.

`DECISION_LOG=1` adds `persona`, `decisions` and `pace` to each RUN. Every decision group maps an option id
to `[offered, chosen]`. A kind counts once per decision even if several wrecks or ships offer it. Map choices
count forks only. Events use event id and choice key or index. Shipyard counts refresh after each enabled
transaction, including fitting from the hold and leaving. A refit includes buying or equipping a module.
Salvage includes immediate fitting only with a compatible ship. Captain promotions count the offered perks
for that captain. Admiral tree picks only occur between runs when unlocked. Fresh profiles normally offer none.

Combat counts independent opportunities. Retreat is checked once per non-boss round, Command while available
at a ship activation, movement when a different hex is reachable, and Brace and ram when legal. Focus means
continuing fire on the previous target when another target is also legal. Called shots count volleys with a
live section to aim at. Ability counts use the pilot's pre- or post-move window, exclude automatic wing
launches and break out the ability id. Unused means a useful ability was passed up at that window.
Idle rounds have no pilot-directed weapon fire. Safe positions are moves or holds on an edge or in cover.
These are proxies for stalling. Retreat totals include forced withdrawals and non-boss timeouts.

The convergence table pools decisions and applies strict thresholds above 85% or below 5%. An asterisk marks
fewer than ten offers. Read the counts before inferring a preference, especially for forced options. The skill
check compares matched campaigns on each difficulty. A tie misses the strict gradient. Pacing flags compare
turtle and shark against matched baseline runs for over 25% longer fights, over 15 percentage points more idle
rounds, any extra timeouts, at least one extra retreat per run, or over 10 points more wins. These flags are
leads for playtesting. They do not establish exploits or statistical significance.
