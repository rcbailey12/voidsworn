# Sound and music waves: plan for the ElevenLabs credits (Dec 6 2026)

Plan only. Nothing here generates or wires anything. Read on main 27eb7e2d.

Ryan, Dec 6 2026 21:45 UTC: "we also have 46,601 elevenlabs credits left, so we should use those. i can likely get
another 131k credits pretty cheaply too, so we should find a way to add more effects, more sounds, more variety. first is
replacing any code-based, maybe more music variety, any areas where we have gap in effects, etc."

## 0. The answer

- **Sound effects are cheap; music is what costs.** Wave H was charged 8,232 credits for 743 seconds of sound
  (372 takes), about 11 credits a second, from the `charged` field in its receipts (relay `pc-out-sound2366waveh`,
  `attempt/out/manifest.jsonl`). The generator's dry run assumes 40 a second, so its estimates read about 3.6 times
  high. Music has no cost header; this plan uses ElevenLabs' 900 credits a minute and assumes stems cost as much
  again (the generator's own rule; unconfirmed).
- **Fits in today's 46.6k:** take every old and code-made sound out of play, a second longer battle track for the two
  factions whose loop is only 40 seconds, a new title theme and a between-battles track, four takes on every
  high-repeat weapon, hit, shield and explosion sound, and sounds for the 24 silent battle events plus terrain beds.
  About 39k planned plus a 10 percent re-roll reserve.
- **What 131k more adds:** a second battle track for every other faction and the boss, a second map loop per sector, a
  Nemesis finale track, short music stings for big battle moments, the UI sound set with the UI redesign, and room for
  a third battle track per faction. Admiral voice lines are an option for Ryan only (section 5).
- **Pick:** run J1 (old sounds out) first, then M1 (music), then J2 (variety). See section 4 for order and owners.

## 1. What is still old, code-made or missing (audit of cues.json, sfx.gd, music.json, stem_pairs.json)

Every one of the 32 faction weapons already fires a recorded ElevenLabs keeper, so the old weapon base cues (pack
clips plus synth takes) are dead fallbacks, not heard in battle.

**Still heard, old pack or code-made:**

| Where | Today | Fix |
|---|---|---|
| Chorus deaths: `boom_s`, `death_tail`, `death_powerdown`, `death_vent`, `death_crack`, `death_run`, `chunk_cool`, `hulk_vent` | 2010s pack mixes (`puff`, `hitWet`, `gunGlob`, `grappleWet`) | Wave I rows (staged in issue 2612, never run) |
| Glasswright deaths: `boom_s`, `boom_l`, `death_tail`, `death_powerdown`, `death_vent`, `death_run`, `chunk_cool`, `hulk_vent` | pack mixes (`shieldShatter`, `crackGlass`, `starShimmer`, `choirBell`) | Wave I rows |
| `board_grapple.chorus` | pack `grappleWet` plus 3 code-made synth takes | Wave I row |
| `hit_heavy` (all factions) | keeper plus old pack `debris` layer | Wave I row |
| `hit_heavy` on Eclipse | falls back to metal | add `hit_heavy.deathless` (Neon 2652 item 7) |
| `acid_sizzle`, `shield_sputter` (hard-coded in sfx.gd 82 to 92) | pack `lasSear`, `arc`, `patterShield` | add to J1 (Neon 2652 item 8) |
| `sting_win`, `sting_loss` (sound fallback when music is off) | pack plus synth | no credits: point them at issue 3115's new stings |
| Title screen music `title_war` | old free-library track | M1 |
| Faction desk preview (`faction_preview_id`) | old library `fac_*` tracks | no credits: play the faction's stem pair (Neon 2652 item 5) |
| Victory, boss victory, defeat stings | old fanfares | issue 3115 owns it (PR 3117 staged, about 1,800 credits) |

**Too few takes (the same sound every time):** 176 of the 177 ElevenLabs sets in play have 1 to 3 takes (115 have one). Keepers needed to
bring each to 4: weapons and charges 87 (40 sets), hits 47 (20), shields 22 (8), explosions 33 (13), deaths and wrecks
117 (41), movement, damage and events 100 (34, includes engine loops and beds), UI 55 (21). The game already rotates
takes in a set, so new takes need wiring only, no new code.

**Music variety:** one battle pair (calm and full) per faction plus one boss pair. Sunward and Directorate loop every
40 seconds, so a 10 minute fight hears the same loop 15 times. One map loop per sector. Shipyard, career and debrief
reuse the map loop.

**Silent events** (Wave I `next_hooks`, still silent on main): 21 battle events, 11 general and 10 abilities. Section
down gets one cue per hull material, so J4 has 24 new cue routes. Blink, phase and wing launch already have routes;
system loss reuses the existing `dmg_*` cues; asteroid scrape is 3125's. **No terrain bed** for ion storm (shares the
nebula bed), debris, asteroid fields, stations or wrecks; the storm bed is counted only in the bed rows.

| Event | New cue | Routes |
|---|---|---|
| risen (Eclipse reassembles) | `evt_risen` | 1 |
| burning | `evt_fire_start` | 1 |
| tick.fire | `evt_fire_tick` | 1 |
| tick.acid | `evt_acid_tick` | 1 |
| tick.tidal | `evt_tidal_tick` | 1 |
| tick.storm | `evt_ion_storm_tick` | 1 |
| pulled | `evt_gravity_pull` | 1 |
| section_down | `dmg_section_down` metal, glass, bio, obsidian | 4 |
| stance | `evt_wing_stance` | 1 |
| activation | `ui_ship_activation` | 1 |
| fled | `evt_ship_fled` | 1 |
| ability.evasive, reload, focus, surge, nova, ionpulse, overburn, frenzy, regrow, reclaim | `ab_evasive`, `ab_reload`, `ab_focus`, `ab_surge`, `ab_nova_charge`, `ab_ionpulse`, `ab_overburn`, `ab_frenzy`, `ab_regrow`, `ab_reclaim` | 10 |
| **Total** | | **24** |

**Owned elsewhere, not in these waves:** 3118 mix loudness (lands first), 3125 shield break for every faction plus
asteroid scrape plus Hullbreaker vent, 3115 music stings, 3137 UI redesign (UI sounds wait for it; never electronic).

## 2. The waves for today's 46,601 credits

Costs: sound at 12 credits a second (measured 11, plus margin); music at 15 a second, 30 with stems. "Est" is what
the generator's dry run will print (40 a second) and is the list's hard stop, not the spend. Two candidates per keeper
needed, so Neon and Ryan can reject.

| Wave | What | Takes | Credits (plan) | Dry-run est | Who picks |
|---|---|---|---|---|---|
| **J1 Old sounds out** | Wave I's 21 death and leftover rows (drop its two sting rows: 3115 covers them), plus `acid_sizzle`, `shield_sputter`, `hit_heavy.deathless`, 4 takes each. Apply Neon's preflight: Eclipse rows lose stone wording, no-static rule and soft top on every prompt | about 96 | **1,800** | 6,000 | Ryan (new Chorus and Glasswright character), after Neon |
| **M1 Music, first** | New title theme (2 takes, 120 s, no stems); second battle pair for Sunward and Directorate (2 takes each, 100 s, stems); between-battles loop for shipyard, career, debrief (2 takes, 90 s) | 8 | **18,300** | same | Ryan, after Neon |
| **J2 Variety: combat** | Weapons, charges, hits, shields, explosions to 4 takes (189 keepers, 2 candidates each) | about 380 | **6,900** | 23,000 | Neon picks to match the approved keeper; Ryan hears one before/after reel |
| **J4 Gaps** | The 24 event routes in section 1's table at 4 takes (1.5 s; 96 takes); 6 terrain beds at 3 takes (20 s loops): ion storm, debris, asteroid field, station hum, wreck field, a second battle ambience | about 115 | **6,000** | 20,000 | Ryan, after Neon |
| **J3 Variety: deaths and movement** | Death chain and wrecks to 3 takes (74 keepers); `puff`, `launch`, `phase`, `charge`, `cough`, `dmg_*`, warp-in, ram, torpedo intercept, hull alarm, brace, grapple, adapt to 4 | about 250 | **6,200** | 20,000 | Neon picks; Ryan reel |
| Reserve | Re-rolls for rows that fail Neon or Ryan | | **4,000** | | |
| **Total** | | | **43,200 of 46,601** | | |

If stems cost more than assumed, M1 drops the between-battles loop first (2,700).

**Zero-credit code items ride with the wiring jobs:** sting fallback to 3115's picks, faction desk plays the stem pair,
strip the dead synth arrays from the weapon cues and the 30 unused clip sets loaded each battle (Neon 2652 section 4).

## 3. What 131k more would add

| Wave | What | Credits (plan) |
|---|---|---|
| M2 | Second battle pair for Hullbreakers, Eclipse, Chorus, Glasswrights and the boss (2 takes each, 100 s, stems) | 30,000 |
| M3 | Second map loop per sector (3 x 2 takes, 75 s); Nemesis finale pair (2 takes, 120 s, stems); 5 short music stings for big moments (boss arrives, flagship lost, reinforcements, Nemesis reveal, sector cleared; 3 takes, 12 s) | 16,700 |
| J5 | UI sound set built with the 3137 redesign (about 30 cues, 4 takes; mechanical and physical, never electronic) | 2,300 |
| M4 | Third battle pair per faction, or a "losing badly" layer per faction above full | 36,000 |
| V1 (option, Ryan's call) | Admiral voice lines: 24 admirals, about 15 battle lines each, ElevenLabs voices (about 1 credit a character; unconfirmed) | about 25,000 |
| Reserve | Re-rolls | 21,000 |
| **Total** | | **about 131,000** |

## 4. Order and owners

1. **J1 staging** (Opus worker, one run): revise `contrib/opus/sound/elevenlabs_wavei.json` and `wiring_wavei.json` as
   in J1 above; dry run only. Then the Board runs it on the PC under R457 (paid start from Ryan's words in the Board
   thread), Neon ear review, listening page, Ryan picks.
2. **M1 staging** (Opus worker): music list in the 2485 style (full texture from bar 1, loud unpitched kit so a drums
   stem splits out, no synths, four 8-bar sections that change). Loop from the first note to the final downbeat on
   matching bars; trim the lead silence.
3. **J2, J4, J3 staging** can be one worker run each. Top-up prompts reuse the approved keeper's own prompt and add
   "a different take of the same sound" wording, so new takes match what Ryan already passed.
4. **Wiring** waits for 3118 (mix) and 3125 to merge: both edit `sfx.gd` and `cues.json`. Generation and picking do not
   wait; listening pages are mastered to the same level as today's keepers.

Rules every prompt keeps (lessons from Waves F to H and 2485): no static, no shrill highs (8 kHz soft top in mastering),
dry and close, no reverb tails on one-shots, trim leading silence, loops cut where the bars after the jump match the
bars after the start, never loop a final chord into the opening. Neon hears every wave before Ryan does.

## 5. What needs Ryan

- **His ear:** every music pick (M1 to M4), the J1 Chorus and Glasswright death sounds (new character), the J4 new
  events and beds. For J2 and J3 top-ups the plan proposes Neon picks against the approved keeper and Ryan hears only
  one before/after reel; his call.
- **His words in the Board thread** to start each paid run (R457 standing OK; the PC starts from his own message).
- **Voice lines (V1)** are a new workstream and need his yes before anyone stages them.
