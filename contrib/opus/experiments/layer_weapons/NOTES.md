# Layered weapon effects (issue 2436, run 1, wave 1)

Ryan, Nov 30 (R485, R486): layered effects are "significantly better", and every weapon effect is layered too. This run
used the 2419 method on the heavy weapon families (Neon 2443, contrib/opus/plans/layered_effects_plan.md step 5): one
agent per layer, each judging its own close clips, the lead judging them together.

## What is in this wave

Three of the five weapon layers. The Board's backlog path (Nov 30 15:00 UTC) holds the body and trail layers until PR
2357 (pooled trails and projectiles) merges, so they build on its trails and never add a second trail path. The las
combined pass (the one light family in this job) waits with them, since a bolt is mostly body and trail.

| Layer | torp | rockets | macro | lance | gauss | Peak cost a shot |
|---|---|---|---|---|---|---|
| muzzle | better: the ignition shows (it was a dot) | better, same fix | clearly better: two-stage flame tongue, cooling barrel mouth, embers in place of 4 straight sparks | clearly better: the beige cloud at the emitter is gone; tight pop, held emitter core, cool-down glow | small gain: coils take the shot's own violet-white | no new draw calls or flash bookings; 2 to 9 sprites and 1 ring; 1 light per torpedo ignition only |
| impact (hull) | better: graded debris, curved threads, gas wash on the plate | better, same | better: no straight needle sparks, wound glow lingers on the plate | small gain | small gain: exit wound core; a few short threads still look straight | no lights or flash bookings; threads in the 2419 spark pool (one draw call); up to 3 heat-ring entries; at most 5 wash sprites on a torpedo |
| shield | clearly better: forked lightning crawls over the skin from the contact | (same path as torp) | modest | (beams stay on today's path) | modest: a tight fast ring | no lights, raycasts or ribbons; 1 sprite, 3 to 8 ribbons fewer; a few noise lookups per shield pixel while a crackle plays |
| body | waits for PR 2357 | | | | | |
| trail | waits for PR 2357 | | | | | |

Honest read: the gains are real but smaller than the 2419 death layers. The impact layer's biggest win is that the
straight needle sparks Ryan dislikes are gone. At camera 170 the shield filaments are about 1 pixel wide, so the shield
read there still comes from the ripple and flash (today's sizes).

Camera 170 (the battle camera, `sheets/LW_<weapon>_wide_c170__before_after.jpg`): the difference is small. The hits are
the same size as today; what shows is the wound glow staying on the plate after a torpedo or macro hit, and the macro
muzzle reading as a short flame. Most of the gain is for players who zoom in. Pushing the hits harder at 170 (R208) is
a tuning job for the switch-on, after Ryan has seen these.

Lead's notes after the merge:
- The impact layer replaces today's debris and sparks recipe, so hit_fragments_check and shared_spark_check now check the
  layer's own pools when it is on (today's path is still checked byte for byte when it is off). Two small layer fixes came
  out of that: the graded throw now leaves the effects random stream where today's throw does (so later effects draw the
  same numbers on and off), and a heavier hit's threads cool a little longer (up to 1.3 times), as the shared spark rule
  asks. Both landed after the impact clips were rendered; the life change is too small to see at these cameras.
- With `all`, shared_spark_check still fails "a shield break still throws sparks". That comes from the 2419 sparks layer:
  on main after PR 2480, the six 2419 layers alone fail it and one more spark check; the impact layer clears the other.

## What to look at

- `sheets/LW_<weapon>_<layer>_c26__before_after.jpg`: today (top) against the layer on (bottom), four moments, camera 26.
- `sheets/LW_<weapon>_wide_c170__before_after.jpg`: the battle camera, today against muzzle and impact on.
- `before/` (r0, today), `layers/<layer>/` each agent's final close clips (960x540), `after/` the camera 170 clips.
- All cloud renders on the software renderer (Forward+ on lavapipe), old `hulls_hi` stand-in hulls (grey, no paint),
  environment quality high. Stage: layer built and cloud rendered; not in the game, not seen by Ryan.

## The switch

`VS_LAYER_SPLIT` (or `rendering/effects/layer_split`) now also takes `muzzle`, `body`, `trail`, `impact` and `shield`;
`all` turns on every layer of both sets. Default empty: with it off no layer script loads, no gated block runs, and the
shield shader's new uniforms stay zero, so the game draws today's effects. Checks run on the merged branch:
hit_recipe, flash_area, weapon_layers, torpedo_flat_flight, layered_beam, hit_fragments, standalone_hit, shared_spark,
fx_kind_registry and the three shield checks pass off, with the wave's layers on, and with `all` (except the one 2419
sparks failure above). The full suite runs in GitHub's checks on the PR.

Bench and tools: `godot/bench/look_moments_layer_weapons.json` (rows `lw_<weapon>_{close,muzzle,flight,wide}` and the
shield rows), `tools/wclip.sh` (clip render, serialized by a lock), `tools/pair.py` (sheets), `tools/make_briefs.py` and
`BRIEF_LAYER.md` (the layer agent brief).

## Cost of the method

- 5 layer agent runs (body and trail paused after reading, their drafts saved as patches in `drafts/`, not merged), one lead.
  Muzzle used 3 renders, impact 2, shield 4.
- Wall clock about 5.5 hours, almost all of it the one serialized CPU render queue: about 5 s a frame at 960x540 plus 9
  minutes of scene setup per call. Background calls hit the 2 hour limit while queued, so long renders now run detached.
- Frame budget: not measured. The cloud cannot time frames; no layer adds lights or flash bookings except one light per
  torpedo ignition, and everything uses the existing pools. A PC frame-time check belongs before any switch-on (R485).

## Next

1. When PR 2357 merges: body and trail agents rebuilt on its pooled trails (their unseen drafts are saved as
   `drafts/body_draft.patch` and `drafts/trail_draft.patch`; reuse the looks only, the trail draft is a second trail path), then the las combined pass, then after clips for the flight rows.
2. One combined pass in a crowded fight at both cameras. The 2419 run found the 20-ship scene never finishes warming
   shaders on the cloud renderer, so this likely needs the PC queue.
3. Remaining heavy families (star, nlance, doom, ion, pulsar, plasma, plasma_cannon, spine, tendril) in later waves.
