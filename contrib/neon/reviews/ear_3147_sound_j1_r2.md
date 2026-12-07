# Sound Wave J1 Re-Roll Ear Review (Issue 3147 Run 2, PR 3178, Dec 7 2026)

- **Seat:** Neon (audio review under RULEBOOK 2.6 / R516; report only, no game, tool or asset edits, no build, no GPU)
- **Target reviewed:** Issue #3147 run 2 / PR #3178 (`4479afe877524146688c4dc5988e4b09e155fe01`, branch `claude/project-thread-r29thd`), `contrib/opus/sound/elevenlabs_j1_reroll.json` (11 rows, 42 new takes: 9 r1 FIX FIRST rows x 4 takes + 2 r1 single-keeper top-ups x 3 takes; 551 charged credits, 0 failed)
- **Audio sources:**
  - Run 2: Relay `rcbailey12/voidsworn-relay` branch `pc-out-3147r2` at `3489bfe39dd288ad95d735d916c2fb32164fa5c8`, folder `sound_j1r2_4479afe8` (42 `.mp3` files + `README_pc.md` + `manifest.jsonl` + `receipts.jsonl`)
  - Run 1 comparison: Relay branch `pc-out-soundj1` at `fbe90f78`, folder `sound_j1_r1_00b12b90` (including the 2 r1 keepers `death_vent_chorus_wavei_t2.mp3` and `lance_charge_deathless_nlance_wavei_t2.mp3`)
  - Repo baselines on `main` (`2b6cde3d88`): `godot/audio/clips/` (`imp_metal_heavy_0..1`, `debris_0..1`, `arc_0`, `patterShield_0`, `dmg_shield_burnout_0`, `shield_hit_directorate_waveh_t4`, `shield_hit_hullbreaker_waveh_t2`, `wep_eclipse_nlance_0`)
- **Prior review:** `contrib/neon/reviews/ear_3147_sound_j1_1206.md` (branch `neon/issue-3147-ear` at `d02aa9af`, 14 PASS / 9 FIX FIRST)
- **Method:** Direct ear listening to all 42 r2 takes, both r1 keepers, and live repo baselines, backed by a 44.1 kHz Python/ffmpeg exact Parseval FFT and envelope pass (duration, peak dBFS, RMS, 50 ms noise floor `NF`, final 50 ms tail `end50`, onset at -30 dB, `T95`, stereo correlation `corr`, band energy shares `<40 Hz`, `40-160 Hz`, `160-500 Hz`, `>2 kHz`, `>6 kHz`, `>8 kHz`, absolute `dB>2k`, centroid, median frequency, and `>2 kHz` spectral flatness `fHi`).
- **Rules checked:** RULEBOOK 8.1-8.5a (weight without harshness, soft top, no arcade, no static/hiss/crackle/white-noise bed/digital grit, 4-take variation), `docs/playbooks/sound.md` (including PR 3178 section 2b prompt traps), and `docs/playbooks/factions.md` (Chorus grown wet flesh/chitin/cartilage without human voice, Glasswright heavy optical crystal/glass without kitchen clinks, Eclipse cold matte dark alloy without clicks or stone/wood knocks).
- **Owner authority:** Ryan picks final keepers on the listening page; every pick below is Neon's ear advice.

---

## Executive Verdict

- **9 of 11 re-rolled rows PASS; 2 of 11 rows are FIX FIRST.**
- **All four r1 prompt traps were eliminated cleanly:**
  - Removing vent/air/pressure wording cured all 3 aerosol-hiss rows (`death_tail_chorus`, `death_vent_ithar`, `hulk_vent_ithar`: `>6 kHz` dropped from 15-98% down to `0.0-1.2%`).
  - Removing ticks/snaps/chips wording cured all 3 faction crackle rows (`death_run_chorus`, `chunk_cool_chorus`, `death_run_ithar`: `>2 kHz` dropped from 78-99.8% down to `0.0-0.1%`).
  - Removing `"exhale"` cured the human-sigh bug on `hulk_vent_chorus` (`0/4` voice/breath, `0.0% >2 kHz`).
  - Removing `"lock"` / `"seats"` cured the latch-click bug on `lance_charge_deathless_nlance` (`0/3` clicks).
- **Both top-up rows PASS** (`death_vent_chorus` and `lance_charge_deathless_nlance`), filling complete 4-take pools alongside their r1 `t2` keepers.
- **Combined Sound J1 standing (r1 + r2):** **21 of 23 rows now PASS** with full usable pools. Only **2 rows (7 takes total)** still need a short r3 re-roll before final wiring:
  1. `hit_heavy_debris_j1r2`: **FIX FIRST** (keep `r2 t2` as keeper #1, re-roll 3 takes; `"steel hull plates"` + `"girders"` + `"iron"` triggered resonant 1.1-3.1 kHz pipe/wrench clangs on `t1/t3/t4` that survive even a 1.2 kHz low-pass).
  2. `shield_sputter_j1r2`: **FIX FIRST** (0/4 usable, re-roll 4 takes; `"magnetic hum"` + `"field power"` triggered a continuous 50 Hz European AC mains transformer buzz with no 3-beat stepping decay and a flat `fHi 0.81-0.84` hiss floor above 2 kHz).

---

## Summary Table (All 11 Rows)

| Row | Verdict | Pick | Runner-up | Reason |
|---|---|---|---|---|
| `death_tail_chorus_j1r2` | **PASS** | `t4` | `t1` | Deep continuous organic cavity collapse fading cleanly to silence (`end50 -83.5..-86.5 dB`, `t95 1.34-1.62 s`, `t99 1.76-2.09 s`), zero static (`t4` `>2k 0.4%`, `>6k 0.1%`, `cent 78 Hz` vs r1 `45-52% >6k`); needs `HP40` + `L/R` on all 4. |
| `death_run_chorus_j1r2` | **PASS** | `t2` | `t4` | Heavy muffled organic spine thuds with zero crackle (`>2k 0.0-0.1%`, `>6k 0.0%`, `86-94.5%` in `40-160 Hz` vs r1 `49-93.5% >6k`); `t2` mono-safe (`corr +0.91`, `med 72 Hz`, `t95 207 ms`), `t4` longest stepping run (`t95 256 ms`, `corr +0.83`, `lvl` up). |
| `chunk_cool_chorus_j1r2` | **PASS** | `t2` | `t4` | Muffled hollow Chorus slab knocks and damp low sinew settle (`0.0% >2k`, `0.0% >6k` on all 4 vs r1 `11-47% >6k`); `t2` `corr +0.58`, `med 52 Hz`, `t95 761 ms`, `end50 -82.0 dB`; `t4` `99.9%` in `40-160 Hz`, `0.1% <40 Hz`; needs `HP40` and level-match down. |
| `hulk_vent_chorus_j1r2` | **PASS** | `t4` | `t3` | Zero human sigh/voice (100% cured r1 exhale bug), `0.0% >2k` and `0.0% >6k` on all 4; `t4` full damp cavity sag (`corr +0.82`, `med 59 Hz`, `94.9%` in `40-160 Hz`, `t95 611 ms`), `t3` smooth longer groan (`corr +0.68`, `med 118 Hz`, `t95 701 ms`, `end50 -84.1 dB`). |
| `death_vent_ithar_j1r2` | **PASS** | `t4` | `t2` | Clean hollow optical-crystal chamber pitch drops (`0.0% >2k`, `0.0% >6k` on all 4 vs r1 `73-89% >6k` spray); `t4` mono-safe (`corr +0.88`, `med 163 Hz`, `59.3%` in `160-500 Hz`, `t95 341 ms`), `t2` punchier drop (`corr +0.75`, `med 122 Hz`, `t95 164 ms`). |
| `death_run_ithar_j1r2` | **PASS** | `t4` | `t2` | Zero glass crackle (`0.0% >2k`, `0.0% >6k` on all 4 vs r1 `43-76.5% >6k`); `t4` rounded thick-glass bowl knocks (`corr +0.69`, `med 229 Hz`, `48.2%` in `160-500 Hz`), `t2` longest 4-5 knock run (`t95 296 ms`, `corr +0.58`, needs `HP40` + `lvl` up from `-29.8 dB`). |
| `hulk_vent_ithar_j1r2` | **PASS** | `t4` | `t2` | Zero steam hiss or 8 kHz whistle (`0.0% >2k`, `0.0% >6k`, `corr +1.00` on all 4 vs r1 `15-98% >6k`); `t4` (`575 Hz`, `t95 344 ms`) and `t2` (`612 Hz`, `t95 429 ms`, `lvl` up) share a cohesive damped crystal-resonator voice (`t3` is a clean `118 Hz` deep tube alt). |
| `hit_heavy_debris_j1r2` | **FIX FIRST** | `t2` (1 keeper) | `none` | `t2` is a clean muffled bulkhead settle (`0.0% >2k`, `cent 348 Hz`, 5 dull thuds, `lvl` up +12 dB), but `t1`/`t3`/`t4` have ringing metal-pipe/wrench clangs (`>2k 15.5-40.0%`, `pk>1k 1.12-3.06 kHz`, `cent 898-1595 Hz`) that survive LP1200 and clash with `imp_metal_heavy`; keep `t2`, re-roll 3 takes. |
| `shield_sputter_j1r2` | **FIX FIRST** | `none` | `none` | All 4 takes are a continuous 50 Hz AC mains transformer buzz (`topF 50/150/250/350 Hz`) with no 3-beat stepping decay (`t2`/`t3` clip at `-44.1`/`-31.8 dB`) plus a flat broadband hiss floor (`fHi 0.81-0.84`, `-38.2..-51.3 dBFS >2k`); re-roll 4 takes without `"magnetic hum"` or `"field power"`. |
| `death_vent_chorus_j1r2` | **PASS** | `r2 t2` | `r2 t3` (with `r1 t2`) | All 3 top-up takes are clean, zero-static (`0.0% >2k`, `0.0% >6k`), zero-breath muffled organic sac thumps (`95.3-99.8%` in `40-160 Hz`, `med 105-113 Hz`, `end50 -83.6..-84.9 dB`), filling a complete 4-take pool with r1 keeper `t2` (`med 46 Hz`, `lvl` up ~9 dB). |
| `lance_charge_deathless_nlance_j1r2` | **PASS** | `r2 t2` | `r1 t2` | Zero latch clicks (cured r1 `"lock"` trap); `r2 t2` is pure cold dark-alloy monolith tightening (`corr +1.00`, `med 141 Hz`, `0.0% <40 Hz`, `0.2% >2k`, `0.0% >6k`) matching `r1 t2` and live `wep_eclipse_nlance`; `r2 t1`/`t3` need `LP3k` to strip a faint 6.0 kHz sheen (`0.7-1.0% >6k`). |

---

## Row-by-Row Details

Mastering flags noted below: `HP40` = 40 Hz 2-pole high-pass (default in `master_keepers.py`); `LP8k` = standard 8 kHz soft top; `LP3k` = 3 kHz low-pass for faint tonal 6 kHz sheen; `L/R` = single channel before mono fold (`corr < 0.5`); `trim Xms` = head trim to onset; `lvl` = gain match to cue target; `fade 30ms` = clean tail fade-out.

### 1. `death_tail_chorus_j1r2` (`death_tail` variant `chorus`, 4.0 s)
- **Verdict:** **PASS**
- **Pick:** `t4` | **Runner-up:** `t1` (usable pool: `t4, t1, t3, t2`)
- **Measurements:**
  - `t1`: `pk -2.5 dBFS`, `rms -19.2 dB`, `end50 -83.5 dB`, `NF -136.7 dB`, `onset 115 ms`, `t95 1618 ms` (`t99 2.09 s`), `corr +0.33`, `<40 67.3%`, `40-160 21.0%`, `160-500 9.6%`, `>2k 1.3%`, `>6k 0.2%`, `>8k 0.0%`, `cent 121 Hz`, `med 15 Hz` (after `HP40`: `63.5%` in `40-160 Hz`, `>2k 3.8%`, `>6k 0.5%`).
  - `t2`: `pk -3.2 dBFS`, `rms -20.1 dB`, `end50 -86.5 dB`, `NF -136.3 dB`, `onset 130 ms`, `t95 1456 ms` (`t99 1.77 s`), `corr +0.27`, `<40 35.2%`, `40-160 32.6%`, `160-500 24.6%`, `>2k 5.3%`, `>6k 1.2%`, `>8k 0.2%`, `cent 334 Hz`, `med 92 Hz` (after `HP40`: `50.3%` in `40-160 Hz`, `>2k 8.2%`, `>6k 1.8%`).
  - `t3`: `pk -1.8 dBFS`, `rms -19.0 dB`, `end50 -84.8 dB`, `NF -87.7 dB`, `onset 60 ms`, `t95 1342 ms` (`t99 1.76 s`), `corr +0.14`, `<40 45.1%`, `40-160 24.2%`, `160-500 25.6%`, `>2k 1.4%`, `>6k 0.3%`, `>8k 0.1%`, `cent 199 Hz`, `med 51 Hz`.
  - `t4`: `pk -1.3 dBFS`, `rms -19.4 dB`, `end50 -85.7 dB`, `NF -88.3 dB`, `onset 75 ms`, `t95 1487 ms` (`t99 1.91 s`), `corr +0.21`, `<40 62.8%`, `40-160 24.9%`, `160-500 11.5%`, `>2k 0.4%`, `>6k 0.1%`, `>8k 0.0%`, `cent 78 Hz`, `med 30 Hz` (after `HP40`: `68.7%` in `40-160 Hz`, `>2k 0.9%`, `>6k 0.1%`).
- **Ear notes:** Total fix from r1 (`45-52% >6k` white-noise hiss on `t3/t4`, `<1%` low body on `t1/t2`). All 4 takes read as massive, cavernous organic membrane cavities collapsing inward and settling smoothly past 3.0 s (`-53..-58 dB` at 3.0 s, matching r1 PASS `death_tail_ithar` `t95 1.36-1.91 s`) into dead silence (`end50 -83.5..-86.5 dB`). `t4` is the cleanest and deepest with zero airy texture; `t1` has the longest tail (`t99 2.09 s`); `t3` is a warm organic cavity groan; `t2` has slightly more wet upper-mid texture (softened cleanly by `LP8k`).
- **Mastering:** `HP40` + `L/R` on all 4 takes (`corr +0.14..+0.33`), `LP8k` on `t2`, `trim 60-120 ms` to onset.

### 2. `death_run_chorus_j1r2` (`death_run` variant `chorus`, 0.8 s; wired `duration: 0.72`)
- **Verdict:** **PASS**
- **Pick:** `t2` | **Runner-up:** `t4` (usable pool: `t2, t4, t1, t3`)
- **Measurements:**
  - `t1`: `pk -1.5 dBFS`, `rms -19.3 dB`, `end50 -64.7 dB`, `NF -64.7 dB`, `onset 0 ms`, `t95 227 ms`, `corr +0.12`, `<40 5.5%`, `40-160 88.9%`, `160-500 5.4%`, `>2k 0.1%`, `>6k 0.0%`, `cent 95 Hz`, `med 81 Hz`, 4 peaks (`25, 95, 150, 205 ms`).
  - `t2`: `pk -2.1 dBFS`, `rms -21.1 dB`, `end50 -68.4 dB`, `NF -68.4 dB`, `onset 0 ms`, `t95 207 ms`, `corr +0.91`, `<40 9.8%`, `40-160 86.9%`, `160-500 3.1%`, `>2k 0.0%`, `>6k 0.0%`, `cent 83 Hz`, `med 72 Hz`.
  - `t3`: `pk -0.4 dBFS`, `rms -15.8 dB`, `end50 -59.0 dB`, `NF -59.0 dB`, `onset 10 ms`, `t95 158 ms`, `corr +0.97`, `<40 13.0%`, `40-160 86.0%`, `160-500 1.0%`, `>2k 0.0%`, `>6k 0.0%`, `cent 63 Hz`, `med 59 Hz`.
  - `t4`: `pk -7.1 dBFS`, `rms -21.8 dB`, `end50 -56.7 dB`, `NF -56.7 dB`, `onset 30 ms`, `t95 256 ms`, `corr +0.83`, `<40 0.1%`, `40-160 94.5%`, `160-500 5.4%`, `>2k 0.0%`, `>6k 0.0%`, `cent 77 Hz`, `med 63 Hz`, 3 stepping peaks (`120, 190, 240 ms`).
- **Ear notes:** Complete cure from r1's brittle 6-9 kHz twig/plastic crackle (`91-99.8% >2k`, `49-93.5% >6k`). All 4 takes deliver deep, dull, taut-hide muffled spine thuds with zero crackle (`dB>2k -53..-85 dBFS`). `t2` is immediate, clean, and mono-safe (`corr +0.91`); `t4` has the longest stepping run (`t95 256 ms`, `0.1% <40 Hz`); `t1` has the most distinct 4-thud ripple (needs `L/R`); `t3` is a heavier double-thud variation.
- **Mastering:** `L/R` on `t1`, `lvl` up ~4-5 dB + `trim 30 ms` on `t4`, `-0.6 dB` peak trim on `t3`.

### 3. `chunk_cool_chorus_j1r2` (`chunk_cool` variant `chorus`, 1.5 s; wired `duration: 1.5`)
- **Verdict:** **PASS**
- **Pick:** `t2` | **Runner-up:** `t4` (usable pool: `t2, t4, t3, t1`)
- **Measurements:**
  - `t1`: `pk -0.5 dBFS`, `rms -14.6 dB`, `end50 -84.5 dB`, `NF -86.0 dB`, `onset 30 ms`, `t95 825 ms`, `corr -0.07`, `<40 64.5%`, `40-160 35.5%`, `160-500 0.0%`, `>2k 0.0%`, `>6k 0.0%`, `cent 57 Hz`, `med 37 Hz`.
  - `t2`: `pk -0.5 dBFS`, `rms -14.2 dB`, `end50 -82.0 dB`, `NF -68.1 dB`, `onset 10 ms`, `t95 761 ms`, `corr +0.58`, `<40 21.1%`, `40-160 78.0%`, `160-500 0.8%`, `>2k 0.0%`, `>6k 0.0%`, `cent 58 Hz`, `med 52 Hz`.
  - `t3`: `pk -3.2 dBFS`, `rms -17.1 dB`, `end50 -81.9 dB`, `NF -70.9 dB`, `onset 10 ms`, `t95 726 ms`, `corr +0.07`, `<40 34.5%`, `40-160 65.3%`, `160-500 0.1%`, `>2k 0.0%`, `>6k 0.0%`, `cent 62 Hz`, `med 74 Hz`.
  - `t4`: `pk -1.3 dBFS`, `rms -14.4 dB`, `end50 -75.6 dB`, `NF -58.1 dB`, `onset 30 ms`, `t95 590 ms`, `corr +0.43`, `<40 0.1%`, `40-160 99.9%`, `160-500 0.0%`, `>2k 0.0%`, `>6k 0.0%`, `cent 59 Hz`, `med 54 Hz`.
- **Ear notes:** Complete turnaround from r1's tiny 3.6-4.8 kHz insect crackle ticks (`78-89% >2k`, `11.4-47.2% >6k`). All 4 takes are zero-static (`dB>2k -78..-82 dBFS`) muffled hollow organic slab knocks and damp low sinew groans settling cleanly to silence. `t2` has the best balance and mono correlation (`corr +0.58`, `t95 761 ms`); `t4` has zero sub-40 rumble waste (`99.9%` in `40-160 Hz`).
- **Mastering:** `HP40` on all 4 (removes `21-64.5% <40 Hz` on `t1-t3`), `L/R` on `t1, t3` (optional `t4`), level-match down to quiet `chunk_cool` target (raw `-14.2..-17.1 dB` RMS is hot).

### 4. `hulk_vent_chorus_j1r2` (`hulk_vent` variant `chorus`, 1.2 s; wired `duration: 1.15`)
- **Verdict:** **PASS**
- **Pick:** `t4` | **Runner-up:** `t3` (usable pool: `t4, t3, t1, t2`)
- **Measurements:**
  - `t1`: `pk -1.6 dBFS`, `rms -13.5 dB`, `end50 -82.4 dB`, `NF -82.4 dB`, `onset 30 ms`, `t95 628 ms`, `corr +0.12`, `<40 51.8%`, `40-160 47.9%`, `160-500 0.3%`, `>2k 0.0%`, `>6k 0.0%`, `cent 67 Hz`, `med 39 Hz`.
  - `t2`: `pk -6.3 dBFS`, `rms -18.2 dB`, `end50 -75.6 dB`, `NF -75.6 dB`, `onset 80 ms`, `t95 659 ms`, `corr -0.27`, `<40 0.0%`, `40-160 99.9%`, `160-500 0.1%`, `>2k 0.0%`, `>6k 0.0%`, `cent 106 Hz`, `med 100 Hz`.
  - `t3`: `pk -5.5 dBFS`, `rms -17.9 dB`, `end50 -84.1 dB`, `NF -84.1 dB`, `onset 35 ms`, `t95 701 ms`, `corr +0.68`, `<40 1.8%`, `40-160 98.2%`, `160-500 0.0%`, `>2k 0.0%`, `>6k 0.0%`, `cent 98 Hz`, `med 118 Hz`.
  - `t4`: `pk -2.7 dBFS`, `rms -16.0 dB`, `end50 -77.5 dB`, `NF -78.2 dB`, `onset 25 ms`, `t95 611 ms`, `corr +0.82`, `<40 1.5%`, `40-160 94.9%`, `160-500 3.6%`, `>2k 0.0%`, `>6k 0.0%`, `cent 83 Hz`, `med 59 Hz`.
- **Ear notes:** 100% eliminated the r1 literal human-mouth sighing bug! Zero voice, zero breath, zero static (`0.0% >2k`, `dB>2k -77..-83 dBFS`) across all 4 takes. Every take sounds like a heavy, damp organic ship cavity sagging and settling into silence. `t4` is the richest and best mono-correlated (`corr +0.82`, `med 59 Hz`); `t3` is slightly longer and super smooth (`t95 701 ms`, `end50 -84.1 dB`, `corr +0.68`).
- **Mastering:** Mandatory `L/R` on anti-phase `t2` (`corr -0.27`) + `trim 80 ms`; `HP40` + `L/R` on `t1` (`51.8% <40 Hz`, `corr +0.12`).

### 5. `death_vent_ithar_j1r2` (`death_vent` variant `ithar`, 0.6 s; wired `duration: 0.5`)
- **Verdict:** **PASS**
- **Pick:** `t4` | **Runner-up:** `t2` (usable pool: `t4, t2, t1, t3`)
- **Measurements:**
  - `t1`: `pk -6.6 dBFS`, `rms -27.2 dB`, `end50 -70.9 dB`, `NF -70.9 dB`, `onset 20 ms`, `t95 176 ms`, `corr +0.41`, `<40 0.1%`, `40-160 47.2%`, `160-500 52.7%`, `>2k 0.0%`, `>6k 0.0%`, `cent 167 Hz`, `med 179 Hz`.
  - `t2`: `pk -2.6 dBFS`, `rms -16.9 dB`, `end50 -68.7 dB`, `NF -68.7 dB`, `onset 25 ms`, `t95 164 ms`, `corr +0.75`, `<40 0.0%`, `40-160 98.9%`, `160-500 1.1%`, `>2k 0.0%`, `>6k 0.0%`, `cent 124 Hz`, `med 122 Hz`.
  - `t3`: `pk -4.6 dBFS`, `rms -22.2 dB`, `end50 -65.2 dB`, `NF -65.2 dB`, `onset 20 ms`, `t95 198 ms`, `corr +0.03`, `<40 0.1%`, `40-160 20.0%`, `160-500 79.9%`, `>2k 0.0%`, `>6k 0.0%`, `cent 187 Hz`, `med 201 Hz`.
  - `t4`: `pk -3.1 dBFS`, `rms -18.7 dB`, `end50 -56.8 dB`, `NF -56.8 dB`, `onset 35 ms`, `t95 341 ms`, `corr +0.88`, `<40 0.0%`, `40-160 40.7%`, `160-500 59.3%`, `>2k 0.0%`, `>6k 0.0%`, `cent 156 Hz`, `med 163 Hz`.
- **Ear notes:** Complete cure from r1's 9-11 kHz aerosol static (`73-89% >6k`). All 4 takes are pure, zero-static (`dB>2k -79..-88 dBFS`) rounded hollow optical-crystal chamber hums dropping smoothly in pitch, unmistakably Glasswright. `t4` fills the 0.5 s cue best (`t95 341 ms`, `corr +0.88`, `med 163 Hz`); `t2` is punchier and deeper (`corr +0.75`, `med 122 Hz`); `t1` and `t3` have crisp hollow crystal pitch drops in `160-500 Hz`.
- **Mastering:** `L/R` on `t3` (`corr +0.03`) and `t1` (`corr +0.41`), `lvl` up ~8-10 dB on `t1`, `trim 20-35 ms`.

### 6. `death_run_ithar_j1r2` (`death_run` variant `ithar`, 0.8 s; wired `duration: 0.72`)
- **Verdict:** **PASS**
- **Pick:** `t4` | **Runner-up:** `t2` (usable pool: `t4, t2, t3, t1`)
- **Measurements:**
  - `t1`: `pk -15.0 dBFS`, `rms -33.8 dB`, `end50 -83.9 dB`, `NF -83.9 dB`, `onset 0 ms`, `t95 192 ms`, `corr +0.16`, `<40 6.2%`, `40-160 79.9%`, `160-500 11.9%`, `>2k 0.0%`, `>6k 0.0%`, `cent 119 Hz`, `med 72 Hz`.
  - `t2`: `pk -13.4 dBFS`, `rms -29.8 dB`, `end50 -79.6 dB`, `NF -79.6 dB`, `onset 0 ms`, `t95 296 ms`, `corr +0.58`, `<40 35.6%`, `40-160 49.9%`, `160-500 12.0%`, `>2k 0.0%`, `>6k 0.0%`, `cent 111 Hz`, `med 43 Hz`, 4-5 stepped peaks (`45..375 ms`).
  - `t3`: `pk -1.6 dBFS`, `rms -25.7 dB`, `end50 -70.7 dB`, `NF -70.7 dB`, `onset 0 ms` (main knock at `155 ms`), `t95 186 ms`, `corr +0.94`, `<40 1.3%`, `40-160 25.5%`, `160-500 52.2%`, `500-2k 20.9%`, `>2k 0.0%`, `>6k 0.0%`, `cent 353 Hz`, `med 271 Hz`.
  - `t4`: `pk -5.1 dBFS`, `rms -25.8 dB`, `end50 -63.9 dB`, `NF -63.9 dB`, `onset 0 ms`, `t95 157 ms`, `corr +0.69`, `<40 2.3%`, `40-160 44.3%`, `160-500 48.2%`, `500-2k 5.1%`, `>2k 0.0%`, `>6k 0.0%`, `cent 236 Hz`, `med 229 Hz`.
- **Ear notes:** Complete cure from r1's painful 5.5-8.2 kHz cellophane glass-crackle (`95-99.6% >2k`, `43-76.5% >6k`). All 4 takes have `0.0% >2k` (`dB>2k -71..-82 dBFS`) and zero kitchen-glass tinkle or shatter. `t4` delivers unmistakable heavy rounded optical-glass bowl knocks at good raw level (`corr +0.69`, `med 229 Hz`); `t2` delivers the longest stepped multi-knock run (`t95 296 ms`, `corr +0.58`, 4-5 muffled knocks) once raised in gain and high-passed; `t3` is a super clean heavy optical-glass knock (`corr +0.94`, single main hit at `155 ms`); `t1` is a quiet dual muted knock.
- **Mastering:** `HP40` + `lvl` up ~10-12 dB on `t2` and `t1` (raw `-29.8/-33.8 dB` RMS, noise floors `-80/-84 dB` stay clean after gain), `L/R` on `t1`, `trim 130 ms` on `t3`.

### 7. `hulk_vent_ithar_j1r2` (`hulk_vent` variant `ithar`, 1.2 s; wired `duration: 1.15`)
- **Verdict:** **PASS**
- **Pick:** `t4` | **Runner-up:** `t2` (usable cohesive crystal pool: `t4, t2, t1`; plus `t3` as clean low-register alternate)
- **Measurements:**
  - `t1`: `pk -6.3 dBFS`, `rms -25.3 dB`, `end50 -84.1 dB`, `NF -85.0 dB`, `onset 0 ms`, `t95 223 ms`, `corr +1.00`, `500-2k 98.6%`, `>2k 0.0%`, `>6k 0.0%`, `cent 603 Hz`, `med 607 Hz`.
  - `t2`: `pk -12.8 dBFS`, `rms -28.1 dB`, `end50 -83.5 dB`, `NF -86.7 dB`, `onset 0 ms`, `t95 429 ms`, `corr +1.00`, `500-2k 99.5%`, `>2k 0.0%`, `>6k 0.0%`, `cent 609 Hz`, `med 612 Hz`.
  - `t3`: `pk -6.2 dBFS`, `rms -18.4 dB`, `end50 -79.6 dB`, `NF -79.6 dB`, `onset 55 ms`, `t95 518 ms`, `corr +1.00`, `40-160 100.0%`, `>2k 0.0%`, `>6k 0.0%`, `cent 118 Hz`, `med 118 Hz`.
  - `t4`: `pk -5.2 dBFS`, `rms -19.3 dB`, `end50 -85.2 dB`, `NF -86.2 dB`, `onset 80 ms`, `t95 344 ms`, `corr +1.00`, `500-2k 100.0%`, `>2k 0.0%`, `>6k 0.0%`, `cent 575 Hz`, `med 575 Hz`.
- **Ear notes:** Complete cure from r1's 4.5-10.7 kHz steam hiss (`15-98% >6k`) and 8 kHz whistle. Every take is pure mono-safe (`corr +1.00`), zero-static (`0.0% >2k`, `dB>2k -66..-86 dBFS`), fading smoothly to silence (`end50 -79.6..-85.2 dB`). `t4` (`575 Hz`), `t2` (`612 Hz`), and `t1` (`607 Hz`) share a cohesive, haunting damped singing-crystal resonator voice unmistakably tied to Glasswrights; `t3` (`118 Hz`, `t95 518 ms`) is equally clean and sits 2.3 octaves deeper like a dark hollow glass tube. Note for Ryan/wiring: keep `t4, t2, t1` together if you want consistent register across random takes, or include `t3` if the darker low-tube variation is desired.
- **Mastering:** `lvl` up ~8-9 dB on `t2` and ~6 dB on `t1`; `trim 55-80 ms` on `t3/t4`.

### 8. `hit_heavy_debris_j1r2` (`hit_heavy` base delayed debris layer, 0.8 s; delayed `0.35 s` after `imp_metal_heavy`)
- **Verdict:** **FIX FIRST** (keep `r2 t2` as keeper #1; re-roll 3 takes)
- **Pick:** `t2` (only usable take) | **Runner-up:** `none`
- **Measurements:**
  - `t1`: `pk -10.2 dBFS`, `rms -32.2 dB`, `end50 -63.5 dB`, `NF -63.5 dB`, `onset 0 ms`, `t95 168 ms`, `corr +0.17`, `40-160 25.2%`, `160-500 19.7%`, `>2k 40.0%`, `>6k 0.6%`, `cent 1487 Hz`, `med 695 Hz`, `pk>1k 3064 Hz`.
  - `t2`: `pk -15.1 dBFS`, `rms -33.7 dB`, `end50 -74.9 dB`, `NF -74.9 dB`, `onset 0 ms`, `t95 238 ms`, `corr +0.41`, `40-160 31.2%`, `160-500 42.0%`, `500-2k 23.2%`, `>2k 0.0%`, `>6k 0.0%`, `dB>2k -81.3 dBFS`, `cent 348 Hz`, `med 428 Hz`, 5 dull thuds (`15, 75, 130, 185, 240 ms`).
  - `t3`: `pk -4.4 dBFS`, `rms -27.2 dB`, `end50 -77.4 dB`, `NF -77.4 dB`, `onset 0 ms`, `t95 206 ms`, `corr +0.24`, `40-160 27.6%`, `160-500 19.1%`, `>2k 15.5%`, `>6k 0.3%`, `cent 898 Hz`, `med 594 Hz`, `pk>1k 1122 Hz`.
  - `t4`: `pk -7.6 dBFS`, `rms -30.5 dB`, `end50 -77.0 dB`, `NF -77.0 dB`, `onset 0 ms`, `t95 178 ms`, `corr +0.29`, `40-160 11.3%`, `160-500 8.3%`, `>2k 35.4%`, `>6k 0.7%`, `cent 1595 Hz`, `med 989 Hz`, `pk>1k 2880 Hz`.
  - Live baselines for comparison: `imp_metal_heavy_0/1` (`>2k 10.8-18.6%`, `cent 725-1125 Hz`), `old_debris_0/1` (`>2k 0.4-1.3%`, `cent 72-507 Hz`).
- **Ear notes:** `t2` is genuinely awesome once boosted +12 dB (`0.0% >2k`, `cent 348 Hz`, 5 dark muffled iron bulkhead thuds, zero ring, zero static, `L/R` for `corr +0.41`). However, `t1`, `t3`, and `t4` all violate the prompt's `"zero clinking, zero metallic pings"`: each carries bright, narrow ringing metal-pipe/wrench clanks (`>2k 15.5-40.0%`, `pk>1k 1122-3064 Hz`, `cent 898-1595 Hz`), brighter than `imp_metal_heavy` and far brighter than `old_debris_0/1` (`0.4-1.3% >2k`). Tested a 2-pole `lowpass=f=1200` remaster on `t3` and `t4` by ear: the 608-1122 Hz bell/pipe partials still ring audibly as metallic clanks, so remastering does not save `t1/t3/t4`. Because `hit_heavy` plays constantly across three metal factions (RULEBOOK 8.4 needs 4 takes), 1 keeper is not enough to pass.
- **Concrete fix (prompt change, 3 takes to fill pool beside keeper `r2 t2`):** Drop `"steel hull plates"`, `"bulkhead girders"`, and `"iron"` (metallic pipe-ring trigger in ElevenLabs v3). Use: `"Three or four heavy muffled low-frequency structural thuds and dull rumbling debris settling inside a massive armoured ship hull over 0.7 seconds after a hit. Heavily damped dark rumble strictly under 450 Hz thinning smoothly to silence, quiet post-impact settle with no primary blast, no metal clang, no pipe ring, no clinking, no bells. No static, no crackle, no sputter, no shrill or harsh high end."`

### 9. `shield_sputter_j1r2` (`shield_sputter`, 0.6 s; replaces `arc` + `patterShield` on shields under 25% HP)
- **Verdict:** **FIX FIRST** (0/4 usable; re-roll 4 takes)
- **Pick:** `none` | **Runner-up:** `none`
- **Measurements:**
  - `t1`: `pk -3.0 dBFS`, `rms -17.2 dB`, `end50 -64.7 dB`, `NF -64.7 dB`, `onset 25 ms`, `t95 381 ms`, `corr +1.00`, `40-160 49.7%`, `160-500 38.3%`, `>2k 0.3%`, `>6k 0.2%`, `dB>2k -42.3 dBFS`, `dB>6k -44.7 dBFS`, `cent 246 Hz`, `med 151 Hz`, `fHi 0.84`, `topF [149, 50, 250, 350 Hz]`.
  - `t2`: `pk -4.8 dBFS`, `rms -17.7 dB`, `end50 -44.1 dB`, `NF -44.3 dB`, `onset 40 ms`, `t95 433 ms`, `corr +0.98`, `40-160 49.0%`, `160-500 38.9%`, `>2k 0.9%`, `>6k 0.5%`, `dB>2k -38.2 dBFS`, `dB>6k -40.8 dBFS`, `cent 302 Hz`, `med 152 Hz`, `fHi 0.84`, `topF [249, 149, 50, 349 Hz]`.
  - `t3`: `pk -11.2 dBFS`, `rms -22.5 dB`, `end50 -31.8 dB`, `NF -97.6 dB`, `onset 60 ms`, `t95 503 ms`, `corr +1.00`, `40-160 57.1%`, `160-500 39.1%`, `>2k 0.1%`, `>6k 0.1%`, `dB>2k -51.3 dBFS`, `dB>6k -53.4 dBFS`, `cent 209 Hz`, `med 149 Hz`, `fHi 0.84`, `topF [50, 149, 350, 250 Hz]`.
  - `t4`: `pk -9.4 dBFS`, `rms -25.4 dB`, `end50 -55.8 dB`, `NF -55.8 dB`, `onset 35 ms`, `t95 459 ms`, `corr +0.96`, `40-160 48.3%`, `160-500 42.7%`, `>2k 0.7%`, `>6k 0.3%`, `dB>2k -47.0 dBFS`, `dB>6k -50.1 dBFS`, `cent 305 Hz`, `med 248 Hz`, `fHi 0.81`, `topF [148, 249, 50, 349 Hz]`.
- **Ear notes:** While far less harsh than r1's choppy static (`39-58% >2k`, `6-10% >6k`), all 4 r2 takes miss the cue in three ways: (1) `"magnetic hum"` + `"field power"` caused ElevenLabs v3 to generate a literal **50 Hz European AC mains transformer buzz** (exact odd harmonics `50, 150, 250, 350 Hz` on all 4 takes) that sounds like a faulty fluorescent ballast rather than a tactical starship barrier (cf. live `shield_hit_directorate_waveh_t4`); (2) none of the 4 takes deliver the requested 3 distinct stepping pulses (`t1` is one continuous flat-top 0.40 s drone `-14.6..-15.4 dB`, `t2` runs continuously and clips at `-44.1 dB`, `t3` swells louder and chops off at `-31.8 dB`, `t4` is one slight double-swell buzz); (3) all 4 carry a flat broadband high-end hiss floor (`fHi 0.81-0.84`, `-38.2..-44.7 dBFS >2k` on `t1/t2`). Tested `LP1500` + fade-out remaster on `t1` and `t2` by ear: even stripped of hiss, it still reads as a flat 50 Hz wall-outlet transformer hum, not a strained shield sputtering.
- **Concrete fix (prompt change, 4 takes):** Drop `"magnetic hum"` and `"field power"` (50 Hz mains-buzz trigger). Use: `"Three short, smooth, muffled low-mid resonant sci-fi barrier pulses between 220 and 550 Hz stepping downward in pitch and volume over 0.6 seconds, separated by tiny clean gaps, like a heavy starship deflector weakening after a hit. Warm rounded tonal decay fading cleanly to silence, close and centered. No 50 Hz hum, no AC transformer buzz, no electrical drone, no static, no crackle, no sputter, no shrill or harsh high end."`

### 10. `death_vent_chorus_j1r2` (`death_vent` variant `chorus`, 0.6 s; 3-take top-up beside r1 `t2`)
- **Verdict:** **PASS**
- **Pick:** `r2 t2` | **Runner-up:** `r2 t3` (complete 4-take pool: `r2 t2, r2 t3, r2 t1, r1 t2`)
- **Measurements:**
  - `r1 t2` (`death_vent_chorus_wavei_t2`, keeper): `pk -15.5 dBFS`, `rms -27.1 dB`, `end50 -68.8 dB`, `NF -68.8 dB`, `onset 40 ms`, `t95 450 ms`, `corr +0.55`, `<40 10.3%`, `40-160 81.1%`, `160-500 8.5%`, `>2k 0.0%`, `>6k 0.0%`, `cent 72 Hz`, `med 46 Hz`.
  - `r2 t1`: `pk -1.3 dBFS`, `rms -19.3 dB`, `end50 -84.8 dB`, `NF -87.8 dB`, `onset 20 ms`, `t95 116 ms`, `corr +0.67`, `<40 0.1%`, `40-160 99.8%`, `160-500 0.1%`, `>2k 0.0%`, `>6k 0.0%`, `cent 114 Hz`, `med 113 Hz`.
  - `r2 t2`: `pk -1.7 dBFS`, `rms -16.5 dB`, `end50 -83.6 dB`, `NF -83.6 dB`, `onset 20 ms`, `t95 173 ms`, `corr +0.71`, `<40 0.7%`, `40-160 98.6%`, `160-500 0.7%`, `>2k 0.0%`, `>6k 0.0%`, `cent 97 Hz`, `med 109 Hz`.
  - `r2 t3`: `pk -1.3 dBFS`, `rms -19.2 dB`, `end50 -84.9 dB`, `NF -84.9 dB`, `onset 35 ms`, `t95 140 ms`, `corr +0.47`, `<40 4.4%`, `40-160 95.3%`, `160-500 0.3%`, `>2k 0.0%`, `>6k 0.0%`, `cent 97 Hz`, `med 105 Hz`.
- **Ear notes:** 3/3 home run on the top-up! Replacing `"pressure"` / `"exhausting"` with `"sac thump"` / `"emptying"` + `"no breath"` gave three ultra-clean, zero-static (`0.0% >2k`, `dB>2k -79..-80 dBFS`), zero-breath damp organic sac thumps with virtually zero wasted `<40 Hz` infrasound. `r2 t2` has the fullest decay (`t95 173 ms`, `corr +0.71`) and sits right alongside `r2 t3`, `r2 t1`, and `r1 t2` (deeper slower sac vent) for a solid 4-take Chorus pool.
- **Mastering:** Level-match `r1 t2` up ~9 dB (`HP40` on `r1 t2`), optional `L/R` on `r2 t3` (`corr +0.47`), `trim 20-40 ms`.

### 11. `lance_charge_deathless_nlance_j1r2` (`lance_charge` variant `deathless.nlance`, 0.5 s; 3-take top-up beside r1 `t2`, wired `duration: 0.32`)
- **Verdict:** **PASS**
- **Pick:** `r2 t2` | **Runner-up:** `r1 t2` (complete 4-take pool: `r2 t2, r1 t2, r2 t1, r2 t3`)
- **Measurements:**
  - `r1 t2` (`lance_charge_deathless_nlance_wavei_t2`, keeper): `pk -0.7 dBFS`, `rms -15.3 dB`, `end50 -36.0 dB`, `NF -30.7 dB`, `onset 15 ms`, `t95 312 ms`, `corr +0.57`, `<40 19.8%`, `40-160 31.9%`, `160-500 46.6%`, `>2k 0.2%`, `>6k 0.0%`, `cent 170 Hz`, `med 139 Hz`.
  - `r2 t1`: `pk -1.4 dBFS`, `rms -10.4 dB`, `end50 -31.8 dB`, `NF -23.9 dB`, `onset 0 ms`, `t95 345 ms`, `corr +1.00`, `<40 0.0%`, `40-160 78.1%`, `160-500 19.6%`, `>2k 2.0%`, `>6k 0.7%`, `>8k 0.0%`, `dB>2k -27.3 dBFS`, `cent 257 Hz`, `med 128 Hz` (faint `6056 Hz` harmonic sheen `0.82%`).
  - `r2 t2`: `pk -0.8 dBFS`, `rms -11.8 dB`, `end50 -25.1 dB`, `NF -21.0 dB`, `onset 0 ms`, `t95 365 ms`, `corr +1.00`, `<40 0.0%`, `40-160 53.3%`, `160-500 46.0%`, `>2k 0.2%`, `>6k 0.0%`, `>8k 0.0%`, `dB>2k -38.7 dBFS`, `cent 198 Hz`, `med 141 Hz`.
  - `r2 t3`: `pk -6.4 dBFS`, `rms -16.6 dB`, `end50 -20.0 dB`, `NF -31.4 dB`, `onset 5 ms`, `t95 429 ms`, `corr +1.00`, `<40 0.0%`, `40-160 73.3%`, `160-500 25.4%`, `>2k 1.3%`, `>6k 1.0%`, `>8k 0.0%`, `dB>2k -35.6 dBFS`, `cent 220 Hz`, `med 125 Hz` (faint `6017 Hz` harmonic sheen `0.97%`).
  - Live firing follow-up `wep_eclipse_nlance_0`: `med 265 Hz`, `cent 341 Hz`, `86.6%` in `160-500 Hz`, `0.0% >2k`.
- **Ear notes:** Dropping `"lock"` / `"seats"` completely eliminated the r1 gun-bolt latch click (`0/3` clicks). `r2 t2` is the standout pick: pure mono (`corr +1.00`), zero `<40 Hz` sub waste, cold hollow dark-alloy monolith tightening (`med 141 Hz`, `0.2% >2k`, `0.0% >6k`) that pairs seamlessly with `r1 t2` and hands off directly into `wep_eclipse_nlance_0`. `r2 t1` and `r2 t3` share the exact same cold monolith body (`corr +1.00`, `med 125-128 Hz`) with only a faint continuous 6.0 kHz metallic sheen (`0.7-1.0% >6k`, `0.0% >8k`) that a 3 kHz low-pass strips cleanly without touching the 100-350 Hz monolith core.
- **Mastering:** Apply `LP3k` (`lowpass=f=3000:poles=2`) on `r2 t1` and `r2 t3` to match `r2 t2` / `r1 t2` (`0.0% >6k`); `lvl` up ~5 dB on `r2 t3`; trim/fade all 4 takes with a 30 ms fade-out at `0.32 s` per `wiring_wavei.json`.

---

## Remaining Re-Roll List (Run 3: 2 Rows, 7 Takes)

1. `hit_heavy_debris` (0.8 s, **3 takes** beside keeper `hit_heavy_debris_j1r2_t2`): drop `"steel hull plates"`, `"bulkhead girders"`, and `"iron"` to avoid resonant 1.1-3.1 kHz pipe/wrench clanks.
2. `shield_sputter` (0.6 s, **4 takes**): drop `"magnetic hum"` and `"field power"` to avoid continuous 50 Hz AC mains transformer buzz + `fHi 0.81-0.84` hiss floor; ask for 3 distinct short muted downward harmonic pulses (220-550 Hz) with brief clean gaps.

### Two new ElevenLabs v3 prompt traps noted for `docs/playbooks/sound.md` section 2b (report note only)
- **"Steel plates", "girders", "iron" on quiet debris makes metallic pipe/wrench clanks.** Even with `"zero clinking, zero metallic pings"`, ElevenLabs v3 generates narrow 1.1-3.1 kHz ringing bell partials that survive a 1.2 kHz low-pass (`hit_heavy_debris_j1r2` `t1/t3/t4`). Use `"structural thuds and dull rumbling debris ... strictly under 450 Hz, no metal clang, no pipe ring, no bells"`.
- **"Magnetic hum" + "field power" makes a flat 50 Hz AC mains transformer buzz.** It removes pulse separation and adds a broadband hiss floor (`fHi 0.81-0.84`, `shield_sputter_j1r2` `t1-t4`). Ask for short, distinct resonant tonal pulses with clean gaps and explicitly forbid `"50 Hz hum, AC transformer buzz, electrical drone"`.
