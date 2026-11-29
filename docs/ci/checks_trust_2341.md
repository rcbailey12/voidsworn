# R466 checks hand-off (issue 2341)

The PC brief bars changes under `.github/workflows/`. The Board can apply [the workflow patch](checks_trust_2341.patch) from the repo root after bringing in this branch. It changes `checks.yml`, `main_checks.yml` and `cache_warm.yml` and makes the composite pin mandatory in the same step. These changes are not active until the Board applies the patch.

## Changes to apply on the Board branch

1. In `changes`, add `main_sha: ${{ steps.classify.outputs.main_sha }}` and `pr_head: ${{ steps.classify.outputs.pr_head }}` to job outputs. In `classify`, handle main before any early exit by setting `pin=$GITHUB_SHA`, writing `main_sha=$pin` to `$GITHUB_OUTPUT`, and printing `Pinned main $pin` in the step summary. Main's pushed commit is the starting tree and needs no PR lookup. On every other ref, just after the existing fetch, set `pin=$(git rev-parse --verify refs/remotes/origin/main)` and emit and summarize it the same way. Use `$pin` in the existing merge-tree proof and as the default docs comparison base. An explicit dispatch `base` may change the docs comparison only, never what gets merged. Save the first line of successful `git merge-tree --write-tree HEAD "$pin"` as `merged_tree`.
2. For branches, add `pull-requests: read` beside `contents: read` and pass `GH_TOKEN: ${{ github.token }}` to `classify`. The reusable caller `main_checks.yml` grants the same read-only scopes. Before any branch early return, compare the exact proposed merged tree against the pin and inspect the open PR for this head. Pull the PR list with REST using the existing push trigger. `auto_pr.yml` can open in parallel, so retry the empty/no-exact-head result for about a minute on push. An API error is not evidence of no PR. Keep the exit status of `node` when writing its output.

   ```bash
   git diff --name-only --no-renames -z "$pin" "$merged_tree" > "$RUNNER_TEMP/merged-changes.z"
   gh api --method GET "repos/$GITHUB_REPOSITORY/pulls" \
     -f state=open -f base=main -f "head=${GITHUB_REPOSITORY_OWNER}:${GITHUB_REF_NAME}" > "$RUNNER_TEMP/pulls.json"
   node tools/ci/pr_checks.js "$GITHUB_REPOSITORY" "$GITHUB_REF_NAME" "$GITHUB_SHA" \
     "$RUNNER_TEMP/pulls.json" "$RUNNER_TEMP/merged-changes.z" > "$RUNNER_TEMP/pr-verdict.txt" || exit 1
   cat "$RUNNER_TEMP/pr-verdict.txt" >> "$GITHUB_OUTPUT"
   ```

   The patch uses the same helper with no changed paths when polling, then runs it once with the real paths. The PR note is a nonempty `Rules change:` line outside a comment or code fence. If a new PR or note appears after a run, start a dispatch on the current head. Do not add a duplicate full `pull_request` trigger.
3. Pass `main-sha: ${{ needs.changes.outputs.main_sha }}` via `with:` to all five `merge-main` calls. Make the composite reject empty pins after that and delete its legacy live-main fallback. `standing-checks` must require `needs.changes.result == 'success'` as well as a non-deletion (its explicit `if` otherwise needs care when the dependency fails). Feed the pin to `check_em_dashes.js` as `"$PIN...HEAD"` and to `diff_vs_main.js` as `"$PIN"`, using step env from the same output. Do not assume a pinned checkout updated `origin/main`.
4. Give `Rules, every battle against the saved Godot results` the step ID `parity`. Set the campaign step's `if` to `${{ !cancelled() && steps.parity.outcome == 'success' }}`. Keep the saved-result diff and artifact eligible after a parity failure. The final job's summary should print the full pin from `needs.changes.outputs.main_sha` as well as the job results.
5. Set `rules-safety.if` to `${{ needs.changes.outputs.godot == 'true' && (github.ref == 'refs/heads/main' || needs.changes.outputs.pr_head == 'true') }}`. In `all-checks`, keep the existing four-job docs/zero-ahead waiver. Also allow only the `rules-safety` job's `skipped` when `pr_head == 'false'` and the event ref is not main. Require `changes` success in both cases. No other skipped or failed job is green. Replace the obsolete `Four shards` and `405 s` comments with `Five shards` and a pointer to the recorded timings (not a fixed estimate). In `cache_warm.yml`, add `godot/**/*.wav`, `godot/**/*.ogg` and `godot/**/*.mp3` to the asset path triggers for the expanded import cache.
6. Keep the A16 stale-record rebake. Run the death step with `-- --a16-fixture` plus the explicit temp fixture path when stale. When fresh, pass `-- --a16-fixture` with no path to select the checked-in fixture explicitly, never the installed fallback. Include `^DEATH_SEAM stale` in the summary excerpt. The fixture and its `.sheet.txt` must travel together. Refresh the committed binary and record with `python tools/recipe/sheet_fixture_hash.py --bake <Blender>` on the allowed bake lane if a fresh record is wanted on the branch. Do not regenerate only its hash.

Hosted proof needs a parity failure with campaign skipped and evidence still uploaded, a run with main moving between two jobs that both print the same pin, an exact PR head versus an orphan push and main, a saved-record edit with and without a real PR note, and a fresh A16 bake. The headless asset check and attach verdict appear in the existing game-check summaries.

## Coverage removed from standing gates

| Retired standing row | What stays covered and what no longer gates |
| --- | --- |
| `nem_assign_enum` | `nem_assign_enum_check.gd` ports the exact quick gate through 3,000 Godot campaign starts. The browser's optional `--full` distribution and return-rate study was never a standing gate and remains historical. |
| `save_fuzz` | Godot's save and recovery checks cover targeted corruption, repair, round trips and checkpoint recovery. The browser's seeded mutation sweep of arbitrary `localStorage` bytes, broad bad-ID cases across every saved collection and non-finite-credit fuzz are not ported wholesale. |
| `softlock_sweep` | Godot `sector_routes_test.gd`, game/campaign checks and bot battle still exercise live maps and battle setup. The full browser seed grids for deterministic sector regeneration, graph/column and encounter guarantees, connected terrain, legal deployment, finite hulls and living-fleet count are no longer gated as a sweep. |
| `fleet_invariants` | Saved battles and `ai_level_fleet_check.gd` exercise actual Godot fleets. The faction/sector/column/kind/archetype grid for determinism, roster/boss order, no Eclipse launch hulls, CP and size bounds, and seed diversity is not ported. |
| `table_xref` | Godot still checks table integrity on load. The cross-table roster, weapon/arc, variant, admiral, boon/patron, module/ability, relic, price/gate and squadron references, plus advisory collision/price/coverage output, are not ported as a suite. A checksum alone does not replace these reference checks. |
| `oracle_drift_guard` | Drift from frozen browser constants is no longer a product failure. The copied-browser-source/pin checks and the browser-to-Godot faction, biome, rock and planet comparisons no longer gate. Godot saved-results checks remain. |

The historical scripts are unchanged and can still be run by hand. This does not reclassify other named legacy fixtures outside the six rows in the brief.
