> Chair note: DeepSeek leg for issue 2414, filed by Rey. Chat: https://chat.deepseek.com/a/chat/s/31e335a6-d058-41e0-8cb4-dea85490fee0
> Gate: DeepThink ON and Search OFF verified before submitting (blue pill / grey-white pill) and after generation. Signed in as Ryan Bailey.
> Files: all 15 pack files attached to the first message and shown as uploaded; brief pasted as the message text verbatim (a duplicate paste was undone, the auto-created brief .txt attachment was removed, leaving exactly the 15 pack files and one copy of the brief).
> LIMITATION (weight lowest at the chair): DeepSeek displayed "Length limit reached. DeepSeek can only read the first 29%." and its leg states it only had the first four files in usable form. Its Q3 is ASK RYAN / not verified, and it lists the destruct v2, plan 11.6, damage research, synthesis, faction_looks and tables_excerpt files as not read. Its claims that those files were "not in the provided text" are wrong: all 15 were attached and shown as uploaded; the cut was DeepSeek's read limit, not a missing file. Its Q1/Q2 findings stand on the files it did read (death_table.json, death_table_check.js, deaths_and_hits.md, factions.md).
> Wording below is the model's reply verbatim.

Verdict: CHANGE WITH CONDITIONS. The table is structurally sound and the validator covers tags, hues, causes, weapons, sizes and factions, but it cannot see semantic faction death look breaches. The top reason is that Chorus and the no-fire factions receive metal extras, reactor overlay pieces and fire colour keys that their death looks forbid, and the reference picker ignores dark_roll and the replay seed, so the most common battery kills resolve identically. I could not verify the destruct v2 proof slice because the files for it are not in the provided text.

The four answers

1. Weapon kind x hull size x faction against faction death looks and Never lists

Verdict: CHANGE.

I checked the cause rows, weapon fits, faction rows, extras and overlays against factions.md and the faction death sections in deaths_and_hits.md. The validator in death_table_check.js checks tag sets after swaps, hue rules, cause membership, weapon kind and dark_roll consistency, but it does not check colour keys against Never lists, semantic tag meaning, faction filters on overlays and most extras, or face strings. Those gaps produce real contradictions.

The clearest breaches are below. They are not isolated weapon ids; they are classes of entries, so they affect many weapon x size x faction combinations.

- Chorus cruiser, capital and flagship deaths get metal beats. death_table.json extras chain_blasts_down_spine and secondary_blasts add chain_blasts and cook_off for causes that are not excluded. chain_blasts_down_spine excludes only dark, melt and tidal; secondary_blasts excludes only dark. The reactor overlay adds big_flash and light for cruiser, capital and flagship when the cause is not dark or melt. deaths_and_hits.md, "How each faction dies", Chorus timing (issue 1238), says a Chorus hull has no metal beats: no vent, chain blasts, fireball or secondaries. factions.md, The Chorus, says no metal. The validator passes because the Chorus Never list does not name chain_blasts, cook_off or big_flash. OBSERVED.

- big cause leaks fire colour keys onto factions whose Never lists include fire. death_table.json, causes.big.colours, includes fire and fire_mid. factions.md gives the Glasswrights "Never: ... smoke, flame" and Eclipse "Never: ... flame". A torpedo, heavy torpedo, star torpedo, bombs or ram kill resolves with those colour keys. death_table_check.js checks tag Never lists and hue rules, but not colour keys against Never lists. OBSERVED.

- Chorus blast and flay deaths keep the spark colour key. causes.blast.colours and causes.flay.colours include spark. The tag glints swaps to flesh_strands for Chorus, but the colour key does not swap. deaths_and_hits.md, "Shared battle sparks", says a bio hit does not throw metal sparks, and the Chorus death is wet and bile-lit. The validator cannot see this because it only checks hue. OBSERVED.

- Glasswrights flay and cruiser-and-up deaths can get gas_jets and vent_gas. causes.flay.tags includes gas_jets; extras.pieces_still_dying.tags includes vent_gas. factions.md, The Glasswrights, says Glasswright hulls never smoke and that vents, flay jets and afterlife wisps are soft light and glass glints. deaths_and_hits.md, issue 1586 limits, repeats that. The Glasswrights Never list does not include gas_jets or vent_gas, so the validator passes. OBSERVED.

- Glasswrights cut deaths keep a hot glow face string. causes.cut.face is hot_glow_3s_then_scar. Only the Directorate has a cut face override. The Glasswrights swap hot_glow to cold_edge as a tag, but the face string is not swapped. The validator does not check face strings. OBSERVED.

- Chorus melt gets generic acid and cook-off tags. causes.melt.tags is acid_patch, cook_off. factions.chorus.cause_overrides.melt changes where to chorus_own_rupture and face to seared, but the tags stay acid_patch and cook_off. resolve() does not add faction style tags for melt. The Chorus death look is a rupture with seared flesh and bone, not a generic acid patch and cook-off. INFERRED from the table and the Chorus death look; the validator cannot check tags against where or face.

- The reactor overlay applies to Chorus, Glasswrights and Eclipse cruiser, capital and flagship hulls because it filters only by size and not dark or melt. The overlay description says "reactor room". Chorus has no reactor room; Glasswrights have light cores; Eclipse has a trapped light core. The validator does not filter overlays by faction. OBSERVED.

- The Directorate big death keeps chain_blasts and cook_off even though factions.md says blue-white arcs jump the gap "instead of fire" and "few secondaries, evenly timed". Whether cook_off counts as fire is a judgement call, but the table does not swap or drop it. INFERRED.

2. Reachability and variety of the plan 11.3 and 11.4 causes

Verdict: CHANGE.

Reachability from the table and reference picker:

- blast: reachable through autocannon, battery, hbattery, turret, laser, scatter, shard, flak, spores, gsentry and guns and the empty weapon id. OBSERVED.
- cut: reachable through turbo, hturbo, lance, pulsar and ion. OBSERVED.
- flay: reachable through doom, gauss and nlance, and through the gauss trait in rulesCause. OBSERVED.
- big: reachable through torp, htorp, startorp, bombs and ram. OBSERVED.
- melt: reachable through tendril, bioplasma and sporeb, and through acid or spines traits in rulesCause. OBSERVED.
- dark: reachable through the board view cause and through an explicit death event cause of dark. The battery weapons carry dark_roll, but resolve() in death_table_check.js never reads wp.dark_roll. The validator's exhaustive loop manually injects a dark cause for those weapons; the reference picker cannot produce dark from a battery kill on its own. OBSERVED.
- tidal: no weapon entry or view cause produces tidal. It is reachable only through an explicit death event cause. The table has a tidal row and the validator requires the cause set to match the rules kill causes, so the rules must include it. Whether the death event ever passes tidal is not shown in the provided text. INFERRED.

Variety is the weak point. The most common kills are battery blast kills. autocannon, battery, hbattery, turret, laser, scatter and shard all resolve to the same blast row, with no adds or drops and with dark_roll inert. how_to_pick says to seed only from replay data, but resolve() has no seed input and no variation. For a given hull size and faction, every one of those battery kills resolves to the same tags, face, colours and extras. OBSERVED.

The thinnest case is a battery blast kill on a frigate or destroyer of a faction without a strong style tag. It always takes the blast row's pop small archetype, the same tags and the same colours. The playbook's four seeded small-hull archetypes (torch, snap, roll, pop, in deaths_and_hits.md, "What killed it, and small hulls") are not represented in resolve(). The table fixes small archetype by cause, not by replay seed. OBSERVED for the table; INFERRED that this will read repeated in play.

3. Destruct v2 labels, joint faces and room boxes against the 11.6 proof slice

Verdict: ASK RYAN. I cannot verify this from the provided text.

The brief says destruct_v2.py writes per-triangle segment labels, joint faces as hidden child nodes, room boxes, owners for machines, turrets and doors, and legal joint combinations. That sounds like the right raw material for the proof slice: segment labels and joint faces for death_seam_check, room boxes for the right interior showing, owners for machines and doors, and legal joint combinations for the every-combination pass. INFERRED from the brief only.

I did not see the actual writer, the self-test, the plan section 11.6, the ships playbook section, the export wiring, or the proof itself. I cannot say whether death_seam_check consumes the v2 payload, whether the old-hull fallback is exercised in the same battle, whether the three-kill overlap runs in normal and reduced-flash modes, or whether Eclipse D21_23's two break lines and legal joint combinations are covered. OBSERVED that those files are absent from the provided text.

4. The seven Board picks in the 2412 playbook section

Verdict: adopt five as written, change two.

1. Hull classes to sizes: carrier and battleship capital; battle-barge, bio-titan, ark, tomb-ark, dreadnought and super-dreadnought flagship; squadrons wing pop only. Pick: adopt as written. It matches class_size and the size table. OBSERVED.
2. Small-hull archetype by cause: blast and flay pop, dark roll, cut torch, big snap, melt and tidal none. Pick: adopt with a stated change. Use the four seeded archetypes for breaking small hulls as deaths_and_hits.md describes, with dark forced to roll and melt and tidal none; do not make every blast kill a pop. OBSERVED that the table fixes by cause; INFERRED that this fights the seeded variety rule.
3. Chorus palette from damage_glow and swaps; Glasswright and Directorate swaps. Pick: adopt as written. The swaps are the right faction matter, but add the faction-aware exclusions from finding 1 so the Chorus does not also get metal extras. OBSERVED.
4. sparks written as glints. Pick: adopt as written. It matches R473 and the table's tag list. OBSERVED.
5. Melt acid green as a weapon mark, exempt from faction hue, with cook-off colours staying the victim's. Pick: adopt as written. The exemption is explicit in causes.melt.acid_mark, but the validator does not check the acid mark; add that check later. OBSERVED.
6. ram and board rows mirror view causes big and dark; empty weapon id uses the cause row alone. Pick: adopt as written. The table has view_causes and matching weapon rows. OBSERVED.
7. Escape pods only on Sunward, Directorate and Hullbreakers, never on melt or tidal. Pick: adopt with a stated change. Add dark to escape_pods.not_causes unless Ryan wants pods from a burn-out or scuttle, because the extra description says pods during the pre-break and dark has no break. OBSERVED that dark is currently allowed; INFERRED that it reads wrong.

Numbered findings

1. CHANGE: Add faction-aware exclusions for metal extras and the reactor overlay on Chorus, Glasswrights and Eclipse. Evidence: death_table.json, extras.chain_blasts_down_spine.not_causes excludes only dark, melt and tidal; extras.secondary_blasts.not_causes excludes only dark; overlays.reactor.not_causes excludes only dark and melt. deaths_and_hits.md, Chorus timing (issue 1238), says no vent, chain blasts, fireball or secondaries; factions.md, The Chorus, says no metal. OBSERVED that the table applies them; INFERRED that the resolved death contradicts the faction look.
2. CHANGE: Stop fire and fire_mid colour keys leaking onto Glasswrights and Eclipse big deaths. Evidence: death_table.json, causes.big.colours includes fire and fire_mid; factions.md, The Glasswrights, Never includes fire; Eclipse, Never includes flame; death_table_check.js checks colour hue but not colour keys against Never. OBSERVED.
3. CHANGE: Implement dark_roll and the replay seed in resolve(), or remove dark_roll and document dark as explicit-cause only. Evidence: death_table_check.js, resolve() never reads wp.dark_roll and takes no seed; death_table.json, how_to_pick says seed only from replay data; the validator's loop manually injects dark for dark_roll weapons. OBSERVED.
4. CHANGE: Align the small-hull archetype with the seeded four-way variety. Evidence: death_table.json, causes.*.small fixes blast and flay to pop, cut to torch, big to snap, dark to roll; deaths_and_hits.md, "What killed it, and small hulls", says frigates and destroyers that break die one of four ways seeded by ship and death count. OBSERVED the table; INFERRED the contradiction with the playbook.
5. CHANGE: Remove or replace cook_off and acid_patch for Chorus melt, or add Chorus-specific melt tags. Evidence: death_table.json, causes.melt.tags; factions.chorus.cause_overrides.melt changes where and face only; resolve() skips faction style tags for melt. OBSERVED.
6. CHANGE: Add gas_jets and vent_gas to the Glasswrights Never list or add a faction filter. Evidence: causes.flay.tags includes gas_jets; extras.pieces_still_dying.tags includes vent_gas; factions.md, The Glasswrights, says Glasswright hulls never smoke and vents and flay jets are soft light and glass glints; death_table_check.js checks only the listed Never tags. OBSERVED.
7. CHANGE: Give the Glasswrights a cut face override, or swap the face string. Evidence: causes.cut.face is hot_glow_3s_then_scar; only the Directorate has a cut face override; factions.ithar.swap maps hot_glow to cold_edge but does not affect the face string. OBSERVED.
8. CHANGE: Add dark to extras.escape_pods.not_causes, or ask Ryan whether a scuttle or burn-out can launch pods. Evidence: extras.escape_pods.not_causes is melt and tidal only; the extra description says pods during the pre-break; deaths_and_hits.md, dark cause, says no break, a whole cold hulk drifts. OBSERVED the table; INFERRED the mismatch with the extra description.
9. ASK RYAN: Decide whether Directorate big deaths may keep chain_blasts and cook_off. Evidence: causes.big.tags includes both; factions.md, Meridian Directorate, says blue-white arcs jump the gap instead of fire and few secondaries. OBSERVED the table; INFERRED the look question.
10. ASK RYAN: Supply the destruct v2 files and the 11.6 proof artifacts, or run the proof and report. Evidence: the provided text does not include destruct_v2.py, destruct_v2_selftest.py, destruct_v2_tests.js, plan_ship_exteriors.md section 11.6, ships_destruct_v2_section.md or destruct_v2_wiring.md. OBSERVED absence.

Not checked

- I did not run death_table_check.js or death_table_tests.js; the brief says the validator passes, but I did not verify it.
- I did not read plan_ship_exteriors.md section 11.3 to 11.8, damage_effects_quality.md, or destruction_synthesis.md; they were named in the brief but not present in the provided text.
- I did not read destruct_v2.py, destruct_v2_selftest.py, destruct_v2_tests.js, ships_destruct_v2_section.md or destruct_v2_wiring.md; the destruct v2 proof slice is therefore unverified.
- I did not read faction_looks.json or tables_excerpt.json; my hue and palette statements come from the validator logic and the faction playbook, not the actual colour arrays.
- I did not inspect the game-side reader; the brief says it is a later job.
- I did not check line numbers because the provided text does not preserve them; cites are by file and section or key.
- I did not open the repo, the issue, any other leg, or the web.
