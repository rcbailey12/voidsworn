# Balance

The headless Godot balance simulator measures single battles, reward carry, faction matchups, and full campaigns.
[Simulator guide](../../godot/rules/sim/README.md)

Use `campaign` or `campaignrewards` to measure a player ability. Set `PFACTION` to the faction id you want to field,
such as `deathless` for Eclipse or `chorus` for the Chorus. Leave it unset for a row per faction in each cell.
Set `ONLY_BOSS=1` for the boss cells and the elite comparison.

**Balance test pack (issue 4049 Package 3A, R377 options first).** A run option, off by default, that a new run
turns on under "Balance test pack" and the sims turn on with `BALANCE_PACK=pkg3a`. Only a run with it on carries
`RUN["balancePack"] = "pkg3a"`, so saved results never move. Every change below reads `R.balancePackOn()` (rules) or
`C.balancePackOn()` (campaign); the numbers are the constants at the top of the pack's block in `godot/rules/rules.gd`
and `godot/campaign/campaign.gd`, checked by `godot/campaign/test/pkg3a_4049_check.gd`:

- Hunt and Flagship: the enemy flagship takes 1.35 times hull and shields. In round 1 it does not scatter its escorts
  while they hold more than half their starting command points and fewer than 2 are down; they fight on until that
  breaks or round 2 starts.
- Elites: budget 1.18, 1.20 and 1.22 times by sector (was 1.05). Each elite rolls its 2-relic offer on a side stream
  when the sector is made (the map itself is unchanged), shows it on the map, and pays exactly that pair, topping up
  past a relic taken since.
- Relay: enemies weigh closing on a relay you hold or threaten (within 3) at 3 per hex times the urgency, raised by
  half per relay point you hold (up to 2), plus 10 on the ring; at 2 points a third ship contests. Breakthrough:
  the pull to block grows 30% a round, pursuers enter behind the fleet in round 3 (1) and round 5 (2), and a clean
  extraction pays 40% more credits. A boss warns of its Command in round 1.
- Attrition: the free patch after a win is 7% of max hull (was 15%); a retreat moves the Hunter's clock one step at his
  own rate. Bosses: Sector 1 hull 1.45 and damage 1.35, Sector 2 1.70 and 1.55, Sector 3 unchanged. Sector 3 fights
  follow 1.00, 1.00, 1.01, 1.03, 1.05, 1.065, 1.08 across the stops instead of the dip.
- First measure (Sunward Crusade only, Veteran, `campaignrewards 10`, `PAIRSEED=0`, `CSEC=1,2`): the Sector 1 boss
  went from 100% wins and 64% hull left to 90% and 56%, the Sector 2 boss from 100% and 81% to 100% and 62%. The
  Crusade sat at the top of the spec's Sector 2 range (57 to 78%), so the full faction matrix decides the final numbers.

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
1.20 for Glasswrights, and 1.10 for Eclipse.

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
