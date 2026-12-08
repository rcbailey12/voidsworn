# Hex Grid Readability Review (Issue #3317, Round 1 Draft)

Date: 2026-12-08
Issue: #3317 (run 1, code and shader audit; Round 2 picture sheet and final verdict follow PC captures)
Base: `main` (`e2816c3c035c62de5516ad20150fa7b000987e13`)
PR folded in: #3084 (issue #3067, head `fbafe1c39a82b51e088b9f1ded53a7262540ae98`, R554)
Bar card: `docs/RYANS_BAR.md` (PR #3307, branch `claude/project-thread-6eipv8`, head `bfab2f80`)
Model: gemini-4-neon

## Lead Answer

Today's battle hex grid reads blurry at camera 170 on `main` for four compounding reasons, starting with a severe Forward+ sign bug:

1. **Inside-out 12-14 px additive bars on Vulkan Forward+ (`godot/render/board.gd:177-181`).** `RING_SHADER` divides by signed `PROJECTION_MATRIX[1][1]`, which is negative (`-2.4142`) under Vulkan Forward+. That drives `px` and `w` negative, pushes every hex ring's inner vertices outward past the hex boundary (`+0.953` world units into neighboring hexes), disables `ls_dim`, and makes neighboring additive rings overlap into fuzzy ~12.6 px double bands. Hover, target, move, and Z tactical rings all hit this same bug.
2. **No analytical fragment anti-aliasing, no foreshortening compensation, and double-width shared edges (`godot/render/board.gd:166-214, 528-541`).** Even after PR 3084 fixes `abs(PROJECTION_MATRIX[1][1])`, `RING_SHADER` outputs hard-step `ALPHA = 1.0` geometry with zero fragment-shader AA, relies solely on viewport MSAA (4x on Max, 2x on High, 0x on Low or FSR 2.2), ignores camera-pitch foreshortening (`cos(0.98) = 0.557` at board center, down to `~0.35` on the far side), and draws both sides of every shared edge (`2 * w`).
3. **Over-wide AA skirts and glow halos in the shared stroke (`godot/render/line_style.gd:139-141`, `godot/render/board.gd:111-114`).** `ls_line2`, `QUAD_SHADER`, and `MARK_SHADER` soften edges over `fwidth()` (Manhattan norm, up to `1.414x` wider than true Euclidean pixel size `ls_px` on angled lines). Move hexes also draw BOTH a `FILL_SHADER` rim with a `1.9`-unit (`~14.5` px at cam 170) glow skirt AND an overlapping `REACH_RING` in `RING_SHADER`.
4. **Wide hazy fade halo, corner-dot contrast drop, cyan tint, and additive bloom (`godot/render/board.gd:200-205`, `godot/render/line_style.gd:35-38`, `godot/render/look.gd:536-546`).** In default `cine` look (`mode == 1`), `grid_holo` fades lazily across 5.2 hexes (`28` to `118` world units), dims edge centers to `0.3x` while pulsing corners up to `1.9x` with a moving sine wave, uses cyan-blue instead of neutral F1 grey, and lets additive orange/red hover and target rings exceed `glow_hdr_threshold = 0.8` over the bright Hollow Sun sky.

**Provisional pick (pending Round 2 PC captures):** **Option B (`neon/wip-hexread-b`)** paired with PR 3084's hover/select/planning-only drop-lines and `Height lines` Comfort setting. Option B fixes `abs(PROJECTION_MATRIX[1][1])`, moves `RING_SHADER` to foreshortening-compensated analytical fragment AA (`ls_px(d)`), draws shared edges at exact single-stroke width, removes the code-animated holo sweep glint, returns `grid_holo` and `grid_tactical` to crisp F1 neutral silver-slate, tightens the 10.1 fade pool, and trims the move-rim glow skirt. Option A tests a minimal cyan-preserving fix; Option C tests non-additive `blend_mix` hairlines for maximum contrast and zero bloom over the Hollow Sun.

---

## 0. RULEBOOK 6.9a Check (Authored vs Code-Drawn)

Per RULEBOOK 6.9a (`.claude/rules/godot-battle.md:96-103`), code-drawn board UI (hexes, lines, rings, plates, text) is exempt, while any glowing or animated effect in space must stay authored.

- **Plain hex grid, move/target/hover rings, footprint markers, drop-lines:** Exempt board UI.
- **Borderline items to clean up:**
  1. **Code-animated holo sweep wave (`godot/render/board.gd:205`):** `k *= 1.0 + 0.9 * smoothstep(0.95, 1.0, sin(dot(wp.xz, vec2(0.018, 0.03)) - TIME * 0.9))` (reduced to `0.4` in PR 3084). This is a procedural travelling shimmer over the plain grid that adds flicker, softens visual stillness, and sits on the wrong side of 6.9a's "anything glowing or animated must stay authored" boundary. All three throwaway options (`wip-hexread-a/b/c`) remove it.
  2. **Procedural edge shimmer and glow skirts (`godot/render/line_style.gd:25-28, 140, 144`, `godot/render/board.gd:112`):** `ls_breath` (`BREATH = 0.18`) pulses terrain/hazard edges with a code sine wave, and `GLOW_W = 1.9` / `GLOW_K = 0.3` adds a soft code gradient band to move rims (`FILL_SHADER:112` passes `g = 1.0`), paths, and terrain edges. Plain grid and target/hover rings already pass `g = 0.0` (`NO_GLOW`, `line_style.gd:105-106`). Options B and C trim `GLOW_W` and `GLOW_K` so move and terrain borders stay tight UI strokes instead of soft glowing halos.

---

## 1. Line Sharpness and Weight (Why Cam 170 Reads Blurry)

### Code Inventory

- Shared line law (R362, `docs/playbooks/scale.md` section 6): `godot/render/line_style.gd:15-28, 131-144`
  - `CORE_W = 0.32`, `CORE_PX = 1.4`, `CORE_MAX_PX = 6.0`, `DROP_MAX_PX = 3.0`, `DOT_R = 0.55`, `DOT_MAX_PX = 7.0`, `GLOW_W = 1.9`, `GLOW_K = 0.3`, `WIDEN_DIM = 0.6`, `BREATH = 0.18`.
  - `ls_core_w(fw) = min(max(LS_CORE_W, LS_CORE_PX * fw), max(LS_CORE_MAX_PX, LS_CORE_PX) * fw)` (`line_style.gd:131`).
  - `ls_dim(w) = mix(1.0, LS_CORE_W / max(w, LS_CORE_W), LS_WIDEN_DIM)` (`line_style.gd:132`).
- Hex grid and overlay rings: `godot/render/board.gd:146-215` (`RING_SHADER`), `godot/render/board.gd:521-548` (`_hex_mesh`).
- Move hex rims and threat hatching: `godot/render/board.gd:82-145` (`FILL_SHADER`).
- Ship footprints and selection rings: `godot/render/line_style.gd:214-232` (`MARK_SHADER`, `MARK_W = 0.5`), `godot/render/ship_view.gd:1034-1075`.
- Drop-lines and anchor dots: `godot/render/line_style.gd:188-206` (`QUAD_SHADER`), `250-276` (`DOT_SHADER`), `godot/render/ship_view.gd:817-958`.
- Anti-aliasing and post-processing:
  - `godot/project.godot:46` (`msaa_3d = 2`, i.e., 4x MSAA), `godot/main/main.gd:31` (`taa = false`, `battle_aa = "default"`, `render_scale = 1.0`), `godot/scenes/battle/battle.gd:583-603` (`apply_quality_to`: Max = 4x MSAA, High = 2x MSAA, Low = FXAA, FSR 2.2 disables MSAA and uses temporal scaling at 1.0 or 0.8).
  - `godot/render/look.gd:522-546` (AgX tonemapper, `glow_enabled = true`, `glow_hdr_threshold = 0.8`, `glow_intensity = 0.6`, levels 1-4 active).
  - `godot/render/camera_rig.gd:14-15, 48-52, 83` (`r = 170`, `b = 0.98` rad / `56.15 deg` from vertical, `fov = 45`; `close_dof` is off above `r = 105`, so DoF is not blurring cam 170).

### Root-Cause Breakdown at Camera 170 (1920x1080, fov 45, b = 0.98)

1. **Catastrophic Forward+ sign bug on `main` (`godot/render/board.gd:177-181`).**
   - At `dist = 170`, `fov = 45`, Vulkan Forward+ has `PROJECTION_MATRIX[1][1] = -2.4142`.
   - `px = 2.0 * 170.0 / (-2.4142 * 1080.0) = -0.1304`.
   - `ls_core_w(-0.1304)` returns `-6.0 * 0.1304 = -0.782` (negative ceiling).
   - `VERTEX.xz -= dir * (w - LS_CORE_W) * 1.1547` shifts inner vertices outward by `+1.273` world units, from radius `9.68` to `10.953`, turning every ring inside out (`0.825` world units perpendicular outside the hex).
   - Adjacent hexes' inside-out rings overlap on both sides of every shared edge (`1.65` world units = `~12.6` px perpendicular), summing via `blend_add` with `thin = ls_dim(-0.782) = 1.0` (no widen-dim). Even at cam 26 (`dist = 26`, `px = -0.020`, `w = -0.12`), rings still flip inside out to radius `10.188`.
   - Secondary geometry bug on line 180: `_hex_mesh` (`board.gd:535-536`) places inner corners at `rad - CORE_W` along the spoke instead of `rad - CORE_W * 1.1547`, so `(w - LS_CORE_W) * 1.1547` leaves a 13% error when `w == CORE_W`. (Fixed in PR 3084 as `w * 1.1547 - LS_CORE_W`.)

2. **No fragment AA, no perspective foreshortening compensation, and 2x shared-edge thickness (`godot/render/board.gd:166-214, 528-541`).**
   - `RING_SHADER` draws a geometric triangle strip with hard `ALPHA = 1.0` and zero fragment-shader edge smoothing, unlike `LS.SHADER`, `QUAD_SHADER`, `MARK_SHADER`, and `FILL_SHADER`.
   - At pitch `b = 0.98` rad (`33.85 deg` elevation), horizontal hex edges foreshorten by `cos(0.98) = 0.557` at board center and `~0.35-0.42` toward the top of the frame. Because `RING_SHADER` sizes `px` perpendicular to the camera ray, horizontal edges shrink to nearly half the screen thickness of vertical/diagonal edges. At PR 3084's `GRID_W = 0.16` (`1.4 px` perpendicular), horizontal edges fall to `~0.78 px` (`~0.5 px` far), breaking up and shimmering under 4x MSAA (and worse on High 2x or Low/FSR2).
   - Every shared interior hex boundary draws two abutting rings (one from each hex), doubling visual line weight to `2 * w` across every interior edge (`~4.9 px` at `CORE_W = 0.32` at cam 170; `~2.8 px` at `CORE_PX = 1.4`).

3. **Soft `fwidth` AA kernels and wide glow skirts (`godot/render/line_style.gd:139-141, 203, 228`, `godot/render/board.gd:112`).**
   - `fwidth(v) = |dFdx(v)| + |dFdy(v)|` overstates Euclidean pixel gradient `ls_px(v)` by up to `1.414x` on diagonal/hex edges. Using `fwidth` for `smoothstep` on `1.2-1.4 px` strokes creates soft fuzzy borders on move rims, paths, drop-lines, and ship footprint rings.
   - Move hexes (`FILL_SHADER:112`) pass `g = 1.0`, adding a `1.9`-unit (`~14.5 px` at cam 170) inward glow band on top of `REACH_RING` (`board.gd:607-608`, `battle.gd:6232`).

4. **MSAA/TAA, `WIDEN_DIM`, and sky contrast.**
   - Default `battle_aa = "default"` uses 4x MSAA with TAA and FXAA off (`main.gd:31`, `battle.gd:591-597`), so TAA is NOT the primary default blur (though players who pick `taa` or `fsr2_quality` will get additional temporal smearing on sub-pixel lines).
   - `WIDEN_DIM = 0.6` (`line_style.gd:27, 132`) is too aggressive once `GRID_W` drops below `0.24`: at cam 170 and zoomed out (`r > 170`), dimming the already faint `grid_holo` edge centers (`0.3x` tick factor) turns lines into low-contrast haze against textured skies.
   - Over bright skies (Hollow Sun corona, merged #3120 galaxy core, bright nebulae), additive `blend_add` rings lose saturation and cross `glow_hdr_threshold = 0.8` (`look.gd:537`), adding post-process screen bloom blur.

### What We Would Change (Point 1)

- Fix `abs(PROJECTION_MATRIX[1][1])` in `RING_SHADER` vertex shader and size the ring quad with generous inward room (`clamp(..., 1.4, 5.5)`).
- Compute exact hex-local inward distance `d = 8.660254 - max(q.x, 0.5 * q.x + 0.8660254 * q.y)` and true foreshortening-compensated pixel gradient `px = ls_px(d)` at the top of `RING_SHADER` `fragment()` (before any `discard` or `under_hulls`, preventing 2x2 derivative glitches).
- Draw shared plain-grid edges at `0.5 * w` per hex (so adjacent hexes form one exact `w`-wide stroke across the boundary) with analytical `smoothstep` AA (`0.75 * px` to `0.85 * px`), and single-hex overlay rings (`style > 0.5`) at full `w` inside their hex with analytical AA on both edges.
- Tighten `ls_line2`, `QUAD_SHADER`, and `MARK_SHADER` AA from `fwidth` to `min(fw, AA_K * px)` and reduce `GLOW_W` / `GLOW_K` so move rims and terrain edges stay crisp.

---

## 2. Grid Reach and Fade (RULEBOOK 10.1)

### Current Behaviour

- Default player look `cine` (`godot/world/board_look.gd:80`) runs `RING_SHADER` in `mode == 1` (`holo`), with focus on the active ship `sel` or `cam.t` (`godot/scenes/battle/battle.gd:6353`) and cursor at the hovered hex (`godot/render/board.gd:641`).
- Focus fade (`godot/render/board.gd:200`): `kf = 1.0 - smoothstep(28.0, 118.0, distance(wp.xz, focus.xz))`. Full to `1.6` hexes, then a sprawling `90`-unit (`5.2`-hex) soft fade out to `6.8` hexes. At cam 170 that leaves a broad hazy halo of dimly fading grid lines across much of the board.
- Cursor fade (`godot/render/board.gd:201`): `kc = 1.0 - smoothstep(12.0, 52.0, distance(wp.xz, cursor.xz))`, weighted `0.85`.
- Corner-tick weighting (`godot/render/board.gd:202-204`): `mix(0.3, 1.0, tick)` drops edge midpoints to 30% of corner brightness. Once lines are properly thin (`~1.1-1.4 px`), a 3.3:1 drop makes hexes break into floating corner crosses with nearly invisible sides.
- Moving holo sweep (`godot/render/board.gd:205`): adds `+0.9x` (`+0.4x` in PR 3084) diagonal pulse wave.
- Tactical Z view (`board_look.gd:66`, `mode == 3`): `k = 1.0` board-wide, with `underlay = 0.45` and `fills = true`.

### What We Would Change (Point 2)

- Keep RULEBOOK 10.1's local pool around active ship + cursor and Z's board-wide tactical toggle.
- Tighten the `cine` focus ramp from `28..118` to `26..86` (Option B; `28..105` in Option A; `30..95` in Option C) and cursor ramp from `12..52` to `14..46` at `0.95` weight so the grid ends cleanly instead of trailing off as a wide blurry mist.
- Raise the edge-center floor from `0.3` to `0.55` (Option A), `0.72` (Option B), or `0.85` (Option C) so edges read as continuous crisp hexes with only subtle corner anchors.
- Remove the travelling sine glint (`board.gd:205`).

---

## 3. Visibility Rules (Grid, Move/Target Rings, Drop-Lines)

### Current Behaviour

- **Grid:** Local `cine` pool (`mode = 1`) at all times during battle; `Z` key or `Grid (Z)` button (`board.gd:955-971, 1015-1033`) toggles full tactical view (`mode = 3`, terrain/solid/cover edges, enemy reach hatching). Hidden during title showcase (`board.gd:998-1012`) and faded by `cut_overlay_alpha` during cut-ins (`board.gd:651-659`).
- **Move hexes (`battle.gd:6227-6237, 6326-6337`):** Drawn whenever `_can_act()` and a usable player ship `sel` is selected (outside `nova`/`blink`/`ram`). Currently **double-drawn**: `FILL_SHADER` draws a blue lit rim + `1.9`-unit glow (`style = 1` or `2`), AND `RING_SHADER` draws `REACH_RING` (`board.gd:607-608`, `a * 0.5`) on top of the same hex. (`board.set_outline` is a no-op at `board.gd:668-671`.) Hovering an empty reachable hex upgrades `style` to `2`, draws `HOVER_RING` (ember), facing arrow, and `path_line`.
- **Planning (`battle.gd:6279-6306`, `plan_ghost.gd`):** Shows `style = 2` on planned footprint, `plan_ghost` hull silhouette, `path_line`, and `TARGET_PLAN` orange rings on enemies reachable from attack-move stop hex.
- **Target rings (`battle.gd:6238-6241, 6311-6324`, `board.gd:609-612`):** `TARGET_RING` (red) on in-range enemies; `TARGET_ON` (white-hot) on secondary planned targets (`aims`), while active `target` uses HUD screen-space brackets. **Note a minor cue clash at `board.gd:609-610`:** hovering an enemy hex overwrites `TARGET_RING` (red) with `HOVER_RING` (ember), masking the red fireable ring while hovering the target.
- **Ship markers (`ship_view.gd:1034-1075, 1256-1262`):** Permanent `footprint_ally` (mint ring) / `footprint_enemy` (broken violet hex); `select` (ember) / `select_enemy` (lilac) / `aim` (danger red) selection rings via `MARK_SHADER`.
- **Drop-lines (`ship_view.gd:817-958`):** On `main`, every raised hull and wing draws a resting drop-line (`DROP_A[0] = 0.43`) and anchor dot at all times. On PR 3084 (R554, RULEBOOK 7.10), drop-lines and dots hide at rest and ease in only on hover, selection, or planning (with `Settings > Comfort > Height lines: On hover | Always`).

### What We Would Change (Point 3)

- Land PR 3084's hover/select/planning-only drop-lines + `Height lines` setting (R554 / 7.10).
- In the follow-up implementation PR (after Ryan picks a look), stop double-drawing `REACH_RING` in `RING_SHADER` on hexes where `FILL_SHADER` already draws the move rim (`style_over` 1 or 2), and avoid letting `HOVER_RING` overwrite `TARGET_RING` on a valid target hex.

---

## 4. Role Colours Against the New Skies (Galaxy #3120, Hollow Sun)

Checked `godot/render/line_style.gd:33-102` against `godot/world/world_sky.gd` (`deadstar`: warm orange-rust `c1=(0.62,0.22,0.08)`, `c3=(1.0,0.62,0.3)` + Hollow Sun corona; `frontier`: warm amber dust `tint=(0.75,0.55,0.38)` + 12-14 deg merged galaxy #3120 at `world_sky.gd:921-926`; plus `world`/`deep` cool blue skies):

| Role | Current (`line_style.gd`) | Read vs Hollow Sun (`deadstar`) | Read vs Frontier + Galaxy #3120 | Recommendation |
|---|---|---|---|---|
| `grid` (F1 neutral) | `(0.66, 0.70, 0.78, 0.075)` | Unused in `cine` (`today` only) | Unused in `cine` | Bring F1 neutral slate back to `grid_holo` and `grid_tactical` |
| `grid_holo` (`cine`) | `(0.55, 0.85, 1.0, 0.20)` (PR 3084: `0.11`) | High hue contrast vs orange, but clashes with blue move hexes; `0.11 * 0.3 = 0.033` edge centers vanish | Washes out over bright #3120 galaxy core and cool skies; confuses with move blue | Shift to neutral cool silver-slate `(0.76, 0.81, 0.88)` (Option B) or `blend_mix` `(0.80, 0.85, 0.92)` (Option C) |
| `grid_tactical` (`Z`) | `(0.60, 0.80, 0.95, 0.13)` | Readable over `0.45` underlay, still leans blue | Same blue overlap with move hexes | Match neutral slate `(0.74, 0.79, 0.86, 0.18)` |
| `move_rim` / `move_rim_hot` | `(0.30, 0.62, 0.85)` / `(0.64, 0.88, 1.0)` | Excellent complementary contrast against Hollow Sun | Good on frontier; glow skirt softens edge over galaxy core | Keep hue (F1 move blue); trim glow skirt (`GLOW_W`, `GLOW_K`) and tighten AA |
| `hover` / `select` / `target_plan` / `edge_solid` | Ember/orange `(1.0, 0.54, 0.23)` to `(1.0, 0.62, 0.22)` | **Risk:** same orange-amber hue as Hollow Sun corona; `blend_add` pushes past `0.8` HDR glow threshold into peach-white bloom | Strong against frontier space | Test `blend_mix` (Option C) on `RING_SHADER` so hover/target rings hold saturated hue without additive bloom over the Hollow Sun |
| `target` / `aim` | Red `(1.0, 0.25, 0.20, 0.95)` | Distinct from orange, but additive red over bright orange corona blooms warm-pink | Strong | Sharper single-hex ring + optional `blend_mix` keeps red saturated over sun |
| `threat` (bone, R174) | `(0.941, 0.918, 0.871)` at `0.022-0.034` hatch | Subtle in Z (`underlay 0.45` helps) | Can wash out over bright #3120 galaxy core | Keep bone (R174); verify in Round 2 Z captures |
| `edge_neb` / `edge_storm` / `edge_debris` | Rose / yellow / tan (`hazard_edge 0.25`, `hover_cover 0.35`) | Warm rose and tan have low hue separation over warm rust/orange dead-star sky | Readable on dark frontier space; softer over bright nebula/dust | Sharper `ls_line2` AA + tighter glow skirt improves edge crispness without raising clutter |
| `footprint_ally` / `footprint_enemy` | Mint `(0.32, 0.94, 0.77)` / Violet `(0.62, 0.22, 1.0)` | Both separate cleanly against Hollow Sun (`MARK_SHADER` uses `blend_mix`) | Mint strong everywhere; violet dark-luminance on deep space | Keep hues; tighten `MARK_SHADER` AA (`ls_px` instead of `fwidth`) |

---

## 5. Issue 3067 / PR 3084 Assessment (`fbafe1c3`)

- **What helps and should stay:**
  1. `abs(PROJECTION_MATRIX[1][1])` + `w * 1.1547 - LS_CORE_W` fix in `godot/render/board.gd:179-189` (eliminates the ~14 px inside-out bar bug).
  2. Hover/select/planning-only drop-lines (`line_style.gd` `drop_k`, `ship_view.gd:_draw_drop`) and Settings > Comfort > `Height lines: On hover | Always` (`main.gd`, `title.gd`) matching R554 / RULEBOOK 7.10.
  3. Separate plain-grid width/ceiling (`GRID_W`, `GRID_MAX_PX`) leaving Z tactical, hover, and target rings at full width.
  4. Tests (`drop_line_3067_check.gd`, updated checks) and the live-battle capture script (`godot/bench/drop_lines_3067.gd`).
- **What still needs to change before (or as) PR 3084 lands (to be verified on Round 2 captures):**
  1. PR 3084 keeps `RING_SHADER` on vertex-moved hard-edge geometry (`ALPHA = 1.0`) with no analytical fragment AA and no foreshortening compensation. At `GRID_W = 0.16`, foreshortened horizontal edges at cam 170 fall to `~0.78 px` (`< 1 px`), risking aliasing and vanishing horizontal lines, while shared interior edges still draw `2 * w` wide.
  2. Dropping `grid_holo.a` to `0.11` while keeping `mix(0.3, 1.0, tick)` leaves edge centers at `~0.03` linear additive (after `ls_grid_dim`), likely too faint over frontier dust, galaxy #3120, and the Hollow Sun.
  3. Keeps the cyan `grid_holo` tint, the wide `28..118` fade ramp, and the `0.4` code-animated holo sweep glint.
  4. PR 3084 is 120 commits behind `main` (`e2816c3c`) and needs a rebase/merge plus whichever sharp-grid option (A, B, or C) Ryan selects in Round 2.

---

## 6. Throwaway Options Built for Round 2 Captures

All three branches fork cleanly from `main` (`e2816c3c035c62de5516ad20150fa7b000987e13`) with one commit each, touching only `godot/render/line_style.gd`, `godot/render/board.gd` (`RING_SHADER` AA/fade), and copying `godot/bench/look_moments_hexread.json`. Nothing merges from these branches.

| Parameter | `main` (`e2816c3c`) | PR 3084 (`fbafe1c3`) | Option A (`wip-hexread-a`) | Option B (`wip-hexread-b`) | Option C (`wip-hexread-c`) |
|---|---|---|---|---|---|
| `PROJECTION_MATRIX[1][1]` | Unfixed (negative, inside-out!) | `abs()` vertex | `abs()` quad + frag `ls_px(d)` | `abs()` quad + frag `ls_px(d)` | `abs()` quad + frag `ls_px(d)` |
| `RING_SHADER` AA | None (MSAA only) | None (MSAA only) | Analytical frag AA (`0.85 * px`) | Analytical frag AA (`0.75 * px`) | Analytical frag AA (`0.75 * px`) |
| Shared edge width | `~12.6 px` (inside-out) | `2 * w` (`~2.8 px` / `0.78 px` horiz) | Exact `1 * w` (`0.5 * w` per hex) | Exact `1 * w` (`0.5 * w` per hex) | Exact `1 * w` (`0.5 * w` per hex) |
| `RING_SHADER` blend | `blend_add` | `blend_add` | `blend_add` | `blend_add` | `blend_mix` (no HDR bloom) |
| `CORE_W / PX / MAX_PX` | `0.32 / 1.4 / 6.0` | `0.32 / 1.4 / 6.0` | `0.24 / 1.2 / 4.0` | `0.22 / 1.15 / 3.5` | `0.26 / 1.3 / 4.0` |
| `GRID_W / PX / MAX_PX` | (uses `CORE_*`) | `0.16 / 1.4 / 3.0` | `0.18 / 1.15 / 2.5` | `0.15 / 1.05 / 2.2` | `0.18 / 1.25 / 2.6` |
| `WIDEN_DIM` | `0.60` | `0.60` | `0.45` | `0.35` | `0.25` |
| `GLOW_W / GLOW_K` | `1.9 / 0.30` | `1.9 / 0.30` | `1.5 / 0.25` | `1.0 / 0.18` | `0.9 / 0.15` |
| `grid_holo` RGBA | `(0.55, 0.85, 1.0, 0.20)` | `(0.55, 0.85, 1.0, 0.11)` | `(0.62, 0.84, 0.96, 0.16)` | `(0.76, 0.81, 0.88, 0.17)` | `(0.80, 0.85, 0.92, 0.34)` |
| `grid_tactical` RGBA | `(0.60, 0.80, 0.95, 0.13)` | `(0.60, 0.80, 0.95, 0.13)` | `(0.64, 0.82, 0.95, 0.15)` | `(0.74, 0.79, 0.86, 0.18)` | `(0.78, 0.84, 0.92, 0.32)` |
| Focus / Cursor fade | `28..118` / `12..52` (`0.85`) | `28..118` / `12..52` (`0.85`) | `28..105` / `12..48` (`0.90`) | `26..86` / `14..46` (`0.95`) | `30..95` / `14..50` (`0.95`) |
| Edge-center floor (`tick`) | `0.30` | `0.30` | `0.55` | `0.72` | `0.85` |
| Holo sweep glint | `0.90` | `0.40` | `0.0` (removed) | `0.0` (removed) | `0.0` (removed) |
| `ls_line2`/mark/quad AA | `fwidth` | `fwidth` | `min(fw, 0.85 * px)` | `min(fw, 0.75 * px)` | `min(fw, 0.75 * px)` |

---

## 7. Capture Plan & `look_bench.gd` Gap Report

- **Rows file added:** `godot/bench/look_moments_hexread.json` (on `neon/issue-3317` and copied onto `neon/wip-hexread-a/b/c`). Uses only row kinds already implemented in `godot/bench/look_bench.gd` on `main` (`do: "hold"`, `deadstar: false/true`, `tgt_selected: false/true`, `focus: "pair"/"target"`, `cameras: [170, 26]`, `1280x720` 1:1 native crops of slice ships `V16_37` and `I15_11`).
- **CRITICAL `look_bench.gd` gap (why `--part moments` alone cannot show the hex grid):**
  - `godot/bench/look_bench.gd:46` explicitly states: *"The bench draws no hex grid and no HUD (world, ships and effects only); the battle scene with both is bench/scene_gate.tscn --still."*
  - `_moments_part()` / `_moment()` (`look_bench.gd:772-1746`) never instantiates `render/board.gd` and never calls `ShipView.set_band()` or `ShipView.set_marker()`.
  - Therefore, the following requested states have **no row kind in `look_bench.gd` on `main`**:
    1. Battle hex grid (`render/board.gd` `RING_SHADER`: normal `cine` mode 1 and `Z` tactical mode 3)
    2. Move hex rings / rims (`FILL_SHADER` style 1/2, `REACH_RING`, `path_line`)
    3. Target hex rings (`TARGET_RING`, `TARGET_PLAN`, `TARGET_ON`)
    4. Hovered hex rim (`HOVER_RING`) and hover terrain/cover rims
    5. Move-planning ghost (`plan_ghost.gd`)
    6. Altitude drop-lines and anchor dots (`ship_view.gd` `_draw_drop`)
  - `look_moments_hexread.json` captures ships over frontier and dead-star skies plus the selected ship's `MARK_SHADER` ember ring (`tgt_selected: true`).
  - **Recommended PC capture route for the actual hex grid and battle states:** Run PR 3084's existing live-battle capture script `godot/bench/drop_lines_3067.gd` (which boots `battle.tscn` on a pinned `--seed` with `--no-tips` and captures `plan`, `rest`, `hover`, and `tactical` at cam 170 and cam 26, and can be run against `main`, PR 3084, and `neon/wip-hexread-{a,b,c}` on both a frontier seed and a dead-star seed) plus 1:1 full-size close crops of the hex lines (R556).

---

## 8. Ryan's Bar Check (All Visuals Group, Provisional Pending Round 2 Pictures)

Source: `docs/RYANS_BAR.md` (PR #3307 `bfab2f80`, All visuals group):

- **1.** "The ships are supposed to look realistic and cinematic." (R523) - **PENDING ROUND 2** (fixing the 12-14 px inside-out additive grid bars and moving drop-lines to hover/select/plan directly restores cinematic ship dominance).
- **4.** "...we don't run into the issues of before with just empty looking husks or anything similar." (R209) - **PENDING ROUND 2** (not a hull-interior change; verify lines do not obscure hull detail or cut-in reads).
- **5.** "It doesn't feel like an explosion or major hit happened. It feels like they're just getting sliced in half" (R186) - **N/A** (board UI lines only; no explosion/damage change).
- **7.** "everything needs to be part of one model... it all has to be cohesive, not faked with paint" (R558) - **PENDING ROUND 2** (all board lines remain unified under `line_style.gd`, R362, with consistent analytical AA).
- **12.** "Let's ensure everything makes sense with scale of their model and their hex." (R247) - **PENDING ROUND 2** (verify hex boundaries read crisply around ship footprints and 2-hex capitals at cam 170 and cam 26).
- **14.** "I specifically do zoom in to look at [ships] so it's not just battle camera I care about" (R509) - **PENDING ROUND 2** (cam 26 captures verify `GRID_MAX_PX` / `CORE_MAX_PX` keep lines thin hairlines up close instead of thick bars).
