# The backlog as one path (Nov 30 2026)

Written by the Board on Ryan's ask (Nov 30 2026 14:45 UTC): "make sure everything in our backlog is cohesive and comprehensive
... not duplicating or diverging work but it follows one clear path". Every open issue and pull request is placed here, once,
under the plan that owns it. A new job is added here when it is filed. Plans win for the how; this page is the order.

## 0. Now: the playtest exe (R484, R319)

Ryan asked for the exe at 16:32 UTC Nov 30: it builds from main bb6eda9f. 2357 and 2444 follow in a later exe.

| Item | What | State |
|---|---|---|
| 2336 / PR 2357 | Battle frame spikes (volley raycasts, trail rebuilds, projectile pooling) | HOLD on Codex runs (Ryan 15:39 UTC); Opus diagnosis 7cfdb97d in review, then the Windows quit check |
| 2438 / PR 2444 | Death front ring: none on Glasswrights, clean lower edge | green; PC ring proof running |
| 1502 | Sky banding | running |
| 2439 | publish_ship repeated "pin ok" fix (unblocks the Directorate and Eclipse paint publishes) | merged 9adc6c7e; publishes wait for a quiet GPU |

## 1. Effects: contrib/opus/plans/layered_effects_plan.md (track 1 of PROGRAM.md)

In order: step 0b layer fixes and 0c ring (2438), then step 1 paired PC run, step 3 switch-on, then deaths per faction
(step 4) and weapons (2436, step 5) side by side, then small craft (step 6). 2419 is the tracker; 2365 / PR 2371 (Muse
research) is input. Order rule: 2436 builds on main after PR 2357 merges, because both change weapon trails and pooling in
fx_weapons.gd; the trail layer extends 2357's pooled trails, never a second trail path. Parked: 1542 (title shader warm-up);
the layer shaders get their own warm-up in fx.gd under step 0b.

## 2. Ships: contrib/opus/plans/ship_exteriors_plan.md (track 2)

1778 is the tracker. Waves in order, with the agent approach of section 13:
- **Wave 0** (fallbacks, tools): 2392 (Chorus fallback colour), 2425 (diet death-cut caps), 2302 (optional BC7 bake).
- **Wave 1, paint stacks:** 2408 (Eclipse, Directorate: taken), 2409 (Glasswrights, Hullbreakers). Sub-jobs: 2440
  (Glasswright shell smoothing, belongs to 2409's Glasswright stack; 2409 does not edit it at the same time) and 2431 /
  PR 2432 (Corsair slits, belongs to 2409's Hullbreaker stack). Chorus pilot B is next on the PC.
- **Wave 2, repaint and diet:** 2411 (triangle diet), 2437 (Sunward per-detail pilot), 1681 (H4_11 rebake), 1684
  (Hullbreaker diet), 1908 (R411 fleet rollout). 2437 and 2411 never edit the same kit file at once.
- **New hulls on the V2 stacks:** 1412 / PR 1725 (Picket H7, Cordon H8; Vanguard paint from 2094 is its successor),
  1291 (Chorus rebuild), 1423 (Eclipse battleship, blocked), 1943 (strike craft and torpedo bodies, blocked), 1988
  (destroyer torpedoes, blocked on 1943).
- **Wave 5, wrecks:** 1362 (debris from the kits) is detail agent 6.

## 3. Standing lanes (no end date)

256 (outside check), 906 (Artoo sweep), 2251 (Neon review lane), 2340 (PC runner fixes), 2366 (Sound Wave H, round 2
screened), 2379, 2384 (DeepSeek clean-ups).

## 4. Reviews of the plans (Ryan, Nov 30 14:26 UTC)

2441 (Astra), 2442 (Muse); 2443 (Neon) is folded in and closed.

## 5. Held for after the playtest or for Ryan

1454 (key rebinding, colourblind mode, rules reference), 1508 (release prep), 1510 (ability spread after rebuilds), 1652
(event chains), 1940 (difficulty dial) and 1941 (faction economy) wait on Ryan's call after the playtest.

The consistency audit (PR 2367, merged as a report) places its follow-ups here: colour grade under 2379, music and
sound gaps under 2366, idle motion under exteriors Wave 4 (R474), admiral portraits held for after the playtest.

## 6. Closed or merged in this pass (Nov 30 2026, 14:50 UTC; checked against GitHub after the calls)

2388 (Astra review delivered, PR 2399), 2414 (Muse review delivered, PR 2420), 2329 and 2443 (Neon reviews delivered and
folded in), 2418 (decided by R487; record in PR 2421), 2365 (research delivered, PR 2371), 2415 (the paint pilots were
picked by Ryan; the sky banding check rides 1502), 1664 (local tools trial, overtaken by the T3 and Codex lane setup).
