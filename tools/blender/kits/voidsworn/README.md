# Sunward Crusade part kit (`voidsworn`)

`parts.py` holds every Sunward part shape the build sheets use (RULEBOOK 4.5: every faction its own kit; only the invisible
geometry plumbing in `tools/blender/kits/shared/geom.py` is shared). First built for the Daybreak flagship sheet, voidsworn_S8
(issue 738). The faction sheet is docs/playbooks/factions.md (Sunward Crusade): "a black iron blade with burning spires";
forged, heavy, vertical; plate with rivet lines, never rust; black iron, frost-white markings, bright ember; never blue light.
The lore is contrib/opus/compute/lore_bible_r8.md section 2 (2.5: heavy broadside decks, old manual gun decks, tall heat
radiator spires; no AI, unaugmented crews).

## Weapons (R221, RULEBOOK 4.11, ships.md 2c)

Each weapon is built from what it is: the data.js weapon entry (W and FAC_WNAMES.voidsworn; the Sear weapons carry the las
trait, FAC_WTRAIT), its battle look (godot/fx/fx_weapons.gd: hbattery `macro`, turret `las`, flak `flak`), the lore and the
faction sheet. The same lines are `WEAPONS` in parts.py, which the sheet's weapon row prints.

| data.js id | Name | What it fires | So it looks like |
|---|---|---|---|
| `hbattery` | Heavy sear broadside | 5 shots, 7 damage, range 5; las: +4 aim | A heavy short gun in an old manual gun deck: a deep round armoured port standing out of the flank (a forged collar with a rolled lip, a ring of rivets, a square riveted surround), a ball mantlet set back in the port, a heat jacket with three cooling rings, a banded barrel, a flared muzzle, a dark bore glowing ember deep inside. One gun per port; a casemate, never a turret. |
| `turret` | Sear turret | 2 shots, 8 damage, range 5; las (a beam) | A low faceted forged dome on a flush riveted ring (never a battleship's box turret on a tall barbette, R185 (5)), one short heavy focusing emitter out of a block mantlet (jacket, cooling rings, a lens collar, an ember lens in the bore), a radiator bustle with ember fins behind: a las weapon sheds its heat like the ship's spires. |
| `flak` | Spark flak | 3 shots, 3 damage, range 2, point defence | A squat forged drum turret, two short barrels in cooling sleeves ending in squared muzzle brakes, an ammunition drum on each cheek, elevating high (to 60) for craft. |

How many mounts a slot may show follows the game's volleys (ships.md rule 11, weapon_match.py SPLIT): five single broadside
guns a side for hbattery's 5 shots, two single Sear turrets for the turret's 2 shots, two twin flak turrets for flak's 3 shots.

## The radiator spire (`radiator`)

The spires shed the reactor's heat (factions.md), so each is all radiator: a forged root socket, a column (iron posts fore and
aft round a dark core) carrying a stack of horizontal radiator fins out to each side that glow ember, rivet lines down the
posts, a forged cap, gusset braces at the root. Never a steeple, a cross, a statue or a mast; the fins lie flat so the glow
reads from the battle camera's 34 degrees and from above. Four profiles (0 blade, 1 stepped, 2 twin, 3 raked) so neighbours
never match (Ryan, R232: "not exactly the same shape for every ship"). Spires are structure (not in `MACHINES`): the spire
line snaps off as one piece along its own peel seam.

## Everything else

- `engine_bell`: a 16-sided drum of forged plate courses with riveted bands and a studded mount collar, struts to a deep bell
  with stiffener rings at the hull's plate pitch and a riveted lip, an ember lining, a hot throat and a glowing plug cone.
- `hatch` (forged round, studded rim), `hatchbox` (armoured lift head), `vent` (heat louvre over an ember-lit recess), `lamp`
  (frost-white running point), `slit` (ember window slit, never a round porthole), `thruster` (round nozzle throats with
  depth, R244).
- `plate_slab`, `forged_plates`, `panels`: forged plating in ordered rows at the hull's plate size in world units, rows offset
  by half a plate on alternate courses, a reinforcing strip on every fifth plate, rivet lines along each plate's long edge;
  `tri=True` lays sleek triangles instead (R243), used on the spearhead's facets. Forged, never scavenged: no patch warp.

Materials (this kit's own `MATS`, merged into the sheet kit's table by the ship file, so the shared kit.py is untouched): `siron` black iron, `siron2` darker recessed iron, `sworn` worked bright
iron, `embar` ember glow, `frost` frost-white lamps, plus the shared `dark`, `glow`, `ember`; insides add `gallery`.

## Per-detail pass (issue 2437, R486, Nov 30 2026)

Four detail agents each changed one family of this kit, so every Sunward hull takes the change at its next rebake
(contrib/opus/experiments/detail_agents/ holds each family's NOTES.md and before and after pictures):
- Guns (`_barrel`, `_cband`, `_broadside`, `_sear_turret`, `_spark_flak`, `spinal`): grooved heat jackets under chamfered
  cooling rings, barrels stepping down in forged bands to a flared muzzle with a stepped face, bores up to 3.2 calibres deep
  with the ember only at the back; a 24-sided casemate collar and a bolted mantlet flange; the lance's capacitor bands are two
  riveted straps on the point's collar (no floating rivets) and its bore is stepped; turret face plates, an open square flak brake.
- Engines (`_bell_inside`, `engine_bell`, `thruster`, `craft_drive`): one bell inside for every engine from its own radius
  (R308): a dark scorched lip band, ember lining crossed by dark cooling ribs, a dark throat collar, a hot throat and a stepped
  plug cone that glows hottest, held by four thin vanes; a rolled dark lip with a riveted hoop; thrusters are forged nozzles with
  a foot flange, rolled lip, narrowing bore and an ember glint.
- Windows (`slit`, `lamp`, `hatch`, `hatchbox`): slits are deep armoured vision slits, the lit panes set back behind the
  mullions and one armour bar, under a half-raised shutter leaf on hinge knuckles (main's hood on top and `panes=` kept);
  lamps are domed frost lenses in an iron bezel under a low cowl; hatches are two-step doors with dog bars and clamp dogs; lift
  heads have a two-leaf lid with lugs.
- Fittings (`radiator`): chamfered eight-sided posts with forged straps, thinner fins tapering to a crisp edge with tie rods
  through the tips, a bolted root socket on gusset foot pads, a coursed cap (riveted skirt, ember waist vent with louvre bars,
  crown band) with an ember grille across the whole top; the column ends inside the cap, so the blade and raked spires show the
  cap's designed sweep from the side (outline from above and every box unchanged). `craft_spire` is unchanged.
Seams, insides and wrecks wait (plan section 13: Wave 0 item 5 and the 11.6 proof slice); their first rounds are patches in
contrib/opus/experiments/detail_agents/paused/.

## Squadron craft (issue 769: voidsworn_SF3 fighter, voidsworn_SB4 bomber)

A craft is about a twelfth of the flagship's length, so its parts take every size from their arguments (no fixed world sizes)
and stay bold and simple (fine greeble reads as a shrunken capital ship). Ryan (R254): no canopy, no swept aero wings, no tail
fins, no bombs hung under the hull; drives are nozzle clusters inside armoured blocks.

| Part | data.js | What it is |
|---|---|---|
| `gun(..., weapon='guns')` (`_interceptor`) | `guns` T, Interceptor guns, 3 shots | three short barrels in one emitter cluster on a shallow traverse ring, in an armoured well with a riveted rim; it turns (arc T) |
| `rocket_rack` (the bomb cassette, type `bomb_tube`) | `bombs` T, Bomb payload, 2 shots | a deep armoured cassette that is the bomber's bow face: round mouths with worked-iron twelve-sided rims and forged lugs, dark bores with the next bomb's nose seated deep inside, the bombardier's sight slit between; fixed forward (K.launcher asks every kit for `rocket_rack`) |
| `craft_drive` (`engine_bell(..., craft=True)`) | | a deep bell sunk in an eight-sided armoured cowl whose face stands proud of the lip: ember lining, hot throat, glowing plug, dim |
| `craft_spire` | | the fighter's one radiator spire: upright and square-topped, ember fins out to each side (never a tail fin) |

Scale hooks with unchanged defaults (the flagship builds the same, its fit check counts are identical): `forged_plates(unit=)`,
`plate_slab(sink=, inmax=)`, `vent(fr=)`, `slit(fr=)`; the louvre's back plate and the slit's pane now stay behind the slats and
frame on a small part. `launcher` is a machine (it rides whole with one piece).

## Warm identity on forged scale (R548, issue 2910)

The charcoal iron hull and forged scale cladding (chevron lames, lapped clinker courses, clean bands, edge rails, domed rivets)
stay dominant. Real forged metal trim (`sun_gold`, rough 0.26, metal 0.92) seats on selected clinker course lips, deck and chine
edge rails, collar band crowns, and radiator fin caps. Rougher aged forged bronze (`sun_bronze`, rough 0.41, metal 0.88) builds
the layered dorsal forged sunburst medallion (stepped bolted mounting collar, eight fluted central-ridge rays with gold spine
inlays, shadowed dentil moat, and faceted engraved inner solar boss with cap finial), capital rib buttresses, and Hearth's
hangar lintel and jamb trim. Warm amber emissives (`sun_window`, peak 0.70; `sun_tip`, peak 0.78; both under the 0.80 glow
threshold with no blue over green) light the deeply recessed symmetric flank viewport galleries, radiator cap markers, and
Hearth's armored flight-gallery approach lamp cages.

Flank viewports (`sun_flank_*`) and Hearth approach lamps (`sun_flight_*`) are real multi-part 3D armored cathedral-foundry
housings (never flat protruding boxes): a seated dark-iron coaming skirt with four splayed armored embrasure walls and bolted
corner mounting ears (`siron2`), a shadowed inner cavity reveal (`dark`), a cantilevered forged-bronze blast visor hood with
burnished gold crown bevel, cheek gussets, stepped sill bolster, and underside corbels (`sun_bronze` + `sun_gold`), worked-iron
structural mullions and upper transom bar (or three protective vertical blast-cage guard bars on Hearth lamps) with 3D domed hex
bolts (`sworn`), and warm-amber armored glass (`sun_window`) recessed deep inside the embrasure shadow. Every strake meeting a
flank viewport terminates flush into a bolted forged-bronze junction socket collar (`*_strake_sockets`, with stepped iron skirts
on two-tier transverse bands and twin forged tie-ribs to adjacent parallel strakes) so the hull trim and viewports read as one
cohesive engineered assembly, while strakes meeting port bezels, hatches, vents, turrets, fin lights, and the dorsal sunburst
medallion break cleanly with chamfered 3D end-caps (`warm_shell_selftest.py` enforces zero geometric clashes, recessed glass
depth, closed manifold geometry, and flush socket seating across all 9 Sunward hulls). All fixtures seat on the real skin after
keep-outs and anchors are placed, without moving hard points or adding flat colour bands (R523, R558).

Hammer (`V17_37`) reads by its five stepped gold-capped stern radiator spires with amber crown lights above a large central
dorsal bronze sun crest. Hearth (`V18_51`) reads by its forged bronze and gold hangar lintel framing the forged-iron-clad dark
flight bay with continuous dark-iron gallery track rails and eleven deeply recessed armored approach lamp cages per side.


