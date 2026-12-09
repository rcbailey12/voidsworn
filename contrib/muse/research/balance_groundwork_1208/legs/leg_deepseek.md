# DeepSeek leg, issue 3428
# Model: DeepSeek, DeepThink ON / Search OFF verified before and after.
# Chat: https://chat.deepseek.com/a/chat/s/871a5740-9fb0-4c53-9223-38f7f1259637

# Big Balance Pass - Groundwork Report

Method note. Every number below is either taken directly from the brief or derived arithmetically from it (effective hull cost = base x class multiplier). Nothing is simulated. Evidence grades: Exact = data-table arithmetic; Moderate = n >= 10; Thin = n <= 10; Owner-corroborated = the Dec 7 claim. The saved set mixes difficulties, so no enemy-side win rate below can be read as a difficulty-adjusted rate; that confound is itself ranked as an outlier.

## 1. Ranked outliers

Effective hull costs (derived, Frigate/Destroyer/Cruiser/largest):
Hegemony 60 / 110 / 210 / 310
Sunward 50 / 90 / 140 / 401.5*
Corsair 64 / 140.25 / 309.75 / 494.5
Chorus 29.25 / 75 / 185 / 438
Ithar 143 / 266.5 / 402.5 / 451
Eclipse 186 / 368 / 750.75 / 1181.5
*Conditional: applies the 1.1x Carrier multiplier to the Dreadnought. The brief says "Carrier 1.1x only" and Sunward's largest is a Dreadnought; whether the multiplier reaches it is an inference, flag for the chair.

1. Eclipse - price-performance inversion, top end. The number: battleship 1,181.5 effective, 3.81x Hegemony's 310 and 2.94x Sunward's 401.5; frigate 186 (3.1x Hegemony), destroyer 368 (3.35x). Price ordering says Eclipse should be the weakest enemy (fewest hulls per budget). The point estimate says the opposite: player wins 1 of 6 (16.7%) vs Eclipse, the lowest in the set. Evidence: price Exact; performance Thin (n=6, 95% CI roughly 0.4-64%) but directionally consistent - price is not disciplining their per-cost power.

2. Glasswrights - elite premium, output shortfall. The number: 1.3x on frigate and destroyer gives 143 and 266.5, the most expensive non-Eclipse small hulls (2.38x and 2.42x Hegemony; 4.9x and 3.6x Chorus), yet 0 of 6 as enemy (100% player win) against a 70.8% Standard baseline, and the owner's held claim of ~14 points under Standard. Evidence: price Exact; performance Owner-corroborated + Thin (n=6). This is the best cross-source agreement in the brief and the clearest "output, not price" case.

3. Chorus - small-hull price floor. The number: frigate 29.25 (0.49x Hegemony, 0.20x Ithar), destroyer 75 (0.68x Hegemony, 0.28x Ithar). Two low multipliers (0.65/0.75) compounded on the lowest base costs (45/100). Enemy result 4 of 7 (57.1%) - player below the 70.8% Standard baseline, i.e., Chorus slightly over-performing as enemy, but n=7 and difficulty-mixed. Evidence: price Exact; performance Thin.

4. System-level - the price table's leverage is mis-scaled. The number: multiplier spread is 0.65-1.7 (2.62x) against a base-cost spread of 45-695 (15.44x). Faction price identity is therefore mostly carried by base costs, not by the per-class multipliers that are supposed to express it. Evidence: Exact arithmetic, effect on outcomes is inference. This is the reason fixes 3 and 5 can look small even when correctly aimed.

5. Corsair - internal price variance. The number: 0.8/0.85 discounts on the two cheapest-priced classes but base costs of 80/165/295/430 produce a carrier at 494.5 - the second-most-expensive carrier in the game, above Chorus's 438 and far above Hegemony's 310. Enemy result 5 of 10 (50%), Thin. Evidence: price Exact; identity inconsistency is the indictment, not the win rate.

6. Glasswrights - carrier is their discount item. The number: carrier multiplier 1.1x (451 effective) against 1.3x on small hulls, while the stated identity is elite small hulls. Either the carrier is the affordable anchor (intentional) or the table contradicts the identity. Evidence: Exact price, intent unknown - needs a design answer, not a sim.

7. Sunward - nominal baseline, cheap base hulls, no meaningful penalty. The number: only modifier is Carrier 1.1x; base hulls 50/90/140 are the cheapest or second-cheapest in every class among non-Chorus factions (frigate 50 vs Hegemony 60; cruiser 140 vs 210 = 0.67x). Player-side 21 of 44 (47.7%) sits inside the 40.8-70.8 baseline band, so it cannot be indicted: the difficulty mix is unknown. Evidence: price Exact, performance unusable as stated.

8. Eclipse - absolute top-end cost. The number: 1,181.5 is the single largest cost in the table, 2.7x the next-largest largest-hull (Chorus 438) and 3.8x the baseline. Separately listed because it is a ceiling problem (does any economy support this?) distinct from #1's efficiency problem. Evidence: Exact price, no economy data in the brief.

9. System-level - difficulty pooling invalidates the saved set. The number: the two standing baselines are 30 points apart (40.8 vs 70.8), ten times the 3-point flag threshold. Every enemy-side rate in the saved set pools sectors and difficulties, so none of them can be compared to a 3-point band. Evidence: Exact (definitional). This is why items 1, 2, 3, 5 carry "Thin."

10. Hull-entry coverage gap. The number: 52 hull entries vs 24 class slots (6 factions x 4 classes) - ~28 variant and boss entries are unexamined in this brief, and any of them could carry the Eclipse or Glasswrights result. Evidence: Exact count, contents unknown.

Honest count: the data strongly supports 4 items (1, 2, 4, 9), moderately supports 3 (3, 5, 6), and only weakly lists 7, 8, 10 as candidates. Three measurements would settle the weak half: a difficulty-stratified fmatrix baseline, a per-entry audit of the 52 hulls, and an economy/cost-binding check (see section 4).

## 2. Fixes (whole-faction, options, pick)

Outlier 1 - Eclipse. The premium is not costing them; either per-cost power is too high or price does not bind.
A. Output trim: reduce Eclipse large-hull efficiency (durability/damage per cost) on cruiser and battleship only, leaving frigate/destroyer identity intact.
B. Price escalation: push 1.65/1.7 to ~1.85/1.9. Enemy fleets are budget-built, so this shrinks enemy Eclipse fleets - but it likely makes Eclipse unplayable as a player faction on an already-extreme table.
C. Economy-side: make cost bind through a second constraint (upkeep/capacity) so premium hulls are limited by more than purchase price.
Pick: A. B is the wrong lever precisely because the table is already at 1.55-1.7 and the data says price is not disciplining them; C is a system change that invalidates every prior measurement and needs its own paired job. A is faction-scoped, identity-preserving, and directly targets the inversion. Confirm with section 4 before committing.

Outlier 2 - Glasswrights (output side first, per constraint).
A. Faction ability buff: raise the output/uptime of the Glasswrights ability so a smaller elite fleet punches up. Needs the ability entry from the chair before sizing.
B. Small-hull quality buff: raise weapon accuracy/damage or evasion on frigate and destroyer so 143 and 266.5 buy visibly more than Hegemony's 60 and 110.
C. Price cut: 1.3 to ~1.15 on small hulls.
Pick: A + B as one output-side package, no price move. C is the trap: cheaper Glasswrights field more hulls, which is the swarm conversion the owner forbade, and it does not fix quality-per-cost if the stats are the problem. A price move converts them from "elite" to "slightly expensive generic" - they would keep the premium label without the premium feel, and the 0-of-6 result would likely persist at 1.15x because the hulls themselves underdeliver. If A+B fail to move >=3 points in section 4, then revisit price as a deliberate identity decision, not as a balance patch.

Outlier 3 - Chorus.
A. Multiplier raise: 0.65 to 0.8, 0.75 to 0.9 (whole-faction, small classes only).
B. Base-cost raise on the 45/100 entries.
C. Output trim on Chorus small-hull efficiency.
Pick: A. It is faction-scoped and preserves swarm identity. Flag the risk from outlier 4: the multiplier is the weak lever (2.62x range vs 15.44x base spread), so if the paired screen shows <1.5 points, escalate to B within the same pass as a pre-declared second step - not a new series of nerfs. C erodes the one identity the owner did not restrict; hold it as a last resort.

Outlier 4 - price-table leverage.
A. Re-express prices as a single faction cost scalar on a re-anchored base table.
B. Widen multipliers to ~0.5-2.0 to match the base spread.
C. Leave the architecture; compensate with output-side fixes.
Pick: C for this pass. A and B change the meaning of every prior measurement and require their own paired job; doing them in the same pass as hull fixes makes attribution impossible. Record it as a design finding with a follow-up owner decision.

Outlier 5 - Corsair.
A. Smooth the carrier multiplier 1.15 to ~1.0 (494.5 to ~430).
B. Cut the 430 carrier base.
C. Buff Corsair large hulls to justify 494.5.
Pick: A. One class, whole-faction, keeps the small-hull discount that is their identity, and removes the "second-most-expensive carrier" anomaly. C doubles down on an already-inconsistent price signal.

Outlier 6 - Glasswrights carrier. Do not fix this pass; fold into the #2 audit and get a design ruling on whether the carrier is the affordable anchor.

Outliers 7, 8, 10 - no fix this pass. 7 and 10 are measurement gaps; 8 is the ceiling of #1 and moves with it. Outlier 9 is fixed by the measurement plan, not by numbers: every cell in section 4 must be difficulty-stratified and logged.

## 3. Perks, captains, admirals - audit order and data needed

Audit admirals first, then perks, then lineage/wing/mastery, then relics/boons.

Admirals (24 with traits) first. Traits are always-on and faction-agnostic, so a single overtuned trait contaminates every fmatrix cell and would be misread as a hull outlier. Smallest design surface, widest leverage. Data needed: per-battle log of active admiral + trait, pick rate, and win rate conditional on each trait with n per entry; plus the effect entries from the data tables.

Perks (14) second. Captains draw from perk pools, so perk frequency and stacking - not the perk list alone - is the likely multiplicative outlier. Data needed: perk acquisition frequency per run, stack depth, win rate by perk and by stack depth, from campaign mode.

Lineage/wing/mastery third. These compound across a run; only campaign mode can see them. Data needed: ability uses per battle (already reported), node pick rates, and wins per faction per sector stratified by tree.

Relics/boons last. Highest roguelite variance, hardest to attribute, least likely to explain a faction-wide inversion.

Hard requirement: fmatrix must run with admiral/perk loadouts frozen (fixed, logged loadout per arm) so hull and faction effects are isolated. If the admiral audit finds an outlier, fix it before the fmatrix baseline, or the baseline is measuring the trait.

## 4. Sim plan (run order, counts, judgment)

Sample-size math (state the assumptions). Paired binary outcomes, McNemar: n = (z + z)^2 x psi_d / delta^2, with alpha = 0.05 two-sided (1.96), 80% power (0.8416), sum^2 = 7.85, delta = 0.03.
psi_d = 0.10 -> ~872 pairs; psi_d = 0.15 -> ~1,308; psi_d = 0.20 -> ~1,744.
At n = 500, detectable delta ~ 4.9 points (screen); at n = 1,500, delta ~ 2.8 points (confirm).
Unpaired two-proportion at p = 0.5 would need ~4,360 per arm - this is why the paired design is mandatory.

Run order:
1. Land issue 3111 run 2 (range cost ~ -2%/hex beyond best range; torpedo evasion to 1.5x). It changes every hit probability; nothing measured before it is comparable.
2. Run issue 3164 (paired-seed job for the earlier hit-odds change). Its two outputs: the method, and the measured psi_d, which sets the counts above. If psi_d > 0.19, raise confirm cells to 1,800; if < 0.10, 900 is sufficient.
3. Baseline fmatrix, current main + 3111 + 3164, frozen loadouts. 6 factions x 5 opponents x 2 difficulties = 30 ordered cells x 1,500 = 90,000 paired battles. This replaces the confounded saved set and produces the difficulty-stratified means that the 3-point flag is measured against. Everything below judges against this baseline, not against the Dec 8 saved records.
4. Screen each fix (Standard difficulty only): target faction x 5 opponents x 500 = 2,500 battles per fix; detects ~5 points. Six candidate fixes -> 15,000.
5. Confirm moved cells (both difficulties): target faction x 5 opponents x 2 x 1,500 = 15,000 per fix; expect ~4 fixes to reach confirmation -> 60,000.
6. Campaign mode, after fmatrix: 400 campaigns per faction x sector cell, paired seeds. Be explicit: at p ~ 0.5, 400 campaigns gives SE ~ 2.5 points, so it cannot adjudicate a 3-point gap - it is for ability-use telemetry and coarse (>8-point) effects only. Per-cell cost is 400 campaigns; I do not have the sector count in this brief, so the total is expressed per cell. If one campaign ~ 10 battles in compute (an estimate, not data), that is ~4,000 battle-equivalents per cell.
7. run mode only for targeted re-tests of any single cell that lands within 1 point of the 3-point band, or where fmatrix and campaign disagree.

Rough total: ~90,000 (baseline) + ~15,000 (screen) + ~60,000 (confirm) + campaign cells (~4,000 battle-equivalents each) ~ 165,000+ battle-equivalents plus campaign cells. If that is too heavy, cut step 4 to the three largest-suspicion fixes and screen the rest at 300/cell.

Judgment rule per fix (paired seeds against its own control):
Pass: target cell moves >=3 points toward its difficulty mean, no other faction ends >3 points from its own mean, and no cell regresses >2 points.
Fail: <3-point move, or any collateral cell >3 points off mean.
Inconclusive: move in the 2-3 point band with CI crossing 3 - bump that cell to 3,000 pairs before deciding.
Use the paired-trials tool for all comparisons; report psi_d and CI per cell, never bare point estimates.

## 5. Dependencies, in order

1. Issue 3111 run 2 lands - range cost and torpedo evasion. Gates all hit-probability measurement.
2. Issue 3164 runs - sets the paired method and supplies psi_d, which fixes the counts in section 4. Gates sample-size commitment.
3. Admiral/perk audit + loadout freeze - gates the fmatrix baseline; otherwise the baseline measures progression, not hulls.
4. Difficulty-stratified fmatrix baseline replaces the saved set as the reference means. Gates any 3-point judgment.
5. Chair supplies pending entries - the Glasswrights faction ability entry (for fix 2A), the 52 hull entries including variants/bosses (outlier 10), and the sector list (for campaign cell count). These gate fix sizing, not run order, except the ability entry, which gates 2A.
6. Design ruling on Glasswrights carrier intent (outlier 6) before that item is touched.
7. Fix arms measured (section 4 steps 4-5), then campaign audit (step 6), then targeted run re-tests.
8. Owner decision on price-table architecture (outlier 4) is explicitly after this pass, as a separate job.

Do not use the frozen browser-rules sim at any point; it measures nothing current.
