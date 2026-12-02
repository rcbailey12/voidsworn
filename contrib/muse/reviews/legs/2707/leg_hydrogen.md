# Issue 2707 leg: Gemini (Hydrogen, standing in for the Flash seat)
Chat: https://gemini.google.com/app/dafd3fbf68f32e78
Gate: Hydrogen explicitly selected and verified in the picker before msg1 and after the final answer.
Staging: parts acked in order ("PART 1 RECEIVED" through "PART 5 RECEIVED"); full answer only after SUBMIT. No deviations.
Filed verbatim Dec 2, 2026.

PR 2665
FIX FIRST

1. [BLOCKER] Raw mesh byte decode assumes unpadded position-only vertex strides and omits imported mesh verification.
In godot/fx/fx_hull.gd, _pack_raw_geometry_surface guards that vertex_data size is at least vertex_count times 8 (compressed) or 12 (uncompressed), and _decode_raw_vertices reads positions at fixed strides of 8 or 12 bytes. Standard Godot ArrayMesh buffers interleave attributes (normals, tangents, UVs, colors, custom channels) into a single vertex buffer when built with additional attributes, making the true vertex stride larger than 8 or 12 bytes. Reading at stride 8 or 12 on interleaved buffers reads normal, tangent, or UV bytes as vertex positions and produces corrupted geometry. Furthermore, _decode_raw_vertices dequantizes compressed positions against the surface AABB (position + size * u16 / 65535), which diverges from Godot's normalized octahedral or unorm/snorm vertex compression layouts when attributes are packed, and hull_geometry_worker_check.gd only tests four synthetic ArrayMesh configs without testing any real imported game hull mesh.

2. [BLOCKER] _surface_lods guesses LOD index stride from vertex_count when base index_count is 0.
In godot/fx/fx_hull.gd, _surface_lods infers LOD index byte stride from base index_data.size() / index_count, falling back to 2 if vertex_count <= 65535 else 4 when index_count is 0. If a base surface is non-indexed (index_count == 0) but has indexed LODs with 32-bit indices on a mesh under 65536 vertices (or vice versa), the inferred stride is wrong and the modulo check (data.size() % stride) can still pass on even byte counts, silently corrupting LOD index buffers.

3. [FIX] Warm viewport reuse key omits camera FOV, near/far, and battle SSR state.
In godot/render/stage_in.gd, the _warm_viewport reuse key includes host instance, source viewport MSAA, screen-space AA, TAA, scaling mode and scale, transparent background, debanding, environment instance, key light shadow enabled and shadow mode, but not camera FOV, near/far, or SSR state, even though _warm_viewport copies the battle camera's FOV and environment and battle.gd applies LOOK.battle_ssr before ship warm-up so the warm viewport matches the live battle pass. A reused viewport from a different camera or SSR setting can therefore warm shader specializations for the wrong camera or reflection state, and the fixed near 0.5 and far 100 are not in the key. Either add FOV, near/far, and SSR to the reuse key or drop reuse when the camera or SSR changes.

4. [FIX] PrimitiveMesh warm-up reads surface 0 without checking surface count or handling multi-surface primitives.
In godot/render/stage_in.gd, PrimitiveMesh warm-up reads RenderingServer.mesh_get_surface(prim_mesh.get_rid(), 0) for primitive type and format. The pack does not state a surface-count guard, a multi-surface fallback, or behavior when the RID is invalid or the primitive has no surface 0, so a multi-surface or empty primitive can warm the wrong key or skip a surface.

5. [FIX] LiveGateCollector passes when load_cover is missing and leaves a gap if cover_dropped fires before connection.
In godot/bench/load_1434.gd, _is_battle_uncovered treats a missing hud or missing load_cover as uncovered, so a HUD regression or test fixture with no cover counts uncovered draws without the cover ever being visible. The collector also depends on the bench connecting to cover_dropped before the battle is added to the tree; if it fires first or the signal is missed, no baseline is recorded and the gate fails closed in the pack's fixture only because 6h plants the miss, but live play does not create this risk because _warmup resets pipe_base, pipe_base_surface_mesh, and cover_drop_us to -1 and emits cover_dropped synchronously after hiding the cover, setting warming false, and leaving the loading group, so the only live risk is the bench hook failing to connect. The finish() tail only adjusts the final surface/mesh count when fewer than 60 draws are recorded, so a compile that lands after draw 60 completes does not change surface_mesh_delta(), but it is still outside the required first 60 uncovered draws and does not need to fail this gate.

6. [FIX] hull_debris.gather_sliced marks a faction permanently seen after a partial read.
In godot/fx/hull_debris.gd, if a ship is freed mid-gather the surface loop breaks, and a non-empty partial surface list is still appended and the faction marked seen with no retry from another ship of that faction. The debris source for that faction is therefore permanently the partial set, not the full mesh, until the process restarts.

7. [NOTE] _look_some signature yielding and PR metadata hygiene.
Yielding after the first unseen shader signature in ship_view.gd spreads first-use compiles across frames, but it can add one extra frame per first-seen signature and slow stage-in when many new materials are introduced at once. The PR body is a two-line refresh note that says Refs #2655 while the title says issue 2466, so the linked issue is ambiguous and the body does not describe the warm-up camera change, raw decode, or load gate.

PR 2703
FIX FIRST

1. [BLOCKER] Hosted CI is red at the reviewed head because the fix for playtest_batch1_check is unpushed.
At head 3d626afc958476b930f9d3b2e9378fee30e7366e, the hosted Godot shard fails playtest_batch1_check ("organic wreck retains painted skin and sealed torn faces"). The author states the fix is done locally, with the vent riding a separate mount and the fixture selecting WreckHull explicitly, and that the regression fails on the reviewed source and passes with the fix, but the runner commit is still pending and the fix is not in the head under review. Do not merge on the strength of an unpushed local fix.

2. [FIX] GPU overdraw cost and multi-camera readability (170, 60, 26) remain unverified.
The PR increases vent life to 2.75 / 2.05 seconds, widens cards to 0.55 / 0.48 of length, adds core_power 0.78, and uses two baked Mantaflow atlases on the prewarmed vent shader, but the pack gives no GPU cost or overdraw measurement and no camera 170, 60, or 26 readability result. The design risk is real: longer, wider, denser cards at 0.87 density can obscure the camera at close zoom, and the PR body states cost and readability are unverified.

3. [FIX] Standing test suite stability is incomplete beyond playtest_batch1_check.
The PR body notes the auto-PR check timed out, the lane-setup check failed, and the death-spawn check passed only on rerun. These are not in the diff, but they leave the standing suite without a clean green run at this head.

4. [NOTE] R518 ring removal, shared source coverage, and spark removal are structurally sound.
R518 is met: no ring is added at any size, and ring assertions remain zero everywhere in faction_death_style_check.gd. The shared _queue_split_gas path is used by every breakup, covers all six factions at Frigate 12, Destroyer 16, Cruiser 23, and Dreadnought 34 in small_death_vent_2048_check.gd with at least 2 pieces venting, first gas within 0.8 s, dimensions, life, density, core_power, colour_core equal to faction fire_mid, and both atlases present, with melt cases asserting zero cards. The thin white line sparks are removed from _big_core on split kills, _fac_pop on split kills, _snap, _release_section, and the _split_vent tear particles, with RNG draws burned to preserve later random scatter. The split already throws real chips and plates, and _break_up_inner no longer falls back to a broad body puff when a vent finds no lip, so a no-lip breakup loses the body puff instead of gaining a fallback vent.
