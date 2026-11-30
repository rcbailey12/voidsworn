# Layer-split effects experiment (issue 2419, run 1)

Ryan, Nov 30: try the scale-split idea "especially for effects". One agent owned each layer of an explosion and judged
it in its own close-up clip; the lead merged the six and judged them together.

## Verdict

Worth keeping as a working method for effects. Four of six layers clearly improved what they touched at camera 26, and
the combined result is better on both deaths. The heavy hit gained less. The cost was wall-clock time: the cloud has no
GPU, so every clip rendered on the CPU through one shared queue.

| Layer | Sunward death | Glasswright death | Heavy hit | Peak cost |
|---|---|---|---|---|
| flash | clearly better: compact burst at the bite, not a screen-filling cloud | same; grey front ring removed | better: half the size, on the plate | 1 sprite and 1 light per flash, no new flash bookings |
| core | clearly better: ember-gold fireball that cools from the rim and snuffs out | clearly better after the lead's r2 fix: white core, faint broken rainbow on shard edges | neutral: cleaner, less punch | 3 quads a death, 1 a hit, one new shader |
| debris | clearly better: 25 to 35 painted fragments from the bite, plates with cooling torn rims | small gain: pearl panes, never orange | clearly better: graded throw, big plates peel and linger | about 30 more pooled fragments a death, 13 a torpedo hit; 3 physics bodies on Glasswright |
| smoke | small on purpose (kept low) | nothing (no smoke faction) | clearly better: steel-blue gas jet that thins over 3 to 5 s | 1 draw call, about 8 puffs a hit |
| sparks | a bit better: curved threads, still too white | clearly better: twinkling prismatic glints | marginal | 1 draw call, counts as today |
| scorch | clearly better: glowing cracks that cool, soot streaks, glowing torn lips | slightly better: pearl crackle | no visible wound in this clip | shader work only |

Frame budget: not measured. The cloud cannot time frames (software renderer), and every layer stays inside the existing
pools, the flash counter and the flame caps. A GPU frame-time check belongs on the PC before any switch-on.

## What to look at

- `sheets/*__before_after.jpg`: today (top) against all six layers on (bottom), 6 moments, both cameras.
  The Glasswright camera 26 sheet has a third row, r2, after the lead fixed the core's rainbow ring.
- `before/` (r0, today), `after/` (r1 all layers; `ls_glass_death__c26__all_r2` is r2), `layers/<layer>/` each agent's
  own close clips. All cloud renders: old `hulls_hi` stand-in hulls (grey, no wreck kits), environment quality high.
- PC renders with real hulls (Board jobs on the relay): before `pc-out-opus2419before`, after `pc-out-opus2419after`
  (pinned 59aff39e, so the Glasswright fringe there is r1).

## Findings outside the experiment

- The Glasswright death shows a grey smoke-like wreath: the shared death front ring (`fx_death.gd` `_core_flash_inner`,
  `RING_DEATH_FRONT`), sized in camera-170 pixels. On the PC its lower edge is cut by a stepped straight line that stays
  with environment quality high, so something rectangular in front writes depth (Board probe `pc-out-opus2419ringprobe`).
  The flash layer drops that ring on Glasswrights and below camera radius 100; today's path still has it.
- Long straight light shafts at the Glasswright split belong to no layer (`fx_death_beats.gd` prismatic shafts); they
  read as the straight lines Ryan dislikes.
- Sunward sparks under the layer still run too white; lower their brightness so the ember gold shows.

## The switch

Everything is behind `VS_LAYER_SPLIT` (all, or a comma list of flash, core, debris, smoke, sparks, scorch) or the
project setting `rendering/effects/layer_split`, default empty, not written to project.godot. With it off, no layer
script loads and the gated blocks skip, so the game draws today's effects. Checks run at the merge (59aff39e):
faction_death_style, death_spawn, flash_area and hit_recipe pass with the switch off and with `all`. The full Godot suite
runs in GitHub's checks on the PR. Bench tooling added: `look_bench.gd --env-quality --grid` and `scene_gate.gd
--env-quality` (cloud only; the PC never passes them).

## Cost of the method

- 6 layer agent runs (about 200 to 250 thousand tokens each), one lead run, no review rounds yet.
- Renders: 22 clip calls, of which about 4 were wasted. Three ran before the lead copied the missing `.import` files into
  the worktrees, so their atlases did not load. One more was killed by the 2 hour background limit while queued.
- Wall clock: about 6.5 hours, almost all of it the serialized CPU render queue (about 15 minutes per three-row clip
  call). On the PC GPU the same loop would take minutes per clip.
- The crowded-battle pass could not run in the cloud: the 20-ship scene never finished warming its shaders on the
  software renderer. It is queued on the PC (`scene_gate --still --film 2` at radius 170 and 26, off and on).

## Follow-up r3 (after Ryan's go, Nov 30)

The sparks layer burns warm tints at about 0.68x brightness and keeps gold in the hot head. The core layer gives a heavy
(non-energy) staged hit 1.7x brightness at full heat and a 1.25x larger body. The flash layer drops the four straight
prism shafts at the Glasswright split. R487 (Ryan, Nov 30): the grey death front ring is dropped for Glasswrights
on today's path too (switch off); the ring takes its seed from the position, so dropping it draws no random number. Sheets: `sheets/*__r1_vs_r3.jpg` (r1 top, r3 bottom); clips: `after_r3/`.
What it looks like: the shafts are gone; the heavy hit core is larger and brighter in its first 0.4 s; the Sunward sparks
are a little warmer, though the tear still reads mostly white at 0.8 s.

## Step 0b fixes before switch-on (r4, Neon's review on issue 2443)

- Smoke: the breach underglow takes the faction's death light from faction_looks.json (packed per puff), not a fixed
  warm orange; Directorate gas never glows warm.
- Debris: the white-hot torn rim whitens the faction's own rim colour, not a fixed gold.
- Smoke: no core gas under the strain death story (issue 1077), as today's veil.
- Flash: chain blasts get no pinpoint or kiss light (the white blobs and doubled blast lights at camera 170); on the
  death core and heavy hit the pinpoint is dimmer (4.5) with a smaller pixel floor, and the kiss light is 4.5, well
  under fx.FLASH_LIGHT. Both ride on the parent flash's permit and booked area.
- Core: the heavy-hit body (punch included) stays inside the footprint its flash booked with fx.flash_at; the punch only
  brightens a booked bright hit (soft or refused hits run calm, where punch is off).
- Core: an Eclipse hull hit's body is its guttering violet-white core, never flame.
- Core: the Glasswright inner glow is light in separate panes with a tighter edge that goes out early, not a soft
  white sphere.
- Warm-up: with a layer on, fx.warmup draws one faint sparks point and one smoke puff in the layer pools and adds the
  core body and debris plate materials. A headless probe after warm-up with `all` built 0 late shaders (2 before:
  the core body and the smoke gas). Limit (Artoo on PR 2445): the probe shows the shaders are built, not every live
  mesh format's pipeline (warm-up draws on a box; live core pictures are quads, and debris plates are only dressed
  off headless). The Windows switch-on run's late-pipeline counts are the proof; warm those formats if it shows a miss.

## Extending the layers (issue 2436 and later)

- A new layer is a name in `fx_layers.gd` `LAYERS` plus a script `fx/layers/<name>.gd` of static funcs; `LAYERS.on(name)`
  and `LAYERS.mod(name)` work at once, and `all` includes it.
- A new call site is one gated block: `var L = LAYERS.mod("<name>")`, `if L != null: L.thing(...); return` (or skip only
  the piece it replaces). Off must draw no extra random numbers; if the layer skips an old draw, burn the same count.
- A layer script that caches a material or texture in a static needs `clear_static()` and a line in
  `render/static_caches.gd` (the gpu_statics standing check fails otherwise). Shaders square with `d * d`, never
  `pow(x, 2.0)` (shader_pow_2092).
- Tests that assert today's exact pictures gate on `LAYERS.on(...)` and assert the layer's own picture instead
  (hit_recipe_check, death_variety_1586_check show the pattern).
- Bench: `look_moments_layer_split.json` rows plus `tools/clip.sh`; on the PC use `look_moments_layer_split_pc.json`.

## Next, if Ryan picks it

Lower the Sunward spark brightness, give the heavy hit core more punch, then a PC frame-time check with the switch on,
then the Board plans the switch-on as a normal job (post-playtest). Rerun the method on the PC queue so each layer agent
gets more than two or three looks.
