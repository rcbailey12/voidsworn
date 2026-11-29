<!-- Chair note: leg for Voidsworn issue 2351, reproduced verbatim as delivered by Qwen4-Max. Checked for em/en dashes: none found, no normalization applied. Qwen leg (Qwen4-Max, gate verified before submitting and after generation). -->

# Leg: Qwen (Qwen4-Max) - issue 2351

- Model: Qwen4-Max, verified at both ends (selector showed Qwen4-Max before submitting the final prompt; chat header still showed Qwen4-Max after generation). No other model was used.
- Chat: "Voidsworn Leg Review Batch One", https://chat.qwen.ai/c/56ab4ed2-260f-4974-b690-accf61b30b55
- Inputs: all 20 leg_pack files given to the model, in six batches because Qwen allows at most five documents per turn: GLOSSARY.md, findings_scrapped_words.md, factions_never_lists.md, campaign_extract.json, rename_map_excerpt.md, rules_extract.json, README.md, arcs.json, chorus.json, corsair.json, deathless.json, hegemony.json, ithar.json, voidsworn.json, titles.json, voices.json, rival_lines.json, outlines.md, medals.json, situations.json. Each file was confirmed by the model by name before the next batch.
- Capture gap: none in the leg itself. Process notes: file parsing repeatedly stalled or failed (rename_map_excerpt.md stuck once, deathless.json failed once and was retried, rules_extract.json took about two minutes, medals.json and situations.json stuck parsing in batches 4 and 5 and were removed and re-uploaded; medals.json parsed on its third attempt and situations.json after an in-place retry). Transient server toasts appeared: 502 after batch 2, 504 during batch 3 parsing, 504 during batch 6 parsing; none prevented the replies. At batch 3 Qwen offered two equivalent confirmation responses and asked which was preferred; Response 2, the more detailed one, was selected. Midway through batch 4 an Access Verification slider puzzle appeared (TraceID ac12e65c17959728858583313e093b); the bot-challenge agent cleared it, the modal closed, Qwen4-Max was unchanged, and all attached batch 4 files remained in the composer. The final generation took about 15 minutes of thinking. Single leg response; comparison mode did not appear.
- Dash check: the response as received contains no em or en dashes, so no normalization was needed. Wording otherwise verbatim (tables flattened only in layout).

Leg review: Voidsworn issue 2351
Game: Embers of the Hollow Sun. Repo: rcbailey12/voidsworn. Base: main at 2856227f (PR 2020 merge head). Scope: story, rewards, naming, before the playtest build. Method: blind, only the twenty leg_pack files. Nothing applied, no code or rules touched. Renames are a list for Ryan. Conversion is stated in full near the end so it can be argued with.
Inputs used (20): GLOSSARY.md, findings_scrapped_words.md, factions_never_lists.md, campaign_extract.json, rename_map_excerpt.md, rules_extract.json, README.md, arcs.json, chorus.json, corsair.json, deathless.json, hegemony.json, ithar.json, voidsworn.json, titles.json, voices.json, rival_lines.json, outlines.md, medals.json, situations.json.

1. Payout tables per faction
Rates used below (full statement and anchors at the end): XP to every captain 1 pt = 2 cr. Clock step = 40 cr. Weakness = 60 cr. Salvage = 120 cr. Refit = 60 cr. Ship = its rules val. Fleet heal 1% = 2 cr, fleet damage 1% = -2 cr. Single ship 25% = -10 cr. Ambush = -40 cr. Flagship captain -15 XP = -6 cr. Veteran unpriced.

Sunward Crusade (voidsworn.json beats 1, 2. campaign_extract STORY_BEAT3.voidsworn)
Beat ledger, pays / costs:
B1 carry: +1 salvage (named Seren's shard) / clock +1.
B1 sell: +60 cr / no mechanical cost, greed counter, standing lost in text.
B2 codes: +50 cr / clock +1, mercy.
B2 burn: +15 XP all / no cost, loud.
B2 ring [carry]: +15 XP all, clock -2 / spends 1 salvage.
B2 cutter [sell]: +15 XP all / 40 cr.
B3 lit_saint [carry, not rung]: heal all 25% / spends 1 salvage.
B3 lit_reactor: +25 XP all / largest ship 25% hull.
B3 bought [sell]: heal all 15% / 60 cr.
B3 clean [fallback]: heal all 15% / no cost.
Path: Best: carry, burn, reactor. Native pays: salvage kept 120, XP 40. Native costs: clock +1, big ship 25%. Credit equiv: 150.
Path: Worst: sell, cutter, bought. Native pays: XP 15, heal 15%. Native costs: net -40 cr. Credit equiv: 20.
Path: Typical: carry, burn, saint. Native pays: XP 15, heal 25%. Native costs: clock +1, shard spent. Credit equiv: 40.
Note: the heroic shard route (carry, codes, saint) also totals 20. The shard spend at B3 saint pays only heal 25% (50 cr) while the sibling ring pays clock -2 plus 15 XP (110 cr) for the same shard. See finding 8 and the recommended number below.

Meridian Directorate (hegemony.json. STORY_BEAT3.hegemony)
Beat ledger:
B1 offbook: +1 refit / clock +1.
B1 orders: +50 cr / no cost.
B2 broke: +h_picket vet (val 70) / clock +1, mercy, loud.
B2 left: +80 cr / no mechanical cost, greed. Convoy dies in text. FLAG.
B2 gap [offbook]: +h_picket vet / fleet 10% hull, no clock.
B2 split [orders]: heal all 15% / 50 cr, five freighters left in text.
B3 names: +25 XP all / no cost.
B3 duty: heal all 20% / no cost.
B3 lt [broke]: +15 XP all, heal all 10% / no cost.
B3 support [orders, not split]: +h_picket vet / 40 cr.
Path: Best: orders, left, names. Native pays: 130 cr, XP 25. Native costs: none mechanical. Credit equiv: 180.
Path: Worst: orders, split, duty. Native pays: heal 35%. Native costs: net 0 cr. Credit equiv: 70.
Path: Typical: offbook, gap, lt. Native pays: refit, picket vet, XP 15, heal 10%. Native costs: fleet 10%, clock +1. Credit equiv: 120.
Note: the cold path (left then names) is the highest total in the faction and carries zero mechanical cost while eleven freighters die in the text. This is the clearest "crew suffers, choice has no cost" case. See finding 2.

Ashfall Hullbreakers (corsair.json. STORY_BEAT3.corsair)
Beat ledger:
B1 rigged: +40 cr / clock +1, loud.
B1 feast: +15 XP all / no cost.
B2 smash: +1 salvage / next fight ambush, greed, loud.
B2 pay: +c_raider (val 55) / 80 cr.
B2 howler [feast]: +weakness / 30 cr and flagship captain -15 XP.
B2 fear [rigged]: the log (story) / 20 cr and clock +1, loud.
B3 double: +20 XP all / no cost.
B3 through: heal all 25% / no cost.
B3 mottspeech [feast]: +10 XP all, heal all 10% / no cost.
Path: Best: feast, smash, through. Native pays: salvage 120, XP 15, heal 25%. Native costs: ambush. Credit equiv: 160.
Path: Worst: rigged, fear, double. Native pays: XP 20, net +20 cr. Native costs: clock +2. Credit equiv: -20.
Path: Typical: feast, howler, double. Native pays: XP 35 less 15 one captain, weakness. Native costs: 30 cr. Credit equiv: 94.
Note: fear pays 20 cr plus a clock step for the log that every B2 option already grants, with no extra good. Only negative worst case in the six. See recommended number below.

The Chorus (chorus.json. STORY_BEAT3.chorus)
Beat ledger:
B1 ate: heal all 30% / no cost.
B1 smell: clock -1 / no cost.
B2 dove: heal all 30% / clock +1, loud.
B2 spawn: +b_drone (val 45) / fleet 5% hull.
B2 hunt [smell]: +weakness / fleet 8% hull.
B2 hunger [ate]: heal all 40% / fleet 10% hull and Memory silenced, locks B3 memory.
B3 end_hunger: heal all 20% / no cost.
B3 end_memory [not hunger]: +25 XP all / no cost.
B3 end_spawn [spawn]: +15 XP all, heal all 10% / no cost.
Path: Best: ate, hunger, end_hunger. Native pays: heal 30 + 40 + 20%. Native costs: fleet 10%, Memory silenced. Credit equiv: 160 (upper bound).
Path: Worst: smell, dove, end_hunger. Native pays: heal 50%. Native costs: clock net 0. Credit equiv: 100.
Path: Typical: smell, spawn, end_spawn. Native pays: clock -1, drone, heal 10%, XP 15. Native costs: fleet 5%. Credit equiv: 125.
Note: B1 both options are free, the tradeoff is which B2/B3 branch unlocks, which is real. The best total is heal stacking and is an upper bound because heals cap at full hull. Hunger silencing Memory is a genuine cost (locks the 25 XP option and swaps the run ending).

The Glasswrights (ithar.json. STORY_BEAT3.ithar)
Beat ledger:
B1 song: clock -1 / buoy dark in text.
B1 mercy: +15 XP all / no cost, mercy.
B2 lament: +20 XP all / clock +1.
B2 dark: +weakness / fleet 5% hull, loud.
B2 vent [song]: clock -1 / buoy light spent, locks B3 end_buoy.
B2 path [mercy]: +10 XP all / no cost.
B3 end_archive: +25 XP all / one ship 25% hull.
B3 end_fleet: heal all 20% / no cost.
B3 end_buoy [song, not spent]: +15 XP all, heal all 10% / buoy reserve.
B3 end_mercy [mercy]: +15 XP all, heal all 10% / buoy goes dark in text.
Path: Best: song, dark, end_buoy. Native pays: clock -1, weakness, heal 10%, XP 15. Native costs: fleet 5%. Credit equiv: 140.
Path: Worst: mercy, lament, end_mercy. Native pays: XP 50, heal 10%. Native costs: clock +1. Credit equiv: 80.
Path: Typical: song, vent, end_archive. Native pays: clock -2, XP 25. Native costs: one ship 25%. Credit equiv: 120.
Note: mercy, path, end_mercy totals 100 with zero mechanical cost the whole way. The branch tradeoff sits at B1 (early clock vs XP), so it is not strictly free overall, but path reads as a free sibling to lament. The buoy light is spent three times across the arc, see finding 10.

Eclipse (deathless.json. STORY_BEAT3.deathless)
Beat ledger:
B1 writ: +20 XP all / clock +1, loud.
B1 patient: heal all 15% / no cost.
B2 broke: +d_jackal (val 210) / clock +1, guard frames refuse hail in text, locks B3 guard.
B2 lawful: nothing now / unlocks B3 guard.
B2 flaw [patient]: +weakness, clock -1 / 1 refit.
B3 erase: +25 XP all / no cost.
B3 summons: heal all 15% / no cost.
B3 guard [lawful]: +d_scythe (val 110) free / no cost. FLAG.
Path: Best: patient, broke, erase. Native pays: heal 15%, d_jackal 210, XP 25. Native costs: clock +1. Credit equiv: 250.
Path: Worst: writ, lawful, summons. Native pays: XP 20, heal 15%. Native costs: clock +1. Credit equiv: 30.
Path: Typical: patient, flaw, erase. Native pays: heal 15%, weakness, clock -1, XP 25. Native costs: 1 refit. Credit equiv: 120.
Note: Eclipse is clearly ahead. Its B2 ship is a destroyer (val 210) while every sibling faction gets a frigate (val 45 to 70), and its B3 lawful ship is free while the Meridian equivalent costs 40 cr. See finding 1.

Cross faction summary
Faction, Best, Worst, Typical: Sunward Crusade, 150, 20, 40. Meridian Directorate, 180, 70, 120. Ashfall Hullbreakers, 160, -20, 94. The Chorus, 160 (cap caveat), 100, 125. The Glasswrights, 140, 80, 120. Eclipse, 250, 30, 120.
Ahead: Eclipse (best 250, next is 180). Behind on typical: Sunward (40 vs 94 to 125). Only negative worst: Ashfall (-20). Free or no tradeoff choices: Meridian left plus names, Eclipse guard, Glasswright mercy route (branch tradeoff only at B1). Reward/text mismatches: Seren's shard named but not in RELICS (finding 9), "frame gains XP" and "brood-hull gains XP" attach captain XP to ships, buoy light spent thrice (finding 10).

Recommended numbers, clear outliers only, with reasons (nothing applied):
Eclipse B2 broke: grant d_scythe (mote, val 110) instead of d_jackal (val 210), and update the text "flare" to "mote". Reason: only destroyer granted by any arc, 3 to 4 times the sibling frigates, drives the 250 outlier. Touches story text, Ryan's call.
Eclipse B3 guard: add cost 40 cr. Reason: only free B3 ship, Meridian support pays 40 for the same class of reward. After 1 and 2, Eclipse best falls to about 150, in line.
Meridian B2 left: add nemClock 1. Reason: only beat 2 take the money option with no clock cost while siblings (corsair rigged, chorus dove, voidsworn codes) trip it, and it makes the dominant 180 path a real tradeoff. Drops that path to 140.
Sunward B3 lit_saint: add xp 15. Reason: spending the named shard pays 50 cr here but 110 cr at the sibling ring, the shard spend is undervalued by half. Raises the heroic route out of the 20 tie.
Ashfall B2 fear: drop the 20 cr cost, keep clock +1. Reason: it charges for the log every option already grants, producing the only negative worst case.

2. XP and rewards, the rest of the run
Battle rewards: no normal battle XP or credit table is in the inputs, so "a story choice is never worth more than a whole battle" cannot be verified. Listed under Not checked. Using the priced events and the shop as the available proxy:
Shop anchors: modules 55 to 90 cr (rules MODULES). LATE_SHOP relic 120, cp 130. Ship cost 45 to 455 before FAC_PRICE and SHOP_DISCOUNT.
Captain thresholds: RANK_XP [0, 30, 80, 160, 280]. A 15 XP story choice is half the first promotion, 25 XP is 83% of it, the best arc XP totals (40 to 50) are 1.3 to 1.7 first promotions. Story XP is well scaled to RANK_XP, noticeable but not rank skipping.
Story credit payouts (40 to 130 cr) sit at about one priced event (35 to 100 cr) or one module. Story salvage (120) equals the LATE_SHOP relic price. Consistent.
The outlier is the Eclipse ship reward (val 210, a cruiser price) and the free mote. Recommendations 1 and 2 above are the only number changes proposed for the rest of the run.
Event siblings that read free or strictly better (EVENTS_PRICED_OPTIONS_ONLY carries no if fields, so gates are not visible, these are INFERRED pending gates):
merc: "Offer her a slot in the Crusade line, no pay" gives the same harrow vet as the 80 cr hire. Likely faction gated, not shown.
storm and squall: free shields option gives +10 XP and zero damage, the sibling pays 40 cr for the same zero damage. Look ungated and generic, clearest event outliers.
mutiny: "Make a hard example" (flagship -20 XP) vs 50 cr hazard. At the fleet XP rate the XP cost is about 8 cr, so the example dominates. Note the events price XP inconsistently: veterans 50 cr for 25 XP fleet wide, mutiny 50 cr for 20 XP single captain, moon 60 cr plus 15 XP vs 20 XP. Recommend one XP price rule across events.
cache, scout, bait, battlefield, tithe, derelict: the clean option dominates the risky one, but the text implies an equipment gate (torpedo, point defense, squadrons, lance). Acceptable if gated, not shown.
seer, well, veterans, broker, defector, deserters, haven, tombhome: each has a free faction flavored option (optical code, crystal vanes, salute, pack favor, commission, debrief, raider crew, wake mote). Pattern looks intentional per faction, but gates are not in the extract. Verify.
Recommendation: confirm event gates. If storm, squall or mutiny are truly ungated, price the free option or drop the paid sibling. No number changed here without that confirmation.

3. Ranked findings (max 10)
1. Eclipse arc ship reward is a destroyer while every sibling gets a frigate, and its lawful B3 ship is free. deathless.json beats.2.A.options[0].r.ship and campaign_extract STORY_BEAT3.deathless.o[2].r.shipRaw. Quote: "An Eclipse flare joins your fleet." OBSERVED (val 210 vs 45 to 70, free mote). Best path 250 vs 140 to 180 elsewhere.
2. Meridian cold path pays 180 with zero mechanical cost while the convoy dies. hegemony.json beats.2.A.options[1].r and STORY_BEAT3.hegemony.o[0]. Quote: "Meridian efficiency allocation: +80 credits." OBSERVED. No clock, no hull, no credit cost on left plus names.
3. Retired name "Brand" is live as the Sunward butcher title. titles.json titles[10].n.voidsworn. Quote: "the Brand". OBSERVED. rename_map_excerpt.md note lists Brand as retired.
4. Scrapped weapon word "tendril" is player visible. situations.json by_objective.chorus.flagship[0]. Quote: "Pour every tendril onto their flagship." OBSERVED. findings_scrapped_words.md R437 scraps tendrils, display name is Acid Thorns. Also rules_extract NEM_VOICE.chorus.patient.win[0] and HULL_VARIANTS.b_spitter_s.d, b_razor_s.d.
5. Eclipse line says an Eclipse frame recharges shields, but Eclipse has no shields. situations.json events.deathless.enemy_risen[1]. Quote: "before its shields recharge." OBSERVED. rules_extract deathless hulls sh 0, NEM_VOICE deathless lessons.ion "carry no shields at all".
6. Two cross faction proper name collisions. arcs.json hegemony.paint.n and hegemony.title. Quote: "Bastion Black". OBSERVED. Bastion is the Sunward battleship class (rename map: one name one owner, d_bastion became Fortress to free it). Warden is the Sunward frigate class, reused by Meridian "Warden of the Rim".
7. Eclipse rival voice uses a banned body word. rival_lines.json deathless.memory.ram. Quote: "My forward ribs won't buckle twice." OBSERVED. factions_never_lists.md Eclipse: never bone, ribs.
8. Named story salvage does not exist as an item. voidsworn.json beats.1.A.options[0].s. Quote: "Gain a piece of salvage: Seren's shard." OBSERVED that RELICS has no Seren's shard entry. INFERRED mismatch: payRelic spends any salvage, need checks relic count not the named item.
9. Sunward paint contradicts the fin ruling. arcs.json voidsworn.paint.pattern. Quote: "glowing ember radiator fins". OBSERVED. factions_never_lists.md R331: the fins themselves never glow, ember shows in the fin slats.
10. The Glasswright buoy light is spent three times. ithar.json beats.1.A.options[0].out vs STORY_BEAT3.ithar.callbacks[2]. Quote: "The buoy's light is still aboard". OBSERVED. B1 out says the buoy drains its last stored starlight and dims permanently, then B2 vent spends the light and B3 channels the reserve.

4. Rename list for Ryan (before and after, NOT applied)
Before: the Brand. After: the Ember. Where: titles.json titles[10].n.voidsworn. Why: Brand retired (rename map). Sunward fire and oath voice.
Before: the Swarm-Boss. After: the Pack-Boss. Where: titles.json titles[4].n.corsair. Why: swarm is the Chorus word, Hullbreakers run in packs.
Before: the Iron Fist. After: the Ram-Frame. Where: titles.json titles[0].n.deathless. Why: cold machine voice, frame not fist.
Before: the Assimilator. After: the Graft-Mind. Where: titles.json titles[1].n.chorus. Why: Assimilator reads machine, Chorus is flesh and grafting.
Before: Bastion Black. After: Anchorage Black. Where: arcs.json hegemony.paint.n. Why: frees Bastion for Sunward, matches the existing id anchorage_black.
Before: Warden of the Rim. After: Registrar of the Rim. Where: arcs.json hegemony.title. Why: frees Warden for Sunward, registry voice.
Before: Acid Thorns. After: Acid thorns. Where: rules_extract FAC_WNAMES.chorus.tendril and W.tendril.n. Why: sentence case like Spine volley, Spore cloud.
Optional, lower confidence, style only: the Wanderer to the Kept Light, titles.json fallback.n.ithar, Glasswrights are ancestral and homebound, not nomadic. the Gatherer to the Lens-Finder, titles.json titles[1].n.ithar, generic, not glass voice.

5. Small wording fixes (before and after, NOT applied)
situations.json events.deathless.enemy_risen[1]: "That husk restored cleanly. Focus sustained arcs on it before its shields recharge." -> "That frame restored cleanly. Focus sustained arcs on it before its swarms rebuild." (Eclipse no shields, husk is a never word.)
situations.json by_enemy.voidsworn.deathless[0]: "Eclipse husks ahead, the bastards draining our sky!" -> "Eclipse frames ahead, the bastards draining our sky!" (husk never word.)
rival_lines.json deathless.memory.ram: "My forward ribs won't buckle twice." -> "My forward plates won't buckle twice." (ribs never word.)
arcs.json voidsworn.paint.pattern: "glowing ember radiator fins" -> "ember light in the radiator fin slats" (R331.)
chorus.json beats.2.A.text conditional: "{His} pickets are still hot from laying the grid an hour ago." -> "The pickets are still hot from laying the grid an hour ago." (avoid the {His} token unless tokens.gd is confirmed to cover it. outlines.md uses lowercase {his} here.)
deathless.json beats.1.A.options[0].s: "every frame gains 20 XP" -> "every captain gains 20 XP". Also STORY_BEAT3.deathless.o[0].s "every frame gains 25 XP" -> "every captain gains 25 XP". (XP is captain XP, a frame is a ship.)
STORY_BEAT3.chorus.o[1].s: "Every brood-hull gains 25 XP." -> "Every captain gains 25 XP." (brood-hull is a ship. Keep brood-hull in prose, not in the XP effect.)
outlines.md section 2 Meridian beat 3 hg_names: "Every brood-hull gains 25 XP." -> "Every captain gains 25 XP." (Chorus word leaked into the Meridian doc. The live table already says captain.)
ithar.json beats.2.A.text conditional and path out: "an unmined corridor around the worst debris" -> "a clear corridor around the worst debris"; "The unmined lane holds true to the exact arc" -> "The clear lane holds true to the exact arc". (No mines are established in the Ringing Field, only glare.)
ithar.json beats.1.A.options[0].out: "The buoy drains its last stored starlight in one bright pulse" -> "The buoy gives up its last stored starlight into your flagship in one bright pulse". (Gives B2 vent and B3 reserve a source, fixes finding 10.)
situations.json by_cond.ithar.ion: "Calibrate every prism for atmospheric static before we engage." -> "Calibrate every prism for ion static before we engage." (space first, no atmosphere.)
corsair.json beats.2.A.text[0]: "the den-alpha holding it will hand it over" -> "the broker holding it will hand it over". (One holder, the conditional and options already call him the broker.)
situations.json by_objective.chorus.flagship[0]: "Pour every tendril onto their flagship." -> "Pour every acid thorn onto their flagship." (scrapped weapon, match display name.)
rules_extract NEM_VOICE.chorus.patient.win[0]: "Your hulls came straight into tendril range." -> "Your hulls came straight into acid-thorn range."
rules_extract HULL_VARIANTS.b_spitter_s.d: "boarding tendrils" -> "boarding thorns"; b_razor_s.d: "a second tendril cluster" -> "a second thorn cluster".
campaign_extract RELICS.ledger2.d: "or 10% less biomass for the Chorus" -> "or 10% fewer credits for the Chorus". (One currency term, see Q5. Or define biomass, but it is not in the glossary.)
campaign_extract RELICS.spare.d: "at tier 0, from next round on. No second rider or Mastery II." -> "from the next round on. No second use." (internal terms tier 0, second rider, Mastery II leak into player text. Confirm intended meaning before applying.)
campaign_extract RELICS.cogitator.d: "(75% against Full burn)" -> "(75% against a full burn)". (Full burn reads as a leaked token, confirm whether it is a defined stance.)
Placeholder / value leak, not prose, flag for the data owner:
19. campaign_extract LATE_SHOP.core: "#d:3fc999999999999a" -> a valid hex color or remove. This looks like a corrupted serialization (the tail is a float bit pattern), not a color. Visibility not verifiable, see Not checked.

6. Old names list
Live, player visible, should change:
"the Brand", titles.json Sunward butcher. Retired per rename_map_excerpt.md note.
"tendril", situations.json chorus flagship, rules_extract NEM_VOICE chorus patient win, HULL_VARIANTS b_spitter_s and b_razor_s. Scrapped R437, display is Acid Thorns.
"Bastion Black", arcs.json Meridian paint. Reuses the Sunward owned Bastion, rename map freed Bastion for the Crusade.
"Warden of the Rim", arcs.json Meridian title. Reuses the Sunward Warden frigate class.
Present in table, visibility not verifiable, flag risk:
legacy_o blocks under all six STORY_BEAT3 rows in campaign_extract.json. Retired beat 3 options carrying old reward keys (power, repair, credits, syncDown, core, weak, clock, dmgFlag, dmgPctUp, dmgPctDown) and old text ("Cut the Registry links", "Overcharge the flagship with Seren's core fire"). If the UI renders o only these are dead, confirm.
Id only retentions, acceptable under save compat, NOT player visible, checked and OK:
arcs.json deathless paint id court_gold (Court words retired), display Noon Gold is correct.
STORY_BEAT3.chorus id arc_ch_crucible (Crucible became Calyx), display text uses Calyx.
deathless.json option k writ and flag dd_writ (writ retired), display label is "Pursue immediately".
HULLS keys penitent, reliquary, cathedral, ascendant, display class names Vigil, Hearth, Bastion, Daybreak are correct.
MODULES keys auspex, cogitator, display Scanner array, Targeting reckoner are correct.
medals.json id heat_victor vs text "Threat enabled". findings R63 says Heat. Confirm the mode display name, no player text in the pack says Heat.
Verified absent from player text in the twenty files (clean): Hegemony, The Ithar, Deathless Dynasty, Ashfall Corsairs, Voidsworn Crusade as display names. Kharon, Crucible, The Ember Choir as display core names. Malek Draven, Setekh. gauss, auspex, boon, patron, sigil, favour as display words. The live display names (Meridian Directorate, Glasswrights, Eclipse, Hullbreakers, Sunward Crusade, Kovar, Calyx, Seren, Rook, Torben, Tamsa, Saro, Vell, Brin, Aurex, Vessane, Ostrel, Seveth) are used consistently in the arc files, spotlights and voices.

7. Naming within and across factions (Q4 and Q5 detail)
Within faction, sound like one culture:
Sunward: Warden, Harrow, Vigil, Hearth, Bastion, Daybreak. Sear weapons, Oath lance, Cinder torpedo, Spark flak. Oath Kept, Last Light. Cohesive. Breaks: the Brand (retired), the Shrewd and the Surgeon are generic but minor.
Meridian: picket, Cordon, Vector, Dominion, Iron Mandate. Plasma and ion, fire-control and deflector modules. Order Fulfilled. Cohesive. Breaks: Warden of the Rim and Bastion Black (collisions above). Dominion dreadnought displays dreadnought on a Battleship class while Sunward has a true Dreadnought class, minor tier word overlap.
Ashfall: raider, gutship, wrecker, hulk-carrier, Pyre-Barge. Scrap and pack modules. Strongest Keeps It, Trophy Plate. Cohesive. Break: the Swarm-Boss (Chorus word). Cracked lens array module borrows the Glasswright lens word, minor, and the lance module is unusable on a faction with no lances.
Chorus: drone-spawn, spitter, bladeback, brood-sac, Ninefold Maw. Spine, acid, spore modules. Core-Devourer, Sunheart. Cohesive. Breaks: the Assimilator (machine word), tendril leftovers, Acid Thorns title case. Venom lens module borrows lens, minor.
Glasswright: sliver, lancet, prism, aperture, The Unfinished. Prism, shard, mirror, starlight modules. Lens Returned, Mourning Pearl, Ringing aperture. Cohesive. Breaks: the Wanderer, the Gatherer (generic). crystal words persist as material, allowed by the never list.
Eclipse: mote, flare, zenith, The Unsetting. Null, corona, sunshade, fold modules. Noon Remembered, Noon Gold, Archive guard flare. Cohesive. Breaks: the Iron Fist, forward ribs, shields recharge line.
Rival voice: each faction pool stays in its own register (registry, pack, brood, mirror, chassis, chalk). No cross faction voice leak found beyond the ribs line.
Across faction, same game term everywhere:
hull: effect lines use hull consistently (chorus "every hull regrows", deathless "rebuilds 15% hull"). Prose uses frame, chassis, shell, brood-hull as flavor, acceptable. The leak is XP attached to ships (frame gains XP, brood-hull gains XP), fix 6 and 7.
XP unit: arcs say "every captain", several events say "per ship" (storm, squall, moon, spawn, lament, quiet). RANK_XP is captain XP. Unify to "per captain".
credits vs biomass: ledger2 introduces biomass for the Chorus, not in the glossary. One currency word, fix 16.
shields: consistent except the Eclipse shields recharge bug, finding 5.
Nemesis clock, salvage, refit: consistent in display text. relic and mod are keys only.
Proper name collisions: Bastion and Warden (finding 6). Shared sun/star words across Sunward, Chorus, Eclipse, Glasswright are theme not collision, left alone.

8. Conversion, stated plainly
1 credit = 1.
+1 XP to every captain = 2 credits. Anchor: veterans event, 50 credits for 25 XP fleet wide.
1 Nemesis clock step = 40 credits. Anchor: haven event, 40 credits for clock back 1.
1 weakness reveal = 60 credits. Anchor: broker event, 60 credits for a dossier.
1 salvage = 120 credits. Anchor: LATE_SHOP.relic 120, auction outbid 120.
1 refit = 60 credits. Anchor: convoy hardware crate 60. Module prices run 55 to 90.
1 joining ship = its rules val: h_picket 70, c_raider 55, b_drone 45, d_scythe 110, d_jackal 210. Uses val, not shop cost.
Fleet heal 1% = 2 credits, fleet damage 1% = -2 credits. Anchors: shrine 50 for 30% (1.7 per %), hg_split 50 for 15% (3.3 per %), midpoint 2.
Single ship 25% (dmgOne, dmgBig) = -10 credits, assuming a 5 ship fleet (25% of one ship is about 5% of the fleet).
Ambush on the next fight = -40 credits. INFERRED, no price in the inputs, set equal to one clock step.
Flagship captain loses 15 XP (payXp) = -6 credits, one captain of five at the fleet XP rate.
Veteran (vet 1) = 0, no price in the inputs.
Assumptions to argue with: a 5 ship, 5 captain fleet for single ship and single captain items. Heals counted at face percent, so heal heavy Chorus totals are upper bounds (heals cap at full hull). Ship value uses val because the FAC_PRICE times SHOP_DISCOUNT shop formula is not in the inputs. The events price XP inconsistently (fleet wide vs single captain), so the XP rate is a chosen midpoint, not a value the events agree on.

Not checked:
Normal battle XP and credit rewards. No battle reward table in the inputs, so "a story choice is never worth more than a whole battle" is not verifiable. Events and shop used as proxy only.
Event option gating. EVENTS_PRICED_OPTIONS_ONLY carries no if fields, so the free or strictly better event siblings (merc, storm, squall, mutiny, seer, well, veterans, broker, defector, haven, tombhome and others) may be faction or equipment gated. Not verifiable.
tokens.gd coverage of {His} and {He} case, whether {His} renders or leaks to the player.
Whether the legacy_o blocks under STORY_BEAT3 are rendered by the UI or dead.
Whether LATE_SHOP.core "#d:3fc999999999999a" is player visible and its intended value.
Captain perk payloads and promotion value. RANK_XP thresholds present, perk effects absent.
Veteran (vet 1) credit value, no price in the inputs.
Ability display names. rules_extract carries ab ids only (evasive, reload, focus, surge, nova, overburn, phase, reclaim), no display map in the pack.
Fleshwright vs Starwright relationship. lore_bible_r8.md not provided, the two maker names coexist without a defined link in the inputs.
The live campaign_tables.json and data.js beyond the provided extracts. Old name greps are limited to the twenty files.
Whether "Full burn", "tier 0", "Mastery II", "second rider" and "biomass" are defined current terms elsewhere.
Heat vs Threat current mode display name (medal id heat_victor, text Threat, findings R63 Heat).
The exact shop price formula (FAC_PRICE times SHOP_DISCOUNT), val used for ship credit equivalent instead.
Actual fleet and captain count per run, assumed 5 for single ship and single captain conversion.
Whether Seren's shard is implemented as a special relic outside the RELICS excerpt.
The sector III fight rewards (STORY_BEAT3 rows are fight:false), not in the inputs.
Referenced but not provided: outlines_variants.md, unlocks.md, lore_bible_r8.md, rename_map_final.md, the full rename_map.md.
Medal and title trigger correctness, rules logic not touched.
