# Neutral shipyard pilot | Refs #2924

The campaign map layout owns the silhouette. The SY-A shipyard bay supplies the dark work floor, rail lines, repeated posts and work-light tone. See the [build sheet](../../../../docs/ship_pipeline/build_sheets/neutral_shipyard/README.md) for every part and what changed from the 2486 concept.

**pilot_run.bat verify** builds both GLBs and manifests in TEMP with CPU Blender, runs the surface-detail floor on the visible world-trim UVs, reads the actual exports through check_export.py, runs the kit selftest, then checks the Godot imports headless. Nothing is installed. Each variant keeps its own recipe, GLB, build manifest, detail report and export report. The export report carries sampled clearance, anchor position and seating, triangles, bytes and VRAM estimates. The compressed estimate assumes three mipped BC textures plus the exported vertex/index buffers, not a measured board memory delta.

The R549 joint check runs on both meshes before export. The paint stack highlights the real machined chamfers and keeps recess wear where nearby geometry casts shade. The checker rejects a highlight on a flat split, and the trim selftest turns off the grain and pitting to prove the colour, ORM and normal maps do not draw their own seams. Each build manifest records its checked face count as `painted_joint_faces`.

## Board capture

Queue **pilot_run.bat capture** on a GPU-capable lane with the two installed ship assets available to the checkout. The watchdog admits the GPU steps. The pilot reads the scratch GLBs directly, applies the authored neutral hull finish and import LODs, and keeps the Sunward V17_37 and Meridian H10_23 at game size. Camera 170 shows all three together. Camera 26 shows native work-area and hull crops side by side. The PNGs say **pilot bake, not installed**, carry picture provenance, and report the scenery's fitted-anchor sweep. The ship-only anchor_overlay.gd does not load an uninstalled prop. The pilot checks and shows the prop's equivalent result, based on GLB triangles of each anchor's own fitting, followed by readback of those anchor positions from Godot.

The capture step writes S2_pilot.png and S2w_pilot.png, with provenance sidecars and metrics, to the checkout's sibling issue-2924/shots. No ship cache, station manifest, map, or campaign scene changes. These are review builds under R547, not final bakes.
