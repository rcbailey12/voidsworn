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
loops until the layer reads well. The lead then runs one combined pass in a crowded fight at cameras 170 and 26. Each layer
keeps the faction rules in deaths_and_hits.md. A layer is skipped only where those rules forbid it (no smoke on Glasswright),
and each faction keeps its own cues (Eclipse violet-white fire, Chorus acid fume). Everything stays inside the flash counter
and the flame cap. No random straight-line sparks (Ryan, Nov 29).

## 3. The steps

| Step | What | Who | Done when |
|---|---|---|---|
| 0 | Layers on main, off by default (2428, 2434) | 2419 thread | merged |
| 0b | Fix the layer bugs Neon found (2443): faction glow in smoke.gd and debris.gd (no warm light on Directorate), no core_gas under death_story, flash.gd kiss and pinpoint lights shrunk and booked, core.gd heavy-hit size booked in flash_at, Eclipse hit body checked against its rules, Glasswright core sharpened, and the four layer shaders added to the fx.gd warm-up | 2419 thread | checks green with the switch off and all; faction_death_style and hit_recipe pass |
| 0c | Ring hard edge fixed (2438, PR 2444); was step 7 | 2419 thread | merged |
| 1 | One paired PC run at the same candidate commit (main after 0b and 0c), switch off vs all, the switch the only difference: frame time in a crowded battle at 1080p and res_2160, repeated, plus real-hull look clips at 170 and 26 | Board, PC GPU solo | 1080p p99 no worse than off by more than 1 ms and no new spike over 33 ms; 4K GPU median 12.5 ms or less (RULEBOOK 3.9); late_shaders 0; no hang across the repeats; flash refusals reported; clips saved to the relay |
| 2 | Real-hull look check of the step 1 clips. The earlier pc-out-opus2419after clips are pinned to 59aff39e (round 1, before the round 3 core, sparks and shafts) and only diagnose round 1 | 2419 thread | no layer breaks on real wreck kits |
| 3 | Switch-on PR: the layers become the default | 2419 thread | all checks green with the default on; look bench at 170 and 26 matches the step 1 clips |
| 4 | Deaths for Eclipse, Chorus, Directorate and Hullbreakers, one faction per run. Only the layers a faction actually uses get an agent (Chorus and Eclipse skip several). The lead owns the faction's beat choreography | one lead plus layer agents per faction | before and after clips per faction; Ryan picks per faction |
| 5 | Weapon effects, keyed by the real looks in fx_weapons.gd: heavy families get a full split (muzzle, body, trail, impact, shield response): torp, rockets, star, lance, nlance, doom, ion, pulsar, plasma and plasma_cannon, gauss, macro, spine and tendril (bio). Light families (las, auto, guns, scatter, prism, flak, spores, gsentry, sporeb, bombs) are staffed by one agent that works the layers in turn: it still owes one close clip per layer and the before and after pair at 170 and 26, as R486 asks; only the number of agents is smaller. Impacts extend the layers in godot/fx/layers/, never a fork. Shield response uses the existing shield contact point and hits list (no extra raycasts or lights per shot) and never changes the 1.23 s collapse. Flame and heat keep RULEBOOK 6.4 | issue 2436 | before and after clips per family; a shield-heavy base bench shows no frame cost; Ryan picks |
| 6 | Small-craft and station effects, one combined pass each | later job | same |

Steps 4 and 5 can run side by side. Their tuning clips run on the PC GPU with real hulls once step 1 passes; the cloud renders
on the CPU (about 15 minutes per three-row clip, 6.5 hours for the 2419 run) and does not scale to this. The first PR of each
family also runs the independent-audit skill (RULEBOOK 3.13) and fx_kind_registry_check.gd.

## 4. Costs, from the 2419 run

6 layer agent runs plus one lead run for three effects. 22 clip renders (4 wasted). About 6.5 hours of wall clock, nearly all
of it the cloud's CPU render queue. On the PC GPU the same loop takes minutes per clip. Expect per faction or weapon family:
4 to 6 layer agent runs, one lead run and 1 to 2 review rounds.

**Fleet totals.** Step 4: 4 factions x (3 to 6 layer runs + 1 lead) = about 20 to 28 runs. Step 5: 14 heavy families x 6 runs
plus 10 light families x 1 = about 94 runs, in waves of 3 to 4 families. Step 6: about 6 runs. About 120 agent runs in all,
plus roughly one PC clip job per family (about 30 GPU jobs).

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
