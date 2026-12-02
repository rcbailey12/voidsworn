# Seams family (issue 2437, R486): forged plating, seams, rivets, heat louvres

Scope: tools/blender/kits/voidsworn/parts.py only, functions `_stud`, `plate_slab`, `forged_plates`, `panels`, `vent`
(`_ring_studs` and `_x_studs` gain through `_stud`). Base: main dc8a73e7. Stage: cloud direction check, blockout materials.

## What was wrong (before pictures)
- Plates read as separate raised tiles with wide gaps: the old slab sloped in by 1.6 times its thickness on every side, so
  the top face was small and the seam looked 4 to 5 times wider than the real gap (a pillow, not forged plate).
- Rivets were big four-sided teeth (0.026 on S10's 0.3 plates) and cost more triangles than the plates themselves
  (S10: rivets 18,864 against plates 15,048).
- The rivet line jumped between the two long edges plate by plate (the "longest edge" pick was a float coin toss), so the
  lines never ran along a course.
- Plate material was picked per plate with a 15 percent random pick: a checker of siron and siron2 that turns to grain far off.
- The reinforcing step was an inset box in the plate's middle: it read as a tray.
- The heat louvre: the 0.05 frame on a 0.16 or 0.22 tall louvre ate the opening, the slats were thicker than their pitch
  (a solid block), and the ember back plate was as wide as the frame, so on the raised cheek housing it showed as a lit
  orange edge on the outside.

## What changed, function by function
- `_stud`: no base face (it lies on the face it is driven into and is never seen): 4 triangles, not 6. The head stands half
  its radius high, not 0.7: a domed rivet, not a tooth. Every part that uses studs (guns, engines, hatches, slits, spires)
  drops a third of its stud triangles with no visible change.
- `plate_slab`: new keywords, defaults unchanged (kit.py's plates and patch build exactly as before):
  `edge=` the crisp forged edge (straight walls up to a narrow chamfer of that width, so the seam is a narrow dark trench and
  the lit edge is one thin line); `bottom=False` drops the hidden underside; `redge=` names the edge the rivet line follows.
- `forged_plates`: plates use the crisp edge (EDGE 0.012 times unit, capped by the plate size and thickness) and no underside;
  seam gap 0.75 of the old (SEAM), so plates read as one plated skin with crisp seams; the rivet line always runs along the
  plate's long edge on the same side (edge 0 when the plate is longer along the course), so every longitudinal seam carries one
  ordered rivet line; rivet radius capped at 6.5 percent of the plate's short side (S10 0.026 to about 0.017; S8's 0.48
  plates unchanged; the craft already pass small rr); material follows the course (row) with every seventh plate in the other
  iron, an ordered rhythm instead of a checker; the reinforcing step is now a strap down the plate's long axis, 26 percent
  wide, nearly full length, on the side away from the rivet line. Signature, defaults and return value unchanged.
- `panels`: the chamfer is steeper (0.45 of the height, 12 percent of the plate, was 0.8 and 20 percent): forged edge.
- `vent`: frame width held to 16 percent of the louvre's height and width; slats thinner than half their pitch, rising from
  0.2 to 0.62 of the depth (tops well down inside the frame); the ember floor sits inside the frame walls and no lower than the
  frame. It now reads as slanted louvre blades over an ember-lit recess. Same outer size, slat count and signature.

## Triangles (outside, dbuild)
Family's own (plates + rivets), before to after:

| sheet | plates | rivets | family total | ship outside |
|---|---|---|---|---|
| voidsworn_S10 | 15,048 to 22,224 | 18,864 to 12,396 | 33,912 to 34,620 (+2.1%) | 80,668 to 79,676 (-992) |
| voidsworn_S11 | 6,080 to 8,944 | 7,680 to 5,012 | 13,760 to 13,956 (+1.4%) | 48,256 to 47,228 |
| voidsworn_S8 | 17,312 to 25,810 | 21,846 to 14,408 | 39,158 to 40,218 (+2.7%) | 100,822 to 99,554 |
| voidsworn_S9 | 6,236 to 9,232 | 7,842 to 5,156 | 14,078 to 14,388 (+2.2%) | 43,798 to 42,952 |
| voidsworn_SF3 | 4,784 to 7,222 | 6,114 to 4,064 | 10,898 to 11,286 (+3.6%) | 18,910 to 19,238 |
| voidsworn_SB4 | 5,500 to 8,522 | 7,044 to 4,876 | 12,544 to 13,398 (+6.8%) | 20,516 to 21,258 |

S10 by kind: hull +708 (38,752 to 39,460); engine -672, gun -352, radiator -424, hatch -128, spinal -72, slit -56 (the
cheaper stud); vent unchanged (2,328). The capital ships end lighter than before; the two craft gain a few hundred.

## Fit and weapons (dbuild, after)
All six: fit all zeros (CLASH, MOUNT, ARC, SENSOR, SWEEP, EXHAUST, EXIT, LANE 0) and weapon match PASS: voidsworn_S10,
voidsworn_S11, voidsworn_S8, voidsworn_S9, voidsworn_SF3, voidsworn_SB4. One round tripped CLASH 2 (the S10 cheek louvres'
slats rooted at 0.15 of the depth sat inside the cheek housing); the slat root is back at 0.2.

## Rounds and status
PAUSED by the Board (work in progress). 3 builds and 2 render rounds on S10 at samples 12 (plus the base) were done and looked
at; the final samples 16 renders (S10 and S11 seams, S10 game views) and the before/after pairs were stopped before they ran, so
this folder holds no pictures. Round pictures (not kept in the repo): /home/user/work/seams/r0 (base, seams and game),
r1 and r2 (after). What they showed: crisp plates in ordered rows with narrow dark seams, one rivet line per course, straps
reading as reinforcing strips, and the louvre reading as slats over an ember recess; the game camera 26 and 170 views were seen
for the base only.

## Views
drender.py's seams family held no louvre close, so I added one view, `vent_close` (the first port louvre, from 60 degrees
round and 50 up). The change is in drender_vent_view.patch here (the tools folder is not tracked); the before vent_close was
rendered from the same base build with the same tool, so the pair is like for like.

## Still weak, and for the combined pass
- The deck strips either side of the dorsal ridge on S10 carry no plates: the sheet's keep-outs round the ridge brackets clear
  them (a sheet and keep-out matter, not this kit). The battle camera sees that strip most.
- At camera 170 the plating is under a pixel; what reads there is the tone of the courses. At camera 26 the seams show as
  one pixel lines.
- The ember in the louvres is dim in this light rig (material `ember`, not changed here).
- `_stud` is shared by the guns, engines, windows and spires families: their stud triangles drop by a third and the heads are a
  little lower. Check their pictures in the combined pass with this change in.
- Rivet heads stay worked bright iron (`sworn`, set by the sheets); they are now smaller, so they no longer sparkle.
