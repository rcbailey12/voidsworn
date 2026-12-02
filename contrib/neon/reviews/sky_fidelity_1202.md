# Battle Sky Fidelity Review (Issue #2647, R516 / R517)

- **Main commit read:** `fc55036322143503ff04f4f6ba60fbd14c77f870` (`R517: sky pick P1 + ST-B, hero quality bar (#2646)`)
- **Design reviewed:** `contrib/codex/plans/sky_r512_design_1201.md` (including Quality bar), r3/r2 sheets in `docs/shots/issue-2535-codex/`, live sky/planet/gas/podium/map code on `main`, FINDINGS R512 and R517.
- **Pick & bar:** Ryan picked **P1 spiral galaxy + ST-B stars** with a **very high hero quality bar** for the Hollow Sun (stages 1 to 3) and P1 galaxy, while keeping ships, tactical lines and combat FX in the lead (`PROGRAM.md`, RULEBOOK 3.14, 10.11, 12.5 ms gate at 1080p/4K in RULEBOOK 3.9).

## Verdict & Ranked Upgrades (Ordered by What Ryan Will Notice Most)

**Core finding:** The r3 Hollow Sun and P1 galaxy look basic for architectural reasons, not just because r3 was a flat concept sheet. The current design's **1024 x 512 RGBA8 Sun plates** and **512 x 256 RGBA8 galaxy plate** cannot hold 4K close-ups under Forward+ AgX + HDR bloom (`look.gd:368-391`), and the live star shader hardcodes `px` to 1080p (`world_sky.gd:434`), doubling every star's width at 4K into fuzzy blobs. Fixing those three root causes plus a small set of cohesion cleanups brings the whole battle sky up to Ship Look V2 and Planets V2 quality inside ~0.15 to 0.30 ms at 4K.

| Rank | Upgrade (What Ryan Notices) | Technique | Runtime & VRAM Cost |
|---:|---|---|---|
| 1 | **Hollow Sun (HS1 to HS3): infinite-sharpness 4K hero black hole, continuous lensed arches, razor HDR photon ring, Doppler shear & real background star lensing** | **Cone-culled Schwarzschild geodesic sky-shader layer** inside `world_sky.gd` (`dot(d, hs_dir) > hs_cos_cone`) + one **512 x 512 seamless plasma-filament noise texture** (replaces all three 1024 x 512 RGBA8 plates). Analytic fallback on Low/Compatibility. | +0 draws, +0 lights, **~0.08 to 0.20 ms 4K GPU** (~1% of pixels inside HS3 cone), **~0.33 MiB VRAM** (saves 3 to 64 MiB vs plates). |
| 2 | **ST-B Stars: razor 4K pinpoints (kill 4K snow-blobs), true black dust rifts, wider magnitude spread & crisp 45-degree diffraction spikes** | Bind live viewport `px` on resize (fixes `ANGULAR_PIXEL_1080` bloat at 4K), set `star_floor = 0.0` (RULEBOOK 10.11), steepen magnitude power curve, enrich B-to-M star temperatures, draw **analytic 45-degree spikes** on only the ~8 to 12 hero stars (drops 64 x 64 star texture), add ultra-faint band-only unresolved star dust. | +0 draws, **~0.03 to 0.06 ms 4K GPU**, **0 MiB VRAM**. |
| 3 | **P1 Spiral Galaxy: resolved Hubble-grade inclined spiral with warm core, dark dust lanes cutting the bulge & crisp blue OB knots (not a 512 x 256 grey-purple smudge)** | Author **4096 x 2048 master**, export **2048 x 1024** runtime plate (BC7 or lossless RGBA8) with emission RGB + dust-extinction alpha (`T_gal`) composited behind sky gas `T`, plus analytic shader core HDR boost (~0.9 to 1.2 linear). Author 2 morphology plates (1 bound per fight) for run variety. | +0 draws, **~0.02 ms 4K GPU**, **~2.7 MiB VRAM (BC7)** or **~11.2 MiB (uncompressed RGBA8)** for the active plate. |
| 4 | **Baked sky nebula, banding & 6 old `lamp` blobs: clean dark deep-space canvas** | Land #1502 first; add missing `render_mode use_debanding;` to `world_sky.gd` `SKY`; add `OCT_ROT` octave rotation to `BAKE_BODY` `fbm3n`/`ridge3` (matching `world_planet.gd` and `world_living.gd`); lower bake saturation push from `1.45` to `1.15-1.25` with deeper voids; tighten the 6 `lamp` halos to match the ST-B PSF. | +0 draws, **~0 ms runtime delta** (bake-time only, one-time cache roll with #1502). |
| 5 | **Sightline & sparkle cohesion: clear rock/wisp clutter off Sun & galaxy, stop foreground dust from competing with ST-B spikes** | Add `_on_sky_landmark()` exclusion in `world.gd:fields()` and `wisps()` (mirrors `_on_planet()`); darken far deep-field rock albedo so distant rocks do not pop as pale triangles (`sky-picks-2535_r3_planet.png`); remove 4-point `cross_glint` from `DUST_SHADER` (`world.gd:1565`) so diffraction crosses belong exclusively to hero stars. | +0 draws, **<= 0 ms GPU** (slightly less overdraw), **0 MiB VRAM**. |
| 6 | **Backdrop planet finish & dead-star/map consistency** | Add 1-tap sunward cloud self-shading (`BOARD_SURFACE:495-499`), subtle warm Rayleigh terminator strip, and a tiny Stage 2-3 Hollow Sun warm rim kiss on `PL.SPHERE` (`world_planet.gd:869`). Hide or distinguish the distant Hollow Sun on dead-star boards (avoids two black holes in one frame). Keep Ship Look V2 fleet lighting untouched (R421). | +0 draws, **~0.02 ms 4K GPU** (planet pixels only), **0 MiB VRAM**. |

---

## 1. Concrete Upgrades for the Hollow Sun (Stages 1 to 3)

### Why the design's 1024 x 512 RGBA8 plates cannot meet the R517 bar
1. **8-bit SDR breaks AgX + HDR bloom (`look.gd:368-391`).** Battles run AgX (`tonemap_agx_white = 12.0`) with `glow_hdr_threshold = 0.8`. On a real black hole, the photon ring and approaching inner ISCO limb sit at **3.0 to 5.5 linear**, while the cooler outer ember disc sits at **0.15 to 0.65 linear** (below bloom threshold). An RGBA8 sRGB plate scaled by one scalar gain (`0.45 / 0.70 / 1.00`) either never triggers clean bloom on the photon ring, or if scaled up to ~3.0x blows out the entire outer disc into orange bloom soup while exposing 8-bit quantization steps in dark outer tails.
2. **Sub-texel photon ring at 4K.** At 45-degree vertical FOV, 4K gives 45.5 px/deg at screen centre and **~60 to 70 px/deg in the 16:9 open margins** where placement puts the Sun (rectilinear `sec^2(theta)` magnification at 30 to 35 degrees off-axis). At Stage 3 (6.5 degrees disc width, ~10 to 12 degrees including outer glow padding), the Sun spans **~370 to 440 px disc width** (~500 to 650 px with halo) in the margin. A razor photon ring (~1% of shadow radius, matching `world_shaders.gd:284`) is only **1.5 to 2.5 screen pixels wide**. In a 1024 x 512 plate (where the shadow is ~180 to 200 texels across), that photon ring is ~1 texel wide: bilinear filtering blurs it at 4K and mipmaps erase it at Stage 1 and Stage 2.
3. **Analytic polar arcs vs continuous gravitational lensing.** Even the live campaign-map shader (`map3d_shaders.gd:783-826`, `BH_LENSED`) approximates the lensed rear disc with a polar ring band (`across = abs(sin(ang))`), which can read as an orange halo around a circle rather than one continuous warped sheet peeling up over the top and curling underneath the shadow. Static plates also cannot gravitationally bend the actual background stars behind the black hole.

### Recommended Technique: Cone-Culled Schwarzschild Geodesic Sky-Shader Layer + 512 x 512 Filament Map
Draw the Hollow Sun inside `world_sky.gd` `SKY` behind a tight dot-product cone reject (`if (dot(d, hs_dir) > hs_cos_cone)`). Over 97.5% to 99.6% of sky pixels skip the block in 1 instruction (and ships, planets and rocks already early-Z reject sky pixels in Forward+). Inside the cone:

1. **Gravitational Lensing (Continuous Primary + Secondary Arches + Star Bending):**
   - Transform `d` into the Hollow Sun's orthonormal tangent basis (tilted by `~12 to 18 degrees` to the line of sight, matching the podium/campaign silhouette so both upper and lower arches read clearly).
   - March a **16 to 24 step Verlet / leapfrog geodesic** in dimensionless Schwarzschild units (`r_s = 1.0`, starting at `r_cam ~ 25 r_s`, acceleration `a = -1.5 * h2 * pos / pow(r2, 2.5)` where `h2 = dot(cross(pos, dir), cross(pos, dir))` is constant along the ray).
   - Whenever the ray crosses the tilted disc plane (`y_prev * y_curr <= 0.0`), linearly refine the exact crossing radius `r_hit` and azimuth `phi_hit`, accumulate front-to-back disc emission + optical absorption (`transmittance`), and continue marching (so rays that skim the far side hit the disc multiple times, producing the **primary upper arch** and **thinner secondary lower arch** seamlessly connected to the equatorial wings with zero join seam).
   - If the ray hits the event horizon (`r < 1.05`), set `bg_trans = 0.0` (jet-black shadow, zero star leakage). Otherwise, exit with the **deflected ray direction `d_deflected`** and feed `d_deflected` straight into `neb_tex` and `star_layer()`! Background ST-B stars near the Einstein ring automatically curve into realistic micro-arcs and faint secondary images.
   - **Low / Compatibility fallback:** Skip the march loop and evaluate an analytic 2-crossing approximation (flat equatorial plane intersection + bent polar rear-disc mapping + analytic photon ring) at ~1/4 the ALU cost.
2. **Photon Ring (Razor-Sharp at Every Resolution and Stage):**
   - Track minimum ray distance `r_min` along the march (or impact parameter `b` relative to critical `b_crit = 2.598 r_s`).
   - Add an analytic, viewport-`px`-antialiased primary photon ring tightly hugging `b_crit` (`width = max(1.25 * px_live, 0.012 * shadow_ang)`), peaking at **3.5 to 5.2 linear** on the approaching side and **1.8 to 2.6** on the receding side, plus a delicate inner halo (`width ~ 0.06 * shadow_ang`, peak `0.35 to 0.55` linear). Because the peak is 1.5 to 2 px wide, AgX + glow levels 1 to 3 give it a jewel-sharp crisp glow without flooding nearby space.
3. **Disc Detail, Volumetric Thickness & Motion:**
   - At each disc plane crossing, sample **one 512 x 512 seamless polar/curl plasma texture** (2 channels: sheared bright filaments + dark absorption lanes, mipmapped) at two logarithmic spiral scales (`(phi * k + log(r) * twist, r_norm)`), plus radial blackbody temperature ramp (searing white-gold inner ISCO edge -> rich burnt amber mid-disc -> deep dark crimson-ember outer wisps).
   - Add **dark filament absorption lanes** (like `world_shaders.gd:110`) and **edge-on optical thickening** (`1.0 + 0.5 * grazing^2`) so the disc reads as a thick turbulent plasma slab rather than a flat decal.
   - **Motion (important Godot 4 cubemap warning):** Slow Keplerian differential shear (`phi += t * omega / pow(r, 1.5)`) looks awesome on Stage 3, **but** reading `TIME` or global `scene_t` inside a Godot `sky()` shader can cause `Sky` (`PROCESS_MODE_INCREMENTAL` in `world.gd:557`) to continuously re-bake the 256x256 radiance cubemap every 7 frames. Benchmark steady-state 4K GPU time with and without `scene_t` in `sky()` during look-dev:
     - If cubemap refresh costs `< 0.10 ms` at 4K: keep ultra-slow calm shear (1 full outer turn every ~90 to 120s, frozen on Low / Reduce Motion).
     - If cubemap refresh costs `>= 0.10 ms`: keep the distant battle-sky Hollow Sun **static** in `sky()` (at interstellar distance, a static razor-sharp black hole is completely natural and avoids paying cubemap overhead every frame).
4. **Relativistic Doppler Beaming & Redshift:**
   - Compute `dop = dot(tangent_vel, view_dir)` at the exact crossing point (both on the direct equatorial disc AND on the lensed upper/lower arches, which automatically inherit the same left-right asymmetry).
   - Apply art-clamped relativistic beaming (`gain_dop = pow(clamp(1.0 + 0.55 * dop, 0.35, 1.75), 2.4)`) paired with a blackbody colour shift: approaching limb shifts hotter toward **ivory / faint blue-white-gold** (`vec3(1.0, 0.96, 0.90)` to `vec3(0.92, 0.96, 1.08)` at the hottest ISCO edge); receding limb dims to **deep smoked ember / rust-crimson** (`vec3(0.75, 0.22, 0.06)`). Keep the blue shift restrained so the Hollow Sun stays unmistakably on Voidsworn's warm ember brand.
5. **Bloom & Glare Discipline (Ships Must Still Win):**
   - Keep `look.gd`'s global glow settings untouched (`glow_hdr_threshold = 0.8`, levels `[0, 0.6, 1.0, 0.6, 0.25, 0, 0]`).
   - Budget Hollow Sun linear luminance strictly by zone:
     - Shadow core: `0.000` (pure black).
     - Outer turbulent disc (60% of area): `0.10 to 0.55` linear (zero bloom, crisp filaments).
     - Mid disc & receding limb: `0.45 to 0.95` linear (warm, barely touching glow).
     - Approaching inner ISCO limb: `1.8 to 3.0` linear (selective tight warm bloom on one side only).
     - Razor photon ring (1.5 to 2 px): `3.5 to 5.2` linear (tiny pixel footprint -> crisp luminous edge, zero screen wash).
   - Add a very subtle, wide, sub-threshold atmospheric corona (`0.03 to 0.08` linear, smoothly falling to `0.0` well inside the cone radius) so the Sun melts into deep space with zero hard edge and zero banding (protected by `use_debanding`).

### Stage-by-Stage Progression (Not Just Scaling a Sticker)

| Stage | Angular Disc Width (45 deg FOV) | Visual Progression Ryan Sees |
|---|---:|---|
| **SKY-HS1 (Sector 1, Far)** | 1.5 deg (~68 px at 4K centre / ~90 px margin) | **Ominous distant black eye.** Tight outer disc (`r_out = 2.6 r_s`, cooler dim ember `0.30` peak), razor pale-gold photon ring (`2.2` linear) with a pinpoint Doppler glint on the approaching side so it unmistakably reads as a black hole, not a star. Minimal star lensing. Quiet and distant. |
| **SKY-HS2 (Sector 2, Closer)** | 3.5 deg (~160 px at 4K centre / ~210 px margin) | **Looming approach.** Wider, hotter disc (`r_out = 3.4 r_s`), resolved spiral filament shear, unmistakable Doppler bright-vs-dim limb contrast, clear primary upper lensed arch curving over the shadow, faint secondary lower arc starting to resolve, subtle star bending visible around the Einstein ring. |
| **SKY-HS3 (Sector 3, Near)** | 6.5 deg (~296 px at 4K centre / ~400 px margin) | **Hero centerpiece of the open sky.** Deep ink-black shadow, blazing 1.5 to 2 px photon ring, sweeping multi-layered turbulent disc (`r_out = 4.2 r_s`) with fine bright plasma threads and dark absorption lanes, BOTH upper and lower lensed arches cleanly resolved with continuous Doppler asymmetry, visible gravitational lensing of nearby ST-B stars, restrained localized bloom on the photon ring and approaching ISCO limb. |

### Alternative Considered (HDR Baked Plates + Shader Overlay)
If the build team ever prefers offline ray-traced plates (e.g. from a Python/Cycles Kerr raytracer) instead of a live geodesic march: **do not use 1024 x 512 RGBA8.** Plates must be at least **2048 x 1024 in HDR (`RGBA16F` / `.exr` or `BC6H` + linear alpha)** AND still paired with an analytic sky-shader pass for the sub-pixel photon ring and background star deflection. Cost: ~0.03 ms 4K GPU, but **16 to 64 MiB VRAM** for 3 stages and slower visual iteration. **Pick:** the cone-culled geodesic sky-shader layer wins on sharpness, VRAM, lensing of real stars, and fast look-dev tuning.

---

## 2. Concrete Upgrades for the P1 Spiral Galaxy & ST-B Stars (and 4K Plate Math)

### Are 512 x 256 and 1024 x 512 Plates Enough at 4K? **No.**

Exact pixel math at Godot's `45.0`-degree vertical FOV (`camera_rig.gd:111`, 4K = `3840 x 2160`):
- Centre scale: `2160 / (2 * tan(22.5 deg)) = 2607.3 px/rad` = **45.5 px/deg**.
- Margin scale (where `sky_r512_design_1201.md:39` places both landmarks, ~28 to 35 degrees off-axis in 16:9): rectilinear perspective stretches radial angular scale by `sec^2(theta) = 1.30x to 1.50x`, yielding **~59 to 68 px/deg**.
- **P1 Galaxy at 512 x 256:** A 2.5 to 3.5 degree spiral plus its soft outer halo (~4.5 to 5.5 degrees total plate span to avoid UV edge clipping) covers **~200 to 340 screen pixels wide** at 4K in the margin. On a 512 x 256 plate, the active spiral arms occupy only ~340 x 170 texels (barely ~1.0 to 1.4 texels per screen pixel horizontally and **~170 texels vertically** across the entire tilted spiral + dust lanes). Fine 1 to 2 px dark dust filaments and OB star knots completely blur into the monochrome smudge seen on r3. Note that `sky_r512_design_1201.md:56` already asks for a `>= 2048 px` master while line 66 still leaves the runtime export at `512 x 256`; the export table must be updated to match the Quality bar.
- **Hollow Sun at 1024 x 512:** Covered in Section 1: fails on 8-bit SDR dynamic range under AgX and smears the ~1.5 px photon ring into sub-texel blur at 4K.

### Concrete Upgrades for P1 Spiral Galaxy
1. **Resolution & Format:**
   - Author a **4096 x 2048 high-precision (16-bit/float) master**, export a **2048 x 1024** runtime plate (`~1.0` to `2.0` texels per 4K pixel even in a 4K close crop, with a verified clean mip chain down to 1080p).
   - Because Ryan picked **only P1** (dropping P2 and P3), VRAM for one 2048 x 1024 plate is only **~2.7 MiB in BC7** (check smooth outer halo at x12 contrast first; if BC7 introduces dark halo blocks, keep **lossless RGBA8 at ~11.2 MiB** with pre-quantization dithering).
2. **Four-Zone Astrophysical Colour & Detail (Kill the Grey-Purple Smudge):**
   - **Warm golden-ivory central bulge + crisp nucleus:** Old population stars (`~4200K` warm cream-gold), tight unresolved core lifted analytically in the sky shader (`col *= 1.0 + 0.65 * pow(core_mask, 2.0)`) to **~0.85 to 1.15 linear** so the very centre kisses AgX glow softly without ever blooming into a blob.
   - **Crisp dark branching dust lanes:** High-contrast dark brown-black absorption filaments winding along the inner concave edges of the spiral arms and slicing sharply across the lower edge of the warm bulge (this single cue creates instant 3D tilt and photographic realism).
   - **Cool sapphire / steel-blue outer arms with discrete pinpoint OB star knots:** Avoid smooth airbrushed arcs; resolve fine clumpy filaments and tiny 1 to 3 px bright blue-white star clusters beaded along the arm ridges.
   - **Sparse, restrained warm coral-rose H-II knots:** Tiny star-forming knots tucked along dust lane edges (very subtle, never neon magenta or purple, harmonizing quietly with Voidsworn's rose nebula palette).
3. **Depth Integration & Dust Extinction (Stop It Reading as a Floating Sticker):**
   - Pack **dust/core optical opacity** cleanly in alpha (premultiplied or emission RGB + absorption alpha `T_gal`), and mask background stars behind the galaxy's dense bulge and dark dust lanes so background stars do not shine right through dark galactic dust!
   - Composite P1 **behind** the baked sky gas transmittance `T` (`world_sky.gd:491`), so foreground sector dust naturally softens and dims parts of the galaxy rather than P1 floating pasted on top of the sky.
   - Keep P1 strictly **dimmer and lower-contrast than the Hollow Sun** (outer arms `0.06 to 0.22` linear, bulge peak `~0.9 to 1.15` linear) so the eye always reads: Ships/FX -> Hollow Sun -> P1 Galaxy -> Stars.
4. **Run Variety, Parallax & Motion:**
   - **Two hero P1 plates (optional, high value):** Since only P1 ships across every battle in a 3-sector run, authoring **two distinct spiral morphologies** (e.g. `P1a` grand-design ~50-degree inclined spiral like M81/NGC 4414; `P1b` sleeker ~70-degree tilted dusty spiral like M31/NGC 253) and varying roll, scale (`2.2 to 3.6 deg`) and subtle warm/cool tint per battle seed prevents players from noticing the same rotated stamp every fight. Only 1 plate is loaded per battle (~2.7 MiB BC7).
   - **Zero rotation and zero fake near-parallax:** A distant galaxy must stay locked at infinity in `sky()` with zero spin. Depth comes from real foreground layers (mid-distance wisps, rocks, planets, on-board gas) sliding across it as the camera orbits.

### Concrete Upgrades for ST-B Stars
1. **Fix 4K Star Bloat (`world_sky.gd:434, 469`) - Biggest Instant Win:**
   - Today `px` is hardcoded to `ANGULAR_PIXEL_1080 = 0.00072722`. At 4K (2160p), `sig = px * (0.65 + 0.9 * m)` draws faint stars ~4 to 5 px wide and bright stars ~9 to 10 px wide, which is why `sky-stars-2535_r3.png` looks soft and blobby.
   - **Fix:** Update `px` from the active viewport height and camera FOV (`2.0 * tan(deg_to_rad(fov * 0.5)) / max(viewport_h, 720.0)`) on build and viewport resize. Set the star PSF to a **tight optical Airy core** (`sig_core = px_live * (0.42 + 0.22 * m)`) plus a faint halo (`sig_halo = px_live * (1.4 + 2.2 * m)`) weighted only on bright stars (`m^2`). At 4K, faint stars snap back to crisp 1 to 1.5 px optical pinpoints while bright hero stars stand out through brightness and clean bloom, never fat blurry circles.
2. **Enforce `star_floor = 0.0` (RULEBOOK 10.11):**
   - `world.gd:534` and `world_sky.gd:427` still default `star_floor = 0.15`. Dropping the battle default to `0.0` (keeping `VS_STAR_FLOOR` override) lets dark dust lanes in the sky bake carve true black rifts through the starfield.
3. **Steeper Magnitude Curve & Grounded Spectral Colours (`world_sky.gd:448-470`):**
   - Keep the ~400 visible pinpoints per 45-degree frame budget (RULEBOOK 10.11), but steepen the magnitude exponent (`pow(..., 4.2)` instead of `3.0`) and widen linear output: ~80% subtle pinpoints (`0.04 to 0.22` linear), ~17% crisp mid-stars (`0.25 to 0.75`), and only **~8 to 12 hero stars per frame** (`1.5 to 4.2` linear) that cross `glow_hdr_threshold = 0.8`.
   - Broaden `temp_col()` across realistic B/A/F/G/K/M star tints (crisp ice-blue `vec3(0.62, 0.78, 1.0)`, clean pure white `vec3(0.98, 0.98, 1.0)`, warm solar gold `vec3(1.0, 0.88, 0.66)`, rare deep K/M amber `vec3(1.0, 0.58, 0.34)`), keeping colours believable and never neon.
4. **Analytic 45-Degree Diffraction Spikes for ST-B (Drop the 64 x 64 Texture):**
   - Instead of sampling a 64 x 64 mask inside the 8-neighbor cell loop (`sky_r512_design_1201.md:59`), compute **analytic 4-point spikes** strictly on Layer 1 (`scale = 120.0`) cells that clear the hero brightness cutoff (`m > 0.55`) and fall inside the local angular radius (`ang < 24.0 * px_live`):
     - Project the cell offset onto a consistent camera/sky tangent basis rotated **45 degrees** (diagonal X spikes never look like UI crosshairs or horizontal/vertical scanline artifacts!).
     - Evaluate `exp(-abs(u) / (px_live * 0.55)) * exp(-abs(v) / (px_live * spike_len))` on both diagonals, scaled by `0.28 * (m - 0.55)`.
   - Zero texture memory, zero texture sampling overhead, razor-sharp at 4K and 1080p, no UV distortion across the sphere.
5. **Galactic Band Micro-Granularity (ST-B Band Emphasis):**
   - Add a gated, ultra-faint 4th star-dust layer evaluated **only** where `bd > 0.15` (`scale = 1150.0`, dim `0.03 to 0.11` linear, fully masked by `T`). Gives the tilted band delicate photographic star-cloud sparkle instead of just a soft beige stripe, without adding white snow to open dark space.
   - **Motion:** Keep ST-B static (Ryan picked ST-B, not ST-C twinkle), relying on the 3D dust specks and mid-distance wisps for camera-orbit parallax.

---

## 3. Cohesion: What Will Look Cheaper Than the New Hollow Sun & Galaxy (and Smallest Fixes)

Once the Hollow Sun, P1 galaxy and ST-B stars hit 4K hero fidelity, **five existing elements in the same frame** will read visibly cheaper unless brought level with targeted small changes:

1. **Baked Sky Nebula & 6 Embedded `lamp` Halos (`world_sky.gd:248-369, 417, 500-504`):**
   - *Why it looks cheaper:* `sky-picks-2535_r3.png` (`STORM / OPEN DARK SKY`) shows muddy, low-contrast brown/teal soup with visible softness and faint 8-bit steps. In `world_sky.gd:248-249`, `BAKE_BODY`'s `fbm3n` and `ridge3` still use **unrotated axis-aligned octaves** (`p = p * 2.07 + 3.1`), whereas `world_planet.gd:615` and `world_living.gd:248` already upgraded to rotated octaves (`OCT_ROT` / `gas_oct_step`). In addition, `world_sky.gd:417` (`SKY`) is **missing `render_mode use_debanding;`** (present in `map3d_shaders.gd:56`), line `361` over-pushes saturation (`1.45x`) which clashes with Voidsworn's fixed rose nebula and ember Hollow Sun, and lines `500-504` draw wide blurry `lamp[6]` radial orbs right next to the newly sharpened ST-B stars.
   - *Smallest fix:* Land #1502 first; add `render_mode use_debanding;` to `SKY`; insert `OCT_ROT` into `BAKE_BODY`'s `fbm3n`/`ridge3`; reduce the bake saturation boost from `1.45` to `1.15-1.25` with slightly deeper dark voids; and tighten the 6 `lamp` star profiles (`world_sky.gd:503`) to use the same crisp core + faint 45-degree diffraction spike as ST-B hero stars.
2. **Distant Backdrop Rocks & Additive Mid-Distance Wisps Crossing Landmarks (`world.gd:1094-1186, 1329-1365`, `world_rocks.gd:320-330`):**
   - *Why it looks cheaper:* Look at `sky-picks-2535_r3_planet.png` (`PLANET / DARK LEFT`): 20+ bright pale-grey triangular rocks sit scattered directly on top of the P1 galaxy and dark starfield. `world.gd:fields()` excludes `_on_planet()` so rocks never clutter the planet, **but has no exclusion for the Hollow Sun or P1 galaxy cones**. Similarly, `world.gd:wisps()` places 26 to 60 huge additive (`blend_add`) noise billboards (`sz = 180..520` units) tinted with faction colours; any wisp crossing the Hollow Sun's sightline adds grey-orange light directly over the black hole's pure-black core!
   - *Smallest fix:* Add `_on_sky_landmark(p, pad)` to `world.gd:fields()` and `wisps()` (same 10-line dot-product cone test as `_on_planet()`), and slightly attenuate direct key lighting on deep-field backdrop rocks (`dist > 600`) in `world_rocks.gd:320` so distant asteroids recede as dark silhouettes instead of bright floating triangles.
3. **Foreground 3D Dust Specks Drawing Duplicate 4-Point Cross Glints (`world.gd:1563-1568`):**
   - *Why it clashes:* `DUST_SHADER` draws blinking 4-point `cross_glint` crosses on 1,300 to 2,600 foreground dust specks. Once ST-B puts delicate 4-point diffraction spikes on hero background stars, blinking dust crosses compete with them and read as noisy glitter.
   - *Smallest fix:* Remove `cross_glint` from `world.gd:1565` (keep the soft pinpoint core + gentle shimmer only) so 4-point optical glints belong exclusively to bright ST-B hero stars.
4. **Backdrop System Planets (`PL.SPHERE`, `world_planet.gd:869-982`) vs Board Planets V2 (`BOARD_SURFACE`, `world_planet.gd:386-591`):**
   - *Why it looks cheaper:* Board planets got the full Planets V2 pipeline (8K R01 / 4K + float relief + live micro-detail + sunward cloud self-shading). Backdrop planets (visible on almost every non-planet battle) still run `PL.SPHERE` with 8-bit relief (`tex_b.b`), flat unshaded cloud paint (`mix(ground, vec3(0.82, 0.85, 0.88), b.r)` at line `953`), and zero lighting tie-in to the looming Hollow Sun.
   - *Smallest fix:* Port the cheap 1-tap sunward cloud thickness shading (`BOARD_SURFACE:495-499`) into `PL.SPHERE`, add a subtle warm Rayleigh twilight tint across the terminator (`ndl` in `[-0.12, 0.15]`), and add a restrained Stage 2-3 Hollow Sun warm ember rim kiss (`0.04 to 0.10` linear along `hs_dir`) on the backdrop planet and moons so they sit inside the same star system.
5. **Dead-Star Board "Two Black Holes" Conflict & Fleet Lighting Guard (`world.gd:545-551, 783-887`, `look.gd`, `world_sky.gd:382-395`):**
   - *Dead-star board conflict:* A dead-star battle already places the 3D playable dead-star gravity well on the board (`world.gd:783`) and draws the old 8K panorama (`has_pano`) with a blurred red sun. Showing a second distant Hollow Sun in the sky behind a playable dead-star well puts **two tilted orange black holes** in one frame. **Recommendation:** Hide the distant sky Hollow Sun on dead-star boards (where the fleet is already fighting *at* the dead star) while keeping the upgraded P1 galaxy + ST-B stars + feathered panorama; verify that call with the Board/Ryan before run 2 wiring. Also match the battle sky Hollow Sun's tilt, spin sense, and Doppler side to the campaign map (`map3d_system.gd:270`) and podium (`flagship_podium.gd:142`) so all three screens depict the exact same star.
   - *Fleet lighting (do NOT break R421):* Keep `look.gd` `KEY_COL`, `READ`, and `world_sky.gd`'s neutral warm-white `fleet_reflection_gradient` untouched. Do not shift ship key light or broad IBL reflections orange at Stage 3, or Eclipse obsidian-violet hulls will brown (R421). If any Stage 3 ship tie-in is ever tested, limit it to a subtle, tight, Eclipse-verified specular glint along `hs_dir` in `AT_CUBEMAP_PASS` only.
   - *On-board rose nebulas & teal storms (`world_living.gd`):* Already at high fidelity; leave their geometry, lighting and palette untouched. Only verify in the Stage 3 look-dev capture that `volumetric_fog_enabled` (`world_living.gd:83`) does not lift the Hollow Sun's pure-black core above near-black.

---

## 4. What the Look-Dev Preview Sheet Must Show (and Reference Images to Match)

Per R517 and `sky_r512_design_1201.md:57, 99`, run 1 delivers an in-engine Forward+ look-dev preview pack (max 720 px tall per sheet, labelled with code names, commit SHA and provenance sidecars) reviewed by Neon and Muse and signed off by Ryan before run 2 wiring.

### Required Sheets & Diagnostic Proof

1. **Sheet A - 4K Native 1:1 Hero Close-Ups (Zero Downscale, 4 Panels Across):**
   - **HS1 (4K 1:1 crop):** Proves sharp dark eye + razor photon ring + pinpoint Doppler cue at ~68 to 90 px (reads as a black hole, not a star).
   - **HS2 (4K 1:1 crop):** Proves upper lensed arch, turbulent disc shear, and clear approaching-vs-receding limb asymmetry at ~160 to 210 px.
   - **HS3 (4K 1:1 crop, ~400 x 400 native cutout):** Proves jet-black shadow (`0.000`), razor 1.5 to 2 px HDR photon ring, continuous upper and lower lensed arches with no join seam, sheared filaments and dark dust lanes, Doppler colour/intensity shift, lensed background stars curving around the Einstein ring, localized bloom, zero texels and zero banding.
   - **P1 Spiral Galaxy (4K 1:1 crop, ~400 x 400 native cutout):** Proves warm golden-ivory core, dark branching dust lanes slicing across bulge and inner arms, cool blue-silver arms with crisp pinpoint OB knots, restrained rose-amber H-II knots, smooth edge fade, and background stars properly occluded behind dark dust.
   - *Audit inset (for Neon/Muse):* **x12 contrast crop** of HS3's outer corona and P1's outer halo confirming zero 8-bit contour rings or quad-edge seams.
2. **Sheet B - Full In-Battle Cohesion (Camera 170 & Camera 26, Real Fleets, HUD, Lines & Terrain):**
   - **Row 1 (Camera 170 opening view, full graphics):** Three full-battle panels for **HS1, HS2, HS3**, each with P1 + ST-B stars, real Sunward Crusade and Eclipse V2 fleets, active move/target/hazard lines, rose nebula + teal storm hexes, and a backdrop planet. Proves escalating approach across stages 1 to 3 while ships, lines and FX still dominate the eye.
   - **Row 2 (Camera 26 close combat view):** HS3 + P1 behind an Eclipse or Sunward capital/cruiser with active shields and weapon fire, plus backdrop planet limb. Proves sky fidelity matches V2 ship paint/micro-detail up close and HS3 bloom never washes hull edges or shields.
3. **Sheet C - ST-B Stars Before/After & Orbit Stability Check:**
   - **Today vs New ST-B (4K 1:1 crops on open dark sky and galactic dust rift):** Proves 4K stars shrank from fuzzy blobs to crisp 1 to 1.5 px pinpoints, `star_floor = 0.0` carves real black dust voids, ~400 stars per 45-degree frame with authentic spectral colours and delicate 45-degree spikes on hero stars only, and no pale rock clutter or duplicate dust crosses.
   - **6 to 8 second slow-orbit clip at 4K (or 3-frame orbit strip + GPU timing readout):** Proves zero plate-edge popping, zero longitude-seam glitch, zero pinpoint shimmer, zero stars leaking through the black core, and measured 4K GPU ms delta (including verifying whether `scene_t` triggers cubemap refresh).

### Reference Images to Match (Described; Nothing Downloaded)

1. **Hollow Sun - NASA Goddard 2019 Relativistic Black Hole Visualization (Jeremy Schnittman):**
   - *Match:* The razor-thin circular photon ring hugging an absolute-black shadow; fine wind-swept turbulent plasma filaments with dark gaps inside the accretion disc (never a smooth airbrush); clear relativistic Doppler asymmetry (approaching left limb noticeably brighter and warmer white-gold, receding right limb dimmer deep burnt-orange); continuous primary upper arch and tighter secondary lower arch curving smoothly out of the equatorial disc plane.
2. **Hollow Sun Restraint & Scale - *Interstellar* Gargantua (DNGR ray-traced frames, keeping Goddard's Doppler asymmetry):**
   - *Match:* Cinematic restraint in bloom and contrast. The inner rim carries a delicate, photographic optical halo while the event horizon remains dead-ink black and surrounding space stays calm and dark (unlike Gargantua, keep Goddard's left-right Doppler beaming and colour shift so it feels physically grounded and matches `world_shaders.gd`).
   - *Stage 1 feel cue:* **Event Horizon Telescope M87* / Sgr A*** silhouette at small angular size: an unmistakable dark void framed by an asymmetric glowing ember ring so even at 1.5 degrees it never reads as an ordinary star.
3. **P1 Spiral Galaxy - Hubble Space Telescope M81 (Bode's Galaxy) and NGC 4414 (~50 to 60 deg inclination):**
   - *Match:* Compact, grounded grand-design spiral with a luminous warm golden-cream central bulge, intricate dark brown-black branching dust lanes cutting cleanly across the inner arms and lower bulge, cool silver-blue outer arms dotted with crisp pinpoint OB star-forming clusters, and sparse, delicate pinkish H-II knots. Zero neon sci-fi purple or washed-out grey fog.
   - *Second morphology option (`P1b`):* **Deep wide-field M31 (Andromeda) at ~70 deg inclination**, showing how a sleeker tilted dusty spiral cuts cleanly across dark space with prominent foreground dust silhouettes and a silky outer halo dissolving invisibly into surrounding stars.
4. **ST-B Star Field & Dust Rifts - Deep Optical Wide-Field Astrophotography (e.g. ESO GigaGalaxy Zoom / Barnard 68 & Pipe Nebula dark clouds against the Milky Way):**
   - *Match:* Vast majority of stars are sharp 1-pixel dim needles spanning ice-blue, ivory, and warm gold; dense molecular dust clouds act as true black ink silhouettes (`star_floor = 0.0`) carving depth into the galactic band; only the handful of brightest foreground stars carry ultra-thin, fast-tapering 4-point Newtonian telescope diffraction spikes tilted at 45 degrees.
