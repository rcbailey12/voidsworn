# Blind leg: what high-quality damage and explosion effects take (issue 2365, R473)

Leg: Rey (blind). Written from the issue brief and the read-first pack only, before any
external leg. No model output was read. No em dashes.

Pack read, all verified byte-identical to main at head 5057ee6d on Nov 29 2026:
- contrib/opus/plans/ship_exteriors_plan.md, 72,143 bytes, section 11 lines 362 to 553,
  section 11.8 lines 539 to 553. Plan base for the review is main; section 2 says the
  plan was checked on main 0faca2b3 and refreshed to ff391a0f.
- docs/playbooks/deaths_and_hits.md, 49,165 bytes.
- docs/playbooks/effects.md, 13,458 bytes.
- docs/playbooks/factions.md, 38,704 bytes (Never lines read).
- contrib/opus/FINDINGS.md, 453,036 bytes: R88 line 118, R193 line 223, R451 line 479,
  R468 line 496, R473 line 501.
- PR 2346 Neon re-review, comment 7260344652, Nov 29 2026 18:15 UTC, pinned to head
  798eb475 (9,822 bytes); Neon run 1 review, comment 7259015445 (29,258 bytes).
- godot/fx/fx.gd, 118,603 bytes (spark and streak code read, lines 70 to 79, 958 to 1030).
- contrib/muse/design/hit_staging_2026_11/synthesis.md, 13,048 bytes.

Not on main, so not read: board/review_1129/2346/moments_overview_prebreak.jpg, the sheet
R473 cites. The board/ folder does not exist on main (contents API 404). What the sheet
shows is taken from R473 itself and the Neon reviews: death and pre-break sparks reading
as white streak lines, Directorate row. If the Board can put that sheet on a branch, the
chair should attach it to the external legs; this leg judged from the words, not the pixels.

The bar, in Ryan's words (FINDINGS R473, Nov 29 2026 20:51 and 20:56 UTC, on the PR 2346
death sheets): "I don't love the sparks, they look cheesy and we've brought that up
before"; then "Not sure about that earlier call, don't focus on that. I just want high
quality effects around damage and explosions, not random straight line sparks." Section
11.8 records it as a required item of the one damage language, after the playtest, judged
on video. A still sheet is not the sign-off.

## Why today's sparks read as straight lines

This is the diagnosis the rest of the leg hangs on. Today's thrown sparks are analytic
streaks, not particles with a history. In godot/fx/fx.gd the shared spark pool is a streak
pool (fx.gd:543, pools["stk"], 16384 or 8192 entries, streak_shape), and fx.spark
(fx.gd:1003 to 1007) draws each spark as one straight segment: a bright head and a softer
tail along its velocity, length set by a shutter value clamped to 0.015 to 0.20 s
(fx.gd:1023), width in world units, drag slowing it without falling or bouncing
(deaths_and_hits.md, "Shared battle sparks", issue 2018: "the streak slows by drag
without falling or bouncing"). A straight velocity plus drag is a straight path, so the
drawn shape is a straight line by construction. Three things then make it read cheap:

1. Every spark has the same shape language: same taper, same head to tail ratio, same
   cooling into the faction tint. At camera 170, where most ships are 60 to 200 px long
   (FINDINGS R157 finding 4), a dozen identical white lines is a fan of rulers, not a spray.
2. Nothing breaks the line: no flicker over life, no spin, no tumble, no breakup, no
   variation in width along the path. Real hot fragments flicker as they spin and cool,
   and their paths curve.
3. The streak is the only matter in the air. The explosion body behind it is the old
   smoke puff: Fable audit pass 2 (FINDINGS R157 finding 1) measured it as a 64-cell smoke
   sim filling about a fifth of its cell, the pale square, pale blob and beige ball. A
   straight white line over a pale blob is the whole complaint in one frame.

The fix is therefore not "better streaks". It is: give the eye curved paths, mixed shapes,
flicker, and real matter, and keep the streak only for the few fast fragments where a
line is honest.

## Finding 1. The single biggest change: curved trails with turbulence, flicker and mixed shapes

What Ryan would see: a torpedo hit throws a fan of fragments that arc, tumble and wink
out one by one instead of a fan of white rulers. Some are short fat streaks, some are
glinting points, some are spinning plates catching the flash. No two paths are parallel.

How it is built in Godot 4.x: GPUParticles3D with trails turned on (trail_enabled). A
trail records the particle's past positions, so the drawn line follows the actual path.
Feed the path curvature with ParticleProcessMaterial turbulence plus a small orbit
velocity and per-particle random initial velocity in a cone, not a disc. Add flicker by
driving emission intensity with a per-particle random phase over life (a shader TIME
noise, or the particle COLOR_RAMP with a noisy alpha). Mix three shapes in one system:
short streaks (the existing streak pool, kept for the fastest fragments only), points
(glints, no trail, high peak, short life), and instanced mesh plates (MultiMeshInstance3D,
irregular triangles with a metal material and an emissive ramp that cools). The repo
already has the pieces: the streak pool and the pixel floors wpx/lpx (fx.gd:958 to 959)
keep a streak readable at camera 170, and the hit-shard work in issue 538 already gives
thrown plates an 8 px nominal size floor at camera 170 with irregular mesh and tumble.

Cost on the RTX 5080: estimate, measure on the PC. A few hundred trail particles plus a
few dozen instanced plates is vertex work, not fill work: roughly 0.1 to 0.3 ms at 1080p,
0.2 to 0.5 ms at 4K, because the cost is the trail history buffer and the draw calls,
not screen area. Trails cost more than the analytic streak (history per particle), but
the counts here are small. The risk is a trail buffer sized for the worst case; cap
trail length and particle count per event, and let the flash budget, not the particle
count, be the limiter.

Fit to section 11: the blast row of the 11.3 cause table ("sparks, shrapnel"), the 11.4
"pieces still dying" beat (cut conduits spark), and 11.8 directly. It is the R473 fix.

## Finding 2. The explosion body needs a baked turbulent core, not a bigger smoke puff

What Ryan would see: a cruiser death opens with a hard white flash, then a hot core that
is visibly turbulent, fire seen through thin gas for at most 0.70 s, then gas alone
thinning and drifting, then cooling coals. Nothing in it is a round expanding ball.

How it is built: bake the core offline in Blender as a flipbook (EmberGen or Mantaflow
style sim, rendered to an 8 by 8 atlas, 64 frames) and play it on a camera-facing quad
with a shader that steps frames by TIME. The bake is where the turbulence lives: the
sim gives ragged edges, rolling structure and a bright core that the game never has to
compute. This is the route Ryan already picked: route B with flash plus hot core (R170,
effects.md section 1), and the rebake job is issue 365. The audit's hybrid price
(FINDINGS R160 item c) is the honest comparison: a grid of about 128 for the smoke body
plus authored hot cores, colour ramps and spark overlays, more source shapes and seeds
per event, beside the 256 rebake, with bake time measured, before either is built. One
atlas per death kind is not needed; one hot-core atlas plus per-faction colour ramps
covers blast, cut, flay and big, with melt using its own corroded look and no fire
(R398). The gas shell around the core should be a thin expanding shell with a broken,
tapered edge, not a filled ball (deaths_and_hits.md already says smoke is "a ragged
sheet stretched along its outward velocity, with a tapered, broken edge and slow
thinning, not a round expanding puff").

Cost on the RTX 5080: estimate, measure on the PC. One to three large quads per death,
each maybe 200 to 300 px across at camera 170. Fill rate is the cost: roughly 0.2 to
0.5 ms at 1080p per large quad with overdraw, 0.8 to 2.0 ms at 4K, because the same quad
covers four times the pixels. That is why the count matters: cap simultaneous big bodies
(three big flashes a second already caps the flashes, R193; cap the bodies the same
way), keep the quad tight to the ship, and fade the body fast so big quads are short
lived. Bake cost on the PC is a one-off per atlas: minutes per sim in Blender, not a
frame cost, and the atlas is reused for every death of that kind.

Fit to section 11: the 11.3 cause table body column for every row, 11.4 secondaries, and
11.6 Wave 5 (the death and debris pass). The proof slice in 11.6 should carry one baked
core atlas, so the video comparison is baked core beside today's puff.

## Finding 3. Vacuum explosions need a thin gas shell and venting jets, not a fireball

What Ryan would see: a death in space flashes and snuffs out (R88), then a thin shell of
gas races outward and thins to nothing, and jets of gas vent from the breach anchors for
seconds. There is no rising fireball, no mushroom, no smoke column. That absence is what
reads as space.

How it is built: an expanding ring or shell mesh with a soft, noisy edge and a fast
alpha falloff, plus GPUParticles cone jets from the breach anchors with high spread,
turbulence and long life (5 to 9 s for gas and dust, per the issue 538 tuning ranges).
The shell is the shock ring the eye expects from film, but it is gas and dust, not fire.
The jets already have a home: deaths_and_hits.md rule 4, "it starts on the ship", and
the breach anchors the plan exports in 11.2. The Expanse is the reference here: venting
gas and brief flashes, hulls that tear and vent, no rolling fire. The contrast to avoid
is naval: a World of Warships magazine detonation throws a tall smoke column that reads
as fire on Earth, which is exactly the wrong shape for vacuum.

Cost on the RTX 5080: estimate, measure on the PC. A shell mesh is one draw call with a
transparent material: roughly 0.05 to 0.15 ms at 1080p, 0.2 to 0.6 ms at 4K, mostly fill
on the ring's pixels. Vent jets are cheap particles with long life but low count:
roughly 0.05 to 0.1 ms at either resolution. The long life is free because the counts
are low and the quads are small.

Fit to section 11: 11.3 rows blast, big and flay ("thin gas jets", "exit spray"), 11.4
"pieces still dying" (air vents from open rooms), and the R88 rule that flame flashes
and snuffs out. The shell also gives the "shock ring" the issue brief asks for without
breaking R88, because the ring is gas, not flame.

## Finding 4. Mesh debris with spin, cooling glow and mass is what makes a death feel heavy

What Ryan would see: after the flash, real pieces of the ship tumble away: torn plates,
rib ends, deck fragments, each spinning at its own rate, glowing hot on the torn face
and cooling to a dark scar over about 3 s. The pieces are the ship, not confetti.

How it is built: instanced irregular mesh fragments (MultiMeshInstance3D) spawned from
the same joint faces section 11.2 exports, with per-instance rotation, velocity and an
emissive ramp keyed to a cooling temperature. This is already the plan's direction: 11.5
says debris-hex scraps are cut from the same kit joint faces and bites, and 11.2 item 4
gives joint faces torn, molten, corroded and frozen looks from one shader value. The
new part for this leg is the spin and the cooling light: give each fragment an angular
velocity and let its torn face glow fade on the same 3 s cooling window the 2337 cut
faces use (heat peak 0.55, cool power 3.0, fx_death.gd per the Neon re-review). The
existing hit-shard floor (8 px at camera 170) keeps fragments readable at the battle
camera; death shards keep their existing size and cooling per the issue 538 notes.

Cost on the RTX 5080: estimate, measure on the PC. Instanced mesh is the cheapest
matter in the list: a few dozen instances in one draw call, roughly 0.05 to 0.2 ms at
1080p and 0.1 to 0.3 ms at 4K. The cost driver is the emissive pass on the torn faces,
which is small. The real cost is memory and authoring: the fragments come from the kit,
so no new bake, but the joint export in 11.2 has to exist first.

Fit to section 11: 11.2 items 3 and 4 (joints and joint faces), 11.4 weight (spin and
push from each piece's mass, inside R393), 11.5 debris, and the R186 ruling that wrecks
are blown apart, never sliced. Mesh debris is the anti-slice: irregular pieces cannot
read as a clean cut.

## Finding 5. Glowing cuts, scorch and breach need light that lives on the hull, not a sprite

What Ryan would see: a lance kill leaves a cut line that glows for about 3 s, then a
dark scar. A torpedo leaves a wound that glows and cools over about 4 s, then a dark
crater that stays. A ship that has been in a fight looks like it. The glow is on the
plating, in the faction's own death colours, and it cools in place.

How it is built: keep the existing wound system (Wounds V2, hot spots cooling over 1.5
to 4 s by weapon, up to 24 marks with 8 per section, deaths_and_hits.md "The hits,
upgraded") and extend it with two things. First, cavity lights: one or two pooled lights
per wounded ship inside open breach mouths (the cohesive damage plan, R402/R416, already
specifies this: ship-local triplanar PBR inside open mouths, 1 to 2 pooled hole lights
per wounded ship). Second, scorch as decals: Godot Decal nodes are cheap, static, and
stick to the hull, which is what a scorch mark is. The wound mark work in issue 1235
already proved the floor: a first hit on a healthy section leaves at least 70 percent
of the mark it leaves on a broken one, so early damage reads.

Cost on the RTX 5080: estimate, measure on the PC. Wound marks are shader work on the
hull itself: roughly 0.1 to 0.3 ms at 1080p, 0.3 to 0.8 ms at 4K for a heavily wounded
ship, driven by the mark count. One or two pooled lights per wounded ship is the cost
to watch: each real-time light with shadows is expensive, so the hole lights must be
shadowless and pooled, and the count capped per frame. Decals are near free: one draw
call per decal, no light cost.

Fit to section 11: 11.2 items 1 and 2 (room boxes and pre-labelled joints, so a wound
knows what is inside each piece), 11.3 cut row (hot glow about 3 s in the victim's own
death colours, then dark scar), 11.4 "pieces still dying" (lights flicker out, air
vents), and the 11.3 colour rule (the weapon changes shape and timing, never paints a
faction's Never colour).

## Finding 6. What not to build, and why

- No rolling fire. R88 and R193 (3) are owner rulings: flame flashes and snuffs out in
  0.70 s, hot core at full heat at most 0.25 s. The Fable auditor wanted a second of
  rolling fire; Ryan ruled against it (FINDINGS R158). Any technique whose look needs
  a long burn is out, however good it looks in a showreel.
- No volumetric fog for explosions. Godot 4.x has volumetric fog and FogVolume, but a
  full-screen fog pass is the most expensive item on this list (order of 1 to 3 ms at
  4K, estimate) and it fogs everything, not just the blast. Use billboard shells and
  particles instead. Fog stays for nebula and storm hexes, where it is the subject.
- No built-in motion blur. Godot 4.x has no built-in motion blur post effect, so the
  brief's "motion blur" cannot be bought from the engine. The streak and the trail are
  the motion cue. Do not budget for a motion blur pass, and do not let a leg claim one
  exists.
- No new smoke ball. The 64-cell sim body is the thing being replaced (R157 finding 1).
  Any technique that ends in a round expanding puff fails the bar even if it is bigger.
- No faction colour leaks. The 11.3 colour rule plus the Never lists: no blue on
  Sunward or Eclipse, no ember or molten metal on Chorus (seared tissue) or
  Glasswrights, no fire or vapour on melt deaths (R398), no orange on Directorate,
  no green on Eclipse, no smoke on Glasswrights, no metal on Chorus. A technique that
  cannot be recoloured per faction is not shippable here.

## Finding 7. Scale from camera 170 down to 26 is a tuning order, not a new technique

The game is played at camera 170; camera 26 is a bonus (effects.md section 5 trap:
"an effect that is lovely at camera 26 and a smudge at 170 has failed"). At 170 a ship
is 60 to 200 px long, so a spark streak needs a pixel floor to read at all (the repo
already has wpx/lpx floors, fx.gd:958) and a death flash is 302 px for 0.20 s
(deaths_and_hits.md cruiser row). At 26 the same effect is about 6.5 times larger on
screen, so flicker, plate tumble and gas structure that are invisible at 170 become
visible, and a streak that is fine at 170 can read as a thick bar at 26. Tune in this
order: 170 first for size, count and flash budget; 60 for the mid read; 26 last for
detail, checking the trail mask stays thin and tapered (deaths_and_hits.md, "Shared
battle sparks"). The look bench already captures all three cameras; the proof slice in
11.6 should record all three for every technique, with 170 first on the sheet.

Cost note: the 4K column in the ranked list below is driven by fill rate, so the
techniques that cost most at 4K are the ones that cover the most screen: the baked core
quad and the gas shell. The techniques that cost least at 4K are the ones that are
vertex work: trails, points and instanced mesh. That ordering is the point: the bar is
met mostly with cheap vertex matter, and the expensive fill is spent on one short-lived
core per death.

## Ranked list of techniques

Ranked by how much each moves today's effects toward Ryan's bar, cheapest proof first.
Costs are estimates on the RTX 5080, to be measured on the PC in the 11.6 proof slice;
they are not measured numbers. Flash cost is separate: only the flash counts against
the three big flashes a second (R193), sparks, debris, gas and embers do not.

1. Curved trails with turbulence, flicker and mixed shapes (Finding 1). What Ryan
   sees: no more straight lines. Cost: about 0.1 to 0.3 ms at 1080p, 0.2 to 0.5 ms at
   4K per event. Fits section 11: 11.3 blast row, 11.4 cut conduits, 11.8 directly.
2. Baked turbulent hot-core flipbook (Finding 2). What Ryan sees: a death with a real
   turbulent heart instead of a pale blob. Cost: about 0.2 to 0.5 ms at 1080p, 0.8 to
   2.0 ms at 4K per large quad, plus a one-off Blender bake per atlas. Fits section
   11: 11.3 body column, 11.6 Wave 5.
3. Instanced mesh debris with spin and cooling glow (Finding 4). What Ryan sees: the
   ship comes apart as matter. Cost: about 0.05 to 0.2 ms at 1080p, 0.1 to 0.3 ms at
   4K. Fits section 11: 11.2 joints and faces, 11.4 weight, 11.5 debris, R186.
4. Thin gas shell plus venting jets (Finding 3). What Ryan sees: space, not Earth.
   Cost: shell about 0.05 to 0.15 ms at 1080p, 0.2 to 0.6 ms at 4K; jets about 0.05
   to 0.1 ms at either resolution. Fits section 11: 11.3 blast, big and flay rows,
   11.4 venting, R88.
5. Cavity lights plus decal scorch on wounds (Finding 5). What Ryan sees: damage that
   lives on the hull and cools in place. Cost: marks about 0.1 to 0.3 ms at 1080p,
   0.3 to 0.8 ms at 4K per heavily wounded ship; pooled shadowless hole lights,
   capped per frame; decals near free. Fits section 11: 11.2 room boxes and labels,
   11.3 cut row, 11.4 pieces still dying.
6. Shock ring as a gas shell (part of Finding 3, listed separately because the brief
   asks for it). What Ryan sees: one thin bright ring racing out from the kill, then
   gone. Cost: same as the shell in item 4. Fits section 11: 11.3 big row, 11.4
   secondaries. Note: the ring is gas and dust, never a fire ring, per R88.
7. Embers and cooling coals field (a longer-lived, dimmer version of Finding 1's
   points). What Ryan sees: the wreck keeps glowing in dots for seconds after the
   flash, then dark scars. Cost: about 0.05 to 0.1 ms at either resolution. Fits
   section 11: 11.4 pieces still dying, 11.7 glowing torn edges cooling over turns.
8. Volumetric fog for the blast volume. Not recommended. What Ryan would see: a
   soft lit volume, but at 1 to 3 ms at 4K (estimate) and fogging everything behind
   it. Fits section 11 poorly: it is a scene effect, not a per-death effect. Keep fog
   for nebulae and storms.

## Reference clips and stills

Public references only, described in words. Links were not verified by this leg; the
chair should attach verified public links before the file goes to Ryan. Do not use a
link this leg gives without checking it opens to the named clip.

1. The Expanse, season 1 episode 4 "CQB", the Donnager battle. PDC fire, hull
   breaches venting gas, torpedo impacts that flash and vent rather than bloom into
   fireballs. The bar for vacuum: brief flash, then gas and debris. Find it as the
   Donnager battle clip on the show's official channel.
2. Battlestar Galactica (2004), the miniseries and "33". Flak bursts as brief
   starbursts, capital explosions that are a flash and a debris field, and the sound
   design going quiet in space. The bar for restraint: a big death that is mostly
   light and matter, not a long burn.
3. Gravity (2013), the debris-field sequence. Tumbling fragments with glinting metal,
   no sound in vacuum, pieces spinning at different rates. The bar for debris: spin
   and glint sell the mass, not the count.
4. Star Wars: A New Hope, the Death Star explosion. A hard flash, an expanding ring
   and a debris field. The bar for the shock ring: one thin ring, then gone. Note the
   cheat: the film's fireball lingers longer than R88 allows, so take the ring and
   the debris, not the burn time.
5. Interstellar (2014), the Endurance explosion and spin. A brief explosion, then the
   station tumbling with debris, the fire snuffing out. The bar for weight: the
   wreck keeps moving with mass after the flash is gone.
6. EVE Online, capital ship explosion footage (official trailers and player battle
   recordings). Big deaths with a flash, a debris field and a lingering wreck. The
   bar for scale: a capital death fills the frame with matter, not with one cloud.
7. Homeworld 3 gameplay, capital ship deaths. Debris, shockwaves and drifting
   wreckage in a 3D space battle at a pulled-back camera. The bar for the battle
   camera: effects that read at a distance, where the player actually sits.
8. World of Warships, magazine detonation footage. The contrast case: a tall smoke
   column and a long burn. What space is not. Include it so the line is visible.

## The top 3 changes, in order

1. Kill the straight line at the source: curved GPUParticles trails with turbulence,
   flicker and mixed shapes (glints, short streaks, spinning plates) for every thrown
   spark. This is the R473 fix itself, it is vertex-cheap, and it changes every hit
   and death at once because they share the spark pool.
2. Give deaths a baked turbulent core: one EmberGen or Mantaflow style flipbook atlas
   for the hot core, played under the R88 flame cap, with a thin gas shell around it.
   This replaces the pale smoke-puff body the audit measured, which is the other half
   of the complaint.
3. Make deaths leave matter: instanced mesh debris from the section 11 joint faces,
   spinning, glowing hot on the torn face and cooling to a dark scar, plus venting
   jets from the breach anchors. This is what makes a death feel heavy after the flash
   is gone, and it is the piece the other two do not supply.

## Answers to the brief's six items

1. Sparks and hot debris that never read as straight lines: Finding 1 and Finding 4.
   Curved trails, turbulence, flicker, mixed shapes, spinning plates. Scale: tune at
   camera 170 first with the existing wpx/lpx pixel floors, check at 60, detail at 26.
2. Explosions in vacuum: Finding 2 and Finding 3. Flash, hot core, shock ring as a gas
   shell, venting jets, embers, cooling metal. What reads as space is the absence of
   a sustained fireball plus the presence of venting gas and tumbling debris.
3. Hull damage: Finding 5. Glowing cuts, scorch, breach and venting on the hull
   itself, in each faction's own death colours, inside each faction's Never lines.
   Metal: torn faces and ember. Pearl glass: shatter, stored light, no fire, no smoke.
   Flesh and bone: wet strands, bile, no metal. Eclipse violet: peel, violet-white,
   no green, no fire.
4. Godot routes: Findings 1 to 6. GPU particles with trails (sparks, jets, embers);
   flipbook sims baked in Blender (hot core); mesh-based debris (instanced plates);
   decals (scorch); volumetric fog (not recommended for blasts). Frame cost against
   the flash budget: only flashes count, three big ones a second by area (R193);
   the 10 ms frame target is spent mostly on fill at 4K, so the ranked list spends
   vertex-cheap matter and one short-lived core quad per death. Bake cost on the PC
   is minutes per flipbook atlas, one-off.
5. Reference clips and stills: the eight entries above, links to be verified by the
   chair.
6. Top 3 changes: the three items directly above.

## Not checked

- The board/review_1129/2346 sheets themselves (not on main; see the head note).
  The pre-break spark read is taken from R473 and the Neon reviews, not from pixels.
- No GPU measurement was run. Every millisecond figure in this leg is an estimate,
  labelled as such, to be measured on Ryan's PC in the 11.6 proof slice. No frame
  time, bake time or VRAM figure here is a measurement.
- The exact Godot 4.7 availability of every named feature (trails, turbulence,
  FogVolume) was not checked against the 4.7 release notes; the leg states what Godot
  4.x provides and what the repo already uses. A leg that needs a 4.7-only feature
  should cite the release note.
- Public links for the reference clips were not verified; the chair should check each
  one opens to the named clip before delivery.
- The external legs have not run. This leg is blind Rey only.
