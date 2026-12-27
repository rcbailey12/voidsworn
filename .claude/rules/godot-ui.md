---
paths:
  - "godot/{ui,main,scenes/campaign}/**"
  - "godot/scenes/battle/battle.gd"
  - "docs/playbooks/screens.md"
---

Read the [screens playbook](../../docs/playbooks/screens.md) for layouts and picture checks.

## 9. Screens and interface

9.1 **One interface for the whole game: the Tier 3 kit on every screen; lime is retired.** Every screen (title and menus,
Settings, admiral desk, campaign map, shipyard, debrief, between-fight cards, modals, help, the rules page, key bindings and the
battle HUD) uses `godot/ui/theme/t3_kit.gd`: real depth, 60-degree chamfered frames, recessed wells and one button and control
language. That language is the ST-3 formatting Ryan liked, built as ST-4 (#3892): recessed slide switches, ticked sliders,
chamfered value boxes with thin chevrons, and one ember-edged primary action. No button wears a letter or a named key (9.3a). One accent (ember
#ff8a3a) marks the next action, and Hunter red is for the Hunter only (internal constant `HUNTER`, R575 and R589). Utility screens stay quick
and familiar, and bespoke craft goes to the identity screens (screens.md, Tier 3 check 5). Why: "Make sure that style of UI
carries through across all UI, not just those screens." (R585, Dec 13 2026); built UI needs "real depth" and is "never flat"
(R570, Dec 7 22:09 UTC); "We still need one specific UI for the game that is consistent." (R141); "Retire lime" (R191).
History: the November orders sheet (words on a smooth darkening of the scene, no panels, square corners; R137, R149, R176)
was lifted for the battle HUD by R570 and for every screen by R585. Set: Ryan (R137, R141, R176, R191, R570, R585). Ids: R137b,
R141, R149, R176a, rail-01, rail-04. Detail: docs/playbooks/screens.md "Tier 3 UI checks".
**Campaign map (Ryan's D2 pick, Dec 7 2026 22:30 UTC, issue 3224; built in issue 3809):** the map's left column is a raised
YOUR FLEET block with Hide fleet, raised route rows with an ivory left bar on the pick, and the Hunter strip only when he
matters. The ME-A MapStatusBar holds sector and jump, condition marks, purse, command points and the taught Hunter clock.
Hull outlines appear there only with the fleet folded. The region title, emblem, holder and any trial label stay unboxed
on the scrim below it (R578 "remove every card"). See docs/playbooks/screens.md "The campaign map: D2 left column".

9.2 **Avoid the AI-made look**: neon accent on dark slate, glass or frosted panels, pill buttons, identical cards, indigo to
purple gradients, glowing blurs. Why: "I really like the concept but it's getting pretty busy and it also reads as AI generated
still" (R164); his list (R174). Set: Ryan. Ids: R164c, R174c.

9.3 **Say less**: a screen holds only what its decision needs; the rest is one hover or key away; nothing is deleted from the
game, and the pull request lists every moved item. Why: "We don't need to over explain EVERYTHING in this one UI." (R177).
Set: Ryan. Ids: R177, screens-06, briefing-05, rail-05.

9.3a **Numbers are the only keys on a button; Enter and Space both confirm.** No button prints Enter, Space, Backspace, Esc,
Tab or a letter. Only 1 up on choices and routes, and a gun's own 1 to 6, stay. The key is on the button's hover and in Key
Bindings, and still works. Outside battle Enter, the number pad's Enter and Space confirm what is picked. In battle either
one plays what is planned, aimed or armed, and Space ends the ship only when nothing is; End ship keeps its own rebindable
key (G). Space bound to another order is that order's key alone, and in a text box it is a letter. A line that repeats what
the screen already shows goes ("Your fleet is here"); numbers, costs, status and lore stay. Why: "We don't need enter or
backspace or others on the UI button. Every word and explanation should be fighting for their life"; "it should be enter or
space to confirm, look at how key bindings are used for these types of games." Set: Ryan, Dec 22 2026 (R593, issue 4320),
replacing R585's keycap pills on buttons. Check: `godot/ui/test/keycap_trim_4320_check.gd`.

9.4 **Readable: nothing read below 17 px at 1080, 4.5 to 1 contrast over the brightest and darkest board, no overlaps among
the plates shown at any fleet size.** One floor, 17 (the old 12 px floor is retired). Why: Ryan asked for a readability pass (R176); text overlapped
the flagship name (R177). Set: Ryan (R176); one floor Board. Ids: rail-06, uispec-02, R136b.

9.5 **Battle screen with the BDB-2 deck and the H6-B target card.** One row at the foot, in this order: the fleet strip, the range
ruler, the orders and the right rail. The board stays clear and clickable between them. Set: Ryan, Dec 26 2026
(`UI-MOCKUPS-PACK2-V2-LOCK`, pick BDB-2, issue 4830), replacing H8-1, H8-5 and the left fleet rail.
**Glacier #92b8e8 is for shield readouts only, on every screen; the shields drawn in
space keep faction colours.** Set: Ryan, Nov 11 (R210: "Glacier pale blue", "Yes, that's right"). Replaces R3's "interface
shield bars stay cyan". Ids: R3b, plan-02. See docs/playbooks/screens.md for the layout.
**The Tier 3 battle HUD uses H6-B for enemy detail (R570).** Hover over any
ship for a small readout and click to pin the full target card with optional called shots on its silhouette. X, Esc or a
click on empty space closes the card and keeps the plan (Ryan, Dec 8 09:05 UTC: "H6b for enemy ship info but there should
also be a way to click to close"). No circle or ring around the target (09:15 UTC).
The pinned Target Card has no Fire button. A second click on the picked, aimed ship commits the whole plan (9.17a).
Clicking an aimed ship with its card closed reopens it. A second click on an enemy with no shot planned closes its card.
The orders' big hex plays the plan and shows no key (9.3a). It keeps one place and is grey with its reason when nothing is
planned. The End Ship button never leaves the right corner, and one of the two is ember at a time (9.1). An armed gun shows
its name, how to aim it and an All guns control over the ruler (Ryan, Dec 17 2026, Playtest 4, issue 4073).
Every ship's shield is one ring round its hull, never a facing (R246). Chorus and Eclipse hulls have none, so they get no ring.
A gun row shows its reach in hexes under the target's notch, its arc on a dial, its odds and its damage. Ember marks the guns in
the volley, gold the damage a gun can do now, and a dashed rim a gun out of arc. The enemy card stands over the ruler and
never covers it. An open Battle Plan covers no part of the deck, the Log's line or the enemy card, and opening the Log puts it away.
The round and `3 / 4 to act` stand on the right rail on your turn. The enemy's turn
keeps its round and its own count at the top left.
The old deck stays in the code until Ryan has played this one. It shows only in a window too narrow for the new one (under 998
design px).

9.6 **In battle, faction colour never touches names, plates, bars or panels; the enemy faction is its crest and plain name.**
Why: one UI with faction colour only as a small accent (R141). Set: Board (R125). Ids: R125b, uistyle-06.

9.7 **One UI scale law, k = clamp(height / 1080, 0.6, 2.2) times the player's UI scale, in ui_scale.gd only.** Why: six copies
disagreed. Set: Board (R136). Ids: R136a, uispec-01.

9.8 **Comfort settings (UI scale, reduce motion, reduce flashing) are reachable mid-battle; the developer surface hides behind
a dev flag.** Set: Board (R125). Id: R125a.

9.9 **Opening a screen never changes the run or the save.** Why: Muse found a draw call that created a record (PR 349). Set:
Board. Id: screens-11.

9.10 **Options first, then build**: anything new in look is shown as two or three options, Ryan picks, then it is built.
Why: "Options first, then build" (R167); "every step" of the redesign shows distinct options (R137c). Set: Ryan. Ids: R137c,
program-01.

9.11 **Torpedoes fire now: they fly and land in the same activation as any gun, after a heavy flight of about 1.5 s, and
show their hit chance like any gun.** No lane on the board, no hex aim, no parked torpedo and no strike at the next turn; point
defence and screening wings still get their chance to shoot a salvo down. Why: "i really dont like the way torpedoes look today
and how they act. the arrow lines, the delay, etc. it's not intuitive, it doesnt fit the vibe, UI or graphics of the rest of
the game" (Nov 20, 17:59 UTC); he picked TP-B "Fire now" over a lock-on and a cleaner lane (18:46 UTC). Set: Ryan, Nov 20.
Id: R364 (replaces R76b's lane and next-turn strike; the visible flight and the clear hit or miss stay).

9.12 **The run debrief shows, in order: headline, first loss, what this run bought, the heir, the recap, the next run, exits.**
Why: a run is meant to be lost; the debrief names what the death bought (contrib/opus/briefs/debrief_spec.md). Set: Ryan
(R137a). Id: debrief-01.

9.13 **After a battle: one prize screen, one confirm; a prize may open for detail before the confirm.** Set: Ryan (R23, R216).

9.14 **Keep every ship reachable from the battle HUD when the fleet outgrows its space.** The fleet rail pages when
it fills. Hover gives the full name and health. This replaces E1's "and N more" hover (R220, Ryan: "yes that's fine"). Why: a
large fleet can outgrow the available space, but the rail is also how the player picks a ship. See issue 1021.

9.15 **The start screens (title, Settings, Credits, faction and admiral, flagship aspect, Progression, Lineage, Help) build
from one kit, godot/ui/theme/orders_kit.gd, on glass_shell's orders sheet.** One font set (Big Shoulders Display heads,
Barlow words, Azeret Mono figures), one ember primary per screen with quiet secondaries, labels that wrap inside their
container, rows with one control column, cards whose actions line up, the Back left and the primary right, and the ui_*
sounds on hover, press, back and confirm. Esc goes Back on every start page. The player's UI scale is never capped: a layout
fits 831 design pixels tall (Larger at any 16:9 window) instead. Why: the start flow mixed three font sets and every screen
built its own widgets (Neon front-end audit, Nov 19; R333 cohesion), and Ryan: "the title screen is SUPER basic,
faction/admiral selection is also very basic and also formatting looks odd and not lined up". Set: Board under R333 (issue
1217). Detail: docs/playbooks/screens.md section 2.

9.16 **The game is mouse and keyboard only: no controller play in battle or on the map.** Menus may keep their arrow-key and
Enter focus. Why: Neon's player audit (Nov 21) found menus promise controller focus while battle and map have no gamepad
input; Ryan scoped the game to mouse and keyboard. Key rebinding, a colorblind mode and an in-game rules reference are later
work (issue 1454). Set: Ryan (R380).

9.17 **A ship's move and turn can be undone until it does something that cannot be taken back** (fires, rams, boards, uses
an ability, leaves by an exit edge, or ends its activation). Why: a misclick in a permadeath game should not cost a ship
(Neon player audit, Nov 21). This is a Godot rule (3.1). Set: Ryan (R376, issue 1450).

9.17a **A player ship's turn is planned on its ghost, then committed, and plays out as one event.** Clicking a blue hex moves
the ghost there, Q and E turn it, and clicking an enemy aims every free gun that bears from the ghost (a second enemy takes
the guns still free). Fire only with the bottom orders deck's Fire button, the Enter or Space hotkeys, or a second click
on a picked, aimed target with its card open. The pinned Target Card has no Fire button (Ryan, DD14-DESIGN-LOCK, B12B).
For a move with no shots planned, a second click on the planned hex commits the move. Only at commit do the move and every planned volley reach the rules as one command.
They play as one event, with the guns turning onto the first target while
the hull brakes (issue 1581). Backspace takes back the plan's last step; with no plan open it still undoes a move already
made (9.17). A turn in place commits through the rules' own rotate (so a skill's free turn or a free pivot is spent
there, at the commit), a move through the rules' move. A shot the move made impossible is dropped with a message, never silently. Each ship plays out right after its
commit (not the whole fleet at the end of the turn); the old instant move-and-shoot is gone; enemy activations play the same
way. UI only: no rule changes, and firing still ends movement for every ship except Glasswrights (R396). Why: Ryan, Nov 22
2026: "you see the firing options at your destination and make your firing decisions ... then it actually moves and
happens", "Which lines up with undo"; picks 1a, 2a, 3b, 4b, 5a ("Maybe we test 1b down the line but not now"). Set: Ryan
(issue 1589). Detail: docs/playbooks/screens.md, "Planning a ship's turn".

9.18 **A campaign battle saves at the start of each round and resumes there**, with Save and Quit to title in the battle
menu; the snapshot clears when the battle ends. Why: a crash or a real-life interruption sent a 20 minute boss fight back to
round 1 (Neon player audit, Nov 21). Set: Ryan (R378, issue 1451).

9.19 **New boss and build-variety content is options first** (9.10): bosses are one difficult single-phase fight with no
second phase, and only the boss's death wins a boss fight (R440, issue 1885); capstone perks, relics, admiral command twists and own Glasswright and Chorus abilities
come as a design pack first (issue 1453). Set: Ryan (R377, R379, R440).

See [issue 4581](https://github.com/rcbailey12/voidsworn/issues/4581) for Ryan's `UI-BIBLE-LOCK-1` picks.
Rules 9.20 and 9.21 apply the feedback in `docs/RYANS_BAR.md` items 16 (Playtest 9), 17 (Playtest 8) and
19 (icons and fonts). Item 18 is R593.

9.20 **Picture, line, hover; one E3 stat pill grammar for every decision.** Every choice, stat and condition reads in three
steps, in this order: the icon and the framed figure first, a line of six words or fewer second (only what the figure
cannot say), and the full rule on hover third. A deciding figure sits in `Kit.stat_pill(value, caption, tone, icon_id, k)`
or `Kit.icon_chip(icon_id, value, label, tone, k)`, both baked on the authored `t3_pill` 9-patch (recessed `#141920`
face, 1 px steel rim, 60-degree hex chamfer), tagged `set_meta("t3_e3_pill", true)` so invariant tests find them.
Six tones live in `Kit.MEANING`: `good`, `bad`, `warn`, `money`, `shield`, `neutral`. Each reads 5.0 : 1 WCAG or better
on the pill face; `money` is the warm brass gold `UiF2.MONEY` (`#e8cf6a`) for credits, biomass, Renown and pay. Ember
stays the next action (9.1) and is never a pill. A pill never holds a pill, a card never holds a card, and a pill never
looks like a button (no bevel, no hover). What an event choice pays is a light ivory pill (`#efe9dc`) with dark ink, so a
cost and a gain never look alike (Ryan's ME-A pick, issue 4780).
KEEL icons sit on one 32 x 32 grid with a 4 px safe margin, a 2.0 px stroke,
`stroke-linejoin="miter"` and `stroke-linecap="square"`, optically centred; a small icon (18 px or less) wears the heavy
stroke. Every font inside a pill routes through `GS.num()` for the figure and `GS.sheet_body()` / `GS.sheet_medium()`
for the caption; stray overrides fail `tools/ci/ui_font_lint.js`. Why: Ryan Dec 25 2026 circled bare figures and prose
rows on the Vault and Sector Briefing. "right side just has so much text, no icons or visual clarity." Set: Ryan
(`UI-BIBLE-LOCK-1`, picks 1A 2A 3A 4A 5A, issue 4581, Refs 4366). Check: `godot/ui/theme/test/t3_kit_check.gd`,
`godot/ui/test/t3_pill_and_icon_craft_check.gd`.

9.21 **One Voidsworn voice; the voice lint gate catches AI slop.** Write a label (1 to 4 words, no full stop) or a whole
sentence (subject and verb, full stop). Start with what acts. Use the verb the player sees (hit, break, refill, repair,
launch, burn, block, dodge). Figures are figures (write `3`, never "three", and never "some" or "a further"). Hovers
are whole sentences in this order: what sets it off, what happens, limits. Mood lives in names, art, sound and character
lines, never in a rule. Use the canonical term every time: `Wing` not squadron, `Aim` not accuracy, `Armor` not armour,
`In arc` not "4 bear", `+40%` not raw decimal. The ship is `it`, never she or her. `tools/ci/ui_voice_lint.js` runs on
every push and catches em / en dashes, semicolons, contrast frames ("X, not Y"), robot conditionals ("When X, the rest Y"),
fields joined by middle dot or bar, exclamation marks in system text, hype and essay words, three-item "every" lists,
Unicode minus, retired and sea words, curly quotes, and the non-canonical terms above. Ceilings live in
`tools/ci/ui_voice_lint_baseline.json` and may only go down. `contrib/opus/tools/check_em_dashes.js` also scans the game
tables (`godot/campaign/data/campaign_tables.json`, `godot/rules/data/tables.json`) since Wave 1 PR A. Why: Ryan Dec 23
2026: "just short clipped snetences over and over read as AI slop" (playtest 8); Dec 22 R593: "Every word and explanation
should be fighting for their life and prove that they're needed." Set: Ryan (`UI-BIBLE-LOCK-1`, picks 1A 2A 3A 4A 5A,
issue 4581, Refs 4366).
