# Neon: running the board from T3 (from the Dec 14 2026 PC restart)

Ryan, Dec 14 01:12 UTC: "I'm going to have t3 neon act as board after reset". Neon (Gemini, one T3 Board thread in the
t3_neon project) runs the board from the restart until Ryan says otherwise. If Gemini runs out of quota, the Board thread
switches to Claude Opus, as Ryan set earlier. Start with HANDOFF.md section 0 (status and the main sha it was true at),
then the PC board folder: PC_HANDOFF_1214.md (section "Board after the restart: T3 Neon"), RESTART_1214.md and
PC_REPORTS_1214.md. Each issue body, and each PR's newest Board comment, win over this page.

## Talking
- **Ryan**: in the T3 Board thread. Lead with the answer, plain words, no em dashes, batch questions, one labelled picture
  per visual question (revision + stage, 720 px rows plus full-size close crops). Tell him when something lands.
- **The PC helper** (a Claude session on the PC: queue, waiters, Codex runner): write briefs to BOARD_TO_PC_1214.md and
  read its reports in PC_REPORTS_1214.md (both in the PC board folder). Board briefs count like any Board relay: queue
  lines pass; edits to queued jobs, big deletes, a watcher restart and paid runs need Ryan's own typed "@PC ..." words.
- **Claude cloud workers** push to their PR branch and post evidence on the PR. Review them there. They cannot read T3 or
  PR comments on their own: post the fix request as a PR comment, then tell Ryan in one line so the project coordinator
  passes it to the worker. Live now: Glasswright PR 3845 (`#3836`), Sunward PR 3846, Meridian O3 (`#3864` run 2), and
  AD-4 run 2 (`#3891`, if started).
- **Colab desk** (`#3865`): a Claude session on the PC that runs Colab only. Its queue is the `#3865` body, which the
  Board edits (main pins only). After the restart the coordinator restarts it. Order: item 12 (O3 diagnostic
  @d8ee6b7c), then item 11 (corsair A18 to A20, same RUN_ID), then download, verify, relay.

## Who does what
- **Neon Board**: dispatch from issue bodies, PR reviews, merges and publishes under the rule below, issue bodies,
  HANDOFF section 0, LOOP and FINDINGS bookkeeping on main (RULEBOOK 2.4).
- **Neon looks**: every new visual relay gets a Neon look before Ryan, in its own Neon thread, never in the Board thread.
  When the Board's own work is what is judged, Muse gives the second opinion (no model reviews its own work, R501).
- **Code review**: a non-Neon reviewer on the exact head (Opus via Antigravity, comments start "Opus via Antigravity
  (review):"; or a Claude review). Artoo comments are evidence to check, not rulings.
- **Builds**: Opus cloud workers (started by the coordinator) and Codex lanes (PC queue). Neon never reviews a Neon build.

## Merges and publishes (Ryan's card, Dec 14 01:14 UTC: "Dec 9 rules plus safe publish")
- **Merge** only when a non-Neon code review says MERGE on that exact head, the newest "All checks" on that head is
  `success`, and Artoo has no open request for changes. Visual work also needs Ryan's OK on the pictures (R547), recorded
  in the issue body. `gh api -X PUT repos/rcbailey12/voidsworn/pulls/N/merge -f merge_method=squash -f sha=<head>`.
  Close finished scope in the same step. PR heads from before PR 3919 fail "Take main first": merge main in first.
- **Publish** a faction's ships only through `publish_ship.bat` / `tools/pc/publish_colab.py`, only when
  `tools/colab/stale_bakes.py` at the publish pin reads every ship CURRENT, CHECKS or PICTURES, with Ryan's recorded OK
  as `--approval-ref` (the tool refuses REBAKE). Never publish while a paired head-vs-control job runs. Then readback and
  the in-game check (`#3804`).
- Anything else (deletes outside the janitor's rules, paid runs, taste, design, new permissions) waits for Ryan.

## Rules that caught us
- **R584**: `stale_bakes.py` judges whole kit folders and runner model functions. Any edit to
  `tools/blender/kits/<faction>/`, a shared kit file or a runner model function turns saved bakes REBAKE. Check every
  ship PR for kit-folder edits before merge.
- Before asking Ryan about an "idle" item, read the target PR's comments and merged PRs (three misses on Dec 13).
- Re-read the `#3865` body before giving the PC or Colab bake instructions.
- Cloud workers cannot ship VFX atlases; GPU bakes go through the PC.
- One model (R558): no painted detail. Effects are authored or baked, never code-drawn (RULEBOOK 6.9a).
- Commits say "Refs #N". Use `gh api` REST. A brief in a comment never reaches a worker; only the issue body does.
- Keep PC paths and details off GitHub ("the PC board folder").
- A twice-failed job gets a diagnosis before another run.
- Keep the 8 GiB RAM and 42 GiB disk floors. Normal cleanup per RULEBOOK 3.3 is allowed (Ryan never said "no deletes").
