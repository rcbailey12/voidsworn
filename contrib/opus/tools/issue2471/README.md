# Issue 2471 picture tools (cloud)

The before and after sheets on PR for issue 2471 (SIZE2471-STATION, SIZE2471-CAPITALS) were made with these.

1. Copy the installed hulls' folders (glb plus maps) from the PC build (`build\godot\assets\ships\<code>\`) to a folder
   and set `SHIPS` in `shots.gd` to it.
2. Copy `shots.gd` to `godot/tmp_2471/shots.gd` (it preloads the game's own battle, board and ship view).
3. For each scene (`station`, `capitals`, `ladder`) and mode (`before`, `after`):
   `VK_ICD_FILENAMES=/opt/lavapipe/lvp_icd.json xvfb-run -a -s "-screen 0 1920x1080x24" godot --rendering-driver vulkan --path godot --script res://tmp_2471/shots.gd -- <scene> <mode> <out.png>`
   "before" draws every hull at 1.6 times its class length with main's band logic; "after" uses the size law and the
   battle's own rest pose and band (`_set_rest_band`).
4. `python3 sheet.py` in the output folder crops the middle at true pixels (camera 170) and labels the pair.

These are cloud renders (Forward+ on lavapipe, plain lights, no board effects), not look_bench captures.

The `ladder` scene (SIZE2471-LADDER) puts one Directorate ship of each class on one hex row, every second hex, nose up
the screen, for Ryan's Nov 30 note that the top tier must read "powerful and distinct". Its sheet is built by hand from
the printed LABEL lines (ship name, screen x, drawn length).
