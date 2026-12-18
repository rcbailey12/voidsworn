# Balance

The headless Godot balance simulator measures single battles, reward carry, faction matchups, and full campaigns.
[Simulator guide](../../godot/rules/sim/README.md)

Use `campaign` or `campaignrewards` to measure a player ability. Set `PFACTION` to the faction id you want to field,
such as `eclipse` for Eclipse or `chorus` for the Chorus (an old id such as `deathless` still works, R590). Leave it unset
for a row per faction in each cell.
Set `ONLY_BOSS=1` for the boss cells and the elite comparison.

**Default difficulty and objectives (issue 4049, tuned Package 3A).** Campaigns, isolated battles and text
playtests use the same rules. Experimental mode remains a separate map trial. Saves with or without the old
`balancePack` flag continue under these defaults. The simulator accepts the old `BALANCE_PACK` and
`--balance-pack` values for compatibility. None of them disables these rules. The numbers live in
`godot/rules/rules.gd` and `godot/campaign/campaign.gd`. Run `godot/campaign/test/pkg3a_4049_check.gd`
to check the defaults, old saves and map previews.

- Hunt and Flagship (never a boss fight): the enemy flagship takes 1.35 times hull and shields. Its starting escorts are
  written down by id and command points after the Hunter's own changes. In round 1, while fewer than 2 of them are lost
  (dead, fled or captured) and the rest keep more than half their command points, the flagship takes 25% less hull damage
  and its death does not end the fight: no flagship scatter, no CP rout, no Hunter jump-out and no anchor break. The log
  says so once; the next round's objective tick, or the escort losses that break the screen, settle it. The real hit and
  both forecasts (the AI's expected damage and kill test, and the HUD volley preview) multiply by the one screen factor
  (`_pkg3aScreenMult`), so a forecast kill is a real kill.
- Elites: budget 1.15, 1.18 and 1.18 times a battle's by sector (was 1.05); their ships take no extra hull in any
  sector. Each elite stop rolls its two-piece salvage offer when the sector is made, on a side stream seeded from the
  campaign stream's state without advancing it. Offers differ across elites while the pool allows. The Logbook
  has left the drop pool in every sector. The map keeps the seed (`pkg3aSeed`). A Hunter fight away from an elite or
  flagship stop is an elite fight, so it offers a pair too, rolled from that seed and the stop's id: the stop he starts on
  and any stop a full clock moves him to. The map card, the Hunter callout, the route row and route details, and the text
  playtest show it. Entering the fight locks the pair; a piece taken since is replaced by an ordered scan, never a random
  draw, taking first a piece no other unvisited elite shows, and the win offers exactly that pair.
- Relay: while you hold the relay or have a ship within 3 hexes, the two nearest enemy capitals score closing on it at
  3 per hex times urgency, raised by half per point you hold (up to 2), plus 18 on the ring. Once you have scored, a third
  joins while fewer than two of them are on the ring, and urgency gains 0.5. An enemy on the ring makes no post-volley
  fade, blink or ram off it.
- Breakthrough: the block pull grows 30% a round; a warning in round 2; pursuit waves behind the fleet in round 3 (1
  hull) and round 5 (2 hulls), which run the fleet down; enemy capitals gain 1 movement from round 3 and 2 from round 5.
  Getting ships out pays a 40% bonus, at least 35 credits or biomass.
- Bosses: the boss warns of its Command at setup and strikes in round 2, moves 1 hex more in round 1, and presses forward
  in rounds 1 and 2 (threat weight 0.75, a pull of 1.5 per hex toward your fleet). A repair on full hull banks no
  temporary hull (`PKG3A_BOSS_TEMP_HULL` is 0; a banked hull would fade at the boss side's next turn start). Hull and
  damage: Sector 1 1.20 and 1.12, Sector 2 1.30 and 1.18, Sector 3 unchanged.
- Attrition: the free patch after a win is 11% of max hull (was 15%). A retreat moves the Hunter's clock one step at his
  own rate (the retreat window shows the exact step, and a Hunter the window cannot read moves no clock), after the
  retreat's hull strain. Sector 3 fights follow 1.000,
  1.000, 1.010, 1.030, 1.050, 1.065, 1.080 across the columns instead of the dip (a boss fight's escorts use 1.0); the
  isolated sim cells, which size fleets by power, get the same change relative to the old curve.
- First measure, of the first boss hull and damage numbers (1.45 and 1.35, 1.70 and 1.55) alone before the other boss
  changes above joined them (Sunward Crusade only, Veteran, `campaignrewards 10`, `PAIRSEED=0`, `CSEC=1,2`): the Sector 1
  boss went from 100% wins and 64% hull left to 90% and 56%, the Sector 2 boss from 100% and 81% to 100% and 62%. The
  later tuning pass below superseded those values.
- Dialed back (Ryan, Dec 17 2026). The first full pack (elite budget 1.18, 1.20 and 1.22 with 1.04 and 1.08 elite hull,
  the boss numbers above, 12% boss temporary hull, a 7% patch) dropped the overall win rate from 25.8% to 10.8% in a
  132-campaign and 720-trial A/B: Sector 1 losses rose from 15 to 37 and boss timeouts from 1 to 8. The numbers in the
  bullets above soften that stat stack; the progression, rewards and objective fixes are unchanged.

The eight admiral changes in issue 4049 also apply to Mastery I, which replaces the base doctrine. Issue 4076
then changed Red Wake, Mending Throng and Ostrel (see the section below). Red Wake's Mastery I now deals 19% more
damage on rear hits, with no extra turn. Mending Throng's Mastery I regrows 3 carapace a round and deals 10% more
damage to wounded prey below half carapace. Ostrel's Mastery I gives 25% on rear hits and 19 evasion. Nine-Weld keeps his speed with a 5% damage bonus. Vorn adds damage
and shields. Maren gains protection in formation and deals extra weapon damage even after moving. Mott adds
wing and weapon damage. Brin gains stronger shields, recharge and weapon damage. Seveth gains hull, a stronger
brace and 24 counterfire damage.

Issue 3765 updated the base bonuses to +5% damage on rear hits for Red Wake, 1% carapace regrowth per round and
+8% damage to wounded prey for Mending Throng, +8% damage for Nine-Weld (`grax`), 28 counterfire damage, +15% hull
and +10% ship weapon damage for Seveth (`khepra`), and +25% wing damage and +10% shields for Reyes. Issue 4076
replaced the Red Wake and Mending Throng regrowth numbers (see below).

## Chorus and Eclipse pass (issue 4076, Dec 18 2026)

Measured on main `77a6ae859` (after the Wave 3.2 renames) with `balance_sim run`, `PAIRSEED=0`, fresh profiles, seeds
1 to 20 on Standard and Veteran: 40 full campaigns per faction. The starting numbers in the issue (Chorus near 70%,
Eclipse near 35%) did not reproduce. They predate the issue 4049 difficulty pass. The same seeds give identical
results on `47c78b0e8`, before the renames, so the renames changed nothing. The targets became parity with the other
four factions, measured the same way.

| Faction | Overall | Standard | Veteran | Hulls | Mk bought | Mods |
|---|---|---|---|---|---|---|
| Crusade | 23% | 35% | 10% | 3.6 | 0.1 | 1.8 |
| Hullbreakers | 8% | 5% | 10% | 3.7 | 0.1 | 1.4 |
| Glasswrights | 15% | 25% | 5% | 3.3 | 0.1 | 0.9 |
| Directorate | 20% | 30% | 10% | 3.3 | 0.0 | 1.3 |
| Chorus, before | 35% | 40% | 30% | 4.3 | 3.3 | 4.4 |
| Chorus, after | 33% | 45% | 20% | 4.3 | 2.0 | 3.5 |
| Eclipse, before | 15% | 20% | 10% | 2.3 | 0.1 | 0.7 |
| Eclipse, after | 25% | 40% | 10% | 3.5 | 0.1 | 1.8 |

The other four average 16.5% (23.8% Standard, 8.8% Veteran). Every row had 0 timeouts and 0 errors except one
Glasswrights Veteran timeout on main. Seed 5 ends in a bot concession for the Matriarch (`matriarch`) and Nadir Aurex (`nekhet`) in every arm.

- Eclipse shipyard multiplier 1.10 to 0.80. Eclipse paid 114 to 125 credits per command point for hulls with no
  shields, the most of any faction. It now pays 83 to 90. Scythe 90, Jackal 180, Harvester 330, Totality 505, variants
  alike. Eclipse died in Sector 1 holding 400 to 500 unspent credits; it now fields 3.5 hulls, level with the pack.
  0.85 left one Sector 2 boss timeout on seed 1, so the pass uses 0.80.
- Chorus shipyard multiplier 0.98 to 1.10 (Drone 50, Spitter 130, Razor 210, Brood 405) and kill biomass 5 per kill up
  to 30 (was 8 up to 50). The Chorus bought 3.3 Mk upgrades a run while every other faction bought about 0.1.
- Only the baked shipyard price moves. The class ladder and `val` stay, so prize scrap, ransom, strip value and core
  cost do not change for any faction capturing these hulls.
- Red Wake (`razormaw`): +15% damage on rear hits, replacing +1 turn and +5%.
- Mending Throng (`mending`): 2 flat carapace regrowth a round, replacing 1% (which rounds to 0 on a 46-hull Drone),
  still +8% damage to wounded prey. `hullRegen` is the flat key the spore relic already uses (cap 30).
- Ostrel of the Long Copy (`anuket`): evasion +15, was +10, still +20% on rear hits.

Admiral win rates, seeds 1 to 20 (10 campaigns each), before and after: Red Wake 50% to 60%, Mending Throng 40% to
30%, Ostrel 10% to 10%, Seveth 40% to 50%. In `run` mode the seed picks the admiral (`admirals[(seed-1) % 4]`), so
Mending Throng and Ostrel always play seeds 3, 7, 11 and so on. These rates mix the doctrine with the seed's
difficulty. A doctrine question needs a forced-admiral run on the same seeds.

What this pass could not do. The Chorus win rate barely moves with its economy: the cuts above trimmed Mk and mods,
but wins stayed near a third across four price and biomass arms. Its edge is in-battle regrowth, which enemy Chorus
share, so a player-only pass cannot reach it. The issue's targets (45% to 55%, with 2 to 3 Mk upgrades a run) assume
the curve before issue 4049. On main no faction but the Chorus buys Mk upgrades at all.

Use matching `PAIRSEED`, difficulty, mode, cell filters, and battles per cell for both arms. Give each arm a distinct
`SIM_ARM` label and save its output through the `TRIALS_COMPLETE` line. Run
`node godot/rules/sim/compare_trials.js <control-log> <treatment-log>` to check both trial counts and matching keys
before printing paired deltas. Report the ability id, the seeds where it fired, and the counts from those `TRIAL`
rows with the result. Use firing evidence from the arm that received the ability change.

## Hit chance (R560)

Ryan's Dec 6 pick (issue 3111 run 2) keeps hit odds readable and makes distance count. `R._hitChance_raw` in
`godot/rules/rules.gd` builds the chance from these parts, and `R.hitWhy` lists the same parts in the firing tooltip:

- Weapon accuracy plus crew aim, plus or minus the lock or full-ahead modifiers.
- **Distance.** Each hex past the first costs `RANGE_STEP` points (2, `tables.json`), up to the gun's best range
  (`opt` plus any long-aim bonus). Past best range the older falloff adds on top. Guns that ignore falloff skip both.
- **Target evasion** times the weapon's `evMult`. Torpedoes, heavy torpedoes and star torpedoes use 1.5 (it was 2).
  Big hulls have little or no evasion, so they stay easier to hit than escorts at the same distance.
- Cover, storms, squadron, still or fast-moving target, sync, marks and tree skills, then the 5 to 95 clamp and Surge.
- Two-hex ships are measured to their nearest hex.

Balance changes to these numbers apply to every faction at once. Rerun the parity results and a paired `fmatrix` or
`run` sim after any change, and report the per-faction deltas.

## Modern roguelite curve (R576, Dec 12 2026)

Ryan's Dec 12 pick (R576, issue 3748) supersedes the Nov 24 flat difficulty-target assumptions below in favor of modern
roguelite pacing across the three sectors:

- **Forward-escalating sector curve:** Sector 1 stays forgiving so runs build momentum instead of dying in early Sector 1
  fights (in the baseline 480-campaign sim on `150ec728`, 59% of Standard losses [45/76] and 70% of Veteran losses
  [111/158] happened in Sector 1), while Sectors 2 and 3 ramp steadily into a climactic Sector 3 boss fight (replacing
  the reverse-funnel `RAMP.thin` and low Sector 3 `BOSS_SCALE` / `BOSS_DMG` curve).
- **Outlier and parity cleanup:** bring down Eclipse / `khepra` dominance, lift Glasswrights (`i_wisp`, Sector 1 boss,
  `mirelle`) and under-CP Sector 1 admirals (`mending`, `thale`, `kassar`, `maren`, `mott`), and sync stale
  `campaign_tables.json` torpedo `evMult` to `1.5` (matching `tables.json` and R560).

**Target bands (issue 3748) and where PR 3758 landed (merged `59d1c5f7`, Dec 13 2026).** Fresh zero-meta profile,
`balance_sim.gd`. Judge a balance change against these bands, not against the Nov 24 table below.

| Measure | Target band | PR 3758 sample (PAIRSEED 0) | Pooled with Board's PAIRSEED 1000 set |
| --- | --- | --- | --- |
| Standard overall win rate | 48 to 58% | 56.7% | 48.8% |
| Veteran overall win rate | 22 to 32% | 30.0% | 29.2% |
| Share of losses in Sector 1 | 45% or less | about 30% | about 30% |
| Sector 3 boss carry win rate (Veteran) | 65 to 85% | 68.3% | not rerun |
| Winning fleets' hull left after the boss | about 40 to 60% | 71.9% (not met) | not rerun |
| Faction spread (best minus worst) | under 22.5 percentage points (old Standard range 62.5 to 85%) | 25 percentage points | 15 Standard, 12.5 Veteran |

- The `d_jackal` hull cut from 100 to 82 is intentional (issue 3748 named 82 to 86), replacing the value #3665 kept.
- n=20 per faction cell is 5 percentage points per campaign; under about 20 percentage points nothing is a result without a mechanism
  (Muse #3760). Report rates with and without concessions and timeouts, and split Sector 3 deaths into pre-boss and boss.
- The boss-hull gap and the measurement fixes are post-playtest work in #3765; no boss number changes before the playtest.

## Full-run faction balance (Nov 24 2026 historical baseline, superseded by R576)

Ryan's Nov 24 pick (issue 1992) gives all six factions the same full-run win-rate target at each difficulty.
On 240 seeds per faction, aim for every faction within 3 percentage points of its difficulty's six-faction mean.
Keep the means within 3 points of the reference means of 40.8% on Veteran and 70.8% on Standard.

The issue 1379 torpedo merge (Nov 20) raised Veteran full-run win rates by 13 to 15 points for four of the six factions.
No sim measured it at the time, because the Monte Carlo bot was broken from that merge until PR 1638. Ryan picked option C
from `/mnt/project-files/sim_recheck_1632/rebalance_options.md` (tables on issues 1298, 1354 and 1484). Option C sets two
levers, both in the two Godot table files (`godot/rules/data/tables.json`, `godot/campaign/data/campaign_tables.json`):

- **Difficulty, every faction at once.** `RAMP.vet` 1.1 to 1.15 and `RAMP.std` 0.9 to 0.95 (enemy fleet budget per AI level).
  Each 0.1 moved every faction's full-run win rate by about 11 points.
- **One faction, player only.** R414 set `SHOP_DISCOUNT` to Hegemony 0.7, Crusade 1.1, Hullbreakers 1.15, Chorus 0.75,
  Glasswrights 1.2, Eclipse 1.4. The shipyard's baked `h.cost` is `h.val` times this multiplier, rounded to the nearest 5.
  Captured hulls sold at the Crusade's shipyard also use its multiplier (issue 1384). Ransom, strip and scrap use the ladder
  value. Enemy fleets use combat stats. Recalculate each affected hull's `cost` in both tables and reseal them.

The reference means came from 240 seeds per faction and difficulty on `bf9b9652d`. Both measurements below use Godot
4.7.2 `run` mode, seeds 1 through 240 per cell, on `256071fee` with the Chorus refit fix from issue 1992. The baseline
uses R414 prices. The tuned rows use the selected price for each faction, with 2,880 pairs of baseline and tuned campaigns.
The combined tables reproduced all 24 campaigns on seeds 1 and 2 across both difficulties and all six factions.

| Level | Price set | Crusade | Hegemony | Hullbreakers | Chorus | Glasswrights | Eclipse | Mean |
|---|---|---|---|---|---|---|---|---|
| Veteran | Baseline | 31.7% | 47.1% | 49.2% | 45.4% | 40.8% | 29.2% | 40.6% |
| Veteran | Tuned | 43.8% | 40.0% | 41.7% | 45.0% | 40.8% | 40.8% | 42.0% |
| Standard | Baseline | 62.9% | 73.3% | 77.9% | 73.8% | 69.6% | 66.3% | 70.6% |
| Standard | Tuned | 71.7% | 71.7% | 69.6% | 72.5% | 69.6% | 74.6% | 71.6% |

The widest faction gap from its own difficulty mean is 2.99 percentage points on each level, calculated from the win
counts. The tuned shipyard multipliers are 0.70 for Crusade, 0.84 for Hegemony, 1.48 for Hullbreakers, 0.98 for Chorus,
1.20 for Glasswrights, and 1.10 for Eclipse. Issue 4076 later set Chorus to 1.10 and Eclipse to 0.80.

To split a 240-seed measurement into batches, run the command below for each faction and difficulty with `PAIRSEED`
offsets 0, 20, 40 through 220. Together the batches cover seeds 1 through 240 and 2,880 full campaigns.

```bat
set "PFACTION=voidsworn"
set "AI=standard"
set "PAIRSEED=0"
set "SIM_ARM=current"
tools\pc\balance_sim.bat run 20 nopause
```

To reproduce the grid in one process, leave `PFACTION` and `AI` unset and run the same 240 seeds per cell.

```bat
set "PFACTION="
set "AI="
set "PAIRSEED=0"
tools\pc\balance_sim.bat run 240 nopause
```

Each cell plays 240 complete campaigns with its own faction's admirals and fleet, including repairs and spending
through the shipyard. Use `campaign` for battle-level checks of `RAMP` and `run` for full-campaign checks of
`RAMP` and shop prices.

## Ability spread (R63, issue 1510)

Every active combat ability that defines a faction's battle tempo sits on at least two non-variant, non-squadron hulls
globally and within each faction that carries it, while `reclaim` (Repair swarm) remains signature to Eclipse capital
hulls (`d_harvester` and `d_totality`). Three former single-hull abilities were spread in `tables.json` and
`campaign_tables.json` (clearing `ROS-9`):

- **`focus` (Concentrated fire): `penitent` and `cathedral` (Sunward Crusade).** The Bastion-class battleship moves
  from `surge` to `focus` so Sunward broadside and lance gunships share a focused-fire line-of-battle identity.
  `surge` stays on two Glasswright shield-first hulls (`i_song` and `i_boss`).
- **`ionpulse` (Ion pulse): `h_interdictor` and `h_dominion` (Meridian Directorate).** The Dominion dreadnought moves
  from single-wing `launch` (dropping its token 1-bay hangar, keeping `h_vanguard` as Directorate's carrier hull) to
  `ionpulse`, giving Directorate line fleets an anchor shield-stripper alongside the Cordon destroyer.
- **`frenzy` (Blood frenzy): `b_drone` and `b_razor` (the Chorus).** The Chorus bud-drone frigate moves from `regrow`
  to `frenzy` to match its close-range Acid thorns and Spine volley loadout, while the ranged Chorus spitter destroyer
  keeps `regrow` (`b_spitter`) and Chorus players see Blood frenzy from Battle 1.
