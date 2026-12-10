# Issue 3050 workflow paste (one .bat for Ryan)

GitHub tokens in the cloud cannot push `.github/workflows`, so Ryan double-clicks `board\APPLY_3050_WORKFLOW.bat` on the PC.
It puts the two files below onto the PR branch `claude/project-thread-k12koh` (never main), shows the diff, waits for a key,
then commits and pushes. The PR then carries the workflow change and merges with the planner change in one step.

- `checks.yml` replaces `.github/workflows/checks.yml`. Copy based on main `fcbca24c`. Two changes: the push envelope
  leaves out `claude/**` (no run, so no false red, on a worker push), and the `a16-fixture` job bakes A16 when the record
  is stale on main or on a branch that changed a hashed input, then compares the model bytes with the committed fixture
  (`sheet_fixture_hash.py --compare`). Identical: pass with a note. Changed: fail as before.
- `claude_pr_checks.yml` is new: when a PR from a `claude/` branch opens or gets a push, it starts `checks.yml` for the
  head with base main. Until that run reports, `All checks` shows as expected (pending). It runs from main only, so it
  starts working once this PR merges; until then, start checks on a `claude/` PR by hand.

If main's `checks.yml` has changed since `fcbca24c`, the .bat stops and changes nothing; the Board combines the edits first.
The planner changes (items 3 and 4) need no paste: `tools/ci/plan.js` always runs from main.
