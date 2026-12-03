# Issue 2878 exterior look proof

These are paint tests for GP1 (I15_11) and C11 (B21_11). Their build sheets, parts, and interiors do not change. Leave `R209_LOOK_VARIANT` unset for the ordinary paint stack.

1. From the committed checkout, queue [bake_variants.bat](bake_variants.bat) as a staged PC GPU job. It runs the normal stage 5 at 4096 for hull and parts, 64 samples, then converts the result to a private preview GLB. Each variant must pass the unmodified detail floor and `check_export.py`. Nothing is installed or published. Keep the printed run folder in TEMP for the next step.
2. After the branch checks and review, queue [variant_sheets.bat](variant_sheets.bat) as a staged PC GPU job with that run folder as its argument. It uses the Dec 3 lineup's Godot revision, intact Cruiser rows, and lighting switches. The control comes from the installed cache copied into the private project before the previews are loaded. Every preview cache is checked against the bytes of its checked GLB and maps before capture.
3. Read `I15_11_look_variants.png` and `B21_11_look_variants.png` in `board_d\issue-2878\shots`. Each sheet has the control and the five variants, each with a native camera 26 crop and camera 170 at 1x and 3x nearest. The sheets say "variant bake, not installed" and have provenance sidecars. The run folder keeps the export manifests, detail checks, and bench reports.

This route never calls the stage 7 installer. The watches and GPU holds come from the existing PC watchdog and queue. On failure it leaves the run folder and logs intact. Use a fresh run folder for a full retry.
