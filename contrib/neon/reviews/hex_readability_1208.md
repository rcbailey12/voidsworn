# Hex Grid Readability Review (Issue #3317, Final)

Date: 2026-12-08
Issue: #3317 (run 1 + Round 2 PC capture verdict, including PR 3084 `DROPLINES3067R2`)
Base: `main` (`e2816c3c035c62de5516ad20150fa7b000987e13`)
Relays:
- `rcbailey12/voidsworn-relay-2` `pc-out-hexread` (`9905eb9d342b32ac51c6a229b7ac31692af6e783`, folder `hexread_20261208_r1`: options A, B, C vs `main e2816c3c`)
- `rcbailey12/voidsworn-relay-2` `pc-out-3067r2` (`146ba41a3167f4a5989910c058b4c0dd3219be62`, folder `droplines_20261207_r2_fbafe1c3`: `DROPLINES3067R2`, PR 3084 `fbafe1c3` vs `main e2816c3c`)
Picture sheet: `contrib/neon/evidence/hexread_3317_sheet_1208.png` (5 columns side-by-side: Control `main`, PR 3084, Option A, Option B, Option C; stage `PC look, not installed`, 720 px per row + 1:1 native close crops, R556)
PR folded in: #3084 (issue #3067, head `fbafe1c39a82b51e088b9f1ded53a7262540ae98`, R554)
Bar card: `docs/RYANS_BAR.md` (on `main`, R569)
Model: gemini-4-neon

## Pick and Why (Plain Words for Ryan)

**Neon's pick: Option B (`61845fa3`, Neutral F1 Architectural) combined with PR 3084's hover-only height lines (`drop_k` + `Height lines` Comfort setting).**

Why this combination wins on the real 2560x1440 captures:
- **Today (`main e2816c3c`) is broken by a Vulkan sign bug.** Every hex line, hover ring, and Z tactical line draws inside out at ~12 to 20 pixels wide, overlapping its neighbors into blurry chalky double bars with glowing corner blobs. That is the exact blurry look you called out.
- **PR 3084 (`fbafe1c3`) proves hover-only height lines look much cleaner, but its grid still falls short.** On `rest_c170` and `rest_c26`, PR 3084 removes all 8 resting flight pegs (0 drawn at rest, 1 on plan, 1 on hover, 0 on Z), letting `Iron Dusk` float freely in space. However, its grid still draws vertex-only hard-step geometry with double-width shared edges: at cam 170 its `0.11 * 0.3` edge middles almost vanish between floating Y-shaped corners, at cam 26 its plain grid is still ~6 px wide (`2 * GRID_MAX_PX`) and its Z tactical grid is still ~12 px wide (`2 * CORE_MAX_PX`), and its move hexes keep the foggy `1.9`-unit blue glow skirt.
- **Option B (`61845fa3`) fixes the grid from top to bottom and lets the ships win the frame.** The plain grid becomes a razor-fine (~1.05 px at cam 170, ~2.2 px at cam 26) neutral silver-slate hairline in a tight local pool (`26..86`) around the active ship and cursor, with continuous edges and zero corner blobs or shimmer. Because it is neutral silver instead of cyan-blue, the blue move hexes, ember hover ring, mint/violet ship footprints, and rose nebula edges all separate cleanly. Even with Z's full tactical grid turned on, every line to the far horizon stays razor-sharp without burying the asteroids or planet.
- **Option A (`f9ff70a5`)** fixes the blur with clean analytical anti-aliasing, but keeps the cyan tint (too close to move blue), a wider fade pool, and thicker blue move-hex glow skirts.
- **Option C (`b9b8d9cb`)** is razor-sharp and uses non-additive blending (`blend_mix`) so lines never bloom over bright skies, but at `0.34` alpha its bright white-silver lines read noticeably heavier over space and ships (closer to a board-game grid). Worth borrowing `blend_mix` selectively for hover/target rings if Hollow Sun glare washes them out when the dead-star board is captured.

---

## Capture Accounting

- **Captured and passed (`OPUS3067_DROPLINES.bat`, live `battle.tscn`, seed 1206 frontier map `rock: stone, planet: 4, station: ring`, 2560x1440, `plan` / `rest` / `hover` / `tactical` at cam 170 and cam 26, `THRUST_PUFF PASS: 60 checks, 0 failures` on every head):**
  - Control `main` (`e2816c3c035c62de5516ad20150fa7b000987e13`)
  - PR 3084 (`fbafe1c39a82b51e088b9f1ded53a7262540ae98`, relay `pc-out-3067r2` `146ba41a`, 24 pictures; drop-lines: 1 on `plan`, 0 on `rest`, 1 on `hover`, 0 on `tactical`)
  - Option A (`neon/wip-hexread-a`, `f9ff70a5e57b6b167cfab1f0bf1b28293af2688a`, relay `pc-out-hexread` `9905eb9d`, 24 pictures)
  - Option B (`neon/wip-hexread-b`, `61845fa3b7d7b310cbba5758f5232f0b9196889d`, relay `pc-out-hexread` `9905eb9d`, 24 pictures)
  - Option C (`neon/wip-hexread-c`, `b9b8d9cba634796db8cfe47e9bf475445cf6ba8d`, relay `pc-out-hexread` `9905eb9d`, 24 pictures)
- **Missing capture in round 1:**
  - **Dead-star (Hollow Sun) board:** Seed 1206 rolled a frontier biome (`stone`, planet 4, ring station) only. Role-colour contrast against the Hollow Sun corona is assessed from `world_sky.gd` and `line_style.gd` code and should get one confirming capture on a dead-star seed when the chosen build lands.
  - **`look_bench.gd` note:** `godot/bench/look_moments_hexread.json` remains on `neon/issue-3317`, while actual board captures used `drop_lines_3067.gd` because `look_bench.gd --part moments` draws no hex grid (`godot/bench/look_bench.gd:46`).

---

## 0. RULEBOOK 6.9a Check (Authored vs Code-Drawn)

Per RULEBOOK 6.9a (`.claude/rules/godot-battle.md:96-103`), code-drawn board UI (hexes, lines, rings, plates, text) is exempt, while any glowing or animated effect in space must stay authored.

- **Plain hex grid, move/target/hover rings, ship footprints, and drop-lines:** Exempt board UI.
- **Borderline procedural animation/glow cleaned up:**
  1. **Moving holo sweep glint (`godot/render/board.gd:205`):** `k *= 1.0 + 0.9 * smoothstep(0.95, 1.0, sin(dot(wp.xz, vec2(0.018, 0.03)) - TIME * 0.9))` (reduced to `0.4` in PR 3084, still present). Removed (`0.0`) in all three options so the board grid is completely static and free of code-animated shimmer.
  2. **Soft glow skirts (`godot/render/line_style.gd:25-26, 140`, `godot/render/board.gd:112`):** `GLOW_W = 1.9` / `GLOW_K = 0.3` produced a wide milky halo around move hexes on `main` and PR 3084 (`plan_c170`, `plan_c26`). Option B trims this to `GLOW_W = 1.0`, `GLOW_K = 0.18` (Option C: `0.9` / `0.15`), keeping move borders crisp UI strokes.

---

## 1. Line Sharpness and Weight (Confirmed on Cam 170 and Cam 26 Captures)

1. **Primary bug on `main` (`godot/render/board.gd:177-181`, `godot/render/line_style.gd:131-132`):**
   - `RING_SHADER` divides by signed `PROJECTION_MATRIX[1][1]`, which is negative (`-2.4142` at fov 45) under Vulkan Forward+. That drives `px` and `w` negative, pins `w` to `-CORE_MAX_PX * |px|`, flips every ring inside out past its outer edge, disables `ls_dim`, and makes adjacent additive rings overlap into ~12 to 20 px blurry chalk bars with glowing corner blobs (`rest_c170`, `rest_c26`, `tactical_c170`, `hover_c170`).
2. **Why `abs()` alone (PR 3084) is not enough (`godot/render/board.gd:166-214, 528-541`):**
   - PR 3084 fixes `abs(PROJECTION_MATRIX[1][1])`, which eliminates the inside-out flip, **but** keeps `RING_SHADER` on vertex-moved hard-step geometry (`ALPHA = 1.0`, MSAA only), ignores camera-pitch foreshortening (`cos(0.98) = 0.557` at center, `~0.35` far), and draws both abutting hexes (`2 * w`).
   - Confirmed in `pc-out-3067r2`: PR 3084's `rest_c26` lines are still ~6 px wide (`2 * GRID_MAX_PX = 6 px`), its `tactical_c26` lines are ~12 px wide (`2 * CORE_MAX_PX = 12 px`), and its `tactical_c170` lines are visibly heavier than Option B's single-width hairlines.
3. **Analytical fragment AA + single-width shared edges (Options A/B/C):**
   - Computing exact hex-local inward distance `d = 8.660254 - max(q.x, 0.5 * q.x + 0.8660254 * q.y)` and true Euclidean screen gradient `px = ls_px(d)` at the top of `RING_SHADER` `fragment()` (before any `discard` or `under_hulls`), drawing `0.5 * w` per hex on shared plain edges, and applying analytical `LS_AA_K * px` smoothing (`0.75 * px` in B and C) makes horizontal and diagonal hex edges match seamlessly at cam 170 and cam 26 with zero staircasing or moire.
4. **Tighter AA and glow skirts in `line_style.gd` (`line_style.gd:139-141, 203, 228`, `board.gd:112`):**
   - Replacing Manhattan `fwidth` (up to `1.414x` over-wide on diagonals) with `min(fw, LS_AA_K * px)` in `ls_line2`, `QUAD_SHADER`, and `MARK_SHADER`, and reducing `GLOW_W` (`1.9 -> 1.0`) and `GLOW_K` (`0.30 -> 0.18`), visibly sharpens move hexes, selection rings, nebula edges, and drop-lines (`plan_c170`, `plan_c26`).
5. **MSAA/TAA/DoF (`project.godot:46`, `main.gd:31`, `battle.gd:583-603`, `camera_rig.gd:52,83`):**
   - Default battle settings use 4x MSAA with TAA and FXAA off and `render_scale = 1.0`; `close_dof` is off above `r = 105`. TAA/DoF are not causing the cam 170 blur, and analytical fragment AA also keeps lines clean for players on 2x MSAA, FXAA, or FSR 2.2.

**What to change:** Adopt Option B's `line_style.gd` constants (`CORE_W 0.22`, `CORE_PX 1.15`, `CORE_MAX_PX 3.5`, `GRID_W 0.15`, `GRID_PX 1.05`, `GRID_MAX_PX 2.2`, `AA_K 0.75`, `WIDEN_DIM 0.35`, `GLOW_W 1.0`, `GLOW_K 0.18`) and analytical `RING_SHADER` fragment AA.

---

## 2. Grid Reach and Fade (RULEBOOK 10.1)

- `main` and PR 3084 (`28..118` focus, `12..52` cursor at `0.85`, `mix(0.3, 1.0, tick)`, `board.gd:200-205`):
  - On `main`, the wide 5.2-hex fade creates a broad chalky haze.
  - On PR 3084 (`rest_c170`), lowering `grid_holo.a` to `0.11` with `mix(0.3, 1.0, tick)` makes hex edge midpoints (`~0.03` linear) nearly vanish between bright Y-shaped corner dots.
- **Option B (`26..86` focus, `14..46` cursor at `0.95`, `mix(0.72, 1.0, tick)`, no glint)** produces the cleanest RULEBOOK 10.1 pool: continuous hairline hexes right around the active ship and cursor that fade cleanly into cinematic space with zero corner dots or shimmer.
- **What to change:** Use Option B's `26..86` focus / `14..46` cursor ramp, `0.72` edge floor, zero holo glint, and keep Z's board-wide tactical toggle (`mode == 3`).

---

## 3. When Grid, Move/Target Rings, and Drop-Lines Appear

- **Drop-lines (confirmed visually in `pc-out-3067r2` vs `pc-out-hexread`):**
  - On `main` and wip options A/B/C (which did not include PR 3084's drop-line code), all 8 raised hulls and wings draw resting pegs (`rest_c26` clearly shows the mint peg under `Iron Dusk`).
  - On PR 3084 (`fbafe1c3`), `rest_c170`, `rest_c26`, `tactical_c170`, and `tactical_c26` draw **0** drop-lines; `plan_c170` and `plan_c26` draw **1** (`x06` only); `hover_c170` and `hover_c26` draw **1** (`x011` only). Ships float cleanly at rest, matching R554 and RULEBOOK 7.10, with Settings > Comfort > `Height lines: On hover | Always` for players who want them on.
- **Move hexes (`plan_c26` 1:1 close crop):** Every shared border between two reachable blue hexes currently draws three closely spaced parallel lines up close (Hex A `FILL_SHADER` rim + `RING_SHADER` `REACH_RING` + Hex B `FILL_SHADER` rim). In the follow-up implementation PR, stop putting `REACH_RING` into `rings` on `style_over` 1/2 hexes (`battle.gd:6232`, `board.gd:607-608`) so move hexes draw one crisp rim.
- **Hover vs target ring (`board.gd:609-612`):** Keep `TARGET_RING` (red) instead of overwriting it with `HOVER_RING` (ember) when hovering an in-range enemy.
- **Z tactical toggle (`board.gd:955-971, 1015-1033`):** Confirmed working cleanly across all captures.

---

## 4. Role Colours Against the New Skies (Frontier + Galaxy #3120, Hollow Sun)

- **Verified on seed 1206 frontier captures (galaxy dust band, planet, rose nebula, debris, asteroids):**
  - **Option B neutral F1 silver-slate (`grid_holo` `(0.76, 0.81, 0.88, 0.17)`, `grid_tactical` `(0.74, 0.79, 0.86, 0.18)`):** Clearly separates from blue move hexes (`plan_c170`), ember hover rim (`hover_c170`), mint ally footprints (`rest_c170`), violet enemy broken hexes + drop-line (`hover_c170`), rose nebula edges (`hover_c170`, `tactical_c170`), and amber solid-ground rims (`tactical_c170`). Stays quietly readable over bright galaxy dust without overpowering ships.
  - **Cyan `grid_holo` (`main`, PR 3084, Option A):** Sits too close in hue to `move_rim` blue on `plan_c170`.
  - **Option C (`blend_mix`, `(0.80, 0.85, 0.92, 0.34)`):** Strongest read over bright galaxy dust and zero additive bloom, but noticeably heavier over open space and ships at rest and in Z tactical view.
- **Hollow Sun / dead-star sky (not captured in round 1):**
  - Per `world_sky.gd:39, 195-198`, dead-star sky and Hollow Sun corona are warm orange-amber (`c3 = (1.0, 0.62, 0.3)`). Option B's cool neutral silver-slate grid and blue move hexes have strong complementary contrast against warm orange, while additive ember `hover` / `target_plan` / `edge_solid` risk crossing `glow_hdr_threshold = 0.8` (`look.gd:537`) over the sun disc. Capture one dead-star seed on the build PR; if additive hover/target rings wash out over the sun disc, apply Option C's `blend_mix` mode selectively to `style > 0.5` rings.

---

## 5. Issue 3067 / PR 3084 Fold-In (`DROPLINES3067R2`, `fbafe1c3` vs `main e2816c3c`)

Evaluated directly from relay `pc-out-3067r2` (`146ba41a`, `droplines_20261207_r2_fbafe1c3`, 24 pictures, seed 1206, shown in column 2 of `contrib/neon/evidence/hexread_3317_sheet_1208.png`) alongside Neon's merged #3067 look review (`contrib/neon/reviews/look_3067_r2.md`, PR #3347, PASS for #3067's own scope):

- **Verdict:** PR 3084 already **helps substantially and passed its own #3067 look (`look_3067_r2.md`)** for fixing the Forward+ sign bug and hiding resting drop-lines; it can land once rebased onto `main`, **or** absorb Option B's sharper grid shader before landing so Ryan does not see an intermediate step with dotty edges and double-width close-up lines.
- **What helps (keep):**
  1. Hover/select/planning-only drop-lines (`line_style.gd` `drop_k`, `ship_view.gd:_draw_drop`) and Settings > Comfort > `Height lines: On hover | Always` (`main.gd`, `title.gd`). Visually confirmed on `rest_c170`/`rest_c26`/`tactical_c170`/`tactical_c26` (0 pegs drawn), `plan_c170`/`plan_c26` (`x06` only), and `hover_c170`/`hover_c26` (`x011` only).
  2. `abs(PROJECTION_MATRIX[1][1])` fix eliminates `main`'s catastrophic inside-out bars (`13.2 px` -> `3.6 px` paired at `rest_c170`, `15.9 px` -> `5.9 px` paired at `rest_c26`, measured in `look_3067_r2.md`).
  3. Complete test coverage (`drop_line_3067_check.gd`, updated checks, `THRUST_PUFF PASS: 60 checks`) and `drop_lines_3067.gd`.
- **What still needs Option B (either folded into PR 3084 before merge or landed right after Ryan picks):**
  1. Replace PR 3084's vertex-only hard-step `RING_SHADER` (`ALPHA = 1.0`, MSAA only, `2 * w` shared edges) with Option B's analytical fragment AA (`ls_px(d)`, `0.5 * w` shared plain edges, `0.75 * px` AA). On `pc-out-3067r2`, PR 3084's paired shared edges still measure `5.9 px` at `rest_c26` and `12.6 px` at `tactical_c26` (`6.4 px` at `tactical_c170`), versus Option B's single-width `~2.2 px` / `~3.5 px` hairlines.
  2. Replace PR 3084's cyan `grid_holo` (`0.11` alpha + `0.3` edge floor, which leaves faint floating corner dots on `rest_c170`) and remaining `0.4` holo sweep glint with Option B's neutral F1 silver-slate `(0.76, 0.81, 0.88, 0.17)`, `0.72` edge floor, tighter `26..86` focus fade, and `0.0` glint.
  3. Adopt Option B's trimmed move glow (`GLOW_W 1.0`, `GLOW_K 0.18`) and Euclidean `ls_px` AA in `ls_line2` / `QUAD_SHADER` / `MARK_SHADER` (PR 3084's `plan_c170` and `plan_c26` still show the foggy `1.9`-unit glow skirt), and omit duplicate `REACH_RING` on `style_over` 1/2 move hexes.
  4. Merge current `main` into PR 3084 before landing (PR 3084 is based on `b10a15de`, 120 commits behind `e2816c3c`). Note that the missing amber hover rim on `fbafe1c3`'s `hover_c170.png` is a known `drop_lines_3067.gd` mouse-motion flake already documented in `look_3067_r2.md` (`hover_c26.png` 1 s later renders the amber hover rim cleanly).

---

## Ryan's bar

### All visuals
1. PASS: Option B turns the plain grid into quiet ~1.05 px neutral hairlines in a tight local pool so warships, asteroids, and planet win the frame (and PR 3084 confirms removing resting drop-line pegs makes ships look cleanly cinematic; `main` fails with 12-20 px chalky bars).
4. PASS: Sharp hairlines and trimmed glow skirts keep hull silhouettes and exterior detail unobstructed at both cam 170 and cam 26; no hull-interior regression.
5. PASS: Board grid UI change does not affect combat hits or explosions.
7. PASS: Grid, move rims, hover/target rings, ship footprints, and drop-lines remain unified under `line_style.gd` (R362) with one analytical AA and pixel-ceiling law.
12. PASS: Single-width hex boundaries read crisply around frigates, cruisers, wings, and terrain hexes without inside-out bars distorting hex scale (`main` fails; PR 3084 still draws ~6 to 12 px double-width lines at cam 26).
14. PASS: Cam 26 close-ups confirm Option B holds lines to ~2.2 px hairlines behind `Iron Dusk` and the Meridian cruiser instead of `main`'s 15-20 px bars (combine with PR 3084's hidden resting drop-lines and drop the duplicate `REACH_RING` move seam on the build PR).

### Ships
n/a

### Effects
n/a

### Sound and screens
n/a

## Option Summary (One Line Each)

- **Control `main` (`e2816c3c`):** Broken by negative Vulkan `PROJECTION_MATRIX[1][1]`; draws blurry 12 to 20 px inside-out double bars, corner blobs, heavy move glow skirts, and resting drop-line pegs.
- **PR 3084 (`fbafe1c3`, issue #3067, `DROPLINES3067R2`):** Fixes the sign bug and cleanly hides resting drop-lines (0 at rest, 1 on plan/hover), but leaves faint dotty corners at cam 170, ~6 to 12 px double-width lines at cam 26, foggy move glow skirts, and cyan tint.
- **Option A (`f9ff70a5`, Crisp Hairline Fix):** Fixes the blur with clean analytical fragment AA and single-width edges, but keeps cyan tint, wider `28..105` fade, and heavier `1.5`-unit move glow.
- **Option B (`61845fa3`, Neutral F1 Architectural - NEON PICK):** Best balance of cinematic space and tactical clarity: ~1.05 px neutral silver-slate hairlines (~2.2 px at cam 26), tight `26..86` local pool, clean move rims, sharp Z tactical grid, ships win the frame.
- **Option C (`b9b8d9cb`, High-Contrast Precision Mix):** Pin-sharp non-additive `blend_mix` lines with zero bloom and strongest read over bright dust, but `0.34` alpha looks noticeably brighter and heavier over space than Option B.
