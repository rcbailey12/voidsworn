# Neon Match Look: Sunward Vigil V16_37 Final 4096 Install vs Run 22 (Issue #2851)

Refs #2851.

**Verdict: PASS** (installed V16_37 matches Ryan's approved run 22 look apart from the two expected differences: the half-sun crest moved aft onto the flat dorsal trunk bay, and 4096 exterior maps replacing run 22's 2048 maps).

## Scope and Provenance

- **Installed bake:** `V16_37` built at `codex/issue-2851` commit `8bec1005b88dc5097e2dcb512bee27af43f6ebfa`, job pin `2a623b4bfa7399312d63c2dc8b54e2750a69f38b` (`FINAL2851.bat`, `result.txt` `done PASS`, `publish/result.txt` `all done PASS`).
- **Installed GLB:** `V16_37.glb` sha256 `95387392bdb71048235dab23ee87b1985190a6ca6561626d8c09b76ea283b12d` (`15,222,776` bytes), byte-identical to run 22 (`63233070`).
- **Approved baseline:** run 22 (`63233070`, R547 OK Dec 6 2026 17:34 UTC) on relay branch `pc-out-2851r22` (`9cff5af3`, folder `r2_20261206_164720`).
- **Default export receipt (`V16_37_default_receipt.json`, clean env, no variant/flag):** PASS, exact match to run 22 (`clinker_strakes=782`, `chevron_lames=290`, `clinker_jobs=17`, `lame_jobs=8`, `collar_tiers=4`, `clean_band_tiers=18`, `rivet_objects=34`, `rivet_heads=1562`, `edge_rails=4`, `bronze_pieces=18`, `separate_lip_strips=0`, `exterior_triangles_stage4=107994`, `all_triangles_stage4=132034`).
- **Relay note (operational, not a ship fault):** relay branch `pc-out-2851final` (`eb56d9bd`) only uploaded the 11 top-level text/JSON files in `pc-out/` and omitted `pc-out/match/` and `pc-out/publish/` because `FINAL2851.bat` calls `relay_push.ps1 2851final "%D%"` on folder `pc-out` (not `out`/`out_*`, and without `results` mode). All match sheets, native bench frames, publish shots, and recipe proofs were inspected directly from `C:\Users\rcbai\Downloads\voidsworn_test\final2851\` on the PC against `pc-out-2851r22` (`9cff5af3`).

## What Was Inspected

- `pc-out/result.txt`, `pc-out/status.txt`, `pc-out/log_match.txt`, `pc-out/log_receipt.txt`, `pc-out/V16_37_default_receipt.json`, `pc-out/ship_job_result.txt`, `pc-out/publish/result.txt`, `pc-out/publish/export/V16_37/manifest_entry.json`, `pc-out/publish/export/V16_37/V16_37_check.json`, `out/recipe/detail_check.json`, `out/recipe/surface/surface_check.json`.
- `pc-out/match/match.txt`, `pc-out/match/07_V16_37_r22_final_diff.png` (cam 170), `pc-out/match/07_V16_37__c26_r22_final_diff.png` (cam 26).
- Full-size native 1:1 cam 26 frames (`1920x1080`) cropped across full hull, bow/cheek/lance, midship citadel/broadsides/trunk bay, and stern/vents/spires/nozzles (`07_V16_37__c26.png`, r22 vs final), plus Hammer control (`08_V17_37__c26.png`, r22 vs final).
- Native cam 170 frames (`400x240`, inspected at 1x and 3x nearest-neighbor) for `07_V16_37.png`.
- All 8 in-game publish shots (`V16_37_t.jpg`, `V16_37_q.jpg`, `V16_37_s.jpg`, `V16_37_u.jpg`, `V16_37_b.jpg`, `V16_37_d.jpg`, `voidsworn_battle.jpg`, `voidsworn_battle_near.jpg`) compared pixel-for-pixel against run 22's corresponding shots, plus Blender `S10_top.png` (r22 vs final).

## Expected Differences Verified

1. **Half-sun crest moved aft to the flat trunk bay (run 23):**
   - Verified in `S10_top.png` (r22 vs final diff is solid black across 99% of pixels, `p99=0.0`, with only the old crest at `x 3.25` and the new crest centered at `x 1.67` between the trunk ribs at `x 1.98` and `x 1.36`), `V16_37_t.jpg`, `V16_37_d.jpg`, and full-size native cam 26 (`07_V16_37__c26.png`).
   - Same size, stencil stroke, and frost-white paint; completely clear of ribs, collars, and station bands.
2. **4096 exterior maps vs 2048 in run 22 (R555):**
   - Verified in `publish/export/V16_37/`: `V16_37_base.jpg`, `V16_37_normal.png`, `V16_37_orm.png`, `V16_37_parts_base.jpg`, `V16_37_parts_normal.png`, and `V16_37_parts_orm.png` are all `4096x4096` RGB (`V16_37_glow_emission.jpg` stays `2048x2048`; interior trim maps stay `1024x1024`).
   - Close-up `V16_37_d.jpg` and 1:1 cam 26 crops show visibly crisper hammered-iron micro-grain with no added noise or artifacts.

## Match Audit Checklist

- **Cam 26 full-size inspection (bow, midship, stern, dorsal trunk):** PASS. Every clinker strake course, tapered bow/stern chevron lame, bow/stern collar, three midship station bands, proud rivet row, aft vent bay (`V1` to `V3`, `Q2`), bow cheek collar pad, `BOARD0/1` recessed pad, 4 Sear broadsides with oil-rubbed bronze bezels, bow Oath lance, 5 ember spires with bronze root collars, and twin engine nozzles match run 22 at native 1:1 pixels.
- **Colour and roughness parity (and why cam 26 `look_bench` diff shows a cool-grey lift):** PASS.
  - Across all 8 same-lighting publish/turnaround shots (excluding provenance stamp), global RGB shift vs run 22 is essentially zero: `V16_37_s.jpg` `deltaRGB=(0.00, 0.00, 0.00)` (`mean_abs 0.11`), `V16_37_b.jpg` `(+0.01, +0.01, 0.00)` (`0.10`), `V16_37_q.jpg` `(+0.02, +0.01, +0.01)` (`0.20`), `V16_37_u.jpg` `(+0.03, +0.02, +0.02)` (`0.19`), `V16_37_t.jpg` `(+0.04, +0.03, +0.02)` (`0.33`), `V16_37_d.jpg` `(+0.08, +0.06, +0.05)` (`0.94`), `voidsworn_battle.jpg` `(0.00, 0.00, 0.00)` (`0.00`), `voidsworn_battle_near.jpg` `(0.00, 0.00, 0.00)` (`0.02`).
  - `detail_check.json` matches run 22 to three decimal places: normal relief `1.825 deg` (r22 `1.825 deg`, floor `1.44`), albedo contrast `0.272` (r22 `0.272`, floor `0.230`), roughness spread `0.193` (r22 `0.193`, floor `0.120`), `371,400` texels.
  - The cool-grey luminance lift visible on the hull in `07_V16_37__c26_r22_final_diff.png` (`hull_core_no_plume` `deltaRGB=(+7.06, +7.57, +8.51)`, `mean_abs 7.76`) is NOT a ship colour or roughness regression: it comes from `main` commit `f91b2861b` ("Battle light shadow floor: shade falls to cool grey, never black", issue #3020, PR #3021) merged into `codex/issue-2851` in run 23. The untouched Hammer control (`08_V17_37__c26.png`) shows the exact same cool-grey shadow lift (`deltaRGB=(+8.18, +8.98, +10.45)`, `mean_abs 9.21`), and the background asteroids/planet/plumes show normal animated-frame phase drift.
- **Lost detail / missing parts:** PASS. `V16_37.glb` is byte-identical to run 22; `V16_37_check.json` is `ok: true`, `problems: []`; `INSTALL READBACK PASS code=V16_37 nodes=22`; authored interiors (`25,460` tris across 11 surfaces, 4 authored seams) intact.
- **Seams and surface coverage:** PASS. `surface_check.json` reports `0` bare and `0` room pixels across all 6 orthographic views; no UV seams, floating plates, or gaps visible in `q`, `s`, `t`, `u`, `b`, `d`, or cam 26.
- **Engine glow and spire louvers:** PASS. Twin engine nozzle glow and ember spire louver emission match run 22 in brightness and amber tone; cam 26/170 plume-trail diffs are normal animated plume phase.
- **Decals:** PASS. Hull number `16` (bow cheek pad) and wavy heat-shed marks (calm dorsal panel fore of spire housing) are unchanged and clean; dorsal half-sun crest sits cleanly centered on the flat trunk bay.
- **Normal maps:** PASS. No inverted channels, baking seams, or faceting across 4096 hull and parts normal maps (`1.825 deg` relief, clean specular catch along clinker laps and proud rivets).
- **Cam 170 shimmer / battle-distance readability:** PASS. In `07_V16_37.png` (`400x240`, checked at 1x and 3x), `voidsworn_battle.jpg` (`mean_abs 0.00`, `p99 0.0`), and `voidsworn_battle_near.jpg` (`mean_abs 0.02`, `p99 0.0`), horizontal clinker courses and dark vertical collar/station breaks stay clean with zero shimmer, moire, or sparkle from the 4096 maps.

## Findings

None. Ready for merge.
