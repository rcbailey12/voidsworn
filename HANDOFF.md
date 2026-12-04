# Voidsworn: start page (the only required startup read)

## 0. Start here (true at main 587e60b1, Dec 3 2026 18:15 UTC; Board thread "Run the board Dec 3", handing off)

**Read next, only what your job needs.** docs/RULEBOOK.md wins on rules (.claude/rules/ holds 3.5 to 9). LOOP.md "The
seats". Rulings: open the R-numbered file in contrib/opus/findings/. Nothing under docs/archive/ is followed. **Order of
all open work and who owns what: contrib/opus/plans/backlog_path.md sections 0 and 0a (R498).**
**Board:** one Opus thread merges (2.1), swaps at milestones or about 12 h (R480). One reviewer per PR, two rounds at most
(R532). Muse may give an outside review of finished work, design especially (Ryan Dec 3 14:18 UTC); Neon is key visual
re-checks only (last account). Ryan's sign-off lets pictures and sounds merge (R536). Ruleset 28588337 needs All checks
and one approval, stale approvals dismissed; the Board merges with `gh api -X PUT .../pulls/N/merge -f merge_method=squash
-f sha=<head>` (admin bypass). Small fixes go on the branch, not a new run (R534).

**This page does not copy the queue.** Live state is the open PRs, each PR's newest Board comment, the issue bodies (the
runner reads only the "THIS IS THE JOB NOW" heading) and the roadmap. Full playtest after phases 0 to 3 plus finite
content (R515).

**PC (Remote Control session in the Board thread).** New root watcher since Dec 3 15:38 UTC; tools_live c469902b (main
30719591): staged GPU mode is live (a job books the GPU only for renders) and two GPU jobs can run side by side. GPU use
was 16.5 percent before staged; the RC is measuring the first staged jobs (sky 2662 r16 was the first). Smoke timeouts
are warnings now (PR 2867); issue 2864 stays open until a busy run shows one. Capture waiters wait for checked_push, then
All checks, then queue the capture staged and relay to pc-out-<issue>r<run>. Stopping a run needs Ryan's typed words;
2870 builds the one stop command (it must clear the running label too). 8 GB free-RAM floor; Codex lane count follows board\queue_max_lanes.txt and free RAM.

**Phase 0:** done except the 2698 three-death timing row (queued GPU-solo before 2851 r1). 2569 contrast moved to
lighting (R545): run 6 tunes render/look.gd and look_rim.gd, no paint; PR 2836 becomes the lighting PR.

**Effects merge order (hot file fx_death.gd):** 2826 (2533 r18 running: Glasswright debris, cracking, stray patch;
Sunward signed off by Ryan 17:27 UTC), then 2831 (2827 r9 running: heavy hit torn pocket, streak; r10 = Chorus debris in
the ship's own colours; death signed off 17:47 UTC) rebased on it (five files conflict), then 2824 (2822 r3 clips; it
now carries 2533 r16, never merge it first). Then 2863 (hits re-resolve contacts at play time) and 2866 (the one
interior owner for every faction but the Chorus, R544; Ryan 17:27 and 17:29 UTC: "one thread together").

**Ships:** 2851 r1 (per-faction surfaces, Base main, GPU-solo starter armed), then 2483 r9 (PR 2849 Bastion and Hearth;
re-check it against 2851's surfaces). Sky 2662 r16 (PR 2746): Sun size A/B and gradual lensing; Ryan signs off.

**Anchor overlay (Ryan Dec 3 17:56 UTC liked it as the shared tracker):** contrib/opus/pc/2861/anchor_overlay.bat (scene godot/bench/anchor_overlay.gd) shows
every fitted hit, gun, engine, RCS and light anchor on a ship at cameras 26, 60 and 170 with off-hull marks ringed. Effects, damage,
interior and exterior jobs that move anchors show it for their ships; rebuilt ships show 0 off the hull. It checks fitted anchors, not every live effect spawn: live
placement is 2863's play-time check.
**Pictures the Board owes Ryan (runs still going; deliver labelled crops when each capture relays):** 2533 r18, 2827 r9,
2822 r3 clips, sky r16, 2569 r6 before/after. **Waiting on Ryan now:** nothing.
**Board to-dos:** merge PR 2868 (R545, interiors owner, ruleset line); review 2869 (workflow edits, PC seat) and 2870;
close 2858 after tonight's janitor proof and 2777 after the staged numbers; a daily runner_timing_report.js run and GPU
job timing are still open (2792 follow-up); refresh the roadmap page (it still shows Nov 30).
