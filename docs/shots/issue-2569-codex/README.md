# R545 battle lighting direction check

Run 6 uses the same installed hulls on both sides. The paint-only edits from runs 4 and 5 are out of the branch. The older R523 shot already on main is historical, not R545 evidence.

The V2 sun is lower, the opposite fill is weaker, and the sky reflection lobe points back at the sun. The thin rim remains confined to hull surfaces. A softer rim and capped authored glow protect the Glasswright shell. No change to the battle grade, exposure, bloom or weapon and death effects.

## Reproduce the CPU comparison

1. Run Godot headless through tmo with the project at godot and the absolute path to contrib/opus/pc/2569/export_pilots.gd as the script. After the argument separator, pass the absolute path to the installed gen/ships and a new private output folder. The exporter reads the six packed hull scenes and writes only private GLBs.
2. Run Blender background through tmo with PC_GPU_MODE=none and contrib/opus/pc/2569/cloud_direction.py as the Python script. After the separator, pass --assets with the GLB directory and --out with a new frame directory. lighting_profiles.json records the main pin and the R545 settings. Both keys run at cameras 170 and 26 with the same geometry, texture maps and framing.
3. Run review.py cloud FRAMES SHOTS to print the luminance table and make the review sheets. Add --draft to inspect a local render. The default refuses to stamp an unpushed capture with a commit. A review render must come from the clean pushed checkout, and the output belongs in the job's shots folder.

The proof is a Cycles CPU direction check, not a Forward+ capture. It approximates the battle lighting and sky reflections. It does not simulate the battle grade, bloom, effect timing or Godot's shadow filtering. Camera 170 is sampled at native 1080p framing and enlarged only on the sheets. The measurement uses display luminance on shared opaque hull pixels. Directly lit and shadow pixels come from normals and key visibility, not from brightness. Recess and armour pixels come from short hemisphere occlusion rays. The second key rotates 90 degrees horizontally without moving the camera or the hull.

## Board follow-up after green checks

Run [contrast_pilots.bat](../../../contrib/opus/pc/2569/contrast_pilots.bat) from the reviewed checkout. It uses the same installed hull cache for two Forward+ look bench runs with the live battle grade, then makes 170 and 26 pairs for the six pilots against the darkest captured sky. The bench also records the Sunward cruiser death and the macro-shell crit. Check those effects for bloom and readability and check close shots for pearl and seams, Chorus colour, bow glare and contact shadows.
