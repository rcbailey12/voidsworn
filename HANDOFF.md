# Voidsworn: start page (the only required startup read)

## 0. Start here (true at main 54d5d7b2, Dec 6 2026 03:40 UTC; Board thread "Run the board Dec 4 PM", handing off)

**Read next, only what your job needs.** docs/RULEBOOK.md wins on rules (.claude/rules/ holds 3.5 to 9). LOOP.md "The
seats". Rulings: open the R-numbered file in contrib/opus/findings/. Nothing under docs/archive/ is followed. **Order of
all open work and who owns what: contrib/opus/plans/backlog_path.md sections 0 and 0a (R498).**
**Board:** one Opus thread merges (2.1), swaps at milestones or about 12 h (R480). One reviewer per PR, two rounds at most
(R532). Ruleset 28588337 needs All checks and one approval; the Board merges with `gh api -X PUT .../pulls/N/merge -f
merge_method=squash -f sha=<head>` (admin bypass). Small fixes go on the branch, not a new run (R534). A Board PR must not
say "Refs #N" for an issue with a queued Codex job (it blocks the run, exit 14).

**Ryan's standing test (Dec 4 20:12 UTC): everything is one model.** Damage, material, exterior, fine detail and weapons
come from the ship's own geometry, kit and hull finish, never a separate shader or paint standing in for shape.
R547: Ryan sees final cam 26/170 views of every ship before its final rebake. R551: plates and seams fit the hull.
**Dec 6 rulings (RULEBOOK 0.4, 0.12, 2.6, 2.7a, 3.14, 3.15):** R553 no per-ship triangle budget or target, detail scales up.
R554 graphics moonshot slice (Vigil vs Prism). R555 limits loosened: map sizes are minimums, look numbers warn and never fail,
Glasswright glass may refract. R556 every cap names a real reason or goes; pictures attach full-size close crops. R557 builds
and fixes go to Opus workers, Codex only for PC-lane jobs, DeepSeek keeps small exact fixes until its API credit runs out. R558 everything is one model. R559 no fast
mode for new Codex jobs.

**Who builds now (Ryan, Dec 6 00:37 and 01:35 UTC):** Opus is reset, so builds and fixes go to Opus worker threads
("yes opus for builds"); Codex is low (about 18 percent weekly), so keep it for jobs that need the PC lanes. Neon is back
and reviews every new visual result before Ryan sees it (Dec 6 00:59 UTC); the PC watcher board\neon_look_1206.ps1 starts
a Neon look on each relayed pilot by itself. Pattern this run: the issue body says "Owner: opus (run N)", the coordinator
starts a worker based on the codex/ branch tip, the worker pushes its own claude/ branch, the Board fast-forwards the
codex/ branch to it (git push origin FETCH_HEAD:refs/heads/codex/issue-N), and the PC queues the pilot or look by RC note.
Never push a codex/ branch while its PC job is queued: ship_job pins the tip and fails on a move.

**This page does not copy the queue.** Live state is the open PRs, each PR's newest Board comment, the issue bodies (the
runner reads only the "THIS IS THE JOB NOW" heading) and the roadmap.

**PC (Remote Control session in the Board thread; a new Board starts its own).** GPU slots 1 to 4 free (slot 2 reset on
Ryan's @PC words, Dec 6 02:44 UTC); C: about 88 GB free. GPU jobs take turns through a serial lock; waiters wait for a
green All checks on the pinned commit. PC deletes need Ryan's own line starting "@PC". He has not yet run
board\ALLOW_BOARD_AUTO2.bat (watcher restart and slot clears without him); don't ask again soon.

**In flight, Dec 6 03:40 UTC (each worker reports its sha to the Board thread):**
- 2908 Sunward break fire r6 (Opus worker; PR 2979). Ryan: run 4 was "a smokey firey haze". The r5 look (pc-out-2908r5)
  was hotter but cream, lobes floated off the cut, no soot. Brief in the issue.
- 2851 Vigil plating r19 (Neon recipe contrib/neon/reviews/sunward_and_fire_1206.md 1.4; Ryan: "Sunward needs to be
  improved, not return"). On codex/issue-2851 27467ca0; PC BENCH2851R19 queued (pc-out-2851r19). Meridian and Eclipse
  stay as approved.
- 2966 Sunward wreck insides r6 (Opus worker; PR 2969). r5 fixed the paint wash and blur Ryan saw.
- 2964 Glasswright weapons r9 (Opus worker; PR 2968): baked black UV margins and shadow acne on I8_37, I15_11 pylons.
- 1412 Picket H7 r7 (Opus worker; PR 2975): real flush plates, recessed intake. Cordon H8_23 approved (R547 OK in body).
- 1423 Eclipse battleship E15 r11 (Opus worker; PR 2978): free-standing dark hoop, no corrugation; full detail kept; dense-hull cost goes to the destruct proxy (R553).
- Not briefed yet, next for Opus workers: Neon sweep 2 FIX FIRST items on installed work (contrib/neon/reviews/
  visual_sweep2_1206.md: 2894 Chorus waxy, 2914 lattice nubs, 2483 Hammer/Hearth painted decals, 2827 Chorus wound, 2569
  crushed shadows). Parked: 3005 debrief text reflow. PR 2922 needs an A16 --bake after its main merge.

**Anchor overlay (Ryan Dec 3 17:56 UTC liked it as the shared tracker):** contrib/opus/pc/2861/anchor_overlay.bat (scene godot/bench/anchor_overlay.gd) shows
every fitted hit, gun, engine, RCS and light anchor on a ship at cameras 26, 60 and 170 with off-hull marks ringed. Effects, damage,
interior and exterior jobs that move anchors show it for their ships; rebuilt ships show 0 off the hull. It checks fitted anchors, not every live effect spawn: live
placement is 2863's play-time check.
**Waiting on Ryan now:** nothing. Show him each pilot only after its Neon look, one labelled picture with a card.
