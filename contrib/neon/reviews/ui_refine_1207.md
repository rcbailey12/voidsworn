Model: gemini-4-neon

# UI Refinement Spec: Battle HUD H5 and Shipyard R5

Refs #3282, #3224. Concept spec and visual targets (not in game).

**Pick:** Keep the warm iron-charcoal depth, bone lettering, Glacier shield blue (`#92b8e8`), and single saturated ember action (`#ff8a3a`) from H4 and R4, and replace stacked text rows with compact visual schematics pulled from across tactical, space, naval, and sim games:
- **Battle HUD H5:** Shrink H4's command deck by **~38%** (from `280 px` / `28.5%` of viewport height in H4 down to `~190 px` / `17.6%` at 1080p) by fusing ship hull sections, thinning shield halo, and FTL-style move pips onto one top-down paper-doll, turning weapon rows into single-line arc-icon + big hit % + bar rows, and moving called-shot section picking directly onto a clickable target paper-doll.
- **Shipyard R5:** Keep R4's layout and depth, fix weapon arcs to **one clean 120 deg cone per weapon** from its side plus **one clean all-round flak ring**, restore **R3A's warm drydock lighting** on the bottom-left fleet cards, turn armament rows into icon + 2-3 aligned figures + mini range bar (full breakdown on hover), and fix R4's two real-data slips (`ARMOR 30%` for `cathedral`, not `20%`; Oath lance `60%` shield pierce, not armour pierce).

---

## 1. Broad Cross-Genre UI Research (Patterns Taken, No Copied Art)

We surveyed 15 tactical, strategy, space-combat, naval, and simulation UIs to see how the strongest games pack hull, section damage, shields, movement, weapon arcs, and hit odds into minimal space without turning into spreadsheets.

### A. Unit Paper-Doll (Hull + Sections + Shield + Move in One Graphic)

| Game | Specific UI pattern | How we adapt it (zero copied art) |
|---|---|---|
| **BattleTech (2018)** | Anatomical **paper-doll silhouette** combining outer defense and internal section integrity in one compact shape (`white/bone` intact -> `amber` damaged -> `dark/red` destroyed), with exact section HP hidden until hover. | **H5 Player & Target paper-dolls:** One top-down ship silhouette encodes `PROW / MID / ENG` condition directly inside the hull, deleting H4's entire lower section-text row (~95 px saved). |
| **MechWarrior 5** | High-contrast 3-step structural damage coloration on a single cockpit schematic readable in peripheral vision without reading numbers. | Keeps H5 section states instant-read even at ~48 px hull height: solid bone (`PROW` intact), warm amber fill (`MID` damaged), hollow crimson outline + breach hatch (`ENG` broken). |
| **Elite Dangerous** | **Concentric shield ring around the ship hologram** that visibly dims and thins as shield strength drops, keeping shield status fused to the ship instead of a separate bar row. | **H5 thinning shield outline:** One Glacier (`#92b8e8`) outline wraps the silhouette (honoring R450: ONE shared shield pool, never 4 independent shield bars) and visibly thins/fades as `shp/shMax` drops (shown at `42/60`). On the target, a thickened prow segment signals prow catch (`7` of `9`). |
| **FTL: Faster Than Light** | **Discrete square system pips** with red/crossed locked slots when a subsystem is broken, teaching the penalty visually with zero words. | **H5 Move pips:** Tucked into the lower edge of the player paper-doll well: `1` lit bone pip + `2` darkened crossed slots (showing why broken `ENG` cut a 3-move battleship down to 1 move). |
| **Starsector** | Recognizable top-down ship silhouette paired directly with localized armor/shield feedback at compact scale. | Uses the real `V17_37` top-down Bastion silhouette in H5/R5 and real Raider silhouette in H5 so fleet identity reads at a glance. |
| **World of Warships** | Compact bottom-left **ship-orientation + hull-status indicator** fusing facing, broadside awareness, and damage into one tight footprint. | Confirms that a single horizontal ship well can hold hull, shield, sections, and move pips without stacking extra text tiers. |

### B. Compact Hit Odds, Weapon Rows, and Firing Arcs

| Game | Specific UI pattern | How we adapt it (zero copied art) |
|---|---|---|
| **XCOM 2** | **One large tabular hit %** paired with a crisp segmented odds bar and a tight bottom row of beveled icon buttons; full aim math stays behind a hover toggle. | **H5 Weapon rows:** Each bearing weapon ends in one big bold `%` (`44%`, `54%`) + short recessed segmented bar; `"Up to 5 hexes · Best at 3"` and `"to hit"` are cut completely (hover shows `hitWhy`). |
| **Gears Tactics** | High-clarity **icon + single-number stat chips** for defense/evasion/armor and bold range/action contrast with zero prose clutter. | **H5 Target bay:** Replaces `"Armour 5%  Evasion 28"` text with two compact beveled icon chips (`[Plate] 5%`, `[Evade] 28`). |
| **Battlefleet Gothic: Armada (1 & 2)** | **Directional firing-arc wedge glyphs** (fore cone, port/starboard broadsides, 360 deg turret) and crisp range/arc cones tied directly to the ship diagram. | **H5 & R5 firing-arc icons** replace boxy `L`/`R` letters and text labels (`Port`, `Starboard`, `Fore`, `All round`). **R5 diagram** draws one clean cone per weapon from its flank. |
| **Battlestar Galactica Deadlock** | Clean single-wedge firing arcs with distinct **optimal-range sub-arcs** inside each cone, never overlapping per-barrel clutter. | **R5 weapon-arc diagram:** One 120 deg cone per flank battery (`30` to `150 deg` off bow) with one crisp dashed optimal-range arc at 3 hexes (and 6 hexes inside the 7-hex Fore lance cone). |
| **Armored Core VI** | Scannable **aligned micro-bars + headline figures** in the garage so players compare weapons vertically in 0.3 seconds, leaving full formulas to inspect/hover. | **R5 Armament rows:** Aligned columns of `[Arc icon] Name | [Volley dmg] | [7-tick optimal/max range bar] + [Max range] | [Base acc %]`, cutting every multi-line description sentence. |

### C. Target Paper-Doll & Direct Section Aiming

| Game | Specific UI pattern | How we adapt it (zero copied art) |
|---|---|---|
| **Phoenix Point** | **Direct body-part targeting** on the enemy visual itself (selecting a limb/part highlights that zone directly rather than a disconnected button bar). | **H5 Target paper-doll:** Clicking `PROW`, `MID`, or `ENG` directly on the Raider silhouette selects the called shot (shown with a crisp bone targeting reticle on `MID`), deleting H4's entire `[PROW] [MID] [ENG]` button row. |
| **Nexus: The Jupiter Incident** | Clear **subsystem targeting states** (intact / damaged / destroyed) plus distinct weapon-role icons (shield-pierce vs flak/PD) so weapon purpose reads without prose. | **R5 Armament icons:** Replaces `"Pierces armour"` (wrong in R4) and `"Shoots down torpedoes and fighters"` with compact role badges (`[Shield-pierce] 60%` on Oath lance, `[PD]` on Spark flak). |
| **Into the Breach** | **Ruthless resting-HUD minimalism** keeping >= 80% of the screen open for the tactical board; short badges only, full rules on hover. | Drives the **~38% H5 deck height cut** and trims H4's `"Blocked by station · Odds if clear"` down to a compact `[!] Station blocks LOS` badge (with clear-lane odds explained on hover). |

### D. Material Depth, Lighting, and What to Avoid

| Game | Specific UI pattern | How we adapt it (zero copied art) |
|---|---|---|
| **HighFleet & Frostpunk** | **Machined physical instrument depth:** recessed dark wells, chamfered metal bezels, top edge catchlights, cast shadows beneath raised buttons, and warm amber-over-charcoal contrast. | Preserves and sharpens H4/R4's warm iron-charcoal matte hardware feel and restores **R3A's warm overhead drydock lighting** on R5's bottom-left fleet cards (nothing flat or web-like). |
| **Homeworld 3** | Calm, disciplined **thin vector telemetry lines** and minimal chrome that never fight the 3D fleet scene. | Keeps R5's schematic callout lines, single flak ring, and H5's left fleet rail crisp and restrained so the 3D ships stay the centerpiece. |
| **Stellaris (cautionary lesson)** | *Avoid:* dense spreadsheet weapon tables and verbose stat prose in the Ship Designer. *Take:* weapon role icons + 2-3 decisive headline stats on the surface, full math on hover. | Guides R5's armament rewrite: 2-3 visual numbers per row, zero full-sentence weapon descriptions on the resting panel. |

---

## 2. Battle HUD H5 Refinement Spec (H4 -> H5)

### Deck Height Budget
- **H4 measured (`battle_hud_H4.png`, 1920x1080):** The game viewport sits at `y = 0..981` (`982 px` above the provenance bar). H4's command deck runs from `y = 655` to `y = 935` = **`280 px`** (`28.5%` of viewport, or `~308 px` at full 1080p).
- **H5 target:** **`~190 px` at full 1080p** (`17.6%` of screen height; `~173 px` in a 982 px viewport), taking back **~38%** (more than one-third) of H4's deck height for the 3D hex battlefield while keeping every physical bevel, recessed well, and button cast shadow.
- **Unchanged above the deck:** Exact H1/H4 battlefield framing, `ROUND 2 / YOUR TURN` plate, `YOUR FLEET` left rail (`Resolve of the Reach` Acting, `Cinder Vow` Ready, `Cold Watch` Ready), and top-right `ASHFALL HULLBREAKERS` header.

### What to Cut, What Becomes an Icon or Bar, and Where Each Thing Sits

| Bay | Cut from H4 | Becomes icon, schematic, or bar in H5 | Where it sits |
|---|---|---|---|
| **1. Player Ship (`RESOLVE OF THE REACH`)** | Three stacked `Hull / Shield / Move` text-and-bar rows; entire lower `PROW Intact / MID Damaged / ENG Broken` text strip (~95 px saved). | **Top-down Bastion paper-doll** (`V17_37` silhouette pointing right) with 3 hull zones filled by condition (`PROW` full bone = intact, `MID` partial warm amber = damaged, `ENG` hollow dark-crimson outline + breach hatch = broken). One **Glacier (`#92b8e8`) shield outline** wraps the silhouette and **thins as the pool drops** (shown at `42/60`, 70% thickness/opacity). **Move as FTL-style pips** (`1` lit bone pip + `2` darkened crossed slots for broken `ENG`). | Top header strip: `RESOLVE OF THE REACH` left; compact tabular `136/220` (bone) and `42/60` (Glacier) right. Recessed dark well below: horizontal paper-doll with subtle `PROW / MID / ENG` zone ticks, thinning Glacier shield halo around it, and the 3 move pips tucked into the lower-right corner of the same well (no extra row). |
| **2. Weapons** | Every second-line range sentence (`"Up to 5 hexes · Best at 3"`, `"Up to 7 hexes · Best at 6"`, `"Up to 2 hexes"`), `"to hit"` suffix words, and boxy `L`/`R` letters. Full range, optimal range, falloff, and `hitWhy` breakdown move to hover. | **4 tight single-line icon rows** separated by shallow grooves. Left: `20x20` directional **firing-arc icon** (Port wedge, Starboard wedge, Fore cone, All-round flak ring). Center: weapon name (`Heavy sear flank battery`, `Oath lance`, `Spark flak`). Right: **one large bold hit %** (`44%`, `54%`) + short recessed segmented odds bar; unavailable weapons show a muted status chip (`OUT OF ARC`, `OUT OF RANGE`) with no bar. | Full width of Bay 2, 4 evenly spaced single-line rows (`~34 px` each at 1080p), zero wrapping or truncation. |
| **3. Target (`HULLBREAKER RAIDER`)** | Prose stats line (`"Hull 26 / 26  Armour 5%  Evasion 28"`), standalone blue cone + `"Prow shield 9 / 9 · catches 7"` sentence, entire separate `[PROW] [MID] [ENG]` button row below, and verbose `"Called shot · -10 accuracy · +15 crit chance"` line. | **Matching top-down Raider paper-doll** (pointing left) with directly clickable `PROW / MID / ENG` hull zones (`MID` actively selected by a crisp bone targeting reticle right on the middle section) and a Glacier shield outline thickened along the prow (`9/9`, tiny `7` catch tick). **Two beveled icon chips** for armour (`[Plate] 5%`) and evasion (`[Evade] 28`). Compact `-10% AIM  +15% CRIT` pill and slim terracotta `[!] Station blocks LOS` badge. | Top header strip: `HULLBREAKER RAIDER` left; `26/26` (bone) and `9/9` (Glacier) right. Left half of bay: recessed well with clickable target paper-doll (`MID` targeted). Right half: `[Plate] 5%` and `[Evade] 28` icon chips above `-10% AIM  +15% CRIT`, with `[!] Station blocks LOS` tucked cleanly along the bottom edge. |
| **4. Orders** | Excess vertical margin between `END SHIP` and the 6 order buttons. | Same raised iron-charcoal beveled buttons with cast shadows, single saturated ember `END SHIP` button at top, and all 6 original icon orders (`Brace`, `Surge`, `Turn left`, `Turn right`, `Fire for Effect`, `Undo`) tightened into a clean 3x2 grid. | Far right bay, matching the `~190 px` deck height cleanly. |

### Verified Real Game Values for Battle HUD H5
All figures come directly from `godot/rules/data/tables.json` and `godot/rules/rules.gd`:
- **Player ship:** `Resolve of the Reach` (`HULLS.cathedral`, Mk I, `voidsworn`, `aim = 0`).
  - **Hull & sections (`rules.gd:1544`):** Max `220` (`PROW` `66`, `MID` `99`, `ENG` `55`). Wounded state shown: `PROW` `66/66` (intact), `MID` `70/99` (damaged), `ENG` `0/55` (broken) -> total **`136/220`**.
  - **Shield pool (`rules.gd:646`):** Max `30 * 2 (SHIELD_POOL_MULT) = 60`. Shown at **`42/60`** (70% pool, making the thinning Glacier outline clearly readable).
  - **Move (`rules.gd:1546, 2017, 4074`):** Base battle speed `2 + 1 = 3`. Broken `ENG` sets `st.engine = speed - 1 = 2`, leaving `max(1, 3 - 2) = 1` move pip (`1` lit pip + `2` crossed crippled slots).
- **Target ship:** `Hullbreaker raider` (`HULLS.c_raider`, `corsair`, Sector 1 scaled as in `shot5`/H4).
  - **Hull:** `26/26`. **Armour:** `5%` (`ar = 0.05`). **Evasion:** `28` (`ev = 28`).
  - **Shield pool:** `9/9`; prow coverage `SHIELD_COV.Frigate[0] (0.85) + SHIELD_COV_FAC.corsair[0] (-0.05) = 0.80` -> catches `round(9 * 0.80) = 7`.
- **Hit chances (`rules.gd:_hitChance_raw` + `CALLED_SHOT`):** Distance `d = 4` hexes (clear-lane preview; station blocks LOS), target stationary (`motionHit = +10`), `MID` called shot active (`-10` aim, `+15%` crit):
  - **Heavy sear flank battery (Port, in arc):** `W.hbattery.acc (72) + las (+4) - 1 hex over opt 3 * fall ceil(8/2) (4) - target ev (28) + target still (+10) = 54%`, minus `MID` called shot (`-10`) = **`44%`** (replaces H4's unadjusted `72%`).
  - **Heavy sear flank battery (Starboard):** **`OUT OF ARC`**.
  - **Oath lance (Fore, in arc):** `W.lance.acc (82) - 0 over opt 6 - target ev (28) + target still (+10) = 64%`, minus `MID` called shot (`-10`) = **`54%`** (replaces H4's inverted `64%`).
  - **Spark flak (Turret, range 2):** **`OUT OF RANGE`** (range 2 < distance 4; point defense).

---

## 3. Shipyard R5 Refinement Spec (R4 -> R5)

### What Stays from R3A / R4
- Exact 3-zone drydock layout: top `SHIPYARD` header, center `DRY DOCK | HULL BROKER | REFIT MARKET` tabs, top-right `CREDITS 212`, `COMMAND POINTS 10/10` (`5 + 3 + 2`), `REPAIR FLEET (FULL)`, `REFIT HOLD (1)`.
- Warm-lit central 3D gantry showcase of `Resolve of the Reach` in the obsidian-charcoal drydock.
- Warm iron-charcoal inspector console with real physical bevels, captain strip (`VESPER · Lieutenant Ilse Maddox`), 4 stat tiles, recessed schematic well, armament + action split, and full-width ember `LEAVE SHIPYARD` bar.

### Five Targeted Refinements (R4 -> R5)

| Area | Cut / Fix from R4 | Becomes in R5 | Real data source |
|---|---|---|---|
| **1. Flank weapon arcs** | Cut R4's 5 overlapping orange cones on each flank (drawn per gun barrel). | **ONE clean 120 deg cone per flank weapon** (`30` to `150 deg` off the bow), originating smoothly from each side: one Starboard cone (top, ship facing left) and one Port cone (bottom), radius 5 hexes with one crisp dashed optimal ring at 3 hexes. Keep Oath lance as ONE clean 120 deg Fore cone (`-60` to `+60 deg`), radius 7 hexes with dashed optimal ring at 6 hexes. | `tables.json HULLS.cathedral.w`: `["hbattery","P"]`, `["hbattery","S"]`, `["lance","F"]`; `rules.gd:_in_arc_angle`. |
| **2. Flak ring** | Cut R4's two overlapping grey circles (drawn per flak mount). | **ONE clean 360 deg all-round ring** centered on midship, radius 2 hexes, cleanly labelled `Spark flak`. | `tables.json HULLS.cathedral.w`: one `["flak","T"]` entry, `r = 2`. |
| **3. Fleet-card lighting** | Replace R4's flat cold dark-grey renders on the 3 bottom-left fleet cards (`CINDER VOW`, `COLD WATCH`, `RESOLVE OF THE REACH`). | Restore **R3A's warm overhead amber/bronze drydock lighting** on the three fleet-card ships, keeping crisp bone `Hull` and Glacier `Shield` bars below each ship. | Ryan Dec 7 note; R3A reference on `shipyard_sheet.png`. |
| **4. Armament rows** | Cut dense multi-line prose (`"5 shots x 7 damage · 5 hexes · Best at 3"`, `"Pierces armour"`, `"Shoots down torpedoes and fighters"`). Full shot breakdown, falloff, and crit move to hover. | **4 aligned icon + 2-3 number + mini range-bar rows:**<br>- Port `Heavy sear flank battery`: `[Port arc]` `[Volley] 35` · `[Range bar 3/5] 5` · `76%`<br>- Stbd `Heavy sear flank battery`: `[Stbd arc]` `[Volley] 35` · `[Range bar 3/5] 5` · `76%`<br>- Fore `Oath lance`: `[Fore arc]` `[Volley] 20` `[Shield pierce] 60%` · `[Range bar 6/7] 7` · `82%`<br>- Turret `Spark flak`: `[Flak ring]` `[Volley] 9` `[PD icon]` · `[Range bar 2/2] 2` · `80%` | `tables.json W` + `FAC_WTRAIT.voidsworn` (`las`: `+4` acc -> `76%`, `5 x 7 = 35`; `lance`: `1 x 20 = 20`, `pierce = 0.6`, `acc = 82`; `flak`: `3 x 3 = 9`, `r = 2`, `acc = 80`). |
| **5. Real stat corrections** | Fix R4's `ARMOR 20%` (Vigil cruiser's armor) and `"Pierces armour"` on Oath lance. | Correct `ARMOR` tile to **`30%`** (`HULLS.cathedral.ar = 0.30`) and label Oath lance's icon/hover as **`60%` shield pierce** (`W.lance.pierce = 0.6` cuts shield absorption in `rules.gd:_expected_absorbed`). Keep `SPEED 2`, `TURNS 1`, `COMMAND 5`, `HULL 220/220`, `SHIELD 60`. | `tables.json HULLS.cathedral`, `W.lance`; `rules.gd:3737`. |

---

## 4. Delivered Concept Panels, Comparison Sheets, and Verification Notes

All panels and comparison sheets are delivered under `docs/shots/issue-3282-neon/` (image generation only; packaging adds only borders, bold condensed headers, `"concept, not in game"` labels, and native-pixel close crops):

- `docs/shots/issue-3282-neon/battle_hud_H4_H5_sheet.png` (`2608x792`, artwork row `720 px` tall, H4 left vs H5 right, labelled `concept, not in game`)
- `docs/shots/issue-3282-neon/battle_hud_H5.png` (`1920x1080`, full Battle HUD H5 concept panel, labelled `concept, not in game`)
- `docs/shots/issue-3282-neon/battle_hud_H5_ship_weapons.png` (`722x186`, native-pixel close crop of Bay 1 player paper-doll, thinning Glacier shield, FTL move pips, and Bay 2 single-line weapon rows)
- `docs/shots/issue-3282-neon/battle_hud_H5_target_orders.png` (`658x186`, native-pixel close crop of Bay 3 target Raider paper-doll with `MID` reticle, armour/evasion icon chips, and Bay 4 orders)
- `docs/shots/issue-3282-neon/shipyard_R4_R5_sheet.png` (`2608x792`, artwork row `720 px` tall, R4 left vs R5 right, labelled `concept, not in game`)
- `docs/shots/issue-3282-neon/shipyard_R5.png` (`1920x1080`, full Shipyard R5 concept panel, labelled `concept, not in game`)
- `docs/shots/issue-3282-neon/shipyard_R5_diagram.png` (`450x324`, native-pixel close crop of `ARMOR 30%`, single flank weapon cones, wide fore lance cone, and single dashed flak ring)
- `docs/shots/issue-3282-neon/shipyard_R5_armament.png` (`450x308`, native-pixel close crop of compact icon-led armament rows and action dock)
- `docs/shots/issue-3282-neon/shipyard_R5_fleet_cards.png` (`692x214`, native-pixel close crop of warm R3A-lit bottom-left fleet cards)

### Measured Verification & Transparent Generation Notes
- **H5 deck height reduction:** Measured `138 px` of `768 px` (**18.0%** of frame height) vs H4's `280 px` of `982 px` (**28.5%** of viewport height), reclaiming **37.0%** of H4's deck height back to the 3D hex battlefield (exceeding the one-third target).
- **RULEBOOK 6.9a check:** Both repainted panels keep richly authored/textured space lighting, gantry lamps, thruster plumes, and matte machined panel bevels with zero plain code-shape glow blobs or fuzzy neon halos.
- **Image-gen micro-artifact notes (for real Godot UI implementation):**
  - Battle HUD H5 is pure untouched image generation at the compressed 18% deck height; minor micro-text drift remains at native `1376x768` (`42 / G0` for `42 / 60`, `+15% GRIT` for `+15% CRIT`, `Station Dlocks LOS` for `Station blocks LOS`, Bay 2's Port/Starboard glyphs read as stepped triangles rather than smooth pie wedges, and `Turn left` dropped its arrow icon in the final compact pass). In live Godot UI, all labels and directional arc icons render from crisp vector/font assets cleanly.
  - Shipyard R5 combines two aligned image-generated passes (Attempt 1's clean fleet cards, `ARMOR 30%`, and crisp armament rows with Attempt 2's pixel-aligned wide-lance/clean-label schematic well; zero hand-drawn pixels). A tiny micro-serif on `ENG` (`ENC`) and `+119 crealts` remain at native crop resolution; live Godot fonts will render them cleanly.

---

## 5. Run 3: Contextual Battle HUD Options (H6-A, H6-B, H6-C) and Rules-Exact Shipyard R6

Refs #3282, #3224 (Ryan Dec 8 05:50 UTC feedback on H5 and R5).

### Battle HUD H6: Moving Target Info onto the Clicked/Hovered Ship (Three Options Beside H5)

All three H6 options preserve H5's warm iron-charcoal matte metal, real bevel depth, left `YOUR FLEET` rail, `ROUND 2 / YOUR TURN` and `ASHFALL HULLBREAKERS` headers, single orange `END SHIP`, and 6 icon orders, while **removing the permanent Target bay from the bottom bar** so both bottom corners open back up to the 3D space battlefield.

| Option | Interaction pattern | Permanent bottom dock size (on 1376x768) | Permanent screen area vs H5 (`18.0%`) | Screen freed vs H5 at rest | Notes & trade-offs |
|---|---|---|---|---|---|
| **H5 (Baseline)** | Full-width 4-bay permanent bottom bar | `1376 x 138` (`100% w x 18.0% h`) | `18.0%` | Baseline | Always visible, but target bay occupies ~28% of the bottom bar even when no enemy is selected. |
| **H6-A (Click Card)** | Bottom bar keeps only active ship paper-doll, move pips, compact weapon icons, and orders. Clicking an enemy opens a compact beveled Target Card anchored beside that ship with a thin leader line; click `PROW / MID / ENG` on the card's silhouette to call the shot. | `930 x 108` (`67.6% w x 14.1% h`, centered) | `9.5%` | **47.2% less deck area** (**+8.5% total screen** freed; still **+4.1%** more open screen even with the ~4.4% Target Card open) | Clean, familiar PC tactics pattern (closest to XCOM/BattleTech); zero hover pop-in noise while panning. |
| **H6-B (Hover Then Pin)** | Ultra-compact centered dock. Hovering any ship floats a light 1-line Hover Pill (`CINDER VOW · 135/135 · SH 40/40 · Click to pin`); clicking pins the full Target Card (`[ESC]` + ember pin badge) beside the ship; `Esc` or empty click closes it. | `890 x 104` (`64.7% w x 13.5% h`, centered) | `8.8%` | **51.3% less deck area** (**+9.2% total screen** freed at rest) | **Recommended all-round default:** instant 1-line glance on hover across the whole fleet without clicking, plus rock-solid pinned called-shot controls when you commit. |
| **H6-C (Radial Target Ring + Slim Mini-Deck)** | Slimmest centered mini-dock with 2x2 weapon icon tiles (`44%`, `ARC`, `54%`, `RNG`). Clicking an enemy opens a machined warm iron-charcoal **Radial Target Ring** directly around the target ship (ship stays visible in the open ring center!), with thickened Glacier prow-shield catch arc (`7`), curved clickable `PROW / MID / ENG` petals, and a docked `Flank 44% · Lance 54% · [!] Station blocks LOS` strip. | `880 x 100` (`64.0% w x 13.0% h`, centered) | `8.3%` | **53.7% less deck area** (**+9.7% total screen** freed at rest) | **Boldest diegetic option:** zero rectangular popup box covering nearby hexes; eye stays locked directly on the target ship in 3D space. |

### Shipyard R6: Real `rules.gd` Arcs, `30-60 deg` Overlap, Shared `2 : 5 : 7` Scale, and Labelled Armament

Fixes all three issues Ryan flagged on R5:
1. **Real `_in_arc_angle` firing arcs with visible `30-60 deg` overlap (`godot/rules/rules.gd:362-368`):**
   - `Oath lance` (Fore, `arc == "F"`): `abs(a) <= 60.5` -> **`-60` to `+60 deg`** off the bow (`120 deg` cone).
   - `Heavy sear flank battery · Starboard` (`arc == "S"`): **`+30` to `+150 deg`** off the bow (`120 deg` cone).
   - `Heavy sear flank battery · Port` (`arc == "P"`): **`-30` to `-150 deg`** off the bow (`120 deg` cone).
   - Because Fore extends to `+/-60 deg` and each flank begins at `+/-30 deg`, **Oath lance and each Heavy sear broadside overlap between `30` and `60 deg` off the bow on both sides** out to 5 hexes. R6 highlights both 30-degree overlap wedges in a brighter warm-amber double layer, explicitly labelled `30-60 deg overlap`.
2. **One shared hex-distance scale (`tables.json W`) with faint concentric rings (`2`, `5`, `7`) and a 2-hex Spark flak ring clearing the hull:**
   - `Resolve of the Reach` (`HULLS.cathedral`, `size 0.95`) is a 1-hex ship (not in `TWO_HEX_CLS`), oriented bow-left into the Fore lance cone.
   - Faint concentric hex rings show exact relative reach: **`Spark flak` = `2` hexes** (all-round dashed point-defence ring reaching past the hull), **`Heavy sear` flanks = `5` hexes** (dashed optimal arc at `3`), and **`Oath lance` = `7` hexes** (dashed optimal arc at `6`).
3. **Plainly labelled armament rows (no unlabelled raw numbers):**
   - Header micro-legend: `VOLLEY · RANGE · BASE HIT`.
   - Every row labels each figure directly (`35 dmg · Range 5 (best 3) · 76% hit`, `20 dmg · 60% shield pierce · Range 7 · 82% hit`, `9 dmg (3x wings/torp) · Range 2 · 80% hit`), with full shot-count, falloff, and crit details on hover.

### Verified Real Game Values Audit (`tables.json` and `rules.gd`)

Every number drawn across H6-A, H6-B, H6-C, and R6 was verified directly against `godot/rules/data/tables.json` and `godot/rules/rules.gd`:

| Entity / Stat | Value drawn | Exact rule / table source |
|---|---|---|
| `Resolve of the Reach` (`cathedral`, Mk I, `voidsworn`) | Hull `220` (`PROW 66`, `MID 99`, `ENG 55`; wounded battle state `136/220` = `66 + 70 + 0`), Shield `60` (`42/60` in battle), Armor `30%`, Speed `2` (battle `3`; `ENG` broken -> `1` move pip), Turns `1`, Command `5`, Ev `0` | `tables.json HULLS.cathedral`, `SHIELD_POOL_MULT = 2`; `rules.gd:646, 1544-1546, 2017, 4074` |
| `Cinder Vow` (`penitent`, Hover Pill in H6-B) | Hull `135/135`, Shield `40/40` (`sh 20 * 2`), Command `3` | `tables.json HULLS.penitent`, `SHIELD_POOL_MULT = 2` |
| `Cold Watch` (`harrow`) | Hull `85`, Shield `28` (`sh 14 * 2`), Command `2`; Fleet CP `5 + 3 + 2 = 10/10` | `tables.json HULLS.harrow` |
| `Hullbreaker raider` (`c_raider`, `corsair`, Sector 1 scaled) | Hull `26/26`, Shield `9/9`, Prow catch `7` (`round(9 * (0.85 - 0.05))`), Armour `5%`, Evasion `28` | `tables.json HULLS.c_raider`, `SHIELD_COV.Frigate`, `SHIELD_COV_FAC.corsair`; `rules.gd:377-395` |
| `Heavy sear flank battery` (Port / Starboard) | `5 shots x 7 dmg = 35 dmg`, `Range 5 (best 3)`, base hit `76%` (`acc 72 + 4 las`), falloff `4%/hex` (`ceil(8/2)`), crit `6%`, arcs `30-150 deg` / `-30 to -150 deg`; battle hit vs Raider at `d = 4`, still (`+10`), `MID` called shot (`-10`) = **`44%`** | `tables.json W.hbattery`, `FAC_WTRAIT.voidsworn`; `rules.gd:215, 366-367, 3360-3440` |
| `Oath lance` (Fore) | `1 shot x 20 dmg = 20 dmg`, `60% shield pierce`, `Range 7 (best 6)`, base hit `82%`, falloff `6%/hex`, crit `10%`, arc `-60 to +60 deg`; battle hit vs Raider at `d = 4`, still (`+10`), `MID` called shot (`-10`) = **`54%`** | `tables.json W.lance`; `rules.gd:365, 3360-3440, 3737` |
| `Spark flak` (All round, Point defence) | `3 shots x 3 dmg = 9 dmg`, `3x` vs fighters/torpedoes (`vsSq 3`), `0.6x` vs ships (`vsCap 0.6`), `Range 2`, base hit `80%`, `360 deg` all round | `tables.json W.flak`; `rules.gd:363` |
| Called shot (`MID`) | `-10%` aim, `+15%` crit chance | `tables.json CALLED_SHOT`; `rules.gd:4277, 4389` |

### Run 3 Delivered Files (`docs/shots/issue-3282-neon/`)
- `battle_hud_H5_H6A_sheet.png` (`2608x792`, 720 px artwork row: H5 vs H6-A Click Card)
- `battle_hud_H6A.png` (`1920x1080`), `battle_hud_H6A_card.png` (`535x242`), `battle_hud_H6A_dock.png` (`956x160`)
- `battle_hud_H5_H6B_sheet.png` (`2608x792`, 720 px artwork row: H5 vs H6-B Hover Then Pin)
- `battle_hud_H6B.png` (`1920x1080`), `battle_hud_H6B_hover_pin.png` (`765x269`)
- `battle_hud_H5_H6C_sheet.png` (`2608x792`, 720 px artwork row: H5 vs H6-C Radial Target Ring)
- `battle_hud_H6C.png` (`1920x1080`), `battle_hud_H6C_ring.png` (`455x466`), `battle_hud_H6C_dock.png` (`907x152`)
- `shipyard_R5_R6_sheet.png` (`2608x792`, 720 px artwork row: R5 vs R6 Exact Rules Arcs & Labelled Armament)
- `shipyard_R6.png` (`1920x1080`), `shipyard_R6_diagram.png` (`450x324`), `shipyard_R6_armament.png` (`450x308`)

**RULEBOOK 6.9a & generation notes:** All four Run 3 panels keep authored/textured space lighting, gantry haze, thruster plumes, and machined iron-charcoal bevels (zero plain code-shape glow blobs or neon halos). R6 combines pixel-aligned image-generated passes (`shipyard_r6` base + left-pointing bow/flak pass + clean `Cruiser · Mark II` / `+119 credits` passes; zero hand-drawn pixels). Minor small-font generative softening inside the narrow bottom docks (`42 / G0` on H6-A, `Turn left` missing its arrow icon on H6-C, soft `+119 credits` letters on R6) will render crisply from native Godot vector/font assets in implementation.

---

## 6. Run 4 Update: Battle HUD H7 Split-Cluster Options (Zero Circles)

See [ui_h7_1208.md](ui_h7_1208.md) for the full Run 4 split-HUD review, `Ryan's bar` checklist, screen-space comparison against H5 (`45.3%` to `49.2%` permanent deck area freed at Godot scale), and the 12 new `h7_*` concept panels, 720 px comparison sheets beside H6-B, and firing-moment close crops under `docs/shots/issue-3282-neon/`. All Run 4 numbers reuse the exact verified `tables.json` and `rules.gd` values listed in Section 5 above (`136/220` hull, `42/60` shield bar, `1/3` broken-engine move pips, `44%` Port Heavy sear, `54%` Fore Oath lance, Raider `26/26`, `9/9`, `Prow 7`, `5%` armour, `28` evasion, `-10% AIM / +15% CRIT`). Pick: **H7-B (BattleTech split corners, open bottom center)**.

---

## 7. Run 5 Update: Battle HUD H8 Compact Blends (H8-1 to H8-5)

See [ui_h8_1208.md](ui_h8_1208.md) for the full Run 5 review, `Ryan's bar` checklist, exact footprint table (`7.7%` to `9.5%` screen area, freeing `50%` to `66%` vs H7-A/B and `47%` to `57%` vs H5), and the 16 new `h8_*` panels, 4x2 `720 px` master comparison sheet (`h8_all_vs_h7_sheet.png`), and firing-moment/module close crops under `docs/shots/issue-3282-neon/`. All Run 5 numbers use the exact verified `tables.json` and `rules.gd` values listed in Section 5 above (`136/220` hull, `42/60` shield bar, `1/3` broken-engine move pips, `44%` Port Heavy sear, `54%` Fore Oath lance, Raider `26/26`, `9/9`, `Prow 7`, `5%` armour, `28` evasion, `-10% AIM / +15% CRIT`). Pick: **H8-1 (Compact BattleTech corners, 9.4% screen, 56% open center)**; close runner-up **H8-2 (Open center + low side-by-side right pair, 9.5% screen)**.
