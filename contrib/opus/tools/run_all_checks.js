'use strict';
// Node 18+, no dependencies. All child processes run from the repository root.
//
// Issue 358: the table tells the truth. A row has one of four words:
//   PASS  the check found zero failures inside the row
//   KNOWN only failures that sit on the baseline list, with the count
//   FAIL  anything else
//   SKIP  the check could not run on this machine (optional dependency)
// A PASS row never carries a failure count or a CHECK count.
// A listed id that passes (or no longer runs) is an error until it is taken
// off the list. The pack CHECK count has a ceiling in checks_baseline.json.
const fs = require('fs');
const os = require('os');
const path = require('path');
const { spawn, spawnSync } = require('child_process');
const ROOT = path.resolve(__dirname, '../../..');

// Issue 357: the rules math targets V8 in Node 22; another major gives a false parity failure.
if (require.main === module && process.versions.node.split('.')[0] !== '22') {
  console.error('FAIL: Node major 22 is required, found ' + process.versions.node + '. Use the bundled Node 22 at voidsworn_test/node/node.exe.');
  process.exit(1);
}

function readBaseline() {
  return JSON.parse(fs.readFileSync(path.join(__dirname, 'checks_baseline.json'), 'utf8'));
}

const ascii = s => String(s).replace(/[^\x20-\x7e\n\r\t]/g, '?');

// ---------- result-word rules (issue 358) ----------

function verdictLine(output) {
  const lines = String(output || '').split(/\r?\n/).map(l => l.trim()).filter(Boolean);
  for (let i = lines.length - 1; i >= 0; i--) if (/^(PASS|FAIL)\b/.test(lines[i])) return lines[i];
  return '';
}

// Issue 387: only this frozen browser symptom is known. The Godot wing check is live.
const STICKY_WING = 'FAIL UI-5 cancel paths clear the sticky wing selection: wingSel survives selectUnit, rosterPick, ' +
  'Escape through the full cancelAction chain: with a wing selected, switching ships or cancelling leaves the wing ' +
  'order armed, so the next board tap assigns a wing order the player no longer means to give';

function parseFindings(output) {
  const passIds = [], failIds = [];
  const seen = new Set();
  let summary = null;
  for (const raw of String(output || '').split(/\r?\n/)) {
    const line = raw.trim();
    if (!line || line === '---' ||
        line === 'Failing tests pin defects that are still unfixed at this pin; see the ledger README.' ||
        line === 'All pinned findings are fixed at this pin.') continue;
    const row = /^(PASS|FAIL|SKIP)\s+([A-Z][A-Z0-9]*-\d+[a-zA-Z]?)(?:\s|$)/.exec(line);
    if (row && !summary) {
      if (seen.has(row[2])) return { error: 'duplicate finding ID: ' + row[2] };
      seen.add(row[2]);
      if (/\bthrew:/i.test(line)) return { error: 'finding threw an exception: ' + row[2] };
      if (row[1] === 'SKIP') {
        if (!line.endsWith(' (out of the gate)')) return { error: 'unexpected skip: ' + row[2] };
        continue;
      }
      if (row[1] === 'FAIL' && row[2] === 'UI-5' && line !== STICKY_WING) return { error: 'UI-5 symptom changed' };
      (row[1] === 'PASS' ? passIds : failIds).push(row[2]);
      continue;
    }
    const m = /^(\d+) tests, (\d+) pass, (\d+) fail$/.exec(line);
    if (!m || summary) return { error: 'unexpected findings output: ' + line.slice(0, 160) };
    summary = { total: +m[1], pass: +m[2], fail: +m[3] };
  }
  return { passIds, failIds, summary };
}

function classifyFindings(run, baseline) {
  const { passIds, failIds, summary, error } = parseFindings(run.output);
  if (error) return { result: 'FAIL', detail: 'FAIL: ' + error };
  if (!summary) return { result: 'FAIL', detail: 'FAIL: missing findings summary' };
  if (!summary.total || summary.total !== summary.pass + summary.fail ||
      passIds.length !== summary.pass || failIds.length !== summary.fail) {
    return { result: 'FAIL', detail: 'FAIL: parsed ' + passIds.length + ' pass / ' + failIds.length + ' fail lines, summary says ' + summary.pass + ' / ' + summary.fail + ' of ' + summary.total };
  }
  const listed = new Set(baseline.knownFindingsFailures || []);
  const known = failIds.filter(id => listed.has(id));
  const unexpected = failIds.filter(id => !listed.has(id));
  const listedPasses = passIds.filter(id => listed.has(id));
  const listedMissing = [...listed].filter(id => !passIds.includes(id) && !failIds.includes(id));
  if (listedPasses.length) return { result: 'FAIL', detail: 'FAIL: listed id(s) now pass, take them off the list: ' + listedPasses.join(', ') };
  if (unexpected.length) return { result: 'FAIL', detail: 'FAIL: ' + unexpected.length + ' new failure(s): ' + unexpected.join(', ') };
  if (listedMissing.length) return { result: 'FAIL', detail: 'FAIL: listed id(s) no longer run: ' + listedMissing.join(', ') };
  const expected = summary.fail ? 1 : 0;
  if (run.code !== expected || run.signal || run.timedOut || run.error) {
    return { result: 'FAIL', detail: 'FAIL: findings process ended with ' + (run.signal || run.error || run.code) + ', expected exit ' + expected };
  }
  // Summary and parsed pass counts already agree. UI-5 alone gives no evidence the other gates ran.
  if (known.includes('UI-5') && !passIds.length) {
    return { result: 'FAIL', detail: 'FAIL: UI-5 reported without a passing gated finding' };
  }
  if (known.length) return { result: 'KNOWN', detail: 'KNOWN: ' + known.length + ' listed failure(s): ' + known.join(', ') };
  return { result: 'PASS', detail: 'PASS: all ' + summary.total + ' gated findings tests pass' };
}

const ENGINE_ERROR = /^(?:\x1b\[[0-9;]*m)*\s*(?:(?:ERROR:\s*)?(?:SCRIPT ERROR|Parse Error)\b|res:\/\/[^\r\n]*\bParse Error\b)/;

function engineErrorLine(output) {
  return String(output || '').split(/\r?\n/).map(l => l.trim()).find(l => ENGINE_ERROR.test(l)) || '';
}

function classifyPack(run, baseline) {
  const out = String(run.output || '');
  const summaries = [...out.matchAll(/SUMMARY:\s*(\d+)\s+FAIL,\s*(\d+)\s+CHECK/g)];
  if (!summaries.length) return { result: 'FAIL', detail: 'FAIL: missing check pack summary' };
  const errLine = engineErrorLine(out);
  if (errLine) return { result: 'FAIL', detail: 'FAIL: ' + errLine };
  if (summaries.length > 1) {
    const worstFail = summaries.find(m => +m[1] > 0);
    const detail = worstFail
      ? 'FAIL: multiple check pack summaries (' + summaries.length + ', reported ' + worstFail[1] + ' FAIL, ' + worstFail[2] + ' CHECK)'
      : 'FAIL: multiple check pack summaries (' + summaries.length + ')';
    return { result: 'FAIL', detail };
  }
  const m = summaries[0];
  const fails = +m[1], checks = +m[2];
  const failLines = (out.match(/^FAIL\b/gm) || []).length;
  const ceiling = Number.isFinite(baseline.checksCeiling) ? baseline.checksCeiling : 0;
  if (run.code !== 0 || fails > 0 || failLines > 0) {
    return { result: 'FAIL', detail: 'FAIL: ' + fails + ' FAIL, ' + checks + ' CHECK' + (run.code !== 0 ? ' (exit ' + run.code + ')' : '') };
  }
  if (checks > ceiling) {
    return { result: 'FAIL', detail: 'FAIL: ' + checks + ' CHECK is above the baseline ceiling of ' + ceiling };
  }
  return { result: 'PASS', detail: 'PASS: within the pack baseline' };
}

function classifyNaming(run, baseline) {
  const out = String(run.output || '');
  const summaries = [...out.matchAll(/naming_lint_game: (\d+) hard, (\d+) word/g)];
  if (!summaries.length) return { result: 'FAIL', detail: 'FAIL: missing naming summary' };
  const errLine = engineErrorLine(out);
  if (errLine) return { result: 'FAIL', detail: 'FAIL: ' + errLine };
  if (summaries.length > 1) {
    return { result: 'FAIL', detail: 'FAIL: multiple naming summaries (' + summaries.length + ')' };
  }
  const m = summaries[0];
  const hard = +m[1], word = +m[2];
  const ceiling = Number.isFinite(baseline.namingHardHits) ? baseline.namingHardHits : 0;
  if (![0, 1].includes(run.code) || hard > ceiling) {
    return { result: 'FAIL', detail: 'FAIL: ' + hard + ' hard hits above the baseline of ' + ceiling + ', ' + word + ' word hits' };
  }
  return { result: 'PASS', detail: 'PASS: naming lint within the baseline' };
}

function classifyGeneric(run, { allowEmpty = false } = {}) {
  const out = String(run.output || '');
  const lines = out.split(/\r?\n/).map(l => l.trim()).filter(Boolean);
  const failLine = lines.find(l => /^FAIL\b/.test(l)) || '';
  const errLine = engineErrorLine(out);
  const v = verdictLine(out);
  if (run.code !== 0 || failLine || errLine) {
    return { result: 'FAIL', detail: failLine || (errLine ? 'FAIL: ' + errLine : (v && /^FAIL\b/.test(v) ? v : 'FAIL: exit ' + run.code)) };
  }
  if (!lines.length && !allowEmpty) {
    return { result: 'FAIL', detail: 'FAIL: exit 0 with empty output' };
  }
  const skip = skipLines(out)[0];
  if (skip) return { result: 'SKIP', detail: skip };
  return { result: 'PASS', detail: v && /^PASS\b/.test(v) ? v : (lines.length ? 'PASS: exit 0' : 'PASS: exit 0 (silent)') };
}

const skipLines = out => out.split(/\r?\n/).map(line => line.trim()).filter(line => /^SKIP\b/.test(line));

// Hosted CI is Linux. Allow only these Windows-only probes to skip there,
// not a missing cross-platform dependency in a row that also tests Windows.
const WINDOWS_ONLY_SKIPS = new Map([
  ['contrib/opus/tools/publish_station_tests.js', /^SKIP Station publish fixtures require Windows cmd\.exe and PowerShell 5\.1$/],
  ['tools/pc/g2_export_selftest.js', /^SKIP: playtest export fixture needs Windows cmd\.exe$/],
  ['tools/pc/pause_all_selftest.js', /^SKIP Windows pause fixtures:/],
  ['tools/pc/runner_selftest.js', /^SKIP Windows fault matrix:/],
  ['tools/recipe/stage5_fail_selftest.js', /^SKIP Windows fault matrix:/],
  ['contrib/opus/tools/godot_profile_tests.js', /^SKIP: Godot profile launch test needs the Windows watchdog$/],
  ['contrib/opus/tools/gpu_slots_tests.js', /^SKIP Windows watchdog integration \(/],
  ['contrib/opus/tools/pc_jobs_1194_tests.js', /^SKIP Windows job_wrap, preflight, hand-off and doctor runs \(/],
  ['contrib/opus/tools/runner_stall_tests.js', /^SKIP Windows process and file probes:/],
  ['contrib/opus/tools/codex_lane_setup_tests.js', /^SKIP Windows setup fixture on this host$/],
  ['contrib/opus/tools/pilotd2_tests.js', /^SKIP Windows PILOTD2 stub runs \(cmd\.exe only\)$/],
  ['contrib/opus/tools/pilot3122_overlay_tests.js', /^SKIP PILOT3122 overlay fixture requires Windows$/],
  ['contrib/opus/tools/pilot3124_tests.js', /^SKIP PILOT3124 stand-ins require Windows cmd\.exe and PowerShell 5\.1$/],
  ['contrib/opus/tools/pilot2916_overlay_tests.js', /^SKIP OPUS2916 overlay fixture requires Windows cmd\.exe$/],
  ['contrib/opus/tools/bench3374_restore_3532_tests.js', /^SKIP Windows bench3374r1 restore fixtures \(Windows PowerShell 5\.1 and cmd\.exe only\)$/],
]);

function windowsSkipAllowed(file, output, platform = process.platform) {
  const allowed = WINDOWS_ONLY_SKIPS.get(file);
  const skips = skipLines(output);
  return platform !== 'win32' && Boolean(allowed) && skips.length > 0 && skips.every(line => allowed.test(line));
}

// Issue 4430 (R597): these Windows PC harness fixtures took 40 s to 383 s each under pwsh on hosted Linux.
// They run in full on Windows and in any run without CI set. Hosted Linux keeps the fast PC smoke rows.
const LINUX_CI_WINDOWS_HARNESS_SKIPS = new Set([
  'opus_job_slots_tests', 'janitor_r505_tests', 'janitor_r455_tests', 'opus_job_head_tests', 'waiter_loop_tests',
  'runner_cleanup_tests', 'relay_push_tests', 'repack_relay_mirror_tests', 'janitor_4085_tests',
  'janitor_ephemeral_tests', 'janitor_1213_tests', 'ships_snapshot_3504_tests', 'janitor_4092_tests',
  'runner_job_tests', 'helper_clone_tests', 'mirror_lock_tests', 'lane_tools_refresh_selftest',
  'sparse_worktree_4092_tests',
]);

// The reason this machine skips a harness row, or '' when the row runs.
function linuxCiHarnessSkip(name, env = process.env, platform = process.platform) {
  return Boolean(env.CI) && platform !== 'win32' && LINUX_CI_WINDOWS_HARNESS_SKIPS.has(name)
    ? 'SKIP: Windows PC harness fixture (runs locally on Windows; Linux CI runs PC smoke subset per R597)' : '';
}

function exitCodeFor(report) {
  return report.some(r => r.result === 'FAIL') ? 1 : 0;
}

// ---------- the checks ----------

function buildChecks(files = fs.readdirSync(__dirname), { noGodot = false } = {}) {
  const OPUS = 'contrib/opus/tools/';
  const MUSE = 'contrib/muse/tools/';
  const checks = [];
  const add = (file, extra = [], kind = 'normal', timeout = 300, gate = false, fast = false) => {
    checks.push({ name: path.basename(file, '.js'), file, args: extra, kind, timeout, gate, fast });
  };
  // Issue 946: mark fast rows in add() or FAST_AUTO using a complete run under 30 s.
  // A timing must include any platform-specific work. On Windows issue 962 timed
  // runner_selftest at 205 s and stage5_fail_selftest at 126 s, so both stay unmarked.
  // The same run timed the Windows gpu_slots and runner_stall probes under 15 s.
  // Issue 975 timed fx_death_spawn_tests under 5 s with the real hull.
  // Re-time when a row's cost changes. Gate rows always run.
  const FAST_AUTO = new Set([
    'authored_fx_lint_tests', 'auto_pr_body_tests', 'b1_tests', 'b3_tests', 'b4_tests', 'backlog_tests', 'board_events_review_tests', 'build_manifest_tests',
    'campaign_saves_1556_tests', 'campaign_start_test', 'capstone_mastery_tests', 'checks_truth_tests',
    'chorus_eat_core_tests', 'chorus_biomass_1484_tests', 'cinder_prizes_tests', 'combat_vfx_3563_tests', 'core_sync_tests', 'destruct_v2_tests', 'doc_check_tests',
    'death_pick_a_3562_tests', 'death_table_tests', 'effect_caps_tests', 'env_reconcile_tests', 'fleet_list_tests', 'free_exit_tests', 'fx_death_spawn_tests',
    'fx_late_shader_tests', 'gpu_slots_tests',
    'hardpoint_contract_tests', 'heat_tests', 'hull_details_tests', 'inheritance_tests', 'ion_pulse_ai_tests', 'ion_tests', 'job_bat_lint_tests',
    'lineage_tests', 'main_commit_lint_tests', 'memory_lint_tests', 'montecarlo_bot_tests', 'nemesis_121_tests', 'nemesis_122_tests',
    'look_template_check_tests', 'private_details_check_tests', 'nemesis_395_tests', 'nemesis_clash_tests', 'nemesis_teach_tests',
    'paint_sheet_camera_tests', 'prepush_check_tests', 'relic_trade_1449_tests', 'repo_media_warn_tests', 'retreat_nemesis_1480_tests', 'event_fight_retreat_1628_tests', 'eclipse_violet_1641_tests', 'reporting_238_tests', 'rules_1479_tests', 'rules_1481_tests', 'rules_1560_tests', 'runner_stall_tests',
    'seat_facts_tests', 'shadow_xp_tests', 'shield_pool_tests', 'ship_job_tests', 'squadron_auto_tests', 'story_beat3_tests',
    'story_copy_tests', 'ui_spec_tests', 'vfx_bake_quality_lint_tests', 'wave3_rename_guard_tests', 'weapon_match_tests', 'workflow_config_tests',
  ]);
  // Every *_tests.js here runs as a row, among them build_manifest_tests.js (#550, R214: each build sheet manifest's routes,
  // library entries and break-piece interiors held against its sheet; docs/ship_pipeline/build_sheets/manifest_schema.md)
  // and the report_paths_tests.js and check_em_dashes_tests.js publication and punctuation fixtures.
  // The glob below runs each one once; a second add() line would run it twice.
  // #1739: overlapping Windows lanes exhausted the row limits during relay and job proofs. The cleanup fixture
  // needs about 307 s for setup under load plus up to six 240 s scans. The job fixture allows 750 s for its probes
  // plus a separate claim race.
  const windowsRunnerTimeouts = {
    'janitor_ephemeral_tests.js': 600,
    'janitor_r505_tests.js': 900,
    'pc_jobs_1194_tests.js': 600,
    'relay_push_tests.js': 600,
    'run_all_checks_live_tests.js': 600,
    'runner_cleanup_tests.js': 1800,
    'runner_job_tests.js': 900,
  };
  // Hosted Linux rows that run within 100 s of the 300 s limit on a quiet day and time out under load (Dec 4 2026:
  // opus_job_head_tests hit 300 s, opus_job_slots_tests 219 s, runner_cleanup_tests 153 s with janitor calls,
  // r1_tests 253 s then a 300 s timeout on
  // codex/issue-2914; Dec 9 2026: janitor_r505_tests 207 s on a quiet run and 300 s timeouts on PRs 3386, 3412 and 3433,
  // with the #3431 lease fixtures adding more PowerShell starts; 336 to 359 s on the PC; janitor_r455_tests 142 to 240 s
  // on quiet runs, then a 300 s timeout on PR 3412; opus_job_slots_tests 587 s on PR 3085 and a 600 s timeout on PR 3381,
  // janitor_r505_tests 565 s on PR 3085, after the #3423 and #3431 fixtures; Dec 11 2026: relay_push_tests hit two
  // consecutive 300 s timeouts on PR 3645 under hosted full-suite pwsh load, and waiter_loop_tests hit 300 s
  // alongside three other heavy fixtures on PR 3695; Dec 13 2026: relay_push_tests ran 509 to 544 s on main's full
  // suite, then timed out at 600 s on c9248d20 and a5de1247 although it takes about 130 s on a quiet Linux box).
  // Give only these headroom on busy runners.
  const hostedRunnerTimeouts = {
    'janitor_r455_tests.js': 900,
    'janitor_r505_tests.js': 900,
    'opus_job_head_tests.js': 600,
    'opus_job_slots_tests.js': 900,
    'r1_tests.js': 600,
    'relay_push_tests.js': 900,
    'runner_cleanup_tests.js': 600,
    'waiter_loop_tests.js': 600,
  };
  files.filter(f => f.endsWith('_tests.js') || f === 'campaign_start_test.js').sort().forEach(f => {
    const timeout = process.platform === 'win32' ? windowsRunnerTimeouts[f] ?? 300 : hostedRunnerTimeouts[f] ?? 300;
    // The local pre-push runner schedules the engine scripts separately by area.
    const wiring = noGodot && ['fx_death_spawn_tests.js', 'fx_late_shader_tests.js'].includes(f);
    add(OPUS + f, wiring ? ['--wiring-only'] : [], 'normal', timeout, false, FAST_AUTO.has(path.basename(f, '.js')));
  });
  // Declare each explicit add() below in tools/ci/standing_seconds.json too
  // (1 second until measured). The trusted workflow reads only data from a PR.
  add(OPUS + 'progression_telemetry_test.js', [], 'normal', 300, false, true); // #27 step 11: per run XP by line and the F1 play log report
  add(OPUS + 'tree_effects_test.js'); // #305 jobs 1 to 4: every Glasswrights, Sunward, Eclipse and Chorus parity fixture actually fires its pick
  add(OPUS + 'tree_handoff_test.js', [], 'normal', 300, false, true); // #335: a tree pick made through the real campaign reaches the battle in both twins
  add(OPUS + 'tree_table_walk_test.js', [], 'normal', 300, false, true); // #361: every LINEAGE_TREES row is hand-off tested through the real functions or on the dated waiting list
  add(OPUS + 'tree_last_rows_test.js', [], 'normal', 300, false, true); // #529: the last seven tree rows and the you-may prompts move their numbers; fixtures carry the real lineage
  add(OPUS + 'oracle_copy_test.js', [], 'normal', 300, false, true); // #335 finding 3: the oracle copies and campaign tables match the root game files (hard, not optional)
  add('contrib/deepseek/map_pace_1117/smoke_safety_test.js', [], 'normal', 300, false, true); // #1019: the documented smoke run leaves the saved 200-sim raw files byte for byte unchanged
  add('contrib/deepseek/chorus_biomass_1118/spiral_test.js', [], 'normal', 300, false, true); // #1085: the loss spiral prices a 25 percent repair of the worst ship, capped at what it is missing
  add('contrib/deepseek/ge_economy_1118/commission_test.js', [], 'normal', 300, false, true); // #1086: one shipyard visit queues at most one Glasswright commission, even with two affordable offers
  add('tools/pc/runner_selftest.js', [], 'normal', process.platform === 'win32' ? 1200 : 600); // #1739: a loaded PC lane reached 600 s with the fault matrix still advancing
  add('tools/pc/mission/selftest.js'); // #2340: dashboard readback, including Artoo's pinned GitHub review format
  add('tools/pc/mission/pc_daemon_selftest.js', [], 'normal', 300, false, true); // #1662: the PC daemon's gate, watchdog, profile removal and job order on fakes
  add('tools/pc/g2_export_selftest.js', [], 'normal', process.platform === 'win32' ? 600 : 300); // #1100: eleven Windows export cases, up to 45 s each
  add('tools/pc/pause_all_selftest.js'); // #944: pause waits for runners and verifies each saved commit on GitHub
  add('tools/pc/lane_tools_refresh_selftest.js'); // #1018: lane tools refresh safety checks
  add('tools/pc/jobs/exe3055_ships_snapshot_selftest.js', [], 'normal', 300, false, true); // #3055: matched ship snapshot, full non-glb verify and paired control export
  add('tools/pc/jobs/stage_soak_report_selftest.js', [], 'normal', 300, false, true); // #3055: repeat-speed and memory verdicts in the packaged soak report
  add('tools/recipe/stage5_fail_selftest.js', [], 'normal', 600); // #873: stage 5 and bench 207 stop on a failed step; fake executables, static contract on other hosts
  add(OPUS + 'nem_direct_reads_report.js', [], 'normal', 300, false, true); // #364: report only, the count of direct save reads outside godot/campaign/
  add(OPUS + 'naming_lint_game.test.js', [], 'normal', 300, false, true);
  add(OPUS + 'naming_lint_game.js', [], 'naming', 600); // #3759: 134 s baseline, but two 300 s timeouts on PR 3761 beside the PC tool tests (88 s alone)
  add(OPUS + 'retired_names_lint.js', [], 'normal', 300, false, true); // #2339: live docs use current rules, seats and layouts
  add(OPUS + 'authored_fx_lint.js', ['--all'], 'normal', 300, true); // RULEBOOK 6.9a and 8.5a, authored effects and sound; the whole tree on PRs too (R594)
  add(OPUS + 'look_template_check.js', [], 'normal', 300, true); // #3308: Ryan's bar on new or changed Neon reviews
  add(OPUS + 'private_details_check.js', [], 'normal', 300, true, true); // #3831: no personal email, account line or private chat link under contrib/ and docs/ (public repo)
  add(OPUS + 'repo_media_warn.js', [], 'normal', 300, true); // #3396: warning-only media growth outside allowed roots
  add(OPUS + 'shader_pow_2092.js', [], 'normal', 300, false, true); // #2092: no shader pow(x, 2.0) on a base that can be negative (Vulkan undefined); write d * d
  add(OPUS + 'wired_check.js', ['--list', '8'], 'normal', 300, false, true); // #2180 (Duet W2): report row only, built-but-off features; without --strict it never fails a check
  add(OPUS + 'checkpack/checks.js', [], 'pack', 300, false, true);
  add('.claude/hooks/guard.test.cjs', [], 'normal', 300, false, true);
  add('tools/ci/big_files.js', ['--self-test'], 'normal', 300, false, true); // #4085: the self-test enforces the tracked file size allowlist.
  add(OPUS + 'pc_ephemeral_lint.js', ['--self-test'], 'normal', 300, false, true); // #3399: self-test row; warning-only lint prints below the table and never fails
  add(OPUS + 'job_bat_lint.js', [], 'normal', 300, false, true); // #3513: pre-queue static and PS 5.1 lint over tracked PC job bats and sibling .ps1 helpers
  add('tools/ci/ui_font_lint.js', [], 'normal', 300, false, true); // #4446: one UI font loader; font overrides may only go down
  add('tools/ci/ui_font_lint_tests.js', [], 'normal', 300, false, true); // #4446: planted loader and override fixtures
  add('tools/ci/ui_voice_lint.js', [], 'normal', 300, false, true); // #4581 (UI-BIBLE-LOCK-1, Wave 1 PR A): one Voidsworn voice gate; ratcheting baseline in ui_voice_lint_baseline.json
  add('tools/ci/ui_voice_lint_tests.js', [], 'normal', 300, false, true); // #4581: planted positive and negative fixtures for every voice rule
  add('tools/ci/ceilings_guard_tests.js', [], 'normal', 300, false, true); // #4685: fixtures and the live tree against pinned main
  add('tools/ci/export_campaign_target_test.js', [], 'normal', 300, false, true); // #4621, #4991: export_campaign refuses live table overwrites and seals scratch/pilot outputs
  add('tools/ci/recipe_batch_exit_code_test.js', [], 'normal', 300, false, true); // #4633, #4991: recipe bats pass --python-exit-code 1 before Blender Python and guard stale audit.json
  add('tools/ci/vfx_manual_bake_safety_test.js'); // #4636, #4991: manual VFX launchers and packers write isolated scratch outputs only
  add('tools/ci/phase0_kit_plumbing_tests.js', [], 'normal', 300, false, true); // #5325: Stage 3 Phase 0 pure-NumPy shard_pack, geometry_guards, and pbr_layer0 tests
  add(OPUS + 'music_loudness.js', ['--selftest'], 'normal', 300, false, true);
  add(OPUS + 'vfx_bake_quality_lint.js', [], 'normal', 300, true, true); // #3563: anti-stub VFX atlas and manifest lint with SHA-256 burn-down allowlist
  add(OPUS + 'fast_selection_test.js', [], 'normal', 300, false, true); // #946: --fast selects exactly the marked rows plus the gate; a plain run still runs every row
  // R466: the frozen browser sweeps, hunter enumeration and drift guard are not Godot gates.
  // Their coverage ledger is in docs/ci/checks_trust_2341.md. The hunter assertion moved to the Godot check list.
  add(MUSE + 'findings_tests/findings_tests.js', ['--repo', ROOT], 'findings', 300, false, true);
  add(MUSE + 'cutover_gate/fixture_check.js', [ROOT, path.join(ROOT, MUSE, 'importer_fixtures'), path.join(ROOT, MUSE, 'harness/game_loader.js')], 'optional', 300, false, true);
  return checks;
}

// Issue 946: under --fast a row runs when it is marked fast or it is the gate.
function fastSelected(checks) {
  return checks.filter(c => c.fast || c.gate);
}

// Issue 2842: CI uses the changes job's exact list. Older workflows plan on the branch but run checks on the
// merge with main, so the selector beside this runner may have different rules. Local calls still use that selector.
function selectionSkips(checks, list, planRows) {
  if (planRows !== undefined && list !== planRows) throw new Error('--skip-rows does not match the CI plan');
  const names = String(list || '').split(',').map(n => n.trim()).filter(Boolean);
  const skips = new Map();
  if (!names.length) return skips;
  // Loaded only when asked, so a copy of this runner outside a full checkout (a PC lane's tools, a test fixture) still runs.
  const skipReason = planRows === undefined ? require('../../../tools/ci/select_checks.js').skipReason
    : () => 'not needed by the CI plan (see the What changed job)';
  for (const name of names) {
    const row = checks.find(c => c.name === name);
    if (!row) throw new Error('--skip-rows names an unknown row: ' + name);
    if (row.gate) throw new Error('--skip-rows cannot skip a gate row: ' + name);
    const why = skipReason(name);
    if (!why) throw new Error('--skip-rows may only name rows tools/ci/select_checks.js skips: ' + name);
    skips.set(name, 'SKIP: ' + why);
  }
  return skips;
}

const shardCount = 4;

// Issue 4091: median recorded seconds from four green full-main runs, with green PR results for newer rows.
// Use one second for new or previously skipped rows until they have a measured time.
// Assign the longest remaining row to the lightest runner. Equal times keep table
// order, equal loads favor the lowest index, and waived rows stay in the log at zero cost.
function standingShards(checks, skips, seconds = require('../../../tools/ci/standing_seconds.json')) {
  if (!seconds || typeof seconds !== 'object' || Array.isArray(seconds)) throw Error('Invalid standing timings');
  for (const [id, time] of Object.entries(seconds)) {
    if (id === 'prototype' || Object.hasOwn(Object.prototype, id) ||
        !/^[A-Za-z0-9_][A-Za-z0-9_.-]*$/.test(id) || !Number.isFinite(time) || time <= 0) {
      throw Error('Invalid standing declaration: ' + JSON.stringify(id));
    }
  }
  const ids = new Set();
  const weighted = checks.map(check => {
    const id = check.name;
    if (ids.has(id)) throw new Error('Duplicate standing row: ' + id);
    ids.add(id);
    const time = Object.hasOwn(seconds, id) ? seconds[id] : 1;
    return { check, cost: skips.has(id) ? 0 : Math.round(time * 100) };
  });
  const shardLoads = Array(shardCount).fill(0);
  const shards = Array.from({ length: shardCount }, () => []);
  for (const { check, cost } of weighted.sort((a, b) => b.cost - a.cost)) {
    const shard = shardLoads.indexOf(Math.min(...shardLoads));
    shards[shard].push(check);
    shardLoads[shard] += cost;
  }
  return shards;
}

// ---------- running ----------

// Issue 1739: a PC lane runs these checks inside its own runner, whose job variables (the issue it holds, its model,
// its scratch, its watchdog settings) would leak into every fixture that starts a stand-in runner, job or
// watchdog. runner_selftest's lane fixture passed alone on the PC and failed only inside lanes 1667 and 1693. Each row
// gets the environment a person's own shell would give it. Keep the GPU lane restrictions.
const LANE_VARIABLES = /^(?:PC_RUN_[A-Z_]+|PC_RUNNER_[A-Z_]+|PC_TEST_[A-Z_]+|PC_STEP_[A-Z_]+|PC_WAIT_[A-Z_]+|PC_HANDOFF_SID|PC_MIRROR_LOCK_WAIT_SECONDS|CODEX_[A-Z_]+|WORK_[A-Z_]+|TMO_[A-Z_]+|CHECKS_OK|NODE_EXIT|PARITY_EXIT)$/i;
function rowEnv(env = process.env) {
  const clean = {};
  // The plan belongs to this standing run, not to a row that starts its own runner fixture.
  for (const [name, value] of Object.entries(env)) if (!LANE_VARIABLES.test(name) && name.toUpperCase() !== 'SKIP_ROWS') clean[name] = value;
  return clean;
}

function usesPcFixtures(c) {
  return /^(?:board_events_review_tests|runner_.*(?:tests?|selftest)|.*relay.*_tests|lane_tools_refresh_selftest|pc_jobs_1194_tests|issue2320_bats_tests|waiter_loop_tests)$/.test(c.name);
}

function fixtureParent(env, currentTemp) {
  // Keep the fixtures beside, not inside, the live scratch when the runner supplies both paths.
  // The live GUID adds about 50 characters. Git for Windows can otherwise fail inside the deeper salvage fixture.
  if (env.PC_RUN_TEMP && env.PC_RUN_SCRATCH &&
      path.resolve(currentTemp) === path.resolve(env.PC_RUN_SCRATCH) &&
      path.dirname(path.resolve(currentTemp)) === path.resolve(env.PC_RUN_TEMP)) return env.PC_RUN_TEMP;
  return currentTemp;
}

function fixtureEnv(env, root) {
  const clean = rowEnv(env);
  for (const name of Object.keys(clean)) {
    if (/^(?:TEMP|TMP|TMPDIR|GIT_.*|USERPROFILE|APPDATA|LOCALAPPDATA|O|R|ROOT|BOARD|ISSUE|ARM|PUSHMODE|CX|OCX|STALL_MIN|CHECK_CAP|PARITY_CAP|OPENCODE_CONFIG(?:_DIR)?|PYTHONPYCACHEPREFIX|VS_ROOT)$/i.test(name)) delete clean[name];
  }
  const scratch = path.join(root, 't');
  const profile = path.join(root, 'p');
  for (const dir of [scratch, profile, path.join(profile, 'local'), path.join(profile, 'roaming')]) fs.mkdirSync(dir);
  return { ...clean, TEMP: scratch, TMP: scratch, TMPDIR: scratch, USERPROFILE: profile,
    APPDATA: path.join(profile, 'roaming'), LOCALAPPDATA: path.join(profile, 'local'),
    GIT_CONFIG_GLOBAL: path.join(profile, 'gitconfig'), GIT_CONFIG_NOSYSTEM: '1' };
}

function printRow(row) {
  console.log(row.result + ': ' + row.check + ' (' + row.seconds.toFixed(2) + ' s) | ' + row.detail);
  if (row.result === 'FAIL') console.log('\nFAIL ' + row.check + ' output:\n' + failOutput(row.output));
}

// #3515: hosted pwsh 7.6.10 aborted in several unrelated fixtures within five seconds
// (job 150351782405). Match the corrupt .NET 10 assembly name after ascii() conversion.
function traceSourceCrash(row) {
  if (row.result !== 'FAIL' || row.exitCode !== 1) return false;
  // Consume the entire diagnostic. Never discard unrelated errors or assertion stacks.
  const lines = row.output.split(/\r?\n/).map(line => line.trim()).filter(Boolean);
  if (lines[0] === 'pwsh exited (SIGABRT):' || lines[0] === 'pwsh version probe failed (SIGABRT):') lines.shift();
  const banner = 'An error has occurred that was not properly handled. Additional information is shown below. The PowerShell process will exit.';
  if (lines[0] === banner) lines.shift();
  else if (lines[lines.length - 1] === banner) lines.pop();
  return lines[0] === 'Unhandled exception. System.IO.FileLoadException: The given assembly name was invalid.' &&
    lines[1] === "File name: 'System.Diagnostics.TraceSource, Version=10.0.0.0, Culture=neutral, PublicKeyToke??'" &&
    lines[2] === 'at System.Reflection.AssemblyNameParser.Parse(ReadOnlySpan`1 name)' &&
    (lines.length === 3 || (lines.length === 4 &&
      lines[3] === 'at System.Reflection.AssemblyName.ParseAsAssemblySpec(Char* pAssemblyName, Void* pAssemblySpec)'));
}

// Issue 1739: a FAIL row keeps its whole output in the log (the first 15 lines hid every Windows-only cause). Only a
// runaway output is cut, keeping its first and last 1000 lines.
function failOutput(text) {
  const lines = String(text || '').split(/\r?\n/);
  if (lines.length <= 2000) return lines.join('\n');
  return lines.slice(0, 1000).concat(['... ' + (lines.length - 2000) + ' lines cut ...'], lines.slice(-1000)).join('\n');
}

async function execute(c, baseline) {
  const start = Date.now();
  const row = { check: c.name, result: 'FAIL', seconds: 0, detail: '', output: '' };
  let temp, fixture;
  try {
    const isolated = usesPcFixtures(c);
    if (isolated) {
      const scratch = os.tmpdir();
      const parent = fixtureParent(process.env, scratch);
      try { fixture = fs.mkdtempSync(path.join(fs.realpathSync.native(parent), 'vsc-')); }
      catch (e) {
        // An agent sandbox can grant just the current scratch. Post-agent lane checks have the ordinary TEMP rights.
        if (parent === scratch || !['EACCES', 'EPERM', 'ENOENT'].includes(e.code)) throw e;
        fixture = fs.mkdtempSync(path.join(fs.realpathSync.native(scratch), 'vsc-'));
      }
    }
    const env = isolated ? fixtureEnv(process.env, fixture) : rowEnv();
    const original = path.join(ROOT, c.file);
    const source = fs.readFileSync(original, 'utf8');
    let childArgs = [original, ...c.args];
    const compact = source.trim().replace(/\s/g, '');
    if (compact.length && compact.length % 4 === 0 && /^[A-Za-z0-9+/]+={0,2}$/.test(compact)) {
      const decoded = Buffer.from(compact, 'base64');
      if (decoded.toString('base64') !== compact) throw new Error('Invalid base64');
      temp = fs.mkdtempSync(path.join(__dirname, '.checks-temp-'));
      const target = path.join(temp, 'decoded.js');
      fs.writeFileSync(target, decoded);
      // Compile the temporary source with the original module location so sibling
      // requires and __dirname keep working without changing the stored tool.
      const bootstrap = "const fs=require('fs'),M=require('module'),p=require('path');const f=process.argv[1],t=process.argv[2];process.argv=[process.execPath,f,...process.argv.slice(3)];const m=new M(f);m.filename=f;m.paths=M._nodeModulePaths(p.dirname(f));require.main=m;m._compile(fs.readFileSync(t,'utf8'),f);";
      childArgs = ['-e', bootstrap, original, target, ...c.args];
    }
    const run = await new Promise(resolve => {
      // Issue 1194: tmo.bat hands steps to the installed tools_live copy; a check tests this checkout's own watchdog.
      const child = spawn(process.execPath, childArgs, { cwd: fixture || ROOT,
        env: { ...env, VS_ROOT: fixture || ROOT, TMO_OWN_COPY: '1' }, windowsHide: true });
      let output = '', error, timedOut = false;
      const timer = setTimeout(() => {
        timedOut = true;
        if (process.platform === 'win32') {
          const killer = spawn('taskkill', ['/pid', String(child.pid), '/T', '/F'], { windowsHide: true, stdio: 'ignore' });
          killer.on('error', () => child.kill());
        } else child.kill('SIGKILL');
      }, c.timeout * 1000);
      child.stdout.on('data', b => { output += b; });
      child.stderr.on('data', b => { output += b; });
      child.on('error', e => { error = e.message; });
      child.on('close', code => { clearTimeout(timer); resolve({ output, code, error, timedOut }); });
    });
    row.output = ascii(run.output);
    row.exitCode = run.code;
    if (run.timedOut) { row.detail = 'FAIL: timed out after ' + c.timeout + ' s'; return row; }
    if (run.error) throw new Error(run.error);
    if (c.kind === 'optional' && run.code !== 0 && /ENOENT|Cannot find module|not recognised|Godot.*(?:not found|required|missing)/i.test(run.output)) {
      row.result = 'SKIP';
      row.detail = 'SKIP: ' + (run.output.split(/\r?\n/).find(l => /ENOENT|Cannot find module|not recognised|Godot/i.test(l)) || 'Missing dependency');
      return row;
    }
    let verdict;
    if (c.kind === 'findings') verdict = classifyFindings(run, baseline);
    else if (run.code === 0 && skipLines(run.output).length) verdict = classifyGeneric(run);
    else if (c.kind === 'naming') verdict = classifyNaming(run, baseline);
    else if (c.kind === 'pack') verdict = classifyPack(run, baseline);
    else verdict = classifyGeneric(run, { allowEmpty: Boolean(c.allowEmpty) });
    // Issue 1530: the auto-discovered job head test can pass its static checks while skipping PowerShell.
    // Hosted Linux skips the row before it gets here (issue 4430). Any CI run that does execute it needs the final verdict.
    if (c.name === 'opus_job_head_tests' && process.env.CI && verdict.result === 'PASS' && !/^PASS ps1 fixtures:/m.test(run.output)) {
      verdict = { result: 'FAIL', detail: 'FAIL: PowerShell job head fixtures did not finish in CI' };
    }
    row.result = verdict.result;
    row.detail = verdict.detail;
  } catch (e) {
    row.result = c.kind === 'optional' && e.code === 'ENOENT' ? 'SKIP' : 'FAIL';
    row.detail = (row.result === 'SKIP' ? 'SKIP: ' : 'FAIL: ') + e.message;
  } finally {
    if (temp) fs.rmSync(temp, { recursive: true, force: true });
    // Keep failure evidence. Remove only the directory mkdtemp returned, once its child closed.
    if (fixture && row.result !== 'FAIL') {
      try { fs.rmSync(fixture, { recursive: true, force: true, maxRetries: 3 }); }
      catch (e) { console.log('Fixture kept: ' + fixture + ' (' + e.code + ')'); }
    }
    row.seconds = Math.round((Date.now() - start) / 10) / 100;
    row.detail = ascii(row.detail).replace(/[\r\n\t]+/g, ' ');
  }
  return row;
}

// Issue 1489 (audit GH-07): --jobs N runs up to N rows at once (GitHub passes --jobs 4). Each row still prints its
// "Running" line when it starts and its result line, with any failure detail, in one piece when it ends; the final table
// keeps the list order, so the table and exit code are the same as a serial run. Without --jobs it stays serial (1),
// so a PC run reads its log live row by row as before (issue 962).
async function main() {
  const args = process.argv.slice(2);
  let only, shard, jobs = 1, skipList = '';
  for (let i = 0; i < args.length; i++) {
    if (args[i] === '--only' && args[i + 1] && !args[i + 1].startsWith('--')) only = args[++i];
    else if (args[i] === '--jobs' && /^[1-9][0-9]?$/.test(args[i + 1] || '')) jobs = Number(args[++i]);
    else if (['--standing-shard', '--shard'].includes(args[i]) && !shard &&
        /^[1-9]\d*$/.test(args[i + 1]) && Number(args[i + 1]) <= shardCount) shard = Number(args[++i]);
    else if (args[i] === '--skip-rows' && i + 1 < args.length && !args[i + 1].startsWith('--')) skipList = args[++i];
    else if (!['--json', '--fast', '--dry-run', '--no-godot'].includes(args[i])) { console.error(`Usage: node run_all_checks.js [--json] [--fast] [--dry-run] [--no-godot] [--only <name>] [--jobs <1-99>] [--skip-rows <a,b>] [--standing-shard|--shard <1-${shardCount}>]`); process.exit(1); }
  }
  if (shard && args.includes('--dry-run') && !args.includes('--jobs')) jobs = 4;
  if (shard && (only || args.includes('--fast') || jobs !== 4)) throw new Error('Standing shards need --jobs 4 without --fast or --only');
  const checks = buildChecks(undefined, { noGodot: args.includes('--no-godot') });
  const planRows = process.env.GITHUB_ACTIONS === 'true' ? process.env.SKIP_ROWS : undefined;
  let skips;
  try { skips = selectionSkips(checks, skipList, planRows); } catch (e) { console.error('FAIL: ' + e.message); process.exit(1); }
  const onlyList = only ? only.split(',').map(n => n.trim()).filter(Boolean) : [];
  const unknownOnly = onlyList.filter(o => !checks.some(c => c.name === o || c.file === o));
  if (only && (!onlyList.length || unknownOnly.length)) { console.error('Unknown check: ' + (unknownOnly.length ? unknownOnly.join(', ') : only) + '\nNames: ' + checks.map(c => c.name).join(', ')); process.exit(1); }
  const selected = shard ? standingShards(checks, skips)[shard - 1]
    : onlyList.length ? checks.filter(c => onlyList.some(o => c.name === o || c.file === o)) : checks;
  const skipFor = c => skips.get(c.name) || (args.includes('--fast') && !c.fast && !c.gate ? 'SKIP: fast' : '');
  if (args.includes('--dry-run')) {
    for (const c of selected) {
      const reason = skipFor(c);
      // The label differs from a planner skip because readers compare the plain SKIP rows with the plan.
      const harness = linuxCiHarnessSkip(c.name);
      console.log(c.name + (reason ? ' | SKIP | ' + reason : harness ? ' | SKIP (Linux CI) | ' + harness : ' | RUN'));
    }
    return;
  }
  const baseline = readBaseline();
  const report = new Array(selected.length);
  const waived = new Set();
  const interrupted = [];
  const runOne = async (c, i, previous) => {
    // A gating row is never downgraded to SKIP: --fast still runs it, and a SKIP that still happens is a FAIL.
    // Issue 946: --fast selects by the fast mark from the timed run, not by the limit.
    const planned = skipFor(c);
    const reason = planned || linuxCiHarnessSkip(c.name);
    if (reason) {
      // The trusted standing inventory knows only the plan's waivers, so a harness skip must not count as one.
      if (planned) waived.add(c.name);
      const row = { check: c.name, result: 'SKIP', seconds: 0, detail: reason, output: '' };
      report[i] = row;
      console.log('Running ' + c.name + ' (limit ' + c.timeout + ' s)...');
      printRow(row);
      return;
    }
    console.log('Running ' + c.name + ' (limit ' + c.timeout + ' s)...');
    const row = await execute(c, baseline);
    // Run the entire interrupted fixture once in a fresh process after the parallel batch.
    // Never retry a missing shell, timeout, or ordinary test failure.
    if (!previous && process.env.CI && c.kind === 'normal' && traceSourceCrash(row)) {
      console.log('WARN: pwsh TraceSource crash in ' + c.name + ', deferring one full rerun\n' + failOutput(row.output));
      interrupted.push({ i, row });
      return;
    }
    if (previous) {
      row.previousAttempt = previous;
      row.seconds = Math.round((previous.seconds + row.seconds) * 100) / 100;
      if (row.result === 'SKIP') {
        row.result = 'FAIL';
        row.detail = 'FAIL: interrupted fixture skipped on rerun: ' + row.detail;
      }
    }
    if (row.result === 'SKIP' && (c.gate || (process.env.CI && !windowsSkipAllowed(c.file, row.output)))) {
      row.result = 'FAIL';
      row.detail = 'FAIL: ' + (c.gate ? 'gating row would skip' : 'check could not run in CI') + ': ' + row.detail;
    }
    report[i] = row;
    printRow(row);
  };
  // Shards already run longest first. Other parallel runs prioritize extended
  // timeouts, then rows without the fast mark, while retaining table order.
  const rank = c => (c.timeout > 300 ? 0 : c.fast ? 2 : 1);
  const order = selected.map((c, i) => i);
  if (jobs > 1 && !shard) order.sort((a, b) => rank(selected[a]) - rank(selected[b]) || a - b);
  let next = 0;
  const worker = async () => { while (next < order.length) { const i = order[next++]; await runOne(selected[i], i); } };
  await Promise.all(Array.from({ length: Math.min(jobs, selected.length || 1) }, worker));
  for (const { i, row } of interrupted) await runOne(selected[i], i, row);
  console.log('\ncheck | result | seconds | detail');
  console.log('--- | --- | --- | ---');
  for (const r of report) console.log(`${r.check} | ${r.result} | ${r.seconds.toFixed(2)} | ${r.detail}`);
  const skipped = report.filter(r => r.result === 'SKIP').map(r => r.check);
  if (skipped.length) console.log('\nSKIP: ' + skipped.join(', '));
  // Issue 3396: media added or grown outside allowed roots warns without failing the run.
  const mediaRow = report.find(r => r.check === 'repo_media_warn' && r.result === 'PASS');
  if (mediaRow) {
    const warnLines = ascii(mediaRow.output || '').split(/\r?\n/).filter(l => /^WARN /.test(l));
    if (warnLines.length) {
      console.log('\nrepo media (warning only):');
      for (const l of warnLines) console.log(l);
    }
  }
  // Issue 3399: new or changed PC job scripts creating top-level voidsworn_test folders warn, never fail.
  if (report.some(r => r.check === 'pc_ephemeral_lint' && r.result === 'PASS')) {
    const eph = spawnSync(process.execPath, [path.join(ROOT, 'contrib/opus/tools/pc_ephemeral_lint.js')], { cwd: ROOT, encoding: 'utf8', windowsHide: true });
    const lines = ascii(eph.stdout || '').split(/\r?\n/).filter(l => /^(WARN|SKIP) /.test(l));
    console.log('\npc ephemeral lint (warning only):' + (lines.length ? '' : ' no new top-level voidsworn_test scratch paths'));
    for (const l of lines) console.log(l);
  }
  if (args.includes('--json')) fs.writeFileSync(path.join(ROOT, 'checks_report.json'), JSON.stringify(report, null, 2) + '\n');
  if (shard && process.env.GITHUB_OUTPUT) {
    // Windows-only probes still run on Linux and may legitimately report SKIP.
    // So may the harness fixtures of issue 4430, which are not launched there.
    // Only the planner's waivers are marked true, to match the trusted inventory.
    const rows = report.map(r => [r.check, waived.has(r.check)]);
    fs.appendFileSync(process.env.GITHUB_OUTPUT, 'suite' + shard + '=' + JSON.stringify(rows) + '\n');
  }
  process.exitCode = exitCodeFor(report);
}

if (require.main === module) {
  main().catch(e => { console.error(ascii(e.stack)); process.exitCode = 1; });
}

module.exports = { selectionSkips, standingShards, rowEnv, fixtureEnv, fixtureParent, usesPcFixtures, classifyFindings, classifyPack, classifyNaming, classifyGeneric, verdictLine, parseFindings, exitCodeFor, ROOT, buildChecks, fastSelected, windowsSkipAllowed, LINUX_CI_WINDOWS_HARNESS_SKIPS, linuxCiHarnessSkip };
