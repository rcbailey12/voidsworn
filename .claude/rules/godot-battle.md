---
paths:
  - "godot/{scenes/battle,rules,fx,world,render,bench,audio,music}/**"
  - "docs/playbooks/{effects,deaths_and_hits,scale,sound}.md"
---

Read the [effects playbook](../../docs/playbooks/effects.md) for battle effects and the [sound playbook](../../docs/playbooks/sound.md) for audio.

## 6. Battle look

6.1 **Judge everything at the battle camera (camera 170, the radius Ryan plays at) at true pixel size, before any close-up.**
Why: review sheets were made closer than the camera can go (R157); Ryan plays at the standard radius and zooms in for effects
(R123). Set: Board (R157, R160); camera harness Ryan (R123c). Ids: R157a, program-02, skill-sv-01.

6.2 **Comfort is protected for everyone.** At most three big flashes a second, "big" by the W3C guideline's combined area in a
10 degree window, worked from a stated screen (default 32 inch at 24 inches); a reduce flashing option that keeps sizes and
softens the rise and fall. Tune inside the counter; never quote a strictness figure without doing the arithmetic. Why: WCAG
2.3.1 photosensitivity; Ryan: "Count by area" (R193). Set: Ryan (R187, R193); Board (R187b). Ids: R49d, R187b, uispec-04,
plan-08.

6.3 **Every explosion is route B: flash plus hot core.** Why: Ryan: "Far right in both for sure." (R170). Set: Ryan, Nov 10.

6.4 **Flame flashes and snuffs out: no flame over 0.70 s, no hot core at full heat over 0.25 s; this cap is for flame only.**
Sparks, debris, gas and cooling embers live longer, so hits throw things and leave marks. Why: fire looked wrong for space and
deaths felt sudden (R88); the cap had been applied to everything, so nothing was thrown (R193: "Flame only"). Set: Ryan (R88,
R158, R193). Ids: R88b, R158a, effects-03, deaths-02.

6.5 **Wrecks look blown apart, never sliced**: uneven pieces, no straight line across the hull, a missing bite where the core
went, ragged scorched rims, fragments between. A lance kill may stay cleaner along the beam. Why: "It's like straight lines and
even halves. It doesn't feel like an explosion or major hit happened." (R186). Set: Ryan, Nov 11. Ids: R186, deaths-05,
deaths-09, deaths-11.

6.6 **The kill moment holds and slows on cruiser, capital and flagship kills** (the camera stays through the core flash, a
short skippable slow beat). Why: "just do big ships and flagship for slow mo" (R73); "Hold and slow" (R193). Set: Ryan (R73,
R193); replaces the Board's R123 "the camera is never taken for a capital death". Ids: R73a, R123a, deaths-04, uispec-05.

6.7 **Effects start on the ship** (a hard point, a breach anchor or the hit surface), never at a box corner or in empty space.
Why: "random thrusters or smoke popped up away from the ship itself? it looks all wrong" (R150). Set: Ryan (R150); method
Board (R153). Built: the attach point service in godot/fx/fx_hull.gd (authored point, else surface ray, else skipped and
counted), checked by godot/fx/test/attach_check.gd (issue 370). Ids: R150b, R153, effects-05.

6.8 **Hits are weighty and readable at the battle camera**: mass-scaled shudder and kicks corrected by thrusters, damage on the
hull itself with per-weapon marks, wounds that cool to scars, thrown matter big enough to read at camera 170; light on
neighbouring hulls stays faint until the counter measures lit area. Why: "a simple cartoonish push back. It doesn't feel
weighty, cinematic or accurate." (R50); "it's just an orange shape with weird smoke, the actual underlying ship looks the same"
(R39); "Merge, then push harder" (R208). Set: Ryan (R39, R43, R50, R208). Ids: R39, R43, R50a, R208.

6.9 **No flat lines for fire or hits**: weapon fire and hits are baked sims (flipbooks); every damage and explosion effect is
held to a high-quality bar, never random straight-line sparks, judged on video. Why: "It looks so simple and like Microsoft
paint." (R146); "I just want high quality effects around damage and explosions, not random straight line sparks." (R473,
which replaces R146's spark shape). Set: Ryan, Nov 9; Nov 29. Ids: R146, R90a, R473.

6.10 **A bigger ship dies longer, not just larger; each faction breaks its own way; the flash core stays near white so a death
always reads as a death.** Why: every faction died the same faint puff (deaths_and_hits.md). Set: Board, Nov 11, from Muse's
staging table; the sizes and times are tuning values (0.4). Ids: deaths-03, deaths-10. Detail:
docs/playbooks/deaths_and_hits.md. R367 (Ryan, Nov 20 2026, decision card: "Full faction deaths"): each metal faction dies in its
own colours and break as deaths_and_hits.md "How each faction dies" describes, replacing the shared orange fire; the colours
come from faction_looks.json, the one faction colour file (Eclipse violet-white and white-gold, not green). Built for the
Glasswrights and Eclipse in issue 1399; the Crusade (drumbeat), Hegemony (arc) and Hullbreakers (patch) are also built, all
five metal deaths in faction_looks.json.

6.11 **Shields in space keep their faction colours; at rest the shield is clear; a hit lights only the struck side, and
the break runs toward the killing blow** (R554, Ryan Dec 6 2026: a smoothed cage further out than the fitted shell, each
faction with its own break; replaces Rim and Gap). SUPERSEDED by R554: "at rest, Rim and Gap: a faint rim in the faction
edge colour on live sides, a dark gap where a side is open, nothing else" (R246, Nov 14). Why: his Oct 24 ruling (the cyan-only rule retired) and his
Rim and Gap pick with Muse (R246). Set: Ryan (R3, R246). SUPERSEDED, kept so nobody follows it: "at rest invisible, a faint edge
glow on zoom, hover or a recent hit" (R163, ended by R246). Ids: R3a, R163a, R246, effects-04.

6.12 **Effects may spend the RTX 5080's headroom inside the scene gate, with a lower setting kept.** Set: Ryan (R88c). See
3.9. Cinema Wave A (issue 4125, Refs #3978) ships battle-only sky `space_gain = 0.65` (visible pass only, cubemap IBL and
campaign map untouched), camera-distance front fill (`0.080` at cam 170 down to `0.035` at cam 26, Eclipse #362 rim/ambient
floor untouched), `key_spec = 1.0` (Arm D, Ryan approved Dec 19 2026) with Meridian metallic F0 lift baked into default Wave A,
halved `fr_lobe`, asteroid specular compensation and screen-space roughness limiter AA, R554 default-on post-FX (`LUT`, `DOF`,
`SSR`, `SHOCKWAVE`), half-res SSIL (`180/420` fade, SSAO `1.0 -> 0.75`, hot-fracture ramp on `max`, always on under the
separate `cinema: bool` flag with 512 sky radiance, far-only zoom DOF and close Meridian SSR), a metallic temper ring around
wounds, and lit debris (`FRONT_LAYER` + source rim layer, skipping Glasswrights).

6.13 **Plasma is light blue.** Why: his call on the damage marks reference (R46). Set: Ryan, Oct 26. Ids: R46a, lore-04.

6.14 **On authored-interior hulls, heavy hits and mid-battle section damage (starting around Stage 2, ~55% section HP) open real 3D armor cutouts into the ship's built interiors; light grazes and healthy armor take surface marks only; legacy hollow hulls keep the 20 percent section HP guard.** Every cutout is geometry-checked against the hull mesh (so nothing floats off-ship or cuts into empty space on thin rings), dresses its open breach mouth in faction-specific 3D detail (snapped I-beams and sparking conduits on metal hulls, snapped bone ribs and wet tendons on Chorus, jagged crystal shards on Glasswrights, sheared obsidian trusses and violet buses on Eclipse), shades and lights its exposed authored decks, frames, organs or light cores with faction triplanar PBR, cavity AO and pooled cavity lights, ties visible damage to real lost capabilities (exact disabled weapon slots, tiered engine nozzle loss, shield generator burnout), and hands those same faction interiors seamlessly into ship destruction (issue 1741, companion Blender Interior Kit V2 issue 1743, `contrib/opus/plans/cohesive_damage_v2.md`). Why: the Nov 1 20 percent cap existed only because old shells "looked like hollow cardboard"; keeping it hid the authored interiors built under R209 and R215, while flat 2D paint-overs looked like floating portals ("hit damage isn't even close... there's a reason we did the interior work on the ships", Ryan Nov 22). Set: Ryan (R80, R216, updated by R416).

6.15 **Section damage tint may show on small ships if it reads at camera 170**; the hits pass tries it by eye on frigates (the
old ban had no reason and is retired). Set: Ryan (R80, retired R216).

6.16 **Spend death effect cost where the eye is (the tell, the break, the core flash); long cooling stays cheap.** 2 s and 14 s
are starting values. Why: deaths now run 3.5 to over 10 seconds in three beats (R186, R193). Set: Ryan (R90, R216).

6.17 **Turret guns turn to face their target when they fire; fixed side guns (casemates, flank batteries) stay fixed.**
A turret traverses smoothly (never snaps, RULEBOOK 7.1), within its arc, and returns to rest; the gun's muzzle and its effects
start at the turned barrel. Why: today every gun is a fixed mesh (no aim code in godot/render/ship_view.gd or
godot/fx/fx_weapons.gd); turning turrets make a fight read and suit the detailed guns now being built (R217). Set: Ryan, Nov 11
(R219: "I agree with your design on turrets"). A turret may turn aft only to follow a target its rules arc lets it hit
there; at rest no gun ever points backward (4.2). Set: Ryan, Nov 12 (R222: "yes agree on your turret facing rule"). Built (issue 560): a turret is its own node in the ship's glb
(docs/ship_pipeline/HARDPOINTS.md "Turrets"; the kit marks it, tools/blender/kits/README.md); the attach point service in
godot/fx/fx_hull.gd turns it, checked by godot/render/test/turret_check.gd. Hulls exported before it keep fixed guns.

6.18 **Show one shield pool and separate hull sections in battle ship state. Never show four shield facings.** Hull sections
show where damage landed. Shield coverage may shape the effect in space (6.11), but it is not four shield pools or readouts.
Why: Ryan wanted clearer ship state without bringing back shield facings. Set: Ryan, Nov 24 (R450), "specifically don't go
back to the shield facing stuff".

6.19 **Hold Relay stands strictly centred beneath the gold hex with a vertical signal column, overhead capture crown and warm local bounce light.**
Reuses the existing Navy relay beacon `O3_11` standing upright (`+Y`) directly at `(h.x, y, h.z)` with `BEACON_TOP = -4.0`
(safely below every warship keel at `y = 0`, zero hull clipping, zero altitude lift, excluded from solid and rest-pose
obstacle inventories). A depth-softened vertical amber-gold collimated signal column (`y = -4.0` to `+13.5`) rises through
the hex centre into a rotating overhead segmented capture crown (`y = +13.2` to `+15.8`, clear of `WING = 10` strike craft,
steady under Reduce Motion, zero collision box) reflecting Neutral (warm gold `#ffc759`), Player-held (bright mint-gold),
Enemy-held (violet-amber) and Contested (slow WCAG 2.3.1 compliant breathing pulse, 6.2) state, paired with one unshadowed
low-range warm amber-gold `OmniLight3D` (`range ~20`, `y = -2.5`) lighting the dish and occupying hulls without brightening
neighbouring hexes (6.8). Supersedes issue 1536 (`BEACON_TOP := -0.6` and the `home_eye` perspective offset hack retire).
Why: Playtest 7 note #023 showed the old sub-grid perspective offset slid the relay off-centre and hid it under the board.
Set: Ryan, Dec 21 2026 (R591, Pick M2A, issue 4266). Code: `godot/render/board.gd`; check:
`godot/world/test/relay_atmosphere_4266_check.gd`.

6.9a **Authored, not code-drawn.** Every effect in space (weapon fire, trails, hits, deaths, shields, engines, debris,
wreck and station dressing) is built from authored assets: Blender meshes and textures, baked sims or flipbooks, on the
layered effects path, made by per-layer and per-detail agents. Plain code shapes (untextured spheres, quads or particles
with no authored texture, flipbook or mesh) retire from what the player sees. Code stays for board and interface drawing
(hexes, lines, rings, plates, text) and for moving, timing and placing authored layers. Sounds follow 8.5a. Why: "it's
literally just a green ball/blob with no detail, texture, anything. it all goes back to what we're seeing with effects where
it's code-based" and "we need to remove most of the code-generated visuals and sounds. it's so distinct compared to blender
and elevenlabs sound." Set: Ryan, Nov 30 2026 (R492).

6.9b **One weight scale sets how big a weapon looks and sounds.** Each weapon's weight comes from its type, damage and role
in the Godot weapon data, and each hit's from its severity (graze, solid, heavy, kill). One shared table turns that weight
into the effect's size, layer count, flash and debris and the cue's loudness, low end and tail, so a heavy hitter lands
bigger and heavier and a light gun stays quieter but audible. Variation across takes stays (8.4). Why: "all at one loudness
sounds odd ... corona arc should be bigger, punchier, heavier weapon effects and VFX because it does a ton of damage. a
smaller lance might be a bit quieter(though still audible), less effects, etc. everything should be consistent and cohesive
together while also scaling based on how they belong and act in game." Set: Ryan, Nov 30 2026 (R493).

## 7. Movement

7.1 **Movement is never sudden, jerky or stop-start, and feels like space**: thrusters fire wherever a ship would need them
(braking, turning, stopping a turn, sliding). Why: "I don't want things to look jerky and the smooth call was because movement
was very stop/start and sudden. Thrusters should be involved when it makes sense on braking and turns." (R189). Set: Ryan,
Nov 11. Replaces the letter of R76 ("thruster puffs only on turns, no side-to-side shuffle"). Ids: R76a, R189a, movespec-01.

7.2 **The main engine does the travelling.** A one-hex sidestep or back-off may slide on thrusters; a longer run turns its nose
onto the course and burns the main engine; anything flown on thrusters alone is visibly slower and gentler. Why: "for one tile
over, it tracks but not when they're going like 3-10 tiles down just almost skating on thrusters" (R195). Set: Ryan, Nov 11.

7.3 **One ship moves at a time, at a weighty pace (about twice as slow as Nov 1); longer enemy turns are accepted; cinematic is
the default with a brisk option.** Why: "I don't want to sacrifice the feel of the game/space/the ships." (R50). Set: Ryan
(R50, R64); option Board (R50d). Ids: R50b, R50d, R64a, movespec-06.

7.4 **Movement playback never changes rules results.** A LOOK change keeps the route, end hex and facing; a RULE change (route
or facing) needs Ryan's own ruling and touches the Godot rules (R405). Why: R188's frame for the audit. Set: Board, Nov 11 (R188).
R466: When cost and turn count tie, prefer fewer allied ship hexes, then gentler course bends (60 degrees scores 1, 120 scores 4, 180 scores 9), then hex centres closer to the direct line. The chosen route sets the preview and flight only. Rules such as evasion still count the shortest equal-cost route to that end state.

7.5 **Bank only while flying a curved leg.** Frigates and destroyers bank 6 to 14 degrees, cruisers 4 to 6, and capitals
stay level (R554). Gentle bends are flown as one curve with no stop at the corner, the thrusters pushing the stern round,
over the same hexes with the same end facing and result; sharp reversals still pivot (R554, Ryan Dec 6 2026). A pivot,
slide or straight run does not bank. Reduce motion removes bank and nod. Why: Ryan called the old
stop-and-turn movement "very jerky, like a tetris game of up 3, over 1." Set: Ryan and Board, Nov 29 (R466, issue 2335),
replacing the Nov 11 no-roll rule (movespec-04).

7.6 **Flip and burn stays off for now, to be looked at again now that braking jets are on screen.** Why: left alone on the
Board's advice (R193). Set: Ryan (R64, R193). Ids: R64c, feel-02.

7.7 **Every number in contrib/opus/briefs/movement_spec.md is a tuning value chosen by eye from motion strips.** Set: Board
(R189's rewrite). Ids: R131a, R131b, movespec-02, movespec-03, movespec-05, movespec-07.

7.8 **Strike craft move like small agile craft (quick turns, short burns), still never jerky.** Why: small craft should feel
quick, inside 7.1 (R189, R195). Set: Ryan (R55, R216).

7.9 **Firing ends a non-Glasswright ship's movement for that activation: no move, turn in place or ram after it fires.**
Glasswright ships keep their post-fire move budget, and a turn after firing spends it. A shot that gets a damage bonus for
holding still (Stationary Volley, Locked Fire Table) leaves at most 1 hex of it (Set: Board, Dec 25 2026, Refs #4572).
Admiral tree skills that hand out
movement after firing (Fleet Elsewhere, The Wall Moves) add to that same budget. A free turn granted by an admiral tree skill
(Cut and Turn, Fleet Elsewhere, Trophy Standard) still turns a ship after firing; that skill is the exception it grants (Set:
Ryan, Nov 22, R397). Why:
Ryan, "Agree no" (issue 1560 item 14) and "Yes agree on skills". Set: Ryan, Nov 22 (R396, R397). Code: `canRotate` and
`ramInfo` in `godot/rules/rules.gd`.

7.10 **The battle has depth, the rules stay flat.** Every warship holds one calm battle plane (`y = 0`). Strike craft
patrol above it at `WING` (godot/render/altitude_band.gd). Parked or in flight, a hull leaves the plane only to keep
its fitted box from clipping another hull or a rock. It takes the least height needed to clear on the chosen side.
The fleet favours going over on a tie so hulls stay above the move overlays. No live hull sinks below the battle plane (y = 0); a crossed enemy is routed over its top instead (issue 4137).
Flight eases smoothly between contacts. The preview and the ship share one clock that limits vertical speed.
The nose tips gently into a climb or dive. Reduce motion removes this trim. At rest in battle, ships drift slightly
sideways and yaw without any vertical bob. Why: Ryan said the ships going up and down felt random in space.
Set: Ryan, Dec 15 2026 playtest, option 2A (issue 4025), replacing per-ship height scatter.

A faint drop-line in the footprint's colour (a line style role, render/line_style.gd) runs from an off-plane hull
or wing to an anchor dot on its hex only while it is hovered, selected or in move planning, never at rest,
so ships never stand on flight pegs
(R554, Ryan Dec 6 2026: hex rings quieter and the starfield dimmer too), and a pointer on a raised hull's or wing's middle picks its own hex. Wings dive
steeply onto their target on an attack pass (a miss flies past beside the hull, never under the board) and climb back
out; under Reduce motion the dive is gentle and neither craft nor warships bank (7.5). Loose rock chips hang
under the battle plane. Torpedoes stay flat between heights (ships.md section 9). Each faction moves
with its own thrust personality (fx/thrust_profile.gd): Sunward lag and chunky white gas, Directorate crisp short
blue-white, Hullbreaker amber overburn with grit, Glasswright prismatic glints, Chorus bioluminescent vent pulses,
Eclipse violet null ripples. A look only: no rules, arcs, clicks or parity change (7.4). Why: Ryan approved the
movement stage 2 scope on Nov 21 2026 (issue 1582); "keep them flat" Nov 23 for torpedoes. Set: Ryan (issue 1582).
On Nov 26 Ryan kept two movement extras (issue 2249): an idle wing with no live target circles its own carrier at the
wing band, on the effect clock and off under Reduce motion. Its hex, orders and attack dive do not change. It circles only
while its hex is next to its carrier's; a wing flown further away draws over its own hex, where it is clicked and shot
(Ryan, Nov 30 2026 playtest: "a purple hex that you can click on and shoot at but the squadrons are still back near their
other ship", issue 2499). A strike craft draws under a quarter of a frigate's length; a wing's travel formation spans under 0.9 of
a frigate (the six-spore Chorus swarm draws its spores smaller to fit); and when it patrols its own hex, its craft stay
within 0.6 of a frigate's length of the hex centre. That patrol reach is not the carrier orbit (godot/render/hull_table.gd
craft_length, wing_span, wing_reach; "the squadrons look a bit too large now"). A ship that
shoots down a craft or munition adds short, capped PD-C puffs near the firing ship, with cold sparks and no fire.

7.10a **Big ships grow less on the board (size curve).** Small ships keep their drawn size; the drawn length grows more
slowly with class, so a cruiser fits its own hex and a battleship about 1.15 hexes, then the top tier (dreadnought,
super-dreadnought, battle-barge, bio-titan, ark, tomb-ark) jumps to 1.65 to 1.85 hexes: each class step draws at least 15
percent bigger and the top tier at least 1.45 battleships, so flagships read powerful and distinct (Ryan, Nov 30 2026:
"they should feel powerful and distinct"; godot/render/test/size_law_check.gd holds the ladder). Ships in
neighbouring hexes turn their overhang away from each other at rest, and a station keeps a clear ring of hexes around
it. One size law for every hull, station, wreck and backlog ship (godot/render/hull_table.gd); height bands (7.10) stay as
a second aid, never the fix. Rules unchanged (7.4). Why: every hull drew at 1.6 times its class length (cruisers longer
than a hex, dreadnoughts about 2.5 hexes), so neighbouring big ships always overlapped: "ships can get cluttered and
smushed together, especially when big capitals or around stations" (Nov 30 playtest); he picked option A, "your pick makes
sense for big ships, let's see how it plays". Set: Ryan, Nov 30 2026 (R491), replacing the Oct 26 SHIP_K 1.6 framing.
Since R497 the top tier covers two hexes in the rules and draws exactly two hexes long (7.10b), above this curve.

7.10b **Top-tier ships take two hexes, and draw exactly that long.** Every dreadnought, super-dreadnought, battle-barge,
bio-titan, ark and tomb-ark, player or enemy, bosses included, covers two hexes in a line along its facing: its stern hex
(its pivot and position) and its bow hex. Moving moves both, and both must be open (the bow may cross a friendly ship
mid-move, never terrain, the board edge or an enemy); turning swings the bow around the stern, and a turn with no room for
the bow is refused with a message, never silently. Distances (range, adjacency, ramming, boarding, auras) run between
nearest hexes; bearings (firing arcs, shield sides, rear hits) between ship centres; a sight line is clear if any hex of
one sees any hex of the other; either hex can be clicked and shot, and a shot hits the ship once. Ships do not block sight
(as before). The bow rams. Deployment, reinforcements, legion rises, skill moves and restored states all place both hexes
(one shared placement fix: same pivot and facing if it fits, else the nearest pivot with the same facing, else any
facing). The hull draws two hexes long (render/hull_table.gd TWO_HEX_LEN) centred on its two hexes; the footprint marker,
selection ring, plan ghost and drop-line use the same footprint. One list (rules.gd TWO_HEX_CLS) and one footprint rule
(footOf, footFits, settleFoot) serve every faction and backlog ship (R490). This changes the rules on purpose (7.4 and 3.1:
saved results regenerate with the changed-battle list). Why: "for the top ships, should we just commit those two being 2
hexes and have size match? that makes those super ships distinct"; "i think we commit to everything now in one pass".
Set: Ryan, Nov 30 2026 (R497, issue 2501), on top of 7.10a's ladder (the top tier now draws a full two hexes).

## 8. Battle sound

8.1 **A battle sounds clean and tactical; never thin and weak, cheesy or arcade-like, harsh or annoying.** No zaps, pews,
rising whooshes or stock explosions; weight in the low and low-mid with a soft top. Why: "The sounds that I've heard from the
game so far are bad" (R163). Set: Ryan (R163, R171). Ids: R171b, program-13, sound-01, sound-03.

8.2 **Weapons stay dry; big moments get weight**: deaths, capital hits and shield breaks get tails, sub-bass, a bed for the
length of the picture, ducking under the core flash and a beat of near-silence after a capital dies. Why: "short and dry" was
built as no tails, so a ten second death had a one second sound (audit item 9); Ryan said "Go, in my order" (R193). Set:
Board's reword, Ryan's go (R187, R193). Id: sound-02.

8.3 **The gun chooses the sound of its hit**, by weapon and by what it struck. Why: one family of hit clips played whatever
fired (audit item 8). Set: Ryan's go (R193); built in issue 506.

8.4 **Variation: a cue heard often never plays the same take twice in a row; four takes is the starting count.** Set: Board
(reworded from "at least four"). Id: sound-04.

8.5 **Free and licensed sources only, with free licensed tracks first. Use brass and tactical percussion in battle.
The map drone is a mastered recording or generated sound file (8.5a, R569).** Why: money and licences (3.8) and Ryan's
picks from Muse's decision pack (R37). Set: Ryan (R37, R40). Ids: R37b, R40a, sound-05.

8.5a **Recorded or generated sound files only; no code-synthesized cues.** Every cue the player hears is a mastered file
(ElevenLabs generations, licensed or free recordings) with its takes (8.4), scaled by the weight table (6.9b); oscillator
or noise cues built in code are replaced and removed. Why: Ryan, Nov 30 2026: "we need to remove most of the code-generated
visuals and sounds. it's so distinct compared to blender and elevenlabs sound." Set: Ryan (R492).

## How a battle ends (rules)

E.1 **In a boss battle, the boss's death wins, even in the same blow that takes your last capital.** A ram that wrecks both
ships, a turn tick that kills both, or braced counter-fire that finishes the boss as your last ship falls all end in a win
(cause "boss"), with escorts still on the board. Escorts fleeing never win a boss battle; only the boss's death does (issue
1885). If the win leaves no player ship, the campaign's pyrrhic path grants one cheap hull before the reward. Code:
`checkEndRules` and `ramUnit` in `godot/rules/rules.gd`; check: `godot/rules/test/boss_mutual_kill_3796_test.gd`. Set: Ryan,
Dec 13 2026 (R579, decision card "Boss kill wins"). Issue 4552 (PR 4560) applied it to every fight. Keep these invariants,
checked by `godot/rules/test/rank4_rules_b1a_test.gd`:

- **One blow, one end check.** A ram that also wrecks the rammer, a counter-fire trade and a spinal shell set `_end_hold`, so
  every death and rise lands before `checkEnd` runs once. In `roundStartBoth` a loss in your ticks waits (`_loss_waits`,
  `_loss_due`) until the enemy's ticks land. A win still counts at once, and nothing burns after an objective ends the battle.
- **Order when both fleets fall.** No enemy left (standing or due to rise), the boss, the hunted flagship or the convoy
  destroyed is a win. Only then does a fleet with no ship standing, due to rise or in reserve lose. The rout line comes last,
  so a dead fleet never wins by rout while an enemy still stands.
- **Eclipse rises go to the highest CP that fell this round.** With no rise free, a dearer ship takes it from the cheapest
  wreck still waiting. On a tie the first to fall keeps it (`_cheaper_riser`, `riseOrd`). On a win, your ships due to rise
  come back, also one that fell in the winning blow.
- **A burning boss never repairs**, whatever the source: Restore, feeding, bites, allied links or a shield recharge. It gives
  no warning for a Restore that would mend nothing.
- **Patrols and movement.** On a plain move the ship enters its hex first, then the patrol strikes from there, before the
  move's other effects. A ship that fires on the move shoots first, and the patrol strikes it once afterwards. A pinned ship
  gains no movement from any source. Reserves off the board neither give nor take auras.
