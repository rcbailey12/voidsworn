Summary for Ryan
Ryan, the bar from R473 is clear: every damage and explosion effect must read as high quality on video, with no random straight-line sparks.
The pack shows the current rules already protect comfort (flame flashes and snuffs in 0.70 s, R88 and R193), but the pre-break spark read fails the quality bar: straight white streaks with no tumble, no taper, no cooling and no material.
High-quality vacuum effects need short white cores, brief fire-through-gas that dies fast, directional gas, and long-lived cooling debris and embers that carry the faction colour.
No measurement was run here. All cost figures are estimates for the RTX 5080 and need the 11.6 proof slice on the PC.

Ranked list of techniques
1. Shared analytic spark streaks with faction role colour, tapered head + soft tail, motion history shutter. What Ryan would see: sparks that tumble and cool, not lines, and read from 170 to 26. Cost estimate: 0.1-0.4 ms at 1080p, 0.2-0.6 ms at 4K, low because it is a shared streak shader with pixel floors, not per-particle trails. Fits section 11: shared spark kind in the one damage language, plan_ship_exteriors.md:365-370.
2. Route-B flipbook explosions (hot core + gas, baked offline) with short flame life and longer embers/debris. What Ryan would see: one punchy white core, a short gas bloom, then hot pieces and embers that last. Cost estimate: 0.3-0.9 ms at 1080p, 0.6-1.8 ms at 4K (atlas + light), bake 5-15 min per sheet on the PC. Fits section 11: route B in 11.8, effects.md.
3. Mesh-based debris and joint-face pieces cut from the same kit (torn flaps, ribs, decks) with short motion trails. What Ryan would see: real torn metal, glass shards, bone and shade plates flying out, not sparks alone. Cost estimate: 0.2-0.7 ms at 1080p, 0.4-1.2 ms at 4K, rises with triangle count and count. Fits section 11: pre-labelled joints and torn faces, plan_ship_exteriors.md:395-399.
4. Directional gas vents and embers from breach anchors / cut conduits, longer life than flame. Ryan sees a damaged ship keep telling the story after the flash, without a new flash. Cost estimate: 0.1-0.5 ms at 1080p, 0.2-0.9 ms at 4K. Fits section 11: breach anchors and gas venting in 11.8.
5. Decal scorch + glowing cut lines that cool over 1.5-4 s (already in hits upgraded). Ryan sees lasting damage that proves the hit happened. Cost estimate: near zero after placement, 0.05-0.2 ms. Fits section 11: wounds and scars.
6. Volumetric fog or soft light only for the brief core flash reach (already limited). Ryan sees neighbouring ships catch the flash for a beat, not a fog box. Cost estimate: 0.2-0.8 ms when active at 1080p, 0.5-1.5 ms at 4K. Fits section 11: core flash only, not sustained smoke.
Lower priority or higher risk: full GPU particle trails for every spark (higher fill cost at 4K, harder to keep the flash budget), and full EmberGen/Mantaflow sims for every hit (bake cost high, overkill for small hits).

1. Sparks and hot debris that never read as straight lines
Shapes: tapered streak with fine bright head and softer trailing mask (fx_spark_excerpt.md SPARK_KIND and SPARK_TAPER); add a small glow halo and a 3D curl or tumble so no two streaks are parallel.
Motion: leave the plate along its outward normal or reflected shot path; drag slows without bounce on hits; debris tumbles with spin and curl noise, not a fixed line.
Lifetime: sparks 0.6-1.6 s (hits2 ranges in deaths_and_hits.md); larger debris 3.5-6 s; embers 3.5-7 s; gas up to 4-5 s. Flame is the only short one at 0.70 s (R88).
Light: head cools into faction tint (damage_glow, death_spark, or engine accent per SparkRole); intensity falls with age; no pure white line at the end.
Motion blur / shutter: analytic shutter length 0.015-0.20 s of motion history so the streak follows the velocity, not a drawn line; scale by speed and camera.
Scale 170 to 26: pixel floors (wpx/lpx) keep the whole soft mask readable at battle camera; at 26 the same streaks show curl, head and cooling, not just a longer line.

2. Explosions in vacuum
Flash: white or near-white core, peak inside two frames, then decay (route B, effects.md and hit_staging_synthesis.md).
Fireball: fire visible through gas only, full heat <= 0.25 s, total flame <= 0.70 s then snuff (R88, effects.md); no sustained orange ball.
Shock ring: optional thin pale or harmonic ring for heavy events only; keep inside flash budget.
Gas venting: directional jets from breach anchors or cut conduits, longer life, thin and drift (deaths_and_hits.md).
Embers / cooling metal: glowing then cooling over seconds; torn faces peak ~0.55 and cool faster (2300s to 900s by design, hit_staging_synthesis.md); embers live 3.5-7 s.
What reads as space: short white core, brief fire-through-gas that dies, momentum debris, no sustained flame, no smoke plume, no air drag.

3. Hull damage
Glowing cuts / scorch / breach: real 3D openings on heavy hits (Wounds V2), thick faction rims, interior glow, then cooling; scorch decals for light hits.
Faction materials and Never lines (factions.md + deaths_and_hits.md):
- Metal (Sunward, Directorate, Hullbreakers): forged iron / pale corridors / patchwork; ember or cool blue-white glow; rust only on Hullbreakers, never on Sunward or Directorate.
- Pearl glass (Glasswrights): crystalline fracture, stored white light + rainbow fringe, zero soot/smoke/flame.
- Flesh/bone (Chorus): wet crimson-umber tissue, ochre-ivory bone, bile yellow-green, zero magenta, zero metal, zero red clay.
- Eclipse violet: stepped obsidian delamination, cold violet-white rim, zero green, zero flame, zero pooled glow.
Acid/melt (R398): hard etched edge, acid-green only, no tear/strain/fire/smoke/vapour, faction cook-off only.

4. Godot routes
- GPU particles with trails / analytic streaks: already the shared SPARK_KIND path. Frame cost estimate 0.1-0.4 ms at 1080p, 0.2-0.6 ms at 4K; bake cost zero (shader). Risk: fill cost at 4K if every spark gets a trail.
- Flipbook sims baked in Blender (EmberGen or Mantaflow style, route B): approved for explosions. Runtime cost estimate 0.3-0.9 ms at 1080p, 0.6-1.8 ms at 4K; bake cost 5-15 min per sheet on the PC.
- Mesh-based debris: already used for wreck pieces and hit chips. Cost rises with triangle count and piece count; estimate 0.2-0.7 ms at 1080p, 0.4-1.2 ms at 4K; bake cost is the kit build time, not per explosion.
- Decals: scorch, cuts, scars. Near-zero runtime once atlas placed. Fits wounds pipeline.
- Volumetric fog / soft light: only for brief core reach; keep faint. Cost 0.2-0.8 ms when active; do not use for sustained smoke (R398 and R88).
All stay under the area flash counter (R193) and the scene-gate 12.5 ms target; excess bright events are downgraded, not stacked.

5. Reference clips and stills (public, described)
- The Expanse Rocinante attack runs: kinetic hits read as punch + ejecta + brief hot spot, no fireball. Find by title on YouTube or the streaming service; link unverified.
- Battlestar Galactica "Exodus Part 2" Pegasus death: lights die, vents, secondary blasts along hull, long debris field. Find by title; link unverified.
- Star Trek Generations Enterprise-D vs Bird of Prey: sustained beam contact stays bright and vents mass, no cartoon fire. Find by title; link unverified.
- Star Wars "one weird trick for space explosions" article (bzotto medium post referenced in hit_staging_synthesis.md): stills of the flash-then-debris read; link unverified.
- In-pack capture descriptions (fx_01, fx_08, fx_18-20 in hit_staging_synthesis.md): current pale puff and bright white core, useful as the before state.
No GPU stills of the 2346 sheets were attached; the straight-line spark read comes only from R473 words and the Neon reviews.

6. Top 3 changes that would move today effects most toward the Ryan bar
1. Replace every straight-line / white-streak spark (pre-break, hits, deaths) with the shared tapered SPARK_KIND streaks, with curl, tumble, faction colour and cooling, and prove it on video at camera 170 and 26.
2. Enforce route-B short flame + longer gas/embers/debris on every explosion and secondary, and prove the 0.70 s flame cap and 3-per-second flash budget on video.
3. Make all thrown debris and breach pieces come from the same kit joint faces / bites as the wreck (plan_ship_exteriors.md:395-399), with spin and cooling, so a death reads as a torn ship, not a spark burst.

Findings
1. R473 explicitly rejects random straight-line sparks and sets the bar as high-quality effects around damage and explosions, judged on video.
2. Current shared spark path already uses analytic streaks with shutter, drag, faction colour and pixel floors (fx_spark_excerpt.md:60-110, 950-1035), but the pre-break read in the Neon reviews still shows straight white streaks, so the legacy kinds are the gap.
3. Flame is already hard-capped at 0.70 s with hot core <= 0.25 s; sparks, debris, gas and embers are exempt from that cap and live longer (R193, effects.md).
4. Section 11 already plans the one damage language, pre-labelled joints, torn/molten faces from 2337 SCAN lines, and the 11.6 proof slice on the PC (plan_ship_exteriors.md:362-553).
5. Neon reviews of 2346 confirm cook-off, hero flash, SLAG bands and ring fixes landed, but the visual quality bar in R473 is still unmet on the death sheets (neon_rereview_2346.md, neon_review_2346.md).
6. Faction Never lists and material failure rules are already written and must be kept; any technique that cannot be recoloured per faction fails that gate (factions.md, deaths_and_hits.md).
7. No board/review_1129/2346 image files or GPU measurements are in the pack; the straight-line description comes from R473 and Neon only (rulings_excerpts.md).

Not checked
- The board/review_1129/2346 sheets and moments_overview_prebreak.jpg (explicitly absent from the pack and from main).
- Any live GPU capture, frame-time, or memory measurement on the RTX 5080 (all figures are estimates only).
- Exact runtime cost of the current SPARK_KIND path or flipbook sheets under multi-kill load.
- Whether every existing emitter already routes through the shared spark mask or still uses legacy straight kinds.
- Godot version availability of any particle or volumetric feature beyond what the pack already uses.
- External reference video URLs (described by title and search terms only; none opened).
- Files beyond the nine supplied in the leg pack; the pack was read in full in the stated order.
