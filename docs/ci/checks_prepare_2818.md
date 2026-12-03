# One hosted prepare job (Refs #2818)

The PC runner cannot edit workflow files. The Board patch is [checks_prepare_2818.patch](checks_prepare_2818.patch).
Land the helper changes on main first, with the old YAML still in place. The new YAML opts in with `CI_PREPARE=1`.
The plan and verdict always come from pinned main, so a branch containing both parts cannot test its new YAML
against an older main that does not understand the prepare outputs. This is the same rollout order as #2787.

On the Board rollout branch, run:

```sh
git apply --check --whitespace=error docs/ci/checks_prepare_2818.patch
git apply --whitespace=error docs/ci/checks_prepare_2818.patch
node contrib/opus/tools/workflow_config_tests.js
node contrib/opus/tools/workflow_trust_tests.js
node contrib/opus/tools/ci_plan_tests.js
```

The checks job graph after applying the patch:

```text
Pinned planner -> one merge-tree proof and its new Git objects
  Prepare -> materialize that exact tree and publish the sparse source with its Git index
    Standing -> read the prepared source and the planner's row selection
    Prepare, if Godot is needed -> restore Godot, use the exact import cache, import and load once
      Five game shards, both rules jobs and A16 -> unpack the same source, engine and import
  All checks -> pinned verifier requires every scheduled job, including prepare
```

The branch import cache key covers the merged Godot tree, the import recipe and the engine binary. The import
still runs once on a hit to check the restored result. Only a successful import and load can be saved.
The workflow uses artifacts from the current run to hand off the result. It never restores a cache by prefix.
Docs-only branch runs use prepare for source only. A docs-only main push still runs A16 and prepares Godot for it.
Any game shard, A16 fixture or rules job in the plan turns on Godot preparation. A branch merge conflict fails in
the planner before prepare can run.

## Hosted evidence for the rollout PR

| Run | Total runner minutes | Wall time |
| --- | ---: | ---: |
| [Last completed full main baseline](https://github.com/rcbailey12/voidsworn/actions/runs/47018903522) | 64.6 | 14m 22s |
| Rollout PR, full push run | Pending | Pending |

The next two runs on main were cancelled. The baseline uses the sum of each job's first-to-last log timestamps
for runner minutes and first job start to final job completion for wall time. Use the same method on the PR.
In the rollout PR body, record the run URL and both numbers, plus the one prepared tree, one engine restore,
one import, five shard starts and green All checks. Check a rerun of the same head and pin for an exact cache hit.
The workflow-only PR should skip the browser fixture rows. A selector fixture proves a root browser rules edit
keeps those rows in the plan.

The change is reversible. The Board can revert the workflow patch to go back to the previous envelope.
