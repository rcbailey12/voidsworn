# Issue 3055 run 1: one battle stage for the session (Neon perf moonshot Bet B)

Stage: code built, headless checked in the cloud. Not yet timed on the PC. Nothing installed.

## What it does

- The first battle of a session builds the battle scene as before. When it ends, the scene is **parked** instead of
  freed: hidden, processing off, camera handed back to the title, its WorldEnvironment taken out of the tree.
- Behind the title, everything that belonged to that encounter (ships, views, wrecks, terrain, world, effect jobs, live
  projectiles, the HUD) is freed in 6 ms slices, then the stage is **reset**: script variables go back to the snapshot
  taken when the stage was first ready, environment, lights and camera go back to their first values, the board and the
  effects drop their encounter tables, the effect clock jumps 600 s so nothing old is still alive, and a fresh HUD is made.
- The next battle (Quick Battle or campaign) takes the parked stage if its quality, nebula wake, TAA and anti-aliasing
  match, and sets the new battle's settings on it. What is kept: WorldEnvironment, Board, effect pools and shaders, lights,
  atlases, Sfx, camera.
- The effect warm-up and its settle wait are skipped on battle 2 and later **only** when every ship kind in the new battle
  (code, faction, mesh count) was already warmed on this stage. Anything new warms as before. `--stage-full-warm` forces it.
- Campaign: Map3D's hidden full-screen viewport is cut to 2x2, MSAA and shadows off, updates off while a battle runs, and
  restored on return.
- Off switch: `VS_BATTLE_STAGE=0` or `--no-stage` builds every battle fresh, as main does. Capture tools, bots and the
  headless default also build fresh (headless needs `VS_BATTLE_STAGE=1` or `--stage`).
- No visual change: same scene, same settings, same warm-up for anything not seen. No longer cover, nothing moved to the
  first click (the cut cache from PR 3049 stays as is).

## Cloud results (Godot 4.7.2 headless, 6 real hulls from the PC)

- `main/test/battle_stage_3055_check.gd`: four Quick Battles at seed 1001 on one stage, parked and reset in between: PASS.
  No ship, world, wreck, HUD or rules carried over, environment and key light restored, node count after each reset
  86, 86, 86, 86. Map3D release and restore: PASS.
- 10-battle soak through the real title (load clock drive, `quick:10`, sliced load):

| | nodes after each battle | orphans | objects | RAM |
|---|---|---|---|---|
| stage on | 159 flat (stage 125) | 1 flat (the parked WorldEnvironment) | 3643 flat | 939.2 to 939.5 MB |
| stage off | 34 flat | 0 | flat | 911.1 to 911.2 MB |

  Parking frees about 370 nodes in 1 or 2 slices (about 5 ms); reset 10 to 15 ms; reuse about 5 ms. No script errors.
  VRAM reads 0 in headless; the PC soak is the VRAM proof.
- Headless repeat click to first order: about 4.1 to 4.4 s with the stage on **and** off. Headless already skips the
  effect warm-up and the settle wait, which are what the stage saves, so headless cannot show the gain.
- A windowed run on the cloud software renderer (lavapipe) was too slow to reach the first order in 300 s. The windowed
  path is unverified until the PC runs it.

## Honest expectation for the PC

From the 3010 PC numbers (repeat battle about 9 s): the stage removes the effect warm-up (about 1.5 s), most of the
settle wait (0.5 s down to a few frames) and the scene build (about 0.1 s). With PR 3049's death-cut cache, a repeat is
likely around 3.5 s, **still over the 2.0 s target**. What remains is ship prep (`prepare_hulls`, about 4.2 s on the PC
before 3049) and about 1.2 s from cover drop to first order, which is the game's opening beat, not loading. Getting under
2.0 s needs ship view reuse across battles (a follow-up job) and a ruling on the opening beat. If the PC confirms that,
this run is a valid abandon result per the issue, or a partial keep with the follow-up filed.

## PC jobs for the Board

1. `tools\pc\jobs\OPUS3055_STAGE_CLOCK.bat <head>`, GPU solo: the 3010 launches twice in one build, stage off
   (`loadclock_nostage`) then on (`loadclock_stage`), each with `summary.md`, then a `quick:10` soak with pictures of
   battle 1 and battle 4 at camera 170 and 26 (`soak_b1_c26.png`, `soak_b4_c26.png`). `stage_soak_report.js` writes
   `soak.md` and fails the job unless all ten battles finished on one stage with the last row after the final return
   (Artoo on PR 3079); nodes, orphans, stager keys, RAM and VRAM per battle are measurements in that file.
2. `tools\pc\jobs\OPUS3055_EXE.bat <head>`: the usual export, check and bot smoke through `g2_export.bat` with
   `G2_EXPORT_TO`, into `build\export-3055-<first 8 of the commit>` (never `build\export`), then two Quick battles back
   to back on that exe with the load clock (`exe\exe.md`). About 7 GB, rebuildable.

Pass for the issue: stage repeat click to first order under 2.0 s, soak flat, battle 4 pictures match battle 1.

## For graphics jobs 3061 to 3069

The first-draw stager (`render/stage_in.gd`) is kept too; `prune_freed()` drops its keys of freed objects at each reset.
Effects code that keeps state across a battle must clear it in `fx.reset_encounter()` (godot/fx/fx.gd) or add the key to
`ENCOUNTER_STATE`; anything made once per stage belongs in `setup()` and is kept. New battle.gd script variables are reset
from the snapshot automatically; list one in `STAGE_KEEP` only if it must survive between battles.
