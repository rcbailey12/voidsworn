Leg: Qwen, issue 2365, damage and explosion quality (R473)

Summary for Ryan

Your bar (R473) is simple: damage and explosions must look high quality on video, and random straight line sparks are out. The pack shows why today's sparks fail that bar. They are drawn as straight analytic streaks, a soft mask stretched along the particle's velocity, thrown in scattered directions. At the battle camera that reads as white pickup sticks, not as hot matter leaving a hull.

Three moves get us to your bar, in order:

1. Rebuild the shared spark so most thrown matter reads as short curved glowing motes and tumbling metal chips with faction glints, emitted from real sources (conduit tips, vent mouths, torn edges), not as long random lines.
2. Keep the light, then matter, then dark beat on every blast, vent and cut, with a visible cooling gradient, so an explosion reads as an event on the ship instead of a floating puff.
3. Bake a small set of real simulation flipbooks (ember burst, gas vent, hot core) per faction colour, and prove them on video at camera 170 and close in the 11.6 proof slice before any fleet rollout.

None of this changes combat rules or the flash comfort cap. Every millisecond figure below is an estimate to be measured on your PC, not a result.

Ranked techniques

Cost figures are estimates for an RTX 5080, to be measured in the 11.6 proof slice and the scene gate. "Fit" names where it lands in plan section 11.

Curved short shutter motes plus point embers (replace the analytic streak for sparks).
See: glowing dots and short commas that cool into the faction tint, not straight white lines.
Cost estimate: 1080p about 0.1 to 0.4 ms, 4K about 0.3 to 1.0 ms for a few thousand particles (fill and overdraw bound). No bake cost, runtime only.
Fit: 11.4 cut conduits and pieces still dying; replaces the shared spark kit (issue 2018) so every faction inherits it.

Tumbling mesh chips with faction material glints (hot debris).
See: real torn plates and machine fragments catching a specular glint as they turn, instead of streaks.
Cost estimate: 1080p about 0.2 to 0.8 ms for dozens of chips (physics plus draw), 4K similar, CPU bound. Bake cost: kit reuse, no sim.
Fit: 11.2 pieces, 11.5 debris from the same pieces, R362 faction kits; respects the 360 death plate cap (plan row 25).

Source locked emission from destruct v2 room boxes, conduit tips and vent mouths.
See: sparks and gas leave the exact wounded system, not a guessed point beside the hull.
Cost estimate: negligible extra frame cost (placement only); export cost rides the stage 7 re-export.
Fit: 11.2 room boxes, 11.4 secondary blasts from real systems, one cook-off per tagged source.

Baked simulation flipbooks (ember burst, gas vent, hot core), EmberGen or Mantaflow style.
See: fire and gas with real sim detail, flash plus hot core (route B), snuffing out inside the flame cap.
Cost estimate: per card about 0.05 to 0.2 ms at 1080p, 4K about 0.2 to 0.6 ms for a large card; texture memory is the real price (plan estimates about 134 MB per capital at 4096). Bake cost: PC sim minutes to hours per element; the rebake is the long step.
Fit: already ROUTE_BAKED (DEATH_FLIPBOOK); chain blasts, cook-offs, core; 11.6 measures it.

Cooling gradient shader pass (hot seam to char to dark scar), using the exposed heat_peak and cool_pow uniforms.
See: torn faces glow, char, then go dark on a visible curve; no cream slab, no straight to black.
Cost estimate: negligible (a few shader ops, Neon run 1 called 2 extra sin ops negligible).
Fit: 11.7 handoff, 2337 SLAG values become the torn and molten masks.

Directional ragged gas sheets (extend the issue 538 smoke shape to vents and rooms).
See: gas stretched along its outward velocity with a tapered broken edge, thinning slowly, not a round puff.
Cost estimate: 1080p about 0.1 to 0.3 ms, 4K fill bound about 0.3 to 0.8 ms.
Fit: 11.4 air vents from open rooms; not on melt deaths (R398).

Decal scars that move with the pieces (Wounds V2 plus 11.2).
See: a ship that has been in a fight looks like it; scars ride the wreck, never restamped.
Cost estimate: low per decal, aggregated about 0.1 to 0.3 ms at 1080p; marks capped at 24 per ship, 8 per section.
Fit: 11.2 scars move with pieces; fixes today's overlay loss on wrecks.

Volumetric fog context with the two strongest event lights coupling into fog.
See: nebula and storm depth, brief light shafts from the biggest blasts only.
Cost estimate: 4K about 1 to 3 ms depending on froxel resolution; the expensive route, measure last.
Fit: context, not per hit; effects stay fog_disabled (issue 1211) so a nebula never dulls a blast.

The six answers

1. Sparks and hot debris that never read as straight lines

Diagnosis. Today's shared spark is an analytic streak: fx.spark and flight_streak pack position, velocity, a shutter (motion history clamped 0.015 to 0.20 s), width, drag and pixel floors (fx_spark_excerpt.md, fx.gd 950 to 1035 per the brief anchor). The mask is stretched along velocity, so it is straight by construction. A long shutter on a fast particle draws a long line; scattered emission directions read as random sticks. The issue 2018 design already asks for a fine bright head and a softer tail that follows actual departure, cooling into the faction tint, slowing by drag without falling or bouncing (deaths_and_hits.md, "Shared battle sparks"). The intent is right; the straight analytic path and random spray are what fail R473.

Shapes. Make most thrown matter read as points and short commas, not lines: short shutter motes with a bright head and a tapered tail that follows a slightly curved path; soft point embers for cooling coals (HOT_FLECK_SPRITE 19 already exists for stationary glow); tumbling mesh chips with specular glints for hot debris; flipbook ember bursts for clusters. Keep genuine straight streaks only where the path is physically straight: weapon tracers, the lance contact sweep, boarding lines.

Motion. Depart along the surface normal cone (already built), reflect and skip for shells (built), drag to slow (built). Add a small per particle turn near the hull only, from vent turbulence or spin; no gravity, no bounce. Cluster emission from real sources (conduit tips, vent mouths, torn edges) so sparks read as a system failing, not confetti.

Lifetime. Sparks 0.6 to 1.6 s, hit debris 3.5 to 6 s, gas and dust 5.5 to 9 s, embers 3.5 to 7 s (issue 538 ranges). The bright phase is short; the head cools into the faction tint. The 0.70 s flame cap and 0.25 s full heat cap bind flame only (R193), not sparks, debris, gas or embers.

Light. Sparks themselves do not light neighbouring hulls; only torpedo rows and deaths cast hull light, and it stays faint (R208(3), staging synthesis hull light ruling). Hot debris reads by material specular glint, not an emission flood; keep peaks under the bloom threshold (the SLAG peak 0.55 times gain sits under the 0.8 threshold, neon_review_2346.md Finding 5).

Motion blur. The shutter is the blur. Shorten it for sparks (toward 0.015 to 0.05 s) so they read as dots; keep longer shutter only for true fast streaks. Pixel floors (wpx, lpx) describe the whole soft mask, not the hot core, and hold shape at 4K (issue 1211).

Scale 170 to 26. Tune at camera 170 first; the mask must stay thin and tapered at camera 26, not a fat line (issue 2018). Mesh chips read as tumbling shapes at 26 and glints at 170. Judge both cameras on every pilot, as the plan's acceptance bar requires (plan Wave 1, camera 26 and 170).

Faction fit. spark_colour already gates by wound_kind: living tissue returns transparent (droplets and spores, never sparks), glass uses death_spark glints, Eclipse machine uses damage_glow or engine accent (fx_spark_excerpt.md). Keep Glasswright compact cool glints never orange, Chorus wet flecks and spores, Eclipse violet with white gold engine embers, plasma blue slag on metal.

2. Explosions in vacuum

Flash first. A white or near white core reaches its size inside two frames, then decays (effects.md steps). The flash counter holds at most three big flashes a second by area in a 10 degree window (R193), with the third slot reserved for hero events (2337). Sizes follow the ladder: las 40, macro 56, lance 78, torpedo hull 140, frigate death 216, cruiser 302, capital 423 px, with the capital card now at 42 percent (deaths_and_hits.md, hit_staging_synthesis.md, 2337 staging).

Fireball. Not a rolling Earth fireball. A brief hot core inside gas, flame living at most 0.70 s and full heat at most 0.25 s (R88, R193). Fire must be visible through the gas at camera 170; a pale cloud with no fire is the old trap (effects.md traps). Route B, flash plus hot core, is the picked build (R170).

Shock ring. There is no air shockwave in vacuum, so a ring reads as an expanding light or ejecta front on the hull plane, not an atmospheric blast. The pack already has SHOCKWAVE and DEATH_FRONT ring kinds and a heavy battery shock ring (fx_spark_excerpt.md, R412). Keep rings as light and ejecta; the only true surface ripple is the shield response.

Gas venting. Directional ragged sheets stretched along outward velocity, tapered broken edge, slow thinning, from breach anchors, vents and rooms (issue 538, plan 11.4). Gas lives seconds; no round expanding puff, no smoke body at the core, one small puff per blast (strain pass 4B and 5).

Embers and cooling metal. Hot metal glows then cools (R88). The torn seam cools in about 3 effect seconds (issue 2022), a cut line about 3 s, wounds 1.5 to 4 s by type, coals 6 to 14 s as a cheap passive shader (R90). Sunward ember ticks linger about 5 s (issue 1586). The gradient must be visible; wrecks must not go straight to dark.

What reads as space. A flash that snuffs out, no lingering flame, no rising smoke column, ejecta that keeps momentum then settles inside the hex leash with no drift (R470), faint neighbour light, and a dark gap after the flash so the next one reads (deaths_and_hits.md six rules). Gas expands and thins fast with no buoyancy; ejecta leaves in a cone along the normal or shot line.

3. Hull damage per faction, keeping the Never lines

Shared pipeline. R402 and R416 run marks, wear, breach, interior and death from one faction profile in faction_looks.json (wound_kind 0 metal, 1 Chorus tissue, 2 Glasswright crystal, 3 Eclipse machine). Real cutouts open at Stage 2 plus section wear; a triplanar PBR interior shader with cavity lights dresses the breach; placement is geometry locked; capability loss smokes the exact disabled mount (deaths_and_hits.md, R402 section).

Metal (Sunward, Directorate, Hullbreakers). Glowing cuts with a hot seam in the faction colour peaking at 0.55 and cooling about 3 s, charred deck bands at 4 to 6 levels readable at 170 (2337, fixed in neon_rereview_2346.md Finding 5), scorch sooted from the hull's own pigment (issue 2022), thick breach rims with snapped I-beams and sparking conduits. Sunward: ember galleries, iron decks lit orange, never rust, never blue light. Directorate: cold blue white arcs, rectilinear panel shear, white corridors and blue strips, zero orange, never warm light. Hullbreakers: ripped patchwork over rusted girders, dirty red amber glow, plates popping along welded seams, soot is theirs, dim mismatched slits never bright. Note: the issue 1586 "glowing cables" beat conflicts with R221 (no chains); the plan already flags it (plan row 13, 11.4 "no chains"). Drop it in the rebuild.

Pearl glass (Glasswrights). Straight edged crystalline fracture facets, popped mosaic panes, braided light cores glowing white gold, stored white light and crystal glints, shatter dust with no fire and no smoke (Never list). Frosted pearl glass caps, not metal kit fill (issue 2022). Joint faces are an inside: pale pearl glass with glowing amber, violet and green cores; the seam only colour rule (R431) binds the intact shell only (plan colour rule, Muse row 56). Never soot, black holes or radial sine webs; glints, not orange sparks.

Flesh and bone (Chorus). Splintered chitin, snapped bone ribs and wet tendon strands, muddy olive umber hide, ivory bone hoops, pulsing yellow green bile sacs; insides are deep wet crimson umber tissue and dry ochre ivory bone with no glow and a few dim olive amber pores (R420). Never magenta, soot or metal. Sacs burst in jets, the body tears and trails wet strands, pieces twitch; no metal sparks at all (spark_colour returns transparent). Spores, not embers.

Eclipse violet. Stepped obsidian shade delamination with a thin cold violet white rim bleed over dark archive vaults or truss ribs and violet power buses; shade plates peel band by band; the scene dim is Eclipse's own (R367, R389). Never green on the hull, neon grids, glow pooled in hollows, or flame.

Melt (acid, R398). Overrides the faction break: no tear, no strain crack, no fire, no smoke, no vapour, no venting. The acid patch is etched into the plating, a hard eaten edge with a thin bright rim and a dim pitted floor, spreading until the hull parts. Faction cook-off bursts are allowed in the faction's own colours, never green and never sooty; torn faces stay acid green, never orange (deaths_and_hits.md cause table, plan 11.3 melt row).

Colour rule. Joint faces, glows and arcs take the victim faction's death colours; the weapon changes shape and timing, never paints a Never colour (plan 11.3).

4. Godot routes, cost and budget fit

All costs are estimates, to be measured on the PC. The flash budget (3 per rolling second by area, R193) is a comfort rule, not a perf rule; a route must report refusals, and hero events hold the third slot (2337). Note a target discrepancy: the brief asks against a 10 ms frame target, but the pack's standing scene gate is 12.5 ms (plan section 3, RULEBOOK 3.9; deaths_and_hits.md issue 1237 p99). I estimate against both and flag it for the Board.

GPU particles with trails (GPUParticles3D, ribbon or trail emission). See: curved motes and embers. Estimate 1080p 0.1 to 0.4 ms, 4K 0.3 to 1.0 ms, fill and overdraw bound. Not counted as flashes unless a bright peak crosses the area test; keep peaks under bloom. No bake cost. Fit: 11.4 conduits, vents, embers; the spark rebuild.

Flipbook sims baked in Blender (EmberGen or Mantaflow style; the pack already uses ROUTE_BAKED DEATH_FLIPBOOK and tools/blender/vfx). See: real sim fire, gas and ember bursts. Estimate per card 0.05 to 0.2 ms at 1080p, 0.2 to 0.6 ms at 4K for a large card; texture memory is the real cost. Bake cost: PC sim minutes to hours per element; the rebake is the long step (effects.md template). Baked flash cards are counted by area and use the hero reserve. Fit: route B, chain blasts, cook-offs, core; 11.6 measures.

Mesh based debris (kit plates, ribs, machine fragments; plan Wave 5, issue 1362). See: tumbling real parts with faction material and glints. Estimate 0.2 to 0.8 ms at 1080p for dozens, 4K similar, CPU bound; the 360 death plate cap and settle into one mesh with pre baked wreck LODs (11.4) keep it bounded. Not flashes. Bake cost: kit reuse, no sim. Fit: 11.2 pieces, 11.5 debris, R362.

Decals (scorch, wounds, hull marks; Wounds V2). See: persistent scars. Estimate low per decal, aggregated 0.1 to 0.3 ms at 1080p, 4K fill bound; marks capped 24 per ship, 8 per section. Not flashes. No bake cost. Fit: 11.2 scars move with pieces, never restamp.

Volumetric fog (engine volumetrics, R88; effects fog_disabled per issue 1211; only the two strongest event lights light fog per issue 1237). See: nebula depth and brief shafts from the biggest blasts. Estimate 4K 1 to 3 ms depending on froxel resolution; the expensive route. Fog lit by a flash can spread bright area, so it interacts with the area counter; keep effects fog_disabled so a blast is never dulled. Fit: context, measure last in the scene gate.

The current analytic streak is cheap (Neon run 1 called the per frame cost negligible) but fails the quality bar; cost is not the reason to keep it.

5. Reference clips and stills

I did not open any link (the brief forbids web reads beyond gate checks). The four links below are carried in the pack's staging synthesis References section (hit_staging_synthesis.md); they are unverified by me. The named-only items have no link I can confirm.

The Expanse, Rocinante attack run. Link carried in pack: https://www.youtube.com/watch?v=_c9W-icdTmg (unverified). Bar: kinetic hits read as a punch with ejecta and a brief hot spot, no fireball; a hull event throws debris spray and leaves a scar.

Star Trek Generations, Enterprise-D vs Klingon Bird of Prey. Link carried in pack: https://www.youtube.com/watch?v=6A9IZHWz45Q (unverified). Bar: a sustained beam contact stays bright and vents material while it dwells; a shield hit is a surface event whose ripple out-sizes the contact core.

Battlestar Galactica, "Exodus Part 2", the Pegasus death. Article link carried in pack: https://www.polygon.com/battlestar-galactica-season-3-exodus-20th-anniversary/ (unverified). Bar: a big ship dies in acts, lights die, vents open, secondaries walk the hull before the break, halves drift with trailing gas.

"Star Wars: One Weird Trick for Space Explosions", bzotto on Medium. Link carried in pack: https://bzotto.medium.com/star-wars-one-weird-trick-for-space-explosions-765b40943d10 (unverified). Bar: the single frame white strobe; the flash is the hit and the body is secondary.

Named only, link unverified: The Expanse, Season 1 "CQB", the Donnager destruction (a capital dying in vacuum, ejecta and venting, no rolling fire).

Named only, link unverified: Gravity (2013), the debris strike (debris keeping momentum in vacuum, no buoyancy).

Named only, link unverified: Star Wars: The Last Jedi, the Holdo ram (a bright silent flash then dark, the flash-then-snuff read).

6. Top 3 changes, in order

Rebuild the shared spark: short shutter curved motes, point embers and tumbling mesh chips with faction glints, emitted from real sources. This is the direct R473 fix and the biggest visual win for the least cost; it lands in the shared kit so every faction inherits it, and faction recolouring already exists.

Source lock every blast, vent and spark to destruct v2 room boxes, conduit tips and vent mouths, and keep the light, then matter, then dark beat with a visible cooling gradient. This makes explosions read as events on the ship and fixes the pre-break spark read on video.

Bake a small set of high quality sim flipbooks (ember burst, gas vent, hot core) per faction colour, and prove them on video at camera 170 and close beside today's effects in the 11.6 slice, with measured cost, before any fleet rollout carries them.

Findings

R473 sets a quality bar, not a shape: every damage and explosion effect is judged on video, random straight line sparks are out, and the how (sims, flipbooks, particles, glints) is a build choice shown to Ryan (rulings_excerpts.md R473; plan_ship_exteriors.md:539, section 11.8 per the brief anchor).

Today's spark is straight by construction: an analytic streak stretched along velocity with a 0.015 to 0.20 s shutter, drag and pixel floors (fx_spark_excerpt.md, fx.gd 950 to 1035). The issue 2018 head-and-tail intent is right; the straight path and random spray are the failure (deaths_and_hits.md, "Shared battle sparks").

The fix is shape, motion and source, not colour: faction colour gating already exists in spark_colour by wound_kind (fx_spark_excerpt.md), so a recolour per faction is supported and no technique here needs a new palette.

The flame cap binds flame only (0.70 s, full heat 0.25 s); sparks, debris, gas and embers live longer (R193; effects.md; issue 538 ranges in deaths_and_hits.md). Do not shorten matter to meet the flame cap.

The flash counter is area based, 3 per rolling second, with a hero third slot and a booked event light so a permitted hero flash is not softened by a nearby routine refusal (R193; 2337 staging; neon_rereview_2346.md Findings 3 and 6).

The SLAG cut face bands were fixed to read at 170 (orthogonal axes, wider grooves, about 4.8 decks and 5.7 bulkheads, 2 to 3 px on capitals) and the shader exposes heat_peak and cool_pow for the torn and molten masks (neon_rereview_2346.md Finding 5; plan 11.7 handoff). Visual contrast is still UNVERIFIED until GPU capture.

No GPU measurement was run and the PR 2346 sign-off sheets are not in the pack; the pre-break spark read comes from R473's words and the Neon reviews only (neon_review_2346.md and neon_rereview_2346.md, both "UNVERIFIED"; brief).

Frame target discrepancy: the brief asks against 10 ms, the pack's standing scene gate is 12.5 ms (plan section 3, RULEBOOK 3.9; deaths_and_hits.md issue 1237). Flag for the Board; estimates here name both.

The issue 1586 Hullbreaker "glowing cables" beat conflicts with R221 (no chains); the plan already flags it (plan row 13, 11.4). Remove or replace it in the rebuild.

A Chorus Bio-Titan (capital tier) receives the metal heel, bow dip and sag pre-break motion; Neon asks to check it reads organically (neon_review_2346.md section 3). Chorus keeps no metal beats (issue 1238), so an organic variant may be needed.

Melt (R398) overrides the faction break and forbids fire, smoke, vapour and venting; the acid patch is etched, and faction cook-off bursts stay in faction colours, never green or sooty (deaths_and_hits.md cause table; plan 11.3).

Glasswright joint faces are an inside (pearl glass with glowing cores); the seam-only colour rule (R431) binds the intact shell only (plan colour rule; Muse row 56). Do not apply the shell rule to the wreck interior.

The proof is a hard gate: a bite and an asymmetric or organic hull must pass before any fleet rollout carries v2, and the sign-off is video, not a still sheet (plan 11.6, row 51; 11.8).

Cost is open: the plan estimates 12 to 18 added runs, Neon 30 to 50 or more; the estimate is redone from the proof slice (plan 11.6, row 20). All ms figures here are estimates.

The staging synthesis "what does not read today" list is historical (main 0a9cd07); several gaps have since been built (core flash staging, secondaries, 2337). Do not treat it as the current state (hit_staging_synthesis.md vs deaths_and_hits.md and 2337).

New Neon nit: a neighbour ring can reappear during final wreck settle at r=170 for a stationary ship; confirm on the capture sheet (neon_rereview_2346.md, new findings).

Not checked:

Qwen gate: this leg ran as Qwen (Alibaba Group) through an API-style interface with no visible model selector or chat header, so the literal before/after Qwen4-Max selector and header verification could not be performed here. No other model was substituted. The operator should confirm the selector reads Qwen4-Max before filing this leg.

Files read: all nine attached files, complete, in the listed order; none cut. I did not read any other leg, including the blind Rey leg, and did not open the repo, the issue, or any web page.

The board/review_1129/2346 sheets, including moments_overview_prebreak.jpg, are not on main and were not attached; the pre-break spark read is from R473's words and the Neon reviews only.

Links not opened (all unverified by me): the four pack reference links listed in answer 5; the named-only clips have no confirmed link.

No GPU measurement, no PC export timing, no frame or memory run; every millisecond and memory figure is an estimate to be measured in the 11.6 proof slice and the scene gate. The synthesis itself notes no cost pass (R116) and that bake_death.py line 26 was not re-read by the chair.

Godot feature version availability not checked: GPUParticles3D trail emission, volumetric fog froxel settings, and the external sim tools (EmberGen, Mantaflow) are named as routes, not verified against a build or version.

Citation form: the attached copies carried no line numbers, so repo-doc claims cite file plus section or heading; the brief's own anchors (plan section 11 lines 362 to 553, the 11.8 example at :539, fx.gd 950 to 1035) are used where given. Repo code line numbers are relayed from the Neon reviews as their evidence, not re-read by me.
