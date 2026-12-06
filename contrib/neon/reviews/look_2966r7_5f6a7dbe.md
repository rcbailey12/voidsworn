# Look Review: Issue #2966 Run 7 Sunward Insides Pilot (`pc-out-2966r7` / `5f6a7dbe`)

Verdict: **FIX FIRST**

- **Item:** `rcbailey12/voidsworn-relay` branch `pc-out-2966r7`, relay commit `5f6a7dbe` (`pilot_20261206_r7_4d1ab6af`)
- **Code pin reviewed:** `codex/issue-2966` commit `4d1ab6afb7ad` (run 7) vs `38ca9f4e` (run 6), ship `V16_37` (`voidsworn_S10` Sunward Vigil), painted pilot (stages 4 to 7 baked on RTX 5080), not installed
- **Frames inspected at native resolution:** all 8 run-7 frames (`r6_V16_37_split__c26` and `__c60` at 3840x1178, split +0.8 s and +2.0 s; `c2966_V16_37_split_fore`, `_split_aft`, and `_breach` at cams 26 and 60, 1920x1178, fov 10), all 3 native cam 26 run 6 vs run 7 pairs (3856x1222), and native 1:1 room, bow, stern, and breach crops against `frames_r6`

## Visibility of the Four Changes Issue #2966 Run 7 Asked For

1. **Fix `PLATE_FINISH` 2x2 black-and-white static on torn rims, peeled plates, breach lips, and struts so they read as dark forged iron:** **Partially visible; the 2x2 static is gone, but it swung to smooth flat-shaded pale-grey low-poly facets.** The noisy TV-static grain disappeared from every torn edge and breach collar, which is a clear step forward from run 6, but the replacement reads like folded pale-grey paper/origami triangles and bright smooth wedges rather than dark forged Sunward iron matching the hull.
2. **Keep modelled lamps and reactor core lit on wrecks (`fx_lit_source` through `dark_interior`):** **Not visible (failed).** Every exposed bay in `split_fore__c26`, `split_aft__c60`, and `breach__c26`, plus the cylindrical reactor/machinery bay in `split_fore__c26`, is pixel-for-pixel dark and unchanged from run 6. The only two tiny lit orange squares in the entire set (`split_aft__c26`, `x 985..1025, y 220..235`) were already identically lit in run 6 (`maxR = 179`, RGB `(179, 101, 51)` in both runs).
3. **End the bow black triangles and starboard chunk wall z-fighting (`BACK_FACE_DEPTH`):** **Not visible (failed).** All five jagged diagonal bands of pitch-black triangles on the fore-port bow plate (`split_fore__c26`, `split_fore__c60`, `r6_V16_37_split__c26` +2.0 s) and the dark grated wall cutting diagonally through the starboard chunk wall (`split_fore__c26`) are 100 percent unchanged from run 6.
4. **Keep ember veins only on real torn steel edges, never on intact pods, barrels, or detached armor:** **Clearly visible (fixed).** Every blurry orange oval on the unbroken engine pods (`split_aft__c26`, `split_aft__c60`), the detached gun barrel (`split_fore__c26`), and the loose starboard armor panels (`r6_V16_37_split__c26`) is completely gone. Warm heat stays tucked inside the breach opening only.

---

## Problems to Fix First

### 1. Bow black triangles and starboard chunk wall z-fighting are completely unchanged (Issue #2966 r7 item 3 failed; z-fighting and ONE-model defect)
- **Where in the frame:**
  - `c2966_V16_37_split_fore__c26` fore-port bow plate (`x 540..850, y 810..1050`): the exact same five diagonal bands of pitch-black right-triangles cut across the angled light-grey bow plate as in run 6. Also clearly visible in `c2966_V16_37_split_fore__c60` (`x 790..940, y 670..780`) and `r6_V16_37_split__c26` (+2.0 s right panel, lower-center-left).
  - `c2966_V16_37_split_fore__c26` starboard detached chunk interior wall (`x 1350..1530, y 520..760`): the exact same dark navy/black grated panel z-fights diagonally across the light-grey angled wall, pixel-for-pixel identical to run 6.
- **What is seen at native pixels:** At 1:1 zoom, dark horizontal grating slots are visible inside several of the black triangular cutouts on the bow plate, and the dark grated sheet on the starboard chunk shows crisp straight diagonal clip boundaries across the pale wall. Nothing moved between run 6 and run 7.
- **Likely cause:** Two bugs prevent run 7's `BACK_FACE_DEPTH` fix from solving these pairs:
  1. `_prepare_wreck_surface()` in `godot/fx/fx_death.gd` strips `BACK_FACE_DEPTH` from painted wreck exteriors. Run 7 only emits `DEPTH = FRAGCOORD.z * (fx_back_face ? 0.99985 : 1.0)` when `fixed_wreck = true` (`godot/fx/fx_hull.gd:515-521`). On painted Sunward hulls (`_keep_wreck_paint("voidsworn") == true`), `_prepare_wreck_surface()` overwrites every exterior piece surface with a duplicate of `live.get_active_material(slot.y)`, which came from `_power_surface()` -> `fx.hull_damage_template(..., true)` -> `HULL.damage_material(..., fixed_wreck = false)`. That shader never contains `BACK_FACE_DEPTH`.
  2. Even on interior surfaces where `SH.INTERIOR` does apply `BACK_FACE_DEPTH`, neither the bow bands nor the starboard diagonal sheet moved. Where two front-facing meshes intersect or share a plane (e.g., a dark front-facing room/grating mesh colliding with a light-grey interior/hull plate), pushing only back faces does nothing. The colliding surface pair on the painted `V16_37` wreck needs to be identified directly in the painted scene and separated or culled in geometry/clipping, and painted wreck exteriors need `BACK_FACE_DEPTH` preserved if back-to-back hull pairs still exist.

### 2. Torn rims, peeled plates, and breach lips now read as bright flat-shaded low-poly paper/origami facets instead of dark forged iron (Issue #2966 r7 item 1 incomplete; fails ONE model and R551)
- **Where in the frame:**
  - `c2966_V16_37_split_fore__c26` across the entire fore cut perimeter (`x 370..1920, y 300..1080`), especially the upper-left bright grey strip (`x 1020..1240, y 420..650`), lower-right uniform pale-grey sawtooth triangles (`x 1020..1200, y 920..1080`), and right-side smooth tan/grey origami petals (`x 1520..1920, y 360..840`).
  - `c2966_V16_37_split_aft__c26` vertical torn flank (`x 640..1040, y 180..580`): large, smooth, featureless pale-grey faceted wedges sticking straight out of the dark riveted hull strakes; also the lower-left stern cut petals (`x 0..700, y 860..1080`).
  - `c2966_V16_37_split_aft__c60` entire stern cut wreath (`x 440..880, y 600..1040`): reads as a ring of bright pale-grey and flat tan low-poly paper petals wrapped around a much darker, finely textured ship.
  - `c2966_V16_37_breach__c26` breach rim and inner lip (`x 930..1460, y 720..1080`): smooth flat-shaded grey and dark brown faceted chunks with a bright white pixel-aliasing cluster on the lower-right rim (`x ~1380, y ~970`) and residual coarse speckled patches just above the bow plate in `split_fore__c26` (`x 710..940, y 810..880`).
- **What is seen at native pixels:** Removing the 2x2 static exposed the underlying torn-plate geometry and shader as very smooth, untextured-looking, pale-to-mid-grey flat-shaded triangles with harsh facet-to-facet jumps (bright silver-grey triangles directly beside pitch-black triangles). They separate visually from the dark, riveted, weathered iron exterior right next to them, breaking the one-model rule and R551.
- **Likely cause:**
  1. `plate_finish()` (`godot/fx/fx_shaders.gd:2530-2585`) scales triplanar UVs by `q = p * plate_tiles * k`, where `k = (length(dpx) + length(dpy)) / (length(dmx) + length(dmy))` converts `p` to world/view units and `plate_tiles = 0.9` tiles per world unit. Because the fitted `V16_37` wreck is small in world units, a torn petal spans only a small fraction of a single grain/normal tile, stretching the micro-detail so thin that faces look nearly smooth at cam 26.
  2. Dividing `grain` by `plate_grain_mean` while applying `METALLIC = 0.55..0.62`, `ROUGHNESS = 0.48..0.62`, and `AO = 1.0` on uncreased flat-shaded cap triangles lets key light (energy 6.9) bounce harshly off any face angled toward the sun, producing bright chalky/paper facets beside the darker, AO-baked, grime-shaded exterior armor.
  3. The torn-edge cap geometry itself (`fx_death.gd`) forms large, regular, blocky sawtooth triangles and tall wedge spikes along the flank and lower bow that look visibly low-poly at fov 10 once static noise no longer masks them.

### 3. Modelled interior lamps and reactor core remain dark on wrecks (Issue #2966 r7 item 2 failed)
- **Where in the frame:**
  - `c2966_V16_37_split_fore__c26` exposed multi-deck interior (`x 1020..1500, y 460..800`) and cylindrical reactor/machinery bay (`x 1380..1490, y 560..710`): zero lamps or core slits glow; the top slit on the barrel stays black.
  - `c2966_V16_37_split_aft__c60` open multi-deck stern bays (`x 500..850, y 680..950`): completely dark interiors with no lit fixtures.
  - `c2966_V16_37_breach__c26` breach interior (`x 1040..1300, y 840..1070`): no lit interior fixtures visible.
- **What is seen at native pixels:** Comparing `frames_r6` and `frames_r7` 1:1 across the exposed rooms shows zero interior pixels brightened by fixtures or core emission. The only two glowing lamp squares anywhere on the wreck (`c2966_V16_37_split_aft__c26`, `x 985..1025, y 220..235`) were already identically lit in run 6.
- **Likely cause:**
  1. In `look_bench`, wreck pieces are gathered/built ahead of `_power_surface()`, so `sd["mat"]` already pointed at the lit source before `dark_interior()` ran; adding `fx_lit_source` only fixed the post-power-down path and changed nothing in these captures.
  2. In `tools/blender/build_sheets/interior_kit.py`, `open_bay` ceiling lamps (`vigil_lamp`) sit recessed inside iron bezels pointing straight down (`(0, 0, -1)`), so from top-down battle and close-up cameras (cams 26 and 60) the emissive faces point away from the camera and are hidden by their own bezels, while `vigil_lamp` strength (`0.34 * fixture_floor 0.22 = 0.075`) is too dim to read even at grazing angles.
  3. On `vigil_core`, the recessed core slit faces are either occluded/unlit on the visible reactor drum or `fx_shaders.gd` `INTERIOR` (`base_emission.rgb * base_emission_energy * texture(base_em_tex, UV).rgb`) is missing an `emission_operator` check / sufficient `fixture_floor` to register on the painted glTF material.

### 4. Remaining breach-edge specular pinch, protruding rim shards, untextured smooth-grey detached slabs, and blown-out stern fireball orb
- **Where in the frame:**
  - `c2966_V16_37_breach__c26` left of the breach (`x 830..980, y 840..980`) and upper breach rim (`x 1120..1240, y 820..860`): harsh aliased glossy silver/white specular streak on a pinched hull bevel, plus sharp untextured triangular rim shards jutting out over the intact hull rail (`x 1040..1160, y 720..820`).
  - `c2966_V16_37_split_fore__c26` lower-left (`x 430..570, y 750..1080`), `c2966_V16_37_split_fore__c60` bottom-center (`x 800..1150, y 750..1080`), and `c2966_V16_37_split_aft__c26` upper-left (`x 180..540, y 180..480`) and upper-right (`x 1250..1620, y 120..460`): broad, smooth-shaded pale-grey polygonal slabs with zero rivet or hull detail beside the detailed exterior iron (ONE model and R551).
  - `r6_V16_37_split__c26` (+2.0 s right panel, upper-right stern), `c2966_V16_37_split_fore__c60` upper-right (`x 1350..1650, y 100..290`), and `c2966_V16_37_split_aft__c60` lower-left (`x 100..400, y 680..950`): while Ryan (Dec 6) allows the Sunward break fire to linger longer, it still reads as a solid over-exposed white orb with a flat peach halo, lumpy outer lobes in `split_aft__c60`, and a hard straight clip edge across the stern dorsal fin in `split_fore__c60` (R529).
- **Likely cause:** Unchanged vertex/normal pinch and floating rim triangles in `fx_breach.gd`; unmapped or low-detail inner bulkhead/liner faces on detached chunks; unmodulated high-exposure blast sphere/billboard intersecting the stern fin geometry.

---

## What Works

- **Intact exterior pods, gun barrels, and loose armor are now completely free of procedural orange blobs:** Run 7's vein gate (`fx_torn = smoothstep(0.86, 0.98, fx_soot)`) cleanly removed every soft orange oval from unbroken engine nacelles, turrets, and detached armor across all 8 frames while keeping subtle warm heat inside the breach opening.
- **2x2 pixel static noise is gone:** Replacing the `dFdx(h)` / `dFdy(h)` height-derivative bump with normal-map sampling eliminated the harsh black-and-white TV-static look from run 6 across the torn rims and breach girders.
- **Authored interior decks, grating, bulkheads, and exterior hull finish stay crisp and cohesive:** The dark iron deck grating, multi-deck framing, and riveted Sunward Vigil exterior strakes, bronze-trimmed turrets, dorsal radiator spires, and subtle frost-white markings remain sharp at fov 10 with clean anisotropic filtering and no painted faction colour bands (R523).
- **No straight-line sparks:** Confirmed clean across all 8 run-7 frames (R529).
