# Issue 3125: listening clips (run 1 plus Neon fix-first pass)

Each clip is the cue as wired, loudness-matched to -18 LUFS for an ear compare (the game's own trims set the real level).
No new paid takes; every sound below is an existing keeper or a cut of one.

Neon's ear review (contrib/neon/reviews/ear_3125_1206.md on neon/issue-3125-ear-r2) passed the scrape and failed the run 1
shield breaks (all sounded like the base) and the run 1 Hullbreaker vent (hiss). The `_r2` clips are the fix, built on
Neon's zero-credit recipes.

- shield_break_base_today: what Sunward, Meridian and Hullbreakers all hear today.
- shield_break_sunward_r2: energy break ducked (0.9, rate 0.72) under Sunward's forged-iron powerdown and crack keepers.
- shield_break_meridian_r2: energy break ducked (1.1, rate 0.9, tighter) with Meridian's machined crack and clean tail.
- shield_break_hullbreaker_r2: energy break ducked (0.8, rate 0.68) under Hullbreakers' rattling powerdown and tail.
  All three cut at 1.5 s. Measured average-spectrum similarity to the base: 0.87, 0.84, 0.91 (run 1 was 0.99 to 1.00;
  the Glasswright break is 0.84). Between factions 0.82 to 0.87.
- shield_break_glasswright_today: the existing prismatic break, unchanged, for reference.
- death_vent_hullbreaker_today: the generic metal vent Hullbreakers hear now.
- death_vent_hullbreaker_r2: new clip death_vent_hullbreaker_cut_t2.ogg, cut from the clean second half (0.48 to 1.05 s)
  of Ryan's hulk_vent_hullbreaker_waveh t2 keeper, pitched to 0.78, low shelf +8 dB at 200 Hz, low-pass 3.5 kHz,
  70 ms fade before 0.5 s. Above 6 kHz: 0.0 percent; below 250 Hz: 28 percent.
- death_vent_sunward_ref: the Sunward vent, for level and length reference.
- asteroid_scrape_t0 / _t1: Neon PASS; played once per rock hex a move flies over (0.6 gain for strike craft).

Caveat: the shield breaks now borrow each faction's death keepers, so a shield break shares a little of that faction's
death voice. A dedicated paid take per faction is the permanent fix if Ryan wants one.

## Run 2 (Dec 7 2026, Neon, R563): keep two, stage re-roll for three

Ryan's picks (17:43 UTC, board/1207/sound_picks_ryan/picks_1743.txt):
- Keep `shield_break_hullbreaker_r2` (`shield_break.variants.corsair`) and `death_vent_hullbreaker_r2` (`death_vent.variants.corsair`). Both stay wired in `godot/audio/cues.json`.
- Redo `shield_break_sunward`, `shield_break_meridian` ("almost sound like toilets flushing": no watery gurgle, swirl or drain character; crisp energy collapse in the family of the passed shield sounds) and `evt_asteroid_scrape`. The rejected r2 Sunward and Meridian shield-break mixes are removed from `godot/audio/cues.json` so both factions fall back to base `shd_break_energy` until Ryan picks from run 2.
- Staged re-roll (no paid calls run here): `contrib/opus/sound/elevenlabs_3125_r2.json` and `contrib/opus/sound/sound_3125_r2.bat` (4 takes each for `shield_break_sunward_3125r2`, `shield_break_meridian_3125r2`, `evt_asteroid_scrape_3125r2`; 12 takes, 17.6 s; dry run estimate 704 credits at 40/s, expected real charge about 195 credits at 11/s, hard stop 780). Dry run by default; `--live <output-folder>` runs ElevenLabs and relays to `voidsworn-relay-2` branch `pc-out-3125r2`.

## Run 3 (Dec 8 2026, Board): Ryan's redo picks wired

Ryan confirmed Neon's 18:17 picks on Dec 8 02:16 UTC ("yes agree"): `shield_break_sunward_3125r2_t3`, `shield_break_meridian_3125r2_t2`, `evt_asteroid_scrape_3125r2_t1` (relay voidsworn-relay-2 `pc-out-3125r2`, folder `sound_3125r2_01d5527e`).
Mastered with `master_keepers.py` and `contrib/opus/sound/keepers_3125_r3.json` (40 Hz high-pass, 8 kHz soft top, shield and event targets), wired by `contrib/opus/tools/sound/wire_3125.py`:
- `shield_break.variants.voidsworn` and `.hegemony`: new replace branches, level-matched to the base energy break both factions heard (layer g 2.174 and 2.204).
- `evt_asteroid_scrape`: base layer now the `evt_asteroid_scrape_r3` set at the old level (g 0.446). The old `evt_asteroid_scrape` set stays indexed, unused.
