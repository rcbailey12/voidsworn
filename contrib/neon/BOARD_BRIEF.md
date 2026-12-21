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
  read its reports in PC_REPORTS_1214.md (both in the PC board folder). Ryan removed the typed `@PC` house rule (Dec 14
  02:44Z): standing approval is active for connecting/running Colab lanes, repinning/cancelling stale capture jobs, and
  normal rebuildable cleanup (RULEBOOK 3.3). Only ask Ryan plainly in chat if a browser Google OAuth consent popup or
  platform guard blocks clicking Allow, or before deleting non-rebuildable/user files.
- **Claude cloud workers** push to their PR branch and post evidence on the PR. Review them there. They cannot read T3 or
  PR comments on their own: post the fix request as a PR comment and add a coordinator note in BOARD_TO_PC_1214.md so the
  project coordinator passes it to the worker.
- **Colab desk** (`#3865`): a Claude session on the PC that runs Colab only, using 2 parallel lanes whenever >= 2 queue
  items are ready (Lane 1 = L4; Lane 2 = G4 RTX PRO 6000, or T4 fallback). Its queue is the `#3865` body (main pins only).

## Who does what
- **Neon Board**: dispatch from issue bodies, PR reviews (for non-Neon PRs), merges and publishes under the rule below,
  issue bodies, HANDOFF section 0, LOOP and FINDINGS bookkeeping on main (RULEBOOK 2.4), and Nano Banana 3 image gen.
- **Neon looks**: every new visual relay gets a Neon look before Ryan, in its own independent Neon thread, never in the
  Board thread. When the Board's own work is what is judged, another model family gives the second opinion (R501).
- **Code review (true cross-family, Ryan Dec 14 01:58Z)**: review must come from a different model family than the PR
  author. How many reviews a PR needs is RULEBOOK 2.10: two blind `CODE PASS` verdicts from distinct non-author models.
  The Neon Board may give one of them on Opus and Codex PRs. Artoo comments are technical evidence to verify and act on.
- **Primary workers (Ryan Dec 14 02:22Z)**: Opus 5.6 (`claudeAgent`/`claude-opus-5-6`) and Codex (`codex`/`gpt-6.3-astra`),
  routed by task fit.

## Merges and publishes (Ryan Dec 14 01:14Z + 01:58Z updates)
- **Merge** only when RULEBOOK 2.10 is met on that exact head (two blind `CODE PASS` verdicts from distinct non-author
  models), the newest "All checks" on that head is `success`, and Artoo has no open request for changes. Visual work also
  needs Ryan's OK on the pictures (R547), recorded in the issue body and as a `#3245` comment (`Ryan R547 OK <40-char-pin> <ship_or_faction_ids>`). Trivial `main`-merge
  Tier 3 UI deltas on already-OK'd screens skip redundant GPU re-captures. `gh api -X PUT repos/rcbailey12/voidsworn/pulls/N/merge -f merge_method=squash -f sha=<head>`.
  Close finished scope in the same step. PR heads behind main fail "Take main first": merge main in first.
- **Publish** a faction's ships only through `publish_ship.bat` / `tools/pc/publish_colab.py`, only when
  `tools/colab/stale_bakes.py` at the publish pin reads every ship CURRENT, CHECKS or PICTURES, with Ryan's recorded OK
  as `--approval-ref` (the tool refuses REBAKE). Never publish while a paired head-vs-control job runs. Then readback and
  the in-game check (`#3804`).
- Anything else (deletes outside RULEBOOK 3.3, taste, design, new permissions) waits for Ryan.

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
