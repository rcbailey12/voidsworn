# Story, rewards and naming check (issue 2351): chaired review

Chair: Muse. Base for the legs: main at 2856227f (PR 2020 merge head).
Delivery branch: muse/issue-2351. The delivery edits current main, not the
pack, because main moved after the legs ran; see "Main moved" below.
Legs: blind Rey, DeepSeek (DeepThink ON, Search OFF), Qwen4-Max, Gemini
(Hydrogen, not Flash), Grok (free, Fast). All five legs are filed verbatim
under contrib/muse/reviews/legs/2351/.

## Summary for Ryan

The arcs are not balanced by your two-part test yet, and the naming check
found real leftovers. Totals first: the best path per faction runs 138 to
248 credits equivalent, and the medians run 62 to 113, so the factions are
not paying the same. The worst paths run -50 to +46. The single biggest
problem is Eclipse: breaking the Upload's one law pays a free 230 credit
destroyer, and the best Eclipse path totals 248, about 70 ahead of the
next faction. Meridian has the opposite problem in miniature: the cold
path (stay on schedule, read the names) pays 180 with zero mechanical
cost while eleven freighters die in the text. Corsair has the only deeply
negative worst path (-50), because the loud option charges 20 credits for
a log every option already grants. The second half of your test fails too:
three choices are not real tradeoffs. The Voidsworn cutter costs 40
credits for the same 15 XP burn gives free, Deathless lawful pays nothing
while broke pays about 180 net, and the signature Voidsworn beat 3 option
spends a 120 credit relic for a 30 credit heal.

Naming: the scrapped word "tendrils" is still player-visible in 8
strings, and the retired name "the Brand" is still a captain title.
Meridian also reuses two Sunward-owned names (Bastion Black paint,
Warden of the Rim title). The rename list below is for your call; nothing
in it was applied.

Applied in this delivery: 32 small wording fixes, all text only, no rules
number changed (20 in the story files, 12 in the tables files, each
tables fix appearing in both tables files, so 44 string replacements
in total). The scrapped tendrils are gone from every file in scope,
the bare "clock" lines now read "Nemesis clock", XP is attached to
captains instead of ships and frames, the Eclipse shields line is fixed,
and the two cold-introduced speakers (Roll-master, Alpha) are renamed.
The two table files were resealed the way reseal_tables.gd does it.
What still needs you: the six payout fixes in the findings (the chair
recommends numbers for each, but changing a number is your call), and the
rename list.

## Main moved

Main moved after the legs ran (2856227f to 2f87521). A Board wording pass
landed in between and already fixed two of the flagged items: the
Glasswright buoy light now goes "into reserve banks" at beat 1, so the
triple spend Qwen found is resolved, and the Corsair "pay the scrap price
clean" line was rewritten. The delivery below is based on current main,
verified file by file against it, so it does not revert any of that work.
The legs reviewed the 2856227f pack; where a leg finding is already fixed
on main, the review says so.

## How the chair priced it

Conversion, stated plainly so it can be argued with. Priced from the
game's own event deck, shop and tables, not from outside prices.

- 1 XP per captain = 2 credits. The deck prices it directly: "Power the
  relay (50 credits)" pays "+25 XP per ship", and "Clear void" offers
  "+10 XP per ship" against "Every ship repairs 10% hull".
- 1 Nemesis clock step = 50 credits. The deck buys clock back 1 for 40
  credits ("Pay them to scramble your jump wake") and sells clock +1 for
  100 credits with an ambush ("Let it shadow you").
- 100% fleet hull = 120 credits. The deck sells 30% for 50 credits and a
  relic buys 100% plus 20 XP. The deck anchors disagree (80 to 170 per
  100%), so 120 is the midpoint; the findings below survive across the
  whole range.
- 1 relic (salvage) = 120 credits (LATE_SHOP relic price).
- 1 refit = 75 credits (MODULES average 75.9, range 55 to 90).
- Ships at their HULLS cost: h_picket 60, c_raider 80, b_drone 45,
  d_jackal 230, d_scythe 120. Qwen priced ships at rules val instead
  (70, 55, 45, 210, 110); the d_jackal finding survives under either.
- 1 Nemesis weakness revealed = 60 credits (broker event: 60 credits
  for a dossier).
- 1 ambush on the next fight = -40 credits (INFERRED, no price in the
  inputs, set equal to one clock step).
- 25% damage to one ship: dmgBig (largest ship) = -12, dmgOne = -6
  (one ship in a five ship fleet).
- 15 XP lost by one captain (payXp) = -6. Veteran (+1) is not priced;
  no price exists in the inputs, and it is listed separately wherever
  it applies.
- Arc completion rewards (arcs.json: one medal, one title, one paint,
  one hull unlock variant) are the same shape for all six factions and
  do not enter the totals. Whether the unlock is granted free or only
  opened for purchase is not in the pack, and its cost spread (140 to
  410) is flagged for the Board below.

Which legs survive. Rey: ledgers verified line by line against the pack;
conversion adopted with two additions (weakness 60, ambush -40). Qwen:
ledgers verified; findings 1 to 10 all check out against the pack; its
conversion differs (ships at val, heal 2 per %, clock 40, refit 60), so
its totals shift but its findings survive. DeepSeek: read only the first
12 of 20 files, so its ship values are placeholders and its totals are
not reliable where a ship is involved; its findings resting on the 12
files it read check out. Gemini (Hydrogen): its Q1 tables are refuted by
the pack data, see the leg weight section below; do not rely on its
numbers. Grok (Fast): its payout tables do not match the arc data; do
not rely on its totals.

Sensitivity: under Qwen's conversion the Eclipse best is 250 and the
next best is 180; under DeepSeek's placeholder ship values the Eclipse
best is 115, still the faction best. The ranking conclusions (Eclipse
ahead, Corsair worst negative, medians clustered) survive every
conversion the legs used.

## Payout table per faction (chair recomputation)

All valid paths enumerated from the pack with the gates applied (ring
needs carry, cutter needs sell, gap needs offbook, split needs orders,
howler needs feast, fear needs rigged, vent needs song, path needs
mercy, flaw needs patient, guard needs lawful, support needs orders and
not split, end_buoy needs song and not spent, end_mercy needs mercy,
end_spawn needs spawn, end_memory is locked by hunger). Credit
equivalent uses the chair conversion above. Median is the statistical
median of all valid paths.

| Faction | Worst (ce) | Median (ce) | Best (ce) |
|---|---|---|---|
| Sunward Crusade (Voidsworn) | -20, carry, codes, vs_lit_saint | 93 | 138, carry, burn, vs_lit_reactor |
| Meridian Directorate (Hegemony) | 42, orders, split, hg_duty | 102 | 180, orders, left, hg_names |
| Ashfall Hullbreakers (Corsair) | -50, rigged, fear, cs_through | 62 | 150, feast, smash, cs_double |
| The Chorus | 46, ate, dove, ch_end_hunger | 113 | 150, smell, hunt, ch_end_memory |
| The Glasswrights (Ithar) | 44, mercy, lament, it_end_fleet | 94 | 148, song, dark, it_end_archive |
| Eclipse (Deathless) | 8, writ, lawful, dd_summons | 106.5 | 248, patient, broke, dd_erase |

Best paths in native units:

- Sunward 138: +0 credits, +40 XP, largest ship -25% hull, relic +1
  kept, clock +1.
- Meridian 180: +130 credits, +25 XP, no mechanical cost.
- Hullbreakers 150: +0 credits, +35 XP, relic +1, next fight ambush.
- Chorus 150 (150.4 exact): clock -1, weakness revealed, -8% fleet hull, +25 XP.
- Glasswrights 148: clock -1, weakness revealed, -5% fleet hull, one
  ship -25% hull, +25 XP.
- Eclipse 248: +15% fleet hull, d_jackal free, clock +1, +25 XP.

Worst paths in native units:

- Sunward -20: +50 credits, +0 XP, +25% hull, clock +2, relic net 0.
- Meridian 42: +0 credits net, +35% hull.
- Hullbreakers -50: +20 credits net, clock +2, +25% hull.
- Chorus 46: +80% fleet hull, clock +1.
- Glasswrights 44: +35 XP, +20% hull, clock +1.
- Eclipse 8: +20 XP, +15% hull, clock +1.

Reading: medians cluster at 62 to 113, so the middle of each arc is
roughly in line. The spread is the problem: bests run 138 to 248 and
worsts run -50 to +46. Chorus and Ithar are the tightest (104 spread
each). Chorus is the most hull heavy (0 to 90% fleet healing across a
run, median 30%, which fits a faction that regrows hull). Deathless has
the widest spread (240), driven by the free destroyer. Corsair has the
lowest median (62).

XP scale is safe: no story choice pays more than 25 XP per captain
(RANK_XP is 0, 30, 80, 160, 280), so no single choice jumps a captain
two ranks, and 15 plus 25 across beats 2 and 3 lands one rank with 10
toward the next. Story totals per run (median 62 to 113) sit at about
one event deck payout, not a whole battle.

## Ranked findings (most important first)

1. Deathless beat 2 pays a free 230 credit destroyer for +1 clock, the
   clear outlier of the set.
   File: godot/story/data/arcs/deathless.json beats.2.A.options[0].s
   Quote: "An Eclipse flare joins your fleet."
   Status: OBSERVED
   Why it matters: the d_jackal costs 230 credits (HULLS, Destroyer,
   100 hull, null lance, phase, reanimate), against h_picket 60 and
   c_raider 80 for the equivalent ship gift in the other factions, and
   against the event deck maximum single payout of 120 credits. The
   best Deathless path totals 248, about 70 ahead of every other
   faction's best (next are Meridian 180 and Corsair 150).
   Smallest change: grant d_scythe (120) instead of d_jackal (230) and
   update the text "flare" to "mote", or price broke with a second
   clock step, or the flare arrives damaged. Any of the three brings
   the best path to roughly 150 to 180, in line with the rest. Ryan
   call: which of the three.

2. Meridian cold path pays 180 with zero mechanical cost while the
   convoy dies.
   File: godot/story/data/arcs/hegemony.json beats.2.A.options[1].s
   Quote: "Meridian efficiency allocation: +80 credits."
   Status: OBSERVED
   Why it matters: the cold path (orders, left, names) totals 180,
   the highest in the faction, and carries no clock, no hull and no
   credit cost, while eleven freighters die in the text and the rival
   paints their hull codes across the enemy flagship. The story says
   the crew suffers; the choice has no cost.
   Smallest change: add nemClock 1 to left, which drops that path to
   130 and makes it a real tradeoff. Ryan call.

3. Corsair worst path is -50, the only deeply negative worst in the
   set, and its loud path is punished hardest.
   File: godot/story/data/arcs/corsair.json beats.2.A.options[3].s
   Quote: "Nobody bids against you and you get the log, though word
   reaches {rival}: clock moves on 1."
   Status: OBSERVED
   Why it matters: fear costs 20 credits and +1 clock (about -70 net)
   for the same log that smash gets with a free relic (+120, ambush)
   and pay gets for a ship at cost (net 0). The rigged, fear, through
   path totals -50, against feast, smash, double at +150.
   Smallest change: drop the 20 credit cost, keep clock +1. Ryan call.
   (The bare "clock moves on 1" in this sentence now reads "Nemesis
   clock moves on 1"; that wording fix is applied in this delivery.)

4. The signature Voidsworn beat 3 option is a trap: it spends a 120
   credit relic for a 30 credit heal.
   File: godot/campaign/data/campaign_tables.json
   STORY_BEAT3.voidsworn.o[0].s
   Quote: "Spend a piece of salvage (Seren's shard clears the outer
   rings): every ship repairs 25%."
   Status: OBSERVED
   Why it matters: paying a relic (120) for healAll 0.25 (30) is the
   worst trade in the set, and the worst Voidsworn path (-20) is the
   carry, codes, vs_lit_saint line. The thematic payoff (burning
   Seren's shard to break the relay) is real, but the mechanics punish
   the player for taking it. The sibling ring option spends the same
   shard for clock -2 plus 15 XP, a net +10, against the saint's net
   -90.
   Smallest change: raise the heal to 50% and add the 15 XP the other
   beat 3 options pay (net -30, still the worst sibling but no longer
   a trap), or stop consuming the shard here so the option pays +30,
   in line with reactor (+38) and clean (+24). Ryan call.

5. Voidsworn beat 2 "cutter" is strictly worse than its sibling
   "burn".
   File: godot/story/data/arcs/voidsworn.json beats.2.A.options[3].s
   Quote: "Hire a belt salvage cutter to pull the codes (40 credits)"
   Status: OBSERVED
   Why it matters: cutter pays 15 XP for 40 credits; burn pays the
   same 15 XP for free. Both set no clock step. The only difference is
   the flag (vs_pilgrims vs vs_strike), which feeds beat 3 callbacks,
   not mechanics. A choice that costs 40 for nothing is not a real
   tradeoff.
   Smallest change: cut the price to 0 and let the cutter be the quiet
   route (no loud flag), or pay it a clock step back (nemClock -1)
   that burn does not offer. Ryan call.

6. Deathless "lawful" pays nothing while "broke" pays about 180 net,
   and the lockout does not balance it.
   File: godot/story/data/arcs/deathless.json beats.2.A.options[1].s
   Quote: "No hull gained; the Archive logs your restraint."
   Status: OBSERVED
   Why it matters: breaking the Upload's one law gives a 230 credit
   destroyer for +1 clock (about +180 net); keeping it gives an empty
   result. The cost of breaking it, forfeiting the beat 3 guard frame
   (dd_guard needs flag dd_lawful, d_scythe 120), does not close the
   gap: lawful paths total 8 to 138 (median 54) against broke paths at
   188 to 248 (median 218). The story says the law is the one thing
   the Upload never broke; the mechanics say breaking it is the best
   move in the game.
   Smallest change: give lawful a real payment (a refit, or the guard
   frame moved to beat 2 as a lawful-only immediate gift) or price
   broke as in finding 1. Ryan call.

7. The scrapped word "tendrils" still shows to the player in 8
   strings, including the literal scrapped name.
   File: godot/story/data/voices.json:714
   Quote: "Seal the gap with tendrils!"
   Status: OBSERVED
   Why it matters: R437 scrapped boarding tendrils and Ryan picked
   Acid Thorns as the replacement (issue 1877); the weapon kind id
   `tendril` in tables.json already displays as "Acid Thorns", so the
   id is fine and only the prose needs fixing.
   Smallest change: applied in this delivery. The 8 strings are
   voices.json:714 "Seal the gap with tendrils!", voices.json:754
   "Send in tendrils.", rival_lines.json:400 "You kept slipping past
   our tendrils.", situations.json:278 "Pour every tendril onto their
   flagship.", tables.json HULL_VARIANTS b_spitter_s "boarding
   tendrils", b_razor_s "a second tendril cluster", b_razor_e "its
   tendrils", and NEM_VOICE chorus patient win "tendril range" (each
   table file in its own wording). The code key `tendril` stays.
   outlines.md still says "boarding tendrils" in the Chorus beat
   outline; that file is outside this delivery's scope, flagged below.

8. Retired "the Brand" is live as the Sunward butcher title, and
   Meridian reuses two Sunward-owned names.
   File: godot/story/data/titles.json titles[10].n.voidsworn
   Quote: "the Brand"
   Status: OBSERVED
   Why it matters: the rename map lists Brand as retired. Meridian
   also reuses Bastion (the Sunward battleship class, freed for the
   Crusade when d_bastion became Fortress) as "Bastion Black" paint and
   Warden (the Sunward frigate class) as "Warden of the Rim" title, both
   in arcs.json. One name, one owner is the standing rule.
   Smallest change: rename list for Ryan, not applied. See the rename
   list below: the Brand to the Ember, Bastion Black to Anchorage
   Black, Warden of the Rim to Registrar of the Rim.

9. Eclipse line says a frame recharges shields, but Eclipse has no
   shields.
   File: godot/story/data/situations.json:655
   Quote: "That husk restored cleanly. Focus sustained arcs on it
   before its shields recharge."
   Status: OBSERVED
   Why it matters: every Eclipse hull has sh 0 (HULLS deathless), and
   NEM_VOICE deathless lessons.ion says Eclipse ships "carry no shields
   at all". The same line also uses "husk", which the never lists keep
   out of Eclipse death text (R98, R209, R215: death never shows an
   empty husk).
   Smallest change: applied in this delivery: "That frame restored
   cleanly. Focus sustained arcs on it before it rebuilds again." The
   sibling line situations.json:26 now reads "Eclipse frames ahead"
   instead of "Eclipse husks ahead".

10. Named salvage (Seren's shard) does not exist as an item, and
    relic/salvage is one idea in two words.
    File: godot/story/data/arcs/voidsworn.json beats.1.A.options[0].s
    Quote: "Gain a piece of salvage: Seren's shard."
    Status: OBSERVED
    Why it matters: RELICS has no Seren's shard entry, so the named
    item the player gains and later spends cannot be checked as a real
    item; payRelic spends any salvage, not the named shard. Separately,
    the shop and RELICS call the fleet effect a "relic" while every arc
    says "a piece of salvage"; REWARD_DEF relic itself reads "Salvage
    is a fleet-wide effect that lasts for the rest of this run."
    Smallest change: pick one player-facing word (salvage, per rename
    map row 265) and either add Seren's shard to RELICS or stop naming
    it in the option text. Ryan call: which word, and whether the shard
    becomes a real relic.

## Rename list for Ryan (before and after, NOT applied)

| Before | After | Where | Why |
|---|---|---|---|
| the Brand | the Ember | titles.json titles[10].n.voidsworn, Sunward butcher | Brand retired per rename map; Sunward fire and oath voice |
| the Falling Night | the Blackout | titles.json titles[3].n.deathless, Eclipse torpedoer | Same shape as ithar "the Falling Star" for the same title id; Eclipse already has "the Long Night" |
| the Swarm-Boss | the Pack-Boss | titles.json titles[4].n.corsair, Hullbreaker carrier | Swarm is the Chorus's word |
| the Brood-Mother | the Brood-Mind | titles.json titles[4].n.chorus, Chorus carrier | Only gendered title in the set |
| the Iron Fist | the Cold Fist | titles.json titles[0].n.deathless, Eclipse brawler | Iron is Sunward's material; cold is Eclipse's. Qwen suggested "the Ram-Frame" instead; chair picks Cold Fist because Ram-Frame reads as a ship part, not a captain title |
| the Assimilator | the Graft-Mind | titles.json titles[1].n.chorus, Chorus prizetaker | Assimilator reads machine; Chorus is flesh and grafting |
| Bastion Black | Anchorage Black | arcs.json hegemony.paint.n | Frees Bastion for Sunward; matches the existing id anchorage_black |
| Warden of the Rim | Registrar of the Rim | arcs.json hegemony.title | Frees Warden for Sunward; registry voice |
| Acid Thorns | Acid thorns | FAC_WNAMES chorus tendril, W.tendril.n | Sentence case like Spine volley, Spore cloud, Acid sacs |
| Cordon column escort | Cordon escort column | HULL_VARIANTS h_interdictor_e, hegemony unlock | Word order reads awkwardly for a Directorate unlock |
| Vigil lance-cruiser | Vigil lancer | HULL_VARIANTS vs_penitent_l, voidsworn unlock | Shorter and closer to the lancer title |
| Star-gorged bladeback | Star-gorged blade brood | HULL_VARIANTS b_razor_e, chorus unlock | Keeps Chorus swarm wording, avoids a one-off body term |
| Archive guard flare | Archive guard frame | HULL_VARIANTS d_jackal_h, deathless unlock | Eclipse text already uses frame for its hulls |
| Alien shield matrix | Lattice shield matrix | RELICS lattice | Ties the relic to the setting term used by Ithar and Eclipse |
| Trophy wrecker | Trophy breaker | HULL_VARIANTS c_marauder_g, corsair unlock | Corsair already uses breach and break language |

Optional, lower confidence, style only: the Wanderer to the Kept
Light (titles.json fallback.n.ithar; Glasswrights are ancestral and
homebound, not nomadic); the Gatherer to the Lens-Finder
(titles.json titles[1].n.ithar; generic, not glass voice). Kept:
ithar "the Falling Star" stays, deathless "the Long Night" stays.

Not renames, checked and left alone: the faction ids (voidsworn,
hegemony, corsair, chorus, ithar, deathless) in FACTIONS and CAPTAINS
are code keys, never display prose; the rename map says faction ids
never change. "the Branded" is a scar name in the scar system, a
different word from the retired title "the Brand". "Fleshwright" is
the current Chorus maker name (factions_never_lists.md, lore 5.1),
distinct from "Starwright" (the Glasswright and Eclipse makers, lore
6.1 and 7.1); no action.

## Small wording fixes applied in this delivery

All text only. No rules number changed, no outcome key changed, no
if/need/flag touched. The two table files were resealed the way
reseal_tables.gd does it (only the sha256 field changed).

godot/story/data/voices.json:
- "Seal the gap with tendrils!" to "Seal the gap with acid thorns!"
- "Send in tendrils." to "Send in acid thorns."

godot/story/data/rival_lines.json:
- "You kept slipping past our tendrils." to "You kept slipping past
  our acid thorns."
- "My forward ribs won't buckle twice." to "My forward plates won't
  buckle twice." (Eclipse never list: bone, ribs.)

godot/story/data/situations.json:
- "Pour every tendril onto their flagship." to "Pour every acid thorn
  onto their flagship."
- "Eclipse husks ahead, the bastards draining our sky!" to "Eclipse
  frames ahead, the bastards draining our sky!"
- "That husk restored cleanly. Focus sustained arcs on it before its
  shields recharge." to "That frame restored cleanly. Focus sustained
  arcs on it before it rebuilds again."
- "Calibrate every prism for atmospheric static before we engage." to
  "Calibrate every prism for ion static before we engage."

godot/story/data/arcs.json:
- Sunward paint pattern "glowing ember radiator fins" to "ember light
  in the radiator fin slats" (R331: the fins themselves never glow).

godot/story/data/arcs/voidsworn.json:
- "so nobody gets erased like Meridian erased the Reach" to "so no
  name gets struck the way Meridian struck the Reach" (drops the
  repeated "erased").
- "{He} tightens {his} screen while you wait: clock moves on 1." to
  "... Nemesis clock moves on 1."

godot/story/data/arcs/hegemony.json:
- "No bonus, and clock moves on 1." to "No bonus, and Nemesis clock
  moves on 1."
- "has been herded against a dense gravity shoal" to "has been driven
  against a dense gravity shoal" (ships are driven, not herded).

godot/story/data/arcs/corsair.json:
- "though word reaches {rival}: clock moves on 1." to "though word
  reaches {rival}: Nemesis clock moves on 1."
- "the den-alpha holding it will hand it over" to "the broker holding
  it will hand it over" (the conditional and options already call him
  the broker).

godot/story/data/arcs/ithar.json:
- "{He} reads your position clearly: clock moves on 1." to "{He} reads
  your position clearly: Nemesis clock moves on 1."
- "an unmined corridor around the worst debris" to "a clear corridor
  around the worst debris" (no mines are established in the Ringing
  Field, only glare).
- "The unmined lane holds true to the exact arc" to "The clear lane
  holds true to the exact arc".

godot/story/data/arcs/deathless.json:
- "Combat routines sharpen: every frame gains 20 XP." to "Combat
  routines sharpen: every captain gains 20 XP."
- "Nemesis weakness revealed and clock back 1." to "Nemesis weakness
  revealed and Nemesis clock back 1."

godot/rules/data/tables.json and godot/campaign/data/campaign_tables.json
(both files, each in its own wording where the two files differ):
- STORY_BEAT3 deathless dd_erase: "every frame gains 25 XP" to "every
  captain gains 25 XP".
- STORY_BEAT3 chorus ch_end_memory: "Every brood-hull gains 25 XP."
  to "Every captain gains 25 XP."
- STORY_BEAT3 deathless dd_summons: "Every ship rebuilds 15% hull as
  the recovery swarms prepare." to "Every frame rebuilds 15% hull as
  the recovery drones prepare." (swarms is the Chorus's word; drones
  is Eclipse's own word: "Repair drones" is an Eclipse refit name.)
- STORY_BEAT3 voidsworn lines: speaker "Roll-master:" to "Signals
  officer:" in both lines. The role label is new (it appears nowhere
  else in the story data) but it is a generic bridge role, not a new
  named character. The legacy_o text still mentions the Roll-master;
  see the flag below.
- STORY_BEAT3 corsair lines: "Scope lock confirmed, Alpha!" to "Scope
  lock confirmed, Warlord!", and speaker "Alpha:" to "Warlord:".
  Warlord is the top Corsair rank in CAPTAINS corsair.
- HULL_VARIANTS b_spitter_s: "boarding tendrils" to "boarding thorns".
- HULL_VARIANTS b_razor_s: "a second tendril cluster" to "a second acid
  thorn cluster".
- HULL_VARIANTS b_razor_e: "Swaps its tendrils for a second turret
  spine volley" to "Swaps its acid thorns for a second turret spine
  volley".
- RELICS ledger2: "(or 10% less biomass for the Chorus)" to "(or 10%
  fewer credits for the Chorus)". Biomass is not a currency; the event
  options that say "alloy/biomass" are cost labels where the player
  pays credits, and the Chorus prose use of biomass as food is
  untouched.
- NEM_VOICE chorus patient win: tables.json "Your hulls came straight
  into tendril range." to "... into acid thorn range.";
  campaign_tables.json "Your hulls came within reach of our
  tendrils." to "... within reach of our acid thorns."

## Checked and declined (chair decisions, not applied)

- Ithar beat 2 grandmother line: Rey proposed "Your eldest Mirror flew
  in this fleet when it was whole, beside her grandmother." Declined:
  the outline (outlines.md:199) and the arc both say the grandmother
  flew, so the rewrite changes who flew. The original stands.
- Chorus "{His} pickets are still hot from laying the grid an hour
  ago.": Qwen proposed dropping the {His} token. Declined: {His}
  resolves per godot/story/tokens.gd:6.
- DeepSeek "pay the scrap price clean" to "pay the asking price in
  credits": moot on current main, the line was rewritten by the Board's
  wording pass, and scrap-for-credits is the faction's own money word
  (the pay option's own out line says "dumps counted scrap straight
  onto the counter").
- DeepSeek "before it pulls {rival} straight onto your wake" to
  "before it draws {rival} straight onto your trail": declined, no
  error; the wake is the fleet's trail and both readings work.
- Qwen ithar beat 1 out ("The buoy drains its last stored starlight in
  one bright pulse" to "... into your flagship"): moot on current main,
  the out now reads "Your flagship draws the buoy's last stored
  starlight into reserve banks", which resolves the triple spend
  (finding 10 in Qwen's leg) the same way.
- RELICS spare ("tier 0", "second rider", "Mastery II") and cogitator
  ("75% against Full burn"): not applied; the intended meaning is
  unconfirmed. "Full burn" is a defined command name, so the cogitator
  line may be correct as written. Flagged for the data owner below.
- LATE_SHOP.core "#d:3fc999999999999a": not applied; flagged below.

## Flagged for the Board and the data owner (not applied, needs a call)

- legacy_o blocks under all six STORY_BEAT3 rows (2 each): retired
  beat 3 options carrying old reward keys (power, repair, credits,
  syncDown, core, weak, clock, dmgFlag, dmgPctUp, dmgPctDown) and old
  text ("Cut the Registry links", "Overcharge the flagship with
  Seren's core fire"). Confirm they are dead and remove them, or leave
  them as dead data. The voidsworn legacy_o text still mentions the
  Roll-master.
- LATE_SHOP.core "#d:3fc999999999999a": a float bit pattern (the
  double 0.2) where a color belongs. Needs the intended hex color or
  removal. The "#d:" float encoding is legitimate elsewhere (healAll
  0.1, pierce 0.5), so this is a wrong value, not a wrong format.
- RELICS spare and cogitator internal terms (above): confirm the
  intended meaning before any wording change.
- Event gates: storm and squall have a free shields option giving +10
  XP and zero damage next to a sibling that pays 40 credits for the
  same zero damage; mutiny "Make a hard example" (flagship -20 XP)
  reads cheaper than the 50 credit hazard; merc "Offer her a slot in
  the Crusade line, no pay" gives the same harrow veteran as the 80
  credit hire. The extract carries no if fields, so the chair could not
  verify gating. If any is truly ungated, price the free option or drop
  the paid sibling.
- outlines.md still carries the old wording in five spots this delivery
  fixed in the arcs: "boarding tendrils" (Chorus beat outline), the
  "erased" sentence, "unmined corridor" and "unmined lane", the
  "den-alpha" line, and the hg_names outline "Every brood-hull gains
  25 XP" (the live table already says captain). The outline is the
  arcs' source doc; sync it or accept the drift.
- arcs.json hull unlock value spread (140 to 410) and whether the
  unlock is granted free or opened for purchase: not in the pack.

## Leg weight (how the chair used each leg)

- Rey (blind): ledgers verified line by line against the pack;
  conversion adopted with two additions (weakness 60, ambush -40).
  Three chair corrections to its notes: the grandmother rewrite is
  declined (above); "Signals officer" does not appear elsewhere in the
  story data, so the Roll-master fix introduces a new role label
  (generic, not a named character); the tendril count is 8 strings,
  not 7.
- Qwen (Qwen4-Max): ledgers verified; all ten findings check out
  against the pack, including the Eclipse shields line, the Brand, the
  Bastion and Warden collisions, the ribs line, the missing Seren's
  shard, the R331 fins, and the buoy triple spend (already fixed on
  main). Conversion differs (ships at val, heal 2 per %, clock 40,
  refit 60); totals shift but findings survive. Its event sibling
  flags are INFERRED pending gates and are carried above as a flag,
  not a finding.
- DeepSeek (DeepThink ON, Search OFF): displayed "Length limit
  reached. DeepSeek can only read the first 26%", so it read the first
  12 of 20 attached files. Its "Not checked" wrongly says the other 8
  files were not attached; they were attached but unread. Its ship
  values are placeholders (raw 80, veteran 110), so its best and worst
  totals are not reliable where a ship is involved. Its findings
  resting on the 12 files it read check out (rigged trophy dominated
  by feast, pursue dominated by repair, burn over pull codes, clock
  wording, XP wording, salvage versus relic, scrap versus credits).
  Its rename list is carried above after verification against the
  pack.
- Gemini (Hydrogen, not Flash): the picker offered Auto, Hydrogen,
  Neon and Carbon plus a Thinking level submenu, and no Flash anywhere,
  so both legs ran on Hydrogen per Ryan's Nov 29 ruling. The model
  wrote "Gemini Flash" in its gate checks; the UI evidence governs and
  Hydrogen ran. Its Q1 tables are refuted by the pack data: no beat
  choice pays +1 XP and +10 hull (for example deathless broke pays a
  d_jackal, hegemony left pays +80 credits, voidsworn codes pays +50
  credits), its RANK_XP ([0, 20, 50, 90, 140, 200]) is not the pack's
  ([0, 30, 80, 160, 280]), and its FAC_PRICE claim (refit 100, hull
  10, repair 5) is not what FAC_PRICE holds (per-faction multipliers).
  Its findings 6 to 10 and its rename and wording lists are
  placeholders ("see the file") rather than exact quotes, and are not
  usable as evidence. Usable: Finding 4 in substance (tendrils, no
  exact lines quoted) and the Q2 direction that sibling choices need a
  credit or salvage difference, which matches findings 3, 4 and 5
  above. Its Finding 1 ("no choice is a tradeoff") covers the arc-beat
  rewards only as it read them, and is refuted by the differentiated
  beat rewards in the pack.
- Grok (Fast): mode picker checked in the chat: Fast, Build, Auto,
  Expert, Heavy, Premium. There is no mode named "Think"; the thinking
  mode is Expert and it requires SuperGrok (paid), so there is no free
  thinking mode on grok.com. Its payout tables do not match the arc
  data (generic per-beat figures repeated across factions); its totals
  do not survive. Its tendril findings check out. Its faction-id
  findings (voidsworn, hegemony, corsair, deathless, ithar, chorus in
  FACTIONS and CAPTAINS) are code keys, not display prose; the rename
  map says faction ids never change. Its "muli" finding is refuted:
  zero hits for "muli" in the pack.

## Not checked:

- Normal battle XP and credit rewards. No battle reward table is in
  the pack, so "a story choice is never worth more than a whole
  battle" is not verifiable. Events and shop used as proxy only.
- Whether the STORY_BEAT3 legacy_o blocks are rendered by the UI or
  dead.
- Whether LATE_SHOP.core "#d:3fc999999999999a" is player visible and
  its intended value.
- Event option gating. EVENTS_PRICED_OPTIONS_ONLY carries no if fields.
- tokens.gd coverage beyond {His} (spot-checked only).
- Whether "Full burn", "tier 0", "Mastery II", "second rider" and
  "biomass" are defined current terms elsewhere.
- Heat versus Threat current mode display name (medal id heat_victor,
  text Threat, findings R63 Heat).
- Captain perk payloads and promotion value. RANK_XP thresholds are
  present, perk effects are absent.
- Veteran (vet 1) credit value; no price in the inputs.
- Ability display names. rules_extract carries ab ids only, no display
  map in the pack.
- Fleshwright versus Starwright relationship beyond the never lists
  (resolved as defined: Fleshwright is the Chorus maker name, Starwright
  is the Glasswright and Eclipse maker name).
- The live campaign_tables.json and data.js beyond the provided
  extracts. The chair verified the delivery files against current main,
  but the legs reviewed the 2856227f pack.
- Godot parity and saved results for the text changes (the PR checks
  own this).
- The full 720 admiral entries in voices.json and the full rival and
  situation pools beyond targeted greps. A full read may find more
  voice breaks.
