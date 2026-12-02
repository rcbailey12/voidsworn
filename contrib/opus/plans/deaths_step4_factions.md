# Phase 1, step 4: ship deaths for the other five factions

Refs #2627. Design against main `754dab62`, Dec 1, 2026.

Step 4 covers all six factions. At battle zoom, a Sunward broadside goes off in sequence, Directorate modules go dark together, Hullbreaker halves hang from cables, Glasswright panes shed stored light, and Eclipse shade bands peel back around a collapsing core. The sixth death is Ryan's CH-DEATH-C pick: torn crimson-umber tissue, exposed bone and yellow-green ichor. Its build belongs to #2596. [Chorus design, PR 2623](https://github.com/rcbailey12/voidsworn/blob/75ef0a0bf86163faf27e843b56a3ba909fe465ea/contrib/codex/plans/chorus_death_r506_design_1201.md)

## Build order and dependencies

1. **Prove the wounded hull first (R499).** Land PR 2357, then PR 2494 (the first-battle hitch and shared FX warm-up), then #2503 (the game reads the stage 7 `voidsworn_destruct` v2 segment labels, joint faces and room boxes). Split the mesh the player actually wounded. Verify an old v1 hull can still use its existing cut in the same battle. All five recipes below depend on this path. [Board order](backlog_path.md#0a-who-owns-what-r498-ryan-nov-30-2026-2156-utc)
2. **Pass the section 11.6 proof on Ryan's PC.** Use the installed Eclipse D21_23 Zenith clean and already wounded, for blast, cut and big. Exercise every legal joint combination, verify the open wound and correct interior on the moving pieces, same-hex settling and the v2 seam check. Include the v1 control and three overlapping kills with normal and reduced flashing. Record export time and the breakup, shadow/wreck and combined cost separately. A bite and an asymmetric or organic hull must then pass before fleet-wide v2 rollout. Under R511, each faction's per-detail kit rebake carries its damage foundation, fit fixes and contrast pick together. Use that kit delivery for spires, rings and other detachable details. [Damage proof](ship_exteriors_plan.md#116-where-it-lands-proof-first-and-cost)
3. **Qualify the authored pilot layers (R492).** Use the Sunward death, Glasswright death and heavy-hit bakes before the final step 1 paired PC run. Take that baseline after PRs 2481 and 2501. Step 2 judges the real-hull clips. Step 3 switches the tested default on. The pilot work can precede the damage proof. Step 4 builds wait for both paths. [Rollout gates](layered_effects_plan.md#3-the-steps) and [six-faction scope](backlog_path.md#1-effects-contribopusplanslayered_effects_planmd-track-1-of-programmd)
4. **One faction per run.** Start with Chorus under R506. Proposed order for the remaining five is **Sunward, Glasswrights, Eclipse, Directorate, Hullbreakers**. Finish the two pilot recipes on wounded hulls first. Reuse the proved Zenith for the peel, then verify the Directorate blackout and cold arc. Finish with the cable snap and staggered cook-offs, which put the most beats into one death. The lead owns the timing and one builder owns each active layer. Review one close clip per layer, then the combined death for Ryan's pick before moving to the next faction.

## One clock, one set of hull pieces

Use the victim's existing `death.style` and palette in [faction_looks.json](../../../godot/fx/faction_looks.json). Scale reach and fragment size from hull length. Use the existing death clock in `fx_death.gd` and the faction events in `fx_death_beats.gd`. Times below are FX seconds. The normal small metal hull parts at 0.72 s, the cruiser at 1.38 s and the capital at 2.00 s. Big hulls stage their core flash 0.28 s after the **actual** split. If a cut arrives late, wait for its faces before starting the split sound or attached art. The large-ship core lasts about 0.20 to 0.22 s. Preserve the flagship camera hold and its skippable slow beat. [Death staging and faction beats](../../../docs/playbooks/deaths_and_hits.md#how-each-faction-dies)

Keep the cause from the killing hit. A lance follows its legal beam-side joint. Ram, flay and tidal keep their own motion and direction. Melt keeps its local etched acid wound and allowed faction-colour cook-offs, with no normal faction tell, flame, smoke or vapour. Burnout and boarding scuttle leave an intact hulk. Keep the existing small-hull archetypes and the single wing pop. For ordinary breakups, use the chosen two-piece, three-piece or late split. Place attached art on each opening face and pass its velocity to loose debris. Spend each eligible magazine or core room once. If a named part or room is missing, skip its beat. The wreck keeps its current rules footprint. [Death picker and room rules](../../../docs/playbooks/deaths_and_hits.md#the-death-picker-table-issue-2412-plan-section-113-114-117)

## Layer recipes

Each table names the art the layer builder needs. For the two pilots, the stems below exist in PR 2543 under `godot/fx/atlases/pilot/smoke_r2/{sunward_death,glasswright_death}/`. Those 256 px test bakes are excluded from the player export. Promote the reviewed full bakes to a shipped path and check the imported bindings. For the other three, the stems are **proposed bakes** under `godot/fx/atlases/death/<faction id>/`. Use the death packer's 16-frame, 4 by 4 colour/alpha, flow and thickness layout for moving pictures. Fracture solid parts in Blender from the hull kit. Give persistent faces a material map that moves with the wreck. Code places and times the art. [Pilot bakes, PR 2543](https://github.com/rcbailey12/voidsworn/pull/2543) and [death atlas manifest](../../../godot/fx/atlases/death/bake_manifest.json)

### Sunward Crusade (`voidsworn`, drumbeat)

| Beat | Layers and authored art |
| --- | --- |
| Tell | **Flash, core, sparks.** Run the `sunward_death` pilot's local flash, hot tear and curved ember takes along the camera-facing gun deck, bow to stern. Allow 3 / 5 / 7 magazine pops by size, at most 0.25 s apart, limited by the available magazines. Keep the broadside sequence readable through a refused flash. |
| Break | **Flash, core, debris.** The reactor briefly shows a near-white centre against ember-gold iron decks. Use the pilot `flash` and `core` sheets and its 12 plate GLBs for loose material. Open the legal hull joint between gun decks where authored. Release the spire as one piece only on a kit with a detachable spire. |
| Wreck | **Smoke, sparks, scorch.** Pilot `smoke` vents along the tear at the palette's 0.10 smoke weight. `sparks` leave short amber seam ticks for about 5 s. `scorch` cools the torn iron lips to charcoal while the decks stay visible. |

### The Glasswrights (`ithar`, shatter)

| Beat | Layers and authored art |
| --- | --- |
| Tell | **Core.** White fractures travel from the hit across the optics during the tell. Extend the pilot with a baked fracture mask on the actual panes so the crack follows the surface as it turns. |
| Break | **Flash, core, debris.** Use `glasswright_death/flash` and `core` for the short white release at the lens bay. Confine the rainbow fringe to refracting pane edges (`prism` 1.0). The pilot's 24 fractured pane GLBs shear outward and turn independently. Release a whole ring only where the faction kit supplies one. Keep the gap clear of a front ring or straight shafts. |
| Wreck | **Sparks** uses the pilot `sparks` sheet as cold glinting dust. The pane faces catch the light as they tumble, then lose their stored light over the cooling beat. Expose pearl glass on the cut. Smoke and combustion scorch are off (`smoke` 0.0). |

### Eclipse (`deathless`, peel)

| Beat | Layers and proposed art |
| --- | --- |
| Tell | **Debris, core, sparks.** Lift shade plates in 2 / 4 / 6 bands from the stern over the small / cruiser / capital tell. Use textured shade-band GLBs from the kit. A short `violet_glint` catches each lifting edge and the `core_gutter` sheet reveals a narrowing violet-white slit between the bands. |
| Break | **Core, flash.** Pull the filaments inward at about split +0.25 s. At the core beat use `pin_flash` for one tight violet-white peak. Keep the scene dim local in time, exclusive to Eclipse and off under Reduced Flashing. Use the violet death rim on torn faces. White-gold remains on the existing engine trim. |
| Wreck | **Debris.** Shade plates coast apart. Their baked `shade_edge` material fades from violet to dark metal. Leave the smoke and scorch overlays off. The core builder also supplies a narrow violet `face_wisp` for the existing capital split-gas beat only, attached to the opening lips at the palette's 0.15 gas weight. Keep the interior visible through it. Exclude fire and embers. |

### Meridian Directorate (`hegemony`, arc)

| Beat | Layers and proposed art |
| --- | --- |
| Tell | **Scorch** uses `bulkhead_edge` to show strain at a module joint. Keep the running lights on through the tell, then extinguish them all in one frame about 0.05 s before separation. Where the kit supplies detachable drones, they go dark and coast on that beat. The blackout leaves the plating strain visible. |
| Break | **Flash, core, debris.** Use `contact_flash` at the core beat and a baked `gap_arc` strip between the torn faces for roughly 0.33 s from release. Track both endpoints on their modules. Break at a bulkhead ring and tumble textured module collar and fastener GLBs. The light is blue-white on steel blue. |
| Wreck | **Sparks, smoke, scorch.** Place a few evenly spaced `contact_glint` flecks at the bolt roots. `cold_vent` leaves short grey wisps at 0.25 smoke weight. The `bulkhead_edge` map fades cold. Keep orange, hot slag and combustion out of the arc, gas and debris lighting. |

### Ashfall Hullbreakers (`corsair`, patch)

| Beat | Layers and proposed art |
| --- | --- |
| Tell | **Debris, sparks.** Tear 2 / 4 / 6 mismatched patch plates off their welds by size. Use kit plate GLBs and the `weld_spit` ember sheet at each failed weld. Vary the sites and intervals within the tell using the death seed. |
| Break | **Flash, core, debris.** `weld_flash` and `magazine_burst` open the red-orange welded seam. Two textured cables span the moving halves, take their weight for about 0.45 s, then snap. Release the held pieces on that jolt and throw authored scrap frames and canisters. |
| Wreck | **Sparks, smoke, scorch.** `weld_spit` marks the snapped ends. Room-backed cook-offs can follow roughly 2.4 to 3.0 s and 4.0 to 5.2 s after separation. Vent `soot_jet` from each source at 0.55 smoke weight and leave a `weld_char` patch there. The cables and the gap must stay visible through the soot. |

## Sound on the picture

Wave H #2366 owns the mastered files. These are Ryan's selected takes, ready to use once the sound keeper pass wires them. `death_audio.gd` already observes the dying ship and its split. Keep its faction variant, cue limits and existing event times. A cue plays once on its event, even when several layers draw that beat. [Wave H wiring](../sound/wiring_waveh.json) and [Ryan's take sheet](../sound/waveh_picks_ryan_1201.json)

| Faction | Event, cue and take |
| --- | --- |
| Sunward | On each accepted magazine pop use `death_magazine` from `death_sunward_magazine_waveh_more` t2. At separation use `boom_l_sunward_waveh` t1 on big hulls or `boom_s_sunward_waveh` t4 on small ones. |
| Glasswrights | A heavy killing hit can play its own `hit_heavy_glass_waveh` t4 at contact. At the tell's crack, keep the mastered `death_crack` variant `ithar` (`death_ithar_shatter_0.ogg`). Wave H's wreck row is `wreck_glass_waveh` for `wreck.ithar` at split +0.70 s. Ryan picked **none**. Keep the existing `crackGlass` and `hitGlass` recordings on that beat until #2366 has an approved replacement. |
| Eclipse | Start the big tell with `death_powerdown_eclipse_waveh` t1. Play `boom_l_eclipse_waveh` t4 or `boom_s_eclipse_waveh` t1 at separation. The proposed Wave H grinding tail had no keeper. Let the plates drift without adding that sound. |
| Directorate | During the big tell's structural crack use `death_crack_directorate_waveh` t2. Leave the blackout as one visual beat. The split takes `boom_l_directorate_waveh` t2 or `boom_s_directorate_waveh` t4. |
| Hullbreakers | Use `death_run_hullbreaker_waveh` t4 on the small-hull run. At the split use `boom_l_hullbreaker_waveh` t2 or `boom_s_hullbreaker_waveh` t1. The big hull's `death_tail_hullbreaker_waveh` t4 starts at split +0.35 s, under the cable snap. |

## Evidence for each build

- Exercise each faction through a real battle death. Cover a wounded cruiser, a small hull and a capital, a late split, v1 fallback, melt and a cold hulk. Run the death table validator and tests, `faction_death_style_check.gd`, `death_seam_check.gd`, `death_authored_check.gd`, `multi_death_check.gd` and `godot/audio/test/faction_death_check.gd`. Check the cue selected and its time against the visible beat.
- Extend `fx_kind_registry_check.gd` to verify the actual texture or Blender mesh bound by **each visible layer** on the exported player path, including low quality. Removing a required binding must fail. Check forbidden layers emit nothing. Warm the shipped materials through the shared warm-up.
- After green checks and independent review, capture same-seed before/after clips of the same wounded ship on the PC. Show the tell, split and wreck at cameras 170 and 26, each active layer close up, and a combined crowded fight. Label each clip with the hull and faction. Include provenance and normal/reduced-flashing views. Ryan should be able to identify the faction from the sequence with the sound muted.
- Repeat the step 1 combat flash fixture and shield probe, then the paired solo off/all timing run after all six recipes are in. Keep at most three big flashes per rolling second with the hero slot reserved. Use the soft version on refusal and under Reduced Flashing. Full heat ends by 0.25 s and flame by 0.70 s. In the 20-ship scene take three sessions per setting at 1080p and 4K. Require 1080p frame and 4K GPU medians at most 12.5 ms, 1080p p99 within 1 ms of off, zero new spikes over 33 ms, zero late shaders and no hang. Record the visual verdict separately. [Step 1 measurements](layered_effects_plan.md#3-the-steps)
