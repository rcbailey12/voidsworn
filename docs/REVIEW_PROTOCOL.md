# Review protocol for outside AI agents

Outside reviews keep coming back half-read or made up. These rules are mandatory. A review that skips them gets thrown out.

## 0. Before a reviewer starts (R594)
- The Board runs `node tools/ci/pr_preflight.js --pr N` and sends reviewers only when every row passes: head commit, clean
  merge, source size, PR body, "Deliver to" scope and checks. Reviewers judge the code. They do not spend a round on what a machine can see.
- **Size (R603).** More than 300 added source lines fails the `source size` row and goes back to be split. Only the Board Chair can
  allow it, for one commit (section 5).
- The Board reads the review tier with `node tools/ci/review_tier.js` (R602). RULEBOOK 2.10 says what each tier needs. A Tier
  0A PR has no reviewer. A Tier 0B pass is light: read the diff and trust the green hosted checks.
- **Who (R603).** The one Tier 1 seat on code is Opus or Astra, whichever did not build it. Neon takes visuals, UI look and docs. When the
  issue number divides by 10, a second blind seat reads it too.
- **When reviews pile up (R603).** The brake on new jobs at 16 and 20 missing reviews is in RULEBOOK 2.10.
- After a rebase onto the current main commit the Board runs `node tools/ci/rebase_equiv.js --old <reviewed SHA> --new <head SHA> --base origin/main`.
  `EQUIVALENT` carries a pair of `CODE PASS` verdicts to the new head once All checks is green (section 5). It needs the reviewed
  files unchanged and main to have touched none of them, except for new rows in `godot_checks.txt`. If main and the PR both
  changed a file, anywhere in it, the answer is `CHANGED`. `CHANGED` or `ERROR` means new blind reviews under RULEBOOK 2.10, except that a
  head behind main is rebased and compared again. The `changes` list shows the exact lines to read first.
- On a non-trivial PR the builder runs a read-only pre-audit of the diff before the push (R600, RULEBOOK 2.10). It is not a
  review. Do your own full blind review and never pass a PR because a pre-audit was clean.

## Where to look first (R599)
Blind means you have not read another reviewer's comments or verdicts. Hosted check results are machine evidence, so read
them. You may start while they still run. Run `node tools/ci/pr_preflight.js --pr N` again just before you post. If its
checks row is red, open the hosted run to find the failing check, then look for the same check in main's newest run, because
a check that also fails on main, or a flaky one, is not this PR's fault. If the PR caused it, send the failing assertion to
the Board and post no verdict, so it uses no review round. Attack in this order:
1. **The new check.** Name what its fixture holds still that the game varies, and probe that.
2. **What did not change (the R1 Reach Sweep below).** Open the callers, parsers, verifiers and checks that read each changed
   name, format or lifetime.
3. **Order.** Cancel halfway, repeat, switch target, use the other input route, let the worker finish late.
4. **Edges.** Zero, empty, mirrored, the second of two, the longest name in the smallest supported window at text size 1.3.
5. **Claims in documents.** Open the code each sentence names.

Before you call it a blocker, reach it with steps a player or one of our own jobs takes, then repeat them on main. If main
does it too, file a follow-up unless this PR makes it worse.

## Blocker or nit (R600)
Sort every finding before you choose a verdict. RULEBOOK 2.10 has the full rule.
- **Blocker, `FIX FIRST`:** a bug, a crash, data or save corruption, a broken core invariant, a wrong game rule or a visible
  regression. An edge case counts when ordinary steps reach it and it causes one of these.
- **Not a blocker:** a polish nit, cosmetic polish, or a secondary or theoretical edge case. Put it in the one closing line
  (section 5) as a follow-up for the Board to log.
- If no blocker is left and the PR is green, post `CODE PASS`. Never hold it in round 3, 4, 5 or later over the second list,
  and do not dig for ever-deeper theoretical cases to keep it open.

## Rounds: sweep, freeze, split (R602)
Here R1, R2 and R3 are review rounds, not rulings. RULEBOOK 2.10 has the full rule.
- **R1 Reach Sweep.** In round 1, list the other callers and users of each changed function, signal, asset and shader with
  `node tools/ci/gd_graph.js callers` and `git grep`. Go to each touched screen and back. Try any "always" or "never" claim over
  its whole range. Say in one line what you swept.
- **R2 Scope Freeze.** From round 3 on, `FIX FIRST` is only for an earlier blocker that is still there, a fault the fixes brought
  in, or a new blocker that ordinary steps reach here and not on main. Name which of the three it is. The rest is a follow-up.
- **R3 Split-First Chair Gate.** After a `FIX FIRST` at round 3 the PR stops for the Board Chair, who splits it by default. Do
  not start round 4 until the Chair has ruled.
- After round 1, only the reviewer who said `FIX FIRST` is called back until it clears. If you passed, you look once more, at
  the final head.

## 1. Prove you read it
- Read files at the commit under review. In T3 Code, Neon reads the local checkout pinned to that commit. Outside T3, use raw GitHub URLs with the commit in the path, not the normal GitHub page (it folds long lines and loads in chunks).
- Record the full commit SHA you reviewed. For a PR, verify it is still the head before posting.
- For every file: total line count, and the exact text of the first 40 characters of the LAST line.
- Big files (over 1,500 lines or 60 KB): read in parts by line range and list each range you read. Never assume the rest.
- If you cannot see the end of a file, stop and say so.

## 2. Stay in scope
- Answer only the question you were given, on only the files named. No general advice ("consider adding tests").
- Put the most important verified findings first. Leave out weak or out-of-scope findings.

## 3. Evidence for every claim
- Each finding: file, line number, and an exact quote (under 20 words) copied from the file.
- Every function, variable or setting you name must appear in the file. Search for it before you write it. Do not invent names or APIs.
- Mark each finding OBSERVED (you saw it in the code) or INFERRED (your reasoning). Inferred findings need a reason.
- "Not enough info" is a good answer. Guessing is not.
- For R516 visual and effects reviews, Neon opens the actual stills and clips in T3, including camera 170, camera 26 and a close view. For sound, Neon opens and listens to the actual audio, using ffmpeg checks as needed, and judges it against RULEBOOK 3.14. A description or timing log is not a substitute for the capture. Say what was missing if the files are unavailable. Download relay captures, audio, scratch scripts and working crops into a `%TEMP%` folder outside the worktree and remove it when done, keeping only the review file and committed crops in the worktree (never `.relay/` or `.relay_pics/` inside the worktree; see [Neon on the PC](playbooks/pc.md#neon-on-the-pc) and [LOOK_STANDING_BRIEF.md](../contrib/neon/LOOK_STANDING_BRIEF.md)).

## 4. Check yourself before you hand it in
- Re-open every cited line and confirm the quote matches word for word. Delete any finding whose quote does not match.
- End with "Not checked": what you did not read or could not verify.

## 5. Output
- PR reviews (R479): open with one verdict line naming the reviewed commit. Below it, list blockers only, each with file:line and its fix. Fold nits into one closing line. A re-review covers only the diff since the commit the last review pinned, plus, when main has moved, a check of mergeability and of files both sides changed (no need to reread unchanged files). Keep the verdict and notes short enough to read in a minute. Full audits use the table below.
- Table: # | finding | OBSERVED/INFERRED | file:line | exact quote | why it matters | your fix | confidence (high/med/low)
- Then your one recommended next step.
- Post one verdict on the PR (R499, Ryan Nov 30 2026). No review-record branch or PR. Only a standalone audit goes
  in `contrib/<your-name>/reviews/<topic>.md`. Outside audits stay in `contrib/`. Read-only reviewers and Artoo
  leave fixes to the Board (RULEBOOK 2.10).
- Assigned PC reviewers use `tools/pc/review_verdict.js` as shown in [Neon on the PC](playbooks/pc.md#neon-on-the-pc)
  (R537). Supply notes without a header. The helper adds reviewer, verdict and full commit. Stop if the PR closes
  or the head changes. Review the new head before posting. Never duplicate the verdict in a separate comment.
- Verdict vocabulary (RULEBOOK 2.10 and 2.2; issue 4227 Shift-Left SL-6 doc reconciliation; aligns with
  `HANDOFF.md` section 0): there are three separate kinds of outcome.
  - Visual review (Neon on visuals, audio and effects, RULEBOOK 3.13): deliver `PASS` for a clean look or listen, or
    `FIX FIRST` to hold. `PASS` is comment-only: posted through `tools/pc/review_verdict.js` it never triggers a
    GitHub `APPROVE` and never requests auto-merge.
  - Technical cross-review follows RULEBOOK 2.10. Assign the active Board seat for Codex and DeepSeek code
    and a non-author family for Board-built code. The one Tier 1 code seat is always Opus or Astra, never the author's
    family (R603). Only eligible non-author reviewers deliver `CODE PASS` for
    correctness and spec, or `FIX FIRST` to hold. `CODE PASS` is comment-only on the same terms as `PASS`.
  - Merge authorization: only the Board posts `MERGE` or `APPROVE`, after it has verified for itself that the
    reviews RULEBOOK 2.10 asks for at the PR's review tier are in on the current head, or carried forward from the reviewed
    commit, plus a visual `PASS` when visual work is in scope. The helper then posts a GitHub approval and requests squash auto-merge under
    RULEBOOK 2.2, the sole PC GraphQL exception to REST. GitHub still requires green `All checks`, `hold-for-ryan`
    keeps the verdict a comment, and the Board can veto.
  - Carry-forward (R594): only the Board posts `CARRY FORWARD`, a comment, after a pure rebase. Save the
    `rebase_equiv.js` output and add `--carry-forward <file>` to the helper. `MERGE` and `APPROVE` accept the same flag.
    The helper proves the rebase again and needs `CODE PASS` from two non-author families on the PR at the reviewed commit,
    so a verdict given only in T3 or chat must first be posted. If main moved since the receipt, make a new one. Any reviewer's open `FIX FIRST` stops it.
    When the branch name does not say which family built it (`work/`), add `--author-family <family>`, once for each family that
    wrote code on it.
  - What the helper reads for a carry-forward (R594). It reads fixed forms, never the meaning of a sentence. When in doubt it
    refuses, and the PR gets new blind reviews.
    - A pass opens with `<Reviewer> blind review R<n>: CODE PASS at <full SHA>`, signed with the model's own name (`Neon`, `Opus`,
      `Astra`, `DeepSeek`), never `Board`. After it only a base, `delta from R1` and `Refs` may follow. The SHA may stand under
      it instead, when the next line with text starts with `Head: <full SHA>` or `Reviewed commit: <full SHA>`, no other
      label. Neither line counts when it is quoted (`> ...`), indented, a list item or code.
    - The first six lines (or the first four with text, if longer) name no other commit, full or short. Every word of 4 or more
      hex digits there counts as one, apart from issue numbers, dates, decimals, lines of a file (`battle.gd:1095-1151`), amounts
      with their noun ("1050 files", "53 added files", "3441/3441 checks"). An amount set as code counts, and so does every amount
      from the first line that names a commit or speaks about a head, a check of one or a choice ("at", "from", "or"), so put
      amounts first or further down. Code marks need their partner on the same line. A job id counts. Write "R2" or "main"
      for any other commit, or put its SHA further down. Another commit may stand only in these places:
      - On the first line, as `(delta from R1 <SHA>)` or `(base <SHA>)`.
      - On a line of its own, `Base: <SHA>`, `Based on <SHA>` or `Merge base: <SHA>`, with nothing else on it: no list mark, quote,
        indent, bold or tag, and no code fence above it. Only the SHA may be set as code. The line above it must not speak about
        a head, a check or a review, unless it is the first line or exactly `Head: <full SHA>`.
      - As the start of `delta from <SHA>..<reviewed SHA>`, with no word about a head or a check before it.
    - A hold counts for one commit only when its first line is exactly `<Reviewer> blind review R<n>: FIX FIRST at <full SHA>` (or
      `<Reviewer> (review): ...`, as the helper writes it) with nothing after it. Every other hold is on the whole PR, whatever
      commits it names: other wording, a base or an older head on that line, `BLOCKING`, a veto, or any hold signed `Board`. Only
      that reviewer's pass at the reviewed commit or at the new head lifts it.
    - A first line with `FIX FIRST`, a hold, a block, a veto, "do not merge", "do not carry forward" or a withdrawn pass always
      holds. If no reviewer signed it, it is the Board's. That includes Artoo's comments and lines about a reviewer ("Astra's
      review: veto"). Only `Board (review): CODE PASS at <full SHA>`, with nothing else on that line and nothing above it, lifts
      a Board hold.
    - `CODE PASS` in any other shape after a reviewer's name holds too, so post it again in this shape. Any other comment that
      starts with `Board` (`Board: ...`, `Board - ...`, quoted or bold too) is a hold, except the `PASS`, `MERGE`, `APPROVE` and
      `CARRY FORWARD` lines exactly as the helper posts them.
  - Auto-merge that is already on with another method than squash stops `MERGE` and `APPROVE` before anything is posted. Turn it
    off first.
  - Red main (R594): the helper refuses `MERGE` and `APPROVE` unless the newest main checks run is green and covers the
    current main commit. Running, waiting and cancelled runs block too. Board log commits on top are fine. Add
    `--repair-main` only for the PR that repairs main, with notes that name the repair.
- `APPROVE WITH CHANGES`, `REQUEST CHANGES`, `BLOCKING` and other verdicts are comment-only. So are drafts, forks,
  other bases, a Board request for changes and `hold-for-ryan` (required while picture or sound sign-off is pending).
- Plain first, tag last (R602). Line 1 is the plain verdict and stays mandatory. The `<!-- vs-verdict ... -->` tag is the last
  line, outside any code fence, and must say the same. RULEBOOK 2.10 has the format and what happens when the two disagree.
- Only the Board Chair ends a comment with `<!-- vs-chair ... -->`. Line 1 is then `Chair Gate: cleared` or `Chair Gate: hold`.
  One other form allows a commit over the 300 line cap (R603): the reason, then
  `<!-- vs-chair action=allow_size at=<full SHA> -->` alone on the last line. It rules on no round and lifts no hold.
- Reviewer counts and batch sizes are in RULEBOOK 2.10 (R597, R600, R602, R603). They are not repeated here. The Board checks the count before `MERGE` or `APPROVE`.
  `tools/pc/review_verdict.js` counts passes only in a batch or on a carry-forward, because many reviews reach the Board through T3.

## 6. Single-owner PC threat model (R597)
The game and its tools run on one Windows PC with one owner, Ryan. Ask what could go wrong there by accident.
- [ ] **`FIX FIRST`:** the change can lose or overwrite work, saves or settings.
- [ ] **`FIX FIRST`:** it can crash, hang, or leave a half-written or stale file that a later run trusts.
- [ ] **`FIX FIRST`:** it can delete outside its own folder in normal use. That includes the junctions and hard links our own tools make.
- [ ] **`FIX FIRST`:** two of our own jobs running at once can damage each other's files.
- [ ] **Never `FIX FIRST`:** it needs an attacker who is already on the PC, such as another account planting a symlink or junction,
  swapping a file between check and use, or feeding in a crafted glTF.
- [ ] **Never `FIX FIRST`:** it needs someone to smuggle HTML or a look-alike verdict into a GitHub comment.
- [ ] For each blocker, name the ordinary steps that cause it. If the only steps are an attack, leave it out.

Credential protection (RULEBOOK 0.11) and the AGENTS.md rule on outside accounts' links, files and comments still apply in full.

## Tips for whoever starts the review
- One system per run (battle rules, then AI, then menus...), not "the whole game".
- Paste this file's rules into the prompt, or tell the agent: "Follow docs/REVIEW_PROTOCOL.md exactly."
- The Board checks every claim against the code before merging (RULEBOOK 2.1, current occupant in HANDOFF.md section 0).
