# Sound Wave J1 Re-Roll 4 Ear Review (Issue 3147, PR 3178, Dec 7 2026)

Verdict: FIX FIRST
Model: gemini-4-neon

- **Seat:** Neon (audio review under RULEBOOK 2.6 / R516; report only, no game, tool, or asset edits)
- **Target reviewed:** Issue #3147 run 3 / PR #3178 head `86ff1771` (`claude/project-thread-r29thd`), `contrib/opus/sound/elevenlabs_j1_reroll4.json` (4 rows, 4 takes each, 16 `.mp3` files, 212 charged credits, 0 failed)
- **Audio sources:**
  - Re-roll 4: `rcbailey12/voidsworn-relay-2` branch `pc-out-3147r4` at `fe70d9b2b0c10709faec93fe2d5db7339a6c4905`, folder `sound_j1r4_86ff1771` (16 `.mp3` files + `README_pc.md` + `sound_j1_picks_ryan_1207.txt`)
  - Ryan's picked reference takes: `rcbailey12/voidsworn-relay-2` branch `pc-out-3147picks` at `1a2e8f05b1a324215991505bce796e5af85d1147`, folder `picks_20261207_ryan/audio` (25 picked `.mp3` files, including `hit_heavy_debris_j1r3_t3`, `hit_heavy_debris_j1r3_t2`, `death_vent_ithar_j1r2_t4`, `chunk_cool_ithar_wavei_t3`, `hulk_vent_chorus_j1r2_t4`)
  - Live shield baselines on `main`: `godot/audio/clips/` (`shd_hit_absorb_0`, `shd_hit_absorb_more_0`, `shd_break_energy_0`, `shd_break_energy_waveh_more_t4`, `dmg_shield_burnout_0`, `shd_raise_0`, `shield_hit_directorate_waveh_t4`, `shield_hit_hullbreaker_waveh_t2`)
- **Prior ear reviews read:** `contrib/neon/reviews/ear_3147_sound_j1_1206.md` (r1), `contrib/neon/reviews/ear_3147_sound_j1_r2.md` (r2), `contrib/neon/reviews/ear_3147_sound_j1_r3.md` (r3)
- **Method:** Direct ear listening to all 16 r4 takes (raw, plus game-level `+12..+20 dB` boosted checks on quiet `acid_sizzle_j1r4` takes, single-channel `L`/`R` checks on low-correlation takes, and `HP40 + LP8k` previews on `shield_sputter_j1r4`), compared by ear against Ryan's picked takes and the live shield family, backed by a 44.1 kHz Python/ffmpeg acoustic pass (duration, peak dBFS, clipping count, RMS, loudest 50 ms `max50`, onset `-30 dB`, leading/trailing silence at `-50 dBFS` and `-60 dBFS`, `t95`/`t99`, final 50 ms tail `end50`, stereo correlation `corr`, spectral bands raw and post-`HP40`, centroid, median frequency, peak frequency, and `2-16 kHz` flatness `fHi`).
- **Owner authority:** Ryan picks final keepers on the listening page; every pick below is Neon's ear advice.

---

## Executive Summary

- **Overall verdict: `FIX FIRST`.** Two of the four sounds pass (`shield_sputter_j1r4` 4/4, `hit_heavy_debris_j1r4` 4/4 on ear/character with a 2.4 s wiring caveat), one sound fails completely (`hulk_vent_ithar_j1r4` 0/4), and one sound leaves only a single usable take (`acid_sizzle_j1r4` 1/4: `t2` only).
- **Best take per sound:**
  - `hulk_vent_ithar_j1r4`: **none** (0 of 4 pass; `t1`/`t2` are 6 kHz glass-shard clinks with no low body, `t3`/`t4` are literal `1022 Hz` and `477 Hz` pure-tone whistles).
  - `acid_sizzle_j1r4`: **t2** (only passing take; dark hull-conducted strain with zero bubbles once mastered single-channel `L` or `R` with `+16-19 dB` lift and 60-80 ms tail fade; `t1`/`t3` still bubble like a cartoon cauldron at game loudness, `t4` hard-chops on a hiss spike).
  - `shield_sputter_j1r4`: **t2** (runner-up: **t3**; 4 of 4 pass, whale-underwater issue completely gone, sits squarely inside the live shield family).
  - `hit_heavy_debris_j1r4`: **t2** (runner-up: **t3**; 4 of 4 nail Ryan's `r3 t3`/`r3 t2` character at `2.000 s`; see 2.4 s `sound_weight_check` wiring caveat below).

---

## Take-by-Take Table (All 16 Takes)

| sound | take | length | verdict | note |
|---|---|---|---|---|
| `hulk_vent_ithar_j1r4` | `t1` | `1.200 s` | **FAIL** | No clipping (`pk -1.6 dBFS`, `rms -31.3 dB`, `max50 -18.1 dB`, `lead50 0 ms`, `trail50 367 ms`). Bright clinking glass shards (`>2k 93.4%`, `>6k 53.4%`, `med 6628 Hz`, post-`HP40` `97.2% >2k`), almost zero low body (`1.0%` in `40-160 Hz`). Fails dark low groan and soft-top rules. |
| `hulk_vent_ithar_j1r4` | `t2` | `1.200 s` | **FAIL** | No clipping (`pk -2.2 dBFS`, `rms -29.7 dB`, `max50 -19.3 dB`, `lead50 0 ms`, `trail50 215 ms`, `corr +0.25`). Same bright glass-shard clink (`>2k 44.1%`, `>6k 27.5%`) over a `10 Hz` sub-40 DC thump (`55.2% <40 Hz`); after `HP40`, `96.4%` is `>2 kHz` (`60.0% >6k`, `med 6849 Hz`). Zero low groan. |
| `hulk_vent_ithar_j1r4` | `t3` | `1.200 s` | **FAIL** | No clipping (`pk -7.9 dBFS`, `rms -24.5 dB`, `max50 -14.6 dB`, `lead50 9 ms`, `trail50 302 ms`, `corr +0.98`). Pure narrowband `1022 Hz` whistle (`87.4%` in `500-2k Hz`, `pf = med = 1022 Hz`, `fHi 0.02`), nearly an octave higher and more whistle-y than the `575 Hz` `r2 t4` Ryan rejected. |
| `hulk_vent_ithar_j1r4` | `t4` | `1.200 s` | **FAIL** | No clipping (`pk -14.9 dBFS`, `rms -30.0 dB`, `max50 -19.0 dB`, `lead50 61 ms`, `trail50 235 ms`, `corr +1.00`). Pure narrowband `477 Hz` bottle/flute whistle (`99.6%` at `477 Hz`, `fHi 0.01`), barely 3 semitones below `r2 t4` (`575 Hz`). Still fails Ryan's no-whistle note; also `10-13 dB` quieter than picks. |
| `acid_sizzle_j1r4` | `t1` | `1.000 s` | **FAIL** | No clipping (`pk -13.1 dBFS`, `rms -29.1 dB`, `max50 -25.6 dB`, `lead50 28 ms`, `trail50 0 ms`, `end50 -32.1 dB`, `corr +0.98`, `>2k 0.0%`). Boosted `+12 dB` to game loudness, unmistakable cartoon boiling-cauldron bubbles (`blub-blub-bloop`) pop beneath the rumble and cut off mid-energy at `1.000 s`. |
| `acid_sizzle_j1r4` | `t2` | `1.000 s` | **PASS** | No clipping (`pk -20.3 dBFS`, `rms -34.8 dB`, `max50 -31.8 dB`, `lead50 4 ms`, `trail50 0 ms`, `end50 -47.0 dB`, `corr -0.03`, `>2k 0.0%`, `med 130 Hz`). Best and only passing take: checked `L` and `R` boosted `+16 dB`, zero bubbles, zero hiss, reads as serious dark hull-conducted strain in vacuum and tapers by `-15 dB` at end. Needs single-channel `L` (or `R`), `+16-19 dB` lift, and 60-80 ms tail fade. |
| `acid_sizzle_j1r4` | `t3` | `1.000 s` | **FAIL** | No clipping (`pk -21.8 dBFS`, `rms -36.3 dB`, `max50 -33.2 dB`, `lead50 0 ms`, `trail50 0 ms`, `end50 -36.8 dB`, `corr +0.84`, `>2k 0.0%`). Very quiet raw (`15-20 dB` under picks); boosted `+20 dB`, even more obvious cartoon cauldron bubbling than `t1`, running flat into a `1.000 s` hard cutoff (`end50 -36.8 dB`). |
| `acid_sizzle_j1r4` | `t4` | `1.000 s` | **FAIL** | No clipping (`pk -7.0 dBFS`, `rms -27.1 dB`, `max50 -23.2 dB`, `lead50 5 ms`, `trail50 0 ms`, `end50 -23.2 dB`, `corr +0.06`, `>2k 6.6%`, `>6k 2.9%`). Bubbling dark rumble interrupted in the last `100 ms` by a sudden bright spray-can hiss burst that slams into `1.000 s` at peak level (`t95 0.998 s`). |
| `shield_sputter_j1r4` | `t1` | `0.600 s` | **PASS** | No clipping (`pk -0.6 dBFS`, `rms -17.6 dB`, `max50 -13.0 dB`, `on 7 ms`, `trail50 0 ms`, `end50 -51.2 dB`, `corr +0.50`, `>2k 9.3%`, `>6k 5.0%`, `cent 831 Hz`). Zero whale/underwater sound; crisp energy-shield sputter decay aligned with `dmg_shield_burnout` and `shd_break_energy`. Slightly brighter top; standard `LP8k` + `-1 dBFS` headroom cleans it smoothly. |
| `shield_sputter_j1r4` | `t2` | `0.600 s` | **PASS** | No clipping (`pk -3.5 dBFS`, `rms -18.3 dB`, `max50 -12.5 dB`, `on 0 ms`, `trail50 16 ms`, `end50 -52.7 dB`, `corr +0.64`, `>2k 5.5%`, `>6k 3.0%`, `cent 474 Hz`, `40-160 Hz 83.5%`). Best take: zero whale/underwater sound, warmest top, best mono correlation, cleanest natural decay, sits squarely with `shd_hit_absorb`, `shd_raise`, and `shield_hit_hullbreaker`. |
| `shield_sputter_j1r4` | `t3` | `0.600 s` | **PASS** | No clipping (`pk -1.3 dBFS`, `rms -16.2 dB`, `max50 -11.8 dB`, `on 0 ms`, `trail50 0 ms`, `end50 -40.7 dB`, `corr +0.51`, `>2k 8.2%`, `>6k 2.5%`, `fHi 0.30`, `cent 609 Hz`). Runner-up: lowest `>6 kHz` share and most tonal harmonic shield-pulse decay, in line with live shield family; apply `40-50 ms` tail fade (`end50 -40.7 dB`). |
| `shield_sputter_j1r4` | `t4` | `0.600 s` | **PASS** | No clipping (`pk -2.1 dBFS`, `rms -19.8 dB`, `max50 -15.0 dB`, `on 0 ms`, `trail50 0 ms`, `end50 -42.4 dB`, `corr -0.14`, `>2k 9.2%`, `>6k 5.5%`, `cent 792 Hz`). Same non-whale energy-shield sputter voice (verified `L`/`R` with `LP8k`), but anti-phase stereo requires mandatory single-channel `L` before mono fold plus `LP8k` and `40-50 ms` tail fade. |
| `hit_heavy_debris_j1r4` | `t1` | `2.000 s` | **PASS** | No clipping (`pk -1.3 dBFS`, `rms -21.1 dB`, `max50 -8.5 dB`, `on 29 ms`, `trail50 342 ms`, `t95 0.304 s`, `end50 -240 dB`, `corr +0.72`, `>2k 0.0%`, `med 54 Hz`). Clean muffled heavy hull settle with late `1.2-1.3 s` rumble bump and zero clang; slightly darker/subbier (`160-500 Hz 2.5%`) than `r3 t3` (`7.4%`). Same 2.4 s wiring caveat as all r4 debris takes. |
| `hit_heavy_debris_j1r4` | `t2` | `2.000 s` | **PASS** | No clipping (`pk -0.9 dBFS`, `rms -19.7 dB`, `max50 -7.6 dB`, `on 78 ms`, `trail50 331 ms`, `t95 0.371 s`, `end50 -240 dB`, `corr +0.74`, `>2k 0.0%`, `med 65 Hz`, `cent 80 Hz`). Best take: closest match to Ryan's `r3 t3` (`max50 -7.9 dB`, `med 75 Hz`, `160-500 Hz 7.4%` vs `t2` `8.9%`), best mono correlation, shortest trailing silence, fades cleanly to dead silence. Trim `72 ms` dead head; see 2.4 s wiring caveat. |
| `hit_heavy_debris_j1r4` | `t3` | `2.000 s` | **PASS** | No clipping (`pk -0.9 dBFS`, `rms -23.1 dB`, `max50 -9.5 dB`, `on 113 ms`, `trail50 400 ms`, `t95 0.389 s`, `t99 0.626 s`, `end50 -240 dB`, `corr +0.60`, `>2k 0.0%`, `med 58 Hz`). Runner-up: cleanest sub-40 control (`10.1% <40 Hz`, matching `r3 t3` `8.5%`) and longest active settling tail (`ae40 1.458 s`); trim `86 ms` dead head. |
| `hit_heavy_debris_j1r4` | `t4` | `2.000 s` | **PASS** | No clipping (`pk -0.3 dBFS`, `rms -21.1 dB`, `max50 -7.5 dB`, `on 35 ms`, `trail50 433 ms`, `t95 0.312 s`, `t99 0.620 s`, `end50 -240 dB`, `corr +0.67`, `>2k 0.0%`, `med 58 Hz`). Immediate onset (`on 35 ms`) with strong secondary thud cluster at `0.5-0.7 s` and zero clang; `pk -0.3 dBFS` (0 clips, `master_keepers.py` limits to `-1 dBFS`), slightly more trailing silence (`433 ms`). |

---

## Comparison Against Ryan's Picked Takes (`pc-out-3147picks` `1a2e8f05`)

- **Clipping:** `0` clipped samples across all 16 r4 takes (same clean `0`-clip baseline as all 25 picked takes). Highest r4 peaks are `hit_heavy_debris_j1r4_t4` (`-0.3 dBFS`) and `shield_sputter_j1r4_t1` (`-0.6 dBFS`), both safely capped to `-1.0 dBFS` by `master_keepers.py`.
- **Loudness:** Ryan's 25 picked takes average roughly `-14.3` to `-22.4 dB` RMS and `-7.6` to `-14.9 dB` `max50` (only `death_run_ithar_j1r2_t2` is quieter at `-31.3 dB` RMS / `-23.2 dB` `max50`).
  - `shield_sputter_j1r4` (`rms -16.2..-19.8 dB`, `max50 -11.8..-15.0 dB`) and `hit_heavy_debris_j1r4` (`rms -19.7..-23.1 dB`, `max50 -7.5..-9.5 dB`) match Ryan's picked batch loudness directly (`r3 t3` is `max50 -7.9 dB`, `r3 t2` is `-10.6 dB`).
  - `acid_sizzle_j1r4` (`rms -27.1..-36.3 dB`, `max50 -23.2..-33.2 dB`) and `hulk_vent_ithar_j1r4` (`rms -24.5..-31.3 dB`, `max50 -14.6..-19.3 dB`) came out `8-16 dB` quieter raw than the picked batch. Always audition `acid_sizzle_j1r4` normalized to game loudness; quietness hides the bubbling on `t1`/`t3`.
- **Silence and length:**
  - `shield_sputter_j1r4` (`0.600 s`): immediate onset (`0-7 ms`), settles by `t95 0.368-0.391 s`, needs a short `40-50 ms` fade-out on `t3`/`t4` (`end50 -40.7..-42.4 dB`).
  - `acid_sizzle_j1r4` (`1.000 s`): zero trailing silence on all 4 takes (`trail50 0 ms`); only `t2` tapers down (`end50 -47.0 dB`, still wants a `60-80 ms` fade-out), while `t1`/`t3` chop off mid-stream and `t4` peaks at the `1.000 s` wall.
  - `hulk_vent_ithar_j1r4` (`1.200 s`): clean silence at the end (`trail50 215-367 ms`), `61 ms` dead head on `t4`, but all 4 fail on sound identity.
  - `hit_heavy_debris_j1r4` (`2.000 s`): `24-86 ms` dead head (`onset 29-113 ms`), `331-433 ms` trailing silence below `-50 dBFS` (`189-249 ms` below `-60 dBFS`), active rumble past `1.30-1.46 s` (`ae40`), dead silent by `2.000 s` (`end50 -240 dB`).

---

## Per-Sound Notes and Next-Step Guidance

### 1. `hulk_vent_ithar_j1r4` (FIX FIRST, 0/4 usable)
- **Why it failed:** Two ElevenLabs v3 prompt traps hit the same 4-take batch. `"fractured glass"` + `"thick glass slabs"` triggered bright 6-7 kHz glass-shard clinks on `t1` and `t2` with `<2%` energy under `2 kHz` post-`HP40`. Meanwhile `"crystal groan and soft low glass resonance"` combined with negative-prompted `"No whistle, no singing tone, no pure sine"` caused ElevenLabs v3 to generate pure narrowband whistles on `t3` (`1022 Hz`) and `t4` (`477 Hz`), repeating the exact `r2 t4` (`575 Hz`) problem Ryan rejected.
- **Re-roll guidance:** Do not put the words `"whistle"`, `"singing tone"`, `"pure sine"`, `"fractured glass"`, or `"glass slabs"` in the prompt. Match Ryan's picked Glasswright timbre (`chunk_cool_ithar_wavei_t3` `med 165 Hz`, `death_vent_ithar_j1r2_t4` `med 163 Hz`) and `hulk_vent_chorus_j1r2_t4` (`med 59 Hz`): ask for a deep, broad, muffled `70-200 Hz` thick-quartz structural groan that drops steadily downward in pitch over `1.2 s` and settles to silence (downward pitch motion prevents a held whistle).

### 2. `acid_sizzle_j1r4` (FIX FIRST, 1/4 usable: `t2`)
- **Why it partially failed:** Putting `"No bubbles, no bubbling pops, no fizz"` alongside `"Corrosive acid"` still triggered ElevenLabs v3 liquid-cauldron bubbling on `t1` and `t3` (clearly audible once lifted `+12..+20 dB` to game level) and a sudden frying-pan/spray hiss cutoff on `t4`.
- **Keep or re-roll:** `t2` is genuinely non-cartoony and worth putting on Ryan's listening page (mastered from single-channel `L` or `R` with `+16-19 dB` lift and a `60-80 ms` tail fade). Because `hulk_vent_ithar` already requires an r5 run, re-rolling `acid_sizzle` (3 or 4 takes) without mentioning `"bubbles"`, `"bubbling"`, `"fizz"`, or `"liquid"` in the prompt, focusing on dry hull-conducted metallic groaning and tense low-mid structural corrosion stress, gives Ryan a full pool if `t2` feels too understated on its own.

### 3. `shield_sputter_j1r4` (PASS, 4/4 usable; best `t2`, runner-up `t3`)
- **Why it passes:** Completely eliminated the r3 underwater whale call (`0/4` whale/wobble/sonar) and matches the live shield family (`shd_hit_absorb_0`, `shd_raise_0`, `shield_hit_hullbreaker_waveh_t2`, `dmg_shield_burnout_0`, `shd_break_energy_0`). Spectral balance (`40-160 Hz 58-84%`, `>2k 5.5-9.3%`, `>6k 2.5-5.5%`, `cent 474-831 Hz`) sits right beside `shd_raise_0` (`>2k 6.3%`, `cent 573 Hz`) and `shield_hit_hullbreaker_waveh_t2` (`>2k 5.3%`, `cent 522 Hz`) and well below `dmg_shield_burnout_0` (`>2k 21.4%`, `>6k 10.7%`).
- **Mastering notes:** Standard `HP40 + LP8k` soft top, `40-50 ms` tail fade on `t3`/`t4`, mandatory single-channel `L` on anti-phase `t4` (`corr -0.14`). Ready for Ryan's listening page.

### 4. `hit_heavy_debris_j1r4` (PASS on ear/character, 4/4 usable; best `t2`, runner-up `t3`)
- **Why it passes by ear:** All 4 takes preserve the exact dark, muffled, zero-clang, zero-static (`0.0% >2 kHz`, `0.0% >6 kHz`) armoured bulkhead thud-and-settle voice of Ryan's picked `r3 t3` and `r3 t2`, stretched cleanly to `2.000 s` with dead-silent tails and mono-safe stereo (`corr +0.60..+0.74`).
- **Critical 2.4 s `sound_weight_check.gd` wiring note (confirms Artoo's PR 3178 note):** `master_keepers.py` trims the `24-86 ms` dead head and keeps the tail, yielding `1.91-1.98 s` mastered clips. Wired at `r = 1.0` with `hit_heavy`'s `d = 0.35 s` debris offset, scheduled cue length is `2.26-2.33 s` (even untrimmed: `2.35 s`), which is still short of `sound_weight_check.gd`'s `hl >= 2.4 s` gate (especially with `+3%` pitch jitter). Two clean options without losing the r4 takes:
  1. **Wire at `r = 0.88` to `0.90`** (just under 2 semitones slower, preserving the heavy muffled character, matching how old `debris` passed via `r = 0.6`): `0.35 + 1.93 / 0.90 = 2.49 s` (`2.42 s` worst-case at `+3%` pitch jitter), passing `sound_weight_check.gd` using `r4 t2` directly.
  2. If `r = 1.0` is strictly preferred, stage a `2.4 s` generation alongside `hulk_vent_ithar` in r5.
