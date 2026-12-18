# R466 checks hand-off (issue 2341)

The PC brief bars changes under `.github/workflows/`. On the Board rollout branch, bring in this job's changes and apply [the workflow patch](checks_trust_2341.patch) before merging either part. It changes `checks.yml`, `main_checks.yml` and `cache_warm.yml` and makes the composite pin mandatory in the same step. The workflow rules are not active before that rollout.

Run these from the repo root on the Board branch. Stop if any command fails.

```bash
git apply --check --whitespace=error docs/ci/checks_trust_2341.patch
git apply --whitespace=error docs/ci/checks_trust_2341.patch
node tools/ci/docs_only.js --self-test
node contrib/opus/tools/workflow_trust_tests.js
node contrib/opus/tools/godot_shard_tests.js
```

Before applying the patch, the same two fixture commands exercise the proposed workflow from scratch files. They do not change the checkout's workflows.

## Changes to apply on the Board branch

1. In `changes`, expose `main_sha` and `pr_head_sha` as job outputs. Main pins the pushed commit and needs no PR lookup. On every other ref, fetch main once, resolve `refs/remotes/origin/main` and print `Pinned main <SHA>` in the step summary. Use the pin in the merge-tree proof and as the default docs comparison base. An explicit dispatch `base` may change the docs comparison only, never what gets merged.
2. For branches, add `pull-requests: read` beside `contents: read` and pass `GH_TOKEN: ${{ github.token }}` to `classify`. The reusable caller `main_checks.yml` grants the same read-only scopes. Before any branch early return, compare the exact proposed merged tree against the pin and inspect the open PR for this head. Pull the PR list with REST using the existing push trigger. `auto_pr.yml` can open in parallel, so retry the empty/no-exact-head result for about a minute on push. An API error is not evidence of no PR. Keep the exit status of `node` when writing its output.

   ```bash
   git diff --name-only --no-renames -z "$pin" "$merged_tree" > "$RUNNER_TEMP/merged-changes.z"
   gh api --method GET "repos/$GITHUB_REPOSITORY/pulls" \
     -f state=open -f base=main -f "head=${GITHUB_REPOSITORY_OWNER}:${GITHUB_REF_NAME}" > "$RUNNER_TEMP/pulls.json"
   node tools/ci/pr_checks.js "$GITHUB_REPOSITORY" "$GITHUB_REF_NAME" "$GITHUB_SHA" \
     "$RUNNER_TEMP/pulls.json" "$RUNNER_TEMP/merged-changes.z" > "$RUNNER_TEMP/pr-verdict.txt" || exit 1
   cat "$RUNNER_TEMP/pr-verdict.txt" >> "$GITHUB_OUTPUT"
   ```

   The helper emits the open PR's full head SHA only when it matches the commit being checked. It uses no changed paths when polling, then runs with the exact merged changed paths. The PR note is a nonempty `Rules change:` line outside a comment or code fence. No duplicate full `pull_request` trigger is needed.
3. Pass `main-sha: ${{ needs.changes.outputs.main_sha }}` to all five `merge-main` calls. The composite requires the pin, retries only that commit, and sets its checkout's `origin/main` to the verified SHA so `big_files.js` still runs its comparison. `standing-checks` requires `changes` success. `check_em_dashes.js` and `diff_vs_main.js` use the same pin.
4. Give `Rules, every battle against the saved Godot results` the step ID `parity`. Set the campaign step's `if` to `${{ !cancelled() && steps.parity.outcome == 'success' }}`. Keep the saved-result diff and artifact eligible after a parity failure. The final job's summary should print the full pin from `needs.changes.outputs.main_sha` as well as the job results.
5. Run `rules-safety` for full checks on main or a verified PR head. `All checks` fails unless `changes` passed and, on a branch, that exact commit was verified as the open PR head. It accepts a skip only for one of the four Godot jobs on a docs-only or zero-ahead plan. The summary shows the pinned main and verified PR SHA. The patch also corrects the shard comments and adds WAV, OGG and MP3 cache triggers.
6. Keep the A16 stale-record rebake. Run the death step with `-- --a16-fixture` plus the explicit temp fixture path when stale. When fresh, pass `-- --a16-fixture` with no path to select the checked-in fixture explicitly, never the installed fallback. Include `^DEATH_SEAM stale` in the summary excerpt. The fixture and its `.sheet.txt` must travel together. Refresh the committed binary and record with `python tools/recipe/sheet_fixture_hash.py --bake <Blender>` on the allowed bake lane if a fresh record is wanted on the branch. Do not regenerate only its hash.

For a slow auto-PR or a manual PR opened after the push, open the PR first, then dispatch `checks.yml` against its branch without a base override. The earlier patched run must be red, with `No open PR was verified for this exact commit` in its summary. If the branch still has the old workflow, bring in the rollout first. If the PR note was added after the run, use a new dispatch. At merge time, verify the patched `All checks` summary has `Verified PR head <SHA>` matching the PR's current head. A pre-rollout green without that line is not proof.

Hosted proof needs a parity failure with campaign skipped and evidence still uploaded, a run with main moving between two jobs that both print the same pin, an exact PR head versus a late/manual PR and main, a saved-record edit with and without a real PR note, and a fresh A16 bake. Warm the expanded asset cache with `cache_warm.yml`. The headless asset check and attach verdict appear in the existing game-check summaries.

## Coverage removed from standing gates

| Retired standing row | What stays covered and what no longer gates |
| --- | --- |
| `nem_assign_enum` | `hunter_assign_enum_check.gd` (named `nem_assign_enum_check.gd` before R589) ports the exact quick gate through 3,000 Godot campaign starts. The browser's optional `--full` distribution and return-rate study was never a standing gate and remains historical. |
| `save_fuzz` | Godot's save and recovery checks cover targeted corruption, repair, round trips and checkpoint recovery. The browser's seeded mutation sweep of arbitrary `localStorage` bytes, broad bad-ID cases across every saved collection and non-finite-credit fuzz are not ported wholesale. |
| `softlock_sweep` | Godot `sector_routes_test.gd`, game/campaign checks and bot battle still exercise live maps and battle setup. The full browser seed grids for deterministic sector regeneration, graph/column and encounter guarantees, connected terrain, legal deployment, finite hulls and living-fleet count are no longer gated as a sweep. |
| `fleet_invariants` | Saved battles and `ai_level_fleet_check.gd` exercise actual Godot fleets. The faction/sector/column/kind/archetype grid for determinism, roster/boss order, no Eclipse launch hulls, CP and size bounds, and seed diversity is not ported. |
| `table_xref` | Godot still checks table integrity on load. The cross-table roster, weapon/arc, variant, admiral, boon/patron, module/ability, relic, price/gate and squadron references, plus advisory collision/price/coverage output, are not ported as a suite. A checksum alone does not replace these reference checks. |
| `oracle_drift_guard` | Drift from frozen browser constants is no longer a product failure. The copied-browser-source/pin checks and the browser-to-Godot faction, biome, rock and planet comparisons no longer gate. Godot saved-results checks remain. |

The historical scripts are unchanged and can still be run by hand. This does not reclassify other named legacy fixtures outside the six rows in the brief.
