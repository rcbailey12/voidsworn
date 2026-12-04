# B3 screen text audit and mockups, R2

Ryan picked A (Plain) for run 3. The audit and mockups below are the record of the pick.

Refs #2732. R2 answers the review of `5fbc44ba` on PR 2751. Mockup source checkout `484c61b02a0c1d3f043a8621165f2ca5263f356a`. These are paper designs, not game captures. No game code, data or live wording changed.

**My pick is A (plain).** On the map, the route and danger are easier to spot when the board description sits behind Route details. In the yard, price and Command points stay where you compare offers, without repeating the weapons from Full specs. In Lineage, A now shows both effects before you choose. B (busy) leaves more of the full rules on the page. Pick B if it saves you enough opening and closing to be worth the extra reading. Neither option hides a cost, blocked reason, permanent consequence, or action needed to move forward. **Ryan’s pick is still open.**

| Screen | A · Plain | B · Busy |
| --- | --- | --- |
| Campaign map | [A, R2](../../../docs/shots/issue-2732-codex/01_campaign_map_A_R2.png) | [B, R2](../../../docs/shots/issue-2732-codex/01_campaign_map_B_R2.png) |
| Sector intro | [A, R2](../../../docs/shots/issue-2732-codex/02_sector_intro_A_R2.png) | [B, R2](../../../docs/shots/issue-2732-codex/02_sector_intro_B_R2.png) |
| Shipyard list | [A, R2](../../../docs/shots/issue-2732-codex/03_shipyard_list_A_R2.png) | [B, R2](../../../docs/shots/issue-2732-codex/03_shipyard_list_B_R2.png) |
| Shipyard summary | [A, R2](../../../docs/shots/issue-2732-codex/04_shipyard_summary_A_R2.png) | [B, R2](../../../docs/shots/issue-2732-codex/04_shipyard_summary_B_R2.png) |
| Full specs drawer | [A, R2](../../../docs/shots/issue-2732-codex/05_spec_drawer_A_R2.png) | [B, R2](../../../docs/shots/issue-2732-codex/05_spec_drawer_B_R2.png) |
| Tooltip | [A, R2](../../../docs/shots/issue-2732-codex/06_tooltip_A_R2.png) | [B, R2](../../../docs/shots/issue-2732-codex/06_tooltip_B_R2.png) |
| Prizes | [A, R2](../../../docs/shots/issue-2732-codex/07_prizes_A_R2.png) | [B, R2](../../../docs/shots/issue-2732-codex/07_prizes_B_R2.png) |
| Run debrief | [A, R2](../../../docs/shots/issue-2732-codex/08_run_debrief_A_R2.png) | [B, R2](../../../docs/shots/issue-2732-codex/08_run_debrief_B_R2.png) |
| Progression | [A, R2](../../../docs/shots/issue-2732-codex/09_progression_A_R2.png) | [B, R2](../../../docs/shots/issue-2732-codex/09_progression_B_R2.png) |
| Lineage | [A, R2](../../../docs/shots/issue-2732-codex/10_lineage_A_R2.png) | [B, R2](../../../docs/shots/issue-2732-codex/10_lineage_B_R2.png) |
| Career | [A, R2](../../../docs/shots/issue-2732-codex/11_career_A_R2.png) | [B, R2](../../../docs/shots/issue-2732-codex/11_career_B_R2.png) |
| Help | [A, R2](../../../docs/shots/issue-2732-codex/12_help_A_R2.png) | [B, R2](../../../docs/shots/issue-2732-codex/12_help_B_R2.png) |
| Modals | [A, R1](../../../docs/shots/issue-2732-codex/13_modals_A_R1.png) | [B, R1](../../../docs/shots/issue-2732-codex/13_modals_B_R1.png) |
| Battle mockup only | [A, R2](../../../docs/shots/issue-2732-codex/14_battle_A_R2.png) | [B, R2](../../../docs/shots/issue-2732-codex/14_battle_B_R2.png) |

The modal pair was not in the review and stays at R1. All 28 R1 files, plus their provenance sidecars, are preserved in the same shot folder.

The PNGs are 1280 × 720 proofs with live labels, Godot table text and fixture ship names. Numbers that depend on a run are sample values, not new rules. Some short labels, such as Route details, are proposed access points. B keeps the active command key where it helps, but does not repeat the whole key list on the screen. The modal's B escape line illustrates first-use close help, not a printed key strip. In A, show the relevant key once the first time the action is available. Help always has the complete list. Keep the actual keys in both options. The battle shelf follows KEEL and carries no shortcut labels in either option.

## What R2 fixes

| Neon’s finding | What to look for in R2 |
| --- | --- |
| Lineage A hid the two effects. B started both effect sentences in lowercase. | A gives each skill one line, keeps **Skill details**, and shows the lockout before either choice. B shows both full effects with capitalized starts. Both lead to the same confirm. |
| No active page cue in Progression, Career or Help. | Both options underline **Hull variants** and **Records**, mark **Keys** with a left rule, and use a quieter text strength for the other tabs and topics. |
| Shipyard summary B dropped Garrick Vashti. | Both summaries show **Captain: Garrick Vashti** above the optional guns and ability. |
| Progression A omitted the renown link. Progression and Help both omitted Back. | **How renown works** opens the explanation in A. B prints it on the page. Both Progression and Help have a fixed **Back** at bottom left in A and B. |
| Battle moved the objective over the grid and left out KEEL’s top-right block and shield pool. | Turn and **Breakthrough** sit above the board at top left. **Menu**, enemy fleet, Heat and Nemesis sit at top right. The shelf shares one Glacier shield pool and one hull bar, guns, target, damage and orders in both. A collapses the log. B shows three log lines and a short objective rule, without moving any plate. This is a B1/B2 reference only. |
| Inconsistent damage, sector, Enter and command-point copy. | Full specs and Tooltips use **4 × 6 damage**. Tooltips already spelled out damage in R1. R2 uses the same multiplication sign and spacing in both places. Debrief uses **Sector II**. Help A uses **Confirm** next to **Enter**. Use **Command points** on labels, **command point(s)** in running text, and **6/10** for used/capacity. Apply this to map, sector intro, shipyard and prizes. No bare CP in the R2 mockups. |

## How to read the caps

Numbers are maximum characters in one visible piece, then maximum wrapped lines at the tested width. Spaces and punctuation count. Ignore markup and use the display string after substitution. The same text must also fit in pixels at the current font size and UI scale. Keep the 17 px floor at 1080 and a 4.5:1 contrast floor. The fixed action and price never move out of reach. At narrower widths, stack columns and scroll inside the page or dialog. Do not shrink the type.

For fixed text and data, the table gives the longest member of the named pool where it was enumerated. For composed text it gives a rendered example or a stress case, marked as such. Numeric saves, lists and player names cannot be given a real static maximum solely from the UI. The rename field is already capped at 28 characters. Older names and overflow keep their full value in an opened detail, even when the summary wraps or elides. Long prose and lists keep their text in a scrolling detail, split into field rows or paragraphs. A cap on the visible piece never becomes a cap on stored data.

## Audit table

| Screen | Visible role | Longest live string or stress sample | Proposed cap (characters / lines) |
| --- | --- | --- | --- |
| Campaign map | region name | Asteroid frontier (17; tables) | 26 / 1 |
| Campaign map | approach and sector holder | Held by the Meridian Directorate (32; format) | 42 / 2 |
| Campaign map | sector condition | Wreck belt. Old battle wreckage everywhere: more debris hexes (−10 to hit inside), and wreckage adds 15% to every battle’s pay. (127; tables + format) | 52 / 2 badge, 144 / 4 detail |
| Campaign map | route name / next action | JUMP TO HOLD THE STATION (24; format) | 32 / 2 |
| Campaign map | route number / danger / payoff | Nemesis meeting. Deadly fight. Pays Signal of Kovar (rare or better) and salvage (80; format stress) | 18 / 1 each, 54 / 2 reward detail |
| Campaign map | selected fight / rival tag | Elite fight against the Meridian Directorate (rival raiders) (60; format stress) | 62 / 2 |
| Campaign map | selected objective | Hold the station: keep enemies off the station through round 6, or destroy the command ship. (92; format) | 100 / 3 |
| Campaign map | route intel tooltip | Keep enemy ships off the friendly station until round 6 ends. Every enemy ship next to the station at the start of a round knocks out 1 integrity. Its batteries fire on enemies that come close. Veteran captain: Their largest ship has an elite captain. Close quarters board, at an orbital station. (296; format stress) | 120 / 3 per field, 4 fields above fold |
| Campaign map | command-point readout | Command points: 6/10 (20; R2 format) | 30 / 1 |
| Campaign map | fleet row / purse / nav | Promote captains and refit (26; UI + tables) | 28 / 1 name, 26 / 1 action, 8 / 1 number |
| Campaign map | Nemesis warning / dossier | Nemesis fight, then use the stop. (33; UI) | 48 / 2 cue, 128 / 4 per dossier entry |
| Campaign map | key, rivals, cores, Threat and run details | About one ordinary fight in five comes from a rival outside the sector’s main enemy; its row and its card say so. (113; UI) | 36 / 1 heading, 144 / 4 per paragraph |
| Sector intro | sector title | Sector III: Asteroid frontier (29; format) | 34 / 2 |
| Sector intro | enemy signal | Scanners confirm Meridian Directorate ahead. (44; format) | 60 / 2 |
| Sector intro | transit gains | With the flagship broken, the fleet jumps deeper. Fleet command expands: +3 command points, and crews patch 40% of every hull during the transit. (145; UI) | 58 / 2 per concise field, 160 / 4 full |
| Sector intro | command-point gain | Command points: +3 (18; R2 format) | 28 / 1 |
| Sector intro | faction briefing / route teaching | Pick a route across the sector map. Battles carrying a core’s signal pay out that core’s protocols, so the route you choose shapes your build. The flagship of the sector waits at the far end. (191; UI + tables) | 220 / 5 per paragraph |
| Sector intro | condition / Nemesis consequence | Wreck belt. Old battle wreckage everywhere: more debris hexes (−10 to hit inside), and wreckage adds 15% to every battle’s pay. (127; format) | 144 / 4 per field |
| Sector intro | admiral voice / condition flavor | First Admiral Ilsa Kassar: "Active conflict zone confirmed. Expect third-party or garrison reinforcements to enter engagements without warning." (144; voice tables + format) | 180 / 5 per line of speech; 2 paragraphs |
| Sector intro | primary | Plot a course (13; UI) | 20 / 1 |
| Shipyard list | section / list title | Ships in your fleet (19; UI) | 26 / 1 |
| Shipyard list | owned hull name / Mark | Resolve of the Reach · Mk III (29; format) | 28 / 1 name, 8 / 1 Mark |
| Shipyard list | stock name / role | Daybreak-class dreadnought (26; tables) | 36 / 2 name, 16 / 1 class |
| Shipyard list | stock command cost and stat line | Battleship · 5 command points · Hull 220 · shields 60 · speed 2 (63; R2 example) | 80 / 2 |
| Shipyard list | purchase / repair / upgrade | Upgrade to Mk III for 999 credits (33; format stress) | 40 / 2, 12 / 1 price token |
| Shipyard list | availability / price preview | Links ripped out. No synchronized fire or Archive restore. (58; UI) | 72 / 2 reason; 42 / 2 delta |
| Shipyard list | market explainer / offer detail | Keeps the forward null lance and adds a null spire turret that shoots down squadrons on every side, paid for with 15 less hull (85). (132; tables + UI) | 160 / 4 per paragraph |
| Shipyard summary | selected hull identity | Resolve of the Reach · Daybreak-class dreadnought · Mk III (58; format stress) | 28 / 1 name, 36 / 2 class, 8 / 1 Mark |
| Shipyard summary | core stats | 5 command points. Hull 220, shields 60, speed 2, turns 1. (57; R2 format stress) | 16 / 1 per stat label, 8 / 1 per value, 64 / 2 combined |
| Shipyard summary | weapons and arcs | Heavy sear flank battery (port), Heavy sear flank battery (starboard), Oath lance (fore), Spark flak (turret). (110; table-based loadout) | 64 / 2 synopsis, 32 / 1 per gun in specs |
| Shipyard summary | ability / refit labels | Ability: Concentrated fire (26; tables + format) | 36 / 2 each; 2 rows in summary, full list in specs |
| Shipyard summary | captain / action | Captain: Garrick Vashti (23; R2 example). Choose promotion perk (21; UI) | 28 / 2 action, 42 / 2 identity |
| Full specs drawer | open / close | Full specs  ▾ (13; UI) | 16 / 1 |
| Full specs drawer | recovered captain and perks | Comes with Commander Garrick Vashti, recovered from the reserve. The numbers include their perks. (97; format stress) | 144 / 4 paragraph, perks as 32 / 1 rows |
| Full specs drawer | shield / armor / mobility stats | Armor 30%   Speed 2 / Turns 1   Evasion 0 (39; format stress) | 28 / 1 pair, 4 stat rows before scroll |
| Full specs drawer | gun name / arc / damage / range / reload | Heavy sear flank battery / Starboard · 3 × 18 damage · range 5 · reload 2 (73; tables + R2 format stress, separate name and detail) | 36 / 2 name, 50 / 2 details per gun |
| Full specs drawer | ability and effect | Carriers start with wings in flight. Wings move and fight on their own each round. At round start, each ready carrier automatically replaces one lost wing if an adjacent hex is open and spares remain. Replacements fight from next round; one spare per hangar slot. (263; tables) | 36 / 2 name, 180 / 5 effect |
| Full specs drawer | refit/perk detail | When this ship braces, one uncovered ally within 2 hexes takes 20% less hull damage until its next turn. (104; tables) | 32 / 2 name, 144 / 4 effect |
| Tooltip | roster identity and condition | Resolve of the Reach / Daybreak-class dreadnought · Mk III / Hull 999/999 (69; format stress) | 28 / 1 name, 44 / 2 detail, 22 / 1 Hull |
| Tooltip | weapon quick facts | Starboard · 3 × 18 damage · range 5 · reload 2 (46; UI) | 54 / 2 |
| Tooltip | ability or refit preview | Carriers start with wings in flight. Wings move and fight on their own each round. At round start, each ready carrier automatically replaces one lost wing if an adjacent hex is open and spares remain. Replacements fight from next round; one spare per hangar slot. (263; tables) | 96 / 3 excerpt, full effect in drawer |
| Tooltip | locked / disabled reason | Confirm priority training first. (32; UI) | 72 / 2 |
| Prizes | title / instruction | Your boarders took 9 enemy ships. Keep, strip or sell back each one, then confirm once. (87; format) | 18 / 1 title, 92 / 3 instruction |
| Prizes | ship name / class and hull | Resolve of the Reach Daybreak-class dreadnought, 5 command points, 100% hull (76; format stress) | 28 / 1 name, 50 / 2 ship facts |
| Prizes | command headroom / ransom rule | Command points: 9/10 used, 10/10 after joining. (47; R2 format stress). Owners pay less for each ship you sell back to them. (52; UI) | 58 / 2 headroom, 56 / 2 rule |
| Prizes | option / availability / quote | Reinforced fore plating + 999 credits (37; format stress) | 10 / 1 action, 46 / 2 reason, 48 / 2 quote |
| Prizes | selection totals / confirm | You get: 2 ships join, 2 refits for the hold, +999 credits. (59; format stress) | 64 / 2 totals, 16 / 1 confirm |
| Prizes | ripped link warning / spec action | Kept, she joins with her links ripped out. (42; UI) | 50 / 2 warning, 16 / 1 spec |
| Run debrief | result headline / first loss | FIRST RUN COMPLETE. KNOWLEDGE CARRIES FORWARD. (46; UI) | 48 / 2 kicker, 32 / 2 headline |
| Run debrief | sector result and faction ending | The last hull goes dark in Sector III. The siphon relay burns down to slag on the Hollow Sun's rim, and Vesper's stars brighten for the first time in ninety years. Every chalked name goes home to the Reach except yours, still scraped off for the foundry sale. (259; tables + format stress) | 64 / 2 headline outcome, 260 / 6 full ending |
| Run debrief | run figures / timeline label | ENEMY SHIPS DESTROYED (21; UI) | 24 / 2 label, 8 / 1 value |
| Run debrief | renown / mastery / hull rewards | Whoever is named earns double for this line. (44; UI) | 54 / 2 note, 28 / 2 link, 72 / 2 per receipt row |
| Run debrief | priority training / claimant | The Matriarch of Nine Throats · Commander (41; tables + format) | 40 / 2 identity, 64 / 2 note |
| Run debrief | recap / fallen / fleet rows | Captains lost: 12 - full roll F (31; format stress) | 40 / 2 cue, 28 / 1 name, 60 / 2 per event |
| Run debrief | next faction / action / exits | PLAY AS MERIDIAN DIRECTORATE (28; format) | 36 / 2 primary, 18 / 1 exits |
| Run debrief | detail tabs / blocking reason | Confirm priority training first. (32; UI) | 38 / 2 title, 50 / 2 reason |
| Progression | heading and tab names | Hall of the fallen (18; UI) | 22 / 1 |
| Progression | renown detail / Back | How renown works (16; R2 action). Back (4; UI) | 20 / 1 detail action, 16 / 1 Back |
| Progression | totals / thresholds | Deepest sector (14; UI) | 22 / 1 label, 8 / 1 value |
| Progression | variant starter / renown explainer | Spend renown to add a variant hull to your faction's shipyards. It sits beside the standard hull whenever that hull is in stock. You have 999 renown. Renown comes from every run: battles, elites, flagships and sectors reached, plus 10% per Threat level. (253; format stress) | 132 / 3 lead, 144 / 4 per detail paragraph |
| Progression | card name / subgroup | The Matriarch of Nine Throats (29; tables) | 36 / 2 name, 46 / 2 subtype |
| Progression | card effect / unlock condition | Free repairs (repair docks, field repairs, event repairs and post-flagship regroups) restore half as much. Shipyard repairs are unaffected. (139; tables + format) | 120 / 3 summary, 180 / 5 detail |
| Progression | card stats / weapon list | 5 command points. Hull 220, shields 30, speed 2. Heavy sear flank battery (port), Heavy sear flank battery (starboard), Oath lance (fore), Spark flak (turret). (159; table-based stress) | 64 / 2 stats, 104 / 2 combined when it fits, 36 / 1 per gun in details |
| Progression | unlock / status / fallen entry | No captain has died yet. (24; UI) | 32 / 2 action, 42 / 2 identity, 104 / 3 loss row |
| Lineage | admiral / branch title | [*] Flagship and line: Flagship and line (40; tables + format) | 44 / 2 branch, 36 / 2 admiral |
| Lineage | intro / availability / reset rule | Pick one branch skill at levels 5, 6, and 7; its partner locks until you reset this line. (89; UI) | 120 / 3 per rule |
| Lineage | prompt / XP / next milestone | 3 branch picks ready. Capstone at level 8 (230 XP). (51; format) | 60 / 2 cue, 10 / 1 XP token |
| Lineage | skill name / state | The Flagship Takes the First Scar (33; tables) | 36 / 2 name, 24 / 1 state |
| Lineage | one-line choice effect / detail / choose | On Command, hold one ship’s volley until it moves. (50; R2 summary). Skill details (13; R2 action). Choose this skill (17; UI) | 54 / 1 effect, 20 / 1 per action |
| Lineage | skill effect | during Scramble all wings, extra wings may form an escort wall across the fleet, granting every friendly ship within 2 hexes of a carrier +25% screen refill and intercepting the first torpedo fired at each escorted ship this round. (231; tables) | 104 / 3 per preview paragraph, 240 / 6 in detail |
| Lineage | reset price / action | Reset line: 999 renown (22; format stress) | 30 / 1 |
| Career | tab / section / readout label | BEST SECTOR (11; UI) | 22 / 1 label, 8 / 1 value |
| Career | page lead / title rule lead | At the end of a run your admiral earns one title from how the fleet fought (a run needs %d battles or more). The strongest style wins. Each faction says it in its own words. (173; UI template) | 132 / 3 lead, 200 / 5 in guide |
| Career | admiral / faction / flagship identity | The Matriarch of Nine Throats · Meridian Directorate · Resolve of the Reach (75; format stress) | 36 / 2 admiral, 30 / 2 faction, 28 / 1 flagship |
| Career | medal name / requirement | Destroy your Nemesis's flagship in the final showdown. (54; story tables) | 30 / 2 name, 110 / 3 requirement |
| Career | title names across factions | the Flank-Breaker / the Flank Commander / the Side-Ripper / the Flanking Tide / the Turning Vane / the Wall of Arcs (115; story tables + format) | 32 / 2 per faction; 6 stacked rows in Titles |
| Career | title rule / earned count | Port and starboard flank weapons make up 55% or more of shots fired. (68; story tables) | 120 / 3 rule, 18 / 1 count |
| Career | history outcome / stats line | 2026-12-02. 99 battles, 999 kills, 99 ships lost, 99 prizes. Flagship: the Resolve of the Reach, 999 minutes. (109; format stress) | 52 / 2 outcome, 120 / 3 stats; overflow in record |
| Career | close / empty state | No runs recorded yet. Every run you finish, won or lost, is written here. (73; UI) | 16 / 1 close, 90 / 2 empty |
| Help | heading / section anchor | Cores, protocols and your flagship (34; UI) | 34 / 2 |
| Help | Back / campaign confirm | Back (4; UI). Confirm (7; R2 action) / Enter (5; key) | 16 / 1 action, 10 / 1 key |
| Help | teaching paragraph | Brace skips firing to cut incoming hull damage by 40% until your next turn. Ramming requires a clear straight line ahead and deals heavier damage with longer run-ups (capped at 40% of a healthy hull without protocols). Boarding an adjacent enemy can capture it outright; enemy boarders can cripple your systems, never steal your ships. Carriers start with squadrons already launched, replace one lost wing per round from spares, and let you order wings directly to Strike or Guard. Once per battle, trigger your admiral's Command; holding it until round 3 (or losing a ship) raises it to full power. (599; UI) | 220 / 5 per paragraph, scroll remainder |
| Help | key legend | Plan each ship's turn on its ghost: click a blue hex to move it, Q/E to turn it, click enemies to aim. Enter (or a second click on the hex or a target) plays the plan, Space ends the ship. Tab next ship, Backspace take back the plan's last step (with no plan, the last move, until the ship fires), 1 to 6 aim one weapon, B brace, V firing arcs, Esc clears the plan. On campaign screens: Tab and the arrow keys move between buttons, Enter presses, Esc closes a dialog, 1 to 9 pick a dialog's choices. (499; UI) | 42 / 2 action, 18 / 1 key, 144 / 4 per explanation |
| Modals | title / named object | Record The Flagship Takes the First Scar? (41; tables + format) | 48 / 2 |
| Modals | consequence / mandatory warning | The saved run could not be loaded. You can discard it and start again. Any recoverable profile progress stays. (110; UI) | 180 / 5 per paragraph |
| Modals | story/event copy | A battered Directorate escape pod drops out of stealth with its transponder wiped. Three junior officers aboard claim they cut their own Registry links and will share fleet firing tables for asylum. (198; event tables) | 260 / 6 per paragraph, then scroll |
| Modals | scripted story body | Attached is a secondary notice regarding Listening Post M-14, fourteen personnel, telemetry overdue by six hours. {rival} reached the station first. {rival_deed} Meridian's projection classifies an unscheduled detour as suboptimal and instructs you to proceed directly along the primary lane. Your intelligence officer switches her cortical link off for ten seconds and asks quietly whether you want to recover M-14's encrypted black box on your own authority. (460; story template stress) | 260 / 6 per visible paragraph; full scroll |
| Modals | choice / requirement / cost | Buy replacement rings from a passing freighter (45 credits) (59; tables) | 48 / 2 choice, 110 / 3 consequence, 56 / 2 requirement |
| Modals | result / reward detail | Each enemy capital ship your fleet destroys lets your nearest carrier launch a free wing, if it has a free hex beside it, and repairs 10% of its hull. (150; tables) | 200 / 5 per option, full comparison on focus |
| Modals | Back / confirm / destructive action | Discard the broken run (22; UI) | 28 / 2 |
| Modals | rename field / prompt | This hull carries your Command into every battle this run. Confirm its flagship name before jump. (97; UI) | 28 / 1 field, 132 / 3 paragraph |
| Modals | settings / value / save state | Quit to title (Continue starts from the last checkpoint) (56; UI format) | 38 / 2 action, 64 / 2 status |
| Battle (mockup only) | turn / ship plate / target | Fleet Marshal Petra Valk (24; tables) / 2 of 3 ships to act (19; R2 example) | 28 / 1 per name, 30 / 2 state; B1/B2 only |
| Battle (mockup only) | top-right fleet / Heat / Nemesis / Menu | Meridian Directorate, 2 ships (29; R2 example) | 36 / 1 fleet, 12 / 1 Heat, 28 / 1 Nemesis name, 12 / 1 per link; B1/B2 only |
| Battle (mockup only) | shield / hull pool and target damage | 135 / 135 (9; R2 sample pool). About 16 damage (15; R2 example) | 10 / 1 label, 12 / 1 pool, 22 / 1 damage estimate, 15 / 1 per shield or hull share; B1/B2 only |
| Battle (mockup only) | fleet strip slot | Relentless Ember (16; tables) | 28 / 1 name with full name on focus; B1/B2 only |
| Battle (mockup only) | objective / scenario rule | Breakthrough (12; tables) / Get ships off the far edge. End a move on a green hex to jump clear. (68; R2 summary). Hold the station?s full rule runs 193 characters (tables). | 28 / 1 title, 100 / 3 summary, full rule in terrain sheet; B1/B2 only |
| Battle (mockup only) | weapon / shot / command | Heavy sear flank battery (24; tables) | 36 / 2 name, 12 / 1 odds, 28 / 2 action; B1/B2 only |
| Battle (mockup only) | plan cue / key help | Enter (or a second click on the hex or a target) plays the plan, Space ends the ship. (85; current Help excerpt) | 32 / 1 action, 10 / 1 key, 100 / 3 first use; B1/B2 only |
| Battle (mockup only) | log / terrain / fit detail | Break their fleet. It flees once it has lost about two thirds of its strength. (78; tables) | 120 / 3 per entry in scrollback, 64 / 1 on the floating log; B1/B2 only |

## Where the rest goes

These are the routes to keep or add in the implementation run after Ryan’s pick. A proposed link is named explicitly here so a moved detail cannot disappear during implementation. All new detail actions must be reachable by mouse and keyboard. A passive hover can preview a detail, but is not its only route.

| Screen | What can leave the short view | How to get it back |
| --- | --- | --- |
| Campaign map | Full objective, encounter archetype and modifier, board and place, estimated odds and factors, payoff and follow-on stops | Focus or hover the route to see the existing preview. Add **Route details** to open the same content without jumping. Leave route number, name, danger and any Nemesis warning in the row. |
| Campaign map | Faction briefing, condition prose, rivals, cores, Threat, fleet details, renown/currency definitions and run inventory | **Map key** → This sector / Your run. **Fleet and refits** opens ships, captains, promotions, the hold and the faction action. **Map key** → Controls links to Help → Keys. Keep route keys and confirm working. |
| Sector intro | Faction briefing, route teaching and story; full Nemesis adaptation reason and quote | Open proposed **Sector details** before Plot a course. After closing the intro, **Map key** → This sector or the **Nemesis dossier** must still carry the same details. Keep the enemy signal, condition effect, transit gains and any active Nemesis warning visible. |
| Shipyard list and summary | Full stat comparison, flavor, weapon names and arcs, fitted refits, race-specific rules and pricing explanation | Select or focus the owned ship or hull offer → summary → **Full specs**. **Manage refits** leads to the hold and refit effects. Add **Shipyard details** for Mark and repair-rate explanations. Keep price, command points, affordability and irreversible result beside the action. Keep the current captain on both summaries. |
| Full specs and tooltip | Reload, per-gun facts, captain perks, long ability and fitted refit effects | **Full specs** stays directly reachable from yard, fleet and prize views. In A, **Weapon details** or the focused gun row opens full arc, damage, range and reload. Keep the ready/on-cooldown state visible whenever it affects a choice. A pointer tip is optional. |
| Prizes | Repeat specs and the diminishing ransom explanation | **Full specs** for each trophy, proposed **Ransom details** beside Ransom. Keep each Add/Strip/Ransom quote, disabled reason, command headroom and the live total visible before the one **Confirm**. |
| Run debrief | Full faction ending, timeline event text, full receipt, ship/captain loss list, core shifts and Nemesis lesson | **The record**, **Full receipt**, **Run timeline / Ship losses**, **Core sync**, **Nemesis lesson**, **View admiral line** and **View hull rewards** stay visible as links or grouped inside an explicit **Debrief details** action. In screen order, keep headline and first loss, what it bought, the heir, recap, next run, exits. Never unlock exits before priority training is confirmed. |
| Progression | Renown gain rules, expanded variant comparison, full card effects and fallen captain detail | Proposed **How renown works** in A, inline explanation in B, and a focusable **Full specs** or **Card details** for the selected entry. Keep tabs, Back and all unlock gates. **Hall of the fallen** still reaches each loss record. |
| Lineage | Long explanations, trunk readouts and caps on narrow windows | A shows both one-line effects and has **Skill details** before choosing. B shows both full effects. The existing **Confirm choice** repeats full effect, cost and lockout. Keep branch, state, level and price in view. Long mastery and reset rules are readable in the scroll and remain available before any reset. |
| Career | Full ship list, title aliases by faction, detailed records | Proposed **Full record** on each admiral. Keep Records, Medals, Titles, History and Chronicle. A title shows the current faction alias and its earning rule, with all six aliases available in a stacked detail. |
| Help and modals | Repeat shortcuts from the page foot, modal body or map and battle rails | **How to play** → Keys and **Menu** → Controls in battle. Add map and campaign keys to the same source. Keep first-use tips dismissible and replayable from Help. Help keeps **Back** at bottom left. Dialog close and confirm still work after removing their repeat teaching. Warnings, requirements and outcomes stay in the dialog before the action. |
| Battle | Repeat button-key strip and full objective explanation | B1/B2 only. Keep the KEEL positions. Use **Menu** → Controls, the objective and terrain detail, and the **Log** toggle or L for history. Keep live order state and turn handover. No new terrain names drafted here. #2473 owns singular/plural Hollow Sun, moon and comet wording, including hover, report and help variants. |

## Proof and next run

Paper diagnostic, rerun for R2: **Shipyard list / stock name**. A standalone length check counts a deliberately overlong 37-character string against the 36-character stock-name cap and names both the screen and the role:

```text
FAIL Shipyard list / stock name: 37 characters > 36
```

The check also accepts the live 26-character stock name. For R2, all 26 new PNGs passed the 1280 × 720 size, text bounds, text overlap and provenance checks. The R1 modal pair was not changed. These checks do not run the game or make the proposed links live.

After Ryan’s pick, wire the caps in the shared orders kit and each nonbattle caller, then make the same injected string fail a real UI test with screen, role, measured width and line count. Check that the live data and fixture samples either fit or open the named full detail, that active warnings and prices are not shortened away, and that layouts fit at 1080, 1440 and a narrow window at Larger. Tab through every moved route. Verify modal focus enters on the safe action for destructive dialogs, stays in the top dialog, closes only the top layer on Esc, and returns to the opener. Confirm one prize payment and no debrief exit before priority training. Repeat with long names, long option text, and long scrolling history. B1/B2 gets the battle mockup, not changes from B3.

## Run 3 in-game routes

| Screen | Open it here |
| --- | --- |
| Campaign map | **Route details** opens objectives, board, payoff and follow-on stops without jumping. **Map key** keeps This sector, Your run and Controls. **Fleet and refits** still opens fleet work. |
| Sector intro | **Sector details** keeps the briefing, teaching, voice and adaptation explanation. **Map key** keeps the sector information afterward. |
| Yard and fleet | **Shipyard details** has repair and Mark rules. **Offer details** has the hull comparison and **Full specs**. The selected ship has **Full specs** for weapon arcs, damage, reload and fitted refits, plus **Captain details** for experience and perks. The roster tooltips are previews. |
| Prizes | **Full specs** stays on each prize and **Ransom details** explains declining offers. Quotes, command headroom and totals stay in the choice. |
| Run debrief | **The record** has the full faction ending. **Full receipt**, **View admiral line**, **View hull rewards**, **Run timeline**, **Full fleet**, **Core sync** and **Nemesis lesson** lead to their respective details. Confirm priority training before leaving. |
| Progression and Lineage | **How renown works**, **Full specs** on variants, **Skill details** on both choices, and **Trunk: levels 1 to 4** keep the rest reachable. Unlock gates and the partner lockout stay in the short view. |
| Career | **Full record** has flagship names and the admiral’s titles. The **Titles** tab has each earning rule and **Faction titles** lists all aliases. |
| Help and modals | **How to play → Keys**, also under **Map key → Controls**, has the full set of moved shortcuts. The first-use map card teaches route number and Enter once. In destructive dialogs, focus starts on the safe action. |

`godot/ui/test/plain_screen_check.gd` runs the live screens headless at 1920 × 1080, 2560 × 1440 and 1024 × 768 with Larger. Its picture mode is `-- --shots <folder>` through the PC watchdog from a GPU-enabled lane, without `--headless`. It checks the original 1920 × 1080 frame, then writes a labelled 1280 × 720 PNG and its provenance sidecar. Lane I does not run this picture mode.

## Source trail

- Campaign map and sector data: [campaign view](../../../godot/campaign/campaign_view.gd), [map intel](../../../godot/ui/campaign/map_intel.gd), [campaign UI](../../../godot/ui/campaign/campaign_ui.gd), [campaign text tables](../../../godot/campaign/data/campaign_tables.json), [admiral voices](../../../godot/story/data/voices.json), [condition flavor](../../../godot/story/data/situations.json), [story arcs](../../../godot/story/data/arcs).
- Shipyard, prizes, debrief and modals: [shipyard](../../../godot/ui/campaign/shipyard.gd), [fleet manifest](../../../godot/ui/campaign/fleet_manifest.gd), [prize fixture](../../../godot/campaign/test/fixtures/issue_1125/prize.json), [debrief ledger](../../../godot/ui/campaign/debrief_ledger.gd), [rename dialog](../../../godot/ui/career/rename_dialog.gd).
- Progression, Lineage, Help and Career: [campaign UI](../../../godot/ui/campaign/campaign_ui.gd), [Career screen](../../../godot/ui/career/career_screen.gd), [Career titles](../../../godot/story/data/titles.json), [medals](../../../godot/story/data/medals.json).
- Battle handoff and focus: [ledger](../../../godot/ui/battle/ledger.gd), [HUD controls](../../../godot/ui/battle/hud.gd), [modal focus](../../../godot/ui/theme/modal_focus.gd), [screen rules](../../../.claude/rules/godot-ui.md), [KEEL layout](../../../docs/playbooks/screens.md#the-battle-screen-keel-issue-1021).
