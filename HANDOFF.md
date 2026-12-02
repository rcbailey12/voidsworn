# Voidsworn: start page (the only required startup read)

## 0. Start here (true at main b97f4280, Dec 2 2026 21:35 UTC; Board thread "Run the board Dec 2", handing off)

**Read next, only what your job needs.** docs/RULEBOOK.md wins on rules (.claude/rules/ holds 3.5 to 9). LOOP.md "The
seats". Rulings: search contrib/opus/FINDINGS.md for the R number; R536 is the newest row. Nothing under docs/archive/ is
followed. **Order of all open work and who owns what: contrib/opus/plans/backlog_path.md sections 0 and 0a (R498).**
**Board:** one Opus thread merges (2.1), swaps at milestones or about 12 h (R480). One reviewer per PR, two rounds at most
(R532); Muse does not review actual work (R528); Neon looks first at pictures and sounds when free, and Ryan's sign-off is
what lets them merge (R536). Auto-merge on green is on (R533); ruleset 28588337 needs one approval (stale approvals
dismissed; admin bypass for Board-opened claude/ PRs). Small fixes go on the branch, not a new run (R534).

**This page does not copy the queue.** Live state is the open PRs, each PR's newest Board comment, the issue bodies and
the roadmap (https://claude.ai/artifact/63mD7brsf5LFKYD1aoxBda). Full playtest after phases 0 to 3 plus finite content
(R515). Rough size left (Dec 2): about 60 to 75 agent runs, mostly GPU-bound ship and effects work.

**Three runner lessons from Dec 2.**
1. The PC runner reads ONLY the "## THIS IS THE JOB NOW" heading. Before queuing a chained run, promote it there and mark
   the old run "## Done"; a "NEXT: run N" section is never run. The queue skips a used run number silently: use a new one.
2. Runs that die in the 90 s preflight now retry once by themselves (2755, PR 2763 merged Dec 2 at beb6d57c; live once
   the PC refreshes its runner tools). A PR that opens after the push's checks started (All checks fails "No open PR
   was verified") is rerun on its own by auto_pr.yml's late-pr job (Board PR, Dec 3). Keep dispatching checks.yml by
   hand until one late-opened PR goes green without it, then close 2755.
3. Local checks are now a quick smoke (2731, merged); GitHub runs the full suite. A job takes about 25 minutes.

**Phase 0 (last checks, all on the PC GPU, in order):** contrast pilots 2569 (rendering; then one labelled picture per
hull to Ryan), the 2698 death-vent sheet on PR 2703 at ee3ae0b7 (cameras 170, 60, 26; then Ryan), the 2655 cold-load
run 6 on PR 2735 at 341bbf0f (Neon APPROVED; merge on a passing receipt, then close 2466, 2655 and PR 2494), the 2698
three-death timing row (scene_gate modes base,deaths vs main), then 2761 (weapon wave 2 atlases). Then the bug-only
smoke exe.

**Open fix runs (Dec 2 evening):** 2503 run 4 (Neon's four blockers on PR 2749; then Neon re-check and the D21_23
proof), 2737 run 4 (PR 2754 size ladder), 2662 run 7 (sky, Neon review on PR 2746; then the look-dev sheet to Ryan),
2732 run 2 (screen text mockups R2 on PR 2751; then Ryan's pick), 2392 run 4 (DeepSeek, Chorus colour on PR 2689),
2621 run 9 (install the approved Glasswright admirals), 2533 run 3 (wire the pilot layers), 2483 run 5 (build Sunward
Hammer and Hearth G, GPU), 2755 run 2, 2721, and new jobs 2769 (bosses in a real CI battle), 2770 (size law on the real
pack), 2771 (PC watchdog fails on script errors; 2676 plan item 2; item 3, the look bench, follows it).
**Board to-dos:** wire 2756's changed-area switch in checks.yml after reading its replay table; apply any checks.yml
edits named in PR 2772's body (issue 2767).

**Waiting on Ryan:** the contrast pilots and death-vent sheets when they land; sky look-dev; screen text pick. GPU vs cloud (Ryan Dec 2 21:28 and 21:29 UTC):
use the PC GPU when it is free or the cloud would be too slow for that item; when the GPU queue is backed up (many
hours of heavy work) and an item is quick on cloud CPU (ship geometry, exports, checks, plain bakes), do it in a cloud
thread. Pair light GPU jobs when memory allows; timing runs stay solo. No rented cloud GPU.

**PC.** Ryan Dec 2 21:19 UTC: no RAM upgrade (32 GB). The PC free-RAM floor is a Board setting, not his ruling, and the scripts disagree today (queue and watcher 8 GB, ramp and runner 6 GB); one number waits on his pick, and after the Dec 2 Codex reset
cut lane usage and keep the GPU queue full first. Disk about 100 GB free; the janitor aims for about 400 GB (R505).
Defender skips Downloads\voidsworn_test. OneDrive, NZXT CAM, ChatGPT and Discord were closed Dec 2 to free memory
(Desktop has ONEDRIVE_NZXT_ON.bat). Stopping processes or changing settings needs Ryan's own typed words. The new Board
subscribes to every open Neon PR and asks the Remote Control session to message it when any job ends or a lane idles.
