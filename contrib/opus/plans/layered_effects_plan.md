# Layered effects: rollout plan (R485, R486)

Plan. Written by the Board, Nov 30 2026, from main after PRs 2428 and 2434. Refs #2419, #2436.

## 1. Plain summary for Ryan

- **What changes on screen.** Every death, hit and weapon effect is built from separate layers. Each layer was tuned on its own
  by its own agent, then all of them were judged together. The first three (Sunward death, Glasswright death, heavy hit)
  read clearly better. Ryan: "significantly better".
- **Where it is now.** All six layers (flash, core, debris, smoke, sparks, scorch) are on main behind a switch, `VS_LAYER_SPLIT`,
  which is off. The follow-up (warmer Sunward sparks, a harder heavy hit, no straight Glasswright shafts) is merged too.
- **What is next.** First a frame-time check on the PC with every layer on. Then a small PR turns the layers on by default.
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
| 1 | One paired PC run at the same candidate commit (main after 2434 or later), switch off vs all, the switch the only difference: frame time in a crowded battle (GPU solo) plus real-hull look clips | Board, PC GPU solo | p99 frame time no worse than off by more than 1 ms; no new spike over 33 ms; clips saved to the relay |
| 2 | Real-hull look check of the step 1 clips. The earlier pc-out-opus2419after clips are pinned to 59aff39e (round 1, before the round 3 core, sparks and shafts) and only diagnose round 1 | 2419 thread | no layer breaks on real wreck kits |
| 3 | Switch-on PR: the layers become the default | 2419 thread | all checks green with the default on; look bench at 170 and 26 matches the step 1 clips |
| 4 | Deaths for Eclipse, Chorus, Directorate and Hullbreakers, one faction per run | one lead plus layer agents per faction | before and after clips per faction; Ryan picks per faction |
| 5 | Weapon effects: muzzle, body, trail, impact, shield response for las, macro, missile, torpedo, lance and gauss | issue 2436 | before and after clips per weapon; Ryan picks |
| 6 | Small-craft and station effects | later job | same |
| 7 | Glasswright death front ring dropped, hard edge fixed | issue 2438 | no ring on Glasswrights, no straight cut on the others |

Steps 4 and 5 can run side by side in the cloud. Clip renders for tuning move to the PC queue once step 1 passes, because the
cloud renders on the CPU (about 15 minutes per three-row clip in the 2419 run).

## 4. Costs, from the 2419 run

6 layer agent runs plus one lead run for three effects. 22 clip renders (4 wasted). About 6.5 hours of wall clock, nearly all
of it the cloud's CPU render queue. On the PC GPU the same loop takes minutes per clip. Expect per faction or weapon family:
4 to 6 layer agent runs, one lead run and 1 to 2 review rounds.

## 5. Risks

- **Frame time.** The cloud cannot time frames. Step 1 gates the switch-on.
- **Check baselines.** The sparks layer burns rng draws so the other layers stay identical; turning sparks on alone changes
  nothing else, but baselines that count draws must know this.
- **Faction drift.** Each layer agent reads faction_looks.json and the faction rules first; the lead's combined pass checks
  the faction still reads as itself.

## 6. Reviews

Neon, Muse and Astra review this plan and section 13 of ship_exteriors_plan.md before they are final (Ryan, Nov 30 2026 14:26
UTC). Their notes are folded in here.
