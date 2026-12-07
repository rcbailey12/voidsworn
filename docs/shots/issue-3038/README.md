# Issue 3038 run 1: battle load, ship prep first

What the hull prep (battle.gd load phase `prepare_hulls`) spends its time on, and what this branch changes. Cloud numbers
are headless Godot 4.7.2 on 4 cloud cores with the PC's built hulls for the quick battle (V14_23, V15_37, V16_37,
C13s_23, C14s_23 copied from `build\godot\assets\ships`; C15s_23 was not copied, so one corsair is a placeholder box).
Headless draws nothing: no pipeline compiles and no effect warm-up (`fx_warmup` runs windowed only), so these are CPU
times. The PC load clock (3010 harness, GPU alone) is the verdict.

## Where prepare_hulls goes (before, headless, `bench/load_3038.gd`, seed 1001, three battles in one process)

| Step | Battle 1 | Battle 2 | Battle 3 |
| --- | --- | --- | --- |
| shields | 0.3 s | 0.8 s | 0.9 s |
| pilot cards | 0.1 s | 0.1 s | 0.1 s |
| surfaces | 0.2 s | 0.1 s | 0.1 s |
| **cuts (waiting on the death-cut workers)** | **14.9 s (cold disk)** | **6.3 s** | **6.6 s** |
| pieces | 0.1 s | 0.0 s | 0.1 s |

The cuts are the death precompute (fx_death `precompute`, a worker per ship) the load cover waits on so a first kill has
its wreck pieces ready (issue 1232). They cost the same in every battle: nothing was kept between battles. Per ship
0.3 to 1.6 s of worker time in the cloud.

## What changed

1. **Session cut store** (fx_death.gd, `_session_cut` / `_remember_session_cut`): a cut made under the load cover is
   kept for the session (24 at most, oldest out first; emptied by `clear_static` at quit). A later battle with the same
   hull, the same ship id (its seeds) and the same settled surfaces takes the kept pieces at once, drawn with its own
   materials. Same pieces, same LOD-free cover cut, so a wreck looks exactly as a fresh cut. A hull settled in a
   different pose (one corsair here bobs differently each battle) misses and cuts as before.
2. **Cuts overlap the effect warm-up** (battle.gd `_warmup`, fx.gd `cut_hold`): the hull prep starts its cut workers,
   then the effect warm-up (`fx_warmup`) and the wreck hulk warm-up run while they work; the finished cuts install their
   pieces after those (new load phase `cut_finish`), still under the cover. Nothing moves past the cover drop. The late
   shader watch starts when the prep ends, as before. Windowed only (headless has no warm-up to overlap).
3. **Shield skin keys kept for the session** (fx_ship.gd): the key read of every hull triangle is skipped for a mesh set
   seen earlier this session (0.34 s of the cloud's shields step).
4. **Step clock**: `[load] prepare_hulls steps: ...` per battle, and `prep_steps_us` in the load clock log.

## After (same bench)

| | Battle 1 | Battle 2 | Battle 3 |
| --- | --- | --- | --- |
| store off (`--no-session-cuts`) load / prepare_hulls | 11.1 / 8.0 s | 8.4 / 7.4 s | 8.4 / 7.4 s |
| this branch load / prepare_hulls | 10.9 / 7.9 s | **2.4 / 1.3 s** | **2.3 / 1.3 s** |
| cuts taken from the session | 0 | 6 of 7 | 6 of 7 |

The first battle in a launch gains only from the overlap, which headless cannot show. On the PC the overlap can hide up
to the effect warm-up's 2.6 s (first battle) of cut time.

Windowed check (lavapipe software Vulkan, `--rendering-driver vulkan` under xvfb): two quick battles in one process go
through `prepare_hulls`, `fx_warmup`, `wreck_hulk_warm`, `cut_finish`, `camera_back` and `settle` to play with no script
error, 6 cuts from the session in battle 2. Lavapipe frames take about a second, so its times say nothing about the PC
(main's own 25 s worker limit times out there too).

## PC proof the Board queues (issue body "Done when")

- LOADCLOCK3038R1: `tools\pc\jobs\OPUS3010_LOAD_CLOCK.bat <before>` then `<after>`, GPU alone, last in queue. Before is
  this branch's merge of PR 3015 into main 2fe5a6c9 (the harness unchanged); after is the branch head. The jsonl adds
  `prep_steps_us` and the stage `cut_finish`.
- BENCH3038: `tools\pc\jobs\bench3009_first_kill.bat <new out> <after> <before>` for the first-kill frame (worst under
  33 ms in all three sessions).
- Look: the same battles before vs after at cams 26 and 170 and two combat moments (a hit and a kill) for Neon.
