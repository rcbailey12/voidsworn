# Qwen leg, issue 3760 (Qwen4-Max; selector verified Qwen4-Max before submit, chat header verified after generation; signed in with the owner's Google account, Ryan completed the Google step himself by takeover; single response, no comparison)

Overall verdict: the re-slope worked. The run curve is now the right shape; the climax isn't finished yet. Ship the curve, keep working on the boss.

1. Is 56.7% / 30.0% with ~70% of losses in Sectors 2-3 a good shape?

Yes - good shape for a first full playtest. Two corrections to how you're reading it: you're at the top of both bands, not the middle, and "70% in S2-3" is less back-loaded than it sounds.

Both numbers are inside the bands but within ~2 points of the ceiling. At 120 runs per difficulty, the 95% window is roughly ±9 points, so you can't actually distinguish "in band" from "above band." Your artifacts (11-13 concessions, 3-4 timeouts, ~6% of campaigns) nearly all count as losses, so the true rates are probably a touch higher. Read this as "provisionally in band, probably slightly easy."

Veteran's level barely moved: matched seeds 31.7 → 30.0 is about two campaigns. You changed where Veteran kills, not how often. Standard moved 13 points. If you want Veteran mid-band, the pressure goes in S2/S3.

S2+S3 is two-thirds of the run, so a flat hazard gives 67%. Your ~70% is close to flat. The genuine late-lean is Standard (46% of losses in S3); Veteran is flat (30/33/37). That per-difference split is actually a nice outcome - Standard lets people see the endgame, Veteran taxes you throughout.

Being at the easy edge is the right error for a first full playtest: it gets fleets to the boss so you generate endgame data. Overshooting to 40% would starve the part you most need to observe.

S1 share (31%/30% vs ≤45% target) is comfortably met, and it's no longer a global problem - it's two factions. Sunward (7 of 20) and Eclipse (9 of 20) are 16 of the 25 Veteran S1 deaths. Eclipse barely improved (11→9) because the flare nerf ate the S1 softening. Fix those two; don't re-soften S1 globally.

Comparables - honest caveat first: those are human win rates, usually with meta progression and after learning. Yours are bots on a fresh profile. Compare shape, not level.

FTL: no reliable public win rate. Shape: beginners die early from under-upgrading; competent players die in the back half and to the flagship.

Slay the Spire: community-tracked rather than one official number. Act 1 elites filter newcomers, Act 2 is the classic run-killer for intermediate players, the Heart is the expert filter. Per-character spread at high ascension was famously wide (Watcher) and got patched - a 25-point faction spread is normal for this genre.

Into the Breach: near-perfect information, high competent-player win rates; losses come from grid attrition on islands 3-4 and the final mission. Almost never island 1.

Monster Train: base covenant is very winnable for experienced players; most losses are bosses, especially Seraph. Critically, it tells you which Seraph you'll face at run start.

Hades: a bad win-rate anchor (heavy meta progression, story-driven clears). Deaths cluster in Asphodel and Elysium, not the first rooms.

The common thread: early game survivable but formative, most deaths mid/late, a distinct final filter, and the boss's question telegraphed so the run can prepare. You now match the first three. The fourth is your gap.

2. Boss: 68.3% wins, winners at ~72% hull

68.3% is fine. 72% hull is not fine as a steady state - but the fix isn't more damage, and the selection effect is a partial excuse, not a full one.

The distribution is the problem, not the mean. Winners at 71.9% and an all-trial mean of 49.5% means your 19 losses end at essentially zero hull. There is no "lost narrowly" and no "won barely." It's walk-over or wipe. A good climax produces a lot of 15-35% wins, a ship sacrificed, a consumable burned.

Three things before you touch numbers:

Check the metric. Does hull% count destroyed ships as zero, or average survivors? If survivors-only, 72% may hide "lost half the fleet" and the boss is closer to fine than it looks.

Split S3 into pre-boss vs boss. Backing out from the carry rate, roughly 53 of 120 Veteran runs reach the boss and ~17 die there. That's a reasonable climax weight - but it's currently hidden inside "S3," which is the most important number in your game.

You only carried Veteran fleets. You have no direct measurement of the Standard boss fight, where most players will live.

On the selection effect: yes, carried fleets are survivors, so killing a third of survivors is real work. But your target band was written for that population, so "the run filtered them" explains the number, it doesn't discharge the target.

You raised damage 28% and scale 54%. Raw damage widens the gap between fleets that have an answer (shields, evasion, bodies) and fleets that don't; it creates no decisions for the ones that do. That's exactly what you got. Raise the floor of cost, lower the ceiling of burst: unavoidable-but-manageable chip damage, adds that must be cleared, a soft timer, something that taxes the current dominant answer (if winners turtle and repair, punish repair or force movement). On a hex grid, positional pressure is your best tool, not stat pressure. You have headroom for maybe 5-8 points more boss lethality - that lands both difficulties mid-band; 15 points would push Standard under the floor.

Chorus: don't nerf it. The arithmetic doesn't close. Chorus won 9 of 20 Veteran campaigns. At a 30% boss win rate it would need 30 boss arrivals - it only played 20 runs. So either the trial isn't reproducing Chorus's real boss fight (snapshot missing upgrades, repairs, position, initiative), or 3/10 is a downward fluke and its true rate is nearer 60% - which reconciles if Chorus reaches the boss ~15 times, making it your best crawler (consistent with S1 losses 10→2). Both are testable in an afternoon. The hull signature (winners 76%, every loss a wipe) says it's a threshold check on Chorus's core: either the combo sets up before the burst or it doesn't. Hand-play it and watch turns 1-2. If there's no window to act, that's an interaction problem, not a balance number.

3. What to feel by hand vs. what waits for the sim

Your faction dial reads in 5-point clicks and your admiral dial in 10-point clicks. Don't tune to one click. Two admiral moves are real; the faction spread is not yet a result.

Feel by hand (mechanism questions - safe at small n):

Mending. Trust this one. Five wins on ten runs plus a mechanism: S1 losses 7 of 10 → 0. A second permanent body compounds - screening, soaking torpedoes, free damage every fight. Does the drone ever die? Is it a decision or a free answer? At 80% on a fresh profile it becomes the default pick and flattens admiral choice.

Khepra. Four wins down, probably real, but you changed two things at once (fleet and hull bonus 20→12), so you can't attribute it. Restore one axis and re-test. By hand: is it losing to arithmetic (fragile) or tempo (no plan against S2 spikes)? Note you didn't compress the admiral spread - ~50 points before, ~50 after. You moved the outlier.

Chorus at the boss, and Eclipse/Sunward in S1 (above).

Wait for a bigger sim (rate questions):

The 25-point faction spread. At n=20, 45 vs 70 is ~1.6 standard errors - not a result across 15 comparisons. Calling a 15-point gap cleanly needs roughly 150-200 runs per cell. The signal that does survive: Sunward is bottom-two on both difficulties. Look there.

Thale +20, Kassar +10, Mirelle +10, Maren 0, Mott 0 - one or two wins. Ignore.

Glasswrights: a pure hull buff moved Standard down 25 and Veteran up 15. Opposite directions from a buff is a measurement or interaction question. Its carry rate also includes a timeout counted as a loss - probably 90%, not 80%.

Whether the difficulties are truly in band: resolve concessions/timeouts, report with and without, raise n.

Rule of thumb: at 20 runs ignore anything under ~20 points; at 10 runs ignore anything under ~30 unless a mechanism explains it. And anchor the bands with 5-10 humans doing 3 runs each - hex-tactics bots are often superhuman at focus fire and subhuman at long-term planning.

4. Playtest feel list

Sector 1 - Is there a fight I should decline, and a reason to? Does a sloppy S1 leave a mark I carry (hull debt, missed upgrade, wrong ship)? With Mending, is any of this still a decision?

Sector 2 - Is the step a new question or just bigger numbers? Can I name the decision that killed me? Is there a turn where I must choose between saving a ship and winning the fight?

Sector 3 - Do the pre-boss fights make me spend what I was saving for the boss? Do I arrive with a plan and a choice? Is the pressure compounding from earlier decisions, or a stat wall?

Boss - Does it ask a question my run could have prepared for, and did I see it coming? Did I have to move, sacrifice, or spend something - or did I sit still and win? When I win, what did it cost; when I lose, can I name the turn? With Chorus: is there a window before the burst?

Does this curve read like a modern roguelite? Yes. Early sector survivable, mid/late lethal, difficulty shaped rather than front-loaded, and the "S1 elite deadlier than the final boss" inversion is gone. The climax is the unfinished part: it's a gear check with walk-over-or-wipe outcomes, not yet a fight.

Single most important follow-up: make the boss cost hull rather than flip coins - and start by re-running the carry trial on true in-run boss snapshots (same fleet, hull, upgrades, position, boss state), because the Chorus arithmetic says your current trial isn't measuring the fight your campaigns actually play.
