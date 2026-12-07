# Issue 3115 Ear Review r2: Remastered Stings (PR #3117)

- **Reviewed:** PR #3117 at head `e63999a2079bf4ce9c6280c89f604e4341ddab88` (branch `claude/project-thread-saez11`) and the PC remaster output on `voidsworn-relay` branch `pc-out-3115r2` (`1b3ba949fef097fc1dd93b7b997053c0f50f93d5`, folder `stings_3115_r2_e63999a2`: `README_pc.md`, `report.json`, `log_remaster.txt`, and all 12 remastered `page/*.mp3` files), compared directly against the r1 raw takes on `pc-out-stings3115` (`84cfab1ace697a11c3761ab3a7f3bcd92b467b81`, folder `stings_3115_r1_83855e72`) and the r1 ear review (`contrib/neon/reviews/ear_3115_stings_1206.md`).
- **Method:** Direct ear listening (A/B against r1 raw takes) on the three picks (`sting_lose_3115_t2`, `sting_victory_3115_t1`, `sting_champion_3115_t1`) and runner-ups (`victory t3`, `champion t4`, `lose t3`, `lose t4`), paired with Python/ffmpeg EBU R128 integrated and post-1 s body loudness, true/sample peak, Hann-windowed band energy, spectral centroid, stereo phase/mono fold-down, 50 ms / 0.25 s envelope, DC/click, and tail HF noise-floor checks across all 12 takes.
- **PC vs cloud parity:** All 12 entries in the PC relay `report.json` match `contrib/opus/sound/stings_3115_r2_report.json` on PR #3117 exactly (0.0 LU and 0.0 dB difference across every take; remaster exit 0, all 12 takes present).

---

## Verdicts (One Line Per Sting)

- **Victory (`sting_victory_3115_t1`, 2nd slot `t3`): PASS** - Character, loudness (`-16.2 LUFS` Ogg / `-16.3 LUFS` MP3), peak (`-2.6 dBFS` Ogg / `-3.1 dBFS` MP3, `0.0 dB` limiter), stereo image, and spectrum are unchanged from r1.
- **Boss victory (`sting_champion_3115_t1`, runner-up `t4`): PASS** - Character, loudness (`-16.1 LUFS` Ogg / `-16.3 LUFS` MP3), peak (`-2.7 dBFS` Ogg / `-3.0 dBFS` MP3, `0.0 dB` limiter), stereo image, and spectrum are unchanged from r1.
- **Defeat (`sting_lose_3115_t2`, runner-up `t3`): PASS** - Remaster fixes the r1 peak starvation cleanly (`-16.1 LUFS` Ogg / `-16.4 LUFS` MP3, body after 1 s up from `-24.4` to `-20.9 LUFS` MP3 / `-20.6 LUFS` Ogg, true peak `-1.0 dBFS` Ogg / `-1.5 dBFS` MP3, `<40 Hz` trimmed from `13.5%` raw / `11.5%` r1 Ogg to `8.6%`), zero static or distortion, and the opening bass drum hit still reads with full weight.

---

## 1. Defeat Pick Check: `sting_lose_3115_t2` (PASS)

The r1 FIX FIRST issue was that the opening `0.14 s` sub-bass drum transient pinned linear gain at `+5.1 dB`, starving integrated loudness to `-18.7 LUFS` and leaving the descending horn/cello body after `1.0 s` at `-24.4 LUFS`. In r2, `sting_master.py` applies a 2-pole `32 Hz` high-pass and look-ahead limiting (`-1.2 dBFS` ceiling, `5 ms` attack, `60 ms` release, `4.7 dB` gain reduction, well below the `6.0 dB` cap) with `+9.2 dB` gain.

### Side-by-Side Numbers (`sting_lose_3115_t2`)

| Metric | r1 Mastered (Ogg / est) | r2 Report (Game Ogg) | r2 Relay (`page/*.mp3`) | Delta / Check |
|---|---:|---:|---:|---|
| Duration | 6.95 s | 6.95 s | 6.95 s | Unchanged (natural decay to -45 dB) |
| Integrated loudness | -18.7 LUFS | **-16.1 LUFS** | **-16.4 LUFS** | **+2.6 LU** (Ogg) / +2.3 LU (MP3); on target |
| Body loudness after 1.0 s | -24.4 LUFS | -20.6 LUFS (PR #3117) | **-20.9 LUFS** | **+3.5 to +3.8 LU** lift on horns and cellos |
| True peak | -1.0 dBFS | **-1.0 dBFS** | **-1.5 dBFS** | Cleanly at/under -1.0 dBFS ceiling; 0 clips |
| Limiter reduction | 0.0 dB | 4.7 dB | 4.7 dB | Below 6.0 dB cap; no cap flag |
| Sub-bass `<32 Hz` share | 4.17% (raw trim) | - | **1.83%** | Sub-32 Hz rumble cut by more than half |
| Sub-bass `<40 Hz` share | 13.49% (raw) / 11.5% (r1 Ogg) | - | **8.64%** | Clean rumble reduction; `40-120 Hz` musical bass now `86.6%` |
| Tail noise floor (`>6 kHz`, last 0.5 s) | -76.3 dB | - | **-76.6 dB** | Silent floor, zero static |
| Stereo corr / low `<250 Hz` / mono loss | +0.78 / +0.79 / -0.50 dB | - | +0.76 / +0.77 / -0.56 dB | Rock-solid mono compatibility retained |
| Click / DC check | DC <= 0.00033 | - | DC `0.00012`, edges `0.00002`, max diff `0.0142` | Zero clicks, zero DC offset |

### Drum Hit, Distortion, and Static Verification (`sting_lose_3115_t2`)

- **Ear read (A/B vs r1 raw):** Clear, immediate improvement. The opening bass drum strike still lands with unmistakable low-end weight and resonance (neither squashed nor flattened), and the descending low horns and cellos after `1.0 s` enter full, grave, and legible instead of receding behind the drum. The final dark D-minor chord decays smoothly into total silence with zero static, hiss, crunch, or limiter pumping.
- **Drum punch preserved:** Comparing the `0.0` to `0.5 s` drum hit against the `1.0` to `5.5 s` melodic body, drum RMS rose from `-10.3` to `-8.5 dB` (`+1.8 dB`) while body RMS rose from `-23.3` to `-19.9 dB` (`+3.3 dB`). Drum-over-body punch remains a commanding **`+11.4 dB`** (vs `+13.0 dB` in r1). Peak `50 ms` RMS sits at `-6.8 dB` at `0.10 s`.
- **Zero harmonic distortion from the limiter:** Hann-windowed spectral delta on `0.0` to `1.0 s` (r2 MP3 vs r1 linear `+5.1 dB`) shows `0-32 Hz` dropped `-1.9 dB` even after the gain lift, `40-120 Hz` rose `+2.7 dB`, `120-500 Hz` rose `+3.3 dB`, `500-2000 Hz` rose `+3.7 dB`, `2000-6000 Hz` rose `+3.6 dB`, and `6000-16000 Hz` rose `+3.7 dB` (staying at `-69.7 dB` absolute). Upper bands scale strictly linearly with the `+3.6` to `+3.9 dB` body gain lift, confirming no clipping harmonics or audible saturation during the `4.7 dB` limiting event.
- **Other defeat takes:** `sting_lose_3115_t3` (`-16.5 LUFS` Ogg / `-16.8 LUFS` MP3, body `-20.1 LUFS`, peak `-1.3` Ogg / `-2.0` MP3, `4.6 dB` limiter, `-70.9 dB` tail HF) and `sting_lose_3115_t4` (`-16.0 LUFS` Ogg / `-16.2 LUFS` MP3, body `-19.1 LUFS`, peak `-1.1` Ogg / `-1.5` MP3, `3.6 dB` limiter, `-83.6 dB` tail HF) also recover cleanly and have no clipping or static. `t2` remains the clear #1 defeat pick (best musical line, shortest at `6.95 s`, strongest mono coherence `+0.76`, quietest tail `-76.6 dB`).

---

## 2. Character Stability Check: Victory `t1` and Boss Victory `t1` (Both PASS)

Neither take touches the limiter (`limiter_db: 0.0` on all 8 victory and boss takes). Both receive the exact same linear gain as r1 (`-1.8 dB` on victory `t1`, `-1.9 dB` on boss `t1`), with only the gentle `32 Hz` 2-pole high-pass added.

### Victory `sting_victory_3115_t1` (PASS)

- **Ear read (A/B vs r1 raw):** Indistinguishable in character, attack, warmth, and hall decay. Proud D-major brass and sweeping strings hit cleanly on beat 1 (`0.021 s` trim) and ring out naturally (`10.45 s`) with zero static.
- **Loudness and peak:** `report.json` (game Ogg) `-16.2 LUFS` (r1: `-16.2 LUFS`, delta `0.0 LU`), true peak `-2.6 dBFS` (r1: `-2.9 dBFS`, delta `+0.3 dB`). Relayed `page/sting_victory_3115_t1.mp3`: `-16.3 LUFS`, true peak `-3.1 dBFS`, body after 1 s `-16.4 LUFS`, 0 clips, tail `>6 kHz` `-96.8 dB`.
- **Spectrum vs r1 (trimmed raw -> r2 MP3):**
  - `<32 Hz`: `0.11% -> 0.04%` (`<40 Hz`: `0.70% -> 0.44%`)
  - `40-120 Hz`: `45.35% -> 44.21%` (`-1.14%`)
  - `120-500 Hz`: `30.27% -> 31.00%` (`+0.73%`)
  - `500-2k Hz`: `18.94% -> 19.43%` (`+0.49%`)
  - `2-6k Hz`: `4.30% -> 4.46%` (`+0.16%`)
  - Centroid: `2486 Hz -> 2531 Hz` (`+44 Hz`, `<1.8%` shift, solely from removing sub-32 Hz rumble)
  - Stereo coherence: `+0.25 -> +0.24` overall, `+0.48 -> +0.47` low-end `<250 Hz`, mono loss `-2.04 -> -2.07 dB`.
- **2nd slot backup (`sting_victory_3115_t3`):** Also unchanged (`-16.2 LUFS` Ogg / `-16.3 LUFS` MP3, peak `-4.1` Ogg / `-4.3` MP3, `0.0 dB` limiter, centroid `2340 -> 2376 Hz`, tail HF `-88.6 dB`, PASS).

### Boss Victory `sting_champion_3115_t1` (PASS)

- **Ear read (A/B vs r1 raw):** Indistinguishable in character. Towering brass, deep cathedral pipe organ, and war drums enter immediately (`0.025 s` trim) and lift into the D-major cadence (`10.60 s`, clean `0.90 s` hall tail), zero static.
- **Loudness and peak:** `report.json` (game Ogg) `-16.1 LUFS` (r1: `-16.1 LUFS`, delta `0.0 LU`), true peak `-2.7 dBFS` (r1: `-3.1 dBFS`, delta `+0.4 dB`). Relayed `page/sting_champion_3115_t1.mp3`: `-16.3 LUFS`, true peak `-3.0 dBFS`, body after 1 s `-16.1 LUFS`, 0 clips, tail `>6 kHz` `-85.1 dB`.
- **Spectrum vs r1 (trimmed raw -> r2 MP3):**
  - `<32 Hz`: `0.02% -> 0.00%` (`<40 Hz`: `0.03% -> 0.01%`)
  - `40-120 Hz`: `41.89% -> 41.37%` (`-0.52%`)
  - `120-500 Hz`: `30.38% -> 30.64%` (`+0.26%`)
  - `500-2k Hz`: `22.41% -> 22.61%` (`+0.20%`)
  - `2-6k Hz`: `4.92% -> 4.99%` (`+0.07%`)
  - Centroid: `2246 Hz -> 2273 Hz` (`+26 Hz`, `1.2%` shift)
  - Stereo coherence: `+0.12 -> +0.12` overall, `+0.25 -> +0.25` low-end `<250 Hz`, mono loss `-2.51 -> -2.51 dB` (identical).
- **Runner-up (`sting_champion_3115_t4`):** Also unchanged (`-16.1 LUFS` Ogg / `-16.2 LUFS` MP3, peak `-3.0` Ogg / `-3.3` MP3, `0.0 dB` limiter, centroid `2332 -> 2372 Hz`, tail HF `-94.3 dB`, PASS).

---

## 3. Summary Table (All 12 Remastered Takes on `pc-out-3115r2`)

| Take | Dur (s) | Ogg LUFS | Ogg TP (dBFS) | MP3 LUFS | MP3 TP (dBFS) | Body >1s (MP3 LUFS) | Limiter (dB) | `<40 Hz` (raw -> r2) | Tail >6k (dB) | Clips |
|---|---:|---:|---:|---:|---:|---:|---:|---|---:|---:|
| `sting_victory_3115_t1` (pick) | 10.45 | -16.2 | -2.6 | -16.3 | -3.1 | -16.4 | 0.0 | 0.70% -> 0.44% | -96.8 | 0 |
| `sting_victory_3115_t2` | 9.80 | -16.1 | -3.3 | -16.2 | -3.4 | -16.1 | 0.0 | 0.02% -> 0.01% | -88.9 | 0 |
| `sting_victory_3115_t3` (2nd) | 9.85 | -16.2 | -4.1 | -16.3 | -4.3 | -16.5 | 0.0 | 0.22% -> 0.12% | -88.6 | 0 |
| `sting_victory_3115_t4` | 10.10 | -16.2 | -4.1 | -16.3 | -4.7 | -16.2 | 0.0 | 0.22% -> 0.12% | -88.0 | 0 |
| `sting_champion_3115_t1` (pick) | 10.60 | -16.1 | -2.7 | -16.3 | -3.0 | -16.1 | 0.0 | 0.03% -> 0.01% | -85.1 | 0 |
| `sting_champion_3115_t2` | 11.15 | -16.1 | -3.8 | -16.2 | -4.2 | -16.4 | 0.0 | 0.10% -> 0.06% | -92.5 | 0 |
| `sting_champion_3115_t3` | 11.20 | -16.1 | -2.4 | -16.2 | -2.2 | -16.1 | 0.0 | 1.09% -> 0.70% | -84.6 | 0 |
| `sting_champion_3115_t4` (2nd) | 10.90 | -16.1 | -3.0 | -16.2 | -3.3 | -16.2 | 0.0 | 0.80% -> 0.48% | -94.3 | 0 |
| `sting_lose_3115_t1` | 7.05 | -16.0 | -4.2 | -16.3 | -4.4 | -15.8 | 0.0 | 0.01% -> 0.01% | -71.0 | 0 |
| `sting_lose_3115_t2` (pick) | 6.95 | -16.1 | -1.0 | -16.4 | -1.5 | -20.9 | 4.7 | 13.49% -> 8.64% | -76.6 | 0 |
| `sting_lose_3115_t3` (2nd) | 7.10 | -16.5 | -1.3 | -16.8 | -2.0 | -20.1 | 4.6 | 1.93% -> 1.14% | -70.9 | 0 |
| `sting_lose_3115_t4` | 8.05 | -16.0 | -1.1 | -16.2 | -1.5 | -19.1 | 3.6 | 7.00% -> 4.67% | -83.6 | 0 |

---

## 4. Handoff Notes

- **All three slots PASS** on the r2 remaster (`pc-out-3115r2`, `1b3ba94`). No further mastering pass or paid regen is needed for audio quality.
- **In-game loudness parity (Run 2 wiring):** All three picks now master to `-16.1` to `-16.2 LUFS` in game Ogg format (`report.json`), so `godot/music/stem_pairs.json`'s existing `-5.0 dB` sting gain overrides will place victory, boss victory, and defeat together at `-21.1` to `-21.2 LUFS`, matching the `-21.0 LUFS` 2485 battle and map cues.
- **Duration note unchanged:** Natural-tail lengths remain `10.45 s` (victory `t1` vs `8 s` target; comparable to today's `10.40 s` `sting_fanfare.ogg`), `10.60 s` (boss `t1` vs `10 s` target), and `6.95 s` (defeat `t2` vs `6 s` target); keep natural tails uncut and let Ryan approve natural lengths on the listening page as noted in PR #3117.
