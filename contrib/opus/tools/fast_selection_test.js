'use strict';
// Issue 946: --fast runs the rows that are actually fast.
// Proves the selection contract of run_all_checks.js:
//   - row names are unique and retired browser gates are absent;
//   - fastSelected() returns exactly the rows marked fast plus the gate, even with no fast mark on the gate;
//   - representative rows land on the expected side, including the two slow Windows matrices;
//   - the CLI agrees: --fast --only on an unmarked row prints "SKIP: fast".
// A plain run still runs every row; that is proven by the delivery run of the
// suite itself, not inside this test (a nested full run would take minutes).
const fs = require('fs');
const Module = require('module');
const os = require('os');
const path = require('path');
const { spawnSync } = require('child_process');
const { buildChecks, fastSelected, selectionSkips, windowsSkipAllowed, ROOT } = require('./run_all_checks.js');
const { BROWSER_ROWS, ROW_GROUPS } = require('../../../tools/ci/select_checks.js');

const failures = [];
function check(label, ok) {
  console.log((ok ? 'ok   ' : 'BAD  ') + label);
  if (!ok) failures.push(label);
}

const checks = buildChecks();
const names = checks.map(c => c.name);
check('row names are unique', new Set(names).size === names.length);

const station = 'contrib/opus/tools/publish_station_tests.js';
const stationSkip = 'SKIP Station publish fixtures require Windows cmd.exe and PowerShell 5.1';
check('only the Station Windows fixtures can skip on Linux',
  windowsSkipAllowed(station, stationSkip, 'linux') && !windowsSkipAllowed(station, stationSkip, 'win32') &&
  !windowsSkipAllowed(station, stationSkip + '\nSKIP missing lint', 'linux'));

const pilot3122 = checks.find(c => c.name === 'pilot3122_overlay_tests');
const pilot3122Skip = 'SKIP PILOT3122 overlay fixture requires Windows';
check('PILOT3122 accepts its Windows-only skip on Linux',
  Boolean(pilot3122) && windowsSkipAllowed(pilot3122.file, pilot3122Skip, 'linux'));
check('PILOT3122 rejects skips on Windows and unexpected skips on Linux',
  Boolean(pilot3122) && !windowsSkipAllowed(pilot3122.file, pilot3122Skip, 'win32') &&
  !windowsSkipAllowed(pilot3122.file, pilot3122Skip + '\nSKIP missing dependency', 'linux'));

const pilot3124 = checks.find(c => c.name === 'pilot3124_tests');
const pilot3124Skip = 'SKIP PILOT3124 stand-ins require Windows cmd.exe and PowerShell 5.1';
check('PILOT3124 accepts its Windows-only skip on Linux',
  Boolean(pilot3124) && windowsSkipAllowed(pilot3124.file, pilot3124Skip, 'linux'));
check('PILOT3124 rejects skips on Windows and unexpected skips on Linux',
  Boolean(pilot3124) && !windowsSkipAllowed(pilot3124.file, pilot3124Skip, 'win32') &&
  !windowsSkipAllowed(pilot3124.file, pilot3124Skip + '\nSKIP missing dependency', 'linux'));

for (const n of ['nem_assign_enum', 'save_fuzz', 'softlock_sweep', 'fleet_invariants', 'table_xref', 'oracle_drift_guard']) {
  check('retired browser row absent: ' + n, !names.includes(n));
}

const selected = new Set(fastSelected(checks).map(c => c.name));
const expected = new Set(checks.filter(c => c.fast || c.gate).map(c => c.name));
check('fastSelected returns exactly the marked rows plus the gate',
  selected.size === expected.size && [...expected].every(n => selected.has(n)));
const unmarkedGate = { name: 'fixture_gate', gate: true, fast: false };
check('gate rows are selected without a fast mark', fastSelected([unmarkedGate])[0] === unmarkedGate);

const mustRun = ['b1_tests', 'gpu_slots_tests',
  'checks', 'findings_tests', 'fixture_check',
  'tree_last_rows_test', 'fast_selection_test'];
for (const n of mustRun) check('selected under --fast: ' + n, selected.has(n));

const mustSkip = ['r1_tests', 'tree_effects_test', 'naming_lint_game',
  'picture_provenance_tests', 'runner_job_tests', 'runner_selftest', 'stage5_fail_selftest'];
for (const n of mustSkip) check('skipped under --fast: ' + n, names.includes(n) && !selected.has(n));

function cliProbe(only) {
  const r = spawnSync(process.execPath, [path.join(__dirname, 'run_all_checks.js'), '--fast', '--only', only],
    { cwd: ROOT, encoding: 'utf8', timeout: 120000 });
  return { status: r.status, output: (r.stdout || '') + (r.stderr || '') };
}
const slowProbe = cliProbe('r1_tests');
check('CLI: --fast --only r1_tests prints SKIP: fast', slowProbe.status === 0 && slowProbe.output.includes('SKIP: fast'));

// Issue 2383: the changes job's --skip-rows list names only real, non-gate rows from tools/ci/select_checks.js.
for (const name of [...ROW_GROUPS.flatMap(g => g.rows), ...BROWSER_ROWS]) {
  const row = checks.find(c => c.name === name);
  check('selection row exists and is not a gate: ' + name, Boolean(row) && !row.gate);
}
const skips = selectionSkips(checks, 'naming_lint_game, r1_tests');
check('selectionSkips gives each named row its reason', skips.size === 2 && /^SKIP: naming lint not needed: /.test(skips.get('naming_lint_game')));
check('an empty --skip-rows list skips nothing', selectionSkips(checks, '').size === 0);
const refused = name => { try { selectionSkips(checks, name); return false; } catch (e) { return true; } };
// B1 is a frozen browser row. Keep the rejection probe on a live standing row.
const neverSkipped = 'fast_selection_test';
check('a row the selection never skips is refused', refused(neverSkipped));
check('an unknown row is refused', refused('no_such_row'));
check('memory lint cannot be waived because its links can point anywhere', refused('memory_lint_tests'));
check('doc check cannot be waived because its links can point anywhere', refused('doc_check_tests'));
check('userdata guard cannot be waived because it scans Godot tests and profiles', refused('userdata_guard_4085_tests'));
check('a selector row missing from the runner is refused',
  (() => { try { selectionSkips(checks.filter(c => c.name !== 'naming_lint_game'), 'naming_lint_game'); return false; } catch (e) { return true; } })());
check('a gate row is refused', (() => { try { selectionSkips([{ name: 'naming_lint_game', gate: true }], 'naming_lint_game'); return false; } catch (e) { return true; } })());
function cliRun(args, env = process.env, script = path.join(__dirname, 'run_all_checks.js')) {
  const r = spawnSync(process.execPath, [script, ...args],
    { cwd: ROOT, env, encoding: 'utf8', timeout: 120000 });
  return { status: r.status, output: (r.stdout || '') + (r.stderr || '') };
}
const skipProbe = cliRun(['--only', 'naming_lint_game', '--skip-rows', 'naming_lint_game']);
check('CLI: a selection skip prints its reason and passes', skipProbe.status === 0 && /^SKIP: naming_lint_game .*naming lint not needed/m.test(skipProbe.output));
const browserProbe = cliRun(['--only', 'b1_tests', '--skip-rows', 'b1_tests']);
check('CLI: a frozen browser row can be skipped', browserProbe.status === 0 && /^SKIP: b1_tests .*Frozen browser fixture not needed/m.test(browserProbe.output));
const badProbe = cliRun(['--only', neverSkipped, '--skip-rows', neverSkipped]);
check('CLI: a skip outside the selection fails before any row runs', badProbe.status === 1 &&
  badProbe.output.includes('--skip-rows may only name rows tools/ci/select_checks.js skips: ' + neverSkipped) && !/^Running /m.test(badProbe.output));

// Issue 2788: use the same two CLIs as the workflow, under the branch-push environment of #2765.
// This always runs in the standing suite, including when either the selector or the runner changes.
const branch = { ...process.env, GITHUB_ACTIONS: 'true', GITHUB_EVENT_NAME: 'push', GITHUB_REF: 'refs/heads/codex/issue-2788' };
const pcRows = ['opus_job_head_tests', 'runner_cleanup_tests', 'opus_job_slots_tests', 'janitor_free_space_1739_tests',
  'janitor_r455_tests', 'runner_job_tests', 'janitor_r505_tests', 'helper_clone_tests', 'relay_push_tests', 'mirror_lock_tests',
  'waiter_loop_tests', 'janitor_relay_stage_tests', 'janitor_1213_tests',
  'repack_relay_mirror_tests', 'prune_relay_branches_tests', 'mirror_cache_1396_tests', 'storage_upkeep_2181_tests',
  'board_events_review_tests', 'pc_jobs_1194_tests', 'gpu_queue_tests', 'setup_disk_tests',
  'overnight_export_tests', 'job_bat_lint_tests', 'report_paths_tests', 'scratch_done_tests', 'salvage_stdin_tests',
  'janitor_4085_tests', 'sparse_worktree_4085_tests', 'janitor_claude_t3_tests', 'first10min_3878_wrapper_tests',
  'run_local_godot_check_tests', 'shared_godot_3398_tests',
  'lane_tools_refresh_selftest', 'exe3055_ships_snapshot_selftest'];
const windowsRows = ['bench3374_restore_3532_tests', 'pc_duet_2178_tests', 'ships_snapshot_3504_tests',
  'issue2320_bats_tests', 'pilot3124_tests', 'runner_stall_tests', 'stop_gpu_job_tests', 'runner_selftest'];
const whereRows = ['where_ryan_plays_tests'];
const slotRows = ['janitor_ephemeral_tests', 'gpu_slots_tests'];
const ciRows = ['ci_plan_tests', 'ci_false_red_3050_tests', 'godot_shard_tests', 'auto_pr_body_tests', 'run_all_checks_live_tests', 'prepush_check_tests'];
const exportRows = ['look_warnings_tests', 'open_bore_tests', 'detail_check_tests', 'destruct_v2_tests'];
const shipRows = ['ship_job_tests', 'publish_ship_tests', 'publish_station_tests'];
const hullDecimateRows = ['decimate_hull_glb_tests'];
const phase0KitRows = ['phase0_kit_plumbing_tests'];
const vfxRows = ['death_pick_a_3562_tests', 'combat_vfx_3563_tests'];
const tools = [...pcRows, ...windowsRows, ...whereRows, ...slotRows, ...ciRows, 'build_manifest_tests', ...exportRows, ...shipRows,
  ...hullDecimateRows, ...phase0KitRows, ...vfxRows, 'guard.test.cjs'];
const bookkeepingRows = ['seat_facts_tests', 'retired_names_lint'];
// This fixture is independent of the selector so an accidental addition cannot hide in both CLIs.
const browserRows = [
  'b1_tests', 'b3_tests', 'b4_tests', 'backlog_tests', 'campaign_saves_1556_tests', 'campaign_start_test',
  'capstone_mastery_tests', 'chorus_biomass_1484_tests', 'chorus_eat_core_tests', 'cinder_prizes_tests',
  'core_sync_tests', 'effect_caps_tests', 'event_fight_retreat_1628_tests', 'free_exit_tests', 'heat_tests',
  'inheritance_tests', 'ion_pulse_ai_tests', 'ion_tests', 'late_campaign_1384_tests', 'late_stock_1290_tests',
  'lineage_tests', 'montecarlo_bot_tests', 'nem_unknown_key_tests', 'nemesis_121_tests', 'nemesis_395_tests',
  'nemesis_clash_tests', 'nemesis_teach_tests', 'relic_trade_1449_tests', 'retreat_nemesis_1480_tests',
  'rules_1479_tests', 'rules_1481_tests', 'rules_1560_tests', 'shadow_xp_tests', 'shield_pool_tests',
  'squadron_auto_tests', 'story_beat3_tests', 'teaching_strip_1393_tests', 'tree_handoff_test', 'tree_table_walk_test',
];
const fixtureDir = fs.mkdtempSync(path.join(os.tmpdir(), 'skip-row-plan-'));
const changedFile = path.join(fixtureDir, 'changed.txt');
try {
  const rowCases = [
    ['docs only', 'docs/fixture.md', [...tools, 'r1_tests', 'naming_lint_game', 'seat_facts_tests', ...browserRows]],
    ['live plan', 'docs/plans/pc/guard.md', [...tools, 'r1_tests', 'naming_lint_game', ...browserRows]],
    ['effects only', 'godot/fx/fx_weapons.gd', [...pcRows, ...windowsRows, ...whereRows, 'janitor_ephemeral_tests', ...ciRows, 'build_manifest_tests', ...shipRows,
      ...hullDecimateRows, ...phase0KitRows, ...vfxRows, 'guard.test.cjs', 'r1_tests', ...bookkeepingRows, ...browserRows]],
    ['bench shot list', 'godot/bench/where_ryan_plays.json', [...pcRows, ...windowsRows, ...slotRows, ...ciRows, 'build_manifest_tests',
      ...exportRows, ...shipRows, ...hullDecimateRows, ...phase0KitRows, ...vfxRows, 'guard.test.cjs', 'r1_tests', ...bookkeepingRows, ...browserRows]],
    ['recipe only', 'tools/recipe/stage5_fail_selftest.js', [...pcRows, ...whereRows, ...slotRows, ...ciRows, 'build_manifest_tests',
      ...hullDecimateRows, ...phase0KitRows, ...vfxRows, 'guard.test.cjs', 'r1_tests', 'naming_lint_game', ...bookkeepingRows, ...browserRows]],
    ['PC tools only', 'tools/pc/lane_tools_refresh.ps1', ['build_manifest_tests', ...exportRows, ...hullDecimateRows, ...phase0KitRows,
      'guard.test.cjs', 'r1_tests', 'naming_lint_game', ...bookkeepingRows, ...browserRows]],
    ['phase0 kit plumbing', 'tools/blender/kits/shared/shard_pack.py', [...pcRows, ...windowsRows, ...whereRows, ...slotRows, ...ciRows,
      ...hullDecimateRows, ...vfxRows, 'guard.test.cjs', 'r1_tests', 'naming_lint_game', ...bookkeepingRows, ...browserRows]],
    ['browser rules', 'battle.js', [...tools, ...bookkeepingRows]],
    // Issue 4735: a linter or helper in tools/ci/ runs its own readers. The CI core still runs every live row.
    ['CI linter only', 'tools/ci/ui_voice_lint.js', [...tools, 'r1_tests', 'naming_lint_game', ...bookkeepingRows, ...browserRows]],
    ['CI date helper', 'tools/ci/date_near.js', [...tools.filter(row => row !== 'where_ryan_plays_tests'), 'r1_tests', 'naming_lint_game', 'retired_names_lint', ...browserRows]],
    ['pre-push lint', 'tools/ci/pre_push_lint.js', [...tools.filter(row => !['prepush_check_tests', 'board_events_review_tests', 'where_ryan_plays_tests'].includes(row)), 'r1_tests',
      'naming_lint_game', ...bookkeepingRows, ...browserRows]],
    ['CI core', 'tools/ci/plan.js', browserRows],
    ['CI core with a linter', 'tools/ci/ui_voice_lint.js\ntools/ci/docs_only.js', browserRows],
    ['a new CI file', 'tools/ci/brand_new_helper.js', browserRows],
    ['a workflow', '.github/workflows/checks.yml', browserRows],
    ['Claude rules', '.claude/rules/ships.md', [...tools, 'r1_tests', 'naming_lint_game', ...browserRows]],
    ['a skill', '.agents/skills/ship-kit/SKILL.md', [...tools, 'r1_tests', 'naming_lint_game', ...browserRows]],
    ['a skill copy', '.claude/skills/ship-kit/SKILL.md', [...tools, 'r1_tests', 'naming_lint_game', 'retired_names_lint', ...browserRows]],
    ['a story arc', 'godot/story/data/arcs/chorus.json', [...tools, 'r1_tests', ...bookkeepingRows, ...browserRows]],
    ['a Godot test', 'godot/fx/test/death_seam_check.gd', [...pcRows, ...windowsRows, ...whereRows, 'janitor_ephemeral_tests', ...ciRows,
      'build_manifest_tests', ...shipRows, ...hullDecimateRows, ...phase0KitRows, ...vfxRows, 'guard.test.cjs', 'r1_tests', ...bookkeepingRows, ...browserRows]],
  ];
  for (const [label, changed, expected] of rowCases) {
    fs.writeFileSync(changedFile, changed + '\n');
    const plan = cliRun([changedFile], branch, path.join(ROOT, 'tools/ci/select_checks.js'));
    const skipRows = /^skip_rows=(.*)$/m.exec(plan.output)?.[1];
    check('selector CLI: ' + label + ' outputs the fixed skip list', plan.status === 0 && skipRows === expected.join(','));
    if (skipRows === undefined) continue;
    const dry = cliRun(['--dry-run', '--skip-rows', skipRows], branch);
    const skipped = [...dry.output.matchAll(/^([^\r\n]+) \| SKIP \| SKIP: /gm)].map(m => m[1]);
    check('standing CLI: ' + label + ' dry-run skips exactly those rows and starts none',
      dry.status === 0 && skipped.sort().join(',') === [...expected].sort().join(',') &&
      /^fast_selection_test \| RUN$/m.test(dry.output) && !/^Running /m.test(dry.output));
    // Issue 4735: no selection may skip the check that compares the two skills trees.
    check('standing CLI: ' + label + ' still compares the skills trees', /^skills_mirror_tests \| RUN$/m.test(dry.output));
  }
  // Issue 4735: the Godot half of the same CLI. Each row is the changed files, then run_game, rules, areas, runners and core.
  const area = { ...branch, GODOT_CHANGED_AREA_CHECKS: '1' };
  const all = '[1,2,3,4,5,6,7,8]';
  for (const [changed, ...want] of [
    ['tools/ci/ui_voice_lint.js', 'false', 'false', '[]', '[]', '0'],
    ['tools/ci/date_near.js\ntools/ci/pre_push_lint.js\ntools/ci/rules_data_audit.js', 'false', 'false', '[]', '[]', '0'],
    ['.claude/rules/ships.md\n.claude/skills/ship-kit/SKILL.md', 'false', 'false', '[]', '[]', '0'],
    ['tools/ci/plan.js', 'true', 'true', '[]', all, '1'],
    ['tools/ci/brand_new_helper.js', 'true', 'true', '[]', all, '1'],
    ['.claude/settings.json', 'true', 'false', '[]', all, '1'],
    ['godot/ui/battle/hud.gd\ntools/ci/ui_voice_lint.js', 'true', 'false', '[2,6]', '[1,2,3,4,5]', '1'],
    ['godot/story/data/arcs/chorus.json', 'true', 'false', '[100]', '[1]', '0'],
    ['godot/story/data/arcs/chorus.json\ngodot/story/arc.gd', 'true', 'false', '[3]', '[1,2,3]', '1'],
    ['godot/story/data/arcs/chorus.json\n.github/workflows/checks.yml', 'true', 'true', '[]', all, '1'],
  ]) {
    fs.writeFileSync(changedFile, changed + '\n');
    const plan = cliRun([changedFile], area, path.join(ROOT, 'tools/ci/select_checks.js'));
    const got = ['run_game', 'rules', 'game_areas', 'game_shards', 'game_core_shard'].map(name => new RegExp('^' + name + '=(.*)$', 'm').exec(plan.output)?.[1]);
    check('selector CLI: Godot plan for ' + changed.replace(/\n/g, ' + '), plan.status === 0 && got.join(' ') === want.join(' '));
  }
  // The fixed lists above must notice a wrong selector. The unchanged copy shows that loading a copy is not what they notice.
  const selector = path.join(ROOT, 'tools/ci/select_checks.js');
  const source = fs.readFileSync(selector, 'utf8');
  for (const [fault, from, to] of [
    [''],
    ['a linter runs everything again', "'(?:[^/]*_lint[^/]*|", "'(?:"],
    ['the planner counts as a linter', '|date_near|(?:', '|date_near|plan|(?:'],
    ['workflows count as ordinary files', "['.github/', new RegExp", '[new RegExp'],
    ['a row that starts the pre-push lint is lost', ', prepush_check_tests: LINT_READER', ''],
    ['a row that loads the pre-push lint is lost', 'where_ryan_plays_tests: [...LINT_READER, ', 'where_ryan_plays_tests: ['],
    ['a row that loads the date helper is lost', "where_ryan_plays_tests: [...LINT_READER, 'tools/ci/date_near.js']", 'where_ryan_plays_tests: LINT_READER'],
    ['the skills trees may go unchecked', "rows: ['guard.test.cjs']", "rows: ['guard.test.cjs', 'skills_mirror_tests']"],
  ]) {
    if (fault) check('planted fault changes one place: ' + fault, source.split(from).length === 2);
    const copy = new Module(selector, module);
    copy.filename = selector;
    copy.paths = module.paths;
    copy._compile(fault ? source.replace(from, () => to) : source, selector);
    const wrong = rowCases.filter(([, changed, expected]) => copy.exports.select(changed.split('\n')).skipRows.join() !== expected.join());
    check(fault ? 'planted fault is noticed: ' + fault : 'an unchanged copy gives every fixed list', fault ? wrong.length > 0 : !wrong.length);
  }
} finally {
  fs.rmSync(changedFile, { force: true });
  fs.rmdirSync(fixtureDir);
}

if (failures.length) {
  console.log('FAIL: fast selection broken: ' + failures.join('; '));
  process.exit(1);
}
console.log('PASS: --fast selects ' + selected.size + ' of ' + checks.length + ' rows using fast marks and gates');
