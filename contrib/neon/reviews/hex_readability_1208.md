# Hex Grid Readability Review (Issue #3317, Final)

Date: 2026-12-08
Issue: #3317 (run 1 + Round 2 PC capture verdict)
Base: `main` (`e2816c3c035c62de5516ad20150fa7b000987e13`)
Relay: `rcbailey12/voidsworn-relay-2` branch `pc-out-hexread` (`9905eb9d342b32ac51c6a229b7ac31692af6e783`), folder `hexread_20261208_r1`
Picture sheet: `contrib/neon/evidence/hexread_3317_sheet_1208.png` (stage: `PC look, not installed`, 720 px per row + 1:1 native close crops, R556)
PR folded in: #3084 (issue #3067, head `fbafe1c39a82b51e088b9f1ded53a7262540ae98`, R554)
Bar card: `docs/RYANS_BAR.md` (on `main`, R569)
Model: gemini-4-neon

## Pick and Why (Plain Words for Ryan)

**Neon's pick: Option B (`61845fa3`, Neutral F1 Architectural), combined with PR 3084's hover-only height lines.**

Why Option B wins on the real 2560x1440 captures:
- **Today (`main e2816c3c`) is broken by a Vulkan sign bug.** Every hex line, hover ring, and Z tactical line draws inside out at ~12 to 20 pixels wide, overlapping its neighbors into blurry chalky double bars with glowing corner blobs. That is the exact blurry look you called out.
- **Option B fixes the blur completely and lets the ships win the frame.** The plain grid becomes a razor-fine (~1.05 px at battle camera, ~2.2 px zoomed in) neutral silver-slate hairline that sits quietly around your active ship and cursor and fades cleanly into open space. Because it is neutral silver instead of cyan-blue, your blue move hexes, ember hover ring, mint/violet ship footprints, and rose nebula edges all separate at a glance. Even with Z's full tactical grid turned on, every hex line to the far horizon stays crisp without burying the asteroid belt or planet.
- **Option A (`f9ff70a5`)** fixes the blur and adds clean anti-aliasing, but keeps the old cyan tint (too close to move blue), a wider hazy fade pool, and thicker blue move-hex glow skirts.
- **Option C (`b9b8d9cb`)** is razor-sharp and uses non-additive blending (`blend_mix`) so lines never bloom over bright skies, but at 0.34 alpha its bright white-silver lines read noticeably heavier over space and ships (closer to a board-game grid). Worth borrowing its `blend_mix` mode specifically for hover/target rings if Hollow Sun glare ever washes them out once the dead-star board is captured.
- **Before PR 3084 lands:** keep its hover/select/planning-only drop-lines and `Height lines` setting (our `rest_c26` close-up shows the resting mint peg still sticking under `Iron Dusk` without PR 3084), replace its hard-edged vertex ring shader with Option B's analytical fragment AA and colours, and drop the duplicate `REACH_RING` draw on move hexes so zoomed-in move borders draw one crisp rim instead of a triple-line seam.

---

## Capture Accounting (Relay `9905eb9d`, `hexread_20261208_r1`)

- **Captured and passed (`OPUS3067_DROPLINES.bat`, live `battle.tscn`, seed 1206 frontier map `rock: stone, planet: 4, station: ring`, 2560x1440, `plan` / `rest` / `hover` / `tactical` at cam 170 and cam 26, `THRUST_PUFF PASS: 60 checks, 0 failures`):**
  - Control `main` (`e2816c3c035c62de5516ad20150fa7b000987e13`)
  - Option A (`neon/wip-hexread-a`, `f9ff70a5e57b6b167cfab1f0bf1b28293af2688a`, 24 pictures)
  - Option B (`neon/wip-hexread-b`, `61845fa3b7d7b310cbba5758f5232f0b9196889d`, 24 pictures)
  - Option C (`neon/wip-hexread-c`, `b9b8d9cba634796db8cfe47e9bf475445cf6ba8d`, 24 pictures)
- **Missing captures in this relay (reported explicitly, judged from code where absent):**
  1. **PR 3084 (`fbafe1c3`):** `README_pc.md` reports `no e2816c3c run found in opus3067 (newest out_20261207_161248_30056)`. PR 3084 is therefore assessed from its exact diff and compared against our captured options; it is marked missing in the header of `contrib/neon/evidence/hexread_3317_sheet_1208.png`.
  2. **Dead-star (Hollow Sun) board:** Seed 1206 rolled a frontier biome (`stone`, planet 4, ring station) only. Role-colour readability over the Hollow Sun corona is verified from `world_sky.gd` and `line_style.gd` code and should get one confirming capture on a dead-star seed when the chosen option is built.
  3. **`look_bench.gd` rows note:** `godot/bench/look_moments_hexread.json` remains on `neon/issue-3317`, but as found in Round 1 (`godot/bench/look_bench.gd:46`), `look_bench --part moments` instantiates no `board.gd` hex grid or drop-lines, so the PC ran `drop_lines_3067.gd` on the real battle scene instead.

---

## 0. RULEBOOK 6.9a Check (Authored vs Code-Drawn)

Per RULEBOOK 6.9a (`.claude/rules/godot-battle.md:96-103`), code-drawn board UI (hexes, lines, rings, plates, text) is exempt, while any glowing or animated effect in space must stay authored.

- **Plain hex grid, move/target/hover rings, ship footprints, and drop-lines:** Exempt board UI.
- **Borderline procedural animation/glow cleaned up:**
  1. **Moving holo sweep glint (`godot/render/board.gd:205`):** `k *= 1.0 + 0.9 * smoothstep(0.95, 1.0, sin(dot(wp.xz, vec2(0.018, 0.03)) - TIME * 0.9))` (halved to `0.4` in PR 3084). Removed in all three options (`0.0`) so the board grid stays completely static and clear of code-animated glow.
  2. **Soft glow skirts (`godot/render/line_style.gd:25-26, 140`, `godot/render/board.gd:112`):** `GLOW_W = 1.9` / `GLOW_K = 0.3` produced a wide milky halo around move hexes visible on `plan_c170` and `plan_c26` on `main`. Option B trims this to `GLOW_W = 1.0`, `GLOW_K = 0.18` (Option C: `0.9` / `0.15`), keeping move borders crisp UI strokes rather than foggy glow bands.

---

## 1. Line Sharpness and Weight (Confirmed on Cam 170 and Cam 26 Captures)

### What the Pictures Prove vs Code

1. **Primary bug on `main` (`godot/render/board.gd:177-181`, `godot/render/line_style.gd:131-132`):**
   - `RING_SHADER` computes `px = 2.0 * dist / (PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y)`. Under Vulkan Forward+, `PROJECTION_MATRIX[1][1]` is negative (`-2.4142` at fov 45), making `px` and `w` negative, pinning `w` to `-CORE_MAX_PX * |px|`, flipping every hex ring inside out past its outer edge, disabling `ls_dim`, and stacking adjacent additive rings into wide overlapping double bands.
   - **Visual proof in `hexread_3317_sheet_1208.png`:**
     - `rest_c170` and `1:1 crops c170 (rest+hover)`: `main` shows ~12 px wide chalky bars with bright white corner blobs where three inside-out rings triple-add. Options A, B, and C collapse those bars into clean ~1.1 to 1.3 px hairlines with zero corner blobs.
     - `rest_c26`: `main` draws ~15 to 20 px highway-stripe bars behind `Iron Dusk` and `Ashen Vigil`. Option B holds every line to a crisp ~2.2 px hairline (`GRID_MAX_PX = 2.2`).
     - `hover_c170` and `hover_c26`: `main` draws a thick bloated orange girder around the hovered bomber hex; Options A, B, and C snap it into a razor-sharp inset orange rim.
     - `tactical_c170` and `1:1 crops c26+Z`: `main` turns the far board into a muddy white-grey honeycomb; Options A, B, and C hold crisp single-pixel hairlines all the way to the far asteroid belt.
2. **Analytical fragment AA, foreshortening compensation, and single-width shared edges (`godot/render/board.gd:166-214, 528-541`):**
   - Fixing only `abs(PROJECTION_MATRIX[1][1])` (as PR 3084 does) leaves `RING_SHADER` with zero fragment AA (`ALPHA = 1.0`, MSAA only), no compensation for camera pitch `b = 0.98` (`cos(0.98) = 0.557` at center, `~0.35` far), and double-width (`2 * w`) shared edges.
   - Options A, B, and C compute exact hex-local inward distance `d = 8.660254 - max(q.x, 0.5 * q.x + 0.8660254 * q.y)` and `px = ls_px(d)` at the top of `fragment()` (before any `discard` or `under_hulls`), draw `0.5 * w` per side on shared plain-grid edges, and smooth edges analytically with `LS_AA_K * px` (`0.75 * px` in B and C). On `tactical_c170` 1:1 crops, horizontal and diagonal hex edges match seamlessly in screen thickness with zero staircasing or moire.
3. **Tighter AA and glow skirts in `line_style.gd` (`line_style.gd:139-141, 203, 228`, `board.gd:112`):**
   - Replacing Manhattan `fwidth` (up to `1.414x` over-wide on diagonals) with `min(fw, LS_AA_K * px)` in `ls_line2`, `QUAD_SHADER`, and `MARK_SHADER`, and cutting `GLOW_W` from `1.9` to `1.0` (`GLOW_K` `0.30 -> 0.18`), visibly tightens move hexes, selection rings, nebula edges, and drop-lines in `plan_c170` and `plan_c26`.
4. **MSAA/TAA/DoF check (`project.godot:46`, `main.gd:31`, `battle.gd:583-603`, `camera_rig.gd:52,83`):**
   - Default battle settings use 4x MSAA with TAA and FXAA off and `render_scale = 1.0`; `close_dof` is off above `r = 105`. TAA/DoF are not causing the cam 170 blur (though analytical fragment AA also keeps lines clean for players on High 2x MSAA, Low FXAA, or FSR 2.2).

### Recommended Changes (Point 1)

Adopt Option B's `line_style.gd` constants (`CORE_W 0.22`, `CORE_PX 1.15`, `CORE_MAX_PX 3.5`, `GRID_W 0.15`, `GRID_PX 1.05`, `GRID_MAX_PX 2.2`, `AA_K 0.75`, `WIDEN_DIM 0.35`, `GLOW_W 1.0`, `GLOW_K 0.18`) and analytical `RING_SHADER` fragment AA (`ls_px(d)` + `0.5 * w` shared plain edges + full-`w` inset overlay rings).

---

## 2. Grid Reach and Fade (RULEBOOK 10.1)

- **Observed on `rest_c170` and `hover_c170`:**
  - `main` (`28..118` focus, `12..52` cursor at `0.85`, `mix(0.3, 1.0, tick)`, `+0.9` glint wave, `board.gd:200-205`) spreads a wide hazy pool across half the viewport with patchy bright corners and dim edge middles.
  - **Option B (`26..86` focus, `14..46` cursor at `0.95`, `mix(0.72, 1.0, tick)`, no glint)** produces the cleanest RULEBOOK 10.1 result: a tight, quiet local pool right around the active ship and cursor that drops off smoothly into open cinematic space, with continuous crisp hex edges instead of floating corner crosses.
  - **Option A (`28..105`, `0.55` floor)** still trails slightly wider than needed and shows slightly more corner-vs-edge falloff.
  - **Option C (`30..95`, `0.85` floor, `0.34` `blend_mix` alpha)** reads crisp all the way to the pool rim, but its brightness makes the rest pool feel more prominent over open space than Option B.
- **Recommended Changes (Point 2):** Keep Option B's `26..86` focus / `14..46` cursor fade, `0.72` edge floor, zero glint wave, and Z's full board-wide toggle (`mode == 3`).

---

## 3. When Grid, Move/Target Rings, and Drop-Lines Appear

- **Observed on `plan_c170`, `plan_c26`, `rest_c26`, `hover_c170`, `hover_c26`:**
  1. **Resting drop-lines still clutter close-ups without PR 3084:** On `rest_c26` (all three wip branches sit on `main` without PR 3084's drop-line hook), the mint vertical drop-line under `Iron Dusk` (`x06` at `+4.43`) is clearly visible at rest under the hull, and `summary.md` confirms all 8 raised hulls/wings draw drop-lines in `rest` and `tactical`. Landing PR 3084's `drop_k` (hover/select/planning only, plus Settings > Comfort > `Height lines: On hover | Always`) directly fixes this per R554 and RULEBOOK 7.10.
  2. **Visual catch on `plan_c26` (1:1 close crop): triple-line seam on adjacent move hexes.** Every shared border between two reachable blue hexes draws THREE closely spaced parallel lines up close: Hex A's `FILL_SHADER` move rim (`board.gd:111-112`), `RING_SHADER`'s `REACH_RING` (`battle.gd:6232`, `board.gd:607-608`), and Hex B's `FILL_SHADER` move rim. In the follow-up implementation PR, omit `REACH_RING` from `rings` whenever `style_over` is `1` or `2` (so `FILL_SHADER` owns the move rim alone), leaving one clean, sharp border per move hex.
  3. **Hover vs target ring precedence (`board.gd:609-612`):** Hovering an enemy hex currently replaces `TARGET_RING` (red) with `HOVER_RING` (ember). Preserve `TARGET_RING` (or brighten it) when hovering an in-range enemy so the fireable cue does not flip orange while aiming.
  4. **Z tactical toggle (`board.gd:955-971, 1015-1033`):** Confirmed working cleanly in `tactical_c170` and `tactical_c26`; Option B keeps Z crisp and readable across the full board.

---

## 4. Role Colours Against the New Skies (Frontier + Galaxy #3120, Hollow Sun)

- **Verified visually on seed 1206 (frontier sky with bright galactic dust band, planet, rose nebula, debris, asteroids):**
  - **Neutral F1 grid (`grid_holo` `(0.76, 0.81, 0.88, 0.17)` and `grid_tactical` `(0.74, 0.79, 0.86, 0.18)` in Option B):** Separates cleanly from blue move hexes (`plan_c170`), ember hover rim (`hover_c170`), mint ally footprints (`rest_c170`), violet enemy broken hexes + drop-line (`hover_c170`), rose nebula edges (`hover_c170`, `tactical_c170`), and amber solid-ground rims (`tactical_c170`). Over the brightest milky galaxy dust below `Iron Dusk` in `rest_c170`, Option B stays quietly legible without overpowering the ship (Option C is brighter there, at the cost of looking heavier everywhere else).
  - **Cyan `grid_holo` (`main` and Option A):** Noticeably closer in hue to `move_rim` blue on `plan_c170`, weakening the F1 separation between plain grid and reachable move space.
  - **Move blue, ember hover, mint/violet footprints, rose nebula, tan debris, amber solid rims:** All read crisply once the inside-out bug and over-wide glow skirts are fixed (`tactical_c170` shows nebula, debris, and asteroid rims popping cleanly for the first time).
- **Not captured this round (Hollow Sun / dead-star sky):**
  - Per `world_sky.gd:39, 195-198`, the dead-star sky and Hollow Sun corona sit in saturated orange-amber (`c3 = (1.0, 0.62, 0.3)`). Option B's neutral cool silver-slate grid and blue move hexes have strong complementary contrast against warm orange, while additive orange `hover` / `target_plan` / `edge_solid` risk blooming past `glow_hdr_threshold = 0.8` (`look.gd:537`) over the sun disc.
  - **Recommendation:** When the chosen option is built, capture one dead-star seed alongside frontier; if additive ember hover/target rings wash out over the Hollow Sun disc, apply Option C's `blend_mix` mode (proven clean in `hover_c170` / `hover_c26`) selectively to `RING_SHADER` (or `style > 0.5` rings) while keeping Option B's lighter neutral grid alpha.

---

## 5. Issue 3067 / PR 3084 Assessment (`fbafe1c3`)

- **Capture status:** Missing from relay `9905eb9d` (`README_pc.md`: no `e2816c3c` run in `opus3067`). Assessed from its diff (`fbafe1c39a82b51e088b9f1ded53a7262540ae98`) against the captured options.
- **Verdict: PR 3084 helps substantially, AND needs to change before it lands.**
  - **Keep from PR 3084:**
    1. Hover/select/planning-only drop-lines (`line_style.gd` `drop_k`, `ship_view.gd:_draw_drop`) and Settings > Comfort > `Height lines: On hover | Always` (`main.gd`, `title.gd`). `rest_c26` proves why resting pegs must hide at rest.
    2. `abs(PROJECTION_MATRIX[1][1])` fix (our captures confirm this single bug caused the 12-20 px inside-out bars on `main`).
    3. Tests (`drop_line_3067_check.gd`, updated checks) and the live-battle bench (`drop_lines_3067.gd`).
  - **Change before PR 3084 lands (rebase onto `main` + absorb Option B):**
    1. Replace PR 3084's vertex-moved hard-edge `RING_SHADER` (`ALPHA = 1.0`, no fragment AA, no foreshortening compensation, `2 * w` shared edges) with Option B's analytical fragment AA (`ls_px(d)`, `0.5 * w` shared plain edges, `0.75 * px` AA). Without this, PR 3084's `GRID_W = 0.16` drops horizontal edges to `~0.78 px` (`< 1 px`) at cam 170 with only MSAA.
    2. Replace PR 3084's `grid_holo` alpha `0.11` + `0.3` edge floor (which leaves edge centers at `~0.03` linear additive, nearly invisible over galaxy dust) and remaining `0.4` holo sweep glint with Option B's neutral F1 silver-slate `(0.76, 0.81, 0.88, 0.17)`, `0.72` edge floor, tighter `26..86` focus fade, and `0.0` glint.
    3. Adopt Option B's tighter `GLOW_W = 1.0`, `GLOW_K = 0.18`, and `ls_px` AA in `ls_line2` / `QUAD_SHADER` / `MARK_SHADER`, and stop double-drawing `REACH_RING` on `style_over` 1/2 move hexes.

---

## 6. Ryan's Bar Check (`docs/RYANS_BAR.md`, All Visuals Group)

Evaluated for **Option B (`61845fa3`, Neon's pick)** on the Round 2 seed 1206 frontier captures (`hexread_3317_sheet_1208.png`; `main` control noted where it fails):

1. `"The ships are supposed to look realistic and cinematic."` (R523) - **PASS** (Option B reduces the plain grid to quiet ~1.05 px neutral hairlines in a tight local pool so warships, asteroids, and planet dominate the frame; `main` FAILS with 12-20 px chalky bars).
4. `"...we don't run into the issues of before with just empty looking husks or anything similar."` (R209) - **PASS** (sharp hairlines and trimmed glow skirts keep hull silhouettes and exterior detail unobstructed at both cam 170 and cam 26; no hull-interior change).
5. `"It doesn't feel like an explosion or major hit happened. It feels like they're just getting sliced in half"` (R186) - **PASS** (not affected by board grid lines; no combat/explosion visual code modified).
7. `"everything needs to be part of one model... it all has to be cohesive, not faked with paint"` (R558) - **PASS** (grid, move rims, hover/target rings, footprints, and drop-lines all stay unified under `line_style.gd` R362 with one analytical AA and pixel-ceiling law).
12. `"Let's ensure everything makes sense with scale of their model and their hex."` (R247) - **PASS** (single-width hex boundaries read crisply around frigates, cruisers, wings, and terrain hexes without bloated inside-out bars distorting hex scale; `main` FAILS).
14. `"I specifically do zoom in to look at [ships] so it's not just battle camera I care about"` (R509) - **PASS** (cam 26 captures prove Option B holds lines to ~2.2 px hairlines behind `Iron Dusk` and the Meridian cruiser instead of `main`'s 15-20 px bars; follow-up build should also land PR 3084's hidden resting drop-lines and remove the duplicate `REACH_RING` seam on move hexes).

---

## 7. Option Summary (One Line Each)

- **Control `main` (`e2816c3c`):** Broken by negative `PROJECTION_MATRIX[1][1]`; draws blurry 12-20 px inside-out double bars, corner blobs, heavy move glow skirts, and resting drop-line pegs.
- **Option A (`f9ff70a5`, Crisp Hairline Fix):** Fixes the blur with analytical fragment AA and single-width edges, but keeps cyan tint, wider `28..105` fade, and heavier `1.5`-unit move glow.
- **Option B (`61845fa3`, Neutral F1 Architectural - NEON PICK):** Crispest cinematic balance: ~1.05 px neutral silver-slate hairlines, tight `26..86` fade pool, clean move rims, sharp Z tactical grid, ships clearly win the frame.
- **Option C (`b9b8d9cb`, High-Contrast Precision Mix):** Razor-sharp non-additive `blend_mix` lines with zero bloom and strongest read over bright dust, but `0.34` alpha looks noticeably brighter/heavier over space than Option B.
- **PR 3084 (`fbafe1c3`, issue #3067):** Missing from this relay; code fixes the sign bug and lands needed hover-only drop-lines + Comfort setting, but should absorb Option B's analytical fragment AA, neutral colour, and tighter fade before landing.
