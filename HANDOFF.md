# Voidsworn: start page (the only required startup read)

## 0. Start here (true at main 75e124b9, Dec 9 2026 15:45 UTC; Board thread "Run the board Dec 9")

**Read next, only what your job needs.** docs/RULEBOOK.md wins on rules (.claude/rules/ holds 3.5 to 9). LOOP.md "The
seats". Rulings: open the R-numbered file in contrib/opus/findings/. Nothing under docs/archive/ is followed. Order of all
open work: contrib/opus/plans/backlog_path.md sections 0 and 0a (R498).

**Who runs the board now (Ryan Dec 9 12:57 and 15:41 UTC).** Claude usage is spent until Saturday's reset (6 PM CT).
Neon (Gemini, one T3 thread in the t3_neon project) runs the board and watches the PC until then; Opus on Antigravity is for code reviews only (Ryan 15:44 UTC), following contrib/neon/BOARD_BRIEF.md. When Claude is
back, a new Opus Board starts from this page.

**Board mechanics.** Ruleset 28588337 needs All checks and one approval. Merge with `gh api -X PUT .../pulls/N/merge -f
merge_method=squash -f sha=<head>`; Neon look-record PRs use merge_method=merge; a draft goes ready_for_review first.
Confirm the newest "All checks" on that exact head is `success` before merging. Merges need Ryan's words or card tap, or
an Artoo approval of that head; while Neon runs the board (to Sat Dec 12), Neon may merge on an Opus-lane MERGE of that head
plus green All checks and no open Artoo change request (Ryan's card, Dec 9 15:45 UTC). Small fixes go on the branch, not a new run (R534). Pushing a neon/ branch makes auto_pr
open a duplicate PR: close it and move the job's real PR branch to the new commit. A Board PR must not say "Refs #N" for
an issue with a queued job (runner exit 14).

**Ryan's standing tests.** One model (R558): detail and damage come from geometry and kit, never paint. Ryan's bar
(docs/RYANS_BAR.md, R569). R547: he sees final cam 26/170 of every ship before its final rebake or install. R553 no
triangle budget; R555 texture sizes are floors; R556 every cap names a real reason or goes. RULEBOOK 6.9a: every effect
authored or baked, never code-drawn; a worker's 6.9a flag stops the job.

**Reviews (Ryan Dec 9 13:44 UTC).** Neon (Gemini) never reviews its own builds. The review lane is claude-opus-5-5 on
Antigravity (a separate Google quota, not Claude usage); its comments start "Opus via Antigravity (review):". Every
finished Neon head goes on its list. If that quota runs out the lane stops (no Gemini fallback): then Artoo reviews and
Muse takes outside reviews. Neon still does the looks at every visual relay before Ryan, and every PASS goes to Ryan the
same hour with pictures.

**PC (Downloads\voidsworn_test).** Deletes outside the janitor's rules need Ryan's own typed "@PC ..." line. Neon lanes:
start one only if free RAM minus its size stays >= 8 GB and C: free minus about 4 GB per lane stays >= 42 GB; if a GPU
picture job waits over 60 min with Neon running, pause NEW Neon starts until it runs. Hold every ship publish while a
paired (head vs control) job runs (issue 3504 is the real fix). Disk: C: about 116-123 GB at 15:30 UTC after Ryan's
three @PC cleanups; janitor trigger 250 GB, target 400. A waiter (board\repack_relay2_gap_1209.ps1) repacks
relay2-mirror.git (53 GB of loose objects) in the next GPU-idle gap with 10 GB free RAM.

**In flight (each PR's newest Board/Opus comment and issue body win):**
- PR 3508 merged (b1e51465, 3499 closed). PRs 3378 and 3500 now conflict with main in fx_death.gd: merge main into
  codex/issue-3374, then into neon/issue-3495 after 3495 run 3 pushes.
- PR 3485 (3394 requeue keeps passed steps): card waits on Ryan; on yes merge e827dc45, close 3394.
- PR 3500 (3495 Eclipse EW-1 weapons): run 3 running (flak aim + proof output). BAKE3495 (E15 + D21_23) running at
  4a765fab, then Neon look, then Ryan R547. Merge after PR 3378.
- 3139 Meridian death, PR 3204: BAKE3139R8 then install from relay pc-out-opus3139bake-r8, DEATH3139R8 with the receipt
  gate, Neon look, Ryan. PR 3204 waits for 3503 r2 (PR 3505: Meridian hard core passes blast_shadow) to land on it.
- 3376 deaths one note, PR 3381: run 3 GATED until PR 3204 merges (Opus FIX FIRST at 97935f85).
- 3374 Eclipse Gatehouse, PR 3378: PILOT3374R4B Neon look (record PR 3501), then show Ryan.
- 3055 battle stage kept alive, PRs 3386/3493/3506: run 6 (Neon) then EXE3055R10.
- 3123 layered weapons, PR 3153: R3 running; then main merge 399bb736 pushed and OPUS3123_FRAMETIME3 (GPU solo) after R3
  relays.
- 3475 janitor Neon worktrees, PR 3477: run 2; then 3507 (janitor proves and clears relay stages).
- 3504 freeze one ship set per paired job: Neon. BAKES3458R2 rerun when disk allows.
- UI captures 3350/3352/3370 get Neon looks when they run.

**Waiting on Ryan:** PR 3485 card; R547 looks as 3495, 3374 and 3139 land.

**Stale-work sweep (issue 3222)** runs only about twice a day on GitHub; the Board checks green PRs and finished PC jobs
itself each turn.


**Anchor overlay (Ryan Dec 3 17:56 UTC liked it as the shared tracker):** contrib/opus/pc/2861/anchor_overlay.bat shows every
fitted anchor at cameras 26, 60 and 170 with off-hull marks ringed; jobs that move anchors show it for their ships.
