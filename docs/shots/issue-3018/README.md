# Issue 3018 run 3: the satin grown shell is the Chorus default

Stage: cloud preview only (stage 4 clay and a stage 5 cloud bake at 1024, 8 samples). Not installed, not the PC bake.
Each `r3_<game code>_stock_vs_grown_vs_satin.jpg` shows main 414b0fef (stock bands, clay), this branch (grown shell, clay)
and this branch painted with the satin stack.

With no `R209_LOOK_VARIANT` set, every Chorus recipe now builds the approved C1+A3b shell and satin stack. B21_11 builds the
same geometry as the approved run 2 (`R209_LOOK_VARIANT=C1+A3b` on main): one hash over all 96 meshes matches.

Cloud proof per hull (stack cover self-test, stage 5 bake, surface check, detail check, export7, check_export, death seam):

| Hull | Shell coverage (bow/mid/stern/belly %) | Turrets | Detail: normal, albedo, roughness | check_export | Death seam inside-outside |
|---|---|---|---|---|---|
| B16_23 (C10) | 100/100/100/100 | 4 (sheet guns) | 8.63 deg, 0.052, 0.146 | PASS | 0 |
| B21_11 (C11) | 98.8/100/100/99.3 | 6 grown flank sacs | 11.37 deg, 0.055, 0.099 | PASS | 6 (same geometry as run 2) |
| B19_11 (C12) | 100/100/100/100 | 0 | 8.26 deg, 0.057, 0.151 | PASS | 0 |
| B20_11 (C13) | 100/100/100/100 | 0 | 8.40 deg, 0.055, 0.143 | PASS | 0 |
| B22_11 (C14) | 100/100/100/100 | 1 (sheet gun) | 7.56 deg, 0.068, 0.155 | PASS | 146 (main has 151) |
| CS1BA2 (spore craft) | 100/100/100/100 | 0 | 8.04 deg, 0.041, 0.139 | PASS | 0 |

What each hull gets:
- All six: plates grown into the skin (no separate shell), the satin stack, the dimmer glow, and bone painted dark horn.
- B21_11 only: the torn breach collar, the blade row welded into the crest, the rolled bow and stern, and the six moving flank
  sac skins. Those are tied to its tendril weapon slot and the six-seat Godot contract, so other hulls keep their sacs as parts.
- C12, C13 and C14: their sac caps are grown into each sac's own skin with a grown shoulder in the hull, not loose caps.
- C10 has no capped sacs (its brood sacs hang on necks). Every hull other than B21_11 keeps its head and tail as drawn
  outside the sheet's own shell stations.
- C14's hp_breach_5 moved from (-2.8, 0.55) to (-2.5, -0.35): without the proud shell, its old spot beside the L3 launch
  neck had no open hull clear of parts.
