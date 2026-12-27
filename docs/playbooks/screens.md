# Playbook: screens

Issue 405. Written by the Board (Fable 5.2), Nov 11 2026. Format: docs/playbooks/PROGRAM.md. Use this to design or rebuild one
screen. The worked example is the campaign map's Briefing layout.

## 1. Target

- Ryan, Nov 10, on the first Lime Tactical map: "it's getting pretty busy and it also reads as AI generated still, rather than
  a clear and consistent human designer." His pick from three options: "Briefing is it but I want that merged with the
  graphical quality of the original map, minus clutter and noise of it."
- What he named as the tells of a machine-made screen: too many colours and glows, everything in a box or tag, uneven type and
  spacing. The cure is restraint and one system.

## 2. The system (what every screen shares): the orders sheet

Lime Tactical is retired (R191). Every screen moves to the orders sheet, the look Ryan passed on the campaign map's rail
(R176, contrib/opus/briefs/campaign_rail_orders_sheet.md) and carried over to the battle screen. Build new screens from this
section. The live battle HUD uses the Tier 3 kit (`godot/ui/theme/t3_kit.gd`). See RULEBOOK 9.5 and
"The battle screen (BDB-2 and H6-B)" below (R570, UI-MOCKUPS-PACK2-V2-LOCK).

- **One accent, the ember (#ff8a3a, glass_shell.gd MAP_EMBER).** It marks the next action and what it acts on: the action
  box, the odds, "Your turn", the ship that is up (its name on the board and its ring), the hovered hex. Nothing else is
  orange. HUNTER (#ff559e) is the Hunter only (internal constant `HUNTER`, named `NEM` before R589). **Glacier (#92b8e8, GLACIER) is shield readouts only** (R210); the shields drawn
  around ships in space keep their faction colours. A damaged hull figure takes the game's damage colour (HULL_LOW).
- **Three text strengths**: TEXT for what the player must read, TEXT2 for supporting sentences, TEXT3 for joining words only
  ("Hull", "Target", "Heat", "Dossier"), never a sentence.
- **Three faces, one job each**: Big Shoulders Display for names in capitals (never under 28 px at 1080, except the battle deck's
  26 px round, never a sentence),
  Barlow for every sentence and joining word, Azeret Mono for figures and keys.
- **No panels.** Words sit on a smooth darkening of the scene (about 94% black, full strength under the words, fading to
  nothing), never on a filled rectangle with an edge. Square corners. No pills, key badges, glows or shadows (superseded by R585: every screen now takes the Tier 3 kit's baked bevel art, with number keys only on buttons, R593, see "Tier 3 UI checks" below).
- **One box per screen**: the action, a 2 px square ember outline 56 px tall with its key on the right, filled ember under the
  pointer. Dialogs (the menu, the end card) and hover tips are near-black squares with a hairline edge.
- **Width follows the decision (R218).** Sheet and panel widths are set by the decision the screen holds, not by how much
  data exists, and the scene keeps most of the screen. When Ryan rules a width on one screen, it is written here as the rule
  for every sheet. Ryan, Nov 11 2026: "the side left panel takes up a ton of the screen. It's like 30-40% of the screen and
  blocking a lot that's going on."
- **Keys on the hover (R593, issue 4320).** A button wears no letter and no named key: its hover reads "Brace (B)" or "End ship (Space or G)", and Key Bindings lists them all. Only numbers show: 1 up on choices and routes, and a gun's own 1 to 6.
- **Enter and Space both confirm (R593).** Take the keys from `KeyBindings.is_menu_confirm` outside battle, and name them with `KeyBindings.confirm_keys()` and `end_ship_keys()`. A page that hears keys itself stops at `KeyBindings.is_typing` first.
- **Say less (R177).** Only what the screen's decision needs is on it; the rest is one hover or one key away, and the pull
  request lists every moved item and how it is reached. Nothing is deleted from the game.
- **Readability, checked by a test**: nothing under 17 px at 1080, three strengths, 4.5 to 1 over the brightest and darkest
  board, no overlaps at any fleet size or name length (the battle screen's check, godot/ui/battle/test/ledger_readability_test.gd,
  composites the screen's own darkening over pure white and black, so a pass holds over any backdrop).
- **One small type scale per screen** (issue 644, all at 1080): campaign pages 17 small, 18 body, 19 to 20 card titles and
  sub-heads, 24 and up for heads; Career 17 detail, 18 to 19 names, 34 and 40 figures and title; title screen 17 body, 18 to 19
  menu, 24 and 84; battle HUD 17 keys, 18 tips and log, 19 buttons, 21 and up for heads; the shared theme's own defaults 17.
  A new size goes onto its screen's scale, never between two steps. Where 17 does not fit, the words get shorter or move to a
  hover; they are never squeezed.
- **Board colours follow**: no lime on the 3D board either (the ring under the ship that is up and the hovered hex are ember);
  the threat map and the reach hatching are bone (TEXT), because red is the Hunter alarm's and purple is on Ryan's list.
- **The start screens use the orders kit (godot/ui/theme/orders_kit.gd, issue 1217, RULEBOOK 9.15 and 2.17).** Title,
  Settings, Credits, the faction and admiral desk, the flagship aspect, Progression, Lineage and Help take their fonts,
  buttons (Kit.button: primary, quiet, back; Kit.link), labels (Kit.label, Kit.wrap_safe: a label never widens its
  container; Kit.fit_words: a name in a narrow tile shrinks a step instead of breaking mid-word), side drawers (Kit.drawer), rows (Kit.row: one control column of one width), section heads, cards (Kit.card plus Kit.equal_heights) and the
  action bar (Back left, primary right) from it, and every kit button plays the ui_* cues through main.gd's front-end sound
  node (Kit.sound). A fix to any of these goes into the kit, never into one screen. Esc goes Back on every start page
  (campaign_ui.gd ESC_BACK). The UI scale is never capped; each layout fits 831 design pixels tall. Progression, Lineage and How to play sit in the
  desk's frame (campaign_ui.gd _kit_page: ledger veil, one centred column, a fixed bar with Back) and their card rows are
  kit grids (Kit.card_grid: one width, one height per row, actions at the foot); tab strips use Kit.tab_button. Checked by
  godot/ui/test/front_end_test.gd; pictures by godot/ui/test/front_end_shots.gd (--only=F5 keeps one group, --expect=WxH
  fails a frame of the wrong size: Godot hides --resolution from the script); contact sheets by
  godot/tools/front_end_sheet.gd; on the PC, tools/pc/jobs/frontend_ui_check.bat runs all three at 1080p and 4K. An open
  drawer on a page (Run options) holds keyboard and controller focus (campaign_ui.gd _trap_focus) and closing it gives the
  focus back to the button that opened it (issue 1261).
- Palette and faces come from godot/ui/theme/glass_shell.gd (MAP_EMBER, TEXT, TEXT2, TEXT3, HUNTER, GLACIER, sheet_name,
  sheet_body, sheet_medium, num). A screen adds what is missing to the theme, never loose numbers of its own.

### The battle screen (BDB-2 and H6-B, issues 4830 and 3350, R570)

Ryan chose the layout in UI rounds 3224, 3275 and 3282. Concept references: docs/shots/issue-3282-neon/battle_hud_H5.png,
battle_hud_H6B.png and battle_hud_H6B_hover_pin.png; spec contrib/neon/reviews/ui_refine_1207.md. The battle screen is the
one place panels are allowed: bevelled frames and recessed wells with real depth, authored icons, never flat (Ryan, Dec 7
22:09 UTC).

Ryan locked the deck as BDB-2 on Dec 26 2026 (`UI-MOCKUPS-PACK2-V2-LOCK`), and issue 4830 turned it on. It is one row at the foot of the
screen, left to right. Sizes are design px at 1080p and 1.00x, and `godot/ui/battle/deck_bar.gd` seats every group.

| Group | Size | What it holds |
|---|---|---|
| Fleet strip (`deck_fleet.gd`) | 100 a ship and 18, by 96 | A tile a ship: its hull with the shield ring round it, hull left, burn, moves left for the ship that is up, a tick when it has acted. Click a tile to pick the ship. Its name, class, sections and captain are on the hover. The strip pages with its arrows or the wheel. A hover too long to show whole takes the wheel first |
| Range ruler (`deck_guns.gd`) | 486 wide | A row a gun: its number, arc dial, reach in hexes, state, switch and damage. The notch marks the target's distance for every row |
| Orders (`deck_orders.gd`) | 234 by 174 | The big hex plays the plan. Brace, the ship's ability and Ram beside it, turns and wing stances over them, Undo and Clear Plan on top |
| Right rail (`deck_orders.gd`) | 206 by 174 | The round, `3 / 4 to act` (click it for the next ship), the Command and End Ship |

Nothing slides when an order comes or goes. The band is as tall as the ruler of the ship with the most guns you have picked in
this battle, so a pick never drops the Log, the enemy card or the camera's edge. Four ships fit beside the ruler at every UI scale
on a 16:9 window. A narrower window puts the strip over the ruler. On the enemy's turn the strip stays and the acting ship's card
takes the right corner. While your own order plays, the whole deck steps aside. Its margin is 18 px at every window size.
Nothing that opens over the board covers a group of the deck. In a full window the terrain key, the teaching card and a toast may
rest on the Log's line. An open Battle Plan covers neither that line nor the enemy card. When it needs the room, the Log's line drops
onto the orders, the armed gun's line under a raised strip steps aside, and the plan takes its short form beside the card. Opening the
Log always puts the plan away.
The old deck stays in the code behind the switch `range_deck` until Ryan has played this one, and its Full or Compact setting does
nothing here. A window under 998 design px wide (1280x1024 at a UI scale of 1.4) has no room for the ruler, the orders and the right
rail side by side, so it still shows the old deck. That window needs a layout of its own before the old deck goes.

Hover a ship for hull, shield, best hit chance and the next click's action.
Click to pin one H6-B target card over the ruler, from the left margin (issue 4830). Brackets mark the ship.
Show current section damage, armor, evasion and each gun's hit chance. Let the player call a shot on the
silhouette. Read the figures from godot/rules.

In planning the hover changes from "Click to aim" to "Click again to fire" (issue 4073). The ember button on the
Orders deck names the whole plan, including a split volley. See "Planning a ship's turn" for B12B fire controls.
X, Esc or a click on empty space closes the card and keeps the aim. Clicking the aimed ship reopens the card.
A second click on an enemy with no shot planned only closes its card.
The deck shows the armed weapon and how to aim it over the ruler, even over a move plan with Teaching tips off. Click All guns
or the same weapon row to reset. The first six rows also have number keys.

Read the ship asset code from the same ShipView that draws the board. Rebuild icons from the reviewed GLBs with
`godot/ui/battle/icons/make_silhouettes.gd` when the installed ship set changes.

What moved behind a hover or a key (all still reachable):

| Was on the screen | Now |
|---|---|
| captain, armour, evasion, turns, sections, perks, the key list | hover the picked ship's tile |
| a gun's damage, cost, reload, arc words | hover the gun; click it or press its number to arm it alone |
| the target's hull and shield pool | hover the ship or pin its card |
| the Hunter block (aboard, flees when, adaptations, weakness) | hover the Hunter line |
| Heat gauge | "Heat 3"; hover for the rules behind it |
| the unacted set, who the enemy can reach first | the count on the right rail; hover it |
| fleet status, exact health, NEW and danger | hover a fleet tile (click picks the ship) |
| orders that cannot be given now | muted, with cooldown shown where it applies; Ram and Board appear when available |
| the step hints (Move, Fire, End) | one short sentence; the full hint on the action's hover |
| Cancel button | Esc |
| speed, threat map, top-down, grid buttons | Esc menu (and R, T, Z keys) |
| Brisk camera (Off by default) | skips routine lance, torpedo and volley cut-ins. Press K during a routine cut-in or enemy camera follow to skip that kind for the rest of the battle. |
| the key line along the bottom | Menu > Controls, and the ship name's hover |
| nameplates with bars on every ship | full plates only for the selected ship, hover, target and planned aims |
| the old log | three lines or a one-line ticker above the shelf; L opens the full history |
| the status line's state words | hover the status line for their definitions |

Battle readouts (issue 2819) stay beside their ships with no edge rail or leader lines. Other ships and wings show team
markers with hull on top and shield pips below. A bolt means a disabled shield system or recharge, a cross means crippled,
and a check means spent. The kill cam shows only the attacker and victim plates. Readouts never consume board clicks.

### Planning a ship's turn (issue 1589, RULEBOOK 9.17a)

The ship's turn is a plan on screen until the player commits it. Code: `battle.gd` `plan` (the ghost's reach state),
`aims` (each pick: an enemy and the guns aimed at it), `plan_steps` (what the plan was before each step, for Backspace).

- Blue hex: the ghost moves there; Q/E turn it there (the rules' reach states for that hex). On the ship's own hex Q/E
  turn the ghost in place: `plan` is then `{q, r, f, rot}`, checked with `_turns_ok` (canRotate on a copy, spending what a
  rotate spends: a skill's free turn, a free pivot, then movement and a turn charge), and the commit calls `api.rotate`
  once per step, as Q/E always did, so a free turn is spent at the commit and the move counter is not touched. A click on
  the ghost on the ship's own hex commits it. Enemy in reach: every free gun that bears from the ghost aims at it. An enemy no gun reaches, with
  nothing planned yet, plans a Burn and fire (the ghost stands on its stop).
- The ghost is the see-through hull with a bright outline (an inverted shell, `GHOST_EDGE`); brackets mark the pinned
  target. The card lists the move, each pick with its expected damage from the ghost, and the free guns left.
- Moving or turning the ghost keeps the picks whose guns still bear and says which fell away.
- Fire only from the bottom orders deck, with Enter or Space, or by clicking a picked, aimed enemy again while its card
  is open. The pinned Target Card has no Fire button (B12B, rule 9.17a). With no shots planned, a second click on the
  planned hex commits the move. One `_cmd` sends `api.move`
  (or `api.rotate` for a turn in place) and then each pick's `api.fire`, so the batch plays move then fire as one event, and issue 1581's look-ahead turns the
  guns while the hull brakes. A pick the move made impossible is dropped with a toast.
- With nothing planned, Space or G ends the ship (issue 4320). Backspace pops one step. With no plan open it is the rules' undo of a played move (9.17). Esc closes the card first,
  then clears the whole plan. Any rules command clears the plan.
- While a plan is open the card's status line says what the plan does, ahead of the ship's flags (they move to its tip).
  Its keys are on the buttons' hovers (R593): Ryan wants every action clearly understood (Nov 22). The target block shows each gun's hit chance from the ghost.
- While any event plays (a commit, an enemy turn) the whole bottom sheet steps aside: ship, guns, odds, orders and the
  fleet strip (`hud.set_playing(busy)`, ledger `playing`); the log stays. It pops back when the event ends (issue 1708,
  Ryan Nov 22: "hide the card during the scene and then pop it back up").
- The card leaves as soon as any command starts playing (`_cmd` refreshes the UI once the runner is busy) and comes back
  when the ship is up again (Ryan, Nov 22).
- The drawn firing cone: a ship whose hex sits on an arc's line is in that arc (rules `inArc`, 60.5 degrees for the
  prow), so `_fan_edge` draws each side half a hex outside that line, along the far edge of the hexes on it. Ryan read a
  legal shot at an enemy on the line as out of the cone when the side ran through its middle (Nov 22).
- Glasswrights keep part of their movement after firing (R396, issue 1560): after the commit the ship stays up with its
  reach drawn, and the next planned move commits the same way. Capture: the probe's `--glass` strip GLS-1589.
- Two-hex ships (RULEBOOK 7.10b, R497): a top-tier ship's rules root is its stern hex. The ship view draws the hull half a
  hex forward (`ShipView.foot_shift`), so turns swing it around the stern as the rules do; the footprint marker is a capsule
  (yours) or a two-hex broken outline (enemy); the selection ring, plan ghost and its ring sit on the footprint centre. Either
  hex picks or targets it (`_unit_at` reads the view's `foot`); a target's red ring covers both hexes. Q/E on a ship whose
  bow has no room shows "No room to turn" (`_turns_ok` reads `turnRoom`). Blue reach hexes mark where the stern can end.
- Check with `godot/scenes/battle/test/plan_commit_check.gd` and `godot/ui/battle/test/fire_ux_4073_check.gd`.

### The after-run screen (DB1, issue 805)

Ryan picked DB1, The Ledger Page (R260 and R261). Build from
contrib/muse/design/ui_upgrade_2026_11/debrief/DB1.png and notes.md. The decision is to confirm the heir, then choose the
next run. Keep its figures, timeline, meters, painted admiral, three heir crests and live flagship portrait in one page at
1920x1080. The five headline figures read the paid run's battle, flagship, kill, loss and time data; a run with no recorded
time has four. The timeline reads this run's battle_end events, partitioned by sector, with a ring for a won flagship battle
and a loss mark for a battle with losses. Its hover gives the counts. Older logs without a sequence say so; never invent
the order from aggregate totals.

The only ember box is Confirm heir (since issue 3894, R585: the Tier 3 kit's filled go button; the heir crests are kit
command buttons with the named heir on the active art; keyed routes are plain words with their key on the hover, R593; the exits
are kit command buttons; meters use the kit slider's recessed track and ember fill; the detail view is a kit utility frame
with a Close button). The current heir is selected when eligible, with a visible CURRENT HEIR label; selecting
a different crest is local until confirmation. Confirm once, then the box becomes Play as the suggested faction (or Pick
the next faction). Pick a faction and Title screen stay inert until confirmation. Opening doctrine, hull rewards or the
lineage tree carries a Back to ledger route, including after a purchase, so those screens cannot bypass the heir decision.
The capture of a lost flagship uses the last real ship dictionary retained by the UI while the run was active. Label it LOST;
if no ship record exists, show the true empty fleet state. The small viewport uses render/ship_view.gd and the installed hull
selected from the actual flagship's template. Missing installed hulls show an explicit unavailable state, never concept art
or a placeholder block. Do not add generated ship art or heir paintings.

The scale is 17 detail and keys, 18 links, 20 supporting figures, 23 verdict, 28 to 30 names, 32 detail heads, 52 to 60 headline figures,
84 result title, all at 1080. Use the three orders-sheet faces and strengths. The page-wide smooth veil is at least 94%
black beneath every word; the primary hover uses ON_EMBER. Portrait and crest colours are art, not extra interface accents.
Long names wrap; the flagship name has the foot strip's full name line. Extra fleet entries and captain names stay in the
full roster rather than increasing the main page height.

Every moved item and its route:

| Item | Route from DB1 |
|---|---|
| Arc line, victory count, factions already won | headline hover; The record R |
| Original next-run teaching card, first-loss paragraph, story payoff, best sector, eaten core | The record R; the first-loss kicker remains on the page |
| Renown breakdown, Heat multiplier, zero earnings, affordable reward list and extra rewards within reach | earned figure and vault hover; full receipt B |
| Spend renown | P, or the words beside the meter; opens actual doctrine spending |
| View hull rewards | V, or the words beside the meter; opens actual hull rewards |
| Locked admiral rewards and unlocking them | receipt B, View admirals; purchases return to the ledger |
| Admiral XP gain, exact progress, cap, recorded skills, earned perks and pending choices | portrait hover; admiral line A, with the existing tree action |
| Shadow gains and levels, total XP, next threshold and double-rate status | each heir crest hover; admiral line A |
| Overflow XP, banked shadow XP and Heat XP | admiral line A |
| Core protocol counts, next sync tier and every crossed-tier sentence | Core sync S, with meters |
| Hunter lessons, adaptations, raids, deaths, and no-meeting/no-weakness cases | Hunter lesson L |
| Current heir, candidate ranks, standing shadow XP, keep current and confirm | crest cards; current heir preselected; Confirm heir (Enter or Space) |
| Exact standout sentence, complete surviving roster, captain ranks and ship figures | flagship-name and picture hovers; full fleet F |
| Captains lost | foot strip, loss-figure hover, and full fleet F |
| Next faction description | next-faction name hover |
| Next run, Pick a faction, Title screen | one action box and exit words, gated by heir confirmation |

R was drawn twice in DB1. The record keeps R; Spend renown uses P. B opens the full receipt, A the admiral details, and F the
fleet. Esc closes a detail view. Keys 1 to 3 select an heir; Enter or Space confirms once, then advances. The browser template and the
campaign payout, progression and save functions stay unchanged.

Check: godot --headless --path godot --script res://ui/campaign/test/debrief_ledger_test.gd. It builds the real UI, tests
read-only drawing, moved-content routes, progression returns and heir gates, and measures glyph bounds and contrast at
1080 and 1440 across all factions, the long flagship name and a 20-ship fleet. The optional --shots DIR arguments capture
the same scenarios with a renderer. Keep 1920x1080 originals in the issue's shots folder and comparison sheets at no taller
than 720 px in docs/shots/debrief_db1/. Stage the installed model cache before captures; a missing model fails the capture.

### Between-fight cards (issue 1177, R335)

The victory card lists the wrecks and lets the player work one directly. If there are captured ships, deal with the batch
of prizes before selecting a wreck so prize decisions get first claim on command points. Put all captains with a pending
perk on one promotions card and keep it open until their picks are made. A reload restores the current reward stage.

The wreck card names the cause and shows each available Strip wreck payout or tow before you choose. A hull broken up by
a heavy impact, null fire, corrosive damage or tidal stress yields credits at the existing 30% bonus, with no module or
tow. Won and bought refit cards offer Fit onto a ship with a free compatible slot or Keep in hold. Escape on a purchase
keeps that refit in the hold. Continuing a saved run reopens an unfinished fit card with the same refit.

Drydock and field repair cards show the fleet hull and credit gain for both choices before applying either. The full
service keeps the previous free repair rate. The lighter service adds a credit stipend. If the Hunter holds a shipyard,
drydock, field repair or event, the route says "You fight them here, then use the stop." Winning opens that stop after the
battle rewards. See [the seeded check and picture list](../shots/after_win_1177/README.md).

### Pre-playtest Tier 1 and 2 UI polish (Dec 12 2026, PRs #3742, #3743, #3744, #3745)

- **Battle HUD (`#3737`, PR `#3744`):** committed-volley forecasts total the saved firing set consistently; Controls and ship details state mode-aware End ship wording (end ship in Alternating, end fleet turn in Classic); hover detail tooltips scroll via wheel while yielding wheel input over a multipage fleet strip and refit cleanly on width-only resizes.
- **Title, Loading and Career (`#3738`, PR `#3742`):** Continue suppresses broken or empty-fleet previews while keeping recovery reachable; Title ember accent tracks one active hovered or focused row; Career guards malformed or null profile and story fields across both Service Record and Medals at 90% to 130% scale.
- **Core loop and Campaign screens (`#3733`, `#3739`, PRs `#3743`, `#3745`):** Sector 3 victory awards persistent meta progression (40 Renown, 12 Admiral Mastery XP, or 18 Shadow XP) instead of dead-end captain promotions; Debrief spotlights earned distinctions, unlock effects and targets; genuine combat defeats grant a participation floor (8 Renown / 2 XP, zero on Abandon); Admiral selection uses a dossier desk, and Fleet/Manifest/Event screens guard exhausted intel outcomes and 130% scale wrapping.

### Tier 3 UI checks (Ryan, Dec 12 2026, R578; hold lifted Dec 13, R580)

Tier 3 covers the battle HUD (3350, 3370), shipyard R6 (3352), campaign map D2 (3809), the shared Tier 3 kit (3808),
debrief, admiral desk (AD-4, 3891) and Settings (ST-4, 3892). **It covers every screen, not only these (R585, Ryan Dec 13 20:38
UTC: "Make sure that style of UI carries through across all UI, not just those screens"):** title and menus, between-fight
cards, event modals, help, the rules page, key bindings, career and the market all move to the kit's frames, wells and one
button and control language. That language is ST-3's formatting as built in ST-4: recessed slide switches, ticked sliders,
chamfered value boxes with thin chevrons, and one ember-edged primary action per screen. A screen
keeps no one-off buttons of its own. A screen goes into the playtest build once Ryan OKs its pictures before the export; otherwise it follows the
playtest, and it never holds it. Every Tier 3 screen passes these five checks alongside R570 and the rest of this playbook:

1. **Three game-specific motion rules, all off under Reduce Motion.** Enter: a crisp mechanical lock-in or detent settle with a
   hairline ember scan rule, never a soft slide-and-fade. Respond: a recessed press on order wells, monospace fire-control
   readout ticks, and a brief hull or shield scar lag. Leave: a sharp shutter retract, never a lingering fade-out.
2. **Three shared world motifs across all six factions, never per-faction UI chaos:** 60-degree hex corner chamfers, tick
   dividers and arc wedges that echo the hex grid; the same GLB ship silhouettes with PROW, MID and ENG section cutaways on the
   battle HUD (BDB-2 and H6-B), the shipyard (R6) and the debrief; restrained Hollow Sun calibration ticks on targeting, map jumps
   and loading.
3. **Five-screen side-by-side sign-off, logos and titles removed:** battle HUD, campaign map, shipyard R6, admiral desk and
   Settings. They share one border, corner and bevel grammar, the same colour meanings and icon weights, and no one-off
   decorative tricks.
4. **"Remove every card" mockup pass** on the campaign, shipyard and debrief screens: strip bordered card boxes first and bring a
   frame back only where a discrete control needs one; type, monospace tables and spacing carry the rest.
5. **Utility versus identity, decided up front.** Utility (Settings, key hints, save and load, accessibility, raw hit % tables)
   stays familiar and quick. Bespoke craft goes to the battle deck (BDB-2), the pinned target card (H6-B), the
   shipyard arc bench (R6) and the sector jump map.

#### The Tier 3 kit (issue 3808)

Every Tier 3 screen takes its motion, corners and colour meanings from `godot/ui/theme/t3_kit.gd` (preload it as `Kit`)
and never makes its own. Motion, each one call and each instant under Reduce Motion (read from `main.settings`, or pass
`rm`): `Kit.enter(node, k)` (detent drop, 1 px settle and one hairline ember scan; never a slide or fade; call it after the
node's container placed it), `Kit.wire_press(button, style, k)` (authored order well or key with a held recessed press),
`Kit.readout(label, value, k)` (monospace number ticking in six steps), `Kit.scar_bar(k, &"hull" or &"shield", v)` then
`bar.set_value(v)` (the lost part holds as a scar, then drops), `Kit.leave(node, k)` (shutter to a hairline, then hidden)
and `Kit.calibrate(ring)`. Motifs: `Kit.frame(panel, style, k)` (60-degree hex chamfer frames baked by
`ui/theme/t3/bake_t3_art.gd`, exact at every k), `Kit.tick_divider(k, style)`, `Kit.arc_wedge(k, r, from, to, lit)` and
`Kit.calibration_ring(k, r)`. Colour by meaning with `Kit.colour(&"act")` and the rest of `Kit.MEANING`; icons use
`Kit.ICON_STROKE`. Style is decided up front (check 5): `Kit.UTILITY` for Settings, key hints, save and load,
accessibility and raw hit % tables; `Kit.IDENTITY` for the active ship deck, the pinned target card, the shipyard arc
bench and the sector jump map. Buttons use the ST-3 command button Ryan picked (Dec 13, issue 3370 run 5): on a `Button`,
`Kit.button(b, k)` for any order or command, `Kit.primary(b, k)` for the one main action on a screen (the ember bar on its
left edge, ST-3 "Done"), `Kit.go(b, k)` only for a filled go action (the battle plan's commit, such as Move and fire), and `Kit.keycap("1", k)` for a choice's
number as its own small pill beside its label, never a letter or a named key (R593); a custom-drawn control (the battle deck)
draws the same art with `Kit.cmd_box(kind, state, k)` and `Kit.keycap_box(k)`. Give every label real inner padding (the
boxes carry it) so no word or icon touches an edge. Settings controls (issue 3892, ST-4, R585) come from the same kit, on
every screen that offers them: `Kit.value(b, k)` for a choice that steps on each press (the command button face, value
centred, a thin right chevron, hidden when disabled), `Kit.toggle_switch(on, k)` and `Kit.set_switch(b, on)` for On/Off
(a recessed slot with an ember or steel knob, the word beside it), `Kit.slider(k)` for a level (recessed track, ember fill
with engraved ticks, machined steel thumb; all theme art), `KeyBindingsDrawer.make_back(k, cb)` for the Back
button with its key on the hover, `Kit.setting_row(text, control, k, w, readout)` for a row with its hairline (words dim when the control is
disabled) and `Kit.section_head(text, k)` for a heading over a fine engraved tick rule (`Kit.tick_divider(k, style, true)`).
Settings (ST-4, issue 3892) is built from them in `godot/main/title.gd`: today's right-edge two-column drawer in the
utility frame, no rail and no tray, the four groups in their order, rows at the mock's 47 design px that close up evenly
(never under 35) so the drawer fits at Larger, Back beside the ember Done, and Key bindings (View keys) at the foot of
Battle. Until #1454 KEY-1 builds the rebinding screen, View keys opens How to play straight on its Keys topic
(`title.gd` `open_key_bindings()` and the label, which KEY-1 replaces). It locks in with `Kit.enter`, instant under Reduce motion.
Progress toward an unlock (admiral mastery, issue 3891 run 2) is `Kit.level_gauge(k, cells, fill)`: one recessed,
steel-rimmed cell per level (baked `t3_gauge_slot`) with the VERD fill (`t3_gauge_fill`, `Kit.colour(&"progress")`), never
a flat `GS.seg_bar` on a Tier 3 face.
Timings live in the kit's motion table, never in a screen. Check:
`godot --headless --path godot --script res://ui/theme/test/t3_kit_check.gd`. Demo still (not wired):
`ui/theme/t3/t3_kit_demo.gd`. One material only: every screen wears the kit's cool gunmetal, with no per-screen fork
(Ryan, Dec 14 03:19 UTC, unified UI; the shipyard's warm iron fork of issue 3352 run 4 is gone). The shipyard follows the
Admiral Desk: its arc bench is the one IDENTITY frame; consoles, headers, picture bezels and the hover card are UTILITY;
the two tabs and the fleet cards use `Kit.wire_pick`. Dry Dock (Growth Bay for the Chorus) shows the offer count and
holds refits, items from the hold and late offers beside the ship plan. Hull Broker lists hulls and cores. Orders use `Kit.button` (Decommission keeps the grammar with pale
rust words, 4.5:1 on the face); Leave is `Kit.go`. Hull readouts on every campaign screen turn
the warning colour only below `GS.HULL_WARN_FRACTION` (35%, the battle ship plate's line) through `GS.hull_tint`.

### Late market and faction purses (issue 1178, R335)

Sector 3 shipyards add a Late market: two relics (picked from the run's useful, unowned relics without touching the random
stream; never the Smuggler's ledger, the logbook or the Scrap rig, which cannot earn back 120 that late, LATE_SHOP.skip, issue 1290) and one Command expansion (+1 command point, at most two a run), paid in credits (a Chorus run pays biomass first, issue 1484). Paid repair prices never
change (Oct 29 ruling). Three factions show their own money on the shipyard, the map purse and the victory card:

- Chorus: hull work (repairs, new hulls, Marks) is paid in biomass, earned flat per win like credits plus 8 per kill, at
  most 40 a battle (BIO_KILL in `godot/rules/data/tables.json`). Refits, class refits, protocol rerolls and the late market take biomass when it covers the price, otherwise credits (R382, issue 1484: a Chorus run still collects credits from repair stipends, ransoms, scrap and declined protocols, so both purses spend). Credits alone pay for events. Every price button names the purse that will pay, and decommissioning pays biomass too (issue 1290).
- Glasswrights: a win refunds cullet credits for the fleet's own lost hulls by class (25, 45, 70, 85, 100, about 25% of
  the price and still under the 35% decommission value), at most 100 a battle (issue 1290).
- Eclipse: a win recovers the core of the most valuable ship lost; a shipyard regrows it at Mk I for 15% of its value. A regrown ship
  decommissions for 0 until it has fought a battle (issue 1290), and after that for at most what its regrow cost, so regrow,
  fight once, sell is not free money either (issue 1384).

Check: godot --headless --path godot --script res://campaign/test/late_run_shots.gd builds all four pages; with a display
and an output folder it saves L1178, B1178, E1178 and C1178.
res://campaign/test/late_fixes_1290.gd checks the issue 1290 rules and saves D1290 and B1290 (the two decommission dialogs). Numbers and pictures: [the late run README](../shots/late_run_1178/README.md).

### Career (CR4, issue 869)

Ryan settled CR4, The Honours Board (R286). Its source notes and CR4.png are on the design branch muse/issue-794 at
609262f9, under contrib/muse/design/ui_upgrade_2026_11/career/. Review pictures live in docs/shots/ui/career_cr4/.
Recognition is the page's job: seven lifetime figures without boxes, served admirals first, then the unserved roster.
Every served admiral has a picture band and six labelled figures: runs, won, best sector, battles, kills and ships lost.
Vex uses his chosen portrait; other bands carry the recorded flagship name in display type until flagship art exists.
All earned titles and counts, arc honours and flagship names stay on the surface. The unserved Sunward admirals use the
same crests as the debrief's heirs. Other unserved admirals remain text, with their doctrine under their full name.

The hero grid has three columns and grows by rows. A fourth served admiral starts the next row. The original 12-admiral
reference profile fits on one page; the current six-faction, 24-admiral roster and longer careers scroll below the fixed
heading, word tabs and lifetime band. No admiral or faction is dropped. Tabs use 1 to 5; since issue 3894 (R585) they are
Tier 3 kit command buttons, the open tab on the kit's active (ember-rimmed) art, and Close is the kit's one ember-barred
primary, with Esc on its hover. The service record sits in the kit's identity frame, earned medals, titles,
history rows and told stories in its utility frame (unearned ones unframed), rules are tick dividers, and the three text
strengths are the kit's text, text_quiet and text_dim. The other four tabs retain their existing content and actions in the
same neutral orders-sheet frame. The scale is 17 detail and keys, 18 links and unserved names, 28 section heads and honours,
34 admiral and flagship names and service figures, 40 lifetime figures, 52 page title, all at 1080.

Check: godot --headless --path godot --script res://ui/career/test/career_honours_test.gd, plus career_readability_test.gd
and story/test/story_test.gd. The new check opens through Story, browses all five tabs, verifies figures against the saved
record, checks the fourth row and the full roster, measures bounds at 1080, 1440 and 2160, and proves browsing leaves the
profile, campaign run and meta unchanged without writing a save. For GPU captures, omit --headless and add -- --shots DIR.
Capture the original 12-admiral reference, current roster, fourth row, long names, empty state, tabs and Close hover. Rules
and save data are unchanged.

### The campaign map: double-click a stop (R424, issues 1801 and 1802)

Double-clicking a map stop flies the fleet there (Ryan, Nov 23 2026: "Yes double click a map stop should fly you there").
This is PR 1810's behaviour; a single click still selects the stop and shows its briefing. Any change to map input, and any
merge of main into a map branch, keeps the double-click fly.

### The campaign map: D2 left column (Ryan, Dec 7 2026, issues 3224, 3275, 3809)

Ryan picked D2 on Dec 7 22:30 UTC ("agree on d2"), after his C1, C2 and C3 notes: C1's left layout with the sector header
and a bottom-left route list, C2's fleet block with a hide control, C3's clean open right side, the Hunter only when he
matters. Concepts: `docs/shots/issue-3275-codex/campaign_map_D2*.png`. The build (issue 3809):
- ME-A (issue 4816). MapStatusBar shows the sector, jump, condition marks, Credits or Chorus Biomass, and CP used and
  available. Hover for the jump count and the full condition rule. Compact hull outlines appear only while the fleet is
  folded. The legend sits to the right or wraps below. The build strip has the bottom right to itself.
- Left column 540 design px. Below the bar, the region name, emblem, holder and trial label sit on a soft scrim with
  no card (R578 check 4). YOUR FLEET is one raised block (silhouette, name, thin hull
  bar, hull figures) with Refits and a framed Hide fleet control; hidden it keeps only "YOUR FLEET (N)" and Show fleet. The
  choice is remembered in `user://campaign_map.json` (`fleet_hidden`).
- Open map between the fleet and the route block. The route block sits lower left: a NEXT JUMP line with Route details,
  then one raised row per jump with only its number, name, a fight and risk line (kind and the map's danger band, with
  pips) and a reward line, then the Jump button. The picked row has an ivory left bar and ivory number, never an orange
  outline; the map's numbered markers are ivory too. Ember stays on the Jump button.
- The Hunter: a red diamond over his stop on the map and on his route row; pointing at his stop (or the diamond) shows a
  small callout (HUNTER, his name, what the stop is) that never changes the picked jump. The column's Hunter strip (name,
  Dossier) shows only when a next jump meets him or his strike is coming. Only then and after the first battle does
  the top bar show the Hunter clock, with the route forecast on hover. The Map key always offers the Dossier.
- Frames and motion come from the Tier 3 kit (`t3_kit.gd`, IDENTITY for the jump map) through one adapter,
  `godot/ui/campaign/map_frames.gd`: kit frames on the fleet and route blocks, kit order wells with the held press on the
  route rows, a kit key for Hide fleet, `enter` once per arrival and the kit's shutter (`leave`) when the fleet folds.
  Reduce Motion makes both instant. Only the ivory pick bar, ivory markers, Hunter callout and header scrim are the map's.
- Check: `godot --headless --path godot --script res://ui/campaign/test/campaign_map_d2_3809_check.gd` and `map_status_bar_check.gd` in the same folder.

### Council picks: title, fonts, flagship pick, rival lines (R436, issues 1401 to 1407)

Ryan picked these from the Council triage sheet on Nov 23 2026 (board/review_1123/council/PICKS.md).
- **Fonts (C28).** Four faces, one job each: Big Shoulders Display for headers, Barlow for body text, Azeret Mono for
  numbers, Michroma for the wordmark only. Oxanium, Chakra Petch and Barlow Semi Condensed no longer ship (issue
  2378). "VICTORY" and every other card title use one face.
- **Title (C4).** The title backdrop frames the Hollow Sun, not a ship. The gold wordmark stays (R327).
- **Flagship pick (C37 A, issue 1406).** Three-quarter key light, a slow turn, a hull that reads about twice as large, lit
  engines and dark fins (R347, R360), over the live Hollow Sun. Reuse the battle world's core, disc and lens, not a painted
  image. Reduce motion holds the hull at the starting angle. The front-end headless check compares the opening ship's
  projected bounds with the old camera and checks the full turn at two stage widths. After green checks and review,
  capture the installed Sunward flagship through `tmo.bat` using `front_end_shots.gd` with
  `<shots folder> <reviewed commit> --no-showcase --only=C37 --expect=1920x1080` on Forward+.
  The reviewed commit must match the provenance commit or its prefix. The caption uses the same 12-character commit
  prefix as the picture footer.
- **Reward card (C12).** Rebuilt in the orders style (square near-black, Big Shoulders title, key after the words, a hull
  picture per wreck). A mock-up goes to Ryan first (9.10).
- **Game icon (C26).** A Hollow Sun mark. Ryan picks one of the themed variations (C26b sheet) before the exe icon and boot
  splash change.
- **Rival lines (C40).** R85 stays: each sector sends its own hunter. Rival memory lines are rewritten as first meetings,
  not as returns.

## 3. Steps

1. **Name the decision.** One sentence: what does the player decide on this screen? Everything is ranked by how much it
   helps that decision.
2. **Options.** Two or three flat mockups at 1920 by 1080 that differ on real choices (where the list sits, how much is in
   boxes, how many colours), with the same real content in each. The Board makes these on a Design canvas; the generator for
   the map's three is contrib/opus/ui_map_design/mockup_gen.py.
3. **Pick.** Ryan picks, or mixes. Ask what to keep from the present screen before building.
4. **Brief.** One file in contrib/opus/briefs/: his words, the layout with sizes, what stays, what leaves and where it goes,
   the done test. docs/archive/briefs/campaign_map_briefing.md is the pattern.
5. **Build** in the game from the brief, theme first.
6. **Capture** on the PC at 1080 and 1440: the plain state, a busy state, each overlay, a hover, and a damaged or edge case.
   Look at them at full size against the mockup: alignment to the grid, no overlaps, the ember only where it should be.
7. **One image to Ryan**: the new screen beside the old one.

## 4. The checks that prove it

- contrib/opus/tools/ui_spec_tests.js and the standing checks pass; the screen's own read-only test passes (opening a screen
  never changes the run or the save: test the property, not the spelling of a call).
- The "Godot game checks" job loads every script and scene and plays a bot battle.
- Captures exist for every state in step 6, from the final commit.
- The pull request lists every moved item and where it lives, and carries the impact sweep (callers, saves, twins, every UI
  path, which tests ran).

## 5. Traps

- A screen that only reads up close. Ryan, on the map's first in-game capture: "It's hard to read all the stops after the
  first. I'm okay with no text but it's hard to even see the icons right now." Quiet does not mean invisible: dimmed things
  still need an icon that reads (R170).
- A screen that never changes. Same capture: "There's no change when you're going to a new system or getting closer in round
  2 or 3 to the star?" A screen the player sees many times must show where they are in the run (issue 420).
- Cut-off sentences with dots. Give text its room or write it shorter.
- "Only reads" claims that are not true: a draw call that creates a record (Muse's check of PR 349). Use the read-only
  lookups (C.nemRead).
- Captures that are staged but never committed: the picture Ryan judged must be in docs/shots/ from the final commit.

## 6. Worked examples

The battle screen: three layouts captured over the real battle (issue 271 step 1, contrib/opus/reviews/battle_screen_ember_options.md),
Ryan's pick E1 (R210), the build (step 2, contrib/opus/reviews/battle_screen_ember_build.md, pictures in
docs/shots/ui_battle_ember/build/).

The campaign map: three options (contrib/opus/ui_map_design/), the brief (docs/archive/briefs/campaign_map_briefing.md), the
build on opus/issue-344 (pull request 349), the finish (issue 418) and round 3 (issue 420: the approach to the star across
three sectors, and stops ahead readable by icon).

## 7. Job template (one screen from a brief)

For new work use the dated line in contrib/opus/LOOP.md "The seats". Match Owner and Branch, select one Tier
(light, normal or heavy) and add Base only for a dependency. Include Effort (Codex) or Models (Muse) when applicable.
Put the screen spec and reference paths below the block.

```
Owner: neon
Brief: below
Deliver to: godot/ui/SCREEN/, godot/ui/theme/ (only what the theme lacks), docs/shots/ui_redesign/SCREEN/
Branch: neon/issue-<number>
Tier: normal
Done when: the checks pass with a read-only test for the screen; captures at 1080 and 1440 of every state the brief lists are committed from the final commit; the report lists every moved item and where it lives. What Ryan will see: the new screen beside the old one.
```

One screen is one or two build runs and one or two capture runs, plus one Ryan look.

## 8. Current battle screen

The BDB-2 deck runs along the foot of the screen. The H6-B target card stands over its range ruler (section 2, RULEBOOK 9.5).
Keep the enemy's violet markers, the acting enemy's lavender ring and the mint ring under your other ships.

## 9. Seat

The Board designs the options, writes the brief and judges captures. For new builds, captures and fixes use the
dated routing in contrib/opus/LOOP.md "The seats". Keep existing assignments. Use RULEBOOK 2.10 for independent
PR review. Muse may add optional design feedback on finished work (R541). No merge waits for it.
