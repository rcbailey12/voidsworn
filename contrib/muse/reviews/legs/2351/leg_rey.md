<!-- Chair note: leg for Voidsworn issue 2351, reproduced verbatim as delivered by Rey (blind). Checked for em/en dashes: none found, no normalization applied. Blind Rey leg (chair's own first pass). -->

# Leg: Rey (blind) - Issue 2351, story, rewards and naming check

Blind leg, written from the evidence pack alone before any external leg.
Pack verified 20 of 20 files byte identical to main at 2856227f
(the PR 2020 merge head named in the issue), Nov 29 2026.
Files read: godot/story/README.md, godot/story/data/arcs/*.json,
arcs.json, rival_lines.json, voices.json, situations.json, titles.json,
medals.json, outlines.md, campaign_tables.json, tables.json,
docs/playbooks/factions.md, contrib/opus/compute/rename_map_final.md,
GLOSSARY.md, contrib/opus/FINDINGS.md (scrapped word rulings).

Scope note: beats 1 and 2 live in godot/story/data/arcs/<faction>.json.
Beat 3 lives in STORY_BEAT3 in campaign_tables.json. Arc completion
rewards live in godot/story/data/arcs.json (medal, title, paint, hull
unlock id). The top level arcs.json is live and is not the same file as
the arcs/ directory. Both are live, different roles.

## Conversion used (argue with this)

Priced from the game's own event deck (EVENTS in campaign_tables.json),
not from outside prices:

- 1 credit = 1 credit.
- 1 XP per captain = 2 credits. The deck prices it directly: "Power the
  relay (50 credits)" pays "+25 XP per ship", and "Clear void" offers
  "+10 XP per ship" against "Every ship repairs 10% hull".
- 1 Nemesis clock step = 50 credits. The deck buys +1 step for 40 to
  100 credits ("Pay them to scramble your jump wake (40 credits)" buys
  clock back 1; "Let it shadow you" pays +100 credits for clock +1 and
  an ambush) and sells -1 step for 40 credits or a relic.
- 100% fleet hull = 120 credits. The deck sells 30% for 50 credits
  ("Leave 50 credits in repair stock", healAll 0.3) and a relic buys
  100% plus 20 XP ("Leave a piece of salvage in tribute").
- 1 relic (salvage) = 120 credits (LATE_SHOP relic price).
- 1 refit = 75 credits (MODULES average 75.9, range 55 to 90).
- Ships at their HULLS cost: h_picket 60, c_raider 80, b_drone 45,
  d_jackal 230, d_scythe 120.
- Nemesis weakness revealed (nemIntel) and veteran (+1) are not
  converted; they are listed separately. An ambush is listed, not priced.

Sensitivity: pricing XP fleet wide (4 captains) instead of per captain
roughly doubles every XP term and lifts every faction's totals, but it
does not change the ranking of any finding below. The d_jackal finding
holds under any conversion because it is a 230 credit ship for +1 clock.

## Payout table per faction (beats 1, 2 and 3, all valid paths)

Credit equivalent (ce) uses the conversion above. Native units are shown
so the conversion can be checked. XP is per captain. Hull is net fleet
percent (dmgBig counts at 40% of fleet value, dmgOne at 20%).

| Faction | Worst path (ce) | Median path (ce) | Best path (ce) |
|---|---|---|---|
| Voidsworn | -20, carry > codes > vs_lit_saint: +50cr, +0XP, +25% hull, clock +2 | 98, carry > ring > vs_clean: +0cr, +15XP, +15% hull, clock -1 | 138, carry > burn > vs_lit_reactor: +0cr, +40XP, -10% hull, relic +1, clock +1 |
| Hegemony | 42, orders > split > hg_duty: +0cr, +0XP, +35% hull, clock 0 | 102, orders > broke > hg_lt: +50cr, +15XP, +10% hull, h_picket vet, clock +1 | 180, orders > left > hg_names: +130cr, +25XP, +0% hull, clock 0 |
| Corsair | -50, rigged > fear > cs_through: +20cr, +0XP, +25% hull, clock +2 | 60, feast > pay > cs_through: -80cr, +15XP, +25% hull, c_raider, clock 0 | 190, feast > smash > cs_double: +0cr, +35XP, +0% hull, relic +1, ambush |
| Chorus | 46, ate > dove > ch_end_hunger: +0cr, +0XP, +80% hull, clock +1 | 99, ate > spawn > ch_end_hunger: +0cr, +0XP, +45% hull, b_drone, clock 0 | 139, smell > spawn > ch_end_memory: +0cr, +25XP, -5% hull, b_drone, clock -1 |
| Ithar | 44, mercy > lament > it_end_fleet: +0cr, +35XP, +20% hull, clock +1 | 74, mercy > path > it_end_fleet: +0cr, +25XP, +20% hull, clock 0 | 144, song > vent > it_end_archive: +0cr, +25XP, -5% hull, clock -2 |
| Deathless | 8, writ > lawful > dd_summons: +0cr, +20XP, +15% hull, clock +1 | 110, writ > lawful > dd_guard: +0cr, +20XP, +0% hull, d_scythe, clock +1 | 248, patient > broke > dd_erase: +0cr, +25XP, +15% hull, d_jackal, clock +1 |

Reading: medians cluster at 60 to 110, bests at 138 to 248, worsts at
-50 to +46. Chorus is the tightest spread (46 to 139) and the most
hull heavy (45 to 80% fleet healing across a run, which fits a faction
that regrows hull). Corsair has the widest spread (240) and the lowest
median (60). Deathless has the highest best (248).

Arc completion rewards (arcs.json) are the same shape for all six
factions: one medal, one arc title, one paint, one hull unlock variant.
They are cosmetic plus an unlock, so they do not enter the totals. The
unlock variants differ in cost (vs_penitent_l 140, h_interdictor_e,
c_marauder_g, b_razor_e, i_carrier_a 410, d_jackal_h); whether the
unlock is granted free or only opened for purchase is not in the pack,
see Not checked.

## Findings (most important first)

1. Deathless beat 2 pays a free 230 credit destroyer for +1 clock, the
   clear outlier of the set. godot/story/data/arcs/deathless.json,
   beat 2 option "broke": "An Eclipse flare joins your fleet."
   OBSERVED. The d_jackal costs 230 credits (HULLS, Destroyer, 100 hull,
   null lance, phase, reanimate), against h_picket 60 and c_raider 80
   for the equivalent ship gift in the other factions, and against the
   event deck's maximum single payout of 120 credits. The best Deathless
   path totals 248, about 60 to 110 ahead of every other faction's best
   (next are Corsair 190 and Hegemony 180). Recommendation: change the
   number, with reason. Either the gift becomes a frigate (d_scythe,
   120) or breaking the Upload's one law costs a second clock step, or
   the flare arrives damaged. Any of the three brings the best path to
   roughly 150 to 180, in line with the rest.
2. The signature Voidsworn beat 3 option is a trap: it spends a 120
   credit relic for a 30 credit heal. STORY_BEAT3 voidsworn,
   "vs_lit_saint": "Spend a piece of salvage (Seren's shard clears
   the outer rings): every ship repairs 25%." OBSERVED. Paying a relic
   (120) for healAll 0.25 (30) is the worst trade in the set, and the
   worst Voidsworn path (-20) is the carry > codes > vs_lit_saint line.
   The thematic payoff (burning Seren's shard to break the relay) is
   real, but the mechanics punish the player for taking it. Recommend:
   raise the heal to 50% or add the 15 XP the other beat 3 options pay,
   so the shard's last use is not strictly worse than keeping it.
3. Voidsworn beat 2 "cutter" is strictly worse than its sibling "burn".
   godot/story/data/arcs/voidsworn.json, beat 2: "Hire a belt salvage
   cutter to pull the codes (40 credits)" pays 15 XP; "Burn in now"
   pays the same 15 XP for free. OBSERVED. Both set no clock step. The
   only difference is the flag (vs_pilgrims vs vs_strike), which feeds
   beat 3 callbacks, not mechanics. A choice that costs 40 for nothing
   is not a real tradeoff. Recommend: cut the price to 0 and let the
   cutter be the quiet route (no loud flag), or give it the clock step
   burn avoids.
4. Deathless "lawful" pays nothing while "broke" pays about 180, and
   the lockout does not balance it. godot/story/data/arcs/deathless.json,
   beat 2 "lawful": "No hull gained; the Archive logs your restraint."
   OBSERVED. Breaking the Upload's one law gives a 230 credit destroyer
   for +1 clock (about +180 net); keeping it gives an empty result.
   The cost of breaking it, forfeiting the beat 3 guard frame
   (dd_guard needs flag dd_lawful, d_scythe 120), does not close the
   gap: the lawful median path totals 110 against the broke best of 248.
   The story says the law is the one thing the Upload never broke; the
   mechanics say breaking it is the best move in the game. Recommend:
   give lawful a real payment (a refit, or the guard frame moved to beat
   2 as a lawful-only immediate gift) or price broke as in finding 1.
5. Corsair has the widest spread and the lowest median, and its loud
   path is punished hardest. godot/story/data/arcs/corsair.json, beat 2
   "fear": "Nobody bids against you and you get the log, though word
   reaches {rival}: clock moves on 1." OBSERVED. Fear costs 20 credits
   and +1 clock (about -70 net) for the same log that "smash" gets with
   a free relic (+120, ambush) and "pay" gets for a ship at cost (net 0).
   The rigged > fear > cs_through path totals -50, the only deeply
   negative worst path, against feast > smash > cs_double at +190.
   Recommend: give fear a payment (a relic from the intimidated hall,
   or the clock step dropped) so the loud path is a tradeoff, not a tax.
6. The scrapped word "tendrils" still shows to the player in seven
   strings, including the literal scrapped name. godot/story/data/
   voices.json:714: "Seal the gap with tendrils!" OBSERVED.
   Also voices.json:754 "Send in tendrils.", situations.json:278 "Pour
   every tendril onto their flagship.", rival_lines.json:400 "You kept
   slipping past our tendrils.", tables.json HULL_VARIANTS/b_spitter_s/d
   "Trades a prow gun for boarding tendrils", HULL_VARIANTS/b_razor_s/d
   "a second tendril cluster", HULL_VARIANTS/b_razor_e/d "Swaps its
   tendrils for a second turret spine volley", NEM_VOICE/chorus/patient/
   win/0 "Your hulls came straight into tendril range." R437 scrapped
   boarding tendrils (FINDINGS.md) and Ryan picked Acid Thorns as the
   replacement (issue 1877); the weapon kind id `tendril` in tables.json
   already displays as "Acid Thorns", so the id is fine and only the
   prose needs fixing. Small fixes: "tendrils" to "acid thorns" in the
   four story lines, "boarding tendrils" to "acid thorns" in the
   b_spitter_s description, "tendril cluster" to "acid thorn cluster"
   and "its tendrils" to "its acid thorns" in the b_razor_s and
   b_razor_e descriptions, "tendril range" to "acid thorn range" in the
   Nemesis line.
7. Two title collisions across factions, both in titles.json.
   "the Falling Star" (ithar torpedoer, line 69) against "the Falling
   Night" (deathless torpedoer, line 70) is the same title shape for the
   same title id, and Eclipse then repeats the word inside its own set
   with "the Long Night" (deathless butcher, line 168). OBSERVED.
   Rename list, not a fix: deathless torpedoer "the Falling Night" to
   "the Blackout"; ithar keeps "the Falling Star"; "the Long Night"
   stays. Also "the Swarm-Boss" (corsair carrier, line 81) gives the
   Chorus's core word to a Hullbreaker; rename list: "the Swarm-Boss"
   to "the Pack-Boss". Also "the Brood-Mother" (chorus carrier, line
   82) is the only gendered title in the set; rename list: "the
   Brood-Mother" to "the Brood-Mind". Also "the Iron Fist" (deathless
   brawler) borrows Sunward's iron; rename list: "the Iron Fist" to
   "the Cold Fist".
8. One idea, two words: the fleet effect item is "relic" in the shop
   and the rules tables and "salvage" in the story text. REWARD_DEF:
   "Salvage is a fleet-wide effect that lasts for the rest of this
   run." OBSERVED. LATE_SHOP sells a "relic" for 120, RELICS names them
   relics, but every arc s-text says "Gain a piece of salvage" and
   "Spend a piece of salvage". The rename map (row 265) already ruled
   prose should say salvage. Either the shop and RELICS display should
   say salvage, or the story text should say relic. Pick one player
   facing word; the outcome key `relic` is a code key and stays either
   way. Recommend salvage everywhere the player reads it, per the map.
9. The Nemesis clock is worded three different ways across the arcs.
   "Nemesis clock moves on 1" (voidsworn beat 1, hegemony beat 1,
   corsair beat 1), "clock moves on 1" (voidsworn beat 2, hegemony
   beat 2), "Nemesis clock goes back 1" (chorus beat 1, ithar beat 1)
   against "clock back 1" (corsair haven event, not an arc). OBSERVED.
   Same for the verb: "moves on" for a step the player may read as
   good. Small fix: standardize every arc s-text to "Nemesis clock
   advances 1" and "Nemesis clock goes back 1". Text only, no rules
   outcome changes.
10. Eclipse mixes "ship" and "frame" inside its own arc, and borrows
    the Chorus's word. STORY_BEAT3 deathless, "dd_summons": "Every ship
    rebuilds 15% hull as the recovery swarms prepare." OBSERVED. The
    rest of the Eclipse arc says frame ("every frame gains 20 XP",
    "An Eclipse flare joins your fleet", "Accept a lawful guard
    frame"), and "swarms" is the Chorus's word (the Chorus is the
    swarm; Eclipse is a small elite fleet, never a swarm). Small fix:
    "Every frame rebuilds 15% hull as the recovery drones prepare."
    (Drones is Eclipse's own word: "Repair drones" is an Eclipse
    refit name in MOD_NAMES.)

## Smaller wording notes (fix directly, no Ryan call needed)

- Voidsworn beat 1 repeats "erased" in one sentence:
  "so nobody gets erased like Meridian erased the Reach". Fix: "so
  nobody gets erased the way Meridian erased the Reach" is no better;
  use "so no name gets struck the way Meridian struck the Reach."
  (Keeps the meaning, drops the repeat.)
- Ithar beat 2: "Your eldest Mirror's grandmother flew in this fleet
  when it was whole" is a mouthful and buries the point. Fix: "Your
  eldest Mirror flew in this fleet when it was whole, beside her
  grandmother." (Only if the outline supports it; outlines.md beat 2
  says the same, so this is a wording trim, not a lore change.)
- Voidsworn beat 3 introduces "Roll-master" cold: the speaker in the
  STORY_BEAT3 lines has no earlier appearance anywhere in the story
  data. Either name the speaker "Signals officer" (a role the arcs
  already use) or introduce the Roll-master in beat 1 or 2. Small fix:
  change the speaker to "Signals officer" in the three beat 3 lines.
- Corsair beat 3 introduces "Alpha" cold: "Scope lock confirmed,
  Alpha!" is the only use of Alpha as the player's address in the
  story data. Either use it in beat 1 or 2 first (the howler addressing
  the player) or change the line to "Scope lock confirmed, Warlord!"
  (Warlord is the player's top rank in CAPTAINS corsair). Small fix:
  change to Warlord.
- Hegemony beat 2 "split" saves six haulers for -50 credits and 15%
  healing (about -32 net) against "left" at +80; the story payoff (six
  haulers home) is real but the mechanics price it at 112 behind the
  sibling. Not a fix on its own; flagging so the chair can weigh it
  against finding 5. If the chair agrees it is a story tax, raise the
  heal to 25% (about -2 net) so the merciful pick is not also the
  expensive one.
- Voidsworn beat 3 "vs_bought" pays 60 credits for 15% healing (about
  -42 net) to buy the name back. The name restoration is the payoff
  and it resolves the beat 1 sell text ("scrape your name off the hull
  until you earn it back"), so this one is arguably fine as written.
  Noting it so the chair does not "fix" a working story beat.

## Tradeoffs that work (checked, no change)

- Hegemony "gap" vs "broke": same ship and veteran, gap takes 10%
  hull damage instead of +1 clock. A real tradeoff, priced right.
- Chorus "hunger": net +30% hull for "Memory goes silent for the rest
  of the run", and the silence is realized in the beat 3 callback and
  the RUN_ENDING path (ch_hunger win line). A story cost with a story
  consequence.
- Ithar "vent" vs "lament" vs "dark" vs "path": four options, each with
  a distinct price (clock, damage, nothing) and each gated on a real
  earlier pick. The best designed beat 2 in the set.
- The core counts check out: six cores total everywhere (Kovar, Vyre,
  Calyx, Astra, Rook, Seren). Chorus beat 3 "Five hot cores sit behind
  that wall" is the five besides Calyx; Deathless beat 1 "four remain
  in contested hands" is the four besides Kovar and Calyx. Different
  sets, same six. No contradiction.
- No "captain" in the Chorus arc, no "sir" or "ma'am" in any voice
  file, arcs match outlines.md on spot checks (voidsworn prior_loss,
  corsair charge).
- XP scale is safe: no story choice pays more than 25 XP per captain
  (RANK_XP is 0/30/80/160/280), so no single choice jumps a captain two
  ranks, and a 15 plus 25 across beats 2 and 3 lands one rank with 10
  toward the next. Story totals per run (median 60 to 110) sit at about
  one event deck payout, not a whole battle.

## Rename list for Ryan (before and after, NOT applied)

| Before | After | Why |
|---|---|---|
| the Falling Night (deathless torpedoer title) | the Blackout | Same shape as ithar "the Falling Star" for the same title; Eclipse already has "the Long Night" |
| the Swarm-Boss (corsair carrier title) | the Pack-Boss | "Swarm" is the Chorus's word |
| the Brood-Mother (chorus carrier title) | the Brood-Mind | Only gendered title in the set |
| the Iron Fist (deathless brawler title) | the Cold Fist | Iron is Sunward's material; cold is Eclipse's |
| the Falling Star (ithar torpedoer title) | (no change) | Kept; the deathless one moves instead |

## Old names (checked, none survive in story text)

Zero hits in godot/story/data, outlines.md and README.md for: Ashfall
Corsairs, The Ithar, Deathless Dynasty, Voidsworn Crusade, Kharon,
Ember Choir, Malek Draven, Hive Leviathan, Phase drive, Dimensional
shift, astropath, warp-rift, hyperspace, Colossus, shrine, boon,
favour, sigil, patron. "Hegemony" appears only as the JSON faction id
key, never as display prose; the prose says Meridian throughout. The
weapon id `tendril` survives as a code key only and already displays as
"Acid Thorns" (tables.json W.tendril n). The leftover is the prose in
finding 6, not an old name in the data.

## Not checked

- Battle credit payouts: not in the pack tables (they live in
  campaign.gd / data.js, outside the brief's read list). Story totals
  are compared against the event deck (max single payout 120) and shop
  prices instead. A whole battle may pay more than an event; if it
  does, finding 1 is stronger, not weaker.
- Whether the STORY_BEAT3 `legacy_o` rows are still offered anywhere.
  They sit in the table beside the live options; if dead, they are
  stale data, not a player facing problem.
- Whether the arcs.json hull unlock is granted free or only opened for
  purchase, and whether its cost spread (140 to 410) matters.
- The full 720 admiral entries in voices.json and the full rival and
  situation pools beyond targeted greps (tendrils, sir, captain,
  faction Never words). A full read may find more voice breaks.
- Outlines.md B variants and skim cards (not in game yet per README).
- Godot parity and saved results for any text change (the chair and the
  PR checks own this).
