# Hydrogen leg, issue 3428 (Flash seat)
# Model: Google Gemini Hydrogen, picker verified before and after.
# Chat: https://gemini.google.com/app/7819a39266724423

1. Ranked Balance Outliers

The current saved battle set (N=58) honestly supports 5 distinct outliers (faction-level, price-level, and system-level). Because non-Sunward player-side samples sit at n=1 to 4 and progression layers are absent from battle logs, fabricating a full 10-item ranking from noise would mislead the pass. The remaining 5 slots require a baseline fmatrix and campaign sweep across all six factions before they can be ranked.

Rank 1 - The Glasswrights (Ithar) - Faction & Economy. Indicting metric: 100% player win rate as opponent (6/6 losses) and -14.0 percentage points under Standard baseline (owner report, Dec 7). Evidence: Strong (Corroborated). Small sim sample (n=6), but directly corroborated by the owner's standing benchmark against the 70.8% Standard baseline.

Rank 2 - Glasswrights Small-Hull Price-to-Performance Gap - Price-Level. Indicting metric: 143 effective Frigate cost (110 base x 1.3x) and 266.5 effective Destroyer cost (205 x 1.3x) vs. 0% AI hold rate. Evidence: Moderate-Strong (Structural + Sim). Deterministic table math shows Ithar pays 2.38x Hegemony's effective Frigate cost (143 vs. 60) and 2.42x Destroyer cost (266.5 vs. 110) without delivering commensurate combat value.

Rank 3 - Eclipse (Deathless) AI Encounter Spike - Faction-Level. Indicting metric: 17% player win rate as opponent (1/6) - a 33-point drop below the 50% Hegemony/Corsair parity line. Evidence: Weak-Moderate (Directional). Small sample (n=6), though directionally consistent with Eclipse's 1.55x-1.7x price multipliers concentrating high-stat hulls in fixed-budget encounters.

Rank 4 - Sunward Crusade (Voidsworn) Heavy-Hull Cost Compression - Price-Level. Indicting metric: 50 / 90 / 140 base costs (Frigate/Destroyer/Cruiser) with 1.0x multiplier - Cruiser costs 33% less than Hegemony (140 vs. 210) before jumping 2.6x to Dreadnought (365). Evidence: Moderate (Table Anomaly, Unisolated in Sim). Player Sunward sits at 47.7% (21/44) across mixed difficulties, so total win rate is inconclusive, but the Cruiser pricing cliff creates an artificial mid-game power spike.

Rank 5 - Simulation Coverage & Opposing-Mirror Blind Spot - System-Level. Indicting metric: 75.9% of saved battles (44/58) are player-Sunward; non-Sunward player data is n=1-4, and AI-Sunward is n=1. Evidence: Strong (Measurement Artifact). Any current cross-faction balance read is structurally blind to 5 of 6 player factions and AI Sunward behavior.

What settles the remaining 5 slots:
- Player-side faction disparity (non-Sunward): A seeded campaign run across all 6 factions at Standard and Veteran to expose whether Chorus (0.65x Frigate) or Corsair (0.8x Frigate) snowball in player hands.
- Torpedo/evasion interaction skew: Post-Issue 3111 fmatrix data to see if fast/small hulls (Chorus, Corsair) over-perform once torpedo evasion rises to 1.5x.
- Late-sector scaling vs. early-sector attrition: Per-sector win rates from campaign to separate early-game hull-cost advantages from late-game Dreadnought/Battleship or perk scaling.

2. Whole-Faction Fix Options

Outlier 1 & 2: The Glasswrights (Ithar) - Underperforming Elite Small/Medium Hulls
Constraint check: Output side first; preserve expensive, low-count elite identity; whole-faction scope.

Option A (Recommended): Faction-wide combat output & survivability buff (Accuracy/Crit + Shield/Armor scaling).
Mechanism: Increase Glasswrights' faction-wide offensive precision (e.g., +10-15% base hit/crit multiplier or bypass against standard armor) and boost defensive mitigation (e.g., +15-20% shield capacity or regen across all Ithar hulls) so each individual hull trades at ~2.2x-2.5x the efficiency of a baseline Meridian hull.
Why it wins: Directly solves the combat deficit while reinforcing the "glass/masterwork precision" fantasy. High-cost hulls stay alive long enough to deal disproportionate damage, justifying a 143-cost Frigate without increasing fleet headcount.

Option B: Faction-ability tempo shift (First-strike / action-economy advantage).
Mechanism: Grant Glasswright fleets a faction-wide opening-turn initiative, range, or cooldown advantage (synergizing with Issue 3111's range decay) so smaller Ithar formations cripple enemy hulls before return fire lands.
Trade-off: High variance; makes Ithar either untouchable alpha-strikers or helpless if an enemy survives the opening volley.

Option C: Base hull stat uplift + minor multiplier trim.
Mechanism: Raise base HP/weapon slots across Ithar hulls by ~15% while trimming Frigate/Destroyer multipliers from 1.3x to 1.2x.
Trade-off: Partially dilutes their pure-elite positioning.

Impact of a price move on Glasswright identity: Lowering Ithar's multipliers toward 1.0x-1.1x (or cutting base costs from 110/205 to 75/140) would allow Ithar fleets to field 30-45% more hulls per budget cap. That converts them from a low-count, high-precision elite faction into a standard mid-tier fleet, directly violating the owner's constraint against swarm conversion or identity change.

Outlier 3: Eclipse (Deathless) - Over-Tuned AI Encounter Difficulty
Note: Defer execution until Issue 3111 lands, as -2%/hex range decay and 1.5x torpedo evasion may naturally soften high-cost capital hulls.

Option A (Recommended): Encounter budget / AI fleet-cap weighting adjustment.
Mechanism: Keep Eclipse's 1.55x-1.7x hull multipliers and individual hull power intact, but enforce stricter AI fleet-budget caps or minimum hull-count floors in enemy encounter generation so AI Eclipse spawns fewer overlapping capital synergies.
Why it wins: Preserves Eclipse's apex-predator identity in player hands and one-on-one duels while pulling enemy win rates back from 17% toward the ~40.8%-50% band.

Option B: Faction-wide vulnerability window (Cooldown / heat / repair penalty).
Mechanism: Introduce a faction-wide sustain or reload penalty across Eclipse hulls so prolonged engagements reward focus-fire tactics.
Trade-off: Risks making Eclipse feel sluggish rather than overwhelmingly expensive and lethal.

Option C: Increase Eclipse hull multipliers further (1.7x-1.85x) without stat buffs.
Mechanism: Make Eclipse hulls even more expensive per point of budget, shrinking their spawned fleet size by 1 hull in mid-game encounters.
Trade-off: Can feel punishing on the player economy side if a single hull loss ruins a campaign run.

Outlier 4: Sunward Crusade (Voidsworn) - Cruiser Pricing Cliff

Option A (Recommended): Smooth the Cruiser-to-Dreadnought base cost curve.
Mechanism: Raise Sunward Cruiser base cost from 140 to ~175-185 and trim Dreadnought base cost from 365 to ~335 (keeping Carrier at 1.1x).
Why it wins: Eliminates the 140-to-365 cliff (currently a 2.61x jump, vs. 1.48x for Hegemony and 1.17x for Ithar) without altering Sunward's faction identity as a cheap-screen, heavy-capital faction.

Option B: Apply a 1.15x Cruiser class multiplier.
Mechanism: Leave base costs untouched and add a 1.15x Cruiser modifier alongside Carrier 1.1x (raising effective Cruiser cost from 140 to 161).
Trade-off: Cleaner in the multiplier table, though less smooth across the Dreadnought transition than Option A.

3. Progression Layer Audit Order

Because battle logs exclude progression modifiers, audit these layers in order of highest systematic exposure across runs:

Lineage Skill Trees & Mastery Perks (Audit First)
Why first: Every campaign run interacts with lineage trees and mastery perks deterministically, meaning a single over-tuned node systematically skews an entire faction's win rate across all runs.
Data needed: Campaign sim wins per faction per sector segmented by active lineage branch, plus ability uses per battle and win-rate delta when a mastery perk is unlocked vs. locked.

24 Admirals with Traits (Audit Second)
Why second: Admirals anchor starting fleets and shape whole-run economy/combat rules from Sector 1.
Data needed: wins per faction per sector grouped by starting Admiral ID, paired with ability uses per battle for active Admiral traits to catch dead traits (0 uses) or auto-win traits (>10 points above faction mean).

14 General Perks & Wing Perks (Audit Third)
Why third: Shared pools affect multiple factions, but class-specific wing perks can silently break Carrier-heavy factions (Sunward 1.1x, Corsair 1.15x, Chorus 1.2x).
Data needed: Pick rate vs. win rate per perk across campaign runs, cross-tabulated by faction and Carrier deployment count.

Generated Captain Perk Pools & Relics/Boons (Audit Fourth)
Why fourth: High RNG variance dilutes systemic bias unless a specific relic/boon triggers an infinite or uncapped scaling loop.
Data needed: Outlier-run inspection (runs finishing >20 points faster or with near-zero hull losses) logging equipped relics/boons and captain perk combinations.

4. Measurement Plan (Run Order & Sample Sizing)

Statistical Sample Sizing (Detecting a 3-Point Gap)
Using paired trials (paired-trials tool on identical seeds), variance drops substantially compared to independent runs because seed-level map/RNG noise cancels out.
For a two-proportion comparison near a 50%-70% baseline (sigma ~ 0.45-0.50), detecting a 3.0 percentage-point shift (Delta = 0.03) at 80% power (alpha = 0.05) requires:
Unpaired / raw baseline discovery: n ~ 1,800-2,200 battles per cell (standard error ~ 1.1%).
Paired-seed A/B evaluation: n = 1,000 paired seeds per cell (assuming modest positive seed correlation r >= 0.45, reducing standard error of the paired difference to <= 1.1%, cleanly resolving a 3-point shift). Use n = 400 paired campaign seeds per faction/difficulty cell for progression runs (each campaign generates ~8-15 battles, yielding 3,200-6,000 battle data points per cell).

Execution Order & Relative Battle Cost
Phase 1: Issue 3164 Calibration - run (paired seeds) - Pre-change vs. post-change hit-odds arms across existing benchmark seeds - n=1,000 paired seeds (2 arms) - 2,000 battles - Validate paired-trials pipeline; flag any faction >3 pts from difficulty mean.
Phase 2: Issue 3111 Post-Landing Baseline - fmatrix - All 6x6=36 faction matchups at fixed fleet budgets (early/mid/late tiers) - n=500 battles per matchup cell - 18,000 battles - Establish clean post-3111 hull/combat baseline; flag any faction >3 pts off 50% mirror-adjusted parity.
Phase 3: Campaign Progression Baseline - campaign - 6 factions x 2 difficulties (Standard 70.8%, Veteran 40.8%) - n=400 campaigns per cell (12 cells) - ~57,600 battles (4,800 runs x ~12 battles) - Identify player-side faction win gaps >3 pts from difficulty baseline and audit per-sector/perk data.
Phase 4: Balance Pass A/B Validation - fmatrix + campaign (paired seeds) - Control (Phase 2/3 seeds) vs. Treatment (full balance pass candidate) - n=1,000 fmatrix pairs/faction + n=400 campaign pairs/cell - ~69,600 battles (12k fmatrix + ~57.6k campaign) - Every faction lands within +/-3.0 points of Standard (70.8%) and Veteran (40.8%) means on paired seeds, with 0 hull-count inflation on Glasswrights.

Total estimated budget across all 4 phases: ~147,200 simulated battles (14,000 fast fmatrix/run battles for tactical tuning + ~133,200 campaign-equivalent battles for full progression validation).

5. Mandatory Dependency Sequence

No balance-pass tuning numbers should be locked until these six gates clear in strict order:
1. Land Issue 3111 Run 2 in main: Merge the range decay (~-2% per hex beyond optimal range) and torpedo evasion multiplier (1.5x). Reason: Changes global hit probabilities across every weapon and hull class, invalidating any prior combat tuning.
2. Verify Godot Simulator Parity with Issue 3111: Confirm the headless Godot simulator (fmatrix, campaign, run) compiles against the updated combat rules and does not reference stale/frozen browser-sim tables.
3. Execute Issue 3164 Paired-Seed Job (run mode): Run the pending hit-odds paired-seed comparison and verify the paired-trials output pipeline works cleanly on current main.
4. Run Phase 2 (fmatrix) & Phase 3 (campaign) Post-3111 Baselines: Generate the first complete 6-faction dataset under the new hit/evasion rules to confirm whether Glasswrights (-14 pts) and Eclipse (17% enemy win rate) shift under the new range/torpedo math.
5. Complete the Progression Layer Audit: Pull ability uses per battle and wins per faction per sector from Phase 3 to separate hull/price issues from broken lineage nodes, admirals, or perks.
6. Freeze Data Tables & Apply the Single Balance Pass: Lock hull costs, faction modifiers, and progression tweaks together, then validate in Phase 4 against the exact seeds from Steps 4-5.
