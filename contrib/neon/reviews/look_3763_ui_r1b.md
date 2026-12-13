Verdict: FIX FIRST
Model: gemini-4-neon

# Neon Look Review: Issue 3763 UI R1 Reshoot at Main `52db0375`

- **Stage:** pre-merge capture, review, main `52db0375` (`52db0375ed9c2fd3bffceb0ac47b5ddb21f927dd`, PR #3764, Refs #3763)
- **Inputs inspected (fetched into `%TEMP%\relay_ui_r1b_1213`, never inside the worktree):**
  - `rcbailey12/voidsworn-relay-2` branch `pc-out-ui-r1-1213b` at `d8d6ea81103d9448efa4ea2d32a75f5e123736bc`, folder `relay_stage_ui_r1_1213b/`: before (`d7110691`) vs after (`52db0375`) sheets, 1:1 crops, three full `2560x1377` PNGs (`c1_shipyard.png`, `c2_shipyard_flagship_hull.png`, `03_3_enemy_clicked.png`), `README.txt`, and battle HUD `ui_check.txt` (`13 checks, 0 failed` at `2560x1377`, UI scale `1.275`).
  - Full set checked in `%TEMP%\relay_ui_r1b_1213_full` (`pc-out-ui_r1b_shots` at `73a88a3496ea6e13cdcfe7bcf421b5ab25d53302`, `out_20261212_235837_24771/`): confirmed clean `r1_campaign/log.txt`, `battle_hud/log.txt`, and unclipped `Quit the game` row in `06_7_menu_focus.png`.
- **Hold respected:** `#3350`, `#3352`, and `#3370` stay on the pre-playtest hold. Every fix named below is a tiny surgical patch in today's UI, not a redesign.

## Summary

The PR #3764 fixes themselves all work as intended: `03_3_enemy_clicked.png` now **PASSES** cleanly with zero overlap between the hover tip, `Terrain key`, and ship plates (`ui_check`: `13/13 PASS`), and `c1_shipyard.png` / `c2_shipyard_flagship_hull.png` both clear the `Preparing the sector...` loading cover to show the real SY-A Gantry shipyard.

Verdict is **FIX FIRST** because uncovering the real `c1` and `c2` shipyard screens reveals real text clipping compounded by an invisible scrollbar in today's UI:

1. In both `c1` and `c2`, the right inspector (`inspector_scroll`) slices the **`Full specs`** disclosure label down to an unreadable **3 px stub** at `(1916, 1168)-(1947, 1170)` right under `Turns 2`, above a `38 px` dead spacer gap before `Decommission`.
2. In `c2` (4 ships in fleet), the left rail (`market_scroll`) slices **`Harrow-class destroyer`** down to an unreadable **6 px top sliver** at `(33, 1261)-(263, 1266)` (and in `c1`, clips the bottom border of `Buy for 90 credits` at `y = 1266`).
3. Neither `inspector_scroll` nor `market_scroll` renders any visible scrollbar thumb (`x = 421..433` and `x = 2529..2545` are solid `#0d1015`), because `ui_f2_theme.gd:440-443` sets `VScrollBar`'s `scroll` stylebox to a bare `StyleBoxEmpty.new()` (0 px width, no arrows), making both clipped text slivers read as broken UI rather than scrollable columns.

## RULEBOOK 6.9a Gate (Authored Assets vs Code Shapes)

- **Space effects:** **PASS.** No weapon fire, trails, or plain code-shape space effects appear in `03_3_enemy_clicked.png`; ships, asteroids, ion storm volume, and planet backdrop render on authored assets. In `c1_shipyard.png` and `c2_shipyard_flagship_hull.png`, the Vigil-class cruiser and industrial gantry frame render on authored 3D models.
- **UI surfaces and icons:** **PASS.** Shipyard panels, buttons, tip card, captain portraits, battle HUD KEEL shelf, tooltip plate, and `Terrain key` use the authored UI-F2 9-patch chrome (`ui_f2_theme.gd`), authored icons/silhouettes, and permitted board/interface lines, plates, and text. No retired lime accent appears; Glacier `#92b8e8` stays on shield readouts only (`Shield pool 40`, `Shield pool 22/22`, `Shield 40 / 40`, ship plate shield bars).

## Answers to Questions (a), (b), and (c)

### (a) Do `c1` and `c2` show the real R1 shipyard, with nothing clipped or overlapping?

- **Real R1 shipyard shown: YES (PASS on harness fix).** Both `c1_shipyard.png` and `c2_shipyard_flagship_hull.png` clear the `SECTOR I / CONTESTED WORLD` (`Preparing the sector...`) loading cover that hid them at `d7110691`. Both show the real SY-A Gantry screen: `SHIPYARD`, `CREDITS 195`, `COMMAND POINTS 6/10` (`c1`) and `16/10` (`c2`, with `Bad Omen` `Claimship · Mk I` added and `Not enough command points.` disabling `Buy for 50 credits`), `SHIPS IN YOUR FLEET`, `HULLS FOR SALE`, 3D `GANTRY` bay with `Judgment Bell` and `Drag to orbit`, `REPAIR AND REFIT` tip card, right inspector `JUDGMENT BELL`, and `LEAVE SHIPYARD`. See [look_3763_ui_r1b_crop_2.png](look_3763_ui_r1b_crop_2.png).
- **Nothing overlapping: YES.** Zero panels, text lines, or buttons overlap in either `c1` or `c2` (the bottom-left provenance stamp `(0, 1279)-(640, 1377)` is capture-harness chrome below `market_scroll`'s `y = 1266` clip edge).
- **Nothing clipped: NO (FIX FIRST).**
  1. **Right inspector (`inspector_scroll`) clips `Full specs` to 3 px in BOTH `c1` and `c2`:** At `(1916, 1168)-(1947, 1170)`, only the top 3 pixels of `Full specs` (`shipyard.gd:327`) appear below `Turns 2` (`y = 1135..1150`), above a `38 px` blank band (`y = 1170..1208`) before the separator and `Decommission · +70 credits`. Cause: `tip_dock` (`shipyard.gd:73-76`, `campaign_tips.gd:147-153`) places `REPAIR AND REFIT` (`(2044, 212)-(2529, 490)`, `279 px` tall) in its own full-width row above the 3-column `layout`, leaving a `~1900x280 px` blank dark void above `SHIPS IN YOUR FLEET` and `GANTRY` and squeezing `inspector_scroll` down to `565 px` (`y = 605..1170`), while `_build_decommission()` (`shipyard.gd:398-401`) reserves `px(14)` + two `px(7)` `VBoxContainer` separations (`38 px` total) directly underneath `inspector_scroll`. See [look_3763_ui_r1b_crop_3.png](look_3763_ui_r1b_crop_3.png).
  2. **Left rail (`market_scroll`) clips the bottom row in `c1` and `c2` with no visible scrollbar:** In `c2_shipyard_flagship_hull.png`, adding the 4th ship (`Bad Omen`) shifts `HULLS FOR SALE` down so `Harrow-class destroyer` is sliced to a **6 px sliver** at `(33, 1261)-(263, 1266)`. In `c1_shipyard.png`, the bottom border of `Buy for 90 credits` is clipped flush at `y = 1266` (`(32, 1236)-(419, 1266)`). See [look_3763_ui_r1b_crop_4.png](look_3763_ui_r1b_crop_4.png).
  3. **Invisible `VScrollBar` compounds both clips:** `godot/ui/theme/ui_f2_theme.gd:440-443` sets `VScrollBar`'s `scroll` stylebox to a bare `StyleBoxEmpty.new()` (zero content margins, no increment/decrement icons). Because Godot 4 sizes `VScrollBar` width from `scroll`'s minimum width (not `grabber`), both `inspector_scroll` and `market_scroll` allocate `0 px` for their scrollbars and draw no thumb (`x = 421..433` and `x = 2529..2545` are pure `#0d1015`).

### (b) Does the `03_3` hover tip stay clear of the `Terrain key` and the ship plates?

- **YES (PASS).** See [look_3763_ui_r1b_crop_1.png](look_3763_ui_r1b_crop_1.png).
  - **Hover tip** (`0 damage No ready gun can reach it. / Hullbreaker wrecker ...`): `(1670, 663)-(2136, 882)` (`467x220 px`, outer border `1669..2137, 662..883`).
  - **`Terrain key`:** `(2353, 192)-(2492, 295)` (`140x104 px`). Clearance from hover tip: **215 px horizontally** and **366 px vertically** (zero overlap; the `61x12 px` collision at `d7110691` is completely resolved).
  - **`Cruiser 1` ship plate:** `(2104, 548)-(2553, 638)`. Clearance above hover tip: **24 px vertically** (zero overlap).
  - **Other nearby HUD elements:** The compact enemy pip badge under `Cruiser 1` (`(2135, 639)-(2239, 677)`) stays clear to the right of the hover tip (`x <= 2137`), `Log` (`Log` heading at `y = 906`, dark plate top `y ~ 893`) stays `~11 px` clear below the hover tip, and `Long Watch`'s plate (`(8, 553)-(454, 643)`) sits across the board on the far left.
  - **`ui_check.txt`:** `13 checks, 0 failed` at `2560x1377`, UI scale `1.275`.

### (c) Anything else in the three shots that breaks RULEBOOK 9.4 readability, and smallest fix

- **Type floor (>= 17 px at 1080): PASS.** Measured uppercase cap heights across all three shots hold `15-16 px` (`22 px` font at `k = 1.275`, >= `17 px` at 1080): `SHIPS IN YOUR FLEET` `16 px`, `Turns` `16 px`, `Drag to orbit` `19 px`, `Terrain key` `Ion storm` `15 px`, hover tip `Oath lance` `16 px`, `PROW` plate label `16 px`.
- **Contrast (>= 4.5:1): PASS.** Measured WCAG contrast ratios across all three shots stay above `4.5:1`:
  - Shipyard (`c1`, `c2`): disabled buttons `Fully repaired` `4.81:1`, `Refit` `4.80:1`, `Buy for 50 credits` `4.80:1`; `Decommission · +70 credits` `5.74:1`; `SHIPS IN YOUR FLEET` header `6.05:1`; `REPAIR AND REFIT` body `9.96:1`; `The hold is empty.` / `Not enough command points.` `10.34-10.36:1`.
  - Battle HUD (`03_3`): hover tip muted `out of range (17/5)` `5.90:1`, Glacier `Shield pool 22/22` `9.00:1`, tip body `9.80:1`; `Terrain key` labels `9.96-10.13:1`; `Log` body `10.43:1`; KEEL `Focus fire` (dimmed) `6.49:1`, `Vigil-class cruiser` `11.34:1`; `Q Turn E` and `Fire for effect` keep a clean `6 px` vertical gap (`y = 1196..1201`).
- **Non-blocking note (full set verification):** `06_7_menu_focus.png` in `pc-out-ui_r1b_shots` confirms PR #3764's `s(42)` menu row height also fixed the `Quit the game` descender clip seen at `d7110691`.
- **Smallest fix in today's UI for the `FIX FIRST` items (two files, no redesign, zero touch on `#3350`/`#3352`/`#3370`):**
  1. **Make `VScrollBar` visible (`godot/ui/theme/ui_f2_theme.gd:440-443`, regenerate `ui_f2_theme.tres`):** Give `scroll_track` non-zero horizontal margins (for example `scroll_track.content_margin_left = px(4.0, k); scroll_track.content_margin_right = px(4.0, k)` or a subtle `8 px` trough stylebox) so Godot allocates real width to `VScrollBar` and renders the authored `scroll_grab` thumb whenever `market_scroll` or `inspector_scroll` overflows.
  2. **Stop clipping `Full specs` to 3 px in `c1`/`c2` (`godot/ui/campaign/shipyard.gd`):**
     - **Smallest patch (~4 lines in `shipyard.gd`):** Remove or shrink the `px(14)` spacer in `_build_decommission()` (`shipyard.gd:398-400`, which creates the `38 px` dead gap right under `inspector_scroll`) to `px(2)` and trim `_inspector` separation from `px(7)` to `px(5)` (or `details` from `px(6)` to `px(4)`). That gives `inspector_scroll` `~30-40 px` more height so `Full specs` fits completely unclipped on first visit even while `REPAIR AND REFIT` is open.
     - **Clean alternative (still small, no redesign):** Move `tip_dock` out of its own full-width row above `layout` (`shipyard.gd:73-76`) so `REPAIR AND REFIT` sits in the empty top-center header space or as a corner overlay via `campaign_tips.gd` clear of `CREDITS`/`COMMAND POINTS`; that reclaims the entire `~279 px` vertical band for `market_scroll`, `GANTRY`, and `inspector_scroll` at once.

## Per-Shot Summary Table

| Shot | Question | Measured check (`2560x1377`, `k = 1.275`) | Verdict | Crop |
| :--- | :--- | :--- | :--- | :--- |
| `03_3_enemy_clicked.png` | (b), (c) | Hover tip `(1670,663)-(2136,882)` clears `Terrain key` `(2353,192)-(2492,295)` by `215 px H / 366 px V`, `Cruiser 1` plate `(2104,548)-(2553,638)` by `24 px V`, enemy pip badge, and `Log` (`~11 px V`). `ui_check`: `13/13 PASS`. All contrast `>= 5.90:1`, type `>= 17 px` at 1080. | PASS | [look_3763_ui_r1b_crop_1.png](look_3763_ui_r1b_crop_1.png) |
| `c1_shipyard.png` | (a), (c) | Real SY-A Gantry shown (loading cover gone), zero overlaps, contrast `>= 4.80:1`. However, `Full specs` is sliced to `3 px` at `(1916,1168)-(1947,1170)` above a `38 px` dead gap, `Buy for 90 credits` bottom border clips at `y = 1266`, and `VScrollBar` is `0 px` invisible on both scroll rails. | FIX FIRST | [look_3763_ui_r1b_crop_2.png](look_3763_ui_r1b_crop_2.png), [look_3763_ui_r1b_crop_3.png](look_3763_ui_r1b_crop_3.png), [look_3763_ui_r1b_crop_4.png](look_3763_ui_r1b_crop_4.png) |
| `c2_shipyard_flagship_hull.png` | (a), (c) | Real SY-A Gantry with `Bad Omen` (`Claimship · Mk I`, `CP 16/10`), zero overlaps, contrast `>= 4.80:1`. Same `3 px` `Full specs` clip at `(1916,1168)-(1947,1170)` plus `Harrow-class destroyer` sliced to `6 px` at `(33,1261)-(263,1266)`, with `0 px` invisible `VScrollBar` on both rails. | FIX FIRST | [look_3763_ui_r1b_crop_2.png](look_3763_ui_r1b_crop_2.png), [look_3763_ui_r1b_crop_3.png](look_3763_ui_r1b_crop_3.png), [look_3763_ui_r1b_crop_4.png](look_3763_ui_r1b_crop_4.png) |

## Evidence Crops (`<= 720` px tall)

- [look_3763_ui_r1b_crop_1.png](look_3763_ui_r1b_crop_1.png) (`1626x687`): `03_3_enemy_clicked` overview (`0.71x`) and native 1:1 crop proving `215 px H / 366 px V` clearance from `Terrain key`, `24 px V` clearance below `Cruiser 1` plate, and clean clearance from the enemy pip badge and `Log`.
- [look_3763_ui_r1b_crop_2.png](look_3763_ui_r1b_crop_2.png) (`1808x629`): Side-by-side overviews of `c1_shipyard` and `c2_shipyard_flagship_hull` showing the real R1 shipyard (cover gone), the `279 px` `tip_dock` band pushing `layout` down, and the bottom clip locations.
- [look_3763_ui_r1b_crop_3.png](look_3763_ui_r1b_crop_3.png) (`1702x719`): Native 1:1 right inspector + 3x closeup showing `Full specs` sliced to `3 px` (`(1916,1168)-(1947,1170)`), the `38 px` dead gap above `Decommission`, and the missing `VScrollBar`.
- [look_3763_ui_r1b_crop_4.png](look_3763_ui_r1b_crop_4.png) (`1648x719`): Native 1:1 left rails for `c1` and `c2` + 2.5x closeups showing `Harrow-class destroyer` sliced to `6 px` (`(33,1261)-(263,1266)`), `Buy for 90 credits` bottom border clipped at `y = 1266`, and the missing `VScrollBar` along `x = 421..433`.

## Ryan's bar

### All visuals

1. PASS: Battle board, ships, asteroids, ion storm, industrial gantry, and UI-F2 beveled chrome read grounded and cohesive at `2560x1377` (R523).
4. PASS: Ships in battle and the Vigil-class cruiser inside the shipyard gantry render solid with zero empty-husk regressions (R209).
5. PASS: No explosion or hit-damage visual regressions appear in these UI stills (R186).
7. PASS: UI surfaces use authored UI-F2 9-patch chrome, captain portraits, and clean Glacier shield readouts without flat faked patches or retired lime (R558).
12. PASS: Ships, hexes, footprints, range arcs, and the gantry cruiser keep clean scale in all three shots (R247).
14. FAIL: Native 1:1 inspection catches real text clipping in both shipyard shots (`Full specs` sliced to `3 px` in `c1`/`c2` at `(1916,1168)-(1947,1170)` and `Harrow-class destroyer` sliced to `6 px` in `c2` at `(33,1261)-(263,1266)`) with an invisible `0 px` `VScrollBar` on both overflowing scroll columns, even though `03_3_enemy_clicked` passes cleanly (R509).

### Ships

n/a

### Effects

n/a

### Sound and screens

13. PASS: No audio loudness or sound-bank changes appear in this UI reshoot (R493).
15. FAIL: Docking the `279 px` `REPAIR AND REFIT` explanation card in a full-width row above `layout` leaves a `~1900x280 px` blank band and squeezes `inspector_scroll` just enough to decapitate `Full specs` to `3 px`, while an invisible `VScrollBar` hides scrollability on both shipyard columns (R177).
