Verdict: PASS
Model: gemini-4-neon

# Neon Look Review: Issue 3763 UI R1c Reshoot at Main `0aaf52d5`

- **Stage:** pre-merge capture, review, main `0aaf52d5` (`0aaf52d548652bc8e59b861527fc5150025fd832`, PR #3784, Refs #3763)
- **Inputs inspected (fetched into `%TEMP%\relay_ui_r1c_1213`, never inside the worktree):**
  - `rcbailey12/voidsworn-relay-2` branch `pc-out-ui-r1-1213c` at `9cc39791124ff0174198c76c44a631190f969ab3`, folder `relay_stage_ui_r1_1213c/`: before (`52db0375`) vs after (`0aaf52d5`) sheets, 1:1 crops, three full `2560x1377` PNGs (`c1_shipyard.png`, `c2_shipyard_flagship_hull.png`, `03_3_enemy_clicked.png`), `README.txt`, and battle HUD `ui_check.txt` (`13 checks, 0 failed` at `2560x1377`, UI scale `1.275`).
  - Full set spot-checked in `%TEMP%\relay_ui_r1c_1213\full` (`pc-out-ui_r1c_shots` at `e4bac299184f7b02a9307e041d96af86dd1771dc`, `out_20261213_023904_23440/`): confirmed clean `r1_campaign/log.txt` and `battle_hud/log.txt` (zero errors) and unclipped `Quit the game` row in `06_7_menu_focus.png`.
  - Earlier look checked: `contrib/neon/reviews/look_3763_ui_r1b.md` at `a2fd11f0`.
- **Known non-fault noted:** Captain callsign reads `KINDLE` at `0aaf52d5` vs `FLINT` at `52db0375` (random Sunward callsign pick from `captain_data.gd`); ignored as instructed.
- **Hold respected:** `#3350`, `#3352`, and `#3370` remain on the pre-playtest hold.

## Summary

All three r1b blockers from `52db0375` are resolved cleanly at `0aaf52d5` (PR #3784), with zero regressions on `03_3_enemy_clicked.png` (`ui_check`: `13/13 PASS`). Moving `REPAIR AND REFIT` into the center gantry column eliminates the full-width blank band and gives both side columns their full height: `Full specs` is completely whole with `314 px` of breathing room above `Decommission`, every left-rail fleet row and hull offer (including `Harrow-class destroyer` in both `c1` and `c2`) is whole and legible, and the overflowing `market_scroll` rail shows a clear `10 px` dark track with a warm-bone-highlighted textured `btn_secondary_normal.png` scroll thumb.

## RULEBOOK 6.9a Gate (Authored Assets vs Code Shapes)

- **Space effects:** **PASS.** No weapon fire, trails, or untextured code-shape space effects appear in `03_3_enemy_clicked.png`; ships, asteroids, ion storm volume, and planet backdrop render on authored assets. In `c1_shipyard.png` and `c2_shipyard_flagship_hull.png`, the Vigil-class cruiser and industrial gantry render on authored 3D models.
- **UI surfaces and icons:** **PASS.** Shipyard panels, buttons, tip card, captain portraits, the textured `btn_secondary_normal.png` scroll grabber, battle HUD KEEL shelf, tooltip plate, and `Terrain key` use authored UI-F2 9-patch chrome (`ui_f2_theme.gd`), authored silhouettes/icons, and permitted board/interface lines, plates, and text. Glacier `#92b8e8` stays on shield readouts only (`Shield pool 40`, `Shield pool 22/22`, `Shield 40 / 40`, ship plate shield bars); no retired lime appears.

## Answers to r1b Checkpoints (a) through (d)

### (a) Tip placement: does `REPAIR AND REFIT` now dock without leaving an empty band or squeezing the columns?

- **PASS.** `REPAIR AND REFIT` now docks inside the center gantry column at `(1404, 253)-(1886, 531)` (`483x279 px`), sitting cleanly `9 px` above the 3D gantry viewport (`y = 541..1231`, clean `#0d1015` gap at `y = 532..540`, zero overlap).
- The full-width `~1900x280 px` empty band above all three columns from `52db0375` is gone. Both side columns start right below the header (`SHIPS IN YOUR FLEET` at `y = 217`, `JUDGMENT BELL` at `y = 221`), restoring `market_scroll` to `1012 px` tall (up from `718 px`) and `inspector_scroll` to `888 px` tall (up from `567 px`) while keeping the 3D gantry bay and `Drag to orbit` whole. See [look_3763_ui_r1c_crop_1.png](look_3763_ui_r1c_crop_1.png).

### (b) Shipyard columns: is `Full specs` fully readable, and is every left-rail row (including `Harrow-class destroyer`) whole in `c1` and `c2`?

- **PASS.**
- **Right inspector (`inspector_scroll`):** In both `c1_shipyard.png` and `c2_shipyard_flagship_hull.png`, `Full specs` is completely whole and crisp at `(1916, 874)-(2012, 893)` (`20 px` glyph height, `10.36:1` contrast), with `314 px` of open room above the `Decommission · +70 credits` rule (`y = 1208`) and the old `14 px` dead spacer gone. See [look_3763_ui_r1c_crop_2.png](look_3763_ui_r1c_crop_2.png).
- **Left rail (`market_scroll`):**
  - In `c1_shipyard.png`: all 3 fleet ships (`Judgment Bell`, `Oath Flame`, `Obsidian Brand`), all 3 hull offers (`Warden-class frigate`, `Harrow-class destroyer` with `Buy for 90 credits`, and `Vigil-class cruiser` with `Buy for 140 credits`), and `REFITS FOR SALE` (`Bleed-Off Capacitor` + full first description line `When this ship's shields fall to zero, its` at `y = 1242..1260`, `6 px` clear of the `y = 1266` viewport edge) are whole and legible, with the scrollbar clearly showing more refit content below.
  - In `c2_shipyard_flagship_hull.png`: all 4 fleet ships (including `Bad Omen`, `Claimship · Mk I`, `CP 16/10`), `Warden-class frigate` (`Not enough command points.`, `Buy for 50 credits`), `Harrow-class destroyer` (`Destroyer · 2 command points`, `Offer details`, `Buy for 90 credits`), and `Vigil-class cruiser` (`Cruiser · 3 command points`, `Offer details`, and the complete `Buy for 140 credits` label at `y = 1248..1266` including descenders) sit cleanly above the `y = 1266` scroll viewport bottom; only the bottom outer edge of the `Buy for 140 credits` button frame meets the scroll clip edge, which reads naturally as an overflowing list alongside the visible scrollbar thumb. See [look_3763_ui_r1c_crop_3.png](look_3763_ui_r1c_crop_3.png).

### (c) Scroll thumb: is a scroll bar visible and textured on both scroll columns?

- **PASS.**
- **Left rail (`market_scroll`, overflowing in both `c1` and `c2`):** A `10 px` wide (`8 px` at `k = 1.0`, `x = 411..420`) dark rounded track (`#1a1e24`, RGB `[26, 30, 36]`, `y = 243..1266`) and textured `btn_secondary_normal.png` grabber thumb (`x = 412..420`, `y = 243..858` in `c1` and `y = 243..801` in `c2`) with warm bone modulation `(2.4, 2.2, 1.9)` are clearly visible. Pixel inspection confirms the brushed diagonal weave (`mean RGB [115, 111, 104]`, `3.3:1` vs track) and warm-bone bevel highlight (`RGB [232, 196, 162]`, `10.2:1` vs track). See [look_3763_ui_r1c_crop_3.png](look_3763_ui_r1c_crop_3.png).
- **Right inspector (`inspector_scroll`):** Because moving the tip into the gantry gave `inspector_scroll` `888 px` of height, the default inspector content ends at `y = 893` with `314 px` to spare and no longer overflows in `c1` or `c2`, so Godot's `SCROLL_MODE_AUTO` hides the bar until content overflows (for example when `Full specs` or `Captain details` is expanded, or at smaller viewports). Both `market_scroll` and `inspector_scroll` are created by `shipyard.gd`'s shared `_scroll()` helper and inherit the same theme `VScrollBar` stylebox from `ui_f2_theme.gd:454-461` (also covered on both columns across `2560x1377`, `1920x1080`, and `1280x1024` by `shipyard_columns_3763_check.gd`).
- **Non-blocking polish note:** Because `btn_secondary_normal.png` has `16 + 12 px` horizontal 9-patch margins drawn inside a `10 px` bar, only the left warm-bone bevel and brushed interior appear (the right bevel edge is cropped by the narrow bar width), and the selected `Judgment Bell` card's orange outer glow (`x = 410`) sits `1 px` from the track edge (`x = 411`) with zero overlap. At 1:1 (`2560x1377`), it reads cleanly and does not block merge.

### (d) Nothing clipped or overlapping anywhere in `c1`, `c2`, and `03_3`; `03_3` hover tip still clear of `Terrain key` and plates

- **PASS.**
- **`03_3_enemy_clicked.png`:** Hover tip `(1670, 663)-(2136, 882)` clears `Terrain key` `(2353, 192)-(2492, 295)` by `217 px H / 368 px V`, `Cruiser 1` ship plate `(2104, 548)-(2553, 638)` by `25 px V`, the nearest enemy pip badge (`x >= 2147`) by `11 px H`, and the `Log` header text (`y = 906`) by `24 px V` (`2 px` clear of the log panel top fade at `y = 884`). `ui_check.txt` reports `13 checks, 0 failed (window 2560x1377, UI scale 1.275)`. See [look_3763_ui_r1c_crop_4.png](look_3763_ui_r1c_crop_4.png).
- **RULEBOOK 9.4 readability and contrast (`2560x1377`, `k = 1.275`):** Zero overlaps and zero clipped text anywhere in `c1`, `c2`, or `03_3` (bottom-left provenance stamp is harness chrome below `market_scroll`'s `y = 1266` edge). All readable text clears the `17 px` at `1080` floor and `>= 4.5:1` contrast (disabled `Buy for 140 credits` `4.74:1`, `out of range (17/5)` `5.86:1`, `SHIPS IN YOUR FLEET` `6.05:1`, `Shield pool 40` Glacier `9.30:1`, `Terrain key` `9.50:1`, `REPAIR AND REFIT` body `9.98:1`, `Full specs` / `Drag to orbit` `10.36:1`, `Harrow-class destroyer` `16.02:1`).

## Per-Shot Summary Table

| Shot | Checkpoints | Measured check (`2560x1377`, `k = 1.275`) | Verdict | Crop |
| :--- | :--- | :--- | :--- | :--- |
| `c1_shipyard.png` | (a), (b), (c), (d) | `REPAIR AND REFIT` docked in gantry `(1404,253)-(1886,531)`, `9 px` above 3D bay. `Full specs` whole at `(1916,874)-(2012,893)` (`10.36:1`) with `314 px` clear to `Decommission`. All 3 fleet rows, all 3 hull offers (including `Harrow-class destroyer`), and `Bleed-Off Capacitor` first line (`y=1242..1260`) whole. Textured `10 px` `VScrollBar` thumb (`y=243..858`, `10.2:1` edge / `3.3:1` body vs `#1a1e24` track). | PASS | [look_3763_ui_r1c_crop_1.png](look_3763_ui_r1c_crop_1.png), [look_3763_ui_r1c_crop_2.png](look_3763_ui_r1c_crop_2.png), [look_3763_ui_r1c_crop_3.png](look_3763_ui_r1c_crop_3.png) |
| `c2_shipyard_flagship_hull.png` | (a), (b), (c), (d) | `Bad Omen` (`Claimship · Mk I`, `CP 16/10`) added cleanly; `REPAIR AND REFIT` in gantry; `Full specs` whole with `314 px` clear. All 4 fleet ships, `Warden-class frigate`, `Harrow-class destroyer` (`Buy for 90 credits`), and `Vigil-class cruiser` (`Buy for 140 credits` label `y=1248..1266`) whole alongside textured `10 px` `VScrollBar` thumb (`y=243..801`). | PASS | [look_3763_ui_r1c_crop_2.png](look_3763_ui_r1c_crop_2.png), [look_3763_ui_r1c_crop_3.png](look_3763_ui_r1c_crop_3.png) |
| `03_3_enemy_clicked.png` | (d) | Hover tip `(1670,663)-(2136,882)` clears `Terrain key` by `217 px H / 368 px V`, `Cruiser 1` plate by `25 px V`, enemy pip badge by `11 px H`, and `Log` header by `24 px V`. `ui_check`: `13/13 PASS`. Contrast `>= 5.86:1`. | PASS | [look_3763_ui_r1c_crop_4.png](look_3763_ui_r1c_crop_4.png) |

## Evidence Crops (`<= 720` px tall)

- [look_3763_ui_r1c_crop_1.png](look_3763_ui_r1c_crop_1.png) (`1800x524`): Before (`52db0375`) vs After (`0aaf52d5`) `c1_shipyard` showing `REPAIR AND REFIT` moved into the gantry column (`9 px` above 3D bay), the full-width blank band eliminated, and both side columns restored to full height.
- [look_3763_ui_r1c_crop_2.png](look_3763_ui_r1c_crop_2.png) (`1372x720`): Native 1:1 right inspector before (`52db0375` `3 px` clipped stub) vs after (`0aaf52d5` `c1` and `c2`) proving `Full specs` is whole at `(1916, 874)-(2012, 893)` (`10.36:1`) with `314 px` clear to `Decommission · +70 credits`.
- [look_3763_ui_r1c_crop_3.png](look_3763_ui_r1c_crop_3.png) (`1286x720`): Native 1:1 left rails for `c1` and `c2` proving every fleet row and hull offer (including `Harrow-class destroyer`) is whole, plus `5x H / 3x V` closeups of the `10 px` dark track (`#1a1e24`) and warm-bone-tinted brushed `btn_secondary_normal.png` scroll thumb.
- [look_3763_ui_r1c_crop_4.png](look_3763_ui_r1c_crop_4.png) (`1877x686`): `03_3_enemy_clicked` overview (`0.36x`) and native 1:1 crops proving hover tip clearance from `Terrain key` (`217 px H / 368 px V`), `Cruiser 1` plate (`25 px V`), enemy pip badge (`11 px H`), and `Log` (`24 px V`), matching `ui_check` `13/13 PASS`.

## Ryan's bar

### All visuals

1. PASS: Battle board, ships, asteroids, ion storm, industrial gantry, and UI-F2 beveled chrome read grounded and cohesive at `2560x1377` (R523).
4. PASS: Ships in battle and the Vigil-class cruiser inside the shipyard gantry render solid with zero empty-husk regressions (R209).
5. PASS: No explosion or hit-damage visual regressions appear in these UI stills (R186).
7. PASS: UI surfaces use authored UI-F2 9-patch chrome, a textured `btn_secondary_normal.png` scroll thumb on a dark recessed track, captain portraits, and Glacier `#92b8e8` shield readouts with no flat faked patches or retired lime (R558).
12. PASS: Ships, hexes, footprints, range arcs, and the gantry cruiser keep clean scale in all three shots (R247).
14. PASS: Native 1:1 inspection confirms zero clipped text and zero overlaps across `c1_shipyard`, `c2_shipyard_flagship_hull`, and `03_3_enemy_clicked`, with `Full specs` whole (`314 px` clear), every left-rail row including `Harrow-class destroyer` whole, and a clearly visible textured scroll thumb on the overflowing rail (R509).

### Ships

n/a

### Effects

n/a

### Sound and screens

13. PASS: No audio loudness or sound-bank regressions appear in this UI reshoot (R493).
15. PASS: `REPAIR AND REFIT` now docks cleanly inside the gantry column without creating a full-width empty band or squeezing the shipyard columns, keeping every active decision readable without over-explaining or hiding scrollability (R177).
