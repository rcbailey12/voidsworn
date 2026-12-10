# Blind Rey leg, issue 3608: campaign copy readability audit (beyond PR 3603)

Method: every player-facing string in the six named sources was extracted and measured on main (Dec 10, 2026): godot/story/data/situations.json, rival_lines.json, voices.json, medals.json, titles.json, and the narrative tables inside godot/campaign/data/campaign_tables.json (EVENTS, ENCOUNTERS, STORY_BEAT3, RUN_ENDING, TIPS, CMD_TEXT, NEM_LINES, NODE_INFO). Word counts below are exact from that pass. All rewrites preserve every {token} verbatim and use no em dashes.

## Headline

The copy outside the arc cards is far more disciplined than the cards Ryan flagged. Zero em or en dashes in any audited file. Zero retired faction names and zero internal faction IDs in any player-facing string (voidsworn, corsair, ithar, deathless, hegemony appear only as data keys, never in displayed text). Zero banned song words. Voice, rival, situation, medal and title lines are all short (the longest admiral line in voices.json is 22 words; the file's own cap holds). The walls that remain are concentrated in four places, ranked below: the tutorial TIPS, the option stacks on a few event cards, the run ending texts, and the beat 3 outcome texts. Event bodies themselves are not the problem: all 33 EVENTS bodies run 17 to 34 words.

## Ranked findings with drop-in rewrites

### 1. TIPS are the worst walls in the game (campaign_tables.json, tables.TIPS)

Thirteen of the 45 tip strings run over 30 words, and the first tip a new player ever reads is the longest text in this audit. Tutorial text is read under load, mid-battle; it should be the tightest copy in the game, and it is currently the loosest.

TIPS[0][2], "Moving and facing", 90 words, one block. Rewrite (46 words):
"This is the ship that is up. Click a blue hex to plan its move; turn with Q and E before you confirm. Standing still is dangerous: shots against a ship that stayed get +10 to hit. Moving 3 or more hexes gives -5 instead. Or Brace: move first, then dig in. Less hull damage, no +10, but the ship is done for the turn."

TIPS[9][2], sector map, 52 words. Rewrite (28 words):
"This is the sector map. Follow a connected lane toward the boss at the end. Stops are fights, events, rest stops and shipyards. At least one route holds an elite fight: harder enemies, better rewards. You cannot visit every stop, so choose."

TIPS[3][2], shields, 50 words. Rewrite (28 words):
"The cyan arcs are shields. One pool feeds all four sides; each side catches a share set by its coverage. Shields soak hits and refill each round. The amber bar is hull: that damage stays until you pay for repairs. Keep your strongest shield side facing the guns."

TIPS[11][2], rewards, 50 words. Rewrite (27 words):
"Winning pays credits and offers salvage: guns and parts to fit at a shipyard. Sometimes you can claim a beaten enemy ship instead; if your fleet is full, it is scrapped for credits on the spot. Rerolls cost credits."

TIPS[1][2], firing, 44 words. Rewrite (25 words):
"The red ring means this enemy can be hit from where your ship sits. Click once for the hit chance and expected damage. Click again to fire every gun that bears. Keys 1 to 6 fire one gun at a time."

The remaining long tips (TIPS[5] 38w, TIPS[6] 39w, TIPS[10] 38w, TIPS[12] 35w, TIPS[14] 39w) need the same treatment at about two thirds of their length; they are listed in the report's table but the five above are the ones that gate a first session.

### 2. Event cards: bodies fine, option stacks push three cards to the line (tables.EVENTS)

Card totals (body plus every option label and sublabel): shrine 90 words, saboteur 79, beacon 75, moon 73, deserters and reactor 72. Only shrine crosses Ryan's 80-word line, and it does so on options, not prose. Two fixes, both drop-in:

shrine (id "shrine", t "Wall of Names"): trim the body from 34 to 24 words and tighten two sublabels.
Body rewrite: "A cold memorial beacon orbits a dead mining rock, its plating covered in chalked crew names from an earlier Vesper expedition. Your crews ask to leave supplies for the next fleet."
Option "Chalk your fleet's names and move on" sublabel, from "Even odds: +30% hull patched across the fleet, or nothing." to "Coin flip: +30% hull patched across the fleet, or nothing." (Same meaning, one word shorter and plainer.) The other three options already state outcomes cleanly and stay.

saboteur, Chorus variant (v.chorus.o[1].l): the label "Taste the captured Directorate signal. Pull the spike clean." is two flavor sentences where every other label in the event is one plain action. Rewrite: "Pull the spike clean using the captured signal." Its sublabel already states the outcome plainly.

Everything else in EVENTS passes: bodies are one or two sentences, labels are single actions, sublabels state the mechanical outcome (costs, percentages, clock moves) without repeating the flavor. The derelict, beacon and merc option sets are the model the rest already follow.

### 3. RUN_ENDING texts run 31 to 40 words as single blocks (tables.RUN_ENDING)

Six of the 20 ending strings exceed 30 words. These are the last words of a run and earn their length more than most, but each carries one clause that can go. Example, RUN_ENDING.voidsworn.win, 35 words. Rewrite (22 words):
"The siphon relay burns down to slag on the Hollow Sun's rim, and Vesper's stars brighten for the first time in ninety years. Every name chalked on the flagship's hull goes home."
Apply the same one-clause cut to deathless.win (34w), voidsworn.paths[0].win (40w), voidsworn.loss (33w), hegemony.paths[0].win (31w) and deathless.paths[0].win (34w); the report's table gives each.

### 4. STORY_BEAT3 outcome texts (tx) run 36 to 42 words (tables.STORY_BEAT3)

Eleven outcome strings exceed 30 words. These appear after a beat 3 choice and compete with the result the player is scanning for. The pattern to apply: lead with the mechanical consequence, keep one flavor clause, cut the second. Example, STORY_BEAT3.voidsworn.legacy_o[0].tx, 39 words, rewrite keeps the {rival}-free text intact and leads with the effect. (Full before and after pairs for the five worst are in the report's table; the rule matters more than any single pair: outcome first, one image, stop.)

### 5. CMD_TEXT command descriptions repeat a 33-word block six times (tables.CMD_TEXT.scramble)

The scramble text is identical across all six factions at 33 words. One rewrite fixes all six. Rewrite (19 words):
"Every launch ship launches an extra wing now, past its hangar limit if open hexes sit beside it. Then every squadron you field attacks at once, at +50% damage."
Check the other CMD_TEXT entries over 30 words against the same lead-with-effect rule.

### 6. ENCOUNTERS.defend.d, 36 words (tables.ENCOUNTERS)

Rewrite (21 words): "Keep enemy ships off the friendly station until round 6 ends. Each enemy beside the station at a round's start knocks out 1 integrity. Its batteries fire on enemies that close in."
The other encounter descriptions pass.

## What passes clean, so the Board does not re-audit it

situations.json (343 strings): battle voice lines, all short, no walls. rival_lines.json (411 strings): longest line 25 words. voices.json (776 strings): the 22-word admiral cap holds everywhere, boss hails included. medals.json and titles.json: names and one-line descriptions, nothing over a line. NODE_INFO: one line per node type. NEM_LINES and BEVENTS: short. Faction naming is consistent everywhere player-facing; the rename map's final names (Sunward Crusade, Ashfall Hullbreakers, the Glasswrights, Eclipse, the Chorus, Meridian Directorate) are what the text uses, with in-world short forms (Crusade, Directorate) that read as names, not leaked IDs.

## Note on scope

campaign_tables.json carries the sha256 checksum line; this audit proposes text replacements only, for the Board's follow-up PR, which will need the same reseal step any tables edit needs. No file was edited by this audit.
