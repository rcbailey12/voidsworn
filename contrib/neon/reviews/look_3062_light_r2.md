# Neon Look Review: Issue #3062 Battle Lighting Packet (r2, f39cd4bb)

**Verdict: FIX FIRST**

- **Item:** Issue #3062 (battle lighting packet, R554 items 2 and 8, plus gas wisp test), run 2, PR #3089 head `f39cd4bb` (`claude/project-thread-n0nthd`; Neon r1 fixes plus main merge) vs merge base `main` `ccc4cc79`.
- **Relay packet:** **COMPLETE.** Relay branch `pc-out-3062r2` (`rcbailey12/voidsworn-relay`) at `a5933f28977cb1c0f56f8f0feeb91b3183a18932`, folder `light_20261207_r2_f39cd4bb`. `README_pc.md` reports `Expected files: summary.md. Missing: none. Pictures 362, md files 1. queue failed: False`; `summary.md` reports `Verdict: COMPLETE` and `Bench failures: None logged`; `returns.txt` shows all 29 steps exited `rc=0`; `head/script_errors.txt` and `control/script_errors.txt` are both empty; `head/probe.txt` reports `landmark light probe: PASS (0 failures)`.
- **Pixel coordinate convention:** `(x0..x1, y0..y1)` is in native image pixels from top-left (`960x589` with `960x540` body on `look_light` and `look_gas`, `1280x720` with `1280x670` above-caption body on `props`, `1920x1080` on `fleet_c26`, `1280x458` with two `640x360` OFF/ON panels on `postfx`).

## Run 1 Blockers Status

| Run 1 blocker | Scope / target | Control (`ccc4cc79`) | Run 1 (`97aa4e92`) | Run 2 (`f39cd4bb`) | Status |
|---|---|---|---|---|---|
| 1a. Hulks/wrecks crush (`HK_corsair_new__c26`) | box `(280..850, 200..390)` `<=4` / body `<=3` | `7.24%` / `6,967 px` | `30.4%` / `28,918 px` (4.1x) | **`17.23%`** / **`14,146 px`** (2.03x) | **NOT FIXED** (halfway; aft hull `22.25% <=4`) |
| 1b. Hulks/wrecks crush (`HK_voidsworn_new__c26`) | box `(320..800, 220..340)` `<=4` / body `<=3` | `3.48%` / `1,672 px` | `27.5%` / `11,536 px` (6.9x) | **`12.56%`** / **`6,685 px`** (4.00x) | **NOT FIXED** (`med 35.0 -> 23.0`) |
| 1c. Hulks/wrecks crush (`WF1_wreck_field_new__c26`) | box `(10..460, 180..380)` `<=4` / body `<=3` | `3.50%` / `2,400 px` | `28.0%` / `25,176 px` (10.5x) | **`13.85%`** / **`8,122 px`** (3.38x) | **NOT FIXED** (`med 19.7 -> 10.2`) |
| 1d. Hulks/wrecks crush (`HH1_hole_19hex_new__c26`) | box `(640..940, 220..360)` `<=4` / body `<=3` | `6.15%` / `1,226 px` | `25.2%` / `8,827 px` (7.2x) | **`7.73%`** / **`1,473 px`** (1.20x) | **FIXED** |
| 1e. Hulks/wrecks crush (`HK_hegemony_new__c26`) | box `(350..950, 120..440)` `<=4` / body `<=3` | `1.41%` / `1,623 px` | `9.3%` / `9,343 px` (5.8x) | **`2.46%`** / **`1,815 px`** (1.12x) | **FIXED** |
| 1f. Graveyard at 170 (`HK0_graveyard_new__c170`) | field `(130..1240, 180..620)` `<=4` / body `<=3` | `0.00%` / `3,180 px` | silhouettes crushed | **`0.00%`** / **`3,180 px`** (1.00x) | **FIXED** (`med 63.1 -> 62.5`) |
| 1g. Station solar array (`ST5_hole_37hex_new__c26`) | array `(200..520, 235..400)` `<=4` / body `<=3` | `0.03%` / `1,030 px` | `5,068 px` (4.9x) | **`0.48%`** / **`1,310 px`** (1.27x) | **FIXED** |
| 2. `LookDiscKey` from below (dark dorsal decks, no disc shadows) | `l3062_ds_V16_37__c26` deck `(435..525, 225..315)` med | `49.9` (`p5 21.0`) | `28.5` (`p5 14.6`) | **`43.7`** (`p5 24.5`) | **FIXED** (decks lit from `+7.5 deg`, soft spire shadows) |
| 2b. Dead-star Prism dorsal & cast shadow | `l3062_ds_I15_11__c26` stbd / port pod med | `179.5` / `130.1` | `88.8` / `81.8` | **`141.2`** / **`122.8`** | **FIXED** (clean soft shadow across bridge onto port pod) |
| 2c. Dead-star Vigil cam 170 separation | `l3062_ds_V16_37__c170` tight hull `(475..525, 225..280)` med | `74.9` | `58.1` to `66.3` | **`71.6`** (`ship body 83.3`) | **FIXED** (`sky_share 0.22`) |
| 3a. #3020 `C14s_23_fluted_nozzle_core` (`< 3%`) | `12_C14s_23__c26.png` core box | `20.42%` (`245/1200`) | `4.33%` (`52/1200`, NO) | **`1.00%`** (`12/1200`, yes) | **FIXED** (all 5 #3020 boxes `<= 1.00%`) |
| 3b. `O1_37` lower-right turret black band | `33_O1_37__c26.png` `(950..1450, 600..950)` `<=3` | `8,588 px` (`4.91%`) | `17,256 px` (2.0x) | **`6,564 px`** (`3.75%`) | **FIXED** (better than control) |
| 4 (r1 partial #3). Gas wisps over-stack at cam 170 | `g3062_V16_37__c170` `(435..555, 210..300)` `dRGB` / `p95` | n/a | `(+55.2, +20.1, +30.2)` / `106.0` | **`(+4.3, +1.1, +2.0)`** / **`20.0`** | **FIXED** (per-card cap `0.038`/`0.034`, clean silhouette) |

## Problems (FIX FIRST)

### 1. Blocking (Check 1, Run 1 Blocker 1 incomplete): Three dark derelict rows at cam 26 still crush their shadowed broadsides to pure black (`2.0x` to `4.0x` vs control)

- **Rows, cameras, frames, and pixel boxes (`head/props/props/` vs `control/props/props/`, `1280x720`):**
  - `HK_corsair_new__c26.png`, cam `26`, step `168`, hulk box `(280..850, 200..390)` (worst on aft hull `(265..560, 140..360)`): pure black (`max RGB <= 4`) sits at **`17.23%`** (`18,657 px`) vs `7.24%` (`7,846 px`) on `control` (`<= 12`: `35.7%` vs `25.6%`; `med 13.0` vs `16.8`); inside the aft hull box `(265..560, 140..360)`, pure black (`<= 4`) reaches **`22.25%`** vs `12.70%` on `control`; above-caption `<= 3` pixels are **`14,146` vs `6,967` (`2.03x`)**. The aft third of the Corsair hulk still loses its rust plating into a black smudge.
  - `HK_voidsworn_new__c26.png`, cam `26`, step `184`, hulk box `(320..800, 220..340)`: pure black (`<= 4`) sits at **`12.56%`** (`7,234 px`) vs `3.48%` (`2,002 px`) on `control` (`<= 12`: `41.8%` vs `26.3%`; `med 23.0` vs `35.0`); above-caption `<= 3` pixels are **`6,685` vs `1,672` (`4.00x`)**. The Sunward mid-hull broadside collapses into a near-black bar compared with `control`'s readable grey plating.
  - `WF1_wreck_field_new__c26.png`, cam `26`, step `216`, left hulk box `(10..460, 180..380)`: pure black (`<= 4`) sits at **`13.85%`** (`12,464 px`) vs `3.50%` (`3,153 px`) on `control` (`<= 12`: `46.2%` vs `23.3%`; `med 10.2` vs `19.7`); above-caption `<= 3` pixels are **`8,122` vs `2,400` (`3.38x`)**. Both the diagonal Meridian hulk's shadowed side and the Sunward hulk behind it lose panel detail into black; the top-right loose wreck slab `(750..1020, 60..280)` also drops from `med 88.0` (`control`) to `57.0` (`head`).
  - Note: At cam `170`, all seven prop rows match `control` cleanly (`1.00x` `<= 3` pixels across `HK_corsair`, `HK_voidsworn`, `WF1`, `HH1`, `HK_hegemony`, `HK0`, and `1.00x` on `ST5`). `HH1`, `HK_hegemony`, `HK0`, `ST5`, `HK_deathless`, `HK_chorus`, and `HK_ithar` also pass cleanly at cam `26`.
- **Likely cause (three compounding factors on the PR):**
  1. **Planet fill shines from below the board plane (Problem 2 below):** `godot/render/look.gd` (`landmark_rig()`, lines 476 to 487) aims the `planet` / backdrop-planet fill light at `-14.8 deg` to `-15.0 deg` below the board plane, so upward-facing shadowed hull flanks on `props` (`planet: 4`) get zero fill light.
  2. **Missing prop metas in `FRONT_PROP_METAS`:** `godot/render/look_rim.gd` (`FRONT_PROP_METAS`, line 155) lists `station_T2`, `hole_piece`, `hulk_faction`, `solid_derelict`, `hole_debris`, `wreck_piece`, but omits `"wreck_bit"` (`godot/render/board.gd`, `_wreck_bits()`, line 1199), `"station_dock"` (`godot/world/blocker_visuals.gd`, `station_dock()`), and `"wreck_fallback_faction"` (`godot/render/board.gd`, `_fallback_hulk()`).
  3. **Matte scorched dead metal vs specular-biased `LookFront`:** `godot/assets/ships/a4_props.gd` (`derelict()`, lines 697 to 735) gives `corsair` (`wreck_soot 0.7`) and `voidsworn` (`wreck_soot 0.55`) the darkest matte dead-metal finish (`HULK_BAND (0.005, 0.045)`, `DEAD_SPECULAR 0.2`, boosted roughness). When `godot/bench/look_bench.gd` (`_world()`) aims the key at the sky Hollow Sun (turning those hulk flanks into shadow), `LookFront` (`energy 0.414`, `spec 1.4` in `godot/render/look_rim.gd` `_configure_front()`) lifts glossy/mid-albedo props (`station_T2`, `HH1`, `HK_hegemony`, live hulls) via specular, but without an above-plane fill (Problem 2) its diffuse contribution on `0.005` burnt soot still leaves 12% to 17% pure black. Fixing Problem 2 (above-plane planet fill) and adding the three missing metas to `FRONT_PROP_METAS` should be tested first; if `HK_corsair`/`HK_voidsworn`/`WF1` still sit above `~1.5x` control, a slight boost to the hulk front-fill diffuse (without changing albedo) will close the rest.

### 2. Blocking (Check 3 / Check 1, new bug found in `landmark_rig()`): Planet and backdrop-planet `fill` light shines upward from `-15 deg` below the board plane

- **Rows, cameras, frames, and pixel boxes:**
  - `head/probe.txt` prints the exact directions:
    - `no landmark` (`FILL_DIR` baseline): `fill toward (-0.612, +0.204, -0.764)` (`+11.8 deg` **above** the board plane).
    - `planet map`: `fill toward (0.780, -0.259, -0.569)` (`-15.0 deg` **below** the board plane).
    - `open map (backdrop planet)`: `fill toward (-0.611, -0.255, -0.749)` (`-14.8 deg` **below** the board plane).
  - Visual impact on rows using a planet or backdrop planet:
    - `head/props/props/HK_corsair_new__c26.png` (cam `26`, step `168`, `(280..850, 200..390)`), `HK_voidsworn_new__c26.png` (cam `26`, step `184`, `(320..800, 220..340)`), and `WF1_wreck_field_new__c26.png` (cam `26`, step `216`, `(10..460, 180..380)`): shadowed upper flanks receive zero planet fill, driving Problem 1 above.
    - `head/look_light/moments/l3062_pl_I15_11__c26.png` (cam `26`, step `3756`, `t=4.0`), shadowed port pod `(400..470, 210..290)`: median luminance drops from `128.7` (`control`) to `107.0` (`head`, `p5 53.1 -> 46.8`; still readable with `0.0% <= 4`, but darker than intended because the planet bounce hits the underside instead of the dorsal pod).
- **Likely cause:** In `godot/render/look.gd` (`landmark_rig()`, lines 476 to 487), the planet branch computes:
  ```gdscript
  var src := (far.normalized() - to_key).normalized()
  ```
  Because the new key rule puts `to_key.y = +0.130` (above the plane) and the planet sits below the horizon (`far.y < 0.0`), both `far` and `-to_key` have negative Y, forcing `src.y` to `-0.255` to `-0.259` (`-15 deg` below the plane). Clamping `src`'s elevation above the board plane (at least `FILL_DIR.normalized().y = +0.204`, `+11.8 deg`, keeping its horizontal bearing from `far - to_key`) fixes planet fill on every planet and backdrop-planet board, matching the new above-plane key rule.

### 3. Non-blocking (Sheet polish, carried from r1): `DECALS/1779_station_T2.png` shows no decal on the camera-facing station cylinder

- **Row, camera, frame, and pixel box:** `head/postfx/DECALS/1779_station_T2.png` (`1280x458`, `640x360` OFF vs ON panes), station cylinder `(200..420, 75..235)`: pixel diff between OFF and ON is `mean 0.000`, `0 px > 5`, `max 1.0`. (`DECALS/1779_asteroid.png` shows two clean scorch decals on the upper and center rocks.)
- **Likely cause:** `godot/bench/battle_post_fx_bench.gd` places the station decal on a back-facing or out-of-frame face. Non-blocking because `DECALS` stays opt-in off by default until Ryan picks, though worth aiming at the visible front cylinder before showing Ryan the `DECALS` sheet.

## Checks That Pass

1. **Check 2 (Disc key from above and disc shadows):** Pass.
   - `l3062_ds_V16_37__c26.png` (step `1878`, `t=4.0`): dorsal deck `(435..525, 225..315)` jumps from `28.5` (r1) to **`43.7`** (`p5 24.5`, mean RGB `(60.1, 43.6, 35.2)`, `0.0% <= 4`, `0.00% >= 250`). Warm golden-amber light from `LookDiscKey` (`+7.5 deg` above plane) models the upper deck cleanly and casts soft, aligned shadows from the cathedral spires across the deck with zero acne and zero peter-panning.
   - `l3062_ds_I15_11__c26.png` (step `2504`, `t=4.0`): starboard pod `(505..580, 230..315)` jumps from `88.8` (r1) to **`141.2`** (`0.00% >= 250`, no blown pearl halo unlike `control`'s `179.5`), casting a clean soft shadow across the middle bridge onto the port pod `(400..470, 210..290)` (`122.8`, `0.0% <= 4`).
   - `l3062_ds_V16_37__c170.png` (step `1565`) and `l3062_ds_I15_11__c170.png` (step `2191`): both ships read crisply against the accretion disc (`V16_37` tight hull `71.6` vs `74.9` ctrl; `I15_11` body `111.4` vs `113.1` ctrl).
   - `head/postfx/SHOCKWAVE/1779_capital_death.png`: foreground Sunward dreadnought and mid-field cruisers now have warmly lit dorsal tops from above. `LookDiscKey` spends zero cube-shadow slots (leaving both slots for #3063).
2. **Check 3 (NEW key rule: key keeps Sun bearing and is never below V2's `+7.5 deg` elevation across every board type):** Pass for the **key** on every board type (`no row shows a key from below or below +7.5 deg`).
   - `head/probe.txt` confirms `key.y = +0.130` (`+7.5 deg` above plane) on every board type:
     - Dead-star board: `LookDiscKey` toward `(0.910, +0.130, -0.394)` and sky key toward `(0.635, +0.130, 0.761)` (true disc reflection band kept at `(0.912, -0.115, -0.395)`).
     - Planet map: directional key toward `(-0.624, +0.130, 0.771)` (sky Sun bearing kept from `(-0.623, -0.140, 0.770)`).
     - Open map (backdrop planet) and no landmark: directional key toward `(0.976, +0.130, 0.175)`.
   - Visually verified across every board row: `look_light` dead-star (`l3062_ds_*`), `look_light` planet (`l3062_pl_*`), `fleet_c26` (`12_C14s_23`, `33_O1_37`), `props` (`ST1..ST5`, `HK_*`, `HH1`, `WF1`), and all six region shots in `head/postfx/LUT/` (`1779_c170_deadstar`, `1779_c170_world`, `1779_c170_boneyard`, `1779_c170_deep`, `1779_c170_frontier`, `1779_c170_nebula`). Every ship row shows dorsal decks lit from above at V2's `+7.5 deg` grazing angle; none shows a key from below. (The only remaining below-plane light is the planet **fill**, tracked in Problem 2.)
3. **Check 4 (`station_T2` front fill, #3020 boxes, no new black pockets elsewhere, no blown highlights or bloom wash):** Pass.
   - `ST1..ST5` at cams `170` and `26` plus `head/postfx/DECALS/1779_station_T2.png`: all camera-facing station trusses, rings, docks, and solar arrays read as clean cool grey with zero black pockets (`ST1` `(150..420, 120..380)` `b4 0.08%`, `med 64.0`; `ST2` `(440..760, 220..560)` `b4 0.00%`, `med 53.1`; `ST3` `(70..390, 120..450)` `b4 0.10%`, `med 53.6`; `ST4` arm `(380..820, 210..460)` `b4 0.00%`, `med 53.8`; `ST4` recessed dock `(610..760, 235..310)` `b4 0.00%`, `p5 9.5 -> 16.7`; `ST5` left hull `(10..260, 150..520)` `b4 0.22%`, `med 84.0`; `ST5_c170` `(150..580, 140..480)` `b4 0.03%`, `med 53.7`).
   - All five #3020 black boxes pass comfortably under `3%` (`C14s_23_nozzle_cone` `0.59%`, `C14s_23_fluted_nozzle_core` `1.00%`, `O1_37_upper_left_overhang_fold` `0.10%`, `O1_37_lower_right_metal_groove` `0.00%`, `O1_37_upper_right_bay` `0.00%`), and `O1_37`'s lower-right turret `(950..1450, 600..950)` improved below `control` (`8,588 -> 6,564` `<= 3` pixels; whole frame `45,849 -> 33,342`).
   - Zero blown highlights (`max RGB >= 250` stays `<= 0.06%` on every ship and prop body across `look_light`, `look_gas`, `props`, and `fleet_c26`) and zero bloom wash across all `postfx` sheets (`LUT`, `DOF`, `SSR`, `SHOCKWAVE`, `LENSING`, `DECALS`, `WISPS`). Six-faction material guards hold: Eclipse stays obsidian-violet (`1779_ssr_deathless.png`, `HK_deathless_new__c26.png`), Chorus stays dry satin (`1779_ssr_chorus.png`, `HK_chorus_new__c26.png`), Glasswright pearl stays sculpted without blow-out (`l3062_ds_I15_11__c26.png`, `1779_ssr_ithar.png`). `POST_FX_ON` stays `["LUT"]` pending this look pass; podium far DoF stays opt-in (`1779_flagship_podium.png`).

## Timing (`summary.md`, Check 5)

`summary.md` reports **solo viewport GPU render times on `head` (`f39cd4bb`) only** (`PC_GPU_MODE=solo`, `NVIDIA GeForce RTX 5080`, `1920x1080`, camera `170`, dead-star fixture). There is **no separate `control` timing run** and **no total CPU+GPU frame median** in `summary.md` (`summary.md` notes total frame time comes from the `#3087` slice stress run).

- **Head GPU render medians (`p50`):** `baseline_a` **`1.64 ms`**, `baseline_b` **`1.71 ms`**, `defaults` (all `POST_FX_APPROVED` on together) **`1.78 ms`** (`+0.11 ms` vs baseline; `p95 9.13 ms` vs `12.5 ms` target; `3188 MB` VRAM vs `16384 MB`).
- **Control GPU render median:** not measured in `summary.md`.
- **Total frame median (CPU+GPU, head / control):** not measured in `summary.md` (tracked in `#3087`).

| mode | what | GPU render p50 ms | GPU render p95 ms | delta p50 vs baseline ms | VRAM MB | GPU render p95 vs 12.5 ms | VRAM vs 16384 MB |
|---|---|---|---|---|---|---|---|
| baseline_a | baseline | 1.64 | 2.44 |  | 3142 | under | under |
| ssr | SSR (ithar, deathless, 32 steps) | 1.73 | 7.85 | 0.05 | 3177 | under | under |
| well | LENSING | 1.75 | 2.35 | 0.08 | 3181 | under | under |
| shock | SHOCKWAVE (core window) | 1.77 | 2.33 | -0.00 | 3181 | under | under |
| lut | LUT | 1.67 | 2.30 | 0.00 | 3182 | under | under |
| dof | DOF | 1.66 | 2.41 | -0.01 | 3181 | under | under |
| decals | DECALS | 1.77 | 2.28 | 0.10 | 3188 | under | under |
| wisps | gas WISPS | 1.75 | 8.88 | 0.07 | 3188 | under | under |
| ssr_all | cap: SSR on every faction (look.gd SSR_HULLS) | 1.87 | 9.28 | 0.19 | 3188 | under | under |
| ssr_64 | cap: SSR at 64 steps (look.gd MAX_SSR_STEPS) | 1.87 | 9.27 | 0.19 | 3188 | under | under |
| pearl_free | cap: pearl glow uncapped (look.gd pearl_glow_cap) | 1.69 | 8.94 | 0.02 | 3188 | under | under |
| atlas_8192 | cap: sun shadow atlas 8192 (battle.gd 4096) | 1.78 | 2.05 | 0.11 | 3284 | under | under |
| defaults | every approved effect on together (POST_FX_APPROVED) | 1.78 | 9.13 | 0.11 | 3188 | under | under |
| baseline_b | baseline | 1.71 | 8.87 |  | 3188 | under | under |

## Note for Ryan on the Gas Wisps Picture (Check 6)

My pick is **WISPS ON**: the dialed-back haze (`g3062_V16_37__c170.png`, `g3062_I15_11__c170.png`) gently sets the ship inside the nebula cloud instead of pasted on top, while keeping the whole silhouette and turrets sharp at battle zoom (`+0.07 ms` GPU).
If you still prefer the sharpest possible ship edge against gas, **WISPS OFF** keeps today's clean cutout look (current default, RULEBOOK 10.4).
