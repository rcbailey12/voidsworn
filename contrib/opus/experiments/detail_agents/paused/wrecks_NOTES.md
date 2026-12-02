# Wrecks detail agent (issue 2437, R486): work in progress, paused by the Board

Paused before any finished pictures (Board: waits for Wave 0 item 5 and the section 11.6 proof slice). Nothing here is final.

## Changes (one line each)
- Worktree branch reset to the opus/issue-2437 base (c25c3ede): it was on main 4a6c1c18, which has no joints hook and no detail tools.
- New tools/blender/kits/voidsworn/joints.py, dress(K, D), called by the interior kit's issue 2437 hook; craft under 4 units get nothing (the game never breaks a craft).
- Transverse seams: three armour backing plate layers under the skin, stepped along x and parted at plate seams (zone `armour`), so the cut shows a layered section.
- Transverse seams: a heavy frame ring (deep web plus inner flange) either side of the seam, following the plan path x = f(y) (zone `frame`).
- Transverse seams: I-section stringers on the backing crossing the seam frame to frame; deck beams on both frames and five longitudinal deck girders crossing it at each nearby deck level.
- Transverse seams: pipe bundles and a cable tray in the four section corners with hangers at the frames (zone `machinery`); an ember power trunk with flanged collars and an ember core (zone `core`, the only lit inside role) for the severed glow line.
- Lengthwise seams (belly peel, spire line): stanchions crossing the seam, floor beams above and below, a girder pair along it, armour backing layers on both flanks over the seam height.
- Every piece goes through D.piece (inside the hull and off the skin, so nothing shows through the intact hull) and is skipped if it enters any room box; nothing is a machine.
- drender.py wrecks(): the forward-face view now hides the aft piece (it stood between camera and face, so B-1 showed aft plating, not the break) and adds an aft-face view; before must be re-rendered with this drender to pair like with like.

## What was seen (one build, one render round, voidsworn_S10 only)
- dbuild voidsworn_S10: fit all zeros, weapon match PASS. Inside triangles 24040 -> 33992 (+9952; outside unchanged 78932).
- Kept pieces: backing 115 (76 skipped in rooms), frame 112, flange 56 (28 in rooms), stringer 56, deck girders 85, deck beams 43, lengthwise backing 98, stanchions 92, floors 23, long girders 42, but pipes 4, trunk 4, glow 4, cable 3: most pipe and trunk runs were dropped (by the skin margin or rooms) and need placement work.
- At B-2 the forward frame overlaps the engine room box (ends at -5.9, frame at -5.91) and was mostly dropped; frame offset should adapt to the room gap.
- r1 views (old drender): B-1 face hidden behind the aft piece; B-2 showed the engine room and the bulkhead, the joint ring faint. The improved view was not rendered before the pause.

## Not done
- Other five sheets not built; no S11 or final pictures; no pairs. Combined pass must check: the `core` zone use for the glow against the interior emission budget and the stage 7 room export, and the triangle cost (+41 percent on S10 insides as of now).
