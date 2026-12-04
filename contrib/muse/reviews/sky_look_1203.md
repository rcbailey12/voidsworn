# Issue 2854 chaired deep dive: why the Hollow Sun reads flat and the galaxy reads like a sticker

Outside look for sky run 16, chaired by Rey. Sources: branch codex/issue-2662 at cf557848 (PR 2746 head), files godot/world/sky/hollow_sun_shader.gd and godot/world/world_sky.gd, and the one committed picture on that branch, docs/shots/issue-2662-codex/sky_hs3_ray_ab.png.

Seats: blind Rey leg (written before any external leg ran) and a full Hydrogen leg (Gemini, Flash seat). Grok staged all six code parts and hit its free-tier limit on the SUBMIT message, so its seat is empty with the pack preserved in its chat. DeepSeek and Qwen were both limit-blocked at launch and their seats are empty. Ryan ruled on Dec 3, 2026 to ship on the two legs in hand.

Evidence limits, stated once: the only committed picture is a CPU ray A/B sheet (run 14 left, run 15 candidate right), not a game capture; the in-game run 14 sheets are not on the branch. The disc texture (hs_disc_tex) and preview_veil source were not in the pack, so claims that depend on them are flagged where they appear. Both A/B panels show the same thing Ryan described: a smooth orange radial gradient, no filament or lane structure anywhere, and the photon ring reading as a thin orange circle drawn around the shadow.

## What Ryan named

1. The Hollow Sun is "too even and doesn't look super detailed still, especially around the rings and middle."
2. The galaxy "looks oddly small still. Just like a sticker," and in his earlier note he wants it smaller in the frame but blended into gas and dust, not a pasted image, with the Sun and galaxy on different sides of the sky and the layout varied per battle.

## Diagnosis in one paragraph

Both legs converge on the same mechanism for the Sun: the disc's colour is a one-dimensional radial ramp (hs_blackbody_color driven by temp_u, which is radius plus perturbations of 0.10, 0.12 and 0.09), the texture modulates density only, the grazing term inflates the texture footprint up to five times on the front disc so textureLod picks coarse mips exactly where the disc fills the screen, and the HDR shoulder plus the radial falloff flatten what contrast survives. The photon ring is a pure function of radial distance with no azimuthal structure, so it reads as an outline. For the galaxy, the plate's edge is baked into its texture alpha, the background behind it is attenuated by at most about 8 percent (the composite darkens col by 0.16 times gal_alpha, and gal_alpha caps at 0.50), foreground stars are cut to roughly a quarter density inside the rim, and the gas tint that is supposed to blend it is exactly zero in dark sky. A fixed-brightness object with a clean elliptical edge, weak occlusion and a star-density cliff at its rim is a sticker by construction.

## Ranked changes for sky run 16

Ranked by look gained per effort. GPU costs are for the cone-culled sky paths on an RTX 5080; nothing below touches the full-screen path.

### The Sun

**1. Give the disc texture local colour and real density contrast.**
Where: hollow_sun_shader.gd, hs_eval_disc_sample (temp_u, streak, clump, dust_cut).
Change: raise the texture's weight in temp_u so knots carry colour, not just density: the fil term from 0.10 toward 0.30, lane from 0.12 toward 0.25, micro from 0.09 toward 0.20. Widen the density ranges at disc_quality 2 (streak floor 0.34 down toward 0.18, fil weight 1.18 up toward 1.45) and deepen dust_cut so lanes carve real gaps (lane factor 0.56 toward 0.85, applied through a smoothstep on lane so gaps have soft edges). Add one finer texture octave whose amplitude rises as the footprint shrinks, so close views gain detail instead of hitting the same soft scale.
Why: this is the direct fix for "too even." Right now every point at one radius is nearly the same colour, so the eye gets a gradient with mottled brightness. Colour that varies locally is what reads as detail.
Cost: arithmetic on values already computed, plus one texture tap inside the Sun cone only.

**2. Cap the grazing mip wash.**
Where: hollow_sun_shader.gd, hs_eval_disc_sample (footprint).
Change: replace the divisor max(1.0 - grazing, 0.20) with max(1.0 - grazing * 0.65, 0.45), so the footprint inflates at most about 2.2 times instead of 5 times on the tilted front disc. If shimmer appears, a small negative LOD bias (about -0.5) is the second dial; try the cap alone first.
Why: both legs independently named this term. The front disc is the largest, most-watched part of the Sun and it is currently sampled from the coarsest mips. Getting closer does not help today because the grazing factor does not shrink with screen size.
Cost: none, same two textureLod calls.

**3. Break the photon ring's perfect circle.**
Where: hollow_sun_shader.gd, hs_eval_geodesic and hs_eval_analytic (ring add), hs_photon_ring_profile.
Change: modulate ring intensity azimuthally with the disc filament texture sampled at the ring's own azimuth (the same phi the disc sample uses), in a range like 0.55 to 1.35, so the ring is the brightest part of the disc's own structure instead of an overlay. Secondary: tighten the core width rw from max(px_b * 0.90, B_CRIT * 0.0065) toward max(px_b * 0.55, B_CRIT * 0.0032).
Why: Ryan named "the rings" specifically. A profile that depends only on radial distance, varied only by a smooth Doppler tint, will always read as a drawn circle no matter how thin it is.
Cost: one texture tap inside the Sun cone.

**4. Stop the Doppler ivory overwrite from flooding the approaching side.**
Where: hollow_sun_shader.gd, hs_eval_disc_sample (the mix toward vec3(1.0, 0.98, 0.93) and the temp_u shift).
Change: cap that mix at about 0.55 of its current strength and move its smoothstep window from (1.08, 1.42) to about (1.22, 1.55); soften the temp_u pull from 0.45 * (shift - 1.0) to about 0.30. Keep shift cubed (that is the beaming) and keep the hs_doppler_tint caps at 0.35.
Why: the chair's ruling on a leg disagreement. The blind leg called the Doppler caps gentle, and on the ratio itself that is right (clamped to 1.47 at most). The Hydrogen leg found the real flatness term: on the approaching inner disc the colour is mixed outright toward a uniform off-white, which erases filament colour no matter what items 1 and 2 restore. Fix the overwrite, not the physics caps.
Cost: none.

**5. Relax the HDR shoulder and lift the mid-disc.**
Where: hollow_sun_shader.gd, hs_eval_disc_sample (excess shoulder, radial_lum, outer_edge).
Change: shoulder knee from 1.35 to about 2.0 and coefficient from 0.37 to about 0.22, disc path only. radial_lum from mix(1.30, 0.10, pow(u, 0.54)) toward mix(1.15, 0.22, pow(u, 0.72)), and outer_edge from smoothstep(0.41, 1.0, u) to smoothstep(0.52, 1.0, u).
Why: both legs agree the stacked falloff crushes the mid-disc (u above 0.35) before texture can register, while the shoulder squeezes knot-to-knot contrast in the bright inner disc. Ranked below the structure items because a grade change only pays once there is structure for it to preserve.
Cost: none.

**6. Make the scattered halo respect the disc, and dither the result.**
Where: world_sky.gd hs_scattered_light and the final sky composite.
Change: multiply the scattered-light contribution by one minus the disc's own coverage, so the halo glows around the Sun instead of washing across its face and filling its dark lanes. Add a blue-noise dither term to the final sky colour on the disc path.
Why: blind leg only, but the term is plain in the code: two smooth exponentials of shadow radius laid over the whole cone will flatten any disc under them. The banding point is the same class: huge smooth gradients on an 8-bit target step visibly, and steps read as flat graphic.
Cost: negligible.

**7. TEST FIRST: refine the geodesic march near the photon sphere.**
Where: hollow_sun_shader.gd, hs_eval_geodesic (28 steps, ds = clamp(r * 0.18, 0.09, 2.35)).
Change proposed by the Hydrogen leg: 36 steps and ds = clamp(r * 0.13, 0.06, 2.2), on the argument that coarse steps smear the radial mapping on the lensed arches.
Chair's call: plausible and cheap (about 0.03 to 0.06 ms inside the cone), but neither leg could verify step smearing from the one committed sheet, and items 1 to 5 already explain the flat look in full. A/B it on the ray sheet before adopting; do not bundle it into run 16 blind.

### The galaxy

**8. Restore the full foreground star field across the plate.**
Where: world_sky.gd, sky() (gal_star_trans and the near_gas star re-add).
Change: draw the star layers at full density across the galaxy, dimmed only by the plate's own dust (use the plate alpha's dust component, not the whole alpha), instead of masking by 1.0 - gal_alpha and re-adding only 0.24 + 0.12 * embedded of them in front.
Why: the star-density cliff at the rim is a readable boundary, and a boundary is what makes a sticker. A real distant galaxy sits behind the full foreground star field.
Cost: none, the star layers are already computed.

**9. Give the plate real extinction.**
Where: world_sky.gd, sky() (the gal_alpha composite line).
Change: raise the background attenuation behind the plate from 0.16 * gal_alpha (at most about 8 percent, since gal_alpha caps at 0.50) to a dust-driven term reaching about 0.5 where the plate's alpha says dust is dense, and let the plate's dark lanes darken gal_col itself rather than letting the unattenuated background shine through them.
Why: the Hydrogen leg's arithmetic, verified against the code at the chair. At 8 percent maximum occlusion the galaxy cannot sit in the sky; it floats in front of it like a translucent decal. This is the single most sticker-causing number in the composite.
Cost: none.

**10. Break the baked elliptical edge and put real dust in front.**
Where: world_sky.gd, sky() (guv sampling, veil mask, preview_veil inputs).
Change: two halves. (a) Warp guv at the rim with the gas-detail noise family (gas_vn3), scaled by distance from plate centre, and modulate gal_alpha by multi-scale wisps of the same noise so the outer arms fray instead of ending on an ellipse. (b) Add lane-shaped foreground dust over the plate from the same noise family, seeded independently of gal_dir, and multiply the veil mask by that noise too, so the veil stops being a circular bullseye centred on the galaxy.
Why: both legs, from opposite sides. The blind leg: the sky's own dust lanes never cross the plate, and the only foreground is a radial gradient. The Hydrogen leg: an unperturbed planar guv gives an artificially clean oval silhouette. One noise family doing both jobs is what makes the galaxy and the sky read as one medium.
Cost: a few noise evaluations inside the galaxy cone only (under half a percent of the sky sphere).

**11. Fix the readable footprint with luminance, not size.**
Where: world_sky.gd, sky() (gal_col) and the plate asset when it is next baked.
Change: lift the mid-arm luminance curve, pow(gs.rgb, vec3(0.78)) with gal_gain from 1.22 to about 1.38, so the spiral arms read across the plate instead of only the small bright core showing. When the plate is next baked, bake it in two components: a compact bright core plus a wide, very faint extended halo with no baked elliptical rim, letting the local gas and dust (items 9 and 10) supply the edge.
Why: both legs agree the diagnosis: the plate is 15.6 to 17.6 degrees wide but the bright readable part is far smaller, which is why it reads "oddly small." The chair rules against the Hydrogen leg's proposal to shrink the plate to 11.5 to 14.5 degrees: Ryan's "smaller in the frame" was about the pasted look, and shrinking the box while the brightness stays concentrated in the core makes the small reading worse. Grow the readable part; do not shrink the plate.
Cost: none in shader; the two-component plate is a texture rebake.

**12. Vary the layout per battle.**
Where: world_sky.gd, place_landmarks.
Change: widen the placement windows: Sun azimuth offset from randf_range(117.0, 123.0) to about (105.0, 145.0) and elevation from (-7.0, -5.0) to about (-9.0, 4.0); galaxy offset the same range on the opposite side, elevation from (-6.0, -4.0) to about (-10.0, 8.0) chosen independently; gal_roll from (-28.0, 28.0) to about (-55.0, 55.0). Keep MIN_HERO_SEPARATION and the board-edge safety the current bands encode.
Why: Ryan asked for layout varied per battle. Today both heroes sit on nearly the same narrow horizontal strip at a near-fixed relative angle in every battle, so the composition reads formulaic even when each asset improves.
Cost: none at runtime; placement runs once per battle on CPU.

## Raised but not adopted

- Moving r_isco from 1.85 toward 2.35 for a darker gap between the inner disc and the ring (Hydrogen leg). That changes the Sun's silhouette, which Ryan has been approving run by run; it is not a flatness fix. It stays a Board and Ryan call, not a run 16 recommendation.
- Azimuthal texture tiling (orbit times 3 and times 6) to raise filament frequency (Hydrogen leg). Mechanically sound and wrap-safe, but it rescales the authored texture's features; try it as an A/B on the ray sheet after item 1 lands, and adopt only if the sheet shows the current single wrap is the binding limit. The texture itself was not in the pack, so this cannot be settled from code alone.

## What would confirm the fixes

Run 16 should be judged on the same CPU ray A/B sheet plus one in-game capture committed to the branch this time. The sheet should show: filament structure with local colour differences across the whole disc width, dark lanes that stay dark, a photon ring whose brightness varies around its circumference, and a galaxy whose arms read across most of its plate with foreground stars and dust lanes crossing it. If the disc still reads even after items 1 and 2, the texture itself is the limit and the tiling A/B in the not-adopted section becomes the next step.
