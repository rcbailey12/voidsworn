# Voidsworn: start page (the only required startup read)

## 0. Start here (true at main af506b8e, Dec 8 2026 17:50 UTC; Board thread "Run the board Dec 8")

**Read next, only what your job needs.** docs/RULEBOOK.md wins on rules (.claude/rules/ holds 3.5 to 9). LOOP.md "The
seats". Rulings: open the R-numbered file in contrib/opus/findings/. Nothing under docs/archive/ is followed. **Order of
all open work and who owns what: contrib/opus/plans/backlog_path.md sections 0 and 0a (R498).**
**Board:** one Opus thread merges (2.1), swaps at milestones or about 12 h (R480). One reviewer per PR, two rounds at most
(R532). Ruleset 28588337 needs All checks and one approval; the Board merges with `gh api -X PUT .../pulls/N/merge -f
merge_method=squash -f sha=<head>` (admin bypass; Neon review records use merge_method=merge; a draft goes
ready_for_review first). Read "All checks" and test it equals `success` before merging (Dec 8: PR 3369 merged mid-run).
Small fixes go on the branch, not a new run (R534). A Board PR must not say "Refs #N" for an issue with a queued Codex job
(exit 14). The cloud classifier refuses force-pushes: put new Board work on a fresh claude/<topic>-<stamp> branch.

**Ryan's standing tests.** Everything is one model (R558): damage, material, detail and weapons come from the ship's own
geometry and kit, never paint. Ryan's bar (docs/RYANS_BAR.md, R569) is the 15-line card every look answers. R547: Ryan sees
final cam 26/170 views of every ship before its final rebake. R553 no triangle budget; R555 texture sizes are floors (final
bakes at 8192 on the PC, cloud look rounds at 4096); R556 every cap names a real reason or goes. RULEBOOK 6.9a: every
effect authored or baked, never code-drawn.

**Dec 8 rulings (the Eclipse and cane rows are numbered when their PRs land):** R569 (Ryan "yes to all" 02:52 UTC): the bar card; PC housekeeping (stale queue windows, dead-job slots,
saved or relayed leftovers) runs on its own, only his files, unproven work and paid runs wait for his words; disk floor 30
GB. R570 battle HUD: H6-B hover-then-pin target card with a close (no firing circle); deck = H8-1 with a saved collapse to
H8-5 (issue 3370). Eclipse finish = E15 r20 Gatehouse for the fleet (issue 3374, row lands with PR 3378; his OK on pilots before any
fleet rebake). Drawn-cane Glasswright hull: smooth combed canes everywhere (no G3s etch), 16:41 UTC card (row lands with PR 2968).

**Who builds (Ryan Dec 7 23:21 UTC, newest):** Opus weekly low, Codex low: offload to Neon. No new Opus workers unless
Neon can't; Codex for needed tool fixes; existing owner threads finish their PRs. Neon looks at every visual and sound
result before Ryan, and every Neon PASS goes to Ryan the same hour with pictures. No thread changes its own effort or
model (Ryan Dec 8 01:18 UTC).

**PC (Remote Control session in the Board thread; a new Board starts its own).** Ryan's own words count wherever he types
them; for a delete outside janitor rules, call start_remote_control in the same turn as his message (it attaches it).
C: about 40 GB free at 17:30 UTC, under the 42 GB GPU gate: the low-space janitor (issues 3363 and 3380, merged as PRs 3372,
3383, 3385 and 3389) runs on its own and its first real run is their live proof. Recipe and JOB_DIR locks (3387, PR 3388)
are on main; ship jobs pinned before 3cd5390b lack them, so the PC checks hull names before arming ship waiters.
Running or armed: EXE3055R7B (PR 3386 e514548c, packaged-exe repeat battles, target under 2.0 s), FINAL3018R13B (PR 3360
6f191008), LOOK2964R13E (PR 2968 65e0c5fc, 4096 cloud-pilot bench), PILOT3374R2 (PR 3378), PILOTD2 r5d (PR 3159; live
proof of 3382), CLIPS3376 on Neon 3376's next green head. Watcher restart onto the new watcher.bat waits Ryan's line.

**In flight (each PR's newest Board comment and issue body win):**
- 3386 kept battle stage (3055 r2): parked HUD hidden (audit Dec 8 item 1). Whichever of 3386 and 3355/3379 lands second
  adds the H6-B hover/pin reset to hud.reset_encounter (note in the 3350 and 3370 bodies).
- 3355 HUD H6-B card, then 3379 H8 deck; 3357 shipyard R6; 3084 hex lines (Option B) after 3355.
- 3381 explosions (3376): Neon run 6 moves soot to the shared smoke layer; big_moments_check stays.
- 3360 Chorus shell (3018 r13), 3378 Eclipse finish (3374 r2), 2968 Glasswright weapons (move to 343d7222, 8192 final, only
  after LOOK2964R13E, Neon and Ryan's R547 OK), 3159 forged scale, 2969 wreck insides (fx lint fx_death.gd:158).
- Held on Neon FIX FIRST: 3143 (1ac01b53), 3161 (d446a953). 3158 idle motion waits Codex 3157 run 7.
- 3204 Meridian death (3139) before 3215 and 2969; 3093, 3085, 3087, 3235 conflict with main and wait for their owners.
- 1423 E15: merged (PR 2978); open only for the install check. 3297 closed on live proof.

**Stale-work sweep (issue 3222) is not enough on its own:** GitHub runs the hourly stale_work.yml cron only about twice a
day (last scheduled run 05:41 UTC Dec 8, none for 12 h). The Board checks green PRs and finished PC jobs itself each turn.

**Waiting on Ryan:** the watcher restart line ("@PC restart the watchers when the GPU queue is idle"); R547 looks as
2964 r13e, 3018 r13 and 3374 pilots land. No pick card is open.

**Anchor overlay (Ryan Dec 3 17:56 UTC liked it as the shared tracker):** contrib/opus/pc/2861/anchor_overlay.bat shows every
fitted anchor at cameras 26, 60 and 170 with off-hull marks ringed; jobs that move anchors show it for their ships.
