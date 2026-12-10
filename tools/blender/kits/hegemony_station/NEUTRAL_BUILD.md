# Neutral station pilot | Refs #2486, #2924

Status: pilot bake, not installed. The original T2 and outpost build sheets remain the shape authority. The [accepted T2 plan](../../../../contrib/muse/design/station_concept_2026_11/station_T2_scale.jpg) and [existing top](../../../../docs/shots/look_bench/station/sheet_top.png), [side](../../../../docs/shots/look_bench/station/sheet_side.png), [underside](../../../../docs/shots/look_bench/station/sheet_underside.png), [end](../../../../docs/shots/look_bench/station/sheet_front.png) and [cutaway](../../../../docs/shots/look_bench/station/sheet_inside.png) describe the unchanged masses. [S1 close](../../../../docs/shots/issue-2486-codex/station_r2_S1_close.png) is a finish reference only.

| Asset | Route per part | Inside | Paint stack | Budget |
| --- | --- | --- | --- | --- |
| `station_T2` | Keep the hub drums, stepped bearings, habitat ring, rig arms, spires and moving radiator from the current kit. Fit raised lap plates, short weld seams and proud rivet heads at service joints. | Keep the inner shell, bulkheads and decks. Add framed machinery, stacked racks and ribs in drums, ring and dock arms. | Weathered neutral zinc grey, graphite recesses, pale replacement plates and warm-white dock lamps. PBR stack with occlusion, bare fasteners and soot at the damaged side. | Full span 99.2 at unit scale, same board size and origin. Large 4K exterior maps, shared 1K interior trim. Compare with installed 79,689,820 bytes and 702,516 triangles. |
| `station_outpost` | Keep the compact drum, arms and single spire from the outpost kit. Use the same neutral parts and texture scale. | Decks, brackets and a small mechanical bay, no added debris. | Same stack and dock lamps. | Same kit-to-world factor and existing fitted board path. Map band follows the exported span. |
| `station_T2_broken` | Keep the hub, spires and rigs. Snap four contiguous ring sectors, tilt a whole pressure corridor inward and drift it with loose plating. | Show lined walls, deck ribs, broken ribs and service trunks through both torn ends. | Broad graphite scorch grades into heated steel around both attached breaks. Bare torn lips, mostly dead lamps and a few dim cold ports. No persistent fire. | Same origin, world scale and structure extents as T2, with the debris contained inside the original ring footprint. |

Differences from the S1 picture are intentional. The real T2's asymmetric arms, tall towers, existing damage and bearing gaps stay where they are. The kit uses layered service metal, not the reference's exact plate pattern. The wreck cuts the ring, not the hub, so the two variants read differently without becoming different stations. The repair yard is a separate prop, not part of the station export.

Anchor roles follow the actual station hardware. There are hull contacts, seams, board/dock sockets, light fixtures and attitude thruster exits, not invented ship weapons or a main engine. Source geometry, fitted anchors, map roles, interior roles, bounds and export costs are recorded with each GLB. VRAM estimates distinguish block-compressed textures with mipmaps from geometry buffers and do not stand in for the measured scene gate.

The modeled laps, fasteners and welds (R549) stay in each export's `_joints` mesh. Run 7 (issue 2924): the station and yard outside metal is painted by the ships' own stage 5 bake, `shared/paint_stack.run` through `shared/prop_finish.py`, with the neutral faction stack in `kits/neutral/stack.py`. That gives the same layers a ship gets at the same scale: plate value steps per real plate, rivets, grain, scuffs, grime, occlusion and edge wear, in a neutral metal darker than bone and between the factions. The export bakes several atlas groups (`<code>_g<i>_hull_mat` and `_parts_mat`) so each keeps the battleship texel density. Wreck scorch comes only from the shared wound contract (`godot/fx/faction_looks.json` `_neutral`): a burn amount per vertex around each real break, exported as `_PS_SCORCH` and baked as soot with a heat-tinted shoulder. There is no scorch paint zone. The ship wound treatment has a jagged curled lip, dark liner and exposed ribs, with no ongoing heat glow.

The drum bands, T2 habitat ring and dock collars use real bezels with inset panes and unpowered bays. The brightest intact pane is 0.42 linear, below the ships' 0.8 glow threshold. The broken station has mostly dark windows and a few dim cold lights. In T2's broad observation opening, smaller bays flank a service hatch and two vent banks. The legacy station builders keep their old defaults.

The kit's `neutral_pilot.bat check` rebuilds all three exports in TEMP. It retains the station's higher detail floor on visible exterior paint. `check_export --station --selftest` checks the exported profiles, reads the joint triangles, and checks pane and frame counts, moved wreckage, scorch and the lamp budget. It rejects flattened joints, overbright ports, ports without their bezels and a wreck with its scorch removed.

The Board's run 6 comparison uses `neutral_shipyard/pilot_run.bat capture` with `SHIPYARD_BOARD_RUN=6` after green checks and review. It shows T2, T2 broken, S2 and S2w at cameras 26 and 170 with V17_37 and H10_23, under one lighting rig. The station-only pilot still checks fitted wounds and the shared death cut readback. Neither route installs the scratch assets or touches game GLB or SCN files.

## Measured pilot export budget

| Asset | Triangles | GLB MiB | Estimated texture VRAM MiB | GLB geometry buffers MiB |
| --- | ---: | ---: | ---: | ---: |
| Installed `station_T2` | 702,516 | 76.00 | 144.00 | 65.76 |
| Neutral `station_T2` | 680,740 | 64.14 | 68.00 | 62.94 |
| Neutral `station_outpost` | 195,940 | 18.61 | 68.00 | 17.41 |
| `station_T2_broken` | 653,948 | 61.63 | 68.00 | 60.42 |

Texture memory assumes BC5 or BC7 with full mip chains and counts each embedded image once per asset. Geometry is reported separately from the GLB and does not include Godot LOD indices or runtime packing. All three use the same neutral paint. The full-size outpost GLB is in the 4K band and is scaled down by the existing board fit where needed. Its texture set is reused across the exterior surfaces rather than split by part or zone.

The per-asset `manifest.json`, `detail_check.json` and `export_check.json` are generated next to the scratch GLBs. No game asset or board rule was replaced. A later install will need to consume the neutral finish in the asset root rather than reuse the legacy Directorate paint override.

Run 6 visible-skin checks read 4.40 / 0.189 / 0.236 on T2, 4.01 / 0.181 / 0.233 on the outpost and 4.30 / 0.183 / 0.236 on the wreck (normal degrees, albedo contrast, roughness spread). Every anchor remains on its fitting.
