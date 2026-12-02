# The Hollow Sun in the battle sky

Design for #2595, read against `main` at `831d66200ea79f42039607130a6d24741a683843`. File and line references use that commit.

Ryan picked a distant Hollow Sun that grows as the fleet crosses sectors 1, 2 and 3. Each battle map gets one companion. I recommend **P1, the spiral galaxy, with ST-B stars**. The spiral reads differently from the existing rose nebula and teal storm. ST-B gives the brightest stars a shape of their own while the fleet moves. Ryan's R512 pick settles the composition. Ryan picked P1 and ST-B on Dec 2 (R517), with a hero quality bar for the Sun and galaxy (see Quality bar). PR #2555 carries the storm, planet and star sheets at `3a11e4cb`. [R512](../../opus/FINDINGS.md#L502) · [Backlog section 3](../../opus/plans/backlog_path.md#L202) · [Concept brief](https://github.com/rcbailey12/voidsworn/issues/2535) · [r3 sheets and provenance](https://github.com/rcbailey12/voidsworn/pull/2555)

## What Ryan sees

Use the campaign map's black core, thin photon ring, tilted disc with one hotter limb, and curved image of the far side above it. The title/start-screen reference is the live podium at `godot/ui/campaign/flagship_podium.gd:142`. The map already has three approach looks at `godot/ui/campaign/map3d_system.gd:12`, selected at line 52 and drawn at line 272. Render or paint that silhouette into transparent plates. The angles and gains below are starting values for matching the picked sheet.

| Campaign stage | Appearance at the opening battle view | Outer disc width | Approx. pixels at 1080p / 4K | Relative plate gain |
|---|---|---:|---:|---:|
| SKY-HS1 | A small dark eye. A thin, pale ember rim separates it from a bright star. | 1.5 degrees | 34 / 68 | 0.45 |
| SKY-HS2 | A larger black centre, warmer disc, one bright limb and a visible upper arc. | 3.5 degrees | 80 / 160 | 0.70 |
| SKY-HS3 | The black centre and broad tilted disc dominate the open sky. Both lensed arcs read. Ships, move hexes and fire still lead on the board. | 6.5 degrees | 148 / 296 | 1.00 |

Widths are for the centre of a 45-degree vertical field of view. The camera sets that FOV at `godot/render/camera_rig.gd:111`. Radius 170 and radius 26 have the same angular scale. A ship can cover the disc at 26 and an orbit can carry it out of frame. Panning back reveals the same landmark in the same part of space.

**One companion per generated battlefield.** P1 is a thin spiral with a resolved core and arms. P2 is a compact cluster or binary painted as one object. P3 is a dark moon with a narrow crescent facing the Sun. Keep it about 2 to 3 degrees wide and dimmer than the Sun's rim. Select from the approved P IDs in a fixed order using a stable hash of the original integer battle seed and a fixed sky salt. With one approved P, vary its placement, tilt and apparent width across maps. Keep P3's lit limb aimed at the Sun. A revisit or round restore repeats the choice. Spend zero campaign dice.

## From campaign to sky

1. Today `godot/campaign/campaign.gd:1543` starts `RUN["sector"]` at 1 and line 4260 advances it. `godot/main/campaign_host.gd:211` passes the run to the battle API. `godot/rules/battle_api.gd:219` keeps it as `R.RUN`. Continue restores the snapshot at `godot/main/campaign_host.gd:243`. Both use `main.play_api` at line 284. Standalone scenarios set their own sector at `godot/rules/battle_api.gd:137`. Quick Battle starts in sector 1 at `godot/scenes/battle/battle.gd:715`.
2. Today `godot/main/main.gd:1092` and `godot/main/main.gd:1127` pass the sector *look* into battle. `godot/world/world.gd:99` uses the sector in a planet-variation key but returns no stage. Add `sector` to the existing locked `world_info()` read at `godot/rules/battle_api.gd:825` and its contract at `godot/rules/API.md:89`. Read an integral sector from `R.RUN`, accept save-file values such as `2.0`, clamp to 1..3 and default missing or malformed values to 1. Its existing seed identifies the generated battlefield. This covers both launch routes and the bench through the same API.
3. At `godot/scenes/battle/battle.gd:963`, pass the stage and existing seed with the presentation options to `world.build` (lines 974 and 979). Enable the landmarks for a played battle, including Quick Battle. The decorative title battle already has a `title_backdrop` flag. Map preparation, gallery and podium have their own entry points at `godot/world/world.gd:117`, `:481` and `:506`. Keep the landmark uniforms disabled by default for those callers.
4. In `godot/world/world.gd:235`, preserve the sector setting, stop mood, battle yaw and finale calculation. Build a separate, short-lived sky description from stage and seed. Bind it to this world's material. The sector bake key, serialized run, battle rules and saved RNG state need no new fields. In particular, the distant HS1 is visible in sector 1 while the existing `noStar` rule still excludes a playable dead-star well there (`godot/campaign/campaign.gd:4355`).

## Renderer changes

| Source at the pin | Build change |
|---|---|
| `godot/world/world_sky.gd:278`, `:297`, `:322`, `:367`, `:536` | The bake combines a tilted band, two to five seeded spirals, gas and dust. Its alpha carries transmittance. Take the old spirals out of the common bake once so P2 and P3 cannot also get a galaxy. Keep the diffuse band, gas and alpha. Preserve the chart's tiny spirals by evaluating the same seeded entries only in its visible sky, with the existing transmittance and map grade. Map and fights can then reuse one sector bake. |
| `godot/world/world_sky.gd:448`, `:458`, `:470`, `:493` | Three layers already test eight neighbouring cells each. Temperature, a cubic magnitude curve, a band bias and six embedded lamp slots already exist. Keep the winning cell IDs, directions, densities and angular pixel convention. Change the colour distribution and light profile according to the selected star finish below. |
| `godot/world/world_sky.gd:475`, `:505`, `:509`, `:513` | Add one directional sample region for each plate in the visible sky pass. On ordinary battles the Hollow Sun takes the old key-sun disc/halo's visual role. Keep the physical key, dawn sweep and cubemap reflection gradient. The sky plates contribute zero new lights or reflection lobes. |
| `godot/world/world.gd:513`, `:534`, `:545`, `:572` | Bind only the selected textures and their directions on the existing Sky material. The present sky bakes at 4096 x 2048 on High/Max or 2048 x 1024 on Low. Keep late-result ownership at line 585, the load cover and the shared worker. The bake service at `godot/world/world_bake.gd:130` hashes code and ordered inputs. Changing the common bake invalidates old pictures once. Stage, P ID, star finish and camera stay outside those inputs. |
| `godot/ui/campaign/map3d_shaders.gd:6`, `godot/ui/campaign/map3d_system.gd:67` | The map patches three literal strings in the battle shader. Move its heat, saturation and star-void terms to ordinary uniforms with neutral battle defaults, then bind them on the existing material. Keep its 3D Sun. Its separate near-star shell at line 248 is a map-only comparison for B5. The wider map-shell and shipyard preview work belongs to backlog section 3. |
| `godot/world/world_living.gd:200`, `:713`, `:797` | These are the rose gas palette, terrain patch selection and gas renderer. Leave on-board nebula and storm geometry, light response and fog in their existing pass. Neither companion art nor star depth adds a cloud layer. |

**Placement.** At battle setup, try separated directions in the open margins of the standard 170 view. Use the rig's home angles (`godot/render/camera_rig.gd:129`), a fixed reference aspect and a table of candidate pairs in seeded order. Allow space for the stage-3 disc, HUD, anchor planet/rings (`godot/world/world.gd:615`) and the board planet. Rank collision-free pairs by angular distance from the sector's gas centre and lamp directions. Break ties by table order. Reserve a wide pair of margin positions as fallback. Work in the same turned direction frame as the stars and apply battle yaw once. The calculation uses the seed and stable map layout, independently of viewport size, live ship positions, camera motion or when the bake finishes. Validate the chosen positions against the rendered dust at both zooms.

**Blending.** For each eye ray, reject directions outside each plate's cone by dot product. Inside a cone, project onto a precomputed tangent basis and sample clamped, mipmapped UVs. This also works across the panorama's longitude seam. Draw the field first and mask its stars by plate opacity before applying dust. Composite each plate's colour using silhouette alpha and the existing gas transmittance. An opaque core hides pinpoints, a clear gutter reveals them, and foreground gas softens the rim. Opaque hulls, terrain and combat FX draw over the sky. On dead-star boards retain the playable well, its depth and local disc/lens at `godot/world/world.gd:255` and `:783`. At the old panorama's fixed red-sun direction, feather its existing blurred sample into adjacent dark panorama colour in the battle background. Check that the horizon shows one distant Sun while the tactical well and finale dawn each remain readable.

| Star-sheet pick | Treatment of the existing stars |
|---|---|
| ST-A | Blue-white through white and yellow to orange and rare red. Widen the magnitude range and give the brightest few a soft halo. |
| ST-B | Add faint four-point spikes to those same cores and emphasise the existing tilted band through brightness. |
| ST-C | Build on B. Give the three layers different softness and modulate the brightest few independently, starting at +/-3% over 10 to 16 seconds. Use the battle's existing global `scene_t` in the visible pass. Freeze modulation for Low, Reduce Motion and Reduce Flashing, including when settings change in battle. Check steady-state cubemap updates against the static baseline. |

RULEBOOK 10.11 gives about 400 visible pinpoints per 45-degree battle frame, with opaque dust lanes and a tuning override. Pinned main still sets `star_floor` to 0.15 in both the shader and the binding. Retain `VS_STAR_FLOOR`, set the battle dust floor to zero and measure visible cores at the same exposure before and after. Reach the budget by tuning the existing stars' magnitudes against the picked sheet. Ryan kept the previous playtest sky when #1766 closed. The source baseline is the accepted build after #1502. [Rulebook 10.11](../../../docs/RULEBOOK.md#L701) · [Earlier sky disposition](https://github.com/rcbailey12/voidsworn/issues/1766)

## Quality bar (R517, Ryan Dec 2 2026)

Ryan picked **P1 spiral galaxy with ST-B stars** and said the Hollow Sun and galaxy on the r3 sheet "look pretty basic" and "we want to ensure the quality of those is very very high because of how prominent they are". The r3 sheet was a flat cloud direction check, not the renderer, so it sets composition only. The build is held to this bar:

1. **Hollow Sun, every stage.** Built from the live core, disc and lens look (podium and campaign map), not a flat ring: black core, thin bright photon ring, the lensed far side of the disc arching over and under the core, a hot inner disc fading to a cooler, streaked and turbulent outer disc, one Doppler-bright limb, and soft bloom that never washes the ships. Stage 3 holds up in a close crop at 4K with no visible texels, banding or smeared edges. If 1024 x 512 plates cannot hold that, raise the plate size or draw the Sun as a sky-shader layer; the cost table is redone, not the bar lowered.
2. **Spiral galaxy (P1).** A resolved object, not a blurred smudge: bright warm core, two or more arms with dark dust lanes, blue star knots and faint pink star-forming patches, a soft outer halo, inclined to the view. Author a high-resolution master (at least 2048 px wide) and export from it; check the mip chain at 1080p and 4K.
3. **Look-dev first, then wiring.** Before the stage and companion wiring, deliver a hero sheet from the real game renderer (Forward+): Sun stages 1 to 3 and the galaxy, each at camera 170, camera 26 and a 4K close crop, beside one or two real space-photo references for the feel. Neon and Muse review it (R516); Ryan signs it off. Then build the wiring on the accepted look.

## Fidelity upgrades (Neon 2647, Muse 2648; Board fold Dec 2 2026)

Ryan asked Neon and Muse to raise the whole sky to the rest of the game's level (Dec 2 00:38 UTC). Both reviews agree on the technique; where they differ, the Board picks the cheaper route first and keeps the bigger one as the fallback if the look-dev sheet fails. Reviews: contrib/neon/reviews/sky_fidelity_1202.md (PR 2649), contrib/muse/design/sky_fidelity_1202.md (PR 2650).

1. **Hollow Sun as a sky-shader layer, not plates** (both, unanimous in Muse). Port and extend the live black hole shader in godot/ui/campaign/map3d_shaders.gd into the directional cone in world_sky.gd, so battle, campaign map and podium share one Sun. HDR output so the photon ring and hot inner disc cross the bloom threshold properly; a ring that stays sharp at 4K at every stage; lensed far-side arcs; Doppler-bright limb; slow disc shear (off under Reduce Motion). One shared disc detail texture at most. Retires the three 1024 x 512 Sun plates. Neon's full geodesic lensing is the fallback if the port does not pass the sheet.
2. **Stars first: fix the point-spread** (both). Today's stars render as soft blobs that double in width at 4K (world_sky.gd:434, 469). Tight analytic core sized in screen pixels, star_floor 0 (RULEBOOK 10.11), then ST-B's spikes and band emphasis on top.
3. **Galaxy plate from a 2048+ master** (both): warm core, two or more arms, dark dust lanes, blue knots, faint pink patches, soft halo, premultiplied alpha; runtime export larger than 512 x 256 (prove with a 1080p and 4K A/B).
4. **Gas detail layer, no bigger bake** (Muse, unanimous): a cheap detail and dither layer on the baked nebula so it does not read soft next to the crisp Sun at 4K.
5. **Stages differ by more than size** (both): thin pale disc at stage 1, warmer thicker disc and separated arcs at 2, broad turbulent disc with strongest Doppler at 3.
6. **One Sun everywhere it is seen** (Muse): the Sun and galaxy are in the battle sky's reflection capture once, so hull reflections show them.
7. **Bloom discipline** (both): only the ring and inner disc bloom; the Sun's peak sits under the brightest weapon effect and ship rim highlights; no lens flare in v1.

The look-dev sheet (Quality bar step 3) follows Muse's preview list: Sun stages at 170, 26 and a 4K close crop, a ship crossing the Sun, galaxy A/B, ST-B before and after, a hull reflection close-up, Low quality, Reduce Motion and Reduce Flashing variants, and a short motion clip.

## Authored assets and cost

Where this section or "Proof for the build" disagree with "Fidelity upgrades", the upgrades win. Run 1 (look-dev) redoes the memory and fragment-cost numbers below from what it actually builds and reports them measured on the PC; add the reflection capture: one capture per battle, logged once, and no refresh while the disc animates.

Put the selected assets and their Godot import settings under `godot/world/sky/`. Use r3 for shape and composition. Bake clean artwork from the core/disc/lens reference or paint from that reference. The concept sheet crops contain background pixels and labels.

| Runtime asset | Count and dimensions | Contents |
|---|---|---|
| Sun | No plates (Fidelity upgrade 1) | Sky-shader layer in the directional cone; at most one shared disc detail texture (about 1.3 to 1.7 MiB), or none on Low. |
| Companion plates | P1 only, exported from a 2048+ master at the size the 1080p and 4K A/B picks (Fidelity upgrade 3) | Spiral, cluster/binary, crescent. Export only approved entries. |
| Star profile | 1 at 64 x 64 | Linear mask channels for soft core/halo and four-point spikes. Tint with the cell's temperature. Sample only if the cell passes the bright-star cutoff and the ray falls within its few-pixel footprint. |

That is **5 textures for one P, 7 for all three**. Keep high-precision art masters. Export plates as lossless RGBA8 sRGB colour with linear alpha, dither smooth gradients before quantization, use edge colour bleed, and check the mip chain over black. Import the star mask as data. Keep these small look assets free of block compression. At four bytes per texel plus a full mip chain, one Sun, one companion and the mask use about **3.35 MiB** on either camera. The complete seven-texture library is about 10.02 MiB decoded with mips. Load the active trio under the cover, reuse the imported resources, and release the previous world's references.

| Estimated incremental cost, same resolution and FOV | Camera 170 | Camera 26 |
|---|---|---|
| Draws, lights, bake requests per encounter | +0 draws, +0 lights, +0 stage or companion bakes | Same |
| Visible sky fragment work | Two cone tests. At most one plate lookup per hit in disjoint cones, plus a local profile lookup on bright star contributions. | Same upper bound. A close hull can hide sky pixels. |
| Largest plates at 1080p | HS3 about 148 x 74 px, companion up to 68 x 34 px near view centre. About 13,300 bounding-box pixels combined before clipping. | Same sky footprints at fixed orientation. At 4K the pixel area is about four times larger at both radii. |

These are design estimates. Extend `godot/world/stop_sky_timing.gd:45` with fixed radii, resolution and the GPU-time read used in `godot/bench/scene_gate.gd:894`. Time the same seeded fight and graphics settings on both revisions. For each radius report before, after and delta for 1080p frame median, 4K GPU median, p95, draw count, texture memory, cold first frame and warm load. Run #207 separately at its prescribed framing. RULEBOOK 3.9 sets its gate at 12.5 ms for the 1080p frame median and 4K GPU time. Low keeps both landmarks with static stars and a simpler light profile.

## Proof for the build

1. **State and wiring.** Add `godot/world/test/sky_r512_check.gd` to `godot/tools/ci/godot_checks.txt`. Drive the real API and world build with sectors 1, 2, 3, numeric-save equivalents, missing sector and Quick Battle. Assert the actual bound Sun shader uniforms and the P1 companion plate, monotonically increasing disc angle/gain, exactly one approved P, stable transforms after restoring a round, and variety across fixed seeds. Test a sector-1 no-well board and a sector-3 boss with dawn. Compare rules snapshot and RNG across presentation choices. Verify equal sector bake keys across stops, stages and companions when the original bake inputs match. Keep `stop_sky_check.gd`'s planet and mood assertions. Run 1 (look-dev) exercises only the forced preview stage, Sun uniforms, P1 plate, star finish and the single reflection capture; the campaign stage source and replay checks belong to run 2.
2. **Banding and loading.** Land #1502 first. The pin writes an 8-bit compute image at `godot/world/world_bake.gd:1043` and `:1065`, an RGBA8 raster image at line 1217 and a PNG cache at line 787. Inherit the landed format, decode, dither and cache path. Run #1502's radial halo/gas step check and the four `OPUS1460_DEBAND_B` views, including `nebula_storm` and `deep_storm` at contrast x12. Apply its 1% mean-brightness tolerance to the same unmodified gas/halo controls. Inspect the new rim and crescent gradients separately at native and x12 contrast. Compare cold bake, fresh-process disk hit and recovery raster, including the rock haze that also samples this texture (`godot/world/world_rocks.gd:327`). Run bake service/recovery/close, sky retry, ship-look shader compile, pixel-scale, line-style, Godot parity/game checks and `node contrib/opus/tools/run_all_checks.js`. [Banding acceptance](https://github.com/rcbailey12/voidsworn/issues/1502)
3. **Look and play.** Extend `godot/world/stop_sky_shots.gd` with sector and camera 26, fixed seeds, full-graphics ships and HUD. Capture 170 first, then 26 for every stage. Match the r3 dark-left planet and open-storm crops beside the full battle. Take diagnostic frames of bake alone, star field alone and final composite. On the chart, isolate its near-star shell once. Count star centres on the same isolated 45-degree field and measure the selected finish's brightness and colour spread against today's. Orbit slowly at 1080p and 4K to catch shimmer, plate edges, double suns or stars leaking through the core. Check map/podium, dead-star and dawn separately.

   On the brightest and darkest board for each region, compare each line role's core luminance with the sky immediately beside it. Record the weakest contrasts on Forward+ and Compatibility and rerun backlog section 3's line-contrast check when available. Show move, target and hazard lines, shields and fire in the full frame. Tune sky placement or gain if a landmark obscures a cue.
4. **PC receipts.** Board queues the reviewed build through `tools/pc/tmo.bat` with GPU clearance, solo for timing. Run the look bench twice per commit and keep the second run, recording both SHAs, seed, sector, P/ST, camera, renderer, resolution and quality. Deliver labelled sheets up to 720 px tall with native-pixel crops and provenance sidecars. Report the radius-specific timings and #207 separately. Judge Battles 1 to 3 on the shared installed build at player defaults with `tools/pc/jobs/player_path.bat`. Those first battles cover the opening read. Seeded sector 2 and 3 shots prove the later approach.

## Fixed-block build brief

The Board fills the new issue number when filing. The build runs in two deliveries (R517): run 1 is the look-dev preview only; run 2, the production wiring, is briefed only after Ryan accepts run 1's sheet. Use the main revision that contains the accepted #1502 result, and record its SHA beside the before pictures.

```text
Owner: codex
Brief: contrib/codex/plans/sky_r512_design_1201.md
Deliver to: godot/rules/{battle_api.gd,API.md}, godot/scenes/battle/battle.gd, godot/world/{world.gd,world_sky.gd,sky/,test/sky_r512_check.gd,stop_sky_shots.gd,stop_sky_timing.gd}, godot/ui/campaign/{map3d_system.gd,map3d_shaders.gd}, godot/tools/ci/godot_checks.txt, build evidence in shots/
Branch: codex/issue-<new build issue number>
Base: main
Effort (Codex): xhigh
Done when (run 1, look-dev preview): a Forward+ preview that forces stages 1, 2 and 3 and the P1 galaxy with ST-B stars without campaign wiring delivers the Quality bar sheet (each stage and the galaxy at camera 170, camera 26 and a 4K close crop, beside real space-photo references) with provenance; Neon and Muse review it on the PR; no production wiring, rules or campaign changes in this run.
Done when (run 2, after Ryan accepts run 1): Ryan sees SKY-HS1, HS2 and HS3 approach across the three sectors, the P1 galaxy per battlefield and ST-B stars, at camera 170 and 26. Replay keeps the same sky. Banding, readability, rules parity, game checks and the #207 gate pass. Attach before/after sheets, provenance and measured costs at both radii.
Approved r3 pick: P1 spiral galaxy + ST-B stars (R517, Ryan Dec 2 2026 00:35 UTC, #2535)
```
