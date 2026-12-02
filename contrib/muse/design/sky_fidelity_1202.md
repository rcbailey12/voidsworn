# Battle sky fidelity: Hollow Sun, galaxy, stars (issue 2648)

Muse design review, second family under R516, chaired by Rey. Pinned to main fc55036322143503ff04f4f6ba60fbd14c77f870. Subject: contrib/codex/plans/sky_r512_design_1201.md as it stands on main, including the Quality bar (R517), and the r3 concept sheets in docs/shots/issue-2535-codex/.

Legs: blind Rey (written from the pack before any Neon file for this job), DeepSeek (DeepThink on, Search off), Qwen (Qwen4-Max, Thinking on), Hydrogen for the Flash seat (Ryan's Nov 29 2026 ruling). Grok seat EMPTY: the free tier limit stopped its leg at part 3 of 5 with no answer produced; the chat is preserved and the seat is recorded, not substituted. All four returned legs and the chair agree on the headline calls below; splits are named where they exist.

## Verdict

The design's composition is settled (R512, R517) and this review does not reopen it. The fidelity gap Ryan flagged is a technique problem, not a painting problem: the Sun is radially structured and symmetric, which is what a plate does worst and a shader does exactly, and the star finish cannot land on a point-spread that renders stars as soft blobs. Draw the Sun in the sky shader, fix the star point-spread first, keep the galaxy on plates with a bigger master and export, and sharpen the baked gas with a detail layer instead of a bigger bake. The design's cost table is redone to match, as R517 directs.

## Ranked upgrades

### 1. Draw the Hollow Sun as a sky-shader layer; retire the Sun plates (unanimous)

Technique: inside the directional cone region the design already adds in world_sky.gd, evaluate the Sun analytically, porting and extending the proven sky shader in godot/ui/campaign/map3d_shaders.gd (which also unifies the battle, campaign map and podium Suns as one technique with shared uniforms). The layer carries: a black core; a thin photon ring drawn as an analytic annulus with screen-derivative (fwidth) width so it stays one to two pixels and never shimmers or mips away; the disc's far side lensed over the top and under the bottom of the core by geometry, not by painting; a multi-zone disc, white-hot inner rim cooling through orange to a dark outer edge; azimuthal streaks and fbm turbulence; and true Doppler asymmetry, brightness first and a small colour shift second, computed from the disc's rotation direction. Stars are masked crisply inside the shadow and disc, and the existing gas transmittance still composites on top so foreground gas dims the Sun.

Disc detail texture: one shared texture, not three stage plates. The builder picks between a polar accretion map (angle by radius, about 1.33 MiB at 1024 x 512) and a disc-plane streak texture set (about 1.7 MiB); a zero-texture value-noise path is acceptable on Low. Bloom is a painted radial halo inside the layer with the ring's HDR peak held at or below the engine bloom threshold, not post bloom, so a ship transiting the Sun keeps crisp hull edges.

Cost: zero texture memory for the Sun structure itself, zero added draws, cone-limited fragment cost (legs estimate roughly 0.03 to 0.5 ms at 4K worst case, stage 3; the spread is why the look-dev GPU capture in the preview spec is a gate, not a courtesy). Retires the three 1024 x 512 Sun plates. Fallback if the shader port is blocked: 2048 x 1024 BC6H HDR plates plus an analytic shader core and photon ring on top, so the ring stays crisp at every stage.

### 2. Fix the star point-spread before any ST-B finish work (unanimous)

The r3 stars sheet shows today's stars as large soft blobs, some with hard triangular shard edges; ST-B barely differs from today because the finish changes colour and adds glints without fixing how a star is drawn. Technique: in world_sky.gd, replace the blob falloff with a tight analytic core (radial falloff, sub-pixel stable positioning so pans do not shimmer), and use a true radial distance for the falloff; one leg identifies the shard edges as a distance-metric artifact, which the builder should confirm in the current code and fix at the root. Four-point spikes only above a magnitude threshold (top band, roughly the brightest 3 to 10 percent including the six lamp slots), from the existing 64 x 64 profile, which is sufficient because spikes are few-pixel features; a 128 x 128 spike LUT was proposed by one leg and is optional polish, not required. Colour spread per ST-B (blue-white through white and yellow to orange, rare red), band emphasised through density and brightness. The RULEBOOK 10.11 count stands: about 400 visible pinpoints per 45-degree frame. Stars stay static; ST-C drift was not picked and no leg reopens it, and there is no parallax, because camera 170 and camera 26 share the same angular scale at infinity.

Cost: shader-only, roughly zero net fragment change, no new textures.

### 3. Galaxy: keep the plate route, author a 2048 master, raise the runtime export

Technique: plates stay right for the galaxy (painterly, irregular). Author the master at 2048 px wide or more with premultiplied alpha: warm core, two or more arms, dark dust lanes on the inner arm edges, blue star knots, faint pink star-forming patches, and a soft outer halo falloff so the object has atmosphere instead of a hard alpha edge. Runtime export: 1024 x 512 BC7 (about 0.67 MiB with mips, the same memory as today's 512 x 256 RGBA8) is the default; the object is only about 137 px wide at 4K in a full frame. The step-up trigger is the Quality bar's own test: if the look-dev 4K close crop shows lane or knot mush, the High and Max export rises to 2048 x 1024 (about 2.67 MiB) for those tiers. Two legs argued for shipping 2048 x 1024 outright; the chair takes the crop test as the decider so the memory is spent only if the crop proves it is needed. Mip chain checked at 1080p and 4K, with a dither on smooth gradients before the encode. No galaxy rotation and no view parallax (one leg proposed both; the chair rejects them: a distant object at infinity does not parallax across the camera radius range, and visible galaxy rotation at battle timescales reads as motion competing with the board).

Cost: one plate lookup in the cone, unchanged; 0.67 MiB default export.

### 4. Restore the baked nebula's apparent resolution with a detail layer, not a bigger bake (unanimous)

The cohesion trap: the panorama bakes at 4096 x 2048 (about 11.4 px per degree), so a 4K battle frame upscales it roughly 4x and the gas reads soft next to a crisp shader Sun. Raising the bake to 8192 x 4096 costs roughly 4x bake time and about 170 MiB against the 500 MB cache cap for a softer win. Technique: in the visible sky pass only, modulate the baked gas colour by a fine procedural detail term (high-frequency noise, amplitude about 0.1 to 0.2, masked by the gas alpha and transmittance so clean sky is untouched), plus interleaved-gradient-noise dither on the gas gradient to kill banding. This sharpens the same gas layer; it is not a second nebula or storm layer, so R512's composition holds. One octave on High, two on Max, off on Low, and the detail term freezes out of the cubemap pass.

Cost: about 0.05 to 0.3 ms at 4K on gas pixels (leg estimates vary; measured at look-dev against the RULEBOOK 3.9 12.5 ms gate), zero new bake, cache cap untouched. One small tiling noise texture at most (about 0.17 to 0.33 MiB) or none if the noise is procedural.

### 5. Stage identity beyond size, with slow disc shear

With the shader Sun, the stages differ by more than width and gain (0.45, 0.70, 1.00 stay as designed): stage 1 thin disc, ring dominant, low turbulence, pale; stage 2 disc warms and thickens, lensed arcs separate clearly; stage 3 broad turbulent disc, arcs fully separated, Doppler contrast strongest. Port the three campaign approach looks as the starting point. Disc motion is slow shear only (inner radii advance faster; outer-edge pattern speed about 1 to 2 px per second at 4K stage 3), brightness constant, no pulsing. Reduce Motion and Low freeze the time uniform; Reduce Flashing is satisfied by constant brightness.

Cost: uniforms and authoring only.

### 6. Reflections and the lighting story: one Sun, everywhere it is seen

The design gives the sky plates zero reflection lobes, which is safe but leaves a hole: ships V2 are reflective, and a hero Sun that never appears on a hull reads as pasted on. Technique: include the analytic Sun and the galaxy in the sky cubemap capture once (the same sky, not a new reflection lobe), static per battle, baked with the existing cubemap update. The key light, dawn sweep and cubemap gradient otherwise stay as designed; verify the key light direction agrees with the Sun cone centre. Planets v2: parity checks first (texel density, anisotropy at camera 26, key-light tint against the Sun's warm spectrum); a Sun-direction rim term in the planet shader only if the preview shows planets reading flat, and it must reuse the existing key light direction, never a new light. Near-field board gas (world_living.gd): match its grade and transmittance curve to the background panorama so near and far gas read as one medium, and keep clear pockets at true zero opacity so the sky heroes are not veiled.

Cost: cubemap bake time only; zero runtime additions.

### 7. Bloom and glare discipline, proven on the sheet

Only the photon ring and the hot inner disc cross the bloom threshold; the outer disc and the galaxy stay below it, and the Sun's peak luminance sits under the brightest weapon effect and under ship rim highlights. No anamorphic streak or lens flare on the Sun in v1 (one leg proposed a clamped streak for stages 2 and 3; the chair rejects it: flare is camera language, it fights the ships-win rule, and the Sun already has the ring and halo for optical weight). The ships-win claim is proven, not asserted: the preview sheet carries a busy ship and effect frame with the Sun in shot, a squint test, and a luminance histogram.

## Plate-size verdict (for the record)

Sun plates at 1024 x 512 fail the Quality bar, unanimously: the photon ring is only a few texels thick and mips away or shimmers at stage 1, 8-bit plates band in the disc fade and halo after gain and tonemap, and a static plate cannot carry Doppler, disc motion or view-dependent lensing at all. Bigger plates do not fix the last two at any size. Galaxy plate at 512 x 256 fails on authoring and mip behaviour even where its raw texel count is near sufficient at 4K 1:1; the fix is the 2048 master and the export rule in upgrade 3.

## Cohesion list, smallest fix each

- Background gas soft at 4K: detail layer plus dither (upgrade 4), not a rebake.
- Star blobs and shard edges: point-spread and distance-metric fix (upgrade 2).
- Hull reflections missing the Sun: cubemap capture includes the sky heroes (upgrade 6).
- Bloom washing ships: painted halo, ring peak at or below threshold, transit test (upgrades 1 and 7).
- Planets reading flat or cool-lit: parity checks, conditional rim (upgrade 6).
- Near-field gas veiling the sky: grade match and true-zero clear pockets (upgrade 6).
- Finale dawn and dead-star well readability: placement and gain checks across seeds, stage 3 brightness cap (upgrades 5 and 7); the per-map seed hash must keep the Sun cone clear of both.

## Look-dev preview sheet (feeds run 1 of the sky build; Ryan signs off before wiring)

All captures from the real Forward+ renderer, not concept art.

- Sun stages 1, 2 and 3, each at camera 170 full frame, camera 26 full frame, and a 4K 1:1 close crop tight enough to judge ring, arcs and limb.
- A ship silhouette transiting the Sun at camera 26, plus one busy ship and effect frame per stage at player defaults, with the squint test and luminance histogram.
- Galaxy at camera 170, camera 26, a 4K close crop, and a 1080p downscale of the same frame to prove the mip chain; an A/B of the old 512 x 256 export against the new export at the same crop (this A/B is also the upgrade 3 step-up test).
- ST-B before and after at the same crop in 1080p and 4K, a band region and a sparse region, with a pinpoint count readout against RULEBOOK 10.11.
- Before and after pairs against today's sky at identical seeds and stops, including the darkest and brightest boards.
- A hull reflection close-up showing the Sun glint; a gas close-up, old versus new detail layer.
- Low-quality, Reduce Motion and Reduce Flashing variants.
- A short motion sample (a few seconds of slow orbit, or two frames about 10 s apart plus an identical Reduce Motion pair), because disc drift and star shimmer cannot be judged from stills.
- Readouts per tile: sky-pass GPU ms, total frame median against the 12.5 ms gate at 1080p and 4K, texture MiB, export sizes, gains, bloom threshold, cone pixel counts.
- References beside the heroes, described, not downloaded: the EHT M87* (2019) and Sagittarius A* (2022) images for ring thinness and one-sided Doppler brightness; a Gargantua-style lensed-disc visualisation for the far-side arc geometry only (the film suppresses Doppler, so do not copy its uniform brightness); Hubble M51 or M81 for the galaxy (warm core, dust lanes, blue knots, pink patches, inclined); a Hubble or JWST star field for ST-B spike scale and colour spread.

## Cost summary

Added GPU cost is cone-limited and estimated by the legs at roughly 0.1 to 0.5 ms at 4K worst case in total; the look-dev GPU capture against RULEBOOK 3.9 is the proof, taken before wiring. Texture memory is roughly flat to down: Sun plates retire (about 2.67 MiB), replaced by one disc-detail texture (about 1.3 to 1.7 MiB); the galaxy export is 0.67 MiB by default (2.67 MiB only on the crop-test step-up); the gas detail layer adds at most one small tiling noise texture. No new draws, no new lights, no new per-encounter bakes.

## What this changes in the sky design file

The design's asset list and cost table are revised to match upgrades 1 to 4 (Sun plates out, shader layer and one disc texture in; galaxy export rule in; star profile unchanged), per R517's instruction to redo the cost table rather than lower the bar. The two-delivery split stands: run 1 is the look-dev preview above, run 2 is the wiring after Ryan accepts run 1. Nothing in this review changes the stage table, the companion hash, the cone sampling regions or the Low and accessibility rules, beyond the Low shader-Sun variant named in upgrade 1's fallback discussion (Low runs the same layer with reduced taps and static noise; the static plate fallback is only for a blocked port).

Legs filed with the chair: blind Rey, DeepSeek, Qwen, Hydrogen. Grok seat empty (free tier limit at part 3 of 5), recorded in the job's launch log.
