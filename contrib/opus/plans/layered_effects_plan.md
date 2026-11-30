# Layered effects: rollout plan (R485, R486)

Plan. Written by the Board, Nov 30 2026, from main after PRs 2428 and 2434. Refs #2419, #2436.

## 1. Plain summary for Ryan

- **What changes on screen.** Every death, hit and weapon effect is built from separate layers. Each layer was tuned on its own
  by its own agent, then all of them were judged together. The first three (Sunward death, Glasswright death, heavy hit)
  read clearly better. Ryan: "significantly better".
- **Where it is now.** All six layers (flash, core, debris, smoke, sparks, scorch) are on main behind a switch, `VS_LAYER_SPLIT`,
  which is off. The follow-up (warmer Sunward sparks, a harder heavy hit, no straight Glasswright shafts) is merged too.
- **What is next.** First a few fixes Neon found (no warm light on Directorate, smaller stray flashes, the ring edge), then
  a frame-time check on the PC with every layer on. Then a small PR turns the layers on by default.
  Then the same method rolls out to every faction's deaths and to every weapon effect.

## 2. The method (docs/playbooks/effects.md, R485 and R486)

One lead thread per effect family. It runs one subagent per layer. Each subagent judges its own layer in a close clip and
loops until the layer reads well. The lead then runs one combined pass in a crowded fight at cameras 170 and 26. Close
clips may render in the cloud; the combined pass that accepts a family runs on the PC GPU queue with real hulls (the cloud
could not finish the 20-ship scene in 2419), so the handoff is: cloud close clips per agent, then the Board queues the PC
combined pass. Each layer
keeps the faction rules in deaths_and_hits.md. A layer is skipped only where those rules forbid it (no smoke on Glasswright),
and each faction keeps its own cues (Eclipse violet-white fire, Chorus acid fume). Everything stays inside the flash counter
and the flame cap. No random straight-line sparks (Ryan, Nov 29).

## 3. The steps

| Step | What | Who | Done when |
|---|---|---|---|
| 0 | Layers on main, off by default (2428, 2434) | 2419 thread | merged |
| 0b | Fix the layer bugs Neon found (2443): faction glow in smoke.gd and debris.gd (no warm light on Directorate), no core_gas under death_story, flash.gd kiss and pinpoint lights shrunk and booked, core.gd heavy-hit size booked in flash_at, Eclipse hit body checked against its rules, Glasswright core sharpened, and the four layer shaders added to the fx.gd warm-up | 2419 thread | checks green with the switch off and all; faction_death_style and hit_recipe pass |
| 0c | Glasswright death front ring dropped (2438, PR 2444, merged); was step 7. The ring's hard edge is issue 2455 (diagnose first), on its own track: it is on today's default path and shows equally with the switch off and all, so step 1 does not wait for it (Board) | 2419 thread; 2455 for the edge | 2444 merged |
| 1 | One paired PC run at the same candidate commit (main after 0b and 0c; 2455 not needed), switch off vs all, the switch the only difference. Timing: the #207 scene (godot/bench/scene_gate.tscn: 20 ships in the 8/6/4/2 mix, engagement camera, measuring mode, never --still or --film) at 1080p and res_2160, 3 sessions each, off first as the baseline. Separately: real-hull look clips at 170 and 26, and a flash run with all layers on: the layered combat fixture, `scene_gate.tscn -- --flash` (three worst-case salvo waves inside one second over burning ships, then every squadron and an enemy capital killed, so the budget is full; its flash.json adds the layers that were on and, with the core layer on, each core picture's lifetime and heat hold), off and all, plus fx/test/shield_fail_probe.gd PROBE_FLASH for the shield flashes only. The booked and refused core is already covered by faction_death_style_check.gd (PR 2451) | Board, PC GPU solo | Timing: 1080p frame median and 4K GPU median 12.5 ms or less (RULEBOOK 3.9); 1080p p99 no worse than off by more than 1 ms; no new spike over 33 ms (two 60 fps frames, a visible hitch); late_shaders 0; no hang across the sessions. Flash run (combat fixture): at most three big flashes in any rolling second, summed across all layers, the hero slot kept; no flame or hot core past 0.70 s, full heat over by 0.25 s; refusals reported. PROBE_FLASH: shield flashes inside the same counter. faction_death_style_check.gd green (a refused core draws calm). Clips saved to the relay. Job: /mnt/project-files/board/2419/pc/OPUS2419_STEP1.bat |
| 2 | Real-hull look check of the step 1 clips. The earlier pc-out-opus2419after clips are pinned to 59aff39e (round 1, before the round 3 core, sparks and shafts) and only diagnose round 1 | 2419 thread | no layer breaks on real wreck kits |
| 3 | Switch-on PR: the layers become the default | 2419 thread | all checks green with the default on; step 1 passed at the same commit (timing and flash run); look bench at 170 and 26 matches the step 1 clips |
| 4 | Deaths for Eclipse, Chorus, Directorate and Hullbreakers, one faction per run. Only the layers a faction actually uses get an agent (Chorus and Eclipse skip several). The lead owns the faction's beat choreography | one lead plus layer agents per faction | before and after clips per faction; the step 1 timing and combat-fixture flash run repeated once all four are in; Ryan picks per faction |
| 5 | Weapon effects, keyed by the real looks in fx_weapons.gd: heavy families get a full split (muzzle, body, trail, impact, shield response): torp, rockets, star, lance, nlance, doom, ion, pulsar, plasma and plasma_cannon, gauss, macro, spine and tendril (bio). Light families (las, auto, guns, scatter, prism, flak, spores, gsentry, sporeb, bombs) are staffed by one agent that works the layers in turn: it still owes one close clip per layer and the before and after pair at 170 and 26, as R486 asks; only the number of agents is smaller. Impacts extend the layers in godot/fx/layers/, never a fork. Shield response is one shared agent per wave working in the shared shield code for every family in that wave (never one shield agent per weapon: one shield look, R246, R271, R340); it uses the existing shield contact point and hits list (no extra raycasts or lights per shot) and never changes the 1.23 s collapse. Before agents start, the lead writes a short table of which layers each family has (beams have no separate trail; a missile's body and trail get a stated line between them). Flame and heat keep RULEBOOK 6.4 | issue 2436 | before and after clips per family; the step 1 flash run (combat fixture, plus PROBE_FLASH for shield response) and timing repeated with the wave on (a volley of muzzle, impact and shield response together is the likeliest break of the three-flash rule); a shield-heavy base bench shows no frame cost; Ryan picks |
| 6 | Small-craft and station effects, one combined pass each | later job | same |

Steps 4 and 5 can run side by side. Their tuning clips run on the PC GPU with real hulls once step 1 passes; the cloud renders
on the CPU (about 15 minutes per three-row clip, 6.5 hours for the 2419 run) and does not scale to this. The first PR of each
family also runs the independent-audit skill (RULEBOOK 3.13) and fx_kind_registry_check.gd.

## 4. Costs, from the 2419 run

6 layer agent runs plus one lead run for three effects. 22 clip renders (4 wasted). About 6.5 hours of wall clock, nearly all
of it the cloud's CPU render queue. On the PC GPU the same loop takes minutes per clip. Expect per faction or weapon family:
4 to 6 layer agent runs, one lead run and 1 to 2 review rounds.

**Fleet totals.** Step 4: 4 factions x (3 to 6 layer runs + 1 lead) = about 20 to 28 runs. Step 5: 14 heavy families x 6 runs
plus 10 light families x 1, with one shared shield agent per wave instead of one per family: 14 x 5 + 10 + about 4 = about 84
runs, in waves of 3 to 4 families. Step 6: about 6 runs. About 115 agent runs in all, plus roughly one PC clip job per family
(about 30 GPU jobs) and a timing and flash rerun after step 4 and after each step 5 wave (about 5 solo GPU jobs). With the
exteriors (ship_exteriors_plan.md section 13, about 60 runs) the whole program is about 175 agent runs.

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
