# R509 contrast pilots

`R209_PAINT_VARIANT=contrast_a` changes the value layout. `contrast_b` keeps A and adds one broad faction colour cue. With the variable unset, the default paint is unchanged.

| Hull | A | B |
| --- | --- | --- |
| V16_37 | Forged bow cap, midship iron deck and near-black aft | Frost-white midship marking. Ember stays in the lights |
| H10_23 | Titanium bow cap, steel-grey midship and dark blue-grey drive block | Steel-blue bow collar below the existing trim value cap |
| D21_23 | Violet bow cap, lighter midship shades and violet-black aft | Saturated violet shade band |
| C14s_23 | Rust-lit bow cap, iron midship and soot aft. The salvaged plates keep their colours | Broad red oxide band behind the nose |
| I15_11 | Warm pearl bow, pale midship ribbons and a darker pearl aft | Violet and sapphire carry the band in reflected colour and glow, inside the existing glass seams |
| B20_11 | Bone-toned bow cap, horn midship shell and dark horn aft | Ochre horn and olive hide at midship, with bile light only in the folds |

## Why the first bake looked unchanged

The RTX 5080 run at `81bcbfbd` baked all three stacks. For V16_37 the stage 5 report recorded the default, `contrast_a` and `contrast_b` as requested. The GLB itself was byte-identical because it points to external textures. All three preview cache checks passed, including the hashes of the GLB and its external maps. The exported hull colour maps had distinct hashes and retained the very small bake differences.

| V16_37 mean absolute RGB difference, 0 to 255 | Control vs A | Control vs B | A vs B |
| --- | ---: | ---: | ---: |
| Stage 5 hull albedo, nonblack control texels | 1.90 | 1.94 | 0.24 |
| Exported hull colour map, control texels above 5 in any channel | 2.59 | 2.68 | 0.44 |
| Frontier bench, camera 170, 160 by 100 centre crop at true pixels | 0.40 | 0.42 | 0.09 |
| Frontier bench, camera 26, same centre crop for all versions | 0.53 | 0.55 | 0.11 |

Small gains on already dark paint left A weak. B largely kept A's low value, and neither option painted the eligible fittings in the parts atlas. The revised options set explicit paint targets at shared hull and part stations, leave the original texture in the mix and give the faction band its own value. The Glasswright band stays inside existing seams. The Chorus band uses dry ochre horn and only lights occluded folds.

## Make the direction sheets

On a cloud worker with Blender 4.5, Pillow and SciPy, run this one-hull check before booking the PC bake.

```sh
python contrib/opus/pc/2569/cloud_direction.py /path/to/blender /path/to/review/shots --pilot V16_37
```

The one-hull check shows the default and both options on V16_37. Pass `--pilot` again to add I15_11 or B20_11 and check the seam or fold masks. Omit `--pilot` to make all six sheets.

```sh
python contrib/opus/pc/2569/cloud_direction.py /path/to/blender /path/to/review/shots
```

It bakes the current default stack and both options at 1024 on Cycles CPU, then builds one stamped sheet per hull. The camera 170 row is a true-pixel crop of the 1920x1080 game framing. The camera 26 and hero rows are fitted to the page. The default column is a rebuild, not a capture of Ryan's installed hull. Cycles approximates the game lights and does not reproduce Forward+ reflections or post-processing.

## Board pick on the PC

After the cloud check shows the difference, follow the normal review and GPU clearance and double-click `contrib/opus/pc/2569/contrast_pilots.bat` from the reviewed checkout. It runs only ship_job's paint stage, converts the result to review-only GLBs and makes twelve stamped look_bench comparisons. Each shows the installed paint, the same-rebuild control and one option at cameras 170 and 26. Pick with the Godot comparisons. The cloud hero rows are for judging how the chosen direction handles fine detail. Nothing is installed or published.
