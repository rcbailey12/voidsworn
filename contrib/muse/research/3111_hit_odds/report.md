# Hit odds run 2 groundwork (issue 3426)

Outside research for issue 3111 run 2. Research only: no code changes, no
number changes. Code claims are against godot/rules on main as read
Dec 8, 2026 (pin 7dafba66). Council: blind Rey leg first, then DeepSeek,
Qwen, Grok, Hydrogen (Flash seat); Rey chairs. Legs in legs/.

## Verdict

The Dec 6 "blocked by station" shot was the rules working as written and
the picture lying about them: station terrain blocks a 19-hex disc on
station maps and 19 to 37 hexes on station holes, while the scene draws one
station model and scatters the rest as rocks and debris. The hit-chance
breakdown PR 3132 shipped (hitWhy) is accurate term by term against the
formula, with one defect that run 2 must fix in the same change that lands
the 1.5x torpedo evasion: its torpedo wording is keyed to the multiplier
being exactly 2.0 and will silently vanish. Run 2's display work is fully
specified below.

## Q1. Station line of sight: the exact rule, and where blocked exceeds drawn

The blocking rule, end to end:

- blocks(t), godot/rules/rules.gd:662: a terrain kind blocks when
  tables.json key tables/BLOCKING sets it. The blocking kinds are exactly
  rock, hulk, planet, station (godot/rules/data/tables.json). Debris and
  nebula never block sight.
- sightBlocked(q, r), rules.gd:3289: blocks(terr(q, r)), or a SOLID hex.
- los(a, b), rules.gd:3290, and _los_raw, rules.gd:3303: the shot walks the
  straight cube line between the two hexes and fails if ANY intermediate hex
  is sight-blocked. Endpoints are never checked. For two-hex ships (R497),
  the shot is clear if any hex of one footprint sees any hex of the other
  (rules.gd:3291-3295). inReach, rules.gd:3323-3329, gates every shot on
  los. los returns a bare boolean: nothing in the rules records which hex
  blocked, which is why the game cannot name the blocker today.

Where station terrain comes from:

1. Station maps (genTerrain, rules.gd:999-1033): every hex within distance
   2 of the centre is terrain "station", 19 hexes, stationR = 2
   (rules.gd:1030-1033). The R314 comment at rules.gd:1004 states it: the
   big station blocks every hex within 2 of its centre (19 hexes). The same
   generator scatters debris at distance 3 to 4 (42% chance) and three rock
   blobs elsewhere.
2. Station holes (VOID holes of kind "station", picked at rules.gd:962 from
   asteroid, asteroid, station, moon, hulk, comet): irregular blobs of 19
   to 37 hexes, every cell station terrain.
3. Defend edge feature (rules.gd:971-975): 3 hexes of station terrain,
   stationR = 1.

What the scene draws (godot/scenes/battle/battle.gd:820-878): one station
model (station_T2) for the big cluster, the outpost model for smaller
clusters and holes, and since issue 2459 one station per hole sized to its
area with rocks or debris scattered on its other hexes.

Layouts where the blocked area is bigger than what is drawn (unanimous,
all five legs; the chair's trace agrees):

- Station holes are the bigger problem. Up to 37 blocking hexes, irregular,
  and actively deceptive: issue 2459's fix scatters debris on hole hexes
  that block, and everywhere else in the game debris means "cover, fire
  through it". The player is trained to read those hexes as open. Rocks on
  hole hexes are less misleading (rock does block), but still read as
  separate small obstacles, not as one solid mass.
- The station map's 19-hex disc is the more predictable offender: the 12
  ring-2 hexes block with no station body on them, so any line clipping
  the disc's edge reads clear and dies. DeepSeek's nuance stands: holes win
  on area, the disc wins on consistency.
- The defend 3-hex station is close to honest; at most a couple of hexes
  of mismatch if the outpost model does not cover all three.

The reverse error exists too (Hydrogen, DeepSeek, chair's trace): a shot
can look blocked and be clear. Two-hex footprint forgiveness means the
centre-to-centre line can cross a station while a bow-to-stern hex pair has
a clean lane, and endpoint exclusion means a ship sitting against a blocker
never blocks itself. Any display that draws only the centre line will
sometimes show a block the rules do not apply.

How the player should see it (display only; LOS rules unchanged):

1. When a ship or weapon is selected, shade every blocking hex inside the
   weapon's range fan with one consistent blocking treatment, read from the
   same terrain data los reads, never from the drawn models. This makes the
   station's full footprint visible at the moment it matters and costs
   nothing when not aiming.
2. A target with no clear line shows "Blocked" on its hex instead of a hit
   %, and its hover names the blocker and the blocking hex ("Blocked by
   the station"). Run 2 needs a display helper beside los that returns the
   first blocking hex on the line (the same walk as _los_raw); that is a
   query, not a rules change. For two-hex ships the helper must test the
   same footprint pairs los tests, or it will report blocks los would not
   apply.
3. Stop scattering debris on station-terrain hexes (Hydrogen): inside
   station holes, scatter only rock or structural wreckage, so no blocking
   hex wears a non-blocking costume anywhere on the map.

## Q2. Hit % before firing: the spec for run 2

Placement. When a firing ship is selected, every enemy hex inside the
selected weapon's range and arc shows its hit % at the hex's lower edge, in
tabular figures on a backing plate. Blocked targets show "Blocked" in the
same slot, never a number and never 0%. Out-of-arc and out-of-range targets
show nothing. The figure is hitChance itself, the same value the roll uses;
no second math path in UI code (Qwen).

Per gun, never blended. The hex figure is the selected gun's %. If more
than one of the ship's guns can bear on the target, the hex adds a small
gun-count marker, and the target hover lists one row per gun: gun name, its
own hit %, and its expected damage (its chance times its average damage on
a hit). Two summary lines close the panel, both labelled as expected
values: expected hits (the sum of the per-gun chances, Qwen's "1.6 of 3")
and expected total damage (the sum of the per-gun expected damages). This
is the firing summary fix 3111 item 4 asks for: one gun's chance is never
paired with all guns' damage. Blocked guns list as "Blocked" and are
excluded from both totals, with a "2 of 3 guns can fire" note when a salvo
is mixed (DeepSeek, Qwen).

Range cost. The % already includes it once run 2's a+b+c lands; the hover
keeps naming it. The range line shows current distance, the gun's effective
best range (optimum plus longAim, named when longAim is what extends it),
and the penalty: "Range 9 (best 6): -12". Under the no-falloff case the
line prints "Range: no falloff" instead of vanishing, so the player sees
the range was evaluated and waived (Hydrogen, Qwen, DeepSeek).

Torpedo evasion. The evasion line prints the capped base, the multiplier
from the weapon's data, and the result: "Evasion 30 (cap 45) x1.5 vs
torpedoes: -45". The multiplier text is generated from the value, never
string-matched (see Q3). Screen evasion and the rider cut sit inside the
evasion number; when either contributes, the line says so ("incl. screen")
rather than blaming the target's class alone (DeepSeek, Qwen).

Readability. 17 px floor at 1080p at UI scale 1.0 for the hex figure, the
Blocked tag, and every breakdown row (RULEBOOK 9.4). At UI scale 1.275 the
panel widens, wraps or scrolls; numbers are never truncated, shrunk below
the floor, or allowed to overlap the ship plate; the hex figure may move
to the plate's leader line at 1.275 but stays at or above the floor.
Tabular digits so 5 and 95 take the same width (Qwen). Ember is reserved
for the next action: the % is bone, and only the selected target's figure
may take ember (chair's line; Grok and Hydrogen hold the stricter position
that ember never touches the numbers, and run 2 should pick one rule and
test it at both scales).

## Q3. Outside check of PR 3132's write-up (hitWhy, rules.gd:3442-3512)

Chair's method: term-by-term comparison of hitWhy against _hitChance_raw
(rules.gd:3359-3441) on current main, then the council's flags checked
against the code.

The write-up is accurate. Every headline term in _hitChance_raw has a
matching named line in hitWhy with the same value and the same conditions:
weapon accuracy and crew aim (raw 3366, why 3451-3452), target lock +15
and full ahead -15 (3366, 3453-3454), range falloff beyond the effective
optimum, skipped in the same no-falloff case on both sides (3361 and 3366,
3455-3457), evasion capped at 45 including screen evasion and the Vorn
rider cut, times the weapon's evasion multiplier (3362-3363 and 3366,
3458-3463), dazzle (3367, 3464), small craft -15 for non-flak,
non-squadron weapons (3368, 3465), cover and ion storm, both skipped under
Corona Shadow on both sides (3369-3371, 3466-3469), crew loss steps
(3372-3374, 3470-3472), burning target (3375, 3473), motion (3376,
3474-3475), synchronized fire (3377, 3476), Nemesis brawl (3378, 3477),
wing hunt (3379, 3478), marked target (3382, 3480). The clamp and Surge
reconcile the same way the raw computes them: round, clamp 5 to 95, Surge
takes 20 off with a floor of 5 (raw 3438-3440; why 3494-3500). Cover
values check out: _cover_at (rules.gd:731-733) returns 15 for nebula and
10 for debris, so hitWhy's "15 means nebula, otherwise debris" labelling
(3468) covers every value the function can return. rakeBonus (rules.gd:
3340) is a damage term inside dmgMult (rules.gd:3551, applied at 3676);
its absence from the hit breakdown is correct.

Findings, in order:

1. THE TORPEDO WORDING DEFECT (unanimous, all five legs). hitWhy prints
   "doubled against torpedoes" only when the evasion multiplier is exactly
   2.0 (rules.gd:3463). R560 changes torpedo evasion to 1.5x in run 2. The
   day that lands, the special wording silently falls back to the plain
   evasion line while the math deducts 1.5x, and the player loses the
   explanation for the single biggest penalty on a torpedo shot. Worse, any
   non-torpedo weapon with a 2.0 multiplier would be mislabelled "against
   torpedoes" (DeepSeek). Fix in the same change as the 1.5x data: print
   the multiplier from the weapon data ("x1.5 vs torpedoes") whenever it is
   not 1.0.
2. The "other effects" bucket can hide the answer to Ryan's complaint
   (all five legs). By the header's design, lineage skills, commands,
   riders and called shots collapse into one residual line. Those terms
   can be worth tens of points and can scale with range, so a far target
   can legitimately be the easiest shot while the hover shows only "Other
   effects +20". Rule for run 2: any single unnamed term worth 10 or more
   gets its own named line, and the bucket is never the largest line on
   the card (Qwen). Called shots and commands are the player's own choices;
   name those first (Hydrogen).
3. Absent lines read as bugs (Hydrogen, Qwen, DeepSeek). When the
   no-falloff case waives the range penalty, and when Corona Shadow waives
   cover and storm, hitWhy prints nothing. Print the waiver ("Range: no
   falloff"; "Nebula ignored") so a missing penalty is explained, not
   discovered.
4. Qwen's "sure hit" worry does not survive the code, recorded so it is
   not re-raised: the two fixed paths (95 and 75, raw 3436-3437) are
   labelled in the hover as "lances hit at a set chance" and "first attack
   hits at a set chance" (why 3490-3493). The words "sure hit" appear only
   in code comments, never in player text. No change needed.
5. Two attribution limits worth knowing, not fixing blindly (Qwen). The
   rider cut sits inside the capped, then multiplied, evasion term, so it
   cannot be split into its own additive line without changing its value;
   and sum-exactness is guaranteed by the residual plug line, so it is a
   weak test. Run 2's checks should instead assert that every non-zero raw
   term has a name, across a matrix: torpedo at 1.5x, capped evasion,
   no-falloff gun, sure-hit path under Surge, cover-ignoring skill.
6. One wording corner (chair's blind leg): when Surge plus the 5 floor
   lands exactly on 5 with parts summing higher, the gap is labelled
   "Other effects" rather than naming the Surge floor. The math adds up;
   the label is imprecise in that one corner. Cheap to fix while finding 1
   is open.

The "Miss" fix in the same PR checks out on the rules side: _landVolley_raw
prints "Near miss" only when the volley carries the burst flag, set in
torpImpact when every torpedo that reached the target missed and Spread
Pattern bursts (PR 3132 patch). The battle.gd hover change in the same PR
was not line-audited here. Not checked: whether any fx path outside
rules.gd still prints "Miss" on a damaging hit.

## Build spec handed to issue 3111 run 2

1. Add a display-only blocking-hex query beside los (same walk as
   _los_raw, same footprint pairs for two-hex ships) returning the first
   blocking hex and its terrain kind. No LOS behaviour changes.
2. Shade blocking hexes in the selected weapon's range fan from terrain
   data; show "Blocked" plus the blocker name on blocked target hexes.
3. Put hitChance on the target hex per Q2, with the per-gun hover panel,
   expected hits and expected total damage lines.
4. hitWhy changes: multiplier label generated from weapon data (finding
   1), named lines for any term worth 10 or more and for called shots and
   commands (finding 2), explicit waiver lines for no-falloff and Corona
   Shadow (finding 3), the Surge floor label (finding 6).
5. Stop scattering debris on station-terrain hexes in station holes;
   scatter rock or structural wreckage there instead.
6. Checks: the term-naming matrix in finding 5, plus a drawn-vs-blocked
   hex count check for a station map and a station hole (the 2459 check
   pattern), so the picture and the rules cannot drift apart again
   silently (Qwen).

## Method notes

Legs received a condensed faithful form of the evidence (the rules excerpts
and the three questions) rather than the full files; the chair's leg worked
from the full code on main. Deviations: DeepSeek's paste converted to a
.txt attachment twice and was recovered with "Paste original" both times
(the recovery duplicated the text in its composer; it acknowledged the
duplication and answered the full brief). Qwen answered in comparison mode
with two responses; neither was selected, and both are filed. Both Qwen
responses wrongly claimed the line-of-sight evidence was missing from the
pack (it was in part 1 of its brief); its Q1 ranking is therefore treated
as inference, and its Q2 and Q3 material, which engages the evidence
directly, is used in full. Grok ran on Ryan's device browser per his
standing ruling, Fast verified before and after.
