# Neon look and ear review standing brief

Every Neon look or ear review in a `t3_neon` worktree follows these rules (issue 3441, RULEBOOK 3.3 and 6.9a, [Neon on the PC](../../docs/playbooks/pc.md#neon-on-the-pc), [Review protocol](../../docs/REVIEW_PROTOCOL.md)).

## 1. Download relays and working scratch into `%TEMP%` outside the worktree

Never create `.relay/`, `.relay_pics/`, `.relay_*/`, or local scratch folders inside your Git worktree, and never append `.relay*` lines to `.git/info/exclude` (that file is shared across all `t3_neon` worktrees).

Why: `tools/pc/janitor_neon.ps1` fails closed on unproven ignored files inside a worktree (`unproven ignored file: .relay/`). An ignored `.relay*` folder keeps the finished 2.8 to 5.2 GB worktree on disk indefinitely.

Use a dedicated folder under `$env:TEMP` outside the worktree for all relay clones, downloaded pictures, audio clips, ffmpeg dumps, scratch scripts, and intermediate crops, then delete that `%TEMP%` folder when the look finishes:

```powershell
# Example (Windows PowerShell 5.1): stage relay branch and working crops in %TEMP%
$lookTmp = Join-Path $env:TEMP ("neon-look-<issue>-<run>-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
$relayDir = Join-Path $lookTmp 'relay'
$workDir = Join-Path $lookTmp 'work'
$null = New-Item -ItemType Directory -Path $workDir -Force

git clone --depth 1 --single-branch --branch pc-out-<job> https://github.com/rcbailey12/voidsworn-relay-2.git $relayDir

# Inspect stills/clips/audio from $relayDir and write any scratch scripts or intermediate crops in $workDir.
# Copy ONLY the final committed crops/sheets into contrib/neon/reviews/ (or the brief's Deliver to folder).

# Remove the %TEMP% scratch folder before finishing the look:
if ((Test-Path -LiteralPath $lookTmp)) {
  Remove-Item -LiteralPath $lookTmp -Recurse -Force
}
```

For older pre-Dec 7 2026 relay branches, clone from `https://github.com/rcbailey12/voidsworn-relay.git` into `$relayDir` the same way. If a look needs two relay branches (for example before and after, or bake and pilot), give each its own subfolder inside `$lookTmp` (`relay-a`, `relay-b`), never inside the worktree.

## 2. Keep only tracked review deliverables in the worktree

Only the review Markdown (`contrib/neon/reviews/look_*.md` or `ear_*.md`, matching [LOOK_TEMPLATE.md](LOOK_TEMPLATE.md) and [RYANS_BAR.md](../../docs/RYANS_BAR.md)) and its committed crop or sheet evidence files belong in the worktree.

Before pushing, run `node contrib/opus/tools/look_template_check.js` in the worktree and fix every FAIL it prints; CI runs the same check and a failing record cannot merge. The template rules it checks:
- The `## Ryan's bar` heading is exactly that, with no suffix.
- Every bar line reads `N. PASS: ...` or `N. FAIL: ...`. An item this kind of work cannot touch (no hulls in a UI kit still, no explosions in an intact ship look) is `PASS` with that note. An item the job should prove but the pictures do not show is `FAIL: required evidence missing`, never `PASS`. The check only proves the record is formatted, not that the work passed.
- A group that does not apply is one `n/a` line in place of all its numbered lines.
- A later round (r2, r3) is its own file, `look_<id>_r<N>.md`, with its own Verdict line and full bar; never append it under an earlier record's bar.

Before pushing, also verify the worktree has no leftover untracked or ignored relay scratch:

```powershell
git status --porcelain=v1 --ignored
```

The output must contain no `.relay*`, no local crop scripts, and no temporary pictures or audio files inside the worktree.

## 3. Janitor policy and clearing older `.relay*` worktrees

`tools/pc/janitor_neon.ps1` intentionally has no blanket exemption for `.relay/` or `.relay_pics/` (unverified local scripts and crops stay protected). Once new looks keep relay scratch in `%TEMP%`, finished look worktrees are clean and remove themselves automatically after the 2-hour idle cutoff once pushed.

Older finished look worktrees that still hold `.relay*` folders are NOT cleared by a shortcut. A pushed review does not prove every ignored crop, log or script inside `.relay*` was saved (RULEBOOK 3.3: anything not proven on the relay stays). For each one:

1. Confirm no active T3 thread or process is using the worktree, its `HEAD` is on `origin` (or merged on `origin/main`), and `git --no-optional-locks -C <worktree> status --porcelain=v1 --ignored` shows only `.relay*` entries.
2. Prove each file under `.relay*` before treating it as disposable: a nested relay clone counts as one item and is proven only by the full recovery proof the janitor uses (no stash, no other local branch or tag ahead of `origin`, no reflog-only commits) or by a verified backup; a clean checkout at the remote tip alone is not enough, so keep the clone otherwise. Any other file (local crops, logs, scripts) is proven only by a byte-identical copy on the relay or in a checked backup (copy, then compare SHA-256) under `board\saved_patches_<date>\`.
3. Leave anything unproven in place. When every `.relay*` file is proven, let the janitor dry run report the worktree, then the normal janitor pass (or the Board under the standing cleanup OK) removes it.
4. Once no old `.relay*` worktrees remain, remove the accumulated `.relay*` lines from `C:\Users\rcbai\Downloads\voidsworn_test\t3_neon\.git\info\exclude` so any accidental future `.relay*` folder inside a worktree shows up as untracked (`??`) in `git status`.
