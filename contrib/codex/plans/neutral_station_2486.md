# One neutral waystation | Refs #2486

Run 1 is **concept, not built**. My pick is **ST-A, Habitat Ring**. The open center and thick ring still read at cam 170, and the paired docking arms tell you what the station does before you zoom in. ST-B puts ship repair first. ST-C puts shelter first. All three are pre-war structures used by every side, not faction variants.

## Build only after Ryan picks

- **ST-A:** Reuse the station kit's drum, collars, arms, hatches and airlocks. Build a thick segmented habitat ring around the spindle. Keep the ring openings clear and give the docking arms working sockets.
- **ST-B:** Reuse the kit's crane, arm deck, handrails and hangar doors. Build open diagonal trusses, crane rails and a clamped, unpainted civilian hull frame in one bay. Leave the second bay open.
- **ST-C:** Reuse the kit's drum, airlocks and pipe pairs, plus `shared/hull_details.py`'s slatted cassette for the radiators. Build stepped armor, deep refuge berths and a single beacon tower.

Make one neutral kit and one silhouette. Reuse the geometry and paint-stack helpers, not the Directorate stack or another faction's visible styling. Use an authored neutral zinc, ceramic and graphite finish under the R362 hull brightness and rim-light treatment. Use relief and shadow for the battle read, not painted bands. Use the PR 2446 method for detail: review docking lights and openings, panel joints and fasteners, and exposed service interiors in separate close passes, then judge them together. Model structural plate steps, welds and fastener groups where light catches them. Bake finer wear into lossless normal and ORM maps, use the 4K large-object band, calibrate AO light response, generate import LODs and record dock and beacon sockets.

## Replace the station art, not the board rules

Live paths are in `godot/assets/ships/a4_props.gd`.

| Current use | After the pick |
| --- | --- |
| Rig, ring and spire biome hooks | Resolve all three to the same neutral asset. Keep biome ids for rules and saves, but remove their bespoke scene and colored lamp overrides. |
| T2 large terrain cluster | Use the picked station at the large-station scale. Preserve one station per blocked area, board clearance and the existing placement contract. Replace T2 debris with neutral pieces from the picked kit where this path currently uses it. |
| Outpost, small clusters and station holes | Fit the same silhouette, with a lighter detail mesh if needed, using the current cell and bearing fit. Preserve floor lift, the one-station-per-hole rule and no drifting debris on the small outpost. |
| Prefetch and missing-cache fallback | Prefetch the same neutral files the draw path selects. Use a light neutral version if the full cache is missing, then keep only the existing board outline if no model is available. Leave the separate O1_37 teaching objective and historical comparison path alone. |

The battle mockups use the live R491-era nominal span of **46 world units** from `HT.station_length(5)` and **20** per battleship from `HT.drawn_length`, at a reference depth of 170 with a 45-degree field of view. The ship crops are from installed [Hammer](../../../docs/shots/ship_finish_sunward/V17_37_satin.jpg) and [H10](../../../docs/shots/ship_finish_1118/H10_23_satin.jpg) captures. This is a 2D scale comparison, not a camera or mesh-fit test. Legacy T2's recorded mesh width is about 99.2 units, not its nominal size constant. Report actual bounds and check the known station scale exception rather than copying T2's mesh width into the new kit.

After Ryan picks, show the final views before production build or bake (R547). The later build needs fixed cam 170 and 26 captures beside both ships, plus the scale, footprint and one-station-per-hole checks.
