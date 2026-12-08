# Issue #3139 Meridian Death Detail-Pass Spec (H10_23 vs Sunward V17_37 Standard)
Model: gemini-4-neon

## Summary for Ryan
Meridian run 4 looks simpler and flatter than Sunward because every bright Meridian effect today is drawn in shader math (flat glow bars, 1-pixel kinked wire lines, and untextured spark strips) rather than baked in Blender, and its only baked texture is a generic cruiser vent wisp that reads like two smooth grey paper strips.
My pick is **Option B (5-sheet Blender pilot pack at 1536/1024 px)**: keep Meridian's clean electric-break identity (no orange fire, no soot), replace every code-drawn layer with authored Blender flipbooks (layered split corona, branching busbar arcs, compact capacitor pops, dense spark/glint bursts, and turbulent Mantaflow coolant/ozone vapor), and run **no Blender bake until you approve this spec**.

---

## 1. RULEBOOK 6.9a Gate (FIX FIRST) and Code-Drawn Layer Audit

Under **RULEBOOK 6.9a** (`.claude/rules/godot-battle.md`, R492: "Authored, not code-drawn"), every visible effect in space must come from authored assets (Blender meshes, textures, baked sims, or flipbooks); plain code shapes with no authored texture retire from what the player sees, and code only moves, times, and places authored layers.

**Gate verdict on PR #3204 (`a70d7bb0`):** **FIX FIRST.** Meridian has zero flipbooks of its own (`godot/fx/atlases/layer_pilots/` and `godot/fx/atlases/pilot/smoke_r2/` hold only Sunward and Glasswright layers). Below is every visible layer `godot/fx/layers/meridian.gd` produces or configures today:

| Layer / Node in PR #3204 | Where Built (`file:function`, lines) | Today's Implementation | 6.9a Status |
|---|---|---|---|
| **Split capacitor bar & fork** (`meridian_gap_flash`, `meridian_gap_fork`) | `godot/fx/layers/meridian.gd:GAP` (48-124), `gap_flash()` (169-198), `split()` (284-293) | Untextured quad running analytic `fbm`/`vnoise`/`exp()` shader; reads as a straight neon tube across the cut. | **CODE-DRAWN (FIX FIRST)** |
| **Chain & wreck capacitor pops** (`meridian_pop`) | `godot/fx/layers/meridian.gd:gap_flash()` (169-198), `pop()` (330-351) via `core.gd:death_body()` | Same untextured `GAP` shader card; reads as a tiny flat cyan cross-bar on the deck. | **CODE-DRAWN (FIX FIRST)** |
| **Busbar arcs, forks, pop arcs & late ticks** (`meridian_arc`, `meridian_fork`, `meridian_pop_arc`, `meridian_tick`) | `godot/fx/layers/meridian.gd:bolt()` (215-239), `arc()` (365-368), `fork()` (372-381), `_tick()` (391-404) | 4 chained untextured `GAP` quads stitched along seeded kinks; reads as thin 1-pixel white wire zigzags. | **CODE-DRAWN (FIX FIRST)** |
| **Split, pop & chain sparks** (`fx_layer_sparks` pool) | `godot/fx/layers/sparks.gd:SHADER` (30-182), `spray()` (262-285); called by `meridian.gd:split()` (298), `pop()` (350), `chain_sparks()` (360) | Untextured 12-segment procedural ribbon shader (Gaussian `exp()` bead + analytic taper thread, zero flipbook). | **CODE-DRAWN (FIX FIRST)** |
| **Cut-seam tell** (`SunwardCutTell`) | `godot/fx/layers/pilot.gd:SEAM_TELL` (128-161), `seam_mesh()` (166-194); configured by `fx_death.gd:_show_exact_tell()` (5087-5113) using `meridian.gd:TELL`/`TIP` (40-43) | Procedural `smoothstep` ribbon along cut edges (shared with Sunward, but Sunward overlays hull-wide strain cracks + Blender `PILOT.HIT` chain blasts; Meridian shows bare chalky edges). | **CODE-DRAWN (shared; dress with authored pops/arcs)** |
| **Coolant / ozone mist** (`meridian_mist`) | `godot/fx/layers/meridian.gd:split()` (311-324) calling `godot/fx/fx_damage_plume.gd:puff()` (49-88) | **Only baked layer today**, but borrows generic `res://fx/atlases/death/cruiser/vent_color.png` + `vent_thickness.png` (no flow map in `DAMAGE_PLUME`), stretched by `split_stream=true` into smooth grey paper-strip boomerangs. | **SHARED GENERIC VENT (replace with authored Meridian ozone flipbook)** |
| **Flash & held face lights** (`fx.light`) | `godot/fx/layers/meridian.gd:split()` (301-306) | Point lights illuminating `H10_23` cut interiors. | Compliant (code timing/lighting) |
| **Cut hull halves & interiors** | `godot/fx/fx_death.gd` + `H10_23` GLB | Authored ship geometry and machined interior ribs. | Compliant (authored meshes) |

---

## 2. Capture Sources and Side-by-Side Comparison (Meridian H10_23 r4 vs Sunward V17_37)

### Where the Pictures Came From
- **Relay repo and commit:** `rcbailey12/voidsworn-relay-2`, branch `pc-out-3139r4` at `d9054b113f8555e2b6a0b0ea30320f2719d46107`, folder `death_20261207_r4_a70d7bb0/` (`README_pc.md`, `summary.md` Verdict: COMPLETE, `look_moments_3139.json`, `script_errors.txt` 0 bytes).
- **Meridian `H10_23` r4 (`a70d7bb0`):** `head/look/moments/d3139_H10_23_stills__c26.png`, `d3139_H10_23_stills__c170.png` (`+0.1, +0.3, +0.6, +1.2, +2.0 s`), plus split rows `d3139_H10_23_split__c26/c170.png` (`+2.3` to `+4.5 s`) and 151-frame clips `d3139_H10_23_clip__c26/c170/` (`f000` to `f150`).
- **Sunward `V17_37` death standard:** Found directly in the same `death_20261207_r4_a70d7bb0/` relay folder (listed in `README_pc.md`, `summary.md`, and `look_moments_3139.json`): `head/look/moments/d3139_V17_37_stills__c26.png` and `d3139_V17_37_stills__c170.png` (identical to `control/look/moments/...`, hit-to-wreck `+0.1, +0.3, +0.6, +1.2, +2.0 s` at native 960x540 per cell).

### Comparison Findings Table (All 5 Matched Moments at Cams 26 and 170, Plus Meridian Split)

All pixel boxes are measured in native 960x540 cell coordinates. Active FX pixel counts exclude `H10_23`'s bow intake vent and background planets/asteroids.

| Moment | Cam | What Sunward V17_37 Has That Meridian H10_23 r4 Lacks | Active FX px (H10 vs V17) | Pixel Box `[x0, y0, x1, y1]` |
|---|---|---|---|---|
| **+0.1 s** | c26 | Both hulls intact as drives cut off; Sunward starts subtle warm internal seam pre-heat along spine while Meridian is completely dry. | 32 vs 196 | H10 `[377, 242, 577, 439]`; V17 `[416, 171, 556, 450]` |
| **+0.1 s** | c170 | Both read as intact ships extinguishing stern thrusters at tactical zoom. | 70 vs 7 | H10 `[436, 244, 531, 308]`; V17 `[462, 239, 505, 281]` |
| **+0.3 s** | c26 | Sunward already creeps warm orange hairline embers across port forward hull plates; Meridian shows zero active tell, spark, or arc. | 38 vs 148 | H10 `[377, 210, 511, 439]`; V17 `[416, 300, 528, 450]` |
| **+0.3 s** | c170 | Quiet beat on both ships at battle zoom; Sunward bow/flank trim begins warming. | 63 vs 0 | H10 `[436, 244, 531, 309]`; V17 hull `[438, 232, 526, 308]` |
| **+0.6 s** | c26 | Sunward erupts with multi-seam branching orange ember cracks along both flanks, dorsal ridge, and stern, plus a visible port-flank ember/spark burst (`[415, 238, 465, 275]`). Meridian has only one faint pale-grey jagged line across the foredeck with zero blue glow, zero sparks, and zero pops (**15x less active FX**). | 81 vs 1,231 | H10 `[321, 211, 511, 439]`; V17 `[299, 169, 606, 450]` |
| **+0.6 s** | c170 | Sunward clearly reads as dying at battle zoom: golden hull seams plus an orange spark/ember plume erupting off the port flank (`[458, 250, 490, 280]`). Meridian looks completely untouched. | 69 vs 278 | H10 `[436, 245, 531, 309]`; V17 `[438, 232, 526, 308]` |
| **+1.2 s** | c26 | Sunward wraps fore, mid, and aft sections in dense incandescent fracture webs, glowing hatch seams, and hot embers lifting off the port deck (`[385, 215, 470, 280]`). Meridian shows only one chalky white-grey bow seam (`[313, 305, 485, 405]`), two thin aft rings, and one tiny flat cyan cross-bar (`meridian_pop` at `[395, 285, 430, 325]`) (**5.9x less active FX**). | 592 vs 3,479 | H10 `[313, 176, 571, 439]`; V17 `[299, 171, 606, 450]` |
| **+1.2 s** | c170 | Sunward glows across the full silhouette with layered golden webs and warm rim bloom. Meridian shows two flat pale-blue stripes across the hull with zero spark activity (**2.5x less active FX**). | 298 vs 754 | H10 `[433, 236, 531, 310]`; V17 `[437, 232, 526, 311]` |
| **+2.0 s** | c26 | Sunward reaches peak pre-split richness: intense multi-layer golden seam network, glowing recesses, and an active port-side spark/ember blowout (`[380, 215, 480, 285]`). Meridian's bow seam looks thin and dry (`[308, 305, 485, 410]`), with one faint flat cross-bar pop (`[395, 280, 440, 325]`), zero spark shower, and zero hot debris glints (**3.6x less active FX**). | 1,191 vs 4,269 | H10 `[308, 176, 606, 439]`; V17 `[299, 172, 605, 450]` |
| **+2.0 s** | c170 | Sunward reads with dramatic layered heat and a bright port-side burst (`[458, 252, 488, 282]`). Meridian reads as flat sky-blue stripes painted on dark steel with zero spark or arc silhouette (**2.0x less active FX**). | 496 vs 975 | H10 `[433, 236, 522, 309]`; V17 `[437, 233, 526, 311]` |
| **+2.33 s (split `f070`)** | c26, c170 | Meridian's split flash (`meridian_gap_flash`) is a single straight flat white neon tube (`[307, 292, 446, 435]`, 1,592 hot white px) flanked by two 1-px white zigzag wire lines (`meridian_arc`), with almost no sparks, zero multi-branch corona, and zero debris glints. | 1,592 hot px (H10 split) | c26 `[307, 292, 446, 435]`; c170 `[438, 277, 472, 301]` |
| **+2.80 s to +2.97 s (`f084`, `f089`)** | c26 | Post-split coolant gas (`PLUME.puff` + `cruiser/vent_`, `split_stream=true`) reads as two smooth, rubbery grey boomerang paper strips (`[295, 245, 368, 375]` and `[408, 330, 470, 412]`). Late tick (`f089`) is a single 1-px white wire (`[261, 303, 438, 415]`, 7 hot px). Torn hull faces sit quiet with zero secondary capacitor pops and zero hot debris glints. | 0 / 7 hot px (H10 after) | Mist `[295, 245, 470, 412]`; tick `[261, 303, 438, 415]` |

### Labelled Comparison Sheet and 1:1 Close-Cam Crops

![Meridian r4 vs Sunward V17_37 comparison sheet](meridian_detail_3139_sheet.png)

![Crop 1: Cam 26 +1.2 s tell detail](meridian_detail_3139_crop_1.png)

![Crop 2: Cam 26 +2.0 s peak tell](meridian_detail_3139_crop_2.png)

![Crop 3: Cam 26 Meridian split flash code-drawn bar and bolts](meridian_detail_3139_crop_3.png)

![Crop 4: Cam 26 Meridian post-split mist ribbons and quiet torn faces](meridian_detail_3139_crop_4.png)

---

## 3. Detail-Pass Design: Keeping Meridian's Identity While Adding Authored Richness

**Identity lock (unchanged):** Meridian Directorate dies by **disciplined electrical break, zero fire, zero oily soot, zero round white glow ball**. Palette stays anchored to `godot/fx/faction_looks.json` (`hegemony`: electric cyan-white core `[0.72, 0.88, 1.0]`, blue-white light `[0.62, 0.80, 1.0]`, deep electric blue rim `[0.50, 0.72, 1.0]`, cool slate-blue ionized coolant/ozone vapor).

Every visible upgrade below is a **Blender-baked flipbook** on the PC through the same pilot pipeline as Sunward and Glasswright; GDScript only times, places, and orients the cards:

1. **Layered and branching arcs (split discharge + busbar forks + late ticks):**
   - Replace the flat straight `GAP` neon tube (`meridian_gap_flash` + `meridian_gap_fork`) with an authored anisotropic **split capacitor discharge + branching corona flipbook** (`lw_flash_meridian_death`): multi-strand plasma busbars with bright blue-white filaments, tight dark-blue ionized falloff, and short dielectric streamers staying strictly inside the parting beam (`<= 0.45 * W`, never a round ball).
   - Replace the 4-segment `bolt()` polylines (`meridian_arc`, `meridian_fork`, `meridian_tick`) with an authored **branching electrical arc tree flipbook** (`lw_arc_meridian_death`): Cycles-rendered multi-level forked lightning (thick main bus channel + 4 to 6 primary forks + fine sub-forks, stepped leader -> bright return stroke -> re-strike -> bead-breakup cool-down), spawned in staggered 2-to-3-layer clusters across the parting gap so arcs weave in depth across both cameras.
2. **Denser sparks and hot debris glints:**
   - Replace untextured `SPARKS.spray()` ribbons on Meridian with an authored **curved arc-spark and hot debris glint flipbook** (`lw_sparks_meridian_death`): Cycles-rendered curved glowing metallic-arc threads (white-hot head cooling to electric cyan-blue) mixed with crisp faceted blue-white specular glints (sheared busbar/conduit chips catching light as they spin).
   - Fire layered spark/glint bursts on pre-split chain pops (`+0.6` to `+2.0 s`), at the main split (`+2.3 s`, 2 staggered directional fans out of both sides of the gap), and alongside post-split face pops so both cam 26 and cam 170 read rich active ejecta.
3. **Blender-baked coolant / ozone gas flipbook (replacing thin code/vent wisps):**
   - Replace the borrowed `cruiser/vent_` `split_stream` ribbons (`fx_damage_plume.gd:puff`) with a dedicated **Mantaflow zero-gravity coolant/ozone vapor flipbook** (`lw_smoke_meridian_death`): turbulent multi-source pressurized venting with fine wispy eddies, dense cool slate-blue core thinning to pale ionized cyan vapor at the edges, packed with real Horn-Schunck bidirectional optical flow (`flow`) and optical thickness (`thickness`) so it vents out of the torn faces as volumetric gas without hiding the machined interior ribs or bending into smooth boomerang strips.
4. **Secondary capacitor pops along the torn faces (and stronger pre-split tell):**
   - Author a dedicated **compact capacitor blowout flipbook** (`lw_pop_meridian_death`): tight rectangular/anisotropic cyan-white flash core + 3 to 4 crisp micro-arcs jumping across panel joints + tight spark ring (zero round smoke puff).
   - Trigger `lw_pop_meridian_death` at two phases:
     - **Pre-split tell (`+0.55` to `+2.0 s`):** denser chain pops walking along the exact cut seams (`fx_death.gd:_chain_blast` -> `core.gd:death_body` -> `meridian.gd:pop`), closing the 3.6x to 15x active-FX deficit against Sunward while staying crisp and electrical.
     - **Post-split torn faces (`+2.45` to `+4.20 s`):** 4 to 6 staggered secondary capacitor pops anchored directly onto `arc_sites` on the parting bow and aft cut faces (`meridian.gd:face_pops()`, honoring RULEBOOK 6.7), paired with late `lw_arc_meridian_death` ticks and `lw_sparks_meridian_death` glint puffs so the wreck stays electrically alive as the halves separate.

---

## 4. Existing Blender Bake Pipeline to Reuse (Paths, Format, Channels, Target Folders)

**No Blender bake runs until Ryan sees and approves this spec.** When approved, the PC bake reuses the existing repo pipeline directly:

### Existing Scripts and Recipes to Reuse
- **Pilot orchestrator, packer, validator, publisher, and PC batch wrappers:**
  - `tools/blender/vfx/pilot/bake_pilots.py` (adds `'meridian_death'` recipe alongside `'sunward_death'`, `'glasswright_death'`, `'sunward_heavy_hit'`)
  - `tools/blender/vfx/pilot/pack_pilots.py` (validates 4x4 layout, alpha border `<= 8`, bidirectional flow, lossless `.import` flags, and builds offline review sheets)
  - `tools/blender/vfx/pilot/publish_pilots.py` (copies verified packs to `godot/fx/atlases/layer_pilots/` and updates `registry.json`)
  - `tools/blender/vfx/pilot/bake_pilots.bat` and `tools/blender/vfx/pilot/rebake_full.bat`
- **Shared Mantaflow sim, Cycles setup, and 3-channel atlas packer:**
  - `tools/blender/vfx/route_common.py` (`reset`, `domain`, `flow`, `bake`, `smoke_material`, `render_setup`, `render_frames`)
  - `tools/blender/vfx/gas_cache.py` (CPU Mantaflow cache fingerprint/save/load for two-phase sim + GPU render)
  - `tools/blender/vfx/pack_death.py` (`make_atlases`, `write_atlases`, `write_import` for Horn-Schunck optical flow + optical thickness + lossless Godot `.import` stubs)
- **Existing Cycles electrical-arc and spark-thread generators to adapt into the Meridian recipe:**
  - `tools/blender/vfx/weapon_layers/shield.py` (`build_tree`, `_crackle`, `schedule`, core+sheath bevel curves with `use_denoising = False` so fine lightning stays crisp)
  - `tools/blender/vfx/bake_storm_bolts.py` (`build_bolt`, `jag`, `frame_strokes`, leader/return-stroke/re-strike/bead-cooling schedule)
  - `tools/blender/vfx/weapon_layers/impact.py` (`lw_impact_threads_*` curved bevel spark trails + `lw_impact_glints` faceted twinkling chips) and `tools/blender/vfx/weapon_layers/common.py` (`bent_path`, `emissive`)
- **Single palette source:** `godot/fx/faction_looks.json` (`"hegemony"` block).

### Atlas Format and Channels (Exact Match to Existing Pilot Atlases)
- **Layout:** `4x4` grid = **16 frames** per sheet, square RGBA8 PNGs, non-wrapping endpoints, frame borders alpha `<= 8`.
- **Three channel textures per sheet** (matching `godot/fx/atlases/layer_pilots/` and `godot/fx/atlases/death/`):
  1. `*_color.png`: RGBA8 rendered color and coverage alpha.
  2. `*_flow.png`: RGBA8 bidirectional Horn-Schunck optical flow (`RG` = forward UV, `BA` = backward UV, `+/- 0.125` cell UV range; lossless `compress/mode=0`, `mipmaps/generate=false`, `fix_alpha_border=false`, `premult_alpha=false`).
  3. `*_thickness.png`: RGBA8 (`R` = optical depth `tau`, `G` = baked key-light luminance, `B`/`A` = rendered alpha coverage; same lossless import flags).
- **Target paths under `godot/fx/atlases/`:**
  - Offline proof/full staging: `godot/fx/atlases/pilot/smoke_r2/meridian_death/` (CPU smoke) and `godot/fx/atlases/pilot/full_r2/meridian_death/` (OptiX full).
  - Published game atlases: `godot/fx/atlases/layer_pilots/lw_<layer>_meridian_death/lw_<layer>_meridian_death_{color,flow,thickness}.png`, registered under `events.meridian_death` in `godot/fx/atlases/layer_pilots/registry.json`.

---

## 5. Bake Architecture Options (Pick: Option B)

All three options are 100% Blender-baked on this PC and retire every code-drawn layer under RULEBOOK 6.9a. They differ only in sheet count, pixel resolution, and single-size vs per-size packaging.

| Option | Sheets & Sizes (all 4x4, 16 frames, 3 channels each) | Asset Count & Disk/VRAM | Pros | Cons |
|---|---|---|---|---|
| **Option A: Lean 3-Sheet Shared Set** | 3 sheets at `1024x1024` (256 px cells): `lw_arc` (reused for split flash, busbar arcs, ticks, and pops), `lw_smoke` (coolant/ozone), `lw_sparks` (sparks + glints combined) | 9 PNGs (~12 MB raw RGBA) | Fastest bake (~2 min RTX 5080); smallest footprint. | Stretching one `lw_arc` sheet across wide beam splits, long cross-gap bolts, and tiny point capacitor pops causes visible silhouette repetition at cam 26; 256 px cells soften thin arc forks up close. |
| **Option B (PICK): Balanced 5-Sheet Pilot Set** | 5 dedicated sheets matching `sunward_heavy_hit` pilot layout: `lw_flash_meridian_death` (`1536`, 384 px cells, anisotropic split corona), `lw_arc_meridian_death` (`1536`, 384 px cells, multi-branch lightning tree), `lw_pop_meridian_death` (`1024`, 256 px cells, tight capacitor pop + cross-seam arcs), `lw_sparks_meridian_death` (`1024`, 256 px cells, curved sparks + hot glints), `lw_smoke_meridian_death` (`1536`, 384 px cells, Mantaflow coolant/ozone jet) | 15 PNGs (~33 MB raw RGBA) | Purpose-built silhouette for every beat (zero recycling between wide split corona, long bolts, and tight face pops); crisp 384 px cells at cam 26 for hero split/arcs/gas; plugs straight into `bake_pilots.py`, `publish_pilots.py`, and `PILOT.bindings()` with zero per-size loader complexity; one ~4 min PC bake. | 6 more PNGs than Option A (still tiny vs RTX 5080 budget, RULEBOOK 6.12). |
| **Option C: Per-Size Tiered Set (Small / Cruiser / Capital)** | Same 5 layers baked/packed into 3 size bands (`small` 1024, `cruiser` 1536, `capital` 2048) under `godot/fx/atlases/death/meridian/{small,cruiser,capital}/` | 45 PNGs (~115 MB raw RGBA) | Gives 512 px cells for capital close-ups; mirrors `pack_death.py`'s legacy 3-band layout. | Triples repo PNG + `.import` churn; requires new tier-switching loader code in `meridian.gd` instead of reusing `pilot.gd`'s single-resolution registry; 384 px cells in Option B already exceed cam 170 footprint and read razor-sharp at cam 26. |

**Pick: Option B (Balanced 5-Sheet Pilot Set).** It eliminates every 6.9a code-drawn layer with purpose-built authored silhouettes for each visual beat, matches `sunward_heavy_hit`'s 5-layer pilot pattern and `bake_pilots.py`'s 1536 px death resolution, needs zero new band-routing boilerplate, and keeps the PC bake fast and clean.

### What `meridian.gd` Loads Under Option B
Through `PILOT.bindings("meridian_death", layer)` (backed by `godot/fx/atlases/layer_pilots/registry.json`):
- `"flash"` -> `res://fx/atlases/layer_pilots/lw_flash_meridian_death/lw_flash_meridian_death_{color,flow,thickness}.png` (1536x1536)
- `"arc"` -> `res://fx/atlases/layer_pilots/lw_arc_meridian_death/lw_arc_meridian_death_{color,flow,thickness}.png` (1536x1536)
- `"pop"` -> `res://fx/atlases/layer_pilots/lw_pop_meridian_death/lw_pop_meridian_death_{color,flow,thickness}.png` (1024x1024)
- `"sparks"` -> `res://fx/atlases/layer_pilots/lw_sparks_meridian_death/lw_sparks_meridian_death_{color,flow,thickness}.png` (1024x1024)
- `"smoke"` -> `res://fx/atlases/layer_pilots/lw_smoke_meridian_death/lw_smoke_meridian_death_{color,flow,thickness}.png` (1536x1536)

---

## 6. Exact File and Function Change List (For Implementation After Ryan's OK)

| File | Functions / Constants to Change | Exact Change |
|---|---|---|
| `godot/fx/layers/meridian.gd` | Retire `GAP` shader (48-124), `material()`, `gap_flash()`, `bolt()`. Update `warm_mats()`, `split()`, `pop()`, `chain_sparks()`, `arc()`, `fork()`, `late_ticks()`, `_tick()`. Add `face_pops()` and `_draw_layer()`. | Load all 5 `meridian_death` flipbooks via `PILOT.bindings("meridian_death", ...)`. In `split()`, draw layered anisotropic `flash` + staggered `arc` cards across the parting gap, emit 2 directional `sparks` (sparks + glints) flipbook bursts, and replace `PLUME.puff()` with 2 directional `smoke` flipbook cards (turbulent Mantaflow coolant/ozone with flow interpolation). In `pop()`, draw `pop` + `sparks` flipbook cards instead of `GAP` bars and `SPARKS.spray`. In `chain_sparks()`, draw directional `sparks` flipbooks along the tell seam. In `arc()`, `fork()`, and `_tick()`, orient stretched `arc` flipbook cards between endpoints `a` and `b` (with varied `pic_spin` / frame phase, zero 4-segment `GAP` polylines). Add `face_pops()` scheduling 4 to 6 staggered `pop` + `sparks` cards on torn-face `arc_sites` between `+0.45 s` and `+2.20 s` post-split. |
| `godot/fx/layers/pilot.gd` | Constants (`MERIDIAN := "meridian_death"`), `death_key()`, `bindings()`, `draw()`, `card_material()`, `SEAM_TELL` | Register `MERIDIAN` in `death_key()` alongside `SUNWARD` and `GLASS` (or keep `MERIDIAN.active()` routing cleanly to `PILOT.draw(fx, PILOT.MERIDIAN, ...)`). Allow `"arc"` and `"pop"` layer names in `draw()` (`directional = 1.0` for `"arc"`, `"smoke"`, `"sparks"`, `"pop"`), supporting endpoint-oriented quad stretching (`pic_shape`) for busbar arcs without reintroducing untextured shaders. |
| `godot/fx/layers/sparks.gd` | `spray()` call sites in `meridian.gd` (no breaking edit to shared `sparks.gd` itself in this pass) | Stop invoking `SPARKS.spray()` from `meridian.gd:split()`, `pop()`, and `chain_sparks()`; route all Meridian sparks and hot debris glints to the Blender-baked `lw_sparks_meridian_death` flipbook layer so Meridian has zero procedural ribbon sparks under 6.9a. (Shared `sparks.gd` stays intact for non-Meridian callers until retired globally.) |
| `godot/fx/fx_damage_plume.gd` | `puff()` caller in `meridian.gd:split()` (no change to `fx_damage_plume.gd` needed) | Remove `PLUME.puff()` (`res://fx/atlases/death/cruiser/vent_`) from `meridian.gd:split()`. Meridian coolant/ozone gas moves to `lw_smoke_meridian_death` through `DEATH_FLIPBOOK` with measured bidirectional optical flow, leaving `fx_damage_plume.gd` untouched for other factions and persistent hulk vents. |
| `godot/fx/fx_death.gd` | `_chain_blast()`, `_blast_inner()`, `_core_flash_inner()`, `_arcs()`, `_arc_strike_inner()`, `_show_exact_tell()` | Keep existing RNG parity (`fx.rng` untouched by Meridian). Trigger `MERIDIAN.face_pops(fx, s, nodes[0], nodes[1])` from `_arcs()` right after split alongside `MERIDIAN.late_ticks()`, and increase pre-split Meridian seam pop cadence in `_chain_blast()` so `+0.6 s` to `+2.0 s` carries active electrical pops and sparks matching Sunward's pre-split richness. |
| `godot/fx/layers/core.gd` | `warm_mats()`, `death_body()` | Keep `MERIDIAN.active(src)` -> `MERIDIAN.pop(...)` hook and prewarm the 5 `meridian_death` flipbook materials in `MERIDIAN.warm_mats(fx)`. |
| `tools/blender/vfx/pilot/bake_pilots.py`, `pack_pilots.py`, `publish_pilots.py` (plus new `meridian_recipe.py` helper) | `PILOTS`, `LAYERS`, `bake_one()`, `verify_atlases()`, `publish()` | Add `meridian_death` 5-layer Blender recipe (`flash`, `arc`, `pop`, `sparks`, `smoke`) reusing `route_common.py`, `gas_cache.py`, `pack_death.py`, `weapon_layers/shield.py`, `weapon_layers/impact.py`, and `bake_storm_bolts.py`. Pack and publish into `godot/fx/atlases/layer_pilots/` and `registry.json`. |
| `godot/fx/test/faction_death_style_check.gd` | Meridian assertions | Assert authored `pilot_kind` cards (`lw_flash_meridian_death`, `lw_arc_meridian_death`, `lw_pop_meridian_death`, `lw_sparks_meridian_death`, `lw_smoke_meridian_death`), zero `GUTTER` cards, zero untextured `meridian_gap` cards, and torn-face secondary pops anchored on hull pieces. |

---

## 7. Next Step Gate
1. **Ryan reviews this spec and the attached sheet/crops** and confirms **Option B** (or picks Option A / C).
2. **No Blender bake runs and no code/shader/asset files are edited** until Ryan signs off.
3. Once approved: run the PC Blender bake (`bake_pilots.bat` / `rebake_full.bat` with `meridian_death`), wire `meridian.gd` / `pilot.gd` / `fx_death.gd`, capture `DEATH3139R5` (`OPUS3139_DEATH.bat`, cams 170 and 26, `+0.1` to `+2.0 s` + split + 5 s clip), and run a fresh Neon visual review against Sunward `V17_37`.
