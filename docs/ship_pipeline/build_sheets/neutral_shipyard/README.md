# S2 and S2w | battle shipyard build sheet

Refs #2924, run 3. Pilot only. The shape reference is the live campaign shipyard, not the earlier S2 concept art. The yard is neutral and the hull in it is unfinished civilian structure, not a member of the fleet.

## Layout and route per part

| Assembly | Map stop and SY-A reference | Build route and inside |
| --- | --- | --- |
| Gantry | Five portals make four open bays. Two upper and two lower longitudinal trusses. | Neutral lattice with four chords, paired braces, flanged shoes and splice plates, bolted and welded. Serviced from the lower work deck and side catwalk. |
| Work deck and cradle | Dark deck with thin rail lines, central plated cradle under the hull. | Boxed deck over cross members, removable steel covers, tie-downs and four jaw clamps attached to the deck and the hull sides. |
| Tower pair | One at either end of the same long side, with windows and red warning lamps. | Ribbed bases, cabin deck behind recessed individual panes, sill and mullions, shared pressure doors and service piping. |
| Service module | One long side opposite the towers, at mid-height. | Supported walkway and pressure module, radiator fins, maintenance hatches and shared handrails and paired pipes. |
| Trolley and plate | Bridge rides both top rails. Winch lowers a plate onto an open frame. Partial roof plates leave the yard open. | Roller bogies and rail seats, cross bridge, winch, twin lines, grapple and rigged plate. Three segmented upper covers. |
| Work and warning lights | Four corner lights face into the work. Red towers and amber roof beacons blink. | Recessed lenses in real metal fixtures, separate seated points with targets and cadence. SY-A's warm floor wash comes from the corner work lights. |
| Partial neutral frame | Plating goes onto the frame. | Tapering keel, six open rings, decks, purlins and cable runs. Offset incomplete plate runs keep the ribs readable. No weapons, insignia or completed drive. |
| Shear, folded bridge and scraps | S2w keeps the two towers, cradle, clamps and most portals. | The service-side upper rail loses one bay. One top post and bridge wing fold down at the shear. Torn ends reveal steel walls and inner frame. Small thick scraps borrow the shared torn-plate fitting and drift on bounded loops. No flame. |

INSIDE is part of the model. The deck has cross members, the service module has pressure doors and external supply and return pipes, and the hull under construction has actual open hoops, stringers and a deck. The shear shows loaded hollow chords, cut skins and their ribs. There is no simulated pressure room, runtime breach or weapon contract for this scenery.

## Paint stack and budget

Real welds, plate steps and fasteners still do the large and close reads. The neutral station finish uses satin zinc-grey structure, warm off-white covers and graphite recesses. Connected plates vary gently in value. Wear highlights only checked machined chamfers, and grime follows shelter from nearby geometry. The lossless world-space trim carries very fine pits on a 0.96-unit repeat, without mottling, painted seams or low-frequency noise. Oxide alignment ticks and fitted lamps keep their existing accents. Nothing is projected from the reference. Normal and ORM use lossless 4096 maps, with AO-light affect 0.45 and generated import LODs in the pilot importer.

The 63-unit rail span gives a roughly 72-unit overall yard, in the station band. Both variants keep the same origin and use a 19-hex large-station candidate footprint with a 30-degree bearing, not a one-hex outpost. The export checker reports measured bounds, triangle count, GLB bytes, and a texture and vertex VRAM estimate. The candidate check does not authorize use in a smaller hole or at an arbitrary bearing.

| Run 3 scratch export | Triangles | GLB | Estimated BC VRAM | Checked chamfer faces | Godot import LODs | Fitted anchors |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| S2 | 161,004 | 31.65 MiB | 84.43 MiB | 21,832 | 96 | 16 seated, 0 off hull |
| S2w | 152,324 | 30.59 MiB | 83.31 MiB | 20,892 | 99 | 18 seated, 0 off hull |

Both exports measure 71.67 by 35.73 units on the board plane and 31.33 units tall. Both have 0.91 units of sampled edge clearance at the candidate bearing. Both pass the unchanged surface-detail floor with 1.67 degrees of relief, 0.145 to 0.146 albedo contrast and 0.156 roughness spread. The exported albedo trim measures 6.48/255 brightness spread at twice the close camera sampling rate and 1.19/255 at twice the battle camera sampling rate, before lighting. The Board pilot is still the visual verdict. The VRAM figures use mipped BC textures plus exported vertex and index bytes. The Board pilot records texture allocation separately from total scene video memory.

## Changes from the picture

- From the 2486 concept, replace the two-spine layout with the exact campaign topology. Retain the neutral worn finish and cold wrenching damage idea.
- Keep campaign proportions close to the 6.4 by 3.0 by 2.8 gantry. Use SY-A's layered dark work deck, rail lines and repeated side posts. Crop away its oversized presentation floor.
- Complete the map's implied plated work with a visibly partial, clamped frame and a rigged plate. Expand plain map boxes into working housings without filling the open centre.
- On S2w, remove only the service-side rail in the affected bay. Darken most lamps and leave a red service light intermittent and two cold points on. Do not move the deck, towers or clamps.

The pilot compares S2 and S2w against two installed faction hulls, at c170 for the whole prop and c26 for a work-area crop. Use the exact assets from the checked build, labelled with code and revision and "pilot bake, not installed". Do not add them to the game or touch either campaign reference.
