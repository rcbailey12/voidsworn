# Playbook: battle effects

Issue 405. Written by the Board (Fable 5.2), Nov 11 2026. Format: docs/playbooks/PROGRAM.md. Use this to make or change one
effect: a weapon hit, a shield response, a trail, a death.

## 1. Target

Start with the authored layers (RULEBOOK 6.9a). Pick which visible beats need a Blender mesh, texture, baked sim or
flipbook. Each layer needs its own asset. Game code places, moves and times those assets. It draws only interface
geometry such as board hexes and selection rings. Match the mastered cues to the same weapon weight (6.9b and 8.5a).

- Ryan, Nov 10, on the explosion routes sheet: "Far right in both for sure. We need to upgrade the effects a bit but it's the
  right approach." The far right column is **route B with flash plus hot core** (R170). Every explosion is built that way.
- Sizes and times come from Muse's staging table, contrib/muse/design/hit_staging_2026_11/synthesis.md, measured at 1080 at
  the battle camera: for example a torpedo on a hull flashes 140 px for 0.16 s (154 in the staging table; issue 461 built
  it at 140 so a lone torpedo stays under the flash counter's limit), a cruiser death flashes 302 px for 0.20 s. Each
  step up the ladder reads plainly bigger than the one below (the built steps, deaths_and_hits.md "The hits, upgraded":
  las 40, macro 56, lance 78, torpedo 140, a torpedo on a shield's ripple 156), so a bigger event always reads bigger.
- Flame cap: no flame or hot core lives longer than 0.70 s, and none stays at full heat longer than 0.25 s (owner ruling).
  Flash and snuff out, never rolling fire. Flame only (R193): sparks, debris, gas, dust and embers live longer, and scorch
  stays (deaths_and_hits.md, "The hits, upgraded").
- Numbers in this playbook and the staging table are starting points judged by eye in a moving fight, not gates (R187).
  Checks protect crashes, saves, comfort and frame rate.
- **The flash counter counts by area (R193 (1)):** at most three big flashes a second, "big" by the W3C guideline's combined
  area in a 10 degree window, from a stated screen (default 32 inch at 24 inches); godot/fx/fx.gd, issue 504. Work inside it:
  it is a comfort rule for every player, not only under reduce flashing.
- **Hits must read at camera 170 (R208 (1)).** Ryan picked "Merge, then push harder" on the first hits build; subtle is a
  fail. Light on neighbouring hulls stays faint for now (R208 (3)).
- Shields (R554, Ryan, Dec 6 2026, issue 3061; RULEBOOK 6.11): the shield is a smoothed cage further out than the old
  fitted shell (fx/fx_shield_cage.gd: `CLEARANCE` of the hull's smaller cross span, its distance field blurred and the mesh
  smoothed, so a waist or a gap between parts never pinches in), clear at rest (nothing drawn, no rim, no haze), and a hit
  lights only the struck side: a soft ripple from the impact, a thin bright edge where the lit cage meets anything behind
  it (the depth texture; dropped on Compatibility or `VS_SHIELD_QUALITY=low`), tighter and hotter as the shield runs low.
  Faction patterns sit in triplanar or 3D cell space in the hull frame, never a wrapped angle. Dev only, for sheets:
  `VS_SHIELD_LOOK=fitted` (or `rendering/effects/shield_look`) draws the old shell, its shader and Rim and Gap as the
  control; `VS_SHIELD_REST=edge` shows Neon's mid option (a thin edge on the live sides while hovered or selected).
  `fx/test/shield_cage_3061_check.gd -- --glb <ship glb>` prints a hull's clearance and smoothness numbers.
  Issue 4149 (part of 3978 and 4125): the cells, the travelling wave and the contact splash come from Blender bakes, three
  per faction (`fx/atlases/shields/shield_<faction>_field`, `_detail` and `_wave`; `bake_shields.py --kinds phase2d`, then
  `pack_shields.py --phase2d`; `bake_manifest_phase2d.json` holds the decode ranges `FIELD_RANGE` must match). The cage
  draws the whole wave itself, so no ripple picture floats over it. The struck half takes a faint patterned glow from the
  strongest hit only, never the sum, and nothing past that half or at rest. At the top quality setting a hit of strength
  1.3 or more also bends the view behind its wave for 0.55 s, on up to four ships (`CAGE.REFRACT`, its own mesh). Anything
  visible that reads the screen costs a whole-frame copy, so that mesh stays hidden the rest of the time. A ship holds one
  of the four turns only while such a hit is crossing its cage, never for a booked one, and not once its hull is gone.
  The splash reuses the old ripple bake's heat channel, which has hexes in it: read it only through `heat_at`.
  Only the distance to a cell's edge may be filtered. Read a cell's ID and centre through `cell_at`, which gives every
  pixel of a cell the same two values at any zoom, and fade what hashes `cell.key` by `cell.lod`, so cells too small to
  draw let go as one even sheet and never blink together.
  `fx/test/shield_phase2d_check.gd` holds all of this.
  Superseded by R554: the resting Rim and Gap of R246 (Ryan, Nov 14: a faint rim in the faction edge colour on live sides,
  a dark gap where a side is open). Shields keep faction colours (R163), with Glacier pale blue only for screen
  readouts (R210). The rules are one pool per ship with per-side coverage and lossy routing (issue 371); the look is issue
  372. A shield hit makes no smoke, only an energy crackle (R271, issue 815). Settled: do not reopen the options sheet.
- Ryan, Nov 18 (issue 1045): the R303 fitted skin replaces the R297 egg default (since R554 it is offset further out and
  smoothed into the cage above; the cage's skins carry its shape parameters in their cache key).
  The fitted skin offsets sampled hull surfaces at a uniform gap, preserving
  waists and ring openings. Select the egg with `VS_SHIELD_SHAPE=egg` or
  `rendering/effects/shield_shape="egg"`.
  Its hit collider uses that same mesh. Impact and collapse ripples use the shader's
  hits array, including the soft flash fallback; do not add a separate flat ring.
  Check C15s, H9 and E12 at cameras 170 and 60, plus the fitted skin from the side.
- Shield failure (R340, Ryan Nov 19 2026, issue 1078): every shielded ship fails with the clean collapse, on both shapes:
  one even flash, then one band closes from the far side into the breach in 1.225 s (R358, Ryan Nov 20 2026, issue 1239:
  75% slower than the first 0.7 s, picked on the pace sheet; `COLLAPSE_CLOSE` in fx_ship.gd, the shader's `brk_close`),
  a knot and a flat ring of sparks there, nothing left behind. On the cage (R554) the flash is local to the breach, there
  is no whole-cage fill, and each faction breaks its own way inside the band: Meridian hex cells light and pop whole,
  Glasswright prism cascade (three hue bands, glass facets glinting out), Sunward gold veil cracking into sheets,
  Hullbreaker patches sputtering out; fx_ship.gd `_cage_break_bits` throws the matching pieces as the band reaches them. The collapse closes where the breaking shot struck, and a
  ship killed by that volley keeps it to its end (issue 1239). Faction colour stays (R163); hits are unchanged. It lives only in the shared shield code
  (fx_ship.gd `_break_collapse`, the SHIELD shader), so Sunward, Hegemony, Ashfall and the Glasswrights all pick up any
  change to it; never add a per-ship failure. The old per-faction break (`today`) and the energy shear (`shear`) stay
  only for dev comparisons through `rendering/effects/shield_failure` (or `VS_SHIELD_FAILURE`); they are not game looks.
  The band is drawn by the shader, not a sprite flash, so the flash budget never sees it: under reduce flashing it is
  softer, and the probe's flash pass (`PROBE_FLASH=1`) counts screen flashes with several Glasswright ships, then several Hullbreaker ships, failing at once.
  Sheets, clips, cost and flash: `fx/test/shield_fail_probe.gd`, on the PC `tools/pc/jobs/shield_looks_1078.bat`. Pace and
  hand-off before and after sheets: `fx/test/shield_handoff_probe.gd` (dev pace setting `VS_SHIELD_CLOSE`).
- Issue 1211 (Board brief from the Nov 19 weapon effects audit): every effect shader and every mark on a hull carries
  `fog_disabled`, like the hulls (nebula_hulls.gd, R82), so a nebula never dulls a blast; pixel floors and caps are in
  1080-line pixels (px_world, or the raw size times VIEWPORT_SIZE.y / 1080), so a streak keeps its shape at 4K. A hit's
  sound, HP drop, number and shield break land on that hit's own shot arrival, on the effect clock (battle.gd _land_hit).
- **Cinema Wave A lighting, post-FX, temper band and lit debris (issue 4125, Refs #3978):** battle skies darken the visible
  backdrop (`space_gain = 0.65`, galaxy `0.80`, pre-star black toe) while leaving stars, Hollow Sun, planet, campaign map and
  cubemap IBL untouched. Front fill eases down with camera zoom (`0.080` at cam 170 to `0.035` at cam 26) without touching the
  Eclipse #362 rim or ambient floor. `key_spec = 1.0` (Arm D, Ryan approved Dec 19 2026) with Meridian metallic F0 lift baked
  into default Wave A pairs with halved `fr_lobe`, asteroid specular compensation and screen-space roughness limiter AA.
  `POST_FX_ON` enables `LUT`, `DOF`, `SSR` and `SHOCKWAVE` in Forward+, half-res SSIL runs with `180/420` fade during hot
  fractures on `max` (always on under the separate `cinema` boolean alongside 512 sky radiance, far-only zoom DOF and 60/68
  Meridian SSR), hull wounds carry a thin metallic-weighted temper ring (`fx_hull.gd`), and torn debris plates join
  `FRONT_LAYER` plus their source hull's rim layer (skipping Glasswrights; warm rim tail `3.0 s`).
- **Kills are sharp (R601, issue 4717):** `DOF` drives the Cinema zoom blur only. A death card writes no depth, so far blur
  would smear it with the sky behind it. The lens is sharp for the whole kill cut and while any card from `fx_death_vfx.gd`
  or any death core from `layers/core.gd` plays, then the zoom blur eases back over 0.4 s. `hold_lens` asks for the card's
  life plus `SHARP_MARGIN_S`, because slow beats and hit pauses stretch a card in real time. The shared core card in
  `layers/core.gd` asks too (issue 4725), so every faction's main blast is sharp when you are zoomed in without a kill cut. Checks:
  `godot/render/test/kill_cam_sharp_a4_check.gd` and `godot/fx/test/meridian_self_lit_check.gd`.
- Directions researched for the remaining options sheets (contrib/muse/design/look_references_2026_11/synthesis.md): sky
  Regional Colour Calmed, True Dark One Band, Planet Limb. Trails and beams are being built (issues 367, 800, 815).

- **Layered effects are the method and the default (R485, Ryan, Nov 30 2026: "Layered effects seems significantly
  better, let's ensure we're using that and scaling that").** A death or big hit is built by one agent per layer (flash,
  core, debris, smoke, sparks, scorch), each judging its own layer in its own close clip, then one combined pass judges
  them together at cameras 170 and 26 in a crowded battle. Each layer follows the faction's own rules in
  deaths_and_hits.md ("How each faction dies", "The hits, upgraded"): skip a layer only where those rules forbid it (for
  example no smoke on Glasswright), and keep each faction's own cue in its layer (Eclipse's violet-white fire, Chorus
  acid fume). The layers live in `godot/fx/layers/`, picked by `VS_LAYER_SPLIT` (godot/fx/fx_layers.gd). A set becomes the
  runtime default only in its switch-on PR, after a PC frame-time check with every layer on passes. Issue 3123 switched on
  the weapon layers (muzzle, body, trail, impact, shield: waves 2436 and 2822), so unset now means those; `off` is the
  old flat look and is the only valid control arm for a before/after run (never empty); `all` adds the 2419 death and
  hit layers except scorch, which stay opt-in until their own switch-on; scorch is never in `all` (it undoes PR 3051's
  fix) and a run names it only on purpose (`all,scorch`, the Chorus rupture recipe). Receipts log the resolved list (`fx_layers.gd resolved()`).
  Frame-time job: contrib/opus/pc/3123/OPUS3123_FRAMETIME4.bat (off, default and all arms). Method and costs:
  contrib/opus/experiments/layer_split_fx/NOTES.md (issue 2419, PR 2428). The rollout to the other factions and hit types
  runs on the PC queue so each layer agent gets GPU clips.
  Layers are shared across events (R546, Ryan Dec 3 2026): one core, one smoke, one debris and one interior per
  faction, scaled by force, serve hits, wounds and deaths alike. A death reuses the weapon-hit and damage-foundation
  layers scaled up; debris takes the ship's own live exterior material and texture outside (through the hull surface
  lookup the hit fragments share, godot/fx/fx_fragments.gd) and the shared interior path inside. A new atlas, model or material needs its reason in the brief (deaths_and_hits.md
  rule 7).
- **Weapon effects are layered too (R486, Ryan, Nov 30 2026).** Every weapon effect is built the same way: muzzle flash,
  projectile or beam body, trail, impact, and the shield response, each with its own layer agent and close clip, then a
  combined pass in a crowded fight. Lasers, macro shells, missiles, torpedoes, lances and gauss all follow it, inside the
  flash counter and the flame cap.
- **Drives and thrusters (issue 4154).** Every main engine is one ribbon lit by a four-stop ramp along its length: throat,
  body, cooling, tail (`DRIVE_RAMP` in `fx/thrust_profile.gd`, one row a faction). The metal factions share the baked
  `lw_drive_plume` fields. Glasswrights, Chorus and Eclipse have their own plume and thruster burst
  (`fx/atlases/engines/lw_drive_plume_<faction>` and `lw_rcs_<faction>`, baked by `bake_drive_plume.py --kind ...`, loaded
  only with that faction's fleet). A parked engine keeps a lit throat at the battle camera: `parked_far` in
  `throat_palette` sets its smallest size in pixels and its light, strongest on the Hullbreakers. All recoil and steering
  jets leave through `_emit_recoil_rcs` in `fx/fx_ship.gd`; there is no sprite fallback.
- **A miss carries past the target (issue 3123, Ryan's Dec 6 playtest: a miss "just stops a little off the ship").**
  Beams and lasers run on past the hull and fade; shells and bolts fly on and fade (2.4 to 3.6 hull lengths past the pass
  point); torpedoes, rockets and the star fly about 1.5 hull lengths on and self-destruct in the air with the weapon kits
  already in game. A Spread Pattern burst (issue 3111 "Near miss") draws on the target, never a second burst past it.
  Code: godot/fx/layers/miss.gd; check fx/test/miss_carry_3123_check.gd.

## 2. Inputs

- The look bench (godot/bench/, tools/pc/jobs/look_bench.bat, baseline docs/shots/look_bench/). For a death or a deep wound:
  the hull's insides (R209), so a break shows decks and frames, never a hollow shell. Its moments are listed in
  godot/bench/look_moments.json; add a moment there when an effect has none.
- Route B on main (issue 419) uses `tools/blender/vfx/bake_route_b.bat` and `tools/blender/vfx/pack_routes.py`.
- For anything new in look (not a resize or retime): Ryan's pick from an options sheet. Options first, then build.

## 3. Steps

1. Find the row. Which line of the staging table is this event? If it has none, propose the row (size, time, flash step) in
   the job and get the Board's yes before building.
2. Bench main first at cameras 170, 60 and 26. Use the two runs in RULEBOOK 12.5 and keep the second strip as "before".
3. Author and place each layer for the row. The flash reaches its size inside two frames, the body and aftermath follow
   the table, and the hot core obeys the flame cap. Start the effect at a hard point or surface hit on the ship, never on
   a guessed box point (issue 370).
4. Follow RULEBOOK 12.5 for the change too. Use two distinct unused `LB_HOME` folders under the job's relayed attempt directory (`%OJ_OUT%`) for identical pins, rows
   and fleet. Keep both render logs and use the second result. A cached run does not count.
5. Measure on the strip at camera 170: the flash's widest lit extent in pixels and how many frames it lasts. Put the
   numbers beside the table's in the report.
6. Make the before and after strip, camera 170 first. That strip is the one image for Ryan.
   For a death or big hit, steps 3 to 6 run per layer first (R485), then once for the combined effect.
7. Write what changed into this playbook if it taught anything (a new trap, a new moment).

### Shared effect kind IDs (legacy)

For maintenance of existing emitters, use their names from the [registry in fx.gd](../../godot/fx/fx.gd), not raw numbers.
SPRITE, STREAK, RING, RIBBON, DISTORT and BREACH each have their own number space. Preserve shipped IDs, reservations and
matching shader selectors. Build new looks with authored layers, not new code-drawn shader kinds.

The legacy GDScript constants, rift shape lookup and BREACH `S_*` constants still serve their existing callers. The
registry check compares named kind constants across `godot/fx/*.gd` with `fx.gd`, including unprefixed names in emitter
kind slots. It also rejects overlapping shader dispatch arms and unregistered IDs inside dispatch ranges. Using the
same kind in vertex and fragment code is fine. Run `godot --headless --path godot --script res://fx/test/fx_kind_registry_check.gd`
from the repo root. The check also runs from `godot/tools/ci/godot_checks.txt`.

## 4. The checks that prove it

- Every visible layer is an authored asset (Blender mesh, texture, baked sim or flipbook; RULEBOOK 6.9a, R492); code only
  moves, times and places it. `authored_fx_lint` checks changed shaders and draw calls in `godot/fx`, `godot/world`,
  `godot/render` and `godot/ui/campaign`. An authored layer elsewhere in the file does not clear a code-drawn layer.
- The bench strip at camera 170 shows the effect, with its measured size and time beside the table's row. The row is a
  starting point (R187): a difference judged better by eye in a moving fight is reported, not failed.
- The flash counter (godot/fx/fx.gd) accepts it without softening it; if it refuses, say so with the numbers.
- godot/fx/test/check_destruction.bat and the stray puff guard pass: every spawned picture is recorded and sits on the hull
  (death_spawn_check.gd, PR 404).
- Frame time on the bench is reported against the baseline. Costs are reported; a regression is the Board's call.
- The standing checks pass. A new plain `*_check.gd` or `*_test.gd` under godot/**/test/ registers itself and needs no row
  (R595). Add a row to godot/tools/ci/godot_checks.txt for setup, arguments, a gpu or retired check, any other file name,
  or a check that godot/fx/test/approved_effects.json names. A helper script must not end in `_check` or `_test`.
  Deleting a check that has a recorded time needs a `removed|<path>|-|-|<reason>` row.
  `node tools/ci/godot_registry.js --list godot` prints the full list and names any problem.
  Never add or change a line in godot_check_times.txt; the Board refreshes it from measured runs (RULEBOOK 12.3).
- Which Godot checks a pull request runs (R595): `godot/fx/`, `godot/render/`, `godot/world/` and `godot/scenes/battle/`
  changes run all 8 shards. A `godot/ui/battle/` change runs 4 shards with every UI check and every battle scene check.
  A change to only `tools/recipe/` or other tools the game never reads runs none. An A16 build input still runs the A16
  death seam job.
  Main runs everything on every code push.
- The reduce-flashing variant keeps the same sizes with the softer rise and fall the table gives per row.
- An approved look is live only when the game plays it with no switch set and battle.gd calls it (Ryan, Nov 21 2026:
  "make sure all of the damage, death, hit effects, etc are being appropriately brought in and used").
  godot/fx/test/approved_effects_check.gd fails when an approved default is off, or when a rules event's fx call in
  godot/fx/API.md section 11 is not made by battle.gd. The job that lands an approved effect adds its row to
  godot/fx/test/approved_effects.json (a default to probe, or the API row it wires) in the same pull request; a call
  built but not yet wired sits in that file's "unwired" list with its job, and the check fails once it is wired until the
  row is deleted.

## 5. Traps

- Judging at the close camera. The game is played at camera 170; an effect that is lovely at camera 26 and a smudge at 170
  has failed. Camera 170 rows go first on every sheet.
- Pale blobs. Before route B, a torpedo hit was a large cream cloud with no fire in it (the "today" column of the routes
  sheet). Fire must be visible through the gas at camera 170.
- Deaths are faint in every route (run 3 of issue 353): the route is not the cure. Deaths need their three beats, issue 366.
- Effects that float: the death vent sat 6.7 units off the hull until PR 404 rooted it with the hull ray. Anything that
  spawns near a ship uses the ray or a hard point.
- Small death spin (issue 463): `s.xf()` already follows the spinning mesh. Applying the spin again moves the jet off
  its plating. Keep the hull's analysis pose from the kill frame and apply the spin once; record that frame with each
  trail sample. A one-frame wing spark starts on the next effects step so it cannot expire before its first draw.
- Use `tools/pc/tmo.bat <seconds> <exe> [args]` through the PC queue. Admission checks RAM, VRAM and C: space, with no
  fixed job count (RULEBOOK 3.4). Declare demand with `PC_GPU_RAM_GB` and `PC_GPU_VRAM_GB`. Frame-time runs claim the GPU
  solo. Set `PC_GPU_MODE=solo` for a new timing script. `gpu_go.txt` must say `GPU cleared`. Lanes C to L are code only.
- Editor .import files beside baked pictures are churn: commit them only when the game needs them to load.
- The effects director (issue 3063, R554 item 3, godot/fx/fx_director.gd) thins the background, never the key shot (the
  latest volley's pair, its line of fire, every dying ship). Away from it, past about 140 units from the camera, more than
  6 volleys in flight or over the 12.5 ms frame gate, sparks (fx.spark), plain gas flipbooks (fx_weapons._weapon_gas)
  and gas puffs keep about 40 percent, cavity lights fade out and heat distortion (fx.dst) stops. A new effect that must
  read off the key shot (a flash that says who fired, a kill) goes through a path the director does not thin, or keeps its
  ship key. Background gas puffs are one MultiMesh (godot/fx/fx_gas_batch.gd, made from DAMAGE_PLUME): a new per-puff
  uniform in DAMAGE_PLUME needs a per-instance slot there, or the batch turns itself off and fx_director_check fails.
  Plain background weapon gas flipbooks (fx_weapons._weapon_gas) are one MultiMesh per kind (fx_flipbook_batch.gd,
  hidden while idle); booked flash pieces and the key shot stay pictures. Both batch shaders are made by
  fx_instance_shader.gd from exact declaration lines: a changed line turns that batch off with an error naming it.
  The one or two biggest opted-in blast lights on screen (cruiser/capital death cores and novas, never ordinary weapon
  or torpedo hits) cast shadows when frame work time is inside the 12.5 ms gate (R555, fx.gd _claim_blast_shadow,
  fx_director._measure: unpaced runs use wall-clock frame intervals; paced VSync or fps-cap runs use max(process +
  physics if run + render CPU, GPU) and flag missed pacing slots): each frame's new blasts claim slots biggest first
  and keep them for life;
  the warm-up light casts one so the shadow pass compiles before the fight. VS_FX_DIRECTOR=off turns the director off,
  VS_FX_BLAST_SHADOWS=off only the shadows (scene_gate's shadow_frames and gpu_shadowed_median rows give their cost). A
  kept stage calls fx.reset_director() inside fx.reset_encounter().
  Cube-shadow omnis share one cap of 2 (fx_director.CUBE_SHADOW_MAX): any board light that casts a SHADOW_CUBE (the
  dead-star Hollow Sun) joins group fx_director.CUBE_GROUP ("vs_cube_shadow") and goes first; blasts get what is left.

## 6. Worked example

- Death puffs on the plating, issue 354, PR 404: a check that fails on main first, the repair, the before and after strip at
  cameras 170 and 26.
- Explosion routes, issues 353 and 419: two bake routes on one sheet, Ryan's pick of route B with the hot core.
- Small deaths, issue 463: `godot/bench/look_moments_deaths_small.json` captures the wing, frigate, destroyer and cruiser
  with normal and reduced flashes at all three cameras. `godot/bench/death_small_measure.gd` isolates the production
  pictures at 60 Hz for pixel and lifetime measurements.

## 7. Job template (one effect to its row)

RULEBOOK 6.9a (R492) applies to every visible layer. Start from a Blender mesh, texture, baked sim or flipbook.
Use the dated routing in contrib/opus/LOOP.md "The seats". Match Owner and Branch and choose one Tier
(light, normal or heavy). Include Effort (Codex) for Codex or Models (Muse) for Muse. Add Base only for a dependency.

```
Owner: neon
Brief: docs/playbooks/effects.md; contrib/muse/design/hit_staging_2026_11/synthesis.md (the row: EVENT); FINDINGS R170
Deliver to: godot/fx/ (the effect), godot/bench/look_moments.json (if a moment is added), docs/shots/look_bench/EFFECT/ (before and after strips)
Branch: neon/issue-<number>
Tier: normal
Ryan's bar: All visuals, Effects
Done when: every visible layer is an authored asset (Blender mesh, texture, baked sim or flipbook; RULEBOOK 6.9a, R492); code only moves, times and places it. The before and after strip at cameras 170, 60 and 26 is committed; the report gives the measured flash size and life beside the table's row; check_destruction and the standing checks pass. What Ryan will see: one strip, before above after, at the battle camera.
```

One effect is one or two agent runs (a rebake is the long step) plus one Ryan look when the look is new.

## 8. Original November effects plan (PROGRAM.md, track 1, see the live board for assignments)

1. Issue 419: the up-to-date routes sheet, committed. 2. Issue 365: rebake every explosion by route B with the hot core, to
the table. 3. Issue 370: the attach point service (after the hard point contract, issue 363). 4. Issue 366: deaths in three
beats. 5. Shields: Ryan picked Rim and Gap (R246), replaced Dec 6 2026 by the clear cage (R554, issue 3061); issues 371 (rules) and 372 (look), smoke off shield hits in 815. 6. Trails,
beams and flares: issue 367, then rounds 2 and 3 (800, 815). 7. Issue 362: every faction readable at the played camera.

## 9. Seat

Follow the newest dated routing line in [LOOP, The seats](../../contrib/opus/LOOP.md#the-seats-who-does-what-and-how-each-is-started-rewritten-nov-15-2026-from-the-nov-14-update-r250-older-seat-text-is-in-docsarchiveloop_history_2026-11-14md).
The Dec 7 23:21 UTC line through Dec 13 sends new visual, audio and effects work to Neon to build and review, and small
or pure code fixes to Codex only where needed. Start an Opus worker only if Neon cannot do the job. Muse researches and
may add optional feedback on completed work (R541). The Board makes the options sheets, looks at every strip and brings Ryan one image.
