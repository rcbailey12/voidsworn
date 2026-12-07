# V16_37 wreck pilot

## Run 13 (cause of the breach glare, cloud proof only, no pictures yet)

Neon r12c eye (FIX FIRST): cool silver-white puddles round the c26 breach, from inverted hull normals. The r12c dump
agreed: under 33 of the 37 hot pixels the hull triangle just behind the scorch overlay had vertex normals pointing into
the hull while the triangle faced out, so the plating took the inside lamps and the sky at full Fresnel. That is why the
r12, r12b and r12c matte changes did nothing.

Cause (godot/fx/fx_breach.gd `_surface`): the hull surfaces use compressed attributes, which pack normal and tangent
together and assume the tangent lies across the normal. Damage gave moved vertices new normals but kept their old
tangents; where the two drifted far apart the packing came back with the normal flipped. A second, smaller source: the
step-sampled normal of a buckled vertex could land past a fold. Fix: square each moved vertex's tangent to its new
normal, and check each moved vertex's normal against the faces it sits on (taking their normal when they disagree).

Cloud probe (headless, cloud V16_37 unbaked export, mid section at 30 percent): hull triangles with a normal turned
against their face 787 to 73, parts 172 to 100, inside skin 34 to 27; every one left is a real fold of the skin (its
normal agrees with its neighbours). Normals flipped by the mesh packing: 1,458 to 0. damage_surface_check,
death_damage_2170_check, damage_worker_flicker_2199_check and death_interiors_check pass. The PC pilot is the proof.

## Run 12

Stage: code and cloud direction check only. Nothing installed; PILOT2966R12 (pc-out-2966r12, `contrib/opus/tools/issue2966/RUN_2966R12_PILOT.bat`) benches run 10's painted export again on the run 12 head, every Sunward split and breach row (Artoo on PR 2969). Base: codex/issue-2966 d995febd (run 11 plus main). Neon's run 11 look: contrib/neon/reviews/look_2966r11_009dbef7.md.

**Breach glare (Neon 1).** Only a heavy wound's bowl lip went matte; round a plain hole the soot darkened the plating to near black but kept the hull's gloss and metal, and fx_breach buckles that plating out to 1.4 R with fast-turning normals, so it mirrored the sky as wet mercury and caught the key as aliased white. `fx_hull.gd`: a new `fx_buckle` term covers the buckled ring; soot and buckle push the plate to roughness 0.82 or more and cut metal by up to 0.6, and geometric specular antialiasing runs over the buckle. Plating away from a wound is unchanged. `orb_check.py` now fails any pixel over 220 in Neon's run 11 breach boxes (mouth, bevel, apron, deck box at c26; bevel at c60): the run 11 frames fail two of them (16 and 20 px).

**Breach lip (Neon 2).** The peeled petals are the hull's own coarse triangles bent, one or two flat facets each. Sunward holes now split their plating at R/5 (was 2R/5) before peeling (`fx_breach.gd` `place_hole`), so a petal curls as bent plate. The cavity itself is unchanged.

**Rims (Neon 3).** Sunward forged rims peel a plate on a quarter of their stretches (was 0.42), each 0.5 to 1.0 of the old length, and the torn ends' points and notches sit at uneven places and heights (`fx_death.gd` `_cap_petals`, `_thick_petal`). The aft ridge's six spikes may be the cut through the hull's own scale plating rather than petals; not traced this run.

**Slabs (Neon 4).** A metal fragment of an open-bay ship now opens with the forged lip like a main piece, instead of the flat untextured 0.9 backing slab, rooms or not (`fx_death.gd` `open_bay`).

Cloud pictures (project files board/1207/2966r12/): lavapipe Forward+, the unbaked cloud V16_37 export, one key and fill, before d995febd vs run 12; `contrib/opus/tools/issue2966/breach_shot.gd` holds the breach row's hull state (mid at 30 percent) and frames each mouth. The orange glossy facets in the mouth go dark and matte and the petals curl; the split's lower rim has fewer peeled plates. A thin bright sliver shows in the oblique breach view on run 12. The full look bench row replay did not finish under lavapipe (segfault at env quality max; at high it stalled past 45 minutes).

**Run 12b (PILOT2966R12 on c478fafa).** The glare boxes failed at cam 26: mouth 5, apron 35, deck box 2 px over 220. The bevel streaks were gone; what was left was the scorch overlay (MARK) laid over the plating round the hole: its Sunward slag skirt kept roughness 0.25 and metal 0.35, so the cooled crust mirrored the sky as a wet puddle. Sunward marks (wound kind 0 only) are now rough 0.8 or more, metal 0.08 or less, specular 0.2 or less, with geometric specular antialiasing (`fx_shaders.gd` MARK). Lavapipe's black backdrop barely shows sky reflections, so the cloud cannot prove this; the PC re-run's glare boxes do.

**Run 12c (PILOT2966R12B on 4d2db884: the same 5, 35 and 2 px as r12, so the overlay was not it).** The frame changed only slightly (MAD 0.22). The glints sit on faces the r12 matte never reached: in `fx_hull.gd` the buckle term came after the facing test that skips faces at right angles to the cut past 0.6 R, which is exactly the steeply buckled apron and the side of the deck box, so they kept the painted hull's bare-iron roughness (0.16, `voidsworn/stack.py`) and mirrored the sky. The buckle term now comes before that test (the cut and the soot keep it), and a source clearcoat is damped by the same matte. The r12b overlay change stays (harmless, Sunward only). The cloud export is unbaked (no ORM, no coat), so only the PC frame can prove it; if a glare box still fails, the next step is a PC VS_LB_DUMP of the breach row to name the triangle under each pixel.

Checks in the cloud (Godot 4.7.2, fresh unbaked V16_37 export): death seam 0 failures (11 pieces, 0 inside triangles outside the hull); death_interiors, wounds_v2, damage_surface, destruction_staging, cut_rim_2425, death_authored, hull_wear, first_hit_scars, death_damage_2170 pass.

## Run 11

Stage: code and cloud trace only. Nothing installed and no GPU pilot yet; PILOT2966R11 (pc-out-2966r11, `contrib/opus/tools/issue2966/RUN_2966R11_PILOT.bat`) proves the look. Base: codex/issue-2966 0b69fa7c. Renders here are lavapipe or a ray redraw of the game's own triangles, never the PC look.

**Stern orb: the wreck secondary's flash card.** A new bench hook, `VS_LB_FX_TRACE` (all rows, or a comma list of row ids), prints every effect node drawn at each still: its pixel, size, shader and intensity. On the r6 split +2.0 s replay it puts `lw_flash_sunward_heavy_hit` (intensity 4.2) and `lw_core_sunward_heavy_hit`, born 0.003 s before the still, inside Neon's orb box. Fix (`fx/layers/core.gd` `sunward_chain_blast`): a wreck secondary draws its flash card in the calm lane too, not only its fireball (intensity capped at 1, soft flash). The flash is still booked, so `destruction_staging_check` still sees it. Cloud stand-in at +0.003 s ([r11_orb_r10_vs_r11_cloud.jpg](r11_orb_r10_vs_r11_cloud.jpg), r10 top, r11 bottom): 490 px over 220 to 0. `contrib/opus/tools/issue2966/orb_check.py` counts pixels over 220 in Neon's boxes on the PC frames (it reproduces Neon's r10 numbers 10104, 6651, 11113 exactly) and fails any orb box above 0.

**Breach glare.** Three causes, three fixes in `fx/fx_shaders.gd`. The lamp lens on a still powered hull ran at 6x, 1.4 times the wreck level Neon passed, and burned white; the lens now holds the wreck level whatever the power. Forged lip, plate back and struts never go under roughness 0.55, so a curved lip cannot focus the key into a 255 highlight. Geometric specular antialiasing now covers every part of the wound, the bevel beside the mouth included, not only the plate finish.

**Breach site.** The authored main hole (hp_breach_1) faces down and away from every camera; the hole the row shows is the section's second hole, which was a draw from the shared weapon aim stream. The weapons work merged between runs 9 and 10 changed how many draws came before it, so it jumped onto the dorsal spine (same hard points, same camera). It now draws from its own stream seeded by the hull and the site (`fx_hull.gd` `site_sample`, `fx_ship.gd` `_anchor`), so it never moves with shots fired again. On V16_37 it lands on open flank plating beside the turret box, in the middle of the frame ([r11_breach_site_cloud.jpg](r11_breach_site_cloud.jpg)): close to run 9's flank, not its exact spot. This applies to every ship's second hole.

**Fore lower fold and sawtooth rim.** Traced to the open bay lip on `fx_wreck_T_1`: the torn outline zigzags at its own vertex spacing and the old lip was two triangles per segment with a periodic wobble. New `_forged_lip` (`fx/fx_death.gd`): the lip is densified to half a skin, gets a bent crease between outer and inner rings, wanders by smooth hashed noise (never periodic), and its crease and inner edge follow a running mean of the outline, so only the outer edge keeps the torn line. Sunward petals are sparser and longer (1 to 4 steps at 0.42). Key-light redraw of the game triangles ([r11_rim_r10_vs_r11_cloud.jpg](r11_rim_r10_vs_r11_cloud.jpg)): the regular teeth become a bent plate.

**Untextured slabs.** The flat taupe slabs are the cut backing (seal colour 0.9) on fragments that carry rooms (`fx_wreck_frag_T_4`). Fragments carrying interior surfaces now open like the main pieces (`_carries_rooms`): rim and lip from the hull's own finish, no flat backing.

**Rows and bat.** `moments_2966r11.json` is the r10 rows plus `c2966_I15_11_split_ctrl`. The bat reads it from the pinned checkout (never a PC copy), stops if the control row is missing, checks the run 10 export sha before staging it, traces the four V16_37 rows and runs `orb_check.py`.

## Run 10c

A16 fixture (Artoo on PR 2969, comment 7460674747). The run 10 rebake moved the committed A16 model hash only because it was baked in the cloud with the pip bpy 4.5.4 module (glTF exporter 4.5.49); main's is from Blender 4.5.14 (exporter 4.5.51). Byte diff of the two GLBs: same JSON apart from the generator line and float rounding (at most 2.2e-8) in hard point rotations and one mesh's positions; 2 of 71 buffer views differ, no index data, same counts. Run 10's interior builder changes are Sunward only (open bays are opt-in by ship, `OPEN_BAYS` in `interior_kit.py`), and a bake of main plus this branch is byte-identical to the 4.5.4 bake, so this branch does not change the A16 model. The branch now carries main's exact A16 GLB again (main merged at abfa76ac) with a record fresh for the merged inputs. Control on main's A16: main's death code and this branch's death code give the same numbers (death seam: 29 machines, 0 split, 21,711 inside triangles, 0 outside their piece, 13 pieces, 7,959 fragment inside triangles, 0 failures). Main's own record is stale since #3074 (its model is unchanged, so CI passes it with a note).

## Run 10b

Stage: game shader only, cloud check. No rebake (the export is unchanged). The Board's note (R556, R555): R420's 0.25 starting value for interior glow is art direction, not flash comfort, so it does not bind the wreck lamps.

**Lamps glow under the key.** Under 0.25 a lamp lens in the battle key's direct light read as lit tan plastic. A lamp lens (open-bay kit, role wall, its own emission map) now joins the core's HDR band in the room shader (`fx_shaders.gd` INTERIOR, `lamp_hdr`; `fx_hull.gd` `LAMP_HDR` 6.0, on top of the 0.72 wreck floor). Its colour is deepened toward amber (`LAMP_DEEPEN`) so the game's AgX keeps it amber, not cream, and its diffuser takes a tenth of the key on the lens texels only, so the bezel is unchanged. It stays small (only the modelled lens) and steady (no pulse on the lens), so nothing flashes. `death_interiors_check` checks the lens binding and the HDR path.

Cloud proof ([r10b_lamp_vs_deck_cards_cloud.jpg](r10b_lamp_vs_deck_cards_cloud.jpg), lavapipe Forward+, the wreck's own lamp and deck materials on flat cards, `wreck_split_shot.gd` lampview mode): with the 6.9 key falling straight on both, the run 10 lens is pale pink grey (sRGB 179, 162, 152) and the 10b lens is warm amber (198, 174, 137); with every light off, 129, 67, 28 against 198, 154, 74. In a straight-on key the lit deck plate is still whiter than the lens; the lens reads by colour there and by brightness in shade. Values tried: x3 read peach, x8 burned to cream. The PC pilot and Neon judge it.

## Run 10

Stage: code, kit and cloud trace only. Nothing installed and no GPU pilot yet; PILOT2966R10 (pc-out-2966r10) proves the look. Base: main merged into codex/issue-2966 f891499a (one conflict, the A16 record; main's taken, then rebaked).

**Lamps: present, bound, but hidden.** The export is fine (lamp lenses carry their emission map; the core glows at 2.2) and the game binds the lamp material on the wreck (`fixture_floor` 0.72, emission map bound; `godot/bench/wreck_split_shot.gd` prints it as `LAMPMAT`). A headless replay of the r9 pilot rows (same seed and framing as the PC stills, triangle dump) found about 640 lamp triangles in the split, about 570 in frame, but only 5 to 10 not hidden by other geometry: the lamps hung under ceilings and on high lintels, and a break shows side walls, sills and bulkheads. Fix (`interior_kit.py` `open_room`): every bay now has a wall lamp on each side (a sconce on inspection bays, else a lintel or sill lamp, alternating), and each bulkhead gets a lamp on both cheeks; ceiling lamps stay on even bays. The lens fills its recess and is frosted (`interior_trim.py`, roughness about 0.8), and its colour is a deep orange (`voidsworn/stack.py` `LAMP_RGB` 1.0, 0.30, 0.06; the r9 colour went beige through the game's AgX).

Visible lamp pixels on the same replay frames, run 9 export vs run 10 export, same game code: split fore c26 8 to 268; fore c60 12 to 60; r6 split c26 +0.8 s 4 to 28 (+2.0 s 52; aft c26 120, aft c60 20 on r10). A card drawn with the wreck's own lamp material: lights off it reads deep orange (sRGB 165, 86, 36); under the 6.9 battle key it reads lit tan (211, 173, 151).

**For the Board and Ryan:** inside R420's 0.25 cap on non-core interior glow, a lamp cannot outshine lit iron when the key falls straight on it; it shows as a warm lens in shade and on dark faces. A brighter lamp would need Ryan's call on R420 (now maybe under his R556 "no artificial limits" ruling, but its reason was legibility, so it is his call).

**Stern white orb: a wreck secondary.** fx_nodes on the replay put it at the stern nozzle: `lw_flash_sunward_heavy_hit`, `lw_core_sunward_heavy_hit` and a 6.3 omni light, from a wreck secondary at t 4.600 after a split at 2.597, so the +2.0 s still lands 0.003 s after it fires. Fix (`fx/layers/core.gd` `sunward_chain_blast`): a wreck secondary keeps its flash (route B, RULEBOOK 6.3; `destruction_staging_check` needs it) but its fireball burns calm and its light is a soft 2.0 instead of 7.0. A switch, `wreck_secondary_hot`, puts the old one back. Cloud render ([r10_secondary_hot_vs_calm_cloud.jpg](r10_secondary_hot_vs_calm_cloud.jpg), before top, run 10 bottom, +0.02 to +0.4 s, `contrib/opus/tools/issue2966/secondary_render.gd`): lavapipe never blew it to white, so the PC pilot has to show the orb is gone.

**Bow triangles.** Long frames and walls (over the r9 small-part size) were still cut along the wavy tear, leaving half-square steps. They now tear at their own quad joints (`fx_death.gd` `_whole_quads`): a flat quad up to 0.06 L whose corners all sit on one piece goes whole to it; one the tear runs through is thrown out with the torn strip. A quad lying along the break keeps the r8 path (sending it whole to its middle's piece left 2 inside triangles outside their piece). Bigger faces tear as before.

**Breach rims.** The fore lower fold Neon flagged is mostly hull plating plus the torn cap, not the breach rim (pixel trace on the r9 frame); not changed further. The breach rim and its plate parts now use the same darker Sunward plate finish as the cut lips (`fx_shaders.gd`: lip darker toward the edge, metal 0.6), and both rims get geometric specular antialiasing (roughness rises where the normal turns fast within a pixel) for the bevel sparkle. WRECK_SHADOW_FILL now stays off the newer wound shader (Sunward only, as meant).

**Glasswright control row.** `contrib/opus/tools/issue2966/moments_2966r10.json` is the r9 rows plus `c2966_I15_11_split_ctrl` (one I15_11 split at cam 26, also drawn at 60 and 170).

**Not done.** The floating sliver and the untextured slabs (carry-overs) are not addressed.

Checks in the cloud (Godot 4.7.2, r10 export 133k triangles): check_export PASS; death seam 0 failures; authored interiors `--open-bays` 94.07 percent kept (floor 90); A16 fixture rebaked, record fresh, death seam on it 0 failures; death_interiors, wounds_v2, cut_rim_2425, death_authored, destruction_staging, faction_death_style, death_variety_1586, multi_death, weapon_layer_atlas all pass. Earlier in the run (shader changes unchanged since): battle_frame_2336, battle_deaths_2336, damage_surface, damage_plume, graphics_correctness, death_retirement, death_damage_2170, death_cookoff pass.

## Run 9

Stage: code and cloud trace only. Nothing installed and no GPU pilot yet; the PC pilot proves the look.

**Bow black triangles: not z-fight.** The cloud replay of the r8 pilot row (`contrib/opus/tools/issue2966/m_r9.json`, same seed and framing as the PC still) dumped every drawn triangle (`godot/bench/wreck_pixel_dump.gd`, set `VS_LB_DUMP=<dir>` on look_bench) and ray traced each PC pixel to the triangle under it (`pixel_pick.py`, `pixel_render.py`). The black shapes are frame girder webs and deck walls on the thrown bow fragment `frag_T_4`. Their normals run along the ship (plus or minus z), and the tumbling fragment turns them exactly edge-on to the key light, so they get no direct light and the battle rig's fill and ambient are near zero. The triangle shapes are half squares from the cut's refine split of torn parts. The nearest surface behind each one is 1.5 to 20 cm away: no coplanar or overlapping pairs. A key-light-only render of the traced triangles (`key_shade.py`) reproduces the PC's black shapes ([bow](r9_trace_bow_r8_vs_r9_cloud.jpg)).

**Starboard chunk wall: not z-fight either.** It is one deck bulkhead on `frag_T_5`, facing away from the key ([chunk](r9_trace_chunk_r8_vs_r9_cloud.jpg)).

**Fixes.**
- Source cut (`fx_death.gd` `_small_parts`): a kit part no bigger than 0.05 L now goes whole to the piece it sits in, or is thrown out when it straddles the break, instead of being torn into shards. Long frames and walls still tear, so some dark triangles remain in the r9 trace.
- Wreck room shadow fill (`fx_shaders.gd` INTERIOR, Sunward open bays on wrecks only): 0.3 of the surface colour as a floor, so a face edge-on to the key reads as dark iron, not a black hole. Needs Neon's look on the pilot.
- Rims: torn plate METALLIC back to 0.6, scorch now reaches the petals (`lip` uses its own scorch term), petals half as thick.
- Lamps: `FIXTURE_FLOOR` 0.45 to 0.72; the interior kit adds two lintel wall lamps on odd bays (vigil_lamp faces 125 to 325). A16 fixture rebaked.
- Stern white orb: a post-split secondary blast whose site came from plating near the torn stern. Sunward secondary sites now skip points within 0.10 L of the break and their flash is capped at 100 px.

Checks on the cloud r9 export (123,032 triangles, check_export PASS): death seam 0 failures, authored interiors 96.44% kept, death interiors, wounds v2, damage surface, weapon layer atlas, death cost, 2336 starts all pass.

## Run 8b

CI fixes for run 8, no look change. (1) The painted-wreck depth copy (`fx_hull.gd` `wreck_copy_shader`) is now Sunward only (`fx_death.gd` `_wreck_depth_copy`, also the battle-load warm-up in `fx.gd`); run 8 also gave it to Glasswright wrecks (Artoo on eea5342f). Glasswright keeps the live shader as before run 8; the PC pilot's Glasswright split is the control. (2) `pilot_layer_checks.gd` now expects the Sunward wreck to use the live shader's wreck copy (same code plus the back-face depth line) and Glasswright the live shader itself. (3) `death_damage_2170_check` uses a Glasswright fixture: run 8 made its frame-budgeted wreck paint step build a new shader copy per surface at death, so on the slower CI runner the paint was not ready when the check asked for the split. With the copy Sunward only, that path is the same as run 7, which passed CI.

## Run 8

Neon's look at the run 7 pilot (contrib/neon/reviews/look_2966r7_5f6a7dbe.md, FIX FIRST) found three things still wrong. Sunward only.

1. **Pale origami edges.** Torn rims, peeled plates and breach lips read as smooth pale facets. The plate finish had one grain octave at the exterior's size, so a petal sat inside one smooth patch of grain, and metal 0.55 at roughness 0.5 lit every flat facet as one sheen under the 6.9 key. The finish (`fx_shaders.gd` `plate_forged`) now adds a finer hammer-mark octave in colour and relief, takes its roughness from the grain (0.7 to 0.86), and the lip, peeled plate and plate back are metal 0.35 to 0.45, darker toward the torn edge (scorch). The peeled plates (`fx_death.gd` `_thick_petal`) now bend once across their middle and end in three uneven teeth, so light breaks across them like bent iron instead of lighting one flat wedge.
2. **Lamps and core dark on the wreck.** The game path does bind the glow floor on a wreck built already dead (a headless probe with an emissive lamp read `fixture_floor` on every wreck room). The lens sat flat at the top of its recess, facing only out of its bezel, so cameras 26 and 60 never saw it, and its floor glow was 0.075. The Interior Kit lens (`interior_kit.py` `fixture`) is now a shallow block standing proud of the bezel lip (sides visible from any angle), for both the ceiling lamps and the reactor slits, and the wreck floor is 0.45 of the lamp's light (0.15, inside R420's 0.25). The V16_37 export has 125 lamp and 60 core faces (was 25 and 12).
3. **Bow black triangles and the starboard chunk wall.** Two causes. (a) A painted Sunward wreck keeps the live plating's shader, which had no back-face depth line, so run 7's fix never reached it; the painted copy now uses the same shader with that line (`fx_hull.gd` `wreck_copy_shader`, made at battle load). (b) The bands of black right triangles were holes: an inside wall lying along the break crosses the wavy tear again and again, and every small inside triangle on the tear was dropped. Such a wall (found on the break's calm surface) now keeps its triangles, each going to the piece its middle lies in, so it parts in whole torn patches (`fx_death.gd` `_inside_piece`). Walls across the break still lose their torn strip.

Cloud proof (Godot 4.7.2): the rebuilt unbaked V16_37 export passes check_export, `death_seam_check.gd` (0 machines split, 0 inside triangles outside their piece), and `authored_interiors_check.gd --open-bays` (97.68 percent of the authored interior kept, was 96.71). `death_interiors_check.gd` has the new checks. The A16 fixture is rebaked (interior_kit.py is a hashed input). [r8_cloud_r7_vs_r8.jpg](r8_cloud_r7_vs_r8.jpg) is the same break at the same frame, run 7 left, run 8 right: unbaked, so the hull is white and nothing glows; it shows the bent toothed petals and the darker finish only. The painted PC pilot is the real proof.

## Run 7

Neon's look at the run 6 pilot (contrib/neon/reviews/look_2966r6_8c686090.md, FIX FIRST) found four things. Sunward only.

1. **Black and white static on torn plate, breach rims and struts.** The run 6 plate finish bent the normal by screen derivatives of the grain's own brightness at full strength, so every 2x2 pixel block got a random normal, and lips and rims were then lit 2.2 to 2.4 times brighter than the plate. The relief now comes from the exterior's own detail normal map (the same map the hull's detail layer uses), sampled with mipmaps on three axes and carried into view space through the surface's own geometry, at the exterior's grain size in game units. The grain is divided by its own mean, so the plate keeps the exterior's dark iron tone, and the lip and rim boosts are gone (the torn edge reads by being smoother and shinier). Cloud proof: [r7_plate_finish_r6_vs_r7_cloud.jpg](r7_plate_finish_r6_vs_r7_cloud.jpg), the same torn plate at the same frame, run 6 left, run 7 right (lavapipe Forward+, unbaked geometry, so the exterior is white; the painted look is the PC pilot).
2. **Lamps and reactor core dark on wrecks.** The death power-down hands the wreck `fx.dark_interior`'s copy of a room material, which has its emission switched off, so the wreck's room shader never got the lamp's emission map or its glow floor. The dark copy now points back at the lit material (`fx_lit_source`), and the wreck's room shader is built from that; the shader still does the dimming, so only the lamp lenses and the core keep their faint glow. `death_interiors_check.gd` now runs the real route (dark copy first).
3. **Black triangles on the bow plate and the starboard chunk wall.** Probing a cloud build of the Vigil at the game's high quality (`wreck_overlap_probe.gd`, now with a quality argument and a winding count) found the plates and room parts touching back to back: hundreds of opposite-facing face pairs at a gap of zero on every piece, and room faces under 1 mm apart. Winding is clean (one stray hull triangle). Wreck pieces and rooms draw both sides, and a back face is shaded dark, so where it tied the lit face in depth it won on whole triangles. A back face on a wreck piece or a wreck room now writes its depth a hair farther (0.015 percent of its distance), so the lit face always wins the tie. Live hulls and live breach rooms write no depth and keep their early depth test (Artoo on PR 3028: the first push also wrote it on live breach rooms; the wreck room shader is now its own variant, `fx_hull.gd` `interior_code`). The exact pilot framing did not reproduce in the cloud (CPU render, different break), so the PC pilot has to confirm the bands are gone.
4. **Soft orange ovals on intact pods, barrels and loose armour.** The run 6 ember vein ran on any scorched plating. It now only runs in the lip band of a real cut mouth (within about a tenth of its radius of the torn edge). Wreck piece skins carry no vein; their torn faces are the slag cap with its own heat seam.

Checks run in the cloud (Godot 4.7.2): death_interiors_check, wounds_v2_check, damage_surface_check, hull_wear_check, first_hit_scars_check, all pass; the new shaders compiled and drew under lavapipe Forward+ (`godot/bench/wreck_split_shot.gd`).

## Run 6

Neon's look at the run 5 pilot found five problems. Each is fixed in the game code, Sunward only. The other factions keep their old look until Ryan OKs this pilot.

1. **Lamps went dark on wrecks.** A wreck switched off every authored emission map. The Vigil's modelled lamp lenses and reactor lens now keep 22 percent of their own emission map on a dark wreck (`fx_hull.gd` `FIXTURE_FLOOR`). Walls have no emission map, so they stay dark.
2. **Orange voxel blocks on the engine pods and gun barrel.** The wreck copy of the live plating kept `fx_v2 = -1` when the ship died without an earlier hit, which ran the old grid of glowing cubes. Wreck pieces now always take the faction's wound profile, and the Sunward and Hullbreaker ember is a thin smooth seam at the scorch's hot core instead of grid cells (`fx_hull.gd`).
3. **Black triangles on the bow plate.** The real pair was the cut lip against the hull plating, not a room or deck face. On a cut across the hull the lip ran from the skin along the cut normal, which lies in the skin's own plane, so the lip band sat on the plating and the two fought for depth and shadow. The lip's inner edge now also steps the authored skin thickness in from the skin, so the band crosses the plate's cut thickness. On the unbaked Vigil cut, lip faces lying on the hull (closer than 0.0002 units) fell from 149 to 21 (`godot/bench/wreck_overlap_probe.gd`). `death_interiors_check.gd` proves it on a fixture ring: with no skin thickness the old lip lies in the skin plane, with the Vigil's thickness no lip triangle is within 20 degrees of it.
4. **Paper breach rims and smooth struts.** Breach rims, the plate's back, frames and the cavity now wear the hull finish (the faction plate tone under the exterior grain and its relief) instead of the painted section layer. The cut edge is bevelled across the plate thickness. Girders are chamfered eight-sided beams. The metal collar is a bent frame of girder lengths, not a round hose. Pipes have eight sides.
5. **Grey slabs and sawtooth spikes at the split.** Torn lips, peeled plates, sealed fragment faces and joint strips wear the same hull finish (`fx_death.gd` SLAG). Each peeled plate is a closed plate with the skin's thickness and ends in two uneven teeth with a notch, not one razor spike.

The hull finish is one shared shader block (`fx_shaders.gd` `PLATE_FINISH`) used by the hull back faces, the breach and the split. It reads the faction's `wound.plate` tone in `faction_looks.json` (Sunward: the iron hull mid cluster #434242 from the Sunward paint stack) and the same grain map and grain size as the exterior detail layer.

### Checks

Headless in the cloud on Godot 4.7.2: `death_interiors_check.gd` with the new lip, petal, lamp and plate checks; `authored_interiors_check.gd` on the rebuilt unbaked V16_37 export (`--open-bays`); the full headless list in `godot/tools/ci/godot_checks.txt`. See the pull request for results.

### Still to show

The painted pilot on the GPU lane, same frames as run 5 (split fore and aft and the breach at cameras 26 and 60), with the r5 frames beside them.

## Run 5

The Vigil's mapped room surfaces now keep their own albedo, normal and ORM in live breaches and in wrecks. The shader darkens the room into depth without projecting a second colour layer or orange fill over it. The untextured liner and older room exports keep their fallback. The four room samplers use anisotropic mipmaps.

The [Vigil build sheet](../../../tools/blender/build_sheets/ships/voidsworn_S10.py) and [Sunward room kit](../../../tools/blender/kits/voidsworn/rooms.py) now put the orange light behind modeled iron bezels. Only the service lamp and reactor lens materials emit. The metal trim still tiles at 1024 px, about 1280 texels per world unit on this cruiser. The lenses have separate 256 px charts. Doubling the metal trim to 2048 is not warranted for this pilot before seeing the same pixels with the corrected shader. Measure a capital separately.

The bow deck had 49 overlapping slab-to-frame face pairs and 85 overlapping pairs within its old girders. Both counts are zero after seating the ribs into the slab and making each web and flange one mesh. The sheet's frame collars and the reactor barrel also no longer need closed faces between adjacent sections.

The unbaked Stage 7 geometry pilot and checksums are in `board/issue-2966/pilots-r5`. It has 121,296 triangles, including 40,316 authored interior triangles across 10 surfaces. The export and Blender audit passed. The Godot cut retained 96.71% of the authored interior area. The seam check found no split machinery or interior triangles outside the hull. The nine room materials also exported to glTF in a separate trim check, with varying emission only on the two lens materials. The A16 fixture record is fresh. Nothing was installed.

### GPU proof still to capture

Lane E cannot run the painted bake or capture. Run the V16_37 pilot on the GPU lane and run `authored_interiors_check.gd` on the painted GLB with `--require-paint` before review.

- Compare the run 4 painted split at camera 26 and FOV 20 with the same row in run 5. The run 4 file is `pilot_20261205_r4_3f28e1b7/frames_pilot/d2966_V16_37__c26.png` under `relay_stage_2966`.
- Use `close_20261205_r4_3f28e1b7/frames_pilot` from the same relay stage for the FOV 10 fore, aft and breach frames. Match the camera, row and frame from `job2966r5/moments_2966close.json`. Keep native pixels and take one matched 2x crop over the fore room ribs. Save the marked proofs and their provenance sidecars in the issue's `shots` folder.
- The other ships, including H10_23, stay unchanged until the Sunward review.

## Run 4

This is the Sunward geometry pilot, not a fleet rollout or a visual approval. The unbaked export is staged at `board/issue-2966/pilots-r4` with `pilots_sha256.txt`. Nothing was installed. The approved look is [INT-SUN](../issue-2966-codex/INT-SUN.png).

## What changed

Issue 2866's [surface probe](../issue-2866-codex/V16_37_r7_interior_surface_data.png) traces broad flat faces to the generated cap. On this v1 ship, that cap includes a backing and sloping liner, not a Stage 7 joint strip. The old authored room volumes were also closed boxes. [The Vigil build sheet](../../../tools/blender/build_sheets/ships/voidsworn_S10.py) now gives the rooms a passage, open side bays, thick bulkhead throats, plated floors, machinery and cable runs. The shared interior kit builds those parts using the Sunward profile and records the skin's authored thickness. At a tear, that export gets the welded edge and torn plating, with no backing or generated liner across the opening. The old installed model and all other ships keep their previous route.

The geometry export has 120,364 triangles, including 39,384 interior triangles across nine interior surfaces. The manifest and export gate are beside the pilot. The V16_37 headless cut retains 96.26% of the authored interior against a 90% floor. The seam check found no interior triangles outside the skin and no split machinery. The cut-face UV check rejects faces below the hull's texel density or above 1.25:1 stretch. The unbaked pilot proves the mapping geometry and the fixture exercises the density threshold with known texel counts. The painted pilot still needs to prove the comparison against its actual atlas and trim.

## Still to show

- Bake and export only V16_37 on a GPU lane. Run `authored_interiors_check.gd` on the exported GLB with `--require-paint` so missing maps cannot pass. Keep the pilot out of the installed fleet.
- Compare the cut and one room breach at camera 26 with INT-SUN and the r8 wreck. The matched r8 still is `job2866r8/lb_home_close/runs/79a9fb7d_99e57805_cbc60630/moments/d2866_V16_37__c26.png`. Its row uses a 20 degree field of view, focuses the target and takes the still at split +2.0 s. Capture from the build that includes 2886 and keep the provenance.
- Run 5 should isolate H10_23's black patches. Its [probe](../issue-2866-codex/H10_23_r7_interior_surface_data.png) confirms near contacts between cap faces and the skin, but the lit patches have not been pinned to those contacts. H10_23 was not changed.
