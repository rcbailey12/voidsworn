# Round 3 UI concepts

Concept, not in game. Refs #3275. Shipyard was already done in PR 3274 and is unchanged here.

My picks are **H2** and **D2**. H2 keeps the fleet and active ship in one place without taking space from the hex board. D2 leaves the map open while still showing which routes are fights, how risky they are, and what you get.

## Battle HUD

[Battle HUD comparison](battle_hud_sheet.png) puts H1 to H3 beside [B3](../issue-3224-neon-r2-hud/battle_hud_B3.png), Ryan's round 2 pick. [B1](../issue-3224-neon-r2-hud/battle_hud_B1.png) is the runner-up reference. All three keep B3's low command deck and seat the hull inside it.

| Panel | What to compare | Close crops |
| --- | --- | --- |
| [H1](battle_hud_H1.png) | Vertical fleet rail under Your Turn, with L and R at the weapons. | [Fleet](battle_hud_H1_fleet.png) and [side markers](battle_hud_H1_side.png) |
| [H2](battle_hud_H2.png) | Fleet folded into the ship overview, with Port and Starboard written out. | [Fleet](battle_hud_H2_fleet.png) and [side markers](battle_hud_H2_side.png) |
| [H3](battle_hud_H3.png) | Horizontal fleet shelf by Your Turn, with arrows on the hull and at the matching weapons. | [Fleet](battle_hud_H3_fleet.png) and [hull arrows and weapon cues](battle_hud_H3_side.png) |

## Campaign map

[Campaign map comparison](campaign_map_sheet.png) includes [C1's left layout](../issue-3224-neon-r2-map/campaign_map_C1.png), [C2's fleet block](../issue-3224-neon-r2-map/campaign_map_C2.png), and [C3's open right side](../issue-3224-neon-r2-map/campaign_map_C3.png). The new panels keep the fleet on the left so the routes have room.

| Panel | What to compare | Close crops |
| --- | --- | --- |
| [D1](campaign_map_D1.png) | Adds the Relay objective, raider name, and separate hull and shield readouts. | [Routes](campaign_map_D1_routes.png), [fleet](campaign_map_D1_fleet.png), [Nemesis marker](campaign_map_D1_marker.png) |
| [D2](campaign_map_D2.png) | Keeps only the route decision and a compact three-ship block. | [Routes](campaign_map_D2_routes.png), [fleet](campaign_map_D2_fleet.png), [Nemesis marker](campaign_map_D2_marker.png) |
| [D2 MIN](campaign_map_D2_min.png) | Hides the ship rows. Show fleet stays in place and the routes do not move. | [Routes](campaign_map_D2_min_routes.png), [collapsed fleet](campaign_map_D2_min_fleet.png), [Nemesis marker](campaign_map_D2_min_marker.png) |
| [D2 NEM](campaign_map_D2_nem.png) | Shows the elite fight in a callout tied to the hovered node. Hover does not change the selected jump. | [Routes](campaign_map_D2_nem_routes.png), [fleet](campaign_map_D2_nem_fleet.png), [node and callout](campaign_map_D2_nem_marker.png) |

The Ashfall Hullbreakers hold this example sector. Breakthrough shows the Meridian Directorate crest because it is a raider fight. The same rule applies whenever a fight's faction differs from the holder, including either tutorial fight when it differs. The gold eclipse ring identifies High Nadir Essane's faction and the red diamond marks the Nemesis encounter. Ion season applies in every fight in the sector. Unknown Signal shows no fight and leaves the risk and reward unknown.

## Color and type

**Warm iron-charcoal**, matching [Shipyard R3A](../issue-3224-neon-r3/shipyard_R3A.png). The shared palette uses matte iron `#161513`, recessed black `#0b0a09`, raised controls `#211f1c`, warm edges `#423d36`, and bone text `#f0eade`. End Ship or Jump to Relay gets ember `#ff8a3a`. Shield readouts use Glacier `#92b8e8`. The map uses small faction marks and a separate muted red Nemesis diamond. The station, ships, and wrecks use scene light and shadow for depth.

Built-in image generation made all seven concept views and their finishing passes. Screen lettering is generated against the game's Big Shoulders Display, Barlow, and Azeret Mono references. The review captions use the actual game fonts. Full panels are 1920 × 1080 including review footers. Each comparison row has 720 px of artwork. Close crops are cut at the 1920 × 1080 artwork scale.

## Prompts

<details>
<summary>Battle HUD prompts</summary>

Each first pass combined the shared prompt with one variant, using B3 and Shipyard R3A as references. Each finish used that panel's first pass.

```text
FIRST PASS
Shared instructions
Use case: ui-mockup for Embers of the Hollow Sun, a playable-looking
sci-fi hex fleet tactics PC game concept. Create one full-bleed 16:9
1920x1080 landscape screenshot, not a sheet. First reference B3 is the
composition to refine: open 3D battlefield atop a simple straight full-width
bottom command deck; second reference R3A Shipyard is the exact warm
iron-charcoal visual vocabulary, font appearance and physical panel depth, not a
layout reference. Match the fonts visually: condensed Big Shoulders Display titles,
readable Barlow body, Azeret Mono telemetry. Matte opaque iron-charcoal #161513 faces,
near-black #0b0a09 recessed wells with shadow, raised #211f1c controls with crisp
top catches, restrained hairlines #423d36, warm ivory #f0eade. One ember orange
#ff8a3a control only: END SHIP. Pale glacier blue is for shields
only. No frosted glass, neon glow, rounded pills, gratuitous ornamental lines,
bracketed FLANK abbreviations, or jargon shorthand. Dramatic true rendered depth, warm
grazing light over a large orbital station on the right, debris
in several depth planes, small bronze warships firmly in the hex
plane with believable lighting rather than floating as flat icons. Readable
foreground, subdued receding hex grid. Simple four-zone low B3 command deck:
Ship Overview, Weapons, Target, Orders. Top-down bronze hull with a clear
prow and thrusters, fully seated inside its recessed well, no overhang.
Hull faces screen right in that overview: port above, starboard below.
Render the following text exactly and no invented copy: top "ROUND
2", "YOUR TURN", "ASHFALL HULLBREAKERS"; ship "RESOLVE OF THE REACH", "Hull
220 / 220", "Shield 60 / 60", "Move 0 / 3";
weapons keep two Heavy Sear Battery rows each with "Range 2
to 3", plus "Oath Lance", "Spark Flak"; target "HULLBREAKER RAIDER", "Blocked
by station", "Prow shield 9 / 9"; order controls "END SHIP",
"Brace", "Surge", "Turn left", "Turn right", "Fire for Effect", "Undo". YOUR
FLEET must clearly group "Resolve of the Reach" / "Acting", "Cinder
Vow" / "Ready", "Cold Watch" / "Ready". Only one fleet group,
no orphan ticker. Keep an inset ten-pixel margin for composition safety.

H1
Variant H1: under the top-left YOUR TURN panel place a compact
attached vertical left-side rail titled YOUR FLEET, exactly three clean rows
with small ship silhouettes and readable state, preserving an open center.
In Weapons use big plain L and R in small square
markers, L on the first Heavy Sear Battery row and R
on the second. Do not also spell out Port or Starboard.
Bottom is an unbroken low four-zone deck with the recessed hull
inside.

H2
Variant H2: fold the fleet into the lower-left Ship Overview, so
a recessed top-down hull bay and three condensed state rows share
one wide enclosure titled YOUR FLEET; no side rail or top
fleet panel. Show the two broadside weapons with PORT and STARBOARD
as the distinct readable side marker at the far left of
their respective weapon rows. No L/R marker or arrows. Keep the
other three zones and the horizon of the dock straight; widen
the overview if needed.

H3
Variant H3: attach a compact horizontal YOUR FLEET command shelf directly
under YOUR TURN in the upper left, three short ship slots
side by side with names and states, leaving the lower command
deck flush. In the lower-left ship overview place two clear ivory
direction arrows anchored to opposite sides of the top-down hull at
its gun mounts; first points out to port (up) with a
solid head, second out to starboard (down) with an outline head.
Repeat the matching arrow glyphs at the beginning of the two
corresponding Heavy Sear Battery rows. Do not write L/R or PORT/STARBOARD
on this variant.

FINISH
Shared instructions
Use case: precise-object-edit. The input is the full 16:9 concept screenshot.
This is a surgical finishing pass on the input, not a
redesign. Keep exactly the same layout, size, text, battle artwork and
framing, panel locations, order names and action, font style, and warm
matte physical depth. Specifically fix the active fleet row color: remove
all orange from Acting text, active row border, highlight bars and
badges, top left Turn panel accents, and any player-selected hex outline
(not the ship lights). Use warm ivory, white steel, or neutral
dark-grey for each. Selected ship remains clearly indicated. Keep all ordinary
environmental light and Shield blue intact. END SHIP remains the only
vivid ember-orange UI element. Blocked by station can be muted brown-grey.
Preserve the current composition everywhere else.

H1
Keep the attached left vertical fleet rail and exact L and
R square weapon markers.

H2
Keep the fleet folded into the bottom-left ship overview and the
PORT and STARBOARD markers on the weapon rows. Put 'Move 0
/ 3' next to the flagship hull and shield values at
a readable size if there is room.

H3
Keep the horizontal fleet command shelf and the two clear opposed
arrows on the bronze hull in its well, and the matching
arrows on the corresponding weapon rows.
```

</details>

<details>
<summary>Campaign map prompts</summary>

The first passes used C1, C2, C3, and Shipyard R3A as references. The D1 finish used the first D1 render. The D2 finish and both states used the same first D2 render. The crest pass used each finished panel as its own reference.

```text
FIRST PASS
Shared instructions
Use case: ui-mockup. One polished 16:9 full-bleed PC game concept screen,
Campaign Map for Embers of the Hollow Sun. Reference images in
order: C1 for top-left sector header and bottom-left split route list;
C2 for fleet block structure; C3 for empty right edge and
less visual clutter (do not carry over its Nemesis portrait); R3A
Shipyard for exact shared warm iron-charcoal palette, gaming typography and layered
depth. No extra borders across the screen. Put the fleet block
in the upper-left zone directly below the header, above the anchored
bottom-left route list, to keep the right completely open; tiny MAP
KEY and SAVE & QUIT may live at top-right. Put the
next three route nodes near center-left and their thin branching lines
receding to distant nodes toward the upper center-right. Open cinematic space
from 73% width onward, with only a dark eclipsed body, soft
distant star dust and occasional out-of-focus wreck foreground debris. Show real
depth: one near bronze three-ship formation at "Your fleet is here",
angled miniature relay along route 1, distant wrecks and several tiny
restrained unlabelled future nodes. Network remains sharply readable with subdued warm
bone lines, only selected route 1 gets strong BONE (not orange)
line and squared marker. Exact first-hop names and number: 1 Relay,
2 Breakthrough, 3 Unknown signal. Only the 2 Breakthrough fight is
from another faction: add the small distinct Meridian Directorate crest beside
THAT node (muted steel-blue five-point network pentagon with five small round
vertices and a silver arrowhead in the center, no glow); do
not put it on holder fights or unknown signal. Put one
tiny subdued wine-red Nemesis diamond only on future upper-mid node, not
a permanent pane, no portrait, no prose about Nemesis in this
default state. Faction badge and Nemesis diamond separate. Add bevel/catchlights to
square physical panels, large recessed route rows, dark cast shadows, subtle
material grain. Exact R3A matte panel color #161513; wells #0b0a09; button
surface #211f1c; separators #423d36; warm-bone typography #f0eade. One ember-orange #ff8a3a next-action
button only, JUMP TO RELAY. Pale Glacier blue #92b8e8 only on
shield bars; no neon glow, frosted glass, pills, lens flare, browser-style
cards or garbled jargon. Approximate the game's Big Shoulders Display headings,
Barlow body, Azeret Mono numerals. Render words accurately and large, no
other labels. Exact required top-left words: "JUMP 1 OF 7", "OLD
BATTLEFIELD", "Held by the Ashfall Hullbreakers", "This sector: shields recharge 25%
slower in every fight". Bottom-left exact words: "1 RELAY", "Fight ·
Low risk", "Reward: a perk from Kharon", "2 BREAKTHROUGH", "Fight ·
Low risk", "Reward: a perk from Astra", "3 UNKNOWN SIGNAL", "No
fight · Risk unknown", "Reward unknown", "JUMP TO RELAY". Fleet exact
words: "YOUR FLEET", "Hide fleet", "COLD FURY", "EDGE OF WINTER", "BLACK
ANVIL". Retain 3 individual rows with hull values "135 / 135",
"98 / 98", "50 / 50". No other text in map
except "Your fleet is here" and the three first hop names.

D1
Variant D1: a little more shown. A substantial recessed Fleet block
with hull and Glacier shield bars, silhouettes, readable "Hull" and "Shield"
labels, plus compact "157 credits" and "Command points 6 / 10".
Small rectangular Hide fleet control in fleet heading. Place a quiet
line "Hold the relay for 3 rounds" under the selected Relay
row, and place "Meridian Directorate raiders" as a second muted line
beneath the Breakthrough row along with tiny repeated Meridian crest. Compact
top-left and lower-left UI groups where middle has some dark space.
Active route picked via an ivory left bar, never an orange
outline.

D2
Variant D2: leanest. Left column about 27% screen width. Tiny compact
3-row recessed Fleet block under the sector header with side-by-side small
silhouettes and single number pair, instead of extra headings, credits, or
other details. Fleet header is YOUR FLEET with the rectangular Hide
fleet control at its right. Lots of clear space between the
fleet and the route list anchored to lower-left. Each of the
3 route rows uses only its name, fight/risk, reward. No extra
objective lines. The map opens up right of the left column.
Normal map, with no details card open.

FINISH AND STATES
Shared instructions
Use case: precise-object-edit. Input is the completed 16:9 campaign map concept.
Preserve the screenshot exactly, pixel for pixel as closely as possible,
including framing, artwork, ships, wrecks, map geometry, positions of every node,
layer depth, panel sizes, body copy, fonts and HUD arrangement. Do
not redraw a different map. Across all states clean up the
UI colors only: keep the deep warm charcoal panels with physical
depth, make ALL small persistent edge catches and borders plain neutral
warm ash or warm ivory, NOT orange. Make the thin sector
progress bar, the numbered node chip borders, and the selected route
row trim ivory. Use only the existing big JUMP TO RELAY
button for vivid ember #ff8a3a. Keep the tiny Nemesis diamond subdued
wine red (not orange) and keep the Meridian steel-blue pentagonal crest,
separate. Preserve the environmental bronze light, eclipsed sun and shield blue.
Preserve ALL exact displayed labels including the three route risk and
reward lines, sector effect line and fleet names; do not add
letters or badges unless requested below. The reference is a 16:9
image, so output a single exact 16:9 image.

D1
Input variant D1. Keep the expanded more-information YOUR FLEET block and
the three distinct ship rows, and everything else the same, but
replace the Relay row's "Hold the relay for 3 rounds" with
"Hold the relay unopposed for 3 rounds" verbatim. Keep the small
Meridian crest both on its node and in the Breakthrough route
row.

D2
Input variant D2. Default state. It is important to keep the
existing full-height screenshot and the three-row expanded fleet. Make no other
changes except the neutral UI color cleanup. No Nemesis text or
popover, only its tiny red diamond on the existing future node
around two thirds of the image width from the left and
one fifth height from the top.

D2MIN
Input variant D2. Change only the fleet block just below the
sector heading: hide the three ship rows entirely and remove that
portion of the panel, letting the same empty dark space show
behind it. Retain only a single short header-height bar in the
same place that says "YOUR FLEET (3)" with button "Show fleet"
at right. Do not shrink, move or reflow any other block.
Bottom-left route list and jump button stay locked in place, the
rest of the map is the same and there is no
Nemesis popover.

D2NEM
Input variant D2. Hover state. Keep the same expanded fleet block
and same Relay selection and all nodes in the same location.
The one change to the layout: hovering the tiny wine-red diamond
over the future node at two thirds width, one fifth height
opens ONE small contextual popover tethered to that diamond with a
short thin muted red leader. Place the popover just above/right of
the node without covering the next route or the right edge.
Draw it as a rectangular matte-charcoal label roughly 19% of screen
width, with a thin muted red left rule. Its exact three
lines are "NEMESIS", "HIGH NADIR ESSANE", "Elite fight here". No portrait,
no Dossier button, no hunt clock. It must clearly point to
the existing diamond. Do not relocate the diamond or add a
second marker. JUMP TO RELAY is still the only orange button
since hover did not change the selected route.

ECLIPSE CREST PASS
Shared instructions
Use case: precise-object-edit. Same single landscape gameplay concept input. One very
precise tiny UI correction only. There is a single existing orange-red
hollow diamond Nemesis marker above a tiny ship node in the
upper half of the map. Add a SECOND distinct tiny icon
directly next to that node, 24 to 28 pixels diameter, on
the left of the red diamond. The new icon is the
Eclipse faction crest from the game, NOT another diamond: a perfect
round almost black disc with a thin closed pale gold circle
around the dark disc and a short thin ivory highlight on
the rim, like a simple flat ring-eclipse heraldic icon. No glow
or aura. Avoid overlap, keep the red diamond and its exact
location, height and size. The crest is visually separate from the
diamond. The existing blue pentagonal Meridian crest by Breakthrough is another
faction: keep it unchanged. Keep EVERYTHING else identical, especially exact spelling
of all labels, sheet composition, scene, ships, map node geometry, selected
ivory Relay line, fixed bottom-left routes block, color palette and only
one ember action. The caller wants a surgical edit to 28
pixels of one part, not a different map.

D1
Preserve the expanded Fleet block with separate labeled Hull and Shield
bars. Do not add text around the Nemesis diamond.

D2
Preserve the compact expanded Fleet block with Hide fleet, and no
Nemesis hover open. Do not add text around the marker.

D2MIN
Preserve the collapsed YOUR FLEET (3) strip with Show fleet and
no ship rows, and no Nemesis hover open. Do not add
text around the marker.

D2NEM
Preserve the callout NEMESIS / HIGH NADIR ESSANE / Elite fight
here in its exact place and its red leader. Crest goes
left of diamond on the node, not inside callout. Preserve the
expanded fleet with Hide fleet.
```

</details>
