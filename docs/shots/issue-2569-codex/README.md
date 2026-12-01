# R509 contrast pilots

`R209_PAINT_VARIANT=contrast_a` changes the value layout. `contrast_b` keeps A and adds one broad faction colour cue. With the variable unset, the default paint is unchanged.

| Hull | A | B |
| --- | --- | --- |
| V16_37 | Bright forged prow, iron deck, dark spire roots | Forge-orange iron belt across the midship |
| H10_23 | Titanium prow and deck over dark joins and a cooler drive block | Ice-blue bow collar |
| D21_23 | Violet prow armour and lighter shade plates over a dark bus and bell housings | Brighter violet midship shade band |
| C14s_23 | Rust-lit prow, uneven midship plate field and soot aft | Broad red oxide band behind the nose |
| I15_11 | Warm pearl bows, darker silver-shadowed saddles and quieter glass leaves | A violet and blue glass band in the existing seams only |
| B20_11 | Chalky horn prow and midship shell over wet hide and dark folds | Yellow-green bile light in the midship folds |

## Make the direction sheets

On a cloud worker with Blender 4.5, Pillow and SciPy, run from the full reviewed checkout:

```sh
python contrib/opus/pc/2569/cloud_direction.py /path/to/blender docs/shots/issue-2569-codex
```

It bakes the current default stack and both options at 1024 on Cycles CPU, then builds one stamped sheet per hull. The camera 170 row is a true-pixel crop of the 1920x1080 game framing. The camera 26 and hero rows are fitted to the page. The default column is a rebuild, not a capture of Ryan's installed hull. Cycles approximates the game lights and does not reproduce Forward+ reflections or post-processing.

## Board pick on the PC

After the reviewed commit is available and the GPU is cleared, double-click `contrib/opus/pc/2569/contrast_pilots.bat` from that checkout. It runs only ship_job's paint stage, converts the result to review-only GLBs and makes twelve stamped look_bench pairs against the installed paint at cameras 170 and 26. Pick with the Godot pairs. The cloud hero rows are for judging how the chosen direction handles fine detail. Nothing is installed or published.
