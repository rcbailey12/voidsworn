# Workflow audit input snapshot (Ryan's Prompt 1, Dec 13 2026)

Frozen by the Board for every reviewer leg so all legs read the same records.

- `meta.json`: snapshot time (UTC) and the pinned main commit of rcbailey12/voidsworn. Read the repo at that commit.
- `items_open.json`: every open issue and pull request at snapshot time (GitHub REST `issues?state=open`, bodies and labels included; pull requests carry a `pull_request` key).
- `items_closed_since_1208.json`: every issue and pull request closed and updated since 2026-12-08 00:00 UTC.
- `comments/<number>.json`: all comments on every open item with comments, every closed item updated since Dec 11 with comments, and these lead issues: 3727, 3728, 3730, 3737, 3738, 3739 (Holistic Audits), 3370, 3352, 3815 (Tier 3), 3559, 2621 (admiral portraits), 3836, 3245, 2878 (Glasswright / Colab review bakes), 3222 (waiting-work list).
- `ci/checks_runs.json`: the last 300 checks.yml runs (times, branch, result). `ci/checks_jobs_recent25.json`: job-level timings for the 25 newest finished runs. `ci/stale_work_runs.json`: the last 50 stale_work.yml runs (schedule vs manual). `ci/workflows.tsv`: workflow list.

Anything newer than `meta.json`'s time must be labelled as newer if a leg consults it. Gaps: no PC logs, no Colab notebook state, no chat transcripts, no project memory (private), no PR review-comment threads beyond issue comments.
