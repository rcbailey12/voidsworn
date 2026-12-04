# Neutral shipyard pilot | Refs #2924

The campaign map layout owns the silhouette. The SY-A shipyard bay supplies the dark work floor, rail lines, repeated posts and work-light tone. See the [build sheet](../../../../docs/ship_pipeline/build_sheets/neutral_shipyard/README.md) for every part and what changed from the 2486 concept.

**pilot_run.bat verify** builds S2, S2w and the three station variants in TEMP with CPU Blender. It runs the visible-skin stage 5 floor, reads the GLBs through check_export.py and both kit selftests, then checks the four comparison imports headless. Nothing is installed. Each variant keeps its own recipe, GLB, build manifest, detail report and export report. The yard report carries sampled clearance, anchor position and seating, triangles, bytes and VRAM estimates. The compressed estimate assumes mipped BC textures plus exported buffers, not a measured board memory delta.

The R549 joint check runs before export. Broad shade changes belong to connected plates, and the shared ship paint stack fits shadow, wear and runoff only to modeled creases and recesses. The checker rejects a highlight on a flat split. The export selftest checks for unwanted lines or grain in the neutral albedo, roughness and normal fields. Each build manifest records the machined face count and the fitted profiles. The export check samples the jagged deck opening, checks the missing west crown and displaced three-way frame section, measures scorch at the breaks, and verifies the wreck's dead work lights.

## Board capture

Queue **pilot_run.bat capture** on a GPU-capable lane with the two installed ship assets available to the checkout. For this run set `SHIPYARD_BOARD_RUN=6`. The watchdog admits the GPU steps. The pilot reads scratch GLBs directly, applies the authored neutral hull finish and import LODs, and keeps Sunward V17_37 and Meridian H10_23 at game size. Each sheet shows one prop beside both ships at camera 170 and shows native detail crops at camera 26. The PNGs say **pilot bake, not installed**, carry provenance, and report the fitted-anchor sweep. The pilot checks seating from export and reads back each anchor position in Godot. It reports the off-hull count without projecting markers through steel.

The capture writes `S2_pilot.png`, `S2w_pilot.png`, `station_T2_pilot.png` and `station_T2_broken_pilot.png` with provenance sidecars and metrics to the checkout's sibling `issue-2924/shots`. No ship cache, station manifest, map, or campaign scene changes. These are review builds under R547, not final bakes.
