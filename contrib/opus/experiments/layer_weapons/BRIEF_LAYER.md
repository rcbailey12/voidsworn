# Layer agent brief (issue 2436, layered weapon effects)

You own ONE weapon effect layer: **{LAYER}** ({LAYER_WHAT}). Four other agents own the other weapon layers at the same
time, each in its own checkout. This is the method of issue 2419 (PR 2428), which Ryan judged "significantly better" and
made the standard for every effect (R485, R486): one agent doing a whole effect gets the shape right and the parts coarse;
your job is to make your one layer look excellent up close, judged in your own close clips, without touching the others.

The weapons are the heavy families of the plan (contrib/opus/plans/layered_effects_plan.md step 5, Neon review 2443),
named by their look in fx_weapons.gd: **torp** (Sunward torpedo), **rockets** (Ashfall missiles), **macro** shell (Sunward
heavy battery), **lance** beam (Sunward) and **gauss** (Eclipse rail slug). Build so the rest of each family picks it up where
it can: the torp code path also serves star torpedoes; the lance branch serves ion, pulsar and doom beams. **las** is a
light family: the lead gives it one combined pass after your branches merge, so do not tune for it, but do not break it.

## Where you work

- Your checkout: `{DIR}` (a git worktree on branch `wlayer/{LAYER}`, already imported; Godot project at `{DIR}/godot`).
  Work only there. Commit there with messages ending "Refs #2436". Do not push. Do not touch /home/user/voidsworn.
- Godot 4.7.2 is `godot`. Parse check after every edit:
  `cd {DIR}/godot && timeout 300 godot --headless --check-only --script res://fx/layers/{LAYER}.gd` and, for any existing
  file you edited, `timeout 600 godot --headless --path . --quit-after 2 2>&1 | grep -E "SCRIPT ERROR|Parse Error"` must
  print nothing.
- Render clips (Forward+ on the lavapipe software renderer):
  `bash {DIR}/contrib/opus/experiments/layer_weapons/tools/wclip.sh {DIR}/godot <row[,row...]> <cam> <layers> <outdir> <label> [WxH]`
  - Rows (godot/bench/look_moments_layer_weapons.json): `lw_<w>_muzzle`, `lw_<w>_flight`, `lw_<w>_close` (camera 26) and
    `lw_<w>_wide` (camera 170) for w in torp, rockets, macro, lance, gauss (and las, the lead's); `lw_torp_shield_close`,
    `lw_macro_shield_close`, `lw_gauss_shield_close`, `lw_las_shield_close` (camera 26) and `lw_las_shield_wide` (camera 170). Comma-list rows in one call: they share the
    scene setup (several minutes).
  - layers: `""` renders today's game; `"{LAYER}"` renders with only your layer on. Leave the six 2419 death and hit
    layers off in your renders: Neon's review found bugs in them (a warm smoke underglow, a gold debris tint, stray flash
    lights) that another thread is fixing now, so do not build on those parts.
  - WxH: use `640x360` while iterating (about twice as fast); your final render is `960x540`.
  - It writes `<row>__c<cam>__<tag>_<label>.mp4` and a contact sheet `.jpg`. LOOK at the jpg with the Read tool every
    time; for one exact frame, `ffmpeg -ss <sec> -i X.mp4 -frames:v 1 f.png` and Read it.
  - **Renders are serialized across all agents** (one Godot at a time or the 16 GB container dies), so a call can wait in
    the queue a long time. Always start it with Bash `run_in_background: true` and wait for its completion notice; never
    sleep-poll. Software rendering costs several seconds a frame. **Budget: at most 4 render calls**, only on the rows your
    layer touches (for example r1 and r2 at 640x360, r3 at 640x360 or 960x540, and a final 960x540 at camera 26). The lead
    renders the camera 170 pairs. Use the time between renders to read code and get the next revision right.
  - Today's clips (the before, r0, 960x540) are at `/home/user/voidsworn/contrib/opus/experiments/layer_weapons/before/`
    (they may still be rendering when you start: read the code first). Do not re-render them.
- Put your kept clips in `{DIR}/contrib/opus/experiments/layer_weapons/layers/{LAYER}/` (your final 960x540 clips and
  sheets; drop the 640x360 iterations). Keep the folder under 8 MB.

## The switch (already built; do not change fx_layers.gd)

`godot/fx/fx_layers.gd`: `const LAYERS := preload("res://fx/fx_layers.gd")` (already in fx_weapons.gd, fx.gd, fx_death.gd,
fx_hull.gd); `LAYERS.mod("{LAYER}")` returns your script `res://fx/layers/{LAYER}.gd` (loaded only when on) or null.
**With the switch off the game must be byte-for-byte today's behaviour**: no extra random draws, no extra nodes, no changed
numbers. Every edit to an existing file is a small gated block:

```gdscript
var LY = LAYERS.mod("{LAYER}")
if LY != null:
	LY.something(fx, ...)   # your layer
	return                   # or skip only the old piece you replace
```

- All new logic goes in `godot/fx/layers/{LAYER}.gd` (static funcs, `extends RefCounted`; an empty file is there now).
  {EXTEND_NOTE}
- Touch only the code that draws your layer: {OWNS}. Leave every other layer's drawing as it is, even inside the same
  function; another agent owns it and your branches are merged afterwards, so keep your insertions small and separate.
- Reuse the existing pools and materials (fx.spr, fx.spark, fx.light, fx.flash_at, fx.flight_streak, fx.rib, flipbooks,
  the debris pool, shaders' uniforms). New shaders or meshes are fine if cheap; no 2D painted sheets for hull damage (R416).
- Stay inside today's caps: the flash counter (fx.flash_ok / fx.flash_at: 3 big flashes a second by area, hero priority),
  flame at most 0.70 s and full heat at most 0.25 s (flame only; sparks, debris, gas and embers may live longer), pool
  sizes; fx.quality == "low" must still draw less; Reduce Flashing must still soften. A weapon fires many times a battle:
  keep the per-shot cost low (count your extra sprites, lights and draw calls).

## Look rules (from the rulebook and Ryan)

- faction_looks.json is the only colour source (read it the way the code does: the shot's `col`, `fac`, `fx.spark_colour`,
  the faction look helpers). Each faction keeps its own cues; skip a part only where faction rules forbid it: **no flame and
  no smoke on Glasswright (ithar), Eclipse (deathless) or Chorus**. Sunward (voidsworn): ember gold, smoke kept low.
  Directorate (hegemony): blue-white, steel-blue; **a Directorate shield contact flash is crisp white, never warm** (R476).
  Eclipse: violet-white and white-gold. Plasma is light blue (R46).
- **Never random straight-line sparks.** Ryan (Nov 29): "I just want high quality effects around damage and explosions, not
  random straight line sparks."
- Effects start on the ship (the muzzle, a hard point or the hit surface), never in empty space (RULEBOOK 6.7).
- Hits must read at camera 170 (R208): subtle is a fail. Big hits and kills never read as a glance (R476).
- Torpedoes fly flat (no climbing or diving arcs between heights).
- Shields: one shield pool; the resting look is Rim and Gap; a shield hit makes no smoke, only an energy crackle (R271);
  the shield response uses the existing shield contact point and hits list only, with no extra raycasts and no extra lights
  per shot; impact ripples use the shield shader's hits array, never a separate flat ring; **shield failure stays the clean 1.23 s
  collapse** (fx_ship.gd `_break_collapse`): do not touch it.
- No em dashes anywhere (code comments and notes included).

## Read first (only these)

- `docs/playbooks/deaths_and_hits.md`: "The hits, upgraded", "Shared battle sparks" and "Weapon firing and hit reactions".
- `docs/playbooks/effects.md` section 1 (Target).
- `contrib/opus/experiments/layer_split_fx/NOTES.md` (what the 2419 layers did and what they cost).
- `godot/fx/API.md` for fx.spr / fx.spark / fx.light / fx.flight_streak / fx.rib signatures.
- The code for your layer: {CODE}

## Done when

1. Your layer reads clearly better up close (camera 26) on the weapons where it appears, and still reads at camera 170
   (look at a frame of the lead's wide before clip and reason about pixel size, or use one render on a `_wide` row if you
   have budget). Judge by looking at your clips, not by reasoning. Loop: render, look, fix, until it reads well or the
   budget is spent.
2. Off is unchanged: `git diff main` shows only gated blocks in existing files, and these pass with the switch off and with
   `VS_LAYER_SPLIT=all`:
   `cd {DIR}/godot && for t in {CHECKS}; do timeout 900 godot --headless --path . --script res://$t 2>&1 | tail -2; done`
3. Commit on `wlayer/{LAYER}`. Report back in under 300 words: what you changed (each gated insertion as file, function),
   which weapons your layer touches, the kept clip paths, what you judged better or not (be honest if it did not improve),
   roughly how many extra sprites, lights or draw calls a shot adds at peak, and how many render calls you used.
