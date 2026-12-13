# Balance pass groundwork (issue 3428)

Groundwork only: no number in the game changes on the strength of this
report. Five legs (blind Rey, DeepSeek, Hydrogen in the Flash seat, Grok,
Qwen; Qwen returned two comparison responses, both filed, neither
selected). Every number below is computed from godot/rules/data/
tables.json and the saved sim records on main (godot/rules/test/saved/
records, s-series), or is arithmetic on those numbers. Where a leg
inferred beyond the data, the report says so.

## The headline

The saved data honestly supports six ranked outliers, not ten. Two carry
performance evidence, and it points the same way from both ends: the two
premium-priced factions diverge. Ithar (Glasswrights) charge 1.3x on
small hulls and lost all six saved battles as the enemy; Eclipse charge
1.55x to 1.7x and won five of six. Premium pricing is not the disease;
the output bought per credit is. That makes this an output-side pass
with price as a secondary, identity-bound lever, which is also what the
owner's Glasswrights constraint (elite, never a swarm) requires.

## What the saved set can and cannot say

The s-series holds 58 battles. The player side is Sunward in 44 of them;
the other five factions have 1 to 4 player-side battles each, so
per-faction player win rates are meaningless except Sunward's (21/44,
47.7%, across a mixed sector and difficulty set that sits between the
standing baselines of 40.8% Veteran and 70.8% Standard and therefore
indicts nothing). Enemy-side player win rates: vs Ithar 6/6 (100%), vs
Hegemony 14/28 (50%), vs Corsair 5/10 (50%), vs Chorus 4/7 (57%), vs
Eclipse 1/6 (17%), vs Sunward 0/1.

Statistical honesty, because the pass will be tempted to over-read these
cells: 6/6 against Ithar does not by itself prove Ithar weak at Standard
(under a 70.8% null it happens by chance about 12.6% of the time; the
Wilson interval is roughly 61 to 100%). The load-bearing evidence for
Glasswrights is the owner's Dec 7, 2026 report of about 14 points under
Standard, held for this pass; the saved cell agrees in sign only.
Eclipse's 1/6 is significant against the Standard baseline (p about
0.0096) and not against Veteran (p about 0.221), so Eclipse is a
Standard-conditional outlier until its six battles are stratified. The
strongest pure-data result is the contrast between the two premium
factions (Ithar 0/6 vs Eclipse 5/6 enemy wins, Fisher one-sided p about
0.0076), confounded by unstratified difficulty and by the fact that the
enemy-side column is mostly Sunward's matchup chart.

One convention must be fixed before the pass measures anything: "14
points under Standard" reads two ways, player-vs-Ithar at about 84.8%
(Ithar's own win rate 14 below the 29.2% enemy expectation) or
Ithar-as-player at about 56.8%. This report adopts the first, the only
reading consistent with 0/6, and flags it for confirmation.

## Effective prices (tables.json, FAC_PRICE applied to base costs)

Frigate / Destroyer / Cruiser / largest, credits:
Hegemony 60 / 110 / 210 / 310 (no multipliers; the reference).
Sunward 50 / 90 / 140 / 365 base, Carrier 1.1x only (whether the 1.1x
reaches the Dreadnought is not established by the table extract; one leg
computed 401.5 on that assumption and flagged it as inference).
Corsair 64 / 140.25 / 309.75 / 494.5.
Chorus 29.25 / 75 / 185 / 438.
Ithar 143 / 266.5 / 402.5 / 451.
Eclipse 186 / 368 / 750.75 / 1181.5.

## The six ranked outliers

1. Glasswrights faction underperformance. Owner report (about 14 under
Standard) plus 0/6 as enemy, at the most expensive non-Eclipse small
hulls in the game (Frigate 143 = 2.38x Hegemony, Destroyer 266.5 =
2.42x). The weakness is not a pricing gift: Ithar's ladder is already
the most identity-coherent in the table (its cruiser-to-largest step is
1.02 to 1.12x, the tightest in the game), so the gap is output per
point. Evidence: moderate, two sources agreeing in sign, magnitude
resting on the owner report.

2. Premium-compensation divergence (system level). Same price
direction, opposite outcomes (see the headline). Evidence:
moderate-strong on the contrast, weak on mechanism. The mechanism
question, whether enemy fleets are actually price-bound, is the
budget-coupling diagnostic in the dependency list, and it decides which
Eclipse lever is real.

3. Eclipse enemy overperformance, Standard-conditional. 1/6 = 16.7%
player win rate against the highest prices in the game. Evidence:
weak-moderate, n = 6, difficulty-conditional. Nothing Eclipse ships
until it has been measured at Veteran; nerfing Veteran to fix Standard
would be an own goal.

4. Chorus small-hull price geometry. Frigate 29.25 = 0.49x Hegemony;
12.5 to 15 frigates per capital-equivalent against Ithar's 2.9 to 3.2,
a 4.3x spread in the wide-vs-tall exchange rate. Any flat-per-hull buff
in the progression layers is multiplied by that spread. Evidence:
arithmetic certain, power unmeasured (4/7 has no signal, interval
roughly 25 to 84%). A structural risk, not a confirmed imbalance.

5. Sunward's untaxed cruiser. Cruiser 140 with no multiplier is the
cheapest cruiser in the game (33% under Hegemony's 210, below Chorus's
185), on the one faction whose only multiplier taxes carriers, and it
sits under a 2.61x jump to the 365 Dreadnought. Evidence: arithmetic
certain, power unmeasured; may be a deliberate carrier-escort value
pick.

6. Eclipse top-end price ladder. Cruiser 750.75 exceeds every other
faction's largest hull; the battleship at 1181.5 is 3.81x Hegemony's,
and the premium steepens with class (3.10x to 3.81x). Evidence:
arithmetic certain, affordability unmeasured (no income curve in the
data). Entangled with outlier 3: a stat cut helps the enemy-side
problem and worsens player-side value; a price cut does the reverse.
Eclipse cannot be fixed with one scalar until the target role is
chosen.

Candidates 7 to 10, unranked, each with the measurement that settles it:
flat-per-hull buff scaling against cheap hulls (static scaling-tag audit
of every progression entry, plus campaign ability-uses normalized by
hull count); Sunward player-side 47.7% (re-tag the 44 saved Sunward
battles by difficulty and sector, zero new battles, do this first
because it is free); carrier-class pricing (pull the full 52-entry hull
table with class labels, carrier bases, and variant/boss and
player-accessible flags; 52 entries against 24 class slots means about
28 variants and bosses are unexamined, and one leg also flags Corsair's
carrier at 494.5, the second most expensive in the game, and
Glasswrights' carrier as their discount item at 1.1x against 1.3x
smalls, which needs a design ruling on intent); progression layers as a
class (campaign mode only, below). One further design finding, recorded
not acted on: the multiplier spread (0.65x to 1.7x, 2.62x) is dwarfed by
the base-cost spread (45 to 695, 15.44x), so faction price identity is
carried mostly by base costs. Re-architecting that is its own job after
this pass, not inside it.

## Fix options (options, not decisions; the chair's pick named)

Glasswrights (outlier 1): output side only.
A. Faction-wide output scalar on hull stats (chair's pick). One number,
preserves the internal hierarchy and the price identity, cheapest to
attribute in paired seeds.
B. Output bonus keyed to fleet concentration at deployment (average
credits per hull), which mechanically cannot be swarm-converted. The
named alternative if A overshoots or flattens the elite feel. Do not
key it to live hull count; that is a rubber-band trap.
C. Faction ability output/uptime buff plus small-hull quality (accuracy,
damage or evasion on Frigate and Destroyer). Needs the faction ability
entry pulled before it can be sized.
A price cut is rejected by every leg: it raises hulls per budget,
converting elite toward line, cheapens each loss, and under
credit-denominated enemy budgets it buffs enemy Ithar too. The only
identity-coherent price direction is steepening the ladder, held in
reserve. Diagnostic before choosing: run Ithar at equal credits and at
equal hull count against the baseline; if the deficit vanishes at equal
count, the problem is price-times-budget, if it persists, it is per-hull
output.

Eclipse (outliers 3 and 6): audit before any stat cut.
A. Budget coupling first (chair's pick, conditional). If the diagnostic
shows enemy budgets are price-blind (slot or count based),
credit-denominate them or apply a faction budget scalar; that makes the
price table work as designed and preserves identity.
B. If Eclipse overdelivers at equal budgets, flatten the top-end
quality curve (output trim on Cruiser and Battleship), prices frozen.
C. Encounter-side fleet-cap weighting (fewer overlapping capital
synergies in generated encounters) as the softer variant of A.
D. Player-side affordability (late-run income or flagship boons) if
outlier 6 is the chosen target; stats and prices stay frozen.
Raising Eclipse prices further is rejected: the table already says
price is not disciplining them.

Chorus (outlier 4): no change in this pass unless the baseline grid
flags them. If flagged, the named lever is shallowing the small-hull
discount (0.65 toward 0.8, 0.75 toward 0.9), with conversion of
per-hull-scaling buffs to per-fleet or diminishing returns as the
surgical alternative if the scaling-tag audit finds a dominant
offender.

Sunward cruiser (outlier 5): measure first (grid composition plus
campaign pick-rate). If confirmed, add a cruiser multiplier in the
existing 1.05x to 1.15x band rather than rewriting base costs; that
expresses the value tier in the multiplier table and leaves the
Dreadnought step alone.

Hegemony stays the reference baseline; no leg indicted it.

## Progression audit order

Step 0 (free, do first): static scaling-tag audit. Tag every entry
across perks, wing and mastery perks, lineage trees, admirals, captains,
relics and boons as flat-per-hull, per-budget, per-fleet or conditional.
Any flat-per-hull hit jumps the queue, because Chorus fields 12.5 to 15
hulls per capital against Ithar's 2.9 to 3.2.
Then: (1) admirals (24, always-on and faction-agnostic; one overtuned
trait contaminates every grid cell and would be misread as a hull
outlier; fix any admiral outlier before the baseline grid, and run the
grid with loadouts frozen and logged); (2) perks (14) plus wing and
mastery perks (small, enumerable, highest swarm-interaction prior after
the tags); (3) lineage trees (persistent and compounding; sector-
stratified campaign wins are the only instrument that sees them);
(4) generated captains, relics and boons (combinatorial; audit pool
weights, rarity and distributions, not entries). One leg (Hydrogen)
would audit lineage first on deterministic per-run exposure; the chair
puts admirals first because their blast radius covers every cell the
grid will measure. Data needed throughout: per-battle loadout snapshots,
hull counts and fleet credits per side, ability uses per battle, wins
per faction per sector, and whether campaign loadouts are randomized or
fixed (that decides whether attribution is possible at all).

## Sim plan (Godot sim only; the frozen browser sim measures nothing)

Sizing, reconciled across the legs. A 3-point flag is not a 3-point
detection: at 200 battles per grid cell the per-cell standard error is
about 3.2 points, so cell-level gaps under about 9 points are invisible
by design. The flag unit is the faction marginal: 200 per cell across
six opponents pools to 1,200 per faction per difficulty, standard error
about 1.3 to 1.4 points, so 3 points is about 2.1 to 2.3 standard
errors. Paired seeds are the confirmation instrument: McNemar sizing at
80% power for a 3-point shift needs about 870 pairs at discordance 0.10,
1,300 at 0.15, 1,750 at 0.20; unpaired would need about 3,700 to 4,400
per arm and is unaffordable. Discordance is unknown and lever-dependent
(stat fixes flip few seeds; price fixes change what a budget buys and
flip more), so it is measured in the pilot and confirmations are sized
from it. The three leg sizings reconcile on this basis: a 200 to
300-per-cell grid works as a marginal flag instrument, about 1,000
paired seeds per cell is the confirmation size at plausible
discordance, and the roughly 165,000 battle-equivalent total one leg
quoted is the no-screening upper bound (full-size baseline plus full
confirmation of every candidate), not the plan.

Run order:
0. Table reads and the re-tag of the 58 saved battles (0 battles).
1. Determinism gate: 40 battles, same seed twice, identical results or
pairing is invalid and everything stops.
2. Issue 3164 as the method pilot (about 300 pairs, then sized to the
measured discordance): calibrates the paired pipeline for the pass.
3. Baseline grid, fmatrix: 6x6 ordered matchups x 200 x 2 difficulties
= 14,400 battles, loadouts frozen. Mirrors give a free side-bias check.
This grid, not the saved set, becomes the reference for every flag.
4. Campaign baseline, audit tier first: 3 factions (Ithar, Eclipse,
Hegemony control) x 2 sectors x 60 campaigns = 360 campaigns, extending
to 150 per cell only on suspicion. Campaign is telemetry and coarse
effects (8 points and up), never a 3-point instrument; battles inside a
run are correlated, so effective n governs.
5. Screen candidate fixes: 300 pairs x 2 arms x 2 difficulties each
(about 6,000 for five candidates); detects about 5 points, enough to
discard wrong magnitudes.
6. Confirm the picked fixes: about 1,000 pairs x 2 x 2 each (about
8,000 for two fixes); resolves 3 points at discordance about 0.10.
7. Combined-pass validation against the post-3111 control (about
4,000): whole-faction fixes interact, and single-fix confirmations do
not predict the combination.
8. Post-pass grid (14,400): re-establish the difficulty means and
verify no collateral faction moved more than 3 points.
Battles-mode total about 49,000, plus the parameterized campaign work.
Judging rule per fix, paired against its own control: pass when the
target faction's marginal moves to within 3 points of its difficulty
mean and no other faction's marginal moves more than 3; fail under a
3-point move or on any collateral breach; the 2 to 3 point band with a
confidence interval crossing 3 is inconclusive and gets bumped to about
3,000 pairs before a decision. Report discordance and intervals per
cell, never bare point estimates.

## Dependencies, in strict order

1. Issue 3111 run 2 lands (range cost about -2%/hex beyond best range,
torpedo evasion 1.5x, hit % display). It changes every hit probability;
everything measured before it, including the standing 40.8% and 70.8%
baselines, all 58 saved battles and the owner's -14 report, is on a
rules set that is about to stop existing. Re-verify the -14 after it
lands, and note 3111 is faction-selective in unknown directions (range
falloff penalizes brawlers, torpedo evasion punishes torpedo-reliant
hulls), so it may itself move the Ithar deficit.
2. Determinism gate passes, then issue 3164 runs. One chair decision to
record: 3164 was specified for an earlier hit-odds change, pre-3111.
This report recommends running it post-3111, both arms sharing the new
rules, because that calibrates the method the pass will actually use;
the cost is that its effect estimate becomes conditional on 3111, and
the two changes cannot be attributed separately unless sequenced or run
as a 2x2.
3. Baselines re-derived from the post-3111 grid. The 3-point flag is
relative to a difficulty mean that must itself be re-measured.
4. Data pulls, parallel with 1 to 3, complete before any ranking is
treated as final: the 52-entry hull table with class labels, carrier
bases, variant/boss and player-accessible flags; multiplier-stacking
confirmation; the rounding rule (29.25, 140.25, 309.75 and 750.75 are
sub-integer); whether price feeds scrap, repair, reinforcement or
upkeep; slot, deployment and footprint caps; the budget-coupling
diagnostic (equal-budget vs equal-count arms); campaign battles-per-run
and the income curve.
5. Any substrate-level fix the pass chooses (budget mechanics,
buff-scaling conversion) lands and re-baselines before faction tuning
is measured against it.
6. Faction fixes measured paired, then the combined stack validation.
At pass start, re-enumerate open jobs that touch hull stats, weapon
tables or faction abilities; any of them landing mid-pass moves the
target the same way 3111 does.

## Not checked

No leg ran the sim; all sim content is plan and sizing math. Carrier
base costs, variant and boss entries, the income curve, enemy budget
denomination and per-faction weapon, range and torpedo tags were not in
the supplied data and are listed as pulls above. Whether Sunward's
Carrier 1.1x reaches its Dreadnought is unresolved in the table
extract. The direction convention for the owner's -14 report is adopted,
not confirmed.
