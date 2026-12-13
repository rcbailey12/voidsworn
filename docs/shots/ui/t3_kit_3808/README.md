# Tier 3 kit demo (issue 3808, run 1)

Stage: kit demo, not wired into any screen. Rendered at commit 20fa20d33654 with
`godot --path godot --script res://ui/theme/t3/t3_kit_demo.gd -- <out.png> <commit> <k>` under xvfb, GL Compatibility
renderer (the game runs Forward+; 2D UI draws the same, colours may differ slightly).

- `t3kit_r1_demo_1080_not_wired.png`: the 1920x1080 still (k 1). `t3kit_r1_demo_720_not_wired.jpg`: the same at 720.
- `t3kit_r1_4k_crop_*.png`: full-size crops of the 3840x2160 render (k 2): target card, arc bench, utility panel,
  motion strip.

Motions are frozen with `Tween.custom_step` so the still shows them: FIRE holds the recessed press, HIT and the jump
readout are mid-tick, the hull and shield bars show the scar, the strip shows enter at 0, 0.05 and 0.10 s (detent drop
plus the ember scan rule), enter done, and leave at 0.05 and 0.08 s (shutter).
