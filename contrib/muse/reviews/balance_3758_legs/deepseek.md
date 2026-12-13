# DeepSeek leg, issue 3760 (DeepThink ON, Search OFF, verified before submit and after generation; prompt pasted as .txt chip then converted with "Paste original" to plain text before submitting)

Verdict first: This is a broadly healthy direction for a first full playtest, but it is not yet trustworthy enough to fine-tune off the small cells. The aggregate shape is close: Standard 56.7% is at the top of your 48-58% band, Veteran 30.0% is inside 22-32%, and about 70% of losses now sit in Sectors 2-3 with Sector 1 around 30% of losses. That is the modern roguelite shape: early sector teaches and filters, mid/late sectors and boss do the killing. The problems are the final boss's high-hull wins and the tiny faction/admiral samples, not the overall curve.

1. Is 56.7% Standard / 30.0% Veteran with ~70% of losses in S2-3 a good shape?

Yes, for a first full playtest. Sector 1 is no longer the graveyard: Standard S1 losses are 16 of 52 losses (~31%), Veteran 25 of 84 (~30%), well under the "at most ~45%" target. Standard is at the upper edge of target, so it may still be a touch easy on a fresh profile, but it is not off-band. Veteran at 30% is squarely in band and plausible for zero meta progression.

Comparable games generally want the first sector/act to teach and filter, not to be the main wall. FTL, Slay the Spire, Monster Train, and Hades all have early deaths, especially on fresh profiles, but most run deaths tend to land in the middle/late game or at the final challenge. Into the Breach is more tactical-mission than campaign, so it is a weaker comparison. Your 70% S2+S3 loss share reads modern. The caveat: 240 campaigns with 11-13 bot concessions and 3-4 timeouts is not clean enough to chase one or two percentage points.

2. Final boss: 68.3% carry wins but winners at ~72% hull.

The win rate is inside the 65-85% carry target, but the winners' hull is outside the 40-60% hope. Since that band was set before the change, do not move the goalposts: the boss still lacks attrition for strong fleets. A high-hull win is acceptable only if carry trials are deliberately "already-filtered strong fleets"; your own target says that is not enough. The all-trial mean of 49.5% versus winners at 71.9% says the fight is polarized: either the fleet cruises or it gets blown out. More raw boss damage would likely worsen that binary. The boss needs more consistent pressure/attrition - phases, telegraphed chip, escalation, targeting that punishes weak comps - not just a bigger alpha strike.

The Chorus split is not "Chorus is weak." Chorus is best on Veteran full campaigns (45%) and strong on Standard (60%), but only 3/10 in boss carry trials, with winners at 76.2% hull and an all-trial mean of 22.9%. That is a matchup/representation problem: either the carried Chorus fleets are not representative of campaign Chorus fleets, or the boss punishes the Chorus archetype in a binary way. Treat it as a boss-matchup diagnostic, not a reason to buff or nerf Chorus broadly.

3. Faction spread and admiral swings: what to feel now, what to wait on?

Feel now in your own playtest: Mending and Khepra. Mending going 30% to 80% with a second drone and zero Sector 1 losses in that tiny cell is exactly the kind of power spike a designer should feel qualitatively. Khepra going 70% to 30% after a fleet change and hull bonus cut is exactly the kind of identity loss to feel. Also feel whether Sector 1 has become too tutorial-easy on Veteran, and feel the Chorus boss matchup.

Wait for a larger sim: the ~25-point faction spread and most exact admiral rates. Twenty campaigns per faction per difficulty and roughly ten per admiral cannot support precise conclusions; Mending 8/10 versus 3/10 and Khepra 7/10 versus 3/10 are directional smells, not balance verdicts. Do not retune Maren/Mott/Mirelle/Thale/Kassar off those cells yet.

4. Short playtest feel-list.

Sector 1: Is the first elite fair and telegraphed? Do starting fleets feel distinct? Does any admiral trivialize S1? Losses should be low but not zero; the player should learn something.

Sector 2: Does fleet growth matter? Are losses coming from bad composition/positioning rather than ambush spikes? Is the S1-to-S2 jump readable?

Sector 3: Is pre-boss attrition meaningful? Are losses from boss preparation or random spikes? Does a damaged fleet still have a path?

Final boss: Does the fight have attrition and phases, or just a big hit? Do wins end near 40-60% hull? Is Chorus either stomping or getting blown out? Are losses readable?

Does this curve read like a modern roguelite? Yes - early filter lighter, mid/late losses dominant, Veteran fresh-profile wins low. Single most important follow-up: run a larger seeded sim focused on final-boss carry trials and the outlier cells - Chorus, Mending, Khepra - before another broad number pass.
