# Blind Rey leg, issue 3426 (hit odds run 2 groundwork)
# Written from the chair's own trace of godot/rules on main (Dec 8, 2026) before
# any outside leg was read. Code claims carry file:line on current main.

## Q1. Station line of sight: the trace

Blocking is a terrain table lookup. `blocks(t)` (godot/rules/rules.gd:662) is
true when tables.json /tables/BLOCKING has the kind set; the blocking kinds are
exactly rock, hulk, planet, station (godot/rules/data/tables.json, key
tables/BLOCKING). Debris, asteroid fields and nebula do NOT block sight.

Sight itself: `sightBlocked(q, r)` (rules.gd:3289) is blocks(terr) or a SOLID
hex. `los(a, b)` (rules.gd:3290) delegates to `_los_raw` (rules.gd:3303), which
walks the straight cube line between the two hexes and fails if ANY
intermediate hex is sight-blocked; the two endpoint hexes are never checked.
For two-hex ships (R497), los is clear if any hex of one footprint sees any
hex of the other (rules.gd:3291-3295). `inReach` (rules.gd:3323-3329) gates
every shot on los, so a blocked line means no shot at all, with no partial
credit and no named reason returned to the caller: los returns a bare bool.

Where "station" terrain comes from, and how much of it there is:

1. Station maps (genTerrain, m == "station", rules.gd:999-1033): every hex
   within distance 2 of the centre is set to terrain "station" (line 1033),
   19 hexes, stationR = 2 (line 1030). The R314 comment (line 1004) says this
   outright: "the big station blocks every hex within 2 of its centre
   (19 hexes)".
2. Station holes (VOID holes of kind "station", picked at rules.gd:962 from
   asteroid, asteroid, station, moon, hulk, comet): blobs of 19 to 37 hexes
   (issue 2459's diagnosis). Every cell blocks.
3. Defend edge feature (rules.gd:971-975): 3 hexes of station terrain at the
   board edge, stationR = 1. This is the small one.

What the battle scene draws (godot/scenes/battle/battle.gd:820-878): one
station model (station_T2) for the big cluster, the smaller outpost model for
smaller clusters and holes (issue 1791), and after issue 2459 one station per
hole sized to the area with rocks or debris scattered on its other hexes.

Layouts where the blocked area is bigger than what is drawn:

- Station map: the drawn station_T2 sits on the centre; the 12 ring-2 hexes
  block sight but carry no station body. A shot whose line clips a ring-2 hex
  two hexes away from the visible station reads completely clear and is
  blocked. This is the worst offender and the most likely reading of Ryan's
  Dec 6 shot if it was a station map.
- Station holes (19-37 hexes): one station sized to the area plus loose rocks
  on the remaining hexes (2459's fix). The rocks read as decoration; every
  hex under and around them blocks. Blocked area can be two to five times the
  drawn station's footprint. Issue 3111 run 2 item 3 names this as the likely
  cause of the pyre barge shot, and the trace agrees it is at least as likely
  as the station map case.
- Defend edge feature: 3 hexes, drawn outpost covers roughly the same ground;
  mismatch is minor.

Honest blocks nearby that are NOT the problem: the station map also scatters
debris at distance 3-4 (42% chance, rules.gd:1034) and three rock blobs
elsewhere (line 1035). Debris never blocks; rocks do block and are drawn as
rocks, so a rock block is fair and visible.

How the player should see it (LOS rules unchanged):
- When a ship or weapon is selected, shade every blocking hex inside the
  weapon's range fan with the blocker treatment (a hatch or dim), so the
  station's full 19-hex (or hole) footprint reads as solid before the player
  picks a target.
- A target with no clear line shows "Blocked" on its hex instead of a hit %,
  and the hover names the blocker and the blocking hex ("Blocked by the
  station"). los() returning a bare bool is why nothing can name it today;
  run 2 needs a blocking-hex query beside los (same walk, first blocked hex),
  which is a display helper, not a rules change.
- The terrain key already says "Asteroids, Station: Blocks movement and line
  of fire" (battle.gd:8249); the missing piece is showing WHERE, per hex.

## Q2. Hit % before firing: spec positions (words only)

- The number lives on the target hex, not in a panel: when a firing ship is
  selected, every enemy hex in range and arc shows its hit % as a small
  tabular figure at the hex's lower edge (the same slot the 3223 review's
  telemetry thinking reserved for hit tags). Blocked targets show "Blocked"
  instead of a number. Out-of-arc or out-of-range targets show nothing.
- Per gun, not per ship: if the selected ship has two guns that can bear,
  the hex shows the best gun's % with a small gun count marker; the hover on
  the hex lists each gun's own % (the firing summary fix, 3111 item 4: never
  mix one gun's chance with all guns' damage).
- The salvo line in the hover shows, per gun: name, hit %, expected damage
  (chance x average damage), and a final expected total across guns. Expected
  values are labelled as expected, not promised.
- Range cost is its own visible term: inside the hover breakdown the range
  line already exists in hitWhy ("Range N (this gun's best is M)"). After
  run 2's a+b+c change (small range cost, R560), the arc display must use the
  same hitChance the roll uses, so the % on the hex already includes it; the
  hover keeps naming it separately so the player learns it.
- Torpedo evasion: the hover line already special-cases torpedoes ("doubled
  against torpedoes" today). After R560's 1.5x change the label must print
  the actual multiplier the data used, not a hardcoded word (see Q3 flag).
  On the hex, torpedoes in flight are not a % case; the % shown for a
  torpedo weapon is its launch % with the evasion multiplier already in.
- Readability: figures at the 17 px floor (RULEBOOK 9.4), tabular mono, and
  they must survive UI scale 1.0 and 1.275 without overlapping the ship plate;
  at 1.0 the % sits on the hex, at 1.275 it may move to the plate's leader
  line but never shrinks below the floor. One accent rule: the % is bone;
  only the selected target's % takes ember.

## Q3. Outside check of PR 3132's write-up (hitWhy / hitWhyText, rules.gd:3442-3512)

Method: term-by-term comparison of hitWhy against _hitChance_raw
(rules.gd:3359-3441) on current main. OBSERVED from the code unless marked.

- The header claim holds: hitWhy reads the same terms as _hitChance_raw for
  every headline term, and the residual "Other effects" line makes the parts
  add up to the shown number by construction (rules.gd:3492-3499). Verified
  term pairs (raw line / why line): weapon accuracy and crew aim (3366 /
  3451-3452), target lock +15 and full ahead -15 (3366 / 3453-3454), range
  falloff over optimum times fall, skipped under the Saro no-falloff case
  (3361, 3366 / 3455-3457), evasion capped at 45 including screen evasion and
  the Vorn rider cut, times the weapon evasion multiplier (3362-3363, 3366 /
  3458-3463), Sekhmar dazzle (3367 / 3464), small craft -15 for non-flak,
  non-squadron weapons (3368 / 3465), cover penalty and ion storm -10, both
  skipped under Corona Shadow (3369-3371 / 3466-3469), crew loss steps
  (3372-3374 / 3470-3472), burning target evasion (3375 / 3473), motion
  (3376 / 3474-3475), synchronized fire (3377 / 3476), Nemesis brawl (3378 /
  3477), wing hunt (3379 / 3478), marked target (3382 / 3480).
- The clamp and Surge are handled honestly: jsround then clamp 5 to 95, then
  Surge takes 20 off with a floor of 5 (raw, rules.gd:3438-3440); hitWhy
  reconstructs with "Capped at 95%", "Never below 5%" and a separate Surge
  line (3494-3500). One wording imperfection (INFERRED, edge case): when
  Surge plus the floor lands exactly on 5 with parts summing higher, the gap
  is labelled "Other effects" rather than naming the Surge floor. The math
  still adds up; the label is imprecise in that one corner.
- Sure-hit paths (One Clean Line lances, Founders' rangefinder) return a set
  95 or 75 before the clamp (raw, rules.gd:3436-3437); hitWhy names them as
  their own line with no number invented (3490-3493). Correct.
- rakeBonus (rules.gd:3340) is NOT part of hit chance: it is added in the
  damage estimate path (rules.gd:3676), not in _hitChance_raw, so its absence
  from hitWhy is correct, not a gap.
- Cover labels: _cover_penalty (rules.gd:731-735) reads _cover_at; hitWhy
  labels 15 as nebula and anything else as debris (3468). If _cover_at can
  return a third value the label would misname it; from the two call sites
  the pair nebula/debris is the whole vocabulary (OBSERVED in hitWhy and the
  terrain words; _cover_at's own body not re-read in this leg, flagged for
  the chair to confirm).
- Deliberate omissions, by the header's own design: the target's line
  evasion adjacency (raw, rules.gd:3380-3381), every lineage tree skill,
  commands and called shots are folded into "Other effects". That is a
  readability choice Ryan accepted in run 1; it is named here so run 2 does
  not mistake it for full disclosure.
- FORWARD FLAG for run 2 (the one real defect found): hitWhy's torpedo
  wording is keyed to the multiplier being exactly 2.0 ("doubled against
  torpedoes" when em == 2.0, rules.gd:3463). R560 changes torpedo evasion to
  1.5x. When the data changes, the label silently falls back to the plain
  evasion line and the player loses the torpedo distinction without anyone
  noticing. Run 2 must print the multiplier from the weapon data ("evasion
  x1.5 against torpedoes") instead of testing for 2.0.
- The "Miss" fix in the same PR: _landVolley_raw now prints "Near miss" only
  when the volley carries the burst flag (rules.gd patch in PR 3132), set in
  torpImpact when every torpedo that reached the target missed and Spread
  Pattern bursts. The rules-side paths in the patch are consistent; the
  battle.gd hover change in the same PR was not line-audited in this leg.
