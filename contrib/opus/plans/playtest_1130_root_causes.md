# Playtest Nov 30: every note traced to its source and reach (issue 2469)

Read only. Pinned to main 0fdc4abc (Nov 30 2026, 19:40 UTC); round 2 (22:15 UTC) folds in the Astra review (PR 2497),
the Muse review (PR 2500), Artoo's notes and R494 to R499 on main. Fix round 1 (20:45 UTC) re-checked against main 910511a0 and
the open branches PR 2461 at 641f190f (2436), PR 2462 at d2e5989f, PR 2467 at d813abe5, PR 2470 at a7370682, PR 2473 at
3eb4c8ff (2464) and PR 2481 at 4e6ccfc7 (2471), with every Astra and Neon finding verified in code (R494 folded in).
Reviews were Astra plus Muse while Neon was out of quota (Nov 30); Neon is back since Dec 1 (R508). Written for R490 (RULEBOOK 2.10): no local
patches; each fix goes in the one shared place that owns the cause. Inputs: Ryan's notes (batch 1 at 19:00 UTC, 11 notes, shots `board/playtest_1130/shots`;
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
- Every visible ship gets a full plate (name, PROW MID ENG bars) every frame: `scenes/battle/battle.gd:8699` `_ship_plates`
  passes plate data for every live view at `:8745`; `detail` only widens the selected or hovered one.
- A plate that cannot sit above its ship goes to the edge "rail" (`ui/battle/ship_plate_layer.gd:122`, the ST-C fallback).
  Every plate draws a leader line back to its ship (`:169` to `:170`), railed or not; the rail makes those lines long. With
  10 or more ships most plates rail, which is the left column of plates and the long lines in shots ryan_01 to ryan_03. The
  rail exists to meet RULEBOOK 9.4 "no overlaps at any fleet size", so the rule produced the clutter.
- Plates take no input (`MOUSE_FILTER_IGNORE`, `ship_plate_layer.gd:17`); a click resolves through `_unit_at` (`battle.gd:6557`).
  So railed plates and leader lines hide the ships you want to click rather than steal the click (input interception is not
  proven; the battle job tests a click through a crowded rail).
- Always-on blocks on top: terrain key, log, captain perk card, the edge guides ("2 >" arrows, `battle.gd:8696`
  `set_edge_guides`), the KEEL hint line (`battle.gd:8073`, `:8079`), the fleet strip.
- Move hexes: colour roles in `render/line_style.gd:31` to `:37` ("move_fill" 0.10, 0.45, 1.0 at 0.36). Tuned for Forward+
  with glow; in compatibility mode (no glow) it sinks into a black sky, and over a rose nebula (b2_08) it fights the nebula
  edge colour. One file, but nothing checks a role's contrast against the boards it is drawn on.
Reach: every battle, every faction, every fleet size; the worst cases are big fleets (12-ship Sunward fights) and station
fights where ships bunch (RC5). The same "show all" pattern is on the campaign map's left panel and the shipyard (RC2). The
line roles cover every overlay (targets, threat, ram, blast, terrain edges), so a contrast law there fixes all of them, not
just move hexes. The drop-line (RC9) and the ghost colours live outside line_style.gd.
Fix place: one battle overlay law in `ship_plate_layer.gd` plus `_ship_plates`: full plate only for selected, hovered,
targeted and aimed ships (Ryan's B1 pick); a small marker for the rest; no rail and no leader lines; RULEBOOK 9.4 reworded to
"no overlaps among the plates shown". The small marker still carries a minimum status signal (team colour plus a hull and
shield pip or damaged state), so a 12-ship fight needs no hovering to spot a hurt ship. One carve-out: the kill cam keeps the
attacker and victim plates (`battle.gd:8728` to `:8732`). The rail expectation in `ship_state_plates_check.gd:206` changes
with it. Line roles get one contrast check in `line_style.gd` against the brightest and
darkest board of each sky region and both renderers (Ryan's B2 pick sets the move colour), covering the ghost and
drop-line roles PR 2473 adds, and re-run once after the RC3 sky lands. Fold the edge guides, the terrain
key and the hint line into the RC2 text audit.
Owner: B1 and B2 build jobs (not filed yet). Replaces nothing open.

### RC2. No screen has a word budget; text is composed inline in each script
Notes: b1-10, b2-7 (walls of text), b2-1 sector intro under the rename box (shot b2_01), and the tooltips in ryan_05 (8
lines), b2_03 and b2_16 (5 lines with key help on every hover).
Intent: "you don't know how or where to start or what to read". One look should tell you the decision; detail on request.
Cause (checked): RULEBOOK 9.3 "Say less" exists but nothing measures it. Strings are written inline: the move tooltip
(`battle.gd:7234`, repeats "Q/E change the facing ... Click to plan" on every hover), the hint line (`:8073`), terrain words
in rules data (RC10), the shipyard's hulls-for-sale list (`ui/campaign/shipyard.gd`, shots b2_06 and b2_07; full specs sit in a drawer that
starts closed, `campaign_ui.gd:1818`, so the summary, the open drawer and the tooltip are audited separately), the campaign panel (`ui/campaign/campaign_ui.gd`, 2,772 lines). `ui/theme/orders_kit.gd` owns layout and
fonts but has no text roles or budgets.
Reach: every screen: battle HUD and tooltips, map panel, sector intro and story beats, shipyard, prize and debrief,
Progression, Lineage, Help, Career. New backlog screens inherit the habit (admiral portraits, boss intros 1885, build variety
1453 perks text, key rebinding and rules reference 1454).
Fix place: Ryan's B3 pick (one audit of every screen with mockups first, RULEBOOK 9.10), and the audit's output lands as
text roles with word caps in `orders_kit.gd` plus one headless check that walks the ui_shots screens and fails any block over
its cap, including campaign, Career, Help and modal states (`ui/battle/ui_shots.gd:143`). Dynamic strings (combat log
lines, stacked status tooltips, combined perk text) are capped by the same helper at runtime, which logs any overflow in
debug builds. The roles are set at the mockup stage so the battle job uses the same caps. Repeated help (key hints) moves
to a first-time tip or the Help page.
Owner: B3 audit job (not filed yet). It also takes the plates' text (RC1) and the shipyard text.

### RC3. The sky is a uniform star speckle on black; it is not composed like cinematic space
Notes: b1-1 (dark), b1-6 (planets), b2-4 (gaps), Ryan 19:32 UTC: "it's like ALL stars, the quality is just off and it
doesn't look cinematic".
Intent: the backdrop reads as deep, lit space: soft light everywhere, depth, a few hero features, not black with dots.
Cause (checked): batch 1 ran in the safe renderer (no sky bake, glow, grade or planet bakes: `world/world.gd:198`, `:483`,
`:507`), fixed by PR 2457. In full graphics the shared sky shader (`world/world_sky.gd`, SKY) draws three star layers at
fixed density (`:457` star_layer, `:497`) over a galaxy band and far galaxies (`:322`), on a bake whose nebula covers only
30 to 72 percent of the sky (REGION table `:32` to `:37`, "deep" 0.22 brightness, 0.3 cover). Each star layer already has
a brightness range (`:470`, `gain * (0.15 + 2.6 * m)`), so the cause is composition, not missing range: where the bake is
empty the frame is black plus even speckle, with no faint diffuse layer (unresolved starlight, lit dust) to give depth.
B5 compares the bake, the star layers and the map's star shell separately before changing any.
The campaign map uses the same sky (`ui/campaign/map3d_shaders.gd:6` map_sky, applied at `map3d_system.gd:69`), so it has
the same look (ryan_08, b2_02). But map_sky edits the battle shader's source with three string `.replace()` calls
(`map3d_shaders.gd:7` to `:19`), so any change to world_sky.gd's text silently breaks the map. The map also draws its own
second star field: `map3d_system.gd:248` to `:260` `backdrop()` puts up to 4,200 points on a shell (STARPTS), live through
`map3d.gd:304`. An older third sky is still registered: `map3d_shaders.gd:54` SKY, wired at `map3d_system.gd:124` and used
by `sky()` at `:243`, which nothing calls today.
Reach: every battle in every region, the campaign map, the title if it uses the sky, the shipyard once it gets a space view
(RC4), look_bench baselines, sky banding (1502, running), the cache cap (D9: `world/world_bake.gd:16` 500 MB, hit in 90 s).
Fix place: the one sky shader and its bake in `world/world_sky.gd` and `world/world_bake.gd` (three looks first, per the
Board's 19:35 offer). The map's differences become uniforms on that shader (map star void, saturation, heat), so map_sky's
string surgery goes. The map's point star shell (`backdrop()`) either becomes the same star layer seen from the map or goes,
so the map has one star field, not two. Retire the old SKY constant (`map3d_shaders.gd:54`), its entry at
`map3d_system.gd:124` and the unused `sky()` at `:243` together. Raise the cache cap with the same job (A5, D9), with an eviction policy (oldest bake out first), before or with RC4, since
preview skies add bakes; check that eviction leaves no dead planet ViewportTexture (`world/world.gd:507`).
Owner: B5 (sky looks, in-engine look captures pending); 1502 must land in the same shader without a second path.

### RC4. Every 3D preview builds its own world and light; only the battle has a sky
Notes: b1-8, b2-7 (shipyard background), Ryan asked twice.
Intent: the shipyard should feel like a ship in space, like the game.
Cause (checked): `ui/campaign/flagship_podium.gd:228` sets the shipyard gantry to a flat colour (#0c1016, SY-A by design)
with its own key and rim lights (`:232`, `:233`). The start-screen podium is different: it already draws the Hollow Sun
backdrop (`:142`, `world.build_hollow_sun_backdrop`, `world/world.gd:506`) with its own two directional lights (`:86`,
`:92`). `fleet_portrait.gd:23` and `ledger_ship.gd:24` are transparent. Each preview makes its own Environment and lights.
Reach: shipyard gantry, flagship podium (start screens), fleet portraits, ledger ships, debrief and killmail, and any new
preview (admiral portraits 2484, boss dossier). Same hull looks different in each because the light differs.
Fix place: one preview stage helper (environment, key and fill light, optional sky from the current sector's setting)
used by every preview; the shipyard turns its sky on (Ryan's yes). The podium's Hollow Sun backdrop is the starting point,
moved onto the shared baked sky of RC3 so the podium and the shipyard show the same space, not a second backdrop path.
Owner: shipyard space view job (not filed yet); joins RC3 so the sky is the same one.

### RC5. Ship size grows linearly with class length; the hex does not
Notes: b2-10 (crowded big ships and stations), Ryan 19:32 UTC: "what do we actually DO with that?"; also b1-2 (stations
repeated, see RC6) and the clutter of RC1.
Intent: big ships feel big but never sit inside each other or a station; the board stays readable.
Cause (checked): `render/hull_table.gd:29` SHIP_K 1.6 times CLS_LEN (`:31`), applied in `render/ship_view.gd:305` and
`:341`. Against a hex of corner radius 10 (20 across corners): frigate 10.4, cruiser 23.2, battleship 33.6, dreadnought 43.2,
super-dreadnought 49.6. Altitude bands (`render/altitude_band.gd:9` to `:14`) only lift capitals apart when hulls overlap
at rest, which hides the overlap from one angle but not the crowding. Stations are drawn at the size of their blocked area.
Copies of the law: `scenes/battle/lineup.gd:60` multiplies `HT.CLS_LEN * HT.SHIP_K` inline (it would not follow a curve);
`render/board.gd:1325` `BEACON_LEN := 12.0` bakes in SHIP_K 1.6; board wrecks use their own `HULK_SCALE := 11.0`
(`board.gd:26`).
Reach: everything sized from a ship's L (57 files under fx, render and scenes: hit sizes, death sizes, attach points, plate
lift, ghost ring `battle.gd:5560`, camera framing, drop-lines), the podium and shipyard framing
(`flagship_podium.gd:62`), look_bench baselines, every capital in the backlog (Eclipse battleship 1423, Chorus rebuild
1291, Directorate Vanguard), stations (R454 outpost size) and strike craft (SQUADRON_K).
Every other reader of SHIP_K must move with it, or it keeps the old size: `ui/campaign/flagship_podium.gd:62`,
`tools/ci/world_root.gd:23`, `nebula_capture.gd:118`, `lineup.gd:60`, `board.gd:1325`, and the checks `scale_check.gd`,
`turret_check.gd:30`, `variant_ship_check.gd:82` and `:107`, `movement_playback_check.gd:48`, `playtest_combined_check.gd:42`,
`a4_shots.gd:152`, `salvo_check.gd:106`.
Fix place: one size law in `hull_table.gd` (Board's option A: a curve so a cruiser fits its hex and a flagship about 1.5
hexes). The board reads a new drawn length; `length_for` keeps the true class length that the manifest checks compare
against (`scale_check.gd:111`), so the build sheets do not change. altitude_band keeps capitals apart; a station keeps a
clear ring (RC6). Ruled since: R496 (a class ladder inside the curve, each step at least 15 percent bigger, the top tier
1.45 to 1.6 battleships) and R497 (every top-tier ship takes two hexes in the rules and is drawn exactly two hexes long,
issue 2501, its own PR on PR 2481, in phase 0; squadrons in 2502 on 2481). Acceptance cases: a neighbouring capital pair, a
station approach, board wrecks, A17's variant length, tactical positions and facings unchanged.
Effect size composition (one owner, 2465's weapon_weight.gd): ship-attached effects (deaths, wounds, engines, shields) scale
from the ship's drawn L; weapon effects scale from the weapon's per-shot weight times the hit tier, not from the firing ship;
a salvo term sets only the burst envelope (rumble, screen weight), so a 3 x 5 autocannon reads as three light shots, not one
heavy one. PR 2481 owns L only.
Owner: issue 2471, now PR 2481 (Ryan picked option A at 19:38 UTC, R491, RULEBOOK 7.10a). At 4e6ccfc7 it does this:
`HT.drawn`, `drawn_length` and `craft_length` in hull_table.gd, `length_for` kept, every caller above moved (lineup.gd and
the board.gd beacon included), plus a rest pose that turns or slides a hull inside its own hex. Review checks the caller
list against this one. Merge order (R498 table in backlog_path.md): after PR 2470, PR 2473 and PR 2462; then 2502 and 2501;
before RC1's battle job and layered effects step 1. Battle pictures wait for 2481 on main (top-tier pictures for 2501).

### RC6. Blocked terrain draws from a tiny piece pool, one piece per hex, padded with rocks
Notes: b1-2 (repeated station), b2-8 (every wreck is "a few asteroids surrounding one hulk"), b1-4 (station detail), b2-8
"burning" words (RC10).
Intent: terrain should look varied and made for the place: one real station, wreck fields that are wrecks, not rocks.
Cause (checked):
- Holes drew a whole station or hulk on every hex (fixed for holes in PR 2462).
- Wreck fields: map generation puts one hulk on a hex and "debris" on 55 percent of its neighbours
  (`rules/rules.gd:939` to `:950`, graveyard maps); debris hexes also ring planets (`:932`, 22 percent within three hexes)
  and fill mission terrain blobs (`:957`). The world draws a debris hex as 15 to 22 rocks from the rock library (8 to 12 on
  low graphics) in `world/world_living.gd:1645` to `:1656`, before its few wreck pieces; the older `world/world.gd:283`
  `debris_field(p, rock_kind)` path is replaced by that one. So every wreck is one hulk ringed by asteroids.
- The hulk pool is one hull per metal faction (`godot/assets/ships/a4_props.gd:450` to `:457`), so wrecks repeat.
- Every station is a Directorate kit station (`a4_props.gd:130` to `:134`: rig, ring, spire, plus T2 and outpost), whoever
  holds the sector; the station kit (`tools/blender/kits/hegemony_station/`) is not under the ships' detail floor (ships.md
  rule 16, issue 1517), which is why it reads flat up close (b1-4). Ryan settled the look at 20:32 UTC (R494): one neutral
  station for the whole game, not one per faction.
Reach: every graveyard and station map, single-hex hulks from kills and the rocks around them (`rules.gd:4735`,
`render/board.gd:1160`; a fresh kill wreck adds rocks at `board.gd:1535`), set-piece holes, defend missions (`stationAt`),
the campaign station (`ui/campaign/map3d.gd:419` `props.station`, built separately), the wreck kit (`tools/blender/wreck_kit.py`,
flat grey trusses, already loaded by `world_living.gd:1903`, with ship debris gathered at `:1975`), the campaign wreck
scraps (plain `BoxMesh` plates, `map3d_system.gd:400`), Wave 5 debris
(1362), cohesive damage section 11.5 (debris from the same pieces as deaths).
Fix place, in two parts:
- Now: loose wreckage. The seeded debris hexes stay as they are in the rules (play does not change); their rendered pieces
  (the world_living.gd rock count), the kill-hulk rocks, hole scatter and map scraps draw from one set of loose kit wreckage
  pieces cut from the faction kits (1362's loose scatter), with rocks only where the
  terrain is rock. Blockers and settling never change (ship_exteriors_plan.md line 240). Several hulks per faction come from the R328 rebuilds.
- Later: joint-matched death debris (pieces that break where a hull's joints are) stays with exteriors detail agent 6,
  after agents 4 and 5, on their shared joint map (`ship_exteriors_plan.md:712` to `:715`). It replaces the loose set on
  deaths only; it is not a reason to hold the loose set.
- Stations: one neutral station (R494), under the detail floor, used on every station map and the campaign, sized by 2471's
  law with a clear ring; it follows the Sunward per-detail method once Ryan sees PR 2446.
Owner: 1362 (loose scatter pulled forward from Wave 5; death pieces stay agent 6), 2486 (the one neutral station, rescoped
by R494; replaces C1's per-faction dressing). PR 2462 is the right first step for holes, but its new `debris_scatter` should
use the same loose pieces when they exist, not a third scatter (see section 4).

### RC7. Kit parts are checked as parts, but hull dressing is checked as hull
Notes: b1-7 (Eclipse struts touch nothing), b2-12 (Eclipse back panels merged, diagonal pieces stuck on), b2-6 and b2-13
(Sunward tubes comical, top radiator weak), b1-5 (Sunward metal), b1-4 (station detail).
Intent: "if one ship has this issue, i'm betting others do": every piece of every ship sits on something and reads as made.
Cause (checked):
- The fit check (`tools/blender/build_sheets/clash.py`) tests parts (guns, struts) against the hull; dressing counts as hull
  (PR 2467's own note), so dressing never gets a contact or overlap test. PR 2467 first added STRUT (check 2b) for K.strut
  features only (E12 and E14); its round 2 at d813abe5 adds DRESS (check 2c: every mesh joins one touch graph with the hull)
  and a sweep of all 41 build sheets, STRUT 0 and DRESS 0 on every one (`/mnt/project-files/board/2460/sweep_r2.md`).
- b2-12 is the Archive-ship, the Eclipse Tomb-ark D22_23 (sheet `deathless_E11.py`), not the Long Noon E12. Its stern
  carries three rows of twelve swept feather blades (`deathless_E11.py:193` to `:223`; `range(12)` at `:198`, the comment
  still says eight), all K.mass dressing. PR 2467 round 2 measured 64 blade-on-blade crossings and about 110 hull plates
  poking through the blades (the merged back), and found the "diagonal pieces" are kit thrusters rolled 45 degrees on slanted
  faces (`kit.py` roll from `n.orthogonal()`, every faction). It tries to repair both (blades shingle with hull-plate
  keep-outs, thrusters align along the ship), but review of d813abe5 (Astra, PR 2467 comment 7290907421; Neon; Artoo
  7292507547) reproduced blockers still open: same-row feather intersections on E11, the wrong thruster roll on the Chorus
  hulls and H10, and two ways a detached part still passes DRESS. The sweep's DRESS 0 is therefore not proof yet.
- Sunward tubes and radiator are shared kit parts: `tools/blender/kits/voidsworn/parts.py:385` torpedo_tube (and `:427`
  cowl, `:472` pair), used today only by S11 Harrow; `:814` radiator used by S8, S9, S9O, S10, S11. One kit fix reaches every
  Sunward hull that uses them at its rebake, and the Bastion and Hearth rebuilds (2483) take the fixed parts.
- Sunward metal: only V16_37 has the taken V2 paint (R487); the other Sunward hulls in the shots (Warden V14_23 in ryan_05,
  Harrow V15_37 in b2_05) still carry the old stacks, so the fleet mixes two paint generations.
Reach: every faction's sheets (all 44 recipes in `tools/recipe/ships/`, 41 build sheets), the station kit, the backlog
hulls (1412 Picket and Cordon, 1291 Chorus, 1423 Eclipse battleship, 1943 craft and torpedo bodies), Bastion V17_37 and
Hearth V18_51 (new builds in 2483).
Fix place: the fit check, once: DRESS (PR 2467) run by `build.py` on every sheet, closing both detached-part holes, plus a
penetration test (no piece passes through another; designed contacts such as resting blades and housed parts allowed).
The E11 stern and the thruster roll are fixed in the kit and sheet, each with a targeted regression check (E11 same-row
blades, thruster roll on a slanted face for every faction including Chorus and H10). STRUT and DRESS run together on every sheet and named variant before any rebake; DRESS allows designed joints and stacked
steps (E11's 36 blades carry a narrower second plate at the root, `deathless_E11.py:214`). It reports only on untouched
legacy sheets and fails hard on any sheet being rebaked. Under R498 the rebake list is trimmed to the hulls that stay (21;
Chorus C10 to C14, H7, H8, H9E, V17, V18 and the Eclipse battleship are replaced soon and are not rebaked); those rebakes
wait for a corrected PR 2467 head with the checks green; a close view afterwards is not the gate. The Sunward tube, cowl and
radiator fixes go into PR 2446 (the Sunward per-detail kit, which bases on 2467), not a new job. Paint mixing is closed by Wave 1 and 4 rebakes.
Owner: PR 2467, still at d813abe5 with the blockers above open (STRUT and the sweep done; E11 stern, thruster roll, the two
DRESS holes and the penetration test to fix); C4 joins exteriors Wave 2; C5 stays open under RC7 until the corrected head.

### RC8. Effects are drawn by shader math, not authored assets (the Chorus are the worst case)
Notes: b2-5 (damage not fleshy), b2-9 (hits and deaths are green balls); Ryan 19:49 UTC: "it's not just the color ... it's
literally just a green ball/blob with no detail, texture, anything. it all goes back to what we're seeing with effects where
it's code-based ... a lot less detail in those via blender generated work."
Intent: every hit, death, weapon and trail has authored detail and texture (RULEBOOK 6.9, R473: baked sims, high quality,
never code shapes); the Chorus read as flesh, ichor and tissue.
Cause (checked):
- Almost every effect is a camera-facing quad shaded by math. The one sprite shader (`godot/fx/fx_shaders.gd:363` to `:667`,
  SPRITE) draws 38 shipped kinds (registry `godot/fx/fx.gd:27` to `:72`, kept honest by
  `godot/fx/test/fx_kind_registry_check.gd`) from noise and falloff formulas; only kind 16 (Glasswright prism glint) reads a
  texture (`kit_flake`, `fx_shaders.gd:369`, used at about `:609`). Ship-attached glows are code too: the idle motion shader
  (`fx_shaders.gd:674` IDLE_MOTION, off for the playtest by R474) and the engine plume (`fx/fx_ship.gd:490`).
- The Chorus green ball is SpriteKind 15 BIO_GLOB: an fbm-wobbled disc with a pulsing lime "heart" (`fx_shaders.gd:593` to
  `:606`), coloured by the lime `damage_glow` (`fx/faction_looks.json` chorus 0.66, 0.92, 0.16; colour path
  `fx/fx.gd:988` to `:1000`). The playbook specifies it: `docs/playbooks/deaths_and_hits.md:215` and `:289` ("Sacs rupture
  in jets of yellow-green"). The Chorus already have a hull `wound` look (`fx/faction_looks.json:68`, chitin rim,
  organ interior) but no `death` palette, and 18 `faction == "chorus"` branches sit across fx_death.gd (9), fx.gd (4),
  fx_breach.gd (1) and fx_weapons.gd (4).
- Chorus hit tissue is coloured wrong at the source: `_throw_debris` (`fx_weapons.gd:2394` to `:2400`) colours "drop"
  debris with the bio response's own `tint` (lime 0.72, 0.86, 0.27 at `:2256`), not the crimson-umber organ colour of the
  wound look, and draws kind 15 then returns (`:2403` to `:2405`) before the debris layer can run, so the Chorus never reach
  the layered path at all.
  Sunward and Glasswright deaths are code-made the same way: the shared flash, fire and ember kinds with a few faction
  branches (Glasswright glass caps at `fx_death.gd:1690`, Sunward hot flecks at `:4695`), so they join the same sweep.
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
| All | engine glow and lift | ENGINE_CORE 4, SOFT_LIFT 18, the engine plume (`fx_ship.gd:490`), IDLE_MOTION (`fx_shaders.gd:674`) |
| Sunward, Glasswright | deaths | shared kinds 0, 1, 2, 24 to 26, 38 with faction branches (`fx_death.gd:1690`, `:4695`) |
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
weapon, trail, shield or engine effect drawn with no authored texture, flipbook or mesh (`fx_kind_registry_check.gd` gains
it). The scan covers ship-attached visuals outside `res://fx` too (the RCS jets are a bare quad, `ship_view.gd:2411`), and
checks each visible layer, not one texture somewhere in the effect. Continuous structural shaders (shield shells, beam
ribbons) are named exemptions that must still sample an authored flow or noise texture. Each
faction gets its own sets (one shared tinted impact for every weapon is part of the problem). Sizes come from the one
weight table of RC12 (R493). The Chorus go first as B7: 2 or 3 flesh options (torn tissue, wet ichor, no glowing balls),
then a Chorus `death` palette in faction_looks.json beside the existing `wound`, and one organic recipe replacing the
scattered branches; Chorus tissue goes through the debris layer with the organ colour (the early return at `:2405` goes),
tested with the Chorus as attacker and as victim. deaths_and_hits.md lines 215 and 289 are rewritten to his pick. The other factions
follow in the layered effects order (step 4 deaths for all six factions, Sunward and Glasswright included; step 5 weapons;
step 6 craft, engines and stations).
Switch-on rule (R492, settled in this round): no layer goes live for the player while it is still shader math. Steps 1 and 3
(the paired run and the switch-on) wait until each layer they turn on samples its authored atlas; until then the layers stay
behind VS_LAYER_SPLIT for tests and look benches only. The pilot atlases get their own slot before step 1: Sunward death,
Glasswright death and one heavy hit. The authored-asset requirement is a gate on step 4, not a note beside it. Step 1's final run waits for both PR 2481 and 2501 (2501 changes the Pyre-Barge's drawn length, and the Pyre-Barge is in
the 20-ship scene gate; earlier runs are diagnostics only, bakes do not wait), on the switch-on candidate, with off and `all` timing,
the flash counter and look checks, before step 3 turns anything on. PR 2461 (2436, weapons wave 1) is held on the same rule; it is
reworked to authored atlases (fb1865cd) and waits on the PC bake pictures, then takes its sizes from the one weight table.
Owner: B7 (Chorus first), then layered effects steps 4 to 6 with an authored-asset requirement added to each step.

### RC9. Board markers are built outside the shared line style and ship look
Notes: b2-11 (ghost is a blob), D6 purple pillar (found in b2_04, b2_05).
Intent: planning shows your actual ship; nothing on the board looks like a bug.
Cause (checked): the plan ghost duplicates the hull and paints every mesh one unshaded flat colour plus a grown back-face
shell (`battle.gd:5530` to `:5557`); the grow is in mesh units, so on a scaled hull it swells by world units and swallows
the ship. Its colours are constants in battle.gd, not line style roles. The drop-line already takes the shared width
(`line_style.gd:167`, `ls_core_w(fw) * wide`) inside a 3.0 world-unit quad (`render/ship_view.gd:618` DROP_QW); what it
lacks is a ceiling: the width law has a pixel floor but no maximum, so up close beside a raised hull it grows to 30 to 60
pixels and reads as a pillar. Its anchor dot (`drop_dot`, `ship_view.gd:667`), the selection ring (`:804`) and the
footprint marker (`:863`) are mesh-built the same way.
Reach: every ship's ghost and drop-line, all factions; every other mesh-built marker (ghost ring `battle.gd:5560`, the drop
dot, selection and footprint rings, target brackets, deploy grid ghosts).
Fix place: the ghost becomes a shaded see-through copy that keeps the ship's form, and every mesh-built marker draws
through one marker law in line_style.gd (width with a floor and a screen-pixel ceiling, colour roles). Isolate the pillar
first: the ceiling is added as a per-line maximum, so lines that never had the problem keep their width.
Owner: 2464, now PR 2473 at 3eb4c8ff: new `render/plan_ghost.gd`, a `max_px` ceiling on the line quad (3 px on the
drop-line, 7 px dot), `MARK_MAX_PX` 6 for the marker shader, `mark_ring` and `mark_broken_hex` for the rings, new colour
roles. Still to do there: the PC capture at camera 170.

### RC10. Words describe the old look; terrain text lives in two rules tables
Notes: b2-8 ("labels them as burning but they aren't").
Intent: what the game says matches what you see.
Cause (checked): terrain words are rules data, copied twice: `godot/rules/data/tables.json:1367` and
`godot/campaign/data/campaign_tables.json:1326` ("A burning hulk."). The wreck look changed (burnt-out hulks, cold dark
deaths), the words did not. The blocked tooltip (`rules/battle_api.gd:1262`) is a third place.
Reach: every terrain kind (rock, hulk, station, planet, nebula, debris, storm), death cause words ("dark" cold hulks), log
lines, Help page, rules reference (1454).
Fix place: one terrain words table (campaign reads the rules copy, not its own); reword against the current looks.
Owner: one owner for both, PR 2473 (2464): at 3eb4c8ff `TERRAIN_INFO` lives only in tables.json (the campaign copy, read by
nothing, is gone) and the wreck says "A dead hulk.". B3's text audit only caps these words later; it does not rewrite them.

### RC11. Ability and modal logic is decided in several places
Notes: b2-2 (turn won't end), b2-3 (rename box traps you).
Intent: the game never blocks you.
Cause (checked by the 2463 worker, PR 2470): `battle.gd` `_nothing_left` counted Focus fire as useful with no target; the
sector intro's modal trap attached after the rename dialog and took focus back (`ui/theme/modal_focus.gd`, newest wins).
Reach: every ability of every faction, admiral skills, the sim bot's "useful" test (`rules/sim/sim_bot.gd:81`
`rules.botAbility`), and the live enemy path (`rules.gd:8234` `aiAbilities(u, live, "pre")` and its aim phase at `:8333`,
which checks Focus and Frenzy); every overlay over an overlay (Career over battle menu, Settings and
Credits, debrief detail, tips over intro, load cover).
Fix place: one "can this ship still act" function in rules, read by auto end, HUD, the sim bot and the enemy AI, tested
with each as a caller; manual activation stays available; each AI keeps its own
tactical choice of which ability to use (the shared function says only whether one can be used). modal_focus.gd orders
traps by canvas layer (done in PR 2470); one test walking every overlay stack. The Board already asked PR 2470 for both.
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
  (`godot/rules/data/tables.json` "W", lines 31 to 58: Corona arc `doom` 40 damage, 1 shot; Lance array 20; Null lance
  3 x 15; Autocannon 3 x 5). Effect size comes from the firing ship's size (`godot/fx/fx_weapons.gd:255` to `:256`,
  `A.scale_k()`) times per-look constants (`:454` variation size); sound gain is hand set per cue and per variant
  (`godot/audio/cues.json`, gun_shell 0.42 with variant layers at 0.62). So a Corona arc and a small lance can land at
  the same size and loudness, and two weapons of one class can differ by chance.
- Weight already exists in three disagreeing places: `WEIGHT_BY_ID` (`fx_weapons.gd:46` to `:50`), the size ladders
  `HIT_PX`, `MUZ_PX`, `LADDER_PX` and `GUN_K` (`fx_weapons.gd:91` to `:110`), and the sound side's hit_heavy cue choice
  (`audio/sfx.gd:967`). None reads the rules table.
- Hit severity is half there: only a glance tier exists (`fx_weapons.gd` armor_glance, read at `scenes/battle/battle.gd:3863`,
  `:4182`, `:4282`; Ryan's 2338 picks: big hits and kills never glance, glances lighter). Solid, heavy and kill hits share
  one scale, and new code repeats the gap: PR 2461's shield layer hard-codes severity 1.0 (`layers/shield.gd:91`).
- Engines: the cue plays only for a main-drive move (`battle.gd:3087` to `:3093`), sits on the "impacts" bus with gain 0.26
  (cues.json "engine"). Its max of 2 is per cue (`audio/sfx.gd:643` to `:648`); the real thief is the global voice limit,
  `max_voices` 34 (`:649`), which steals the quietest voice, and a 0.26 engine is always the quietest. Its `g`, `gap` and
  `defer` settings thin it further. Lead, not proven: the fix job first traces whether a main-drive move schedules the cue,
  whether it wins a voice and when it stops, before blaming stealing. There is one engine loop, `ship_engine_loop_0.ogg`, a single take for six factions,
  while each faction has its own thrust look (`fx/thrust_profile.gd`).
- The ambient bed (`ambient_bed.ogg`, `audio/sfx.gd:1041`) and the synth fallbacks (`audio/build/render_synth.js`, admitted
  when recorded layers are missing at `sfx.gd:449`) are outside any scale too, and a loudness check alone passes them.
Reach: every weapon of every faction (fire, flight, impact, shield response), every hit tier, every death (deaths already
scale by size class), engines by class, strike craft, stations; Sound Wave H (2366); layered effects steps 4 to 6 (layer
count, flash and debris per weapon); the flash counter (RULEBOOK 6.2), which must still cap the heaviest weapons.
Fix place: one weapon weight table, read by both audio/sfx.gd and fx/fx_weapons.gd (and the effect layers): a weight per
weapon worked from the rules data (damage times shots, kind, role such as lance or flak), times a hit tier (graze, solid,
heavy, kill) from the hit result, on one shared curve. The weight sets sound (loudness, low end, tail length, layer count)
and effects (size, layer count, flash, debris) together; per-faction sound and look stay as the variant, and four takes
per cue (8.4) stay. Home: a new `godot/fx/weapon_weight.gd` beside faction_look.gd, generated from tables.json so a rules
change moves it, plus a check that every weapon in tables.json has a weight and that sound and effect read the same one.
`WEIGHT_BY_ID`, the four ladders and sfx.gd's hit_heavy choice are retired into it, not kept beside it. Severity comes from
the real hit result (damage dealt, shield or hull, glance, kill) and is passed through both audio and effects, never a
constant. The tier producer is the battle hit resolution (`scenes/battle/battle.gd`, where armor_glance is read today),
owned by 2465; weapon_weight.gd stays the one place consumers read. Per-shot weight (projectile size, muzzle and impact
flash, per-shot gain) is kept apart from salvo weight (burst envelope, low end, screen weight). The PR 2461 hold lifts only after one weapon is shown hitting a shield at two severities, looking and sounding
different. The first proof is
the pair Ryan named: Corona arc against Lance array, side by side, louder, lower, longer and bigger on the arc, the lance
still clear, on the same hull and target, at graze, solid, heavy and kill, through both playback paths, with
light-gun audibility, varied takes and the flash limit checked.
The library check of 2465 measures each cue against its weight on the curve, not against one flat target. Build on what
exists: the sound plan's size words per tier (`contrib/opus/plans/cohesive_audio_v2.md:33`: light for point defence and
craft, mid for guns, heavy for lances and torpedoes, colossal for Doom and deaths) and its per-band body test (`:67`) become
the curve's steps, so the prompts, the mix and the effects use one ladder.
Owner: 2465, now PR 2489 at 230e76ba. It levels all 299 takes to a measured target (worst 2.8 LU off) and adds a steady
engine loop: that is the one-loudness approach R493 replaced, so it needs a round 2 on the curve before review. Its
Order (R498): PR 2357 may land first; PR 2489 (2465) lands the table and the sound side; only PR 2461 waits on the table,
then swaps its weight_standin.gd for it and retires WEIGHT_BY_ID (fx_weapons.gd:46). Engines: own bus or a priority that the
global voice limit never steals (polyphony checked per bus, so a heavy salvo cannot evict a loop), `g`, `gap` and `defer` set for a loop, a per-faction table keyed like
thrust_profile, size by class through the same curve. The six faction engine loops, four mastered takes each (R492), are
authored by Wave H (2366), not by 2465, which is a code job. Wave H also replaces the ambient bed and the synth fallbacks on the same curve; layered effects steps 4 to 6 read the same table.

### Telemetry items (b1-11)
- Tests write into the player's user folder (A2, issue 2458, Codex running): reach is every PC job that opens user://
  (smoke, look_bench, captures); the fix is a per-job user dir and a check that fails a test writing the player's folder.
- Tween "finished animation played again" errors, null materials on Eclipse load, 1.4 s first-battle hitch (issue 2466,
  Codex): the hitch shares a cause with parked 1542 (shader warm-up) and the layer shader warm-up in layered effects step 0b;
  2466 (now PR 2494, rebased on PR 2357 with a fresh hitch measure) should use that warm-up, not add another, and should also
  cover the first sky and bake shader compile (`world_sky.gd`, `world_bake.gd`).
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
battle, fleet size, faction, every line role and mesh-built marker. Built: one UI job; Astra and Muse review against shots.

**RC2 text.** Symptom: walls of text. Cause: strings written inline in each script, no budget. Stronger method: text roles
with word caps in orders_kit.gd plus a check over every captured screen. Globally: every screen now and later. Built: one
audit with mockups first, then per-screen agents writing to the same caps.

**RC3 sky.** Symptom: "ALL stars", not cinematic. Cause: a code-drawn star speckle on black over a partial bake. Stronger
method: a baked sky: the volumetric bake the nebula already uses, extended to diffuse starlight, dust and a varied star
field, plus authored hero elements (galaxy band, far nebulae) made as baked or painted layers. Globally: every region's
battle sky, the campaign map and every preview stage. Built: one agent per sky layer (stars, diffuse light, dust, hero
features, grade), lead combines at cameras 170 and 26.

**RC4 previews.** Symptom: shipyard is a flat dark room. Cause: each preview builds its own world and light. Stronger
method: one preview stage on the baked sky of RC3, with one light rig; the podium's Hollow Sun backdrop moves onto it.
Globally: shipyard, podium, portraits, ledger, debrief, admiral portraits (2484). Built: one job after RC3.

**RC5 size.** Symptom: big ships crowd and overlap. Cause: linear size law, copied in places. Stronger method: one size
curve in hull_table.gd, read by every former SHIP_K caller, plus a placement check over every hull class and faction (PR
2481). Globally: every ship, station, wreck, craft and everything sized from L. Built: one job; no Blender.

**RC6 terrain pieces.** Symptom: repeated stations, wrecks as one hulk ringed by asteroids, flat stations up close. Cause:
a tiny piece pool, debris drawn with rocks, the station kit outside the detail floor. Stronger method: Blender kit pieces:
loose wreckage cut from the ship kits now (1362), joint-matched death pieces later (agent 6), more hulks from the rebuilt
hulls, one neutral station under the detail floor (R494, 2486). Globally: every wreck field, hole, kill hulk, map scrap,
station and death debris, one shared piece set. Built: per-detail agents in Blender (loose set first; agent 6 after agents
4 and 5; station detail agents after PR 2446).

**RC7 ship builds.** Symptom: struts in mid-air, merged Eclipse panels, comical Sunward tubes, weak radiator, noisy metal.
Cause: the fit check skips dressing; shared kit parts are weak; two paint generations. Stronger method: Blender kits with
the fit check extended to dressing (DRESS, PR 2467) on every sheet plus a dressing-on-dressing rule, and the V2 paint
stacks. Globally: all 44 recipes, all six
factions, the station kit and every backlog hull. Built: per-detail agents in Blender per faction kit (section 13 of the
exteriors plan), material agents for the stacks.

**RC8 effects.** Symptom: green balls, simple and code-looking effects. Cause: shader-math sprites and layers with no
authored textures. Stronger method: baked sims (Mantaflow) and Blender pieces per layer, per faction. Globally: every hit,
death, weapon, trail, craft and station effect, all factions. Built: one agent per effect layer inside Blender and the sim
bake, lead combines in a crowded fight; Chorus first. Nothing switches on for the player until its layers sample authored
atlases (R492; PR 2461 held on this).

**RC9 board markers.** Symptom: ghost is a blob; purple pillar. Cause: markers built outside the line style and ship look.
Stronger method: one marker law (shaded see-through ship copy; every line and marker under line_style.gd's width floor,
pixel ceiling and colour roles) plus a check that no marker sets its own width or colour. Globally: every ghost, drop-line,
drop dot, ring and bracket. Built: PR 2473 (2464 widened).

**RC10 words.** Symptom: "burning" wrecks that don't burn. Cause: terrain words copied in two rules tables, written for an
old look. Stronger method: one words table plus a check that it matches. Globally: every terrain kind, death cause, log
line and Help entry. Built: PR 2473, one owner.

**RC11 turn and modals.** Symptom: turn won't end; rename box traps you. Cause: "can act" and modal order decided in several
places. Stronger method: one "can this ship act" function for HUD, auto end and AI, one modal order, plus a test walking
every ability and every overlay stack; each AI keeps its own tactical choice. Globally: every ability of every faction,
the live enemy path, and every overlay. Built: PR 2470 widened.

**RC12 sound and weapon weight.** Symptom: no engines, quiet uneven weapons; a Corona arc no heavier than a small lance.
Cause: sound gains hand set, effect size from the firing ship, neither reads the weapon's damage or the hit's severity.
Stronger method: authored sound files per faction (ElevenLabs and licensed sources, as the 65 approved keepers were made)
and authored effect layers (RC8), both scaled by one weapon weight curve (weapon damage, shots, kind and role, times hit tier
graze, solid, heavy, kill) in one table read by sound and effects, plus a check that every weapon has a weight and every cue
sits on the curve. Varied, not uniform: heavier weapons are louder, lower, longer and bigger; light ones stay audible.
Globally: every weapon, hit tier, engine, craft and station of every faction. Built: one agent per cue family and per
effect layer, all reading the one curve, under one mix and look lead (2465 / PR 2489 round 2 on the curve, then Wave H and
layered effects steps 4 to 6). The old weight lists in fx_weapons.gd and sfx.gd retire into the one table.

## 2. One row per note

| Note | Ryan's words (short) | Root cause | Owner |
|---|---|---|---|
| b1-1 | map and battle too dark | Safe renderer (fixed, PR 2457); then RC3 | 2457 merged; B5 |
| b1-2 | repeating station or wreck models | RC6 | PR 2462, 1362, 2486 |
| b1-3 | clutter: lines, bars, names; can't click | RC1 | B1 |
| b1-4 | station detail off up close | RC6, RC7 (station kit outside detail floor) | 2486 (one neutral station, R494) after PR 2446 |
| b1-5 | Sunward metal texture odd | RC7 (two paint generations) | exteriors Waves 1, 4 |
| b1-6 | planets not loading | Safe renderer; cache cap (RC3) | 2457; A5 in RC3 job |
| b1-7 | Eclipse struts touch nothing | RC7 | PR 2467 (STRUT, DRESS, sweep) |
| b1-8 | shipyard background missing | RC4 | shipyard space view |
| b1-9 | move hex hard to see | RC1 (line roles, no contrast check) | B2 |
| b1-10 | walls of text | RC2 | B3 |
| b1-11 | check telemetry | 2458 (PR 2482), 2466 (PR 2494), cache cap | running |
| b2-1 | no engine sounds, weapons uneven | RC12 | 2465 / PR 2489, round 2 on the curve |
| b2-2 | turn won't end | RC11 | PR 2470 |
| b2-3 | stuck naming flagship | RC11 | PR 2470 |
| b2-4 | gaps in background | RC3 | B5 |
| b2-5 | Chorus damage not fleshy | RC8 (code-made effects, lime tissue tint) | B7, effects steps 4 to 6 |
| b2-6 | Sunward exterior, top radiator | RC7 (shared kit radiator) | PR 2446 (Sunward kit, on 2467) |
| b2-7 | shipyard and text overload | RC4, RC2 | shipyard job, B3 |
| b2-8 | hulk ringed by asteroids; "burning" | RC6, RC10 | 1362 loose scatter; PR 2473 |
| b2-9 | Chorus deaths and hits green balls | RC8 (BIO_GLOB 15, a shader disc) | B7, effects steps 4 to 6 |
| b2-10 | big ships crowd | RC5 | 2471 / PR 2481 |
| b2-11 | ghost is a blob | RC9 | 2464 / PR 2473 |
| b2-12 | Eclipse back paneling, diagonal pieces | RC7 (E11 stern feathers through hull plates; kit thruster roll) | PR 2467 corrected head (blockers open at d813abe5) |
| b2-13 | Sunward torpedo tubes comical | RC7 (shared kit tube, S11 only today) | PR 2446 (Sunward kit, on 2467), 2483 |

## 3. Order

Roadmap phases 0 to 4 (Nov 30) set the outer order; the next full playtest exe comes after phase 4 (R495), with a bug-only
smoke exe possible after phase 0. Hot files merge in the R498 order kept in backlog_path.md "Who owns what".
1. **Unblock play, phase 0** (fixes, no taste): PR 2470 (RC11), PR 2473 (RC9, RC10), PR 2462, PR 2481 (RC5, R496), then
   2502 squadrons and 2501 two-hex top ships (R497), each on 2481. PR 2357 may land before the weight table; PR 2489 (2465)
   lands the table and its sound side; PR 2494 (2466) rebases on 2357; PR 2461 waits on the table and its bake pictures.
   Telemetry: PR 2482 (2458). Astra and Muse review each against this map, as PR comments (R499).
2. **Pictures wait for the sizes:** battle captures and the final effect baselines (step 1's off and all timing, flash and
   look) are taken after PR 2481 and 2501 are both on main; earlier runs are diagnostics only (top-tier ships
   after 2501). Re-shoot points after that: each effect step re-shoots only the effects it changed, and B2's contrast check
   re-runs once after B5's sky. Bakes themselves can run any time.
3. **Damage foundation, phase 1 item 1 (R499):** the game reads the v2 damage labels (a Codex job), then the 11.6 proof on
   D21_23, before any death or wreck work. Wave 1 paint pilots keep publishing and re-export once it passes.
4. **Battle readability, one job:** RC1 (B1 plates and markers, B2 line roles with a contrast check). Takes the HUD part of
   RC2's audit so the battle screen changes once.
5. **Text audit:** RC2 (B3), every other screen; mockups to Ryan first.
6. **Space look, one job:** RC3 (B5 sky, three looks first) then RC4 (preview stage on the same sky), cache cap with
   eviction inside.
7. **Terrain pieces:** RC6, 1362's loose scatter, based on PR 2462 (the destruction owner), so wreck fields, hole scatter,
   kill hulks and map scraps share one set; joint-matched death pieces stay agent 6; the one neutral station (2486) after
   Ryan sees PR 2446.
8. **Ship build checks:** a corrected PR 2467 head (E11 same-row blades, thruster roll on Chorus and H10, both DRESS holes
   closed, a penetration test with designed contacts allowed, targeted regression checks) gates its 21 rebakes; PR 2446 (the
   Sunward kit, with the tube, cowl and radiator fix) bases on it; Bastion and Hearth (2483) and the Picket and Cordon
   rebuild (1412, phase 2, from the approved H7 v3 and H8 sheets on opus/issue-1412) build on the fixed kits.
9. **Authored effects (RC8):** Chorus first through B7 options, then every faction's code-made effects move to baked sims
   and Blender pieces inside layered effects steps 4 to 6, sized from the weight table, with a check that fails a code-only
   shipped effect. No layer switches on for the player before its atlas exists (PR 2461 held on this).

## 4. Where the current plan or an open PR is a local patch or wrong

- Plan doc C5 says Eclipse back panels join the A4 strut fix. The Archive-ship is D22_23 (E11), which has no struts. PR 2467
  round 2 attempts the stern feathers and the kit thruster roll, but review reproduced open defects (same-row feather
  intersections, wrong roll on Chorus and H10, two detached-part passes). Its rebakes wait for a corrected head with
  targeted regression checks.
- PR 2462 adds a third debris scatter (`debris_scatter` in blocker_visuals.gd) beside world debris (rocks in
  world_living.gd) and the wreck kit. Its "one piece plus scatter" is the same look Ryan called out in b2-8. Keep its
  one-piece fix; under R498 rule 2 it should not ship a new scatter path that phase 2 replaces: it draws its scatter from
  the wreck kit already loaded (`world_living.gd:1903`) or leaves it out until the loose kit pieces land. The seeded debris hexes (`rules.gd:939` to
  `:957`) stay as rules terrain; only what they draw changes, under 1362.
- PR 2489 (2465) levels every take to one measured target. R493 asks for a curve: heavy weapons louder, lower and longer,
  light ones quieter but clear. It needs a round 2 on the weight table before review, and it keeps the single engine take.
  Issue 2465's body still says "one loudness standard per cue group"; the body changes before the next run.
- PR 2461 (2436) shipped weapon layers that were shader math. Held under R492; reworked to authored atlases at fb1865cd,
  waiting on the bake pictures; it swaps its weight_standin.gd for the shared table once PR 2489 lands it.
- PR 1725 (Picket and Cordon) is closed (R499); its branch and pin are kept, and the phase 2 rebuild (1412) reuses its
  approved H7 v3 and H8 sheets.
- Plan C1 (per-faction station dressing) is replaced by R494: one neutral station (2486).
- Plan B6 pick ("keep sizes; never edge to edge") was a placement patch; Ryan's option A (PR 2481) replaces it.
- Plan B5 first pick ("fill gaps with dust and more stars") adds count. Ryan said quality, not count; RC3 changes the sky's
  composition (brightness range, diffuse light, depth), not star numbers.
- Issue 2466's hitch should use the shader warm-up of layered effects step 0b and 1542, not a new one.
- RULEBOOK 9.4 "no overlaps at any fleet size" produced the plate rail; it needs rewording with B1.
- deaths_and_hits.md lines 215 and 289 specify the lime Chorus look Ryan rejected; they change with B7.
- The layered effects plan treats the layers as the quality fix, but the six layer shaders are shader math with no
  textures. Steps 4 to 6 need an authored-asset requirement (baked sim or Blender piece per layer), and steps 1 and 3 do not
  switch anything on for the player before that, or they rebuild the same code shapes in more layers.

Round 2 (Astra PR 2497, Muse PR 2500): plates take no input, so they hide ships rather than steal clicks; the
shipyard specs sit in a closed drawer; each star layer already has a brightness range; lineup.gd uses the shared constants
inline rather than bypassing them; the Chorus drop debris returns before the debris layer; effect size now has one
composition rule and one owner; the hit-tier producer and engine authoring have owners.
Fixed in this map after review (Astra and Neon, Nov 30): sprite kinds are 38, not 33; E11 has twelve feathers a row, not
eight; the drop-line already used the shared width, so the pillar is a missing pixel ceiling; `WEIGHT_BY_ID` already exists;
the engine is starved by the global voice limit, not its own max of 2; the debris rocks come from world_living.gd; the
podium already has a backdrop and two lights; the Sunward torpedo tube is used only by S11; there are 44 recipes.

## 5. Folded into the one order

Every line above is placed in contrib/opus/plans/backlog_path.md (same PR), under the plan that owns it: RC8, the PR 2461
hold and the size baselines in layered effects; RC6, RC7, 2483, 2486 and 1412 in the exteriors waves; R494 to R499 and the
R498 owner table in section 0 and "Who owns what"; RC1 to RC5 as track 3 and 4
jobs; RC12 before Wave H; the unblockers in section 0 with their merge order. No separate playtest list remains. Findings
R490 to R494 are on main.

## 6. Not checked

- No render or run was made (read-only job). The E11 stern feathers as the merged back panels, engine voice stealing, and
  the Sunward paint generations per hull are leads from code and shots; a dressing-on-dressing check, PR 2489's round 2 and
  Wave 0's PC manifest read confirm them.
- PR 2481's caller list and PR 2473's marker sweep were read from their diffs and bodies, not run here.
- Shots were read at reduced size.
