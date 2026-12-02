# Engines detail family (issue 2437, R486)

Scope: `tools/blender/kits/voidsworn/parts.py` only: `engine_bell`, `thruster`, `craft_drive`, plus two new helpers they call
(`_bell_inside`, `_vane`). No sheet, kit.py, stack.py or godot file touched. No flame modelled: the paint stack still paints the
glow (zones `glow`, `ember`, `embar`) and the game draws the plume. Base: main 8b036779 (merged in).

## What changed, function by function

- `_bell_inside` (new, shared by both bells, R308: every size from the bell radius and lip thickness, so every engine on a
  ship keeps one look scaled to its bell):
  - the first 22 percent of the inner wall is dark scorched iron (`siron2`): the lip and rim stay dark, the glow starts deeper;
  - the ember lining runs from there to the throat, crossed by dark cooling ribs (two on a capital bell, one on a craft) that
    step down into the bell, so the bell reads as a deep funnel of concentric rings, not a flat orange dish;
  - a dark throat collar where the bell narrows, the hot throat disc behind it;
  - the plug is a stepped cone (five rings, four on a craft), still `glow` and hottest, never black, with ember heat rings
    (two, one on a craft) so its cone shape reads instead of a white disc;
  - four thin dark vanes hold the plug in the throat (capital bells only; at craft size they would be noise).
- `engine_bell`: the lip is now a rolled profile (bevelled outer and inner edges, same widest radius r + 1.2 t, so the fit
  radius and exhaust cone are unchanged); a forged riveted lip hoop round the back of the lip, its rivets moved onto it (they
  floated before) at the same radius as the old rivet ring, 32 instead of 40. Drum, bands, collar, struts and stiffener rings
  unchanged.
- `craft_drive`: the same bell inside at craft simplicity (one rib, one plug ring, no vanes, fewer rings). Cowl, recess and
  lip unchanged. Reads bold and simple on SF3 and SB4 (see the craft pictures).
- `thruster` (R244): each nozzle is one forged piece: a foot flange on the block, the barrel, a flared mouth with a rolled
  lip, the bore narrowing to a throat (the lit inner wall shows the depth) and a small ember glint at the bottom (`embar`, the
  guns' bore zone: banked, never a flame). It replaces the plain tube with a black disc.

## What gained
Straight into the bells the old look was a flat orange dish with a white disc. Now: dark lip, a brown-to-ember gradient, two
dark ribs and the collar stepping inward, the plug as a banded cone on vanes. From the three-quarter view the plug sits off
centre behind the rings, so the bell reads deep. Thrusters read as flared nozzles with depth instead of pipe ends.

## Triangles (outside, by kind; before = main 8b036779)

| Sheet | engine before | engine after | change | thruster before | thruster after | change |
|---|---|---|---|---|---|---|
| voidsworn_S10 | 9416 | 12608 | +34% | 1264 | 1840 | +46% |
| voidsworn_S11 | 9416 | 12608 | +34% | 1264 | 1840 | +46% |
| voidsworn_S8 | 12936 | 16128 | +25% | 1264 | 1840 | +46% |
| voidsworn_S9 | 10184 | 13376 | +31% | 1264 | 1840 | +46% |
| voidsworn_SF3 | 2712 | 3632 | +34% | | | |
| voidsworn_SB4 | 5424 | 7264 | +34% | | | |

Family total on S10: 10680 to 14448 (+35%). The thruster is over the ceiling on its own (+144 triangles a thruster, +576 a
ship): the nozzle needs the flange, flare, lip and narrowing bore to read as a throat with depth at 12 sides (R244 "round");
10 sides would bring it to +24% if the combined pass wants it.

## Fit check and weapon match (after, merged on main 8b036779)
All six sheets: CLASH 0, MOUNT 0, ARC 0, SENSOR 0, SWEEP 0, EXHAUST 0, EXIT 0, LANE 0; weapon match PASS
(S10, S11, S8, S9, SF3, SB4). One round on S8 found a CLASH between the two side-by-side bells' lip rivets (the new rivet ring
sat 0.05 t further out); fixed by keeping the old rivet radius.

## Rounds
Builds: 4 rounds on S10 (plus the six-sheet checks twice, once on the old base and once after merging main). Renders: 2
iteration rounds at samples 12 (S10, plus SF3 and SB4 in round 2), then the finals at samples 16 (S10, S11, SF3, SB4).

## Still weak, and what the combined pass must check
- Blockout materials only: the `glow` plug renders near white and the lining flat orange. The real read depends on the paint
  stack's throat drawing (ENGINE_GLOW): the new dark `siron2` lip band, ribs, collar and vanes are outside its glow zones, so
  they stay dark under the stack (intended: the lip stays dark), and the plug rings are `ember`, so they paint as lining.
  Check one painted bell in the next bake.
- The vanes read as small tabs at the three-quarter view; fine at the battle camera, where they vanish.
- The kit README's engine line (tools/blender/kits/voidsworn/README.md) still describes the old inside; outside my file
  scope, so the combined pass may want to add "dark lip band, cooling ribs, throat collar, banded plug on vanes".
- Merge note: `_bell_inside` and `_vane` sit just above `engine_bell`; other families should not collide there.

## Pictures (this folder)
After: `voidsworn_S10_engines_*.jpg`, `voidsworn_S11_engines_*.jpg`, `voidsworn_SF3_engines_*.jpg`,
`voidsworn_SB4_engines_*.jpg`. Pairs: `<code>_engines_<view>_pair.jpg` (left before, right after). Before for S10:
/home/user/work/before_main/views; for S11 and the craft (before_main had not reached S11 yet), rendered here at samples 16
from a build of main 8b036779 (the same parts.py).
