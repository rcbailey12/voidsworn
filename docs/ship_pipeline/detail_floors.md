# Ship surface quality bands (issue 4373)

Stage 5 checks the painted blend. Stage 7 writes new base, normal and ORM maps as PNG.
The installer takes only the maps referenced by the GLB. It accepts both PNG and legacy JPEG
bases, replaces obsolete maps on a format change, and restores the previous set on failed readback.
The separate CPU audit reads the exported GLB and the images its materials use, including legacy JPEGs.

## Stage 5 bands

Minimums alone rewarded noisy paint. A brushed Meridian panel measured 0.093 against a 0.130
contrast floor. Adding grain to the colour, hammering the normal or widening the roughness
spread could help a bake pass even when it made the deck look crusty. A 1024 box resize also
hid native pixel noise. Keep structure in seams, fittings and changes of finish. Leave calm
panels calm.

`tools/recipe/detail_check.py` samples visible exterior area on hull and parts. It excludes
glow, interiors and triangles covered within 3% of ship length. The first three measures use
the 1024 reference bake and weight each texel by the visible area it represents. A repeated part
counts each time it appears. The inclusive bands keep flat mistakes below the low end and
cap excessive relief, contrast and sheen variation at the high end.

| Faction | Normal relief (degrees) | Albedo contrast | Roughness spread | RMS max above 1024 | RMS max through 1024 |
|---|---:|---:|---:|---:|---:|
| Meridian Directorate | .20 to 3 | .075 to .40, see below | .015 to .24 | .030 | .035 |
| Sunward Crusade | .30 to 4 | .060 to .45 | .025 to .25 | .035 | .065 |
| Ashfall Hullbreakers | .30 to 8 | .050 to .50 | .020 to .28 | .040 | .040 |
| Eclipse | .15 to 3 | .025 to .55 | .010 to .24 | .020 | .020 |
| Glasswrights | .12 to 3 | .010 to .35 | .005 to .18 | .020 | .020 |
| Chorus | .50 to 10 | .020 to .40 | .020 to .28 | .030 | .080 |
| Fallback | .20 to 3 | .035 to .40 | .015 to .24 | .030 | .030 |

- Relief is the mean angle from a local average normal. Contrast is the mean absolute difference
  from local luminance divided by mean luminance. Both use a 7 by 7 window. Roughness spread
  is the standard deviation of ORM green.
- Meridian's contrast floor is 60% of roughness spread, clamped to .075 through .10.
  O2 (.1774 spread) needs .10 contrast and O3 (.149) needs .0894. Even at .0778 spread,
  flattened O2's .0477 contrast falls below .075. Brushed alloy at .150 needs .090, so
  .093 passes. Relief does not change the contrast floor.
- Native grain is the root mean square (RMS) of horizontal and vertical neighbour differences
  in ORM green before resize. The old median missed patches, speckle and pits whenever half
  the neighbours matched. Stage 5 rasterizes visible UV triangles at native resolution,
  excludes transparent pixels and erodes the mask by one pixel. Both endpoints must survive.
  Missing interior pairs fail. Fixture masks replace the visible triangles outside Blender.
- The larger image dimension selects the Stage 5 RMS limit for each atlas. The receipt lists
  every atlas under `grain_by_atlas` and shows the worst ratio to its limit in the verdict.
  In 1024 bakes, a texel can span an entire seam. Small-map limits preserve the original C12
  (.0795), S10 (.0626) and O2 (.0346) controls, including O2's colour failure. The separate
  export audit keeps its full limits at every resolution.
- A recipe can raise a floor. Lowering one needs a dated `surface_detail.opt_out` with Ryan's
  words. Its optional `channels` list scopes both limits, with `rough` covering grain too.
  Missing maps still fail. The pilot marker `MEASURED FLOOR MISS:` only applies to measured
  lower misses without an upper miss. Offer and publish still require a passing verdict or
  valid opt-out. The JSON receipt lists `low`, `high`, `floors` and `ceilings`.

## Export audit (M1 calibration)

```text
python tools/recipe/surface_gate.py --report-only V18_51 I8_37 H4_11
python tools/recipe/surface_gate.py --strict path/to/CODE.glb
python tools/recipe/surface_gate.py --fleet --root path/to/ships > fleet.json
python tools/recipe/surface_gate_selftest.py
```

The default root is the installed build under Downloads/voidsworn_test/build/godot/assets/ships.
Fleet mode visits each CODE/CODE.glb, including the two stations. It reports expected and
present counts plus missing codes. Strict mode fails on missing manifest GLBs. For a custom
root, supply a local or explicit fleet manifest to check completeness. JSON goes to stdout and the table
and threshold misses go to stderr. Report mode is the default. Strict mode returns 1 on any miss.
Unreadable inputs return 2. No command edits the assets.

- Each atlas needs at least 50% unique pixel-centre coverage. Adjacent triangles share a half-open
  boundary. Repeating station tiles wrap. Slivers have effective width 2 times UV pixel area divided
  by perimeter below 4 texels. Their share of mapped area must stay at or below 5%. Counts also show
  islands below 16 square texels. Collapsed triangles (UV area at most 1e-12 with positive 3D area)
  may cover at most .1% of the 3D surface. The ship total weights atlases by drawn area.
- Density is the square root of triangle pixel area divided by drawn surface area. Percentiles
  weight exported exterior triangles by drawn area, including zero density for collapsed UVs.
  This estimates visible detail without a camera occlusion pass. At 1440p, 45 degree FOV and c26,
  the median target is 66.9 texels per drawn unit, one texel per screen pixel. Use the local
  manifest_entry.json, installed or repo manifest, or pass `--manifest` with a single entry or
  fleet manifest. The fit uses transformed X bounds, the game's class and hull lengths, size
  curve and two-hex rule. Squadron craft use the game's 0.9 multiplier. The O1_37 station
  uses the large station size of 46 drawn units. A supplied `drawn_length` overrides the fit target. `--size-curve`
  accepts JSON pairs like `[[0,0],[31,32]]`. Standalone models without sizing use GLB units.
- Overlap is the share of occupied pixels sampled at least twice. Allow up to .25% residual
  unapproved overlap. For intentional reuse, pass `--allow-overlap owners.json` with disjoint
  groups of exact node names per ship and atlas. Each pixel needs distinct owners in the same
  group. Self-overlap and outside owners still count. This example takes B21_11 from 17.74%
  total overlap to .21% unapproved while keeping its hull coverage at 53%.

```json
{"B21_11":{"hull":[["B21_11","turret_0_turn","turret_1_turn","turret_2_turn","turret_3_turn","turret_4_turn","turret_5_turn"]]}}
```

- Four-neighbour dilation checks the 1 to 2 and 3 to 16 pixel rings separately. No black fill
  (at most 1/255 in every base channel, ORM red or ORM green) should remain. At most 5% of
  occupied base texels may have sRGB luma below 39. The format check uses image bytes.
- Interior roughness RMS uses horizontal and vertical pairs with both pixels one step inside
  coverage. The limits are .020 polished (Glasswrights and Eclipse), .030 painted (Meridian,
  Chorus and fallback), .035 forged (Sunward) and .040 salvage (Hullbreakers). Override with
  `--material`. A map without interior pairs lacks a noise reading and fails strict mode.
- Hull triangles within 45 degrees of world up supply the deck sample. Tangent-space normal
  tilt from the flat normal must stay within 2 degrees at both RMS and p95. A missing deck
  sample on a hull fails strict mode. Of welded manifold edges, at most 5% may have split normals
  and a turn above 60 degrees. Splits from 5 to 60 degrees are reported as possible facets.

## Historical measurements (Nov 21 2026, original floor verdicts)

HB1's historical 1.44 degrees, .101 contrast and .109 spread clear the current three bands
(the contrast minimum is .075). The table records its original failure. The installed HB1
hull separately fails native grain at .0821 against .035 on the 1024 map.

All numbers come from cloud bakes: stage 5's own bake_sheet.py at 1024 px and 8 samples (pip bpy 4.5.4), measured inside the
blend. Ships that Ryan accepted were baked at the commit of their accepted run, where that run's commit is known. The others
were baked at main (c2c6795e).

The PC's own atlases were tried first and dropped. Matching them to a cloud rebuild's UVs held for the hard-plate ships but
not for the Chorus or Glasswright ones, whose unwraps differ between the two builds (Artoo on PR 1521, second round).

| Ship | Faction | Baked at | normal | albedo | rough | covered | Status in game | Verdict |
|---|---|---|---|---|---|---|---|---|
| S8 Daybreak | Sunward | main | 1.82 | 0.348 | 0.158 | 0.55 | accepted | PASS |
| S9 Warden | Sunward | main | 1.95 | 0.292 | 0.154 | 0.53 | accepted | PASS |
| S10 Vigil | Sunward | main | 1.81 | 0.342 | 0.157 | 0.55 | accepted | PASS |
| S11 Harrow | Sunward | main | 2.10 | 0.290 | 0.152 | 0.53 | accepted | PASS |
| H10 Dominion | Navy | main | 1.71 | 0.174 | 0.175 | 0.55 | accepted | PASS |
| IM5 Iron Mandate | Navy | main | 1.68 | 0.222 | 0.182 | 0.58 | accepted | PASS |
| O2 Convoy | Navy | pin-1413c and main (same) | 1.80 | 0.095 | 0.177 | 0.62 | sent back as clay | FAIL (albedo) |
| O3 Relay | Navy | main | 1.71 | 0.070 | 0.149 | 0.53 | sent back as clay | FAIL (albedo) |
| HB1 bomber | Navy | main | 1.44 | 0.101 | 0.109 | 0.35 | published Nov 21, now in the Navy paint fix with O2 and O3 | FAIL (albedo, rough) |
| A18 Raider | Hullbreakers | main | 1.58 | 0.307 | 0.139 | 0.76 | accepted | PASS |
| A19 Gutship | Hullbreakers | main | 1.62 | 0.304 | 0.146 | 0.78 | accepted | PASS |
| KF1 L fighter | Hullbreakers | 237fd5b2 (pin-1373l) | 7.26 | 0.201 | 0.088 | 0.79 | accepted Nov 21 | PASS |
| E11 | Eclipse | main | 1.11 | 0.502 | 0.139 | 0.57 | in game | PASS |
| CD5 Unfinished | Glasswrights | 6b69276a (published run) | 1.01 | 0.063 | 0.013 | 0.55 | accepted | PASS |
| GV2 fighter | Glasswrights | 84b6e3f4 (pin-1373i) | 0.59 | 0.030 | 0.039 | 0.45 | accepted | PASS |
| GW4 bomber | Glasswrights | 84b6e3f4 (pin-1373i) | 0.68 | 0.048 | 0.039 | 0.29 | accepted | PASS |
| C10 Ninefold Maw | Chorus | de238779 (pc-out-1291c10g) | 7.42 | 0.064 | 0.160 | 0.52 | accepted | PASS |
| C12 Drone-spawn | Chorus | 392b9468 (opus1291c12d) | 7.20 | 0.065 | 0.169 | 0.58 | accepted | PASS |

"covered" is the share of outside triangles left out as covered.

## How the self-test fixtures were made

tools/recipe/test/detail_fixtures/ holds three of these bakes for the standing self-test
(tools/recipe/test/detail_check_selftest.py): O2 at pin-1413c whole, and C12 and S10 each a quarter of their skin (every other
128 px tile both ways). Each fixture holds the blend's baked images at 1024 px, with every texel more than 3 away from the skin
zeroed. The local measures only look 3 texels round each skin texel. Each also holds the
area weight per texel from `skin_texels` (CELL_ATLAS_weight.npz, scaled by the ship's largest texel weight).

contrib/opus/tools/issue1517/blender_proof.sh repeats O2, C12, S10, GV2 and KF1 L inside Blender, plus S10 with one map taken out. It deletes every atlas file
from the job folder first, so the check reads the bake inside the blend, as stage 5 does on the PC.
