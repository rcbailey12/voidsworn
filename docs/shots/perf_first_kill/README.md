# First-kill hitch (issue 3009, Astra P1, P3, P6)

Stage: code on the branch, cloud proof only. The PC bench (below) is the verdict and has not run yet.

## Before, on the PC (Dec 5 2026, relay pc-out-2863frame, frame_20261205_3b4f97d9)

scene_gate deaths mode, 20-ship storm battle with HUD, 1920x1080, RTX 5080. The first kill is a frigate at measured
frame 144; the window runs to the second kill (frame 324). Main at 3b4f97d9 ("2863 after") is the code this branch
starts from; 34c65ab2 rows are the same picture one commit earlier. Times in ms.

| launch, session | kill frame | power_down | death (all) | vapour frame | vapour section | break-up frame | worst in window |
|---|---|---|---|---|---|---|---|
| 3b4f97d9 s1 | 44.4 | 18.0 | 34.9 | 26.2 | 19.2 | 27.5 | 44.4 |
| 3b4f97d9 s2 | 44.8 | 18.4 | 34.9 | 25.1 | 18.3 | 28.0 | 44.8 |
| 3b4f97d9 s3 | 46.4 | 18.7 | 35.6 | 32.0 | 22.7 | 27.4 | 46.4 |
| 34c65ab2 run 1 s1 | 45.4 | 18.7 | 35.5 | 24.8 | 18.9 | 26.6 | 45.4 |
| 34c65ab2 run 1 s2 | 43.3 | 17.6 | 33.2 | 25.6 | 19.3 | 28.7 | 43.3 |
| 34c65ab2 run 1 s3 | 49.5 | 19.1 | 39.0 | 29.7 | 22.4 | 26.2 | 49.5 |
| 34c65ab2 run 2 s1 | 44.9 | 17.9 | 35.0 | 25.3 | 19.1 | 26.6 | 44.9 |
| 34c65ab2 run 2 s2 | 43.7 | 18.0 | 33.9 | 24.6 | 18.2 | 26.0 | 43.7 |
| 34c65ab2 run 2 s3 | 45.1 | 18.1 | 35.3 | 24.7 | 19.3 | 31.7 | 45.1 |

Steady frames are about 5 ms. Later kills cost a few ms: the second kill's death section is 5 to 8 ms, its vapour about 0.6 ms.

## What changed

- The kill's baked pilot maps (the Sunward heavy-hit flash, core, sparks, vapour and scorch, each ship's own pilot death,
  and each faction's fire ramp) are loaded under the load cover by `fx.prepare_battle_hulls` (`PILOT.prepare_cards`) and
  kept for the battle; the warm-up draws each card once. Before, the first kill read them from disk: the drum pop and
  split vent on the kill frame, the vapour a quarter second later. Same maps, same material: no look change.
- The power-down now books its parts in the trace (`power:template`, `power:template_late`, `power:copy`,
  `power:assign`). The PC's 18 ms first power-down does not show on the cloud fixture (2 to 3 ms there, first and second
  kill alike), so the PC bench names the part before any further change.
- scene_gate prints a progress line every 10 s and a watchdog thread stops a launch that has drawn no frame for
  `--stall-s` seconds (default 300): it prints `[scene_gate] STALLED`, writes stalled.txt and exits non-zero. The bench
  .bat files stop the step on that line (TMO_FATAL_PATTERN). Before, the hung launch ran to the 3,600 s ceiling because
  the PC watchdog counted driver CPU time as progress.
- bench207_scene_gate_res.bat and bench207_scene_gate_repeat.bat no longer end with `exit /b 0` whatever happened: a
  failed git update, a failed Godot run or no fresh scene_gate.json fails them with a FAILED line in status.txt.

## Cloud proof (Godot 4.7.2 Forward+ on lavapipe, Xvfb; fx/test/first_kill_probe.gd)

The probe runs the battle's load prep and warm-up, then kills two frigates (the C19_51 fixture hull as a Sunward
frigate). Effect sections are this cloud CPU's milliseconds; lavapipe frames are 600 ms or more, so frame totals mean
nothing here. Logs: cloud_before_probe.txt (main code), cloud_after_probe.txt (this branch).

| | death section, first kill | death section, second kill | vapour, first kill | vapour, second kill | kill frame vs steady |
|---|---|---|---|---|---|
| before | 29.67 | 4.41 | 23.89 | 0.30 | 1,384 ms vs 600 |
| after | 5.14 | 5.72 | 1.63 | 0.30 | 731 ms vs 660 |

The first kill now costs what the second does. Watchdog test: watchdog_test.txt (`--test-stall --stall-s 5` stops in
5 s, exit 134, stalled.txt written). Headless checks run: late_shader_check, weapon_layer_atlas_check, death_leap_check,
death_cost_check, battle_deaths_2336, battle_rebuild_2336, battle_cut_load, audit_leftovers, flash_verdict,
fx_correctness_1933, arrival_warm, install_refresh: all PASS, and the check list proof.

## The PC bench (for the Board's queue)

`tools\pc\jobs\bench3009_first_kill.bat <new out folder> [after commit] [before commit]` (before defaults to main
5a3be861). One warm launch per side, then scene_gate deaths with 3 sessions and --trace per side, solo GPU.
`first_kill_3009.ps1` writes first_kill.txt: per session the worst first-kill frame, its sections and pipelines, and
`VERDICT: PASS` when no first-kill frame is over 33 ms in all three after sessions. The first kill is the first trace row
whose `killed` field names a dispatched Frigate (scene_gate now marks only dispatched kills; Artoo on PR 3017). Exit 0 is
PASS, 3 a missed target (VERDICT FAIL), 1 a failed step or a missing kill, 2 a bad start; the logs stay either way.

Watch: the first break-up frame was 26 to 32 ms on the PC (split:pop 15 ms, 6 specialization and 10 surface pipelines).
It is under 33 ms but close; if the after run shows it over, that is the next prewarm.
