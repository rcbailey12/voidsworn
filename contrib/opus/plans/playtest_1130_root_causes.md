# Playtest Nov 30: every note traced to its source and reach (issue 2469)

Read only. Pinned to main 0fdc4abc (Nov 30 2026, 19:40 UTC) plus the open branches named below (PR 2462 at dea9a806,
PR 2467 at a0c044b8, PR 2470 at cff9b139). Written for R490 (RULEBOOK 2.10): no local patches; each fix goes in the one
shared place that owns the cause. Inputs: Ryan's notes (batch 1 at 19:00 UTC, 11 notes, shots `board/playtest_1130/shots`;
batch 2 at 19:23 UTC, 13 notes, `shots2`), his 19:32 UTC answers, the plan doc "Playtest Nov 30: fix plan", issues 2458 to
2466, backlog_path.md and ship_exteriors_plan.md.

How to read it: section 1 is the twelve root causes, each a line of work with its notes, intent, cause, reach, fix place and
owner. Section 2 is one row per note. Section 3 is the order. Section 4 lists where the current plan or an open PR is a local
patch or wrong. Section 5 says what was not checked. "Checked" means read in code at the commit above; "lead" means likely
from code and shots, still to confirm on a render or a run.

## 1. Root causes (lines of work)

### RC1. The battle overlay shows everything for every ship, all the time
Notes: b1-3 (clutter, can't click), b1-9 (move hexes hard to see), b1-10 and b2-7 in battle (text), b2-11 ghost reads
nothing like the ship (part, see RC9).
Intent: "it's impossible to know where to click". The board should show the ship you are dealing with and quiet everything
else; what you can click should be obvious.
Cause (checked):
- Every visible ship gets a full plate (name, PROW MID ENG bars) every frame: `scenes/battle/battle.gd:8698` `_ship_plates`
  passes plate data for every live view at `:8745`; `detail` only widens the selected or hovered one.
- A plate that cannot sit above its ship goes to the edge "rail" (`ui/battle/ship_plate_layer.gd:122`, the ST-C fallback)
  and draws a leader line back to the ship (`:173` to `:177`). With 10 or more ships most plates rail, which is the left
  column of plates and the long lines in shots ryan_01 to ryan_03. The rail exists to meet RULEBOOK 9.4 "no overlaps at any
  fleet size", so the rule produced the clutter.
- Plates are also hover and click targets (`hovered_ship`, `:47`), so railed plates and leader lines sit over the ships you
  want to click.
- Always-on blocks on top: terrain key, log, captain perk card, the edge guides ("2 >" arrows, `battle.gd:8695`
  `set_edge_guides`), the KEEL hint line (`battle.gd:8073`, `:8079`), the fleet strip.
- Move hexes: colour roles in `render/line_style.gd:30` to `:37` ("move_fill" 0.10, 0.45, 1.0 at 0.36). Tuned for Forward+
  with glow; in compatibility mode (no glow) it sinks into a black sky, and over a rose nebula (b2_08) it fights the nebula
  edge colour. One file, but nothing checks a role's contrast against the boards it is drawn on.
Reach: every battle, every faction, every fleet size; the worst cases are big fleets (12-ship Sunward fights) and station
fights where ships bunch (RC5). The same "show all" pattern is on the campaign map's left panel and the shipyard (RC2). The
line roles cover every overlay (targets, threat, ram, blast, terrain edges), so a contrast law there fixes all of them, not
just move hexes. The drop-line (RC9) and the ghost colours live outside line_style.gd.
Fix place: one battle overlay law in `ship_plate_layer.gd` plus `_ship_plates`: full plate only for selected, hovered,
targeted and aimed ships (Ryan's B1 pick); a small marker for the rest; no rail and no leader lines; RULEBOOK 9.4 reworded to
"no overlaps among the plates shown". Line roles get one contrast check in `line_style.gd` against the brightest and
darkest board of each sky region and both renderers (Ryan's B2 pick sets the move colour). Fold the edge guides, the terrain
key and the hint line into the RC2 text audit.
Owner: B1 and B2 build jobs (not filed yet). Replaces nothing open.

### RC2. No screen has a word budget; text is composed inline in each script
Notes: b1-10, b2-7 (walls of text), b2-1 sector intro under the rename box (shot b2_01), and the tooltips in ryan_05 (8
lines), b2_03 and b2_16 (5 lines with key help on every hover).
Intent: "you don't know how or where to start or what to read". One look should tell you the decision; detail on request.
Cause (checked): RULEBOOK 9.3 "Say less" exists but nothing measures it. Strings are written inline: the move tooltip
(`battle.gd:7234`, repeats "Q/E change the facing ... Click to plan" on every hover), the hint line (`:8073`), terrain words
in rules data (RC10), the shipyard's hulls-for-sale list prints full specs for every hull (`ui/campaign/shipyard.gd`, shots
b2_06 and b2_07), the campaign panel (`ui/campaign/campaign_ui.gd`, 2,772 lines). `ui/theme/orders_kit.gd` owns layout and
fonts but has no text roles or budgets.
Reach: every screen: battle HUD and tooltips, map panel, sector intro and story beats, shipyard, prize and debrief,
Progression, Lineage, Help, Career. New backlog screens inherit the habit (admiral portraits, boss intros 1885, build variety
1453 perks text, key rebinding and rules reference 1454).
Fix place: Ryan's B3 pick (one audit of every screen with mockups first, RULEBOOK 9.10), and the audit's output lands as
text roles with word caps in `orders_kit.gd` plus one headless check that walks the ui_shots screens and fails any block over
its cap. Repeated help (key hints) moves to a first-time tip or the Help page.
Owner: B3 audit job (not filed yet). It also takes the plates' text (RC1) and the shipyard text.

### RC3. The sky is a uniform star speckle on black; it is not composed like cinematic space
Notes: b1-1 (dark), b1-6 (planets), b2-4 (gaps), Ryan 19:32 UTC: "it's like ALL stars, the quality is just off and it
doesn't look cinematic".
Intent: the backdrop reads as deep, lit space: soft light everywhere, depth, a few hero features, not black with dots.
Cause (checked): batch 1 ran in the safe renderer (no sky bake, glow, grade or planet bakes: `world/world.gd:198`, `:483`,
`:507`), fixed by PR 2457. In full graphics the shared sky shader (`world/world_sky.gd`, SKY) draws three star layers at
fixed density and similar brightness per pixel (`:457` star_layer, `:497`), on a bake whose nebula covers only 30 to 72
percent of the sky (REGION table `:32` to `:37`, "deep" 0.22 brightness, 0.3 cover). Where the bake is empty the frame is
black plus speckle. There is no faint diffuse layer (unresolved starlight, lit dust) and no brightness range among stars.
The campaign map uses the same sky (`ui/campaign/map3d_shaders.gd:6` map_sky wraps world_sky.SKY), so it has the same look
(ryan_08, b2_02). `map3d_shaders.gd:52` still carries an older second SKY constant.
Reach: every battle in every region, the campaign map, the title if it uses the sky, the shipyard once it gets a space view
(RC4), look_bench baselines, sky banding (1502, running), the cache cap (D9: `world/world_bake.gd:16` 500 MB, hit in 90 s).
Fix place: the one sky shader and its bake in `world/world_sky.gd` and `world/world_bake.gd` (three looks first, per the
Board's 19:35 offer). Retire the dead SKY constant in map3d_shaders.gd. Raise the cache cap with the same job (A5, D9).
Owner: B5 (sky looks, Board pictures pending); 1502 must land in the same shader without a second path.

### RC4. Every 3D preview builds its own world and light; only the battle has a sky
Notes: b1-8, b2-7 (shipyard background), Ryan asked twice.
Intent: the shipyard should feel like a ship in space, like the game.
Cause (checked): `ui/campaign/flagship_podium.gd:228` sets the gantry to a flat colour (#0c1016, SY-A by design);
`:76` to `:82` the podium's own environment has ambient light only. `fleet_portrait.gd:23` and `ledger_ship.gd:24` are
transparent. Each preview makes its own Environment and lights.
Reach: shipyard gantry, flagship podium (start screens), fleet portraits, ledger ships, debrief and killmail, and any new
preview (admiral portraits, boss dossier). Same hull looks different in each because the light differs.
Fix place: one preview stage helper (environment, key and fill light, optional sky from the current sector's setting)
used by every preview; the shipyard turns its sky on (Ryan's yes).
Owner: shipyard space view job (not filed yet); joins RC3 so the sky is the same one.

### RC5. Ship size grows linearly with class length; the hex does not
Notes: b2-10 (crowded big ships and stations), Ryan 19:32 UTC: "what do we actually DO with that?"; also b1-2 (stations
repeated, see RC6) and the clutter of RC1.
Intent: big ships feel big but never sit inside each other or a station; the board stays readable.
Cause (checked): `render/hull_table.gd:29` SHIP_K 1.6 times CLS_LEN (`:31`), applied in `render/ship_view.gd:305` and
`:341`. Against a hex of corner radius 10 (20 across corners): frigate 10.4, cruiser 23.2, battleship 33.6, dreadnought 43.2,
super-dreadnought 49.6. Altitude bands (`render/altitude_band.gd:9` to `:14`) only lift capitals apart when hulls overlap
at rest, which hides the overlap from one angle but not the crowding. Stations are drawn at the size of their blocked area.
Copies of the law bypass HULL_LEN: `scenes/battle/lineup.gd:60`; `render/board.gd:1325` hard-codes 1.6.
Reach: everything sized from a ship's L (57 files under fx, render and scenes: hit sizes, death sizes, attach points, plate
lift, ghost ring `battle.gd:5560`, camera framing, drop-lines), the podium and shipyard framing
(`flagship_podium.gd:62`), look_bench baselines, every capital in the backlog (Eclipse battleship 1423, Chorus rebuild
1291, Directorate Vanguard), stations (R454 outpost size) and strike craft (SQUADRON_K).
Fix place: one size law in `hull_table.gd` (Board's option A: a curve so a cruiser fits its hex and a flagship about 1.5
hexes), read through `length_for` by ship_view, lineup and board; altitude_band keeps capitals apart; a station keeps a
clear ring (RC6). Because effects scale from L, no effect needs its own change, but the effect baselines must be re-shot.
Owner: issue 2471 (Ryan picked option A at 19:38 UTC, R491, RULEBOOK 7.10a). Its consumer list should add lineup.gd:60 and
board.gd:1325, which carry their own copy of the law today.

### RC6. Blocked terrain draws from a tiny piece pool, one piece per hex, padded with rocks
Notes: b1-2 (repeated station), b2-8 (every wreck is "a few asteroids surrounding one hulk"), b1-4 (station detail), b2-8
"burning" words (RC10).
Intent: terrain should look varied and made for the place: one real station, wreck fields that are wrecks, not rocks.
Cause (checked):
- Holes drew a whole station or hulk on every hex (fixed for holes in PR 2462).
- Wreck fields: map generation puts one hulk on a hex and "debris" on 55 percent of its neighbours
  (`rules/rules.gd:939` to `:949`, graveyard maps); the world draws debris hexes with the rock library
  (`world/world.gd:282` to `:283` `debris_field(p, rock_kind)`). So every wreck is one hulk ringed by asteroids.
- The hulk pool is one hull per metal faction (`godot/assets/ships/a4_props.gd:450` to `:457`), so wrecks repeat.
- Every station is a Directorate kit station (`a4_props.gd:130` to `:134`: rig, ring, spire, plus T2 and outpost), whoever
  holds the sector; the station kit (`tools/blender/kits/hegemony_station/`) is not under the ships' detail floor (ships.md
  rule 16, issue 1517), which is why it reads flat up close (b1-4).
Reach: every graveyard and station map, single-hex hulks from kills (`rules.gd:4735`, `render/board.gd:1160`), set-piece
holes, defend missions (`stationAt`), the wreck kit (`tools/blender/wreck_kit.py`, flat grey trusses), Wave 5 debris
(1362), cohesive damage section 11.5 (debris from the same pieces as deaths).
Fix place: debris terrain and hole scatter draw from the kit wreck pieces of 1362 (one source for death debris, wreck
fields and hole scatter), several hulks per faction (the R328 rebuilds give them), station kit under the detail floor and
per-faction station dressing, with the Sunward per-detail approach (C1 waits for Ryan to see PR 2446).
Owner: 1362 (pull forward from Wave 5), C1 (station pass). PR 2462 is the right first step for holes, but its new
`debris_scatter` should use the same 1362 pieces when they exist, not a third scatter (see section 4).

### RC7. Kit parts are checked as parts, but hull dressing is checked as hull
Notes: b1-7 (Eclipse struts touch nothing), b2-12 (Eclipse back panels merged, diagonal pieces stuck on), b2-6 and b2-13
(Sunward tubes comical, top radiator weak), b1-5 (Sunward metal), b1-4 (station detail).
Intent: "if one ship has this issue, i'm betting others do": every piece of every ship sits on something and reads as made.
Cause (checked):
- The fit check (`tools/blender/build_sheets/clash.py`) tests parts (guns, struts) against the hull; dressing counts as hull
  (PR 2467's own note), so dressing never gets a contact or overlap test. PR 2467 adds STRUT (check 2b) for K.strut
  features only; only E12 and E14 use K.strut.
- b2-12 is the Archive-ship, the Eclipse Tomb-ark D22_23 (sheet `deathless_E11.py`), not the Long Noon E12. Its stern
  carries three rows of eight swept feather blades (`deathless_E11.py:193` to `:223`), all K.mass dressing, so blade on blade
  overlap is never tested. Lead: those blades are the "diagonal pieces" and the merged back.
- Sunward tubes and radiator are shared kit parts: `tools/blender/kits/voidsworn/parts.py:385` torpedo_tube (and `:427`
  cowl, `:472` pair) used by S11 Harrow, SF3 and SB4; `:814` radiator used by S8, S9, S9O, S10, S11. One kit fix reaches every
  Sunward hull at its rebake.
- Sunward metal: only V16_37 has the taken V2 paint (R487); the other Sunward hulls in the shots (Warden V14_23 in ryan_05,
  Harrow V15_37 in b2_05) still carry the old stacks, so the fleet mixes two paint generations.
Reach: every faction's sheets (all 45 recipes in `tools/recipe/ships/`), the station kit, the backlog hulls (1412 Picket
and Cordon, 1291 Chorus, 1423 Eclipse battleship, 1943 craft and torpedo bodies), Bastion V17_37 and Hearth V18_51 which
have no kit rebuild yet.
Fix place: the fit check, once: a DRESS test (every dressing piece touches the form, no two coplanar plates overlap, no
blade or plate passes through another) run by `build.py` on every sheet; a one-time sweep of all current sheets with the
results listed by hull. The Sunward tube, cowl and radiator fixes go in the Sunward kit (detail agents 1 and 7 of
ship_exteriors_plan section 13, after Ryan sees PR 2446). Paint mixing is closed by Wave 1 and 4 rebakes.
Owner: widen PR 2467 to add the sweep (or a follow-up Codex job for DRESS); C4 and C5 join exteriors Waves 2 and 4.

### RC8. Effects are drawn by shader math, not authored assets (the Chorus are the worst case)
Notes: b2-5 (damage not fleshy), b2-9 (hits and deaths are green balls); Ryan 19:49 UTC: "it's not just the color ... it's
literally just a green ball/blob with no detail, texture, anything. it all goes back to what we're seeing with effects where
it's code-based ... a lot less detail in those via blender generated work."
Intent: every hit, death, weapon and trail has authored detail and texture (RULEBOOK 6.9, R473: baked sims, high quality,
never code shapes); the Chorus read as flesh, ichor and tissue.
Cause (checked):
- Almost every effect is a camera-facing quad shaded by math. The one sprite shader (`godot/fx/fx_shaders.gd:363` to `:673`,
  SPRITE) draws 33 kinds (registry `godot/fx/fx.gd:27` to `:72`) from noise and falloff formulas; only kind 16 (Glasswright
  prism glint) reads a texture (`kit_flake`, `fx_shaders.gd:369`, used at about `:609`).
- The Chorus green ball is SpriteKind 15 BIO_GLOB: an fbm-wobbled disc with a pulsing lime "heart" (`fx_shaders.gd:593` to
  `:606`), coloured by the lime `damage_glow` (`fx/faction_looks.json` chorus 0.66, 0.92, 0.16; colour path
  `fx/fx.gd:988` to `:1000`). The playbook specifies it: `docs/playbooks/deaths_and_hits.md:215` and `:289` ("Sacs rupture
  in jets of yellow-green"). The Chorus have no `death` palette, and about 20 `faction == "chorus"` branches sit across
  fx_death.gd, fx.gd, fx_breach.gd and fx_weapons.gd.
- The layered effects path is code-made too: none of the six layer shaders (`godot/fx/layers/core.gd`, `debris.gd`,
  `flash.gd`, `scorch.gd`, `smoke.gd`, `sparks.gd`) samples a texture, and flash.gd still emits SPRITE kinds
  (`layers/flash.gd:75`). Moving an effect "onto the layers" does not by itself add authored detail.
Authored or baked today (the base to build on): death gas flipbooks by size (`fx/atlases/death/`, read at `fx_death.gd:122`),
the damage plume vents (`fx_damage_plume.gd:6`), ONE muzzle and ONE impact gas flipbook shared by every weapon, tinted
(`fx_weapons.gd:871` to `:905`, `fx/atlases/weapons/`), the rebake flash and impact sets (`fx/atlases/rebake/`), storm bolts,
hit fragments cut from hull meshes (HIT_FRAGMENT), three munition bodies (`fx/munition_bodies/`: chorus_bolt,
corsair_rockets, voidsworn_torp), and three small kit textures (`fx/textures/`: lit_flake, hot_tail for streaks, beam_flow
for ribbons, craft trails and the Eclipse arc).

Every effect still drawn as a code shape, by faction (sprite kinds from fx.gd:27; callers by file and line):

| Faction | Effect | Code shape today (kind, where) |
|---|---|---|
| Chorus | hit globs, tissue spray | BIO_GLOB 15 (`fx_weapons.gd:2403`), wet contact glob 29 (`fx_weapons.gd:3046`) |
| Chorus | death rupture spray | BIO_GLOB 15 (`fx_death.gd:4818`), acid fume 20 |
| Chorus | bolts, spore flak, spore craft shots | BOLT_BIO 31 (`fx_weapons.gd:643`, `:1945`, `:2027`), muzzle sheath 36 (`:637`, `:1912`) |
| Chorus | acid thorns (1877) | BIO_GLOB 15 (`fx_acid_thorn.gd:60`, `:65`, `:89`, `:112`, `:126`) |
| Chorus | status drip | TICK_DROPLET 39 (`fx_status_tick.gd:63`) |
| All metal | flash, flame, fireball core, death core and fire | kinds 0, 1, 2, 24, 25, 26 (death gas behind them is baked) |
| All metal | smoke, soot, vent gas, hit gas, rocket smoke, vent jet | kinds 3, 8, 7, 27, 37, 40 |
| All metal | embers, squibs, sputter, heat and coil glow | kinds 19, 38, 5, 11, 21, 22 |
| All | muzzles | muzzle sheaths 33 to 36 (procedural `muzzle_sheath`) beside the one baked muzzle gas |
| Directorate, Eclipse | plasma bolts, plasma fire | kinds 14, 30, 26 |
| Sunward, Hullbreakers | bomb and shell bolts | kinds 32, 30 |
| Eclipse, Sunward | beam charge and beam impact | kinds 12, 13 |
| Star torpedo, nova | star ball, nova shell | kinds 17, 41; star body is a plain SphereMesh (`fx_weapons.gd:1378`) |
| All | strike craft dots | CRAFT 23 |
| All shielded | shield shell | a plain SphereMesh with the SHIELD shader (`fx_ship.gd:862`) |
| All | the six layers | core, debris, flash, scorch, smoke, sparks: shader math, no textures |

Reach: every faction's hits, deaths, weapons and trails; the layered effects steps 4 (deaths) and 5 (weapons) and 6 (craft
and stations); the Chorus paint pilot B and rebuild 1291 (hull wounds are crimson-umber while the particles are lime);
strike craft (1943); acid thorns (1877).
Fix place: one authored source for effects: baked sims (Mantaflow or Blender, as the death and weapon gas atlases already
are) and Blender meshes for solid pieces, loaded through the layer files, with a check that fails a shipped hit, death,
weapon or trail effect drawn with no authored texture, flipbook or mesh (fx_kind_registry_check.gd is the natural home).
Each faction gets its own sets (one shared tinted impact for every weapon is part of the problem). The Chorus go first as B7:
2 or 3 flesh options (torn tissue, wet ichor, no glowing balls), then a Chorus `death` and `wound` palette in
faction_looks.json and one organic recipe replacing the scattered branches; deaths_and_hits.md lines 215 and 289 rewritten
to his pick. The other factions follow in the layered effects order (step 4 deaths, step 5 weapons, step 6 craft).
Owner: B7 (Chorus first), then layered effects steps 4 to 6 with an authored-asset requirement added to each step.

### RC9. Board markers are built outside the shared line style and ship look
Notes: b2-11 (ghost is a blob), D6 purple pillar (found in b2_04, b2_05).
Intent: planning shows your actual ship; nothing on the board looks like a bug.
Cause (checked): the plan ghost duplicates the hull and paints every mesh one unshaded flat colour plus a grown back-face
shell (`battle.gd:5530` to `:5557`), so it reads as a silhouette blob; its colours are constants in battle.gd, not line style
roles. The drop-line is a fixed 3.0 world-unit quad (`render/ship_view.gd:618` DROP_QW), so close in it reads as a
pillar (2464 worker's diagnosis); it takes its colour from line_style.gd but not the width law (`line_style.gd` CORE_W,
CORE_PX).
Reach: every ship's ghost and drop-line, all factions; any other mesh-built marker (ghost ring `battle.gd:5560`, target
brackets, footprint rings, deploy grid ghosts).
Fix place: issue 2464 should make the ghost a shaded see-through copy that keeps the ship's form, and put the drop-line,
ghost and rings under line_style.gd's width and colour law (one sweep for every mesh-built marker), not fix the two alone.
Owner: 2464 (running). Widen its scope to the marker sweep.

### RC10. Words describe the old look; terrain text lives in two rules tables
Notes: b2-8 ("labels them as burning but they aren't").
Intent: what the game says matches what you see.
Cause (checked): terrain words are rules data, copied twice: `godot/rules/data/tables.json:1367` and
`godot/campaign/data/campaign_tables.json:1326` ("A burning hulk."). The wreck look changed (burnt-out hulks, cold dark
deaths), the words did not. The blocked tooltip (`rules/battle_api.gd:1262`) is a third place.
Reach: every terrain kind (rock, hulk, station, planet, nebula, debris, storm), death cause words ("dark" cold hulks), log
lines, Help page, rules reference (1454).
Fix place: one terrain words table (campaign reads the rules copy, not its own) and a check that the two tables match until
then; reword against the current looks.
Owner: 2464 (running) for the words; the duplicate table is a small Codex or DeepSeek job.

### RC11. Ability and modal logic is decided in several places
Notes: b2-2 (turn won't end), b2-3 (rename box traps you).
Intent: the game never blocks you.
Cause (checked by the 2463 worker, PR 2470): `battle.gd` `_nothing_left` counted Focus fire as useful with no target; the
sector intro's modal trap attached after the rename dialog and took focus back (`ui/theme/modal_focus.gd`, newest wins).
Reach: every ability of every faction, admiral skills, the AI's own "useful" test (`rules.gd` botAbility); every overlay
over an overlay (Career over battle menu, Settings and Credits, debrief detail, tips over intro, load cover).
Fix place: one "can this ship still act" function read by auto end, HUD and AI; modal_focus.gd orders traps by canvas layer
(done in PR 2470); one test walking every overlay stack. The Board already asked PR 2470 for both.
Owner: 2463 / PR 2470 (widening requested 19:37 UTC).

### RC12. Sound and effects do not scale with what a weapon does in the game
Notes: b2-1 (no engine sounds, weapons quiet or uneven); Ryan 19:57 UTC: "all at one loudness sounds odd ... sound should go
based on the type of effect and detail. same with weapon effects, we should scale them based on level of damage, the type of
weapon ... corona arc should be bigger, punchier, heavier ... a smaller lance might be a bit quieter (though still
audible), less effects ... consistent and cohesive together while also scaling based on how they belong and act in game."
Intent: one curve, not uniform: a heavy weapon and a heavy hit look and sound heavy, a light one lighter but still clear,
and every faction follows the same curve.
Cause (checked in code and data, lead on runtime):
- Neither sound nor effects read what a weapon does. Weapon damage, shots and kind live in the rules table
  (`godot/rules/data/tables.json` "W", lines 30 to 53: Corona arc `doom` 40 damage, 1 shot; Lance array 20; Null lance
  3 x 15; Autocannon 3 x 5). Effect size comes from the firing ship's size (`godot/fx/fx_weapons.gd:255` to `:256`,
  `A.scale_k()`) times per-look constants (`:454` variation size); sound gain is hand set per cue and per variant
  (`godot/audio/cues.json`, gun_shell 0.42 with variant layers at 0.62). So a Corona arc and a small lance can land at
  the same size and loudness, and two weapons of one class can differ by chance.
- Hit severity is half there: only a glance tier exists (`fx_weapons.gd` armor_glance, read at `scenes/battle/battle.gd:3863`,
  `:4182`, `:4282`; Ryan's 2338 picks: big hits and kills never glance, glances lighter). Solid, heavy and kill hits share
  one scale.
- Engines: the cue plays only for a main-drive move (`battle.gd:3087` to `:3093`), sits on the "impacts" bus with max 2 voices
  and gain 0.26 (cues.json "engine"), so hits likely steal its voices (`audio/sfx.gd:485` audibility); one engine loop for
  six factions while each has its own thrust look (`fx/thrust_profile.gd`).
Reach: every weapon of every faction (fire, flight, impact, shield response), every hit tier, every death (deaths already
scale by size class), engines by class, strike craft, stations; Sound Wave H (2366); layered effects steps 4 to 6 (layer
count, flash and debris per weapon); the flash counter (RULEBOOK 6.2), which must still cap the heaviest weapons.
Fix place: one weapon weight table, read by both audio/sfx.gd and fx/fx_weapons.gd (and the effect layers): a weight per
weapon worked from the rules data (damage times shots, kind, role such as lance or flak), times a hit tier (graze, solid,
heavy, kill) from the hit result, on one shared curve. The weight sets sound (loudness, low end, tail length, layer count)
and effects (size, layer count, flash, debris) together; per-faction sound and look stay as the variant, and four takes
per cue (8.4) stay. Home: a new `godot/fx/weapon_weight.gd` beside faction_look.gd, generated from tables.json so a rules
change moves it, plus a check that every weapon in tables.json has a weight and that sound and effect read the same one.
The library check of 2465 measures each cue against its weight on the curve, not against one flat target. Build on what
exists: the sound plan's size words per tier (`contrib/opus/plans/cohesive_audio_v2.md:33`: light for point defence and
craft, mid for guns, heavy for lances and torpedoes, colossal for Doom and deaths) and its per-band body test (`:67`) become
the curve's steps, so the prompts, the mix and the effects use one ladder.
Owner: 2465 (Codex, running) needs its body changed from "one loudness target per group" to the weight curve; Wave H (2366)
and layered effects steps 4 to 6 read the same table. Engines: own bus, per-faction table keyed like thrust_profile, size
by class through the same curve.

### Telemetry items (b1-11)
- Tests write into the player's user folder (A2, issue 2458, Codex running): reach is every PC job that opens user://
  (smoke, look_bench, captures); the fix is a per-job user dir and a check that fails a test writing the player's folder.
- Tween "finished animation played again" errors, null materials on Eclipse load, 1.4 s first-battle hitch (issue 2466,
  Codex): the hitch shares a cause with parked 1542 (shader warm-up) and the layer shader warm-up in layered effects step 0b;
  2466 should use that warm-up, not add another.
- Cache cap (A5, D9): see RC3.

## 1a. Each root cause through Ryan's chain

Ryan, Nov 30 19:54 UTC: "the effects and issues look wrong and simple -> they're code-based -> we know blender and baked
simulations are significantly stronger -> use those globally for all effects and detail -> we know the multi-agent layer
approach gives us much more detail and higher fidelity/consistency -> we use that approach within blender". Each block runs
one root cause through that chain: symptom, cause, the proven stronger method, applied globally, built how. Where the cause
is not art, the stronger method is one shared law plus an automatic check, not Blender.

**RC1 battle overlay.** Symptom: plates, bars and lines on every ship; can't tell where to click; move hexes hard to see.
Cause: every ship gets a full plate and an edge rail; line colours tuned by hand. Stronger method: one overlay law (full
plate only for the ship you deal with) plus a contrast check of every line role on every sky and renderer. Globally: every
battle, fleet size, faction, every line role and mesh-built marker. Built: one UI job; Neon and Astra review against shots.

**RC2 text.** Symptom: walls of text. Cause: strings written inline in each script, no budget. Stronger method: text roles
with word caps in orders_kit.gd plus a check over every captured screen. Globally: every screen now and later. Built: one
audit with mockups first, then per-screen agents writing to the same caps.

**RC3 sky.** Symptom: "ALL stars", not cinematic. Cause: a code-drawn star speckle on black over a partial bake. Stronger
method: a baked sky: the volumetric bake the nebula already uses, extended to diffuse starlight, dust and a varied star
field, plus authored hero elements (galaxy band, far nebulae) made as baked or painted layers. Globally: every region's
battle sky, the campaign map and every preview stage. Built: one agent per sky layer (stars, diffuse light, dust, hero
features, grade), lead combines at cameras 170 and 26.

**RC4 previews.** Symptom: shipyard is a flat dark room. Cause: each preview builds its own world and light. Stronger
method: one preview stage on the baked sky of RC3, with one light rig. Globally: shipyard, podium, portraits, ledger,
debrief, future portraits. Built: one job after RC3.

**RC5 size.** Symptom: big ships crowd and overlap. Cause: linear size law, copied in places. Stronger method: one size
curve in hull_table.gd plus a placement check over every hull class and faction (issue 2471). Globally: every ship,
station, wreck, craft and everything sized from L. Built: one job; no Blender.

**RC6 terrain pieces.** Symptom: repeated stations, wrecks as one hulk ringed by asteroids, flat stations up close. Cause:
a tiny piece pool, debris drawn with rocks, the station kit outside the detail floor. Stronger method: Blender kit pieces:
wreck pieces from the ship kits (1362), more hulks from the rebuilt hulls, stations per faction under the detail floor.
Globally: every wreck field, hole, kill hulk, station and death debris, one shared piece set. Built: per-detail agents in
Blender (agent 6 wreck pieces; station detail agents after PR 2446).

**RC7 ship builds.** Symptom: struts in mid-air, merged Eclipse panels, comical Sunward tubes, weak radiator, noisy metal.
Cause: the fit check skips dressing; shared kit parts are weak; two paint generations. Stronger method: Blender kits with
the fit check extended to dressing (DRESS) on every sheet, and the V2 paint stacks. Globally: all 45 recipes, all six
factions, the station kit and every backlog hull. Built: per-detail agents in Blender per faction kit (section 13 of the
exteriors plan), material agents for the stacks.

**RC8 effects.** Symptom: green balls, simple and code-looking effects. Cause: shader-math sprites and layers with no
authored textures. Stronger method: baked sims (Mantaflow) and Blender pieces per layer, per faction. Globally: every hit,
death, weapon, trail, craft and station effect, all factions. Built: one agent per effect layer inside Blender and the sim
bake, lead combines in a crowded fight; Chorus first.

**RC9 board markers.** Symptom: ghost is a blob; purple pillar. Cause: markers built outside the line style and ship look.
Stronger method: one marker law (shaded see-through ship copy; every line under line_style.gd's width and colour) plus a
check that no marker sets its own width or colour. Globally: every ghost, drop-line, ring and bracket. Built: 2464 widened.

**RC10 words.** Symptom: "burning" wrecks that don't burn. Cause: terrain words copied in two rules tables, written for an
old look. Stronger method: one words table plus a check that it matches. Globally: every terrain kind, death cause, log
line and Help entry. Built: small job.

**RC11 turn and modals.** Symptom: turn won't end; rename box traps you. Cause: "can act" and modal order decided in several
places. Stronger method: one "can this ship act" function for HUD, auto end and AI, one modal order, plus a test walking
every ability and every overlay stack. Globally: every ability of every faction and every overlay. Built: PR 2470 widened.

**RC12 sound and weapon weight.** Symptom: no engines, quiet uneven weapons; a Corona arc no heavier than a small lance.
Cause: sound gains hand set, effect size from the firing ship, neither reads the weapon's damage or the hit's severity.
Stronger method: authored sound files per faction (ElevenLabs and licensed sources, as the 65 approved keepers were made)
and authored effect layers (RC8), both scaled by one weapon weight curve (weapon damage, shots, kind and role, times hit tier
graze, solid, heavy, kill) in one table read by sound and effects, plus a check that every weapon has a weight and every cue
sits on the curve. Varied, not uniform: heavier weapons are louder, lower, longer and bigger; light ones stay audible.
Globally: every weapon, hit tier, engine, craft and station of every faction. Built: one agent per cue family and per
effect layer, all reading the one curve, under one mix and look lead (2465, then Wave H and layered effects steps 4 to 6).

## 2. One row per note

| Note | Ryan's words (short) | Root cause | Owner |
|---|---|---|---|
| b1-1 | map and battle too dark | Safe renderer (fixed, PR 2457); then RC3 | 2457 merged; B5 |
| b1-2 | repeating station or wreck models | RC6 | PR 2462, 1362 |
| b1-3 | clutter: lines, bars, names; can't click | RC1 | B1 |
| b1-4 | station detail off up close | RC6, RC7 (station kit outside detail floor) | C1 after PR 2446 |
| b1-5 | Sunward metal texture odd | RC7 (two paint generations) | exteriors Waves 1, 4 |
| b1-6 | planets not loading | Safe renderer; cache cap (RC3) | 2457; A5 in RC3 job |
| b1-7 | Eclipse struts touch nothing | RC7 | PR 2467 plus sweep |
| b1-8 | shipyard background missing | RC4 | shipyard space view |
| b1-9 | move hex hard to see | RC1 (line roles, no contrast check) | B2 |
| b1-10 | walls of text | RC2 | B3 |
| b1-11 | check telemetry | 2458, 2466, cache cap | running |
| b2-1 | no engine sounds, weapons uneven | RC12 | 2465 |
| b2-2 | turn won't end | RC11 | PR 2470 |
| b2-3 | stuck naming flagship | RC11 | PR 2470 |
| b2-4 | gaps in background | RC3 | B5 |
| b2-5 | Chorus damage not fleshy | RC8 (code-made effects) | B7, effects steps 4 to 6 |
| b2-6 | Sunward exterior, top radiator | RC7 (shared kit radiator) | exteriors Wave 2 (2437) |
| b2-7 | shipyard and text overload | RC4, RC2 | shipyard job, B3 |
| b2-8 | hulk ringed by asteroids; "burning" | RC6, RC10 | 1362; 2464 |
| b2-9 | Chorus deaths and hits green balls | RC8 (BIO_GLOB 15, a shader disc) | B7, effects steps 4 to 6 |
| b2-10 | big ships crowd | RC5 | 2471 |
| b2-11 | ghost is a blob | RC9 | 2464 |
| b2-12 | Eclipse back paneling, diagonal pieces | RC7 (E11 stern feathers, dressing untested) | DRESS test, exteriors |
| b2-13 | Sunward torpedo tubes comical | RC7 (shared kit tube) | exteriors Wave 2 (2437) |

## 3. Order

1. **Unblock play** (fixes, no taste): RC11 (PR 2470 widened), RC9 and RC10 (2464 widened), RC12 (2465), telemetry
   (2458, 2466). Astra and Neon review each against this map.
2. **Battle readability, one job:** RC1 (B1 plates and markers, B2 line roles with a contrast check). Takes the HUD part of
   RC2's audit so the battle screen changes once.
3. **Text audit:** RC2 (B3), every other screen; mockups to Ryan first.
4. **Space look, one job:** RC3 (B5 sky, three looks first) then RC4 (preview stage on the same sky), cache cap inside.
5. **Size law:** RC5 (2471, option A), after 2462 and 2464 merge; then re-shoot effect baselines once.
6. **Terrain pieces:** RC6, 1362 pulled forward before Wave 5 so wreck fields, hole scatter and death debris share one set;
   station pass C1 after Ryan sees PR 2446.
7. **Ship build checks:** RC7 DRESS test and fleet sweep before the exteriors waves rebake anything, so every rebake is
   checked; C4 (Sunward kit tube, cowl, radiator) and C5 (E11 stern) join Wave 2 and 4 detail agents.
8. **Authored effects (RC8):** Chorus first through B7 options, then every faction's code-made effects move to baked sims
   and Blender pieces inside layered effects steps 4 to 6, with a check that fails a code-only shipped effect.

## 4. Where the current plan or an open PR is a local patch or wrong

- Plan doc C5 says Eclipse back panels join the A4 strut fix. The Archive-ship is D22_23 (E11), which has no struts; it
  needs the DRESS test (RC7), not PR 2467.
- PR 2467 adds STRUT for K.strut features only (E12, E14). Every other faction's dressing stays untested. Widen to a sweep
  of all sheets and add DRESS, or file the follow-up now.
- PR 2462 adds a third debris scatter (`debris_scatter` in blocker_visuals.gd) beside world debris (rock library) and the
  wreck kit. Its "one piece plus scatter" is the same look Ryan called out in b2-8. Keep its one-piece fix; the scatter must
  move to the 1362 pieces when they land, and the map generation (`rules.gd:939`) should stop ringing hulks with debris that
  is drawn as rocks.
- Plan B6 pick ("keep sizes; never edge to edge") was a placement patch; Ryan's option A (2471) replaces it.
- Plan B5 first pick ("fill gaps with dust and more stars") adds count. Ryan said quality, not count; RC3 changes the sky's
  composition (brightness range, diffuse light, depth), not star numbers.
- Issue 2466's hitch should use the shader warm-up of layered effects step 0b and 1542, not a new one.
- RULEBOOK 9.4 "no overlaps at any fleet size" produced the plate rail; it needs rewording with B1.
- deaths_and_hits.md lines 215 and 289 specify the lime Chorus look Ryan rejected; they change with B7.
- The layered effects plan treats the layers as the quality fix, but the six layer shaders are shader math with no
  textures. Steps 4 to 6 need an authored-asset requirement (baked sim or Blender piece per layer), or they rebuild the
  same code shapes in more layers.

## 5. Folded into the one order

Every line above is placed in contrib/opus/plans/backlog_path.md (same PR), under the plan that owns it: RC8 and the size
baselines in layered effects; RC6, RC7 and C1, C4, C5 in the exteriors waves; RC1 to RC5 as track 3 and 4 jobs; RC12 before
Wave H; the unblockers in section 0 with their merge order. No separate playtest list remains.

## 6. Not checked

- No render or run was made (read-only job). The E11 stern feathers as the merged back panels, engine voice stealing, and
  the Sunward paint generations per hull are leads from code and shots; the DRESS sweep, 2465's weight curve check and Wave 0's
  PC manifest read confirm them.
- The rock chips around single-hex hulks from kills were not traced past `rules.gd:4735`.
- Shots were read at reduced size.
