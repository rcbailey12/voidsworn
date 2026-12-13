Verdict: FIX FIRST (commit `4189a310`, PR #3845, kit diff `890e05ce`)

Stage: paint proofs, not installed (`GL1` 2048 x4, `GS1` 4096 x4; fetched from `4189a310:contrib/opus/tools/issue3836/` into `%TEMP%\look3836` and removed after review). Failure crops (`<= 720 px` tall, native 1:1): [crop_1_gl1_pearl_mottle.png](look_3836_pearl_r1/crop_1_gl1_pearl_mottle.png), [crop_2_gl1_close_blotch.png](look_3836_pearl_r1/crop_2_gl1_close_blotch.png), [crop_3_gs1_close_frost_flecks.png](look_3836_pearl_r1/crop_3_gs1_close_frost_flecks.png), [crop_4_gs1_wide_bands_mottle.png](look_3836_pearl_r1/crop_4_gs1_wide_bands_mottle.png).

1. **Blown glass / drawn cane read (wide and close): FAIL.** In `3836_GL1_wide_before_after.jpg` and `3836_GL1_close_before_after.jpg`, `SATIN_GRAIN['ripple_tone'] = 1.0` feeds unstretched isotropic 3D Perlin noise (`cells_per_length() * 0.32`) across the full `NACRE['deep']` to `NACRE['bright']` range, turning the smooth warm pearl into cloudy grey-mauve blotches across GL1's dorsal ribbons, shadowed flanks, and close-up ribbon crowns (dorsal pearl `std` rises from `13.3` to `15.5`, pixel shifts `p5..p95` of `-17.3..+13.0` sRGB; [crop_1_gl1_pearl_mottle.png](look_3836_pearl_r1/crop_1_gl1_pearl_mottle.png), [crop_2_gl1_close_blotch.png](look_3836_pearl_r1/crop_2_gl1_close_blotch.png)). In `3836_GS1_wide_before_after.jpg` and `3836_GS1_close_before_after.jpg`, the same isotropic blotches combine with `etch_tone = 0.60` to print dark transverse stripes every 4% of ship length right across the spiralling ribbons ([crop_4_gs1_wide_bands_mottle.png](look_3836_pearl_r1/crop_4_gs1_wide_bands_mottle.png)). Both wide and close, the pearl shifts away from clean drawn-cane blown glass (R337, R431, R572) toward smudged plaster or tarnished pewter.

2. **GS1 close etched frost bands and the `etch_tone 0.60 -> 0.3` fallback: FAIL (fallback is not the right fix).** In `3836_GS1_close_before_after.jpg`, the etched frost bands across the upper pearl deck read unmistakably as staggered double rows of small dark pinhole flecks (like stitch holes or pitted stone) rather than frosted cut glass ([crop_3_gs1_close_frost_flecks.png](look_3836_pearl_r1/crop_3_gs1_close_frost_flecks.png)). On a pure dorsal pearl patch (`x = 960..1240, y = 95..235`), `890e05ce` pushes local `std` from `6.9` to `12.4` and nearly doubles the deepest dark dips relative to a 9 px local mean (`px < -25` climbs from `42` to `81`, `px < -20` from `153` to `236`). Crucially, the BEFORE half (`8bc5f6eb`, which is effectively `etch_tone = 0.0`) already shows those dotted rows (`153 px` dipping `> 20`, `42 px` dipping `> 25`) because `etching()` bakes diamond-prism pits (`eh`) into the normal map and builds `emask = inb * (1.0 - facet)` as a dotted valley mask around every prism, which `etch_tone` darkens toward mauve-grey `NACRE['deep']` (real frosted glass scatters brighter and milkier, not darker). Cutting `etch_tone` from `0.60` to `0.3` only walks halfway back toward a BEFORE image that is already flecked; the right fix is to set `etch_tone = 0.0` (never darken `emask`), flatten or remove the pitted `eh` prism relief on `G3s` (per R572), and get GL1's narrow-ribbon and part albedo contrast from gentle longitudinal cane-flow streaks aligned along the hull/cane axis rather than isotropic blobs or dark cross-bands.

3. **Other breakage across all 7 Glasswright ships: FAIL.** In `tools/blender/kits/ithar/stack.py` (`890e05ce`), `eh`, `emask`, `line`, and ripple height all multiply by `keep = 1.0 - gw_smooth` so `GP1` (`COMBED = True`, `gw_smooth = 1` everywhere) and `identity.py` trim parts obey R572 ("Smooth combed canes everywhere: no etched pearl dashes, silver lines, ripple or prism etch on canes"), but the new `SATIN_GRAIN['ripple_tone']` block omits `keep` completely and will paint cloudy isotropic blotches onto every smooth combed cane, bridge, and crown of `GP1` on re-bake. On strike craft (`GV2`, `GW4`, `length <= 1.6`), `cells_per_length()` drops from `109.0` to `45.0`, so `rip` (`cells_per_length() * 0.32 = 14.4`) blows the isotropic blotches up 2.4x relative to the craft hull while `ETCH['pitch'] = 0.040` still stamps 25 transverse bands across `CD5`, `GA1`, `GL1`, `GS1`, `GV2`, and `GW4`, and 5 of the 7 affected ships (`CD5`, `GA1`, `GP1`, `GV2`, `GW4`) have no before/after proofs in PR 3845. On `3836_GL1_wide_before_after.jpg` and `3836_GS1_wide_before_after.jpg`, the stained-glass mosaic panes, silver wire filigree, purple optics, drive lenses, and silhouettes are unbroken.

## Ryan's bar

### All visuals

- 1. FAIL: Isotropic Perlin blotches on GL1 and GS1 (`3836_GL1_wide_before_after.jpg`, `3836_GL1_close_before_after.jpg`, `3836_GS1_wide_before_after.jpg`) and darkened pitted frost rows on GS1 (`3836_GS1_close_before_after.jpg`) read as smudged plaster and dotted perforations rather than realistic blown glass (R523).
- 4. PASS: Intact exterior paint proofs only; hull structure and glass cores stay solid with no empty-husk regression (R209).
- 5. PASS: Static intact paint proofs; no combat hit or break-up presentation changed (R186).
- 7. FAIL: Unstretched 3D noise clouds and dark transverse `etch_tone` stripes paint across the sculpted ribbon flow (`3836_GL1_wide_before_after.jpg`, `3836_GS1_wide_before_after.jpg`), and `ripple_tone` ignores `keep` (`1 - gw_smooth`), breaking cohesion with `GP1`'s R572 combed canes (R558).
- 12. FAIL: `rip` uses `cells_per_length() * 0.32`, inflating blotches 2.4x relative to hull length on `GV2` and `GW4` strike craft (`14.4` vs `34.88` on fleet hulls), while `ETCH['pitch'] = 0.040` stamps 25 dark bands per length regardless of ship class (R247).
- 14. FAIL: Close 1:1 views expose cloudy grey-mauve smudges on GL1's ribbon crowns (`3836_GL1_close_before_after.jpg`) and darkened staggered rows of dark flecks across GS1's dorsal pearl (`3836_GS1_close_before_after.jpg`) (R509).

### Ships

- 8. FAIL: Darkening `emask` valleys toward `NACRE['deep']` turns the frost bands into rows of dark pits (`3836_GS1_close_before_after.jpg`) and isotropic noise clouds smudge the ribbons (`3836_GL1_close_before_after.jpg`) instead of crisp fine detail (R549).
- 9. FAIL: The Glasswright faction finish is clean blown glass / drawn cane (R337, R572); cloudy plaster mottling, dark cross-stripes, and the unguarded `ripple_tone` leak onto `GP1`'s `gw_smooth` canes erode that identity (R151).
- 10. PASS: Hull silhouettes and warship proportions on `3836_GL1_wide_before_after.jpg` and `3836_GS1_wide_before_after.jpg` are unchanged (R185).
- 11. PASS: Bow shard mounts (`S1`), ventral torpedo cradle (`T1`), and stern drive lenses (`E1`) keep their alignment and weapon geometry unchanged across all four proofs (R241).

### Effects

n/a

### Sound and screens

n/a
