# Neutral station pilot | Refs #2486

Status: pilot bake, not installed. The original T2 and outpost build sheets remain the shape authority. The [accepted T2 plan](../../../../contrib/muse/design/station_concept_2026_11/station_T2_scale.jpg) and [existing top](../../../../docs/shots/look_bench/station/sheet_top.png), [side](../../../../docs/shots/look_bench/station/sheet_side.png), [underside](../../../../docs/shots/look_bench/station/sheet_underside.png), [end](../../../../docs/shots/look_bench/station/sheet_front.png) and [cutaway](../../../../docs/shots/look_bench/station/sheet_inside.png) describe the unchanged masses. [S1 close](../../../../docs/shots/issue-2486-codex/station_r2_S1_close.png) is a finish reference only.

| Asset | Route per part | Inside | Paint stack | Budget |
| --- | --- | --- | --- | --- |
| `station_T2` | Keep the hub drums, stepped bearings, habitat ring, rig arms, spires and moving radiator from the current kit. Fit raised lap plates, short weld seams and proud rivet heads at service joints. | Keep the inner shell, bulkheads and decks. Add framed machinery, stacked racks and ribs in drums, ring and dock arms. | Weathered neutral zinc grey, graphite recesses, pale replacement plates and warm-white dock lamps. PBR stack with occlusion, bare fasteners and soot at the damaged side. | Full span 99.2 at unit scale, same board size and origin. Large 4K exterior maps, shared 1K interior trim. Compare with installed 79,689,820 bytes and 702,516 triangles. |
| `station_outpost` | Keep the compact drum, arms and single spire from the outpost kit. Use the same neutral parts and texture scale. | Decks, brackets and a small mechanical bay, no added debris. | Same stack and dock lamps. | Same kit-to-world factor and existing fitted board path. Map band follows the exported span. |
| `station_T2_broken` | Keep the hub, spires and rigs. Snap four contiguous ring sectors, tear the exposed ends and drift fragments inside the missing arc. | Show lined walls, deck ribs, broken ribs and service trunks through the open ends. | Dark localized burns, bare torn edges, mostly dead lamps with a few dim cold lamps. No persistent fire. | Same origin, world scale and structure extents as T2, with the debris contained inside the original ring footprint. |

Differences from the S1 picture are intentional. The real T2's asymmetric arms, tall towers, existing damage and bearing gaps stay where they are. The kit uses layered service metal, not the reference's exact plate pattern. The wreck cuts the ring, not the hub, so the two variants read differently without becoming different stations. There is no repair yard in this run.

Anchor roles follow the actual station hardware. There are hull contacts, seams, board/dock sockets, light fixtures and attitude thruster exits, not invented ship weapons or a main engine. Source geometry, fitted anchors, map roles, interior roles, bounds and export costs are recorded with each GLB. VRAM estimates distinguish block-compressed textures with mipmaps from geometry buffers and do not stand in for the measured scene gate.

Run 4 removes the second set of joints from the paint (R549). Exterior and exposed-room maps repeat only oxidation, pitting and coat variation. The lap edges, fastener heads and weld stitches get their finish on the actual fitted faces. Each export keeps those faces in its `_joints` mesh with the same exterior material. `check_export --station --selftest` checks the embedded maps and reads the actual triangles to verify closed, raised laps, fasteners and stitches for every fitted joint. It rejects both a planted texture-only seam and flattened joint geometry.

The kit's `neutral_pilot.bat check` rebuilds and verifies all three exports into a fresh TEMP folder. Its `capture` mode is for the Board's PC queue after green checks and review. It draws the installed baseline GLB and renders the candidates using the same battle camera and lights. The anchor view uses the same rendered-triangle probe as `anchor_overlay` with a tighter station tolerance. It also shows a fitted metal wound and the shared death cut. The launcher does not invoke the legacy install route or touch GLB and SCN files in the game.

## Measured pilot export budget

| Asset | Triangles | GLB MiB | Estimated texture VRAM MiB | GLB geometry buffers MiB |
| --- | ---: | ---: | ---: | ---: |
| Installed `station_T2` | 702,516 | 76.00 | 144.00 | 65.76 |
| Neutral `station_T2` | 655,336 | 70.22 | 68.00 | 58.51 |
| Neutral `station_outpost` | 187,564 | 27.98 | 68.00 | 16.27 |
| `station_T2_broken` | 627,756 | 67.84 | 68.00 | 56.13 |

Texture memory assumes BC5 or BC7 with full mip chains and counts each embedded image once per asset. Geometry is reported separately from the GLB and does not include Godot LOD indices or runtime packing. Run 4 keeps the triangle counts and estimated texture memory from run 3. The irregular weather maps take more disk space than the former panel tile, and T2 still comes in under the installed GLB. All three use the same neutral paint. The full-size outpost GLB is in the 4K band and is scaled down by the existing board fit where needed. Its texture set is reused across the exterior surfaces rather than split by part or zone.

The per-asset `manifest.json`, `detail_check.json` and `export_check.json` are generated next to the scratch GLBs. No game asset or board rule was replaced. A later install will need to consume the neutral finish in the asset root rather than reuse the legacy Directorate paint override.
