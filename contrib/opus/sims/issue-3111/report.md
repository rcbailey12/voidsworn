# Issue 3164: full-run balance check for the R560 hit odds (PR 3161)

Measurement only. No tables or rules were changed.

## Answer

The hit odds change brings the Veteran mean into the target (36.7% on main, 4.1 points under 40.8%, to 39.9%) and
keeps Standard inside it (70.3% to 72.3%, target 70.8% +/- 3). It is not even across factions: on Veteran it lifts
Sunward Crusade, the Hullbreakers and the Chorus by 7 to 8 points while Meridian, the Glasswrights and Eclipse stay
flat or drop. On Standard the shift is small except Eclipse (+7.1).

Band check, each arm against its own six-faction mean (+/- 3 points):

| Level | Outside on main (control) | Outside with PR 3161 (treatment) | Newly outside | Moved inside |
|---|---|---|---|---|
| Veteran | Crusade, Meridian, Chorus, Glasswrights, Eclipse (5) | Crusade, Hullbreakers, Glasswrights, Eclipse (4) | Hullbreakers | Meridian, Chorus |
| Standard | Crusade, Hullbreakers, Chorus, Glasswrights (4) | Chorus, Glasswrights, Eclipse (3) | Eclipse | Crusade, Hullbreakers |

So main is already well outside the band and PR 3161 newly pushes out one faction per difficulty (Hullbreakers on
Veteran, Eclipse on Standard) while pulling two back in on each. The Glasswrights sit about 14 points under the
Standard mean on both arms.

The single-battle fmatrix reading (Crusade -5.8, others +4 to +9.5) is **not confirmed** in run mode. Crusade gains
on Veteran (+6.7) and dips slightly on Standard (-2.5), and two factions lose on Veteran (Meridian -1.7,
Glasswrights -2.5).

## What was measured

- Godot `4.7.2.stable.official.ed1daf0bf`, headless, cloud worker, `run` mode.
- Control: `621f7bc47e5ba1517277a70d7a4c739caa5cfa75` (merge base of PR 3161 and main), `SIM_ARM=control`.
- Treatment: PR 3161 head `d446a9537b1a5b780ceb950db1e8bb6cdf9a00e5` (branch `claude/project-thread-6sr13x`),
  `SIM_ARM=treatment`. The only commit after ef6d19e7 adds a PC capture tool and two lines in `battle.gd`; no rules change.
- Seeds 1 to 240 per faction and difficulty, all six factions, Veteran and Standard: 2,880 campaigns per arm, 5,760 total.
  Run as 48 jobs of 120 seeds (`PAIRSEED` 0 and 120, one faction and difficulty each, 4 at a time), see `tools/`.
- Every part log reached `RUNS_COMPLETE 120`; `tools/merge.sh` joins each arm's 24 parts into one log with one
  `RUNS_COMPLETE 2880` marker. `compare_trials.js` passed on the joined logs (exit 0, 12 `PAIRED_RUN` rows,
  `compare.txt`). Engine errors: 0. Timeouts: 20 control, 15 treatment. Bot concessions: 9 control, 6 treatment.
- Noise: one 240-seed cell has a standard error of about 3.2 points at 40% and 2.9 points at 72%, so single-faction
  moves under about 6 points are within noise. Paired seeds make the deltas tighter than that, but not by much on
  full runs.

## Tables

"Gap" is the treatment win rate minus the treatment six-faction mean for that difficulty. A faction is flagged when
the gap is more than 3 points (docs/playbooks/balance.md "Full-run faction balance").

### Veteran

| Faction | Runs | Control wins | Control % | Treatment wins | Treatment % | Delta (pts) | Treatment gap from mean (pts) | Flag |
|---|---|---|---|---|---|---|---|---|
| Sunward Crusade (voidsworn) | 240/240 | 96 | 40.0% | 112 | 46.7% | +6.7 | +6.7 | **outside 3-pt band** |
| Meridian Directorate (hegemony) | 240/240 | 101 | 42.1% | 97 | 40.4% | -1.7 | +0.5 | ok |
| Ashfall Hullbreakers (corsair) | 240/240 | 95 | 39.6% | 114 | 47.5% | +7.9 | +7.6 | **outside 3-pt band** |
| the Chorus (chorus) | 240/240 | 79 | 32.9% | 99 | 41.3% | +8.3 | +1.3 | ok |
| the Glasswrights (ithar) | 240/240 | 78 | 32.5% | 72 | 30.0% | -2.5 | -9.9 | **outside 3-pt band** |
| Eclipse (deathless) | 240/240 | 80 | 33.3% | 81 | 33.8% | +0.4 | -6.2 | **outside 3-pt band** |
| **Six-faction mean** | | | 36.7% | | 39.9% | +3.2 | | mean within 3 pts of 40.8% |

Control gaps from its own mean: voidsworn +3.3, hegemony +5.3, corsair +2.8, chorus -3.8, ithar -4.2, deathless -3.4.

### Standard

| Faction | Runs | Control wins | Control % | Treatment wins | Treatment % | Delta (pts) | Treatment gap from mean (pts) | Flag |
|---|---|---|---|---|---|---|---|---|
| Sunward Crusade (voidsworn) | 240/240 | 184 | 76.7% | 178 | 74.2% | -2.5 | +1.9 | ok |
| Meridian Directorate (hegemony) | 240/240 | 173 | 72.1% | 177 | 73.8% | +1.7 | +1.5 | ok |
| Ashfall Hullbreakers (corsair) | 240/240 | 178 | 74.2% | 178 | 74.2% | +0.0 | +1.9 | ok |
| the Chorus (chorus) | 240/240 | 177 | 73.8% | 185 | 77.1% | +3.3 | +4.8 | **outside 3-pt band** |
| the Glasswrights (ithar) | 240/240 | 134 | 55.8% | 139 | 57.9% | +2.1 | -14.4 | **outside 3-pt band** |
| Eclipse (deathless) | 240/240 | 167 | 69.6% | 184 | 76.7% | +7.1 | +4.4 | **outside 3-pt band** |
| **Six-faction mean** | | | 70.3% | | 72.3% | +1.9 | | mean within 3 pts of 70.8% |

Control gaps from its own mean: voidsworn +6.3, hegemony +1.7, corsair +3.8, chorus +3.4, ithar -14.5, deathless -0.8.

## compare_trials.js win deltas (treatment minus control, points)

| Faction | Veteran | Standard |
|---|---|---|
| voidsworn | 6.7 | -2.5 |
| hegemony | -1.7 | 1.7 |
| corsair | 7.9 | 0.0 |
| chorus | 8.3 | 3.3 |
| ithar | -2.5 | 2.1 |
| deathless | 0.4 | 7.1 |

Full `PAIRED_RUN` rows (sector losses, battles, abilities fired, shop buys) are in `compare.txt`.

## One plain paragraph on what this suggests

The hit odds help Crusade, the Hullbreakers and the Chorus on Veteran (why is a guess, not measured here)
and do little for Meridian, the Glasswrights and Eclipse. The bigger problem is older than this PR: the Glasswrights
are about 14 points under the Standard mean and 4 to 10 under on Veteran on both arms, so main has drifted away from
the Nov 24 tuned table in the playbook. A follow-up price or ramp pass should start from the treatment numbers here
if PR 3161 merges.

## Files

- `control.log`, `treatment.log`: joined `RUN` rows, one per campaign, with `RUNS_COMPLETE 2880`.
- `compare.txt`: `node godot/rules/sim/compare_trials.js control.log treatment.log` output.
- `tools/`: the job list, runner, merge script and table script used here.
