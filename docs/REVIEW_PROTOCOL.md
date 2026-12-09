# Review protocol for outside AI agents

Outside reviews keep coming back half-read or made up. These rules are mandatory. A review that skips them gets thrown out.

## 1. Prove you read it
- Read files at the commit under review. In T3 Code, Neon reads the local checkout pinned to that commit. Outside T3, use raw GitHub URLs with the commit in the path, not the normal GitHub page (it folds long lines and loads in chunks).
- Write down the commit you reviewed (the short id shown on the repo's main page).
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
- PR reviews (R479): the comment opens with one verdict line (APPROVE, APPROVE WITH CHANGES or REQUEST CHANGES, the commit it read). Below it, list blockers only, each with file:line and its fix. Fold nits into one closing line. A re-review covers only the diff since the commit the last review pinned, plus, when main has moved, a check of mergeability and of files both sides changed (no need to reread unchanged files). Keep the whole comment short enough to read in a minute. Full audits use the table below.
- Table: # | finding | OBSERVED/INFERRED | file:line | exact quote | why it matters | your fix | confidence (high/med/low)
- Then your one recommended next step.
- A review of a pull request goes on that pull request as one comment (R499, Ryan Nov 30 2026): no branch, no review-record
  pull request. Only a full audit with no pull request to sit on is saved as `contrib/<your-name>/reviews/<topic>.md`. Do not
  edit any file outside `contrib/`.
- From T3 Code, Neon posts the verdict with the shared PC command in [Neon on the PC](playbooks/pc.md#neon-on-the-pc) (R537). It adds `Neon (review):` and the reviewed commit to the verdict line. An eligible MERGE or APPROVE is posted as the GitHub approval itself. Do not post a separate comment as well. A picture or sound PR waiting for Ryan gets only the verdict comment.

## Tips for whoever starts the review
- One system per run (battle rules, then AI, then menus...), not "the whole game".
- Paste this file's rules into the prompt, or tell the agent: "Follow docs/REVIEW_PROTOCOL.md exactly."
- Claude checks every claim against the code before merging anything (see docs/ship_pipeline/AUDIT_SYNTHESIS.md).
