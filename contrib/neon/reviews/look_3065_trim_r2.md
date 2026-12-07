# Neon look review: issue #3065 trim + mask pilot (run 2)

Verdict: FIX FIRST

Item: issue #3065 (trim packet, R554), PR #3092 head `54c6f8e9` (`claude/project-thread-n8s1ya`) vs control `main` `b10a15de`.
Relay: `pc-out-3065r2` (`d4508ef71e04d7fccd861948bb6fa75bf9bdc422`), folder `trim_20261207_r2_54c6f8e9`, job `OPUS3065_TRIM.bat`, `summary.md` COMPLETE, `script_errors.txt` empty, `head/look.txt` 0 warnings.
Pilot side copies (`relay_in/pc-in-3065r1`, 16-sample cloud bake built from `abfa76ac7`): note that `V16_37` and `I15_11` in `pc-in-3065r1` carry Stage A pre-r22 / cane-rib geometry rather than `b10a15de`'s installed meshes. Macro mesh differences from that build-sheet gap are not counted as trim-shader bugs below.

Pixel coordinates for `look_bench` 3-frame strips (`2880x638`, three `960x540` cells above the caption bar) are given in cell-local pixels (`0..959`, `0..539`) with strip `x` noted in parentheses. Probe coordinates are in native `1920x1080`.

## Problems

### 1. BLOCKING: Death wreck chunks lose all triplanar trim detail on breakup (double-scaled vertex space)
- **Ship:** `V16_37` (Sunward Crusade Vigil) and `I15_11` (Glasswrights Prism)
- **Row / camera / frame / pixel box:**
  - `V16_37`, `t3065_V16_37_death`, cam 26, frame 3 (`+2.0s`, cell 2): bow chunk `x=335..465, y=315..438` (strip `x=2255..2385`), mid-hull chunks `x=415..565, y=225..345` (strip `x=2335..2485`), stern chunk `x=480..625, y=145..275` (strip `x=2400..2545`).
  - `V16_37`, `t3065_V16_37_death`, cam 170, frame 3 (`+2.0s`, cell 2): breakup silhouette `x=455..535, y=200..280` (strip `x=2375..2455`).
  - `I15_11`, `t3065_I15_11_death`, cam 26, frame 3 (`+2.0s`, cell 2): separated bow chunks `x=285..485, y=300..445` (strip `x=2205..2405`) and aft twin-hull chunks `x=355..635, y=140..360` (strip `x=2275..2555`).
- **What reads worse than control:** Compare `V16_37` head `t3065_V16_37_death__c26` frame 1 (`+0.6s`) and frame 2 (`+1.2s`) against frame 3 (`+2.0s`), and head frame 3 against control frame 3. While intact, `V16_37` shows crisp forged-iron hammered grain, scuffs, and edge-wear flakes across the plating. The instant the hull separates into wreck chunks in frame 3, every outer hull chunk (bow, mid-hull, stern) turns into smooth, flat, clay-like grey/taupe with zero hammered grain, zero scuffs, and zero chipped wear. Even at cam 170, the broken bow and stern chunks pop noticeably smoother and flatter grey than the intact pilot hull and control's wreck chunks. On `I15_11`, the hammered-glass normal detail (`tm_d2`) is lost the same way on breakup.
- **Likely cause:**
  - `godot/fx/fx_death.gd` `_cut_surface()` (line 3296: `var vl = xf * v`) bakes wreck piece vertices into ship-root space where the fitted hull length scale (`L`, about `14.5` units for Cruisers) and node rotation are already applied.
  - `godot/fx/fx_death.gd` `_prepare_wreck_surface()` (lines 2679-2683) restores part space by setting `wreck_part_space = true`, `wreck_to_part = pose.affine_inverse()`, and `wreck_normal_to_part = pose.basis.transposed()`, but only when `code.contains("uniform bool wreck_part_space")` (which `godot/fx/fx_hull.gd` `EXTERIOR`, lines 154-159, implements for standard hulls).
  - `godot/render/trim_mask_material.gd` (`SHADER_CODE`, `vertex()`, lines 70-73) does not declare or apply `wreck_part_space` / `wreck_to_part` / `wreck_normal_to_part` and runs `tm_p = VERTEX * tm_length; tm_n = NORMAL;` directly on the already-scaled wreck vertices. Multiplying by `tm_length` (`14.5`) a second time shrinks the box-projected trim coordinates by roughly 14.5x linearly (~210x in area), forcing every `tm_tri()` sample into its flat lowest mipmap level and rotating `tm_n` into the wrong basis.

### 2. BLOCKING: `I15_11` loses its stained-glass pigment on death power-down and loses the pre-break glass fracture web
- **Ship:** `I15_11` (Glasswrights Prism)
- **Row / camera / frame / pixel box:**
  - `I15_11`, `t3065_I15_11_death`, cam 26, frame 1 (`+0.6s`, cell 0): hull glass panes `x=320..625, y=140..405`.
  - `I15_11`, `t3065_I15_11_death`, cam 26, frame 2 (`+1.2s`, cell 1): hull glass panes `x=320..625, y=140..405` (strip `x=1280..1585`).
  - `I15_11`, `t3065_I15_11_death`, cam 26, frame 3 (`+2.0s`, cell 2): separated bow and aft chunks `x=305..620, y=140..410` (strip `x=2225..2540`).
  - `I15_11`, `t3065_I15_11_death`, cam 170, frames 1, 2, 3 (`+0.6s`, `+1.2s`, `+2.0s`): ship and breakup silhouette `x=445..545, y=195..295` (strip `x=445..545`, `1405..1505`, `2365..2465`).
- **What reads worse than control:**
  1. **Dead muddy glass from `+0.6s` through wreck breakup (`+2.0s`):** Compare `I15_11` head `t3065_I15_11_rest__c26` against head `t3065_I15_11_death__c26` f0/f1/f2 and against control `t3065_I15_11_death__c26` f0/f1/f2. On control, as ship power drops, the stained-glass panes keep rich reflective emerald, sapphire, amber, and violet pigment across the dying hull and into the broken wreck chunks. On head, as soon as power fades in f0 (`+0.6s`), the stained-glass panes collapse to dark muddy brown/olive-black and stay muddy dark brown/black on the separated bow and aft wreck chunks in f2 (`+2.0s`). In the port-side breakup region (`x=290..480, y=140..420`, cam 26 f2), bright green/blue glass pixels (`peak > 160`) drop from 1,984 on control to 244 on head.
  2. **Missing pre-break Glasswright fracture web (`+1.2s`):** On control cam 26 frame 2 (`+1.2s`, `x=340..610, y=145..390`) and cam 170 frame 2 (`x=455..540, y=200..280`), glowing cyan/white fracture webs crack across every stained-glass pane just before breakup. On head, zero glass fracture cracks appear; frame 2 looks almost identical to frame 1.
- **Likely cause:**
  - `godot/fx/fx_death.gd` `power_material()` (lines 4659-4663) injects `DEATH_GLASS_PIGMENT` (lines 4570-4585, which converts powered glass emission dye into reflective `ALBEDO`, low `ROUGHNESS`, and `CLEARCOAT` as `fx_power` drops) and `GLASS_WEB_FN` / `GLASS_WEB_APPLY` (lines 4591-4641, which draws the pre-break glass fracture web from `hull_emission`) only when `code.contains("uniform float hull_emission_energy") and code.contains(DEATH_LIGHTS_APPLY)`.
  - `godot/render/trim_mask_material.gd` (`SHADER_CODE`, line 167) computes `EMISSION = tint * aux.b * tm_emit;` using `tm_emit`, `tm_tint`, and `tm_aux` rather than `hull_emission_energy` and `hull_emission`. Both blocks are therefore skipped: `EMISSION` fades to zero over the dark low-value `I15_11_base.jpg` tint with no pigment preservation, and no glass fracture cracks are drawn.

### 3. NON-BLOCKING (watch for Stage B): Dark banding and blocky shadow bleed on `V16_37` 512x512 parts map
- **Ship:** `V16_37` (Sunward Crusade Vigil)
- **Row / camera / frame / pixel box:**
  - `V16_37`, `t3065_V16_37_rest`, cam 26, frame 1 (`+0.0s`): bow muzzle neck `x=340..385, y=340..385`, dorsal bridge towers `x=520..585, y=155..220`.
  - `V16_37`, probe `head/probe/V16_37_pilot_c26.png` (1920x1080): bow muzzle neck `x=1315..1360, y=565..630`, five dorsal towers `x=700..895, y=425..525`.
- **What reads worse than control:** Harsh near-black bands wrap around the bow muzzle neck and dark blocky patches sit on the sides of the dorsal bridge towers. Direct inspection of `relay_in/pc-in-3065r1/V16_37/V16_37_parts_base.jpg` (`512x512`) confirms those dark stripes and bleed patches are baked into the low-res 512x512 parts map. Separate from the Stage A pre-r22 mesh difference, verify during Stage B's 64-sample PC bake on the r22 hull whether `parts=512` holds clean on the collar and towers or needs `parts=1024` / cleaner UV margin padding (`tools/recipe/trim_mask_pilot.py`, `tools/blender/kits/shared/trim_mask.py`).

## What is good

- **Hit fragments pass on both pilot hulls (r1 blocker resolved):**
  - `V16_37` (`t3065_V16_37_hit`, cam 26 and cam 170, frames `-0.05s`, `+0.35s`, `+1.2s`): ejected chips in c26 f2 (`x=345..405, y=245..325`) carry warm Sunward forged-steel tones (`RGB=(190,182,168)` down to `(153,148,139)`, warm `R > G > B`), matching control's chips (`RGB=(163,158,149)` down to `(142,138,134)`) and `V16_37`'s own hull tint. No grey fallback, no flat white, no untextured chips.
  - `I15_11` (`t3065_I15_11_hit`, cam 26 and cam 170, frames `-0.05s`, `+0.35s`, `+1.2s`): ejected chips in c26 f2 (`x=215..365, y=115..320`) carry warm porcelain cream (`RGB=(241,234,225)`, `(219,214,207)`, `(190,185,176)`) matching the struck cane ribs plus darker teal/green-tinted glass shards (`RGB=(174,184,174)`, `(143,161,158)`, `(30,52,46)`), matching control's porcelain and glass fragments. `FRAGMENTS.row_paint()` and `TM.paint_of()` cleanly hand the pilot's `trim_plain` maps (`tm_tint`, `tm_orm`, `tm_normal`) to hit fragments.
- **Intact pilot surface look at rest and on pre-break `V16_37`:**
  - `V16_37` intact hull (`t3065_V16_37_rest`, `t3065_V16_37_hit`, `t3065_V16_37_death` f0/f1, and probe c26/c170): box-projected hammered grain, scuffs, and chipped edge wear read sharp at cam 26 with zero seams, zero z-fighting, and zero shimmer at cam 170; `V16_37` pre-break orange strain cracks (`t3065_V16_37_death` f0/f1) work cleanly on top of the pilot shader.
  - `I15_11` intact hull (`t3065_I15_11_rest`, `t3065_I15_11_hit`, and probe c26/c170): crisp porcelain ribs and hammered-glass surface relief at cam 26, matching lighting and clean silhouette at cam 170, with zero seams, z-fighting, or shimmer.
- **Lit death cut edges, interiors, and clean debris palette:**
  - On both `V16_37` and `I15_11` (`t3065_V16_37_death` f2 and `t3065_I15_11_death` f2), hot orange cut lips, slag caps, and interior deck/core glow render cleanly at the fracture faces. No white balls, no pastel sleeves, no missing-texture magenta/checkerboard, and no wrong-faction colour on any chunk or loose debris piece.
- **Texture memory savings verified on PC (RTX 5080):** `V16_37` drops from `139.4 MB` to `18.7 MB` (87% less vs 4096 control); `I15_11` drops from `38.0 MB` to `17.4 MB` (54% less vs 2048 control), with zero trim fallback warnings in `head/look.txt`.

## Coverage (every ship, row, camera, and frame checked at native size)

- **Look bench (`head/look/moments/` vs `control/look/moments/`, every cell sliced to native `960x638` and inspected with zoomed crops where needed):**
  - `V16_37`:
    - `t3065_V16_37_rest`: cam 170 (`f0` `+0.0s`), cam 26 (`f0` `+0.0s`)
    - `t3065_V16_37_hit`: cam 170 (`f0` `-0.05s`, `f1` `+0.35s`, `f2` `+1.2s`), cam 26 (`f0` `-0.05s`, `f1` `+0.35s`, `f2` `+1.2s`)
    - `t3065_V16_37_death`: cam 170 (`f0` `+0.6s`, `f1` `+1.2s`, `f2` `+2.0s`), cam 26 (`f0` `+0.6s`, `f1` `+1.2s`, `f2` `+2.0s`)
  - `I15_11`:
    - `t3065_I15_11_rest`: cam 170 (`f0` `+0.0s`), cam 26 (`f0` `+0.0s`)
    - `t3065_I15_11_hit`: cam 170 (`f0` `-0.05s`, `f1` `+0.35s`, `f2` `+1.2s`), cam 26 (`f0` `-0.05s`, `f1` `+0.35s`, `f2` `+1.2s`)
    - `t3065_I15_11_death`: cam 170 (`f0` `+0.6s`, `f1` `+1.2s`, `f2` `+2.0s`), cam 26 (`f0` `+0.6s`, `f1` `+1.2s`, `f2` `+2.0s`)
- **Probe stills (`head/probe/`, native `1920x1080` center `960x540` crops and 2x crops):**
  - `V16_37`: `V16_37_control_c170.png` vs `V16_37_pilot_c170.png`, `V16_37_control_c26.png` vs `V16_37_pilot_c26.png`
  - `I15_11`: `I15_11_control_c170.png` vs `I15_11_pilot_c170.png`, `I15_11_control_c26.png` vs `I15_11_pilot_c26.png`
