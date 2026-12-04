# Neutral waystation and shipyard | Refs #2486

Run 2 is **concept, not built**. Keep today's waystation (S1), add the ST-B orbital repair yard (S2), and give each a recognizable wreck (S1w and S2w). Both structures are neutral across all factions. ST-A and ST-C are retired directions. The [run 2 concept sheet](../../../docs/shots/issue-2486-codex/neutral_station_r2_sheet.png) is for Ryan's OK before a build. The exact Codex image generation prompts and reference revisions are in the picture sidecars.

## S1 keeps today's shape

Keep the geometry layout, part seams, mounts, pivots and broad footprint of the existing kit. The sheet shows the currently installed T2 shape: open drum, ring, docking spine and service towers. Bring the same finish to the rig, ring and spire paths and the fitted outpost without replacing their silhouettes or merging their IDs.

| Layer | Later build direction |
| --- | --- |
| Surface | On the drum, ring segments, spine decks and tower faces, replace the flush engraved grid with shallow lap plates, real stepped joints, short weld beads and groups of fasteners at flanges. Keep existing hatches, crew windows, railings and openings. Use geometry where it catches light at camera 26. |
| Color and wear | Make a neutral station profile using the shared paint-stack helpers. Replace the private Hegemony stack and its blue module overrides in the station production finish with matte zinc-grey structure, weathered off-white ceramic covers and dark graphite service bays. Use small, useful replacement plates, worn contact edges, and grime where it collects. No Directorate crest, blue bands, borrowed faction patterns or painted contrast bands. |
| Normal and ORM | Remove the engraved seam relief. Bake weld grain, worn edges and fine pitting in a lossless normal map. Use ORM for satin plate, rough recessed grime and bare metallic fasteners. Keep depth in actual seams and frames. |
| Windows, lamps and runtime finish | Replace blue `hwin` glazing and faction-tinted kind lamps with small recessed ivory work lamps and graphite mullions. Keep the existing scene selection and fit. Route the station through an authored neutral hull finish rather than `look.hull(source, "hegemony", true)` in `a4_props.gd`. Keep faction paint and ship palettes untouched. |

## S2 is a working repair yard

Reuse the station kit's arm decks, airlocks, service doors, handrails, pipe pairs, cranes and berth fittings. Make two parallel utility spines and three cross trusses from shared steel profiles, flanged joints and the kit's deck parts. Put rail cranes on the spines and keep the two open bays visible from the battle camera. In one bay, clamp a civilian hull to four hard mounts, leave ribs and decks exposed, and hang a real plating patch from a crane. Keep the other bay clear with its clamps parked. Give the crew a maintenance route through the spines. A tinge of worn safety ochre belongs only on moving hardware.

Both structures and their solid debris get the same R362 hull lighting, brightness band and rim response as nearby ships with their own neutral paint. Use the ship detail floor (RULEBOOK 5.18): 4K large-object maps, lossless normal and ORM, calibrated AO light response and import LODs. Record crane pivots, dock and clamp sockets, beacons, and service lights. Check the joints and fasteners, light fittings, and exposed interiors at camera 26, then check the main shapes and open bays at camera 170. Contrast comes mainly from relief, material and shadow (R523).

## The wrecks share a damage kit

- **S1w** loses one arc of the lower ring and bends the adjoining support. Keep the existing ring opening, drum, towers and spine. Show torn deck ribs, peeled metal, dark burn scars at the drum base and a small cluster of fragments in the break.
- **S2w** shears the outer right truss and ruptures the lower crane rail at the same breach. Fold the crane boom, keep the corner blocks and left bay readable, and leave the civilian hull cold in its clamps. Float a few restrained scraps inside the right bay.
- Reuse `Parts.torn_plate`, `Parts.bent_stub`, damaged deck and arm ends, and snapped ribs from the station and ship kits. Use the existing metal hit damage labels for scar, opening and exposed interior, plus the solid fragment roles from the wreck crumble. Put seams at structural joints. Keep the main pieces fixed where they broke, and reuse only the slow settling and bounded drift for small debris. No collapse onto the center, live ship-death event, repeated blast, or flames. Lamps are dead or a few cold service points. Honor Reduce motion for drift and any later flicker.
- Give every variant the parent's placement origin, blocker cells, and standing clearance. Keep debris inside the already-blocked footprint, excluded from fit bounds and picking. Small fitted outposts stay debris-free.

## Suggested map mix

| Existing map or context | First pick |
| --- | --- |
| Teaching station and Hold the Station encounters | **S1.** Keep the live objective visually distinct from a wreck. Leave the separate O1_37 objective and fallback paths alone. |
| Contested world station maps and ordinary station holes | **S1.** Use today's large or fitted outpost path, as appropriate. |
| Asteroid frontier station maps | **S2** on the existing 19-hex station cluster. Use it as the matching visual for actual Shipyard and Repair Dock stops if those screens get a structure view later. It grants no repair action on a battle map. |
| Old battlefield station maps that are not Hold the Station | **S1w** as the normal derelict. **S2w** as the rarer abandoned repair yard on another existing large station footprint. On graveyard maps with no suitable existing station blocker, leave ordinary hulks alone. |
| Other maps, including belt, storm and planet maps | Keep their existing props. Do not add station cells just to place one of these structures. |

Choose visuals from region and map context, never owner faction. Keep seeded choices stable. No changes to movement, line of fire, enemy selection, saves or encounter rules are proposed.

## What the pictures prove

The battle panels use the R491-era hull-table comparison of **46 world units** for the nominal large station reference and **20** for each battleship. At depth 170, 45 degrees and 1080 px high, that projects to **353 px** and **153 px** respectively. The intact and broken art in each pair use the same scale. The ship crops are from installed [V17_37 Hammer](../../../docs/shots/ship_finish_sunward/V17_37_satin.jpg) and [H10_23](../../../docs/shots/ship_finish_1118/H10_23_satin.jpg) captures.

This is a 2D scale comparison. The installed T2 mesh is about **99.2 units wide** at unit scale on the 19-hex cluster. S1 keeps those installed dimensions in the build. The fitted outpost and void holes are sized by their cells. Do not infer an actual mesh width or footprint from the nominal artwork span, or rescale T2 to fit the concept. For S2, measure the built bounds and approve the fit against its actual blocker cells. Preserve one structure per blocked area, bearing fit and grid clearance.

Before a final build or bake, show Ryan the exact planned views per R547. The later build needs real fixed camera 170 and 26 captures beside both ships, a footprint and clearance check on the 19-hex cluster and fitted holes, and confirmation that no wreck fragments drift into playable cells.
