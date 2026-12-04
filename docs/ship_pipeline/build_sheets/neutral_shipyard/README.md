# S2 and S2w | battle shipyard build sheet

Refs #2924, run 4. Pilot bake, not installed. The shape reference is the live campaign shipyard, not the earlier S2 concept art. The yard is neutral and the hull in it is unfinished civilian structure, not a member of the fleet.

## Layout and route per part

| Assembly | Map stop and SY-A reference | Build route and inside |
| --- | --- | --- |
| Gantry | Five portals make four open bays. Two upper and two lower longitudinal trusses. | Four chords with paired braces, bolted fishplates at each lattice node, segmented cap strips and routed conduits. The neutral kit uses the station's shared box, rod, handrail and machinery parts. |
| Work deck and cradle | Dark deck with thin rail lines, central plated cradle under the hull. | Stepped covers with cut-in panel gaps over a cross-member frame, rail stops and tie-downs. Four twin-cylinder jaw clamps stay mounted to the deck and hull. |
| Tower pair | One at either end of the same long side, with windows and red warning lamps. | Ribbed bases, cabin deck behind recessed individual panes, sill and mullions, shared pressure doors and service piping. |
| Service module | One long side opposite the towers, at mid-height. | Supported walkway and pressure module, radiator fins, maintenance hatches and paired pipes. Four grated maintenance catwalks at the work floor carry tether rails and two shared cargo jibs. |
| Trolley and plate | Bridge rides both top rails. Winch lowers a plate onto an open frame. Partial roof plates leave the yard open. | Roller bogies, rail seats, a wound cable drum, twin lines, grapple and rigged plate. Three segmented upper cover runs. |
| Work and warning lights | Four corner lights face into the work. Red towers and amber roof beacons blink. | Recessed fixtures and seated lens anchors, plus eight work and hazard fittings at the catwalks. SY-A's warm floor wash comes from the corner lights. |
| Partial neutral frame | Plating goes onto the frame. | Tapering keel, eight rib hoops, decks, purlins and cable runs. Offset incomplete plate runs keep the ribs readable. No weapons, insignia or completed drive. |
| Shear, folded bridge and scraps | S2w keeps the two towers, clamps, far rail and most portals. | The near rail loses two adjoining upper spans. One post buckles below mid-height, a roof truss snaps inward, and the crane wing folds down. A fallen span crosses the torn deck approach. Chords have hollow mouths, torn skins use the shared thick torn-plate fitting, and six scraps drift near the frame. No flame. |

INSIDE is part of the model. The opening cuts through the deck covers and their backing. It exposes cross members, bent ribs and torn pipe runs instead of a black panel. The hull under construction has open hoops, stringers and a deck. The broken truss ends use neutral exposed lips, dark throats and bent frame ribs. There is no runtime breach or weapon contract for this scenery.

## Paint stack and budget

Real welds, plate steps and fasteners still do the large and close reads. The neutral station finish uses satin zinc-grey structure, warm off-white covers and graphite recesses. Connected plates vary gently in value. Wear highlights only checked machined chamfers, and grime follows shelter from nearby geometry. Cold graphite scorch and muted heat tints are assigned to actual torn skin and deformed steel. The lossless world-space trim keeps run 3's fine pits on a 0.96-unit repeat, without painted seams or low-frequency noise. Normal and ORM use lossless 4096 maps, with AO-light affect 0.45 and generated import LODs in the pilot importer.

The 63-unit rail span gives a roughly 72-unit overall yard, in the station band. Both variants keep the same origin and use a 19-hex large-station candidate footprint with a 30-degree bearing, not a one-hex outpost. The export checker reports measured bounds, triangle count, GLB bytes, and a texture and vertex VRAM estimate. The candidate check does not authorize use in a smaller hole or at an arbitrary bearing.

| Run 4 scratch export | Triangles | GLB | Estimated BC VRAM | Checked chamfer faces | Godot import LODs | Fitted anchors |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| S2 | 410,984 | 60.27 MiB | 113.03 MiB | 59,356 | 145 | 24 seated, 0 off hull |
| S2w | 395,684 | 58.82 MiB | 111.52 MiB | 55,936 | 167 | 26 seated, 0 off hull |

Both exports measure 71.67 by 35.73 units on the board plane and 31.33 units tall. Both have 0.91 units of sampled edge clearance at the candidate bearing. Both pass the unchanged surface-detail floor with 1.67 degrees of relief, 0.145 to 0.146 albedo contrast and 0.156 roughness spread. The exported albedo trim measures 6.48/255 brightness spread at twice the close camera sampling rate and 1.19/255 at twice the battle camera sampling rate, before lighting. The Board pilot is still the visual verdict. The VRAM figures use mipped BC textures plus exported vertex and index bytes. The Board pilot records texture allocation separately from total scene video memory.

## Changes from the picture

- From the 2486 concept, replace the two-spine layout with the exact campaign topology. Retain the neutral worn finish and cold wrenching damage idea.
- Keep campaign proportions close to the 6.4 by 3.0 by 2.8 gantry. Use SY-A's layered dark work deck, rail lines and repeated side posts. Crop away its oversized presentation floor.
- Complete the map's implied plated work with a visibly partial, clamped frame and a rigged plate. Expand plain map boxes into working housings without filling the open centre.
- On S2w, concentrate the collapse on the camera-side approach and open the deck underneath it. Keep the towers and clamps fixed and the unfinished hull supported. Kill the work and hazard lights and tower windows. One intermittent red warning light remains.
- The run 3 close camera was above the roof. Rays into the diagonal hit the unlit side of `portal_1` at about 8 units, not the deck. The cyan pixel was the overlay for `anchor_clamp_+11.8_+1`, projected through that foreground steel. Run 4 puts the close eye below the roof and reports the anchor count without drawing dots over the image.

The pilot compares S2 and S2w against two installed faction hulls, at c170 for the whole prop and c26 for a work-area crop. Use the exact assets from the checked build, labelled with code and revision and "pilot bake, not installed". Do not add them to the game or touch either campaign reference.
