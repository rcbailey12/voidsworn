# Issue 3950: ithar_GS1 sheet contract, 0 skin modifiers

## Cause

`sheet_contract_selftest.py` needs at least one SOLIDIFY modifier in the built scene (`sk` non-empty), each renamed
`shell` to `skin` by `contract._scale_scene`. On a Glasswright hull the only solidify modifiers are the decks that
`kits/ithar/hull.py insides()` makes (`in_deck_*`, `shell`, 0.015 x length).

`interior_kit.dress()` then runs `room_skin_check.tuck_structure()` on every `gw_*` inside part. When any sample of a
part's evaluated mesh (with its 0.002 x length clearance) crosses the inner glass, it bakes the evaluated mesh,
solidify included, into new geometry and calls `ob.modifiers.clear()`.

GS1's deck envelope (`IN_W 0.80`, `IN_H 0.56` of an oval) sits inside two lobes that twist about 77 degrees toward bow
and stern. Measured on main (local Blender 4.5.14, same as Colab):

| deck span | crossing points | worst crossing (incl. clearance) | where |
|---|---|---|---|
| in_deck_-0.3_0 | 9 | 0.036 | x -2.5 to -1.4 (stern twist) |
| in_deck_-0.3_1 | 11 | 0.031 | x 1.3 to 2.3 (bow twist), x -0.36, 0.31 (cleft notch) |
| in_deck_+0.3_0 | 9 | 0.034 | x -2.5 to -1.6 |
| in_deck_+0.3_1 | 9 | 0.028 | x 1.5 to 2.3 |

All four were tucked, so the scene kept 0 solidify modifiers. GL1 passes only because two of its three deck spans per
level fit its oval leaf (its stern-bulb span is tucked the same way).

## Fix (sheet only, R584)

`ithar_GS1.py` passes the kit's existing `insides(..., s=2.0)`. In `insides()` the `s` argument appears only in the
deck width (`half_w * sqrt(1 - zf^2) - 0.06 * s`). Frames, light cores and rooms keep the envelope, and the outside is
untouched. Swept: s 1.6 kept 0 spans, s 2.0 kept 3, s 2.4 kept 3. The lower forward span still meets the cleft's
V notch (y about 0.12, z -0.125), which narrowing cannot clear, and the kit fits it as before.

## Proof

- Contract: `ok the hull thickness is the sheet's, scaled, on 3 skin modifiers`, `PASS the build sheet contract`.
- Before/after review renders (`python THIS_SHEET review`): camera170, top, side, close, underside, bow, stern all
  0 changed pixels. Only `inside` changes (17002 of 819200 px: the narrower deck slabs).
  `3950_GS1_<view>_before_after.jpg` here, made by `compose.py`.
- `git diff origin/main HEAD -- tools/blender/kits/` is empty.
- `stale_bakes.py --pin HEAD main@f0479b18b=<all seven ithar ships>`: REBAKE (1) ithar_GS1; CD5, GA1, GL1, GP1, GV2,
  GW4 CURRENT.
- `preflight.sh ithar_GS1 4096 OUT REPO`: stage 4 build, sheet contract, audit, audit_selftest, stage 5 bake_sheet
  4096 (CPU, 4 samples), detail_check, stage 7 export7, check_export, check_export_selftest. Run at e94c4610:

```
build exit 0
sheet_contract exit 0
ok   the hull thickness is the sheet's, scaled, on 3 skin modifiers
audit exit 0 (stage 4 reads the exit code as the problem count)
audit_selftest exit 0
Cycles device: CPU
bake seconds 236
baked res 4096 parts 4096 samples 4
PASS detail check: normal relief 1.59 deg (floor 0.47), albedo contrast 0.030 (floor 0.020), roughness spread 0.049 (floor 0.010), 122714 texels
export7 exit 0
check_export exit 0
selftest exit 0
PASS I14_23 game export: every required point is there and every hard point passes the mesh checks
PASS the export check fails when it should
PREFLIGHT PASS ithar_GS1
```
