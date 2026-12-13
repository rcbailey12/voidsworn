RULEBOOK 6.9a check: No battle weapon, hit, or explosion effect layers are changed by `0490f5c8` (`#3825` edits ship Blender paint/plating only). In the live Godot look-bench frames, visible ship hulls use Blender-authored geometry and baked 4096 textures; Meridian engine throats and Hullbreaker aft soot exhaust use the pre-existing `godot/fx/fx_ship.gd` `SH.SPRITE` / `SH.RIBBON` engine path untouched by `0490f5c8`, and the soft white orb at `(891, 552)` is identical (`maxdiff 0.0`) across all four frames (space skybox star).

# Neon Look Review: Issue #3825 Strike Craft Colab Bake (`fleet_review_1213_craft4`)

Verdict: PASS (Colab run `fleet_review_1213_craft4` at pin `0490f5c8ea20e797c709f1558d04dd85507a79de`; all four craft PASS on R547 Godot look-bench cams 26 and 170)

- **Issue / Run:** Refs #3825; Colab run `fleet_review_1213_craft4` at pin `0490f5c8` (PC review bench verified; `#3865` queue item 2).
- **Prior baselines:** [look_3825_r1.md](look_3825_r1.md), [look_3825_r2.md](look_3825_r2.md) (4096 x4 stage 5 Blender paint proofs at tools head `3e7c0889`, merged as `0490f5c8`), Meridian flush-panel rule R540 (checked in `#3864`), and [RYANS_BAR.md](../../../docs/RYANS_BAR.md).
- **Evidence inspected at native 1:1 (fetched shallow from `rcbailey12/voidsworn-relay-2` into `%TEMP%` outside the worktree, cropped 1:1 with zero upscaling, then `%TEMP%` removed):**
  - `pc-out-r547-corsair-1213` at `d6a25ec3d09c894849ca919dfed26fa7a79ea122` (`corsair/contact.jpg`, `corsair/corsair_KB1CC_cam26.png`, `corsair/corsair_KB1CC_cam170.png`, `corsair/corsair_KF1_cam26.png`, `corsair/corsair_KF1_cam170.png`, `corsair/review.json`, `corsair/build-sha256.txt`)
  - `pc-out-r547-hegemony-1213` at `03974daff75d6c99a5c6f9ab54763840134b3818` (`hegemony/contact.jpg`, `hegemony/hegemony_HB1_cam26.png`, `hegemony/hegemony_HB1_cam170.png`, `hegemony/hegemony_HF1D_cam26.png`, `hegemony/hegemony_HF1D_cam170.png`, `hegemony/review.json`, `hegemony/build-sha256.txt`)
- **Provenance check:** All four `review.json` entries pin `0490f5c8ea20e797c709f1558d04dd85507a79de` with matching `glb_sha256` hashes, and every `cam26`, `cam170`, and `contact.jpg` footer stamps `0490f5c8ea20 + working 4e0a6839 | pre-merge capture | 2026-12-13T20:35:55z` / `56z` (`source_dirty_files` are only `godot/assets/ships/manifest.json` and Meridian death atlas `.import` files; `build-sha256.txt` confirms installed `manifest.json` hashes unchanged before/after capture).
- **Failure crops:** None committed under `contrib/neon/reviews/look_craft4_1213/` because all four craft pass.

## Per-ship verdicts

- **`corsair_KB1CC` (Wide Glacis bomber, Ashfall Hullbreakers):** PASS
- **`corsair_KF1` (Narrow Glacis fighter, Ashfall Hullbreakers):** PASS
- **`hegemony_HB1` (Navy bomber, Meridian Directorate):** PASS
- **`hegemony_HF1D` (Spined Shield fighter, Meridian Directorate):** PASS

Note on capture scale: these are small strike craft, so in `cam 26` (`1920x1080` scene inside `1920x1224`) the hulls measure `96` to `113 px` wide (`30` to `91 px` tall), and in `cam 170` (`400x235` scene inside `400x444`) they measure only `15` to `18 px` wide (`5` to `14 px` tall). Fine sub-texel micro-grain (individual soot pits on `KB1CC`/`KF1` and `rough_streak = 0.18` brushed roughness grain on `HB1`/`HF1D`) and backfacing undersides cannot be judged independently at this camera distance and carry over from the native 4096 1:1 proofs in [look_3825_r1.md](look_3825_r1.md) and [look_3825_r2.md](look_3825_r2.md).

## Checks

| ship | cam | what to check | value read | verdict |
|---|---|---|---|---|
| `corsair_KB1CC` | cam 26 (`113x91 px` hull, `7,835 px` area, 1:1 native crop) | `#3825` mottled rust/blood paint (R299), no flat clay, no pale specks (R274, R294), `fit_keepouts` dorsal plates and seams, twin bomb barrels and engine seating under Godot lighting | Reads clearly as mottled, corroded all-red Hullbreaker rust (`mean RGB [109, 41, 32]`, `R/B 3.39`, `lum mean 54.6`, `std 19.3`, `0` pale white specks, `0` magenta pixels). Stepped overlapping glacis armour plates and dark lap seams stay crisp across the sloped deck and forward chamfer without clipping ramp rails, dark iron clamps, or orange indicator pips. Twin flank bomb barrels with dark iron collars, recessed hoist bays, and twin aft engine bells with amber throat glow sit solidly. Capture is too small (`113x91 px`) to judge sub-pixel soot pit grain independently, and the underside shoulder belly is unseen from this dorsal angle (micro-grain verified at 4096 in `look_3825_r1.md`). | PASS |
| `corsair_KB1CC` | cam 170 (`18x14 px` hull, `208 px` area) | Battle-distance readability, faction colour, silhouette split vs fighter | Reads cleanly as a chunky rust-red Hullbreaker bomber silhouette with dark aft soot puffs, clearly wider than `corsair_KF1` (`15x5 px`) and distinct from the cool-grey Meridian wedges. Too small at `18x14 px` to judge plate seams, pitting, or fine detail. | PASS |
| `corsair_KF1` | cam 26 (`96x33 px` hull, `1,566 px` area, 1:1 native crop) | `#3825` craft paint branch holds KF1 capitals patchwork (rust/blood, dark iron, R274 grey, R252 violet), no pale specks, no grey wash-out, twin flank cannons and dorsal turret seated | Keeps crisp Hullbreaker patchwork over dark charcoal iron (`mean RGB [75, 41, 39]`, `R/B 1.95`, `lum mean 47.9`, `std 23.3`, `0` pale white specks, `0` magenta pixels): rust-red rails and cannon pods, dark grey and muted violet salvage plates, and clean red-orange rail pips. Narrow glacis wedge, twin protruding flank cannon barrels with dark collars, seated dorsal twin turret, and triple aft engine throats read intact with zero wash-out or seam breaks. Capture is too small (`96x33 px`) to resolve micro-scale hammered rust and individual soot pits independently, and undersides are unseen (micro-grain verified at 4096 in `look_3825_r2.md`). | PASS |
| `corsair_KF1` | cam 170 (`15x5 px` hull, `25 px` area) | Battle-distance readability, faction colour, fighter-scale silhouette | Reads as a slim dark rust-and-iron fighter silhouette with faint aft soot trail, clearly slimmer than `corsair_KB1CC`. Too small at `15x5 px` to judge patchwork plates, turret, or surface grain. | PASS |
| `hegemony_HB1` | cam 26 (`112x34 px` hull, `2,278 px` area, 1:1 native crop) | `#3825` `rough_streak = 0.18` causes no streaky painted stripes or flat clay wash-out in Godot lighting (R558); flush stepped Meridian facets (R540); forward bomb pod and pale-blue engine glow seated | Reads as crisp cool steel-blue / slate-grey Meridian alloy (`mean RGB [57, 67, 80]`, `R/B 0.71`, `lum mean 65.5`, `std 21.3`, `0` pale white specks, `0` magenta pixels) with flush stepped wedge facets, recessed dark flank slots, pale longitudinal spine trim, recessed bridge cutout, blocky forward rectangular bomb pod, and crisp pale-blue aft engine throat glow. Zero streaky specular stripes, zero raised square bumps, and zero flat clay wash-out. Capture is too small (`112x34 px`, ~`10-12 px` per flank) to resolve fine brushed-alloy roughness micro-grain independently, and undersides are unseen (micro-grain verified at 4096 in `look_3825_r2.md`). | PASS |
| `hegemony_HB1` | cam 170 (`17x6 px` hull, `59 px` area) | Battle-distance readability and faction identity | Reads as a crisp cool steel-blue Meridian wedge silhouette facing right. Too small at `17x6 px` to judge forward bomb pod, panel lines, or brushed roughness grain. | PASS |
| `hegemony_HF1D` | cam 26 (`112x30 px` hull, `1,951 px` area, 1:1 native crop) | `#3825` `rough_streak = 0.18` causes no streaky painted stripes or flat clay wash-out in Godot lighting (R558); flush stepped Meridian facets (R540); seated forward dorsal turret and engine glow intact | Matches Meridian cool steel-blue / slate-grey alloy (`mean RGB [55, 65, 78]`, `R/B 0.71`, `lum mean 64.1`, `std 22.0`, `0` pale white specks, `0` magenta pixels) on a slimmer stepped fighter wedge (`30 px` tall vs `34 px` on HB1). Pale spine trim, recessed bridge cutout, small seated forward dorsal turret (visibly distinct from HB1's larger bomb pod), and pale-blue aft engine throat read cleanly with zero streaky specular stripes, zero raised square bumps, and zero flat clay patches. Capture is too small (`112x30 px`, ~`9-10 px` per flank) to resolve fine brushed-alloy roughness micro-grain independently, and undersides are unseen (micro-grain verified at 4096 in `look_3825_r2.md`). | PASS |
| `hegemony_HF1D` | cam 170 (`16x5 px` hull, `53 px` area) | Battle-distance readability and faction identity | Reads as a crisp cool steel-blue Meridian wedge silhouette facing right. Too small at `16x5 px` to distinguish from `hegemony_HB1` (`17x6 px`) or judge turret and surface grain. | PASS |

## Ryan's bar

### All visuals

- 1. PASS: All four craft (`corsair_KB1CC`, `corsair_KF1`, `hegemony_HB1`, `hegemony_HF1D`) read realistic and grounded in Godot's battle lighting at cam 26 (`1:1` native crops), with weathered rust-red Hullbreaker metal and cool slate-blue Meridian alloy and zero flat clay wash-out (R523).
- 4. PASS: Every craft reads as a solid, complete hull with seated weapons, stern blocks, and engine throats; no hollow husks, missing faces, or broken textures appear in cam 26 or cam 170 (undersides are backfacing in these dorsal bench views) (R209).
- 5. PASS: Static intact R547 look-bench ship stills only; no hits or explosions are in scope or touched by `0490f5c8` (R186).
- 7. PASS: Each craft reads as one cohesive model under live Godot shaders, with overlapping physical glacis plating on `KB1CC`, cohesive patchwork plates on `KF1`, and stepped flush Meridian facets with zero streaky paint fakes on `HB1` and `HF1D` (R558).
- 12. PASS: Relative strike-craft silhouettes and proportions make sense at cam 26 and cam 170 (`KB1CC` chunky `113x91 px` bomber vs slim `KF1` `96x33 px` fighter; `HB1` `112x34 px` bomber vs slimmer `HF1D` `112x30 px` fighter; in-battle squadron wing scaling stays in `squadron_wing.gd`) (R247).
- 14. PASS: At 1:1 native zoom on cam 26, all four craft hold crisp silhouettes, clean colour balance, zero pale specks, and zero specular streak artifacts; micro-scale soot pitting and brushed roughness grain are below single-pixel resolution at `96-113 px` and passed 4096 native 1:1 zoom in [look_3825_r1.md](look_3825_r1.md) and [look_3825_r2.md](look_3825_r2.md) (R509).

### Ships

- 8. PASS: `KB1CC` and `KF1` show real stepped armour plate laps and dark crevice seams in Godot lighting, while `HB1` and `HF1D` keep flush stepped Meridian panels and recessed flank slots with zero raised square bumps (R540, R549); fine micro-detail below cam 26 pixel scale passed at 4096 in `look_3825_r1.md` / `look_3825_r2.md`.
- 9. PASS: Faction identity stays sharply distinct even at cam 170: Ashfall Hullbreakers (`KB1CC` all-red R299 rust/blood, `KF1` capitals patchwork with R274 grey and R252 violet, plus dark soot exhaust) stand unmistakably apart from Meridian Directorate (`HB1` and `HF1D` cool steel-blue stepped wedges with white spine trim and pale-blue drive glow) (R151).
- 10. PASS: All four craft keep clean space-warship silhouettes (wide glacis bomber, twin-cannon fighter, stepped Meridian wedges) with zero wet-navy cues (R185).
- 11. PASS: All visible weapons sit seated and unobstructed in Godot cam 26 (`KB1CC` twin flank bomb barrels and hoist bays, `KF1` twin flank cannon pods and dorsal turret, `HB1` forward rectangular bomb pod, `HF1D` forward dorsal twin turret); firing/anchor overlay motion is outside static cam 26/170 bench captures (R241).

### Effects

- n/a

### Sound and screens

- n/a
