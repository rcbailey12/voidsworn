# Windows family (issue 2437, R486): slits, running lights, hatches, lift heads

This is the detail agent for the Sunward Crusade kit. It changed `tools/blender/kits/voidsworn/parts.py` only: `slit`, `lamp`,
`hatch`, `hatchbox`, plus two small private helpers they use (`_wbox`, a 12 triangle box; `_wslab`, an outline pushed across y).
Every part keeps its size, footprint and position. No sheet, kit.py or Godot file is touched. Base: origin/main 8b036779
(merged in).

## What changed, function by function
- `slit` (bridge and gallery slits): now a deep armoured vision slit.
  - The frame is stepped: a chamfered outer frame to 0.82 of the depth, and a raised inner lip round the opening to the full
    depth. The side posts are square, so no frame pieces overlap at the corners.
  - The lit panes sit further back (half the depth), behind main's mullions and one worked-iron armour bar across the
    opening. The bar sits a little above the middle so the lower band keeps its light.
  - Main's flat brow is now an armoured shutter leaf on top. It is half raised and slopes out and down between two hinge
    knuckles. Main's hood on top and the issue 2429 turn are kept.
  - Corner bolts plus a rivet line under the opening; main's sill is kept.
  - `panes=` and the cluster rule (one dark pane in three or more) are unchanged, so every caller (sheets, munitions.py)
    works as before.
- `lamp` (frost-white running points):
  - A crisp domed lens (crown at 1.0 r, was 0.82 r; same 0.55 r base), set in a worked-iron bezel ring.
  - The hood is a low forged cowl round the up-hull side with a short lip. It stays below the lens's crown, so the point
    stays in sight from the battle camera's 34 degrees.
  - Brightness is still set by the paint stack (FROST_PEAK, 0.72 of the 0.8 glow threshold): no halo, never blue.
  - The cowl is a `mount` piece (it rises from the housing pad), because on S11 the lamps sit tight under the lower lip.
- `hatch`: the door is forged in two steps (an outer ring and a raised centre boss). It has a crossed pair of dog bars with a
  hub, and four clamp dogs bite over the rim seam between the studs. It reads as a pressure door, not a disc with one bar.
- `hatchbox` (lift heads): the lid is two leaves on a dark centre seam, with a lifting lug on each. A rivet line runs round
  the lid edge, and two rivets go down each side rib.

## Triangles (outside, family kinds only; before = main 8b036779)
| hull | slit | lamp | hatch | hatchbox | family | change |
|---|---|---|---|---|---|---|
| S10 | 2912 to 3622 | 1344 to 2072 | 3040 to 3952 | 280 to 448 | 7576 to 10094 | +33.2% |
| S11 | 1248 to 1578 | 1152 to 1776 | 2280 to 2964 | none | 4680 to 6318 | +35.0% |

Whole outside: S10 80668 to 83246, S11 48256 to 49894.

## Checks
- dbuild passed on voidsworn_S10, S11, S8, S9, SF3 and SB4: fit check all zeros and weapon match PASS.
- Rounds used:
  - 7 S10 builds and 4 S10 render rounds (samples 12)
  - 3 S11 test builds (to clear an S11 lamp clash, see below)
  - one final build of all six sheets and the final renders (samples 16)

## Pictures (this folder)
- Before is main 8b036779, rendered with the same views from the `/home/user/work/before_main` blends. Each `*_pair.jpg` has
  before on the left and after on the right.
- Views: slits_side, slit_close, lamps_side, lamp_close and hatch_close for S10 and S11; cam170 and cam26 (the game views)
  for S10.
- drender.py: I added two views to the windows family:
  - lamp_close: one running light.
  - hatch_close: the lift head and the hatch nearest to it.

  The old windows views showed the lamps only as 15 px dots and never showed a hatch or a lift head, so the detail could not
  be judged. The changed drender.py is copied here; the before pictures were rendered with it too.

## What still reads weak
- At the battle camera the slits are 1 to 2 px ember dots and the lamps are 1 px frost points. Both still read (at cam26 the
  frost points on the aft facet are the crispest white on the hull). But the armour bar and main's dark pane cut a slit's lit
  area by about a third against main. If the combined pass finds the galleries too dim at cam170, drop the bar (one line in
  `slit`) before touching the paint stack.
- On S10, lamp_close picks a lamp on the lower facet, mostly under the hull's overhang. The cowl and lens show; the camera
  angle is the limit.
- The S11 bridge slit is one narrow pane, so the bar crosses the whole pane. At that size the shutter and frame carry it.

## For the combined pass
- Only these four functions and the two helpers (placed directly above `hatch`) changed.
- The lamp cowl is role `mount` (because of S11's lip). Re-run S11's fit check after merging any agent that changes S11's lip
  or the hull's lower edge.
- The first `/home/user/work/before/` pictures were built from the main checkout's stale working tree (before issue 2429), not
  from main. Use `/home/user/work/before_main/`.
