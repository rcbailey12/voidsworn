# Voidsworn: start page (the only required startup read)

## 0. Start here (true at main 7dafba66, Dec 9 2026 00:10 UTC; Board thread "Run the board Dec 8")

**Read next, only what your job needs.** docs/RULEBOOK.md wins on rules (.claude/rules/ holds 3.5 to 9). LOOP.md "The
seats". Rulings: open the R-numbered file in contrib/opus/findings/. Nothing under docs/archive/ is followed. **Order of
all open work and who owns what: contrib/opus/plans/backlog_path.md sections 0 and 0a (R498).**
**Board:** one Opus thread merges (2.1), swaps at milestones or about 12 h (R480). One reviewer per PR, two rounds at most
(R532). Ruleset 28588337 needs All checks and one approval; the Board merges with `gh api -X PUT .../pulls/N/merge -f
merge_method=squash -f sha=<head>` (admin bypass; Neon review records use merge_method=merge; a draft goes
ready_for_review first). Read "All checks" and test it equals `success` before merging (Dec 8: PR 3369 merged mid-run).
Small fixes go on the branch, not a new run (R534). A Board PR must not say "Refs #N" for an issue with a queued Codex job
(exit 14). The cloud classifier refuses force-pushes: put new Board work on a fresh claude/<topic>-<stamp> branch.
The classifier also refuses Board merges unless Artoo approved that head or Ryan's words or card tap cover the merge
(even the Board's own PRs); ask Ryan with one card when a merge is waiting only on that. Pushing a neon/ branch makes
auto_pr open a duplicate PR: close it and move the job's real PR.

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

**Who builds (Ryan Dec 8 20:20 UTC, newest):** Codex is at about 2% weekly: route nothing new to Codex until its reset.
Opus weekly low (Dec 7 23:21 UTC): offload to Neon. Muse has spare usage (Ryan Dec 8 22:38 UTC "do it all"): research,
audits, outside reviews and brief reviews go to Muse (issues 3426-3428, 3432). No new Opus workers unless
Neon can't; Codex for needed tool fixes; existing owner threads finish their PRs. Neon looks at every visual and sound
result before Ryan, and every Neon PASS goes to Ryan the same hour with pictures. No thread changes its own effort or
model (Ryan Dec 8 01:18 UTC).

**PC (Remote Control session in the Board thread; a new Board starts its own).** Ryan's own typed "@PC ..." line is the
only thing that clears a delete outside janitor rules: call start_remote_control in the same turn as his message, and
expect it to reach the PC minutes later. Tell the PC session to leave Ryan's non-@PC questions to the Board.
**Disk (Dec 8 evening):** C: fell 194 -> 27 GB in 4 h. Causes: one private Godot import per attempt (10-12 GB each),
requeued attempts left behind, 185 GB of finished Neon worktrees. Ryan's two @PC lines freed ~55 GB (done, C: 88 GB at
23:55 UTC) and then finished Neon worktrees + opus3055exe 090833/130025/110213/075925 + opus3096 120634 (PC was running
it; keeps neon-issue-3317 (HEAD 71f79ebb not on GitHub) and neon-issue-3376 (uncommitted files)). Ryan wants 400 GB.
Root fixes: PR 3434 (3431, a job's live bat kept every old attempt; Win proof PASS, Board OK, waits Artoo), issue 3435
(Neon worktree janitor keeps on path-name and ignored-file technicalities), 3394 run 2 (requeue throws away passed CPU
steps and redoes the 39 min import), 3398 shared import live receipt (PR 3420 merged; record both pins), 3397 relay trim.
TRIM3065R6 bat is HELD in board\held_1208\ (requeue loop) until 3394 r2 + 3431 land.
**PC watchers:** board\neon_lowprio_1208.ps1 keeps Neon's T3 tree at BelowNormal so queue jobs win the CPU. The stuck
3350 run 1 Neon thread (agy 49448, two hung hud checks) can't be stopped (t3 CLI has no stop); left at BelowNormal.
Slots 1 and 4 were freed by a hand-added refs/slot-published/6f19... ref; PR 3433 (3423, Win 30/30 PASS, Board OK, waits
Artoo) makes that automatic.
**Neon queue on the PC (one build at a time):** 3350 look running, then 3435, 3063 run 3, 3055 run 4, 3352 run 2,
3394 run 2, 3404 run 2, 3399 run 2.

**In flight (each PR's newest Board comment and issue body win):**
- Chorus shell 3018: bake maps proven byte-identical to the approved FINAL3018R13B glbs (issue 3018 comment); PC
  publishes B21_11/B22_11 from job3018r13 out\recipe on tools with PR 3419. Show Ryan installed cam 26, close 3018.
- 3055 load speed, PR 3386 b67e5ccb: EXE3055R8 repeats 1.49-1.93 s (median 1.62, was 3.8-4.5); VRAM +713 MB and cold
  41.7 s remain = run 4 (Neon); Artoo: cold check = one cold battle on each pinned exe, soak report gets a memory verdict.
  Merge-order notes vs 3085 (fx.gd reset block) and 3350/3370 (HUD reset).
- 3155 Hammer forged scale, PR 3159 596863e3 (Neon r3 + Board plate_ends fix): PILOTD2 r6 (V17_37 + V16_37 Vigil drift)
  queued, then Neon look, then Ryan.
- 3374 Eclipse Zenith/Mote, PR 3378 495e3293 (Neon r3): PILOT3374R3 queued, Neon look, Ryan (R547).
- 2964 Glasswright canes, PR 2968 d213fed1 (Neon r14): PILOT2964R14 failed twice on the 600 s "recipe 4 sheet contract"
  ceiling (not CPU load); PC timing that step alone on scratch voidsworn-run-ffec8ad0 to find the slow check.
- 3157 idle motion, PR 3400 32fa2d81: FRAMES3157 fails because ship_view.gd:418 push_errors "placeholder hull" for
  deathless/hegemony Carrier before the probe's stand-in kicks in; fix the probe to pick a built class without calling the
  placeholder path (relay pc-out-3157fleet d6b1110e has the console), then judge off/on frame cost.
- 3063 effects director, PR 3085 0191a38d: run 3 (gate on work time; VSync 16.7 ms closed run 2's gate) before FXDIR3063.
- 3352 shipyard R6, PR 3357: Neon look FIX FIRST (look PR 3429) -> run 2. 3355 HUD card / 3379 deck: 3350 look running.
- Tools held on Artoo: PR 3412 (3404 stop tool) and PR 3417 (3399 ephemeral) need run 2 (written); PR 3407 import ceiling.
- Neon look records waiting for Artoo or Ryan cover: PRs 3410, 3415, 3418, 3429.
- Open for live proof: 3395, 3398, 3394 (run 2), 3363. 3382 proven by D2 r5d.

**Stale-work sweep (issue 3222)** runs only about twice a day on GitHub; the Board checks green PRs and finished PC jobs
itself each turn.

**Waiting on Ryan:** R547 looks as the 3155, 3374 and 2964 pilots land; Chorus installed shots. No pick card is open.

**Anchor overlay (Ryan Dec 3 17:56 UTC liked it as the shared tracker):** contrib/opus/pc/2861/anchor_overlay.bat shows every
fitted anchor at cameras 26, 60 and 170 with off-hull marks ringed; jobs that move anchors show it for their ships.
