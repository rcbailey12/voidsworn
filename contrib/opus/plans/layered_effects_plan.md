# Layered effects: rollout plan (R485, R486)

Updated Dec 2 at main `a2bc7a2d` after the roadmap and state-of-work reviews. Refs #2419, #2436.

## 1. Plain summary for Ryan

- **What changes on screen.** Every death, hit and weapon effect is built from separate layers. Each layer was tuned on its own
  by its own agent, then all of them were judged together. The first three (Sunward death, Glasswright death, heavy hit)
  read clearly better. Ryan: "significantly better".
- **Where it is now.** All six layers (flash, core, debris, smoke, sparks, scorch) are on main behind a switch, `VS_LAYER_SPLIT`,
  which is off by default. PR 2461 merged Dec 2 at `a2bc7a2d`, adding the first weapon wave's baked muzzle, impact
  and shield response. Ryan's installed wave 1 look clips are still due.
- **What Ryan sees next.** Issue 2533 supplies the bake recipes and smoke proofs for the Sunward death, Glasswright
  death and heavy hit. Once the full-resolution art is ready, issue 2419
  wires it into the layers. Compare those three in a crowded battle. Step 3 can enable each effect whose art, look,
  timing and flash checks pass. Later death and weapon families use the same test.

## 2. The method (docs/playbooks/effects.md, R485 and R486)

One lead thread per effect family. It runs one subagent per layer. Each subagent judges its own layer in a close clip and
loops until the layer reads well. The lead then runs one combined pass in a crowded fight at cameras 170 and 26. Close
clips may render in the cloud; the combined pass that accepts a family runs on the PC GPU queue with real hulls (the cloud
could not finish the 20-ship scene in 2419), so the handoff is: cloud close clips per agent, then the Board queues the PC
combined pass. Each layer
keeps the faction rules in deaths_and_hits.md. A layer is skipped only where those rules forbid it (no smoke on Glasswright),
and each faction keeps its own cues (Eclipse brief core flash and peel (no flame), Chorus acid fume). Everything stays inside the flash counter
and the flame cap. No random straight-line sparks (Ryan, Nov 29).

## 3. The steps

| Step | What | Who | Done when |
|---|---|---|---|
| 0 | Layers on main, off by default (2428, 2434) | 2419 thread | merged |
| 0b | PR 2445 landed the initial fixes from review 2443: faction glow in smoke.gd and debris.gd (no warm light on Directorate), no core_gas under death_story, flash.gd kiss and pinpoint lights shrunk and booked, core.gd heavy-hit size booked in flash_at, Eclipse hit body checked against its rules, Glasswright core sharpened, and the four layer shaders added to the fx.gd warm-up | 2419 thread | checks green with the switch off and all; faction_death_style and hit_recipe pass |
| 0c | Glasswright death front ring dropped (2438, PR 2444, merged); was step 7. The ring's hard edge is issue 2455 (diagnose first), on its own track: it is on today's default path and shows equally with the switch off and all, so step 1 does not wait for it (Board) | 2419 thread; 2455 for the edge | 2444 merged |
| Pilot art | PR 2543 (2533) supplies smoke proofs for the three pilots under `godot/fx/atlases/pilot/`, behind `.gdignore`. Produce the full-resolution flipbooks and fracture pieces. Import the selected production assets on a game-visible path and bind them in the actual layer materials. Keep the proof packs out of the export. | 2533 bakes, 2419 integrates and warms the assets | For each enabled faction, effect and visible layer, exercise its draw call on a real hull and verify the material samples the atlas or draws the authored mesh. Keep the kind ID checks. Add a fixture that fails with its texture assigned but unbound or unused. Cover the transparent shield, beam flow, trail, engine and RCS quad as each ships. |
| 1 | One paired PC run on the actual switch-on candidate, after 0b, 0c, the pilot art wiring and the final sizes (2481 and issue 2501 / PR 2508). The Pyre-Barge is in the timing scene. Earlier numbers are diagnostic. Set `VS_LAYER_SPLIT=off` and `VS_LAYER_SPLIT=all` explicitly on that same commit. Require the timing, flash and clip receipts to record the exact expected layer list for each run. Exercise the player default separately. Timing: the #207 scene (godot/bench/scene_gate.tscn: 20 ships in the 8/6/4/2 mix, engagement camera, measuring mode, never --still or --film) at 1080p and res_2160, 3 sessions each, off first as the baseline. Separately: real-hull look clips at 170 and 26, and a flash run with all layers on: the layered combat fixture, `scene_gate.tscn -- --flash` (three worst-case salvo waves inside one second over burning ships, then every squadron and an enemy capital killed, so the budget is full; its flash.json adds the layers that were on and, with the core layer on, each core picture's lifetime and heat hold), off and all, plus fx/test/shield_fail_probe.gd PROBE_FLASH for the shield flashes only. The booked and refused core is already covered by faction_death_style_check.gd (PR 2451) | Board, PC GPU solo | Timing: 1080p frame median and 4K GPU median 12.5 ms or less (RULEBOOK 3.9); 1080p p99 no worse than off by more than 1 ms; no new spike over 33 ms (two 60 fps frames, a visible hitch); late_shaders 0; no hang across the sessions. Flash run (combat fixture): at most three big flashes in any rolling second, summed across all layers, the hero slot kept; no flame or hot core past 0.70 s, full heat over by 0.25 s; refusals reported. PROBE_FLASH: shield flashes inside the same counter. faction_death_style_check.gd green (a refused core draws calm). Clips saved to the relay. Job: /mnt/project-files/board/2419/pc/OPUS2419_STEP1.bat |
| 2 | Real-hull look check of the step 1 clips. The earlier pc-out-opus2419after clips are pinned to 59aff39e (round 1, before the round 3 core, sparks and shafts) and only diagnose round 1 | 2419 thread | no layer breaks on real wreck kits |
| 3 | Set the player default by proved faction and effect. Test an unproved combination alongside each enabled pilot so a global `all` cannot switch it on. For each later family use the same switch-on check. | 2419 thread and the family lead | Every visible layer for that effect samples its authored atlas or uses its authored mesh, its registry check passes, and timing and flash pass on the candidate carrying it. The installed look at 170 and 26 matches its accepted clips. An unready family stays on its existing path. |
| 4 | Deaths for all six factions, including the two pilots. Sunward and Glasswright pilot the death layers in steps 1 to 3 and return for labelled breakup. Chorus goes first in step 4 with R506 CH-DEATH-C. Cover Eclipse, Meridian Directorate and Ashfall Hullbreakers as individual faction runs. The Chorus lead uses 2596 / PR 2623. Step 4 owns the victim's tissue splash. Step 5 owns the attacker's weapon art. At the start of the build update deaths_and_hits.md lines 215 and 289, the death and wound entries in faction_looks.json and the lime tint in fx_weapons.gd's _throw_debris. Use the organic recipe on acid thorns and status ticks too. Bake the assets while 2503 is in progress. Integrate breakup after the D21_23 proof in ship plan 11.6. | One lead plus agents for the layers each faction uses | Show a directional mid-hit at 170 and torn crimson-umber tissue, bone and yellow-green ichor close up. Check exposed flesh reads matte beside the wet jets. Check cold and alien wounds and breach rims (MARK and HOLE) with authored faction detail. Check the acid-melt and Glasswright kills for the forbidden front ring. Before/after clips and Ryan's pick per faction. Repeat step 1 timing and combat-fixture flash with all six in. |
| 5 | Continue from merged wave 1 (PR 2461). Weapon families follow the real looks in fx_weapons.gd: heavy families get a full split (muzzle, body, trail, impact, shield response): torp, rockets, star, lance, nlance, doom, ion, pulsar, plasma and plasma_cannon, gauss, macro, spine and tendril (bio). Light families (las, auto, guns, scatter, prism, flak, spores, gsentry, sporeb, bombs) are staffed by one agent that works the layers in turn: it still owes one close clip per layer and the before and after pair at 170 and 26, as R486 asks; only the number of agents is smaller. Impacts extend the layers in godot/fx/layers/, never a fork. Shield response is one shared agent per wave working in the shared shield code for every family in that wave (never one shield agent per weapon: one shield look, R246, R271, R340); it uses the existing shield contact point and hits list (no extra raycasts or lights per shot) and never changes the 1.23 s collapse. Before agents start, the lead lists each family's real body, muzzle, trail, impact and shield layers. Beams have no separate trail. Fill the body and trail stubs with the authored assets before enabling a family. Size each shot and its layers from 2465's weapon_weight.gd (R493). Keep the R503 small S11 casemate and the R504 drawn torpedo accent at min(pulse, 1.12). PR 2489 applies that cap to the combined volley variation and pulse before scaling the body, ignition, exhaust trail and shoot-down effects. Keep launch travel and hit and sound weights on the original curve. PR 2446 tests muzzle clearance at 1.0 and 1.12. Flame and heat keep RULEBOOK 6.4 | issue 2436 | before and after clips per family; the step 1 flash run (combat fixture, plus PROBE_FLASH for shield response) and timing repeated with the wave on (a volley of muzzle, impact and shield response together is the likeliest break of the three-flash rule); a shield-heavy base bench shows no frame cost; Ryan picks |
| 6 | Small-craft effects, then station effects once 2486 supplies the installed neutral station | 2419 effects tracker, with the 2486 station owner supplying the asset | One combined real-asset pass for each, under the step 3 authored, look, timing and flash checks. |

**Foundation and timing.** PR 2357 landed. PR 2494 must record I15_11 in the cold Forward+ warm-up before merge
and handoff of fx_hull.gd to 2503. It reuses step 0b's four-shader warm-up from PR 2445. Issue 2503 reads the
existing nested `voidsworn_destruct.v2` and killing-weapon handoff. Ship plan 11.6 proves the wounded D21_23
takes the labelled split and a v1 hull takes the fallback before step 4 integrates deaths. If 2503 or the pilot wiring changes
the accepted candidate, repeat the paired timing and flash runs on the combined head before enabling the affected effects.

**Before the paired run.** In 0b's layer owner, check a reused core resets heavy-hit punch, the Glasswright core has no
angle seam, scorch respects disabled wounds and its cache key, smoke scales once and sparks keep their weapon role.
PR 2498's old `666b40eb` pin predates the final ship sizes. Issue 2630 / PR 2639 repairs the launcher.
Use its receipt checks with a new pin for the integrated authored candidate. The 2419 integration owner also
checks the layered spark pool on shield break and the first spark's lifetime as hits get heavier. Require
shared_spark_check to pass off and all. On a failed wave, keep it off, isolate the costly layer with the
existing switches and remeasure the same scene after the fix.

**Weapon wave 1.** PR 2461 shipped 27 baked atlases behind the switch for torp, rockets, macro, lance and gauss.
It removed weight_standin.gd and uses 2489's weapon_weight.gd for shot force and hit severity. Today's recipe
sizes still apply with the switch off. The merged hit_fragments_check exercises the debris layer's paint, lead
plates and chips under `all` when impact keeps hull fragments. The shield test checks both the shell and
torpedo arc against each arc's actual flash booking. Keep those tests on the combined head as 2419 wires the
pilots. One integration owner coordinates the switch and the shared impact, debris and shield calls.

**Steps 4 and 5 can run side by side.** Use 2357's pooled trails and merged wave 1 for the remaining body,
trail and family work. Weapons on existing mounts can proceed during the D21_23 proof and R511 ship rebakes.
A changed mount waits for its hull. Joint-opening effects wait for the damage proof. For the installed look,
show one weapon hitting the same shield at graze and heavy using weapon_weight.gd's severity(result, glance,
fatal). Compare a nonfatal glancing hit below HEAVY_DAMAGE with an absorbed hit at or above it. Measure
shield plus hull damage. A critical hit also counts as heavy and a fatal result uses the kill tier. Compare
the Corona arc with a smaller lance in picture and sound. Run PROBE_FLASH on the same path. Each family's
first PR gets the independent audit and registry check. Repeat step 1 with each wave enabled and judge its
installed clips at 170 and 26 before switch-on.

## 4. Costs, from the 2419 run

6 layer agent runs plus one lead run for three effects. 22 clip renders (4 wasted). About 6.5 hours of wall clock, nearly all
of it the cloud's CPU render queue. On the PC GPU the same loop takes minutes per clip. Expect per faction or weapon family:
4 to 6 layer agent runs, one lead run and 1 to 2 review rounds.

**Planning estimate.** The original estimate was about 115 agent runs for effects. It counted four new death families
alongside the two pilots. Step 4 also checks the final Sunward and Glasswright deaths. Step 5 budgets about 84 runs
across 14 heavy and 10 light families, with one shared shield agent per wave of 3 to 4 families. Step 6 budgets about
6 runs. Count installed look clips separately from solo timing reruns after step 4 and each weapon wave.

## 5. Risks

- **Research input.** contrib/muse/research/damage_effects_quality.md (2365, PR 2371) is input only. Its corrections block
  wins: route B atlases already ship, no gas shell at the core, the fire core is for the metal factions only.

- **Frame time.** The cloud cannot time frames. Step 1 gates the switch-on.
- **Check baselines.** The sparks layer burns rng draws so the other layers stay identical; turning sparks on alone changes
  nothing else, but baselines that count draws must know this.
- **Faction drift.** Each layer agent reads faction_looks.json and the faction rules first; the lead's combined pass checks
  the faction still reads as itself.

## 6. Reviews

Neon, Muse and Astra review this plan and section 13 of ship_exteriors_plan.md before they are final (Ryan, Nov 30 2026 14:26
UTC). Their notes are folded in here.

- Neon (2443, at bf99afe1, request changes): folded in. Code bugs in the layers became step 0b, the ring fix moved ahead of
  switch-on (0c), step 1 adds 4K, shader warm-up and hang checks, step 5 uses the real weapon families with full splits for
  heavy weapons only, and fleet totals are stated.
- Muse (2442, PR 2450, at bf99afe1, request changes): checked against main c010a3e8 (after Neon's fold-in, PR 2451 and with
  2444 and 2446 open). Each finding:
  1. Timing gate: applied. Step 1 names the #207 scene, 3 sessions, off as baseline, the 12.5 ms law at 1080p too (Astra),
     where 33 ms comes from; the accepting combined pass runs on the PC (section 2, and section 13 of the ship plan).
  2. Ring fix after switch-on: handled. The Glasswright drop landed before switch-on (step 0c, PR 2444 merged); the hard
     edge now has its own owner, issue 2455, and step 1 does not wait for it (the edge shows equally off and all; Board).
  3. Windows and engine glow with two owners: applied in ship_exteriors_plan.md section 13 (geometry to detail agents,
     glow values to the material stack).
  4. One shield agent per weapon: applied. One shared shield agent per wave (step 5).
  5. Material agents beyond R486: partly applied. The two material agents are a Board staffing call inside Wave 1's
     approved work, now said so, not a ruling. The 2446 Sunward pilot is the one-faction pilot: no visible change at 170,
     small gain at 26. Detail agents scale to other factions only after Ryan sees it.
  6. Missing geometry owners: mostly handled (Neon's seventh agent, hull fittings). Applied: the hull's main form stays
     with its build sheet, out of scope for kit agents.
  7. Costs: mostly handled by Neon's totals; applied the shield change, the timing reruns and a program total.
  8. Flash counter and flame cap: applied. Step 1 flash run on a layered combat fixture (volley plus kills under a full
     budget), PROBE_FLASH for shield flashes only, repeated in steps 4 and 5; 2451 fixed and checks the refused core.
  9. Seams, insides and wrecks: applied. One joint map first, then in sequence (also Astra).
  10. H10_23 and D21_23 cite: applied. Now cites Ryan's 14:22 UTC line in the Nov 30 morning sheet; the Board adds the
      FINDINGS row.
  Suggestions: S1 order, S3 cite, S11 rebake shape and S12 cloud limits applied in section 13; S2 applied (layer table);
  S5 already in section 5; S7 already in section 5 (faction drift) and the 2436 brief; S10 applied (reruns after 4 and 5).
  Not taken: S4 (VRAM is Wave 4's job; Wave 1 bakes keep the R411 bands already), S6 (the material agent now runs only
  where factions.md allows decals, already said), S8 (sparks, debris and scorch are the impact layer's tools, reused from
  godot/fx/layers/, already in step 5), S9 (ships.md steps G to I already hold publish until Ryan's yes).
