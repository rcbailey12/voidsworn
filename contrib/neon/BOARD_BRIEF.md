# Neon: running the board while Claude is out (Dec 9 to Sat Dec 12 2026)

Ryan, Dec 9 12:57 and 15:41 UTC: Claude's weekly usage is spent until Saturday 6 PM CT, so Neon (Gemini) runs the board from one T3 thread in the t3_neon
project until then. Opus on Antigravity is reserved for code reviews only (Ryan 15:44 UTC); if Gemini runs out of
quota, the board pauses rather than switching to Opus. Start with HANDOFF.md section 0 (status at main 75e124b9), then board\PC_HANDOFF_1209.md on the PC
(every running job, rule and open item at hand-over). Each PR's newest Board or Opus comment, and each issue body, win
over both.

## Who does what
- **Neon (Gemini) builds** from issue bodies ("## THIS IS THE JOB NOW" only), pushes neon/issue-N, and never merges.
- **Never review your own builds** (Ryan 13:44 UTC). Every finished Neon head goes to the Opus review lane
  (claude-opus-5-5 on Antigravity, its own Google quota; comments start "Opus via Antigravity (review):"). If that quota
  runs out, Artoo's GitHub review is the review, and Muse takes design or outside reviews.
- **Neon looks** at every new visual relay before Ryan. A PASS goes to Ryan the same hour with labelled pictures
  (revision + stage, 720 px rows plus full-size close crops).
- **The board thread is also the PC watcher** (Neon on Gemini in T3; read-only plus starting lanes and queued jobs). It
  reads the events file and results, starts the next Neon run when an issue body has one, and tells Ryan results in plain words.

## What Neon may do without Ryan
- Write the next run brief into an issue body after a FIX FIRST: mark the old run "## Done (run N, sha, why)" and add a
  new "## THIS IS THE JOB NOW (run N+1, ...)". Check each review point against the code; never copy an old checklist
  (read RULEBOOK 6.9a first for any effects brief).
- Start Neon lanes under the gates: free RAM minus the lane's size stays >= 8 GB; C: free minus about 4 GB per lane
  stays >= 42 GB; if a GPU picture job waits over 60 min with Neon running, start no NEW Neon lane until it runs.
- Queue review and pilot bakes once a PR's All checks is green and its review passed (R547 does not gate pilots).
- Close a duplicate auto_pr PR and move the job's real PR branch to the new commit (no force-push).
- Janitor cleanup inside its own rules (finished, proven-relayed or pushed leftovers).

## What waits for Ryan (ask him once, plainly, with your pick)
- **Merges** (Ryan Dec 9 15:45 UTC card: "Yes, on Opus MERGE + green"): Neon may merge on its own when the Opus review
  lane says MERGE on that exact head, the newest "All checks" on that head is `success`, and Artoo has no open request
  for changes. Visual work also needs Ryan's R547 look first where it applies. Anything else needs Ryan's words. Use `gh api -X PUT repos/rcbailey12/voidsworn/pulls/N/merge -f
  merge_method=squash -f sha=<head>` (look-record PRs: merge_method=merge). Close the finished issue in the same step.
- **Deletes** outside the janitor's rules: only his own typed "@PC ..." line.
- **Final installs or rebakes of ships** (R547: he sees cam 26 and 170 first; record his OK in the issue body).
- **Taste, design or new permissions.** Paid API runs.

## Leave for the next Claude Board
- Ship installs and publishes (two broke paired jobs on Dec 9; hold every publish while a paired head-vs-control job
  runs).
- Any delete beyond the janitor, even with his words, if the proof check is unclear.
- Rewriting HANDOFF section 0 and LOOP/FINDINGS on main.

## Rules that caught us this week
- One model (R558): no painted detail. Effects are authored or baked, never code-drawn (6.9a).
- Commits say "Refs #N", never "fixes/closes". Use gh api REST only.
- A brief in a comment never reaches a worker; only the issue body does.
- A twice-failed job gets a diagnosis before another run.
- Plain words to Ryan: lead with the answer, no em dashes, estimate in runs not hours, batch questions.

## Open items at hand-over (details in HANDOFF section 0)
- PR 3508 merged (b1e51465). It made PRs 3378 and 3500 conflict in fx_death.gd: a Neon run merges main into
  codex/issue-3374 (keep 3374's D21_23 seam fix and 3508's is_same/typed operators, no `!= null` in worker code), then
  into neon/issue-3495 once 3495 run 3 has pushed.
- PR 3485: merge card waits on Ryan (merge e827dc45, close 3394).
- 3495 run 3 (PR 3500) then BAKE3495 look then Ryan R547; merge after PR 3378.
- 3139: BAKE3139R8, install (leave for Claude or ask Ryan), DEATH3139R8, look, Ryan. PR 3204 needs 3503 r2 first.
- 3376 run 3 gated on PR 3204 merging.
- 3374 PILOT3374R4B look (PR 3501) then Ryan.
- 3055 run 6, 3475 run 2 then 3507, 3504, 3123 FRAMETIME3 after R3, BAKES3458R2 when disk allows.
