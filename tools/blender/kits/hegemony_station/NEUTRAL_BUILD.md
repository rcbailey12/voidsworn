# Neutral station pilot | Refs #2486

Status: pilot bake, not installed. The original T2 and outpost build sheets remain the shape authority. The [accepted T2 plan](../../../../contrib/muse/design/station_concept_2026_11/station_T2_scale.jpg) and [existing top](../../../../docs/shots/look_bench/station/sheet_top.png), [side](../../../../docs/shots/look_bench/station/sheet_side.png), [underside](../../../../docs/shots/look_bench/station/sheet_underside.png), [end](../../../../docs/shots/look_bench/station/sheet_front.png) and [cutaway](../../../../docs/shots/look_bench/station/sheet_inside.png) describe the unchanged masses. [S1 close](../../../../docs/shots/issue-2486-codex/station_r2_S1_close.png) is a finish reference only.

| Asset | Route per part | Inside | Paint stack | Budget |
| --- | --- | --- | --- | --- |
| `station_T2` | Keep the hub drums, stepped bearings, habitat ring, rig arms, spires and moving radiator from the current kit. Fit raised lap plates, short weld seams and proud rivet heads at service joints. | Keep the inner shell, bulkheads and decks. Add framed machinery, stacked racks and ribs in drums, ring and dock arms. | Weathered neutral zinc grey, graphite recesses, pale replacement plates and warm-white dock lamps. PBR stack with occlusion, bare fasteners and soot at the damaged side. | Full span 99.2 at unit scale, same board size and origin. Large 4K exterior maps, shared 1K interior trim. Compare with installed 79,689,820 bytes and 702,516 triangles. |
| `station_outpost` | Keep the compact drum, arms and single spire from the outpost kit. Use the same neutral parts and texture scale. | Decks, brackets and a small mechanical bay, no added debris. | Same stack and dock lamps. | Same kit-to-world factor and existing fitted board path. Map band follows the exported span. |
| `station_T2_broken` | Keep the hub, spires and rigs. Snap four contiguous ring sectors, tear the exposed ends and drift fragments inside the missing arc. | Show lined walls, deck ribs, broken ribs and service trunks through the open ends. | Dark localized burns, bare torn edges, mostly dead lamps with a few dim cold lamps. No persistent fire. | Same origin, world scale and structure extents as T2, with the debris contained inside the original ring footprint. |

Differences from the S1 picture are intentional. The real T2's asymmetric arms, tall towers, existing damage and bearing gaps stay where they are. The kit uses layered service metal, not the reference's exact plate pattern. The wreck cuts the ring, not the hub, so the two variants read differently without becoming different stations. There is no repair yard in this run.

Anchor roles follow the actual station hardware. There are hull contacts, seams, board/dock sockets, light fixtures and attitude thruster exits, not invented ship weapons or a main engine. Source geometry, fitted anchors, map roles, interior roles, bounds and export costs are recorded with each GLB. VRAM estimates distinguish block-compressed textures with mipmaps from geometry buffers and do not stand in for the measured scene gate.

The modeled laps, fasteners and welds (R549) stay in each export's `_joints` mesh. The station and shipyard use the same clean neutral steel from the S2 run 3 pilot. Broad value changes follow connected plates and fitted metal. Grime is shaded only where real geometry shelters the metal. The repeating maps only carry mill pitting at about .002 world units, with more normal relief and roughness spread for the station to preserve its run 5 detail. Burnt metal is confined to the torn ends and drifting sheets. The rest of the broken station keeps the intact steel coats.

The drum bands, T2 habitat ring and dock collars use real bezels with inset panes and unpowered bays. The brightest intact pane is 0.42 linear, below the ships' 0.8 glow threshold. The broken station has mostly dark windows and a few dim cold lights. In T2's broad observation opening, smaller bays flank a service hatch and two vent banks. The legacy station builders keep their old defaults.

The kit's `neutral_pilot.bat check` rebuilds and verifies all three exports in TEMP. `check_export --station --selftest` checks the mill-finish maps, reads the actual joint triangles, and checks pane and frame counts and the lamp budget. It rejects planted seams, flattened joints, overbright ports and ports without their bezels. Both kit selftests now check pixel-scale variation in albedo, roughness and normal at cams 26 and 170, as well as broad unmasked albedo variation. With no mipmaps, the run 6 T2 maps failed the new cam 26 check in all three channels, with 84 to 90 percent of samples over the per-pixel limits. The source maps keep 3.21 degrees of normal relief and .158 roughness spread, up from 2.75 and .149 in run 5.

`capture` is for the Board's PC queue after green checks and review. The raw station GLB import had no mipmaps. The pilot now builds mip chains for the skin and interior, then uses the same anisotropic filtering as the ships. The headless import exercises the same path. The 2836 key stays fixed at cams 26 and 170, and the wreck uses T2's lit bearing instead of the old shadow-side bearing. The close wreck camera still targets the snapped end. The pilot draws the installed baseline and candidates, checks anchors against the hull triangles, and shows a fitted wound and the shared death cut. It saves each candidate's cam 26 at native 1920x1080 as `<code>_cam26_native.png`, with `station_cam26_index.png` at 1280x720 and provenance sidecars. The launcher does not install assets or touch game GLB and SCN files.

## Measured pilot export budget

| Asset | Triangles | GLB MiB | Estimated texture VRAM MiB | GLB geometry buffers MiB |
| --- | ---: | ---: | ---: | ---: |
| Installed `station_T2` | 702,516 | 76.00 | 144.00 | 65.76 |
| Neutral `station_T2` | 680,620 | 67.90 | 68.00 | 60.18 |
| Neutral `station_outpost` | 195,868 | 24.51 | 68.00 | 16.80 |
| `station_T2_broken` | 650,608 | 65.34 | 68.00 | 57.62 |

Texture memory assumes BC5 or BC7 with full mip chains and counts each embedded image once per asset. Geometry is reported separately from the GLB and does not include Godot LOD indices or runtime packing. All three use the same neutral paint. The full-size outpost GLB is in the 4K band and is scaled down by the existing board fit where needed. Its texture set is reused across the exterior surfaces rather than split by part or zone.

The per-asset `manifest.json`, `detail_check.json` and `export_check.json` are generated next to the scratch GLBs. No game asset or board rule was replaced. A later install will need to consume the neutral finish in the asset root rather than reuse the legacy Directorate paint override.
