## Summary

One plan drives CI branch routing, job selection, the Godot matrix and standing-check skips. It keeps exact-head verification and skips Godot when the PR is not verified. Main skips Godot only for a proved docs-only push. Set the Actions variable GODOT_CHANGED_AREA_CHECKS to 0 to force full game shards.

The plan and final verdict load code from the same pinned main commit. Candidate files are data for planning, including the merge diff. Changes to `plan.js` take effect only after they merge into main.

The replacement workflows retire the standing runner's separate memory-lint gate and remove duplicate branch filters, inline selection and verdict, the pre-merge fleet check, and direct Godot campaign steps that missed script errors. The old standing workflow keeps its memory-lint behavior until rollout.

## Evidence

Before, main scheduled all four Godot jobs even after a docs-only push. The replacement planner kept standing checks on and returned no Godot jobs for a docs-only push from a shallow checkout. In the fixed samples, effects selected shard 1, tools and core used all five shards, and an unverified PR selected none. The named runner also ran audio alone on shard 4. Both campaign wrappers rejected logs with `SCRIPT ERROR` despite exit 0 and PASS text.

The trust fixture changes `plan.js` on a real candidate commit. The pinned planner still schedules Godot, and the pinned verifier rejects a skipped Godot job. It also rejects a checkout of a different main commit.

The sample plans and focused planner, workflow, auto-PR, shard, selector, and standing-row tests passed locally. Hosted **All checks** is still pending.

## Merge danger

Reversible. GitHub schedules a small routing job on non-main branch pushes because trigger filters cannot read repository code. Ineligible pushes start no PR-writing or downstream check jobs.

<!-- kept on refresh: notes and evidence below -->

## Board applies

Merge the planner code under the current workflows first. Pinned main does not have `plan.js` before that merge, so applying this YAML on the code PR would fail. Then replace the two files with the exact text below in a Board workflow PR and verify a hosted **All checks** run. No fallback runs a planner from the candidate. This includes PR 2783's late-PR retry.

### .github/workflows/checks.yml

````yaml
# The push and main callers share one plan in tools/ci/plan.js.
name: checks
on:
  push:
    branches-ignore: [main]  # Static push envelope; plan.js owns branch policy.
  workflow_call:      # main_checks.yml tests main after each merge
  workflow_dispatch:
    inputs:
      base:
        description: 'Leave empty for full checks on a verified PR. Use main to select from the diff against pinned main.'
        required: false
        default: ''
# Read-only token: no step here writes to the repo, issues or pull requests (issue 1488, audit GH-06).
permissions:
  contents: read
  pull-requests: read
concurrency:
  group: checks-${{ github.ref }}-${{ github.event_name }}   # issue 1507: a by-hand run no longer cancels the push run
  cancel-in-progress: true
jobs:
  changes:
    name: What changed (picks the checks this push needs)
    if: ${{ !github.event.deleted }}
    runs-on: ubuntu-latest
    timeout-minutes: 5
    outputs:
      eligible: ${{ steps.plan.outputs.eligible }}
      main_sha: ${{ steps.plan.outputs.main_sha }}
      pr_head_sha: ${{ steps.plan.outputs.pr_head_sha }}
      run_standing: ${{ steps.plan.outputs.run_standing }}
      run_parity: ${{ steps.plan.outputs.run_parity }}
      run_rules_safety: ${{ steps.plan.outputs.run_rules_safety }}
      run_game: ${{ steps.plan.outputs.run_game }}
      run_a16: ${{ steps.plan.outputs.run_a16 }}
      run_campaign_reads: ${{ steps.plan.outputs.run_campaign_reads }}
      game_mode: ${{ steps.plan.outputs.game_mode }}
      game_shards: ${{ steps.plan.outputs.game_shards }}
      game_core_shard: ${{ steps.plan.outputs.game_core_shard }}
      game_shard_count: ${{ steps.plan.outputs.game_shard_count }}
      skip_rows: ${{ steps.plan.outputs.skip_rows }}
    steps:
      # Pin the code first. A main run uses its event SHA even if main has moved.
      - uses: actions/checkout@v4
        with:
          ref: ${{ github.ref == 'refs/heads/main' && github.sha || 'refs/heads/main' }}
          path: trusted-main
          filter: blob:none
          sparse-checkout: tools/ci
          persist-credentials: false
      # Git operates here for the candidate diff. No candidate script or local action runs in this job.
      - uses: actions/checkout@v4
        with:
          ref: ${{ github.sha }}
          path: candidate
          filter: blob:none
          sparse-checkout: tools/ci
      - name: Plan checks
        id: plan
        working-directory: candidate
        env:
          BASE: ${{ inputs.base }}
          GH_TOKEN: ${{ github.token }}
          GODOT_CHANGED_AREA_CHECKS: ${{ vars.GODOT_CHANGED_AREA_CHECKS }}
        run: node ../trusted-main/tools/ci/plan.js
  standing-checks:
    name: Standing checks (rules, text, saves)
    needs: changes
    if: needs.changes.outputs.run_standing == 'true'
    runs-on: ubuntu-latest
    timeout-minutes: 20
    steps:
      # Use the PC lanes' sparse inputs. Checks that need omitted tracked paths read the Git index.
      - uses: actions/checkout@v4
        with:
          filter: blob:none
          sparse-checkout-cone-mode: false
          sparse-checkout: |
            /*
            !/docs/shots/
            !/docs/ship_pipeline/build_sheets/
            !/contrib/muse/design/
            !/hulls_hi/
            !/rocks_hi/
      - uses: actions/setup-node@v4
        with:
          node-version: 22
      - uses: ./.github/actions/merge-main
        with:
          main-sha: ${{ needs.changes.outputs.main_sha }}
      - name: Fleet page current after merging main
        run: node contrib/opus/tools/fleet_list.js --check-page
      - uses: actions/setup-python@v5
        with:
          python-version: '3.12'
          cache: pip
          cache-dependency-path: tools/ci/requirements.txt
      - name: Picture provenance and detail check self-test dependencies
        run: python -m pip install -r tools/ci/requirements.txt
      - name: No em dashes in changed text files (house rule)
        env:
          PIN: ${{ needs.changes.outputs.main_sha }}
        run: node contrib/opus/tools/check_em_dashes.js "$PIN...HEAD"
      # Issue 2383: rows the changes job found not needed print "SKIP: ... not needed" with the reason; only the rows
      # tools/ci/select_checks.js names can be skipped this way, and on main the list is always empty.
      - name: Run all standing checks
        env:
          CI_PLAN_MAIN: ${{ needs.changes.outputs.main_sha }}
          SKIP_ROWS: ${{ needs.changes.outputs.skip_rows }}
        run: node contrib/opus/tools/run_all_checks.js --jobs 4 --skip-rows "$SKIP_ROWS"   # issue 1489: four rows at once, same table
  godot-parity:
    name: Godot rules (saved results)
    needs: changes
    if: needs.changes.outputs.run_parity == 'true'
    runs-on: ubuntu-latest
    timeout-minutes: 30
    steps:
      # This commit's files only (blob:none), minus the review pictures no Godot check reads (docs/shots, 1.1 GB, and
      # contrib/muse, 0.13 GB; checked Nov 21 2026, issue 1487). If a Godot check ever needs them, delete the two '!' lines.
      - uses: actions/checkout@v4
        with:
          filter: blob:none
          sparse-checkout-cone-mode: false
          sparse-checkout: |
            /*
            !/docs/shots/
            !/contrib/muse/
      - uses: ./.github/actions/merge-main
        with:
          main-sha: ${{ needs.changes.outputs.main_sha }}
      - uses: actions/setup-node@v4
        with:
          node-version: 22
      - name: Get Godot 4.7.2 (headless, from main's cache)
        id: godot
        uses: ./.github/actions/setup-godot
      # If battle parity fails, keep its evidence but skip the expensive campaign comparison.
      # Each script prints PASS or FAIL and exits 1 on any FAIL, which fails this job and the PR (issue #264).
      # Issue 1654 (R405, Ryan Nov 22 2026): the browser rules twin is retired. Godot is the only rules source; every battle,
      # seeded campaign run and Nemesis scenario is compared byte for byte with the reviewed saved Godot results in the repo.
      - name: Rules, every battle against the saved Godot results
        id: parity
        if: ${{ !cancelled() && steps.godot.outcome == 'success' }}
        run: sh godot/rules/test/run_parity.sh
      - name: Saved results this branch changes compared with main
        if: ${{ !cancelled() }}
        env:
          PIN: ${{ needs.changes.outputs.main_sha }}
        run: node godot/rules/test/saved/diff_vs_main.js "$PIN" "$RUNNER_TEMP/saved_changes_vs_main.txt"
      - name: Keep changed-battles evidence
        if: ${{ !cancelled() }}
        uses: actions/upload-artifact@v4
        with:
          name: saved-godot-results
          if-no-files-found: ignore
          path: |
            ${{ runner.temp }}/voidsworn-parity-*/changed-battles.txt
            ${{ runner.temp }}/voidsworn-parity-*/saved_summary.json
            ${{ runner.temp }}/voidsworn-parity-*/summary.json
            ${{ runner.temp }}/saved_changes_vs_main.txt
      - name: Campaign, 30 seeded runs and the Nemesis scenarios against the saved Godot results
        if: ${{ !cancelled() && steps.parity.outcome == 'success' }}
        run: sh godot/campaign/test/run_campaign_checks.sh 1 30
      - name: Tree hand-off (campaign picks reach the battle)
        if: ${{ !cancelled() && steps.godot.outcome == 'success' }}
        run: sh tools/ci/campaign_checks.sh tree
  # Issue 979: Godot-only rules safety net: every battle with scoring caches on and off, byte for byte, plus the ruled
  # numbers test. Its own job, so it adds no time to the saved-results job (kept as is after the twin's retirement, R405).
  rules-safety:
    name: Rules safety net (Godot only)
    needs: changes
    if: needs.changes.outputs.run_rules_safety == 'true'
    runs-on: ubuntu-latest
    timeout-minutes: 25
    steps:
      # This commit's files only (blob:none), minus the review pictures no Godot check reads (docs/shots, 1.1 GB, and
      # contrib/muse, 0.13 GB; checked Nov 21 2026, issue 1487). If a Godot check ever needs them, delete the two '!' lines.
      - uses: actions/checkout@v4
        with:
          filter: blob:none
          sparse-checkout-cone-mode: false
          sparse-checkout: |
            /*
            !/docs/shots/
            !/contrib/muse/
      - uses: ./.github/actions/merge-main
        with:
          main-sha: ${{ needs.changes.outputs.main_sha }}
      - uses: actions/setup-node@v4
        with:
          node-version: 22
      - name: Get Godot 4.7.2 (headless, from main's cache)
        uses: ./.github/actions/setup-godot
      - name: Run Godot-only rules safety net
        run: sh godot/rules/test/safety/run_cache_check.sh
  # Issue 359: GitHub opens the game the player sees (the battle scene, HUD, effects, world, story), not only the rules.
  # Its own job, so it runs beside the parity job and has its own 25 minute limit per shard. Ship files (godot/gen) are never on
  # GitHub: ships are placeholder blocks.
  # The load step is the gate: when a script or scene does not load, the job fails there in seconds and names the file,
  # and the steps after it do not run (they would only repeat the same error, some by waiting out their time limits).
  # When everything loads, the list step and the bot battle each run even if the other fails. Every step has its own
  # time limit: load 120 s, import 300 s, the shard's part of the list 600 s (the whole list had 1080 s in one job before
  # issue 1430) and the bot battle 360 s (first selected shard only), 23 minutes in all (the A16 seam has its own job, issue 1174)
  # before setup and the Godot download, so a shard can still be cut off (shown as "cancelled") by the 25 minute limit
  # when every step runs to its cap, as on the broken test commit 138ff38; the load gate makes that rare (audit 706, 9c).
  # Full mode balances the entire headless list across five shards. Area mode runs the names selected for each area.
  # The first selected shard plays the bot battle. All checks treats the matrix as one dependency.
  godot-game:
    name: Godot game checks (${{ matrix.shard }} of ${{ needs.changes.outputs.game_shard_count }})
    needs: changes
    if: needs.changes.outputs.run_game == 'true'
    runs-on: ubuntu-latest
    timeout-minutes: 25
    strategy:
      fail-fast: false
      matrix:
        shard: ${{ fromJSON(needs.changes.outputs.game_shards) }}
    env:
      XDG_DATA_HOME: ${{ github.workspace }}/.godot_user   # user:// for every Godot run here; never a real profile
    steps:
      # This commit's files only (blob:none), minus the review pictures no Godot check reads (docs/shots, 1.1 GB, and
      # contrib/muse, 0.13 GB; checked Nov 21 2026, issue 1487). If a Godot check ever needs them, delete the two '!' lines.
      - uses: actions/checkout@v4
        with:
          filter: blob:none
          sparse-checkout-cone-mode: false
          sparse-checkout: |
            /*
            !/docs/shots/
            !/contrib/muse/
      - uses: ./.github/actions/merge-main
        with:
          main-sha: ${{ needs.changes.outputs.main_sha }}
      - uses: actions/setup-node@v4
        with:
          node-version: 22
      - name: Get Godot 4.7.2 (headless, from main's cache)
        id: godot
        uses: ./.github/actions/setup-godot
      # (a) typo insurance: compiles every .gd file and loads every .tscn under godot/ (nothing runs). No asset import is
      # needed: no script or scene preloads a texture or sound. Fails on any file that does not load and on any SCRIPT ERROR.
      - name: Load every Godot script and scene (typo check)
        id: load
        if: ${{ !cancelled() && steps.godot.outcome == 'success' }}
        run: |
          timeout -k 10 120 "$GODOT" --headless --path godot --script res://tools/ci/load_all.gd 2>&1 | tee "$RUNNER_TEMP/load_all.log"; code=${PIPESTATUS[0]}
          { echo '### Load every Godot script and scene'; echo '```'; grep -E '^load all:' "$RUNNER_TEMP/load_all.log"; echo '```'; } >> "$GITHUB_STEP_SUMMARY"
          bad=0
          if grep -q 'SCRIPT ERROR' "$RUNNER_TEMP/load_all.log"; then echo "SCRIPT ERROR lines above"; bad=1; fi
          if [ $code -ne 0 ]; then echo "load_all.gd ended with exit code $code (124 or 137 is its 120 s time limit)"; bad=1; fi
          if [ $bad -ne 0 ]; then
            echo 'The Godot checks after this step were not run: a file above does not load. Repair it first.' | tee -a "$GITHUB_STEP_SUMMARY"
            exit 1
          fi
      # The game's assets, including audio, music and painted portraits, imported as the editor would, so the checks
      # below draw with them. From main's cache, re-importing only what changed (issue 1495); fails on a real import error,
      # and the checks below still run. Details in .github/actions/godot-import/action.yml.
      - name: Import the game's assets (headless, from main's cache)
        id: import
        if: ${{ !cancelled() && steps.load.outcome == 'success' }}
        uses: ./.github/actions/godot-import
      # Use pinned selection code with the merged candidate's test list as data.
      - uses: actions/checkout@v4
        if: ${{ !cancelled() && steps.load.outcome == 'success' }}
        with:
          ref: ${{ needs.changes.outputs.main_sha }}
          path: trusted-main
          filter: blob:none
          sparse-checkout: tools/ci
          persist-credentials: false
      # The plan chooses timing shards or named area checks. The runner proves list coverage.
      - name: Headless Godot checks from the list (shard ${{ matrix.shard }})
        if: ${{ !cancelled() && steps.load.outcome == 'success' }}
        env:
          GAME_SHARD: ${{ matrix.shard }}
          GAME_MODE: ${{ needs.changes.outputs.game_mode }}
          GAME_SHARD_COUNT: ${{ needs.changes.outputs.game_shard_count }}
          GODOT_CHECKS_BUDGET: 600
        run: |
          node trusted-main/tools/ci/plan.js --game 2>&1 | tee "$RUNNER_TEMP/run_checks.log"; code=${PIPESTATUS[0]}
          { echo "### Godot checks from the list (shard $GAME_SHARD)"; echo '```'; grep -E '^  [a-z0-9_]+: |^  list: |^Ran |^PASS|^FAIL' "$RUNNER_TEMP/run_checks.log" || true; echo '```'; } >> "$GITHUB_STEP_SUMMARY"
          exit "$code"
      # (c) one battle reached from a real campaign start, played to its end by the game's AI on both sides in the real
      # battle scene. Fail on script errors and unknown events. Rotate 359, 360, 361 by changing this pin in a commit,
      # so rerunning the same revision uses the same seed. No retry. The driver stops at the first error or at 300 s.
      - name: Bot battle from a real campaign start (pinned seed)
        if: ${{ !cancelled() && steps.load.outcome == 'success' && matrix.shard == fromJSON(needs.changes.outputs.game_core_shard) }}
        run: |
          seed=361
          echo "Pinned bot battle seed: $seed" | tee -a "$GITHUB_STEP_SUMMARY"
          timeout -k 10 360 "$GODOT" --headless --path godot --script res://tools/ci/bot_battle.gd -- --seed "$seed" 2>&1 | tee "$RUNNER_TEMP/bot_battle.log"; code=${PIPESTATUS[0]}
          { echo '### Bot battle'; echo '```'; grep '^bot battle:' "$RUNNER_TEMP/bot_battle.log"; echo '```'; } >> "$GITHUB_STEP_SUMMARY"
          if grep -qE 'SCRIPT ERROR|unknown event' "$RUNNER_TEMP/bot_battle.log"; then echo "SCRIPT ERROR or unknown event lines above"; exit 1; fi
          exit $code
      - name: Campaign read checks (when rules jobs skip)
        if: ${{ !cancelled() && steps.load.outcome == 'success' && needs.changes.outputs.run_campaign_reads == 'true' && matrix.shard == fromJSON(needs.changes.outputs.game_core_shard) }}
        run: sh tools/ci/campaign_checks.sh reads
  # (d) the A16 death seam (issue 600) on its own job, so a stale fixture record never fails a branch by itself (issue 1174).
  # The record (tools/recipe/sheet_fixture_hash.py) hashes shared kit files (kit.py, export7.py, contract.py, variants.py,
  # gamedata.py, shared hardpoints.py and turrets.py), so every shared kit fix (R333) used to fail here until someone rebaked
  # on the PC: 6 of 8 failed runs on Nov 19 14:00 to 15:51 UTC. Now: a fresh record runs the seam check on the committed
  # fixture, as before. A stale record bakes A16 again here with pinned Blender 4.5.14 (one copy cached on main, issue 1487), into the runner's temp
  # folder only, and runs the same seam check on that bake: a clean seam passes, with "fixture record stale: refresh before
  # merge" in the summary; a seam failure on the fresh bake fails. A broken record (missing or unreadable) still fails.
  # godot/tools/ci/godot_checks.txt marks death_seam_check.gd "step:" so the list step does not run it a second time.
  a16-fixture:
    name: A16 death seam (fixture or fresh bake)
    needs: changes
    if: needs.changes.outputs.run_a16 == 'true'
    runs-on: ubuntu-latest
    timeout-minutes: 20
    env:
      XDG_DATA_HOME: ${{ github.workspace }}/.godot_user
    steps:
      # Keep local actions, the Blender recipe, and the Godot seam check with its fixture.
      - uses: actions/checkout@v4
        with:
          filter: blob:none
          sparse-checkout: |
            .github/actions
            tools
            godot
      - uses: ./.github/actions/merge-main
        with:
          main-sha: ${{ needs.changes.outputs.main_sha }}
      - name: Is the A16 fixture record fresh? (sheet_fixture_hash.py --check)
        id: record
        timeout-minutes: 2
        run: |
          set +e
          python3 tools/recipe/sheet_fixture_hash.py --check --quiet-stale; code=$?
          case $code in
            0) echo "state=fresh" >> "$GITHUB_OUTPUT" ;;
            3) echo "state=stale" >> "$GITHUB_OUTPUT"
               echo "fixture record stale: refresh before merge (this run bakes A16 fresh and checks the seam on that bake)" | tee -a "$GITHUB_STEP_SUMMARY" ;;
            *) echo "The fixture record is missing or unreadable (exit $code): repair it, a rebake alone will not." | tee -a "$GITHUB_STEP_SUMMARY"; exit 1 ;;
          esac
      - name: Get Godot 4.7.2 (headless, from main's cache)
        uses: ./.github/actions/setup-godot
      - name: Get Blender 4.5.14 from main's cache (stale record only)
        if: steps.record.outputs.state == 'stale'
        uses: ./.github/actions/setup-blender
      - name: Bake A16 fresh into the runner's temp folder (stale record only)
        if: steps.record.outputs.state == 'stale'
        timeout-minutes: 8
        run: |
          set +e   # the step shell is bash -e: keep going after a failed bake so its log tail is printed
          python3 tools/recipe/sheet_fixture_hash.py --bake "$BLENDER" --out "$RUNNER_TEMP/a16" > "$RUNNER_TEMP/a16_bake.log" 2>&1
          code=$?
          tail -40 "$RUNNER_TEMP/a16_bake.log"
          exit $code
      - name: Death seam check (fx/test/death_seam_check.gd)
        timeout-minutes: 5
        run: |
          args=(-- --a16-fixture)
          if [ "${{ steps.record.outputs.state }}" = "stale" ]; then
            args+=("$RUNNER_TEMP/a16/C19_51_unbaked.glb.gz")
            src="fresh bake (record stale)"
          else
            src="committed fixture"
          fi
          timeout -k 10 300 "$GODOT" --headless --path godot --script res://fx/test/death_seam_check.gd "${args[@]}" 2>&1 | tee "$RUNNER_TEMP/death_seam.log"; code=${PIPESTATUS[0]}
          { echo "### A16 death seam on the $src"; echo '```'; grep -E '^DEATH_SEAM (ship|fixture|stale|machines|inside|failures)' "$RUNNER_TEMP/death_seam.log"; echo '```'; } >> "$GITHUB_STEP_SUMMARY"
          if grep -q 'SCRIPT ERROR' "$RUNNER_TEMP/death_seam.log"; then echo "SCRIPT ERROR lines above"; exit 1; fi
          exit $code
  # One mark for eligible runs. An absent or failed plan never excuses a job.
  all-checks:
    name: All checks
    if: ${{ !cancelled() && !github.event.deleted && (needs.changes.result != 'success' || needs.changes.outputs.eligible != 'false') }}
    needs: [changes, standing-checks, godot-parity, rules-safety, godot-game, a16-fixture]
    runs-on: ubuntu-latest
    timeout-minutes: 2
    steps:
      # Do not let an empty ref default to the candidate checkout.
      - name: Require a check plan
        if: ${{ needs.changes.result != 'success' || needs.changes.outputs.main_sha == '' }}
        run: |
          echo '::error::The changes job did not produce a pinned check plan, so no check can be waived.'
          exit 1
      # Issue 2755: this exact step name is the retry signal. A planner failure must not look like a late PR.
      - name: Require exact PR head
        if: ${{ github.ref != 'refs/heads/main' && needs.changes.result == 'success' }}
        env:
          PR_HEAD_SHA: ${{ needs.changes.outputs.pr_head_sha }}
        run: |
          if [ "$PR_HEAD_SHA" != "$GITHUB_SHA" ]; then
            echo "::error::No open PR was verified for this exact commit ($GITHUB_SHA). auto_pr.yml can retry an exact push run once."
            exit 1
          fi
          echo "Verified PR head $GITHUB_SHA"
      - uses: actions/checkout@v4
        with:
          ref: ${{ needs.changes.outputs.main_sha }}
          path: trusted-main
          filter: blob:none
          sparse-checkout: tools/ci
          persist-credentials: false
      - name: Verify job results against the plan
        env:
          RESULTS: ${{ toJSON(needs) }}
        run: node trusted-main/tools/ci/plan.js --verify
````

### .github/workflows/auto_pr.yml

````yaml
# Open a pull request automatically when an agent pushes a job branch (Ryan, Nov 2 2026, FINDINGS R75).
# Nov 7 2026 (R110): the PR title comes from the issue, not the head commit (a branch created from main
# used to copy main's last commit as the title, which mislabelled PRs #203 and #204). work/issue-<n>[-arm]
# is the workhorse branch pattern (#217).
# Codex on Ryan's PC (codex/issue-<n>), Muse (muse/issue-<n>) and Claude worker threads (opus/issue-<n>, issue 359) only need to push; this opens the PR into main.
# Neon (neon/issue-<n>, R363) the same.
# The same push starts checks.yml by itself, once (issue 359). This file no longer starts the checks: doing both ran them
# twice on every push. The Board reviews and merges.
name: auto-pr
on:
  push:
    branches-ignore: [main]  # Static push envelope; plan.js owns branch policy.
  # stale_work.yml starts this for a job branch whose push opened no PR (a GitHub outage, Nov 25: 2148 and 2149).
  # Dispatch on main so older orphan branches need not contain this workflow.
  workflow_dispatch:
    inputs:
      branch:
        description: Job branch to recover
        required: true
        type: string
# One run at a time per branch, in order (never cancelled): Muse pushes a new branch and its first commit a second apart,
# and two runs racing each other both saw no pull request, so the slower one failed on 'already exists' (Nov 10, PR 409).
concurrency:
  group: auto-pr-${{ github.event_name == 'workflow_dispatch' && inputs.branch || github.ref_name }}
  cancel-in-progress: false
permissions:
  contents: read
jobs:
  route:
    if: ${{ !cancelled() && !github.event.deleted }}
    runs-on: ubuntu-latest
    timeout-minutes: 5
    outputs:
      open_pr: ${{ steps.route.outputs.open_pr }}
    steps:
      - uses: actions/checkout@v4
        with:
          ref: refs/heads/main
          path: trusted-main
          filter: blob:none
          sparse-checkout: tools/ci
          persist-credentials: false
      - id: route
        env:
          BRANCH: ${{ github.event_name == 'workflow_dispatch' && inputs.branch || github.ref_name }}
        run: node trusted-main/tools/ci/plan.js --auto-pr "$BRANCH"
  open-pr:
    needs: route
    if: needs.route.outputs.open_pr == 'true'
    permissions:
      contents: read
      pull-requests: write
    runs-on: ubuntu-latest
    # A hung gh call used to hold a runner for the default 360 minutes (issue 1488, audit GH-06).
    timeout-minutes: 5
    outputs:
      opened: ${{ steps.open.outputs.opened }}
      sha: ${{ steps.open.outputs.sha }}
      branch: ${{ steps.open.outputs.branch }}
    steps:
      - name: Open the PR if there isn't one (the push itself starts the checks)
        id: open
        env:
          GH_TOKEN: ${{ github.token }}
          BRANCH: ${{ github.event_name == 'workflow_dispatch' && inputs.branch || github.ref_name }}
          REPO: ${{ github.repository }}
          # Standing issues never close on a merge (256 is the outside-check issue, 906 Artoo's standing technical sweep, issue
          # 1488). One list for both paths below (opus_check_594) and for main_commit_lint.yml.
          STANDING: '256 906'
        run: |
          # Any closing word before ANY standing issue becomes "Refs", whichever branch or issue the PR is for (opus_check_594
          # condition 1: a runner commit saying "Closes #256" on another issue's branch would close 256 on merge).
          guard_standing() {
            for s in $STANDING; do
              sed -i -E "s/\b(close[sd]?|fix(e[sd])?|resolve[sd]?):?[[:space:]]+#$s\b/Refs #$s/Ig" body.md
            done
          }
          # Board, Nov 23 (RULEBOOK 2.5, R288): no PR body carries a closing word. Codex PRs 1758, 1759 and 1784 said
          # "Closes #N" and the Board edited each by hand; the Board closes an issue itself in the same step as the merge
          # once its scope is done. Every closing word before any issue number becomes "Refs", any case, with or without
          # a colon, and the branch's own issue gets one "Refs #N" line.
          refs_only() {
            # bare #N, owner/repo#N and full issue links: GitHub reads all three as closing references (Artoo on PR 1800)
            sed -i -E 's~\b(close[sd]?|fix(e[sd])?|resolve[sd]?):?[[:space:]]+(https://github\.com/[^/[:space:]]+/[^/[:space:]]+/issues/[0-9]+|([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)?#[0-9]+)\b~Refs \3~Ig' body.md
            if [ -n "$n" ]; then grep -q "Refs #$n\b" body.md || printf '\nRefs #%s\n' "$n" >> body.md; fi
          }
          shorten_checks() {
            LC_ALL=C awk -v issue="$n" -v keep="$1" '
              { lines[NR] = $0 }
              END {
                for (i = 1; i <= NR; i++) {
                  if (lines[i] == "## Checks run by the runner" && lines[i+1] == "" && lines[i+2] == "```") {
                    first = i + 3
                    fenced = 1
                    break
                  }
                  if (lines[i] == "Runner checks:" && lines[i+1] == "" && lines[i+2] ~ /^checks_(node|parity)\.txt$/) {
                    first = i + 2
                    break
                  }
                }
                for (i = first; first && i <= NR; i++) {
                  if (fenced && lines[i] == "```" && lines[i+1] == "" && lines[i+2] == "## Run stats (runner)") {
                    last = i - 1
                    break
                  }
                  if (!fenced && lines[i] == "## Runner (issue 377)") break
                  if (!fenced && tolower(lines[i]) ~ ("^refs #" issue "[[:space:]]*$")) last = i - 1
                }
                while (last >= first && first && lines[last] ~ /^[[:space:]]*$/) last--
                cut = last - first + 1 - 2 * keep
                for (i = 1; i <= NR; i++) {
                  if (first && cut > 0 && i == first + keep) {
                    print "(" cut " check lines cut. Full log is in the head commit message.)"
                    i += cut
                  }
                  if (i <= NR) print lines[i]
                }
              }' body.md > body-short.md
          }
          limit_body() {
            local limit="${1:-64999}"
            if [ "$(wc -c < body.md)" -le "$limit" ]; then return; fi
            shorten_checks 40
            if [ "$(wc -c < body-short.md)" -gt "$limit" ]; then
              # A few very wide log lines can make even the excerpt too long.
              shorten_checks 0
            fi
            mv body-short.md body.md
            if [ "$(wc -c < body.md)" -le "$limit" ]; then return; fi

            # If the report itself is too long, reserve room for its issue links.
            {
              printf '\n\n(Report cut to fit. Full text is in the head commit message.)\n\n'
              LC_ALL=C awk -v issue="$n" '
                {
                  line = $0
                  gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
                  if (split(line, words, /[[:space:]]+/) != 2) next
                  directive = tolower(words[1])
                  # A branch with no issue number (issue-less Muse branch): keep every valid issue link the report names.
                  if (issue == "") {
                    if (words[2] ~ /^#[0-9]+$/ && directive ~ /^(refs|close[sd]?|fix(e[sd])?|resolve[sd]?):?$/ && !(line in seen)) {
                      seen[line] = 1
                      kept[++k] = words[1] " " words[2]
                    }
                    next
                  }
                  if (words[2] != "#" issue) next
                  if (directive ~ /^refs:?$/) refs = words[1] " " words[2]
                  if (directive ~ /^(close[sd]?|fix(e[sd])?|resolve[sd]?):?$/) closes = words[1] " " words[2]
                }
                END {
                  if (issue == "") { for (i = 1; i <= k; i++) print kept[i]; exit }
                  if (refs != "") print refs
                  if (closes != "") print closes
                  if (refs == "" && closes == "") print "Refs #" issue
                }' body.md
            } > body-end.md
            # Remove any incomplete UTF-8 character at the byte cut.
            head -c "$((limit - $(wc -c < body-end.md)))" body.md |
              LC_ALL=C sed -E '$s/[\xc2-\xdf]$|[\xe0-\xef][\x80-\xbf]{0,1}$|[\xf0-\xf4][\x80-\xbf]{0,2}$//' > body-short.md
            cat body-end.md >> body-short.md
            mv body-short.md body.md
          }
          # The route job has already checked the branch, including manual dispatch.
          HEAD_SHA="$GITHUB_SHA"
          if [ "$GITHUB_EVENT_NAME" = workflow_dispatch ]; then
            HEAD_SHA=$(gh api "repos/$REPO/commits/$BRANCH" --jq .sha)
            TITLE=$(gh api "repos/$REPO/commits/$HEAD_SHA" --jq .commit.message)
          else
            # Do not pass a large push message through the environment.
            TITLE=$(jq -r '.head_commit.message' "$GITHUB_EVENT_PATH")
          fi
          # A Muse branch without issue-<n> in its name (Nov 17 audit fix D) gets a PR titled from its commit and no closing word.
          n=""; arm=""
          if printf '%s' "$BRANCH" | grep -qE 'issue-[0-9]+'; then
            n=$(printf '%s' "$BRANCH" | sed -E 's/.*issue-([0-9]+).*/\1/')
            arm=$(printf '%s' "$BRANCH" | sed -E 's/.*issue-[0-9]+-?//')
          fi
          # REST calls only, never the GraphQL-backed gh pr commands (RULEBOOK 2.5, issue 1488).
          open_prs() { gh api "repos/$REPO/pulls?state=open&head=${REPO%%/*}:$BRANCH" --jq "$1"; }
          open=$(open_prs 'length')
          if [ "$open" = "0" ]; then
            if [ "$(gh api "repos/$REPO/compare/main...$BRANCH" --jq .ahead_by)" = 0 ]; then
              echo "branch $BRANCH has no commits ahead of main yet: no pull request"
              exit 0
            fi
            ititle=""
            [ -n "$n" ] && ititle=$(gh api "repos/$REPO/issues/$n" --jq .title 2>/dev/null || true)
            if [ -n "$ititle" ]; then title="Issue $n: $ititle"; else title=$(printf '%s\n' "$TITLE" | head -1); fi
            if [ -n "$arm" ]; then title="$title [$arm arm]"; fi
            body=$(printf '%s\n' "$TITLE" | tail -n +2)
            printf '%s\n\nOpened automatically from branch %s. The Board reviews and merges.\n' "$body" "$BRANCH" > body.md
            # Every PR says "Refs #N", never a closing word (refs_only above); a branch with no issue number keeps the
            # commit text's own references, turned to Refs. Standing issues (STANDING) were the first case of this rule.
            refs_only
            guard_standing
            limit_body
            # If another run opened it in the meantime, that is a pass, not a failure.
            # Issue 2755: hand the new PR to the late-pr job, which reruns the push checks if they missed it.
            if opened=$(gh api "repos/$REPO/pulls" -f base=main -f head="$BRANCH" -f title="$title" -F body=@body.md --jq .number); then
              { echo "opened=$opened"; echo "sha=$HEAD_SHA"; echo "branch=$BRANCH"; } >> "$GITHUB_OUTPUT"
            else
              sleep 3
              # Only a successful lookup with a positive count is a race another run won (Artoo on PR 1492): a failed
              # lookup prints nothing, and an empty answer must not pass as "opened elsewhere".
              raced=$(open_prs 'length' 2>/dev/null) || raced=""
              case "$raced" in ''|*[!0-9]*) raced=0 ;; esac
              if [ "$raced" -gt 0 ]; then
                echo "PR for $BRANCH was opened by another run"
              elif [ "$(gh api "repos/$REPO/compare/main...$BRANCH" --jq .ahead_by 2>/dev/null)" = "0" ]; then
                # Muse creates its branch from main a second before its first commit: nothing to open yet, the next push opens
                # it (Nov 15: each such run failed and mailed Ryan).
                echo "branch $BRANCH has no commits ahead of main yet: no pull request on this push"
              else
                exit 1
              fi
            fi
          else
            # A later push from a runner (codex/, muse/, work/) refreshes the text, so the PR describes the newest run
            # (issue 357: PR 543 kept a first run's report after a second run replaced it). opus/ PR bodies are
            # written by hand with their evidence and are never overwritten.
            case "$BRANCH" in
              opus/*) echo "PR already open for $BRANCH" ;;
              *)
                pr=$(open_prs '.[0].number')
                # A merge-main commit carries no run report: keep the text the run wrote (PRs 2105, 2086 and 9 more
                # merged with a merge commit's message as their whole body, Nov 22 to 25).
                parents=$(gh api "repos/$REPO/commits/$HEAD_SHA" --jq '.parents | length')
                case "$parents" in ''|*[!0-9]*) echo "Could not verify parents for $HEAD_SHA; PR $pr text kept"; exit 1 ;; esac
                if [ "$parents" -gt 1 ]; then echo "head $HEAD_SHA is a merge commit: PR $pr text kept"; exit 0; fi
                # Issue 1135 kept the Board's "Refs #N" on refresh; since Nov 23 every refresh says Refs (refs_only).
                body=$(printf '%s\n' "$TITLE" | tail -n +2)
                printf '%s\n\nRefreshed from the latest push to branch %s. The Board reviews and merges.\n' "$body" "$BRANCH" > body.md
                refs_only
                guard_standing
                # Reserve room for everything under the marker before limiting the generated text.
                keep='<!-- kept on refresh: notes and evidence below -->'
                gh api "repos/$REPO/pulls/$pr" --jq '.body // ""' > current-body.md
                # gh api --jq adds a final newline. Do not grow the kept notes on each refresh.
                awk -v marker="$keep" '
                  { line=$0; sub(/\r$/, "", line); if (line == marker) keep=1
                    if (keep) { if (seen) print previous; previous=$0; seen=1 } }
                  END { if (seen && previous != "") print previous }
                ' current-body.md > kept.md

                if [ -s kept.md ]; then
                  kept_bytes=$(wc -c < kept.md)
                  if [ "$kept_bytes" -gt 64000 ]; then echo "kept notes are too large to refresh safely: PR $pr text kept"; exit 0; fi
                  limit_body "$((64998 - kept_bytes))"
                  { printf '\n'; cat kept.md; } >> body.md
                  if [ "$(wc -c < body.md)" -gt 64999 ]; then echo "combined body would exceed the limit: PR $pr text kept"; exit 0; fi
                else
                  limit_body
                fi
                gh api -X PATCH "repos/$REPO/pulls/$pr" -F body=@body.md --silent && echo "PR $pr text refreshed"
                ;;
            esac
          fi
  # Issue 2755: a push whose checks started before this job opened the PR fails "Require exact PR head". Rerun that
  # exact push run once (never a fresh run on a moving ref); any other failure is left alone.
  late-pr:
    needs: open-pr
    if: ${{ needs.open-pr.outputs.opened != '' }}
    runs-on: ubuntu-latest
    timeout-minutes: 40
    permissions:
      actions: write
      contents: read
      pull-requests: read
    steps:
      - uses: actions/checkout@v4
        with:
          ref: main
          sparse-checkout: tools/ci
      - uses: actions/setup-node@v4
        with:
          node-version: 22
      - name: Rerun the push checks if they missed the PR
        env:
          GH_TOKEN: ${{ github.token }}
          LATE_PR_ATTEMPTS: '210'
          REPO: ${{ github.repository }}
          BRANCH: ${{ needs.open-pr.outputs.branch }}
          SHA: ${{ needs.open-pr.outputs.sha }}
          PR: ${{ needs.open-pr.outputs.opened }}
        run: node tools/ci/late_pr_retry.js "$REPO" "$BRANCH" "$SHA" "$PR"
````

Refs #2787
