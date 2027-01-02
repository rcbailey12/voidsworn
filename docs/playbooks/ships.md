# Playbook: ships

Issue 405. Written by the Board (Fable 5.2), Nov 11 2026. Format: docs/playbooks/PROGRAM.md. Use this to take one ship from
nothing to a hull in the game. The detailed stage notes are docs/ship_pipeline/RECIPE.md; this page is the order of work, the
gates, and who does what.

## 0. The settled method (binding on every ship build; Ryan, Nov 11 2026, R214)

A ruling that changes how ships are built is not landed until the same pull request edits this file or RECIPE.md (R214).
Each line below is a ruling Ryan made; the source is named so anyone can check it.

1. **Parts and hull.** Hand-built parts by default; AI-made parts only through a reviewed part library per faction (R96 Q5).
   Active ship builds use procedural pure-NumPy/Blender Phase 1 build sheets (item 5): the sheet is the ship's hull, and the
   recipe builds the sheet through one build contract and reads every fact from it directly in stage 3 (RECIPE.md "Ships
   built from a build sheet", issue 592). Mandatory Stage-2 TRELLIS.2 AI shape-reference tracing is retired; legacy stage 2
   references (never shipped) remain optional only for historical traced hulls or outline/grime comparison.

   **Opt-in hull methods from the Astra Picket (R443, issue 1888).** Import these inside a sheet's `build(K)` from
   `tools/recipe/hull_methods.py`. They run through the usual sheet recipe. Use the faction sheet's shapes, spacing and
   materials.

   - Use `FlatSoleLoft` and `loft_module` for a faceted hull with a level maintenance floor. Start with transverse stations
     for the bow, shoulders, belly and drive block. The Picket used nine. Set the taper, deck height, widths and sole from
     this ship's sheet. End each module at its authored break. The same rings can locate fittings and plates.
   - Use `plate_region` where the Navy's ordered two-size panel grid suits the hull. Pass the intended facets and module
     rings. `pv` sets the crosswise pitch, `gap` opens the joins to the dark pressure hull, `unit` scales the seat and
     minimum panel size, and `t_big` and `t_small` set the two plate heights. Seat cassettes, covers and vents on the
     plates by default. For a mount that needs bare land, pass its centre and reach in `keepouts`. The allowance adds
     30 percent of the panel radius to that reach. Use `keep` for shaped reserves such as a door or module band.
   - Use `slatted_cassette` and `mount_service_part` for cooler banks and radiator grilles that need a visible dark recess
     and real gaps between slats. Use `belly_cover` along a service trunk, with each lid a separate mesh that can be removed
     in Blender. Seat the frames on the real hull, leave land between banks, and end each fitting before a break line.
   - Use `broken_stripe` where a door interrupts a hull light or trim race. Enter the door's X span on that flank and its
     edge clearance. Sample the hull at each station so the race and inlay follow it and both stop at the same cut.

   The standing checks run `tools/recipe/test/hull_details_selftest.py`. Run `tools/recipe/test/picket_kit_review.py` in
   cloud Blender in background mode for matching before and after views of the deck, stripe and belly. The Blender test
   fails if plate coverage on any facet differs from Astra's by more than 5 percent of that facet's original coverage.
   Pass `--selftest` after Blender's `--` to run the geometry check alone. The renders use Cycles CPU and carry the
   `cloud direction check` label.

2. **Paint.** Procedural materials driven by masks baked from the ship's own geometry (curvature, ambient occlusion, edge
   wear), plus trim sheets and decals; colours may be sampled from the concept; the concept picture is never projected onto
   the ship (R96 Q1). Local AI texturing only after a one-hull proof of unlit PBR output (R96 Q1). A ship built from a build
   sheet is painted by its faction kit's paint stack (issue 601): the ship json says `"bake": "stack"`, the stack is written
   once per faction (`tools/blender/kits/FACTION/stack.py`: colours sampled from the concept, the layers, the trim sheet, the
   decal rules) on the shared machinery (`tools/blender/kits/shared/paint_stack.py`: masks baked from the ship's own geometry,
   the bake), and the sheet's materials say where each colour zone sits. A faction with no stack yet stays unpainted
   (RECIPE.md "The paint stack for sheet ships"). Nobody paints a ship by hand.
   What the Hullbreaker stack must show (R228, Ryan, Nov 12 2026 14:21 CST, agreeing with the Board's review of A16 pass 1:
   "Yep completely agree with your findings"), set in the faction stack for every Hullbreaker sheet ship, never on one ship:
   (1) a plate patchwork at the concept's density, many small plates each with its own tone (brick-red rust and dried blood
   most, soot, gun-metal, bare-steel scrapes and purple trophy panels), driven by panel cells and the modelled plates' own islands (the stack's
   PATCH_FAMILIES, patch_cell); (2) contrast: black seams and dark recesses, brighter worn edges and scrapes, never flat grey
   at camera 170; (3) rust is a dark brick red, never pink, judged under the battle lift (1.25, R227); (4) red running lights
   visible as small red points at battle size; brightness, not size, carries the read (the Board's correction of its first
   call, Nov 12): small round lamps 0.0115 of the ship's length across (0.3 units on A16: about 1 px at camera 170, 3 px at
   camera 60), on hull and deck edges only, never on a machine (turret, gun, launcher, engine), deep red
   (#c41e14), emissive but under the game's glow threshold so no halo, about 16 in all: a row along each flank at the
   sheet's lamp height plus deck-edge points, built by the stack's RUNNING_LIGHTS rule and reported in the job's lights.json
   (point lights: the standing light check reports their size, the 2 px floor is for painted window and trim lights);
   (5) engine glow is the
   game's: the export marks each bell (hp_eng with its radius) and the game's engine effect draws the plume there, with the
   sheet's own emissive throat and bell lining, a hot red-orange deep in the bell and a dimmer red lining so the dark rim and
   lip read, never a flat peach cap; the paint never fakes a glow. And from the first PC run (Board and Ryan, Nov 12 16:32
   CST): every surface seen from outside carries the stack, an inside seen through an opening reads as the dark liner, never a
   room colour (stage 5's surface check, zero pixels allowed); plates come in large and small sizes, offset rows and a few
   overlaid patches, never a regular grid (RULEBOOK 0.5); no salt-and-pepper grain at close range (edge wear, grime and plate
   tone carry the look); big part faces carry the hull's plates and seams (R224 in paint). Pass 5 (Board, the two-ship
   PC run): painted metal has a roughness floor (no white specular glare at the game's key light; bells and dishes matte, the
   concept's metal is dull and grimy); light grey is for scrapes and small patches only, never whole big plates; the trophy
   grey is weathered dark; grime goes over everything; in the game the stack's surfaces take the soft rim light (look.gd RIM
   soft: the full rim specular flared white on them at the close cameras); the throat glow sits deep in the bell, the lip and rim stay dark, and (Ryan, Nov 12 19:16 CST: "more variation to the
   engine glow so it's not so uniform, just disc color") it varies: a hot core in the centre of the throat (the plug cone glows hottest, never black) grading out to deeper red and orange, uneven hot
   spots and soot streaks across the throat. R308 (Ryan, Nov 17): every engine on one ship shares its colour, strength, core
   reach and hot-spot pattern, scaled to its bell radius; bigger bells glow over a bigger area, never brighter. Every faction
   gets this through the shared stack, baked into
   the engine glow's own emission map by the stack (ENGINE_GLOW); the game's moving plume sits on top, so no flame is painted.
   Issue 651 (A18 to A20, the Board as designer): only a lit engine glows; a cold spare bell (an engine with no throat glow
    of its own, A20's on the deck) keeps its throat and plug dark. A parked craft takes its sheet zones and its nozzle joins
   the engine glow, and a sheet zone the stack has no colour for gets one in the faction stack, sampled from the beauty that
   shows it (the lilac trophy plate, from A20's); the list is in RECIPE.md "The paint stack for sheet ships".
   R240 (Ryan, Nov 13 2026 18:03 CST, on the reshaped A18 to A20: "The armor plates and patchwork is sometimes super even and
   ordered which doesn't make sense", and "some sort of weird paint pattern in the opening of the carrier"), in the
   Hullbreaker stack for every Hullbreaker ship: the patchwork never reads even or ordered: plate sizes wander along every
   axis, rows come in bands whose edges step every few columns, every column and strip shifts its own cells, a share of the
   plates is split once more at a random place, so no tile repeats and no seam runs on across a face (stack LAYERS
   patch_warp, patch_band, patch_split; shared paint_stack._grid; a stack without patch_warp keeps the even grid, so the
   Eclipse stay precise and ordered, R243). A hangar mouth reads as a dark, deep bay with a few warm
   deck lights and worn edging, nothing patterned inside it: no warning stripes (replaces issue 651's striped mouth), the
   fit-out inside in the dark liner's zone, only the rim and its torn teeth in worn iron (stack zone iron_edge), a few small
   warm lamps at uneven depths by the floor (glow zone lamp, amber, under the glow threshold).
   R306/R307 (Ryan, Nov 16, issue 936): rust red and dried blood are the main armour tones, like KB1CC run 2; grey salvage is
   a clear minority. The faction stack gives armour rust underpaint and 85 percent rust/blood patch-family weight; machinery,
   seams, soot and wear stay weathered. Per-ship colour registers, sampled and graded from the accepted A16 to A20 concepts,
   live in `CONCEPT_REGISTERS` in the stack: saturated brick rust, brighter worn metal and the concept's violet strength.
   Near-white is exposed metal and small scrapes; R274's larger grey trophy plates remain dark salvaged metal, at R252 size.
   Plate geometry and tiling scale are unchanged in this run; report the painted-output plate measure for review.
   **Hullbreaker V2 stack** (ship exteriors Wave 1, issue 2409; plan contrib/opus/plans/ship_exteriors_plan.md; R472 call F):
   a two-sided split, oily bare salvage iron (iron and steel plates, welds, rivets, edging, grey trophy metal: metal 0.80 to
   0.95, rough 0.30 to 0.45) against matte coats and crusts (red and blood paint, soot, violet trophy paint, recesses, the
   sooted engine bells: metal 0.02 to 0.10, rough 0.74 to 0.92), never the old 0.40 middle; the rust layer takes the metal out
   where it gathers. The bake is authored_look with the READ battle lift (1.25) baked into the paint (`stack.LIFT`), so a
   rebaked hull keeps today's brightness and unrebaked hulls keep the READ row. Scale cues: sharper plate seams (`panel_relief`), a small stern hull
   number under the decal rules, and dim mismatched salvaged slits on flank plates by `kits/hullbreakers/plating.py` (framed
   bevelled housing, dark recess, deep narrow lens, a brow plate; sizes, tilt and colour differ, some dead), placed once the
   whole ship stands and only where nothing covers them (`plating.place_slits`, at most `stack.SLITS['most']`, spaced apart),
   each lens about the kit's brightness guide (`stack.SLITS` cap 0.32; R555: a brighter tint builds with a warning line,
   never refused), never a clean lit window cluster.
   Violet trophy paint is deep, never pastel lilac: held by `stack.VIOLET` (value cap 0.40, saturation floor 0.48, the pair
   scaled together).
   **The Glasswright finish** (R337, Ryan Nov 18 and 19 2026: "glass like, so almost reflective", restart CD5 from the concept;
   issue 1183), set in `tools/blender/kits/ithar/` for every Glasswright sheet ship, never on one ship (R333): opaque,
   reflective champagne pearl ribbons (warm, never lilac grey: issue 1282), many and fine, each a bundle of strands with silver
   lines and a colour shift, over a core of emissive amber, violet and emerald stained-glass mosaic panels lit from behind (hot
   in the middle, dark at the lead edge), one colour per leaf as on I8_37 (`parts.MIX` 'blocks', R431; the Nov 21 marble read as pastel confetti in game); the pearl is the shell, built on every hull, strike craft included (Ryan Nov 24), with the kit's `hull.i8_field` and `hull.i8_shell` (the CD5 Ark's twelve fine pillowed ribbons spiralling round the body with crossing leaves that curl up, scaled to the hull; Ryan Nov 23: the white "more detailed and wrapping" like I8_37), in I8_37's warm white, not gold (`stack.LOOK` pearl) and the glass shows only in the seams and openings between
   ribbons, as on I8_37 (R431, Ryan Nov 23 2026: "the top is how we want it to look ascross the board"). The bare-glass
   share is measured and printed by the kit review (`hull.mosaic_share`, `hull.mosaic_report`) as a report line only: the
   old 0.42 cap (`stack.MOSAIC_MAX`) was removed by R555 (Ryan Dec 6 2026) for the blown-glass B "drawn cane" pick; a slender spindle, about 4 to 1; stones are cut and
   glowing, and optics are small glints, never domes (round 5 outside read, Nov 19). Judge each round at camera 170 beside the
   concept first. Never see-through: every intact-hull surface has transmission 0 and the interior shows only in the break-up. Glasswright refraction is allowed again (R555). **Blown body (Ryan Dec 6 2026 pick B "Drawn cane", issue 2964 run 13):** the hull is one blown gather, never parts laid on a body: `kits/ithar/blown_body.py` meshes each pod, the pulled bridge arches, the O1 swan neck and the cane lance as one signed-distance field joined with smooth fillets, then splits it into named objects only for export. Canes are swells of that one wall that spiral and pull to points; the coloured glass is the wall rolled inward in meniscus coves (`gw_blown` opens the lead lines, no Voronoi crackle); the O1 crown is cut level at the waist on an exact circle so it turns rigidly over a flexing neck (`weapons.blown_crown`, gw_flex 0 on the rim). The Prism (`ithar_GP1.py` BLOWN) is the pilot; the other hulls follow after Ryan's OK on it.
   **Drawn-cane exception (R572).** Follow the Glasswright cane finish in `docs/playbooks/factions.md`. Every cane,
   bridge and crown takes smooth combed glass with fine lengthwise strands. Omit pearl dashes, silver lines,
   ripple and prism etch there. Keep cove glass hammering at a quarter of its former strength.
   No wear. The bake marks it authored_look so the game keeps its values (R329). The game's rim back light skips Glasswright
   hulls (`godot/render/look.gd` READ ithar rim_light 0, issue 1315): its specular flared white on the pearl lips.
   **Glasswright weapons** (Ryan Dec 5, issues 2959 and 2964): fixed fore lances roll the bow pearl ribbon into a long fluted
   barrel (R1B) with an Iris at its tip. Keep an exposed length of flute beyond the bow ribbon. Rake the mouth up so the
   seven solid pearl leaves read from above without tilting the gun or its shot. The leaves close flush and open by at least
   a third of the barrel width on fire. Keep the firing glint inside the aperture. Fixed Irises do not draw the charge hex,
   the travelling harmonic hexes, or a smoke puff. On every tracking gun and point defence
   mount, including the former Needle domes, a pearl ribbon loops over and under itself around the gun head. Grow the knot
   straight out of the hull ribbon without dark collars or brackets. Its flexing root stays seated while the head aims about
   the fitted normal and fires from its own muzzle. No plating fallback for a jam or missing mount. Do not move a fitted
   point or add hardware around a non-weapon lens. Grow the Ark's raised dorsal leaves into their host ribbons, not over
   a second layer of faces. Keep the visible shoulders clear of the pane mesh, sink only the returns, and inlay the dorsal
   silver in the pearl. The Prism's two bridges are slim, banked pearl ribbons that taper out of the pods (no drum,
   flap or slab); the forward one swells only under its knot, and the knot's land follows that ribbon alone, inset in it.
   Shade every thick pearl ribbon from its own surface (issue 2964 run 10): its side walls are split off by sharp
   edges and its face takes relaxed grid normals (`kits/ithar/hull.py` relax_ribbon_normals), because under the battle
   key (14 degrees up (R596, raised from 7.5 degrees), almost no ambient) a normal bent by a wall or a
   folded quad turns black. The Glasswright stack
   packs islands with a 12 texel pad and floors the baked occlusion at 0.4 (`AO_FLOOR`); bake_margin_check.py --pad 8 passes.
   Bank every upward pearl crown toward the ship's up in its shading normals (issue 2964 run 11, `hull.crown_normals`):
   tilts under 22 degrees keep 0.15 of their angle, fading back to the surface by 72, so the crown stays lit from any
   heading and the terminator falls on the shoulders; the detail normal's grain keeps 0.25 of its strength on those
   crowns (`stack.bump_strength`). On non-cane ribbons the satin pearl carries nacre streaks along each strand and a cool silver edge line
   (`stack.NACRE`, colour only). Ribbon tips near a lance root are drawn in under the barrel (`weapons.sink_into_root`).
   The Prism's bridges cross the cleft on a diagonal (`BRIDGE_SWEEP`), their seat under the knot stays level, and the
   stored-light strip runs tucked into the middle of the underside. The other knots seat their land 0.30 deep and rise on
   a concave curve (`KNOT_INSET`, `KNOT_FLARE`), so the knot flares out of the ribbon instead of sitting on a puck.
   On non-cane ribbons the run 12 silver lines keep one satin roughness (`stack.SILVER_SATIN` 0.30, twist spread 0.06) and 0.30 of their
   detail normal, and the pearl grain also fades wherever the shading normal leans over 12 to 30 degrees off the face
   (`LEAN_FADE`), so ribbon edges never read as black-and-white speckle at full metal. A lance's land outline is eased
   round the barrel (`HEEL_EASE`, `HEEL_LEAD`: no flat flap where the bow skin falls away), and ribbon tips are held under
   the barrel skin in their own direction (no splinters over the narrow top). The Prism's knot bridge sweeps both arms aft
   from the knot (`SEAT_SWEEP`, never past it); every bridge dives into its pods past the cleft (`ROOT_SINK`) and closes
   to a rounded buried tip (`END_ROUND`).

   **Glasswright V2 stack** (ship exteriors Wave 1, issue 2409; R431 and R441 stay as above, never 1778's seafoam glass line): a
   two-sided split, the pearl shell, non-cane silver lines and lead genuinely metallic (pearl `stack.PEARL_METAL` 0.65, R431's approved
   value, with `PEARL_LIFT` 1.0; the two are the dials the pilot tunes in the game light, never per ship; rev 1's 0.86 greyed
   I8_37's warm white; silver and lead 1.0) and the stones, drive gems and smoked lining genuinely not
   (0.0). On non-cane ribbons the scale cue is fine prism etching on the pearl shell (`stack.ETCH`, `stack.etching`): bands of small
   triangular prism facets round every ribbon at a fixed pitch along the ship, as frost only (a hair of colour and
   roughness, no relief), so it reads at camera 26 and stays below a pixel, with no sparkle, at camera 170. The lance stays
   smooth. The pearl shell is smooth poured nacre (issue 2440, Ryan Nov 30 2026: the V2 pilot read lumpy and rippled): no
   raised etching, strand ridges or silver lines in the normal relief, only a gentle one-octave ripple (`stack.RELIEF`
   pearl_*); on these non-cane ribbons the strands and silver lines live in the colour and metal.
   **The Eclipse paint** (issue 642, set in `tools/blender/kits/eclipse/stack.py` for every Eclipse sheet ship, never on one
   ship; factions.md Eclipse and Ryan's rulings): a black shade with a thin ring of violet-white fire at its edge; all violet, no green on the hull (Ryan, Nov 20 2026,
   issue 1419, replacing the green corona of Nov 10 and R237). See the dated Nov 29 violet install records in
   `docs/ship_pipeline/FLEET.md`. (1) Dark
   violet-black plates, never lavender or grey: the stack's colours are the tones to show in the game. Since ship exteriors
   Wave 1 (issue 2408, R411 item 3) the stack is an authored look: its materials carry authored_look, the game's READ lift 2.2
   and metal 0.7 no longer apply to them, and the bake carries the old lift itself (lin() stops dividing by it), so a rebaked
   hull shows what PR 2316's brightness fix showed; the stack writes the old READ rim (0.40, tint 0.50) and ao_light (0.40)
   into the authored extras so the dark hull keeps its outline (R227). Installed Eclipse hulls not yet rebaked keep the READ
   row. The two-sided PBR split (Wave 1 step 1): the coated plates are a satin composite, not metal (metallic 0.15 to 0.32),
   the machinery, rails and fasteners are the dark metal bus channels (0.86 to 0.92), worn edges reach bare metal. The scale
   cue is the alien one (Ryan, Nov 29 2026, plan section 8 item 1): hairline joints cut each monolith plate (`HAIRLINE`, under
   half the panel seam's width), never windows, lamps or greebles; (2) **Finish history before Gatehouse.**
   For current plating use the Eclipse Finish in `docs/playbooks/factions.md` (R571). Keep each hull's shape and
   obtain the final views in item 17. The earlier E11 recipe below records the old finish through R243.
   Separation by structure, not noise (Ryan, Nov 13 2026
   11:06 CST, on the first E11 picture: "Not a ton of details elsewhere, it looks like grainy paint almost. Everything kind of
   blends together"): clear value steps between big calm panels and plate families (near-black heat-shield plates most, deep
   violet, a lighter dusk violet, a few mauve and cool dark gunmetal plates, rare pale plates on small plates only), dark seams
   wide enough to read at camera 170, brighter worn edges on rims and plate lips, a different finish for the shade plates
   (matte), the body behind them (satin) and the machines (worked metal), no fine mottle or grain and almost no per-island tone;
   no rust or soot; a roughness floor of 0.50. R243 (Ryan, Nov 13): panels are dead even, ordered and aligned across the hull
   and crescent, with recessed seams and slight relief; the stack bakes that relief into the hull's detail normal. E11's
   accepted colour pairs belonged to that pass. Preserve the ordered layout across hull and crescent.
   (3) the corona is light, not paint (Ryan, same message: "that green looks so plain
   and stark, just like neon paint"; still binding in violet): the corona line on every shade rim is a faint ring of light, thin at rest,
   brighter arcs and dimmer stretches along it with a few short breaks, a soft falloff into the plate edge, cold violet-white at
   its hottest (white-gold on the brightest arcs) and deeper violet where dim, in faction_looks.json's Eclipse colours. R243: brighter through the same thin strip so it reads at camera 170, including
   E12's ring segments; brighter arcs may cross the game's glow threshold. The core glows violet-white, white-hot
   only at its very centre, reading at camera 170; never light pooled in hollows, ribs or sockets, and no green anywhere on the hull. Every light is drawn on one
   emission map; only the hull's rim trim material is marked hull_surface for breach clearance, never engines, core or lens.
   (4) engines are an eclipse ring of pale light round a
   black shade disc, in the game's Eclipse engine colour paled toward white, with shared brightness, tint, hot spots and
   dim gaps, no flame; (5) no added running lamps (the red lamps are a Hullbreaker rule; the Eclipse show only the corona, the
   core and the rings, and the sheet's corona strip lights; Board accepted, R236); (6) the stack's surfaces are rim_soft, parts
   carry the hull's plates and seams (R224 in paint), the liner is dark violet-black, and stage 5's surface check is 0 px;
   (7) even side to side (Ryan, Nov 15 2026 07:02 CST, R256, on E13: "let's make sure that the paint actually is even on each
   side, it's not consistent now"; issue 783): the paint mirrors across the centre line (stack LAYERS mirror: every pattern reads
   (x, |y|, z), a plate and its mirror twin share one random, shared paint_stack.mirror_islands; the starboard marks copy the port
   ones, the top mark on the centre line; the corona's arcs and breaks mirror), and the sheet and the kit build twins alike: a
   mirrored part reads its corners, rows and strips the same way on both sides, never from ring point 0 or one edge of a plate
   (E13's layer lines and panel rows, the kit's plate_slab fasteners and housing panels). Measured on a top view with the port
   half mirrored onto the starboard (tools/blender/build_sheets/studies/mirror_check.py), reported, not a bar (RULEBOOK 0.4).
   Each engine ring shares the ship's normalized pattern (R308).
   **The Directorate paint** (issue 780, set in `tools/blender/kits/hegemony/stack.py` for every Directorate sheet ship;
   contrib/muse/design/paint_direction_2026_11/hegemony.md, Ryan's swatch rulings Nov 14 2026): the even grid, the module
   band as structure, the #626d7d value cap, stencils and the hull number, never rust or warm light. Since ship exteriors
   Wave 1 (issue 2408, R411 item 3) it is an authored look: its materials carry authored_look, the READ lift 0.4 no longer
   applies to them and the bake carries it (the hull shows what it showed before); the stack writes the old READ rim (0.08,
   tint 0.20) and ao_light (0.55) into the authored extras. The two-sided PBR split (Wave 1 step 1): the painted modules are a
   satin coat, not metal (metallic 0.10 to 0.16), the trim bands, rails, fittings and nozzle housings are bare titanium (0.85
   to 0.92), worn edges reach bare metal at the cap tone. The scale cue (Ryan, Nov 29 2026, call F, R472): the kit's window
   (`kits/hegemony/parts.py` slit) is a lit window cluster, panes split by machined mullions under a visor lip in the same
   footprint, grouped by the sheets at the crew blocks, never a row along the side (RULEBOOK 4.1); no uniform greeble carpets.
   An A4 recoat is not authored: it keeps its old metal (`LEGACY_COAT`) and lift-divided wear and grime tones.
   **New finishes keep their own look in the game** (R329, the Board, Nov 19 2026, on an outside review of the Glasswright and
   Chorus builds): a new no-wear paint stack sets AUTHORED_LOOK, the export writes the glTF extra authored_look, and look.gd
   keeps that material's albedo, emission, metallic and specular as painted (factor 1.0) instead of the old A4 calibration; the
   old A4 and the approved satin finishes stay byte-identical. Every finish sheet carries an accepted ship (C19_51) in the same
   light as a value reference.
   **The Chorus armour and paint** (R341, Ryan, Nov 19 2026 22:04 UTC: "the armor should be comprehensive and across the entire
   body, minus things like the spine, maw, 'engines', weapons, etc. it should be almost like an armadillo, pangolin, etc. not
   exactly the same, still alien, but think about it as a warship. we should have that textured feel and armored shell defense";
   issue 1234). Every Chorus sheet calls the shared kit's `plates.armour` (tools/blender/kits/chorus/plates.py, R333), never
   its own plates: thick keratin scutes in bands from belly to back on both flanks, each band lapping the one below and offset
   half a scute, every free lip standing proud aft over the next scute's root. Round 2 (the Board and Ryan, Nov 19: not round
   pebble plates; "close the gap around open skin"): each scute comes to a point or a squared chisel aft, is thickest at the lip
   with a dark shadow gap under it and carries one or two raised keels; the bands run from belly to spine, smaller scutes
   fill round each fitting, sacs and knolls get caps of smaller scutes (`plates.dome_caps`, the sac's bile window open at its
   crown) and a gland's knoll a ring round its slopes, its vent and spines open. Round 3 (Neon's review, Nov 19): fewer, bolder bands
   (5 or 6), a roof keel splitting each face into a lit and a shaded plane, the lip thickest; a scute that meets a fitting is
   shortened or cut back from that side, never replaced by a patch of small scutes; a seed per ship. The keep-outs are read from the sheet's own
   fittings (guns, maws, glands, sacs, siphons, vents, the spine row; `keep` names grown-in features such as a face or C13's
   knolls), so they stand in sockets of wet hide, siphons and vents in wider ones clear of their jets; what lies on the hull
   (C12's tendrils, `skip`) lies over it. No skin folds, pore fields or flank veins under the shell. The paint
   (tools/blender/kits/chorus/stack.py): warm brown hide between the plates, not dark olive; horn-brown scutes with coarse
   grooves along their length, pits, growth lines parallel to the lip, a dark root and a paler worn lip, all reading at camera 26; the trailing veils dark torn membrane with
   a faint warm glow, not flat lime; the bile light only in sac windows and deep in the vents. Round 3 (Neon): the hide deep wet
   maroon-umber well under the horn; pale weathered horn on the keel crests and lips (the shell's scute_ridge and
   scute_progress), charred at the roots, waxy crests and chalky grooves; a restrained yellow-green glow at each veil's root and
   along its ribs (kit material veilroot), the torn tips dark; the sac windows narrow bile slits under the caps. Ryan accepted
   round 3 on Nov 19 2026 23:38 UTC ("Accept, keep yellow-green glow"): the yellow-green glow stays. C13's bare stern and the
   skin between its knolls are fixed in the C13 rebuild (issue 1154).
   Judge the paint at 2048 maps or more (the PC bakes 4096) and at the camera 170 pixel size as well as close.
3. **The recipe.** Seven stages run in order from tools/recipe, one shared plumbing module with no look of its own, one kit
   per faction; the worked example is the Hullbreaker cruiser C15s_23 (issue 209 rounds 6 to 8; checks opus_check_336 and
   opus_check_341).
4. **Breakable by design, comprehensive insides (performance permitting, R215).** Real hull thickness, decks, bulkheads and machinery spaces, authored break
   lines with matching inner faces and damage textures (R98). Insides are built through the whole hull, not only in the break
   pieces (Ryan, Nov 11: "better to be comprehensive with internal if we can without performance issues", R215); they stay
   hidden until a piece breaks away; their cost is reported per build (R111) and the measured scene gate decides whether the full set ships (R215; issue 557's test hull: 25,008 more triangles, three more material draws, gate PASS). Rim bands at break
   lines and openings plus a dark inner liner (R99 Q1) stay as the layer the intact ship shows. How a ship breaks follows the
   current destruction approach, not R99 Q2's fixed line count (R215): blown apart, never sliced (R186: uneven pieces, no
   straight line across the hull, a missing bite where the core went, ragged scorched rims), break lines placed by the faction's
   rule (factions.md "How it breaks") and breach anchors by class and faction (HARDPOINTS.md, issue 363). Section 2b says
   what the build sheet must show.
5. **Build sheet first.** No ship is built from a beauty picture alone: it needs a build sheet that passes
   contrib/muse/design/concept_standard_2026_11/standard.md (R203), with the INSIDE section (R209).
6. **The concept guides; the builder designs.** Section 2a (R207, R213): identity from the picture, every other decision the
   designer's own, each listed on the sheet.
7. **Seats.** The Board assigns Blender builds using RULEBOOK 2.6 and LOOP.md "The seats".
8. **Costs.** Triangles, draw calls and surfaces per ship are reported, never capped, with no budget or target (R553: detail scales up); the only binding law is the measured
   scene gate on the RTX 5080 (R111, R121). Challengers earn adoption by Ryan's judgement on comparison sheets with costs
   reported (R121).
9. **Fidelity and fit.** Section 2c: parts read as what they are, the fit check with zero clashes (R217); a parts inventory
   before modelling, one detail level across the ship, kit first, the massing checked by ratios and structure counts, and
   the side-by-side judged by someone other than the builder before Ryan sees it (R218).
10. **The route is proven by a ship in the game.** RULEBOOK 0.9 (R225): a change to how ships are built is done only when
   one ship has gone from its build sheet to the game on Ryan's PC; the sheet writes each fact once (masses, seams, insides,
   mounts, length) and the recipe reads it; recipe checks read the ship's own entry, never a prior ship's shape (C15s's was the case that bit).

11. **Visible weapons are the game's weapons (R241, Ryan, Nov 13).** Every visible gun, turret, launcher and weapon organ
   belongs to a slot in the Godot rules table (`godot/rules/data/tables.json`). Its kind and mount fit the weapon. The
   table has no mount size, so use the class to judge size by eye and compare mounts only within a slot. Its registered muzzle becomes that slot's
   `hp_w<slot>` at the visible weapon, and it faces the data arc. Turning pieces stay under their turret pivot. No extra or
   decorative weapons. Ryan allows multiple mounts for one slot when they are consistent with its firing and turning:
   matching kind, mount, barrel count and size, with their own muzzles and every mount firing on each volley under the
   game's rotating muzzle order. `tools/blender/build_sheets/weapon_match.py` checks the built ship against the Godot rules table,
   including its shot count. Every build mode and `contract.to_recipe` refuse a failure. The sheet carries the slot and
   mount table (`weapon_match.json`) and lists each design change. Run `weapon_match_selftest.py` to prove the check rejects
   broken inputs. Why: Ryan wants the visible weapons to line up with firing, effects and turns, including shared batteries. The SAME rule (one slot's mounts match in kind,
   mount, barrels and size within x1.3) and SPLIT rule (every mount fires on every volley) are the Board's reading of Ryan's
   "consistent and line up with the in game behavior" (Nov 15, ratified on PR 691), not his words: change them if he rules otherwise.
   Squadron craft (issue 769, R253): a fighter's guns (weapon id `guns`, arc T) turn on a traverse ring like any turret; a bomber's
   bomb tubes (`bombs`, arc T) may sit fixed forward in a launcher, because a craft turns onto its target on a strafing run
   (weapon_match.py FITS rows `guns` and `bombs`, with self-test faults). The Chorus spore swarm (hull id `spore`, `sporeb` arc T,
   a bomber-role craft) shows its two acid sacs fixed on its flanks the same way (FITS row `sporeb`: type acid_sac on a launcher,
   with self-test faults; issue 793). This is the Board's reading for craft, not Ryan's
   words: change it if he rules otherwise. A craft sheet is LENGTH 1.6 (CLS_LEN Squadron, drawn 3.84, scale.md) and carries a
   small inside only because the build contract needs one: the game shows a craft's death as a spark (fx_death.gd _wing_death).
12. **Openings have depth; big flanks have shape (R244, Ryan, Nov 14 2026).** A round opening is a real recess with a lip,
   depth and working detail (a tube, launcher or thruster throat, lit or dark as its job says), never a flat painted disc.
   Cut the housing behind the opening too: a detailed tube embedded in a closed hull still reads as a disc. Big hull flanks
   carry angled facets, chamfers and stepped planes as their concept shows. Why: on A20 Ryan saw "just circles" at the bow
   and "flat walls" where the concept was angular. A20 is the first correction (issue 688); this binds every sheet ship.
13. **One shared ship job (issue 1174, Board, Nov 19 2026).** Every ship build run on the PC is a three-line wrapper around
   `tools/pc/jobs/ship_job.bat` (docs/ship_pipeline/ship_job/README.md): it stops after a failed stage, takes shots only of
   this run's own checked install, waits up to 3600 s for the GPU and ends "done PASS" or "done FAILED: <step>", then
   "all done". Why: on Nov 19 the C12 and C13 runners and S9's first run took pictures after a failed build, and 1155, 1157
   and 1158 failed a stage on the old 300 s GPU wait.
14. **One fix reaches every ship of its kind (R333, Ryan, Nov 19 2026).** A fix or look change lands in the faction kit, the
   paint stack, the shared parts or a shared helper, never in one ship's file alone, and its pull request names which other
   ships pick it up and how (rebuilt from the kit, rebaked from the stack, or already calling the shared option). A change
   that is truly one ship's says why in its pull request. Why: "let's make sure all the changes we're doing are cohesive and
   tied together. so like the fixes to the chorus skin should apply everywhere once we land it". First case: the Sunward spire
   treatment is one parts option, `radiator(..., glow='slats')` (factions.md, Sunward), used by S8 (issue 1158) and every
   later Sunward build. Second case: how bright the spire ember is lives only in the Sunward stack (`SPIRE` in
   tools/blender/kits/voidsworn/stack.py), never in a ship's sheet; a change there reaches S8, S9, S10, SF3 and SB4 on their
   next stage 5 rebake (Ryan, Nov 20 2026 13:43 UTC: "A bit brighter", applied to every Sunward ship, not one hull).
15. **A build is not "in" until build\godot holds it (issue 1311, Board, Nov 20 2026).** A ship job installs only into its
   own clone. After Ryan says yes to its pictures, the Board queues `tools/pc/jobs/publish_ship.bat JOB_DIR CODE COMMIT GLB_SHA`
   with the full commit from the job's receipt and the full glb sha256 from its export's CODE_export.json. It refuses a
   receipt that is not a passed ship_job run of exactly that commit (tail "all done", or "all done" then "pin ok COMMIT"),
   and an export whose files are not the listed hashes or not what the job checked. It keeps the old ship and its cache
   scenes in build\godot\_replaced\CODE_<stamp>\ with an UNDO_CODE.bat, installs through manifest_merge.py --install,
   rebuilds the ship cache, reads it back and takes the in-game shots from build\godot. The undo restores only that ship's
   files and manifest rows, under the install lock, and refuses if the ship changed since. Why: Ryan accepted Warden S9 and
   CD5 on Nov 19, but build\godot still held their Nov 1 hulls, and a capture job drew the old CD5.
16. **No ship reaches Ryan without a surface-detail PASS (issue 1517, Nov 21 2026).** Stage 5's detail check
   (tools/recipe/detail_check.py) gates every ship of every faction built through the recipe, hulls and strike craft alike, against
   its faction's floors (docs/ship_pipeline/detail_floors.md), and a FAIL fails the stage. A pick or publish picture of a
   build is made only with `tools/recipe/offer_sheet.py JOB_OUT OUT.jpg`, which refuses a job whose
   `out/recipe/log_detail.txt` has no PASS, takes as proof only the job's own pictures stamped with its commit and the
   sheet's stage (the in-game shots for "installed in game"; a concept goes in only as a labelled `--reference`; a shot
   from a dirty tree only when every dirty file is the install ship_job.bat recorded for that job: its own ship files, its
   manifest row, the watchdog hand-off, .import and .uid, issue 1539),
   and prints the three numbers on the sheet; `publish_ship.py receipt` refuses the
   same job. A ship under its floor passes only with a dated opt-out holding Ryan's own words in its recipe json
   (`"surface_detail": {"opt_out": {"date": "YYYY-MM-DD", "ryan": "..."}}`). Why: Navy O2 and O3 went to Ryan for a publish OK
   while the check only reported their flat skins (it failed Chorus ships alone), and he caught it himself: "Just make sure
   the level of detail is on both so they don't look like clay". The same happened with an earlier build of strike craft KF1 ("it
   looks unfinished"). Torpedo and rocket bodies (the munitions builder, PR 1416) have no stage 5 bake, so no atlas to
   measure: they are not covered until they get one.
17. **Ryan sees final views before any final rebake or build (R547, Ryan, Dec 4 2026).** Before a ship's final rebake,
   rebuild or install (the Wave 4 one-rebake-per-faction pass, a replacement build, or any publish into build\godot), the Board
   shows Ryan that ship's final views: full-size close-camera crops at cams 26 and 170 of the exact build that will be baked,
   labelled with revision and stage. The rebake runs only after his OK in chat, and the Board records that OK in the job's
   issue body. Review and pilot bakes that make those views are not gated. A ship whose OK'd review bake was verified at a
   main pin and is still current at the install pin (`tools/colab/stale_bakes.py`: anything but REBAKE) is installed from
   that bake with no rebake (R584, Ryan Dec 13 2026: "I don't know why we would rebake something that hasn't changed at
   all"). Why: "For the final rebake and everything, I
   definitely want final views on any ship before the rebake/build so any other feedback I have can get addressed then".
18. **Surfaces are built, laid out with intent and detailed everywhere (R549, Ryan, Dec 4 2026).** For every hard-plate hull,
   part and solid prop (station, shipyard, wreck):
   - Seams, panel lines and plate edges are cut-in geometry with depth and AO, never painted or texture-only lines.
   - Plates and panels follow the hull's own lines (frames, decks, chines, bands), tile edge to edge, never overlap, never
     sit sloped or rotated against their face, and never cross a turret ring or fitting. Every seam meets another seam or
     ends at a hull edge or fitting.
   - Rivets, fasteners, trim and other exterior material follow the seams and plate edges, never floating across a plate.
   - Paint never fakes a detail that should be geometry. Paint and contrast highlight and feature the real details (edge wear on
     real edges, darker seams in real recesses, value shifts between real plates).
   - Every face and every part carries fine detail (rivets, fasteners, hatches, vents, plate breaks) in its faction's
     language; no plain flat areas, including faces beside cores and inner frames.
   - Faction order still follows R243 and R540 (Hullbreakers stay irregular patchwork; Chorus and Glasswrights have their own
     surfaces). Sunward's reference is the installed Hammer V17_37 deck: long riveted plates that taper into triangles toward
     the bow. Meridian is a clean grid aligned to the hull; Eclipse dead-even aligned panel lines.
   - The layout makes sense for the hull's shape (R551, Ryan, Dec 5 2026 04:08 UTC): plates, tiles and seams are sized and
     shaped to the face they sit on (they taper with a tapering hull, bend with a curve, split evenly between frames), so no
     face is left with an odd gap, an untiled strip, a sliver plate or a pattern that stops short of an edge or fitting.
   The kit's surface selftest reports undetailed faces, overlapping plates, plates rotated off their face (issue 2851 run
   8) and untiled gaps or sliver plates (R551). Why: "Let's also use all of my feedback to ensure we're doing global consistent rules, like not painting on seams but
   actually cut in, or ensuring the tiles and panels follow the hull, every part of the ship gets fine detail etc". 14:35 UTC: "Make sure it faction specific obviously but those are
   consistent rules we went to follow so ships look truly finished". 14:36 UTC: "Ensure rivets and other paneling and exterior
   material follows the seams too we shouldn't use paint to fake it but paint and contrast should be used to highlight and
   feature different details".
19. **Chorus ships are one grown body, never parts bolted together (R550, Ryan, Dec 4 2026).** On every Chorus hull, part and
   wreck:
   - Sacs, glands, weapon roots, spines, engines and armour plates grow out of the body. The surface flows from the shell
     into each part in one continuous form (tissue that thins, folds and wraps into it), with no collar ring, stacked disc,
     hard rim or seam where a part meets the body.
   - The grown C1+A3b shell and its satin stack are the kit default on every Chorus hull (Ryan's "Roll it out",
     Dec 6 2026, issue 3018 run 3). Item 17 still gates each ship's final bake and install.
     `plates.armadillo` and `plates.dome_caps` grow the plates and sac chitin into the
     skin with no switch set; `R209_LOOK_VARIANT` only names a private B21_11 comparison in its preview root (C0 is the
     old shell). Stage 5's `stack_cover_selftest.py` and stage 7's `check_export.py` fail a Chorus bake that fell back.
   - B21_11 flank mouths train with the turret aim clock, up to 32 degrees either way. Paint the continuous skin before export
     splits off the weighted sacs. Keep each band's rim fixed on the rigid hull. Acid Thorns leave the fitted near-side
     mouth along its facing, with no ray fallback. The forward bioplasma throats and rules arcs stay unchanged.
     Use the Chorus wound lip and leak on a sac, never a hole, and shed it whole on rupture.
   - Body sections wrap or taper into each other. No open cut edges, no visible hollows or backfaces, and no offset slit
     between sections. This bans accidental gaps at joins, including joins that survive on a wreck. It does not ban
     authored wounds, rupture edges, torn tissue or deliberate anatomy openings (R506, the Chorus rupture death).
   - Colour follows the anatomy: one palette per part that matches the shell, with deeper tones only in folds and around
     openings. No spots, rings or target circles that ignore the shape.
   Why: Ryan, 15:16 UTC on the issue 2894 run 4 close-up: "there's something odd hjappening with the weapons and sacs. they
   don't look integrated in, there's a weird gap on the right, there's just random circles of color"; 15:17 UTC: "chorus
   should all look organic and grown together, not individual parts bolted on to eachother".
20. **One cohesive ship (R588, Ryan, Dec 14 2026).** The joins, the light bar and the pre-bake preview list in section 11
   bind every hull, part, strike craft, station and weapon kit of every faction (RULEBOOK 5.19).

### Named variant parts (issue 812)

A sheet can build a Godot hull variant without adding its weapons to the base hull. Its `VARIANTS` dictionary maps the exact
hull id to a callback, for example `{'d_jackal_h': build_guard}` in `ships/deathless_E14.py`. The common entry point is
`tools/blender/build_sheets/variants.py`: it checks the variant's base in the Godot rules table, sets `K.game_ship` and `K.variant`, calls the
base `build(K)`, calls that variant's callback, then finishes the deferred plates. A missing or wrong-family variant fails
before any build. Callbacks use the normal kit helpers, so the parts, turret nodes, fit records and hard points have one home.
For a replacement, the base builder reads `K.variant` to omit the replaced weapon before the callback adds its replacement;
never delete meshes after building and leave their muzzle or fit records behind.

Preview a variant with `build.py deathless_E14 OUT fit --variant=d_jackal_h` inside Blender. Every build mode runs weapon
matching against that selected id, and writes into `OUT/d_jackal_h/`, keeping the base sheet's output separate. `render` also
renders it. A variant recipe JSON names the same `sheet`, its own `game_ship`, and a `game_code` equal to that variant id.
Use the normal seven recipe stages with that JSON: `sheet_hull` builds the selection, the contract writes its identity into
the blend, and stage 7 refuses a blend for a different ship or a variant aimed at a base hull folder. Class, faction and
hangar values inherit from the base hull in the Godot rules table when absent on the variant. The existing paint stack paints the selected parts.

Install the separate variant folder with stage 7 as usual. ShipView selects the installed folder by the unit's `tpl` id from
the rules view, with no second variant table. If that folder is absent it keeps the faction/class hull. Shoot a variant
at the battle camera with `a4_shots.tscn -- --sets cams --facs none --variants d_scythe_s,...` (VS_A4_RADII picks the
distances; issue 1422): it draws the unit the same way, so a before picture shows the base hull it falls back to. The variant inherits
the base hull's board clearance, so the Archive guard's upright E14 ring stays above the board.

Worked cases: `deathless_E14_guard.json` adds the Archive guard's stern null spire; `deathless_E13_sentinel.json` adds the
Mote sentinel's belly spire opposite its dorsal cannon (a roof spire blocked traverse); `deathless_E12_turreted.json` replaces
the fore cannon and fixed arc with the kit's existing corona arc on a turning foot on the fore saddle. Its aft cannon and
spire remain. `variant_parts.py` assembles that foot and projector from the Eclipse kit, without copying their shapes. All
three pass weapon matching, fit and sweep clearance, and their actual exported GLBs pass the export check. The E11 to E14
base builds have identical evaluated world-space triangles to their pre-change snapshots, including insides and shell
modifiers. These are geometry proofs with unbaked exports; full paint bakes and the normal installed scene gate still belong
to the ship build that ships those assets.

Reproduce the geometry and export proof with Blender:

```
blender -b -t 4 --python-exit-code 1 -P tools/blender/build_sheets/variant_selftest.py -- OUT --baseline=BEFORE.json
```

`BEFORE.json` is an optional pre-change snapshot from the self-test's `bases` triangle counts and SHA256 values (only
`triangles` and `sha256` per sheet). The self-test builds E11 to E14 and all three variants, tests wrong selections, exports
unbaked GLBs, and runs `check_export.py` on each. Set `VARIANT_EXPORTS=OUT`, then run Godot headless with
`--path godot --script res://render/test/variant_ship_check.gd` to run the real GLB cache builder and load the variants through
ShipView. Without the environment variable the same check uses small CI fixtures. `variant_review.py -- OUT SHOTS` inside
Blender makes one labelled 1280 by 720 comparison per variant from those exported GLBs, on the CPU. Keep scratch in TEMP and
review sheets in the job's shots folder. No test export is installed into the live game by these checks.

## 1. Target

- The faction's sheet in docs/playbooks/factions.md is the law for look: silhouette, shape language, colours, where guns
  sit, how it breaks, and its "Never" list. The rules for every faction at the top of that file apply to every hull.
- Ryan: "these are SPACE ships" (Oct 22). "It should vary by size of ship, faction, etc. We want things to be on theme"
  (Nov 10, hard points). "all the factions shapes and stuff came before we redesigned them" (Nov 10): the 36 concepts in
  docs/ship_pipeline/concepts/ are history, not targets.
- A ship is judged at the battle camera first (camera 170 on the look bench): one silhouette, one main colour, one accent.

## 2. Inputs (what must exist before a hull is started)

The fleet list (docs/ship_pipeline/FLEET.md, made from docs/ship_pipeline/fleet.json; issue 1421) names, for every ship the
game draws, the concept Ryan approved, its ruling, job and manifest stage. Check look acceptance separately.
A PC install requires its own receipt for the exact build. Read the row before
writing a concept or build brief, and copy its "Approved pick" line into the brief. A new pick is added to fleet.json in
the same pull request that records it.

1. Ryan's picked direction for the faction (docs/playbooks/factions.md, "The concept redo"; FINDINGS has each pick).
   Every concept or build brief names the folder of that faction's earlier accepted picks (for the Glasswrights,
   contrib/muse/design/glasswright_family_2026_11/, Ryan's Nov 16 picks; search contrib/muse/design/ for the faction first),
   so a new run cannot skip them (issue 1415: the 1146 clay redo ignored Ryan's Nov 16 Glasswright picks, Nov 20 2026).
2. A fleet brief for the faction: one written feature table per ship (class, length, beam, weapon slots from the Godot rules table, engines,
   break lines, the three or four features that make it that ship). The table outranks every picture.
3. A three-view concept sheet for the ship, to contrib/muse/design/concept_standard_2026_11/standard.md: side, top, front, one
   light, plain background. A generated sheet is an identity and proportion reference: it never settles counts.
4. The faction's parts kit and paint (tools/blender/kits/FACTION/kit.py and paint.py; for sheet ships, parts.py and the paint
   stack stack.py). A faction's first hull builds them.
5. A build sheet that passes standard.md (R203, Ryan: "good enough to actually hand build from in blender"): true side, top,
   underside and bow-on views of one design at one scale, rendered from one Blender blockout; the length from the Godot rules table; a
   scale bar; the feature table; an INSIDE section (below); and a "Changed from the picture" list (R207).

## 2a. The concept guides; the builder designs (R207)

Ryan, Nov 11 2026: "use the concept pictures to guide the build. Where there are gaps like eclipse rings not all having
structural connections or if guns look oddly proportioned or something similar that, you should build differently. Use it
to guide, not the very final exact design." And: "Opus should have final decision making as the designer. It should follow
all of the other guidance we've discussed across the faction guides, lore, playbooks." The accepted picture sets identity
(mass, silhouette from above, character, palette, where the big features sit). The Blender builder corrects what would not work
as a real built object and lists each change, with its reason, on the build sheet before the build. Questions go to Ryan only
when the picture, the faction guide and the lore conflict, or a change would alter the ship's identity.
Ryan, Nov 12 2026 (R233): "You're the final designer and director." The Board makes the design
calls between concept and build, family distinctness included, and shows Ryan the result rather than asking first. First
case: the Eclipse flare (E14) carries one closed ring, so from above it never reads as a small zenith (E12, the split ring).
Ryan, Nov 13 2026 (R236): "The muse concepts are inspiration. You are the final designer and builder. All ships should fit the
design, lore bible and ship details from the game. We can revise or adjust the actual ships away from the concept, they're just
a base." So what a ship must fit is, in order: the game's own ship entry (Godot rules table: class, size, weapons and their arcs, hangar,
speed), the faction guide and the lore bible, the playbooks; the concept is the starting base. Where they disagree, the game
data and the lore win and the build moves away from the picture, listed on the build sheet with its reason. A concept that
needs a data change (C12's forward gun, issue 649) is a data job first, never a silent build change.

## 2c. Parts that read and fit together (R217)

Ryan's words in this section are quoted. The mechanisms (gun slots from the Godot rules table, the blockout over the stage 2 reference,
heights against a side view, the parts inventory, the fit check, ratios and structure counts) are the Board's method under
R202, written to answer the failures he named in R213, R217 and R218.

Ryan, Nov 11 2026 21:24 CST, on build sheets round 2 (A16, A17): "The tubes at the front of a16 concept are just circles on the
actual build? also the guns are visibly blocking the rockets and appear to be in front of an engine at one point. we need to
do a check to see how the parts interact together, how they fit the actual ship and the total cohesive package together.
there also just appears to be a lot less fine detail and texture ... the engines look like big tubes, the weapons look so
simple and just tubes". On A17: "the front is also just a flat block which does not match the concept." So, from round 3 on:
- Every part is modelled as the thing it is, at the build sheet already: an engine is a bell with a throat, inner cone,
  cooling rings and a mount, not a cylinder; a gun is a base, a mantlet, a breech and a barrel with a muzzle, not a tube; a
  launch tube has depth, a lip and a dark bore, not a disc on the hull; a rocket rack shows its cells. Surface texture (seams,
  grit, wear, paint) comes in the build; part shape does not wait for it.
- The bow and every big mass follow the concept's own shaping (bevels, steps, overhangs, cut-ins); a flat block where the
  concept has shape is a fault.
- The fit check, run on every build sheet and every build: no part sits inside another; no gun's firing arc passes through
  another part or the hull; no part sits in an engine's exhaust cone; no launcher's exit is blocked; every part sits on the
  hull on a mount. The sheet carries a fit view (top and side with firing arcs and exhaust cones drawn) and a fit report
  listing each clash and how it was fixed. A clash left in is a blocking finding.
- The Board judges every sheet beside its concept at the same size before Ryan sees it (R198, R213), part by part.

Ryan, Nov 11 2026 21:34 CST (R218): "how else do we scale that to the other parts of the ship? Engines and guns are the
reference but we want to carry that through to the whole model. Don't just patch singular behavior or examples, use it for
global learning and shaping the approach". So the method, for every ship of every faction and the station:
- The parts inventory. Before modelling, list every feature the concept shows, region by region (bow, midship, stern; top,
  side, below): hull plates and armour steps, superstructure tiers, sensor and antenna gear, radiators, hatches and bays,
  thrusters, engines, guns, launchers, claws and grapples, pipes and tanks, lights, faction marks. Each line names the part
  type, how many, where, and its sub-parts (what makes it read as that thing: a radiator has fins and a frame, a hatch has a
  rim and a seam, an armour plate has a thickness step and a bevel, a tier has a face, a roof line and openings). Nothing on
  the concept is left as plain surface on the model unless the sheet says why.
- One detail level for the whole ship. Every part is modelled to the same level as its neighbours: if the guns have
  breeches and muzzles, the hull has plate steps and the tiers have openings. A region of plain blocks beside detailed parts
  is a fault (Ryan's "the level of texture and details seem to vary wildly", Oct 21).
- Kit first. Each faction's kit (tools/blender/kits/FACTION/) holds every part type at that level, built once and reused by
  every ship of the faction, so the next ship starts at the bar instead of rebuilding to it.
- The fit check covers every part, not only guns and engines: antennas, radiators, hatches, claws and lights get the same
  clash, arc, exhaust and mount tests.
- The comparison is region by region. The nine-cell blob sweep views (bow, midship, stern from top, side and below) are
  rendered beside the concept at the same view, and the inventory is ticked off per cell: present, shaped, detailed. That
  table is on every sheet and every build.
- Every round's feedback goes into this section as a general rule, never only into the one ship's notes.
- Every part has a job (R221). A part that does nothing on the ship (Ryan on the Hullbreaker chains: "let's get rid of the
  chains randomly around the ship. There's no purpose") is cut; the inventory names each part's job, and a part with none
  does not ship. Junky is still on-brand for Hullbreakers, but junk that is bolted on for a reason.
- Parts must not look like they conflict, not only not clash (R221: "There's a gun directly behind the rocket pods on a16
  which seems like it conflicts?"). The fit check adds each launcher's backblast cone and each rack's firing lane, and a
  gun whose barrel points at or sits in another weapon's lane or blast is a clash even when no mesh touches.
- No gun behind or aiming through a sensor (R240, Ryan, Nov 13 2026 18:03 CST: "I still see some guns right behind or facing
  satellite dishes and antennae"). The fit check's SENSOR test (clash.py check 3c) sweeps each gun's whole firing volume
  (every bearing of its Godot weapon-slot arc, every elevation it can reach, out to 60 percent of the ship's length) against the
  box of every dish, antenna and mast piece, padded by the gun's calibre; any hit fails the sheet, even where the barrel
  would fire just over the dish. The fix is the designer's: lift the gun on a barbette, lower or move the sensor, or both,
  listed on the sheet's fix table.
- Every strut ends on metal (issue 2460; Ryan, Nov 30 2026 playtest: "eclipse ships have an issue where things aren't
  actually connected. there are support beams touching nothing"). The fit check's STRUT test (clash.py check 2b) holds both
  ends of every two-ended connector (K.strut, K.pipe and K.chain, any faction) on another piece: the end point inside a
  closed mesh of it, or the end (its point and its own end ring or lug) within 4 cm of its surface. The MOUNT test alone
  passed a strut fixed at one end and hanging in an open bay at the other, and a pipe run on saddles that stops short in the
  open. On an open section, land the end on the flange or wall that is actually there; a run that stops short of a band takes
  the run into the deck (a knee down and a deck collar: the Directorate pipe's sunk ends) or onto the band.
- Every piece sits on something (issue 2460 rounds 2 and 3, the playtest root cause map RC7: "if one ship has this issue,
  i'm betting others do"). The fit check's DRESS test (clash.py check 2c) works on mesh pieces (connected face sets), not
  objects: one merged plates or studs object holds hundreds of separate pieces, and each must touch something that reaches the
  main hull (overlapping, or within the MOUNT test's 5 cm). A piece of a part held wholly inside a closed piece of that part
  (a gland sealed in its throat) belongs to it; inside an open or concave housing it does not, so hang it on something (the
  Chorus glands' tissue tethers, the Eclipse null cannon's slot posts and trunnion arms). A pore or stud placed on an ideal
  shape is seated onto the real lumpy mesh (the Chorus kit's seat_on). Both tolerances scale down on craft: at most 0.5
  percent of the ship's length. Dressing laid over the hull (blades, shingles, patches) registers keep-outs so no hull plate is
  laid under it. Surface parts take their roll from the ship's axes, never an arbitrary perpendicular: a square part at 45
  degrees to every hull line reads as stuck on (the Archive-ship's thrusters).
- Layered dressing never passes through itself (issue 2460 round 3, the root cause map: E11's stern blades touched, so DRESS
  passed them, but they crossed). The CROSS test (clash.py check 2d) is on by default, read from what the kit names a piece:
  blades, feathers, fins, vanes, shades, scutes, shingles, slabs, louvres, lappets, plates (a kit plate piece), layers and
  steps fail when one piece's faces cross another's. Names are read by word, singular or plural, inside compound words; any
  off word wins (blade_a_welds is a weld, a corona line is off), and a piece's own paint words never count (the silver of
  star_fin0 painted gw_silver), while a piece named like a paint is still its kind (a shade named shade2). Pieces survive
  batching: K.emit and K.grown_hull record each face's kit piece and paint (K.xunits); a piece's one id, used in receipts,
  error rows and CROSS lines, is its object, its place in the object and its paint (C10_body_flesh/2:lip_lappet0[flesh]),
  or the object's own name for a standalone object. Every mesh island of a piece is
  its own slab, so lappets merged into one part object, or slabs merged into one piece before the kit saw them, still fail
  when they cross; a grown item (a blade with its own steps) is one piece. Every tie is resolved once, before the test,
  into a record (laid piece, host piece, host island), written to the fit json's ties with each piece's object and the
  host island's place in its object: an exact hand tie (K.tie(object, host) or a kit piece's p.comps[-1]['tie'] = host)
  finds its host by its exact name anywhere in the part, whatever its paint (a K.no_cross object keeps its own name for
  this), and must name exactly one piece with mesh. Every declaration (a tie, a K.seat piece, a K.no_cross group) is checked
  against the part's full piece list, faceless pieces included, before any empty geometry is dropped: the exact matches are
  counted first (the laid piece itself included), then exactly one with mesh is required; none, several, a piece that
  names itself, an empty piece at either end, an empty K.no_cross member, a K.seat for a part that is not placed or ties
  that run in a circle are CROSS errors and grant nothing; an inferred tie never crosses a K.no_cross unit (only a hand tie can); an inferred tie (a piece names its host first: blade3_step on blade3, plate_00_layer1 on plate_00,
  layer0_plate_violet on layer0_violet) matches the name without its own paint and only when exactly one piece of the part
  has it; every other name is its own piece, kind included (blade3 and fin3, lappet0 and lappet2). The host island is the
  one the laid piece's islands cross most, so a step running from one slab of a split sleeve into the next fails. A laid
  piece may cross only its host island and, up the chain, its host's (E14's stepped block on its layer on its plate).
  K.no_cross(object, set, unit) groups objects by hand. A part's mount pieces are exempt only against its seat, the one hull
  island nearest the point the kit placed it at (K.seats); a through-mount names any other seat, and the mount pieces it
  covers, with K.seat(part, object, why, pieces), each name resolving to exactly one mount piece (E11's spinal emitter's
  breech plate courses through the crescent blade);
  a mount piece cutting any other hull piece or slab fails. Pieces that wrap, pierce or inlay by design are off: rivets, studs,
  bolts, fasteners, straps, bands, collars, clamps, welds, seams, trim, corona and light strips, and the interiors;
  K.cross_ok(object, why) opts one object out, and a kit piece's p.comps[-1]['cross_ok'] = why opts one piece out. Fix
  the clearance in the shared builder before reaching for either (sol round 3: the Sunward twin barrels now stand 3.6
  calibres apart and each cooling ring is narrower than its pitch; claw armour is held back from every knuckle by its
  reach times tan(half the bend)). The hull plating layers (plates and panels
  objects) are stacked and overlapped by design (R275, R292): their crossings are counted in the fit json, not failed. Lay
  overlapping rows aft first, bed each root in the hull and lift only the tail, by the measured height of the row behind (its
  step plates included) under the blade's footprint; size blades by the real distance to their neighbours, not by equal
  angles; an outer plate of a layered fan sits under the edge of the one inside it.
- Weapons carry the hull's detail density, measured (R224: Ryan on the Eclipse weapons, "They also just look smoother and
  less detailed, maybe slightly less poly than the rest of the ship"). The fit check reports, per part type, triangles
  per square unit of surface and edge features (seams, steps, bevels, greebles) per square unit against the hull's own; a
  part type more than 25 percent under the hull on either is flagged on the sheet and fixed in the build. This applies to
  every faction and every part type, not only weapons. The paint carries it too (issue 601): the paint stack puts its
  scuffs, rivet rows and wear on at ship scale, the same on a gun as on a hull plate, and stage 5 measures every part type's
  texels and paint detail per square unit against the hull's beside the mesh numbers (tools/recipe/density.py, the job's
  density.json; a part type under 0.75 of the hull is flagged).
- Weapons are designed per faction from the lore (R221: "their turrets look the same as hullbreakers. We should have those
  be more unique per factions and fit the actual weapons they use per lore Bible and faction rules"). Each faction kit's
  guns, turrets and launchers are built from what that faction's weapons are (Godot weapon ids, the lore bible, the
  faction sheet in factions.md): their mount, housing, barrel and muzzle say how the weapon works. No turret silhouette is
  shared between factions; the sheet shows each weapon type beside its lore line.
- Seams go round machines (R226, RULEBOOK 5.17): a gun, turret, casemate, launcher, engine, thruster, claw or sensor mast
  sits wholly in one piece, so the sheet moves or kinks each seam's plan path round them; plating, ribs, rails and openings
  such as a launch bay may tear across. The stage 4 audit tests each seam along its path and fails only a machine on it.
  A longitudinal seam (a peel) is one level plane in the game: the sheet sets its height clear of every machine under it, one
  per compartment, as many as the faction's breaking needs (issue 618: E11 peels its dorsal tiers and its crescent layers).
  The plane takes everything above it, so the insides need a clear band just above it (E11's deck kept 0.5 below its peel);
  a peel through decks, septa or rooms leaves their halves outside the torn hull (issue 623: C10's belly peel, 1512 triangles,
  was dropped). A transverse path runs on straight past both flanks (E11 to 6.2 off the axis, C10 to 7.5): the game weighs the
  tear's height by how far across the path a point is, so a path that stops at the flank tears the insides and the plating at
  different places there (C11: 171 triangles outside, 0 once the paths ran on). death_seam_check counts both.
- Detail scales with the part's size (issue 618, from R224 measured on E11): a kit part built large keeps the hull's detail
  density only if its plate courses, rings and bands are laid at the hull's own plate size in world units, never as a fixed
  count per part. The E11 projector at 7.6 long read 0.44 of the hull's triangles per square unit with the counts that served
  E12's 1.05 emitter; the Eclipse kit now lays its plates by size (tools/blender/kits/eclipse/parts.py, panels).
- Every face reads as stacked scrap where the faction's language is scrap brick (the Board on issue 633 round 1, Nov 13: the
  Hullbreaker class builds read as big smooth grey faces with a few small greebles; R196, R197): plates laid in courses at the
  hull's plate size in world units both ways, patches over joints and over plates, upward faces terraced in steps, never flat
  lids (the sheet kit's courses plating, tools/blender/build_sheets/kit.py, opt-in per ship).
- The outline from above is measured before dressing (the same review, R233): the plan's width at stations along the length,
  off the concept sheet's top view, so the class's defining shape (a wedge prow, a tapering nose, a bow block) is carried by
  the hull itself, never by a part bolted to the same box.
- Massing is checked as hard as parts (Board, Nov 12, from round 3: every part passed its tick while the hull still read as a
  lump). The sheet reports the concept's and the build's length to beam to height ratios, and the per-cell table adds a
  structure count: distinct masses, tiers and steps per cell, concept against build. A part list that passes over the wrong
  massing is not a pass.
- Build and judge from the whole concept and every sheet view first. A crop is only for close comparison after the whole
  view matches (R229, Ryan Nov 12: the A17 grabbers were lost to a bow crop).
- The builder never grades its own sheet alone: the Board (or another model) judges the side-by-side before Ryan sees it
  (RULEBOOK 2.2, R219).

## 2b. The insides (R98, R209)

Ryan, Nov 11 2026: "keeping in mind the hits, the breaks, the deaths and everything that affects the internals of the ship so
we don't run into the issues of before with just empty looking husks". What he was reacting to: broken pieces that were
"visibly empty" (R98) and wrecks that looked sliced (R186). So:
- The build sheet's INSIDE section gives deck levels, bulkhead and frame stations, the core and the engine room, magazines and
  machinery spaces, armour thickness by zone, and the break lines placed by the faction's rule (factions.md "How it breaks";
  the breach anchors of HARDPOINTS.md, issue 363).
- Every hull has real thickness and those insides, sized to read at the battle camera when a piece breaks away: decks, frames,
  machinery shapes, lit or burning spaces; never flat caps or a hollow shell. Chorus: flesh, bone and organs. Glasswrights:
  layered glass and light.
- Hits, wounds, breaks and deaths use the insides where they exist (RULEBOOK 5.4, RULEBOOK 6.14, R416; `contrib/opus/plans/cohesive_damage_v2.md`).
  To keep the whole chain from ship build through weapons, hit wounds, capability losses and destruction singular and cohesive:
  (1) **Blender Interior Kit V2 (issue 1743, R416 Layer 3), built:** `Kit.finish()` runs
  `tools/blender/build_sheets/interior_kit.py` on every sheet, so a rebake upgrades its insides with no sheet edit: reactor
  vessels with containment rings, headers and core slits (`core`, `ecore`; the room around a reactor stops glowing all over),
  turbine drums and manifolds (`engroom`), tube racks in retaining frames (`magazine`), equipment rack rows and risers
  (`hrack`, `machinery`), gantry rails and roof trusses (`hangar`), ribbed bays with consoles, archive stacks or crates (every
  other room; Eclipse bays take truss braces, never ribs), I-section girders and edge flanges under every deck, a collar,
  stanchions and a framed arch on every bulkhead, and for the Chorus vascular ridges and sac lobes on organs, knobbed bone
  struts between hoops and fibrous ridges on septa (no metal). The Glasswrights' prism nodes and lens collars are built in
  `tools/blender/kits/ithar/hull.py` `insides()`. A piece furnishing a room stays inside the room's box; any other piece is
  dropped whole when it comes within 0.006 of the ship's length of the skin; long pieces are cut into short runs so the death
  cut tears them (R226). Every inside gets box UVs (one trim tile per 0.055 of the ship's length) and the mark `interior_kit = 2`.
  Paint (stage 5) then gives each zone its role's material (R420, Ryan Nov 22; contrib/opus/plans/global_cohesion_standard.md
  sections 3 and 6.1): the kit's zone colours and lights in `kit.py` (engroom orange, magazine red, vat lime and the rest) are
  role tags only. `interior_trim.ZONE_ROLE` maps every zone to a role (wall, deck, frame, machinery, core, organ, gland, bone,
  glass, glass_strut; an unknown zone stops the paint), and the faction's `interior` block in `godot/fx/faction_looks.json`
  (one table for Blender and the game) gives each role's colour, which roles stay unlit, the strip strength, the core light,
  the glow and the area light guide (a warning, R555); the stack only picks the trim set per role (`interior_trim.py`: panels, flesh, bone,
  glass; albedo, ORM, normal, emission). Rooms
  differ by their modeled pieces, roughness and panel contrast, and a fixed per-zone shift of at most 15 percent, never by
  colour coding. Shared guides (R555: look numbers, a warning line on the sheet over them, never a fail): every role but
  bone and glass about 0.11 linear albedo (`WALL_MAX`), trim light about 0.25 area weighted (`EMISSION_AREA_MAX`; a trim's
  strength is fitted under it unless its strip or glow sets `area_fit` False); only the core keeps a constant light. The values match the 1741 breach interior
  (faction_looks.json `wound`). Chorus bone is dry ochre-ivory with no glow and its tissue deep wet crimson-umber with a few
  dim olive-amber pores (Ryan, Nov 22, insides only; the hull keeps its olive hide); the Directorate is cool brushed steel-slate
  with blue strips. Stage 7 writes one `<CODE>_inside_<style>_<key>_*` set per trim style, records each interior map's
  measured mean and copies each room material's role into the contract as `interior_roles` (Godot's glTF import drops material
  extras; the game's breach shader reads this, PR 1755), and `check_export.py` fails a V2 export with a room surface without UVs, a painted room material without the
  trim maps or without its `interior_role`, a role that does not match its zone, a room off its faction's table, a wall over the
  ceiling, a non-core constant light, a lit unlit role or trim light over the faction's budget, a Chorus room with metal,
  magenta, neon lime or glowing bone, a Glasswright room with metal, or an Eclipse room whose green is not its lowest channel;
  interior triangles over 45 percent of the ship are reported, never a fail (rule 3.9). Review the result with
  `python tools/blender/build_sheets/cutaway.py <blend> <out> "<title>"` (centreline section, plan section, close cutaway;
  stamped with revision and stage), on the stage 4 build or the painted stage 5 blend; the build sheet's own cutaway view shows
  the modeled pieces too; `cutaway_lineup.py OUT "<title>" <blends>` puts the six reference ships on one strip at one exposure (R420). (2) **Palette
  and core:** a legacy (non-V2) paint keeps its old `INSIDE_TINT`; the Eclipse inside core takes violet-white from
  `faction_looks.json` (zero green inside), and `#1422` flips `CORE_RGB` itself for the hull; runtime Wounds V2 (`#1741` Layers 1 + 2) immediately upgrades all 45 already-installed ships with a faction
  triplanar PBR interior shader and breach-mouth 3D dressing without waiting on rebakes; (3) **Exact hardpoint/slot tags:**
  keep weapon hard points (`hp_w<slot>_*`), turning turret nodes (`turret_*`), engine nozzles (`hp_eng_*`) and bay doors
  (`door_*`) accurately tagged by slot and section, because live capability-loss damage reads those exact nodes when weapons,
  engines or shield generators go offline. (4) **Destruct v2, pre-labelled break pieces (issue 2404; plan section 11.2;
  `tools/recipe/destruct_v2.py`):** written only for a ship whose ship json sets `"destruct_v2": true`; the switch is off for
  every ship until the 11.6 proof slice on Ryan's PC, and a ship without it exports byte for byte as before. Stage 7 then cuts
  every triangle a seam crosses along the seam (a machine's part triangles stay whole), labels each triangle with its segment
  (one side bit per v1 seam; a machine's part triangles take its box centre's segment, RULEBOOK 5.17) and writes, beside the
  untouched v1 record, `voidsworn_destruct.v2` (version 2; fx_hull.gd still reads version 1, so the game breaks the ship the old
  way until the label split lands): `label` (the per-vertex segment in `TEXCOORD_2`, which Godot 4.7 imports as `CUSTOM0`
  red; a vertex two segments share is split), `ranges` (per surface, `[segment, first triangle, count]`, triangles sorted by
  segment), `segments` (id, side bits, rules sections, side, rough mass as a share of surface area, triangle count, x
  extent), `joints` (one per v1 seam, with the segment pairs it parts), `legal` (every set of open joints that leaves at most 3
  main pieces, each at least 0.15 of the length), `joint_faces` (one hidden child node `joint_<j>_s<a>_s<b>` per joint side:
  the torn wall from the hull's label edge to the nearest liner point, at most 0.04 of the length deep, material
  `<CODE>_joint`, hidden by `KHR_node_visibility`, which Godot imports as `visible = false`; each has a partner with the same
  points facing the other way), `rooms` (each `in_<name>` room the sheet placed: kind from its zone material, role magazine,
  core, engine, crew, hangar or other, box, segment of its centre, segments it spans) and `owners` (the segment of each machine,
  turret node and door node). Stage 7 also writes `<CODE>_destruct_v2.json`, the same record without the ranges, to commit
  beside the ship. `check_export.py` checks v2 when present (or switched on): every ship triangle labelled, no triangle mixing
  two labels and each on its segment's side of every seam, ranges agreeing, no machine split, every joint face hidden and
  paired, and the joints, their face pairs and the legal sets derived again from the v1 seams and the labelled mesh (never
  taken from the payload's own lists); every room's centre and corners see the hull's own skin along all six axis rays (a
  room under an opening or past a taper fails); a v1-only ship is checked as before (`destruct_v2_selftest.py`, row `destruct_v2_tests`; `check_export_selftest.py`
  v2_no_label and v2_unpaired on a real v2 export). Shapes the plan left open were picked as the simplest: the joint face is
  the wall strip only (decks and rooms tear by their labels), and mass is a surface share.

## 3. Steps

| Step | What | Where | Seat |
|---|---|---|---|
| A | Direction pictures, three per faction | Concept job from the factions.md directions; Muse supplies written ideas and research | Neon on Nano Banana 3 (R581) |
| B | Ryan picks one direction per faction | one sheet per faction, the Board's pick stated | Ryan |
| C | Fleet brief: feature table per ship | docs/ship_pipeline/fleets/FACTION.md | Board or an Opus helper (high effort) |
| D | The build sheet per ship (R203, R209, R213): one Blender blockout designed from the accepted concept, true views, feature table, INSIDE section, changes from the picture | docs/ship_pipeline/build_sheets/SHIP/ | Board-assigned Blender builder (RULEBOOK 2.6); Board checks beside the concept, Ryan looks |
| E | Recipe stages 1 to 7 on the PC, one ship at a time | tools/recipe/1_concept_in.bat to 7_export.bat; ship file tools/recipe/ships/SHIP.json from _template.json, naming the build sheet ("sheet", hull module sheet_hull; worked example corsair_A16.json) | Board-assigned Blender builder (RULEBOOK 2.6) |
| F | Blob sweep: nine cells, bow, midship, stern from top, side and below, beside the concept views | docs/ship_pipeline/BLOB_SWEEP.md | Assigned builder or Codex renders, Board looks, Ryan's eye decides |
| G | The ship in the game on the look bench, battle camera first; ship exteriors before and after per faction at cameras 170 (true pixels) and 26, V2 look on, every tile labelled code, revision and the stage its stamp proves, stills from another commit refused (issue 2398) | tools/pc/jobs/look_bench.bat; tools/recipe/pilot_sheet.bat AFTER BEFORE (tools/recipe/pilot_sheet.py) | Codex |
| H | Ryan sees one image: the ship at the battle camera beside its concept | | Board |
| I | Only after Ryan's yes: publish the checked build into build\godot (section 0, rule 15) | tools/pc/jobs/publish_ship.bat JOB_DIR CODE COMMIT GLB_SHA | Board queues it |

**Per-detail agents in the exteriors pass (R486, Ryan, Nov 30 2026).** The method that worked for layered effects applies
to ships: in the big exteriors pass, each detail family (guns and turrets, engines, windows and lights, seams and panel
lines, the insides shown at breaks, wreck pieces) gets its own agent. It works in the shared faction kit, never on one
hull (Ryan, Nov 19: cohesive via shared kits), judges its detail in its own close render, and then one combined pass judges
the whole ship at cameras 170 and 26. The two-pass scale split (a kit-scale pass plus a close-up pass, issue 2418) is used
only for hero ships and close-up work, not every ship.

**Battle-camera contrast comes before per-detail rollout (R509, Ryan, Dec 1 2026).** Before the per-detail agents run on
more factions, each faction gets one contrast pilot: a repaint of one installed hull whose large light and dark masses,
bow focal accent and faction colour read at camera 170 at true pixel size, shown in the real game (look bench, full
graphics, camera 170 and 26) beside today's paint. Ryan picks per faction; then the per-detail agents work inside that
picked value layout. Close-ups count as much as camera 170: Ryan zooms in to look at ships, so every pilot is judged at
both, and per-detail work stays in the plan for the close view. The Sunward per-detail pilot already in review (PR 2446)
still lands. Why: Neon's Dec 1 audit
(contrib/neon/reviews/audit_looks_sound_1201.md, part 1) showed the V2 paint pilots read almost the same as V1 at camera
170 and the per-detail kit is too small to see there; Ryan picked "Battle-camera contrast first" (decision card, Dec 1
14:38 UTC), and added: "I specifically do zoom in to look at ships so it's not just battle camera I care about" (14:40 UTC).

**The battle-camera read comes from light and relief, not paint (R545, Ryan, Dec 3 2026).** After five contrast pilot
runs on paint (issue 2569) moved the camera 170 picture by under 1 percent, the read is made by the battle lighting
(render/look.gd key, fill and ambient, render/look_rim.gd rim light): lit faces and the silhouette catch the sun's side
and recesses fall into real shadow, so the read moves with the light. The hull surfaces Ryan picked on Dec 3 (issue 2851) then give each faction its own
surface detail for that light to catch (Sunward raised strakes; Eclipse and Meridian stay smooth or flush with cut seams). Paint stays a gentle support and never paints bands (R523). The lighting pass is judged on real
battle shots, before and after, at cameras 170 and 26, on ships and effects together, since it changes both.

**The V2 battle key stands 14 degrees up (R596, Ryan, Dec 24 2026).** Pick M-3A-LOCK, from the 7.5 against 14 degree
key-light deck test on V18_51 and I8_37 (issues 4366, 4404, 4418). `V2_KEY_DIR` in render/look.gd keeps the R545 bearing
and rises from 7.5 degrees above the board plane, so the 7.5 degree grazing angle is superseded. A low sun (the dead star's
disc, the sky's Hollow Sun) is lifted to the same 14 degrees. `VS_KEY_ELEV=7.5` tips the key back for a comparison capture
only; unset, blank or no number uses the locked key. Pick M2-ROLLOUT, the same day: the Track M2 full-fleet rollout of the
M1-6b hull surface to the remaining 41 ships is approved, and starts after Export 7 is staged.

**One rebake per faction carries every exterior fix (R511, Ryan, Dec 1 2026).** Fixes that change installed ships (fit check
fixes such as issue 2460's struts, the damage foundation, the contrast pick and the per-detail kit) are not rebaked one by
one. Each faction is rebaked once, when its per-detail kit lands, with every pending fix for its ships folded in; a
separate partial rebake (such as the 21-ship 2460 list) is not run. Why: Ryan: "I'd rather be comprehensive at once with the
fixes so we don't lose anything or cause conflicts" (Dec 1 15:46 UTC). A ship with no pending fix whose OK'd review bake is
still current is not rebaked at all (R584).

Captures and benches use the new builds (R368, Ryan, Nov 20 2026: "we need to start using the actual new ships for references rather than the old builds"): `godot/render/hull_age.gd` labels each ship NEW or OLD from the tracked manifest, `HullAge.guard` refuses old hulls in a reference run unless ALLOW_OLD_HULLS=1, and O1_37 is the named teaching exception (issues 1767, 1791). NEW means the layout only, not the approved model (issue 1291).

The seven recipe stages, each a double-click file that stops with FAILED and a non-zero exit when it should:
1 concept in, 2 optional legacy shape reference (mandatory Stage-2 TRELLIS.2 AI shape-reference tracing is retired; active
ship builds use procedural pure-NumPy/Blender Phase 1 build sheets directly in stage 3), 3 the build-sheet hull and outline
overlap, 4 the faction parts kit and its audit, 5 the paint bake, 6 the LOD chain and its cost, 7 the game export with
hard points.

## 4. The checks that prove it

- Stage 3: the outline overlap with the concept at the concept's own camera is reported, not a pass bar (RULEBOOK 5.8; was
  90 percent, R147). The stage prints the number and its picture; read them and say so in the report.
- Stage 4: the audit lists nothing: no part floats or is sunk, no machine crosses a break line (R226; structure may), no gun
  aims backward or into the ship. audit_selftest.py proves the audit can fail. Transverse seams are required, the longitudinal seam is optional.
  A sheet ship first passes sheet_contract_selftest.py (the sheet's data reached the recipe unchanged but for units).
- The death seam check (godot/fx/test/death_seam_check.gd, RULEBOOK 5.17) kills a written ship as its own Godot hull class and
  faction, the way a battle kills it (issue 1422, Nov 29 2026). It used to kill every glb as a corsair Battle-barge, a
  three-piece breakup that a frigate never gets, and failed E13 (104 triangles) and S9O (21) on a cut the game never makes.
  The A16 fixture keeps the Battle-barge as the hard case.
- Stage 7: check_export.py passes: every weapon slot in the ship's Godot weapon list has a hard point, every hard point is on the
  mesh (an engine point at the centre of an open bell passes by its bell: rim, throat and clear exhaust), every turret rests
  inside its own arc, and the breach anchors meet their contract. An install refreshes the game's ship cache and reads the
  ship back through ShipView, or the stage fails. The contract's count comes from the hull's class and faction
  (factions.md, "Breach anchors by class"; issue 363), never from a constant.
- Stage 5: the surface-detail check passes against the faction's floors (section 0, rule 16; issue 1517). A FAIL is a
  flat clay skin: fix it in the faction's paint stack (R333), never by lowering the floor.
- Stage 6 reports cost; costs are never capped (R111).
- The insides (R209): a break render of each authored break line at the battle camera and at camera 60 shows decks, frames
  and machinery, never a hollow or flat interior. A hull that shows one is not done.
- The blob sweep is a viewing instrument, not a pass bar (R121): the Board lists what it sees, Ryan decides.

## 5. Traps

- A model-space height is undone by ShipView's fit and centring. For board clearance use `HULL_LIFT` in
  `godot/render/hull_table.gd`, in drawn game units after fitting (E14, D20_23: R266, issue 811). Unlisted hulls keep zero
  lift. Keep the rules root on its hex; the hull, markers and visual centre carry the lift. Camera framing and fallback
  effects use that visual centre; authored hard points, weapons and shields follow the fitted mesh. Check at camera 170
  and at the lowest idle bob before changing the height.
- One three-quarter concept is not enough: rounds 7 and 8 could not fit the bow from it (R162). Three views, always.
- Generated sheets hold identity, palette and view angle, and never counts or aspect (Muse's C15s trial). Write the table first.
- Sea-ship parts creep back in every generated picture: porthole rows, lattice masts, cranes, keel fins, stepped decks. Check
  every sheet against the "Never" list before it reaches the recipe.
- The AI shape reference mangles guns, bridges, masts, tanks, bows and nozzles. They are rebuilt from the kit by default.
- Hand-built parts must carry the hull's level of surface detail, or the ship looks assembled from two games.
- A model's own visual check is a hint, never proof (an AI inspector once passed a prop clipping through a sill); the scripted
  stage 4 audit is the check. Generators drop thin wires, text and fine greebles: build those in code (from the archived
  harness brief, docs/archive/briefs/blender_build_harness.md).
- Heavy work runs on the PC; GPU work is sized to the job (RULEBOOK 3.4, R293). Deleting on the PC follows RULEBOOK 3.3:
  jobs and the cleanup janitor may remove their own rebuildable leftovers under its safe rules; nothing else without Ryan.
- A hull whose weapon list changes in the Godot rules table needs stage 7 again, or check_export.py fails on a missing hard point.

## 6. Worked example

The Hullbreaker cruiser C15s_23, ship rounds 7 and 8, pull request 401: tools/recipe/, tools/recipe/ships/C15s_23.json,
101,892 triangles, 28 hard points (18 gun muzzles from its four weapon slots, 3 engines, 6 breach anchors, 1 core). Its
concept is one of the old ones: the redo replaces the concept, not the recipe.

## 7. Job template (one ship through the recipe)

The example uses the Blender specialization (RULEBOOK 2.6). Follow the dated line in contrib/opus/LOOP.md
"The seats" for new assignments. Match Owner and Branch, pick one Tier (light, normal or heavy), add Base only
for a dependency and include Effort (Codex) or Models (Muse) where applicable. Queue GPU runs on the PC.

```
Owner: opus
Brief: docs/playbooks/ships.md (section 0 binds); docs/ship_pipeline/RECIPE.md; docs/playbooks/factions.md (the FACTION sheet); the ship's build sheet docs/ship_pipeline/build_sheets/SHIP/
Deliver to: tools/recipe/ships/SHIP.json, tools/blender/kits/FACTION/ (only what this hull adds), docs/shots/ships/SHIP/ (blob sweep, bench sheet), docs/ship_pipeline/build_sheets/SHIP/manifest.json
Branch: opus/issue-<number>
Tier: normal
Done when: stages 1 to 7 end without FAILED; the outline overlap is reported, the audit and check_export.py pass and their output is pasted in the report; the manifest matches the build sheet (run_all_checks); a break render of every break line shows decks and frames, never a hollow; the nine-cell blob sweep and one battle camera bench image are committed. What Ryan will see: the ship at the battle camera beside its concept.
Approved pick: <the line from `node contrib/opus/tools/fleet_list.js --pick "FACTION|Class"`: the concept Ryan approved, with its ruling>
Build sheet: docs/ship_pipeline/build_sheets/SHIP/ (passed standard.md on <date>; Ryan's look on <date>)
Route per part: kit, hand-built, or generated (generated names its reviewed part-library entry, R96 Q5)
Inside: the sheet's INSIDE section (decks, frames, spaces and machinery through the whole hull, armour, break lines by the faction's rule, breach anchors)
Paint stack: the faction paint by name (sheet ships: tools/blender/kits/FACTION/stack.py, "bake": "stack"; traced hulls: paint.py), its masks, trim sheets and decals (R96 Q1)
Budget: triangles, draw calls and surfaces reported; scene gate ms measured on the 5080 (R111); no triangle budget or target (R553)
```

The four last lines are filled in before the build starts. A change to the sheet during the build is written on the sheet,
with its reason, so it reaches Ryan as a decision (R214).

The pull request body carries the evidence (R214): the build sheet link, the manifest, the budget numbers, the stage
results, and every change made to the sheet. A build pull request without it comes back from the outside check as BLOCKING.

## 8. Seat

The Board assigns the Blender build and recipe run under RULEBOOK 2.6. Keep the Blender specialization and
existing assignments. Follow the dated routing in contrib/opus/LOOP.md "The seats" for new tasks, including
tool repairs and captures. Neon makes concept pictures (R581, Dec 2026, superseding the R451 drawing clause). Muse supplies written design, research and optional
feedback on finished work (R451, drawing half superseded by R581; R541). The Board writes the fleet briefs, accepts sheets, looks at every sweep and
puts one image in front of Ryan. Hand a picture back to the Board whenever a gate passes but the ship looks wrong:
a pass on the numbers is not a pass on the look.

## 9. Solid objects near ships share the hull finish (Ryan, Nov 20 2026, R362)

Anything solid that flies or floats near a ship is built from the ship part kits and gets the hull finish: the faction's
paint, the LOOK.hull brightness band (look.gd READ) and the rim light (look_rim.gd), at a detail level that holds up
beside the hulls at c26. That covers torpedoes and rockets (the torpedo redesign thread), strike craft (fighters,
bombers, spores; issue 1373), battlefield wreckage (issue 1362) and anything new of the same kind. Glowing effects
(beams, shields, flashes, explosions, skies) stay effects and are not covered. Why: code-made tubes, boxes and grey scrap
sat beside fully painted hulls and made the whole scene look cheaper (inventory:
/mnt/project-files/board/asset_sources_1120/blender_vs_code.md). A new solid object that skips the kits needs Ryan's yes.

**Torpedoes and rockets (issue 1379 run 2).** `tools/blender/build_sheets/munitions/munitions.py` builds each body from its
faction kit's own parts (plates, rivet rings, the craft drive, the rack's rocket noses) in the old casing's frame (+X the
nose, x -1.15 to 1.15) and writes `godot/fx/munition_bodies/<faction>_<look>.glb` (small files, kept in the repo like the rocks).
`fx_weapons.gd` flies that body with LOOK.hull on every surface; a faction with no file keeps the code casing.
`fx/test/munition_body_check.gd` checks the frame and the finish. A new torpedo faction adds a builder there, never a
code shape. Each body is painted by its faction's paint stack (`kits/<kit>/stack.py` through `kits/shared/paint_stack.py`,
the Hullbreaker stack at its craft sizes) into small 512 atlases, so it wears the same paint as the hulls (Ryan, Nov 20:
"are we going to paint it and add more detail after?"). A munition is a few pixels on the board, so it carries detail at
the ships' density (seams, fins, conduits, slits, bolts) and its baked albedo may be lifted per faction (`LIFT` in
munitions.py; Sunward 2.3, since the black-iron finish read near black in game: Ryan, Nov 20, "Brighten"). A kit body
drives like a ship: a ship-size engine core at its nozzle and the ships' own engine trail (SH.TRAIL, faction engine colour
and trail style, a short wake), never a flame card, a halo or smoke puffs (Ryan, Nov 20: "the trails/engine effects look
super basic and weird"; fx_weapons.gd `_kit_trail_*`). A munition shot down by point defence never burns and never
flashes like a hit (look PD-C, Ryan's pick Nov 21 from board/torpedo_rework/tp_pd_*.jpg, after "it's hard to distinguish
whats a hull hit vs explosion"): pale tracer dashes from the target to the round, cold blue-white sparks, dark flak puffs,
and the round's drive goes out and it tumbles away trailing grey smoke (fx_weapons.gd `_pd_fire`, `_shot_down`). Fire and
an orange fireball belong only to a round that reaches the hull.
A munition leaves its own ship (Ryan, Nov 21: the torpedo "appears out of thin air" and "shoots straight up"; picks from
board/torpedo_rework/launch_1121/TL_*.jpg, "Yes much better"): it starts at its mount, slides clear along the tube with
its drive and baked nozzle glow dark (a torpedo for 0.7 s, rockets 0.14 s, the star 0.22 s), lights with a flash at the
nozzle, then turns onto the target. The slide and the flight are one speed curve (issue 3112, Ryan Dec 6 2026: they
"jump out of the ship, stop and then accerlate"): the round leaves the mouth from rest, gathers speed along the tube,
meets ignition at the speed the drive starts from and keeps accelerating, never slowing or stopping at ignition;
the flight leaves along the tube's level heading and bends onto the target, paced along the path's own length
(`_launch_curve`, `launch_speed_curve_check`). It flies flat (issue 1713, Ryan Nov 22: "I'd think we'd keep it flat"): a deck
tube's slide rises at most about 20 degrees, and from ignition the flight never climbs above the higher of its ignition
point and the target (`torpedo_flat_flight_check`). Between altitude bands (issue 1582) it stays a straight line that
slopes only to the target's height, with no cold-launch pop or arc (Ryan, Nov 23 2026, decision card in the stage 2
thread: "Keep them flat", over the stage 2 brief's pop-and-arc; `movement_stage2_check`). Drawn size against the ships (`ROUND_SIZE`): torpedoes 0.5 and
rockets 0.7 of the old round, with trail and flashes to match; the slide distance does not shrink with it
(fx_weapons.gd `_launch`, `_launch_step`, `_ignite`).

## 10. The ship detail standard (Ryan, Nov 22 2026, R411; RULEBOOK 5.18)

Ryan approved the Ship Graphical Detail and Consistency Upgrade Plan as the standing standard for every ship from now on.
A build brief, sheet or PR for any ship follows all four; a ship that cannot says why on its sheet.

R540: Each metal faction keeps its own surface language and none uses another faction's raised panel grid. Sunward is forged scale (Ryan's Direction A, Dec 6). Forged scale is the Sunward kit default for every hull (issue 3155, after Ryan's R547 OK on the Vigil, Dec 6 17:34 UTC): every Sunward plate call (the sheet kit's loft plates, Capital.plates for Hammer and Hearth, each sheet's plate jobs) goes through forged_scale, which lays it from the hull's own rings (chevron lames on narrow level facets and on the narrowing quarters, lapped courses on the sides and wide capital decks, clean bands every 2.6 units clear of fittings, narrow chamfers left as their own forged face), and the stack's forged finish (for_ship) applies to every Sunward code; only the Vigil's decal stations stay its own. Run 2 of issue 3155 (the PILOTD2 detail-floor fail: V18_51, V14_23 and V15_37 measured albedo contrast 0.216 or less against the 0.230 floor) fixed the kit, never the floor: forged_scale cuts round each mount's own footprint (Kit.plate_clear: a box along the ship by its reach, not the round keep-out that let one torpedo casemate blank the Harrow's whole bow); a lapped course that meets a fitting steps round it as narrower courses instead of leaving its full height bare; every narrow chamfer after a clad face gets the Vigil's riveted edge rail; a wide capital deck takes up to six courses so it keeps the Vigil's course width; and the forged finish carries a hammered iron tone (colour_grain 0.14 at scale 70), a 0.16 per-plate value step and deeper lap seats. Bare shell, not paint, was what read as clay. The old straight strakes (forged_plates) are kept only for the kit tests and the fighter SF3 (the Warden is S9O, Ryan's pick on issue 1889; S9 is superseded); SF3 keeps the old finish and its painted rivets (stack.OLD_STRAKES) with the hammered tone (OLD_STRAKES_TONE). The bomber SB4 is on forged scale at craft size (issue 3794: forged_scale min_scale 0.15, so its lames follow its own plating unit, not the kit's 0.35 floor) with the forged finish. A strike craft's plating is cut only round fittings on the hull itself: a keep-out centred ahead of the bow face or aft of the stern face (SB4's bomb cassette, SF3's drives) never strips the hull's own bow or stern plates (issue 3794). Each rebuilt hull carries an export receipt (contrib/opus/tools/issue3155/forged_receipt.py) that also checks its turning turrets against the game's T slots; a hull with no T slot, like the Vigil, records 0 turrets with its fixed guns named. The Vigil and every later Sunward rebuild use the kit's forged scale (tools/blender/kits/voidsworn/parts.py): chevron scale lames pointing at the bow with proud steel lips that step over the lame behind (scale_lames), lapped clinker courses with staggered butt joints on the gun deck, ridges and ramps (clinker), rivet rows on every lip, telescoping collar bands at bow and stern (collar_band), a few clean bands at gun and spire stations so the scales read at camera 170, edge rails along the chines (edge_rail) and sbronze only on weapon collars and spire roots (bronze_ring, under 8 percent of the outer area). Run 22 (Neon's r21 look): the midship citadel takes broad lapped courses (two to three a facet, staggered and scarfed butts, a domed rivet row on each lap) and the lames stay on the narrowing bow and stern, fewer and bolder; every lip is part of its own plate, never a separate bright strip; collars and clean bands are wide and proud enough to read as macro breaks at camera 170; recesses frame their fittings (no bare slab round a louvre) and markings sit on calm plates. Detail comes first: Ryan, Dec 6 15:01 UTC, no triangle cut for its own sake. Lames stay flat-shaded and hard-edged so they never echo the Chorus. Keep the Vigil's deck layout and iron values. On the Vigil, paint only shades the actual relief, with no projected seams or scattered dark panels. Meridian stays flush with visible machined seam gaps and recessed hardware on the hull and roofs. Both follow the real facets and stop at fittings. Eclipse uses one dark metal hue across its machined bands, with real etched seams, fasteners and inset access covers on bands and inner faces. The plates change in value and sheen, with enough base value to read under the battle lights while the grooves stay dark and only the actual lights emit.
Fine detail follows those surfaces. Sunward uses seated weld beads, edge and rib rivets, and repair laps. Meridian cuts secondary seams, flush fastener seats, vents and stamped access markings into its module fields. Eclipse keeps its fittings and smooth coat, with finer tool cuts, recessed service covers and sensor seats in the bands. Baked tooling shares a shaped profile across normal, AO and roughness.
Fit each course to its own face and split the space between frames evenly. Check for untiled strips and sliver plates separately from cut seams and fitting clearances. On the Vigil, lower and stern courses carry Hammer-style welds, stepped laps and recessed service fittings. The installed Hammer's finish is the control, not a shared paint change.

1. **Maps by size band, as minimums for warships and a 1024 cap for Squadron strike craft (R555, R592).** Stage 7 exports at least 4096 for flagships and battleships (length 21 and up), at least 2048 for cruisers,
   carriers, destroyers and frigates (6.5 to 16.5; 4096 allowed), and caps `Squadron` strike craft (1.6) at 1024 px by default with resize-down enabled, including separate engine-glow maps without upscaling smaller glows (R592, #4286, Refs #4255; explicit `maps=N` still overrides); the trim sheet pilot on V16_37 and I15_11 may differ (R554). The export reads the band from
   `length_world`; no per-ship flag (issue 1680, RECIPE.md stage 7). Normal and ORM maps are stored lossless (PNG): the
   export check fails a lossy one, read from the glb's real image roles and bytes and from the stage 5 source maps, and the
   manifest lint reports the installed ships still on JPEG maps until each is rebaked; O1_37 is the one kept exception
   (`tools/recipe/lossless_maps.py`, `lossless_maps.json`; issue 2391). The active-asset ledger (one row per hull, variant,
   craft, hi model, fallback and prop the game resolves, with source pin, glb and cache hashes, map formats and the Board's
   fate) is `python tools/recipe/asset_ledger.py --pc <inventory.json>`, the listing from the read-only
   `tools/pc/asset_inventory.bat`; fates live in `tools/recipe/asset_ledger_fates.json` (issue 2405).
2. **AO light and LODs.** Every hull's material gets a calibrated `ao_light_affect` from its faction's look.gd READ row
   (0.35 to 0.55, Glasswrights 0.2), never Godot's 0.0, and the importer generates Godot mesh LODs for far cameras
   (issues 1678, 1679). Fleet lighting (that AO light plus the sky reflection gradient) is on by default for every ship
   (R433, Ryan Nov 23); `VS_FLEET_LIGHTING=0` turns it off, only for before/after comparisons.
3. **One authored look per faction.** When a faction is next baked or repainted, its stack writes `authored_look = 1`
   calibrated to the single battle light rig, and that faction's READ albedo lift stops applying to those hulls. Order as
   the work lands: Eclipse (1422), Navy flagship H4_11 (1681), Glasswright flagship I8_37 (1682), Chorus (1683),
   Hullbreakers (1684), Sunward at its next fleet update. Never lift a single ship by hand to match.
   Ship exteriors Wave 1 (issue 1778, plan contrib/opus/plans/ship_exteriors_plan.md) gives each stack a two-sided profile
   and scale cues; the faction lines as they land (each until Ryan picks it from the pilot sheet):
   - **Sunward** (issue 2410, Ryan's pick B): `AUTHORED_LOOK = True`, its paint written at the shown tone (the 1.45 READ lift
     now only reaches the legacy A4 coat and the old inside fallback); body iron metal 0.55, worked iron (bands, rims,
     bolts, brass machinery) 0.90 at roughness 0.22, bare worn edges 0.16, recessed fields 0.12 and soot 0 (coated, not
     metal); never rust, never blue light. Scale cues: wide ember windows built as small lit pane clusters (`parts.slit`:
     chamfered frame with corner bolts, dark reveal, worked-iron mullions, sill and brow, one dark pane in three or more),
     a stencil hull number from the game code, hatch stencils and deck-edge frost ticks, with the frost share reported against
     the 6 percent guide (R555) (`stack.frost_share`). Pilot V16_37.
   - **Chorus** (issue 2410, stack only; ships rebuilt in 1291): metal 0 everywhere; its split is wet against dry: wet
     crevices (roughness about 0.14, darker) at the scute roots, the deep contact shadows and in the pores, against dry
     chalky horn. Scale cues: fine keratin ridges along the growth and sparse pores on the horn, in the normal map and the
     colour. Never round lit windows or glowing slits, never red or magenta flesh on the hull. Stack proof on B20_11.
   - **Eclipse** (issue 2408): `AUTHORED_LOOK = True`, its paint written at the shown tone (the 2.2 READ lift and 0.7 metal
     now only reach the legacy A4 coat; PR 2316's brightness holds); the old READ rim 0.40, tint 0.50 and ao_light 0.40 go
     into the authored extras. Coated plates a satin composite, metal 0.15 to 0.32; machinery, rails and fasteners the dark
     metal bus channels, 0.86 to 0.92. Scale cue, the alien one: hairline joints cut each monolith plate (`stack.HAIRLINE`);
     never windows, lamps or greebles, never green or orange. Pilot D21_23.
   - **Directorate** (issue 2408): `AUTHORED_LOOK = True` (the 0.4 READ lift now only reaches the legacy A4 coat; READ rim
     0.08, tint 0.20 and ao_light 0.55 go into the authored extras). Painted modules a satin coat, metal 0.10 to 0.16; trim
     bands, rails, fittings and nozzle housings bare titanium, 0.85 to 0.92; worn edges at the #626d7d cap. Scale cue: lit
     window clusters (`parts.slit`: the same footprint split into panes by thin set-back mullions under a visor lip),
     grouped at the crew blocks, never a row along the side; no uniform greeble carpets. Pilot H10_23.
4. **Hard points and turrets.** Every new destroyer and larger carries `hp_rcs` and `hp_board`, and articulated turrets
   where the faction uses them (HARDPOINTS.md). Known gaps: V16_37 (next Sunward update), D20_23 (inside 1422).
   PR #3699 (issue 1988) verifies exported turret ownership, slot firing arcs and hangar exits against Godot's weapon and
   hangar tables; PR #3715 (issues 3122, 3124) sets Meridian Directorate's Stage 5 detail normal floor to `1.00` for R558
   brushed alloy.
5. **Local RTX 5080 proofs and Colab bulk-bake (`#3245`, PRs #3688, #3709, #3721, #5078, #5109).** Local RTX 5080 solo
   proofs and anchor bakes (tracked in `tools/colab/anchor_pins.json`) stay on the PC under `DO_NOT_BAKE` and visual proof
   gates. For full-fleet rebakes after Ryan signs off local RTX 5080 spot-checks, run `tools/colab/colab_queue.py` (1-3
   parallel Colab L4/A100 tabs) or `tools/colab/voidsworn_a100_bulk_bake.ipynb` via `tools/colab/colab_bake_runner.py`
   with pre-flight input/bundle guards and procedural Phase 1 build-sheet fallbacks; launch in regular Windows Chrome (not
   T3's embedded browser) and verify synced outputs locally with `tools/colab/SYNC_FROM_DRIVE_CHECK.bat` `--strict` before
   publishing into `build\godot`. GCP Spot L4 bulk baking (`tools/colab/gcp_bake_launch.py`) is deprecated under
   `COLAB-5080-DROP-GCP` per `tools/colab/README.md`. Before publishing or pinning a rebake, list saved bakes that a later
   shared fix makes stale with `python tools/colab/stale_bakes.py --pin <main sha> <run folders>` (#3839;
   tools/colab/README.md).

Priorities Ryan set: P1 engine and lighting first, no rebakes (1678 import fixes and LODs, 1679 AO light and reflection
gradient, sharing its sheet with 1463 SG); P2 folds into active bakes (1680 map bands and re-exports, 1422 Eclipse relief,
1681 H4_11, 1682 I8_37, 1683 Chorus recess glow); P3 roster and polish (1412 Navy escorts, 1145 Sunward Bastion and Hearth,
1684 Hullbreaker mesh diet and relief, tied to the 1645 hitch, 1685 faction idle motion). None of it holds an active
gameplay PR.

## 11. One cohesive ship: joins, the light bar and the pre-bake preview (Ryan, Dec 14 2026, R588; RULEBOOK 5.19)

The Dec 12 to 14 final bakes fixed the same kinds of fault six times, once per faction. This section is the shared
standard those fixes add up to. Each faction keeps its own language (factions.md, R540, items 18 and 19 above); what is
shared is the craft. The full reference, the before and after evidence links and the six-faction audit with its one
cleanup list are in `contrib/muse/design/ship_cohesion_standard.md`. Item 14 (one fix reaches every ship) still holds:
a cohesion fix lands in the kit when the kit causes it, and a sheet-only fix (R584) names the sibling ships that share the
pattern in its pull request.

1. **Read the whole silhouette first.** Before changing a part, walk the nine blob-sweep cells (bow, midship, stern from
   top, side and below) and say for each join how armour, frames, ribs or ribbons and the outer skin carry through it. A
   part that reads as added on top of the hull fails even when every check passes.
2. **Grown joins: sculpt the host, then dress it.** An organ, vent, launch fold or weapon root that grows from the skin is
   made by moving the host surface before the surface pass, so the pass treats it as the body. Chorus: swell the hull mesh
   into each knoll, sac and mouth before `grow()` (#3956: `swell_hull()`, `swell_mouths()`, `grow_relax()` in
   `chorus_C13.py` and `chorus_C14.py`). Never a collar ring, seam patch, stacked disc or skin snapshot laid over a finished
   surface, and never a room tucked so close to the skin that it shows through (#3956: C13's bile room read as a lime
   patch on the belly).
3. **Seated weapons: the seat rises out of the hull.** A turret or gun sits on a seat at least as wide as it is tall that
   grows from the deck or flank: Hullbreaker plated shoulder housing and stepped iron barbette with a base plate and collar
   (#3954, A17 P1 and S1), Eclipse teardrop barbette or hull-fused EW-1 apron (#3830 E11, E15 `_teardrop_fairing`),
   Glasswright pearl knot or fluted cowl grown from a ribbon (#3957, #3972). Never a bare box stilt, post, round drum or
   stepped plinth standing on a neck. Arc and superfire clearance stay checked by the fit check.
4. **Spinal weapons: a channel through the ship.** The hull loft runs to the bow face at its own datum and the weapon's
   trench or bore is cut into it, fed from behind by the ship's own lines (bus bars, trunks, manifold) and framed at the
   mouth by the hull (#3955 H9E: the canyon closes into the open ion trench under a lintel flush with the ridge). Never a
   separate bow block, cap or pod that stops the hull's lines.
5. **Flush fittings: the local surface, not a fixed axis.** Plates, boxes, window clusters, vents, hatches and light
   strips on a tapering or curved face take their position and normal from the surface at that point (#3955: IM5's
   `surf()` in H10 and O2 replaced `(0, side, 0)` on a tapering band that left a sawtooth from above). A fixed axis normal
   is right only on a constant-beam face; say so in a comment where it is used. Coincident faces are a fault too: a plate
   whose underside lies exactly on the beam bakes black on CPU and open on OptiX (#3864: O3's rail plates stand on a toe).
6. **Ends into a host: no blunt cuts, no broken wires.** A ribbon, strand, cane or rail ends by tapering into a ring,
   wrapping into an aperture, sinking under a barrel root or meeting another seam (#3957 GA1: twelve ribbons taper into the
   first bow ring and wrap the stern aperture; CD5 canes curl over the drives). A fine repeating pattern (lattice,
   filigree, leading) that would have to break round vents, tapers and windows lives in baked shader and normal relief, not
   in 3D wires (#3972: the baked `gw_mosaic` diamond leading with raised bevel normals on GP1 and GW4).
7. **The light bar.** No light in any faction is a flat single-note patch. Every engine throat, vent, radiator, window,
   running light, lens, gem, weapon tip and bile slit has three things:
   - **Recess:** it sits below the skin in a housing with a lip or wall (#3953: the spire crown bed sunk 0.022 under the
     cooling bars; #3954: the running lamp in a collar).
   - **Frame:** louvres, a cage, mullions, a silver ring or a lip cross or surround it (#3953: dark forged iron slats;
     #3954: two upright bars and a cross rib; #3957 brief: a recessed, silver-ringed drive aperture in place of the flat white octagon).
   - **Grade:** it bakes as a ramp from dark edges to a hot core through the faction's engine glow map (`ENGINE_GLOW`
     `extra_zones` in the faction stack, as Sunward, Hullbreaker ships, Eclipse and Meridian's blue line do), or its
     geometry is faceted so it shows several tones (#3972: faceted amber hearts and cut prism tips). Peaks stay under the
     0.8 glow line.
   Slats and bars scale with their pitch, and nothing passes through a cap or another part (#3953: fins stop 0.015 under
   the swept cap; slats cover any fin gap over 0.26). A light still made by a kit's flat `glow_material()` path is an
   audit item until it meets the bar or the pull request says why it is exempt (for example a light the game darkens until
   ignition).
8. **The pre-bake preview.** A bake keeps every geometry defect exactly, so cohesion is judged before baking. Before any
   local RTX 5080 or Colab (`colab_queue.py` / `voidsworn_a100_bulk_bake.ipynb`) review bake or final bake (and respecting
   `DO_NOT_BAKE` and `tools/colab/anchor_pins.json`), the job posts unbaked CPU Cycles close renders, before and after at
   the same camera (sheets at most 720 px tall plus native 1:1 crops, as #3955 and #3956 did), of every join and light it
   touched, and answers this list with one line each:
   - blunt cutoff or a strand that stops short of a host;
   - gap, open seam, backface or hollow at a join;
   - second surface: collar, patch, disc or skin laid over the body;
   - floating piece with no structural tie;
   - stilt, post, drum or plinth under a weapon;
   - fitting crooked to its face, or a coincident face;
   - flat single-note light, or a light with no recess or frame;
   - part through a cap, fin or another part;
   - interior showing through the skin.
   The R547 final views (item 17) stay the last gate before a final bake; this list makes sure they show a finished ship.
9. **The faction lines.** What each faction's fix taught, in that faction's language:
   - **Sunward (#3953):** radiators, vents, spire caps and turret bustles are dark forged iron louvres over a recessed
     furnace bed that grades charred black, cherry, ember, molten amber; no flat yellow or orange patch.
   - **Hullbreakers (#3954):** turrets on solid armoured barbettes; running lights are recessed caged salvage lamps with a
     graded lens, never painted stickers. The patchwork stays irregular (R243).
   - **Meridian (#3955, #3864):** spinal weapons are channels built through the hull; plates, boxes and windows flush to the
     local tangent and normal; machined plates stand on a toe, never on a coincident face.
   - **Chorus (#3956, R550):** organs, vents and launch folds are swollen out of the hull mesh before `grow()`; zero collar
     rings, seam patches or interior leaks.
   - **Glasswrights (#3957, #3972):** blown-glass ribbons flow unbroken into bow lances, hangar frames and stern caps; the
     lattice is continuous baked relief; turrets grow from the ribbons (a fluted pearl cowl over twin prongs on a circular
     turning waist); weapon tips are multi-toned faceted stones, never single-colour cones.
   - **Eclipse (#3830, #3820):** every weapon sits on the EW-1 seat language (hull-fused apron or teardrop barbette, no neck
     or pedestal), flush with the hull on capitals, variants and craft alike.

## 12. Permanent Ship Gates 0-D and Hostile Neon Vision Gate v2

Every ship build, rebake, or candidate promotion passes two separate automated stages (Pre-Bake Preflight and Post-Export
Gates A-D) before any visual review opens. Baked-map checks cannot run before the bake that creates those maps, so
source/geometry preflight stays split from post-export validation. Every gate fails closed (`RC=1`); no prototype or
report-only run may clear a gate.

### Pre-Bake Preflight (Source and Geometry)

- **Gate 0 (Shared-Library and Provenance Lock):** Build through canonical `tools/blender/kits/<faction>/stack.py`,
  `tools/blender/kits/shared/paint_stack.py`, and `tools/recipe/` scripts. No forked stack copies, no ship-only stack
  overrides outside `R333`, and no forked gate scripts.
- **Pre-Bake Weapon and Geometry Check (`kit.py`, `weapon_match.py`, Stage 4 audit):** Enforce board-world turret size
  envelopes (including single-turret slots), dorsal vs ventral placement, rest yaw/aim, fixed `T` organ exemptions, and
  zero clashes before baking.

### Post-Export Gates (Maps, Parity, Fit Scale, and Gate #9 Cache)

- **Gate A (GLB-Aware Faction Material Lock, `tools/recipe/surface_gate.py --strict`):** Runs in `7_export.bat` before
  the install branch (skipped only when `BAKE=none`). Checks known-faction unity `baseColorFactor` on exact `CODE_hull`
  and `CODE_parts` materials (respecting SHA-keyed legacy waivers), Ashfall hull red-texel metallic/hue rules, effective
  PBR bounds, and deck normal limits.
- **Gate B (Literal Prior-Live Diff, `tools/recipe/check_export.py --prior-glb`):** Diffs against an immutable prior
  folder with its own external maps and hashes. Matches turrets and mounts by slot, socket, and side (never by node order
  or world AABB), compares `inside_fixture` roles as a multiset, decodes normalized `COLOR_0`, and rejects regressions.
- **Gate C (Board-World Turret Scale and Dorsal Visibility):** Measures descendants in physical pivot axes retaining
  scale at Godot canonical fit scale (`build_assets.gd`, `surface_gate.drawn_length`, Glasswright `weapon_fit_bounds` X
  extent, two-hex and craft exceptions). Enforces cross-class hierarchy (`Cruiser <= Battleship <= Dreadnought`) and
  dorsal visibility for primary and variant-added `T` slots, with dated per-code/per-socket baselines where ruled.
- **Gate D (Gate #9 Subset Staging, Zero-Tolerance Log Scan, and VDC2 Cache, `tools/pc/gate9_verify.py`):**
  - Stage into an isolated subset `--ships` directory holding ONLY the requested codes plus a valid `manifest.json`
    (`faction`, `cls`, `wing_role`, verified `files` SHA-256) and a fresh empty `--gen` directory so `build_assets.gd`
    enables `look_bake`, `fit_detail`, `bake_shield`, and class LOD scaling.
  - Always invoke `build_assets.gd` with `--ships-only --ships <subset> --gen <fresh_gen>`. Never filter shared `gen/`
    with `--only-codes`, and never copy staged `.scn` files into live `gen/` (live installs always rebuild `.scn` in the
    live `gen/` root).
  - Fail closed (`RC=1`) on any nonzero Godot exit code OR any `SCRIPT ERROR:`, `Parse Error:`, `Compile Error:`, or
    `Failed to load script` line in stdout/stderr even when Godot exits `0`.
  - Assert exact requested code-set coverage in `gen/manifest.json`, `look_bake` on every non-exempt ship (exempting
    squadrons without `wing_role` and stations/beacons), non-skipped `shield` on every shielded faction, valid `lod_v`,
    and on-disk SHA-256 parity for `manifest_entry.json`, `<CODE>_check.json`, and `<CODE>_export.json`.
  - Verify `VDC2` death-cut cache files at the exact `fx_death_cut_cache.gd` layout (32-byte keyed SHA-256 checksum,
    `b'VDC2'` magic at byte offset 32, `mode` uint32 at offset 36, `orig_size` s64 at offset 40, non-zero payload at
    offset 48). Use `VS_DEATH_CUT_DISK=0` for cold-cut proofs.

### Hostile Neon Vision Gate v2 (Blocked Until Gates 0-D Return RC=0)

Vision Gate v2 is a visual second line of defense and MUST return **BLOCKED** unless Gates 0-D all pass with `RC=0`.
Cycles-only approvals are banned; every material, proportion, and visibility verdict uses Godot 14-deg `look_bench`
`world` battle lighting with V4 `look_bake`, `look.gd`, and hybrid micro-tiles active.

**Mandatory 4-Shot Godot 14-deg `look_bench` Proof Pack:**

1. **Shot 1 (Tight-Cropped 3-Panel Identity Card, <= 720 px tall + 1:1 full-size crops):** ORANGE border = LITERAL LIVE
   BEFORE, BLUE border = LOCKED FACTION ANCHOR, GREEN border = PROPOSED CANDIDATE (ship fills >= 75% of panel width).
2. **Shot 2 (Board-Scale Multi-Ship Fleet Lineup):** Candidate rendered at exact `hull_table.gd` drawn scale beside at
   least two adjacent-class faction siblings.
3. **Shot 3 (Same-Camera Dorsal Variant Diff, required for all hull variants):** Base hull vs variant under the exact same
   3/4 dorsal battle camera and overhead battle sun (no mirrored underside light, no flipped keel elevation); every
   variant-added weapon must read clearly.
4. **Shot 4 (1:1 Full-Size Detail Crops + Shadow Side + `docs/RYANS_BAR.md` Score):** Full-size crops of primary turrets,
   deck seams, engine throats, variant mounts, and shadow side, answering `docs/RYANS_BAR.md` All visuals (1, 4, 5, 7,
   12, 14) and Ships (8, 9, 10, 11).

**6 Binary Anti-Rationalization Checks (any NO is an automatic REJECT; no prose waivers):**

1. **No prose overriding numbers:** Candidate sits inside every Gate A/B/C numeric threshold with zero prose excuses.
2. **No studio-rig material substitution:** Brightness, metallic sheen, and accent hues are verified in Godot 14-deg
   `world` light against the BLUE FACTION ANCHOR, never Cycles fill or boosted LUTs.
3. **No prior-revision tunnel vision:** Fresh head-to-toe audit against ORANGE LITERAL LIVE BEFORE for newly introduced
   regressions, not only prior-round fixes.
4. **No ventral-light illusion:** Added weapons and variants read clearly in the dorsal 3/4 battle camera without an
   inverted keel camera or mirrored underside light.
5. **Fleet hierarchy holds at board scale:** In Shot 2, turret scale, brightness, and finish match faction siblings at
   true board scale (`Cruiser <= Battleship <= Dreadnought`).
6. **Zero-downgrade verdict:** Zero visual downgrade vs ORANGE LITERAL LIVE BEFORE on silhouette sharpness, surface
   relief, metallic-vs-painted separation, weapon readability, and faction identity.
