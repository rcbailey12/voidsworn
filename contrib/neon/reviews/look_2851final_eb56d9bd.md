# Neon Look Review: Issue #2851 Run 23 (FINAL2851 Vigil V16_37 4096 Bake, Stencil Move, Default Build, and Install)

Refs #2851.

**Verdict: PASS**

Reviewed the FINAL2851 run at native resolution (`codex/issue-2851` pin `2a623b4b`, ship built at `8bec1005b88dc5097e2dcb512bee27af43f6ebfa`, installed `V16_37.glb` sha256 `95387392bdb71048235dab23ee87b1985190a6ca6561626d8c09b76ea283b12d`).

- **Relay provenance note:** Relay branch `pc-out-2851final` (`rcbailey12/voidsworn-relay`, commit `eb56d9bd`) uploaded only the 11 top-level text and JSON files in `pc-out/` and omitted the `pc-out/match/` and `pc-out/publish/` subfolders (zero images on the relay branch; details in the non-blocking operational note below). Because this review ran on the PC, every actual image was opened and inspected at native 1:1 resolution directly from `C:\Users\rcbai\Downloads\voidsworn_test\final2851\`:
  - Match sheets vs approved run 22 (`63233070`, frontier world): `pc-out/match/07_V16_37_r22_final_diff.png` (`1200x240`) and `pc-out/match/07_V16_37__c26_r22_final_diff.png` (`5760x1080`).
  - Native installed look-bench frames: `bench_20261206_143718/runs/2a623b4b/fleet/frontier/07_V16_37.png` (`400x240`), `07_V16_37__c26.png` (`1920x1080`), and Hammer control `08_V17_37__c26.png` (`1920x1080`), compared 1:1 against the approved run 22 `07_V16_37__c26.png`.
  - Installed `build\godot` publish shots: `pc-out/publish/shots/V16_37_t.jpg`, `V16_37_s.jpg`, `V16_37_q.jpg`, `V16_37_u.jpg`, `V16_37_b.jpg`, `V16_37_d.jpg`, `voidsworn_battle.jpg`, and `voidsworn_battle_near.jpg` (all `1920x1080`).
  - Blender stage 5 paint proofs and Godot LOD proof: `out/recipe/r/S10_top.png` (`2400x1200`, compared 1:1 with run 22 `S10_top.png`), `S10_hero.png`, `S10_side.png`, `S10_below.png`, `S10_concept_cl.png`, and `out/recipe/godot/S10_hand_d1.2.png`.

**Is the change the issue asked for visible?** Yes. All five items in the issue #2851 Run 23 brief are verified:
1. **Dorsal half-sun starburst stencil moved off the bow collar rib onto a flat spine bay:** Clearly visible at 1:1 pixels in `S10_top.png`, `S10_concept_cl.png`, `S10_hero.png`, `V16_37_d.jpg`, `V16_37_t.jpg`, and `07_V16_37__c26.png`. In run 22 the crest sat directly across the forward bow collar / trunk band rib (`x 3.25`). In FINAL2851 it sits cleanly aft at `x 1.67`, centered inside the flat dorsal trunk bay between the trunk ribs at `1.98` and `1.36`, clear of both ribs and the clean station band, keeping the same size, look, and paint.
2. **Forged scale is the Sunward kit default (clean env receipt):** `pc-out/V16_37_default_receipt.json` and `pc-out/log_receipt.txt` confirm stage 4 built with `variant: null` and `env_flags: []` matching run 22 exactly: `782` clinker strakes (`17` clinker jobs), `290` chevron lames (`8` lame jobs), `4` collar tiers, `18` clean band tiers, `34` rivet objects (`1,562` rivet heads), `4` edge rails, `18` bronze pieces, `0` separate lip strips, `107,994` exterior triangles, and `132,034` stage-4 total triangles (`RECEIPT forged scale by default: PASS`).
3. **4096 final bake installed in `build\godot` matching approved run 22:** All 6 primary exterior maps in `build\godot\assets\ships\V16_37\` are `4096x4096` (`V16_37_base.jpg`, `V16_37_normal.png`, `V16_37_orm.png`, `V16_37_parts_base.jpg`, `V16_37_parts_normal.png`, `V16_37_parts_orm.png`), with lossless PNG normals and ORMs (`V16_37_check.json`: `ok: true`, `problems: []`). Because run 23 changed only the stage-5 decal station and map resolution (no mesh edits), `V16_37.glb` keeps the exact approved run 22 sha256 `95387392bdb71048235dab23ee87b1985190a6ca6561626d8c09b76ea283b12d`. Both match sheets against run 22 confirm a clean pixel match:
   - `07_V16_37.png` (cam 170, `400x240`): mean diff `3.02 / 255`, `2.77%` of pixels over 24 (plume phase, stamp text, minor 4096 mip crispness).
   - `07_V16_37__c26.png` (cam 26, `1920x1080`): mean diff `1.48 / 255`, `1.05%` of pixels over 24 (the moved dorsal half-sun crest, sharper 4096 micro-relief and rivets, engine plume phase, asteroid rotation, and stamp text).
4. **Hammer (`V17_37`), Eclipse (`D21_23`), and Meridian (`H10_23`) untouched:** All 12 files for each of `V17_37`, `D21_23`, and `H10_23` in `build\godot\assets\ships\` verify byte-identical (SHA-256) to `origin/main`, and `08_V17_37__c26.png` confirms Hammer unchanged. Ryan's real options (`battle_opts.json`, `board_look.cfg`) are unchanged.

---

## Problems Found

No visual, geometric, material, texture, lighting, or install defects on `V16_37`.

### Non-Blocking Operational Note (Relay Packaging Only)

1. **`pc-out-2851final` at `eb56d9bd` did not upload the `match/` or `publish/` image subfolders.**
   - **Where:** `rcbailey12/voidsworn-relay` branch `pc-out-2851final` (`eb56d9bd`) contains only 11 top-level `.txt`/`.json` files under `pc-out/` (`0.0 MB`, zero `.png`/`.jpg` files, no `README`).
   - **Likely cause:** `tools/pc/jobs/FINAL2851.bat` invokes `relay_push.ps1 2851final "%D%"` where `%D%` is `final2851\pc-out`, without passing the third argument `results`. In `relay_push.ps1` (lines 173 to 175), subfolders are only walked when the mode is `results` (or `leftovers`) or when the folder name is `out` / `out_*`.
   - **Impact:** Does not affect the installed `V16_37` build or this look review (all native images were verified directly on the PC). If cloud reviewers or Ryan need the 2 match sheets and 8 publish shots on `voidsworn-relay`, re-running `relay_push.ps1 2851final C:\Users\rcbai\Downloads\voidsworn_test\final2851\pc-out results` will upload them without re-baking or reinstalling, and future `FINAL*.bat` jobs should pass `results`.

---

## What Works (Standing Tests Verified)

- **One-model rule (real 3D geometry):** Every clinker strake course, tapered bow/stern chevron lame, widened collar, recessed station band, casemate shelf, aft vent strake, `BOARD0/1` recessed pad, bow cheek pad, dorsal spine rib, and proud rivet row comes from the ship's own 3D geometry (`107,994` exterior triangles + `25,460` authored interior triangles), with no separate paint layer or shader standing in for shape.
- **R551 fit, seams, and tiling:** All panels, clinker overlaps, collars, ribs, casemate lips, vent frames, and decals sit flush and tight across top (`V16_37_t.jpg`, `S10_top.png`), side (`V16_37_s.jpg`, `S10_side.png`), close detail (`V16_37_d.jpg`), three-quarter (`V16_37_q.jpg`, `S10_hero.png`), belly (`V16_37_u.jpg`, `S10_below.png`), and battle views (`07_V16_37__c26.png`, `07_V16_37.png`), with zero odd gaps or clipping. The dorsal starburst crest, hull number `16`, and heat-shed marks each sit cleanly on flat calm plates.
- **R523 realistic and cinematic finish:** Hammered dark gunmetal iron (`siron`), darker recessed band iron (`siron2`), and restrained warm oil-rubbed bronze strictly on Sear port bezels and spire roots (`18` bronze pieces). Zero painted faction colour bands.
- **Damage, wounds, and authored interiors (R529):** `V16_37.glb` is byte-identical to the run 22 export that passed hit/death wound review (`25,460` interior triangles, `19.1%` of the ship, 4 authored seams, 10 of 10 interior room UVs and trim maps, dark R420 interior palette, `0` hardpoint problems across 22 hardpoints).
- **No blur, texture filtering artifacts, z-fighting, or flat emission:** The `4096x4096` albedo and lossless PNG normal/ORM maps hold crisp rivets and hammered micro-relief at cam 26 (`detail_check`: normal relief `1.82 deg` vs floor `1.44`, albedo contrast `0.272` vs floor `0.230`, roughness spread `0.193` vs floor `0.120`) and clean horizontal macro breaks at cam 170 (`07_V16_37.png`, `voidsworn_battle.jpg`, `voidsworn_battle_near.jpg`). No shimmer, z-fighting, or flat emissive blobs; ember radiator spires and engine plumes read with layered depth.
