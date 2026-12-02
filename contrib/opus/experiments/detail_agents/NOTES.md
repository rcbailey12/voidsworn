# Per-detail agents on the Sunward kit: the pilot (issue 2437, R486)

Lead: one Opus worker thread (cloud), Nov 30 2026. Cloud Blender only (pip bpy 4.5.4, Cycles CPU). Nothing exported,
published or rebaked; no PC job. Branch opus/issue-2437 on main 8b036779.

**Stage of every picture:** cloud direction check, blockout materials (the sheet's flat materials, not the Sunward paint stack,
not the game light, not in the game). The paint stack, the PC bake and the look bench come after review (the Board queues them).

## What ran

| Family | Agent | Result | Where |
|---|---|---|---|
| Guns and turrets | 1 run | merged | guns/ |
| Engines and exhaust bells | 1 run | merged | engines/ |
| Windows and running lights | 1 run | merged | windows/ |
| Hull fittings and silhouette (the spires) | 1 run plus 1 lead review round | merged | fittings/ |
| Seams and panel lines | 1 partial run | paused by the Board, kept as a patch | paused/ |
| Insides at breaks | 1 partial run | paused by the Board, kept as a patch | paused/ |
| Wreck pieces | 1 partial run | paused by the Board, kept as a patch | paused/ |
| Combined pass | lead | below | combined/ |

Board update Nov 30 15:00 UTC (issue body, plan section 13): agents 4 to 6 wait for Wave 0 item 5 (destruct v2) and the 11.6
proof slice, and no two jobs edit one kit file at once. The three running agents were stopped and their first rounds saved as
patches. Guns, engines and windows ran in separate worktrees on disjoint functions of parts.py and were merged one at a time by
the lead; the fittings agent ran alone on the file after them. Later pilots should run detail agents on parts.py in turn (or
split the file first), as section 13 says.

Cost: 4 finished agent runs, 3 partial runs, 1 lead run, 1 lead review round (the spire crowns).

## What each family gained (detail in each folder's NOTES.md)

- **Guns:** grooved heat jackets, barrels stepping down to flared muzzles, bores up to 3.2 calibres deep with the ember at the
  back, a proper casemate port collar and mantlet flange; the lance's floating rivets and stray ribs fixed. Still weak: from
  the bow quarter the casemate is a stack of round shapes; bores read grey until the paint darkens them.
- **Engines:** the biggest gain. The bells were a flat orange dish with a white disc; now a dark lip, ribbed ember lining,
  throat collar and a stepped plug that glows hottest. Thrusters are forged nozzles.
- **Windows:** slits read as deep armoured vision slits behind a bar and a half-raised shutter; lamps are domed frost lenses
  under a cowl; hatches and lift heads are dogged forged doors. The bar dims each slit by about a third: drop it (one line) if
  the galleries read too dim in the game.
- **Spires:** forged posts, crisp fins with dark gaps, a bolted root and a coursed cap with an ember crown. The blade and raked
  spires now show the cap's designed sweep from the side (3.9 percent of side pixels; outline from above and every box
  unchanged). The lead's review round widened the crown so the burning tops are as large and bright as before (R360).

## Combined pass (Vigil V16_37 and Harrow V15_37)

- Every Sunward sheet builds with the fit check all zeros and weapon match PASS: S10, S11, S8, S9, S9O, SF3, SB4.
- **Camera 170:** no visible change. The ship is about 100 px long; the new detail is under a pixel, the spire crowns,
  frost points and slit glints read as before. This matches the 2418 lesson: close detail pays at the close cameras.
- **Camera 26:** small gain: deeper engines, lit spire crowns, crisp frost points and gun barrels.
- **Close views:** clear gains on engines, spires and windows; modest on guns.
- Pictures: combined/ (camera 170 true pixels and 2x, before over after; camera 26 before and after side by side).

## Triangles (outside, before main 8b036779, after this branch at 0d731ef5)

| Part | V16_37 (S10) | V15_37 (S11) |
|---|---|---|
| engine | 9,416 to 12,608 | 9,416 to 12,608 |
| thruster | 1,264 to 1,840 | 1,264 to 1,840 |
| gun and lance | 17,432 to 22,512 | 4,168 to 4,664 |
| slit, lamp, hatch, lift head | 7,576 to 10,094 | 4,680 to 6,318 |
| radiator | 3,900 to 5,072 | 2,612 to 3,656 |
| whole outside | 80,668 to 93,356 (+15.7%) | 48,256 to 55,202 (+14.4%) |

The rows above were measured at 0d731ef5. The pinned whole-outside totals now: S10 93,308 and S11 53,714 at 256d57b6 (main
770659fe merged, the torpedo casemate of guns round 4); S10 93,308 and S11 53,762 after guns round 5b (bores sized for the
drawn torpedo with its pulse capped at 1.12, guns/NOTES.md).

Insides unchanged. The battle-camera cost is not measured here: these are Blender triangle counts and pictures, not which
Godot import LODs draw or what they cost (Artoo on PR 2446). The PC bake and the installed scene gate measure it (RECIPE.md);
issue 2411's triangle report and diet should read these numbers when it reaches the Sunward kit.

## For the Board

1. Review and merge; then the Sunward PC bake on the V2 stack (R487) and a look bench pair at cameras 170, 60 and 26 for V16_37.
2. Check one painted bell and one painted slit in that bake: the new lip band, ribs and shutter sit outside the stack's glow
   zones on purpose (they stay dark iron).
3. Seams, insides and wrecks resume from paused/ when Wave 0 item 5 and the 11.6 proof slice land. The insides and wrecks
   patches need a hook in build_sheets/interior_kit.py (fixture-hashed, so that PR rebakes the A16 fixture) and a triangle trim.
4. Tools for the next faction pilot: tools/README.md (dbuild, which now fails on any nonzero or missing fit count or a failed
   weapon match before it saves (fitgate.py, fitgate_selftest.py; Artoo on PR 2446), drender with guns, engines, windows, fittings, seams, insides,
   wrecks and game views, pair).
