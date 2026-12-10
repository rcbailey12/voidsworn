# Grok leg, issue 3428
# Model: Grok, Fast verified before and after. Ran on cloud (grok.com/chat)
# because the device browser was unavailable this session; recorded deviation.
# Chat: https://grok.com/c/79764345-138f-4cc4-b796-f94e665506c5

Groundwork brief: one big balance pass (no numbers changed)

Data limits are binding. 58 battles, heavy Sunward player-side skew (44/58), enemy-side samples of 1-28, and no progression/perk visibility in the battle set. All claims stay inside the supplied numbers or are flagged as inference. Standing baselines from paired-sim work (40.8% Veteran, 70.8% Standard) are used only for context.

1. Outliers ranked by evidence strength

Fewer than 10 clean outliers are supported. The battle set is too thin and skewed for confident ranking beyond the clearest signals. Ranked by indictment strength (sample size + magnitude + consistency with owner report):

Glasswrights (Ithar) as enemy - extreme underperformance
Player win rate 6/6 (100%). Owner report (7 Dec 2026): ~14 points under Standard baseline. Premium pricing (1.3x Frigate/Destroyer, most expensive non-Eclipse small hulls) coexists with total losses in the set. Evidence: moderate-strong (n=6 + owner claim held for this pass). Tension is the core outlier.

Eclipse as enemy - extreme overperformance
Player win rate 1/6 (17%). Highest price multipliers in the game (1.55-1.7x). Evidence: moderate (n=6, directionally consistent with "hardest opponent").

Glasswrights price-vs-performance inversion (system-level)
Highest non-Eclipse small-hull costs + 100% player win rate against them. Evidence: moderate (price table + battle outcomes).

Chorus cheap-hull identity vs mixed results
Cheapest small hulls (0.65x Frigate, 0.75x Destroyer) + player win rate 4/7 (57%). Evidence: weak-moderate (n=7).

Sunward player-side win rate in the recorded set
21/44 = 47.7%. Set mixes sectors/difficulties; standing baselines are 40.8% Veteran / 70.8% Standard. Evidence: moderate for the set itself, weak for absolute balance (skew + mixed conditions).

Hegemony / Corsair mid-pack (50% player win rates)
14/28 and 5/10. Evidence: weak for outlier status (they sit near the middle of the small sample).

Sample sparsity for non-Sunward player-side
Every other faction has 1-4 player-side battles. No usable player-side win rates. Evidence: structural (data gap).

Carrier price modifiers (Sunward 1.1x, Corsair 1.15x, Chorus 1.2x)
Present in the price table; no battle data isolates their effect. Evidence: none from sims.

The remaining candidates (specific hull lines, admiral/perk interactions, sector effects) cannot be ranked from this set. Measurement that would settle the rest: full fmatrix faction-vs-faction matrix at fixed difficulty with paired seeds, plus campaign-mode progression runs that report ability uses and wins per faction per sector.

2. Fix options (whole-faction, elite identity preserved)

Glasswrights (top priority)
Work output side first (stats, weapons, faction ability). Price moves last and only if output changes are insufficient.

Option A (preferred): Raise effective combat output of the existing elite chassis - weapon damage, accuracy, or defensive values, and/or strengthen the faction ability so that the premium hulls convert cost into battlefield presence. Keeps "expensive, few, high quality."
Option B: Improve the faction ability and/or unique systems so that the premium price buys a distinct tactical role rather than raw stats.
Option C: Modest price reduction on small hulls only (still leave them above baseline).

Pick: A. Output-first respects the elite constraint and the observed price-performance inversion. A price cut risks diluting the "premium small hulls" identity; if it is ever used it should be secondary and modest.

Eclipse

Option A (preferred): Reduce the magnitude of their strongest unique tools or defensive package so the premium price buys strong but not dominant performance.
Option B: Keep absolute power, raise further costs or introduce a clearer soft counter in the faction kit.
Option C: Targeted reduction on the largest hulls only (still whole-faction framing).

Pick: A. Matches the "hardest opponent" signal while preserving the premium identity.

Chorus

Option A: Slight upward adjustment to small-hull effectiveness or ability so the cheapest hulls remain the swarm option without underperforming.
Option B: Leave prices, tighten the faction ability ceiling.
Option C: Accept current mixed results until larger samples arrive.

Pick: C for now; n=7 is too thin for a forced change in the big pass.

No other faction has strong enough evidence for forced whole-faction changes in this pass. Hegemony remains the reference baseline.

3. Perks, captains, admirals

Battle data is blind to progression layers. Audit order:

Faction-linked perks and wing/mastery perks that scale with the outlier factions (Glasswrights, Eclipse). These can amplify or mask hull balance.
Admiral traits (24 admirals) - especially any that interact with range, evasion, or the pending rules change.
Captain perk pools and lineage skill trees last; they are more numerous and player-driven.

Required data (campaign sim already reports these): ability uses per battle, wins per faction per sector, and (ideally) which perks/admirals were active in the wins/losses. Without those, any perk-layer claim is pure inference.

4. Measurement plan (run order, powering, judgment)

All measurement uses the Godot balance simulator only. Older browser-rules sim is frozen and discarded.

Order

Land issue 3111 (range cost ~ -2% per hex beyond best range + torpedo evasion 1.5x). This changes every hit probability; nothing else is trustworthy until it is in.
Run the pending paired-seed job (issue 3164) as the method template.
Establish post-3111 baselines with paired seeds at the target difficulties.
Apply candidate whole-faction fixes one at a time (or in carefully chosen bundles if interactions are expected).
Re-measure with the same paired-seed method.

Mode and cell sizes

Primary: fmatrix (faction-vs-faction).
Secondary: campaign for progression and ability-use data; run for seeded single battles when isolating a specific interaction.
Powering for a 3-point gap: target >= 200-300 independent paired battles per relevant cell (faction pair x difficulty). At the observed variance, this gives reasonable detection power for a 3-point shift from the difficulty mean. Smaller cells (50-100) are diagnostic only.
Flag any faction >3 points from its difficulty mean after the fix.

Judgment rule
Every fix is judged by paired-seed comparison against its own pre-fix control (same seeds, same settings, both arms). Absolute win-rate targets are secondary to the delta from the post-3111 baseline and from the difficulty mean.

Relative cost (battles)

Post-3111 baseline matrix: ~1x (full faction matrix at 2 difficulties).
Each whole-faction fix iteration: +0.5-1x (re-run affected cells + controls).
Campaign layer audit: additional 0.5-1x depending on sector coverage.
Total for a clean pass with 2-3 candidate fixes: roughly 3-5x a single full baseline matrix.

5. Dependencies (strict order)

1. Issue 3111 run 2 must land (range cost + torpedo evasion change).
2. Issue 3164 paired-seed measurement job must be executed and the method confirmed.
3. Post-3111 baselines established with the paired-seed method.
4. Only then may fix candidates be applied and measured.
5. Campaign-mode ability-use and sector-win data required before any perk/admiral layer is touched.

Until steps 1-3 are complete, no balance number from the current set can be trusted for the pass.
