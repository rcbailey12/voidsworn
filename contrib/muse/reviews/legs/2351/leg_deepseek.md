<!-- Chair note: leg for Voidsworn issue 2351, reproduced verbatim as delivered by DeepSeek. Checked for em/en dashes: none found, no normalization applied. DeepSeek leg (DeepThink ON, Search OFF). Read only the first 26% of the pack (first 12 of 20 files); see the chaired review for how this was weighted. -->

# Leg: DeepSeek (DeepThink ON, Search OFF) - issue 2351

- Model: DeepSeek, DeepThink ON, Search OFF, verified at both ends (before submitting and after generation).
- Chat: "Story rewards naming review", https://chat.deepseek.com/a/chat/s/2111716b-9d8b-49e0-adc7-ee9b9e37cac8
- Inputs: 20 files attached (the site maximum), in brief order: README.md, arcs.json, voidsworn.json, hegemony.json, corsair.json, ithar.json, chorus.json, deathless.json, GLOSSARY.md, medals.json, titles.json, campaign_extract.json, rules_extract.json, voices.json, rival_lines.json, situations.json, outlines.md, factions_never_lists.md, rename_map_excerpt.md, findings_scrapped_words.md. leg_brief.md was NOT attached (would have made 21, over the 20-attachment limit); its full text was pasted as the prompt instead. The pasted brief included only the DeepSeek gate block, not the Qwen/Grok/Flash gate blocks, plus one closing line stating the 20 attached files are the leg_pack inputs.
- CRITICAL CAPTURE GAP: DeepSeek displayed "Length limit reached. DeepSeek can only read the first 26%." Its displayed thinking said it could see only the first 12 files (README.md, arcs.json, voidsworn.json, hegemony.json, corsair.json, ithar.json, chorus.json, deathless.json, GLOSSARY.md, medals.json, titles.json, campaign_extract.json). The remaining 8 files (rules_extract.json, voices.json, rival_lines.json, situations.json, outlines.md, factions_never_lists.md, rename_map_excerpt.md, findings_scrapped_words.md) WERE attached but DeepSeek could not read them. The leg therefore rests mainly on the first 12 files. Its "Not checked" section incorrectly says those files were not attached; they were. Its ship values, refit values and several naming checks are explicitly placeholders/estimates for that reason.
- Process note: two earlier accidental submissions in this window are NOT legs: (1) "Leg review file" chat, 5 files with no prompt, stopped; (2) "Loaded JSON files" chat, 19 files with no prompt, DeepSeek replied asking what to do and first showed the 27% length-limit warning. The leg below came from a third, fresh new chat with all 20 files attached and the brief pasted before submitting. corsair.json and ithar.json were re-granted with fresh IDs and used.
- Dash check: the response as received contains no em or en dashes, so no normalization was needed. Wording otherwise verbatim.

Leg review: issue 2351 story rewards, wording and naming

Model: DeepSeek. DeepThink ON. Search OFF. I did not push or modify files.

Conversion used

These are my estimates so the totals can be argued with. They are not rules changes.

Unit | Credit equivalent | Basis
1 credit | 1 | Direct
1 XP per captain or ship | 2 | Events often pair 25 XP with 50 credits, and RANK_XP starts at 30
1 salvage or relic | 120 | LATE_SHOP relic price and auction event
1 refit or mod | 80 | Estimate from dock upgrade 100 and cache mod plus 45
1 Nemesis clock step | 40 | Event prices include 40 for clock back 1 and 60 for intel
10 percent fleet repair | 17 | Shrine pays 50 credits for 30 percent repair
5 percent fleet damage | 8 | Same repair scale, negative
10 percent fleet damage | 17 | Same repair scale, negative
25 percent one ship damage | 10 | One fifth of a fleet repair scale
Raw ship gain | 80 | Merc event hires a destroyer for 80. HULLS missing, so this is weak
Veteran ship gain | 110 | Raw ship plus 30 for veteran

Typical path is the median of all feasible path totals for that faction, not the average. Ship gains are included at the placeholder values above and are the least reliable part of the totals.

Payout tables by faction

Voidsworn, Sunward Crusade
Beat | Choice | Native payout or cost | Credit equivalent
1 | Carry the shard sunward | relic +1, Nemesis clock +1 | 80
1 | Sell it to the foundries | credits +60, greed flag | 60
2 | Pull the route codes | credits +50, Nemesis clock +1 | 10
2 | Burn in now | XP 15 | 30
2 | Overcharge the beacon | pay relic 1, Nemesis clock -2, XP 15 | -10
2 | Hire a belt salvage cutter | cost 40, XP 15 | -10
3 | Burn the relay with Seren's shard | pay relic 1, repair all 25 percent | -78
3 | Overdrive your heaviest reactor | damage big 25 percent, XP 25 | 40
3 | Buy back your standing | cost 60, repair all 15 percent | -35
3 | Keep the reactors clean | repair all 15 percent | 25

Best: carry shard, burn in now, overdrive reactor. Native: relic +1, clock +1, XP 15, damage big 25 percent, XP 25. Total 150.
Worst: carry shard, pull codes, burn relay with shard. Native: relic +1, clock +1, credits +50, clock +1, pay relic 1, repair all 25 percent. Total 12.
Typical: carry shard, overcharge beacon, keep reactors clean. Native: relic +1, clock +1, pay relic 1, clock -2, XP 15, repair all 15 percent. Total 95.

Hegemony, Meridian Directorate
Beat | Choice | Native payout or cost | Credit equivalent
1 | Recover the black box off the record | mod +1, Nemesis clock +1 | 40
1 | Execute Order 41 strictly | credits +50 | 50
2 | Overrule the Registry and break them out | ship h_picket veteran, Nemesis clock +1 | 70
2 | Stay on schedule | credits +80 | 80
2 | Slip through his patrol gap | ship h_picket veteran, damage all 10 percent | 93
2 | File a priority exception | cost 50, repair all 15 percent | -25
3 | Read the names aloud | XP 25 | 50
3 | Check firing solutions | repair all 20 percent | 33
3 | Hand the minute to the lieutenant | XP 15, repair all 10 percent | 47
3 | Requisition a reinforcement picket | cost 40, ship h_picket veteran | 70

Best: orders, stay on schedule, requisition picket. Native: credits +50, credits +80, cost 40, ship h_picket veteran. Total 200.
Worst: orders, priority exception, check firing solutions. Native: credits +50, cost 50, repair all 15 percent, repair all 20 percent. Total 58.
Typical: orders, break them out, hand minute to lieutenant. Native: credits +50, ship h_picket veteran, clock +1, XP 15, repair all 10 percent. Total 167.

Corsair, Ashfall Hullbreakers
Beat | Choice | Native payout or cost | Credit equivalent
1 | Send a rigged trophy back | credits +40, Nemesis clock +1 | 0
1 | Throw a loud pre-hunt feast | XP 15 | 30
2 | Smash the docks and snatch the log | relic +1, ambush | 80
2 | Pay the asking price | cost 80, ship c_raider | 0
2 | Send your howler in | cost 30, Nemesis intel 1, pay XP 15 | 0
2 | Remind the hall about the crate | cost 20, Nemesis clock +1 | -60
3 | Every claw gets a fair cut | XP 20 | 40
3 | Shoot straight through the wrecks | repair all 25 percent | 42
3 | Give your howler the open band | XP 10, repair all 10 percent | 37

Best: feast, smash docks, shoot through wrecks. Native: XP 15, relic +1, ambush, repair all 25 percent. Total 152.
Worst: rigged trophy, remind the hall, shoot through wrecks. Native: credits +40, clock +1, cost 20, clock +1, repair all 25 percent. Total -18.
Typical: feast, pay asking price, fair cut. Native: XP 15, cost 80, ship c_raider, XP 20. Total 70.

Ithar, the Glasswrights
Beat | Choice | Native payout or cost | Credit equivalent
1 | Draw the buoy's stored light | Nemesis clock -1 | 40
1 | Leave the buoy lit | XP 15 | 30
2 | Pulse the damping tone | XP 20, Nemesis clock +1 | 0
2 | Cut emissions and burn blind | damage all 5 percent, Nemesis intel 1 | 52
2 | Vent the stored light | Nemesis clock -1 | 40
2 | Thread the warned corridor | XP 10 | 20
3 | Send a forward hull in | damage one 25 percent, XP 25 | 40
3 | Hold formation and protect the fleet | repair all 20 percent | 33
3 | Channel the buoy's light | repair all 10 percent, XP 15 | 47
3 | Relay the remote unlock code | repair all 10 percent, XP 15 | 47

Best: draw light, burn blind, channel buoy light. Native: clock -1, damage all 5 percent, Nemesis intel 1, repair all 10 percent, XP 15. Total 139.
Worst: leave buoy lit, pulse damping tone, hold formation. Native: XP 15, XP 20, clock +1, repair all 20 percent. Total 63.
Typical: leave buoy lit, thread corridor, relay unlock. Native: XP 15, XP 10, repair all 10 percent, XP 15. Total 97.

Chorus
Beat | Choice | Native payout or cost | Credit equivalent
1 | Consume the dead node | repair all 30 percent | 50
1 | Sample the weapon trace | Nemesis clock -1 | 40
2 | Dive and feed | repair all 30 percent, Nemesis clock +1 | 10
2 | Seed the spawn with our tissue | damage all 5 percent, ship b_drone | 72
2 | Cut off mine-laying pickets | damage all 8 percent, Nemesis intel 1 | 47
2 | Give full control to Hunger | damage all 10 percent, repair all 40 percent | 50
3 | Surge with every brood | repair all 20 percent | 33
3 | Read the enemy firing pattern | XP 25 | 50
3 | Release young spawn-pods | repair all 10 percent, XP 15 | 47

Best: consume node, seed spawn, read firing pattern. Native: repair all 30 percent, damage all 5 percent, ship b_drone, XP 25. Total 172.
Worst: sample trace, dive and feed, surge with every brood. Native: clock -1, repair all 30 percent, clock +1, repair all 20 percent. Total 83.
Typical: sample trace, cut off pickets, read firing pattern. Native: clock -1, damage all 8 percent, Nemesis intel 1, XP 25. Total 137.

Deathless, Eclipse
Beat | Choice | Native payout or cost | Credit equivalent
1 | Pursue immediately | XP 20, Nemesis clock +1 | 0
1 | Repair and analyze the frame | repair all 15 percent | 25
2 | Break the law and upload duplicates | ship d_jackal, Nemesis clock +1 | 40
2 | Keep the Upload's prohibition | none | 0
2 | Trigger the checksum flaw | pay mod 1, Nemesis intel 1, Nemesis clock -1 | 20
3 | Leave the enemy unarchived | XP 25 | 50
3 | Scan the bridge crew into storage | repair all 15 percent | 25
3 | Accept a lawful guard frame | ship d_scythe | 80

Best: repair frame, break law, leave unarchived. Native: repair all 15 percent, ship d_jackal, clock +1, XP 25. Total 115.
Worst: pursue immediately, keep prohibition, scan bridge crew. Native: XP 20, clock +1, repair all 15 percent. Total 25.
Typical: pursue immediately, keep prohibition, accept guard frame. Native: XP 20, clock +1, ship d_scythe. Total 80.

Ranked findings

1. Hegemony has the highest best path and Corsair has the lowest worst path. OBSERVED. Path campaign_extract.json > STORY_BEAT3.hegemony.o[3].t, quote: "Requisition a reinforcement picket (40 credits)". Hegemony best is 200 CE. Corsair worst is -18 CE. This is a clear payout spread. Recommend reducing hg_support to cost 80 or removing veteran, and lifting corsair fear to cost 10 or removing its clock gain.
2. Corsair beat 1 rigged trophy is dominated by the feast. OBSERVED. Path corsair.json > beats.1.A.options[0].s, quote: "The dock bookies start taking bets on your pack: +40 credits." The clock gain cancels the credits, so net is 0 against feast at +30, and the only unlocked follow-up, fear, is -60. Recommend rigged trophy credits 60 or no clock gain.
3. Deathless beat 1 pursue is dominated by repair and analyze. OBSERVED. Path deathless.json > beats.1.A.options[0].s, quote: "Combat routines sharpen: every frame gains 20 XP." The clock gain makes net 0 against patient at +25, and no provided later choice pays for dd_writ. Recommend writ XP 25 or Nemesis clock -1.
4. Voidsworn beat 2 burn in now dominates pull codes in credit terms. OBSERVED. Path voidsworn.json > beats.2.A.options[1].s, quote: "Every captain gains 15 XP." Burn is +30, codes is +10, ring and cutter are -10. Recommend codes credits 70 or burn XP 10.
5. Many arc option summaries say clock without saying Nemesis clock. OBSERVED. Path voidsworn.json > beats.2.A.options[0].s, quote: "clock moves on 1". This is a game term and should read "Nemesis clock moves on 1" in every option summary.
6. XP summaries switch between captain, frame, brood-hull and ship. OBSERVED. Path deathless.json > beats.1.A.options[0].s, quote: "every frame gains 20 XP". Chorus beat 3 says "Every brood-hull gains 25 XP". Other factions say captain. Recommend "every captain gains XP" in all option summaries, keeping frame or brood flavor in prose only.
7. Salvage and relic are used for the same run-long effect. OBSERVED. Path campaign_extract.json > REWARD_DEF.salvage, quote: "Salvage is a fleet-wide effect that lasts for the rest of this run." Arc text says "Gain a piece of salvage" for r.relic, while LATE_SHOP and RELICS use relic. Recommend one player-facing term, likely salvage in story text and relic only in internal keys.
8. Hegemony beat 2 priority exception is weak and blocks the strong support choice. OBSERVED. Path hegemony.json > beats.2.A.options[3].l, quote: "File a priority exception (50 credits)". It is -25 CE against stay on schedule at +80, and hg_split blocks hg_support. Recommend cost 20 or repair all 30 percent.
9. Corsair narrative uses scrap as money while the option uses credits. OBSERVED. Path corsair.json > beats.2.A.options[1].s, quote: "Pay the asking price (80 credits)". Prose says "pay the scrap price clean". Keep scrap as flavor but make the cost line say credits.
10. Ship rewards drive several best paths and cannot be checked. INFERRED. Path deathless.json > beats.2.A.options[0].s, quote: "An Eclipse flare joins your fleet." HULLS is missing from the leg inputs, so all ship gains are valued at a placeholder 80 or 110. Best paths for Hegemony, Corsair, Chorus and Deathless depend on ship value.

Rename list for Ryan, before and after

These are suggestions only. I did not apply them.

Before | After | Reason
Cordon column escort | Cordon escort column | Word order reads awkwardly for a Directorate unlock
Vigil lance-cruiser | Vigil lancer | Shorter and closer to the lancer title
Star-gorged bladeback | Star-gorged blade brood | Keeps Chorus swarm wording and avoids a one-off body term
Archive guard flare | Archive guard frame | Eclipse text already uses frame for its hulls
Alien shield matrix | Lattice shield matrix | Ties the relic to the setting term used by Ithar and Eclipse
Trophy wrecker | Trophy breaker | Corsair already uses breach and break language

Small wording fixes, before and after

Before: "{He} tightens {his} screen while you wait: clock moves on 1." After: "{He} tightens {his} screen while you wait: Nemesis clock moves on 1."
Before: "Combat routines sharpen: every frame gains 20 XP." After: "Combat routines sharpen: every captain gains 20 XP."
Before: "Every brood-hull gains 25 XP." After: "Every captain gains 25 XP."
Before: "Your quartermaster says pay the scrap price clean and avoid starting a three-way war." After: "Your quartermaster says pay the asking price in credits and avoid starting a three-way war."
Before: "before it pulls {rival} straight onto your wake" After: "before it draws {rival} straight onto your trail"
Before: "A Directorate bulk supply column, eleven freighters and one battered picket, has been herded against a dense gravity shoal" After: "A Directorate bulk supply column, eleven freighters and one battered picket, has been driven against a dense gravity shoal"

Old names list

No confirmed old player-facing faction name, scrapped weapon or retired ship name appears in the provided player-facing text.

Seen but not player-facing in the provided inputs: voidsworn as repo and faction id, and gauss as a rules id in README. Fleshwright appears in Chorus text but is not in GLOSSARY. I cannot confirm whether it is intentional lore or an old name without the rename map and scrapped words file.

Not checked:

rules_extract.json was not attached, so HULLS, HULL_VARIANTS, MODULES, MOD_NAMES, KIND_NAME, FAC_WNAMES, FAC_WPOOL, W, NEM_VOICE, FACTIONS and CAPTAINS could not be checked. Ship, weapon and ability names are only partly checked.

voices.json, rival_lines.json and situations.json were not attached, so rival voice, admiral lines and battle text naming are not fully checked.

outlines.md, factions_never_lists.md, rename_map_excerpt.md and findings_scrapped_words.md were not attached, so Never lists, retired names and scrapped words could not be verified.

tokens.gd was not attached, so I could not confirm that every token resolves and that no placeholder can reach the player.

Battle reward amounts and captain XP thresholds beyond RANK_XP are not present, so story choice versus whole battle reward is not fully comparable.

HULLS is missing, so ship reward values in the totals are placeholders. Totals with ship gains are the least reliable.

I used JSON paths, not line numbers, because line numbers are not stable in the attached extracts.

END OF MODEL RESPONSE
