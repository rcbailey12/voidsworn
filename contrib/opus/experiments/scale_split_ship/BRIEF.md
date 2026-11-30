# Scale-split experiment, issue 2418: the brief every agent reads

Ryan (Nov 30 2026) OK'd an experiment after a post on agentic 3D modelling: one agent asked to do a whole object looks fine
from afar but coarse up close; split the work by scale, each agent rendering and re-modelling at its own scale, and every
level gets more detail. This folder tests that on one ship: Sunward V16_37 (the Vigil cruiser, build sheet voidsworn_S10).
The baseline is the single-agent 2410 stack (branch opus/issue-2410 at cc31accc: Ryan's Sunward pick B).

## The seats

| Seat | Scale and camera | Owns (edit only these, in your own sandbox copy) |
|---|---|---|
| form | whole ship, camera 170 | the copy of the build sheet `voidsworn_S10.py`: the hull section table ST, masses (spine, trunk, cheeks, gun deck lips, belly step), plate size and thickness (PL); `forged_plates` layout parameters in parts.py |
| guns | camera 26 and nearer | parts.py `gun`, `_broadside`, `_barrel`, `spinal` (the casemate batteries P1-P4, S1-S4 and the prow lance L1); stack.py BORE_PEAK |
| engines | camera 26 and nearer | parts.py `engine_bell`, `thruster`, `radiator` (bells E1 E2, attitude thrusters Q, radiator spires R1-R5); stack.py ENGINE_GLOW, SPIRE, BELL_PEAK, SPIRE_PEAK |
| windows | camera 26 and nearer | parts.py `slit`, `lamp` (gallery slits G, bridge slits W, running lamps L1p-L7s); stack.py WINDOW_PEAK, FROST_PEAK |
| seams | camera 26 and nearer | parts.py `plate_slab`, `panels`, `_stud`, `_ring_studs`, `_x_studs`, `hatch`, `hatchbox`, `vent` (rivets, bolts, plate bevels and seams, hatches H, hoist head HB1, louvres V and cheek vents C); stack.py LAYERS and the seam, rivet and edge-wear settings |
| markings | camera 26 and nearer | stack.py DECALS, `decal_atlas`, `_digit`, `_SEG` (spine line, deck row numbers, hull number, stencils, frost ticks) |
| art direction | both cameras | one cohesion pass over the merged result: small value changes anywhere, no new parts |

Touch nothing outside your row. If your part needs a change in a shared kit (tools/blender/kits/shared/), or in another seat's
code, write it as a proposal in your report; never apply it.

## Rules every seat keeps

- Work only in your sandbox folder. Never edit the repo's tools/, godot/ or any other live file; never git commit or push.
- Do not move a weapon, engine exit, part position or hard point; do not change gun counts, arcs or which way anything points
  (check_export reads them). Do not move break seams.
- The look is Ryan's Sunward pick B: today's brightness, body iron metal about 0.55, worked iron, edges, bolts and brass about
  0.90. Never rust, never blue light, never a round porthole, never naval shapes (no keel, deck house, mast, railings,
  porthole rows, RULEBOOK 4.1). Spires stay at their R331 heights. Frost-white markings stay under the 6 percent decal cap.
- Parts carry the hull's detail level (RULEBOOK 4.11, 5.6, 5.15): guns have a base, mantlet, breech and muzzle; engines are
  bells with throats and rings; nothing reads as a plain box or flat square.
- The 1517 detail floor stays as it is (detail_check).
- Keep triangle counts sensible: a part may grow, but say by how much in your report.

## Your render loop

Python with Blender: `/home/user/V/bin/python`. Repo: `/home/user/voidsworn`. Tools: `contrib/opus/experiments/scale_split_ship/tools/`.

1. Bake your sandbox (about 2.5 min alone, longer while other seats bake):
   `sh /home/user/voidsworn/contrib/opus/experiments/scale_split_ship/tools/run_variant.sh /home/user/V/bin/python <seat> /home/user/work/<seat> /home/user/runs/<seat>/r<N>`
2. Render your views (about 15 s each):
   `/home/user/V/bin/python /home/user/voidsworn/contrib/opus/experiments/scale_split_ship/tools/cams.py /home/user/runs/<seat>/r<N>/S10.blend /home/user/runs/<seat>/r<N>/cams <seat or view list> [views=extra.json]`
   A seat name renders camera 170, camera 26 and that seat's close views. Add your own close views with a views json
   `{"name": [part prefix or [x, y, z], distance in game units, side (-1 starboard, 1 port, 0 above), pitch from vertical in radians, yaw in radians (+ toward the bow)]}`.
   The recipe frame: +X bow, +Y port, +Z up, the ship about 0.86 long (one unit is 14.5 game units).
3. Look at the pictures (Read the png, or make a contact sheet with `tools/contact.py CAMS_DIR OUT.jpg [names=a,b] [w=640]`).
   The baseline renders of every view are in `/home/user/runs/base/cams/`. Compare against them.
4. Fix only what reads badly at your scale, rebake, look again. Loop until it reads well at your scale; stop when a further
   round would not change what a player sees. Three to five rounds is normal.
5. Run long commands in the background and wait for them; a bake can outlast a two-minute tool timeout.

## Your report (the last message you send)

- What you changed, function by function, and why, in plain words.
- Rounds run, and what each round fixed.
- Triangle or part-count change if you know it.
- Any proposal for a shared kit or another seat.
- The path of your final sandbox folder and your final run folder.
