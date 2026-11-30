# Damage and explosion effects: what high-quality takes (issue 2365, R473)

Chaired research. Issue 2365, owner muse. Base main 8d6b559c752de712486931decddbbe4720adbd92. Branch muse/issue-2365. Pack: nine files, byte-verified against main at pull (5057ee6d); the four repo files re-checked byte-identical at the current main head. Legs: Rey blind, DeepSeek, Qwen, Gemini on Hydrogen, Grok on Fast. Every millisecond figure in this file is an estimate to be measured on Ryan's PC in the 11.6 proof slice, never a measurement.

## Board corrections (Nov 30 2026, from the Opus and Neon reviews on PR 2371; these win over the text below)

The PR merged before these were folded in. Any brief that uses this research reads this block first.
1. **Route B flipbooks already ship on main** (godot/fx/atlases/rebake/route_manifest.json, `"route": "b", "production": true`; used by fx.gd and fx_death.gd). Wherever the text below proposes building them, read it as auditing or upgrading the existing atlases. The "about 134 MB per capital at 4096" figure is the Wave 4 ship-hull texture estimate in ship_exteriors_plan.md, not an explosion atlas cost.
2. **No gas shell around the death core.** Ryan's pass 4B and pass 5 rulings stand (docs/playbooks/deaths_and_hits.md: no smoke body or gas veil at the core, no haze at the split). Gas appears only as directional venting from breach anchors and rooms.
3. **The fire core is routed per faction, not given to "every death".** The flame core is for the metal factions (Sunward, Directorate, Hullbreakers). Glasswrights get no smoke, fire or embers. Chorus gets no metal fireball, smoke or sparks; it keeps its rupture. Eclipse gets no flame. R398 melts keep their own look. Each of these factions fills the same slot and timing with its own core (docs/playbooks/factions.md Never lists). The layered effects plan (contrib/opus/plans/layered_effects_plan.md) carries this routing.

## Summary for Ryan

Your bar is simple, and all five legs agree on what it takes. Today's sparks fail it because they are straight lines by construction: the game draws each spark as one straight streak along its velocity, and a dozen identical white lines at the battle camera reads as pickup sticks, not hot matter leaving a hull. The fix is not better streaks. It is three layers that replace them: first, rebuild the shared spark so most thrown matter reads as short curved glowing motes and tumbling metal chips with faction glints, thrown from real sources like conduit tips and vent mouths; second, give the metal-faction deaths (Sunward, Directorate, Hullbreakers) a better turbulent hot core by upgrading the route B atlases that already ship, flashing and snuffing out inside the 0.70 second flame cap with no gas shell or veil around it (pass 4B and 5), while Glasswrights, Chorus and Eclipse get their own core within their Never lists; third, make deaths leave matter, instanced mesh debris cut from the same joint faces as the wreck, spinning, glowing hot on the torn face and cooling to a dark scar, with gas venting from the breach anchors for seconds after. Keep the beat the pack already sets: light first, matter second, dark last. Keep the flash counter at three big flashes a second by area, with the third slot held for hero events. Keep every faction's Never list as a hard gate. Do not spend volumetric fog on explosions; it is the most expensive route on the list and it fogs everything, not just the blast. One thing to settle before the proof slice measures anything: the brief and the issue say the frame target is 10 ms, but the plan's standing scene gate is 12.5 ms, and the chair verified the plan says 12.5 ms. The Board should confirm which number the proof slice measures against.

## Verdict

The council is unanimous on the diagnosis and on the shape of the fix. All five legs trace the straight-line read to the same mechanism, the analytic streak in the shared spark pool, and all five land on the same three layers in nearly the same order: curved spark matter first, baked route B core second, mesh debris from the joint faces third. The legs disagree only on the margins: how much of the old streak to keep, how wide the cost ranges run, and whether the frame target is 10 ms or 12.5 ms. The chair resolves each of those below. Two recommendations are refuted outright: DeepSeek's motion blur in WorldEnvironment, which does not exist in Godot 4.x, and DeepSeek's per-ember point lights, which break the pack's light scoping. One leg is partial: DeepSeek read only the first 47 percent of the pack, the first three of nine files, and answered anyway. Its faction read was written without the factions file. Weight it lowest. The rest of the council is full-pack and pack-grounded, and the delivery below is built from what the pack supports.

## Ranked list of techniques

Costs are chair ranges across the legs that estimated each technique, on an RTX 5080, all estimates to be measured in the 11.6 proof slice. Only flashes count against the three-per-second flash budget; sparks, debris, gas and embers do not.

1. Curved spark rebuild: short-shutter motes, point embers, tumbling mesh chips with faction glints, emitted from real sources. What Ryan sees: no more straight lines; hits throw a fan of fragments that arc, tumble and wink out one by one, cooling into the faction tint. Cost: about 0.1 to 0.4 ms at 1080p, 0.2 to 1.0 ms at 4K per event. No bake cost, runtime only. Fits section 11: 11.3 blast row, 11.4 cut conduits and pieces still dying, 11.8 directly. This is the R473 fix itself.
2. Route B flipbook core (already shipping; audit and upgrade it): flash plus hot core, sim baked in Blender, for the metal factions only, no gas shell around it (pass 4B and 5). What Ryan sees: a death with a real turbulent heart instead of a pale blob; a hard white flash and fire for at most 0.70 s. Cost: about 0.2 to 1.0 ms at 1080p, 0.6 to 2.5 ms at 4K per large card, fill-bound; bake cost minutes to about an hour per element on the PC, paid once offline. Texture memory is the real price; measure the shipped atlases (the 134 MB per capital figure in the exteriors plan is for ship hull textures, not these). Fits section 11: 11.3 body column, 11.4 secondaries, 11.6 Wave 5.
3. Mesh debris from the v2 joint faces: instanced irregular plates, ribs and deck fragments with spin and a cooling emissive ramp. What Ryan sees: the ship comes apart as matter; torn plates catch light as they turn, glowing hot on the torn face and cooling to a dark scar over about 3 s. Cost: about 0.1 to 0.8 ms at 1080p, 0.1 to 1.2 ms at 4K. No bake cost; the fragments come from the kit, so the joint export in 11.2 has to exist first. Capped at 360 death plates. Fits section 11: 11.2 joints and faces, 11.4 weight, 11.5 debris, R186 (wrecks blown apart, never sliced).
4. Venting jets (no gas shell at the core, pass 4B and 5): cone jets from the breach anchors and rooms. What Ryan sees: space, not Earth; a death flashes and snuffs out, and jets vent from the breach anchors for seconds. Cost: about 0.05 to 0.5 ms at 1080p, 0.2 to 0.9 ms at 4K. Fits section 11: 11.3 blast, big and flay rows, 11.4 venting, R88.
5. Cut-face shader and breach-mouth dressing: the slag cut-face value with heat peak and cool power, triplanar interiors, cavity lights inside open mouths. What Ryan sees: ships split along faction seams with glowing torn edges revealing readable deck and bulkhead bands and room contents inside; heavy hits carve real openings with snapped girders, bone ribs or crystal facets. Cost: about 0.1 to 0.6 ms at 1080p, 0.15 to 1.5 ms at 4K. Fits section 11: 11.2 items 1 to 4, 11.3, 11.6.
6. Wound marks, decals and scorch: glowing cuts and craters that cool in place and stay on the hull, moving with the pieces when the ship breaks. What Ryan sees: a ship that has been in a fight looks like it; a lance kill leaves a cut line glowing about 3 s, then a dark scar. Cost: about 0.1 to 0.5 ms at 1080p, 0.25 to 1.2 ms at 4K per heavily wounded ship; decals near free once placed. Capped at 24 marks per ship, 8 per section. Fits section 11: 11.2 room boxes and labels, 11.3 cut row, 11.4 pieces still dying.
7. Shock ring as a gas shell, plus neighbour hull light: one thin bright ring racing out from the kill, then gone, and a brief faint light cast on ships within 1.5 to 3 hexes. What Ryan sees: the kill lands on the ships around it for one beat, then dark. Cost: about 0.1 to 0.2 ms at 1080p, 0.15 to 0.35 ms at 4K, gated by the flash counter and the light cap. The ring is gas and dust, never a fire ring, per R88. Fits section 11: 11.3 big row, 11.4 secondaries.
8. Volumetric fog for the blast volume: not recommended. What Ryan would see: a soft lit volume, but at 1 to 3 ms at 4K on the low estimates and up to about 6 ms on the high one, and it fogs everything behind the blast. Keep fog for nebulae and storm hexes, where it is the subject. Effects stay fog-disabled so a blast is never dulled. Fits section 11 poorly: it is a scene effect, not a per-death effect.

## The six answers

### 1. Sparks and hot debris that never read as straight lines

Diagnosis first, because all five legs agree on it and it decides the fix. Today's thrown sparks are analytic streaks: the shared spark pool draws each spark as one straight segment, a bright head and a softer tail along its velocity, length set by a shutter clamped to 0.015 to 0.20 s, width in world units, drag slowing it without falling or bouncing. A straight velocity plus drag is a straight path, so the drawn shape is a straight line by construction. Three things then make it read cheap: every spark has the same shape language, nothing breaks the line (no flicker, no spin, no tumble, no breakup), and the streak is the only matter in the air, over the old pale smoke puff.

Shapes: make most thrown matter read as points and short commas, not lines. Short-shutter motes with a bright head and a tapered tail that follows a slightly curved path; soft point embers for cooling coals (the hot fleck sprite already exists for stationary glow); tumbling mesh chips with specular glints for hot debris; flipbook ember bursts for clusters. Keep genuine straight streaks only where the path is physically straight: weapon tracers, the lance contact sweep, boarding lines. Keep the old streak only for the fastest fragments, where a line is honest.

Motion: depart along the surface normal cone or the reflected shot path, never a random spherical spray. Add a small per-particle turn near the hull only, from vent turbulence or spin; cluster emission from real sources (conduit tips, vent mouths, torn edges) so sparks read as a system failing, not confetti. Drag slows without falling or bouncing; there is no gravity in the read.

Lifetime: sparks 0.6 to 1.6 s, hit debris 3.5 to 6 s, gas and dust 5.5 to 9 s, embers 3.5 to 7 s. The bright phase is short; the head cools into the faction tint. The 0.70 s flame cap and the 0.25 s full-heat cap bind flame only, not sparks, debris, gas or embers.

Light: sparks themselves do not light neighbouring hulls. Only torpedo rows and deaths cast hull light, and it stays faint. Hot debris reads by material specular glint, not an emission flood; keep peaks under the bloom threshold (the slag peak 0.55 times gain sits under the 0.8 threshold).

Motion blur: there is no motion blur pass to buy. Godot 4.x has no built-in motion blur post effect, and no motion blur string appears anywhere in the pack. The shutter is the motion cue: shorten it for sparks (toward 0.015 to 0.05 s) so they read as dots, and keep a longer shutter only for true fast streaks. The trail, where trails are used, records the particle's past positions, so the drawn line follows the actual curved path.

Scale from camera 170 down to 26: tune at camera 170 first, where a ship is 60 to 200 px long and the pixel floors (width and length floors) keep a streak readable at all. Check at 60 for the mid read, detail at 26 last, where the same streaks show curl, head and cooling instead of a thick bar. Mesh chips read as tumbling shapes at 26 and glints at 170. Judge both cameras on every pilot; an effect that is lovely at 26 and a smudge at 170 has failed.

### 2. Explosions in vacuum

Flash first: a white or near-white core reaches its size inside two frames, then decays. Sizes follow the ruled ladder: las 40, macro 56, lance 78, torpedo hull 140 as built (154 in the staging table), frigate death 216, cruiser 302, capital 423 px, with the capital card now at 42 percent. The flash counter holds at most three big flashes a second by area in a 10 degree window, with the third slot reserved for hero events. A dark gap follows the flash so the next one reads.

Fireball: not a rolling Earth fireball. A brief hot core inside gas, flame living at most 0.70 s and full heat at most 0.25 s. Fire must be visible through the gas at camera 170; a pale cloud with no fire is the old trap. Route B, flash plus hot core, is the picked build.

Shock ring: there is no air shockwave in vacuum, so a ring reads as an expanding light or ejecta front on the hull plane, not an atmospheric blast. Keep rings as light and ejecta; the only true surface ripple is the shield response.

Gas venting: directional ragged sheets stretched along outward velocity, tapered broken edge, slow thinning, from breach anchors, vents and rooms. Gas lives seconds; no round expanding puff, no smoke body at the core, one small puff per blast. Embers and cooling metal: hot metal glows then cools, the torn seam in about 3 effect seconds, a cut line about 3 s, wounds 1.5 to 4 s by type, coals 6 to 14 s as a cheap passive shader. The gradient must be visible; wrecks must not go straight to dark.

What reads as space: a flash that snuffs out, no lingering flame, no rising smoke column, ejecta that keeps momentum then settles inside the hex leash with no drift, faint neighbour light, and a dark gap after the flash so the next one reads. Gas expands and thins fast with no buoyancy; ejecta leaves in a cone along the normal or shot line.

### 3. Hull damage

Shared pipeline: one faction profile runs marks, wear, breach, interior and death. Real cutouts open at stage 2 plus section wear on weakened sections (about 55 percent section health), backed by a triplanar interior shader and one or two pooled hole lights. Scorch and crater decals stay on the wounded mesh and transfer to parting wreck pieces. Venting jets and delayed cook-off secondary blasts (at least 75 px, capped by the flash counter) trigger from exported destruct v2 room boxes: magazine, reactor, crew.

Sunward: heavy forged iron plates peeling back along lengthwise lateral casemate runs; ember-lit galleries and snapping radiator spires glowing hot ember-orange on cut rims before cooling to dark soot. Never rust, never blue light, no cathedral or naval tropes.

Meridian Directorate: clean rectilinear panel shear at modular bulkhead rings exposing pale corridors and pulsing blue strips; cut faces show a cold blue-white edge and blue-white arcs jump the gap on death. Never warm or orange light or molten ember glow on cuts, never rust, strict symmetry.

Ashfall Hullbreakers: ripped patchwork along welded seams; mismatched trophy plates pop loose first, exposing rusted girders, scavenged holds, dirty red-amber glow, and heavy black drive soot. Never bright clean light, never fresh paint, no hanging chains or naval clutter. One plan catch to carry: the issue 1586 "glowing cables" beat conflicts with R221 (no chains); the plan already flags it, and it should be dropped in the rebuild.

The Glasswrights: straight-edged crystalline fracture facets and whole pearl panes and rings shearing off with zero smoke or fire; exposed joint interiors show pale pearl glass over braided light cores glowing white-gold, amber, violet and green, throwing compact crystal glints. Never smoke, soot, fire, ember, insect or wing shapes. The seam-only colour rule binds the intact shell only, not the wreck interior, which is an inside with its own glass and cores.

Eclipse: stepped obsidian shade delamination band by band, exposing dark archive vaults and a guttering violet-white trapped core with a brief scene dim at death and violet sparks. Never green on the hull, never orange or ember, never bone or undead rib glow, never flame. All violet, per the November 20 ruling.

The Chorus: splintered chitin and ruptured bile sacs bleeding yellow-green spores and wet droplets; tears reveal wet crimson-umber tissue and dry ochre-ivory bone hoops with dim olive-amber pores, twitching after breakup. Never metal sparks (the spark colour returns transparent for tissue), never fire, soot or smoke, never red or magenta outer hide, never eyes, faces or grub segments. One check to carry: a Chorus Bio-Titan at capital tier receives the metal heel, bow dip and sag pre-break motion, and Neon asks to check it reads organically on the visual pass, since Chorus keeps no metal beats.

Melt kills override, all factions (R398): acid and spine melt deaths etch a hard-rimmed yellow-green patch into the plating with zero tear, zero strain crack, zero faction break, and zero fire, smoke or vapour. Faction cook-off bursts stay in faction colours, never green and never sooty.

### 4. Godot routes

GPU particles with trails: the spark rebuild route. Curved motes and embers, fill and overdraw bound, not counted as flashes unless a bright peak crosses the area test. Bake cost zero, runtime only. Fits 11.4 conduits, vents and embers.

Flipbook sims baked in Blender: route B, already shipping on main (route_manifest.json). Real sim fire, gas and ember bursts, flash plus hot core. Baked flash cards are counted by area and use the hero reserve. Bake cost minutes to about an hour per element on the PC, paid once offline; texture memory is the real price; measure the shipped atlases (the 134 MB per capital figure is the ship hull texture estimate, not this). Fits route B, chain blasts, cook-offs, core; 11.6 measures it.

Mesh-based debris: kit plates, ribs and machine fragments, tumbling real parts with faction material and glints. The 360 death plate cap and settling into one mesh with pre-baked wreck levels keep it bounded. Not flashes. Bake cost is kit reuse, no sim. Fits 11.2 pieces, 11.5 debris.

Decals: scorch, wounds, hull marks. Persistent scars that move with the pieces and are never restamped. Marks capped at 24 per ship, 8 per section. Not flashes. No bake cost. Fits 11.2.

Volumetric fog: engine volumetrics, context only. Only the two strongest event lights light the fog, and effects stay fog-disabled so a blast is never dulled. A flash lighting fog can spread bright area, so it interacts with the area counter. The expensive route; measure last in the scene gate. Fits context, not per-hit work.

Frame budget: the flash budget (3 per rolling second by area) is a comfort rule, not a performance rule; a route must report refusals, and hero events hold the third slot. The frame gate question is open: see finding 5 and the ruling question below. All costs here are estimates; the staging synthesis itself notes no cost pass was done for the 423 px flash, hull lights and bigger secondaries, and that measurement is the Board's to make when this is built.

### 5. Reference clips and stills

Four links, all four opened and verified live by the chair on Nov 29, 2026. The Expanse link is a fan edit, not an official clip, and is labelled as such.

- Star Wars, the single-frame white strobe: Ben Zotto, "Why Star Wars Explosions Flash White", Medium. Verified live. The bar: the flash is the hit and the body is secondary; the strobe lasts exactly one 24th of a second. Link: https://bzotto.medium.com/star-wars-one-weird-trick-for-space-explosions-765b40943d10
- The Expanse, Rocinante attack run: fan edit, "The Expanse: Rocinante Attacks the Spin Station (clean cut)", cut from season 2 episode 2, "Doors and Corners". Verified live. The bar: kinetic hits read as a punch with ejecta and a brief hot spot, no fireball; a hull event throws debris spray and leaves a scar. Link: https://www.youtube.com/watch?v=_c9W-icdTmg
- Star Trek Generations, Enterprise-D versus Klingon Bird of Prey: verified live. The bar: a sustained beam contact stays bright and vents material while it dwells; a shield hit is a surface event whose ripple out-sizes the contact core. Link: https://www.youtube.com/watch?v=6A9IZHWz45Q
- Battlestar Galactica, "Exodus Part 2", the Pegasus death: Polygon 20th anniversary article on the episode. Verified live. The bar: a big ship dies in acts, lights die, vents open, secondaries walk the hull before the break, halves drift with trailing gas. Link: https://www.polygon.com/battlestar-galactica-season-3-exodus-20th-anniversary/

Named only, no link opened, unverified: The Expanse season 1 "CQB", the Donnager destruction; Gravity (2013), the debris strike; Star Wars: The Last Jedi, the Holdo ram; Firefly, the Reaver ship death; Children of a Dead Earth, weapon impact footage; 2001: A Space Odyssey, the pod bay explosion; Interstellar (2014), the Endurance explosion and spin; EVE Online capital ship explosion footage; Homeworld 3 capital ship deaths. Contrast case, named only: World of Warships magazine detonations, a tall smoke column and a long burn, what space is not.

### 6. Top 3 changes, in order

1. Kill the straight line at the source: rebuild the shared spark into short-shutter curved motes, point embers and tumbling mesh chips with faction glints, emitted from real sources. This is the direct R473 fix and the biggest visual win for the least cost; it lands in the shared kit so every faction inherits it, and faction recolouring already exists. All five legs put this first in substance; Grok alone would keep the analytic streak as the base with taper and curl added, and the chair does not adopt that, because the diagnosis all five legs share is that the streak is straight by construction.
2. Give the metal-faction deaths (Sunward, Directorate, Hullbreakers) a better turbulent core by auditing and upgrading the route B flipbook atlases that already ship, played under the 0.70 s flame cap, with no gas shell or veil around it (pass 4B and 5). Glasswrights, Chorus and Eclipse get their own core in the same slot and timing, within their Never lists. Prove it on video at camera 170 and close beside today's. (Corrected by the Board, Nov 30 2026; see the corrections block at the top.)
3. Make deaths leave matter: instanced mesh debris from the section 11 joint faces, spinning, glowing hot on the torn face and cooling to a dark scar, plus venting jets from the breach anchors, with the destruct v2 pre-labelled breakup and its coarse, high-contrast cut faces and room-driven cook-offs. This is what makes a death feel heavy after the flash is gone, and it is the piece the other two do not supply. A death should read as a torn ship, not a spark burst.

## Numbered findings

1. R473 sets a quality bar, not a shape. rulings_excerpts.md:40-44: "I just want high quality effects around damage and explosions, not random straight line sparks." OBSERVED.
2. Today's sparks are straight by construction. fx_spark_excerpt.md:125 sets the shutter clamp, and deaths_and_hits.md:447: "the streak slows by drag without falling or bouncing." A straight velocity plus drag draws a straight line, so the drawn shape cannot curve. OBSERVED.
3. The flame cap binds flame only. effects.md:15: "no flame or hot core lives longer than 0.70 s." Sparks, debris, gas and embers live longer by ruling, and must not be shortened to meet the flame cap. OBSERVED.
4. The flash counter is area-based, three per rolling second, with a hero reserve. effects.md:21: "at most three big flashes a second." Routine flashes yield at two per rolling second so the third slot stays for hero events, and refused events fall back to the soft-opacity lift. OBSERVED.
5. The standing scene gate is 12.5 ms, not the 10 ms in the brief and the issue. plan_ship_exteriors.md:72: "Frame time judged by the scene gate (12.5 ms)." The string "10 ms" appears nowhere in the pack. Three legs flagged this; the chair verified it against the plan. OBSERVED.
6. The colour rule is absolute. plan_ship_exteriors.md:457: "the weapon changes shape and timing, never paints a faction's Never colour." Any technique that cannot be recoloured per faction fails that gate. OBSERVED.
7. The slag cut-face bands were fixed to read at camera 170 in run 2, but visual contrast is still unverified. neon_rereview_2346.md:23: "Visual contrast remains UNVERIFIED until GPU capture." The run 1 bands were 0.33 to 0.7 px grooves at camera 170; run 2 coarsened them to about 2 to 3 px on capitals. OBSERVED.
8. Smoke is a ragged sheet, not a round puff. deaths_and_hits.md:408: "Smoke is a ragged sheet stretched along its outward velocity." Any technique that ends in a round expanding puff fails the bar even if it is bigger. OBSERVED.
9. The pre-break sheets the ruling cites are not on main. rulings_excerpts.md:44: "The death and pre-break sparks still read as white streak lines." The board folder does not exist on main, so the pre-break spark read in this council comes from R473's words and the Neon reviews only, never from pixels. OBSERVED.
10. Hull light is scoped to torpedoes and deaths only. hit_staging_synthesis.md:75: "hull light scoped to torpedoes and deaths." DeepSeek's recommendation that each ember be a point light on the hull contradicts that scoping and is refuted. OBSERVED.

## Leg reliability

- Rey (blind): full pack, byte-verified against main, strongest on the diagnosis and on cost ordering. One caution: it used the brief's 10 ms target without checking it against the plan. Otherwise the tightest chair-side read of the pack.
- Qwen (Qwen4-Max, verified both ends): full pack, all nine files, the tightest argued leg and the most pack-grounded. It caught the R221 glowing-cables conflict, the Chorus Bio-Titan organic check, the 134 MB per capital figure and the 12 to 18 run estimate, all verified against the pack by the chair. Defects: its Findings are not numbered, and its "Not checked" wrongly claims it ran through an API-style interface with no visible selector or header. That claim is incorrect for this run: the planner verified Qwen4-Max in the selector before submitting and in the header after generation, both passed, and no model was substituted. The leg is valid.
- Gemini (Hydrogen, verified both ends; no Flash offered): full pack, strongest on exact pack numbers: the slag band frequencies, heat peak 0.55 and cool power 3.0, the shutter clamp, the vent jet value, the 360 debris cap, the torpedo flash built at 140 px. It hedged the frame gate correctly, naming both 10 ms and 12.5 ms. Defects: its "Numbered Findings" are unnumbered paragraphs, and it uses code-like identifiers inline against the brief's no-code rule. Content unaffected.
- Grok (free Fast, verified both ends on Ryan's device browser after grok.com was bot-walled on cloud): full pack in substance; files 1 to 4 and 6 to 9 attached, factions.md pasted in full as chat text after its grant ID was rejected, and Grok replied "Stored". Its top 1 is the minority position: taper and curl on the existing analytic streak, where the other four legs say the streak itself must be replaced for most thrown matter. The chair does not adopt it. Its "2300s to 900s" cooling figure appears nowhere in the pack and is not carried.
- DeepSeek (DeepThink on, Search off, verified both ends): partial pack. It hit its read limit at 47 percent and read only the first three of nine files, then answered all six items anyway, against the brief's stop rule. Its faction material read was written without the factions file, and its "Not checked" wrongly claims only three files were present; all nine were attached and the cut was its read limit. Two recommendations are refuted below. Its 12.5 ms flag is correct, and its cost ranges are the widest of the five. Weight it lowest.

## Refutations

- DeepSeek, motion blur in WorldEnvironment: refuted. No motion blur string appears in any of the nine pack files, and Godot 4.x has no built-in motion blur post effect. The shutter is the motion cue, as Rey, Qwen and Gemini say.
- DeepSeek, each ember a point light on the hull: refuted as a recommendation. The pack scopes hull light to torpedoes and deaths (finding 10), and neighbour light stays faint by ruling. Per-ember point lights would break the light budget.
- Grok, tapered streaks only as the top change: not adopted. Four legs and the shared diagnosis say the analytic streak is straight by construction; tapering it keeps the one shape that fails the bar.
- Grok, "2300s to 900s" cooling: not in the pack. A search for 2300 and for Kelvin across all nine pack files returns nothing. Not carried.
- Qwen's gate claim in its "Not checked": wrong, as recorded above. The leg stands; the claim does not.
- DeepSeek's "only three files were present": wrong. All nine were attached; the read stopped at its own limit.
- The brief's 10 ms frame target: no pack source. The standing gate is 12.5 ms (finding 5).

## What still needs a ruling

1. The frame gate for the 11.6 proof slice: the plan's standing scene gate is 12.5 ms (RULEBOOK 3.9); the issue and the brief say 10 ms. The proof slice cannot be measured against both. Ryan or the Board should confirm which number governs before the slice runs. The chair's recommendation: use the plan's 12.5 ms unless the Board rules otherwise, since it is the only figure with a pack source.
2. Nothing else in this research needs Ryan. The build order is the plan's: the 11.6 proof slice on the PC first, proved on video at camera 170 and close beside today's effects, then Wave 5. No new ruling is needed to start the slice.

## Not checked

- The board/review_1129/2346 sheets, including moments_overview_prebreak.jpg, are not on main and were not attached; the pre-break spark read is from R473's words and the Neon reviews only.
- No GPU measurement, no PC export timing, no frame or memory run; every millisecond and memory figure in this file is an estimate to be measured in the 11.6 proof slice and the scene gate.
- Godot feature version availability beyond what the pack already uses was not checked against a build or a release note; GPUParticles3D trails, volumetric fog froxel settings and the external sim tools are named as routes, not verified against a version.
- The named-only reference clips have no confirmed link; no link beyond the four verified above was opened.
- The external legs have not been re-run; this file chairs the five legs as filed.
