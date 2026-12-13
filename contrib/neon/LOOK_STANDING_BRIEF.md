# Neon look and ear review standing brief

Every Neon look or ear review in a `t3_neon` worktree follows these rules (issue 3441, RULEBOOK 3.3 and 6.9a, [Neon on the PC](../../docs/playbooks/pc.md#neon-on-the-pc), [Review protocol](../../docs/REVIEW_PROTOCOL.md)).

Post one verdict on the **work PR** at the full head SHA you reviewed (R499, issue 3896). Record the PR number and SHA before starting. Check that the evidence belongs to that revision. Never open a review-record PR, push a `-look` branch or commit PR review notes or crops to the game repo. Leave existing look PRs for the Board to close.

## 1. Download relays and working scratch into `%TEMP%` outside the worktree

Never create `.relay/`, `.relay_pics/`, `.relay_*/`, or local scratch folders inside your Git worktree, and never append `.relay*` lines to `.git/info/exclude` (that file is shared across all `t3_neon` worktrees).

Why: `tools/pc/janitor_neon.ps1` fails closed on unproven ignored files inside a worktree (`unproven ignored file: .relay/`). An ignored `.relay*` folder keeps the finished 2.8 to 5.2 GB worktree on disk indefinitely.

Use a dedicated folder under `$env:TEMP` outside the worktree for all relay clones, downloaded pictures, audio clips, ffmpeg dumps, scratch scripts, and intermediate crops, then delete that `%TEMP%` folder when the look finishes:

```powershell
# Example (Windows PowerShell 5.1): stage relay branch and working crops in %TEMP%
$lookTmp = Join-Path $env:TEMP ("neon-look-" + [guid]::NewGuid().ToString('N'))
$relayDir = Join-Path $lookTmp 'relay'
$workDir = Join-Path $lookTmp 'work'
$null = New-Item -ItemType Directory -Path $workDir -Force

git clone --depth 1 --single-branch --branch pc-out-<job> https://github.com/rcbailey12/voidsworn-relay-2.git $relayDir

# Inspect stills/clips/audio from $relayDir and write any scratch scripts or intermediate crops in $workDir.
$notes = Join-Path $workDir 'notes.md'
```

For older pre-Dec 7 2026 relay branches, clone from `https://github.com/rcbailey12/voidsworn-relay.git` into `$relayDir` the same way. If a look needs two relay branches (for example before and after, or bake and pilot), give each its own subfolder inside `$lookTmp` (`relay-a`, `relay-b`), never inside the worktree.

## 2. Link the evidence and post once

Relay only the final crops, sheets or clips and their provenance files to `rcbailey12/voidsworn-relay-2`. For new evidence, copy those files to the assigned results folder under `voidsworn_test` outside the worktree. Run `tools\pc\relay_push.bat <job> <results-folder> results`. Verify every file at the receipt commit on `pc-out-<job>`. Use the printed picture links or `https://github.com/rcbailey12/voidsworn-relay-2/blob/<relay-sha>/<folder>/<file>`. Keep missing or skipped files until verified. Reuse pinned links for evidence already there.

Write UTF-8 notes in `$notes` with a short summary, blockers and fixes, evidence links and camera or listening setup. The helper supplies the verdict and SHA. Omit a second header. Use the `## Ryan's bar` section of [LOOK_TEMPLATE.md](LOOK_TEMPLATE.md) and [Ryan's card](../../docs/RYANS_BAR.md). Ignore the template's file and commit instructions for PRs.

- Keep the heading and groups. Give each numbered item `N. PASS: ...` or `N. FAIL: ...`. Explain a PASS for an item the work cannot affect. Use one `n/a` line for a whole group that does not apply.
- Missing required evidence counts as `FAIL: required evidence missing`. Any FAIL means `FIX FIRST`.

Run the helper **once** from the game checkout. Use the work PR number and its reviewed 40-character SHA. The relay SHA belongs only in the links.

- For a blocker, run `node tools/pc/review_verdict.js <pr> <sha> neon "FIX FIRST" hold-for-ryan "$notes"`. The single comment opens with `Neon (review): FIX FIRST at <sha>` for the waiting-work list's **Needs fix** section. It grants no approval and never starts auto-merge. If auto-merge was already enabled, alert the Board immediately to turn it off.
- For a pass, run `node tools/pc/review_verdict.js <pr> <sha> neon PASS hold-for-ryan "$notes"` when Ryan's sign-off is needed or unclear. Replace `hold-for-ryan` with `no-ryan-signoff` only when his sign-off is unnecessary. An eligible PASS posts a pinned approval and requests squash auto-merge. Drafts, forks, other bases and Board holds get one comment.

Stop on a closed PR or a changed head. Review the new head and its evidence before posting a fresh verdict. If the helper reports a posted verdict or a call times out, check the work PR before any retry. Never duplicate a verdict.

Only a **standalone audit** goes in `contrib/neon/reviews/<topic>.md` on its assigned issue branch. For standalone `look_*.md` or `ear_*.md` files, run `node contrib/opus/tools/look_template_check.js` before pushing.

After verifying delivery, remove only this run's scratch folder under `%TEMP%`. Check `git status --porcelain=v1 --ignored` for leftover relay folders, scripts and media.

## 3. Janitor policy and clearing older `.relay*` worktrees

`tools/pc/janitor_neon.ps1` intentionally has no blanket exemption for `.relay/` or `.relay_pics/` (unverified local scripts and crops stay protected). Leave the clean worktree for the janitor.

Older finished look worktrees that still hold `.relay*` folders are NOT cleared by a shortcut. A pushed review does not prove every ignored crop, log or script inside `.relay*` was saved (RULEBOOK 3.3: anything not proven on the relay stays). For each one:

1. Confirm no active T3 thread or process is using the worktree, its `HEAD` is on `origin` (or merged on `origin/main`), and `git --no-optional-locks -C <worktree> status --porcelain=v1 --ignored` shows only `.relay*` entries.
2. Prove each file under `.relay*` before treating it as disposable: a nested relay clone counts as one item and is proven only by the full recovery proof the janitor uses (no stash, no other local branch or tag ahead of `origin`, no reflog-only commits) or by a verified backup; a clean checkout at the remote tip alone is not enough, so keep the clone otherwise. Any other file (local crops, logs, scripts) is proven only by a byte-identical copy on the relay or in a checked backup (copy, then compare SHA-256) under `board\saved_patches_<date>\`.
3. Leave anything unproven in place. When every `.relay*` file is proven, let the janitor dry run report the worktree, then the normal janitor pass (or the Board under the standing cleanup OK) removes it.
4. Once no old `.relay*` worktrees remain, remove the accumulated `.relay*` lines from `C:\Users\rcbai\Downloads\voidsworn_test\t3_neon\.git\info\exclude` so any accidental future `.relay*` folder inside a worktree shows up as untracked (`??`) in `git status`.
