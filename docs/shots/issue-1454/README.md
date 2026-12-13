# Issue 1454 run 1 pictures (PR 3824), captured at 41929307. Stage: built in game, not yet Neon-looked.

- `open_iron_cb1_41929307_{off,on}_c{60,140}.jpg`: CB-1, the same board rings with Colorblind mode off and on, ships hidden
  (cloud), from `render/colorblind_capture.tscn`. Off: target red, in-reach orange, hover ember, danger red. On: target
  crimson corner brackets, in reach from the plan near-white dashes, hovered hex amber double line, danger crimson dots.
- `CB-1_c{60,140}_off_vs_on_41929307.jpg`: the same two frames side by side (left off, right on), 1280x720 each; made
  from the originals above, so they carry no provenance file of their own.
- `REF1_rules_top.png`, `REF1_rules_sunward.png`: REF-1, How to play > Rules reference at 1920x1080,
  UI scale Normal (from `ui/test/front_end_shots.gd --no-showcase`), top of the page and the Sunward groups opened.
- `F2_settings_normal.png`: Settings with the Colorblind mode switch at the end of the Battle column.
The cce6dd9f fix (refresh every live board) changes no pixel in these captures.

## Run 1b (REF-1 fixes from Neon's look, captured at c1f7cf94; stage: built in game, not yet Neon-looked)

- `REF1_rules_top.png`, `REF1_rules_sunward.png`, `REF1_rules_ships.png` replace the run 1 REF-1 shots (same names plus
  the Ships shot): title and topic rail fixed, the text in one UI-F2 panel and recessed well that scrolls on its own,
  disclosure markers (right closed, ember down open) with an indented ember rail, faint row dividers, shared terrain and
  gun-trait copy said once, only "Rules reference" picked. CB-1 pictures above are unchanged from run 1.

## Run 2 (Astra's UI review finding 3 plus Board item 4 and Artoo's split, captured at 22d87417; stage: built in game, cloud direction check)

- `REF1_rules_top.png`, `REF1_rules_sunward.png`, `REF1_rules_ships.png` replace the run 1b shots at the same names. New
  in `REF1_rules_top.png`: the To hit row "From 2 hexes to best range, -2 aim a hex" (R560, from RANGE_STEP) with its
  worked example (Oath lance, aim 82, best 6: 72 at six hexes, from the rules' nearRangeCost), the row "Past best range,
  plus falloff" (Oath lance at 7 hexes: 72 - 6 = 66), and the Terrain rows split:
  "Asteroids, Wreck: Ships can cross for 1 extra movement point. Blocks line of fire." and "Station, Planet: Blocks
  movement and line of fire." The Movement row now says "Move through an enemy ship, rock or wreck" (below the fold; the
  check reads it).
