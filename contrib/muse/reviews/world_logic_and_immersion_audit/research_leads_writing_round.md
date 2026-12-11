# Research leads: the superseded writing round (for Neon's Stage 2, issue 3616)

Ryan refocused issue 3613 to Stage 1 logic research on Dec 10, 2026 and confirmed the writing-round work rides along as research leads only. Contents: the chair's blind writing leg (a six-rule voice and clarity rubric plus drop-in rewrites for all six faction arcs, preserving every token, reward, cost and flag), then the three panel legs that reviewed it (DeepSeek, Grok, Hydrogen; all run Dec 10, 2026 on the cloud browser against the same brief). Panel consensus from that round: the rubric's shape is sound; the Ember Shard rewrite loses cold readers at the ungrounded "Hollow Sun" in its final trade-off; "a Mirror as a lens-priest" and Seren as "the dead sun your people once kept" are lore overreach (the audit report's finding 3 confirms Seren is a core, not a sun); the Kovar and Calyx cut from the Eclipse opening is right but the names must be re-homed at their first later use; the Chorus premise must speak as "we". Treat every rewrite here as a lead to check against Stage 1 canon decisions, not as approved text.

---

# Blind Rey leg, issue 3613: narrative clarity and voice overhaul (proposal pack)

Sources read on main, Dec 10, 2026: all six arc files in godot/story/data/arcs/, godot/story/arc.gd, STORY_BEAT3, RUN_ENDING, EVENTS and RELICS in campaign_tables.json, and the 3608 readability report. Every rewrite below preserves {token} placeholders verbatim, keeps every reward, cost, clock move, flag and conditional exactly as the source data has it, uses final faction display names, and contains no em or en dashes. Where a rewrite adds a grounding clause, it only restates what the game's own corpus already establishes (RUN_ENDING, situations, the arcs themselves); it invents no new lore facts.

## The voice and tone rubric (the deliverable's first half)

1. **Ground before you name.** The first time a card uses a proper noun a new player has not met (a place, a relic, a people), the same sentence or the one before it says what it is in plain terms: home, enemy, cargo, ruin. After that first grounding, the name stands alone.
2. **One idea per sentence, concrete verbs.** Short declarative sentences. A sentence that needs a comma splice to hold two events gets split.
3. **The trade-off is the last thing read before the choices.** Every card ends its beats with the decision stated plainly: do X, or do Y. The choices then only carry the price and the payoff.
4. **Sublabels are arithmetic, not atmosphere.** Cost, reward, clock, in that order, in the telegraphic style the 3608 report recommended. Flavor lives in the beats and the outcome line, never in the sublabel.
5. **Faction voice is attitude, not vocabulary.** Each faction keeps its distinct stance (below) through sentence shape and what it notices, not through private jargon. A cold reader should be able to say who is speaking and what they want within two sentences.
   - Sunward Crusade: oath and memory. Plainspoken, names chalked on hulls, duty stated as fact.
   - Ashfall Hullbreakers: dock talk. Short, physical, money and violence in the same breath, humor allowed.
   - the Glasswrights: craft and patience. Light, mirrors, ancestors; unhurried sentences, no slang.
   - Eclipse: the Archive and the Upload. Clinical, logged, restrained; emotion shows as an omission.
   - the Chorus: Hunger and Memory as two voices in one body. First person plural, sensory, present tense; still one idea per sentence.
   - Meridian Directorate: the Registry. Procedural, numbered, courteous; the horror is in what the procedure permits.
6. **Card shape (per PR 3603).** Kicker 3 to 6 words. Title. Premise line under 14 words stating who you are and what this run is for. Beats totaling 45 to 75 words. Choices whose labels are single plain actions.

## Opening run setup (what a new player reads first)

The current journey opens on the arc charge line, which is written as an in-world motto. A new player has met no one yet. Proposal: the charge stays as the kicker, and each arc gains the premise line below as the first card text (drop-in, one per faction, each under 14 words):

- Sunward Crusade: "You lead a Crusade fleet from Vesper, whose stars are being drained dry."
- Ashfall Hullbreakers: "You lead a Hullbreaker pack hunting a lost war-core through the wrecks."
- the Glasswrights: "You lead a Glasswright fleet sent to recover your ancestors' last great lens."
- Eclipse: "You lead an Eclipse fleet rebuilding a dead star from its scattered cores."
- the Chorus: "You are a Chorus swarm, hatched hungry, hunting five living cores to eat."
- Meridian Directorate: "You command a Directorate fleet ordered to secure the Hollow Sun perimeter."

## The Ember Shard, rewritten as the lead example (Sunward Crusade, beat 1)

Current problems, named: the charge assumes Vesper, Seren and the mission; the first beat names the wardens and Seren's casing with no grounding; the choice arrives before the player knows what the shard is or why the rival wants it.

- Kicker: "The Oath at the Hollow Sun" (unchanged, it is the arc name).
- Premise: "You lead a Crusade fleet from Vesper, whose stars are being drained dry."
- Beat 1: "Before the jump, every captain chalks the name of a lost shipmate on the flagship's hull. {best_captain} steps up first. It is how the Crusade remembers what this costs."
- Beat 2: "The belt wardens hail you, the local crews who guard this stretch. {rival} raided their forge hours ago. {rival_deed}"
- Beat 3: "One thing survived the raid: a warm shard of Seren's casing. Seren is the dead sun your people once kept. Carry the shard sunward toward the Hollow Sun, or sell it before {rival} tracks its heat."
- Choices unchanged in label, reward and flag; sublabels already state the arithmetic and stay: carry ("Gain salvage: Seren's shard. Its thermal ping moves the Nemesis clock on 1.") and sell ("+60 credits. The wardens scrape your name off the hull."). Outcome lines stay as written; they were already clear.

The same three moves (premise line, ground each new name once, end beats on the plain trade-off) are applied to every card below. Only the changed text is shown; titles, option keys, rewards, flags, conditionals and outcome lines not mentioned stay exactly as they are in the data.

## Sunward Crusade, beat 2: The Dawn Horn

- Beat 1: "A frozen bastion from an older crusade tumbles across your lane, still broadcasting the jump routes it died guarding. {rival} waits behind the wreck."
- Beat 2: "{rival_line}" (unchanged; the rival speaks for himself here by design).
- Beat 3: "The bastion's route codes would buy you clean lanes, but downloading them takes time, and time lets {him} form up. Your captains want to burn in now."
- Conditional beats stay, lightly grounded: shard line becomes "Seren's shard pulses hot in the bay. {rival}'s scopes already track its heat." Foundry line unchanged.

## Ashfall Hullbreakers (corsair.json): Rook's Trail

- Charge (kicker) stays. Premise: "You lead a Hullbreaker pack hunting a lost war-core through the wrecks."
- Beat 1, The Torn Den. Beat 1: "Word across the Ashfall dens: a war-core called R-5 Rook is pinging from the Hollow Sun wrecks, and half the belt is spinning up drives to chase it." Beat 2 unchanged (the depot raid is plain). Beat 3: "Answer {him} tonight with a booby-trapped trophy crate, or throw a loud pre-hunt feast and sharpen every crew instead."
- Beat 2, The Rattlehold Auction. Beat 1: "A Rattlehold broker, a fence who trades in wreck salvage, holds Rook's wake-log, the record of where the core drifted. Every armed pack on the docks wants it, and {rival} hangs outside, waiting to jump whoever wins." Beat 3: "Smash the docking bays and snatch the log in the chaos, or pay the broker's scrap price and skip a three-way war." Conditional beats unchanged.

## the Glasswrights (ithar.json): The Last Lens

- Premise: "You lead a Glasswright fleet sent to recover your ancestors' last great lens."
- Beat 1, The Mirror-Buoy. Beat 1: "Your ancestors polished the collectors of Ardent, the star Eclipse later killed. The Lens-keepers, your people's shrine-tenders, sent you to reclaim Ardent's last intact primary lens." Beat 2: "An ancient optical buoy turns toward you, flashing a warning: {rival} passed this way first. {rival_deed}" Beat 3: "Drain the buoy's thousand-year core to trace {his} route, and leave it dark forever. Or study its warning angles and leave it lit."
- Beat 2, The Ringing Field. Beat 1: "Your route crosses the Ringing Field, a drift of shattered Glasswright hulls. {rival} is cracking wrecks open ahead of you, flooding your sensors with glare." Beat 3: "Your eldest Mirror, a senior lens-priest, offers one synchronized damping tone to quiet the shards. It will work, but pausing gives {rival} time to maneuver." Conditional beats unchanged.

## Eclipse (deathless.json): The Homecoming

- Premise: "You lead an Eclipse fleet rebuilding a dead star from its scattered cores."
- Beat 1, The Broken Frame. Beat 1: "Your fleet wakes on schedule, minds restored from the Archive's last backup. The stellar frame, the scaffold where Ardent's successor will ignite, waits dark at the dead system's heart. Four cores remain contested." (The current line's Kovar and Calyx name-drops are cut from the opening; both are grounded later in the corpus where they matter, and neither is needed to understand this card.) Beat 2: "An outer siphon relay, one of the stations that drinks starlight, was boarded. Its keeper was stripped for access ciphers by {rival}. {rival_deed}" Beat 3: "Pursue now, before the ciphers spread. Or repair and dissect the stripped frame first. Your Umbras, your scout-minds, await the order."
- Beat 2, Stolen Ciphers. Beat 1: "The stolen siphon codes resurface across sector II. {rival} is broadcasting them openly, tripping Eclipse relay locks one by one." Beat 3: "Below your lane sits a sealed yard of uncrewed mote frames, small empty hulls. Uploading duplicate minds would crew them fast. It would also break the Upload's one unbroken law: no mind is ever copied." Conditional beats unchanged.

## the Chorus (chorus.json): Consume the Cores

- Premise: "You are a Chorus swarm, hatched hungry, hunting five living cores to eat."
- Beat 1, The Split Node. Beat 1: "We wake starving. Five cores pulse near Ardent, the dead star. Memory, the part of us that remembers, recalls our Fleshwright makers beneath it." Beat 2: "A Chorus nursery node floats sliced open, a cradle where new hulls grow. {rival} cut it. {rival_deed}" Beat 3: "Hunger wants to swallow the dead meat. Memory wants to taste {his} drive-burn and hunt instead. Choose which voice leads."
- Beat 2, The Warm Shallows. Beat 1: "Dormant Chorus spawn sleep beneath an ocean moon's clouds, unborn hulls waiting to wake. {rival} seeded the cloud layer with mines. {He} waits above." Beat 3: "Hunger wants to dive through the blasts and gorge. Memory wants to seed the spawn, so fresh hulls rise as ours." Conditional beats unchanged. The Chorus Beat 2 Sector III Memory lock in STORY_BEAT3 is a mechanics lock and is not touched by any rewrite in this pack.

## Meridian Directorate (hegemony.json): Registry Order 41

- Premise: "You command a Directorate fleet ordered to secure the Hollow Sun perimeter."
- Beat 1, Listening Post M-14. Beat 1: "Registry Order 41 arrives with an appendix: the casualty limits the Directorate finds acceptable. Listening Post M-14, fourteen crew, is six hours overdue." Beat 2 unchanged. Beat 3: "Meridian, the Directorate's command net, labels a detour suboptimal and orders you straight ahead. Then your intel officer drops her link for ten seconds and asks, off the record: recover M-14's black box anyway?"
- Beat 2, Acceptable Limits. Beat 1: "Eleven Directorate freighters and one battered picket ship are pinned against a gravity shoal, a reef of warped space. {rival} seals the only jump exit, waiting." Beat 3: "Meridian writes off the convoy and orders you to stay on schedule. Then an unlinked hail arrives: the picket's nineteen-year-old lieutenant, holding the line." Conditional beats unchanged.

## campaign_tables.json: top fixes carried into this pack

1. **RELICS.ledger2.d (Black Fleet Ledger).** Current: "+1 fleet command point, but battles yield 10% fewer credits (or 10% fewer credits for the Chorus)." The parenthetical repeats the term identically; it is a templating artifact with no distinct Chorus term in the data. Drop-in: "+1 fleet command point, but battles yield 10% fewer credits." If a distinct Chorus term was intended, the Board must supply it; as written there is nothing to preserve.
2. **The 3608 fix list** (already delivered and merged in the 3608 report, restated here so this pack is complete): shrine body and gamble sublabel, the mutiny family sublabels (cost only, no reward; Artoo's correction stands), storm detour sublabel, seer optical code sublabel order, saboteur Chorus label, all 13 long TIPS rewrites, STORY_BEAT3 lead-with-effect rule, CMD_TEXT.scramble with its two mechanics phrases verbatim, ABILITIES.launch.d, ENCOUNTERS.defend.d with the marked perimeter and capital ships wording.
3. **STORY_BEAT3 grounding.** Beat 3 outcome texts assume the player knows Seren, the lens, the Registry and the Upload by then; after two sectors that assumption is mostly fair, but each faction's first beat 3 text should carry one grounding clause the way the arc beats now do. The two worked examples in the 3608 report (hegemony and ithar legacy_o[0].tx) already follow this; extend the same pass to the other four factions' legacy openers in the implementation PR.

## What this pack does not do

No game JSON is edited. No beat's choices, rewards, flags or conditionals change. RUN_ENDING texts stay as they are (the 3608 panel's ruling: endings are payoff, not walls). The rival lines ({rival_line} slots) are the rival's voice and are out of scope for the clarity pass, except that the card around them must carry the context they assume.


---

# Panel leg: DeepSeek (writing round)

Run Dec 10, 2026, 21:48-21:51 UTC, DeepThink ON, Search OFF, verified both ends. Verbatim:

1. Cold-reader test: conditional pass, one break. The Ember Shard is clear through the premise, the wardens grounding, and the Seren grounding. The first sentence where a cold reader still gets lost is the choice line: "Carry the shard sunward toward the Hollow Sun, or sell it before {rival} tracks its heat." Hollow Sun arrives ungrounded. Fix: "Carry the shard sunward toward the Hollow Sun, the star you sail toward, or sell it before {rival} tracks its heat."

2. Lore risk: mostly restatement, one overreach. Riskiest grounding: a Mirror as a lens-priest. It invents a religious office and fuses an object with a person. Second risk: Seren as the dead sun your people once kept; "kept" asserts custody. The stellar frame and Umbras are lower risk only if the corpus already uses those exact functions.

3. Voice: one author in six costumes. The premises mostly repeat "You lead/You are an X fleet" exposition. Weakest as rewritten: the Chorus, because the rubric demands first person plural and the premise says "You are a Chorus swarm." Replace with: "We are a Chorus swarm. We hatched hungry. We hunt five living cores to eat." The Crusade premise also needs oath and memory attitude, not just neutral setup.

4. Mechanics and structure: safe if discipline holds. Ending beats on the plain trade-off is correct. The risk is that the trade-off line smuggles new lore or clock triggers, as Hollow Sun does. Arithmetic-only sublabels are correct but must list all cost, reward, and clock with units. The Black Fleet Ledger parenthetical deletion is safe because it is redundant; keep a Chorus-specific clause only if Chorus credits actually differ.

5. Kovar and Calyx cut: right call. An opening card should not carry names the player does not need yet. Condition: the first later mention of Kovar and Calyx must ground each once, and no flag or conditional may assume the opening introduced them. If later setup needs them, reintroduce them there with a plain clause.

---

# Panel leg: Grok (writing round)

Run Dec 10, 2026, 21:48-21:50 UTC, Grok Fast verified before and after. Verbatim:

1. Cold-reader test. Verdict: mostly clear, residual friction remains. The premise plus one-time grounding makes Ember Shard legible. A cold reader grasps the fleet, the drained stars, the local crews, the dead sun, and the shard choice without prior lore. First remaining snag is not in Ember Shard but in the Chorus opening: "hatched hungry, hunting five living cores to eat" still lands as opaque jargon before any beat shows what a living core is or why five. Same issue appears, milder, in the Glasswrights premise if "stellar frame" arrives before the scaffold sentence.

2. Lore risk. Verdict: one mild overreach. Riskiest is Seren as "the dead sun your people once kept." That frames ownership and stewardship the original corpus only implies through casing and ritual; it risks locking a causal claim the rest of the arc may not support. Umbras as scout-minds is safer paraphrase. Stellar-frame scaffold is neutral restatement.

3. Voice. Verdict: five distinct, one flattened. Crusade (oath/memory), Hullbreakers (dock talk), Glasswrights (craft/patience), and Chorus (Hunger/Memory plural) hold. Directorate stays courteous procedure. Weakest is Eclipse: the clinical Archive restraint becomes generic terse briefing once Kovar/Calyx are cut and the premise is pure logistics. Attitude thins to neutral competence.

4. Mechanics and structure. Verdict: low risk, one soft spot. Rewards, flags, and conditionals untouched, so mechanical comprehension is intact. Risk is only that longer grounding clauses push total beat length near the 75-word ceiling; if a later card already sat at the limit, the plain-terms sentence could force a silent trim that alters pacing of the trade-off.

5. Kovar and Calyx cut. Verdict: right call for the opening card. Neither name is required to understand the first choice or the fleet's charge. Later cards can introduce them on first use with the same grounding rule. Deleting them from card one removes noise without deleting arc setup; the successor-ignition scaffolding still carries the through-line.

---

# Panel leg: Hydrogen (writing round)

Run Dec 10, 2026, 21:48-21:50 UTC, Gemini picker verified Hydrogen before and after. Verbatim:

1. Cold-reader test. Verdict: Pass on Ember Shard, fail on the Hollow Sun drop. Ember Shard reads cleanly through Seren. You lose the cold reader at "Carry the shard sunward toward the Hollow Sun," which breaks Rule 1 by introducing a brand-new proper noun right in the final trade-off without grounding it. Elsewhere, the Chorus premise ("hunting five living cores to eat") will lose a cold reader immediately if they do not know what a living core is in this universe, or why there are five.

2. Lore risk. Verdict: High overreach; riskiest is "a Mirror as a lens-priest." "Lens-priest" smuggles in religious hierarchy and liturgical flavor that belongs to the Crusade, risking faction bleed with the Glasswrights or Eclipse depending on who owns the title. Second-riskiest is "the dead sun your people once kept" for Seren. Calling it a dead sun narrows its cosmological nature, and "kept" implies stewardship that might contradict later arc reveals. Keep groundings purely functional (e.g., "the collapsed star your fleet is sworn to") rather than inventing social titles or theology.

3. Voice. Verdict: One author in six costumes; Eclipse and Chorus are weakest. The premises follow an identical syntactic template ("You lead a [Faction] fleet [doing X]"), which flattens distinct worldviews into uniform player-onboarding boilerplate. Weakest: The Chorus ("You are a Chorus swarm, hatched hungry, hunting five living cores to eat."). Using second-person singular ("You are") directly violates Rule 5's first-person plural mandate ("We"), and "hatched hungry" sounds like a generic bug monster rather than a hive mind driven by Hunger and Memory. Second weakest: Eclipse ("rebuilding a dead star"). That sounds like civil engineering, not clinical Archive restraint.

4. Mechanics and structure. Verdict: Two structural risks; the Ledger cut is clean. Arithmetic-only sublabels (Rule 4): Stripping all words except numbers works for credits (+60 credits), but fails for clocks (Nemesis +1) and ungrounded relics (+1 Relic). If a cold player does not know what "Nemesis" tracks or what a relic does mechanically, pure arithmetic leaves them guessing at the stakes. Include a two-word mechanical tag (e.g., Nemesis +1 (Rival pursuit)). Word budget (Rule 6): Capping beats at 45 to 75 words total while requiring inline definitions for multiple proper nouns will force choppy, telegraphic prose. Either raise the cap to 85 words or limit opening cards to two proper nouns max. Black Fleet Ledger: Deleting the redundant parenthetical is the right call; it is clearly a broken string-interpolation fallback.

5. The Kovar and Calyx cut. Verdict: Right call to cut from Beat 1, wrong call to delete entirely. Cold players cannot hold two ungrounded names alongside faction premises and immediate trade-offs. Cutting them from the opening card protects comprehension. However, if later Eclipse cards assume the player knows Kovar and Calyx, deleting them without re-homing them breaks continuity. Move their introduction to the Eclipse's second story beat or an early codex/character pop-up when they actually enter the scene.
