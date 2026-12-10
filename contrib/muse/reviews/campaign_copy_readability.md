# Campaign copy readability audit (issue 3608, chaired synthesis)

Panel: Rey blind leg first, then DeepSeek, Grok and Hydrogen legs (filed under legs/). The Qwen seat is recorded empty: no Qwen leg ran for this job. Ryan's Flash seat is filled by Hydrogen under the standing substitution. Scope: all player-facing campaign copy outside godot/story/data/arcs/*.json and campaign_ui.gd (both handled by PR 3603): situations.json, rival_lines.json, voices.json, medals.json, titles.json, and the narrative tables in campaign_tables.json. Every string was extracted and measured on main, Dec 10, 2026. All rewrites preserve {token} placeholders verbatim and contain no em dashes. No files were edited; this report is the drop-in source for the Board's follow-up PR (which will need the tables reseal step, as with any campaign_tables.json edit).

## Headline

The copy is much cleaner than the arc cards Ryan flagged. Zero em or en dashes in any audited file. Zero retired faction names and zero internal faction IDs in any player-facing string (voidsworn, corsair, ithar, deathless, hegemony appear only as data keys). Zero banned song words. The voice files are disciplined: voices.json's 22-word admiral cap holds across all 776 strings, rival_lines.json tops out at 25 words (411 strings), situations.json battle lines are all short, medals and titles are one-liners, and the rest of the tables file (PERKS, MODULES, RELICS, BOONS, PATRONS, ARCHETYPES) has nothing over 30 words. What remains is structural, and the panel converged on the ranking below: the chair's blind ranking (tips first) was overturned by DeepSeek and Hydrogen on the owner's trigger and on frequency, and the chair adopts the rerank. Grok's dissent (tips first) is recorded in its leg.

## Ranked fixes

### 1. EVENTS: the wall is the option stack, not the body (tables.EVENTS)

All 33 event bodies run 17 to 34 words; no body is a wall. The density is in the stack: title plus body plus three or four options, each with a label and a sublabel, totals 90 words on shrine, 79 on saboteur, 75 on beacon, 73 on moon. Two fix types:

(a) Trim the worst stacks. shrine (t "Wall of Names"): body from 34 to 24 words: "A cold memorial beacon orbits a dead mining rock, its plating covered in chalked crew names from an earlier Vesper expedition. Your crews ask to leave supplies for the next fleet." And its gamble sublabel from "Even odds: +30% hull patched across the fleet, or nothing." to "Coin flip: +30% hull patched across the fleet, or nothing."

(b) Fix the sublabels that restate flavor instead of stating the outcome (found by the chair's structural pass, the category all three legs demanded):
- mutiny and its variants: "Grumbling stops and the watch resets." (and the deathless, corsair and ithar equivalents) state no mechanical outcome. Rewrite pattern, telegraphic: name the actual reward in +X form; the flavor can stay in the body.
- storm, "Plot a wide detour (40 credits)": sublabel "Spend extra reaction mass to go around cleanly." restates the label. Replace with the outcome (safe passage, no encounter) in plain words.
- seer, "Answer in formal optical code": the outcome ("gifts the salvage outright. No refit lost.") sits behind a flavor sentence; lead with the outcome.
- saboteur, Chorus variant option label: "Taste the captured Directorate signal. Pull the spike clean." is two flavor sentences where every sibling label is one plain action. Rewrite: "Pull the spike clean using the captured signal."

Variant drift was audited per card per faction (DeepSeek's condition for signing EVENTS): the longest variant body in the file is 33 words (merc, deathless and ithar variants, base 31); drift over base is +1 to +4 words in exactly 7 cases (derelict ithar and deathless 25 to 28, merc deathless and ithar 31 to 33, reactor chorus 21 to 22, veterans deathless 27 to 29, veterans corsair 27 to 31). No variant is a hidden wall. The follow-up PR should still trim veterans.corsair back toward its base.

Guardrail adopted from DeepSeek for every rewrite in this section: keep the trigger, timing and condition wording, not just the numbers; no uniform halving of sublabels; never drop a cost or a gate to shorten a label.

### 2. TIPS: the longest single texts in the game (tables.TIPS)

Thirteen of the 45 tip strings exceed 30 words (a fourteenth sits at exactly 30); the first movement tip is 90 words in one block, the longest player-facing text in this audit. DeepSeek's coverage point is adopted: rewrites are provided for all of them, not just the five worst. The five worst (from the blind leg): movement 90 to 46 words, sector map 52 to 28, shields 50 to 28, rewards 50 to 27, firing 44 to 25, each keeping every mechanical number, threshold and key binding. The remaining eight over the line, plus TIPS[8] at exactly 30:

- TIPS[2] rounds, 39 to 30: "Ships act one at a time, alternating sides, until every ship has gone. That is one round. Space ends this ship early; Tab jumps to the next. A ship with nothing left ends itself."
- TIPS[5] reinforcements, 38 to 24: "More enemy ships are coming. They arrive at the map edge; a banner names the ship and flashes where it entered. New arrivals act in the normal turn order."
- TIPS[6] ram and board, 39 to 29: "Up close, two more attacks open up. X rams an enemy dead ahead. G boards an enemy beside your ship. Win the boarding and that ship is yours for the rest of the fight."
- TIPS[7] command, 32 to 25: "Your admiral's Command fires once per battle. It grows stronger each round you wait, and each time you lose a ship. The button glows gold while it is ready."
- TIPS[8] objective, 30 to 24: "The bar at the top shows this fight's goal. If the goal is not wiping the enemy out, completing it wins the fight even with enemy ships left."
- TIPS[10] nemesis clock, 38 to 28: "The clock at the top fills as you win fights and make loud choices. When it runs out, the Nemesis catches up and the fights ahead get harder. Side stops pay, but they fill the clock too."
- TIPS[12] shipyard, 35 to 26: "Here you spend credits to repair hull damage, refit (swap guns and parts between ships), and buy ships. After a boss fight you regroup here before the next sector."
- TIPS[13] run end, 32 to 26: "The run is over, and that is expected. Your faction keeps what losing taught it: renown, core progress, and your admiral's lessons carry into the next run. Ships and credits do not."
- TIPS[14] threat, 39 to 30: "Between runs, spend experience on your admiral's skill tree. Threat is a difficulty you set: each point gives +2 XP to the admiral you fly and +1 to your faction's shared pool, and makes the run harder."

Hydrogen's formatting point is also adopted as a recommendation to the Board: if the tip UI can break a tip into a rule line plus modifier lines, that buys more scannability than any further word cuts. That is a UI call for the Board, not a copy change.

### 3. STORY_BEAT3 outcome texts: lead with the effect (tables.STORY_BEAT3)

Eleven outcome (tx) strings exceed 30 words, up to 42. The rule for the follow-up pass: the mechanical consequence first, one flavor clause, stop. Two worked examples:
- hegemony legacy_o[0].tx, 36 to 24: "Round one: your synchronized fire lags without live telemetry. In exchange, every officer drops off the Meridian net at once, and the crews hear their admiral speak without a Registry timestamp for the first time."
- ithar legacy_o[0].tx, 38 to 25: "You enter the lens's orbit knowing the exact firing blind spot that killed the first voyage. The cost: {rival} spots your wider approach early, the vector your ancestors paid for with their ships."

### 4. Command and ability descriptions (tables.CMD_TEXT, ABILITIES, LINEAGE_TREES)

- CMD_TEXT.scramble is a 33-word block repeated identically for all six factions. One rewrite fixes all six, 33 to 19: "Every launch ship launches an extra wing now, past its hangar limit if open hexes sit beside it. Then every squadron you field attacks at once, at +50% damage." Grok's floor warning is noted: do not cut command text below the point where the condition survives.
- ABILITIES.launch.d, 45 to 30: "Carriers start with wings in flight. Wings move and fight on their own each round. At round start, each ready carrier replaces one lost wing if an adjacent hex is open and spares remain; replacements fight from next round, one spare per hangar slot."
- LINEAGE_TREES node descriptions: 10 strings over 30 words (up to 39), dense mechanical prose written as lowercase continuations. Same lead-with-effect rule; no rewrites drafted here because each description pairs with its node name at render, and the Board should confirm the pairing before copy is cut.

### 5. ENCOUNTERS.defend.d, 36 to 21 words (tables.ENCOUNTERS)

"Keep enemy ships off the friendly station until round 6 ends. Each enemy beside the station at a round's start knocks out 1 integrity. Its batteries fire on enemies that close in." The other encounter descriptions pass. NEM_LINES (13 strings) and NEM_VOICE (319 strings, one at 33 words) pass.

### 6. RUN_ENDING: demoted to optional polish (tables.RUN_ENDING)

The blind leg proposed cutting one clause from each of the six endings over 30 words (31 to 40). Hydrogen refused this rewrite type outright (endings are the payoff for a long run, read at zero cognitive load, and two sentences is not a wall), and DeepSeek ranked endings last on frequency. The chair accepts both: no blanket cut. If Ryan wants a pass here, the only candidate is voidsworn.paths[0].win at 40 words, and it is a taste call, not a readability fix. The strings stay as written unless Ryan says otherwise.

## What passes clean (do not re-audit)

situations.json, rival_lines.json, voices.json, medals.json, titles.json in full; NODE_INFO; NEM_LINES; EVENT_FALLBACK; PERKS, MODULES, RELICS, BOONS, PATRONS, ARCHETYPES, WING_PERKS, MASTERY_PERKS. Faction naming is consistent everywhere player-facing; in-world short forms (Crusade, Directorate) read as names, not leaked IDs.

## Panel record

Blind Rey ranked tips first; DeepSeek and Hydrogen both reranked events first (owner's trigger, repeat frequency) and endings last; Grok held tips first and warned against cutting command text under about 20 words. The synthesis adopts the rerank, DeepSeek's guardrails and coverage demand, Hydrogen's ending refusal and formatting recommendation, and Grok's structural categories (all of which the chair then measured). Qwen seat empty.
