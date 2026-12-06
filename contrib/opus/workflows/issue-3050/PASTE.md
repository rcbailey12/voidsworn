# Issue 3050 workflow paste (one .bat for Ryan)

GitHub tokens in the cloud cannot push `.github/workflows`, so Ryan double-clicks `board\APPLY_3050_WORKFLOW.bat` on the PC.
It puts both files below onto the PR branch `claude/project-thread-k12koh` (never main), shows the diff, waits for a key,
then commits and pushes. The PR then carries the workflow change and merges with the planner change in one step.

- `checks.yml` replaces `.github/workflows/checks.yml`. Copy based on main `fcbca24c`. Only the `a16-fixture` job changes:
  a stale record on main or on a branch that changed a hashed A16 input now bakes A16 and compares the model bytes with the
  committed fixture (`sheet_fixture_hash.py --compare`). Identical: pass with a note. Changed: fail as before.
- `late_claude_pr.yml` is new: when a thread opens a PR from a `claude/` branch, it reruns the push run that skipped for
  want of a PR (`tools/ci/late_pr_retry.js`). It runs main's copy only, so it starts working once the PR merges.

If main's `checks.yml` has changed since `fcbca24c`, the .bat stops and changes nothing; the Board combines the edits first.
The planner changes (items 3, 4 and 5) need no paste: `tools/ci/plan.js` always runs from main.
