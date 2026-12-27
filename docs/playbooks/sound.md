# Playbook: sound

Issue 405. Written by the Board (Fable 5.2), Nov 11 2026, from Ryan's scope answers.

## 1. Target

- Ryan, Nov 10: "The sounds that I've heard from the game so far are bad".
- What is bad, in his picks: "Thin and weak", "Cheesy or arcade-like", "Harsh or annoying".
- What a battle should sound like: "Clean and tactical": restrained and clear, like Sins of a Solar Empire or EVE Online; a
  sound you can play to for hours.
- In the redo: weapons, hits and deaths; buttons and menus; ambience; music. Everything.

What that means for every sound:
- **Weight without harshness.** Body in the low and low-mid range, a soft top. Nothing shrill. Big events are deep, not loud.
- **Weapons dry, big moments with weight (reworded Nov 11, R187, R193).** Weapon shots stay short and dry, with little echo:
  space is quiet and the fleet is heard as if through your own ship's hull. Deaths, capital hits and shield breaks are not
  dry: they get tails, the sub-bass, a bed for the length of the picture, the mix ducking under the core flash, and a beat of
  near-silence after a capital dies; the lance and the torpedo get a short charge. The old line "Short and dry. Short tails,
  little echo" was built as no tails at all, so a ten second death had a one second sound (cinematic audit item 9,
  contrib/opus/reviews/cinematic_audit_top10.md). Ryan asked for the audit to cover "the sounds" too and said "Go, in my
  order" on its list (R187, R193 (4)).
- **The gun chooses the sound of its hit (audit item 8, built in issue 506, PR 514).** One gun sound per shot at its own fire
  time; the hit cue chosen by the weapon and by what it struck (contrib/opus/reviews/sound_routing_report.md).
- **No arcade.** No zaps, pews, rising whooshes or stock explosions. Mechanical and electrical sources: relays, capacitors,
  breech blocks, hull groans, pressure.
- **A ladder, like the pictures.** Las, macro, lance, torpedo, death: each plainly heavier than the last, matching
  docs/playbooks/deaths_and_hits.md beat for beat (the tell, the break, the wreck).
- **Variation.** Four takes is the starting count for anything heard often, never the same one twice in a row (RULEBOOK 8.4).
- **A quiet bed.** Ambience and music sit low under the fight; menus click softly; nothing competes with a torpedo.
- **Effects over the music, measured (issue 3118).** At default settings the battle effects sit about 3 to 6 LU over the
  music (integrated, effects only against music only, a 60 s bot battle). One constant holds that balance:
  `EFFECTS_LIFT_DB` in godot/audio/sfx.gd, on the Effects channel after the battle compressor; the weight ladder
  (weapon_mix.gd, trimmed by audio/test/weapon_loudness.js) only places cues against each other. Measure with
  tools/pc/mix_capture.bat (tools/audio/mix_loudness.js) before moving the lift or the music levels. The master Volume
  slider scales the music too (music_player.gd `set_master`).
- **Faction voices.** Each faction's guns and engines share a family of sound (iron and fire for the Crusade, clean
  electrical hum for the Hegemony, rattling junk for the Hullbreakers, glass and tone for the Glasswrights, a low held note
  for Eclipse, wet and breathing for the Chorus).
- **Use mastered sound files (RULEBOOK 8.5a).** Start with a licensed or free recording or an approved ElevenLabs generation.
  Master the takes, then wire them into the cue table. The map drone is a mastered file too. Do not generate cues in code.
- **Faction deaths (issue 1238).** Every death cue carries the dying ship's faction. A faction variant in
  godot/audio/cues.json marked `"replace": true` is that faction's whole sound, with no steel under it (a variant without
  it adds its layers to the base). Chorus deaths use wet and breath clips (puff, torpSac, gunGlob, grappleWet, hitWet);
  Glasswright deaths use glass and tone (shieldShatter, crackGlass, hitGlass, choirBell, starShimmer); the heavy-hit tail
  under a Chorus or Glasswright hit does the same. Built from clips already in the game; Ryan's ear decides whether they
  stay. Check: godot/audio/test/faction_death_check.gd (prints the cue timing trace) and audio_check.gd.

## 2. Wiring and recorded sounds

- Wiring rules (issue 1448, Neon player audit Nov 21; no new sounds): a screen gets its ui cues from one hook,
  `OrdersKit.watch_sound(root)` in godot/ui/theme/orders_kit.gd (campaign_ui.gd and career_screen.gd call it), never its own
  per-button code; a confirm that takes a reward, relic, perk or bought hull plays `ui_reward` instead of `ui_confirm`
  (campaign_ui.gd REWARD_ACTS); `ui_boss` plays when a boss or Nemesis fight is entered (campaign_host.gd); a battle ends on
  one sound, the music fanfare, with a fallback sting only when music cannot play (battle.gd `_end_sound`). Under 8.5a,
  replace any legacy fallback with a mastered file. The battle music hears hits this round (`shots`) and counts enemies
  within 3 true hex steps as close. Check: audio_check.gd, the 1448 lines.

- Gate 2 recorded sounds (issue 1752, Nov 24 2026): the 65 mastered keepers (`contrib/opus/sound/keepers_gate2.json`,
  `contrib/opus/tools/sound/master_keepers.py`) are wired by `contrib/opus/tools/sound/wire_gate2.py` from
  `contrib/opus/sound/wiring_gate2.json`. A weapon's own sound is a `"faction.weapon_id"` variant on the cue the battle
  plays for it (bare `weapon_id` for strike craft); `sfx.gd` `weapon_variant` picks it, and a weapon without one keeps the
  base cue. Cue variants name the faction by its stem (`ithar.lance`, `craft.corsair`), not its game id (R590): `sfx.gd`
  maps a unit's faction with `FactionIds.stem()` before it looks one up, so new cues keep the stem too. Levels match today's mix: a group's energy mean for guns and hits, the cue's own level for charges, shields,
  deaths and menus. Sounds still waiting on a new game hook are listed under `next_hooks` in the wiring file.
  Check: audio_check.gd (every wired variant sits on the cue its weapon really plays).

- Weapon bites on stone, glass and flesh (issue 4399, playtest 8 note_028; RULEBOOK 8.3): a hit on Eclipse, Glasswright or
  Chorus hull plays two cues. The material cue (`hit_obsidian`, `hit_glass`, `hit_wet`) leads at full level, and the gun's
  bite sits 6 dB under it (`sfx.gd` `BITE_BY_WEAPON`, `BITE_GAIN`).
  - Las, needle and lance bite with `hit_las`, plasma with `hit_plasma`, rail and gauss with `hit_rail`, ion with `hit_ion`.
    Shells, tracers, flak, craft guns and torpedoes have no bite: the material cues already sound like a heavy shell. Acid
    Thorns keep their own bite.
  - The base clips of those four cues are steel clangs, so a bite plays only when the cue has its own variant for that
    material (`deathless`, `ithar`, `chorus`). `impact_bite` returns nothing without one: a missing variant is quiet, never
    steel. Mark each variant `"replace": true`, or the steel plays under it. Metal hulls keep their one cue.
  - The material starts first, and the bite plays only when the material did. Its priority (`BITE_PRI`) is below every cue's:
    when the voices run out a bite gives its voice to any of them, and takes one only from another bite.
  - A new bite clip needs an ear or a spectrum check for steel. Trimming the front is not always enough: a plate's ring can
    last the whole clip and stand out more once the blow is gone. The recipes for today's clips are in
    `godot/audio/SFX_CREDITS.md`.
- Impact voices (issue 4747): one clip can speak for many ships, so the pitch it is asked for (the `rate` in `sfx.gd` `play`)
  tells them apart. No new clips.
  - **Metal fleets** (`METAL_RATE`): Sunward 0.94, Hullbreakers 0.99, Meridian 1.06 on the hull contact and the ricochet, also
    when a solid torpedo borrows `hit_heavy` or falls back on `hit`. Glass, stone and flesh have clips of their own and stay at
    1.0, and so does the Acid Thorn's own bite.
  - **Shield strain** (`strain_rate`): 0.95 with a full pool, 1.10 with an empty one, 1.0 when the pool is not known. It steps
    once per hit. It never slides, so it is not a rising whoosh (RULEBOOK 8.1).
  - **Shield break** (`BREAK_RATE`): small 1.06, cruiser 0.95, capital 0.87. **Ram** (`sfx.ram`, `RAM_RATE`): small 1.06, cruiser
    0.96, capital 0.86, at gain 0.8 for a scrape up to 1.0 when it costs half the hull. The class band is `hull_table.gd`
    `fx_band`, where a destroyer counts as small.
  - Strain, break and ram need the battle to pass the pool share, the class band and the hull cost. A caller that passes none
    gets the plain 1.0, and one that plays `evt_ram_impact` itself gets no band. `battle.gd` passes them for volleys, breaks
    and rams (issue 4765).
  - Every start also varies by its take and up to 7 percent at random, so a check compares the `rate` asked for, never the final
    pitch. Check: godot/audio/test/impact_voice_b7_check.gd.
- Mix dips (issues 4153 and 4747): a cue with a row in `sfx.gd` `CUE_DUCKS` makes room for itself, as [music dB, guns dB, hold
  seconds], scaled by its gain. A shield break dips the music 4 dB for 0.35 s and a full ram 6 dB for 0.5 s. Both leave the
  guns at 0 dB, so a break never hides fire: only the two warnings lean on the guns. Dips do not add up, the deepest one
  running wins, and a cue on a muted bus dips nothing. dd14_audio_lock_check.gd tests every row by itself.
- One long layer in a short sound (issue 4399): give that layer a `"span"` in seconds. It fades out over its last 0.08 s and
  the other layers keep their full length. `sfx.gd` and `weapon_loudness.js` both honour it. The Prism lance uses it to end
  its crystal chord with the 0.45 s beam. Use a cue's `duration` only to cut every layer together. After changing either
  one, or any gun or hit clip, rebuild the trims with `node godot/audio/test/weapon_loudness.js --write-mix`. That starts
  Godot, so point `APPDATA` at a scratch folder first.
- Checks: audio_check.gd (every gun against every material) and wave_hi_mix_check.gd (the Prism lance and its charge).

- Acid Thorns (issues 1877 and 2327, Nov 29 2026): wave T take 3 for all three beats. `chorus.tendril` fires on
  `gun_spine` at Bioplasma's level, bites on `hit_acid`, and plays `hit_thorn_crumble` 1.15 effect seconds after contact.

## 2b. ElevenLabs prompt traps (issue 3147, Neon ear review Dec 6 2026)

Words that made the sound-effect model (eleven_text_to_sound_v3) give the wrong sound. Leave them out of every prompt, and
check a new list against this before a paid run. Source: Neon's J1 ear reviews (ear_3147_sound_j1_1206.md on branch neon/issue-3147-ear, 9 of 23 rows failed; contrib/neon/reviews/ear_3147_sound_j1_r2.md, 2 of 11).
- **Vent, air or pressure wording makes hiss.** "Air pulse", "pressure escapes", "bleeds trapped pressure", "air release",
  "residual pressure", "narrow seam" gave 4 to 11 kHz aerosol or steam static. Describe the body instead: a low hollow hum,
  a damp groan or a settling rumble with its range in Hz, and say "no air, no hiss, no steam".
- **Small-impact words make crackle.** "Ticks", "snaps", "chips", "taps" (and "dry" next to them) gave brittle 3 to 9 kHz
  twig, cellophane or coin clicks. Ask for heavy muffled thuds or knocks with their range in Hz, and say "no clicks, no
  clinking".
- **"Exhale" or "breath" makes a human sigh.** The model voices a person breathing into a microphone (also Wave H's Eclipse
  vents). Use "settling groan" and add "no human voice".
- **"Energy shield", "falters", "stutter" make radio static.** Describe smooth low-mid hum pulses fading in volume, with
  "zero buzz, zero interference".
- **Steel plates, girders or iron on quiet debris make pipe clangs.** Even with "zero clinking", they gave ringing 1.1 to 3.1
  kHz pipe and wrench partials that a low-pass cannot remove (J1 r2 hit_heavy_debris). Ask for "structural thuds and dull
  rumbling debris, strictly under 450 Hz, no metal clang, no pipe ring, no bells".
- **"Magnetic hum" or "field power" make mains buzz.** They gave a flat 50 Hz transformer buzz with a hiss floor and no
  separate pulses (J1 r2 shield_sputter). Ask for short separate tonal pulses with clean gaps and add "no 50 Hz hum, no AC
  transformer buzz, no electrical drone".
- **Ryan's ear, J1 picks (Dec 7 2026).** "Bubbling pops" on acid came out cartoonish: acid in space is heard through the
  hull, a dark strain in the plate, no bubbles. Resonant pulses stepping down in pitch ("muffled", "magnetic") came out as a
  whale underwater: a shield sound reuses the shield family's words (soft rounded energy thud, clear harmonic ripple,
  steady pitch). A glass hum held at 500 Hz came out whistle-y: keep glass bodies low (80 to 250 Hz) and say "no singing tone".
- **Glass bodies come out as clinks or a single pure tone.** "Glass-tube hum" or "crystal resonator" gave a held 477 to 1022
  Hz whistle; plain glass words gave 6 kHz shard clinks (J1 r4 hulk_vent_ithar). For a crystal wreck ask for a broad
  textured low groan with "no single held note, no ringing tone, no clinking shards".
- Smaller ones: "lock" or "seats" adds a gun-bolt latch click (J1 lance charge); hollow or tapping wording on stone gives wood
  or door knocks (Wave H re-roll 4).
- What works: a named range in Hz for the body, "muffled", "warm dark top", and the closing line "No static, no crackle, no
  sputter, no shrill or harsh high end."

## 3. Seat

Muse researches and sources. Use the dated line in contrib/opus/LOOP.md "The seats" for new audio work,
wiring and listening pages. Match the owner and branch, and keep existing assignments. The Board writes the
ladder and judges with Ryan's picks. Ryan's ear decides.

## November 2026 planning history

See the live GitHub board for assignments. The first two jobs were a Muse sourcing and palette study (licences
and a palette per faction) and a Board listening page. Ryan would compare each current sound with two candidates
for the five ladder steps, a cruiser death, button, jump, map bed and battle bed.

The study is in contrib/muse/design/sound_sources_2026_11/synthesis.md. Routing (issue 506) and sound weight
(tails, sub-bass, death bed, ducking, lance and torpedo charge, issue 771) preceded the redo in Ryan's order
(R193 item 4). See docs/shots/sound_weight/LISTEN.md.
