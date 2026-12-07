# Issue 3115 Ear Review: Victory, Boss Victory and Defeat Stings (PR #3117)

- **Reviewed:** PR #3117 at head `c6cff683dd1d9b0a53b14c7512084e4341ddab88` (branch `claude/project-thread-saez11`) and all 12 raw ElevenLabs takes on `voidsworn-relay` branch `pc-out-stings3115` (`84cfab1`), plus all 12 mastered game Oggs produced by `.pr/contrib/opus/tools/sound/sting_master.py` (exact match to `.pr/contrib/opus/sound/stings_3115_r1_report.json`).
- **Baselines compared:** Today's four in-game stings (`godot/music/tracks/sting_victory.ogg`, `sting_fanfare.ogg`, `sting_champion.ogg`, `sting_lose.ogg`) and the 2485 orchestral soundtrack (`boss_2485_full.ogg`, `map_s1_2485.ogg`, plus `godot/music/stem_pairs.json` level targets).
- **Method:** Direct ear listening to every raw MP3, every mastered game Ogg, and all four legacy stings, paired with Python/ffmpeg EBU R128 loudness, true peak, stereo phase/mono fold-down, spectral band/centroid, pitch-class chroma, tail noise-floor, and 0.25 to 0.5 s RMS envelope checks.
- **PR wiring check:** PR #3117 is **Run 1 staging only** (6 files under `contrib/opus/`, 0 files under `godot/`). **No take is wired into the game yet**; picks are staged for Ryan's listening page and wired in Run 2.

---

## Bottom Line (Per Sting)

| Slot | Pick (Runner-up) | Verdict | Wired in PR #3117? | One-Line Reason and Concrete Fix |
|---|---|---|---|---|
| **Victory** | **`sting_victory_3115_t1`** (2nd slot: `t3`) | **PASS** | Not yet wired (Run 1 staging) | Warm, proud cinematic orchestra in D major with clean instant hit, `-16.2 LUFS`, `-2.9 dBFS` peak, zero static, natural decay, and best mono coherence (`+0.26`); runs `10.45 s` vs `4 to 8 s` target (same length as today's `10.40 s` `sting_fanfare.ogg`), so disclose the over-target note on the listening page for Ryan's timing OK. |
| **Boss victory** | **`sting_champion_3115_t1`** (runner-up: `t4`) | **PASS** | Not yet wired (Run 1 staging) | Massive brass, deep pipe organ, and war drums in D major with an almost exact spectral match to `boss_2485_full.ogg`, instant downbeat, `-16.1 LUFS`, `-3.1 dBFS` peak, zero static, and clean `0.90 s` natural hall tail (`10.60 s`, only `0.60 s` over the `10 s` target, solely from its quiet reverb ring). |
| **Defeat** | **`sting_lose_3115_t2`** (runner-up: `t3`) | **FIX FIRST** | Not yet wired (Run 1 staging) | Best musical take (grave descending horns/cellos after a deep bass drum hit, `+0.78` mono coherence, zero static), but the `0.14 s` sub-bass drum transient (`11.5%` under 40 Hz) pins peak gain at `-1.0 dBFS`, starving integrated loudness to `-18.7 LUFS` and the melodic body after `1.0 s` to `-24.4 LUFS` (which would play at `-23.7 LUFS` / body `-29.4 LUFS` under `stem_pairs.json`'s `-5.0 dB` override). **Fix:** re-master `t2` in `sting_master.py` (no new paid run) with a 30 to 35 Hz 2-pole high-pass plus gentle true-peak limiting (`alimiter=limit=-1.2dB:attack=5:release=60:level=false`) to reach `-16.0 LUFS` cleanly, and show its `6.95 s` (> 6 s target) flag on the listening page rather than chopping the chord tail. |

---

## 1. Baseline Comparison: Today's Stings vs 2485 Soundtrack

Listening to today's four OpenGameArt / Spring Spring stings confirms Ryan's smoke-playtest reaction ("victory music still sounds old or code based?"):

| Track | Dur (s) | LUFS | True Peak (dBFS) | Centroid (Hz) | 40-120 Hz | 120-500 Hz | 500-2k Hz | 2-6k Hz | Ear Read |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---|
| `sting_victory.ogg` (today) | 3.92 | -16.0 | -1.6 | 3230 | 5.8% | 69.2% | 8.9% | 12.3% | Shrill retro MIDI/SoundFont brass and bells; thin low end, sounds dated and code-made. |
| `sting_fanfare.ogg` (today) | 10.40 | -16.1 | -6.3 | 4030 | 0.5% | 46.0% | 46.2% | 5.3% | Bright SNES/PS1 RPG MIDI trumpet + harp gliss; zero bass weight, clashes badly with dying-sun tone. |
| `sting_champion.ogg` (today) | 10.09 | -16.0 | -2.6 | 2352 | 23.6% | 54.8% | 15.2% | 4.9% | Synthetic MIDI brass fanfare with artificial choir/bell resonance; cuts off at `-19.9 dB` last 0.5 s. |
| `sting_lose.ogg` (today) | 3.18 | -16.0 | -3.4 | 710 | 32.1% | 64.3% | 3.5% | 0.1% | Short stock MIDI low brass + timpani groan; abrupt ending. |
| `boss_2485_full.ogg` (ref) | 69.60 | -20.0 | -6.8 | 2023 | 43.3% | 31.5% | 20.0% | 4.6% | Dark, weighty cinematic acoustic orchestra in D (`-21.0 LUFS` in game with `-1.0 dB` gain). |
| `map_s1_2485.ogg` (ref) | 43.80 | -17.9 | -3.1 | 675 | 41.4% | 54.5% | 4.0% | 0.1% | Deep solemn D-centered orchestral map cue (`-21.0 LUFS` in game with `-3.1 dB` gain). |

**In-game loudness wiring note (for Run 2):** `godot/music/stem_pairs.json` targets `-21.0 LUFS` for all battle full mixes, map loops, and stings, applying `gain_overrides_db` of `-5.0 dB` (`-4.9 dB` on `sting_fanfare`) to today's `-16.0 LUFS` sting Oggs. Any new sting mastered at `-16.0 LUFS` will land at `-21.0 LUFS` automatically if those overrides stay, **except** peak-bound defeat takes (`t2` `-18.7`, `t3` `-20.4`, `t4` `-18.0 LUFS`), which would drop to `-23.7` to `-25.4 LUFS` unless re-mastered to `-16.0 LUFS` (or given matching per-track gain overrides).

---

## 2. Full Objective Measurements (All 12 Mastered Game Oggs)

Every take had zero clipping (`<= -1.0 dBFS` true peak), negligible DC offset (`<= 0.00033`), and click-free start/end samples (`endMax <= 0.00020`). Zero electronic/synth cues and zero choir/vocals leaked into any take.

| Take | Dur (s) | Raw (s) | Lead Trim (s) | Final Chord (s) | Tail (s) | LUFS | Raw LUFS | TP (dBFS) | RMS (dB) | Crest (dB) | Centroid (Hz) | Corr (L/R) | Low Corr (<250 Hz) | Mono Loss (dB) | Tail >6k (dB) | Top Pitch Classes |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|
| `sting_victory_3115_t1` | 10.45 | 11.04 | 0.021 | 9.30 | 1.15 | -16.2 | -14.2 | -2.9 | -21.0 | 18.0 | 2693 | +0.26 | +0.48 | -2.0 | -91.7 | D 19%, A 16%, C# 16% |
| `sting_victory_3115_t2` | 9.80 | 11.04 | 0.019 | 8.85 | 0.95 | -16.2 | -14.1 | -3.6 | -21.8 | 18.2 | 2013 | +0.04 | +0.15 | -2.8 | -82.6 | F# 18%, C# 15%, E 13%, D 11% |
| `sting_victory_3115_t3` | 9.85 | 11.04 | 0.463 | 8.90 | 0.95 | -16.1 | -13.2 | -4.2 | -21.9 | 17.6 | 2546 | +0.09 | +0.39 | -2.6 | -81.9 | D 29%, A 12%, F# 10% |
| `sting_victory_3115_t4` | 10.10 | 11.04 | 0.021 | 9.10 | 1.00 | -16.1 | -14.6 | -3.6 | -21.7 | 18.1 | 2268 | +0.08 | +0.14 | -2.7 | -81.5 | D 23%, F# 20%, G 11% |
| `sting_champion_3115_t1` | 10.60 | 12.02 | 0.025 | 9.70 | 0.90 | -16.1 | -14.1 | -3.1 | -21.4 | 18.3 | 2335 | +0.12 | +0.25 | -2.5 | -80.2 | D 18%, F# 16%, A 14% |
| `sting_champion_3115_t2` | 11.15 | 12.02 | 0.018 | 9.95 | 1.20 | -16.2 | -14.4 | -4.0 | -22.4 | 18.4 | 2066 | **-0.11** | **-0.17** | **-3.5** | -90.8 | D 33%, F# 12%, D# 11% |
| `sting_champion_3115_t3` | 11.20 | 12.02 | 0.275 | 10.30 | 0.90 | -16.1 | -12.8 | -3.4 | -20.9 | 17.4 | 2058 | +0.26 | +0.52 | -2.0 | -70.9 | D 20%, C# 14%, A 13% |
| `sting_champion_3115_t4` | 10.90 | 12.02 | 0.012 | 9.50 | 1.40 | -16.2 | -13.3 | -3.8 | -21.7 | 17.9 | 2541 | +0.12 | +0.26 | -2.5 | -88.7 | D 23%, A 16%, C# 12% |
| `sting_lose_3115_t1` | 7.05 | 9.02 | 0.885 | 5.70 | 1.35 | -16.0 | **-32.4** | -3.9 | -20.1 | 16.2 | 882 | +0.21 | +0.21 | -2.2 | **-66.7** | E 57%, F 20%, D# 11% |
| `sting_lose_3115_t2` | 6.95 | 8.04 | 0.015 | 3.75 | 3.20 | **-18.7** | -24.1 | **-1.0** | -19.3 | 18.3 | 546 | **+0.78** | **+0.79** | **-0.5** | -76.3 | Body: C# 34%, D# 29%, D 13%, A 12% |
| `sting_lose_3115_t3` | 7.10 | 9.02 | 0.399 | 5.50 | 1.60 | **-20.4** | -27.8 | **-1.2** | -21.4 | 20.3 | 674 | +0.48 | +0.49 | -1.3 | -70.5 | Body: D# 26%, D 25%, C# 24%, A 10% |
| `sting_lose_3115_t4` | 8.05 | 9.02 | 0.109 | 5.15 | 2.90 | **-18.0** | -28.6 | **-1.0** | -20.3 | 19.3 | 561 | +0.50 | +0.51 | -1.3 | -83.3 | Body: A 27%, G# 26%, C# 18% |

Spectral energy breakdown (`<40 Hz` / `40-120 Hz` / `120-500 Hz` / `500-2k Hz` / `2-6k Hz` / `6-12k Hz`):
- **Victory:** `t1` `0.6 / 46.1 / 30.0 / 18.6 / 4.0 / 0.5`; `t2` `0.0 / 39.1 / 33.9 / 23.2 / 3.6 / 0.2`; `t3` `0.2 / 27.7 / 39.0 / 28.0 / 4.5 / 0.5`; `t4` `0.2 / 25.9 / 47.1 / 22.7 / 3.6 / 0.4`.
- **Boss victory:** `t1` `0.1 / 42.2 / 30.4 / 22.2 / 4.7 / 0.4`; `t2` `0.2 / 27.5 / 48.3 / 20.4 / 3.3 / 0.2`; `t3` `1.3 / 44.9 / 33.9 / 17.3 / 2.3 / 0.2`; `t4` `0.6 / 40.2 / 28.2 / 25.7 / 4.7 / 0.5`.
- **Defeat:** `t1` `0.0 / 85.4 / 14.1 / 0.5 / 0.0 / 0.0`; `t2` **`11.5`**`/ 85.1 / 3.2 / 0.3 / 0.0 / 0.0`; `t3` `1.6 / 90.0 / 7.7 / 0.7 / 0.0 / 0.0`; `t4` `4.9 / 90.9 / 4.1 / 0.1 / 0.0 / 0.0`.

---

## 3. Slot-by-Slot Ear Notes

### 3.1 Victory (`sting_victory_3115`) -> PICK `t1` (2nd slot `t3`), **PASS**

- **`sting_victory_3115_t1` (PICK #1, 10.45 s):** Opens immediately (`-17.2 dB` first 0.5 s, `0.021 s` trimmed) on bold low brass, bass drum, and soaring horns. Carries a warm, proud rising orchestral phrase in D major (`D: 19%, A: 16%`) over sweeping strings and cymbal swell, landing on a firm final chord at `9.30 s` with a clean `1.15 s` natural hall decay (`-91.7 dB` HF tail floor, zero static). Best low-end orchestral weight (`46.1%` 40-120 Hz, matching `boss_2485_full.ogg`) and best mono compatibility of the four victory takes (`+0.26` overall, `+0.48` low-end).
- **`sting_victory_3115_t3` (PICK #2 for second random slot, 9.85 s):** Trims `0.463 s` of lead silence cleanly and enters immediately at `-18.9 dB` in the mastered Ogg. Darker French-horn opening color, strongest D major center (`D: 29%, A: 12%, F#: 10%`), widest peak headroom (`-4.2 dBFS`), good low-end correlation (`+0.39`), clean `0.95 s` decay. Pairs naturally with `t1` if Ryan picks two victory takes for `stings.victory`.
- **`sting_victory_3115_t2` (9.80 s):** Clean and punchy, shortest by 0.05 s, but leans brighter/more generic adventure fanfare with weaker low-end stereo coherence (`+0.15`, overall `+0.04`) and less anchored D tonal center.
- **`sting_victory_3115_t4` (10.10 s):** Rich and triumphant in D major, clean decay, but opens softer (`-23.3 dB` first 0.5 s), has weak low-end correlation (`+0.14`), and swells large enough to step on boss-victory territory.
- **Duration note (no cut possible on Run 1 audio):** All four takes play full loud bars through `8.5 s` before the final cadence (`final_chord_s = 8.85` to `9.30 s`), running `1.80` to `2.45 s` over the issue's `4 to 8 s` target. `--end` cannot shorten them to `8.0 s` without cutting the cadence mid-phrase. Because today's `sting_fanfare.ogg` is already `10.40 s` and `music_player.gd` carries the sting across Continue (`carry_sting_on_continue()`), `t1` (`10.45 s`) and `t3` (`9.85 s`) are a sonic **PASS**; surface the over-target note on the listening page so Ryan explicitly approves ~10 s (or asks for a shorter `7 s` raw regen).

### 3.2 Boss Victory (`sting_champion_3115`) -> PICK `t1` (runner-up `t4`), **PASS**

- **`sting_champion_3115_t1` (PICK #1, 10.60 s):** Instant downbeat (`0.025 s` trimmed, `-22.1 dB` first 0.5 s) with towering brass, unmistakable deep cathedral pipe organ, war drums, and cymbal swell lifting into a huge held D major cadence (`final_chord_s = 9.70 s`, clean `0.90 s` natural decay, `-80.2 dB` HF tail). Its spectral balance (`42.2 / 30.4 / 22.2 / 4.7%`) matches `boss_2485_full.ogg` (`43.3 / 31.5 / 20.0 / 4.6%`) almost band for band, so the handoff from boss battle to boss victory feels seamless. Shortest of the four boss takes (`10.60 s`; at `-35 dB` decay it is already `10.30 s`, barely `0.60 s` over the `10 s` target, vs today's `10.09 s` `sting_champion.ogg`).
- **`sting_champion_3115_t4` (runner-up, 10.90 s):** Punchiest attack (`-17.4 dB` first 0.1 s), driving war drums/taiko + brass + organ in D major, positive phase correlation (`+0.12`, low-end `+0.26`), very clean `1.40 s` decay (`-88.7 dB` HF tail). Slightly busier percussion and `0.30 s` longer than `t1`, making it a very strong backup.
- **`sting_champion_3115_t2` (pass over, 11.15 s):** Great grave brass/organ opening and strong D focus (`33%`), **but has negative stereo correlation (`-0.11` overall, `-0.17` low-end, `S/M = +0.9 dB`, `-3.5 dB` mono fold-down loss)**. Side energy exceeds mid energy, thinning the bass and brass on narrow/laptop speakers.
- **`sting_champion_3115_t3` (REJECT, 11.20 s):** Opens with a slow breathy trailer whoosh/riser (`first 0.1 s = -49.2 dB`, `first 0.5 s = -41.3 dB`, ramping `-41.3 -> -30.5 -> -24.5 -> -17.4 dB` across the first 1.5 s) instead of hitting beat 1. Also longest (`11.20 s`), heaviest sub-40 Hz (`1.3%`), and noisiest tail HF (`-70.9 dB`).

### 3.3 Defeat (`sting_lose_3115`) -> PICK `t2`, **FIX FIRST**

- **`sting_lose_3115_t2` (PICK #1, 6.95 s, FIX FIRST):** Clearly the strongest musical take. Starts immediately (`0.015 s` trim) with one deep resonant bass drum strike, followed by grave, dignified descending low horns and cellos settling onto a dark held minor chord (`3.50` to `5.75 s`) that decays naturally into silence (`6.50` to `6.95 s`). Cleanest stereo coherence of all 12 takes (`+0.78` overall, `+0.79` low-end, only `-0.5 dB` mono loss), zero static (`-76.3 dB` HF tail), and shortest defeat take (`6.95 s`).
  - **Why FIX FIRST (no paid regen needed):**
    1. **Sub-bass peak starvation (`-18.7 LUFS`, body `-24.4 LUFS`):** The opening drum transient at `0.14 s` carries `11.5%` energy below `40 Hz` and hits `-1.0 dBFS` true peak (`-7.9 dB` 50 ms RMS), capping `sting_master.py`'s linear gain at `+5.1 dB`. As a result, integrated loudness stalls `2.7 LU` below victory/boss (`-18.7` vs `-16.1 LUFS`), and the entire horn/cello body after `1.0 s` sits at **`-24.4 LUFS`** (`8.3 LU` below victory/boss). With `stem_pairs.json`'s existing `-5.0 dB` `sting_lose` override, defeat would drop to `-23.7 LUFS` (body `-29.4 LUFS`), nearly disappearing after a `-21 LUFS` battle.
    2. **Over-target length (`6.95 s` vs `4 to 6 s`):** The held chord stays audible at `-28.4` to `-33.5 dB` through `5.50 s` and decays cleanly from `5.75 s` (`-37.2 dB`) to `6.95 s` (`-53.9 dB`). Do **not** cut with `--end 6.0` (that chops the ringing chord); keep the natural tail and show the over-target note on the listening page for Ryan's timing sign-off.
  - **Verified concrete fix (tested in scratch, zero artifacts):** Re-master `sting_lose_3115_t2` with a `30` to `35 Hz` 2-pole high-pass (`highpass=f=30:poles=2`) plus gentle true-peak limiting (`alimiter=limit=-1.2dB:attack=5:release=60:level=false`) targeting `-16.0 LUFS` (`+3.5` to `+4.0 dB` over the R1 Ogg). Tested locally at `+3.5 dB`: integrated loudness rose cleanly to `-16.4 LUFS`, true peak stayed `-1.1 dBFS`, and the horn/cello body rose from `-24.4` to `-21.1 LUFS` with zero audible pumping, distortion, or static. (For Run 2 wiring, confirm `stem_pairs.json` lands all wired stings at `-21.0 LUFS` together.)
- **`sting_lose_3115_t3` (runner-up, 7.10 s):** Respectable descending brass/cello + bass drum performance, but even more peak-bound (`crest 20.3 dB`, `-20.4 LUFS`, body after `1.0 s` at `-24.7 LUFS`, `0.399 s` trimmed) and slightly thinner than `t2`.
- **`sting_lose_3115_t4` (pass over, 8.05 s):** Heavy low rumble (`90.9%` 40-120 Hz, `4.9%` `<40 Hz`), less distinct melodic line than `t2`/`t3`, also peak-bound (`-18.0 LUFS`, body `-21.3 LUFS`), and `2.05 s` over the `6 s` max.
- **`sting_lose_3115_t1` (REJECT, 7.05 s):** Raw file arrived at `-32.4 LUFS` with `0.885 s` lead silence, forcing `+16.3 dB` of boost in mastering. That pulls up audible room/hiss noise (`tail >6 kHz = -66.7 dB`, worst of all 12 takes), opens murky (`-32.8 dB` first 0.1 s, sitting around `-24 dB` for 3.5 s before swelling late to `-13.9 dB`), centers on E/F (`E: 57%, F: 20%`) rather than D minor, and reads as an ambient horror pad rather than a dignified orchestral defeat sting.

---

## 4. Listening Page and Run 2 Checklist

1. **Re-master defeat `t2` (and `t3`/`t4` if kept on the page)** with `30 to 35 Hz` high-pass + gentle true-peak limiter in `sting_master.py` so defeat sits at `-16.0 LUFS` alongside victory and boss victory (no new ElevenLabs credits needed).
2. **Surface duration flags in `sting_page.py`** (echoing Artoo's review): every take in Run 1 exceeds the issue's initial target window (`9.8` to `10.45 s` vs `8 s` victory; `10.6` to `11.2 s` vs `10 s` boss; `6.95` to `8.05 s` vs `6 s` defeat) because the musical cadences play to ~9 s / ~10 s / ~5.5 s before decaying naturally. Show the note on the page so Ryan either approves the natural lengths (comparable to today's `10.40 s` `sting_fanfare.ogg` and `10.09 s` `sting_champion.ogg`) or requests a shorter regen.
3. **Run 2 wiring check:** When wiring Ryan's picks into `godot/music/tracks/`, `music.json`, `stem_pairs.json`, and `CREDITS.md`, verify every wired sting plays at `-21.0 LUFS` in game (matching the 2485 battle and map music).
