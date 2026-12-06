# V16_37 wreck pilot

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
