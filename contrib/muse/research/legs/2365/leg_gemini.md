Summary for Ryan

Your Nov 29 ruling (R473) on the PR 2346 death sheets sets the exact post-playtest bar for section 11.8 of the unified damage plan: every effect around damage and explosions must read on video as high quality, with zero random straight-line sparks. Note that the board/review_1129/2346 capture sheets (including moments_overview_prebreak.jpg) are not on main and were not attached to this pack, so the diagnosis of the current white streak lines comes from R473, fx_spark_excerpt.md, and the Neon reviews; likewise, no GPU run was executed here, so every millisecond figure below is an estimate to be measured on your RTX 5080 during the section 11.6 proof slice.

To replace straight-line streaks with physical, space-real destruction under R88 (0.70 s flame cap), R193 (three big flashes per rolling second by area; sparks, gas, debris, and embers live longer), and R398 (no fire, smoke, or vapour on melt deaths), the effects must shift from thin analytic streaks (SPARK_KIND = 8) to three coupled layers: (1) tumbling, irregularly shaped hot debris and cooling slag flecks with curved ballistic/spiral ejection and non-linear drag, (2) Blender-baked flipbooks (route B with hot core) for brief, crisp-edged vacuum explosions that flash and snuff out into directional venting gas, and (3) faction-locked cut-face shaders and 3D breach-mouth dressing tied to the pre-labelled voidsworn_destruct v2 joints.

Ranked List of Techniques

Tumbling Hot Debris & Irregular Slag Chips (Mesh / MultiMesh Shards with Cooling Emissive)

What Ryan sees: Instead of uniform white lines, impacts and pre-break groans throw jagged, tumbling metal plates, crystal shards, or wet organic flecks that catch light, tumble unevenly, and cool from faction-tinted white-hot to dark slag over 3.5 to 6 s.

Estimated RTX 5080 cost (unmeasured, verify in 11.6): ~0.15 to 0.35 ms at 1080p; ~0.20 to 0.45 ms at 4K (instanced draw calls, minimal overdraw).

Section 11 fit: Directly anchors section 11.1, 11.2, and 11.5 (skin/structure/contents layers and 1362 debris scraps) and satisfies R473 by replacing streak lines with real physical matter.

Faction recolouring: Yes, via faction_looks.json (wound_kind 0 metal, 1 Chorus tissue/bone, 2 Glasswright pearl/crystal, 3 Eclipse violet obsidian).

Tapered, Velocity-Curved Spark Embers with Drag & Breakup Jitter (Upgraded SPARK_KIND + HOT_FLECK_SPRITE)

What Ryan sees: Compact, teardrop-shaped glowing embers (HOT_FLECK_SPRITE = 19 plus shortened shutter on SPARK_KIND = 8) that burst in coherent outward cones or curved spiral arcs from cut conduits and torn seams, decelerating via drag and cooling into faction colours rather than shooting off as long straight white needles.

Estimated RTX 5080 cost (unmeasured, verify in 11.6): ~0.08 to 0.15 ms at 1080p; ~0.12 to 0.25 ms at 4K (reuses existing pools["stk"] and sprite pools).

Section 11 fit: Upgrades the shared spark pool (fx_spark_excerpt.md) for section 11.4 ("cut conduits spark, then everything cools to dark scars") and 11.8.

Faction recolouring: Yes, spark_colour already reads faction_looks.json and returns Color.TRANSPARENT for Chorus (tissue throws droplets/spores instead).

Blender-Baked Route B Flipbooks (Flash + Hot Core + Directional Gas Plumes)

What Ryan sees: Crisp, high-detail detonation cores that bloom to peak in 2 frames, show fire through gas for at most 0.70 s (0.25 s core), and snuff out cleanly into directional gas jets and thin vapour trails that drift without Earth-like billowing smoke clouds.

Estimated RTX 5080 cost (unmeasured, verify in 11.6): ~0.40 to 0.80 ms at 1080p; ~0.90 to 1.80 ms at 4K (fill-rate bound during overlapping 302 to 423 px death cards, mitigated by the 3/s area flash counter).

Section 11 fit: Core visual engine for section 11.3 (big, blast, reactor room overlay) and 11.4 (secondary blasts from real magazine/reactor rooms).

Faction recolouring: Partly; greyscale/luminance flipbooks recolour cleanly per faction (faction_looks.json fire, fire_mid, smoke, prism), except Glasswrights (prism rainbow fringe) and Chorus (organic sac rupture with no metal fireball) which require dedicated LUT/shader or custom flipbook channels.

Pre-Labelled voidsworn_destruct v2 Joints + Triplanar Cut-Face Shader (DEATH.SLAG)

What Ryan sees: Ships split along faction-specific structural seams (preserving mid-battle Wounds V2 holes) with glowing torn edges (clamped at 0.55 peak, cooling over ~3 s) revealing 4 to 6 readable deck/bulkhead bands and room contents inside.

Estimated RTX 5080 cost (unmeasured, verify in 11.6): ~0.10 to 0.25 ms at 1080p; ~0.15 to 0.35 ms at 4K (eliminates worker cut wait at death; triplanar shader runs only on open joint child meshes).

Section 11 fit: The structural backbone of section 11.2, 11.3, and 11.6.

Faction recolouring: Yes, fully per-faction (metal, pearl glass, flesh/bone, cold blue-white Directorate edge, acid-green melt floor).

3D Breach-Mouth Dressing & Geometry-Locked Surface Decals (Wounds V2)

What Ryan sees: Heavy hits carve real openings showing snapped girders, sparking conduits, bone ribs, or crystal facets, surrounded by scorch/crater decals that stay attached to parting wreck pieces.

Estimated RTX 5080 cost (unmeasured, verify in 11.6): ~0.15 to 0.30 ms at 1080p; ~0.25 to 0.50 ms at 4K (1 to 2 pooled _hole_lights per wounded ship; capped at 24 marks per hull).

Section 11 fit: Implements section 11.2 item 2 ("Scars move with the pieces") and Wounds V2 rules (a) through (f).

Faction recolouring: Yes, driven by wound_kind and faction_looks.json.

Anamorphic / Directional Shock Rings & Neighbour Hull Lighting

What Ryan sees: Thin expanding shock rings (RingKind.SHOCKWAVE / DEATH_FRONT) and brief dynamic light cast onto adjacent ships within 1.5 to 3 hexes during torpedo impacts and death cores.

Estimated RTX 5080 cost (unmeasured, verify in 11.6): ~0.10 to 0.20 ms at 1080p; ~0.15 to 0.35 ms at 4K (gated by the 3/s flash counter and light cap).

Section 11 fit: Completes the "Light, then matter, then dark" beat order in section 11.3 and deaths_and_hits.md.

Faction recolouring: Yes, tinted by faction_looks.json light and rim.

Engine Volumetric Fog Interaction (Local Event Lights Only)

What Ryan sees: Subtle volumetric scatter around major death cores and nebula pockets without washing out hull silhouettes (fog_disabled stays on hull/effect shaders per issue 1211).

Estimated RTX 5080 cost (unmeasured, verify in 11.6): ~0.60 to 1.20 ms at 1080p; ~1.50 to 3.00+ ms at 4K (highest 4K bandwidth cost; strictly capped to the 2 strongest event lights per issue 1237).

Section 11 fit: Supporting atmosphere only (R88 engine volumetrics), lowest priority for damage readability.

Faction recolouring: Yes, inherits the event light's faction tint.

The Six Research Items
1. Sparks and hot debris that never read as straight lines

Why they read as straight lines today: In fx_spark_excerpt.md, all thrown sparks route to SPARK_KIND = 8, which renders an analytic velocity-aligned quad stretched by shutter (clamped 0.015 to 0.20 s) with wpx/lpx pixel floors. When drag is low and shutter is long on fast radial velocities, the analytic mask stretches into uniform white needles.

Shapes: Pair three distinct silhouettes instead of one line primitive: (a) irregular, non-uniformly scaled 3D debris chips (minimum 8 px nominal floor at 1080p per deaths_and_hits.md) that tumble around off-center axes so their projected outline pulses in width as they spin; (b) compact, high-drag glowing embers (HOT_FLECK_SPRITE = 19) with a bright pinpoint head and rapid tail falloff; and (c) tightly clamped SPARK_KIND streaks (shutter reduced to 0.015 to 0.045 s, tapered head-to-tail alpha, and immediate colour cooling from white core to faction tint so they read as brief directional glints rather than long white wires).

Motion: Eject along the struck plate's outward normal or reflected shot cone (deaths_and_hits.md), never random spherical sprays. Add rotational spin/curl (spiral corkscrews on failing conduits and thrusters, outward cone scatter on armor breaches) and strong quadratic/exponential drag so particles burst fast at birth and hang/drift slowly within 0.3 to 0.6 s. Zero gravity drop (deaths_and_hits.md: "slows by drag without falling or bouncing").

Lifetime: Under R193 ("Flame only"), sparks and hot debris are exempt from the 0.70 s flame cap. Hit sparks live 0.6 to 1.6 s; cooling embers live 3.5 to 7.0 s; hit debris plates live 3.5 to 6.0 s, slowing to a stop inside the hex leash (issue 1237).

Light & motion blur: Only the largest hero core/torpedo bursts cast dynamic neighbour light (1.5 to 3 hexes) inside the 3/s flash budget; individual sparks rely on HDR emissive bloom (intensity > 1.0) rather than point lights. Motion blur is simulated per-particle via the shutter parameter proportional to instantaneous post-drag velocity, shrinking to a round ember dot as drag slows the particle.

Scaling from camera 170 down to 26: Issue 1211 locks pixel floors to 1080-line pixels (px_world = raw_size * VIEWPORT_SIZE.y / 1080). At camera 170 (~6 px per world unit), pixel floors (wpx, lpx, and the 8 px debris floor) prevent sub-pixel shimmer and keep hits readable. As the camera zooms in toward camera 26 (~6.5x closer), world-space width (width * unit) and 3D mesh geometry take over smoothly while the pixel floor drops out, revealing crisp tapered masks and tumbling 3D shard faces without ballooning into giant blobs.

2. Explosions in vacuum

Flash (0.00 to 0.25 s): Reaches peak diameter within 2 frames (torpedo hull 140 px / 0.16 s, frigate 216 px / 0.18 s, cruiser 302 px / 0.20 s, capital 423 px scaled to 42% card size / 0.22 s per R208, R466, and hit_staging_synthesis.md). Pure white-hot core with a tight faction-tinted rim that casts light on surrounding hulls, followed by a dark gap so subsequent chain blasts read cleanly.

Fireball (0.00 to 0.70 s max): Built via Blender route B (flash + hot core). In vacuum, combustion lacks ambient oxygen to sustain billowing buoyancy; fire is visible through internal gas only while oxidizing propellant/atmosphere escapes, peaking fast and snuffing out completely at or before 0.70 s (R88, R193). No rolling or rising fireballs.

Shock ring: A fast, thin expanding disc (RingKind.SHOCKWAVE / DEATH_FRONT) representing the initial plasma/pressure wave. It expands rapidly without turbulence and fades cleanly within ~0.25 to 0.40 s, carrying zero lingering smoke ring.

Gas venting (0.30 to 9.0 s): Once the 0.70 s flame snuffs out, pressurized atmosphere and vaporized coolant vent in narrow, straight, high-velocity jets from breach anchors and open room boxes (VENT_JET = 40), then disperse into thin, directional ragged sheets (deaths_and_hits.md) that expand linearly into vacuum rather than curling upward like terrestrial smoke.

Embers & cooling metal (1.5 to 14.0 s): Hot slag flecks (HOT_FLECK_SPRITE = 19) and torn joint faces (DEATH.SLAG) cool along a blackbody/faction curve (heat_peak = 0.55, cool_pow = 3.0 over ~3 s for seams; up to 14 s for capital hull coals) to dark charred structure.

3. Hull damage across factions and Never lines

Glowing cuts, scorch, breach, venting, secondary blasts: Wounds V2 cuts real 3D openings on weakened sections (~55% section HP) using 8-ray footprint validation, backed by the triplanar interior shader and 1 to 2 pooled _hole_lights. Scorch and crater decals stay on the wounded mesh and transfer to parting wreck pieces (section 11.2). Venting jets and delayed cook-off secondary blasts (>= 75 px, capped by the 3/s flash counter) trigger from exported voidsworn_destruct v2 room boxes (magazine, reactor, crew).

Sunward Crusade (voidsworn: black iron, frost markings, bright ember):

Reads as: Heavy forged iron plates peeling back along lengthwise lateral casemate runs; ember-lit galleries and snapping radiator spires glowing hot ember-orange on cut rims before cooling to dark soot.

Never lines kept: Zero rust (soot/char only), zero blue light, no cathedral/naval tropes.

Meridian Directorate (hegemony: pale grey, steel-blue trim, implant-blue strips):

Reads as: Clean rectilinear panel shear at modular bulkhead rings exposing pale corridors and pulsing blue strips; cut faces show a cold blue-white edge (damage_glow) and blue-white arcs jump the gap on death.

Never lines kept: Zero warm/orange light or molten ember glow on cuts (Neon finding 58), zero rust, strict symmetry.

Ashfall Hullbreakers (corsair: soot black, rust, dried-blood red, dark grey/violet trophy plates):

Reads as: Ripped patchwork along welded seams; mismatched trophy plates pop loose first, exposing rusted girders, scavenged holds, dirty red-amber glow, and heavy black drive soot.

Never lines kept: No bright clean light, no fresh paint, no hanging chains or naval clutter (R185, R221).

The Glasswrights (ithar: opaque pearl shell, deep coloured glass only in leaf seams):

Reads as: Straight-edged crystalline fracture facets and whole pearl panes/rings shearing off with zero smoke or fire; exposed Wounds V2 / joint interiors show RULEBOOK 5.4 pale pearl glass over braided light cores glowing white-gold, amber, violet, and green, throwing compact crystal glints.

Never lines kept: Zero smoke, zero soot, zero fire/ember, zero insect/wing shapes, and seam-only colour stays strictly on the intact outer shell (R431).

Eclipse (deathless: dark violet-black sunshades, thin violet-white corona):

Reads as: Stepped obsidian shade delamination band by band, exposing dark archive vaults and a guttering violet-white trapped core with a brief scene dim at death and violet sparks.

Never lines kept: Strictly all-violet damage/core (weapon_core and hulls have zero green per issue 1419/1503), zero orange/ember, zero bone/undead rib glow, zero flame.

The Chorus (chorus: muddy olive-brown hide, dark veins, chitin bands, bile yellow-green):

Reads as: Splintered chitin and ruptured bile sacs bleeding yellow-green spores and wet droplets; tears reveal wet crimson-umber tissue and dry ochre-ivory bone hoops with dim olive-amber pores, twitching after breakup.

Never lines kept: Zero metal sparks (spark_colour returns transparent), zero fire/soot/smoke, zero red/magenta outer hide (R420), zero eyes/faces/grub segments.

Melt kills override (R398, all factions): Acid/spine melt deaths etch a hard-rimmed yellow-green patch into the plating with zero tear, zero strain crack, zero faction break, and zero fire, smoke, or vapour.

4. Godot routes, frame budget (3/s flash, 10 ms target), and PC bake cost

Godot GPU Particles with Trails / Analytic Streaks (pools["stk"], SPARK_KIND):

Frame & flash cost: Very low (~0.08 to 0.25 ms estimated at 1080p/4K); does not consume the 3/s big-flash area budget because individual streaks stay well below the W3C 10-degree combined area threshold.

PC bake cost: Zero (pure runtime shader/pool).

Flipbook Sims Baked in Blender (Route B, DEATH_FLIPBOOK):

Frame & flash cost: Moderate-to-high (~0.40 to 1.80 ms estimated depending on 1080p vs 4K overdraw); directly governed by the 3/s rolling flash counter (2 routine slots + 1 hero slot; excess events drop to fade_soft_opacity soft lifts).

PC bake cost: High offline cost on Ryan's PC (Blender fluid/fire sim + multi-angle/channel render + atlas pack in tools/blender/vfx/, taking minutes per variant, paid once offline per R88).

Mesh-Based Debris (MultiMesh / Wreck Pieces + voidsworn_destruct v2):

Frame & flash cost: Low (~0.15 to 0.45 ms estimated); capped at DEBRIS_CAP := 360 death plates and at most 3 main wreck pieces per ship, merging into 1 static mesh with pre-baked LODs once settled (section 11.4). Zero flash budget cost.

PC bake cost: Low (~1 min per ship in stage 7 export export7.py to write v2 labels and joint faces; no texture rebake needed).

Decals / Surface Overlays (Wounds V2 marks & craters):

Frame & flash cost: Low (~0.10 to 0.30 ms estimated); capped at 24 marks per ship (8 per section) and split by vertex labels at death (section 11.2). Zero flash budget cost.

PC bake cost: Zero (procedural/atlas stamps projected onto hull geometry at runtime).

Volumetric Fog (Godot Environment Volumetrics):

Frame & flash cost: Highest 4K cost (~0.60 to 3.00+ ms estimated); strictly bounded by issue 1237 ("only the two strongest event lights light the fog") and fog_disabled on combat sprites/marks (issue 1211) so it stays well inside the 10 ms target (and 12.5 ms scene gate).

PC bake cost: Zero (runtime engine pass).

5. Reference clips and stills (public references, words only)

The Expanse, Rocinante CQB / Donnager & Thoth Station attack runs: Publicly available on YouTube (search "The Expanse Rocinante CQB" or "The Expanse Thoth Station battle"; also linked in hit_staging_synthesis.md as https://www.youtube.com/watch?v=_c9W-icdTmg, link unverified in this turn). Shows kinetic PDC/railgun hits as crisp flashes with outward ejecta cones, directional gas venting, and zero billowing terrestrial fireballs.

Battlestar Galactica (2004), "Exodus, Part 2" (Battlestar Pegasus destruction): Publicly available on YouTube (search "Battlestar Galactica Exodus Part 2 Pegasus destruction"; referenced via Polygon article in hit_staging_synthesis.md, link unverified in this turn). Shows multi-stage capital ship death: internal lights dying, chain blasts walking the hull, structural spine split, and venting halves drifting apart.

Star Trek Generations, Enterprise-D vs. Bird-of-Prey: Publicly available on YouTube (search "Star Trek Generations Enterprise D vs Bird of Prey"; linked in hit_staging_synthesis.md as https://www.youtube.com/watch?v=6A9IZHWz45Q, link unverified in this turn). Shows sustained beam contact dwelling on a hull with molten spray and large shield impact ripples.

Star Wars: A New Hope / Rogue One (1977 / 2016) laser hits & Star Destroyer impacts: Widely available on YouTube and discussed in Ben Zotto's "Star Wars' One Weird Trick for Space Explosions" on Medium (linked in hit_staging_synthesis.md as https://bzotto.medium.com/star-wars-one-weird-trick-for-space-explosions-765b40943d10, link unverified in this turn). Shows the 1-to-2-frame blinding white impact strobe followed immediately by dark debris/smoke matter.

Homeworld: Deserts of Kharak / Homeworld 3 (Blackbird Interactive) ship breakup & debris trailers: Publicly available on YouTube (search "Homeworld 3 gameplay trailer ship destruction", link unverified in this turn). Shows readable silhouette breaks, tumbling armor plates, and curved ember trails at strategic camera distances comparable to camera 170.

6. Top 3 changes to move today's effects most toward Ryan's bar (in order)

Replace long analytic straight-line sparks (SPARK_KIND = 8) with tumbling 3D debris shards, short-shutter tapered streaks, and curved drag-damped embers (HOT_FLECK_SPRITE = 19): Directly eliminates the "random straight line sparks" Ryan rejected in R473 across all hits, pre-break groans, and deaths while giving camera 170 and camera 26 real physical matter.

Ship the voidsworn_destruct v2 pre-labelled breakup with coarse, high-contrast DEATH.SLAG cut faces and room-driven cook-offs (section 11.2 to 11.6): Turns deaths from random slices with sub-pixel bands into readable, faction-authentic structural failures where Wounds V2 holes, glowing deck bands, venting rooms, and magazine cook-offs stay attached to parting pieces.

Re-bake and enforce crisp Route B vacuum explosion flipbooks with directional gas vents and strict 0.70 s flame snuff-out: Ensures every secondary blast (>= 75 px), chain blast, and core detonation reads as a sharp, high-contrast vacuum flash-and-vent sequence rather than a pale puff or lingering Earth fire.

Numbered Findings

R473 establishes the post-playtest video bar: Ryan ruled on Nov 29 2026 (rulings_excerpts.md:40-44) that damage and explosion effects must be high quality with no random straight-line sparks, folded into plan_ship_exteriors.md:538-552 (section 11.8) as a post-playtest requirement judged on video.

Pre-break sheets are absent from the pack: The capture sheets at board/review_1129/2346/moments_overview_prebreak.jpg cited in rulings_excerpts.md:42 and plan_ship_exteriors.md:542 are not attached; the straight-line artifact is traced to fx_spark_excerpt.md:45-96, where SPARK_KIND = 8 stretches an analytic velocity-aligned mask by shutter (0.015 to 0.20 s).

R88 and R193 separate flame lifetime from matter lifetime: rulings_excerpts.md:7-9 (R88) and rulings_excerpts.md:13-17 (R193) cap flame at 0.70 s (hot core 0.25 s per effects.md:13) while explicitly freeing sparks, debris, gas, and cooling embers to live longer (3.5 to 14 s in deaths_and_hits.md:295-298 and hit_staging_synthesis.md:27-35).

Flash budget is an area-based 3-per-rolling-second cap with hero priority: Under R193 (rulings_excerpts.md:13-15) and PR 2346 (neon_rereview_2346.md:12-22), routine flashes yield at 2 per rolling second so the 3rd slot is reserved for hero events (capital/flagship cores, shield collapses, htorp/startorp), with refused events falling back to fade_soft_opacity.

Pre-labelled voidsworn_destruct v2 preserves mid-battle wounds without runtime cut stalls: plan_ship_exteriors.md:382-415 (section 11.2) replaces pre-cut glb copies with per-vertex segment labels and exported room boxes so the wounded mesh splits cleanly at death while retaining Wounds V2 holes, decals, and faction Never compliance.

Melt deaths strictly forbid fire, smoke, and vapour: Under R398 (plan_ship_exteriors.md:456, deaths_and_hits.md:173-175), acid/spine melt kills etch a hard-edged yellow-green patch and part slowly with zero tear, zero faction break, and zero fire, smoke, or vapour.

SLAG cut-face band frequencies were sub-pixel at camera 170 in PR 2346 run 1 and coarsened in run 2: neon_review_2346.md:83-105 found 95/85 rad spatial frequencies produced 0.33 to 0.7 px grooves at camera 170; neon_rereview_2346.md:16-17 confirms run 2 lowered them to p.y * 34.0 / p.z * 30.0 (~4.8 decks, ~1.7 to 3 px grooves) and exposed heat_peak and cool_pow uniforms for section 11's torn and molten masks.

Faction Never lists strictly constrain colours and matter: factions.md:62-218 and plan_ship_exteriors.md:461-466 forbid rust/blue on Sunward, warm/orange light on Directorate, bright light/chains on Hullbreakers, smoke/fire/full-hull mosaic on Glasswrights, green/orange/bone/flame on Eclipse, and metal sparks/fire/red-magenta hide on Chorus.

1080-line pixel floors bridge camera 170 to camera 26: effects.md:39-42 and fx_spark_excerpt.md:85-96 scale pixel floors (wpx, lpx, 8 px debris floor in deaths_and_hits.md:299) by VIEWPORT_SIZE.y / 1080 so small hits stay readable at camera 170 (~6 px/unit per hit_staging_synthesis.md:7) without overscaling close up.

Not checked:

Unattached capture sheets and repo files: board/review_1129/2346/moments_overview_prebreak.jpg and the rest of board/review_1129/2346/, godot/fx/faction_looks.json, godot/fx/fx.gd, godot/fx/fx_death.gd, godot/fx/fx_weapons.gd, godot/fx/fx_breach.gd, godot/fx/fx_shaders.gd, tools/blender/vfx/, and tools/recipe/export7.py were not attached in this pack (all 9 attached files were read completely in the requested order).

External links: None of the YouTube, Medium, or Polygon URLs listed in hit_staging_synthesis.md:63-70 were opened or verified in this turn (no web search or external link access was used, per instructions).

Godot version and feature availability: Exact Godot 4.x minor version, MultiMeshInstance3D trail/ribbon capabilities, and RenderingDevice volumetric fog implementation details were not checked against the repo or web.

GPU and PC bake measurements: Zero GPU captures, #207 scene gate runs, or Blender bake timings were executed on Ryan's RTX 5080; all millisecond figures and bake durations in this report are estimates awaiting measurement in the section 11.6 proof slice.
