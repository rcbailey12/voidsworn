# Qwen leg, issue 3428
# Model: Qwen4-Max, selector verified before submit (selected from
# Qwen3.7-Plus) and header verified after. Sign-in completed by Ryan.
# The site presented TWO comparison responses to Part 2. Both are recorded
# in full below; NEITHER was selected.
# Chat: https://chat.qwen.ai/c/9ad31953-1675-4601-be1b-d5c835eb2dfd

=== RESPONSE 1 ===

Groundwork report: the big balance pass

Headline reframe. Ithar pay 1.3x on small hulls and lost every saved battle as the enemy. Eclipse pay 1.55-1.7x and won 5 of 6. Same price direction, opposite outcomes. Premium pricing is not the disease; the stat-per-credit compensation behind it is. That makes this an output-side pass with price as a secondary lever - which happens to align with the owner's Glasswrights constraint.

Answer to Q1 up front: the data supports 6 ranked outliers, not 10. Two have performance evidence, four are price-arithmetic only. Slots 7-10 are named as candidates with the measurement that settles each. Two of six factions (Hegemony, Corsair) have literally zero signal.

1. Outliers, ranked

First, what the samples can and cannot say

Wilson 95% intervals on the enemy-side column (player win rate vs faction):
Glasswrights - n=6 - Player WR 100% - 95% CI 61.0-100% - Does not exclude 70.8% Standard
Chorus - n=7 - 57.1% - 25.0-84.2% - No signal
Hegemony - n=28 - 50.0% - 32.6-67.4% - No signal
Corsair - n=10 - 50.0% - 23.7-76.3% - No signal
Eclipse - n=6 - 16.7% - 3.0-56.4% - Excludes Standard, not Veteran
Sunward - n=1 - 0% - Unusable

Three consequences that constrain the whole pass:
6/6 does not prove Ithar weak at Standard. P(6/6 | p=0.708) = 0.126. In enemy-win terms, 0/6 has an upper bound of 39.0% - above the 29.2% Standard expectation. The sim alone cannot exclude Ithar being average or better. The owner's -14 report is the load-bearing evidence. [derived]
Eclipse is difficulty-conditional. P(<=1/6 | p=0.708) ~ 0.0096 (significant); P(<=1/6 | p=0.408) ~ 0.221 (not). If those six battles are mostly Standard, Eclipse is a Standard-only outlier and must not be nerfed into Veteran. [derived]
Sunward's 47.7% is uninterpretable, not weak. A mix of ~10 Standard / 34 Veteran reproduces 47.7% exactly under the null of "Sunward sits on baseline" (40.8 + 30p = 47.7 -> p = 0.23). SE is 7.5 points; the CI [32.9, 62.5] spans both baselines. Do not indict Sunward. [derived]
The strongest pure-data result is a contrast, not a cell. Ithar 0/6 vs Eclipse 5/6 enemy wins, Fisher one-sided p = 7/924 ~ 0.0076. The gap between the two premium factions is significant even though neither cell is firmly pinned to a baseline. Confounded by unstratified difficulty and player-faction mix - but it is the best result available and it points at compensation, not price. [derived]
Critical confound: 44 of 58 battles are Sunward-player. The enemy-side column is largely Sunward's matchup chart, not faction strength. Ithar may be a bad matchup against carriers/dreadnoughts rather than globally weak. The full grid settles this and is the highest-value single measurement in the plan.

The six
#1 - Glasswrights faction underperformance (faction-level). Indicted by: owner report -14 pts vs Standard (Dec 7, held, not verified) plus 0/6 enemy wins. Evidence: moderate - two sources agree on sign; sim alone insufficient at Standard; magnitude rests entirely on the owner report. Direction ambiguity to resolve in one line: "14 under Standard" translates either to player-vs-Ithar ~ 84.8% (Ithar's own win rate 14 below the 29.2% enemy expectation) or to Ithar-as-player ~ 56.8%. I use the first, because it is the only reading consistent with 0/6. Sign unambiguous, magnitude convention needs chair confirmation.
#2 - Premium-compensation divergence (system-level). Indicted by: Ithar 1.3x small hulls -> 0/6; Eclipse 1.55-1.7x -> 5/6; Fisher p ~ 0.0076. Evidence: moderate-strong on the contrast, weak on mechanism. This is the finding that should shape the pass.
#3 - Eclipse enemy overperformance, Standard-conditional (faction-level). Indicted by 1/6 = 16.7% vs 70.8%, p ~ 0.0096. Evidence: weak-moderate, n=6, difficulty-conditional, not significant vs Veteran.
#4 - Chorus small-hull price ladder (price-level). Indicted by frigate 29.25 = 0.49x Hegemony; 12.5-15.0 frigates per capital-equivalent vs Ithar 2.9-3.2 - a 4.3x spread in the wide-vs-tall exchange rate. Evidence: arithmetic certain, power unmeasured (4/7 has no signal). Indicts design risk, not proven imbalance.
#5 - Eclipse top-end price (price-level). Indicted by 1181.5 = 3.81x Hegemony battleship; cruiser 750.75 exceeds every other faction's largest hull; premium steepens with class (3.10x -> 3.345x -> 3.575x -> 3.811x). Evidence: arithmetic certain, affordability unmeasured. Eclipse is taxed hardest on its own flagship class.
#6 - Sunward's untaxed cruiser inversion (price-level). Indicted by cruiser 140 with no multiplier - cheapest cruiser in the game, below Chorus's 185 - on a faction whose only multiplier touches carriers. Evidence: arithmetic certain, power unmeasured.

A negative finding worth recording
Ithar's price table is already identity-coherent and should not be "fixed." Its cruiser-to-largest step is 1.02-1.12x (410 or 451 vs 402.5), the tightest top step in the game, against Hegemony's 1.48x and Eclipse's 1.574x. Combined with 1.3x small hulls, the table already pushes hard toward few-big-hulls. This is arithmetic support for the owner's "output side first" instruction, not just compliance with it. [derived; robust to the missing carrier-class label]

Slots 7-10: candidates, not rankings
7 - Flat-per-hull buff scaling x cheap hulls - No loadout data in battle records - Static scaling-tag audit + campaign ability-uses normalized by hull count
8 - Eclipse affordability ceiling / dead flagship - No income curve supplied - Campaign: turn/sector of first affordable largest hull
9 - Slot / deployment / footprint cap - Existence unknown (Part 1 gap #5) - Table read; then fmatrix count-capped vs uncapped arms
10 - Progression layer (admirals, lineage) - Battle sim cannot see it - Campaign, sector-stratified

2. Fixes, whole-faction, with picks
Magnitudes are deliberately absent. Each fix is specified as a lever plus an outcome target, with the value solved by bisection on paired seeds. Naming a number now would be inventing data.

Glasswrights (#1) - output side first
A. Faction-wide output multiplier on hull stats. One clean scalar, cheapest to implement and to attribute. Blunt: raises mean power without touching what "elite" feels like, and lifts every hull equally regardless of composition.
B. Faction ability keyed to fleet concentration (my pick). A whole-faction output bonus computed at deployment from average credits-per-hull (or share of budget in the top two classes), not from live hull count. Rewards expensive few-hull fleets, pays nothing to swarms.
Why B: fixes the deficit on the output side; mechanically cannot be swarm-converted, so the identity constraint is enforced by the formula rather than by discipline; one lever, clean attribution; and it reinforces the ladder the price table already encodes.
Deliberate design note: keying on deployment-time composition rather than live count avoids a rubber-band effect where losing hulls increases the bonus. The live-count variant is a trap.
Risk to measure: interaction with flat-per-hull perks (candidate #7) - must be audited for double-dipping before confirmation.
C. Steepen, don't flatten, the ladder (price, identity-preserving). Raise small-hull multipliers, hold or lower top-end. This is the only price direction that strengthens elite identity. It is not a discount and should not be described as one.
What a price cut would do: lowering Ithar prices raises hulls-per-budget, moving frigates-per-capital from 2.9-3.2 toward Hegemony's 5.2 - mechanically converting elite into line. It also cheapens each loss, blunting "every hull matters," and breaks the one part of the table that currently works. Prices last, and only in direction C.

Eclipse (#3, #5)
A. Flatten the superlinear quality curve at cruiser/battleship (pick, contingent). Output-side, preserves premium prices and identity.
B. Raise prices further - reject for now. Worsens #5, and if enemy budgets are not price-bound it barely touches enemy strength. Only viable if the budget diagnostic shows enemy fleets are price-constrained.
C. Move top-end power into a conditional/attritional mechanic so the ceiling is situational rather than universal.
Pick A, gated on two checks: (i) the budget-coupling diagnostic, (ii) Eclipse measured at Veteran before anything ships. The 1/6 may be Standard-heavy; nerfing Veteran to fix Standard would be an own goal.

Chorus (#4) and Sunward (#6)
Recommendation: no change in this pass unless the grid flags them. Both are arithmetic oddities with zero performance evidence. Spending attribution budget on unconfirmed cells is the main way a one-shot pass becomes unreadable.
If flagged: Chorus - shallow the small-hull discount (single cleanest whole-faction lever, discount survives, identity survives); or faction-scoped diminishing returns past a hull count; or convert count-scaling buffs to budget-scaling for Chorus only. Sunward - extend the multiplier table to cruisers, or accept the inversion as deliberate carrier-escort enablement.
Primary lever for the pass: faction output side. Price secondary and only where identity-coherent. Buff-scaling stays out unless the audit finds one dominant offender - it touches the widest surface and would confound every faction comparison at once.

3. Layer audit order
Order by leverage x blast radius x observability. The first step is free.
Static scaling-tag audit (0 battles). Tag every entry across all layers as flat-per-hull, per-budget, per-fleet, or conditional. This is a table read and it is the highest-value hour in the pass: flat-per-hull entries are multiplied by Chorus's 12.5-15 vs Ithar's 2.9-3.2. Any hit jumps to the front of the queue.
Admirals (24). Enumerable by hand, large per-battle swing, and ability-uses-per-battle makes them directly observable. Best signal-to-effort of the sim-visible layers.
Perks (14) + wing/mastery perks. Small, fully enumerable.
Lineage skill trees. Persistent and compounding across sectors - sector-stratified wins is the correct instrument, and the only one that sees compounding.
Generated captains + perk pools. Combinatorial, cannot enumerate. Audit pool weights and rarity, and look for entries that only surface on cheap-hull factions. Needs generation logs.
Relics and boons. Last, unless step 0 flags them.
Data needed: per-battle loadout snapshot (perk IDs, captain IDs + perks, admiral ID + traits, tree nodes, wing/mastery, relics, boons); hull count and fleet credits per side; ability uses per battle (available); wins per faction per sector (available); sector/difficulty/seed; battles-per-run; and whether campaign randomizes or fixes loadouts - that determines whether attribution is possible at all.
One structural question for the chair: does fmatrix strip progression? If yes, that is good - fmatrix isolates the hull/price layer, campaign owns the progression layer, and the two must never be conflated in a single flag.

4. Sim plan, in run order
Godot sim only. The frozen browser sim measures nothing current and appears nowhere below.

Sizing, tied to the 3-point target
A 3-point flag is not a 3-point detection. At n=100 and p~0.7, SE = 4.1 pts - the owner's threshold sits inside noise and will flag constantly. To make 3 points ~ 2 SE you need SE ~ 1.5 pts: n = p(1-p)/SE^2 -> 919 at Standard, 1,074 at Veteran. Round to 1,100 per faction x difficulty marginal. [derived]
Unpaired is unaffordable. Two-proportion, alpha=0.05 two-sided, 80% power, delta=3 pts: ~3,710/arm at Standard, ~4,160/arm at Veteran -> 7,400-8,300 battles for one comparison. [derived]
Paired (McNemar) is the instrument. With discordance psi: ~434 pairs at psi=0.05, ~870 at psi=0.10, ~1,742 at psi=0.20, ~2,614 at psi=0.30. So ~1,700-2,000 battles vs ~8,000 - a 4-5x saving, and the reason a 3-point pass is possible at all. psi is unknown and must be piloted. [derived]
psi must be estimated per lever family. A stat fix leaves fleets identical and flips few seeds. A price fix changes what the budget buys, so the same seed yields a different fleet - pairing on seed is still correct, but psi will be much higher. Price-lever confirmations must be sized larger than stat-lever ones. This is the most commonly missed cost in a paired design.

Run order
0 - table reads - 0 battles - Part 1 gaps; scaling tags; cross-tab of the 58
1 - run - 40 - Determinism gate: same seed twice, expect identical. If not, pairing is invalid - stop
2 - run - 2,400 - Issue 3164, post-3111. 300-pair pilot -> psi; then ~900 pairs. Calibrates method + tool
3 - fmatrix - 14,400 - Baseline grid: 6x6 ordered x 200 x 2 difficulties. Mirrors included -> free side-bias and symmetry check
4 - campaign - see below - Progression baseline + affordability
5 - run - 6,000 - Screen 5 candidates x 300 pairs x 2 arms x 2 difficulties. Detects ~5 pts - discard wrong magnitudes only
6 - run - 8,000 - Confirm 2 picked fixes x 1,000 pairs x 2 x 2. Resolves 3 pts at psi~0.10
7 - run - 4,000 - Combined pass vs post-3111 control. Whole-faction fixes interact; single-fix confirmation does not predict the combination
8 - fmatrix - 14,400 - Post-pass grid: re-establish difficulty means, verify no collateral faction moved >3 pts
Battles-mode subtotal ~ 49,240 - roughly 850x the existing 58-battle evidence base. That ratio is the honest measure of how thin the current ground is.
Grid resolution, stated plainly: 200/cell gives SE ~ 3.2 pts per matchup, so matchup-level gaps below ~9 pts are invisible by design. The marginal is the flag unit (n=1,200/faction/difficulty -> SE 1.31 pts at Standard, 1.42 at Veteran -> 3 pts = 2.1-2.3 SE). This matches the owner's flag rule; it deliberately buys marginal precision over matchup precision.
Campaign is not a 3-point instrument. At 200 campaigns, win-rate SE = 3.5 pts; a 3-point flag needs ~1,100 campaigns per faction per sector. Use campaign for ability-use rates, affordability timing, and effects >=8 pts (n~150-200 gives 2 SE ~ 8 pts). Also: battles within a run share loadouts, so inflate by design effect 1+(m-1)rho - at m=20, rho=0.1 that is 2.9x. Effective n, not raw battle count, governs precision.
Campaign cost, parameterized. Audit tier: 3 factions (Ithar, Eclipse, Hegemony control) x 2 sectors x 60 campaigns = 360. Win-flag tier extends to 150/cell = 900, triggered only on suspicion. Post-pass repeat 900. Total ~2,160 campaigns x B_run. B_run and sector count are not in the data - read them from the saved records. At an illustrative B_run=20 that is ~43,200 battles, i.e. campaign can dominate the entire pass. Hence the small audit tier and the trigger rule. [B_run=20 is illustration only, not a data claim]
Judging each fix: paired seeds against its own post-3111 control, same settings both arms, paired-trials tool. Ship criterion: the target faction's marginal moves to within 3 points of its difficulty mean and no other faction's marginal moves more than 3 points. Multiplicity: Holm or BH across the 6 factions within each difficulty (12 tests total). Define the difficulty mean explicitly - unweighted fmatrix marginal for balance, campaign-weighted reported separately for player experience. They differ; the chair should pick the flag basis.

5. Dependencies, in order
Land issue 3111 run 2 (~-2%/hex beyond best range; torpedo evasion 1.5x). Changes every hit probability. Two semantics questions: is -2% additive or multiplicative, and relative percent or percentage points; and 1.5x of what base. Also: these changes are faction-selective in unknown directions - range falloff penalizes brawlers and rewards kiters, torpedo evasion punishes torpedo-reliant hulls. Which factions those are is not in the supplied data. Need per-faction weapon/range/torpedo tags. 3111 may itself cause or cure the Ithar deficit; re-measure Ithar after it lands, before designing any Ithar fix.
Answer the Part 1 table gaps. Multiplier stacking on listed bases; carrier base costs and per-entry class labels; variant/boss pricing and a player-accessible flag; whether price feeds scrap/repair/reinforcement/upkeep; slot/deployment/footprint caps; rounding rule (29.25 / 140.25 / 309.75 / 750.75 are sub-integer).
Cross-tab the 58 saved battles by player faction x enemy faction x difficulty x sector. Cheap, and it decides whether any enemy-side signal survives stratification. With 44/58 Sunward-player, all six Ithar battles could be Sunward - currently unexcludable.
Determinism gate (40 battles). Pairing is meaningless without it.
Run issue 3164 on the post-3111 baseline. One decision for the chair: 3164 was defined for an earlier hit-odds change, pre-3111. Re-running it post-3111 calibrates the method we will actually use, but makes its effect estimate conditional on 3111. I recommend post-3111. Note that 3111 and 3164 both touch hit probability and cannot be attributed separately unless sequenced or run as a 2x2 - the interaction is otherwise unmeasured.
Re-establish the baselines. 40.8% / 70.8%, all 58 battles, and the owner's Dec 7 -14 report are pre-3111. None can serve as a post-fix control. The 3-point flag is relative to a difficulty mean that must itself be re-measured, or every faction flags spuriously.
Re-verify the -14 report post-3111 and resolve its direction convention. It is currently the sole magnitude source for the top-ranked outlier.
Budget-coupling diagnostic. Are enemy fleets price-bound? Run equal-budget vs equal-count arms. This decides whether Eclipse option B is viable and whether the price table is surfacing as a difficulty outlier rather than a player-power one.
Baseline grid -> campaign baseline -> layer audits -> screen -> confirm -> combined validation -> post-pass grid.
Bottom line for the owner: the pass is an output-side compensation pass, Ithar's prices should be left alone or steepened, Eclipse cannot be touched until it is measured at Veteran, and Chorus and Sunward should not be spent on without grid evidence. Nothing here is shippable until 3111 lands and the baselines are re-derived - the current numbers, including the -14, are on a rules set that is about to stop existing.

=== RESPONSE 2 ===

Groundwork report: the big balance pass

Evidence convention: unmarked numbers are chair-given. D = derived arithmetic on given numbers. I = inference, flagged as such. H = owner claim held for this pass. Part 1's semantics questions (multiplier stacking, carrier bases, caps, scrap basis, rounding) were not answered in Part 2, so all effective prices remain conditional on multipliers stacking on the listed bases.
Headline verdict: the data honestly supports six ranked outliers - three balance signals (two faction-level, one system-level) and three price-geometry outliers with no power confirmation yet. It does not support ten. Four further candidates are listed with the exact measurement that settles each. Everything is gated on issue 3111 run 2 landing first.

Q1 - Outlier ranking
Tier 1: balance signals (supported, with caveats)
1 - Glasswrights underperform in both roles (faction) - 0/6 as enemy (player 6/6); H: -14 pts at Standard -> implied ~56.8% vs 70.8%; pays 1.3x smalls, frigate 143 = 2.38x hegemony, destroyer 266.5 > hegemony cruiser 210 (D) - Moderate. Direction triangulated across two roles and two sources, but each leg is thin: n=6, and the -14 is unverified in the saved set (only 1-4 Ithar player battles). The two legs are different metrics (player-side run WR vs enemy-side threat), not replication.
2 - Eclipse is the strongest enemy despite the highest prices (faction) - Player WR 1/6 = 16.7%; Wilson 95% ~ 3-56% (D) - excludes the Standard baseline, includes Veteran. Prices 3.10-3.81x hegemony (D) - Weak-moderate. n=6; sector/difficulty mix unknown. Eclipse appearing in late sectors is plausible (I) and would explain part of this without any faction imbalance.
3 - Price-to-threat inversion (system) - Ithar at 1.3x smalls -> 0/6; Eclipse at 1.55-1.7x -> 1/6 player wins. Premium price does not predict enemy threat; the sign flips between the two premium factions - Moderate as a pattern, weak per faction. Shares evidence with #1/#2 - it is the mechanism they imply. If enemy budgets are credit-denominated, premium prices should shrink enemy fleets; Eclipse being hardest means either stats overdeliver, budgets ignore price, or sector confound. Unaudited.
Statistical honesty on the extremes (D): 6/6 player wins vs Glasswrights has Wilson 95% ~ 61-100% - the 70.8% baseline sits inside it. Under a Standard-baseline null, 6/6 occurs by chance with p ~ 0.126. Alone, the saved Glasswrights cell is not significant; it is the triangulation with the held -14 claim that earns rank #1. Chorus's 4/7 gives CI ~ 25-84% - uninformative. No enemy-side cell except Eclipse's excludes both baselines.
Tier 2: price-geometry outliers (arithmetic solid, power unconfirmed)
4 - Chorus wide-vs-tall exchange rate (price/system) - Frigate 29.25 = 0.49x hegemony; 12.5 frigates per capital-equivalent vs hegemony 5.2, Ithar 2.9 (D, ~4.3x spread). Buff surface (14 perks + captains + 24 admirals + trees + wing/mastery + relics/boons) likely contains per-hull scalers (I) - Geometry strong, power zero. Battle data is neutral (4/7). This is a structural risk, not a confirmed imbalance.
5 - Sunward cruiser at 140 (price) - Cheapest cruiser in the game: 24.3% below Chorus 185, 33.3% below hegemony 210 (D), with no multiplier on the class - on a faction whose only multiplier taxes carriers - Price fact strong, power unknown. May be a deliberate value pick, not a bug.
6 - Eclipse price ladder / cross-class inversions (price) - Cruiser 750.75 > every other faction's largest hull; destroyer 368 > hegemony battleship 310; battleship 1181.5 = 40.4 Chorus frigates; premium steepens 3.10x -> 3.81x with class (D) - Arithmetic strong; affordability implication is I. Whether a run can ever reach 1181.5 is unknown - income curve not provided.
Tier 3: candidates the data cannot rank (the missing four)
7 - Sunward player-side 47.7% (21/44) - Difficulty mix unknown. Expected wins under baselines = 17.95 + 0.30 x (#Standard) (D), so the WR gap is bounded [-23.1, +6.9] pts - breakeven at ~10 Standard / 34 Veteran. The bound spans zero; no sign is supportable - Re-tag the 44 saved battles by difficulty/sector. Zero new battles. First thing to settle, because it is free and the potential gap (-23) would be top-tier.
8 - Eclipse / Ithar player-side premium trap - 1-4 player battles each; the -14 Ithar claim is a run claim the battle set cannot verify - Campaign mode: WR per faction per sector, income curve, first-affordable-battle and purchase rate per class.
9 - Carrier class pricing - Carrier bases absent for all factions; Sunward's identity class has no computable effective price - Pull the 52-entry hull table with class labels, variant/boss flags, player-accessible flag.
10 - Progression layers (perks/captains/admirals/relics) - Battle data is blind to progression by construction - Campaign ability-use telemetry + static scaling audit (Q3).
Also noted, not ranked: Hegemony 14/28 and Corsair 5/10 sit at exactly 50% but are mix-confounded the same way; vs-Sunward n=1 is a coverage hole; non-Sunward player battles pool to 9/14 = 64.3% (D) across an unknown mix. The set is 75.9% Sunward player-side (D) - a measurement-coverage problem, not a faction finding.

Q2 - Fix options (whole-faction, options not decisions)
#1 Glasswrights - output side first, prices last
G1 - Uniform output scalar (pick). Raise per-hull output faction-wide (weapon damage or durability scalar). One number, preserves the internal hull hierarchy and the price identity, directly attacks "paying 2.38x, getting baseline output." Cheapest to measure paired.
G2 - Elite cadre faction ability. A per-hull effectiveness bonus that scales with fleet smallness or hull tier - rewards 4-6 elite hulls over 12 baseline hulls. Identity-rich, but a new mechanic is a wider blast radius and harder to attribute.
G3 - Weapon alpha/range rework. Fewer, harder hits at longer best-range. Note dependency: post-3111, the -2%/hex falloff makes long best ranges more valuable (I) - this option's value cannot be judged before 3111 lands.
Diagnostic before choosing: run Ithar at equal credits and equal hull count vs baseline. If the deficit vanishes at equal count, per-hull output is fine and the problem is price x budget; if it persists, G1/G3 is the right layer.
What a price move does to the identity: the 1.3x premium is the identity signal. Cutting it raises hull count per budget - more, cheaper hulls - which drifts toward the mid-tier/swarm-adjacent identity the owner forbids, and under credit-based enemy budgets it also enlarges enemy Ithar fleets, buffing the enemy side unintentionally. Raising prices deepens the deficit. Price is identity-load-bearing here; output is the free lever. Pick G1, G2 if G1 overshoots.
#2 Eclipse (enemy-strong) - audit before any stat cut
E1 - Faction-wide stat scalar down. Direct, but with prices frozen at 1.55-1.7x it makes player-side Eclipse a worse trap (see #6).
E2 - Make enemy budgets respect price (pick, conditional). If the audit shows price-blind (slot/count) budgets, credit-denominate them or apply a faction budget scalar. This makes the price table work as designed instead of fighting it with stats, and preserves identity.
E3 - Sector curve, not faction. If fmatrix at fixed difficulty shows Eclipse is not overdelivering, the saved-set strength was sector placement and the correct lever is the encounter budget curve.
Pick: E2 if the budget audit shows price-blind budgets; E1 only if fmatrix confirms overdelivery at equal budgets; E3 if the confound explains it. Do not cut stats before the audit - you would be nerfing the wrong layer.
#3 Price-to-threat inversion (system)
(a) Credit-denominate enemy budgets (pick if price-as-balance is the design intent) - root-cause fix, makes every faction's price identity bind on the enemy side.
(b) Keep count budgets, add per-faction budget scalars derived from a price index - compensating patch, leaves the underlying disconnect.
(c) Leave budgets; balance enemies via stats only - price becomes cosmetic for enemies.
This is a substrate change (Q5): it alters every faction's enemy difficulty, so if chosen it must land and be re-baselined before faction-level tuning is measured. Largest blast radius in the pass.
#4 Chorus geometry - prophylactic, not a confirmed nerf
(a) Convert per-hull-scaling buffs to per-fleet or diminishing returns (pick, conditional on audit). Surgical, preserves "cheapest small hulls" identity, removes the superlinear stacking risk.
(b) Fleet-slot / deployment cap or small-hull upkeep - caps the exchange rate without touching prices or perks.
(c) Raise Chorus small-hull multipliers - blunts the identity; last resort.
Current battle data (4/7, CI 25-84%) does not justify a Chorus nerf. Audit the buff surface first; change nothing unless campaign/fmatrix confirms.
#5 Sunward cruiser
(a) Add a Sunward cruiser multiplier (pick if confirmed) in line with the existing 1.05-1.15x band on other factions - expresses the value tier in the price table rather than hiding it in a base cost.
(b) Trim cruiser stats to the value tier - stat lever, same scope.
(c) No change - if it is a deliberate value pick enabling carrier escorts (I, Part 1 H3).
Measure first: fmatrix composition + campaign pick-rate/win-by-composition. Class-multiplier edits are read here as faction-level levers (they touch every hull of that class for the faction); if the owner reads "whole faction" stricter, substitute a faction-wide scalar.
#6 Eclipse ladder - the cross-outlier trap
#2 and #6 pull in opposite directions. A stat cut helps #2 and worsens player-side value; a price cut helps #6 and buffs enemy Eclipse under credit budgets. Eclipse cannot be fixed by one scalar without choosing which role is the target.
(a) Economy lever (pick for player-side): late-run income or flagship-affordability boons so 1181.5 is reachable without touching prices.
(b) Compress top-end multipliers - price cut, identity erosion, enemy-side side effect.
(c) Raise flagship output to justify 3.8x - conflicts directly with #2.
Pick (a) for player-side, E2 for enemy-side, stats and prices frozen as identity. Verify affordability in campaign before committing.

Q3 - Progression audit order
Battle data cannot see these layers; campaign mode is the only instrument. Audit by (prior probability of per-hull scaling) x (enumerability) x (blast radius):
Perks (14) - first. Smallest enumerable set, highest prior for the swarm interaction (I), and the campaign sim's ability uses per battle measures them directly. Need: effect definitions with scaling tags (flat / per-hull / per-fleet / % / conditional), stack and cap rules, pick rates, uses/battle, win delta by faction/sector/difficulty.
Admirals (24) - second. Fleet-wide traits, likely the largest single-source campaign variance; enumerable. Need: trait definitions, assignment rates, win-by-admiral stratified by faction/sector, co-occurrence with perks.
Generated captains - third. Combinatorial; audit distributionally, not exhaustively. Need: pool weights, roll distributions, perk-pool synergy tags, ability uses aggregated by scaling type.
Lineage / wing / mastery / relics / boons - fourth. Sector-gated and run-random; highest campaign sample cost. Need: unlock timing, pick rates, sector win deltas.
The decisive Chorus test: win rate vs hull count per battle, controlling faction and perk presence. Hull-count telemetry is not in the listed campaign reports - request it as an add. Whether per-hull scalers exist at all is I until the definitions are read.

Q4 - Measurement plan (Godot sim only; browser sim excluded)
Sizing math (D, design choices alpha=0.05 two-sided, 80% power): detecting a 3-pt gap at p~0.7 with independent arms needs ~3,700 battles/arm. Paired seeds (McNemar) need ~450 / 900 / 1,750 pairs at outcome discordance of 5% / 10% / 20% - i.e., 900-3,500 battles. Discordance is unknown; measure it in the 3164 pilot and size confirmation from it. Pairing is what makes a 3-pt pass affordable. Screening: fmatrix at 200/cell pools to 1,000 battles per faction-difficulty mean -> SE ~ 1.4-1.6 pts -> a 3-pt flag ~ 2 SE. Flags are a queue for confirmation, not a nerf decision; across 12 cells expect ~0.5 false flags, absorbed by the confirmation stage.
Stage A. 3164 paired job - run - ~200 pilot pairs, then sized confirmation (<=~1,750 pairs) - Runs after 3111 so both arms share it; validates the method and yields the discordance estimate for the whole pass. ~1,000-4,500 battles
Stage B. Baseline rebuild - fmatrix - 30 ordered cells x 2 difficulties x 200 = 12,000 - Post-3111 difficulty means replace 40.8/70.8 for flagging (I: those baselines predate 3111 - confirm). Fixed settings remove the sector confound from #1/#2. Mirrors calibrate side advantage. Halve if the tool runs 15 unordered pairs
Stage C. Targeted confirmation + diagnostics - run (paired) - 2-4 flagged cells x 900-3,500; Ithar equal-credit vs equal-count diagnostic ~1,000 - Confirms flags at 3-pt resolution; separates stat-power from budget mechanics for Ithar/Eclipse. ~3,000-15,000
Stage D. Campaign baseline - campaign - 6 factions x 2 difficulties x (1,000/B) runs ~ 12,000 battle-equivalents at B=10 (I: B unknown, read from records) - Verifies the held -14, affordability timing (#6), ability-use telemetry (Q3). Sector drill-down x3 for flagged factions only. Battles within a run are correlated - treat run as the unit or inflate n by design effect
Stage E. Fix judging - run / fmatrix (paired) - Faction-local: 900-3,500 each. System lever: full matrix both arms ~ 24,000 - Each fix vs its own control (post-3111, post-substrate main), same seeds/settings, paired-trials tool. Pass = target clears the 3-pt flag in the intended direction AND no other faction newly flagged AND identity guardrails hold (Ithar: hulls/fleet and credit-weighted mean hull price unchanged; Chorus: hull-count distribution; Eclipse: affordability timing). One primary lever per faction; bundles tested as separate arms
Stage F. Final stack validation - fmatrix + campaign - ~12,000 + ~4,000 spot - Whole pass vs pre-pass control; no faction >3 pts from its difficulty mean. Control arms reusable across stages when seeds/settings match - counts assume reuse
Ordering rule: substrate changes (hit rules, budget mechanics, buff scaling) land and re-baseline before faction tuning is measured - otherwise faction numbers are measured against a moving floor. If no substrate lever is chosen, the second baseline grid is skipped.
Total ~ 45,000-85,000 battles, dominated by whether a system lever is chosen. Free win first: re-tag the 58 saved battles (settles #7 at zero battle cost).

Q5 - Dependencies, in order
Issue 3111 run 2 lands (-2%/hex range cost, torpedo evasion 1.5x). Alters every hit probability; nothing is measured before it.
Issue 3164 paired-seed job runs, post-3111, both arms sharing it. Validates the method, quantifies the earlier hit-odds change, and produces the discordance pilot.
Difficulty baselines re-measured (Stage B). The 3-pt flag is relative to post-3111 means, not the standing 40.8/70.8.
Data pulls - parallel with 1-3, complete before ranking is finalized: multiplier-stacking confirmation; 52-entry hull table with class labels, carrier bases, variant/boss and accessibility flags; scrap/repair/reinforcement cost basis; fleet-slot/board caps; rounding rule; enemy budget denomination audit; sector/difficulty tags on the 58 saved battles; campaign battles-per-run B and income curve; perk/admiral scaling definitions.
Any substrate-level fix chosen in the pass (budget mechanic, buff scaling) lands and re-baselines before faction-level tuning is trusted.
Faction fixes measured paired -> final stack validation.
Bottom line for the owner: Glasswrights is the one actionable buff and it is an output-side fix; Eclipse is the one actionable nerf candidate but it is gated on a budget audit and entangled with its own player-side affordability; Chorus and Sunward cruiser are geometry flags, not confirmed imbalances; and the single most valuable next action costs zero battles - re-stratify the 44 Sunward records and pull the hull/budget definitions.
