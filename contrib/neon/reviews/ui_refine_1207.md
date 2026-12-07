Model: gemini-4-neon

# UI Refinement Spec: Battle HUD H5 and Shipyard R5

Refs #3282, #3224. Concept spec and visual targets (not in game).

**Pick:** Keep the warm iron-charcoal surface depth, bone lettering, Glacier shield blue (`#92b8e8`), and single saturated ember action (`#ff8a3a`) from H4 and R4, then replace stacked text rows with compact visual schematics:
- **Battle HUD H5:** Shrink H4's command deck by **~38%** (from `280 px` / `28.5%` of viewport height in H4 down to `~190 px` / `17.6%` at 1080p) by fusing ship hull sections, thinning shield halo, and move pips onto one top-down paper-doll, turning weapon rows into single-line icon + big hit % + bar rows, and moving target section picking directly onto a clickable target paper-doll.
- **Shipyard R5:** Keep R4's layout and depth, fix weapon arcs to **one cone per weapon** from its flank (plus **one clean all-round flak ring**), restore **R3A's warm drydock lighting** on the bottom-left fleet cards, turn armament rows into icon + 2-3 numbers + mini range bar (full breakdown on hover), and correct R4's two real-data slips (`ARMOR 30%` for `cathedral`, not `20%`; Oath lance `60%` shield pierce, not armour pierce).

---

## 1. Tactical UI Research (Patterns Taken, No Copied Art)

Four tactical strategy games solve the exact density problem Ryan flagged in H4 and R4:

| Reference game | Specific UI pattern used | What we take for Embers of the Hollow Sun |
|---|---|---|
| **BattleTech (2018)** | **Anatomical paper-doll** combining hull integrity and exposed/destroyed sections in one compact silhouette (`white/bone` intact -> `amber` damaged -> `dark/crimson` destroyed), paired with a single-line weapon list showing big hit % on the right and all modifier math deferred to hover; target evasion shown as a compact icon/pip chip instead of prose. | **Player and Target paper-dolls** in H5: one top-down silhouette encodes `PROW / MID / ENG` integrity directly inside the hull instead of spending an entire extra row on section text. Weapon hit math (`hitWhy`) stays on hover; resting rows show only the arc icon, weapon name, big hit %, and odds bar. |
| **XCOM 2** | **High-contrast hit % + immediate segmented shot bar** so the player's eye reads probability before text; **icon + single-number stat chips** for armour and defense; tight icon-led beveled ability tiles anchored to a low bottom bar. | **H5 Weapon rows** lead with an arc icon and end with a large tabular `%` + segmented bar. **H5 Target bay** turns `"Armour 5%  Evasion 28"` into two compact icon chips (`[Plate] 5%`, `[Evade] 28`). **Orders bay** stays a tight 3x2 grid of beveled icon buttons under `END SHIP`. |
| **Battlefleet Gothic: Armada (1 & 2)** | **Directional firing-arc wedges** as instant-read icons (fore cone, port/starboard broadside wedge, 360 deg ring) paired with hull and void-shield integrity wrapped directly around the ship schematic, plus **subsystem targeting** tied to the target display. | **H5 & R5 firing-arc icons** replace boxy `L`/`R` letters and text labels (`Port`, `Starboard`, `Fore`, `All round`). **H5 shield outline** wraps the paper-doll as one Glacier halo (honoring R450: one shared shield pool, never 4 separate shield bars) that visibly thins as the pool drops, with a thicker front arc indicating the target's prow shield catch. |
| **Into the Breach** | **Ruthless resting-HUD restraint** keeping the tactical board dominant (~80%+ open screen), **discrete movement pips** instead of `"Move 0 / 1"` bars/fractions, and zero explanatory sentences on the resting panel (all detail lives in hover tooltips). | **H5 deck height cut (~38% shorter)** giving the hex battlefield back to the player. **H5 Move pips** sit directly beside/under the player silhouette (`1` ready pip + `2` crippled slots when `ENG` is broken), eliminating a full progress bar row. **R5 armament rows** strip multi-line weapon sentences down to icons + volley damage + mini range bar + base accuracy. |

---

## 2. Battle HUD H5 Refinement Spec (H4 -> H5)

### Deck Height Budget
- **H4 measured (`battle_hud_H4.png`, 1920x1080):** Game viewport sits at `y = 0..981` (`982 px` above the caption bar). H4's command deck occupies `y = 655..935` = **`280 px`** (`28.5%` of viewport, or `~308 px` at full 1080p). The extra `PROW / MID / ENG` text tier, two-line weapon descriptions, and separate target button row inflate the deck by nearly a third.
- **H5 target:** **`~190 px` at full 1080p** (`17.6%` of screen height; `~173 px` in a 982 px viewport), reclaiming **~38%** of H4's deck height back to the 3D hex battlefield while keeping every panel bevel, inset well, and raised button shadow.
- **Unchanged above the deck:** Exact H1/H4 battlefield framing, `ROUND 2 / YOUR TURN` plate, `YOUR FLEET` left rail (`Resolve of the Reach` Acting, `Cinder Vow` Ready, `Cold Watch` Ready), and top-right `ASHFALL HULLBREAKERS` header.

### What Changes Bay by Bay

| Bay | Cut from H4 | Becomes icon, schematic, or bar in H5 | Where it sits |
|---|---|---|---|
| **1. Player Ship (`RESOLVE OF THE REACH`)** | Separate stacked `Hull`, `Shield`, and `Move` text-and-bar rows; entire lower `PROW Intact / MID Damaged / ENG Broken` strip (~95 px saved). | **Compact top-down Bastion paper-doll** pointing right with 3 hull zones filled by condition (`PROW` full bone = intact, `MID` partial warm amber = damaged, `ENG` hollow dark-crimson outline + breach hatch = broken). One **Glacier (`#92b8e8`) shield outline** wraps the silhouette and **thins as the shield pool drops** (shown at `42/60`, 70% thickness/perimeter, so the thinning cue is obvious at a glance). **Move as pips** (1 lit pip + 2 crossed crippled slots for broken `ENG`). | Top strip: ship name left, compact `136/220` bone hull figure and `42/60` Glacier shield figure right. Recessed center well: horizontal paper-doll silhouette with tiny `PROW / MID / ENG` micro-ticks on the zones, Glacier shield outline around it, and the 3 move pips tucked cleanly along the lower-right edge of the well. |
| **2. Weapons** | Every second-line range string (`"Up to 5 hexes · Best at 3"`, `"Up to 7 hexes · Best at 6"`, `"Up to 2 hexes"`), `"to hit"` suffix words, and boxy `L`/`R` letters. Full range, optimal range, falloff, and `hitWhy` breakdown move to hover. | **4 compact single-line icon rows** separated by thin horizontal grooves. Left: `20x20` directional firing-arc icon (Port wedge, Starboard wedge, Fore cone, All-round flak ring). Center: weapon name (`Heavy sear flank battery`, `Oath lance`, `Spark flak`). Right: **one large tabular hit %** (`44%`, `54%`) + short recessed segmented odds bar; unavailable weapons show a muted status chip (`OUT OF ARC`, `OUT OF RANGE`) with no bar. | Full width of Bay 2, 4 evenly spaced single-line rows (`~34 px` each), zero text wrapping or truncation. |
| **3. Target (`HULLBREAKER RAIDER`)** | Prose stats line (`"Hull 26 / 26  Armour 5%  Evasion 28"`), separate prow cone + `"Prow shield 9 / 9 · catches 7"` sentence, separate `[PROW] [MID] [ENG]` button row below, and verbose `"Called shot · -10 accuracy · +15 crit chance"` footer. | **Matching top-down Raider paper-doll** with directly clickable `PROW / MID / ENG` hull sections (`MID` actively selected via a crisp bone reticle/bracket on the middle section itself) and a Glacier shield outline thickened along the prow (`9/9`, catch `7`). **Two icon chips** for armour (`[Plate] 5%`) and evasion (`[Dodge] 28`). Compact called-shot tag (`-10% AIM  +15% CRIT`) and compact terracotta LOS chip (`[!] Station blocks LOS`). | Top strip: `HULLBREAKER RAIDER` left, `26/26` hull + `9/9` shield right. Middle: clickable target paper-doll on the left (with `MID` selected) and stacked `[Plate] 5%` + `[Dodge] 28` icon chips + `-10% AIM  +15% CRIT` tag on the right. Bottom edge: single slim `[!] Station blocks LOS` warning badge. |
| **4. Orders** | Excess vertical padding between `END SHIP` and the 6 order buttons. | Same raised iron-charcoal beveled buttons with cast shadows, single saturated orange `END SHIP` header button, and all 6 original icon orders (`Brace`, `Surge`, `Turn left`, `Turn right`, `Fire for Effect`, `Undo`) tightened into a compact 3x2 grid. | Far right bay, matching the new `~190 px` deck height with crisp spacing and full legibility. |

### Verified Real Game Values for Battle HUD H5
All numbers come directly from `godot/rules/data/tables.json` and `godot/rules/rules.gd`:
- **Player ship:** `Resolve of the Reach` (`HULLS.cathedral`, Mk I, `voidsworn`, `aim = 0`).
  - **Hull & sections (`rules.gd:1544`):** Max `220` (`PROW` `66`, `MID` `99`, `ENG` `55`). Wounded state shown: `PROW` `66/66` (intact), `MID` `70/99` (damaged), `ENG` `0/55` (broken) -> total **`136/220`**.
  - **Shield pool (`rules.gd:646`):** Max `30 * 2 (SHIELD_POOL_MULT) = 60`. Shown at **`42/60`** (70% pool, demonstrating the thinning Glacier outline).
  - **Move (`rules.gd:1546, 2017, 4074`):** Base battle speed `2 + 1 = 3`. Broken `ENG` sets `st.engine = speed - 1 = 2`, leaving `max(1, 3 - 2) = 1` move pip (`1` lit pip + `2` crippled slots).
- **Target ship:** `Hullbreaker raider` (`HULLS.c_raider`, `corsair`, Sector 1 scaled as in `shot5`/H4).
  - **Hull:** `26/26`. **Armour:** `5%` (`ar = 0.05`). **Evasion:** `28` (`ev = 28`).
  - **Shield pool:** `9/9`; prow coverage `SHIELD_COV.Frigate[0] (0.85) + SHIELD_COV_FAC.corsair[0] (-0.05) = 0.80` -> catches `round(9 * 0.80) = 7`.
- **Hit chances (`rules.gd:_hitChance_raw` + `CALLED_SHOT`):** Distance `d = 4` hexes (clear-lane preview; station blocks LOS), target stationary (`motionHit = +10`), `MID` called shot active (`-10` aim, `+15%` crit).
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

| Area | Problem in R4 | Refinement in R5 | Real data source |
|---|---|---|---|
| **1. Flank weapon arcs** | Drew 5 overlapping orange cones on each side (one per barrel mount), turning both broadsides into a tangled mesh. | Draw **ONE clean 120 deg cone per flank weapon** (`30` to `150 deg` off the bow), originating smoothly from each flank side: one Starboard cone (top, ship facing left) and one Port cone (bottom), scaled to 5 hexes with a single dashed optimal ring at 3 hexes. Keep Oath lance as ONE clean 120 deg Fore cone (`-60` to `+60 deg`), scaled to 7 hexes with dashed optimal ring at 6 hexes. | `tables.json HULLS.cathedral.w`: `["hbattery","P"]`, `["hbattery","S"]`, `["lance","F"]`; `rules.gd:_in_arc_angle`. |
| **2. Flak ring** | Drew two overlapping grey circles (one per flak mount). | Draw **ONE clean all-round circle** centered on the ship, scaled to 2 hexes, cleanly labelled `Spark flak`. | `tables.json HULLS.cathedral.w`: one `["flak","T"]` entry, `r = 2`. |
| **3. Fleet-card lighting** | Bottom-left fleet cards (`CINDER VOW`, `COLD WATCH`, `RESOLVE OF THE REACH`) used flat cold dark-grey renders that looked pasted-on compared to the warm drydock. | Restore **R3A's warm amber/bronze overhead drydock lighting** on the three fleet-card ships (matching the warm metallic finish of the main drydock ship and crisp bone/Glacier hull & shield bars below each ship). | Ryan Dec 7 note; R3A reference on `shipyard_sheet.png`. |
| **4. Armament rows** | Multi-line prose (`"5 shots x 7 damage · 5 hexes · Best at 3"`, `"Pierces armour"`, `"Shoots down torpedoes and fighters"`) made the lower inspector dense and hard to scan. | Compact **icon + 2-3 numbers + mini range bar** per row (full shot count, damage per shot, optimal range, falloff, and crit move to hover):<br>- **Heavy sear flank battery** (Port arc icon): `[Volley] 35` · `[Range bar 3/5] 5` · `76%`<br>- **Heavy sear flank battery** (Stbd arc icon): `[Volley] 35` · `[Range bar 3/5] 5` · `76%`<br>- **Oath lance** (Fore arc icon): `[Volley] 20` · `[Shield pierce] 60%` · `[Range bar 6/7] 7` · `82%`<br>- **Spark flak** (All-round ring icon): `[Volley] 9` · `[PD icon]` · `[Range bar 2/2] 2` · `80%` | `tables.json W` + `FAC_WTRAIT.voidsworn` (`las`: `+4` acc -> `76%`, `5 x 7 = 35`; `lance`: `1 x 20 = 20`, `pierce = 0.6`, `acc = 82`; `flak`: `3 x 3 = 9`, `r = 2`, `acc = 80`). |
| **5. Real stat corrections** | R4 displayed `ARMOR 20%` (Vigil cruiser's value) and `"Pierces armour"` on Oath lance. | Correct `ARMOR` to **`30%`** (`HULLS.cathedral.ar = 0.30`) and show Oath lance's real **`60%` shield pierce** (`W.lance.pierce = 0.6`, reduces shield absorption in `rules.gd:_expected_absorbed`). Keep `SPEED 2`, `TURNS 1`, `COMMAND 5`, `HULL 220/220`, `SHIELD 60`. | `tables.json HULLS.cathedral`, `W.lance`; `rules.gd:3737`. |

---

## 4. Concept Panels and Comparison Sheets

Concept panels will be delivered under `docs/shots/issue-3282-neon/` once image generation completes:
- `battle_hud_H5.png` (full 1920x1080 concept panel, labelled `concept, not in game`)
- `battle_hud_H4_H5_sheet.png` (H4 left vs H5 right, artwork row >= 720 px, labelled `concept, not in game`)
- `battle_hud_H5_ship_weapons.png` and `battle_hud_H5_target_orders.png` (native-pixel close crops of the compressed deck)
- `shipyard_R5.png` (full 1920x1080 concept panel, labelled `concept, not in game`)
- `shipyard_R4_R5_sheet.png` (R4 left vs R5 right, artwork row >= 720 px, labelled `concept, not in game`)
- `shipyard_R5_diagram.png`, `shipyard_R5_armament.png`, and `shipyard_R5_fleet_cards.png` (native-pixel close crops)
