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
