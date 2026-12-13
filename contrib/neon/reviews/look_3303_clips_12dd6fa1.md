RULEBOOK 6.9a check: FAIL (FIX FIRST). While issue #3303's own `core.gd` (`CORE_FLIPBOOK`) and `flash.gd` (`lw_flash_sunward_heavy_hit`, `lw_muzzle_pop`) cards use authored Blender flipbooks, watching all 12 full 105-frame motion clips exposes visible plain code-drawn effects still firing during these deaths:
1. Meridian `H9_23` (`3303_meridian_death_cam170_12dd6fa1.mp4`, f045 to f056, pixel boxes `(615..659, 380..400)` at f046 and `(590..666, 355..418)` at f053): `godot/fx/fx_death.gd:_arc_strike_inner` (line 5982) spawns `fx.rib(..., 6)` (`RIBBON k == 6` in `godot/fx/fx_shaders.gd` lines 1381 to 1414 and 1578 to 1593). Its analytic Gaussian forks (`exp(-2.772589 * d*d / 4.0)`) and 64 px floor (`rf = 64.0`) draw 3 to 7 dead-straight white dotted needle lines sticking 30 to 40 px into empty space off the hull at battle camera (violating both RULEBOOK 6.9a and Ryan's bar item 3).
2. Hullbreaker `C19_51` (`3303_hullbreaker_death_cam26_12dd6fa1.mp4`, f072 to f079, pixel box `(449..879, 210..439)`): `godot/fx/fx_death_beats.gd:_cables` (line 472) draws two straight procedural Gaussian lines (`RIBBON k == 0`) across the hull, then fires untextured analytic `STREAK k == 8` sparks on snap (line 470).
3. Eclipse `D22_23` and Sunward wing (`godot/fx/fx_death_beats.gd:_implode` line 508 `SPRITE k == 18` code dots; `corkscrew` line 334 untextured `STREAK k == 8` sparks; tell `TEAR` / `SEAM_TELL` shaders in `fx_shaders.gd` and `pilot.gd`).

# Neon Look Review: Issue #3303 Death Clips (`12dd6fa1`, `clips_12dd6fa1`)

Verdict: FIX FIRST
Model: gemini-4-neon

Commit reviewed: `12dd6fa1f92d6a76280016c6864915881bb16c1f` (`opus/issue-3303-clips`, rows in `godot/bench/look_moments_3303_clip.json`), against `main` (`6844985ca` / merged PR #3314 `477271e1` + PR #3361).
Relay evidence: `rcbailey12/voidsworn-relay-2`, branch `pc-out-3303clips`, commit `3a04004c339d239737caf9b4ebe83422d885030e`, folder `clips_12dd6fa1/` (`README_pc.md`, all 12 `clips\3303_*.mp4` at 30 fps / 105 frames, and all 72 native `1280x818` `stills\c3303_*_f{000,015,030,050,075,104}.png` across cameras 170 and 26).

## Plain Answer to Ryan's Question

**Yes. Ryan is right: in motion, the explosions read one note and behave like single-colour tinted smoke rather than multi-stage space explosions.**

Static stills in `look_3303_r2.md` proved that Run 1's flat beige cutouts, circular bullseye ring, bleached white Eclipse tendrils, giant grey station wall, and invisible Glasswright core were fixed. Watching the full 3.5 s 30 fps motion clips reveals three structural defects that static snapshots hid:

1. **Collapsed thermal range inside `CORE_FLIPBOOK` and the new core bakes (`godot/fx/layers/core.gd:148-154, 193-195, 218-230`):** `flame_grade()` crushes green (`pow(..., 2.4)`) and blue (`pow(..., 3.4)`) and soft-clips red at `body_cap = 1.08`. Under AgX, the Hullbreaker, wing, and station cores peak at muted peach-orange (`#D8A275` to `#D1A26E`, Value 82% to 85%) and **never reach white-hot (`#FFFFFF`) or bright incandescent yellow (`#FFF070`)**. Worse, in `core_hullbreaker_thickness.png`, `core_station_thickness.png`, and `core_wing_thickness.png`, the `thick.r` optical-depth peak collapses after cell 4 (cells 5 to 15 are flat uniform cyan/green), flattening center-to-edge heat contrast for two-thirds of the flipbook's life.
2. **Missing separate flash, ember, and smoke layers on non-Sunward deaths (`godot/fx/fx_death.gd:6866-6909, 4487-4520, 4523-4547`):** In `_core_flash_inner`, only Sunward (`_sunward_tear(src)`) gets the full multi-layer stack (`lw_flash_sunward_heavy_hit`, `PILOT.death_fireball` with its dark soot band, and `_split_sparks`). Meridian, Hullbreaker, and Eclipse skip the `flash` flipbook entirely (line 6888 allows only `[PILOT.SUNWARD, PILOT.GLASS]`) and spawn **one single `core.death_body` card**. Station fall spawns zero flash card and zero smoke (passing `FLOOK_W.smoke("deathless") = 0.0` into `DAMAGE_PLUME.puff`, which immediately returns `null`). Sunward wing spawns only a 3-frame (`0.10 s`) orange puff with zero flash and an invisible (`0.04` density) smoke trail.
3. **No separate smoke colour apart from the fire (`core.gd:508`, `faction_looks.json`, `fx_damage_plume.gd`):** `core.gd` forces `soot = 0.0`, while `death.smoke` is `0.0` for Eclipse, Glasswright, and the Deathless ring station, `0.1` for Sunward wing, and too faint/short on Hullbreaker and Meridian to leave a visible cool-grey or dark-charcoal plume after the core fades. Every explosion simply fades out in the same orange, powder-blue, lavender, or grey-teal hue it began in.

## Native-Size Evidence Crops (1:1 Pixels, <= 720 px Tall)

- ![Crop 1: Hullbreaker C19_51 one-note orange core, missing flash and zero lingering smoke (cam 26 and cam 170)](look_3303_clips_12dd6fa1_crop_1.png)
- ![Crop 2: Meridian H9_23 6.9a straight white needles at cam 170 and flat powder-blue core at cam 26](look_3303_clips_12dd6fa1_crop_2.png)
- ![Crop 3: Eclipse D22_23 single-band lavender tendrils and Glasswright I15_11 pale grey-teal mist (cam 26)](look_3303_clips_12dd6fa1_crop_3.png)
- ![Crop 4: Sunward Wing 3-frame orange blip and Deathless Ring Station zero-smoke tower patch / occluded cam 26 sliver](look_3303_clips_12dd6fa1_crop_4.png)

---

## Per-Death Motion Review (Answers 1 to 4)

Note on volley clip timing (`README_pc.md`): the four ship torpedo clips start 0.9 s after impact, with the killing blow at 1.0 s (`f003`). Cruiser deaths (`H9_23`, `I15_11`) break at `f045` (`+1.38 s`) and fire their core at `f053` (`+1.66 s`), so `f075` is post-core wreck drift; capital deaths (`C19_51`, `D22_23`) break at `f064` (`+2.00 s`) and fire their core at `f072` to `f074` (`+2.28 s`), so `f075` is dead center of the core explosion. Wing death and station fall start on the event at `f000`. All `f000`, `f015`, `f030`, and `f075` core/edge samples are given below alongside each death's true core peak frame.

### 1. Meridian `H9_23` (Directorate / `hegemony`, cruiser)

Clips: `3303_meridian_death_cam170_12dd6fa1.mp4` and `3303_meridian_death_cam26_12dd6fa1.mp4`.

1. **Heat range (one flat powder-blue band at the core):**
   - `cam26 f000` `(500..719, 341..499)`: pre-kill intact hull (no death VFX; hull highlight core `#E9E7E4`, mid `#CFCCC7`, shadow edge `#C4C0BC`).
   - `cam26 f015` `(504..719, 341..495)`: lights dimming / first hairline seam (no fire core; seam highlight `#B3B8BD`, edge `#2B3237`).
   - `cam26 f030` `(510..749, 290..479)`: tell tear/chain blasts across the deck do hit white-hot (`peak #FFFFFF`, core `#F5F7F9` H210 S2% V98%, mid `#B7BCC0`, edge `#98A0A7` H208 S9% V65%).
   - **Core peak `cam26 f053` and `f055` `(470..605, 375..465)`:** the actual death core (`death/cruiser/cool` cells 6 to 14 in `GUTTER` mode) collapses into a single narrow powder-blue hue band (`H = 205..218 deg`): `f053` core `#A1A4B3` (S10% V70%), mid `#5A748F` (H211 S37% V56%), edge `#42566D` (H212 S39% V43%) with only a tiny arc pixel `#E7F5FF` at `(592, 421)`. By `f058` it dims evenly in the same hue (`#9A9CA2 -> #4E5765 -> #32404F`). There is no incandescent white-blue core flash, no cyan-white heart, and no dark soot transition.
   - `cam26 f075` `(489..719, 360..556)`: core is gone; only cold broken hull plating and faint blue split rim (`core #9DB8C0`, mid `#557088`, edge `#44596E`).
2. **Separate layers:** Tell (f025 to f044) has bright white tear lines and a small pale steam puff (`cam26 f044` `(640..700, 410..465)`), then the hull snaps cleanly into 3 detailed pieces at `f045`. At the core beat (`f053`), however, there is **no separate blinding flash card** (`_core_flash_inner` skips `flash` for `hegemony`), only one soft translucent blue cloud plus code-drawn lightning arcs (`_arcs`). Worse, at `cam170` `f045..f056` `(590..666, 355..418)`, those `RIBBON k == 6` arcs degenerate into 3 to 7 straight dotted white needle lines stabbing out past the hull into empty space (Crop 2). Debris plates are visible and separate; authored sparks/embers are absent.
3. **Smoke colour apart from the fire:** Absent after the core fades. The `f053..f058` core itself reads like pale blue steam rather than an electrical reactor discharge, and by `f062..f075` (`cam26` `(445..720, 260..560)`) there is zero distinct cool-grey smoke plume lingering in the split gap.
4. **What is missing and which authored layer fixes it:**
   - Missing: (a) a crisp 3-to-5-frame white-hot blue-white electrical discharge flash at `f053`, (b) dedicated volumetric Directorate plasma/arc core flipbook instead of faint `death/cruiser/cool` cells 6 to 14, (c) authored branched electrical arc flipbook replacing `RIBBON k == 6` straight needles, and (d) cool dark-slate smoke wisps (`#363B44` to `#565E6B`, low saturation) lingering after the blue flash clears.
   - Fix on `main`: wire a dedicated `flash` card in `godot/fx/fx_death.gd:_core_flash_inner` (lines 6888 to 6905) using a new authored Blender flipbook `godot/fx/atlases/cores/flash_meridian/flash_meridian_{color,flow,thickness}.png` (or PR #3204 Option B Meridian atlases once landed); replace `meridian_{small,cruiser,capital}` in `godot/fx/layers/core.gd:CORE_ATLASES` (lines 77 to 94) with a higher-contrast blue-white-core-to-steel-indigo bake; replace `fx.rib(..., 6)` in `godot/fx/fx_death.gd:_arc_strike_inner` (line 5982) with an authored branched-arc flipbook card (`godot/fx/atlases/death/meridian_arc_color.png` via `godot/fx/layers/book.gd`); and spawn cool-grey `DAMAGE_PLUME.puff` wisps in `fx_death.gd:_big_core` (line 5773) with neutral slate `wound.scorch_col`.

### 2. Hullbreaker `C19_51` (Corsair / `corsair`, capital)

Clips: `3303_hullbreaker_death_cam170_12dd6fa1.mp4` and `3303_hullbreaker_death_cam26_12dd6fa1.mp4`.

1. **Heat range (classic one-note orange cloud, zero white-hot or yellow heart, zero dark soot):**
   - `cam26 f000` `(253..847, 297..640)`: pre-kill intact hull (no death VFX; warm metal highlights `#F0EBE6`, edge `#D7C7C0`).
   - `cam26 f015` `(250..849, 250..649)`: early tell shimmer (`#DCCBC4 -> #B09289 -> #A37469`).
   - `cam26 f030` `(180..559, 346..599)`: tell chain blast on port bow turret actually reaches white-hot (`peak #FFFFFF` at `(313, 478)`, core `#FBF0EB` H19 S6% V98%, mid `#D6B6A9`, edge `#B47B5E`), which makes the muted core fireball 1.4 s later look even flatter by comparison!
   - **Core onset `cam26 f072` `(175..375, 260..410)`:** pops in with **no white-hot flash**: peak `#DEA886` (H23 S40% V87%), core `#D8A275` (H27 S46% V85%), mid `#B85227` (H18 S79% V72%), edge `#270E0A` (H8 S74% V15%).
   - **`cam26 f075` (native still, core peak, `(175..375, 260..410)`):** peak `#D9A67B` at `(213, 262)` (H27 S43% V85%), core `#D59360` (H26 S55% V84%), mid `#CD5D1F` (H21 S85% V80%), edge `#50231B` (H9 S66% V31%). Over the entire 7-frame peak (`f072..f078`), the fireball never exceeds Value 87% and stays locked in Hue 9 to 29 deg (one peach-orange-rust band).
   - **Cooling `cam26 f079` and `f086` `(175..375, 260..410)`:** shifts down to flat brick-red (`f079` core `#BD4014`, mid `#67201D`, edge `#240C0A`) and vanishes by `f086` (`#532F2E -> #1A0D0D`) without ever crossing into charcoal or black soot.
2. **Separate layers:** Merged into one floating orange blob at `f072..f082`. There is **no flash layer** at `f072` (no 2-to-4-frame white-yellow detonation before the fireball expands), **no incandescent ember/spark spray** bursting out of the fireball (`_burn_split_sparks` at `fx_death.gd:5782` burns RNG without drawing sparks), and **no billowing smoke cloud** rising behind or outliving the fire. Worse, the single `core_hullbreaker` card spawns high off the port bow over empty dark space (`cam26` `(145..405, 190..445)`, `cam170` `(540..625, 320..405)`) rather than erupting out of the hull break, while two thin straight code-drawn lines (`fx_death_beats.gd:_cables`, `RIBBON k == 0`) stretch across the superstructure (`cam26 f075` `(449..879, 210..439)`).
3. **Smoke colour apart from the fire:** None. By `f086..f104` (`cam26` `(150..390, 170..490)`, Crop 1), the orange fireball simply fades to transparent against clean blue-grey skybox with zero lingering charcoal/brown-soot smoke cloud, even though `faction_looks.json` sets Corsair `death.smoke = 0.55` and `deaths_and_hits.md` states *"soot is theirs"*.
4. **What is missing and which authored layer fixes it:**
   - Missing: (a) blinding white-yellow initial detonation flash (`f071..f074`), (b) full 5-stop thermal curve (white `#FFFDF5` -> yellow `#FFE055` -> orange `#E86B1A` -> deep crimson `#7A1B0C` -> dark charcoal soot `#1E1B1A`) inside the fireball, (c) authored hot ember/scrap burst flying radially from the blast, (d) heavy billowing dark brown-charcoal soot smoke outliving the flame (`f078..f104`), and (e) replacing the code-drawn `RIBBON k == 0` tether cables with authored snapping chain/cable meshes or flipbook arcs.
   - Fix on `main`:
     - Rebake `godot/fx/atlases/cores/core_hullbreaker/core_hullbreaker_{color,flow,thickness}.png` so `thickness.r` retains a hot interior core through cells 0 to 10 while `thickness.g`/`color.a` carries an outer cooling soot mantle (dark grey-brown, low emission) instead of dropping `thick.r` to zero at cell 5.
     - Update `godot/fx/layers/core.gd:CORE_FLIPBOOK` (`FLAME` branch, lines 148 to 154 and 218 to 230): uncap the early hot heart past AgX's white-gold knee during `t < heat_hold` (do not pass `raw_heart` through `flame_grade`'s `pow(g, 2.4)` green-crush!) and restore a dark-soot outer rim (`soot > 0` for `corsair` / `voidsworn` / `station`) matching `godot/fx/layers/pilot.gd:SPLIT_SOOT_*`.
     - Spawn an authored flash card (`lw_flash_sunward_heavy_hit`, tinted warm white-gold) and authored ember burst (`lw_sparks_sunward_heavy_hit` / `lw_impact_embers`) in `godot/fx/fx_death.gd:_core_flash_inner` (lines 6888 to 6909) for `corsair`, plus anchor the core inside the actual split gap rather than hovering off the port bow.
     - Spawn unheated dark brown-grey `DAMAGE_PLUME.puff` clouds (`godot/fx/atlases/layer_pilots/lw_smoke_sunward_heavy_hit/lw_smoke_sunward_heavy_hit_{color,flow,thickness}.png` or `death/capital/vent`, `heated = false`, `scorch_col` neutral dark charcoal-brown) in `godot/fx/fx_death.gd:_big_core` (line 5773) even on `destruct_v2` hulls when `dsmoke(s) >= 0.4`, and replace `fx.rib(..., 0)` in `godot/fx/fx_death_beats.gd:_cables` (line 472) with an authored cable/arc texture or segmented mesh.

### 3. Eclipse `D22_23` (Deathless / `deathless`, capital)

Clips: `3303_eclipse_death_cam170_12dd6fa1.mp4` and `3303_eclipse_death_cam26_12dd6fa1.mp4`.

1. **Heat range (strongest authored silhouette, but locked in one lavender-indigo band with no white-gold flash snap):**
   - `cam26 f000` `(415..754, 315..619)`: pre-kill intact hull (no death VFX; specular `#EBE2F9`, edge `#CBB8E8`).
   - `cam26 f015` `(340..759, 280..619)`: early tell / dim violet plating (`core #7A6691`, mid `#3D3152`, edge `#221C35`).
   - `cam26 f030` `(340..679, 320..539)` and `f049` `(340..739, 330..579)`: bright white-violet peel band across the stern ring (`f030` peak `#FFFFFF`, core `#FCFAFD` V99%, mid `#C4BDD0`; `f049` peak `#FFEFFF`, core `#EADDF3` H275 S9% V95%, mid `#6F5E8B`, edge `#392F4F`).
   - **Core onset `cam26 f074` `(240..579, 420..679)`:** curls in already muted: core `#AA98C5` (H264 S23% V77%), mid `#4B3E6A` (H258 S42% V42%), edge `#241937` (H262 S55% V22%).
   - **`cam26 f075` (native still, `(200..579, 420..719)`):** core `#A08BC0` (H264 S28% V75%), mid `#55467A` (H257 S43% V48%), edge `#2B1E40` (H263 S53% V25%). Notice Hue is locked to `257..266 deg` across the entire bloom and Value caps at 75% to 77%.
   - **Collapse `cam26 f080` and `f084` `(160..579, 420..780)`:** holds the exact same hue as it thins (`f080` core `#8875AA`, mid `#3E3457`, edge `#1E132E`; `f084` core `#8A76BA`, edge `#231934`). The brief scene dim at `f079` (`fx_death.gd:5791`) is noticeable, but there is **zero white-hot / white-gold hard flash** (`deaths_and_hits.md` specifically calls for *"violet-white inside a white-gold rim... then one small hard flash and it is out"*).
2. **Separate layers:** Tell peel plates and glowing band (`f030..f062`) and 3-piece stern split (`f064`) read cleanly. At the core (`f074..f084`), however, only ONE layer (`core_eclipse` tendril card) draws: no separate white-gold core flash, no distinct snapping spark/mote implosion (only tiny `SPRITE k == 18` code dots in `fx_death_beats.gd:_implode`), and no dark void-ash / obsidian-black core shadow contrasting the bright violet arcs.
3. **Smoke colour apart from the fire:** Eclipse has `death.smoke = 0.0` in `faction_looks.json` (by design: no orange/grey fire smoke, though `deaths_and_hits.md` line 363 mentions keeping minimal dark violet-black void mist). Currently there is zero secondary mist or dark obsidian core behind the lavender tendrils, so the whole collapse reads as one uniform translucent purple filigree.
4. **What is missing and which authored layer fixes it:**
   - Missing: (a) a tight, crisp white-gold-rimmed violet-white implosion flash (`#FFF8E0` core / `#F0D58C` white-gold accent from `faction_looks.json` `deathless.accent`) right at the `f079` dim snap, (b) an obsidian-black inner void core (`#0A0612`) behind the curling tendrils so the bright violet filaments pop with true dark-to-bright value range instead of one mid-lavender wash, and (c) replacing `SPRITE k == 18` implosion dots in `fx_death_beats.gd:_implode` with an authored inward-pull flipbook.
   - Fix on `main`: add an authored Eclipse snap flash flipbook (`godot/fx/atlases/cores/flash_eclipse/flash_eclipse_{color,flow,thickness}.png`, white-violet heart with white-gold corona) spawned from `godot/fx/fx_death.gd:_core_flash_inner` (line 6888) timed to `fx.dim_scene`; extend `godot/fx/layers/core.gd:CORE_FLIPBOOK` (`GUTTER` branch, lines 244 to 257) so `core_eclipse` drives true near-white (`V > 95%`) + `accent` white-gold highlights at `thick.r > 0.7` and deep near-black (`#0B0714`) at the collapsing center; replace `fx.spr(..., 18)` in `godot/fx/fx_death_beats.gd:_implode` (line 508) with an authored flipbook via `godot/fx/layers/book.gd`.

### 4. Glasswright `I15_11` (Ithar / `ithar`, cruiser)

Clips: `3303_glasswright_death_cam170_12dd6fa1.mp4` and `3303_glasswright_death_cam26_12dd6fa1.mp4`.

1. **Heat range (washed-out pale grey-teal mist, almost zero chromatic prism range or incandescent flash):**
   - `cam26 f000` `(500..860, 350..640)`: intact blown-glass twin hull (no death VFX; jewel panels on hull only).
   - `cam26 f015` and `f030` `(501..781, 350..580)`: **almost zero visible tell** on `I15_11` (`f015` / `f030` show barely perceptible seam highlight `#BED8B3` / `#B0CF7F` on hull glass; no racing white fracture lines read at either cam 170 or cam 26).
   - **Core peak `cam26 f053` to `f062` `(670..830, 490..640)` (over dark space, excluding bare white hull):** `f053` core `#B2B8C1` (H216 S8% V76%), mid `#84929C` (H205 S15% V61%), edge `#63768C` (H212 S29% V55%); `f058` core `#B2B9C1` (H212 S8% V76%), mid `#899BA4` (H200 S16% V64%), edge `#6C798D` (H216 S23% V55%); `f062` core `#9BB0B6` (H193 S15% V71%), edge `#627285` (H213 S26% V52%). Instead of a brilliant white stored-light burst with vivid spectral rainbow edges (`deaths_and_hits.md`: *"a white core with a rainbow fringe, the only coloured flash in the game"*), the core reads as **desaturated grey-blue fog (Saturation 8% to 29%, Value 52% to 76%)**.
   - `cam26 f075` `(500..823, 360..677)`: core completely gone; only bare drifting glass chunks and dull matte grey shards (`#E1D9D3 -> #9D9596`, zero lingering stored-light glow inside the tumbling shards).
2. **Separate layers:** At `f053..f062`, the `PILOT.GLASS` flash (`lw_flash_glasswright_death`) and core (`lw_core_glasswright_death`) blend into one soft milky grey-aqua cloud across the twin hulls (Crop 3, bottom row). There is no sharp blinding white prism spike at `f053` separating the flash from the expanding dispersion veil, and the flying shards (`f053..f075`) look like opaque dull grey rock chips rather than luminous refracting crystal panes catching stored light.
3. **Smoke colour apart from the fire:** Glasswrights intentionally have zero smoke (`death.smoke = 0.0`, no fire, no soot). The irony is that because `lw_core_glasswright_death` renders as soft low-saturation grey-teal fog (`#B2B8C1 -> #63768C`), **it looks like pale grey smoke** rather than sharp stored light and prismatic glass shatter!
4. **What is missing and which authored layer fixes it:**
   - Missing: (a) visible racing white fracture lines on the glass hull during the `f015..f044` tell, (b) a crisp, high-intensity pure-white (`#FFFFFF`) burst flash with tight caustic rays at `f053`, (c) genuine spectral rainbow dispersion (emerald `#40F0A8`, cyan `#38D8FF`, magenta-violet `#D868FF`, gold `#FFE066`) along sharp refraction filaments rather than soft grey-teal cloud alpha, and (d) translucent glowing crystal shard meshes whose edges fade slowly after `f065` instead of matte grey chunks.
   - Fix on `main`: replace the soft cloud-like `godot/fx/atlases/layer_pilots/lw_core_glasswright_death/lw_core_glasswright_death_{color,flow,thickness}.png` and `lw_flash_glasswright_death_*` with sharp Blender-rendered caustic/prism ray and faceted light-burst flipbooks; raise `GLASS` branch intensity and spectral contrast in `godot/fx/layers/core.gd:CORE_FLIPBOOK` (lines 231 to 243) and `godot/fx/layers/pilot.gd` (`PILOT.GLASS` shader/bindings) so the center hits `#FFFFFF` and outer rays carry saturated RGB dispersion instead of grey mist; and upgrade glass shard material emission/translucency in `godot/fx/layers/debris.gd` (`lw_debris_glasswright_death/glass_lattice_rib_01..03.glb`) so tumbling shards visibly carry fading stored light at `f055..f090`.

### 5. Sunward Wing Death (`voidsworn` strike craft squadron)

Clips: `3303_wing_death_cam170_12dd6fa1.mp4` and `3303_wing_death_cam26_12dd6fa1.mp4`.

1. **Heat range (3-frame muted peach-orange blip, zero white flash, zero dark soot):**
   - `cam26 f000` `(597..739, 294..376)`: 3 intact strike craft (no explosion yet; dark steel craft `#726962 -> #242526`).
   - **Core peak `cam26 f001` `(612..633, 348..375)` (`21x27 px`, 1 frame after trigger):** peak `#DAB697` (H28 S31% V85%), core `#D6AF81` (H32 S40% V84%), mid `#BD7535` (H28 S72% V74%), edge `#7B4423` (H22 S72% V48%). Zero white-hot flash pixel (`V <= 85%`) and Hue stays locked in `22..32 deg`.
   - `cam26 f002` `(610..635, 348..377)`: cools straight to dull amber-brown (`core #C9813B`, mid `#8E4721`, edge `#5E2F2A`).
   - `cam26 f003` `(614..623, 358..367)`: already gone (`core #9E938E`, edge `#2C2220`, only 60 faint pixels).
   - `cam26 f015` `(590..610, 354..374)`: only 2 tiny 3 px tumbling debris specks (`#9E7D5E`, 34 px total).
   - `cam26 f030` and `f075` `(590..690, 310..400)`: empty blue-grey skybox (`#182739`), zero effect.
   - At `cam170 f001..f002` `(630..650, 355..375)`: a 10 px muted orange dot, gone by `f004`.
2. **Separate layers:** All 3 strike craft disappear instantaneously on the same frame (`f001`) into ONE tiny 22 px orange puff (`core_wing` via `fx_death.gd:_wing_flash` line 4546, lifetime `0.16 s`) and 2 microscopic flecks (`f003..f018`). There is **no single-frame white flash spark** (`deaths_and_hits.md`: *"A single-frame spark and a puff, under 40 px"*), **no staggered loss across the 3 craft**, **no visible corkscrew smoke trail**, and the tiny `fx.spark` call in `fx_death_beats.gd:corkscrew` (line 334) is an untextured analytic `STREAK k == 8` line.
3. **Smoke colour apart from the fire:** Completely invisible. `fx_death_beats.gd:corkscrew` (line 331) calls `_wisp(..., density = 0.4)` which multiplies by Sunward's `death.smoke = 0.1` inside `DAMAGE_PLUME.set_gas` (`density = 0.4 * 0.1 = 0.04` and `reach = L * 0.14 * sqrt(0.1)`), reducing the smoky corkscrew to invisible zero-contrast pixels over dark space (`cam26 f004..f015`, Crop 4 top row).
4. **What is missing and which authored layer fixes it:**
   - Missing: (a) a crisp 1-to-2-frame white-hot pinpoint flash (`#FFFFFF`) at `f001` before the orange puff expands, (b) hot-white-to-yellow-to-orange-to-charcoal thermal contrast inside `core_wing` (uncapped heart + dark soot tail), and (c) a genuinely readable compact cool-grey/charcoal corkscrew smoke wisp (`#3A3E46`, lasting `0.45 s`) plus authored micro-ember burst (replacing `STREAK k == 8`).
   - Fix on `main`: spawn `flash.gd:contact_pop` (`lw_muzzle_pop`, bright white-gold, 2 frames, `<= 28 px`) alongside `core.death_body(..., "wing")` in `godot/fx/fx_death.gd:_wing_flash` (line 4543); rebake `godot/fx/atlases/cores/core_wing/core_wing_{color,flow,thickness}.png` with a sharp white-hot cell 0..2 core and cooling dark-soot cells 8..15; and in `godot/fx/fx_death_beats.gd:corkscrew` (lines 318 to 335), pass a dedicated minimum visible smoke amount (`maxf(dsmoke(s), 0.35)`) with cool-grey `DAMAGE_PLUME` tint (`#42464E`) and replace the `fx.spark` line with an authored ember flipbook (`lw_impact_embers` via `book.gd`).

### 6. Deathless Ring Station Fall (`station_fall`, `deathless` holder)

Clips: `3303_station_fall_cam170_12dd6fa1.mp4` and `3303_station_fall_cam26_12dd6fa1.mp4`.

1. **Heat range (single muted peach-orange tower patch at cam 170; almost invisible dark-rust sliver at cam 26; zero white-hot core or soot):**
   - `cam170 f000` `(600..779, 220..479)` and `cam26 f000` `(400..819, 100..648)`: powered station with bright blue window bands (`#00579F -> #011E3A`). Lights cut cleanly on `f001`.
   - **Fire onset and peak `cam170 f007..f012` `(662..713, 198..247)` (upper-right tower rim):** `f007` core `#CFA673` (H33 S44% V81%), mid `#C29368`, edge `#502E2E`; `f010` peak `#F4B269`, core `#D1A26E` (H32 S47% V82%), mid `#C89057` (H30 S56% V78%), edge `#9D672D` (H31 S71% V62%); `f012` core `#C4916D` (H25 S44% V77%), edge `#814926` (H23 S71% V51%). The entire burst stays stuck in Hue 23 to 34 deg, Value 51% to 82%: one flat matte-orange smudge with zero white-hot flash and zero black soot.
   - **Close-up `cam26 f006..f008` `(790..829, 512..575)`:** because `FRAGMENTS.station_sites(station, 3)` places the 3 blast points behind the central tower from cam 26's angle, **almost nothing is visible up close** except a tiny `39x63 px` occluded dark-rust sliver behind the lower-right tower flank (`f007` core `#8D746C` V55%, mid `#532C25` H9 S55% V33%, edge `#402926` V25%; `f008` core `#4E2D28` V31%), already gone by `f010`!
   - `cam170 f015` `(664..713, 195..240)`: dying dull tan-brown wisp (`core #AC9C8C` V67%, mid `#83675A`, edge `#492821` V29%). `cam26 f015`: ZERO visible fire or smoke.
   - `cam170` & `cam26` `f030` and `f075`: completely static dark station (`NONE` across the entire station silhouette; zero smoke, zero fire, zero secondary pops, zero embers for the final 2.8 seconds of the 3.5 s clip!).
2. **Separate layers:** Only ONE layer draws (`core_station` via `fx_death.gd:station_fall` line 4515, 3 sites spaced `0.22 s` apart with `beat = 1.0, 0.36, 0.36`, lasting only `0.46 s` each). There is **no flash layer**, **no ember/spark spray**, **no visible debris shower** (4 tiny `0.34`-size chunks per site are buried inside the giant station mesh), and **no smoke plumes**. A massive ring station falling plays out in `0.50 s` as one small dull-orange patch on one tower rim!
3. **Smoke colour apart from the fire:** **Completely absent (0 pixels).** In `godot/fx/fx_death.gd:station_fall` (lines 4505 and 4516):
   ```gdscript
   var amount := FLOOK_W.smoke(faction)
   ...
   DAMAGE_PLUME.puff(fx, faction, p, n, at + 0.12, 8.0 * beat, 1.6, amount, n * 1.4)
   ```
   Because this ring station's holder faction is `"deathless"`, `FLOOK_W.smoke("deathless")` reads `0.0` from `faction_looks.json`, so `DAMAGE_PLUME.puff` returns `null` immediately! Even though `core.death_body(..., station = true)` was fixed in Run 2 to force warm industrial `FLAME` mode, `station_fall` still uses `deathless`'s `smoke = 0.0` and `tint = deathless violet`, killing all station smoke completely!
4. **What is missing and which authored layer fixes it:**
   - Missing: (a) a real multi-beat industrial station blowout (staggered deck/ring/tower detonations over `1.5 to 2.5 s`, placed on visible outer ring/tower faces so cam 26 is not staring at an empty wall), (b) blinding white-yellow flash cards (`lw_flash_sunward_heavy_hit`) ahead of each core burst, (c) full white -> yellow -> orange -> crimson -> black-soot thermal range in `core_station`, (d) thick billowing cool-grey/dark-charcoal industrial smoke plumes (`#2A2D33` to `#565B64`) rising and lingering through `f030..f104`, and (e) larger authored structural debris chunks and hot ember sprays (`lw_impact_embers` / `lw_sparks_sunward_heavy_hit`).
   - Fix on `main`:
     - In `godot/fx/fx_death.gd:station_fall` (lines 4490 to 4521): force industrial fallback faction `"voidsworn"` (or explicit `amount = 0.85` and warm `tint = FLOOK_W.core(FLOOK_W.FALLBACK)`) for `DAMAGE_PLUME.puff` and `fx.light` so Deathless stations actually emit heavy dark-grey industrial smoke (`godot/fx/atlases/layer_pilots/lw_smoke_sunward_heavy_hit/lw_smoke_sunward_heavy_hit_{color,flow,thickness}.png` or `death/capital/vent` with neutral charcoal tint `#2C3036`); increase site count to 5 to 6 staggered over `1.6 s` with camera-facing/outer-ring bias in `FRAGMENTS.station_sites`; add `flash` (`lw_flash_sunward_heavy_hit`) and `embers` (`lw_sparks_sunward_heavy_hit`) per blowout beat; and scale `DEBRIS.shed` chunks up to readable industrial plate sizes (`0.9 to 1.6`).
     - Rebake `godot/fx/atlases/cores/core_station/core_station_{color,flow,thickness}.png` with a bright white-yellow inner core in cells 0 to 8 and dark charcoal soot billow in cells 7 to 15, paired with the `core.gd` `flame_grade` heart-uncap fix above.

---

## Clip Window, Core Timing, and Next Capture Run (Board 13:47Z Extra Asks)

### (1) Exact Frame of Authored Core and Flash per Row (`bench_log.txt`, `death_core_at`, and `["core", 0.06/0.20/0.45]`)

Note on `clips_12dd6fa1/bench_log.txt`: because `godot/bench/look_moments_3303_clip.json` anchors volley rows on `["impact", 0.9, 105]` and wing/station rows on `["event", 0.0, 105]` (no `"core"` window), `bench_log.txt` does not log `fx.death_core_at` for the volley clips (only `c3303_wing_death_clip: death call at 1.22` at lines 62, 116, and 123). Every core frame below was read directly off the 105 decoded clip frames and cross-checked against `godot/fx/fx_death.gd:DeathTimeline` (lines 91 to 110: cruiser `cut 1.38 + core_delay 0.28 = 1.66 s` after kill; capital `cut 2.00 + core_delay 0.28 = 2.28 s` after kill) and the earlier 3303 still run on `voidsworn-relay-2` `pc-out-3303r2` (`2a1b035c`, `godot/bench/look_moments_3303.json` rows at `["core", 0.06/0.20/0.45]` after `fx.death_core_at`, reviewed in `look_3303_r2.md`: Meridian `core - impact = 2.666 s`, Glasswright `2.667 s`, Hullbreaker `3.299 s`, Eclipse `3.317 s`). Since volley clips start at `impact + 0.90 s` (`f000`) and the kill lands at `impact + 1.00 s` (`f003`), frame `N` is `impact + 0.90 + N/30` seconds:

| Row | `death_core_at` (rel. to impact / event) | Clip frame of `death_core_at` | Visible authored core frames | Authored flash frame | 3303 still offsets (`+0.06 / +0.20 / +0.45 s`) in clip | Covered by 105f MP4? | Why the 6 extracted stills (`f000, f015, f030, f050, f075, f104`) missed or hit it |
|---|---|---|---|---|---|---|---|
| `c3303_meridian_death_clip` (`H9_23`, cruiser) | `impact + 2.66 s` (`kill + 1.66 s`) | `f053` (`+1.76 s`) | `f053` to `f065` (peak `f053..f055`; `8,226 px` jump at `f053`) | **None spawned** (`fx_death.gd:6888` skips `hegemony`) | `f055` / `f059` / `f066` | **YES** | **MISSED:** `f050` is 3 frames BEFORE `death_core_at` (`f053`), and `f075` is 3 frames AFTER the `0.66 s` core finished (`f072`). That is why the PC operator saw only `f030` tell sparks and `f050` crack glow on Meridian stills. |
| `c3303_hullbreaker_death_clip` (`C19_51`, capital) | `impact + 3.30 s` (`kill + 2.30 s`) | `f072` (`+2.40 s`) | `f072` to `f087` (peak `f073..f076`; `23,174 px` jump at `f072`) | **None spawned** (`fx_death.gd:6888` skips `corsair`) | `f074` / `f078` / `f085` | **YES** (core covered; impact and late secondaries clipped) | **HIT:** `f075` lands squarely on the orange core peak. |
| `c3303_eclipse_death_clip` (`D22_23`, capital) | `impact + 3.30..3.32 s` (`kill + 2.30 s`) | `f072` (`+2.40 s`; full bloom `f074`) | `f072` to `f089` (peak `f074..f076`; `55,081 px` at `f076`; scene dim `f079`) | **None spawned** (`fx_death.gd:6888` skips `deathless`) | `f074` / `f078` / `f086` | **YES** (core covered; impact and late secondaries clipped) | **HIT:** `f075` lands squarely on the violet tendril peak. |
| `c3303_glasswright_death_clip` (`I15_11`, cruiser) | `impact + 2.66 s` (`kill + 1.66 s`) | `f053` (`+1.76 s`) | `f053` to `f067` (peak `f053..f059`; `13,219 px` jump at `f053`) | `f053` (`lw_flash_glasswright_death` via `fx_death.gd:6892, 6904`, merges into grey-teal core) | `f055` / `f059` / `f066` | **YES** | **MISSED:** exact same cruiser gap as Meridian (`f050` too early by 3 frames, `f075` too late by 8 frames). |
| `c3303_wing_death_clip` (Sunward wing) | `event + 0.00 s` (`death call at 1.22`, next step) | `f001` (`+0.03 s`) | `f001` to `f003` (`384..480 px`, gone by `f004`; `0.16 s` life) | **None spawned** (`fx_death.gd:_wing_flash` spawns core only) | `event +0.02 / +0.06 / +0.12 s` = `f001` / `f002` / `f004` | **YES** (first 3 frames only; `f004..f104` empty) | **MISSED:** `f000` is intact craft; `f015` is 12 frames after the fireball died. |
| `c3303_station_fall_clip` (Deathless ring station) | `event + 0.00 / 0.22 / 0.44 s` (3 sites, `0.46 s` each) | `f001` / `f007` / `f013` | `cam170`: `f006..f017` (peak `f010..f013`); `cam26`: `f006..f009` only | **None spawned** (`fx_death.gd:station_fall` spawns core only) | `event +0.06 / +0.26 / +0.50 s` = `f002` / `f008` / `f015` | **YES** (first 17 frames only; `f018..f104` static dark) | **MOSTLY MISSED:** `cam26` 4-frame sliver (`f006..f009`) sits completely between `f000` and `f015`; `cam170` `f015` catches only the dying rim tail. |

### (2) Off-Window vs Too Small/Dim vs Missing (with Authored Asset and File on `main`)

None of the six authored cores fired outside the 105-frame MP4 window (every core lands inside `f001..f089`), though the **torpedo impact** (`impact + 0.00..0.90 s`) is off-window before `f000` on all 4 volley rows, and **late capital secondaries** (`kill + 2.75..6.20 s` = `impact + 3.75..7.20 s`) run past `f104` (`impact + 4.40 s`). Inside the clips themselves, here is the exact breakdown for every row that misses or barely shows fire, flash, or smoke:

- **Meridian `H9_23` (Directorate):**
  - *Not off-window in the MP4 (only missed by the 6 still samples `f050` / `f075`).* Note that Directorate (`hegemony`, `death.style = "arc"`) is designed by RULEBOOK 6.10 to use cool blue-white plasma/arcs rather than yellow-orange-red fire.
  - **Missing flash layer:** `godot/fx/fx_death.gd:_core_flash_inner` (line 6888) only spawns a `flash` flipbook for `[PILOT.SUNWARD, PILOT.GLASS]`, skipping `hegemony`.
  - **Too dim/translucent core:** `godot/fx/layers/core.gd:CORE_ATLASES["meridian_cruiser"]` (lines 83 to 88) borrows cells 6 to 14 of `godot/fx/atlases/death/cruiser/cool_{color,flow,thickness}.png` in `GUTTER` mode, reading as soft powder-blue mist (`#A1A4B3 -> #5A748F -> #42566D`) rather than an intense blue-white core burst.
  - **Missing smoke column:** `godot/fx/fx_death.gd:_big_core` (line 5773) skips `_queue_body_puff` whenever `s.hull.destruct_v2` is non-empty, and the thin `split_gas` cards (`godot/fx/atlases/death/cruiser/vent_color.png` via `godot/fx/fx_damage_plume.gd`) leave no readable smoke column after `f062`.
- **Hullbreaker `C19_51` (Corsair):**
  - **Missing flash and core ember layers:** `godot/fx/fx_death.gd:_core_flash_inner` (line 6888) omits `corsair`, and `fx_death.gd:5782` (`_burn_split_sparks`) burns RNG without spawning sparks.
  - **Too dim/flat heat range (no white-hot or yellow heart):** `godot/fx/layers/core.gd:CORE_FLIPBOOK` (`flame_grade`, lines 148 to 154 and 218 to 230) caps red at `1.08` and crushes green/blue, while `godot/fx/atlases/cores/core_hullbreaker/core_hullbreaker_thickness.png` drops `thick.r` near zero after cell 4.
  - **Missing smoke column:** `godot/fx/layers/core.gd` (line 508) forces `soot = 0.0`, and `godot/fx/fx_death.gd:_big_core` (line 5773) skips `_queue_body_puff` on `destruct_v2` hulls, leaving zero dark soot after `f086`.
- **Eclipse `D22_23` (Deathless):**
  - **Missing white-gold snap flash:** `godot/fx/fx_death.gd:_core_flash_inner` (line 6888) skips `deathless`.
  - **Too narrow value range (dim peak, no dark core):** `godot/fx/atlases/cores/core_eclipse/core_eclipse_{color,flow,thickness}.png` in `core.gd` `GUTTER` mode (lines 244 to 257) stays in `V = 25%..77%` lavender without a bright white-gold snap or dark obsidian core.
  - **Missing smoke/mist:** `godot/fx/faction_looks.json` sets `deathless.death.smoke = 0.0`.
- **Glasswright `I15_11` (Ithar):**
  - *Not off-window in the MP4 (only missed by the 6 still samples `f050` / `f075`).*
  - **Too dim/desaturated flash and core:** both `godot/fx/atlases/layer_pilots/lw_flash_glasswright_death/lw_flash_glasswright_death_{color,flow,thickness}.png` (`fx_death.gd:6892, 6904`) and `lw_core_glasswright_death/lw_core_glasswright_death_{color,flow,thickness}.png` (`core.gd:489`) fire at `f053`, but blend into pale grey-teal fog (`S = 8%..29%`, `V = 52%..76%`) instead of a blinding white caustic burst with vivid rainbow rays.
  - **Too dim tell and shards:** fracture web (`fx_death_beats.gd:91`) barely reads at `f015..f044`, and glass debris (`godot/fx/layers/debris.gd`, `lw_debris_glasswright_death/glass_lattice_rib_01..03.glb`) loses stored-light glow immediately.
- **Sunward Wing Death:**
  - **Missing flash layer:** `godot/fx/fx_death.gd:_wing_flash` (line 4543) spawns only `core.death_body(..., "wing")` with no `flash.gd` pinpoint.
  - **Too small, brief, and dim core:** `godot/fx/atlases/cores/core_wing/core_wing_{color,flow,thickness}.png` runs only `0.16 s` (`f001..f003`, `21x27 px` at cam 26, `10 px` at cam 170, capped at `#D6AF81`).
  - **Too dim (invisible) smoke trail:** `godot/fx/fx_death_beats.gd:corkscrew` (line 331) spawns `DAMAGE_PLUME.puff` (`death/cruiser/vent_color.png`) with `density = 0.4 * 0.1 = 0.04`, completely invisible.
- **Deathless Ring Station Fall:**
  - **Missing flash and ember layers:** `godot/fx/fx_death.gd:station_fall` (lines 4508 to 4520) spawns neither.
  - **Missing smoke layer (hard bug):** `godot/fx/fx_death.gd:station_fall` (lines 4505 and 4516) passes `amount = FLOOK_W.smoke("deathless") = 0.0` to `DAMAGE_PLUME.puff`, which returns `null` on `fx_damage_plume.gd:52`.
  - **Too small, dim, and occluded at cam 26:** `FRAGMENTS.station_sites(station, 3)` (`fx_death.gd:4490`) hides the 3 blast points behind the central tower from cam 26 (leaving only a `39x63 px` sliver at `f006..f009`), while `godot/fx/atlases/cores/core_station/core_station_{color,flow,thickness}.png` is capped by `22.0 * beat` and `flame_grade` (`body_cap = 1.08`), ending at `f017`.

### (3) Should the Next Clip Run Start at Impact and Run 5 s?

- **YES for the four volley ship rows (`Meridian`, `Hullbreaker`, `Eclipse`, `Glasswright`): start at `["impact", 0.0, 150]` (5.0 s at 30 fps).**
  - Starting at `impact + 0.0 s` (instead of `impact + 0.9 s`) captures the torpedo impact (`f000..f020`), the kill blow at `1.0 s` (`f030`), the full tell and break (`f071` cruiser / `f090` capital), the core flash and fireball (`f080..f100` cruiser / `f098..f118` capital), AND 1.0 to 2.3 s of post-core smoke and early secondaries through `5.0 s` (`f150`) in one continuous take so Ryan can judge hit vs death heat and smoke separation directly.
  - Also update the clip still-extractor to grab frames anchored to `death_core_at` (for example `core-3, core, core+2, core+6, core+14, core+30`) instead of fixed `f000, f015, f030, f050, f075, f104`, so cruiser cores (`f053..f065` here) are never straddled and skipped in still previews.
- **Keep shorter event-anchored windows for the two non-volley rows:**
  - **Sunward wing death:** `["event", 0.0, 45]` (**1.5 s**, 45 frames; 5.0 s would be > 4 s of empty sky), with stills at `f000, f001, f002, f004, f008, f015`.
  - **Deathless ring station fall:** `["event", 0.0, 105]` (**3.5 s**, 105 frames) is enough once the staggered 1.6 s blowouts and lingering smoke are fixed (use 5.0 s / 150 frames only if post-fall smoke is tuned to linger past 3.5 s), with stills at `f000, f004, f008, f015, f030, f060`.

---

## What Is Good

1. **All five Run 1 core defects stayed fixed in motion:** Zero flat beige cutout stickers on Hullbreaker or Sunward wing, zero giant white bullseye ring on Meridian, zero chalky white-out on Eclipse, zero giant grey wall on station fall, and zero invisible Glasswright core.
2. **Ship breakups and exposed 3D interiors look solid and cinematic:** Meridian's 3-piece module split (`f045..f104`), Hullbreaker's torn industrial midsection (`f064..f104`), Eclipse's stern ring shearing off (`f064..f104`), and Glasswright's twin-hull shatter (`f053..f104`) all separate cleanly into uneven ragged pieces with detailed interior decks and frames (no straight slices, no hollow cardboard husks).
3. **Pre-break tells work well on metal capitals and cruisers:** Meridian (`f025..f044`), Hullbreaker (`f030..f062`), and Eclipse (`f030..f062`) build real tension before the hull snaps, and their running lights / station blue window lights cut out cleanly.
4. **Eclipse's authored tendril shape (`core_eclipse`) has genuine faction personality:** In motion (`f074..f084`), the curling void filaments read unmistakably as Eclipse rather than generic fire; they only need true white-gold/black value contrast and a crisp snap flash to sing.
5. **No frame-drop glitches, quad clipping, or alpha-box seams:** All 12 clips render cleanly at 30 fps across both cameras with soft edges and zero black boxes.

---

## Ship Hull Check (Board 06:20Z Dec 8 Rule)

- **Scope and ship reference images:** Issue #3303 and `opus/issue-3303-clips` (`12dd6fa1`) are an effects-only look with zero ship mesh, hull texture, or hardpoint changes (`### Ships` remains `n/a` under Ryan's bar). Neither issue #3303 nor PR #3365 names any ship reference images (only `contrib/neon/specs/sweep_6_9a.md`, the Blender VFX core sheets `contrib/neon/evidence/issue_3303_cores_crops.png` / `issue_3303_cores_sheet.png`, and the authored FX atlases under `godot/fx/atlases/`).
- **Cam 26 check of all pre-existing installed ships visible in the `1280x818` `f000` native stills** (all hulls are pre-existing on `main`, untouched by issue #3303; zero turret-on-vent, zero stacked/jutting bow plate boxes, and zero short-stopping armour courses observed):
  - `H9_23` (`stills/c3303_meridian_death_clip__c26_f000.png`): forward dorsal turret base `(490..545, 430..480)` and aft dorsal turret base `(685..735, 240..280)` sit on raised armored deck plinths (no vent, grate, or louvre field under mounts); bow `(435..500, 515..585)` and hull plate courses `(440..790, 240..570)` meet flush with no stacked/jutting plate boxes or short-stopping courses.
  - `C19_51` (`stills/c3303_hullbreaker_death_clip__c26_f000.png`): port forward turret `(145..390, 345..455)`, port mid turret `(300..515, 200..340)`, central launcher `(490..685, 215..355)`, starboard forward/mid/aft twin turrets `(545..655, 445..660)`, `(650..770, 300..455)`, `(735..850, 260..375)`, and aft dorsal turret `(720..815, 95..175)` sit on dedicated raised barbettes or armored plinths (no vent, grate, or louvre field under mounts); patchwork flank courses `(615..925, 235..710)` and upper deck courses `(80..880, 140..710)` seat flush along the frame (bow extends past the lower-left edge of cam 26 `f000`).
  - `D22_23` (`stills/c3303_eclipse_death_clip__c26_f000.png`): aft dorsal turret base `(490..625, 315..410)` and forward dorsal turret base `(615..725, 205..300)` sit on raised rounded plinths (no vent, grate, or louvre field under mounts); bow spine `(725..865, 145..265)` and stern ring / hull plate ribs `(55..855, 145..710)` run continuously with no stacked/jutting plate boxes or short-stopping courses.
  - `I15_11` (`stills/c3303_glasswright_death_clip__c26_f000.png`): center bridge mount `(540..640, 345..400)` sits cleanly on its arched glass strut; twin blown-glass bows `(385..460, 445..520)`, `(525..605, 495..585)` and twin hulls `(385..830, 225..585)` show no turret-on-vent, no stacked bow boxes, and no short-stopping plate courses.
  - `voidsworn|fighter` squadron (`stills/c3303_wing_death_clip__c26_f000.png`, `(597..739, 294..376)`): compact wedge craft with no vent-mounted turrets, no stacked bow boxes, and no short-stopping plate courses.

---

## Ryan's bar

### All visuals

- 1. FAIL: In 30 fps motion, the death explosions read as flat one-colour puffs (peach-orange on Hullbreaker/wing/station, powder-blue on Meridian, grey-teal on Glasswright) without white-hot flash cores, embers, or separate dark smoke, falling short of realistic, cinematic explosions.
- 4. PASS: Ship hulls, torn interiors, and station structures remain solid and detailed through every breakup with no empty-looking husks.
- 5. FAIL: Hullbreaker's floating single-hue orange cloud, Meridian's faint blue steam, Glasswright's grey mist, and the ring station's 0.5 s hidden tower smudge do not feel like major weighty explosions happening to those ships and stations.
- 7. FAIL: Hullbreaker's core fireball floats off the port bow over empty space instead of erupting from the hull break, and Meridian's `cam170` `RIBBON k == 6` needles stab 30 to 40 px off the hull into space.
- 12. FAIL: The ring station blowout is tiny relative to the massive station (barely a hidden 39x63 px sliver at cam 26) and dies in 0.5 s, while Meridian's 64 px lightning floor projects oversized needles far outside the cruiser at cam 170.
- 14. FAIL: Up close at cam 26, the missing flash layer, capped single-band orange/blue/teal heat range, zero smoke plumes, and occluded station fire are immediately exposed.

### Ships

- n/a

### Effects

- 2. FAIL: RULEBOOK 6.9a fails on visible plain code-drawn effects still active in these death clips: `RIBBON k == 6` analytic lightning needles on Meridian (`fx_death.gd:5982`), `RIBBON k == 0` straight tether cable lines on Hullbreaker (`fx_death_beats.gd:472`), untextured `STREAK k == 8` sparks, and `SPRITE k == 18` implosion dots.
- 3. FAIL: Meridian `cam170` `f045..f056` `(590..666, 355..418)` displays 3 to 7 straight dotted white needle lines shooting out from the hull (from `RIBBON k == 6`'s analytic forks at `rf = 64.0`), directly violating no straight-line sparks/needles.
- 6. FAIL: Single-band orange/blue/teal clouds with no incandescent flash-to-soot separation, no ember burst, and no distinct cool-grey or charcoal smoke plumes read as flat tinted puffs rather than clean, weighty space explosions.

### Sound and screens

- n/a
