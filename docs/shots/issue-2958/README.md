# B21_11 flank sac review

Refs #2958. [Chorus C11 build sheet](../../ship_pipeline/build_sheets/chorus_C11/README.md) and
[sheet manifest](../../ship_pipeline/build_sheets/chorus_C11/manifest.json). The approved C1+A3b shape and paint are unchanged
at rest. Stage 7 splits the painted loft into six skinned patches and a closed rigid backing. Only the crown and soft band
bend. The rules arcs and forward bioplasma throats stay unchanged. The rigid backing is included in the wreck when the
sacs are shed in the rupture.

## Run 2 evidence

The run 1 clip shows a brief turn at frame 16, but the target is outside the crop and the next review sample at frame 60
misses the traverse. The old gate could also pass with the two yaw extremes on different sacs. The new row holds each end
of the sweep, fires before and after the slide, and checks the imported bones individually. No game aim, hard point,
damage path or build sheet changed in run 2.

The fresh C1+A3b bake uses the PR 2901 shell (main commit `afb30f22`), with eight crest-welded blades. The 2048-map CPU
test export was 31.79 MiB including maps and had 233,288 triangles including the 11,644 on the six sacs. Stage 5 measured
6.72 degrees normal relief, 0.048 local colour contrast and 0.139 roughness spread, all above their floors.
`check_export.py`, the 443-join `contact_check.py --flank-sweep` at rest, mid-travel and both limits, and Godot's
`flank_sac_check.gd` all passed on that GLB.

The headless row passed at both cameras. All three near-side bones (seats 2, 4 and 6) went from rest to +32 degrees at
0.52 s, held it for the first still at 0.70 s, reached -32 degrees at 2.55 s and held it for the second still at 2.67 s.
All returned to rest. The far side stayed at rest. A stationary-target control failed the per-sac 20-degree gate.

## Run 3 shot origins

Run 2 counted `gun hp 2 ray 1`, with thorns starting on the deck. Run 3 replaces the three old deck points with six
`hp_w` sockets fitted to the sculpted hollows. The same turret attach path seats the flash, wet pressure ring and thorn
at the turned mouth. The thorn starts along the mouth's facing and bends toward its original hit point.
The bench checks the actual projectile origin and initial direction against the posed socket as each shot fires.
The headless run on the fresh preview passed at both cameras with `gun hp 3 ray 0`, firing from seats 4, 6, then 4.
Near-side seats reached both 32-degree limits and returned to rest. Seats 1, 3 and 5 stayed at rest. The 31.79 MiB
export has 233,288 triangles total, including 11,644 on the sacs. No build sheet or paint changes were needed.

## Board capture after All checks is green

From the checked run 3 revision, queue `contrib/opus/pc/look_variants/bake_variants.bat chorus`. Use
`C1+A3b/preview/B21_11/B21_11.glb` from the new run folder in its bake log, with its maps beside it. Do not reuse a run 1
bake or install the preview. Keep the bake log that identifies the shell and the bench stdout that lists each bone.

Run `look_bench.tscn` through the PC queue at 1920x1080 and fixed 60 fps with
`--part moments --moments res://bench/look_moments_flank_sacs.json --preview-attacker <fresh private B21_11.glb>`.
The outputs under `moments/` are two 153-frame sequences (`B21_11_flank_track__c26/` and `B21_11_flank_track__c60/`)
and three ringed 720p stills (`B21_11_flank_track__c60__first_limit.png`, `B21_11_flank_track__c60__second_limit.png`
and `B21_11_flank_track__c60__first_shot.png`). Use that bench-authored still for the first shot, not a frame sampled
at the second volley order time. It rings only the first firing mouth, seat 4.
Encode the clips at 30 fps, label them B21_11 and retain the pre-merge capture provenance for each picture.
