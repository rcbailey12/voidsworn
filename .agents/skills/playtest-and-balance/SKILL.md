---
name: playtest-and-balance
description: Use after any Voidsworn rules, balance, pacing or content change (godot/rules, godot/campaign and their table files). Runs the standing checks and the Godot rules checks against the saved results, then the balance sims, and reports only the deltas with the mode that produced them. Points at the PC job rules for heavy runs.
---

# Playtest and balance

Godot is the only rules source (R405, RULEBOOK 3.1), including ship weapon lists and hull entries (R422, issue 1667).
The root browser rules are frozen history.

## Fast checks (cloud, every change)
1. `node contrib/opus/tools/run_all_checks.js --jobs 4`: no new FAIL (rows that need pwsh SKIP or fail in a container
   without it; CI runs them).
2. `GODOT=godot sh godot/rules/test/run_parity.sh`: every battle against the saved Godot results. An intended change fails
   by battle name; read `changed-battles.txt`, then update the saved results in the same pull request
   (`godot/rules/test/saved/README.md`) and say why each battle moved.
3. `GODOT=godot sh godot/campaign/test/run_campaign_checks.sh 1 30`: the 30 seeded campaign runs and the Hunter
   scenarios (`hunter_scenarios.gd`, saved as `hunter.txt.br`) against their saved results; after a reviewed change, `node godot/campaign/test/node/saved_campaign.js update 1 30`.
   When saved outcomes move, include a nonempty `Rules change:` line and explain each changed battle or run (12.4).
4. After editing `godot/rules/data/tables.json` or `godot/campaign/data/campaign_tables.json`, reseal their checksums:
   `godot --headless --path godot --script res://rules/tools/reseal_tables.gd`.
5. No em dashes in what you wrote (`node contrib/opus/tools/check_em_dashes.js`).

## Sims
- Use `tools\pc\balance_sim.bat` (`godot/rules/sim/balance_sim.gd`). Choose `campaign` for battle cells,
  `campaignrewards` for reward carry, `fmatrix` for faction matchups or `run` for full campaigns.
  See `godot/rules/sim/README.md` for counts and output. Queue large runs through the Board.
- Follow `docs/playbooks/balance.md`. Match `PAIRSEED`, mode, difficulty, filters and sample size. Give each arm
  a distinct `SIM_ARM`. Save both logs through `TRIALS_COMPLETE` for `campaign` and `campaignrewards`, or
  `RUNS_COMPLETE` for full campaigns (`run`). For `fmatrix`, keep the `FM` and `FID` records instead.
  For paired trials and full campaigns run
  `node godot/rules/sim/compare_trials.js <control-log> <treatment-log>` before reporting deltas.
- Browser-only modes and `contrib/opus/compute/balance_reference.md` are historical. Use a matched Godot control.

## Report
Only deltas against the baseline, in a table: cell, before, after, the mode and sample size. Flag exit criteria: no admiral
below 50% or above 90% against a sector 1 flagship; waits reported as the worst case per round (R64, RULEBOOK 7.3); no
crashes. Rules and outcomes must not change when only presentation time changes.

## Playtest
Ryan's own run is the exit. Give him a short list of what to feel for, and record what he says in FINDINGS.

## Heavy jobs on Ryan's PC
Helper threads never drive the PC: write a proof bat from `tools/pc/jobs/opus_job_template.bat` and send its path to the
Board, which queues it (R334, `docs/playbooks/pc.md`, RULEBOOK section 3). Use staged captures and solo frame-time
measurements subject to measured admission and gpu_go.txt clearance (3.4). Quick look_bench captures need green
"All checks" at the PR head. Heavy captures also need a passed review at that head. Repeat after a push (R407,
R476, 3.12). Results come back on the private relay repo (3.3a).
