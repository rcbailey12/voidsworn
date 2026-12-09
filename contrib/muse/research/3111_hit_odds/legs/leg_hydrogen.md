# Hydrogen leg, issue 3426 (Flash seat)
# Model: Gemini Hydrogen, picker verified Hydrogen before and after.
# Chat: https://gemini.google.com/app/485571d030ffe33c
# Received the pack brief (same text as all legs).

1. Station Blocks a Shot That Looks Clear
Which station layouts block more than drawn, and by how much

Both the station map's 19-hex disc and the 19-37 hex station holes block substantially more area than the scene draws, while the 3-hex defend encounter is minor.

Station map (19-hex disc, rules.gd:999-1033): Every hex within distance 2 of center (1 + 6 + 12 = 19 hexes) is assigned "station" terrain and blocks sight (BLOCKING lookup). battle.gd:820-878 draws one station model for this cluster. Unless that single model visually spans the entire 5-hex-wide disc (radius 2), the outer rings of hexes - especially the 12 perimeter hexes - appear as empty space while still blocking line of sight (los).

Station holes (19-37 hex blobs, rules.gd:962): Every cell in the irregular blob is assigned "station" terrain (blocking sight). Under issue 2459, battle.gd draws one station model sized to its area, with rocks or debris scattered on its other hexes. Because rock is in BLOCKING while debris is not in BLOCKING, any outer hex of a 19-37 hex hole that receives debris (or nothing) visually signals non-blocking terrain - even though its underlying terrain is "station" and blocks shots identically to a rock or station core.

Which is the bigger problem?

The 19-37 hex station holes are the bigger problem, for two reasons:

Active visual deception (debris on blocking hexes): Issue 2459 explicitly scatters debris onto non-center hexes of station holes. Because debris elsewhere on the map (like distance 3-4 on station maps) is non-blocking cover, seeing debris on a station hole's outer hexes teaches the player that the hex is open to fire through - when it is actually hard-blocked.

Scale and irregular shape: Up to 37 hexes (nearly double the 19-hex disc) in an irregular blob means a single scaled station model leaves large, unpredictable swaths of peripheral "station" hexes outside the hull silhouette.

Display-only recommendation for showing the blocked area

Without changing los or terrain generation:

In battle.gd (persistent board clarity): Replace debris scatter inside station holes with rock/structural hull-wreckage props (matching BLOCKING terrain), and extend station/outpost substructure visuals (docking arms, solar arrays, asteroid tethers, or station-deck hex underlays) across all 19 or 19-37 "station" hexes so every blocking hex has an unambiguous physical silhouette.

During firing/targeting hover (tactical clarity): Because los currently returns a bare boolean (rules.gd:3290), have the UI-side LOS preview walk _los_raw (or return the first blocking (q, r) hex) and draw the firing line stopping at the exact blocking hex, highlighting that hex with a muted block indicator (without using ember orange, which is reserved for the next action).

What makes a shot look blocked when it is actually clear

Two-hex ship footprint forgiveness (los, rules.gd:3290): A shot is clear if any hex of the shooter's 2-hex footprint has clear LOS to any hex of the target's footprint. Visually, the straight line between ship centers may pass directly through a rock, hulk, planet, or station, making the shot look obstructed when an offset bow-to-stern hex pair has a clean lane.

Endpoint exclusion (_los_raw, rules.gd:3303): Endpoints are never checked. If a ship occupies or overlaps a blocking hex edge (or a two-hex ship has one hex adjacent to a blocker), the endpoint itself never self-blocks.

Non-blocking clutter (BLOCKING table, rules.gd:662): Dense debris fields and nebula hexes (such as the 42% debris ring at distance 3-4 around station maps) look visually cluttered on the map and impose hit penalties, which players can mistake for hard LOS blockers.

2. Hit % Before Firing (UI Spec)
Placement and Visual Hierarchy

Target hex / firing arc badge: When a weapon or salvo is selected and the player hovers or previews a valid target hex (or cycles targets), display a compact hit badge anchored directly adjacent to the target hex (offset cleanly from the hull sprite so it never obscures ship silhouette or status icons).

Color discipline: Render the badge background in dark high-contrast slate with crisp white/light-neutral numerals. Do not use ember orange for hit percentages or blocked tags - ember orange remains strictly reserved for the primary next-action button/prompt.

Multi-Gun Salvos (Fixing the Summary Bug)

To eliminate the bug where one gun's hit chance is paired with all guns' damage:

On the target hex badge: Display the Expected Salvo Damage (or ~XX dmg alongside individual gun percentages if <= 2 weapon groups, e.g., 72% · 58%) rather than a single misleading weapon's hit chance applied to total damage.

In the firing summary / target hover panel:

List each weapon / gun group on its own row with its individual hit chance, damage-on-hit, and weapon-specific modifiers: e.g., Railgun: 75% (20 dmg) / Torpedo: 45% (40 dmg).

Show Expected Total Damage as a clearly labeled summary line computed per-gun (sum(hit_i * dmg_i)), rather than hit_1 * sum(dmg_i).

Surfacing Range Cost and Torpedo Evasion Multiplier

Small range cost: Show the exact net range modifier in the hover breakdown (e.g., Range (5 hexes): -10%), distinguishing the new baseline distance cost from optimum-range falloff so players immediately see why a further ship is harder to hit.

Torpedo 1.5x evasion: On torpedo weapon rows and in the breakdown, display the multiplied evasion penalty explicitly with the multiplier noted: e.g., Target evasion (20 × 1.5x torpedo): -30%.

Blocked Target State

When los(shooter, target) returns false within weapon reach:

Replace the numeric hit percentage on the target hex badge with BLOCKED (in muted neutral/slate text, not ember orange).

Draw the sightline from the firing hex to the first sightBlocked hex along _los_raw and highlight that hex outline so the player sees which station/rock hex intercepted the shot.

In the hover card, state the terrain blocker type (e.g., Line of sight blocked by Station).

Legibility at UI Scale 1.0 and 1.275

Minimum font size: Enforce >= 17 px at 1080p (at UI scale 1.0) for all hit percentages, BLOCKED badges, per-gun breakdown rows, and expected damage totals.

Scale 1.275 layout safety:

Use auto-sizing containers (HBoxContainer/VBoxContainer with dynamic margins) rather than fixed pixel bounding boxes so 1.275x scaled text (~21.7 px) never clips, truncates, or wraps mid-number.

Clamp target-hex badge screen coordinates inside the viewport safe zone so badges near screen edges do not push off-screen when scaled up by 27.5%.

Keep target-hex badges concise (78% or BLOCKED, max 1-2 short lines) so scaled badges do not overlap adjacent hexes in tight fleet formations.

3. Outside Check of the Breakdown (hitWhy)
1. Stale/Broken Wording: "doubled against torpedoes"

Defect: hitWhy (rules.gd:3442-3512) only prints "doubled against torpedoes" when the evasion multiplier is exactly 2.0. Under the owner's ruling changing torpedo evasion to 1.5x, that condition will evaluate to false - causing the torpedo penalty explanation to silently disappear (or fall back to generic evasion wording while deducting 1.5x the evasion value, making the math look wrong to the player).

Fix direction: Generalize the wording to reflect the actual multiplier ("1.5x against torpedoes", or dynamically formatting "<mult>x against torpedoes" whenever mult != 1.0).

2. Why "other effects" Explains the "Longest, Furthest Ship Is Easiest" Complaint

hitWhy sweeps lineage skills, commands, riders, and called shots into a single opaque "other effects" line (rules.gd:3445).

Why this directly causes the playtest confusion:

In _hitChance_raw, range falloff is skipped entirely for one special no-falloff case, and longAim adds a bonus to optimum range. Meanwhile, called shots, commands, lineage skills, and riders (including a rider that cuts target evasion) can grant large positive accuracy bonuses or negate penalties at long range.

When a player targets a distant ship, if longAim, a no-falloff effect, a called shot, or a command is active, the penalty they expect from distance vanishes or turns positive - and hitWhy either omits the range penalty silently (when skipped) or lumps the massive accuracy buff into "other effects". Seeing "Other effects: +25%" with zero explanation of why a distant target has 85% hit odds makes the system feel arbitrary.

Additional discrepancy outside _hitChance_raw: rakeBonus (rules.gd:3340) is applied in the damage-estimate path (rules.gd:3676), not in _hitChance_raw. Ensure rakeBonus is displayed strictly under expected damage in the firing summary and never mixed into hitWhy hit-chance lines.

Missing/misleading items to audit in hitWhy:

Called shots & commands: These are deliberate player-triggered tactical modifiers; hiding them inside "other effects" strips feedback for the player's own tactical choices.

Skipped range falloff / longAim: If range falloff is bypassed by a special no-falloff rule, hitWhy should explicitly state "Range falloff: 0% (no falloff)" rather than omitting the line, so players know range was evaluated and negated.

Evasion cap & rider cut: Target evasion is capped at 45 after screen evasion and a rider cut; if a rider cuts evasion, surfacing that cut prevents players from wondering why an agile ship only shows -20% evasion instead of -45%.

Most Important Fix for the Next Build

Fix the multi-gun firing summary and pre-fire target badge together (per-gun hit % + true expected damage + explicit BLOCKED LOS readout), backed by unbundling called shots / commands / no-falloff from "other effects" in hitWhy.

If you must pick one single highest-impact change across all three areas: replace the broken firing summary and blind pre-fire state with per-gun hit odds, true expected total damage, and pre-fire BLOCKED / breakdown visibility. Right now, players cannot see hit odds or LOS blocks before committing a shot, and when they do look at the summary, the math actively lies by multiplying one weapon's accuracy across the entire salvo's damage - directly undermining trust in every shot they take.
