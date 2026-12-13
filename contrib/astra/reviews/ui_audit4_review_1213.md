# Holistic Audit #4 | UI review, Dec 13 | Refs #3860

**Hold Tier 3 sign-off.** The new HUD gives two answers for the same click. R6 calls turns free. Main's rules page says passing a friendly ship costs extra. All nine PRs passed **All checks**, but the five-screen comparison is missing.

## What can mislead a player

Source observations use file names under `godot/`. Tiers 1 and 2 refer to main unless a PR is named. Tier 3 uses the three open heads alongside main's Admiral Desk and Settings.

1. **Battle #3379.** The Controls page says “that ship again” to close and “click the hex or target again” to confirm (`hud.gd:607,610`). A second click on the pinned enemy closes it without firing (`battle.gd:8233-8240`, `h5_h6b_hud_check.gd:793-794`). Main's Help still promises fire (`campaign_ui.gd:2314`). Classic Space ends the fleet turn, despite “End the ship” in Keys and the empty-plan message (`campaign_ui.gd:2390`, main `battle.gd:7673,7877-7878`).
2. **Shipyard #3357.** “Free 60-degree turns per activation” contradicts the normal cost of one movement point (`shipyard.gd:816,824`, `rules.gd:2577-2586`). Swivel Arc Mounts widen the fore diagram to 90 degrees each side while the tooltip still says “Fore (-60 to +60 deg off bow)” (`shipyard_diagram.gd:40-45,83-84`, `shipyard_theme.gd:317-323`, `rules.gd:626-630`). The summary and its test allow 99% hit chance. Battle caps it at 95% (`shipyard_theme.gd:269,305`, `shipyard_r6_arcs_test.gd:303`, `rules.gd:3578`).
3. **Rules reference #3824, PARTLY.** Live gun and Mark I tables pass `rules_reference_1454_check`. “Pass over or under a ship” should specify an enemy ship. The page lists falloff past best range but omits the two aim points lost per hex from the second through the best. A lance with 82 aim starts at 72 at six hexes before other modifiers (`rules_reference.gd:45-48,65-67,94-95,162-168,185`, `rules.gd:2461-2470,3494-3504`, `rules/data/tables.json:36,1548,1676`).
4. **Main forecast, inferred.** Plan a two-hex Sunward move and aim a flank battery. The total includes the 45% bonus while the per-shot figure can still show stationary damage. `tg.merge(volley[i], true)` leaves the old `dmgMult` intact because the preview returns no replacement (`battle.gd:8896-8907,10609-10613`, `battle_api.gd:728`, `rules.gd:3456-3458,3816,3923-3941`, `rules/data/tables.json:194`). #3379 suppresses this old hover tip (`battle.gd:8105-8106`).
5. **Settings merge risk, inferred.** GitHub flags #3379 as conflicting. Main and #3379 each add a different eighth Battle control at `title.gd:436`, “Colorblind mode” and “Battle deck”. Combined fit at 130% is untested.

## Tier 1A | Battle #3737, merged #3744

| Item | Result and proof |
|---|---|
| 1. Forecast | **DONE** 17 px reasons, damage or blocker first, compact gun rows on main (`battle.gd:8888-8889,8938-8955`). See finding 4. **PARTLY** #3379 leads with best odds or a blocker. Damage follows the weapon list on pin (`target_card.gd:464-470,753-807`). |
| 2. Badges | **DONE** Quiet Azeret Mono Space, Tab, Q and E, separate plan row (`ledger.gd:352-362,1062-1089`, `brand.gd:24`, `glass_shell.gd:279`). **PARTLY** #3379 compact orders use hover for keys and full labels drop them if tight (`ledger.gd:1136,1295,1358-1379`). |
| 3. Hierarchy | **DONE** Alternating highlights Confirm plan and shows Enter. End ship recedes on a fixed baseline (`ledger.gd:253-256,355-362,1041-1068,1288-1291`, #3379 `ledger.gd:1193-1204,1246-1252`). **MISSING** Classic skips that card and falls back to End turn (`battle.gd:9622-9623`, `ledger.gd:244-258`). |
| 4. Controls | **DONE** Planning, Camera, Utility and mode-aware Space (`hud.gd:570-585`). **PARTLY** #3379 gives conflicting click instructions. |
| 5. Menu and end dialog | **DONE** Both use the authored modal (`hud.gd:1353,1369,1426`, `ui_f2_theme.gd:350`, #3379 `hud.gd:1553,1569,1626`). |

## Tiers 1B and 2B | Campaign #3739, merged #3745

| Item | Result and proof |
|---|---|
| 1. Run Options | **DONE** A short label and wrapped note replace the long checkbox. Done stays outside scrolling (`campaign_ui.gd:1052-1055,1128-1138`, `desk_polish_2029_test.gd:61-86`). |
| 2. Five boxes | **DONE** Drawer, enemy dossier, chips, conditions and dialogue use modal or recessed art (`campaign_ui.gd:1822,2928,3330,3387,3575`). |
| 3. Type and safety | **DONE** 22 px finish, Barlow Medium labels, distinct Abandon and Decommission, focus starts on Keep it (`ui_f2_theme.gd:20,526-540`, `glass_shell.gd:94`, `campaign_ui.gd:357-366,2973,2982,3252-3256,3331`). |
| 3. Protocols | **DONE** Neutral siblings, one focused choice and affected count including zero (`campaign_ui.gd:395-401,3183-3200`, `choice_button.gd:32`). |
| 3. Feedback | **PARTLY** 95 ms hover respects Reduce Motion. Mouse gets an immediate inset. Enter and Space go straight to disabled (`orders_kit.gd:430-448`, `choice_button.gd:31,55-62`). |
| 4. Admiral | **DONE** Four small picks, one larger dossier with doctrine, effect and fleet silhouettes, no repeated selection badges (`campaign_ui.gd:872-883,946-961,994-1027`, `desk_polish_2029_test.gd:69`). |
| 4. Event | **PARTLY** Action and gains or costs precede prose. Visible faction-locked options get no chips (`campaign_ui.gd:407-427,3023,3411`, `campaign.gd:3476-3483`). |
| 5. Fleet | **DONE** 32% roster, 42% ship and refits, 26% inspector. One heading, aligned arc, damage, range and reload shared with Full specs (`fleet_manifest.gd:35-39,234-247,290-298,321-355`, `shipyard.gd:331`). |
| 5. Shipyard | **DONE** Repair, upgrade and refit under matching stats with previews, sale apart, New hull beside stock (`shipyard.gd:314-315,374-405,438-441`). **PARTLY** #3357 keeps previews, separate sale and broker stock but moves all three orders to one side stack (`shipyard.gd:724-729,981-1035,1059-1063`). |
| 5. Salvage | **DONE** MVP and losses, expandable report, fixed Confirm salvage (`campaign_ui.gd:3083-3092,3237-3244`, `wreck_ledger.gd:220-230`). |
| 5. Debrief | **DONE** 104 px admiral. A loss cross opens the killmail or a captain choice for multiple losses (`debrief_ledger.gd:408-415,486-487,626,897-899`). |

## Tier 2A | Front end #3738, merged #3742

| Screen | Result and proof |
|---|---|
| 1. Title | **DONE** Cinematic backdrop, gold name, one ember focus rule, grouped links and healthy save preview under Continue (`main.gd:859-863`, `title.gd:115,146-180,218-245`). |
| 2. Settings | **DONE** Two columns, distinct switches, stepped choices and sliders, mono percentages and fixed Done (`title.gd:503-535,684-783`, [Settings](../../../docs/shots/issue-1454/F2_settings_normal.png)). |
| 3. Loading | **DONE** Sector or destination, crest when known, one indeterminate sweep, static under Reduce Motion, no fake percentage (`load_screen.gd:65-76,100-143`). |
| 4. Career | **DONE** Featured Service Record above lifetime figures, including a first-run state (`career_screen.gd:167-169,244-281`). |

**DONE** Scale, checks and punctuation (#3737 item 6, #3739 item 6, #3738 item 5). Local `ui_spec_tests.js` passed 233/233. No new en or em dashes in these diffs. CI passed on all three heads. Scale checks include `ledger_readability_test.gd:454`, `desk_polish_2029_test.gd:61`, `title_settings_test.gd:247` and `career_readability_test.gd:171` from 90% to 130%. Campaign checks include `shipyard_gantry_test`, `fleet_manifest_test`, `wreck_ledger_1402_test` and `debrief_ledger_test`.

## Tier 3 | #3370 principles

**DONE** Shared kit #3815 and fix for missing frame metadata #3847 (`t3_kit.gd:342-344`, `t3_kit_check`). The [demo](../../../docs/shots/ui/t3_kit_3808/t3kit_r1_demo_720_not_wired.jpg) is labelled “NOT WIRED”.

1. **PARTLY** Motion. D2 locks in with an ember scan, recesses pressed rows and closes the fleet with a shutter (`map_frames.gd:47,55,129-139`, `campaign_ui.gd:1537,1616,1650`). Reduce Motion bypasses the kit animations (`t3_kit.gd:112-120,248,273,379,420`). **MISSING** Battle readout ticks and hull or shield scar lag. H8 draws values and bars directly (`ledger.gd:809-811,829,873-894`). Run Options and Settings still slide for 0.22 s (`campaign_ui.gd:1048`, `title.gd:480,496`, `orders_kit.gd:658-663`).
2. **PARTLY** Hex motifs. D2 has 60-degree chamfers but a plain divider. R6 draws its own wedges (`map_frames.gd:26,67-70`, `shipyard_diagram.gd:258`). **PARTLY** Ship silhouettes. Battle shares PROW/MID/ENG masks across deck and pin (`h5_theme.gd:177,217,287-289`, `ledger.gd:1799`, `target_card.gd:529`). R6 lists broken parts beside a whole ship and Debrief uses a fleet portrait without cutaways (`shipyard.gd:664-669,855-862`, `ledger_ship.gd:10`). **MISSING** Hollow Sun ticks on target, jump and load (`target_card.gd:929-958`, `map3d.gd:2172-2189`, `load_screen.gd:136-143`).
3. **MISSING** Five-screen sign-off. I found no matched sheet with titles and logos removed. Frame shapes, warning colours and icon weights differ.

| Screen | Border, bevel, colour and icons |
|---|---|
| Battle #3379 | Square layered bevels, raised orders, Glacier shields, low hull below 35%. Fore icon uses a 2-unit stroke in a 32-unit view at 20 px, about 1.25 px (`deck_frame.svg:13-20`, `ledger.gd:777,810,1026-1028,1754-1764`, `arc_fore.svg:1-2`). |
| Campaign Map #3816 | Kit chamfers and wells, ivory pick, Hunter red diamond, low hull below 35%. Custom drawn arrow and outlined Jump remain (`map_frames.gd:26,34,47,78`, `campaign_ui.gd:1653,1668,1759,1778`, PR body). |
| Shipyard R6 #3357 | Square bronze frames, separate 32 px PNG arcs, Glacier shields. **Any** damage turns hull warning red, even 99% health (`shipyard_theme.gd:21-22,83-96,224`, `shipyard.gd:872-880,928-929`, `shipyard_art/panel_console.png`). Fleet does this too (`fleet_manifest.gd:296`). |
| Admiral Desk | F2 tabs and recessed dossier, faction stripe, silhouettes instead of weighted kit icons (`campaign_ui.gd:831,946,991,1003,1018`). |
| Settings | F2 modal, inset switch, ember on-state, text chevron (`title.gd:480,496,693,709,738`, `orders_kit.gd:646`). No common 1.5/2 px icon treatment across the five (`t3_kit.gd:61-64,82-87`). |

4. **MISSING** Evidence of the remove-every-card mockups. In game, Campaign (**PARTLY**) leaves the header bare and frames fleet and routes (#3816 body). Shipyard (**MISSING**) still boxes four passive stats (`shipyard.gd:814-824`). Debrief (**PARTLY**) uses columns and framed heir choices (`debrief_ledger.gd:242-266,763-765`).
5. **PARTLY** Utility versus Identity. D2 assigns Identity to route wells and Utility to keys (`map_frames.gd:47,55`). Settings, hints, save/load, accessibility and hit tables use familiar controls. H8-1/H8-5, H6-B and R6 have dedicated art but bypass the kit's role labels (`t3_kit.gd:41-42`, screen evidence above).

## Standing checks

Depth **PARTLY**. Main still draws a flat Confirm with `draw_rect` (`ledger.gd:1285-1291`). #3379 adds raised and pressed faces (`ledger.gd:1754-1769`).

Targeting **PARTLY**. #3824 colorblind shapes **DONE** ([hex comparison](../../../docs/shots/issue-1454/CB-1_c140_off_vs_on_41929307.jpg), `board.gd:691-696`). #3379 clears circles on player fire, but incoming enemy fire still selects a ring on single-hex victims (`battle.gd:5244-5263`, `ship_view.gd:1200,1434`, `line_style.gd:372`). Hints still say “red ring” (`battle.gd:9860`). R6 range guides are outside combat targeting.

1080p **PARTLY**. H6-B checks 17 px and 4.5 to 1, R6 checks fit and D2 checks map clearance (`h5_h6b_hud_check.gd:398-414`, `shipyard_r6_arcs_test.gd:137-172`, `campaign_map_d2_3809_check.gd:81,203`). Ryan's bar 15 **PASS** for D2 and Salvage. Route details and full reports sit one click away.

I used existing pictures and CI in this code-only lane. Combined layouts, live motion and contrast over both sky extremes remain unverified.

Reviewed main `eec8060d10edf6a8c6888cedb0a5a84235975830` (same game as checkout `e61e74558`), #3379 `b5c7b2af26724cb206b1b83d86d210fc331fda5c`, #3357 `c15244159027969ce7e7e18de87af65b0e56ec27`, #3816 `c2d0120467afc61e8d325dcc54350b16d0742b71`.

## Ranked fixes

1. Correct the second-click and Classic Space instructions. Preserve both Settings controls and test them together at 130%.
2. Use the same rules for forecasts, R6 tooltips and Help. Check a moving broadside, swivel mount, friendly crossing and six-hex shot.
3. Remove the incoming target ring. Align hull warnings, frames, icon weights and motion. Trim passive boxes and finish shared cutaways and ticks.
4. Close the missing Event and keyboard feedback cases. Compare all five screens without branding at 1080p, with Reduce Motion on and off.
