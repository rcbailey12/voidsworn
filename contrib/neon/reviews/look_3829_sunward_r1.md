# Look review: Issue 3829 Sunward review-bake fixes (r1)

Verdict: FIX FIRST on `e72279c0` (PR 3846, pictures `58f62511`; stage: sheet built, cloud 512 px x4 proxy bakes under studio light, not installed; S11 tubes and S8 barbettes pass, S10 bow blades and the modelled half-sun plaque fail).

1. **S10 (`V16_37`) hooded bow maw and bow blades (`s10_bow_maw_e72279c0.jpg`, `s10_maw_glow_e72279c0.jpg`, compared against the Vigil concept in `S10_ingame_vs_concept.jpg` / `vigil_beauty.webp` and before Colab `f185d7ff`): FIX FIRST.** The mismatched pale silver-grey striped pipe is completely gone, replaced by a dark foundry-bronze ringed throat with recessed bronze focus rings and an ember backplate. However, it still falls short of Ryan's ask to match the concept and hide the cannon: in the concept (`s10_bow_maw_e72279c0.jpg` panel 1; note `docs/ship_pipeline/concepts/V16_37.webp` on main is the older retired hull), the glowing maw sits flush inside the prow cheeks and long triangular blades sweep far forward to shroud it, whereas at `e72279c0` (`s10_bow_maw_e72279c0.jpg` panel 4, `s10_maw_glow_e72279c0.jpg` right) the bronze drum still projects clearly ahead of the blunt nose cap with visible open gaps above and below it and two short beak stubs barely clearing the muzzle. See [voidsworn_S10_bow_blades.png](look_3829_sunward_r1/voidsworn_S10_bow_blades.png).

2. **S11 (`V15_37`) twin bow tubes (`s11_tubes_e72279c0.jpg`): PASS.** The smooth matte-grey clay torpedo block from `f185d7ff` is gone. The casemate flanks now wear riveted iron armour plates and forged bronze strakes matching the deck's scale, the roof carries a stepped chevron armour plate, each tube mouth sits under a riveted curved forged hood, and the bright iron rims are replaced by darker muted bronze lips that blend with the hull under studio light.

3. **S8 (`V1b_r_23`) Sear turrets and barbettes (`s8_barbettes_e72279c0.jpg`): PASS.** Both Sear turrets sit noticeably lower (`0.10` lower) and firmly planted on multi-plate riveted iron barbettes topped by solid forged bronze seat rings, with both background flak turrets seated the same way. Nothing floats, gaps, or reads as stuck on; the tall smooth grey pedestals from `f185d7ff` are cleanly solved.

4. **Half-sun insignia plaque (`insignia_before_e72279c0.jpg`, `insignia_after_e72279c0.jpg`): FIX FIRST.** None of the four pictured ships (`S10`, `S11`, `S9O`, `S8`) shows the flat white half-sun decal anymore (and `tools/blender/kits/voidsworn/stack.py` removes `half-sun crest` from the shared `DECALS` list), so no ship is seen keeping the white decal. However, this item fails on three concrete points: first, `insignia_after_e72279c0.jpg` shows only 4 of the 9 Sunward hulls, leaving `S9`, `SB4`, `SF3`, `V17`, and `V18` completely unpictured; second, the plaque does not sit on a clear deck panel on S8 (it straddles two raised spine rails and its right edge and corner bolt crash straight into the curved black riveted collar and ribbed housing, [voidsworn_S8_insignia_clip.png](look_3829_sunward_r1/voidsworn_S8_insignia_clip.png)) or on S11 (it abuts and clips the raised spine bar on the left and overhangs a bevelled deck seam on the right, [voidsworn_S11_insignia_clip.png](look_3829_sunward_r1/voidsworn_S11_insignia_clip.png)), with a deck rib also entering S10's left edge and S9O overhanging a sloped ridge; third, the four frame bars overlap coplanarly at every corner, leaving stark black corner-cap artifacts on all four pictured plaques.

## Ryan's bar

### All visuals

- 1. FAIL: S10's exposed bronze drum between short bow stubs misses the concept's hooded spearhead jaws, and the modelled half-sun plaque collides with deck rails and collars on S8 and S11 with black overlapping frame corners (R523).
- 4. PASS: S10's bore holds bronze focus rings over an ember backplate and S11's twin mouths sit under riveted hoods with solid interiors, no empty husks or holes (R209).
- 5. PASS: Static rest-pose 512 px cloud proxy stills only; no damage or explosion frames appear in this proof set (R186).
- 7. FAIL: S8's barbettes and S11's casemate read as one forged model, but the half-sun plaque breaks cohesion by straddling spine rails and crashing into the riveted collar on S8, abutting the spine bar and bevel seam on S11, and showing black overlapping frame corners across all four pictured hulls (R558).
- 12. PASS: S11's clad casemate and S8's lowered barbettes fit their hull proportions cleanly; hex-scale verification waits on the installed Godot bench (R247).
- 14. FAIL: Close zoom exposes the S8 and S11 plaque collisions, black frame corners on all four pictured plaques, S10's exposed drum and short bow stubs, and missing visual proof for five of the nine Sunward ships (`S9`, `SB4`, `SF3`, `V17`, `V18`) (R509).

### Ships

- 8. PASS: S11's casemate and S8's barbettes replace smooth clay shapes with cut-in riveted iron plates and bronze trim, and the painted white half-sun stencil is removed (R549).
- 9. PASS: Forged dark iron plating, chevron lames, riveted hoods, and warm bronze fittings remain unmistakably Sunward (R151).
- 10. PASS: All four pictured ships read as space-going void warships rather than wet-navy hulls (R185).
- 11. FAIL: S11's hooded bow tubes and S8's seated Sear and flak turrets pass, but S10's prow lance still protrudes as an exposed drum between short stubs instead of sitting recessed behind the concept's long bow blades as Ryan asked (R241).

### Effects

n/a

### Sound and screens

n/a
