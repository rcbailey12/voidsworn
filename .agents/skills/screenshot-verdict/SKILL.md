---
name: screenshot-verdict
description: Use for visual and teaching changes in Embers of the Hollow Sun. Record Battles 1 to 3 on the shared installed build with the player defaults, then use the look bench for fixed-camera comparisons.
---

<!-- Voidsworn override (issue 4227, Shift-Left SL-6, Dec 20 2026). -->
<!-- Fleet roster count is read live from godot/render/hull_table.gd AI_HULLS; do not hard-code a slot count here. -->
<!-- Shoot against the full AI_HULLS roster (ships, craft and objects) on the live manifest, not a frozen number. -->

# Screenshot verdict: record the player path and compare the look bench

The product is the Godot game in `godot/`. Acceptance is Ryan's eye plus automatic checks (FINDINGS R6). RULEBOOK 12.6
makes the player-path recording the acceptance check. The bench (issue 351) compares the same moments and cameras across
revisions (R157).

## Player-path acceptance (R328)

For PRs, wait for green "All checks" and a passed review on the same head before queuing player_path or any
heavy capture. Quick look_bench stills or short clips may run on green before review. Repeat the gates after
each push. The audit remains mandatory for the PRs in RULEBOOK 3.13 (see also 3.12).

1. Run `tools/pc/jobs/player_path.bat` on Ryan's PC with the branch's shared installed build. Use both fresh Sunward runs
   through Battles 1 to 3. The launcher gives each run an isolated profile with the player's default settings and writes the full
   1080p masters and the verified review copies. Export the installed build from a clean commit first.
2. Watch both runs and judge the change in context. Report the moments where it shows up, including what the teaching cards,
   target and danger overlays, cut-ins, and battle log are doing. Include the stamped clip and battle contact sheet for Ryan.
3. Use the bench procedure below for matched cameras and effect timing. Ryan accepts visual and teaching changes from
   the player-path recording.

## Look bench

Queue `tools/pc/jobs/look_bench.bat AFTER BEFORE` with both commit pins. Defaults are newest main and the
accepted baseline (`docs/shots/look_bench/BASELINE.txt`). See `godot/bench/README.md` for the output.

What it draws, on a fixed seed and a frame-locked clock:
- the moments sheet: every row of `godot/bench/look_moments.json` (each weapon on a hull and on a shield, shield hit, low and
  break, every death class, one weapon on every weight, the eight PR 327 looks) at the three real cameras: 170 (the battle
  camera, 1 to 1 pixels), 60 and 26 (the closest the game allows), as 30 frames a second strips;
- the fleet sheet: every AI_HULLS roster slot (ships, craft and objects, read live from `godot/render/hull_table.gd`) at the battle camera at true pixel size over the darkest sky, the brightest sky and a storm map;
- before and after: every still side by side with one difference number (mean absolute difference, 0 to 255 levels).

## Procedure

1. Battle camera first (R157, R160 rule 4): judge at camera 170 at true pixel size before any close-up. 60 and 26 are for detail.
   Never judge on a view closer than 26 (the effects gallery's free camera is a build check only).
2. If the change needs a new moment, add a row to `godot/bench/look_moments.json` in the same pull request (no new capture script).
3. Queue staged captures with gpu_go.txt clearance. Follow RULEBOOK 12.5. Run twice in sequence with distinct,
   unused `LB_HOME` folders under the job's relayed attempt directory (`%OJ_OUT%`), identical pins, rows, settings and fleet, and separate sheet outputs. For each pin
   verify both `commit.txt` files and two fresh `bench_log.txt` render logs. Keep both logs and judge the second
   result. A warm-up or a cache hit does not count. Leave the cache intact.
4. Read `summary.txt`: every still over the tolerance is listed by moment and camera. A change must differ where it is meant to and
   nowhere else. A difference in a moment the change does not touch is a defect (or a new exempt still: say which and why).
5. Look at the sheets yourself: the overview pages first (one key frame per moment at the three cameras), then the strips of every
   moment that differs. List what differs and anything that looks wrong (blocks instead of ships, black squares, pale squares,
   puffs in empty space, vanished dark hulls, burnt-out pale hulls, naval tells, backward guns).
6. Put the before and after sheets for the moments that changed in the pull request (docs/shots/<job>/, JPG at sensible sizes) and
   lead with camera 170. Commit a new baseline (sheets in docs/shots/look_bench/ and the commit in BASELINE.txt) only when the
   Board accepts the change.
7. Show Ryan the sheet: two lines and one image, with your pick.

## Tolerance and exempt stills

The tolerance and the stills that cannot repeat are measured, not guessed: see `docs/shots/look_bench/README.md` (two runs of the
same commit). Wreck physics is frame-locked in the bench (`--fixed-fps 60`, one effect step per drawn frame), so deaths repeat there
even though the game runs them on real time (R118).

## Stops and traps

- Stop on placeholder blocks (issue 281 run 6). Warm slots stage the fleet from `build\godot` and ignore `LB_SHIPS`.
  For an alternate built Godot folder set `LB_SHIPS` only in the private `LB_FRESH=1`, `OJ_SLOTS=0` procedure in
  `docs/playbooks/pc.md` under "GPU queue". Record fleet source and pins for both runs.
- The bench draws no hex grid and no HUD. For the whole battle scene use `godot/bench/scene_gate.tscn -- --still`.
- The bench disables ShipView processing. Stills omit idle sway and station-keeping jets even though gameplay
  uses the FX clock when available. Judge both in a motion-enabled clip.
- Effects that are fine in one renderer can draw black squares on the real GPU (NaN from pow with a negative base or a zero-length
  normalize, spread by bloom): guard shaders with `pow(max(b, 0.0), e)`, a safe normalize and clamped outputs.
- The frozen browser build's tools (closeshot.py, fxshot.py, boardshot.py) are history; the browser rules are retired too (R405).
