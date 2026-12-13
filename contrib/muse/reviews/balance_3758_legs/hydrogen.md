# Hydrogen leg, issue 3760 (Flash seat, run on Gemini 4 Hydrogen per Ryan's Nov 29 substitution ruling and Dec 7 Hydrogen-only ruling; picker verified "Hydrogen" before submit and after generation; signed in to the owner's account, no number-match step)

Verdict: Ship to playtest. Both difficulty win rates landed inside the target bands (56.7% Standard, 30.0% Veteran), the Sector 1 death trap is fixed (S2+S3 now hold ~70% of losses), and the sample sizes on sub-slices are too noisy to tune further without human hands on the build.

1. Run Shape and Loss Distribution vs. Comparable Roguelites

Yes, this is a strong playtest shape. Moving ~70% of losses into Sectors 2 and 3 fixes the worst failure mode in tactical roguelites: dying in the opening tutorial zone before your build comes online.

Comparable benchmarks (fresh profile / zero meta-progression):

FTL (Easy / Normal): Skilled players hit ~50-65% on Easy and ~25-40% on Normal; fresh-profile runs lose heavily in Sector 1-2 until players learn boarding/shield timing, after which deaths cluster in Sectors 5-7 and the Flagship.

Slay the Spire (Ascension 0 vs. A10-15): A0 sits around ~50-65% for competent play, dropping to ~25-35% in mid-Ascension. Act 1 elites kill greedy paths, while Act 2 hallways/bosses and Act 3 scaling account for the majority of losses once a player understands basic pathing.

Into the Breach (Normal / Hard): Roughly ~55-70% on Normal and ~30-45% on Hard. Deaths cluster on Island 3-4 and the Volcanic Hive when grid damage compounds.

Monster Train / Hades (low vs. moderate Heat/Covenant): Fresh/low-modifier runs typically sit near ~50-65%, while mid-tier challenge modes sit near ~25-35%, with ~65-75% of deaths occurring in the back two-thirds of a run.

The takeaway: Your Standard (56.7%) and Veteran (30.0%) rates sit squarely in the modern sweet spot for a zero-meta profile, and a 30% / 35% / 35% (or ~30% S1 / ~70% S2+S3) loss split gives players enough early wins to feel momentum while keeping the late game lethal.

2. Final Boss Bite and the Chorus Split

Hold the boss where it is for playtest; do not buff it yet.

Why ~72% winning hull is acceptable here: Carry trials take fleets that already survived the Sector 3 gauntlet. In fleet-tactics games, combat is snowbally - once you break an enemy's focus-fire threshold or clear its damage dealers, your remaining ships take minimal scratch damage. That creates a bimodal outcome: either your fleet has the DPS/mitigation to crack the boss cleanly (~70% hull left) or it falls behind the damage race and collapses. Raising boss damage further just to force 45% hull wins risks turning narrow victories into sudden wipes.

Reading the Chorus split: Look at the two numbers together: 3 of 10 carry wins, 76.2% hull on wins, 22.9% mean hull across all 10 trials, yet 45% Veteran full-campaign wins. That points to a matchup or mechanic gate, not raw weakness:

Either Chorus relies on a specific scaling engine (like attrition, sustain, or snowballing summons/buffs) that stomps standard encounters when drafted well, while poorly rolled carry snapshots get hard-countered by the boss's 1.22x damage spike, or the AI pilot handles Chorus's specialty mechanics well in normal skirmishes but misplays the boss's target priority.

Check those 7 Chorus boss replays before touching numbers.

3. What to Feel For vs. What to Defer to Larger Sims

With 20 runs per faction cell (1 run = 5%) and 10 runs per admiral (1 run = 10%), single-seed variance and the ~15 bot concessions/timeouts easily swing numbers by 15-25 points.

Feel for in your own playtest (mechanics & feel):

Mending's second drone: Zero Sector 1 losses in 10 runs suggests the extra body may trivialize early enemy focus-fire. Notice whether Sector 1 feels completely risk-free with Mending.

Khepra's hull drop (20% to 12%) + fleet swap: Feel whether Khepra lost its frontline identity and now folds in Sector 2 before its fleet scales.

Glasswright Sliver (48 HP / 18 shields) & Eclipse Flare (82 HP): Feel whether Slivers actually survive an opening volley now, and whether Eclipse's 9 Veteran Sector 1 losses come from Flares getting popped too fast before closing distance.

Torpedo evasion (1.5): Confirm torpedoes still feel worth firing against evasive hulls rather than whiffing into irrelevance.

Wait for a larger sim (statistical tuning):

The ~25-point faction spread: At n=20, a 45% vs. 70% gap is just 5 runs apart - well within sampling noise.

Mid-pack admiral deltas (Thale, Kassar, Maren, Mott, Mirelle): One or two seeds account for the entire 10-20 point movement.

Glasswrights' boss timeout: One timed-out run cost 10 points in the boss trial; fix the bot stall/timeout before trusting Glasswrights' 80% vs. 90% boss rate.

4. Playtest Feel Checklist by Phase

Sector 1: Does a sloppy turn or greedy elite still punish you with hull damage, or can you sleepwalk through fights at full health?

Sector 2: Do you feel forced to spend resources on repairs and upgrades here, and does your draft have to pivot from "surviving" to "solving armor/shields/range"?

Sector 3: Are regular nodes tense enough that you enter the boss gate slightly bruised rather than cruising in at 100% resources?

Final Boss: When you win, did you have to actively manage positioning, cooldowns, and focus fire to avoid losing ships - or did your fleet stat-check the fight on autopilot?

Does this curve read like a modern roguelite? Yes.

Single most important follow-up: Inspect the 7 Chorus Veteran boss-trial losses (and resolve the bot concessions/timeouts) to see if Chorus is hitting a hard mechanical counter on the boss or just suffering from AI piloting/sample noise.
