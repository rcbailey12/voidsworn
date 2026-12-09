# Neon Look Review: Issue 3451 Run 2 Chorus Satin Rollout Set (B16_23, B19_11, B20_11)

Verdict: PASS
Model: gemini-4-neon

- Set verdict: **PASS**
- `B16_23` (`chorus_C10`, flagship): **PASS**
- `B19_11` (`chorus_C12`, frigate): **PASS**
- `B20_11` (`chorus_C13`, destroyer): **PASS**

## Scope, Provenance, and Reference Basis

- **Item:** Issue #3451 run 2 on `neon/issue-3451` at `fe1a5fcf` (`fe1a5fcff4e3a4365fa2555ba471453be5369e41`, PR #3459: "Fix Chorus tail veils, wet trough glare and black gland pits"; Board 06:50Z Dec 9). Review bakes, NOT installed, not published. Needs Ryan's R547 OK before any install.
  - `B16_23` (`chorus_C10`, flagship): `glb` sha256 `b171b0e1924d9cf5631aaf749838807d2db3a7516923c354a995dcb19a71e2b1` (mesh unchanged from `86fd50f4`; external hull and parts textures rebuilt from `fe1a5fcf` with all 18 files verified in `after_cache_check.txt`; detail check PASS: normal `8.67` deg, albedo `0.065`, rough `0.119`, down from `0.137` as wet roughness aligned to `B21_11`).
  - `B19_11` (`chorus_C12`, frigate): `glb` sha256 `e94b780951dd95fc8e7bb1fcfa3f6f11881dd2571f7b349b4de105a03f44c2d9` (detail check PASS: normal `7.29` deg, albedo `0.070`, rough `0.134`).
  - `B20_11` (`chorus_C13`, destroyer): `glb` sha256 `6b3be0b2f43e309e386a234c861643f7f6c0dc2cc30baf62f2144090ade9481e` (detail check PASS: normal `8.04` deg, albedo `0.068`, rough `0.133`).
- **Approved installed reference:** `B21_11` (`chorus_C11`, cruiser) from `rcbailey12/voidsworn-relay-2` branch `pc-out-3018installed` at `a56da8d6` (`installed_20261209_0018_6f191008/`: `B21_11_b/d/q/s/t.jpg`, `1920x1080`). PR #3459 CPU drift check vs `86fd50f4` confirmed 0 diffs on locked `B21_11` (96 objects, geom sha `c7b97ec136096f2d`) and `B22_11` (315 objects, geom sha `7558cb477207b40e`).
- **Run 4 ship-job shots (this run):** `pc-out-chorusroll4-set` at `aba287bf` (`set_20261209_0804/`: `B16_23/`, `B19_11/`, `B20_11/`, all 10 shots each `b/d/q/s/t/u`, `chorus_battle`, `chorus_battle_near`, `hero_front`, `hero_rear` at `1920x1080`).
- **Run 4 cam 26 and cam 170 MATCH stills:** `pc-out-chorusroll4-stills` at `88bdc853` (`stills_20261209_0803_916f9d84/review_bake_c26_c170/`, renderer revision `916f9d84`: all 6 stills `roll_B16_23/B19_11/B20_11__c26/c170.png` at `1920x1178`, all 6 listed `MATCH` in `stills_glb.txt` against the exact `fe1a5fcf` export GLB sha256s and all 18 files verified in `after_cache_check.txt`). `bench_after.json` reports `warnings: []` and `late_shaders_after_warmup: 0`.
- **Per-ship packs checked:** `pc-out-chorusroll4-B16_23` (`8777fa0`), `pc-out-chorusroll4-B19_11` (`d49da6b`), `pc-out-chorusroll4-B20_11` (`3cfdf3f`); all 7 recipe stages, export checks, authored interior checks, death-seam checks, and GPU readbacks passed.
- **Run 1 before/after baseline compared against:** `contrib/neon/reviews/look_3451_chorus_set.md` at `df3011b3` (`neon/issue-3451-set-look`), shots `pc-out-chorusroll3-set` (`fba0d698`), stills `pc-out-chorusroll3-stills` (`02a72125`), baked at `86fd50f4`.
- **Saved native-size (1:1) evidence crops (`<= 720 px` tall, labelled with ship, run, and stage `review bake, not installed`):**
  - `contrib/neon/reviews/look_3451_chorus_set_r2_crop_1.png`: `B21_11_d` (approved installed ref) beside `B16_23_d` run 2 (wet satin chitin preserved) and `B16_23_q` run 1 vs run 2 (`60 -> 0` px `lum > 180` scute-lip glare softened).
  - `contrib/neon/reviews/look_3451_chorus_set_r2_crop_2.png`: `B19_11_b` ventral tail veils run 1 vs run 2 (stark white specular glare sheet and black seams gone) plus `B19_11_t` run 2 (clean dark matte veined fins).
  - `contrib/neon/reviews/look_3451_chorus_set_r2_crop_3.png`: `B21_11_b` underside rim ref beside `B19_11_b` belly/sac `R2` run 1 vs run 2 (occluded trough blue-white plastic smudge and halo bloom gone) and `B19_11_s` shoulder run 1 vs run 2 (`38 -> 0` px `lum > 180`).
  - `contrib/neon/reviews/look_3451_chorus_set_r2_crop_4.png`: `B20_11_d` `W2` dorsal gland pit run 1 vs run 2 (`5,110 -> 4` px `< 5` RGB, dark organic folded throat visible), `B20_11_t` `W2`/`W3` run 2 (`0` px `< 5`), and `roll_B20_11__c26` run 1 vs run 2 (`159 -> 0` px `< 5`).
  - `contrib/neon/reviews/look_3451_chorus_set_r2_crop_5.png`: `B20_11_t` (`324 -> 0` px `< 10`), `B20_11_s` (`1,302 -> 0` px `< 10`), and `B20_11_b` tail veils run 1 vs run 2 (all dark rectangular bake blocks, black seam lines, and white glare gone).
  - `contrib/neon/reviews/look_3451_chorus_set_r2_crop_6.png`: Fleet-wide cam 26 and cam 170 cohesion across `B16_23`, `B19_11`, and `B20_11` (run 2, `fe1a5fcf`, review bake, not installed).

## RULEBOOK 6.9a and Dec 8 Added Ship Rules

- **RULEBOOK 6.9a (no plain code shapes without authored texture, flipbook, or mesh): PASS.** All run 4 ship-job shots and cam 26/170 stills are rest-pose captures (`impacts: []`) with no weapon fire, impacts, shields, or explosions. The only visible space effect is the Chorus idle stern exhaust in `hero_front`, `hero_rear`, and cam 26/170 (`godot/fx/fx_ship.gd` `_build_engines`, `plume_style = 3`), which samples the authored `kit_flow` texture (`godot/fx/fx_shaders.gd:1541-1542`). No plain code shapes exist.
- **Dec 8 Added Rule A (no turret or gun mount on a vent, grate, or louvre field): PASS** on all three ships (`B16_23` `T1`, `G1..G3`, `M1`/`M2`; `B19_11` `T1`, `M1`; `B20_11` `W1..W3` all sit on solid hull surfaces, unchanged from run 1).
- **Dec 8 Added Rule B (no bow or edge with stacked, overlapping, or jutting plate boxes): PASS** on all three ships (`B16_23` sunk `flank_fold` welt and organic bow folds; `B19_11` organic prow; `B20_11` organic bow and edges).
- **Dec 8 Added Rule C (no armour plate or plate course stopping short before meeting the next part flush): PASS** on all three ships (full-span carapace flush to bow, stern, mounts, sacs, knolls, and siphons with zero collar cutoffs or open seams).

## Status of Run 1 Findings (a, b, c) and Regression Checks (1 to 7)

### Run 1 Blockers and Notes: All Fixed

- **(a) Tail veil glare and baked veil blocks on `B19_11` and `B20_11`: FIXED.**
  - **PR #3459 fix:** `tools/blender/kits/chorus/parts.py` (`engine_bell` `clean_veil=True` closed watertight manifold veil sheet with sculpted dark ribs, layered splay, and non-crossing root veins, enabled in `chorus_C12.py` and `chorus_C13.py`) + `tools/blender/kits/chorus/stack.py` (`_satin_scutes` `zone == 'membrane'` kept uniformly matte `0.91..0.98`, independent of `c.ao`).
  - **`B19_11_b` `(1470, 520)-(1740, 740)`:** Run 1 stark silver-white specular glare sheet (`max 198, 181, 174`, `p95 136`, `390` px `lum > 150`, jagged black seam edges) is gone. In run 2, box `lum > 150` drops to `38` px (mostly background stars), veil body `(1470, 585)-(1615, 645)` reads `max 136, 118, 116` (`0` px `lum > 130`), and the curved upper-mid petal lip `(1640, 560)-(1750, 615)` reads `max 160, 138, 127` (`0` px `> 180` RGB on membrane).
  - **`B20_11_b` `(1540, 470)-(1760, 610)` and `(1480, 360)-(1680, 520)`:** Run 1 stark silver-white glare (`max 192, 174, 170`, `164` px `lum > 150`) and upper-veil dark blocks (`126` px `< 10` RGB) are gone. In run 2, upper-veil `< 10` count is `0`, `lum > 150` in `(1540, 470)-(1760, 610)` drops to `29` px (mostly background stars), and the sunlit lower petal `(1530, 535)-(1680, 600)` shades as smooth warm matte tan (`max 163, 144, 130` on membrane, `0` px `> 180` RGB; the `197, 167, 141` pixel at `(1497, 519)` is an authored warm-amber `veilroot` glowing root vein at the petal base).
  - **`B20_11_t` `(1440, 320)-(1740, 600)` and `B20_11_s` `(1450, 560)-(1740, 740)`:** Run 1 dark polygonal/rectangular bake blocks and black hairline UV-seam edges (`B20_11_t`: `17` px `< 5`, `324` px `< 10`; `B20_11_s`: `169` px `< 5`, `1,302` px `< 10`) drop to **`0` px `< 5` and `0` px `< 10`** in both shots. Veils now read as clean sculpted dark-umber translucent fins with organic veins (`look_3451_chorus_set_r2_crop_2.png` and `crop_5.png`).
- **(b) `B19_11` wet troughs read satin like `B21_11`, not glossy plastic (plus `B16_23_q` and `B20_11_s` specular notes): FIXED.**
  - **PR #3459 fix:** `tools/blender/kits/chorus/stack.py` (`_satin_scutes` aligned with `_satin_scutes_locked`: carapace dry base `0.66`, wet roughness `0.36`, mouth `0.40`, authored `scute_damp` only with no `c.ao` mix; `HARD_ZONES` `0.68/0.32`; `SATIN_ORGAN_ZONES` `0.56..0.66 / 0.34..0.38`).
  - **`B19_11_b` belly/sac crevice `(970, 660)-(1080, 740)`:** The occluded crevice trough `(1040, 650)-(1105, 705)` dropped from glossy blue-white plastic (`max 134, 140, 152`) to rich dark warm satin (`max 70, 52, 38`), the glowing white bloom halo around `(1010, 695)-(1055, 745)` vanished (`p99 lum 244.6 -> 218.5`), and plastic specular highlights on sac `R2` are gone. The only remaining 2px bright crescent at `(1018, 708)-(1038, 742)` (`max 252, 241, 237`) is the standard `b.jpg` silhouette backlight rim (`LookRim`), matching approved installed `B21_11_b` `(606, 913)-(721, 943)` (`max 253, 234, 219`, `131` px `lum > 180`; shown side-by-side in `look_3451_chorus_set_r2_crop_3.png`).
  - **Shoulder and scute-lip grazing glare across all three ships:** `B19_11_s` `(500, 460)-(620, 540)` dropped from `max 255, 237, 230` (`38` px `lum > 180`, `7` px `> 200`) to `max 192, 174, 164` (`0` px `lum > 180`); `B20_11_s` `(540, 400)-(660, 480)` dropped from `max 229, 220, 211` (`189` px `> 180`, `50` px `> 200`) to `max 190, 171, 157` (`0` px `lum > 180`); `B16_23_q` `(720, 460)-(1080, 620)` dropped from `max 253, 244, 247` (`60` px `> 180`, `17` px `> 200`) to `max 158, 171, 179` (`0` px `lum > 180`).
- **(c) `B20_11` dorsal gland pits (`W2`, `W3`) read as grown organs, no black craters or holes: FIXED.**
  - **PR #3459 fix:** `tools/blender/kits/chorus/parts.py` (`spinal` `style='gland'` replaces coplanar duplicate opposite-winding faces with a watertight closed thick-walled folded throat, 0 duplicate vertex sets, inner throat normals facing `+aim`) + `stack.py` (`zone == 'pit'` lifted to warm dark folded umber `0.020..0.048` linear, matte `0.84..0.94`).
  - **`B20_11_d` `W2` `(340, 320)-(470, 450)`:** `5,110` px `< 5` RGB (`7,553` px `< 10`) drops to **`4` px `< 5` (`25` px `< 10`)**, mean lifted `(32.3, 18.6, 15.7) -> (43.0, 24.0, 19.8)`. The warm dark mahogany inner throat curve is clearly legible inside the lip (`look_3451_chorus_set_r2_crop_4.png`).
  - **`B20_11_t` `W2` `(640, 430)-(740, 530)` and `W3` `(950, 355)-(1045, 445)`:** `W2` drops `1,085 -> 0` px `< 5` (`1,643 -> 1` px `< 10`); `W3` drops `12 -> 0` px `< 5` (`565 -> 5` px `< 10`).
  - **`roll_B20_11__c26` `W2` `(860, 475)-(925, 525)`:** drops `159 -> 0` px `< 5` (`470 -> 0` px `< 10`).

### Fleet Regression Checks (1 to 7): All Pass

1. **Wet chitin (satin sheen), not bark or dry stone, on all three including `B16_23` after the roughness change: PASS.** 2x side-by-side crops of `B16_23_d`, `B19_11_d`, and `B20_11_d` against `B21_11_d` (`look_3451_chorus_set_r2_crop_1.png`) confirm all three match `B21_11`'s silky fibrous wet chitin finish with warm dark damp valleys (`0.36` wet roughness) and zero dry-bark or stone regression.
2. **Ridged armour rhythm, depth, and edge read like `B21_11`, lateral flank scutes kept: PASS.** Transverse dorsal and lateral flank scutes remain crisp and continuous across `d`, `s`, `t`, `hero_front`, `hero_rear`, and `c26` on all three hulls.
3. **Weapons, mounts, and organs in the same satin chitin palette and reading as grown from the hull: PASS.** `B16_23` (`T1`, `B1..B3`, `G1..G3`, `M1`/`M2`, `Q1`/`Q2`), `B19_11` (`T1`, `M1`, `S1..S3`, `R1`/`R2`), and `B20_11` (`W1..W3`, `SB1`, `knolls`, `S1..S4`, `H1..H3`) all sit in the unified warm dark-umber satin palette and read as grown from the hull.
4. **Carapace runs flush to bow and stern with no hard straight cutoffs and no open seam or dark gap at a fitting: PASS.** Every run 1 flush join (`B16_23` `head_folds`/`pores_head`/`scar0`/`M2`; `B19_11` `M1`/`T1`/`S1`/`S2`; `B20_11` `knolls`/`S1..S4`/`W1..W3`) remains tight and gap-free. `B19_11_d` dorsal knot pinhole box `(1180, 320)-(1340, 430)` stays sealed (`max 87, 77, 75`, `0` px `> 180`).
5. **No white veil glare: PASS.** Verified on `B16_23_b` (`max 175, 169, 169`, `0` px `> 180`), `B19_11_b` (`0` px `> 180` on membrane), and `B20_11_b` (`0` px `> 180` on membrane).
6. **Colour and value match `B21_11` in `chorus_battle` / `chorus_battle_near` and `t`: PASS.**
   - `B21_11_t` (ref): lit mean `(115.3, 81.4, 58.9)`, lum `87.0`.
   - `B16_23`: `t` `(105.2, 73.4, 56.0)` lum `78.9`; `chorus_battle_near` `(114.1, 85.7, 68.8)` lum `90.5`; `c26` `(121.8, 83.8, 59.2)` lum `90.1`.
   - `B19_11`: `t` `(112.4, 79.2, 59.5)` lum `84.8`; `chorus_battle_near` `(105.6, 86.7, 78.1)` lum `90.1`; `c26` `(107.4, 70.6, 47.8)` lum `76.8`.
   - `B20_11`: `t` `(120.6, 85.7, 63.9)` lum `91.5`; `chorus_battle_near` `(113.8, 89.9, 76.5)` lum `94.0`; `c26` `(118.4, 80.8, 56.3)` lum `87.1`.
7. **No seams, stretched texels, tiling, or black faces at cam 26; silhouette reads at cam 170: PASS.** Verified across all 6 `MATCH` stills (`look_3451_chorus_set_r2_crop_6.png`).

---

## Ship 1: `B16_23` (`chorus_C10`, Flagship) - Verdict: PASS

Evidence crops: `contrib/neon/reviews/look_3451_chorus_set_r2_crop_1.png` and `look_3451_chorus_set_r2_crop_6.png`.

### Status of Run 1 Findings on `B16_23`

- **Non-blocking run 1 note (`B16_23_q` steep scute-lip white grazing highlights `(720, 460)-(1080, 620)`):** **FIXED** (`max 253, 244, 247`, `60` px `lum > 180`, `17` px `> 200` -> `max 158, 171, 179`, `0` px `> 180`, `0` px `> 200`).
- **All prior run 1 PASS checks (wet satin shell, transverse + lateral scutes, flush bow/stern, `T1` crown, `B1..B3`/`G1..G3`/`Q1`/`Q2`, sunk `flank_fold` welt, recessed `M1`/`M2` throats, `86fd50f4` fitting joins):** **KEPT, ZERO REGRESSIONS.**

### Shot-by-Shot Comparison Table (`B16_23` vs `B21_11` and Run 1)

| Shot | What to Check | `B21_11` (Reference) | Run 1 (`86fd50f4`) | Run 2 (`fe1a5fcf`) | Verdict |
| --- | --- | --- | --- | --- | --- |
| `b` | (1) wet chitin, (2) ridges, (3) grown mounts, (5) no veil glare | Deep wet satin umber belly, grown flank sacs, clean stern filaments (`rim max 253, 234, 219`). | Unified warm satin belly, sacs, and glands; tail strips `0` px `> 180` (`max 175, 169, 169`). | Identical clean dark satin belly, unified `B1..B3`/`G1..G3`, tail strips `0` px `> 180` (`max 175, 169, 169`). | **PASS** |
| `d` | (1) wet chitin vs bark, (2) ridge rhythm, (3) `T1` crown, (7) seams | Silky directional satin chitin with wet dark red-umber valleys and fused spines. | Crisp rhythmic scutes, grown `T1` crown, flush `flank_fold` welt; faint `0.20` glossy micro-glints in troughs. | Exact match to `B21_11_d` wet satin chitin sheen (`0.36` wet roughness); silky directional fibres, zero bark regression, flush `T1` and flank welt. | **PASS** |
| `q` | (1) wet chitin, (2) ridges, (3) bow mouths, (4) flush bow, (7) joins | Seamless satin bow dome into twin ringed mouths with dark recessed throats. | Flush bow joins and recessed throats, with sharper white grazing streaks `(720, 460)-(1080, 620)` (`max 253, 244, 247`, `60` px `> 180`). | White grazing streaks gone (`max 158, 171, 179`, `0` px `> 180`, `0` px `> 200`); silky satin bow, flush `head_folds`/`pores_head`/`scar0`/`M2`, dark recessed throats. | **PASS** |
| `s` | (2) lateral flank scutes, (3) mounts/siphons, (4) flush ends, (7) seams | Unified dark satin flank with smooth scute waves and grown sacs. | Lateral flank scutes clean; sunk `flank_fold` welt, `B1..B3` sacs, and `Q1`/`Q2` siphons flush. | Clean lateral scutes and flush flank joins retained; `0` bright `> 180` clusters anywhere on hull. | **PASS** |
| `t` | (1) wet chitin, (2) ridge rhythm, (4) flush ends, (6) colour/value | Warm dark umber (`lit mean 115.3, 81.4, 58.9`, lum `87.0`). | Warm dark umber (`lit mean 103.8, 73.2, 57.7`, lum `78.6`), continuous scutes, flush bow/stern. | Consistent warm dark umber (`lit mean 105.2, 73.4, 56.0`, lum `78.9`), continuous scutes, flush ends, `0` bright clusters. | **PASS** |
| `u` | (3) weapons and mounts grown from hull | (Judged against `B21_11_b` grown sacs) | `B1..B3` brood sacs, `G1..G3` glands, and siphons seated cleanly in banded belly. | Unchanged unified satin chitin across belly, sacs, and glands; `0` seams or bright clusters. | **PASS** |
| `hero_front` / `hero_rear` | (1)-(5), (7) hero game lighting & fitting joins | (Judged against `B21_11` satin finish) | Rich wet satin chitin, flush bow joins, unified stern/siphons, authored exhaust flow. | Softer satin grazing response on dorsal ridges matching `B21_11`; all bow/stern/siphon joins flush, subtle authored `kit_flow` exhaust. | **PASS** |
| `chorus_battle` / `chorus_battle_near` | (6) colour/value fleet cohesion with `B21_11` | Deep warm satin umber mass. | `chorus_battle_near` lit mean `(112.8, 84.7, 68.3)`, lum `89.5`. | `chorus_battle_near` lit mean `(114.1, 85.7, 68.8)`, lum `90.5`; cohesive warm dark-umber flagship matching `B21_11`. | **PASS** |
| `roll_B16_23__c26` | (1)-(7) game cam 26 close inspection | Wet satin chitin with rhythmic scutes and grown mounts. | Lit mean `(120.0, 83.0, 59.7)` lum `89.2`; silky ridged shell, flush bow/joins. | Lit mean `(121.8, 83.8, 59.2)` lum `90.1`; even cleaner satin ridge transitions, zero seams, stretched texels, tiling, or black faces. | **PASS** |
| `roll_B16_23__c170` | (7) silhouette at battle camera 170 | Distinct Chorus silhouette. | Bio-titan silhouette reads immediately as Chorus. | Unchanged crisp bio-titan silhouette (`(874, 463)-(1037, 630)`) with twin bow mouths, dorsal crown, brood sacs, and stern tendrils. | **PASS** |

### `B16_23` Open Problems

- None (0 blocking or non-blocking defects).

---

## Ship 2: `B19_11` (`chorus_C12`, Frigate) - Verdict: PASS

Evidence crops: `contrib/neon/reviews/look_3451_chorus_set_r2_crop_2.png`, `look_3451_chorus_set_r2_crop_3.png`, and `look_3451_chorus_set_r2_crop_6.png`.

### Status of Run 1 Findings on `B19_11`

- **Run 1 FAIL #1 (ventral tail veil white glare `B19_11_b` `(1470, 520)-(1740, 740)`):** **FIXED.** Replaced by dark warm matte translucent veined membrane (`parts.py` `clean_veil=True` + `stack.py` matte `0.91..0.98` membrane); `0` px `> 180` RGB on membrane (`max 136, 118, 116` on lower petal body, `max 160, 138, 127` on upper-mid curved lip; `lum > 150` in full box dropped `390 -> 38`, mostly skybox stars).
- **Run 1 FAIL #2 (over-glossy wet trough specular blowout `B19_11_b` `(970, 660)-(1080, 740)` and shoulder glare `B19_11_s` `(500, 460)-(620, 540)`):** **FIXED.** Occluded crevice trough `(1040, 650)-(1105, 705)` dropped from glossy blue-white plastic (`max 134, 140, 152`) to dark warm satin (`max 70, 52, 38`), halo bloom vanished, plastic specular on `R2` gone, and `B19_11_s` shoulder glare dropped `38 -> 0` px `lum > 180`. Remaining 2px silhouette edge at `(1018, 708)-(1038, 742)` (`max 252, 241, 237`) is normal `b.jpg` `LookRim` backlight matching approved `B21_11_b` `(606, 913)-(721, 943)` (`max 253, 234, 219`).
- **All prior run 1 PASS checks (wet satin scute shell, flush `M1` prow, sealed `T1` dorsal knot with 0 pinholes, grown `S1..S3` flank domes and `R1`/`R2` sacs, `86fd50f4` fitting joins):** **KEPT, ZERO REGRESSIONS.**

### Shot-by-Shot Comparison Table (`B19_11` vs `B21_11` and Run 1)

| Shot | What to Check | `B21_11` (Reference) | Run 1 (`86fd50f4`) | Run 2 (`fe1a5fcf`) | Verdict |
| --- | --- | --- | --- | --- | --- |
| `b` | (1) wet chitin, (3) grown mounts, (5) no veil glare, (7) seams | Deep wet satin umber shell, grown sacs, clean stern (`rim max 253, 234, 219`). | **FAIL:** stark white tail veil glare `(1470, 520)-(1740, 740)` (`max 198`, `390` px `> 150`) + glossy plastic trough smudge & bloom `(970, 660)-(1080, 740)`. | Dark warm matte tail veils (`0` px `> 180` on membrane, body `max 136, 118, 116`, zero black seams); occluded belly/sac trough now dark satin (`max 70, 52, 38`), bloom halo gone, only standard `LookRim` silhouette edge matching `B21_11_b`. | **PASS** |
| `d` | (1) wet chitin, (2) ridge rhythm, (3) `T1` knot, (7) pinholes | Crisp satin fibrous chitin with wet dark creases and fused blades. | Warm wet satin chitin, `T1` knot sealed (`max 95, 66, 48` in pinhole box). | Matches `B21_11_d` satin sheen cleanly with clear transverse scutes, unified `T1` knot, zero pinholes (`max 87, 77, 75` in `(1180, 320)-(1340, 430)`), and crisp veined stern fins visible at right. | **PASS** |
| `q` | (1) wet chitin, (2) ridges, (3) `M1` & `S1` joins, (4) flush bow | Seamless chitin bow dome and grown sacs. | Flush `M1` prow and `S1` join; slight `0.20` glossy dots on prow collar behind lip teeth. | Even cleaner satin prow collar (glossy micro-dots softened), flush `M1`/`S1` joins, dark worn horn hooks, unified warm palette. | **PASS** |
| `s` | (2) lateral scutes, (3) `S1`/`S2` joins, (4) flush bow, (7) glare | Continuous undulating scutes and blended flank sacs. | Flush mounts and sacs; bright shoulder specular glare `(500, 460)-(620, 540)` (`max 255, 237, 230`, `38` px `> 180`). | Shoulder glare fixed (`max 192, 174, 164`, `0` px `lum > 180`); crisp lateral scutes, flush `M1`/`S1..S3`/`R1`/`R2`, clean matte veined tail veils. | **PASS** |
| `t` | (1) wet chitin, (2) ridge rhythm, (4) flush bow, (6) colour/value | Warm dark umber (`lit mean 115.3, 81.4, 58.9`, lum `87.0`). | Lit mean `(113.5, 81.4, 62.8)` lum `86.9`; clear scutes and warm veils. | Lit mean `(112.4, 79.2, 59.5)` lum `84.8` (near-exact match to `B21_11_t`); clean layered veined tail fins, flush bow, unified dorsal knot. | **PASS** |
| `u` | (3) flank dome collars & belly sacs | (Judged against `B21_11_b` grown sacs) | Rhythmic ventral scutes, matching satin chitin across `S1..S3` and `R1`/`R2`. | Clean satin chitin across ventral scutes, flank domes, hanging sacs, and cleanly splayed veined tail fins. | **PASS** |
| `hero_front` / `hero_rear` | (1)-(5), (7) hero game lighting | (Judged against `B21_11` reference) | Cohesive warm satin frigate, seamless bow/knot/sacs. | Cohesive satin chitin frigate matching `B21_11`, clean dark-umber tail fins with subtle `veilroot` glow and authored `kit_flow` exhaust. | **PASS** |
| `chorus_battle` / `chorus_battle_near` | (6) colour/value fleet cohesion with `B21_11` | Deep warm satin umber hull. | `chorus_battle_near` lit mean `(105.3, 86.7, 78.3)`, lum `90.0`. | `chorus_battle_near` lit mean `(105.6, 86.7, 78.1)`, lum `90.1`; matches `B21_11`, `B16_23`, and `B20_11` tightly. | **PASS** |
| `roll_B19_11__c26` | (1)-(7) game cam 26 close inspection | Wet satin chitin with grown mounts and clean seams. | Lit mean `(106.5, 70.5, 48.4)` lum `76.6`; clean scutes, flush joins, solid knot. | Lit mean `(107.4, 70.6, 47.8)` lum `76.8`; silky satin scutes, flush `M1`/`S1`/`S2`, solid `T1` knot, clean layered tail veils, zero seams or black faces. | **PASS** |
| `roll_B19_11__c170` | (7) silhouette at battle camera 170 | Distinct Chorus silhouette. | Compact prow-maw + tendril + tail-veil silhouette reads crisply. | Crisp frigate silhouette (`(934, 511)-(991, 566)`) with cleaner fanned tail veils at cam 170. | **PASS** |

### `B19_11` Open Problems

- None (0 blocking or non-blocking defects).

---

## Ship 3: `B20_11` (`chorus_C13`, Destroyer) - Verdict: PASS

Evidence crops: `contrib/neon/reviews/look_3451_chorus_set_r2_crop_4.png`, `look_3451_chorus_set_r2_crop_5.png`, and `look_3451_chorus_set_r2_crop_6.png`.

### Status of Run 1 Findings on `B20_11`

- **Run 1 FAIL #1 (pitch-black untextured `W2`/`W3` dorsal gland craters `B20_11_d` `(340, 320)-(470, 450)`, `B20_11_t`, `roll_B20_11__c26`):** **FIXED.** Thick-walled watertight folded throat (`parts.py`) + warm dark umber pit shader (`stack.py`) eliminated the self-hit AO void: `< 5` RGB count dropped `5,110 -> 4` in `B20_11_d`, `1,085 -> 0` in `B20_11_t` `W2`, `12 -> 0` in `B20_11_t` `W3`, and `159 -> 0` in `roll_B20_11__c26` `W2`. Both `W2` and `W3` now read as deep warm dark organic bores.
- **Run 1 FAIL #2 (dark polygonal/rectangular bake blocks and black edge seams on tail veils `B20_11_t/s/b`):** **FIXED.** `parts.py` `clean_veil=True` watertight manifold fins with sculpted ribs removed every single dark block and black UV-seam edge: `< 10` RGB counts dropped `324 -> 0` in `B20_11_t` `(1440, 320)-(1740, 600)`, `1,302 -> 0` in `B20_11_s` `(1450, 560)-(1740, 740)`, and `126 -> 0` in `B20_11_b` `(1480, 360)-(1680, 520)`.
- **Run 1 FAIL #3 (stark white specular glare on ventral tail veil `B20_11_b` `(1540, 470)-(1760, 610)` + shoulder specular `B20_11_s` `(540, 400)-(660, 480)`):** **FIXED.** Matte `0.91..0.98` membrane kills the white specular glare (`0` px `> 180` RGB on membrane; bottom light-facing petal `(1530, 535)-(1680, 600)` shades as smooth warm matte tan `max 163, 144, 130`; `lum > 150` in `(1540, 470)-(1760, 610)` dropped `164 -> 29`, mostly background stars). `B20_11_s` shoulder glare dropped `189 -> 0` px `lum > 180` (`max 229 -> 190`).
- **All prior run 1 PASS checks (wet satin scute shell, unified `W1..W3`/`SB1`/`knolls`/`S1..S4`/`H1..H3`, flush bow/stern carapace, `86fd50f4` `knolls` and `S1` fitting joins):** **KEPT, ZERO REGRESSIONS.**

### Shot-by-Shot Comparison Table (`B20_11` vs `B21_11` and Run 1)

| Shot | What to Check | `B21_11` (Reference) | Run 1 (`86fd50f4`) | Run 2 (`fe1a5fcf`) | Verdict |
| --- | --- | --- | --- | --- | --- |
| `b` | (1) wet chitin, (3) grown mounts, (5) no veil glare, (7) seams | Continuous satin chitin belly and sacs, clean stern (`rim max 253, 234, 219`). | **FAIL:** white veil glare `(1540, 470)-(1760, 610)` (`max 192`, `164` px `> 150`) + dark upper-veil blocks (`126` px `< 10`). | Unified dark satin belly/sacs; upper-veil dark blocks gone (`0` px `< 10`), lower veil white specular glare gone (`0` px `> 180` on membrane, smooth warm matte tan `max 163, 144, 130` on angled bottom petal, warm `veilroot` base veins). | **PASS** |
| `d` | (1) wet chitin, (2) ridges, (3) dorsal glands & knoll join, (7) black faces | Crisp directional satin chitin with wet dark crevices and welded spikes. | **FAIL:** `W2` crater pitch black `(340, 320)-(470, 450)` (`5,110` px `< 5`, `7,553` px `< 10`). | `W2` bore reads as a warm dark folded organic throat (`4` px `< 5`, `25` px `< 10`, mean `43.0, 24.0, 19.8`); wet satin scute shell matches `B21_11_d`, flush `knolls` join and clean stern fins at right. | **PASS** |
| `q` | (1) wet chitin, (2) ridges, (3) `W1`/knoll/`S1` joins, (4) flush bow | Seamless chitin bow dome and flank sacs. | Flush bow into `W1`, clean joins; `W2` crater still pitch black `(750, 380)-(840, 440)`. | Flush satin bow into `W1`, warm dark `W2`/`W3` throats, flush `knolls`/`S1`, clean matte tail fins, `0` bright clusters. | **PASS** |
| `s` | (2) lateral scutes, (3) `knolls`/`S1..S4` joins, (4) flush ends, (7) seams | Smooth unified dark satin flank. | **FAIL:** dark veil bake blocks `(1450, 560)-(1740, 740)` (`169` `< 5`, `1,302` `< 10`) + shoulder glare `(540, 400)-(660, 480)` (`189` px `> 180`). | All veil dark blocks gone (`0` `< 5`, `0` `< 10`), shoulder glare softened (`0` px `lum > 180`), clean lateral scutes and flush `knolls`/`S1..S4` joins. | **PASS** |
| `t` | (1) wet chitin, (2) ridges, (4) flush ends, (6) value, (7) black faces/seams | Warm dark umber (`lit mean 115.3, 81.4, 58.9`, lum `87.0`). | **FAIL:** `W2` pit black (`1,085` `< 5`), `W3` dark (`565` `< 10`), tail veil dark rectangular blocks (`324` `< 10`); lit mean `(121.3, 87.8, 67.4)` lum `93.5`. | Lit mean `(120.6, 85.7, 63.9)` lum `91.5`; `W2` (`0` `< 5`) and `W3` (`0` `< 5`) read as deep warm organic throats; tail veils are smooth warm veined fins with `0` `< 10` blocks or black seams. | **PASS** |
| `u` | (3) flank sac & hanging sac joins | (Judged against `B21_11_b` grown sacs) | Rhythmic ventral scutes, unified satin `S1..S4` and `H1..H3`. | Unified warm satin chitin across belly, flank sacs, hanging sacs, and cleanly splayed veined tail fins. | **PASS** |
| `hero_front` / `hero_rear` | (1)-(5), (7) hero game lighting | (Judged against `B21_11` reference) | **FAIL:** `W2`/`W3` bores dead black, stern veil dark blocks visible. | Cohesive wet satin destroyer with warm recessed `W2`/`W3` throats, clean organic veined tail fins, and subtle authored `kit_flow` exhaust. | **PASS** |
| `chorus_battle` / `chorus_battle_near` | (6) colour/value fleet cohesion with `B21_11` | Deep warm satin umber. | `chorus_battle_near` lit mean `(112.5, 89.1, 76.4)`, lum `93.2`. | `chorus_battle_near` lit mean `(113.8, 89.9, 76.5)`, lum `94.0`; matches `B21_11`, `B16_23`, and `B19_11` as one cohesive fleet. | **PASS** |
| `roll_B20_11__c26` | (1)-(7) game cam 26 close inspection | Wet satin chitin, grown mounts, no black faces. | **FAIL:** `W2` crater pitch black `(860, 475)-(925, 525)` (`159` `< 5`, `470` `< 10`); lit mean `(117.2, 80.7, 57.4)` lum `86.8`. | Lit mean `(118.4, 80.8, 56.3)` lum `87.1`; `W2` crater is a dark organic throat (`0` `< 5`, `0` `< 10`), tail veils are smooth veined fins, zero seams, stretched texels, tiling, or black faces. | **PASS** |
| `roll_B20_11__c170` | (7) silhouette at battle camera 170 | Distinct Chorus silhouette. | Chunky bio-destroyer silhouette reads cleanly at cam 170. | Crisp bio-destroyer silhouette (`(928, 503)-(999, 572)`) with dorsal vents, flank sacs, and clean fanned tail fins at cam 170. | **PASS** |

### `B20_11` Open Problems

- None (0 blocking or non-blocking defects).

---

## Ryan's bar

### All visuals
1. PASS: All three ships (`B16_23`, `B19_11`, `B20_11`) now match the approved installed `B21_11` wet satin chitin finish with realistic organic lighting, clean dark veined tail membranes, and warm recessed gland throats (R523).
4. PASS: No empty looking husks; all three ships keep authored exterior geometry and verified interior rooms passing export checks (R209).
5. PASS: Rest-pose rollout stills only; authored death seams pass export checks on all three ships (R186).
7. PASS: All three ships read as cohesive grown models in one unified warm dark-umber satin chitin palette with flush bow and stern carapace, flush fitting joins, and organically grown mounts and organs (R558).
12. PASS: Class scale and silhouettes (`B16_23` flagship, `B19_11` frigate, `B20_11` destroyer) read cleanly at battle camera cam 170 and match `B21_11`'s colour and value range in `chorus_battle` and `chorus_battle_near` (R247).
14. PASS: Close-range zoom inspection at native 1:1 and 2x crops (`d`, `b`, `q`, `s`, `t`, `c26`) passes on all three ships with zero white veil glare, zero veil bake blocks, zero over-glossy plastic blowouts, and zero pitch-black gland voids (R509).

### Ships
8. PASS: Cut-in transverse dorsal and lateral flank scutes carry cleanly across `B16_23`, `B19_11`, and `B20_11`, running flush to bow and stern ends and meeting every inspected fitting join cleanly (R549).
9. PASS: All three hulls remain unmistakably unique organic Chorus warships distinct from every other faction (R151).
10. PASS: None of the three hulls reads as a naval ship (R185).
11. PASS: Weapons, mounts, dorsal crowns and knots, dorsal spine glands (`W1..W3`), brood sacs, flank domes, knolls, and siphons all sit in the unified satin chitin palette and read as grown from the hull with verified hard points (R241).

### Effects
n/a

### Sound and screens
n/a

## Note for the Board

All three run 1 blockers on PR #3459 (`fe1a5fcf`) are cleanly resolved with zero regressions on `B16_23`, `B19_11`, or `B20_11`, and locked `B21_11`/`B22_11` remain at 0 drift:
1. `B19_11` and `B20_11` tail veils (`parts.py` `clean_veil=True` + `stack.py` matte `0.91..0.98` membrane): zero white ventral glare (`0` px `> 180` RGB on membrane) and zero dark rectangular bake blocks or black edge seams (`324 -> 0` `< 10` in `B20_11_t`, `1,302 -> 0` `< 10` in `B20_11_s`).
2. Wet trough roughness (`stack.py` `_satin_scutes` aligned to locked `B21_11` `0.66/0.36`, no `c.ao` wet): `B19_11_b` occluded trough plastic smudge and white bloom halo are gone, shoulder/scute grazing hotspots on `B16_23_q`, `B19_11_s`, and `B20_11_s` all drop to `0` px `lum > 180`, and all three ships keep `B21_11`'s wet satin chitin finish without drying into bark.
3. `B20_11` `W2`/`W3` dorsal gland pits (`parts.py` thick-walled watertight folded throat + `stack.py` warm dark umber `pit`): `5,110 -> 4` px `< 5` in `B20_11_d`, `1,085 -> 0` in `B20_11_t`, and `159 -> 0` in `roll_B20_11__c26`.

Ready to present to Ryan for R547 sign-off before any install.
