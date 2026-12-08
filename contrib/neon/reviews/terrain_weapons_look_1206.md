# Terrain Gas, Ion Storms, Weapons, and Galaxy Rectangle: Visual Diagnosis and Design Directions (Dec 6, 2026)

Refs #3113. Report only (no game, tool, or asset edits).

- **Main commit read:** `27eb7e2deb2ee5a7a860d4e2112d9a348c419d5c`
- **Visual evidence inspected:**
  - Relay `pc-out-3068r1` (`960e196`, dead-star board beats `1_plan`, `3_fire`, `4_shield_hit`, `7_breakup` at c170 and c26, plus RTX 5080 1080p and 4K timing tables)
  - Relay `pc-out-neon2035gas5` (`8e85ff9`, `gas2035_nebula` and `gas2035_storm` calm/flash at c170 and c26, plus RTX 5080 `scene_gate.json` timings)
  - Relay `pc-out-opus1360storm2` (`cf9a8fe`, baked storm bolts `still_200_wide`, `still_200_close`, `afterrf_c170`/`c60`)
  - Relay `pc-out-sky2662` (`e43231f`, `p1_2048_crop_4k.png`, `sky14_ryan_c26_closeups.jpg`, and RTX 5080 sky timings)
  - Direct pixel inspection of `godot/world/sky/p1_galaxy_2048.png` and `godot/fx/atlases/storm/bolt_a.png`
  - Repo FX sheets `contrib/neon/reviews/effects_sweep_1124_pics/FX01_bolts_ballistic.jpg`, `FX02_bolts_energy_bio.jpg`, `FX03_beams_all_factions.jpg`, `FX04_muzzle_flashes.jpg`, `FX13_terrain_nebula_and_storms.jpg`
  - Ryan's Dec 6 20:53 UTC smoke playtest description (ion storm as cartoon white bolts over flat cyan haze, nebula as flat blue fog over the hex board, galaxy as a superimposed rectangle, weapons/lasers reading flat next to upgraded ships, Hollow Sun lighting, and deaths)

---

## Bottom Line: Four Picks (Lead With the Answer)

1. **Nebula pick: Direction N2 (Sculpted Volumetric Cloud Bank with Live Hollow Sun Rim-Light and Dark Dust Cores).** Keep RULEBOOK 10.9 rose hydrogen gas and R82b crisp hulls (no full-screen fog); replace the 2-card/hex Max airbrush wash with a live-sun-lit multi-lobe volumetric cloud bank (4 to 5 sculpted cards/hex + sharper 3D density contrast + dark self-occluding dust cores + warm amber/silver rim facing the live Hollow Sun + depth-clamped foreground wisps behind 3062's opt-in switch). Cost: ~0.45 to 0.70 ms 1080p / ~1.0 to 1.5 ms 4K on RTX 5080.
2. **Ion storm pick: Direction S2 (Turbulent Dark-Indigo Plasma Cell with Internal Current Filaments and Hull-Coupled Corona Arcs).** Retire the floating vertical white lightning clipart cards (`bolt_a/b/c.png`) completely; build dense dark slate-indigo storm clouds riven by continuous animated internal plasma filaments (cyan-teal core ridges and glowing magnetic current sheets) plus tight branching corona arcs that crawl along cloud folds and spark onto ships sitting inside the hexes, keeping WCAG comfort under 3 flashes/s. Cost: ~0.35 to 0.55 ms 1080p / ~0.8 to 1.2 ms 4K on RTX 5080.
3. **Beams, lasers, and turret fire pick: Direction W2 (Cohesive Core-Plus-Occluding-Sheath Overhaul Coupled to Turning Barrels, Live Lights, and PR 2461 Bakes).** Turn on and complete PR 2461's baked muzzle/impact/shield layers for all weapon families, upgrade `RIBBON` beams (`lance`, `ion`, `pulsar`, `needle`, `nlance`) to the `ECLIPSE_ARC` bar (saturated premul/occluding plasma sheath framing braided HDR cores so beams punch against the bright Hollow Sun disc), replace flat `bolt_streak` diamonds (`las`, `macro`, `auto`, `prism`, `junk`) with textured/layered core-plus-wake rounds, couple muzzle and impact lights/shimmer to the physical 3D turret barrels and struck plates via 3063's FX director, and saturate per-faction identities directly from `faction_looks.json`. Cost: ~0.25 to 0.45 ms 1080p / ~0.55 to 0.90 ms 4K on RTX 5080 (protected in 20-ship crowds by 3063's director).
4. **Galaxy rectangle fix (Immediate Bug Fix, Zero Trade-Off):** Fix all four compounding causes in `godot/world/sky/gen_sky_assets.py` and `godot/world/world_sky.gd`: restore full elliptical radial falloff to true zero before the texture border (remove the `0.55` zoom and rectangular `max(|frame_x|, |frame_y|)` box fade that leaves 98.63% of `p1_galaxy_2048.png` non-zero), remove the `pow(gs.rgb, 0.78)` edge-lifting gamma curve in `world_sky.gd:691` (which boosts faint box edges 2.8x to 4.1x into a visible glowing rectangle), replace the rectangular `min(inner.x, inner.y)` shader clip with an elliptical radial mask inside the cone, and tighten `GALAXY_WIDTH` from `15.6..17.6 deg` back to a natural distant angular scale (`5.0..7.5 deg`) with a perimeter-black regression test. Cost: ~0.00 ms delta (slightly faster).

---

## 1. Nebula

### 1.1 Why Nebula Reads Flat Today

Code audit of `godot/world/world_living.gd`, `godot/world/nebula_hulls.gd`, `godot/render/look.gd`, and inspection of `gas2035_nebula_c170_calm.png`, `gas2035_nebula_c26_calm.png`, and `pc-out-3068r1` (`1_plan__c170.png`, `3_fire__c170.png`):

1. **Max quality actually cuts billboard density to Low levels (`world_living.gd:805-807, 815`):** On Max (`volume = true`), `per` drops from `5` cards per hex down to **`2` cards per hex** (the same count as Low!) and `dens_k` is cut to `0.55`, relying on Godot's `FogVolume` to fill the gap.
2. **The `FogVolume` froxel grid is far too coarse to show cloud structure (`world_living.gd:87-89, 178-197`):** `apply_fog()` allocates a `128 x 128` froxel grid stretched across `volumetric_fog_length = max(250, camera_radius + 200)` (370+ world units at c170, nearly 6 units per depth slice) and samples low-frequency 128^3 noise at `WORLD_POSITION * 0.012` with `smoothstep(0.32, 0.68, n)`. The result is a featureless smooth airbrush wash with zero crisp folds or depth cues.
3. **Hardcoded static sun vector (`world_living.gd:878` and `look.gd:283-295`):** `GAS_SHADER` hardcodes `sun_v = Vector3(0.45, 0.70, 0.55)` and never updates to the board's live Hollow Sun or planet landmark direction (3062). `LookFogKey` (`look.gd:289`) also locks fog scattering to the old `sky_sun_direction()`. On a dead-star board where the blazing Hollow Sun sits right beside the fleet (`1_plan__c170.png`), the nebula ignores that light completely.
4. **Zero dark dust self-occlusion or forward-scatter rim:** `GAS_SHADER:423-433` computes one 1-tap finite difference (`n_macro - n2`) across soft low-frequency noise, and caps `ALPHA` at `0.36` near ships (`world_living.gd:440-441`) and `0.62` overall. There are no dense dark-rose/charcoal absorption cores carving negative space inside the gas, and no bright sunlit crest edges (Henyey-Greenstein / phase-rim scattering) facing the Hollow Sun.
5. **Hard silhouette cutout makes the cloud look like flat wallpaper behind ships (`world_living.gd:386`):** `if (dz > 0.000001 && opaque_world.y > -20.0) { discard; }` cuts a razor-sharp 1-pixel stencil around every hull (`gas2035_nebula_c26_calm.png`). Ships never read as sitting *inside* three-dimensional gas; they read as pasted on top of a flat pink sheet.
6. **Why Ryan's screenshot read as "flat blue fog":** Two things compound here. First, when a thin low-opacity nebula wash sits over a cool blue sky or near blue-cyan storm hexes (and `world.gd:1918` legacy `cloud_hexes` still carries old cool violet-blue `vec3(0.43, 0.20, 0.80)` if a non-living look ever fires), the desaturated pastel wash loses its rose identity. Second, `NEBULA_SHADOW` (`0.09, 0.015, 0.04`) and `NEBULA_LIT` (`0.50, 0.12, 0.20`) at `0.25..0.36` alpha over cool dark space blend into flat grey-mauve/blue haze instead of rich, layered, Hollow-Sun-lit rose hydrogen gas (RULEBOOK 10.9).

### 1.2 Three Directions for Nebula

All three directions keep **RULEBOOK 10.9** (rose hydrogen gas, clearly distinct from teal/cyan ion storms, no indigo-purple gradients), **RULEBOOK 10.4 / R82b** (hulls stay crisp inside gas; zero full-screen fog; optional thin foreground wisps stay strictly behind 3062's opt-in switch until Ryan approves the side-by-side sheet), and **hex terrain readability** (`hazard_edge` footprint + organic density drop outside the patch).

#### Direction N1: High-Contrast Multi-Strata Billow Upgrade (Minimal-Architecture Shader Lift)
- **Reference description:** Classic *Homeworld 2* dust banks upgraded to HDR: stacked translucent cloud shelves with deeper dark crimson-soot bellies, brighter sunward rims, and crisp mid-frequency wisps, keeping the current `FogVolume` + card architecture mostly intact.
- **What changes:** Restore Max card count from `2` to `4` per hex; pass live landmark `sun_v` + landmark light color from `world.gd` into `GAS_SHADER` and `FOG_SHADER`; add a 2-tap directional Beer-Lambert self-shadowing step (`exp(-tau_sun)`) plus a warm Hollow Sun rim term (`pow(1.0 - density, 2.0) * sun_lit * sun_col`); deepen `NEBULA_DARK` / `NEBULA_SHADOW` and lift high-frequency detail octave (`gas_cloud3` octave 4 active at c170 too, not only c26).
- **Pros:** Smallest code diff, preserves exact patch footprint and `nebula_wake.gd` integration cleanly, very low risk.
- **Cons:** Still relies on `128 x 128` froxels + overlapping flat billboards; at c26 the cards still look somewhat flat/layered when orbiting because each card is a flat quad with no baked volumetric normal or parallax depth.
- **Frame cost (RTX 5080):** +0.20 to 0.35 ms at 1080p, +0.45 to 0.70 ms at 4K (0 new draw calls; ~+2 cards/hex overdraw).

#### Direction N2 (NEON PICK): Sculpted Volumetric Cloud Bank with Live Hollow Sun Rim-Light and Dark Dust Cores
- **Reference description:** JWST Carina / Pillars of Creation emission fronts scaled down to tactical fleet pockets, crossed with *Everspace 2* and *Homeworld 3* gas pockets: dark, opaque-feeling dusty rose-charcoal cores nestled deep inside each hex patch, wrapped by billowing translucent hydrogen-rose gas tendrils whose sunward crests catch a fierce, warm **Hollow Sun amber-gold-to-rose rim glow**, while shadowed undersides fall into deep plum-soot void. At c170 the patch reads as a real 3D storm-bank of space gas with unmistakable peaks, valleys, and lit ridges; at c26 ships sit between dense dark lower billows below the keel and airy, sunlit wispy crests above and around them, with hulls staying razor-crisp (and optional depth-clamped thin wisps grazing the outer silhouette under 3062's `VS_GAS_WISPS` switch).
- **What to build:**
  1. **Restore real volumetric layering on Max (remove the R556 artificial cap):** Raise Max cards from `2` to `5` per hex (4 distinct depth strata: deep dark dust cushion below ship plane `y = -6..-1`, dense sculpted billow cores `y = -1..+5`, sunlit crest billows `y = +4..+11`, and wispy high canopy veil `y = +10..+18`) plus 2 hero dark-dust core cards per patch.
  2. **Authored 6D-lit / volumetric cloud texture kit + world-space 3D noise modulation (R492):** Bake a compact set of 3 seamless 512x512 Mantaflow/Blender volumetric cloud maps (`nebula_billow_a/b/c.png`, storing density, thickness, and 2-axis directional light-response derivatives, or RGB = 3D baked normal/light-axis + A = sharp turbulent billow alpha) and multiply/advect them with the existing world-space `gas_hash_lattice` 3D field so neighboring cards fuse seamlessly into one 3D mass while gaining genuine sculptural cauliflower ridges that pure 3-octave value noise cannot produce.
  3. **Live Hollow Sun + Planet volumetric lighting:** Pipe `world.gd`'s live landmark direction (`sun_dir` from Hollow Sun disc or sky sun) and landmark color (`vec3(1.0, 0.68, 0.40)` amber on dead-star boards, planet tint on planet boards) into `GAS_SHADER` and `FOG_SHADER` (replacing hardcoded `Vector3(0.45, 0.70, 0.55)` at `world_living.gd:878`). Evaluate a **dual-lobe Henyey-Greenstein phase function** (forward scatter silver/amber lining when looking toward the Hollow Sun + warm back-scatter rim on sun-facing cloud faces) plus a **3-step Beer-Lambert + powder-effect self-shadow march** (`(1.0 - exp(-d * 2.0)) * exp(-tau_sun)`) along `sun_v` inside the 3D lattice! That single math term creates real dark cloud bellies and glowing lit crests.
  4. **Dark dust cores + rose emission separation (RULEBOOK 10.9):** Split the nebula palette into two physical materials sharing one shader: (a) **cool-dark absorption dust** (`NEBULA_DUST = vec3(0.018, 0.006, 0.012)`) in the lower/interior pockets that genuinely darkens stars behind it (`ALPHA` up to `0.78` behind ships, never over hulls), and (b) **ionized hydrogen-rose emission ridges** (`NEBULA_LIT = vec3(0.55, 0.13, 0.22)` -> sunlit crest `mix(NEBULA_GLOW, landmark_col, 0.45)`) blooming softly along sun-facing edges.
  5. **Keep `FogVolume` subtle and crisp, never full-screen:** Lower `env.volumetric_fog_density` ambient floor to `0.0` (currently `0.0001`, which adds faint full-screen haze over 370 u!) so fog exists *strictly* inside patch `FogVolume` boxes, tighten `FOG_SHADER` density contrast (`smoothstep(0.42, 0.76, n)`), and align `LookFogKey` (`look.gd:289`) to the live landmark key direction.
  6. **Ships partly inside (R82b compliant):** Keep `opaque_world.y > -20.0` crisp-hull protection as default; keep 3062's `VS_GAS_WISPS` depth-clamped foreground wisp path (alpha <= 0.14 over hull edges only, strictly zero over ship weapons/wounds) and soften the depth contact around ships *behind* the hull (`-vv.z/vv.w + VERTEX.z`) so dense gas cradles the ship from below and behind without a harsh 1-pixel halo. Keep `// WAKE_SHIFT` and `// WAKE_THIN` markers intact so 3063's 2D wake texture carves clean glowing swirl corridors when ships move through the bank!
  7. **Legibility as a terrain hex:** Keep `board.gd` `hazard_edge` (`edge_neb` rose outer outline at 0.25 gain in `cine`, full hexes on `Z`) and tighten `GAS_FEATHER_END` slightly from `1.6` to `1.35` so the dense sculptural core clearly sits on the actual cover hexes while thin sunlit tendrils trail organically just past the boundary.
- **Pros:** Solves every single complaint (looks genuinely 3D at both c170 and c26, reacts dynamically to the Hollow Sun and weapon combat flashes, keeps ships crisp and hexes readable, reuses `nebula_wake.gd` and `combat_scatter`, zero new full-screen post passes).
- **Cons:** Needs one small Blender Mantaflow/volume texture bake (3 x 512x512 RGBA8 maps, ~3 MiB VRAM total) and careful tuning of the 3-step Beer-Lambert shadow so c26 stays rich without dimming the scene.
- **Frame cost (RTX 5080):** Baseline 20-ship nebula scene (`pc-out-neon2035gas5`) runs **5.58 ms GPU median / 5.71 ms GPU p99** at 1080p Max (well inside the 12.5 ms gate). N2 adds **~0.45 to 0.70 ms GPU at 1080p** and **~1.0 to 1.5 ms GPU at 4K**, +0 draw calls (still 1 MultiMesh per patch), ~3 MiB VRAM.

#### Direction N3: True Ray-Marched Local Volumetric Bounding Boxes (Per-Patch Raymarch Shader)
- **Reference description:** High-end cinematic space sim (*Star Citizen* planetary gas clouds / *Chorus* nebula pockets): each nebula patch renders as a single 3D convex/box proxy mesh that ray-marches a 16-to-24-step 3D density volume per screen pixel with analytic depth intersection against ships.
- **What changes:** Replace both `GAS_SHADER` billboards and `FogVolume` with one inverted-box ray-marched mesh per nebula patch, sampling a 128^3 curl-warped 3D density texture with 16-step primary march + 4-step sun-shadow march and true per-pixel depth termination at `depth_tex` (giving mathematically exact "ship partly inside" integration with zero billboard popping when orbiting).
- **Pros:** Zero billboard rotation artifacts when orbiting at c26; exact volumetric depth integration around ship hulls and asteroids; single unified shader (no FogVolume + card seam mismatch).
- **Cons:** Much higher fill-rate cost at 4K when a camera zooms into a multi-hex nebula (16+ 3D texture reads per pixel over 80% of 3840x2160 = ~2.5 to 4.5 ms 4K GPU), requires rewriting `nebula_wake.gd` injection and combat-light scatter integration, and needs blue-noise jitter + TAA/spatial denoise to avoid step-banding at c26 (which conflicts with crisp MSAA-2x space lines).
- **Frame cost (RTX 5080):** +1.2 to 2.0 ms at 1080p, **+2.8 to 4.5 ms at 4K** (risks crowding the 12.5 ms gate when stacked with 20 ships + SSR + DoF + shockwaves at 4K).

### 1.3 Nebula Pick, Files, and Owners
- **Pick:** **N2 (Sculpted Volumetric Cloud Bank with Live Hollow Sun Rim-Light and Dark Dust Cores).** Best visual leap per millisecond on both 1080p and 4K, 100% compatible with MSAA, R82b, 3062's landmark rig and wisp switch, and 3063's 2D wake field.
- **Files touched & current owners:**
  - `godot/world/world_living.gd`: **Owned by #3062 (PR 3089)** until merge, then **#3063 (PR 3085)** checks WAKE compatibility. Land N2 **after PR 3089 and PR 3085 merge**.
  - `godot/world/world.gd` (pass landmark `sun_dir` and `sun_col` to `_living`): **Owned by #3062 (PR 3089)**.
  - `godot/render/look.gd` (`apply_fog_key` alignment): **Owned by #3062 (PR 3089)**.
  - `godot/world/nebula_hulls.gd` (unchanged; verified R82b crisp-hull guard).
  - New baked texture generator + assets (unowned): `tools/blender/vfx/bake_nebula_billows.py` -> `godot/world/gas/nebula_billow_{a,b,c}.png` (3 x 512x512).
  - `godot/world/world.gd:1918` cleanup (fix legacy `cloud_hexes` fallback palette to rose if kept, so non-living fallback never leaks violet-blue).

---

## 2. Ion Storm

### 2.1 Why Ion Storm Reads as "Cartoon White Bolts Over Flat Cyan Haze"

Code audit of `godot/world/ion_storm.gd`, `godot/world/world_living.gd:448-517, 1076-1299`, `godot/render/line_style.gd:99-101`, and visual inspection of `bolt_a.png`, `FX13_terrain_nebula_and_storms.jpg`, `still_200_wide.png`, `still_200_close.png`, and `gas2035_storm_c170/c26_calm.png`:

1. **Floating vertical thunderstorm clipart (`world_living.gd:1103-1104, 1182-1190` + `bolt_a.png`):** `_bolts()` spawns 2 to 4 vertical camera-cylindrical billboard quads per storm patch spanning `y = 12..22` down to `y = 2..17` (hovering vertically in empty vacuum above the board like Earth cloud-to-ground lightning!). Inspecting `bolt_a.png` directly confirms a thick, rigid, zigzag lightning silhouette wrapped in a smooth Gaussian blur halo.
2. **Blown-out pure white core (`line_style.gd:99-101` + `BOLT_FLIP_SHADER:512-515`):** `LS_BOLT_CORE = Color(2.2, 2.1, 2.4)` drives the entire main stroke straight into AgX white clip, erasing internal channel variation and making every strike read as a solid cartoon white lightning icon.
3. **Only 3 static shapes, dead silent for 2.2 to 6.5 s (`world_living.gd:1292-1298`):** Bolts cycle deterministically through `a, b, c` (`0.56 s` life) and then vanish completely for 2.2 to 6.5 seconds.
4. **Featureless cyan soup between strikes (`ion_storm.gd:108-120`, `gas2035_storm_c170_calm.png`, `gas2035_storm_c26_calm.png`):** When no bolt is mid-flash, the storm hex is just low-contrast translucent teal-cyan noise (`vec3(0.032, 0.065, 0.11)` + soft `charge_lobe` blobs at `0.35` multiplier) with `per = 2` cards/hex on Max. There are no internal glowing plasma filaments, no dark brooding storm-core contrast, no magnetic flow shear, and no visible electrical coupling onto ships whose shields are actively being drained inside the storm!

### 2.2 Three Directions for Ion Storm

All three directions eliminate the cartoon white lightning bolts, preserve unmistakable **hazard hex readability** (electric cyan/indigo/amber-edge danger clearly distinct from rose nebula cover and blue move-range hexes), keep **WCAG 2.3.1 comfort** (`<= 3` general flashes/s via `fx.flash_at` booking, RULEBOOK 6.2), and keep **R82b crisp hulls**.

#### Direction S1: Continuous Ionized Plasma Cloud with Embedded Sheet-Lightning Pulses (Zero Discrete Bolts)
- **Reference description:** Real orbital photographs of lightning inside dense volcanic ash plumes and Jovian upper-atmosphere storms: you rarely see cartoon zigzag sticks; instead, deep dark blue-slate cloud banks glow from *within* as localized branching webs of teal-electric plasma brighten and travel along buried cloud fissures, with crisp cyan-silver micro-filaments pulsing deep inside the folds.
- **What changes:** Delete `_bolts()` vertical clipart cards completely; upgrade `ion_storm.gd` `CARDS` and `FOG` to carry a **2-layer ridged curl-filament field** (domain-warped `abs(noise * 2 - 1)` inverted ridges raised to a high power `pow(1.0 - abs(...), 10.0)`), animated slowly along sheared magnetic field lines, plus internal localized travelling discharge waves (using the existing `flashes[8]` uniform slots to light buried cloud strata from inside without drawing floating 2D bolt cards).
- **Pros:** Completely eliminates cartoon bolts; zero sudden full-field flash spikes (easiest WCAG compliance); silky smooth at c170 and c26.
- **Cons:** Risk of reading a little *too* passive/ambient at c170 compared to a shield-draining hazard hex; without any discrete sharp discharges, players might mistake it for a blue nebula at a quick glance.
- **Frame cost (RTX 5080):** +0.25 to 0.40 ms at 1080p, +0.55 to 0.85 ms at 4K (actually removes the bolt MeshInstance3D draws and saves 4 OmniLights when idle!).

#### Direction S2 (NEON PICK): Turbulent Dark-Indigo Plasma Cell with Internal Current Filaments and Hull-Coupled Corona Arcs
- **Reference description:** Real solar magnetic prominence plasma loops + high-altitude upper-atmosphere filamentary discharges (*sprite/filament* plasma physics, plus *Star Citizen* Pyro / *Freespace 2* radiation storm pockets):
  - **The cloud mass itself** is NOT flat cyan haze: it is a brooding, high-contrast **dark steel-slate / deep Prussian-indigo storm deck** (`vec3(0.008, 0.014, 0.028)` shadow troughs, denser than nebula in the lower deck) veined by **luminous braided plasma current sheets** (thin, irregular electric-cyan and glacier-blue filaments curling horizontally and diagonally *inside* the cloud strata, never straight lines and never neon-solid fills).
  - **Active discharges** replace the vertical Earth-style cartoon bolts with **3D curved magnetic plasma ribbons / coronal filaments** that arc *horizontally and obliquely between dense cloud knots* inside the storm height band (`y = -2..+12`) using the same multi-strand dark-sheath + razor-core shader craft that makes `ECLIPSE_ARC` (Doom) look AAA, with **variable sub-pixel filament thickness** (bright sapphire-cyan sheath + razor-thin ice-white core thread, never a fat white bar) and **drifting charged plasma motes** sheared along the current lines!
  - **Hazard coupling to ships (gameplay + visual unity):** Whenever a ship sits inside an ion storm hex (and specifically on `storm_drained` tick events, `world_living.gd:701`), fine branching **St. Elmo's fire / hull-crawling plasma corona arcs** briefly crawl across the ship's outer shield cage or hull ridges (reusing `fx_weapons._ion_crawl` surface-ray attachment so arcs stay anchored on the real 3D hull!), visually explaining *why* the storm drains shields.
- **What to build:**
  1. **Retire `bolt_a/b/c.png` vertical clipart cards (`world_living.gd:_bolts`, `BOLT_FLIP_SHADER`).** Replace them with a dedicated **`ION_FILAMENT` shader + curved 3D ribbon MultiMesh** (1 draw call per storm patch!) generating 6 to 10 gently sweeping, horizontally/obliquely arched plasma current filaments embedded *inside* the storm cloud strata (`y = -1..+11`), anchored between dense cloud sub-knots.
  2. **Upgrade `ION.CARDS` (`ion_storm.gd`) to a high-contrast 3-layer storm cloud:**
     - Raise Max storm cards from `2` to `4` per hex (matching N2's multi-strata depth, with a dark churning under-deck below ship height so ships pop crisply against dark slate-indigo rather than pale cyan fog).
     - Add **world-space ridged magnetic current veins** (`1.0 - abs(curl_noise)` sharpened selectively inside high-density pockets only) glowing in saturated electric teal-cyan (`vec3(0.06, 0.48, 0.78)` -> core `vec3(0.45, 0.88, 1.0)`), modulated by slow travelling Alfvén wave pulses along the patch's magnetic axis.
     - Wire live **Hollow Sun rim-light** (`sun_v`, `sun_col`) into `ion_storm.gd:100` (replacing hardcoded `vec3(0.24, 0.38, 0.28)`), adding a subtle cool-vs-warm rim kiss on the storm tops so the storm sits in the same physical space as the Hollow Sun and ships!
  3. **Upgrade discharges from "cartoon white stick" to "plasma filament cascade":**
     - Each discharge wave ripples across 2 to 3 linked internal filaments over `0.45 to 0.75 s` (smoothly swelling along the magnetic field line rather than snapping on in 1 frame): an occluding deep-electric-blue plasma sheath (`vec3(0.015, 0.08, 0.22)`) framing **2 to 3 braided razor-thin filaments** (`1.0 to 1.8 px` at 1080p, `core` peak `1.35` linear ice-cyan `vec3(0.65, 0.94, 1.0)` instead of `2.2` flat white, so AgX preserves saturated electric blue-cyan edges instead of clipping to solid white!).
     - Keep `fx.flash_at` booking + `flashes[8]` internal cloud scatter + `OmniLight3D` hull bounce (tinted electric cyan `Color(0.35, 0.78, 1.0)`) so nearby ships and rocks catch brief blue-cyan rim glints when a filament surges.
  4. **Add drifting charged ion motes + `storm_drained` hull corona:** 1 instanced `MultiMeshInstance3D` of tiny sheared electric-cyan spark motes drifting along the magnetic shear lines inside storm hexes (gives instant "active hazard" kinetic read even between filament surges), plus a 0.35 s surface-anchored `ion_crawl` corona arc on ships hit by `storm_drained` (keeping R82b crisp hulls).
  5. **Keep hex hazard legibility:** Pair the dark-indigo + electric-cyan plasma interior with `board.gd`'s existing warm-amber `edge_storm` (`Color(1.0, 0.88, 0.45, 0.7)`) hazard perimeter, creating unmistakable warm-gold boundary vs electric-cyan storm vs rose nebula separation.
- **Pros:** Completely kills the "cartoon bolt + flat cyan haze" look; looks cohesive with Doom (`ECLIPSE_ARC`), upgraded ships, and Hollow Sun lighting; visually teaches the shield-drain hazard mechanic; strictly stays inside WCAG 3-flashes/s comfort.
- **Cons:** Touches `ion_storm.gd`, `world_living.gd:_bolts`, and one small hook to `fx_weapons._ion_crawl` for `storm_drained`; needs a Blender/procedural filament flow texture (`512x512`, ~0.5 MiB) for organic micro-branching per R492.
- **Frame cost (RTX 5080):** Baseline 20-ship storm scene (`pc-out-neon2035gas5`) runs **2.63 ms GPU median / 2.83 ms GPU p99** at 1080p Max (enormous headroom!). S2 adds **~0.35 to 0.55 ms GPU at 1080p** and **~0.80 to 1.20 ms GPU at 4K**, +1 batched MultiMesh draw call per storm patch (net fewer draws than individual bolt MeshInstance3D nodes!), ~1 MiB VRAM.

#### Direction S3: Authored Blender 3D Volumetric Plasma Flipbook Shells (Hero Animated Storm Cells)
- **Reference description:** High-budget VFX studio volumetric plasma simulations (Houdini/Blender embergen-style swirling electric plasma clouds with embedded volumetric arc paths baked into high-res 6-channel flipbooks per storm cell).
- **What changes:** Bake 16-frame 2048x2048 Blender fluid+electric-arc flipbooks (`storm_cell_{a,b}_color/flow/arc.png`) and place 2 overlapping counter-rotating volumetric storm-cell billboards per hex with flow-map temporal interpolation (like `DEATH_FLIPBOOK`).
- **Pros:** Maximum still-frame organic filament complexity from offline Cycles rendering; directly satisfies R492 authored-bake preference.
- **Cons:** Repeating flipbook loops across multi-hex storm patches are noticeable when panning across a 10-hex storm (`terrain.storm: 23` in `scene_gate.json`!); cannot dynamically warp seamlessly across arbitrary patch footprints like world-space 3D noise; heavy VRAM (~24 to 48 MiB for multi-channel 2K atlases) and long PC bake iteration cycles.
- **Frame cost (RTX 5080):** +0.50 to 0.80 ms at 1080p, +1.1 to 1.8 ms at 4K, +24 to 48 MiB VRAM.

### 2.3 Ion Storm Pick, Files, and Owners
- **Pick:** **S2 (Turbulent Dark-Indigo Plasma Cell with Internal Current Filaments and Hull-Coupled Corona Arcs).** Eliminates cartoon bolts, scales seamlessly across 1-hex to 23-hex storm patches with zero tiling repetition, visually couples to shield drain on ships, and runs well under 1.2 ms even at 4K.
- **Files touched & current owners:**
  - `godot/world/ion_storm.gd`: **Owned by #3062 (PR 3089)** until merge. Land S2 **after PR 3089 merges**.
  - `godot/world/world_living.gd` (`_bolts`, `_process`, `_queue_storm_tick`): **Owned by #3062 (PR 3089)** until merge, then **#3063 (PR 3085)**.
  - `godot/render/line_style.gd` (`bolt_core`, `bolt_skirt`, `bolt_corona` HDR values tuned down from white clip to saturated electric-cyan core/sheath): **Owned by #3067 (PR 3084)** until merge.
  - `godot/fx/fx_weapons.gd` (optional read-only call to `_ion_crawl` on `storm_drained`, or keep storm-side corona decoupled via a clean helper so `fx_weapons.gd` stays uncontested).
  - New small flow/filament map (unowned): `tools/blender/vfx/bake_ion_filaments.py` -> `godot/world/gas/ion_filament_flow.png` (512x512).

---

## 3. Beams, Lasers, and Turret Fire

### 3.1 Why Beams, Lasers, and Turret Fire Read Flat Today

Code audit of `godot/fx/fx_weapons.gd`, `godot/fx/fx_shaders.gd`, `godot/render/weapon_layer_masks.gd`, `godot/fx/fx_layers.gd`, `godot/fx/layers/muzzle.gd`, `godot/fx/layers/impact.gd`, `godot/fx/layers/body.gd`, `godot/fx/faction_looks.json`, and visual inspection of `pc-out-3068r1` (`3_fire__c26.png`, `3_fire__c170.png`, `4_shield_hit__c26.png`) and `FX01` through `FX04`:

1. **PR 2461 layered weapons are OFF in the live game AND skipped beams, lasers, and projectile bodies (`fx_layers.gd:60-64`, `contrib/opus/experiments/layer_weapons/NOTES.md:9-19, 75`):**
   - `VS_LAYER_SPLIT` defaults to empty `""`, so players see **zero** of PR 2461's baked `muzzle`, `impact`, and `shield` layers!
   - Even when `VS_LAYER_SPLIT=all` is flipped on, `body` and `trail` were held back for PR 2357 (`body.gd` only handles the Glasswright `star` torpedo), and `las`, `auto`, `prism`, `plasma`, `needle`, `ion`, `pulsar`, `nlance` were explicitly deferred to later waves!
2. **All non-Doom beams are single-layer additive strips bleached 84% white (`fx_shaders.gd:RIBBON:1330, 1438-1497`, `FX03_beams_all_factions.jpg`):**
   - `lance`, `ion`, `pulsar`, and `needle` use `render_mode blend_add` with `hot = mix(vec3(0.96, 0.97, 1.0), tint, 0.16)` and weak sheath weights (`0.13..0.26`). Under AgX + HDR bloom (`glow_hdr_threshold = 0.8`), additive beams over the bright Hollow Sun disc (`3_fire__c170.png`) have **zero dark/saturated contrast** and wash into pale cream/white uniform tubes. Compare `FX03` panels 1-4 (`lance`, `ion`, `pulsar`, `needle`) against panel 6 (`doom`, `ECLIPSE_ARC`): Doom looks dramatically more three-dimensional and lethal because `ECLIPSE_ARC` uses `blend_mix` with an **occluding saturated sheath** (`eclipse_sheath`) framing **3 independent twisting filaments**, lateral micro-forks, and shed motes!
3. **Turret fire and lasers (`las`, `macro`, `auto`, `junk`, `scatter`, `prism`) are flat 2D analytic diamonds (`weapon_layer_masks.gd:5-23`, `fx_shaders.gd:STREAK:1118-1123`, `3_fire__c26.png`, `FX01`, `FX02`):**
   - Look directly at `3_fire__c26.png`: the Vigil's broadside fires a tiny flat pale beige diamond (`bolt_streak`) with a faint puff of beige smoke beside a richly detailed dark-iron hull and gleaming Hollow Sun disc.
   - `bolt_streak` (`STREAK` kinds `9..12`) draws a single 2D tapered polygon with `hot = mix(vCol, vec3(peak), 0.84)` and `sheath * 0.16`: zero volumetric trail, zero turbulent wake, zero plasma/tracer flicker, and flat monochrome color. `plasma` and `plasma_cannon` (`bolt_sprite`) are blurry ovals (`FX02`).
4. **Weak muzzle and impact coupling (`fx_weapons.gd:627-635, 927-958, 1227-1265`, `FX04_muzzle_flashes.jpg`, `4_shield_hit__c26.png`):**
   - Beam ends (`_beam_ends`, `fx_weapons.gd:927-958`) still draw the old procedural `SPRITE` kind 13 (flat radial Gaussian + 4-point star cross) at both muzzle and target!
   - Turret fire (`las`, `auto`, `prism`, `plasma_cannon`) uses a flat expanding circle `muzzle_sheath` (`profile 34`/`35`) and weak/brief lights (`fx.light` energy 5.5 to 7.8 decaying exponentially in 0.16 to 0.22 s), so firing guns barely light up the new 3D stepped barrels, casemate lips, and forged iron strakes right next to the muzzle (`3_fire__c26.png`)!
   - On `4_shield_hit__c26.png`, the impact flash blows out into a huge solid flat white disc obscuring the shield cage contact instead of a sharp layered burst with faction rim sparks and refraction/ripple coupling.
5. **Heat distortion along beams is virtually invisible (`fx_weapons.gd:869-875`, `fx_shaders.gd:DISTORT:3854`):**
   - `_beam_lenses` places only 3 to 5 circular distortion quads along the entire beam with `S = 0.13`, giving `off = noise * 0.00156` (~1.7 px max shift at 1080p), completely lost at c170 and barely visible at c26. Turret cannons (`macro`, `plasma`, `las`) get zero muzzle heat shimmer.
6. **Per-faction color identity is muted in flight:** `faction_looks.json` already defines distinct, rich linear palettes for all 6 factions, but `RIBBON` (84% white core) and `STREAK` (84% white core) crush those hues toward generic white-gold or white-cyan under AgX.

### 3.2 Per-Faction Weapon Identity Map (`faction_looks.json`, All 6 Factions)

Every direction below must read its colors strictly from `godot/fx/faction_looks.json` (never hardcoded in shaders):

| Faction | `faction_looks.json` Keys | Core + Sheath Look | Muzzle & Impact Coupling |
|---|---|---|---|
| **Sunward Crusade (`voidsworn`)** | `weapon [1.0, 0.55, 0.2]`, `accent [0.8, 0.9, 1.0]`, `damage_glow [1.0, 0.5, 0.14]` | Seared white-gold filament core inside a dense burnt-amber/crimson furnace plasma sheath; macro shells carry glowing ember-slag wakes; Oath lance reads as a molten solar furnace beam with frost-white capacitor collar glint. | Heavy dark-soot + two-stage amber flame tongue down broadside lips; sustained warm ember bounce light across adjacent forged iron strakes; cooling slag droplets and glowing wound scar on target. |
| **Meridian Directorate (`hegemony`)** | `weapon [0.55, 0.82, 1.0]`, `damage_glow [0.62, 0.82, 1.0]` | Surgical steel-cyan plasma sheath with razor blue-white core; ion beams carry tight crawling electric helices and ionized air-gap crackle; autocannons fire disciplined crisp blue-white tracer bursts. | Clean zero-soot ionized aperture flare (`soot_weight: 0.0`), cool steel-blue specular flash on pale grey armor, brief blue static crawl across struck plates. |
| **Ashfall Hullbreakers (`corsair`)** | `weapon [0.95, 0.22, 0.1]`, `accent [1.0, 0.1, 0.05]`, `engine_extra: "soot"` | Dirty slag-red/orange core wrapped in thick turbulent charcoal-soot smoke sheaths (`soot_weight: 1.25`); junk/scatter tracers wobble irregularly with sparks shedding off the tail; rockets trail heavy grimy plumes. | Violent sooty muzzle belch lighting rusty hull plates deep furnace-red; ragged sparks and hot metal slag chunks on impact. |
| **The Chorus (`chorus`)** | `weapon [0.72, 0.88, 0.18]`, `damage_glow [0.66, 0.92, 0.16]` | Wet, translucent bioluminescent bile-green plasma globules and pulsing organic spore wakes (`soot_weight: 0.0`), zero mechanical sparks; Acid Thorns stay on built bone-thorn geometry (`fx_acid_thorn.gd`). | Pulsing wet aperture spray from flank sacs; glossy bile splash and sizzling corrosive fume on target hull. |
| **The Glasswrights (`ithar`)** | `weapon [0.92, 0.96, 1.0]`, `shield_edge: "rainbow"`, `crystal_glow` amber/green/violet | Pure stored white-pearl starlight core framed by crisp **chromatic rainbow prismatic dispersion edges** (cyan/violet/amber spectral split along beam facets and needle/prism shards); pulsar rings stay sharp faceted hexagons (`RING_HARMONIC`). | Crystalline lens-bloom flash inside rolled-flute barrels (no smoke, no flame); prismatic star-glint scatter and bright white-crystal flare on impact. |
| **Eclipse (`deathless`)** | `weapon [0.72, 0.55, 1.0]`, `weapon_core [0.5, 0.2, 1.0]`, `weapon_sheath [0.035, 0.008, 0.075]`, `accent [1.0, 0.84, 0.5]` | Benchmark already set by `ECLIPSE_ARC` (Doom) and `NULL_LANCE`: occluding violet-black void sheath framing deep-violet braided cores and rare white-gold corona glints; Gauss null-slug keeps its long ionizing violet wake. | Stepped violet capacitor coil cascade along breech rails; zero smoke, cold violet-black distortion snap on impact. |

### 3.3 Three Directions for Beams, Lasers, and Turret Fire

#### Direction W1: Shader-Only Beam & Bolt Polish + Switch On PR 2461 Wave 1
- **Reference description:** Rapid cohesion pass lifting `RIBBON` and `STREAK` in place while turning on the already-built PR 2461 baked `muzzle`, `impact`, and `shield` layers by default.
- **What changes:** Flip PR 2461 `muzzle`, `impact`, `shield` on by default (after PC timing sign-off); raise sheath saturation in `RIBBON` (`hot` mix `0.40` tint instead of `0.16`, sheath gain `2.2x`) and `STREAK`; add a thin elongated heat-distortion strip along beams (`S = 0.28`, aligned to beam axis instead of 3 round circles); boost muzzle light duration (`0.22 -> 0.35 s`) so broadside plates catch firing flashes.
- **Pros:** Fastest to ship (zero new Blender bakes); immediately removes the "un-upgraded" look on macro, lance, gauss, torp, rockets via PR 2461.
- **Cons:** Beams (`lance`, `ion`, `pulsar`, `needle`) still use pure `blend_add`, so they still bleach out against the bright Hollow Sun disc; `las`, `auto`, `prism`, `plasma` still have no authored wake/trail or upgraded body; beam ends still show the old 4-point star `SPRITE` kind 13.
- **Frame cost (RTX 5080):** +0.10 to 0.20 ms at 1080p, +0.25 to 0.40 ms at 4K.

#### Direction W2 (NEON PICK): Cohesive Core-Plus-Occluding-Sheath Overhaul Coupled to Turning Barrels, Live Lights, and PR 2461 Bakes
- **Reference description:** Bring *every* beam, laser, and turret weapon up to the exact visual standard of Voidsworn's own `ECLIPSE_ARC` (Doom), *The Expanse* warship PDC/railgun/broadside fire (where every muzzle flash lights up the ship's own dark hull plates and turret housings), and *Homeworld* / *Freespace 2* capital beams (where a heavy lance visually carves across space with a blazing core, a dense colored plasma envelope, visible refractive heat shimmer, an intense sustained emitter flare, and violent slag/vapor blowback at the impact point).
- **What to build (cohesive with PR 2461 and 3063's FX Director):**
  1. **Switch on PR 2461 Wave 1 (`muzzle`, `impact`, `shield`) AND extend it to `las`, `auto`, `prism`, `plasma`, `ion`, `pulsar`, `needle`:**
     - Retire the `VS_LAYER_SPLIT` off-by-default gate for `muzzle`, `impact`, and `shield` once the PC timing check passes, and add the missing light-weapon muzzle/impact recipes (`lw_muzzle_las`, `lw_muzzle_prism`, `lw_impact_las`) through `fx/layers/book.gd` sized by the one weight table (`fx/weapon_weight.gd`, R493).
  2. **Upgrade ALL beams (`lance`, `ion`, `pulsar`, `needle`, `nlance`) from flat `blend_add` strips to premultiplied Core + Occluding Plasma Sheath (`blend_premul_alpha`):**
     - Move `RIBBON` layered beams onto the `null_lance_code()` (`blend_premul_alpha`) path with a per-faction **saturated dark-tinted outer plasma envelope** (`sheath_alpha = 0.38..0.65`, tinted from `faction_looks.json` `weapon` darkened `0.18x`, or `weapon_sheath` for Eclipse, or iridescent pearl-prism glass tint for Glasswrights). Because the sheath partially occludes what lies behind it, a Sunward amber lance or Meridian cyan ion beam stays vivid and razor-readable **even directly in front of the blazing Hollow Sun accretion disc**!
     - Inside that sheath, draw **multi-strand turbulent filaments** (like `ECLIPSE_ARC`, tailored per weapon: `lance` = blazing narrow furnace core + 2 swirling ember convection ribbons + trailing heat flecks; `ion` = crisp cyan-white spine + 2 aggressive erratic plasma arcs snapping outside the sheath; `pulsar` = luminous glass-white shaft + chromatic prism edge split + travelling faceted `RING_HARMONIC` pulses; `needle` = razor-thin high-intensity laser filament with crisp rainbow diffraction fringes and a travelling specular glint).
     - Replace the flat 4-point star `SPRITE` kind 13 at `_beam_ends` (`fx_weapons.gd:927-958`) with PR 2461's baked emitter pop/core (`lw_muzzle_pop` + `lw_muzzle_core_lance`) at the muzzle and a directional surface-coupled **ablation flare + molten spray / prismatic bloom** at the target contact!
  3. **Upgrade `las`, `macro`, `auto`, `junk`, `scatter`, `prism`, `plasma` bodies & wakes (finish PR 2461 `body` + `trail`):**
     - Replace `weapon_layer_masks.gd:bolt_streak()`'s flat diamond polygon with a **3-zone volumetric bolt shader** backed by a tiled Blender-baked flow/plasma streak texture (`godot/fx/textures/beam_flow.png` upgraded to 4-channel RGBA: R = razor hot core, G = turbulent plasma sheath, B = tapered ionizing wake/smoke tail, A = micro-spark breakup):
       - **`las` (laser turrets):** Long, high-velocity, crisp faction-colored bolt with a blazing narrow core (40% tint, 60% white, never 84% bleached), saturated colored plasma sheath, and a brief 0.12 s **ionized persistence after-streak** trailing back toward the barrel so volleys read as crisp sci-fi laser fire at c170 instead of tiny blunt pills (`FX02`).
       - **`macro` / `auto` / `junk` / `scatter` (ballistic turrets & broadsides):** Hot incendiary shell tip + turbulent orange/crimson tracer tail + subtle dark smoke ribbon behind heavy macro shells (`w >= 3`) and Corsair junk/scatter rounds (turning `3_fire__c26.png`'s lonely pale diamond into a real naval warship broadside!).
       - **`prism` (Glasswright shards):** Faceted diamond-bright crystal head with crisp cyan/violet chromatic dispersion wings and sparkling prism wake (zero smoke!).
       - **`plasma` / `plasma_cannon` (R46 light blue):** Swirling double-layer molten cyan-blue plasma orb with a turbulent trailing heat-tail and trailing molten droplets (no more blurry smooth oval!).
  4. **Real Axis-Aligned Beam & Muzzle Heat Distortion:**
     - Replace `_beam_lenses`'s 3 tiny round `DISTORT` circles with **1 single beam-aligned distortion ribbon** (drawn in the `DISTORT` pass along the beam axis, `width = 1.8x` sheath width, scrolling anisotropic heat-wave noise `S = 0.28..0.38`, `fx_calm` disables it per comfort rules) plus a short `0.18 s` **muzzle heat-bloom shimmer** on heavy `macro`, `lance`, and `plasma` barrels. Cost: 1 draw per active beam, huge tactile read at c26 and c60!
  5. **Tight Muzzle & Impact Coupling through 3063's FX Director (`fx_director.gd`):**
     - **Muzzle-to-hull light bounce:** Every active volley's key shot allocates 1 to 2 firing muzzle lights via `fx.light()` (with `3063`'s 4x key-shot priority boost!), positioned `1.0..1.5 u` *outside* the turned turret barrel along `mn + dir * 0.4`, energy `6.5..9.5` (under WCAG flash cap or booked for heavy lances), `reach = 18..26 u`, lasting `0.28..0.45 s` (with a warm barrel-cooling tail), so the firing ship's own forged iron armor, turret mantlet, and neighboring gun deck visibly flash in the weapon's `faction_looks.json` color!
     - **Impact-to-hull / shield coupling:** Scale down the over-bright solid white contact blob seen in `4_shield_hit__c26.png` (`_shield_impact` core opacity/gain tuned so the struck shield cage's faction hex/ripple pattern and PR 2461 forked crackle arcs remain sharp right through the impact!), couple beam impacts with sustained directional ablation sparks + glowing slag/scorch crawl (`_beam_burn` + PR 2461 `draw_attached` wound glow), and let `fx_director.gd` thin background volleys beyond 140 u or > 6 concurrent volleys (`40%` sparks/flipbooks, skip background `DISTORT` ribbons, drop non-key muzzle lights) while keeping the active attacker and target at 100% fidelity!
- **Pros:** Closes the exact gap Ryan spotted between upgraded ships/deaths and flat weapons; brings all 6 factions up to Doom (`ECLIPSE_ARC`) quality; builds directly on PR 2461 (`book.gd`, `weapon_weight.gd`, baked atlases) and 3063 (`fx_director.gd`); zero full-screen cost.
- **Cons:** Medium multi-file effort across `fx_shaders.gd`, `fx_weapons.gd`, `fx/layers/`, and 1 to 2 small Blender texture bakes; requires checking existing weapon tests (`weapon_layers`, `layered_beam`, `hit_recipe`, `flash_area`, `fx_kind_registry`).
- **Frame cost (RTX 5080):**
  - Solo duel (Vigil vs Prism, `pc-out-3068r1`): **+0.15 to 0.28 ms at 1080p**, **+0.35 to 0.55 ms at 4K** (+1 beam-distortion ribbon draw per active beam; muzzle/impact pieces reuse pooled flipbooks/batches; 1 to 2 extra light slots on key shot).
  - 20-ship heavy crowd (`pc-out-3068r1` 6+ concurrent volleys): protected by 3063's `fx_director.gd` (background beams drop distortion ribbons and extra muzzle lights, background flipbooks thin to 40%), capping total crowd delta to **+0.25 to 0.45 ms at 1080p** and **+0.55 to 0.90 ms at 4K**.

#### Direction W3: True 3D Volumetric Mesh Beams + Mesh Projectile Bolts + Ray-Marched Beam Tubes
- **Reference description:** *EVE Online* / *Star Wars: Squadrons* 3D cylindrical/tapered layered mesh beams (nested inner core cylinder + rotating outer plasma shell meshes + 3D volumetric muzzle cone meshes) and actual 3D glowing bolt meshes for lasers/plasma.
- **What changes:** Replace camera-facing `RIBBON` quads with 3-shell nested 3D cylinder meshes per beam and instanced 3D elongated capsule meshes for `las`/`plasma`/`macro` tracers, each using Fresnel edge falloff and scrolling 3D noise.
- **Pros:** Looks completely volumetric even when looking almost straight down a beam's axis (zero ribbon twist artifact when camera aligns with beam vector).
- **Cons:** Triples vertex/overdraw count per beam; nested transparent cylinders cause alpha-sorting glitches in Forward+ when beams cross each other or cross nebula gas; breaks `fx_pool.gd`'s unified `RIBBON` and `STREAK` GPU particle buffers and breaks ~12 existing FX checks; minimal visual advantage over W2's `ECLIPSE_ARC`-style multi-filament billboard at Voidsworn's 45-degree tactical camera pitch (where beams are almost always viewed near-broadside!).
- **Frame cost (RTX 5080):** +0.60 to 1.10 ms at 1080p, +1.4 to 2.4 ms at 4K, plus high engineering/regression cost.

### 3.4 Weapons Pick, Files, and Owners
- **Pick:** **W2 (Cohesive Core-Plus-Occluding-Sheath Overhaul Coupled to Turning Barrels, Live Lights, and PR 2461 Bakes).** Matches `ECLIPSE_ARC` and upgraded ships at both c170 and c26, leverages PR 2461 and 3063 cleanly, preserves all pooled rendering architecture, and stays under 0.9 ms even at 4K.
- **Files touched & current owners:**
  - `godot/fx/fx_weapons.gd`: **Touched by #3063 (PR 3085, 5 lines)**. Land W2 **after PR 3085 merges**.
  - `godot/fx/fx.gd` (hook beam distortion and muzzle light priority into `fx_director`): **Owned by #3063 (PR 3085)**. Land after PR 3085.
  - `godot/fx/fx_shaders.gd` (`RIBBON`, `STREAK`, `DISTORT`), `godot/render/weapon_layer_masks.gd`, `godot/fx/fx_layers.gd`, `godot/fx/layers/{muzzle,impact,body,trail,shield}.gd`: **Currently unowned** (PR 2461 is already merged!).
  - `godot/fx/fx_ship.gd` (shield hit contact flash balance so `4_shield_hit__c26` doesn't clip solid white): **Owned by #3061 (PR 3091)**. Coordinate or land after PR 3091.
  - `godot/fx/faction_looks.json` (read-only; optionally add `weapon_sheath` per faction if needed, keeping existing fields intact).
  - Assets (unowned): upgrade `godot/fx/textures/beam_flow.png` + bake light-weapon atlases (`lw_muzzle_las`, `lw_muzzle_prism`, `lw_impact_las`) via `tools/blender/vfx/bake_weapons.py`.

---

## 4. Galaxy Rectangle (Forensic Root Cause and Exact Worker Fix)

### 4.1 Exact Root Cause (Verified in Code and Pixels)

Ryan's screenshot showed the P1 spiral galaxy reading as a **superimposed rectangle** over the sky. Direct pixel measurement of `godot/world/sky/p1_galaxy_2048.png` plus line-by-line inspection of `godot/world/sky/gen_sky_assets.py` and `godot/world/world_sky.gd` pinpoints **four compounding bugs** that physically draw a luminous rectangle around the galaxy:

1. **Bug 1: `gen_sky_assets.py:105` zooms 1.82x into the galaxy so its halo and arms slam straight into the texture edges (`98.63%` of the PNG is non-zero RGB!).**
   - `x, y = frame_x * 0.55, frame_y * 0.55` compresses the coordinate domain so `halo_soft = exp(-r_bulge / 0.32) * 0.035` and `disc_cont` are still bright all the way out to the rectangular border.
   - Measured directly on `godot/world/sky/p1_galaxy_2048.png`:
     - Top/bottom at `y = 76` (just inside the `0.85` fade line): sRGB `[46..56]/255` (`0.040` linear)!
     - Left/right at `x = 153` (`-0.85` fade line): sRGB `[104..111]/255` (`0.133..0.153` linear)!
     - Mid-top `y = 40` (4% from edge): sRGB `[29, 28, 28]/255` (`0.012` linear)!
     - Even near the corners `(76, 153)`: sRGB `[40, 41, 42]/255` (`0.022` linear)!
2. **Bug 2: `gen_sky_assets.py:159-160` chops that bright halo off with a straight axis-aligned BOX mask:**
   - `frame_edge = np.maximum(np.abs(frame_x), np.abs(frame_y))`
   - `plate_fade = 1.0 - smoothstep(0.85, 1.0, frame_edge)`
   - Because the halo is still at `0.02..0.15` linear when it hits `frame_edge = 0.85`, `max(|frame_x|, |frame_y|)` fades a uniform glowing rectangular slab to zero along four straight horizontal and vertical borders!
3. **Bug 3: `world_sky.gd:691` applies `pow(gs.rgb, vec3(0.78)) * gal_gain` (`1.38`), amplifying the faint rectangular edge by 2.8x to 4.1x!**
   - Raising a small linear value to a power `< 1.0` massively expands dark tails:
     - Top/bottom edge (`0.040` linear) becomes **`0.111` linear (~37% sRGB!)**
     - Left/right edge (`0.153` linear) becomes **`0.319` linear (~60% sRGB!)**
     - Corners `(76, 153)` (`0.022` linear) become **`0.073` linear (~30% sRGB!)**
     - Even `y = 28` (right at the shader's `border = 0.055` cutoff!) is lifted to **`0.032` linear (~20% sRGB!)** against a deep-space sky sitting at `0.004..0.010` linear!
   - Then `world_sky.gd:778-780` tints all low-luminance pixels (`gal_col.r < 0.12`) by `gas_tint` and **adds (`+`)** them directly onto the dark sky, stamping a bright grey-lavender rectangular postcard straight over the stars!
4. **Bug 4: Rectangular UV clip (`world_sky.gd:686-687`), outward rim UV warp (`world_sky.gd:679`), and oversized angular width (`world_sky.gd:918-919`):**
   - `border = fray * smoothstep(0.0, 0.055, min(inner.x, inner.y))` clips along the same straight rectangle, while `guv += vec2(...) * (0.14 * rim)` pushes sampled UVs up against the `0..1` `repeat_disable` clamp edge.
   - `GALAXY_WIDTH_MIN_DEG = 15.6` to `GALAXY_WIDTH_MAX_DEG = 17.6` makes the P1 plate **nearly 40% of the vertical FOV wide** (4x to 5x larger than the `2.5..3.5 deg` design target in `sky_fidelity_1202.md`!), blowing up that straight rectangular border across a huge swath of the battle sky! (Also note: `p1_galaxy_2048.png`'s alpha channel stores dust-only opacity `alpha_dust`, which is 0 over 53.4% of non-zero RGB pixels; `p1_galaxy_2048.png.import` correctly has `fix_alpha_border=false`, so the culprit is NOT alpha premult or import border bleed, it is 100% the box-cropped halo + `pow(..., 0.78)` lift + rectangular `border` clip!)

### 4.2 Exact Fix to Hand a Worker

Hand this exact 5-step patch to an Opus worker (or Codex if PC-side sky sheet capture is bundled):

1. **Fix `godot/world/sky/gen_sky_assets.py` (`build_p1_galaxy`) and regenerate `p1_galaxy_{2048,1024,512}.png`:**
   - Pull the framing scale at line 105 from `0.55` back to **`0.82`** (so the entire spiral plus its soft outer halo finishes naturally well inside the inscribed ellipse of the 2:1 box!).
   - Replace the rectangular `frame_edge = np.maximum(np.abs(frame_x), np.abs(frame_y))` at lines 159-160 with a **strictly elliptical radial envelope** in normalized box space:
     ```python
     r_box = np.sqrt(frame_x * frame_x + frame_y * frame_y)
     radial_fade = (1.0 - smoothstep(0.55, 0.94, r_box)) ** 2
     ```
     Apply `radial_fade` to `halo_soft`, `disc_cont`, `arms_density`, `tau_dust`, and final `master` (guaranteeing exact `0.0` RGB and `0.0` alpha everywhere `r_box >= 0.94`, including 100% of all four borders and corners, with a smooth C1 quadratic tail into deep space!).
   - Add an assertion at the end of `build_p1_galaxy` verifying that the outer 4% border ring of `img_2048`, `img_1024`, and `img_512` has `max(RGBA) == 0`.
2. **Fix `godot/world/world_sky.gd:670-693` (galaxy sampling & curve):**
   - **Remove `pow(max(gs.rgb, vec3(0.0)), vec3(0.78))`** at line 691! Keep linear RGB directly (`gal_col = gs.rgb * gal_gain * radial_mask * (1.0 - 0.50 * gal_dust)`), optionally applying a slight **core-only** analytic lift (`1.0 + 0.45 * smoothstep(0.25, 0.95, max(gs.r, max(gs.g, gs.b)))`) so the warm ivory bulge gleams softly without EVER lifting faint outer halo values!
   - Replace the rectangular `min(inner.x, inner.y)` border clip at lines 686-687 with a **smooth elliptical radial mask** `float r_ell = length((guv - 0.5) * 2.0); float radial_mask = 1.0 - smoothstep(0.68, 0.96, r_ell);` (and remove or sharply reduce the `0.14` outward rim UV warp at line 679 to `<= 0.025`, scaled by `radial_mask`, so UVs can never warp onto the `repeat_disable` edge!).
   - Remove the `gal_col.r < 0.12` additive `gas_tint` floor lift at lines 777-780 (only tint where `max(gal_col) > 0.002`, fading smoothly to `0.0` with `gal_col` so dark space around the galaxy stays pure sky).
3. **Recalibrate angular scale (`godot/world/world_sky.gd:918-919`):**
   - Check whether Ryan wants P1 dramatic (`7.0..9.5 deg`) or classic distant (`4.5..6.5 deg`), down from the current oversized `15.6..17.6 deg` (`GALAXY_WIDTH_MIN_DEG` / `GALAXY_WIDTH_MAX_DEG`). Update `gal_cos_cone` to tightly enclose the inscribed ellipse (`1.02 * gal_half_w`), never clipping inside the visible arms.
4. **Add a regression check (`godot/world/test/`):**
   - Verify on `p1_galaxy_2048.png`, `p1_galaxy_1024.png`, and `p1_galaxy_512.png` that every pixel within 3% of any texture edge has `RGBA == (0, 0, 0, 0)`, and verify in `world_sky.gd` that no `pow(..., < 1.0)` lifts `gs.rgb` and no rectangular `min(inner.x, inner.y)` clip remains.
- **Files touched & owners:**
  - `godot/world/sky/gen_sky_assets.py` and `godot/world/sky/p1_galaxy_{2048,1024,512}.png`: **Unowned** (can land immediately!).
  - `godot/world/world_sky.gd`: **Currently owned by #3062 (PR 3089)**. Land the 15-line `world_sky.gd` fix immediately after PR 3089 merges (or fold it into a quick follow-up PR right on top of 3089).
- **Frame cost (RTX 5080):** **~0.00 ms delta** (net slightly faster: drops one per-pixel `pow()` and shrinks the `gal_cos_cone` active pixel area by ~60% to 75%!).

---

## 5. Ownership, Overlap Map, and Build Sequence

Cross-checked against live open PRs (`#3089` / issue 3062, `#3085` / issue 3063, `#3091` / issue 3061, `#3084` / issue 3067, `#3083` / issue 3064, `#3087` / issue 3068) and the Dec 6 overlap rules:

| Topic | Files Touched by Build | Current Live Owner (Open PR) | Safe Merge / Build Order | Estimated RTX 5080 Delta (1080p / 4K) |
|---|---|---|---|---|
| **4. Galaxy Rectangle** | `godot/world/sky/gen_sky_assets.py`, `godot/world/sky/p1_galaxy_*.png`, `godot/world/world_sky.gd` | Assets unowned; `world_sky.gd` owned by **#3062 (PR 3089)** | **1st (Quickest Win):** Bake clean P1 PNGs now; land `world_sky.gd` fix immediately after PR 3089 merges. | ~0.00 ms / ~-0.02 ms |
| **1. Nebula (Pick N2)** | `godot/world/world_living.gd`, `godot/world/world.gd`, `godot/render/look.gd`, new `godot/world/gas/nebula_billow_*.png` | `world_living.gd`, `world.gd`, `look.gd` owned by **#3062 (PR 3089)**; `nebula_wake.gd` owned by **#3063 (PR 3085)** | **2nd:** Land after **PR 3089** and **PR 3085** merge. Keep `WAKE_SHIFT`/`WAKE_THIN` markers and `VS_GAS_WISPS` switch intact. | +0.45..0.70 ms / +1.0..1.5 ms |
| **2. Ion Storm (Pick S2)** | `godot/world/ion_storm.gd`, `godot/world/world_living.gd`, `godot/render/line_style.gd`, new `godot/world/gas/ion_filament_flow.png` | `ion_storm.gd` and `world_living.gd` owned by **#3062 (PR 3089)**; `line_style.gd` owned by **#3067 (PR 3084)** | **3rd (or paired with N2):** Land after **PR 3089** and **PR 3084** merge. Can share one clean terrain-gas branch with N2 once 3062/3063/3067 land. | +0.35..0.55 ms / +0.80..1.20 ms |
| **3. Weapons (Pick W2)** | `godot/fx/fx_shaders.gd`, `godot/render/weapon_layer_masks.gd`, `godot/fx/fx_weapons.gd`, `godot/fx/fx.gd`, `godot/fx/fx_layers.gd`, `godot/fx/layers/*.gd`, `godot/fx/fx_ship.gd`, new/updated weapon textures & bakes | `fx.gd` and `fx_weapons.gd` owned by **#3063 (PR 3085)**; `fx_ship.gd` owned by **#3061 (PR 3091)** | **4th (Independent of 3062):** Land after **PR 3085** and **PR 3091** merge. Keeps 3063's `fx_director.gd` thinning and R492/R493 weight scale. | +0.25..0.45 ms / +0.55..0.90 ms (crowd-protected by 3063) |

**Combined frame-gate check (RULEBOOK 3.9, 12.5 ms gate, R556 no artificial caps):**
- Even in the worst case where nebula (N2), ion storm (S2), and heavy multi-volley weapons (W2) are all on screen at once, total combined GPU delta is **~1.05 to 1.70 ms at 1080p** and **~2.35 to 3.60 ms at 4K**.
- Note on current `pc-out-3068r1` 20-ship timing: the current 20-ship control spikes (`warm_p99 = 19.99 ms` at 1080p, `25.9 ms` at 4K) are driven by unbatched 20-ship draw/CPU spikes that **#3063 (PR 3085)** and **#3055 (PR 3079)** are actively fixing; steady-state RTX 5080 GPU median on the nebula (`5.58 ms`) and storm (`2.63 ms`) `scene_gate` maps has ample headroom for all four picks without imposing any artificial particle or triangle caps (R556). Every build PR must still attach a solo RTX 5080 1080p + 4K timing run before switch-on.

---

## 6. Exact New Captures Needed to Settle the Picks (For the PC Queue)

All four picks are well-grounded from code and existing relays (`pc-out-3068r1`, `pc-out-neon2035gas5`, `pc-out-opus1360storm2`, `pc-out-sky2662`), so the Board can start the galaxy fix immediately and prepare the Codex/Opus concept sheet for Ryan. To lock final tuning and confirm no unseen regressions on the upgraded Hollow Sun board, queue these exact PC captures (do not block this report on them):

1. **Nebula & Ion Storm on the Upgraded Hollow Sun Board (with 3062 Lighting + Wisps Toggle):**
   - **Scene:** `godot/world/gas_2035_capture.tscn` (plus `godot/bench/look_moments_3062_gas.json` from PR 3089) on a **dead-star (Hollow Sun) board** AND a **cool-sky planet board** (`planet 1` or `planet 7` ice/gas giant, to verify zero blue-fog wash on rose nebula).
   - **Hexes:** One 4-hex rose nebula patch + one 4-hex ion storm patch in frame together (with Vigil `V16_37` inside nebula and Prism `I15_11` inside ion storm, plus one ship outside gas for contrast).
   - **Cameras:** `c170` (fov 45, battle default), `c60`, and `c26` (full-size 1920x1080 + 1:1 close crops per R556).
   - **Modes:** `VS_GAS_WISPS=0` (R82b crisp default) vs `VS_GAS_WISPS=1` (3062 wisps test), plus ion storm idle vs mid-discharge + `storm_drained` tick frame.
2. **Weapons Comparison on the Dead-Star Slice (Current Off vs PR 2461 `VS_LAYER_SPLIT=all`):**
   - **Scene / rows:** `godot/bench/look_moments_layer_weapons.json` (`lw_macro_muzzle`, `lw_macro_wide`, `lw_lance_muzzle`, `lw_lance_wide`, `lw_gauss_muzzle`, `lw_torp_wide`) PLUS new slice rows on `godot/bench/slice_vigil_prism.tscn` firing **all beam and turret looks** against the bright Hollow Sun disc:
     - Sunward `V16_37`: `lance` (Oath), `macro` (Sear broadside), `las` (turret)
     - Glasswright `I15_11`: `pulsar`, `needle`, `prism`
     - Meridian cruiser: `ion`, `auto`, `plasma_cannon`
     - Ashfall cruiser: `junk`, `scatter`, `rockets`
     - Eclipse cruiser: `nlance`, `doom`, `gauss` (reference benchmark)
     - Chorus cruiser: `bioplasma`, `tendril`
   - **Cameras:** `c170` (mid-beam / mid-volley over the Hollow Sun disc) and `c26` (tight on the firing 3D turret barrel and on the target shield/hull contact).
   - **Modes:** `VS_LAYER_SPLIT=""` (today) side-by-side with `VS_LAYER_SPLIT=all` (PR 2461 baked layers), to show Ryan the exact gap W2 closes on beams and turrets.
3. **Galaxy Rectangle Before/After Verification:**
   - **Scene:** `godot/world/sky_sheet_shots.gd` P1 companion view on a dark `deep` sector sky AND a `deadstar` sky, with `star_floor=0.0` (ST-B default).
   - **Cameras:** `c170` battle framing (showing P1 in the upper margin at default battle FOV 45) + `4K (3840x2160)` 1:1 close crop around P1 + an `x8` contrast-boosted verification crop (proving zero rectangular edge discontinuity at any contrast stretch).
