# Insides detail agent (issue 2437, R486): work in progress, paused by the Board

Stopped mid round 1 on the Board's word. No after pictures were finished. Builds used: 3 of voidsworn_S10 (fit all zeros,
weapon match PASS on each). Renders: 1 before round (r0, generic pass only); the round 1 render was stopped part way.

## What was tried (one line per change)
- New tools/blender/kits/voidsworn/insides.py, dress(K, D), called by the interior_kit.py issue 2437 hook; interior_kit.py untouched.
- Seam rule: every machine piece is tested against each transverse break's seam path (x at the piece's heights) and each long break's height; a straddling machine is dropped (0 dropped on S10). Structure (gratings, rails, pipes, ducts) may cross.
- Gun galleries: iron floor grating, overhead shell rail on hangers, ember lamps; behind each casemate (from K.fitdata, mount casemate) a breech drum on recoil slides and a carriage, a hand training wheel, a caged shell hoist with a shell in it, a three-shelf shell rack.
- Shell rooms (magazine rooms named shell or flak): the generic single long tube (read as one red pipe) is removed and replaced by rack bays on alternate walls, two tiers of three shells, a walk grating, lamps. Torpedo and bomb magazines keep the generic bodies.
- Reactor: cradle saddles, an ember firebox ring of eight glowing ports in collars, two heat take-off risers with ember bands, side catwalks with rails.
- Heat ducts: a flanged, ember-banded duct from the plenum or core up to under each radiator spire root (K.features kind radiator), joined by a header.
- Crew rooms: mess tables and benches, lamps, three-high berth frames at the room ends.
- Bridge rooms: hand plotting table with an ember plot face, voice pipes; the command deck also gets a periscope column.
- Machinery rooms: deckhead pipe runs with flanges and valve wheels, lamps. Engine room: grating and lamps.
- drender.py insides(): added a plan cut at the gun deck's height (cutaway.py cuts at the bounding box middle, above the deck on a spired hull, so the "before" plan shows only the top deck's outside) and a gallery cut along the starboard gallery's inboard wall (centreline room shells hide the galleries in every cutaway.py view). Not yet seen rendered.

## What was seen
- Before (r0): section and close show only room shells and generic consoles; galleries hidden; the plan view fails as noted.
- Triangles, S10 inside: before 24040, round 1 build 37380 (+13340, +55 percent): magazine +5440, frame +2736, machinery +2644, deck +1908, ember +432, crew +180. Over the +35 percent ceiling; the next step was to thin shells and gratings and check what D.piece drops (machines kept only 512, room drops 173, so some pieces miss their room boxes).
- First draft was +67k triangles (shell racks far too dense); cut down twice.

## Still to do when resumed
- Render round 1, judge, fix dropped pieces, trim to the budget; build all six sheets (S11, S8, S9, SF3, SB4 untested with this file); finals and pairs.
