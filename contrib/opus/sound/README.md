# ElevenLabs sound candidates (issues 1572 and 1585)

Ryan, Nov 22 2026: ElevenLabs Creator, monthly ($11 first month, then $22), for sound redo candidates. Ryan, 04:10 UTC
(issue 1585, Neon's pre-flight on PR 1577): hold the blind Batch 1, run a small Gate 1 pilot first, pick by ear, then
Gate 2 production and Gate 3 stems. Nothing is wired into godot/ until Ryan picks.

The prompts follow sections 2 to 8 of the [sound plan](../plans/cohesive_audio_v2.md), including the section 2 banned-word list.

## The three gates

- **Gate 1, calibration pilot** (`elevenlabs_pilot.json`, about 2,840 credits, under 3% of 121,000): one take each of
  12 benchmark cues (a 45 s battle music preview, a 30 s reward preview, 10 sound effects) plus 2 v2 A/B takes, plus 13
  atomic combat and death beats added Nov 22 (R412: broadside thump, gauss charge, crack and exit rip, Glasswright
  crystal shatter, Chorus acid sizzle and tendril lash; R409: Navy blackout thump, Hullbreaker tether snap, Glasswright
  fracture crackle, jammed-turret spark, blowout hiss, ion crawl static). No stems. Menu clicks are not made here: they come from free Sonniss or CC0 switches. Output goes to a listening page
  (today vs free vs ElevenLabs, built by `../tools/sound/listen_page.js`).
- **Gate 2, production** (after Ryan's picks): full-length versions of the music he approves, 2 takes of each winning
  sound. The game's layering, pitch jitter and round robin (godot/audio/sfx.gd) turn 2 takes into many variations.
- **Gate 3, stems**: split into stems only the 1 or 2 battle songs Ryan picks, for one-song adaptive battle music. The
  generator refuses stems in any list not marked `"gate": 3`.

## Tools

- `../tools/sound/elevenlabs_gen.js`: makes the files. Live calls go only to api.elevenlabs.io (no redirects). Every
  output is its own resumable step with its own manifest row; PASS needs all of them. Defaults: `eleven_text_to_sound_v3`
  and `music_v2` with `output_format=auto` (models page, Nov 22 2026: `eleven_text_to_sound_v2` is removed Mar 1 2027,
  `music_v1` Jan 31 2027; an item's `model` keeps v2 for an A/B). Estimates: 40 credits a second for a sound effect
  with a set duration, 900 a minute of music, stems at the song's own cost (unpublished). The `character-cost` response
  header is logged in `manifest.jsonl` on every call and counted. The key's credit cap at elevenlabs.io is the real
  ceiling; `--max-credits` is a second stop read from the account balance. A paid call is never retried after a 5xx or
  a lost answer. Every paid call writes a pending line to `receipts.jsonl` first (no call is sent if that write
  fails), then accepted, then the file, the manifest row and done (Artoo on PR 1590). A take that is not on disk with its
  manifest row is paid for again only if it has no receipt or the vendor refused it (not_charged); otherwise a rerun prints
  RECONCILE. After checking the account history, delete that take's receipt lines to allow one new try.
  A live run holds `run.lock` in its output folder for its whole run, so a second run on the same folder stops with
  LOCKED and sends nothing; a lock left by a crash is deleted by hand once no run is going. Offline check: `node elevenlabs_gen_selftest.js`. A sound-effect prompt over 450 characters fails the whole list, dry runs included (ElevenLabs refuses it with HTTP 400 text_too_long; Wave A2, Nov 23 2026).
- `generation_mode` ("loop", "ambience", "track") was asked for in issue 1585 but is not in the ElevenLabs API reference
  for POST /v1/music read on Nov 22 2026, so the generator sends it only when an item sets it, and the pilot does not.
- Death sounds are atomic beat layers for godot/audio/death_audio.gd (powerdown, bed, vent, crack, boom at the split,
  bass drop at +0.28 s, tail at +0.35 s, wreck at +0.7 s, quiet at +0.9 s): a crack or a burst has no boom in it, and
  no multi-stage death story goes into one cue. Pilot crack takes are 1.0 s so they can be trimmed to the 0.4 s cue.
- Key: `tools/pc/elevenlabs_api_key.bat` (on the PC: ELEVENLABS_API_KEY.bat). Hidden PowerShell prompt; the same
  process saves `VOIDSWORN_ELEVENLABS_API_KEY` as a Windows user setting. The key is never shown, never on a command
  line, never in a file. `/selftest` checks the save path with a dummy value under a separate name and removes it.
  Make the key with only Sound Effects and Music allowed and a credit cap.
- The cloud cannot reach elevenlabs.io: this runs on the PC through the Board's queue.

## Licence and repo rules

- Paid plan only. Never use Free-plan outputs (personal use only, attribution required).
- Music Terms (last updated Oct 9 2026): paid self-serve plans allow commercial use in an Indie Game: under $500,000
  revenue for the game since release and under $1,000,000 a year for the studio. If the game stops qualifying, there are
  60 days to move to a plan that covers Studio Games; copies already distributed keep their music. No attribution on
  paid plans. Output stays under the plan it was made on after a downgrade or cancel. Sound effects: paid plans are
  marked Commercial on the pricing page.
- Never feed Sonniss GDC audio into ElevenLabs or any AI (Sonniss licence v2.0, "NO AI TRAINING OR USAGE").
- Raw masters, MP3s and stem zips stay out of git. When a pick is wired in: level loudness, roll off harsh highs once,
  export Ogg (mono for positional battle sounds, stereo for music, beds and menus), and record the plan, date and these
  terms in godot/audio/SFX_CREDITS.md or godot/music/CREDITS.md and docs/playbooks/sound.md.
- The playbook line "Free tools and free sources only" (docs/playbooks/sound.md) predates Ryan's Nov 22 buy; the Board
  updates it with the first wired pick.

## Gate 3 listening and staged waves (issue 2039)

- Ryan can open [Sound Gate 3](listen_gate3/index.html) with `listen_gate3/LISTEN.bat`. The clips that play in game
  are on the page, with the three Wave F3 picks and the full Chorus and Glasswright loops first. The sound effect previews
  use the cue levels without battle bus effects or distance.
- Gate 3 wired 78 keeper IDs and banked two more while their battle hooks were on hold. Wave H C3 brings shield
  raise online. Asteroid scrape stays banked because the movement path clears the rock rather than contacting it.
- `keepers_gate3.json` records the source take, channel and mastering edits. `wiring_gate3.json` records the runtime
  cue and the original keeper for variety additions. Rebuild from clean pre-Gate-3 cue tables with `master_keepers.py`
  and `wire_gate3.py`. The latter also renders shipped cues for the listening page.
- The shipped F3 picks are `death_metal_crack_f3` t1, `ship_thruster_puff_f3` t1 and
  `wep_eclipse_gsentry_more_f3` t1. `mus_chorus_loop_a_test2` t1 is the Chorus battle pair. Its calm mix is all stems
  except drums, and its intense mix is the full song. `wire_gate3.py --chorus-music` adds both listening previews.
- `glasswright_combo2` is the Glasswright battle pair (issue 2187). Ryan called it "perfect" on Nov 25, 2026 at
  20:00 UTC. Source: `rcbailey12/voidsworn-relay`, `pc-out-m2combo2` at `85f97ef81729e9d3ee50dae1ebaf70c448bebab3`,
  `m2combo2_stage/out_m2combo2/` (calm and full MP3s plus `combo2_check.txt`). It joins test5 bars 1 to 20 to
  test6 bars 1 to 24 with a two-bar crossfade. Both mixes loop from zero on the same 42-bar grid at 88 BPM
  (5,498,182 samples at 48 kHz, 114.545 s). The Glasswright row plays both complete mixes. Non-boss battles use
  the same calm-to-full switch as the Chorus, while the old Glasswright bed stays for boss fights and faction previews.

### Standalone Glasswright tests (before the keeper)

- `M2_test5` stages only `mus_ithar_loop_a_test5`, a re-roll of test4 with its own receipt. Every take since test2 asked
  for a steady timpani pulse from bar 1, and because timpani are tuned drums that pulse is two pitches repeated for the
  whole loop and it lands outside the drums stem, which left test4's calm mix only 0.7 dB under the full mix. Test5
  removes timpani and tuned drums, gives every section its own unpitched groove, and bans ostinato, drone, pedal tone and
  a repeated two-note figure. Use the wave's ID with the generator's `--only` flag. No paid request without Ryan's go.
- Review gate: the core tone changes colour, register or harmony in every section. Compare test4 with test5 on the
  listening page once the Board has the new take. Listen in both mixes for a held tone or a repeated two-note figure,
  and check that the calm mix still carries the whole melody without drums. Check that there is no timpani or tuned
  drum in the full mix and that the calm mix is 1 to 12 dB under the full mix.
- Run `stem_loop_check.py` with the planned BPM and bar count. The source MP3 may be 50 ms short or 120 ms long,
  but the mastered loop uses the exact bar grid and the 25 ms click guard. Listen across the wrap and compare calm and
  full at the switch points. Review the Glasswrights test5 by ear before starting the rest of M2. The remaining M2 rows are unchanged.

## Wave H (issue 2366)

- [Live wiring](wiring_waveh_live.json) records the source take, relay commit and input SHA-256 for each of
  the 91 recordings from [Dec 1](waveh_picks_ryan_1201.json), [Dec 2](waveh_picks_ryan_1202.json) and the fourth re-roll.
  Top-ups rotate with the selected original. Appends keep earlier takes, except the selected Glasswright
  Pulsar redo replaces its brighter take on the live route. Unpicked routes keep their old sound. Most replacement
  routes have fewer than four approved files. No unpicked files were used to reach four.
- Masters use Gate 3's 44.1 kHz Vorbis and onset, high-pass, level and peak handling. Redos and top-ups use the
  8 kHz low-pass. The metal glance t4 is pitched down three semitones and low-passed at 4 kHz. The two recorded
  base shield-break takes play at 0.79x to preserve the tail without the old delayed layers. The prismatic break is unchanged.
- The battle bed wraps in stereo. The death bed and the six ship and six craft drives wrap in mono. Each wrap uses a
  120 ms overlap, with no fade to silence. Battle bed t4 keeps its stereo wrap and level. Inverting the right channel
  in mastering reduced the mono fold loss from 3.60 to 2.49 dB and the worst 250 ms dip below 65 Hz from 6.83 to 5.38 dB.
  The bridge layer is unchanged. The three alien body clips are indexed
  under the original attacks, and the shared weight table and measured trims account for the selected body material.
  Chorus and Glasswright bodies use 90 Hz and 115 Hz high-pass filters to bring out harmonics audible at half speed.
- The Godot Gate 3 check covers the live route and indexed take for each row, the battle bed's start and stop, all
  faction engine loops, and the body clips on fire, hull contacts and shields. The weapon weight and loudness checks
  cover the live weapon table and the rebuilt trims.

- [Generation plan](elevenlabs_waveh.json) and [wiring plan](wiring_waveh.json) cover 93 rows, four candidates each.
  No new audio ships before Neon ear-reviews it and Ryan picks from the listening page.
- `tools/pc/sound_waveh.bat` defaults to a dry run. Expect 372 takes and an estimate of 29,728 credits. The launcher
  reads the matching hard stop from `max_credits`. The `--max-credits` cap is a per-run stop, not a total across resumed
  runs. No paid run is part of this staging job.
- The original plan uses the Gate 3 `wire_rows` and `page` helpers on a scratch copy with the current cue and clip
  tables, passing the Wave H rows instead of the Wave F file hardcoded by the Gate 3 command. Aim for four takes
  using only approved files. Append rows keep the indexed keeper and match
  its level. If a replacement comes up short, re-roll the missing takes. Variant rows replace only that branch. The
  six named charge variants use the existing lead and duration. Audition the ready beat inside those windows before
  picking. Other charge routes stay as they are.
- `remove_layers_after_append` is applied after the Gate 3 helper. Once a second recorded
  `shd_break_energy` take is approved and indexed, remove `shieldShimmer` and `debris` only from base `shield_break` and
  audition without them. Keep its prismatic variant. Listen across the `death_bed` loop seam and keep the live cue's duration.
- The `runtime_wiring` rows give the hooks and checks for the keeper pass. Route battle `ambient_start` through the
  indexed `ambient_bed` cue and remove the direct synth load, preserving the separate bridge layer. The Gate 3 helper
  uses a terrain-bed gain. Override it for this cue by matching the old rumble at 0.0411 playback gain, and compare it
  directly on the listening page. Use the full mastered stereo wrap, without the synth file's old loop padding.
- Master the 12 engine routes in mono and check their wraps. Use bare faction variants for ships and `craft.<faction>`
  for squadrons, selected by the battle view's `squadron` flag. They share the engine budget and stop logic. Turns and
  jets-only moves keep the puff. The three weapon body preview cues are scratch only. Index the assets and select them
  under the original attacks as the shared weight row describes, then rebuild the measured take gains.
- A landed armor glance uses the struck faction's `hit_glance` variant. Unlisted factions use the metallic base.
- C3 shield recovery is already wired in the base. The audio check exercises the actual batch hook at the one-point
  threshold and checks that a second batch cannot retrigger it. `evt_asteroid_scrape` stays banked. The movement
  solver raises the hull to clear a rock, and neither battle playback nor FX exposes an asteroid contact event.

## Wave H re-roll (issue 2611, staged only)

- The [generation plan](elevenlabs_waveh_reroll.json) stages four takes each for Neon's 17 failed rows and the
  10 added by [Ryan's Dec 1 picks](waveh_picks_ryan_1201.json). Rocket charge and Glasswright ship drive move from
  top-ups to full redos. The four remaining top-ups get three takes each. The full batch is 120 takes, estimated
  at 10,052 credits, with the same hard stop in `max_credits`. No paid calls in this job.
- From the repo root, dry-run the re-roll list just like `sound_waveh.bat --dry`. The existing launcher still
  points at the first Wave H batch.

  ```powershell
  $wavehMax = node -p "require('./contrib/opus/sound/elevenlabs_waveh_reroll.json').max_credits"
  node contrib/opus/tools/sound/elevenlabs_gen.js --list contrib/opus/sound/elevenlabs_waveh_reroll.json --out "$env:TEMP\elevenlabs_waveh_reroll_dry" --max-credits $wavehMax --dry
  ```

- If Ryan's picks narrow the batch, pass `--only id,id` with the staged IDs to estimate the smaller run. To trim
  the saved plan, remove each omitted ID from `items`, `waves` and the matching [wiring plan](wiring_waveh_reroll.json),
  then update the credit stop. New IDs keep the batch's files and receipts distinct from the first Wave H batch.
- In the keeper pass, `reroll_of` and `topup_of` point to the original Wave H row. Pool approved top-ups with Ryan's
  approved original takes on the same route. The suggested `waveh_pool` is not an approval. Keep the existing
  indexed sets on append rows and keep at least four playable takes per route. Check loop seams and charge
  timing against the live cues before wiring.
- Every prompt rules out static, crackle, sputter and shrill or harsh highs. The staged wiring plan calls for an
  8 kHz low-pass at 12 dB per octave before audition. Reject takes that still sound harsh or noisy after the cut.
  Compare the filtered Glasswright pulsar takes with `wep_ithar_pulsar_0.ogg` so their prism brightness matches in rotation.
- No shield row is in the generation batch. For later wiring, reuse Chorus shield take 1 for Sunward and take 4
  for Glasswright. Chorus and Eclipse have no shields, so neither gets a shield hit route.
- The three alien bodies stay scratch-only until the keeper pass. Check that their main body is within 90 to
  280 Hz at 1x and still audible at 0.5x. Update the staged body-set mapping to the approved sets and keep the
  original attack and body windows. No runtime files change here.

### Wave H third re-roll (staged only)

- The [third generation plan](elevenlabs_waveh_reroll3.json) follows [Neon's ear review](https://github.com/rcbailey12/voidsworn/blob/da86cd05/contrib/neon/reviews/waveh_redo_picks_1202.md).
  It has seven four-take redos and one three-take Hullbreaker hulk vent top-up, for 31 takes. Every prompt rules out
  static and shrill highs. The [wiring plan](wiring_waveh_reroll.json) keeps the same routes and the 8 kHz low-pass for audition.
- The Glasswright pulsar is not in this batch. Do not append its redo takes to the bright live keeper. Ryan
  chooses whether to swap or keep the live sound on the listening page first. No audio generation or game wiring
  is part of this job.
- The dry run estimates 1,136 credits at the tool's published rate. That is also the list's credit cap.

  ```powershell
  $wavehMax = node -p "require('./contrib/opus/sound/elevenlabs_waveh_reroll3.json').max_credits"
  node contrib/opus/tools/sound/elevenlabs_gen.js --list contrib/opus/sound/elevenlabs_waveh_reroll3.json --out "$env:TEMP\elevenlabs_waveh_reroll3_dry" --max-credits $wavehMax --dry
  ```

### Wave H fourth re-roll

- [Generation](elevenlabs_waveh_reroll4.json) and [wiring](wiring_waveh_reroll4.json) staged four candidates each.
  Ryan picked `chunk_cool_eclipse_waveh_reroll4_t4` and `death_powerdown_hullbreaker_waveh_reroll4_t3`
  on Dec 2 at 17:59 UTC. Both now replace the base fallbacks for their factions. Their game windows are unchanged
  at 1.5 and 0.6 seconds respectively. The two mono masters use the Gate 3 path and the re-roll's 8 kHz low-pass.
- Dry run from the repo root. Expect eight takes at 400 credits, with no requests sent.

  ```powershell
  node contrib/opus/tools/sound/elevenlabs_gen.js --list contrib/opus/sound/elevenlabs_waveh_reroll4.json --out "$env:TEMP\elevenlabs_waveh_reroll4_dry" --max-credits 400 --dry
  ```

## Wave I (issue 2612, staged only)

- [Generation plan](elevenlabs_wavei.json) and [wiring plan](wiring_wavei.json) cover 23 routes at four candidates
  each. Sixteen are bio or glass death and explosion variants. The other seven are the Chorus grapple overlay,
  heavy-hit base debris, Eclipse Null Lance charge and wreck, both outcome stings, and the alternate engine fallback.
  The routes and their old layers were checked against main `c1070ec6e` using Neon's issue 2606 review.
  `boom_l.chorus` and `death_crack.ithar` already have recorded variants and stay as they are.
- The Board can preview the batch with the command below. Expect 92 takes and an estimate of 5,744 credits.
  This is a dry run and sends nothing. No paid calls or game wiring are part of this job.

  ```powershell
  node contrib/opus/tools/sound/elevenlabs_gen.js --list contrib/opus/sound/elevenlabs_wavei.json --out "$env:TEMP/elevenlabs_wavei_dry" --max-credits 5744 --dry
  ```

- After Neon reviews and Ryan picks, master and compare against the current playback. Use Wave H's scratch-copy
  process for whole-route replacements and retain their timing. Handle the two partial replacements separately.
  The Chorus grapple keeps its recorded base underneath the new overlay. The heavy hit keeps its primary impact
  and only swaps the delayed debris layer, then gets its base take gains measured again.
- The Null Lance still charges once before its first shot, and the stings still play only when the battle-end
  music cannot. The engine fallback stays a mono loop and does not replace a named Wave H ship or craft drive.
- `next_hooks` records proposed cues for silent or generic battle events, including resurrection, fire and damage
  ticks, gravity pulls, section loss and abilities. It adds no generation or wiring rows. Wave H rerolls, shadowed
  weapon bases, and material-only gaps beyond the requested Eclipse wreck are outside this batch.

## Battle and map music (issue 2485, wired Dec 1 2026)

- [Generation plan](elevenlabs_music_2485.json): matched calm-to-full pairs for the Directorate, Hullbreakers, Eclipse and
  boss fights (wave B, stems on, 32 bars) and three map loops, one per sector (wave M, no stems). Two takes each, 22
  files, an estimate of 25,874 credits (`max_credits` 26,374). Music has no cost header, so the estimate is the count.
- Prompts reuse what worked for the Chorus and Glasswright keepers: full texture from bar 1 beat 1, a loud unpitched
  kit so the stem service returns a drums stem (test6 came back with none and its calm mix was only 0.4 dB under),
  no timpani or tuned drums, no ostinato, drone or pedal, four 8-bar sections that change, and no synths.
- Run: `music_2485.bat` (dry by default), then `music_2485.bat --live <folder> B` and `--live <folder> M` under R457.
  Relay the folder. Check each battle take with `stem_loop_check.py <take.mp3> <take_stems.zip> --bpm <bpm> --bars 32`;
  a take with no drums stem or a calm mix outside 1 to 12 dB under full is a re-roll, not a pick.
- Ryan picks one take per pair from a listening page. Mastering and wiring then add the picks to
  `godot/music/stem_pairs.json` (`pairs` hegemony, corsair, deathless, boss; `map_loops` 1 to 3) and CREDITS.md, at the
  levels PR 2489 sets. The player already reads both keys (issue 2485).
- Ryan's picks (Dec 1 2026 01:18 UTC): Directorate t1, Hullbreakers t1, Eclipse t2, boss t2, map 1 t1, map 2 t2,
  map 3 t1. Lessons from mastering them: every take had a drums stem, but takes open with up to 1.9 s of silence and
  end on a final chord one to three bars before the requested length, then fade. Loop from the first note to the final
  downbeat, not on the requested bar grid from zero. Listening page: https://claude.ai/artifact/GRfmHrGXjGq4qZ2XCCkBpz.

## Victory, boss victory and defeat stings (issue 3115)

- `elevenlabs_stings_3115.json`: four takes each of victory (10 s raw), boss victory (12 s raw) and defeat (8 s raw), about
  1,800 credits, orchestral in D like the 2485 boss and map music. `stings_3115.bat --live <folder>` runs it on the PC
  (R457); relay the mp3s to voidsworn-relay `pc-out-stings3115`.
- `../tools/sound/sting_master.py <relay folder> <out>`: cuts the lead silence, keeps the final chord's natural ring to
  45 dB down (no fade cut), levels to -16 LUFS and true peak under -1 dBFS, writes game Oggs, page MP3s and `report.json`
  with flags against the issue's target lengths. `--end <take>=<s>` cuts a take that runs on past its final chord.
- `../tools/sound/sting_page.py <out> <page>`: the listening page (today's fanfares dashed, new takes, pick chips; up to two
  victory picks because the game plays one victory slot at random). Wire only Ryan's picks into `godot/music/tracks/`,
  `music.json` `stings` and `CREDITS.md` (ElevenLabs paid plan terms, as in the 2485 rows).
- Run 1 mastered (relay `pc-out-stings3115` 84cfab1a): `stings_3115_r1_report.json`; game Oggs and page in project files
  `board/stings_3115/`; listening page https://claude.ai/artifact/UrNJME9gZxHKtgThZEoFi3. Every take runs 1 to 2 s past its
  target length because the music plays loud to the final chord (about 9 s victory, 10 s boss, 5 s defeat); none were cut.
  Defeat takes 2 to 4 sit at -18 to -20 LUFS: they are peak bound (sharp first hit), so they stay under -16.
- Run 1 remaster (Neon ear review, `contrib/neon/reviews/ear_3115_stings_1206.md` on neon/issue-3115-ear): `sting_master.py`
  now cuts rumble under 32 Hz on every take and, when one short peak holds the level down, lets a gentle limiter (ceiling
  -1.2 dBFS, at most 6 dB) take it. Victory and boss takes never reach the limiter and keep their level within 0.1 LU;
  defeat t2 goes from -18.7 to -16.1 LUFS (its horn body after 1 s from -24.4 to -20.6). Cloud result:
  `stings_3115_r2_report.json`, page mp3s in project files `board/stings_3115/r2/`. The PC remaster is
  `stings_3115_remaster.bat <raw folder>` (no credits; writes only under voidsworn_test, default `stings_3115_r2`).
- Length is still Ryan's call: victory takes run 9.8 to 10.5 s (target 4 to 8), boss 10.6 to 11.2 s (target 10), defeat
  6.95 to 8.05 s (target 6), because each plays loud to its final chord. Natural ends are kept, never cut mid chord.

## Sound J1: old sounds out (issue 3147, staged Dec 6 2026)

- `elevenlabs_wavei.json` is now J1: Wave I's rows with Neon's 2652 preflight (no stone wording on Eclipse rows, the
  no-static and soft-top line on every prompt) plus `acid_sizzle`, `shield_sputter` and `hit_heavy.deathless`. The two
  sting rows moved to issue 3115; `engine_pack` was dropped because every faction and craft engine already plays a keeper.
  23 rows, 4 takes each, 92 takes, 120.8 s. Dry run estimate 4,832 credits; real cost about 1,350 at the measured 11 a second.
- `sound_j1.bat` runs the dry run by default; `sound_j1.bat --live <folder>` is the paid run, started by the Board only on
  Ryan's own words in the Board thread. `wiring_wavei.json` holds the J1 wiring, which waits for 3118 and 3125 to merge.
- Run 2 re-roll (Dec 7 2026): Neon passed 14 rows and failed 9 (`ear_3147_sound_j1_1206.md` on
  neon/issue-3147-ear). `elevenlabs_j1_reroll.json` stages those 9 rows (ids end `_j1r2`, `reroll_of` names the
  `wiring_wavei.json` route), 4 takes each, plus 3-take top-ups for the two PASS rows with one keeper (death_vent_chorus,
  lance_charge nlance): 42 takes, 49.3 s, with the trap-free prompts (docs/playbooks/sound.md 2b). Dry run estimate 1,972
  credits; real about 545 at 11 a second. `sound_j1_reroll.bat` dry runs by default; `--live <folder>` is the
  paid run (standing OK, R457). The 14 passed rows keep their run 1 takes.
- Run 3 re-roll (Dec 7 2026): Neon's r2 ear (`contrib/neon/reviews/ear_3147_sound_j1_r2.md`, PR 3191) passed 9 of 11.
  `elevenlabs_j1_reroll3.json` re-rolls the other 2 with Neon's prompts: `hit_heavy_debris` 3 takes beside keeper
  `hit_heavy_debris_j1r2_t2`, `shield_sputter` 4 takes. 7 takes, 4.8 s; dry run estimate 192 credits, real about 55.
  `sound_j1_reroll3.bat --live <folder>` is the paid run (standing OK, R457).
- Run 3 wiring (Dec 7 2026, Ryan's picks on voidsworn-relay-2 pc-out-3147picks 1a2e8f05): `keepers_j1.json` masters 25
  picked takes (40 Hz high-pass, 8 kHz soft top, 3 kHz on the Null Lance charge); `wire_j1.py` wires 19 routes and 23
  clips, each level-matched to the layers it replaces (old layers at their own rate). New branches: `lance_charge`
  `deathless.nlance`, `wreck.deathless` (all four takes), `hit_heavy.deathless` (take gains rebuilt by
  `weapon_loudness.js --write-mix`). `hit_heavy_debris_j1` is mastered but held: its 0.8 s takes end the heavy hit at 1.13 s,
  under the 2.4 s capital-hit tail in `sound_weight_check.gd`; the old debris stays live until the Board settles it.
  hulk_vent_ithar, acid_sizzle and shield_sputter keep today's sound; `elevenlabs_j1_reroll4.json` re-rolls them with
  Ryan's notes, plus `hit_heavy_debris_j1r4` (the r3 prompt Ryan liked, at 2 s, so the heavy hit keeps its 2.4 s tail;
  r3 t3 + t2 stay mastered as the fallback). 16 takes, 44 s; dry run 768 credits, real about 485. Run by
  `sound_j1_reroll4.bat --live <folder>`.
- Run 4 picks (Ryan Dec 7 17:43 UTC, relay voidsworn-relay-2 pc-out-3147r4 fe70d9b2): `shield_sputter_j1` (r4 t2) replaces
  the old arc and patterShield pair in `sfx.gd` SHIELD_SPUTTER; `hit_heavy_debris_j1` (r4 t2, 2 s, no head trim) replaces
  the base heavy-hit debris layer at rate 0.92, so the heavy hit still ends past its 2.4 s tail; base take gains rebuilt.
  The r3 debris picks stay mastered as `hit_heavy_debris_j1_r3_fallback`, not wired. `wire_j1.py` now wires 21 routes.
- Run 5 (staged): `elevenlabs_j1_reroll5.json` redoes acid_sizzle (toward r4 t3, Ryan's "closest") and hulk_vent_ithar
  (no glass-shard clinks or held whistles), 4 takes each at 1.2 s; dry run 384 credits, real about 105.
  `sound_j1_reroll5.bat --live <folder>`, relayed as pc-out-3147r5. Today's sound stays live on both.
