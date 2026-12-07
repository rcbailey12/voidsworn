# Neon Look Review: Issue #3062 Battle Lighting Packet (r1, 97aa4e92)

**Verdict: FIX FIRST**

- **Item:** Issue #3062 (battle lighting packet, R554 items 2 and 8, plus gas wisp test), PR #3089 head `97aa4e92` (`claude/project-thread-n0nthd`) vs control `main` `f91b2861`.
- **Relay packet:** **COMPLETE.** Relay branch `pc-out-3062r1` (`rcbailey12/voidsworn-relay`) at `91441c24982e90d1417295a646082fec9fe18677`, folder `light_20261206_r1_97aa4e92`. `summary.md` reports `Verdict: COMPLETE` with zero bench failures; `README_pc.md` reports `Missing: none`, `Pictures 362`, `md files 1`, `queue failed: False`; `returns.txt` shows all 29 steps exited `rc=0`; both `head/script_errors.txt` and `control/script_errors.txt` are empty.
- **Pixel coordinate convention:** `(x0..x1, y0..y1)` is in native image pixels from top-left (`960x589` with `960x540` body on `look_light` and `look_gas`, `1280x720` on `props`, `1920x1080` on `fleet_c26`, `1280x458` with two `640x360` panels on `postfx`).

## Problems (FIX FIRST)

### 1. Blocking (Check 1, overall lighting): Board hulks and wreck props crush to pure black on `head`

- **Rows, cameras, frames, and pixel boxes (all `head/props/props/` vs `control/props/props/`, `1280x720`):**
  - `HK_corsair_new__c26.png`, cam `26`, step `168`, hulk box `(280..850, 200..390)`: pure black (`max RGB <= 4`) jumped from `7.2%` (`control`) to **`30.4%`** (`head`); pixels `<= 12` rose `25.6% -> 50.5%`; median luminance dropped `16.8 -> 7.8`. Half the Corsair hulk reads as a black void.
  - `HK_voidsworn_new__c26.png`, cam `26`, step `184`, hulk box `(320..800, 220..340)`: pure black (`<= 4`) jumped `3.5% -> 27.5%`; `<= 12` rose `26.3% -> 48.9%`; median dropped `35.0 -> 12.3`. The Sunward hull body and towers fall to near-black.
  - `WF1_wreck_field_new__c26.png`, cam `26`, step `216`, left hulk box `(10..460, 180..380)`: pure black (`<= 4`) jumped `3.5% -> 28.0%`; `<= 12` rose `23.3% -> 51.1%`; median dropped `19.7 -> 8.1`.
  - `HH1_hole_19hex_new__c26.png`, cam `26`, step `200`, mid dark hull box `(640..940, 220..360)`: pure black (`<= 4`) jumped `6.2% -> 25.2%`; `<= 12` rose `26.9% -> 39.9%`; median dropped `21.7 -> 13.0`.
  - `HK_hegemony_new__c26.png`, cam `26`, step `104`, hulk box `(350..950, 120..440)`: pure black (`<= 4`) jumped `1.4% -> 9.3%`; `<= 12` rose `4.8% -> 24.7%`.
  - `HK0_graveyard_new__c170.png`, cam `170`, hulk field `(130..1240, 180..620)`: the Sunward, Meridian, and Corsair hulks drop to near-black silhouettes at tactical zoom.
- **Likely cause:** In `godot/bench/look_bench.gd` (`_world()`), passing `"key_light": _bench_key()` aims the key at the low grazing sky Hollow Sun (matching battle), turning camera-facing hulk flanks away from the key. In `godot/render/look_rim.gd` (`_configure_front()` and `_mark()`), `LookFront` (`light_cull_mask = LOOK.RIM_LAYER | LOOK.RIM_SOFT_LAYER | LOOK.FRONT_LAYER`) only marks active ship hulls (`_is_hull()`, material meta `"look_hull"`) and `station_T2` (`_in_station()`, ancestor meta `"station_T2"`). Board hulks and wrecks (`godot/world/blocker_visuals.gd`, `one_piece()` and `hulk_fallback()`) have neither meta, so they receive no front fill and collapse to pure black. Adding board hulks and wrecks to `LOOK.FRONT_LAYER` (as done for `station_T2`) will lift their shadowed faces to cool grey without changing albedo.

### 2. Blocking (Checks 1 and 2, dead-star lighting and disc shadows): `LookDiscKey` shines upward from below the board plane, leaving dorsal ship decks unlit and preventing visible disc shadows across hulls

- **Rows, cameras, frames, and pixel boxes (`head/look_light/moments/` vs `control/look_light/moments/`, `960x589`, `960x540` body):**
  - `l3062_ds_V16_37__c26.png`, cam `26`, step `1878` (`t=4.0`), dorsal deck `(435..525, 225..315)`: median luminance drops from `49.9` (`control`) to **`28.5`** (`head`, `p5 14.6`, mean RGB `(40.0, 30.7, 27.1)`). Only thin vertical port rails catch amber light; the entire camera-facing upper deck sits in self-shadow.
  - `l3062_ds_V16_37__c170.png`, cam `170`, step `1565` (`t=4.0`), ship body `(450..550, 215..315)` (tight hull `(475..525, 225..280)`): `V16_37` reads as a dark low-contrast charcoal silhouette against the bright accretion disc (`med 66.3` vs `74.9` in `control`).
  - `l3062_ds_I15_11__c26.png`, cam `26`, step `2504` (`t=4.0`), starboard pod `(505..580, 230..315)` and port pod `(400..470, 210..290)`: median luminance drops `179.5 -> 88.8` (starboard) and `130.1 -> 81.8` (port). Both pods' upper ceramic surfaces sit in flat shadow with no lit-vs-shadowed dorsal modeling and no visible cast shadow from one pod across the bridge onto the other (contrast with `l3062_pl_I15_11__c26.png`, step `3756`, where the above-plane grazing sky key lights the starboard pod at `144.6` and casts a clean soft shadow onto the port pod at `67.0`).
  - `head/postfx/SHOCKWAVE/1779_capital_death.png`, dead-star battle frame (`640x360` left/right panels): foreground dreadnought `(60..210, 180..250)` and mid-field cruisers `(125..230, 60..110)` show the same dim unlit dorsal tops even right beside the bright accretion disc.
- **Likely cause:** In `godot/render/look.gd` (`landmark_rig()`), the `deadstar` branch sets `out["key_dir"] = (well - ring).normalized()` where `well.y = -10.0` (`godot/world/world.gd` `build()`, `dead_star(... + Vector3(0, -10, 0))`) and `ring.y = 0.0`, producing `key_dir.y = -0.115` (`-6.6 deg` below the board plane). `LookDiscKey` (`godot/render/look_disc_key.gd`, carrying `dir_share = 0.8` of the disc energy, `4.69` vs `1.17` on the omni) aims along `-kd` (`+0.115` Y), shining **upward from beneath the ships**. That puts upward-facing dorsal plating in self-shadow and casts shadows upward into empty space instead of across decks (unlike `LOOK.V2_KEY_DIR = Vector3(-0.70, -0.13, -0.70)`, which shines downward from `+7.5 deg` above the plane). In addition, when `board_c` matches `well.xz` (as in `look_moments_3062.json`, `deadstar` at `(0, 0)`), `out_dir` falls back to `Vector3.RIGHT`, aiming `LookDiscKey` from `-X` (`(-0.993, -0.115, 0)`) even though the target ship at `[34, -30]` sees the disc 41 deg off at `(-0.75, -0.22, +0.66)`. Aiming `LookDiscKey` from a shallow elevation slightly above the board plane (matching V2's grazing downward angle, while keeping the disc's amber hue and horizontal bearing) will restore lit-vs-shadowed dorsal contrast and visible cast shadows across upper hulls. Note: cascade shadow quality itself is clean (zero acne, zero peter-panning, zero hard square edges, and zero cube-shadow slots spent).

### 3. Blocking (Check 1, #3020 follow-up black box): `C14s_23_fluted_nozzle_core` remains above the 3% pure-black target

- **Row, camera, frame, and pixel box:**
  - `head/fleet_c26/fleet/world/12_C14s_23__c26.png`, cam `26`, step `8`, `1920x1080`, middle stern thruster bell core (`C14s_23_fluted_nozzle_core`, inside `(565..635, 495..565)`): pure-black share dropped substantially from `20.42%` (`245/1200`) on `control` to **`4.33%` (`52/1200`)** on `head`, but stays above the `3%` target (`summary.md` reports `head under 3%: NO`). The other four #3020 boxes pass cleanly (`C14s_23_nozzle_cone` `2.65%`, `O1_37_upper_left_overhang_fold` `1.18%`, `O1_37_lower_right_metal_groove` `0.60%`, `O1_37_upper_right_bay` `0.00%`).
- **Likely cause:** `LOOK.FRONT` (`godot/render/look.gd`, `const FRONT := {"share": 0.045, "spec": 1.0, "alpha": 20.0, "tint": 0.5}`) is slightly short of clearing the deepest metallic interior of `C14s_23`'s fluted engine core (`52` pixels vs `<= 35` needed for `< 3%`). A small bump to `FRONT["share"]` (around `0.055` to `0.06`) or `FRONT["spec"]` should clear it without washing lit armor.

### 4. Non-blocking (Polish): Minor grazing shadow-bias stippling on `O1_37`'s curved upper-left flank

- **Row, camera, frame, and pixel box:**
  - `head/fleet_c26/fleet/world/33_O1_37__c26.png`, cam `26`, step `16`, `1920x1080`, upper-left flank above the overhang fold `(420..760, 210..330)`: moving the bench key to the grazing sky Hollow Sun exposes faint shadow-bias stippling along the low-angle curved organic surface. Not seen on `V16_37`, `I15_11`, or `station_T2`.
- **Likely cause:** `shadow_normal_bias` on the directional key in `godot/render/look.gd` (`apply()`) at grazing incidence on curved low-slope hull meshes; worth a minor tune if convenient, not a merge blocker.

## What Passes

1. **Planet/open-board ship lighting and starfield dim (Check 1):** Pass. On `l3062_pl_I15_11__c26.png` and `__c170.png`, the grazing sky-sun key and planet-tinted fill produce dimensional shading (`stbd` lit pearl `144.6`, shadowed `port` pod cool grey `67.0`, `p5 42.8`, `0.0% <= 4`, `0.00% >= 250` blown). `l3062_pl_V16_37__c26.png` and `__c170.png` read cleanly with zero blown highlights. Starfield dimming (`LOOK.STAR_DIM = 0.3536`, about 1.5 stops) quiets the backdrop cleanly.
2. **Cascade shadow quality (Check 2):** Pass on artifact hygiene (only the dead-star upward direction in Blocking #2 fails). On `l3062_pl_I15_11__c26.png`, `ST2_big_19hex_new__c26.png`, and `ST4_hole_19hex_new__c26.png`, cast shadows are soft-edged, aligned with the key, and free of peter-panning, acne, or hard square edges. `LookDiscKey` uses zero cube-shadow slots, leaving both slots for #3063.
3. **`station_T2` front fill (Check 3, `ST1` to `ST5` at cams `170` and `26`, plus `1779_station_T2.png`):** Pass. Across all 10 `ST1`..`ST5` shots (`control` vs `head`), camera-facing station faces stay readable cool grey with zero black pockets even where the grazing sky key puts the front arm in shadow:
   - `ST1_teaching_3hex_new__c26` front ring `(150..420, 120..380)`: `med 47.6`, `p5 19.4`, `b4 0.1%`.
   - `ST2_big_19hex_new__c26` central truss/pillar `(440..760, 220..560)`: `med 41.1`, `p5 18.1`, `b4 0.0%` (mean RGB `(57.4, 59.2, 61.7)`).
   - `ST3_hole_1hex_new__c26` front body `(70..390, 120..450)`: `med 41.6`, `p5 16.9`, `b4 0.1%`.
   - `ST4_hole_19hex_new__c26` docking arm `(380..820, 210..460)`: `med 48.9`, `p5 16.3`, `b4 0.0%` (mean RGB `(45.1, 46.9, 50.2)`); recessed upper-right dock pocket `(610..760, 235..310)` improved (`p5 9.5 -> 14.4`, `b12 2.6% -> 0.3%`, `b4 0.0%`).
   - `ST5_hole_37hex_new__c26` left hull `(10..260, 150..520)`: `med 83.0`, `b4 0.9%`; `ST5_c170` `(150..580, 140..480)`: `med 45.9`, `p5 16.3`, `b4 0.0%`.
   - `head/postfx/DECALS/1779_station_T2.png`: front cylinder and ring face toward camera are well lit with zero black pockets.
4. **Gas sun and post effects (Check 4):** Pass.
   - `world_living.gd` `gas_sun()` runs after `world.gd` `_landmark_light()`, and `head/probe.txt` confirms nebula gas takes the live landmark light.
   - `look.gd` keeps `POST_FX_ON := ["LUT"]` (with `POST_FX_APPROVED := ["LUT", "DOF", "SSR", "SHOCKWAVE"]` ready for the one-line flip after fixes, and `flagship_podium.gd` keeping opt-in `post_fx_opt_in("DOF")`), satisfying Neon blocker 8.
   - All `head/postfx/` sheets (`LUT` across all 6 regions, `DOF`, `SSR`, `SHOCKWAVE`, `LENSING`, `DECALS`, `WISPS`) show zero bloom wash and zero gradient banding on nebulae or the dead-star accretion disc. Glasswright pearl does not blow out under SSR (`1779_ssr_ithar.png`), Eclipse stays obsidian-violet (`1779_ssr_deathless.png`), Chorus stays dry satin (`1779_ssr_chorus.png`), DoF keeps ships and HUD sharp (`1779_flagship_podium.png`, `1779_dead_star_lens.png`), and scorch decals sit cleanly on `station_T2` and asteroids (`1779_station_T2.png`, `1779_asteroid.png`).

## Timing (`summary.md`, Check 5)

Solo GPU timing (`PC_GPU_MODE=solo`, `NVIDIA GeForce RTX 5080`, `1920x1080`, camera `170`, dead-star fixture) ran on **`head` (`97aa4e92`) only** (`summary.md` does not include a separate `control` timing run, and these numbers are viewport GPU render times only, not total CPU+GPU frame time; total frame time with chosen settings is tracked in #3087). Every mode and lifted cap sits well under the `12.5 ms` GPU render `p95` and `16384 MB` VRAM targets (`baseline_a` median `1.65 ms`, `baseline_b` median `1.67 ms`; `POST_FX_APPROVED` all on together `defaults` median `1.76 ms`, `+0.10 ms` over baseline):

| mode | what | GPU render p50 ms | GPU render p95 ms | delta p50 vs baseline ms | VRAM MB | GPU render p95 vs 12.5 ms | VRAM vs 16384 MB |
|---|---|---|---|---|---|---|---|
| baseline_a | baseline (head) | 1.65 | 8.32 |  | 3118 | under | under |
| ssr | SSR (ithar, deathless, 32 steps) | 1.75 | 4.43 | 0.09 | 3152 | under | under |
| well | LENSING | 1.67 | 2.08 | 0.01 | 3181 | under | under |
| shock | SHOCKWAVE (core window) | 1.79 | 1.84 | 0.02 | 3181 | under | under |
| lut | LUT | 1.68 | 7.52 | 0.02 | 3181 | under | under |
| dof | DOF | 1.66 | 7.38 | -0.00 | 3181 | under | under |
| decals | DECALS | 1.65 | 2.13 | -0.01 | 3188 | under | under |
| wisps | gas WISPS | 1.67 | 8.35 | 0.01 | 3188 | under | under |
| ssr_all | cap: SSR on every faction (look.gd SSR_HULLS) | 1.77 | 8.93 | 0.11 | 3188 | under | under |
| ssr_64 | cap: SSR at 64 steps (look.gd MAX_SSR_STEPS) | 1.75 | 9.14 | 0.10 | 3188 | under | under |
| pearl_free | cap: pearl glow uncapped (look.gd pearl_glow_cap) | 1.66 | 8.84 | -0.00 | 3188 | under | under |
| atlas_8192 | cap: sun shadow atlas 8192 (battle.gd 4096) | 1.70 | 2.21 | 0.04 | 3284 | under | under |
| defaults | every approved effect on together (POST_FX_APPROVED) | 1.76 | 8.82 | 0.10 | 3188 | under | under |
| baseline_b | baseline (head) | 1.67 | 4.33 |  | 3188 | under | under |

## Note for Ryan on the Gas Wisps Picture

![Issue #3062 gas wisps off vs on (V16_37, cam 170, rev 97aa4e92, PC measure, not installed)](look_3062_wisps_on_off.png)

My pick is **WISPS ON**: the thin pink haze puts Vigil (`V16_37`) inside the nebula instead of pasted on top, while keeping the whole ship outline easy to spot at battle zoom (`cam 170`, +0.01 ms GPU).
If you prefer sharper ship contrast in clouds, **WISPS OFF** keeps today's clean cutout look (current default, RULEBOOK 10.4).
