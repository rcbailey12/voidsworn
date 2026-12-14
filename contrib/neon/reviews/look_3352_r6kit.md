RULEBOOK 6.9a check: PASS. Every visible Shipyard R6 UI depth layer in scope uses authored 3x baked PNG assets under `godot/ui/theme/t3/` (`t3_frame_identity_iron.png` and `t3_well_{normal,hover,pressed,disabled}_iron.png`, re-baked from the shared `#3918` profile in `bake_t3_art.gd`). Code only places, 9-slices, and tints the destructive state; no plain code shapes replace authored frame or well art, and the 3D drydock bay and installed ships remain untouched.

# Neon Delta Look Review: Issue #3352 Run 6 Iron Kit Depth (Shipyard R6, PR #3873 `39ff09f9`)

Verdict: PASS (`39ff09f9ebfbdc22bd1e61cdab7ba31bca4e62c7`, PR #3873, branch `claude/project-thread-kp1ek8`)
Model: gemini-4-neon

Commit reviewed: `39ff09f9ebfbdc22bd1e61cdab7ba31bca4e62c7` (PR #3873 after merging `main` kit depth `#3918` and re-baking `t3_frame_identity_iron.png` and `t3_well_*_iron.png`).

Scope: Limited delta look on the re-baked iron kit depth layers only (`t3_frame_identity_iron` arc bench frame and `t3_well_*_iron` order wells) at native 1920x1080 size and 1:1 crops against the shared Tier 3 UI kit (`main`) and Ryan's Tier 3 bar. Layout, rules wording, tooltips, and damaged-hull readouts were judged in [look_3352_r5.md](https://github.com/rcbailey12/voidsworn/blob/713df04b16af6971553701e8464d7a09f4159967/contrib/neon/reviews/look_3352_r5.md) and are not re-judged here.

Evidence:
- Relay: `rcbailey12/voidsworn-relay-2`, branch `pc-out-3352r6-shots-1214`, commit `76dfbd292e5745dee7f72b5efdeb304b6057d038`, folder `r6_39ff09f9` (`README_pc.md`, `shots/head/shots.txt`, `shots/head/shipyard_r6_console.txt`, 15 PNG stills at 1920x1080 and native crops).
- Provenance check: all 15 PNGs pass SHA-256 verification against `.provenance.json` at `source_commit = 39ff09f9ebfbdc22bd1e61cdab7ba31bca4e62c7` (`0` failures), provenance footers sit strictly below content (`y = content_h`), `errors.txt` and `provenance_check.txt` are empty (`0 B`), `queue failed: False`, and `shipyard_r6_shots: PASS wrote 15 shots`. (The 15 `source_dirty_files` entries are unrelated Godot `.import` sidecars for `lw_*_meridian_death`.)
- Shared kit reference: `t3_frame_identity.png` and `t3_well_{normal,hover,pressed,disabled}.png` on `39ff09f9` (byte-identical to `main`), compared against both the `39ff09f9` iron bakes and the `165aa74f` (r5) pre-kit-depth iron bakes.

## Delta Audit Table

| item | still | what to check | value read | verdict |
|---|---|---|---|---|
| 1. Iron identity frame (`t3_frame_identity_iron`): bevel, groove, inner bezel, and edge light | `R6_screen_V17_37.png`, `R6_damaged_V17_37.png`, `R6_damaged_crop_V17_37.png`, `R6_screen_V16_37.png`, `R6_damaged_V16_37.png` | Full `#3918` raised ring, dark groove, lit inner bezel, directional upper-left key light, and real non-flat depth vs r5 (`165aa74f`) | Rendered bench `620x288 px`: `1 px` outer edge (`RGB 7,6,5`), `6 px` raised bevel ring with top crown `RGB 142,129,112` (`4.49:1` vs console bg `RGB 32,27,22`) and left crown `RGB 134,121,104` vs shaded right `64,56,46` and bottom `58,50,41` (`6.60x` top/bottom lum ratio), crisp `1 px` groove (`RGB 11,9,8`), `2 px` inner bezel (`RGB 95,84,69` top / `86,76,63` left vs `35,31,25` right / `26,23,19` bottom); replaces r5's flat single-step ring (no separate groove or inner bezel) | PASS |
| 2. Iron identity frame: top-left ember wedge, brushed face, banding, clipping, and 9-slice seams | `R6_screen_V17_37.png`, `R6_diagram_V17_37.png`, `R6_swivel_diagram_V17_37.png`, `R6_damaged_crop_V17_37.png` | Clean 60-degree chamfer ember accent, smooth brushed iron face without banding, zero clipping, and zero 9-slice stretching seams at 1:1 | Top-left ember wedge wraps the 60-degree chamfer cleanly (`566 px` at 1:1, spanning `75x60 px`, peak `RGB 244,177,98`, mean `RGB 211,139,70`; 3x bake `3366 px` vs gunmetal `3326 px`, up from r5 `254 px`); clean interior face grades `RGB 51,44,36` upper to `42,36,30` mid to `36,31,25` lower with mean row step `0.79-0.95` RGB (max `2.16`, zero visible banding); `0` pure-black `(0,0,0)` pixels and `0` blown `(255,255,255)` clipped pixels; `max_dx = 0.0` along top crown and inner bezel past `[64,48,24,24]` margins | PASS |
| 3. Iron order wells (`t3_well_normal_iron`, `t3_well_pressed_iron`, `t3_well_disabled_iron`): raised lip, recessed drop, and state hierarchy | `R6_screen_V17_37.png`, `R6_damaged_V17_37.png`, `R6_damaged_crop_V17_37.png`, `R6_screen_V16_37.png`, `R6_damaged_V16_37.png` | Raised machined lip ring, dark drop slot, shaded inner walls, clear visual separation across normal, active/pressed, disabled, and destructive wells, with no flat read | Normal wells (`HULL BROKER`, `REFIT MARKET`, `REFIT HOLD (0)`, `Hull to Mk II`, `FULL SPECS`): top lip `RGB 133,122,107` vs bottom `78,69,57` (`3.20x` lum ratio), dark slot `RGB 9,8,7`, shaded top wall `14,13,12` vs lit bottom wall `26,24,22`, trough `19,17,15`, text `10.17-15.72:1`. Active/pressed (`DRY DOCK` tab): ember lip `242,136,62` top / `237,131,57` bot, deep slot `2,2,1`, top wall `4,3,2`, trough `11,10,8`, text `16.52:1`. Disabled (`Fleet fully repaired`, `Repair entire fleet for 115`, `Fully repaired`, `Repair 165 for 83`, `FIT REFIT`): muted lip `92,84,76` top / `45,39,32` bot (`4.17x`), slot `14,12,11`, text `5.89-5.94:1`. Destructive (`Decommission +119 credits`): rust-tinted lip `133,93,75` top / `78,52,40` bot, slot `9,6,5`, trough `19,13,10`, text `16.09:1`. Zero `(0,0,0)` or `(255,255,255)` clipping on any rendered well; `0.0` horizontal lip seam delta across `35 px`, `50 px`, and `56 px` heights | PASS |
| 4. Iron hover well (`t3_well_hover_iron`) and structural parity with shared Tier 3 gunmetal kit (`main`) | Baked 3x `t3_frame_identity_iron.png` and `t3_well_*_iron.png` vs `t3_frame_identity.png` and `t3_well_*.png` (`39ff09f9`), plus live integration in `R6_screen_V17_37.png` and `R6_damaged_V17_37.png` | Exact chamfer, bezel, and lip-ring parity with the latest shared kit on `main`; clean coexistence with utility iron console and preserved R6 art | `alpha_max_diff = 0` between iron and gunmetal across all 5 re-baked assets (`t3_frame_identity` + 4 `t3_well_*` states); `t3_well_hover_iron.png` (`288x144`, not hovered in the 15-shot capture set) carries the matching warm ember-blended lip (`rgb_max 199,136,89`, `0` zero-black pixels, `lum 0.0016..0.3047` vs gunmetal `0.0018..0.3340`); `t3_well_pressed_iron.png` has 3 corner-slot pixels at `(0,0,0)` in the 3x source (invisible at 1:1 where rendered min is `2,2,1`); iron identity frame and wells sit coherently inside the quieter `t3_frame_utility_iron` console and beside the ember `LEAVE SHIPYARD` bar and fleet cards | PASS |

## Ryan's bar

### All visuals

- 1. PASS: The re-baked `t3_frame_identity_iron` arc bench and `t3_well_*_iron` order wells read as machined, physically beveled warm iron with real depth rather than flat panels, lifting Shipyard R6 to the latest Tier 3 standard.
- 4. PASS: Installed 3D hulls (`V17_37`, `V16_37`) and drydock bay are unchanged from r5 and remain solid, detailed warships.
- 5. PASS: Shipyard screen has no explosions or battle hits (item not touched by this kit-depth pass).
- 7. PASS: Both the identity frame and all four order-well states share exact geometry and multi-layer bevel construction with the shared Tier 3 gunmetal kit (`alpha_max_diff = 0`), integrating cohesively with the utility iron console and preserved R6 art.
- 12. PASS: Hex-grid arc diagram and top-down ship silhouettes sit inside the re-baked identity frame with unchanged scale and clean clearance inside the inner bezel.
- 14. PASS: At native 1920x1080 and 1:1/4x crops, the raised iron bevel ring, dark groove, lit inner bezel, top-left ember wedge, and recessed well lips stay sharp with zero banding, zero clipping, and zero 9-slice seams.

### Ships

- n/a

### Effects

- n/a

### Sound and screens

- 13. PASS: Still-image UI kit-depth review with no audio changes (item not touched by this pass).
- 15. PASS: No extra text, panels, or clutter were added; the depth pass elevates only the single identity arc bench and the discrete interactive order wells, keeping passive stats frameless and clear.
