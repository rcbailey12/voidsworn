# Chorus hits and deaths | CH-DEATH-C

Refs #2596. Design against main `89afc1c123f329bfbc0ccf68ae761da866f3dad6`, December 1, 2026.

On a living ship, a hit splits one patch of hide. Short crimson-umber fibres pull back around a sliver of dull ivory rib and a short yellow-green spurt. On death, the opening runs across the wounded body. Strands bridge the two faces, ribs show inside, and the torn sacs send narrow jets in different directions. The bone and the gap should identify the death at camera 170 even with the jets hidden. Ryan picked column C, top row for the hit and bottom row for the death. [Approved concept sheet, PR 2554](../../../docs/shots/issue-2534-codex/CH-DEATH_r01_concept.png)

## One recipe for the struck hull

Use the victim's `death.style` to select `rupture` once at the hull response. The public volley, standalone hit and death calls already supply the target. Pass the resolved look, local contact or joint face, outward normal, hull length, effect time and real severity into the existing layers. The attacker supplies the weapon's direction, contact and weight. A Chorus weapon hitting armour can leave acid on armour. Only a living Chorus target sheds tissue. A fully absorbed shot stops at the shield. A breaking shield supplies a hull response only when the hit reaches the hull.

| Beat | What the player sees | Layer and placement |
| --- | --- | --- |
| Living hit | A graze lifts a short fibre at the surface. A solid hit opens a small wet lip. A heavy hit can expose a rib in an existing cutout and send a longer jet. | Use the scorch layer for an authored wound-edge texture and the debris layer for fibres, bone and fluid. Use the actual struck face, hit direction and the weapon weight and severity in `godot/fx/weapon_weight.gd`. Keep a sealed mark where wound geometry permits only a surface mark. |
| Tell | The sacs tense. A small leak at the wounded seam quickens as the hide stretches. | Anchor the authored leak to a sac or breach on the hull. Keep the existing time to rupture of 0.35 s on small ships, 1.38 s on cruisers and 2.0 s on capitals and the Bio-Titan. |
| Rupture | The existing hull pieces part. Fibres stretch between their lips and snap. Brief asymmetric yellow-green jets pass the exposed ribs and taper into free flight. | The death lead owns the split and the core beat. Use an authored tear in the core layer, with light from the scene on the wet edge. The debris layer releases tissue, a few bone chips and the jets from the opening faces. The large-ship kill cue and slow beat still land 0.10 s after the actual break. |
| Wreck | The torn faces twitch, the last strands release, and the ribs remain visible inside the settled pieces. | Parent attached material to each moving piece. Detached bits inherit its motion. Reuse the existing twitch and wreck retirement clocks. Carry the wound and its built interior through the split. |

Leave flash, smoke and sparks empty for this recipe. The pressure release reads through motion and exposed bone. Wet highlights come from the material. Exclude glowing balls, white discs, additive haloes, fireballs, metal plates, sparks, soot and a gas cloud. Keep the wing's single short pop and the boarding scuttle's cold hulk. A Chorus melt kill keeps the organic rupture and local acid mark. Keep the ram and tidal motion cues. Scale the tell and throw from the existing class and severity inputs, with fewer small pieces at low quality.

### Art to deliver in the build

These names are proposed assets. Use the baked death atlas layout (`godot/fx/atlases/death/bake_manifest.json`, 16 frames in a 4 by 4 grid) and the Blender VFX bake tools as the starting point. Keep the reproducible Blender sources in `tools/blender/vfx/` and the imported sheets and bake manifest under `godot/fx/atlases/death/chorus/`. Code places, orients and times the authored material.

| Asset | Author and consume it this way |
| --- | --- |
| `tissue_tear` | Bake a strand bundle under tension, separating into ragged red-brown ends. Deliver colour with alpha, flow and thickness sheets. Frame the opening with transparent space between fibres. A short take serves a heavy hit, the full take serves the split. Use the core layer for the moving tear. |
| `ichor_jet` | Bake an off-axis fluid sheet that narrows, forks and breaks lengthwise. Deliver colour with alpha, flow and thickness sheets for a short leak and a longer burst. Align the long axis to the sac normal. Use the debris layer for the jet and trailing drops, with zero emission. |
| Wound lip and fragments | Bake chitin, wet muscle and snapped fibre detail into a wound-edge colour/alpha, normal and roughness atlas. Use a textured Blender strip for strands spanning two moving faces and textured rib/chip meshes from the Chorus kit for solid debris. Keep the ribs inside the opening. Reuse the cut hull and its organ/bone materials for the persistent wreck. |

Assign one builder to each active layer (core, debris, scorch). Each delivers an isolated close clip. The lead times the three together against the hull split. Keep a common scale, origin, seeded take and channel layout. Check each sheet's alpha, frame order, import and bound material on a real hull. A generic gas sheet tinted green, a math-drawn cap or a radial sprite fails R492 even if another layer uses a valid texture. If an anchor is absent, use the existing hull surface query, then skip and count a miss if that also fails.

### Palette and the debris bypass

Add this proposed `death` entry beside `chorus.wound` in `godot/fx/faction_looks.json:64`. Values are linear RGB. Tissue and bone use the existing organ and bone albedos at line 67. The ichor value is a proposed first bake tint for Ryan's selected hue. Fine tune it against column C under the battle light.

```json
{
  "style": "rupture",
  "tissue": [0.07, 0.035, 0.028],
  "bone": [0.17, 0.15, 0.11],
  "ichor": [0.35, 0.43, 0.055],
  "smoke": 0.0,
  "prism": 0.0
}
```

Resolve these three colours from the victim for both hit and death. Check tissue against `wound.interior_lift` and `interior.roles.organ`, and bone against `interior.roles.bone`. Keep the existing `damage_glow` for its other consumers. Use the existing nested RGB conversion in `fx_death.gd` (`_faction_style`) when feeding materials. Select the organic layer before any generic heat or fire fallback can run.

Switch `godot/fx/data/death_table.json:85` from `damage_glow` to `death`, keeping `break_style: rupture` and the bone/flesh tag swaps. The picker requests `rim`, `spark`, `fire`, `fire_mid` and `light` by cause. Map `rim` and `fire_mid` to tissue, `spark` and `light` to bone, and `fire` to ichor in the organic row. Resolve the keys in the reference picker and its game reader when present. They describe colour only. The recipe controls which layers run. Verify every cause resolves an RGB triple (`contrib/opus/tools/death_table_check.js:53`).

At `fx_weapons.gd:2395` the bio response sets a lime tint. In `_throw_debris`, `fx_weapons.gd:2537` copies it into `tissue`, line 2542 draws kind 15 and line 2544 returns before `layers/debris.gd:142` can run. Remove that bypass. Dispatch the organic material **inside the debris layer, before plate pool setup**, and pass it the struck hull's tissue colour. Assign ichor only to liquid and bone only to chips. Use the faction argument when a caller supplies the victim id without a target object. With an unknown target keep the established material fallback. Preserve hit logging and outward velocities. In an isolated bench, disabling debris suppresses its organic pieces. In the player default, low quality uses a smaller count of those same authored pieces. Neither path emits hot plates.

`fx_shaders.gd:593` gives BIO_GLOB (15) a pulsing centre and BIO_CONTACT_GLOB (29) a round body. Changing the tint leaves both silhouettes. Route the victim material for shell, energy, beam, gauss, torpedo, critical and standalone contacts through the same recipe. Catch the flak/energy path used by the approved sheet. Replace the hull-contact puff at `fx_weapons.gd:2765`, the vent or haze drawn over the wound, and the independent `_bio_splat` glob at `fx_weapons.gd:3188` where they draw the Chorus hit. Acid Thorn contact has its own emitters at `fx_acid_thorn.gd:104` and `fx_acid_thorn.gd:118`. Keep the weapon's authored thorn and acid identity separate from the victim material. On a non-Chorus target its contact residue can use an authored acid strip without shedding Chorus organs. Flight and trail art belong to step 5.

## Branch inventory at the pin

Paths in this section start at `godot/fx/`. A scan of **all tracked text** there finds 39 runtime lines comparing directly for equality with the string `"chorus"`, including the property getter, plus 23 lines in tests and probes. The RC8 total of 18 describes the four-file subset (9 death, 4 FX facade, 1 direct breach and 4 weapons). It misses the getter and other files. The locations below show what uses the recipe and what has a different owner.

```powershell
git grep -n -I chorus 89afc1c123f329bfbc0ccf68ae761da866f3dad6 -- godot/fx |
    Select-String '==\s*"chorus"|"chorus"\s*=='
```

| Runtime file and line | Current job | Build treatment |
| --- | --- | --- |
| `fx_death.gd:1455`, `fx_death.gd:1619`, `fx_death.gd:1634` | Suppress unthrown bite/chips, select rupture layout, warp the cut. | Take the style from the resolved victim. Keep an authored legal seam and the v1 fallback. |
| `fx_death.gd:1689`, `fx_death.gd:1690`, `fx_death.gd:3445` | Cut worker's organic flag, flesh cap, power-down surface. | Pass the same organic/material choice into the worker snapshot and warmed surface. |
| `fx_death.gd:3197`, `fx_death.gd:3294`, `fx_death.gd:4701` | Ship rupture except boarding, wing pop, physical breakup/spill. | Select by victim style. Keep ship and wing schedules distinct. Replace the spill once for both entry points at lines 4728 and 4910. |
| `fx.gd:2001`, `fx.gd:2893`, `fx.gd:2894` | Prepare and warm damaged/powered materials. | Warm the same material variant used by the rupture. |
| `fx_breach.gd:1829`, `fx_breach.gd:1999` | Interior overlay material, chitin hole bend/width/buckle. | Keep the organic geometry and feed its surface into the hit and wreck. |
| `fx_ship.gd:2555`, `fx_ship.gd:2575`, `fx_ship.gd:2655`, `fx_ship.gd:2882` | Shallower crater, bent opening, organic rebuild request and live damage material. | Read the victim's tissue material at these seams. Keep the damage foundation responsible for geometry. |
| `fx_ship.gd:2950`, `fx_ship.gd:3601` | Section-stage spray and breach blowout. | Use the authored leak at the live wound. Avoid a second puff when a hit also advances the section. |
| `layers/core.gd:244`, `layers/debris.gd:211` | Big core skips Chorus, death debris skips the extra plate dressing. | Dispatch the organic tear and solids before generic core/death-cloud work. The base debris calls start before line 211. |
| `fx.gd:2496`, `fx_boarding.gd:89` | Boarding launch from the attacker, organic boarding breach from an umbilical or living target. | Preserve both boarding meanings. Share the victim material lookup if needed. |
| `fx_weapons.gd:2148`, `fx_weapons.gd:2278`, `fx_weapons.gd:2279`, `fx_weapons.gd:2281` | Spore strafing craft selection, wing trail width, alpha and style. | These four select craft looks. The actual hit bypass is at line 2536. Keep craft/trail ownership in its wave. |
| `fx_ship.gd:1843`, `fx_ship.gd:3089`, `fx_ship.gd:3218`, `fx_ship.gd:3223` | Suppress RCS, choose wound plume tint, choose drive cough and suppress its sparks. | Preserve propulsion and existing wound-plume rules. An engine cough cannot trigger a rupture. |
| `fx_ship.gd:3371`, `fx_ship.gd:3390`, `fx_ship.gd:3419`, `fx_ship.gd:3530` | Suppress metal sparks at disabled mounts, generator, stern and jammed turrets. | Keep capability loss and its spark exclusions. |
| `fx_special.gd:272`, `fx_status_tick.gd:46`, `fx_status_tick.gd:80` | Bay vent, fire-tick motes and tidal-tick motes. | Own event cues. The later event pass can reuse authored material without playing a hull death. |

**Branches reached without literal equality.** `fx_weapons.gd:2402` and `fx_weapons.gd:2406` resolve the response through the victim-to-`bio` mapping at `fx_hull.gd:363`. In `fx_death.gd` the inverse guards at lines 1004, 1255, 1630, 1693, 3176, 3232 and 5218 protect seed count, metal breakups, fracture planning, secondary sites, melt, lance recuts and breakup choice. Keep those protections when using the style. Replace the organic tell at `fx_death.gd:3567` and the shared `_organic_spill` emitter at `fx_death.gd:5097` (kinds 15 and 20). Replace the central spray with a jet anchored to the wound. Once pieces part, attach follow-up jets to their torn faces. If a cut finishes late, bind the split effect once when the wounded pieces arrive. If no piece is available, use only the verified surface contact.

`fx_death_beats.gd:78`, `fx_death_beats.gd:366`, `fx_death_beats.gd:367`, `fx_death_beats.gd:549` and `fx_death_beats.gd:580` cover small archetypes, twitch, afterlife and mini-pop. The material route at lines 174 to 176 and 200 to 207 and the twitch puff at line 541 also emit old wet particles. Send these through the recipe when reached and keep the twitch motion. Preserve the smoke exclusion in `layers/smoke.gd:23`, the boarding spark guard in `fx.gd:2482` and the acid vapour guard in `fx_ship.gd:2250`.

**Test and probe equality sites.** These locations provide expectations and fixture setup. Change assertions that require the retired hit pictures. Keep independent motion, sound and faction checks.

| Coverage | File and line under `godot/fx/` |
| --- | --- |
| Damage, wreck and wounds | `test/capability_loss_check.gd:256`, `test/capability_loss_check.gd:257`, `test/damage_plume_check.gd:176`, `test/damage_plume_check.gd:234`, `test/death_plane_check.gd:376`, `test/death_plane_check.gd:390`, `test/death_variety_1586_check.gd:246`, `test/wounds_v2_check.gd:615` |
| Hits and contact | `test/hit_recipe_check.gd:358`, `test/hit_recipe_check.gd:376`, `test/standalone_hit_check.gd:119`, `test/layered_beam_check.gd:202`, `test/shared_spark_check.gd:65` |
| Events, idle and status | `test/event_layers_2046_check.gd:83`, `test/event_layers_2046_check.gd:201`, `test/faction_fx_1991_check.gd:69`, `test/faction_fx_2248_check.gd:129`, `test/idle_layers_2048_check.gd:99`, `test/status_fx_check.gd:244` |
| Craft and probe setup | `test/squadron_check.gd:65`, `test/squadron_check.gd:66`, `test/squadron_check.gd:133`, `test/squadron_probe.gd:207` |

## When the build can start

1. **Damage foundation, R499.** After the shared-file work in PRs 2357 and 2494, land #2503. Stage 7 exports `voidsworn_destruct` v2 segment labels, joint faces and room boxes. Godot splits the *wounded* mesh by label and can still use the v1 cut. The mixed v1/v2 test must pass. Recheck the merged APIs before wiring a Chorus layer to a joint.
2. **Section 11.6 proof on Ryan's PC.** The Board runs the installed D21_23 Zenith clean and wounded for blast, cut and big. Check every legal joint combination, open wound, correct interior, same-hex settling, the v2 seam test, a v1 death in the same battle, and three overlapping kills in normal and reduced flashing. A merged reader alone leaves this gate open. The bite and asymmetric/organic hull are the second geometry proof before fleet v2 rollout. Use the proved organic surfaces or the existing v1 fallback. [Section 11.6](../../opus/plans/ship_exteriors_plan.md#116-where-it-lands-proof-first-and-cost)
3. **Layered effects step 4.** R492 requires authored pilots, the paired step 1 PC timing/flash run, step 2 real-hull look and step 3 switch-on before player rollout. Take the final baseline after PRs 2481 and 2501. Use `VS_LAYER_SPLIT` for isolated diagnostics. The step 4 build delivers Chorus hits on flesh and the Chorus death together. Coordinate the shared impact file with the step 5 weapon owner. [Board order, section 1](../../opus/plans/backlog_path.md) and [Layered effects steps](../../opus/plans/layered_effects_plan.md#3-the-steps)

## Evidence required from the build

| Proof | Pass condition |
| --- | --- |
| Data and assets | Run `node contrib/opus/tools/death_table_check.js`, `node contrib/opus/tools/death_table_tests.js` and the standing suite. Extend `fx_kind_registry_check.gd` beyond kind ownership to inspect **each visible layer** and its actual bound texture/flipbook or Blender mesh. Removing one binding must fail that layer, including on low quality. A registered kind or a file present on disk is insufficient. |
| Real hit paths | Extend `hit_recipe_check.gd`, `standalone_hit_check.gd` and `layered_beam_check.gd`. Through volleys and standalone hits, run metal into Chorus, Chorus into metal, and Chorus into Chorus. Cover shield-only, graze, solid, heavy, kill and a hit with no weapon id. Assert organic debris reached the layer, tissue matches the victim's organ RGB, the liquid and bone use distinct slots, and the born items travel outward. Fail if a victim hit emits kind 15, 29 or the old kind-20 puff on the organic layer. Control hulls keep their material and shield-only contacts emit zero hull matter. |
| Death and regression | Run `faction_death_style_check.gd`, `death_authored_check.gd`, `death_seam_check.gd`, `death_spawn_check.gd` and `godot/audio/test/faction_death_check.gd`. Exercise a wounded frigate, cruiser and Bio-Titan, wing and board scuttle. Check rupture timing, the delayed large-ship cue, intact wounds, attached birth points, cool flesh caps and clean retirement. Compare the other five faction recipes. Exercise layer-off baseline, individual active layers, all, and the eventual player default. Register any new check in `godot/tools/ci/godot_checks.txt` and the live default in `approved_effects.json`. Require the pass verdict and zero script errors. |
| What Ryan sees | On the PC queue after green checks and independent review, capture real hulls with the same seed, camera, frame and settings before/after. Use `w_gsentry_deat_hull` for the living hit and `d_chorus` for the cruiser split. Show camera 170 at true size, camera 26 and close layer clips, plus a crowded combined pass. The hit stays local. The fatal gap exposes bone, stretches red tissue and vents green liquid. No round light or opaque puff obscures the opening. Include provenance and normal/reduced-flash clips. |
| Comfort and cost | Use `scene_gate.tscn -- --flash` and the `PROBE_FLASH` run of `shield_fail_probe.gd`. At most three big flashes per rolling second across the scene, hero slot kept, softer rise/fall on refusal, full heat at most 0.25 s and flame at most 0.70 s. The organic layer adds neither flame nor a lamp. After the step 4 wave, repeat the combat fixture and the paired off/all timing run in the #207 20-ship scene at 1080p and 4K, three solo sessions per setting. Require the 1080p frame median and 4K GPU median each at most 12.5 ms, 1080p p99 within 1 ms of off, zero new spikes above 33 ms, zero late shaders and no hang. Timing and the visual verdict each need their own receipt. |

## Fixed-block build brief

The Board fills the new issue number when it queues the build after the gates above.

```text
Owner: codex
Brief: contrib/codex/plans/chorus_death_r506_design_1201.md (R506, CH-DEATH-C)
Deliver to: godot/fx/ (recipe, layers, palettes, authored assets and checks), tools/blender/vfx/ (bake sources), contrib/opus/tools/death_table_check.js and death_table_tests.js, godot/tools/ci/godot_checks.txt, docs/playbooks/deaths_and_hits.md, PC look evidence
Branch: codex/issue-<build-issue-number>
Base: main
Effort (Codex): xhigh
Done when: The same authored rupture recipe drives a real Chorus hull hit and death through the player's normal battle path. The damage foundation and step 4 prerequisites have receipts. Asset, hit, death, comfort and regression checks pass. Ryan sees the living hit and the ruptured hull at cameras 170 and 26, with bone, torn crimson-umber tissue and yellow-green jets matching column C.
```

Land the ruling with the build. Rewrite `docs/playbooks/deaths_and_hits.md:215` to name the Chorus death palette and organic material swaps. Rewrite `docs/playbooks/deaths_and_hits.md:289` to describe the selected hit, rupture and exposed ribs. Keep class timing, the scuttle exception and the kill cue explicit. Update the faction-table field description that still says Chorus has no death entry.
