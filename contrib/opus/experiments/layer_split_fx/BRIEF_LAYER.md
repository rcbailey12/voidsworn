# Layer agent brief (issue 2419, layer-split effects experiment)

You own ONE effect layer: **{LAYER}** ({LAYER_WHAT}). Other agents own the other five layers at the same time, each in its own
checkout. One agent doing a whole explosion gets the overall shape right and the parts coarse; your job is to make your one
layer look excellent up close, judged in your own close-up clips, without touching the other layers.

## Where you work

- Your checkout: `{DIR}` (a git worktree, branch `layer/{LAYER}`, already imported; Godot project at `{DIR}/godot`).
  Work only there. Commit there with messages ending "Refs #2419". Do not push. Do not touch /home/user/voidsworn.
- Godot 4.7.2 is `godot`. Run a parse check after every edit:
  `cd {DIR}/godot && timeout 300 godot --headless --check-only --script res://fx/layers/{LAYER}.gd` and for any existing file you
  edited, `timeout 600 godot --headless --path . --quit-after 2 2>&1 | grep -E "SCRIPT ERROR|Parse Error"` must print nothing.
- Render a clip (Forward+ on the lavapipe software renderer, about 3.5 s of effect at 30 fps, 960x540):
  `bash {DIR}/contrib/opus/experiments/layer_split_fx/tools/clip.sh {DIR}/godot <row[,row]> <cam> <layers> <outdir> "<label>"`
  - rows: `ls_sunward_death`, `ls_glass_death`, `ls_heavy_hit` (comma list in one call shares the 4 minute setup: batch
    them). cams: `26` (close) or `170` (battle camera).
  - layers: `""` renders today's game; `{LAYER}` renders with your layer on.
  - It writes `<row>__c<cam>__<tag>.mp4` and a contact sheet `.jpg` (12 frames). LOOK at the jpg with the Read tool every time;
    to see one exact frame, extract it with `ffmpeg -ss <sec> -i X.mp4 -frames:v 1 f.png` and Read it.
  - **Renders are serialized across all six layer agents** (one Godot at a time, or the 16 GB container runs out of
    memory), so a call can wait in the queue for a long time. Always start it with Bash `run_in_background: true`, then wait
    for its completion notice (do not sleep-poll). One render of all three rows at one camera takes about 15 minutes of
    its own. **Budget: at most 4 render calls in total** (for example r1 and r2 at camera 26 on the rows your layer touches,
    a final r3 at camera 26 with all three rows, and one final at camera 170). Use the time between renders to read code
    and get the next revision right; extract single frames from the mp4 to look closely.
  - Today's clips (the before pictures, all three rows at both cameras, r0) are already rendered at
    `/home/user/voidsworn/contrib/opus/experiments/layer_split_fx/before/`. Read their contact sheets first; do not re-render
    them.
- Put your clips in `{DIR}/contrib/opus/experiments/layer_split_fx/layers/{LAYER}/` named with revision, e.g.
  `ls_sunward_death__c26__{LAYER}_r2.mp4` (rename after clip.sh). Keep the before clips and your final after clips (camera 26 for
  all three effects, plus camera 170 for the final). Do not copy the before clips. Keep total under 15 MB.

## The switch (already built, do not change it)

`godot/fx/fx_layers.gd`: `const LAYERS := preload("res://fx/fx_layers.gd")`; `LAYERS.on("{LAYER}")` is true only when the run sets
`VS_LAYER_SPLIT` to include it. `LAYERS.mod("{LAYER}")` returns your script `res://fx/layers/{LAYER}.gd` (loaded only when on) or
null. **With the switch off the game must be byte-for-byte today's behaviour**: no extra random draws, no extra nodes, no
changed numbers. So every edit to an existing file is a gated call like:

```gdscript
var LY = LAYERS.mod("{LAYER}")
if LY != null:
	LY.big_core(fx, s, p, R, tint)   # your new layer
	return                            # or skip only the old piece you replace
```

Rules for edits:
- Put all new logic in `godot/fx/layers/{LAYER}.gd` (static funcs, `extends RefCounted` or no extends). Keep insertions into
  existing files to small gated blocks, and list each one (file, function) in your report. Only touch the functions that draw
  your layer; leave every other layer's drawing as it is, even when it is in the same function.
- Reuse the existing pools and materials (fx.spr, fx.spark, fx.light, fx.flash_at, flipbooks, the debris pool, the shaders'
  uniforms). New shaders or meshes are fine if they are cheap; no 2D painted sheets for hull damage (R416).
- Stay inside today's caps: the flash counter (fx.flash_ok / fx.flash_at, 3 big flashes a second by area, hero priority), flame
  at most 0.70 s, hot core at full heat at most 0.25 s (flame only; sparks, debris, gas and embers may live longer), pool sizes,
  fx.quality == "low" must still draw less. Reduce flashing must still soften.
- Faction rules (faction_looks.json is the only colour source; read it via the ship's `s.fac` / `dcol` / `boom_col` /
  `fx.spark_colour` as the existing code does): **no flame and no smoke on Glasswright (ithar), Eclipse (deathless) or Chorus**.
  Glasswright: shatter, glinting panes, white core with a rainbow fringe, cool glints, never orange sparks or red embers.
  Sunward (voidsworn): ember gold, smoke kept low (Ryan cut the smoke puff). Directorate (hegemony): blue-white, steel-blue.
  The flash core stays white or near white for everyone.
- **Never random straight-line sparks.** Ryan's goal (Nov 29): "I just want high quality effects around damage and explosions,
  not random straight line sparks."
- Effects start on the ship (a hard point, breach anchor or hit surface), never in empty space.

## Read first (only these)

- `docs/playbooks/deaths_and_hits.md`: "Six rules", "How each faction dies", and "{PLAYBOOK_SECTION}".
- The code for your layer: {CODE_POINTERS}
- `godot/fx/API.md` for fx.spr / fx.spark / fx.light signatures.

## Done when

1. Your layer reads clearly better up close (camera 26) on the three effects where it appears, and still reads at camera 170.
   Judge by looking at your clips, not by reasoning. Loop: render, look, fix, until it reads well or the budget is spent.
2. Off is unchanged: `git diff` shows only gated blocks in existing files, and these checks pass with the switch off:
   `cd {DIR}/godot && for t in fx/test/faction_death_style_check.gd fx/test/death_spawn_check.gd fx/test/flash_area_check.gd fx/test/hit_recipe_check.gd; do timeout 900 godot --headless --path . --script res://$t 2>&1 | tail -2; done`
   and the same four with `VS_LAYER_SPLIT={LAYER}` set also pass.
3. Commit on `layer/{LAYER}`. Report back in under 300 words: what you changed (gated insertions listed), which effects your
   layer appears in, the clip paths (before and after), what you judged better or not, roughly how many extra particles,
   lights or draw calls the layer adds at peak, and how many clip renders you used. Be honest if the layer did not improve.
