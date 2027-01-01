'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync, spawnSync } = require('node:child_process');
const { pathToFileURL } = require('node:url');
const { JOBS, BATCH_ON, BATCH_MAX, TIER_2_MAX, batchIn, checkPlan, gameChecks, makePlan, verify } = require('../../../tools/ci/plan');
const { isDoc } = require('../../../tools/ci/docs_only');
const { buildChecks, standingShards, selectionSkips, LINUX_CI_WINDOWS_HARNESS_SKIPS } = require('./run_all_checks');
const { prepareTexts, runBlock } = require('./workflow_patch_fixture');
const { BROWSER_ROWS, ROW_GROUPS, checksForShard } = require('../../../tools/ci/select_checks');
const { listText } = require('../../../tools/ci/godot_registry');

const root = path.resolve(__dirname, '../../..');
const planFile = path.join(root, 'tools/ci/plan.js');
const planFiles = ['plan.js', 'select_checks.js', 'godot_registry.js', 'docs_only.js', 'pr_checks.js', 'pr_dedup.js'].map(name => 'tools/ci/' + name);
const policyFiles = [...planFiles, 'tools/pc/facts.json',
  ...['memory_lint_tests', 'doc_check_tests', 'seat_facts_tests', 'retired_names_lint', 'board_logs']
    .map(name => 'contrib/opus/tools/' + name + '.js')];
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'ci-plan-2787-'));
const allShards = '[1,2,3,4,5,6,7,8]';
// fast_selection_test pins the exact ordered inventory independently of both CLIs.
const skippedExcept = (...running) => ROW_GROUPS.filter(g => !running.includes(g.what)).flatMap(g => g.rows).join(',');
const browserRows = BROWSER_ROWS.join(',');
const python = process.platform === 'win32' ? 'python' : 'python3';
const bash = process.platform === 'win32' ? path.join(process.env.ProgramFiles, 'Git/bin/bash.exe') : 'bash';
const hashScript = 'tools/recipe/sheet_fixture_hash.py';
const values = text => Object.fromEntries(text.trim().split(/\r?\n/).map(line => [line.slice(0, line.indexOf('=')), line.slice(line.indexOf('=') + 1)]));
const write = (name, contents) => {
  const file = path.join(tmp, name);
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, contents);
  return file;
};
const output = write('outputs', '');
const summary = write('summary', '');
function runPlan(args, options = {}) {
  const { cwd = root, env = {}, status = 0, script = planFile, nodeArgs = [] } = options;
  fs.writeFileSync(output, '');
  fs.writeFileSync(summary, '');
  const r = spawnSync(process.execPath, [...nodeArgs, script, ...args], { cwd, encoding: 'utf8', timeout: 30000, windowsHide: true,
    env: { ...process.env, GODOT_CHANGED_AREA_CHECKS: '', CI_PREPARE: '', GITHUB_OUTPUT: output, GITHUB_STEP_SUMMARY: summary, ...env } });
  assert.ifError(r.error);
  assert.equal(r.status, status, r.stdout + r.stderr);
  return { values: values(fs.readFileSync(output, 'utf8')), log: r.stdout + r.stderr };
}

function samples() {
  const cases = [
    ['docs', 'docs/notes.md', 'none', '[]', 0, false, skippedExcept('retired_names_lint')],
    ['docs plan', 'docs/plans/pc/guard.md', 'none', '[]', 0, false, skippedExcept('seat_facts_tests', 'retired_names_lint')],
    ['effects', 'godot/fx/fx_weapons.gd', 'full', allShards, 1, false, skippedExcept('GPU slots', 'ship export tests', 'naming lint'), true],
    ['tools', 'tools/pc/runner.ps1', 'none', '[]', 0, false,
      skippedExcept('PC tool tests', 'PC Windows fixtures', 'Where Ryan Plays', 'ephemeral cleanup', 'GPU slots', 'CI fixtures',
        'ship job tests', 'VFX bake tests')],
    ['core', 'godot/rules/data/tables.json', 'full', allShards, 1, true,
      skippedExcept('PC Windows fixtures', 'CI fixtures', 'ship export tests', 'ship job tests', 'naming lint'), true],
    ['audio', 'godot/audio/cues.json', 'area:4', '[1]', 1, false, skippedExcept('naming lint')],
    ['portraits', 'godot/portraits/a.webp', 'area:5', '[1]', 1, true, skippedExcept('naming lint')],
    ['campaign', 'godot/campaign/data/shop.json', 'area:3', '[1,2,3]', 1, true, skippedExcept('naming lint')],
    ['theme', 'godot/ui/theme/tokens.gd', 'area:2', '[1,2,3,4,5]', 1, false, skippedExcept('GPU slots', 'naming lint')],
    ['campaign screens', 'godot/ui/campaign/map_intel.gd', 'area:2,3', '[1,2,3,4,5]', 1, false, skippedExcept('GPU slots', 'naming lint')],
    ['battle screens', 'godot/ui/battle/hud.gd', 'area:2,6', '[1,2,3,4,5]', 1, false, skippedExcept('GPU slots', 'naming lint')],
    ['recipe', 'tools/recipe/check_export.py', 'none', '[]', 0, false,
      skippedExcept('PC Windows fixtures', 'ship export tests', 'ship job tests')],
    // Issue 4408: the A16 job alone covers a build input outside godot/.
    ['kit', 'tools/blender/build_sheets/kit.py', 'none', '[]', 0, false,
      skippedExcept('CI fixtures', 'ship manifests', 'ship export tests', 'ship job tests'), true],
    ['death seam', 'godot/fx/test/death_seam_check.gd', 'full', allShards, 1, false,
      skippedExcept('GPU slots', 'ship export tests', 'naming lint'), true],
    ['no verified PR', 'godot/fx/test/death_seam_check.gd', 'none', '[]', 0, false,
      skippedExcept('GPU slots', 'ship export tests', 'naming lint')],
  ];
  for (const [label, file, mode, shards, core, rules, skip, a16 = false] of cases) {
    const orphan = label === 'no verified PR';
    const game = mode !== 'none';
    const actual = runPlan(['--sample', write('paths', file + '\n'), ...(orphan ? ['--no-pr'] : [])]).values;
    assert.deepEqual(actual, {
      eligible: 'true', main_sha: 'a'.repeat(40), pr_head_sha: orphan ? '' : 'b'.repeat(40),
      run_standing: 'true', run_parity: String(rules), run_rules_safety: String(rules), run_game: String(game),
      run_a16: String(a16), require_fresh_a16: String(label === 'kit'),
      run_campaign_reads: String(game && !rules), game_mode: mode, game_shards: shards,
      game_core_shard: String(core), game_shard_count: String(mode.startsWith('area:') ? JSON.parse(shards).length : 8), skip_rows: skip + ',' + browserRows,
    }, label);
    console.log(`PASS ${label}: standing=${actual.run_standing} parity=${actual.run_parity} safety=${actual.run_rules_safety} ` +
      `game=${actual.run_game} a16=${actual.run_a16} reads=${actual.run_campaign_reads} shards=${shards} core=${core} skip_rows=${skip}`);
  }
  const forced = runPlan(['--sample', write('paths', 'godot/audio/cues.json\n')],
    { env: { GODOT_CHANGED_AREA_CHECKS: '0' } }).values;
  assert.equal(forced.game_shards, allShards);
  assert.equal(forced.run_parity, 'false', 'override forces all game shards, not unrelated rules jobs');
  assert.equal(forced.run_a16, 'false', 'full game shards alone do not force A16');
  const browser = runPlan(['--sample', write('paths', 'battle.js\n')]).values;
  assert.ok(!browser.skip_rows.split(',').some(row => BROWSER_ROWS.includes(row)));
  const docs = runPlan(['--sample', write('paths', 'docs/notes.md\n')], { env: { CI_PREPARE: '1' } }).values;
  assert.equal(docs.run_prepare, 'true', 'docs-only branch still needs the source tree');
  assert.equal(docs.run_godot_prepare, 'false', 'docs-only branch does not need a Godot import');
  assert.equal(runPlan(['--auto-pr', 'codex/issue-12']).values.open_pr, 'true');
  assert.equal(runPlan(['--auto-pr', 'codex/issue-12-partial']).values.open_pr, 'false');
  assert.equal(runPlan(['--auto-pr', 'neon/issue-12-look-r2']).values.open_pr, 'false');
  assert.equal(runPlan(['--auto-pr', 'neon/issue-12-clips']).values.open_pr, 'true');
}

function toolPlans() {
  const plan = (paths, options) => makePlan({ paths, prHead: 'b'.repeat(40), prepare: true, ...options }).outputs;
  const checks = buildChecks();
  const skills4078 = ['.agents', '.claude'].flatMap(root =>
    [root + '/skills/README.md', root + '/skills/voidsworn-ui-craft/SKILL.md']);
  for (const paths of [skills4078, skills4078.slice(0, 2), skills4078.slice(2)]) {
    const pr = plan(paths);
    assert(pr.run_standing && !pr.run_game && !pr.run_godot_prepare && !pr.run_parity && !pr.run_rules_safety);
    assert.equal(plan(paths, { main: true }).run_game, false);
    const skips = selectionSkips(checks, pr.skip_rows);
    for (const row of ['skills_mirror_tests', 'seat_facts_tests']) {
      assert(checks.some(c => c.name === row) && !skips.has(row), row + ' must run for ' + paths);
    }
  }
  for (const code of ['.agents/skills/tool.js', '.claude/skills/setup.bat', '.claude/settings.json', 'godot/ui/hud.gd']) {
    assert(plan([...skills4078, code]).run_game, code);
  }
  console.log('PASS #4078 and each skills tree keep mirror and seat checks, mixed code still runs Godot');
  const seconds = require('../../../tools/ci/standing_seconds.json');
  for (const { name, file } of checks) {
    assert.ok(!plan([file]).skip_rows.split(',').includes(name), file + ' must run its own test');
  }
  for (const [file, row] of [
    ['docs/RULEBOOK.md', 'janitor_ephemeral_tests'],
    ['docs/playbooks/pc.md', 'ships_snapshot_3504_tests'],
    ['docs/playbooks/pc.md', 'stop_gpu_job_tests'],
    ['godot/rules/tools/table_layout.js', 'runner_selftest'],
    ['godot/rules/data/tables.json', 'runner_selftest'],
    ['godot/campaign/data/campaign_tables.json', 'runner_selftest'],
    ['contrib/opus/tools/test_teardown.js', 'runner_stall_tests'],
    ['contrib/opus/tools/job_bat_lint.js', 'bench3374_restore_3532_tests'],
    ['contrib/opus/tools/gpu_test_fixture.js', 'pc_duet_2178_tests'],
    ['contrib/opus/pc/2533/capture_pilots.bat', 'pc_duet_2178_tests'],
    ['contrib/opus/pc/2827/capture_rows.json', 'pc_duet_2178_tests'],
    ['contrib/neon/pc/example.bat', 'gpu_slots_tests'],
    ['docs/ship_pipeline/build_sheets/corsair_A16/feature_table.md', 'build_manifest_tests'],
    ['tools/picture_provenance.py', 'detail_check_tests'],
    ['contrib/opus/tools/ship_job_pin_fixture.js', 'ship_job_tests'],
    ['contrib/opus/compute/lore_bible_r9.md', 'naming_lint_game'],
  ]) assert.ok(!plan([file]).skip_rows.split(',').includes(row), file + ' needs ' + row);
  const cases = [
    ['tools/pc/jobs/publish_station.bat', 'publish_station_tests'],
    ['tools/pc/jobs/publish_station.ps1', 'publish_station_tests'],
    ['tools/pc/jobs/playtest_export.bat', 'publish_station_tests'],
    ['tools/pc/jobs/colab_review_bench.bat', 'publish_station_tests'],
    ['tools/pc/jobs/colab_review_bench.ps1', 'publish_station_tests'],
    ['contrib/opus/tools/publish_station_tests.js', 'publish_station_tests'],
    ['contrib/opus/tools/prepush_check.js', 'prepush_check_tests'],
    ['tools/pc/janitor.ps1', 'waiter_loop_tests', 'janitor_ephemeral_tests', 'repack_relay_mirror_tests'],
    ['tools/colab/voidsworn_a100_bulk_bake.ipynb', 'publish_ship_tests'],
    ['tools/blender/kits/ithar/stack.py', 'look_warnings_tests', 'build_manifest_tests', 'phase0_kit_plumbing_tests'],
    ['tools/blender/kits/shared/shard_pack.py', 'phase0_kit_plumbing_tests'],
    ['contrib/opus/tools/gpu_test_fixture.js', 'gpu_slots_tests', 'setup_disk_tests'],
    ['contrib/opus/tools/ci_false_red_3050_tests.js', 'ci_false_red_3050_tests'],
    ['tools/recipe/kit.py', 'ship_job_tests', 'look_warnings_tests'],
  ];
  for (const [file, ...required] of cases) {
    const p = plan([file, 'HANDOFF.md']);
    assert.equal(p.run_standing && p.run_prepare, true, file);
    assert.equal(p.run_game || p.run_godot_prepare || p.run_campaign_reads, false, file);
    assert.equal(p.game_shards, '[]', file);
    for (const row of required) {
      assert.equal(checks.filter(c => c.name === row).length, 1, row + ' must run exactly once');
      assert.ok(!p.skip_rows.split(',').includes(row), file + ' needs ' + row);
    }
    assert.equal(plan([file], { forceFull: true }).run_game, true, file);
    assert.deepEqual(plan([file], { main: true }), plan([file]), file + ' routes on main as it does on a PR');
    assert.equal(plan([file, 'godot/audio/cues.json']).run_game, true, file);
    assert.equal(plan([file, 'godot/rules/rules.gd']).run_parity, true, file);
  }
  // The sparse planner cannot inspect the Godot inventory. Require any new
  // fixture producer used by run_checks.sh to stay on the game side.
  const list = fs.readFileSync(path.join(root, 'godot/tools/ci/godot_checks.txt'), 'utf8');
  const fixtures = [...list.matchAll(/^headless\|[^|]+\|fixture:([^|]+)\|/gm)].map(m => 'contrib/opus/tools/' + m[1]);
  for (const file of ['tools/pc/godot_check_profile.js', 'tools/blender/vfx/weapon_layers/recipe.py',
    'contrib/opus/tools/run_all_checks.js', 'tools/pc_extra/foo.js', 'tools/ci/plan.js', 'unknown.js', ...fixtures]) {
    assert.equal(plan(['tools/pc/runner.ps1', file]).run_game, true, file);
  }
  for (const file of ['HANDOFF.md', 'contrib/neon/reviews/look.md']) {
    const skipped = selectionSkips(checks, plan([file]).skip_rows);
    // Count all rows, including the timed PC fixtures, on their actual runner.
    const shards = standingShards(checks, skipped, seconds);
    const cost = rows => rows.reduce((sum, c) => sum + (skipped.has(c.name) ? 0 : seconds[c.name] || 1), 0);
    const loads = shards.map(cost).sort((a, b) => b - a);
    assert.equal(loads.length, 4);
    const longest = Math.max(...checks.map(c => cost([c])));
    if (longest > cost(checks) / shards.length) {
      assert.equal(loads.shift(), longest, file + ' dominant gate row must have its own runner');
    }
    assert.ok(Math.max(...loads) < 200, file + ' recorded standing seconds by runner: ' + loads);
    assert.ok(Math.max(...loads) - Math.min(...loads) <= 1, file + ' unbalanced runners: ' + loads);
    for (const row of checks.filter(c => c.gate)) assert.ok(!skipped.has(row.name), row.name);
  }
  const scars = plan(['godot/portraits/nemesis/scars/scars.json']).skip_rows.split(',');
  assert.ok(scars.includes('r1_tests') && !scars.includes('nemesis_122_tests') && !scars.includes('naming_lint_game'));
  console.log('PASS tool plans, Godot exceptions, scar coverage and docs standing budget');
}

function a16Inputs() {
  const dir = 'godot/fx/test/fixtures/';
  const files = execFileSync(python, ['-B', hashScript, '--files'], { cwd: root, encoding: 'utf8' }).trim().split(/\r?\n/);
  const a16Plan = (file, options) => makePlan({ paths: [file], prHead: 'b'.repeat(40), ...options }).outputs;
  const runA16 = (file, options) => a16Plan(file, options).run_a16;
  for (const file of [...files, dir + 'nested/new.glb.gz', 'godot/fx/fx_death.gd', 'godot/rules/data/tables.json',
    'godot/rules/data/faction_ids.json']) {
    assert.equal(runA16(file), true, file);
    // Issue 4408: a build input outside godot/ runs the A16 job on the prepared import, and no game shard.
    const plan = a16Plan(file, { prepare: true });
    assert.equal(plan.run_game, file.startsWith('godot/'), file);
    assert.equal(plan.game_shards, file.startsWith('godot/') ? allShards : '[]', file);
    assert.equal(plan.run_godot_prepare, true, file);
    assert.deepEqual(a16Plan(file, { main: true, prepare: true }), { ...plan, require_fresh_a16: false },
      file + ' routes on main as it does on a PR, but a stale record never blocks main');
  }
  assert.equal(a16Plan('tools/recipe/export7.py').run_campaign_reads, false, 'no game shard is there to run the reads');
  assert.equal(runA16('godot/fx_death.gd'), false, 'match exact paths and folders, not name prefixes');
  assert.equal(runA16('godot/fx_extra/ship.glb.gz'), false, 'a folder entry matches that folder only');
  assert.equal(runA16('godot/fx/fx_damage_plume.gd'), true, 'the shared plume material feeds the seam test (Artoo, PR 2820)');
  assert.equal(runA16('docs/notes.md', { forceFull: true }), true, 'forced full checks run A16');
  assert.equal(runA16(files[0], { ahead: false }), false, 'nothing ahead of main');
  for (const file of files) assert.equal(a16Plan(file).require_fresh_a16, true, file);
  for (const file of [hashScript, dir + 'nested/new.glb.gz', 'godot/rules/data/tables.json', files[0] + '.bak']) {
    assert.equal(a16Plan(file, { forceFull: true }).require_fresh_a16, false, file);
  }
  assert.equal(a16Plan(files[0], { branchPaths: ['godot/fx/fx_death.gd'] }).require_fresh_a16, false,
    'a hashed input found only in the broader selection must not make a stale record blocking');
  assert.equal(a16Plan('docs/notes.md', { forceFull: true, branchPaths: null }).require_fresh_a16, true,
    'an unreadable branch diff is unknown, so a stale record still blocks (Artoo, PR 2993)');
  console.log('PASS A16 inputs: every hashed path, fixture folder, seam dependencies and full-check override');
}

function replayA16() {
  const checks = fs.readFileSync(path.join(root, 'contrib/codex/workflows/issue-2988/checks.yml'), 'utf8').replace(/\r\n/g, '\n');
  const recordStep = 'Is the A16 fixture record fresh?';
  assert.ok(checks.includes('require_fresh_a16: ${{ steps.plan.outputs.require_fresh_a16 }}'));
  assert.ok(checks.slice(checks.indexOf(recordStep)).startsWith(`${recordStep} (sheet_fixture_hash.py --check)\n` +
    '        id: record\n        env:\n          REQUIRE_FRESH_A16: ${{ needs.changes.outputs.require_fresh_a16 }}\n'));
  const script = runBlock(checks, recordStep, 10);
  const replay = '84b8018ee';
  const base = replay + '^';
  const git = (...args) => execFileSync('git', args, { cwd: root, maxBuffer: 16 * 1024 * 1024 });
  // Main runs from a shallow prepared tree that lacks this old commit; fetch it and its parent by full sha.
  const replaySha = '84b8018eef1fb7fb395de36a31b1fa1941361943';
  if (spawnSync('git', ['cat-file', '-e', `${replaySha}^{commit}`], { cwd: root }).status !== 0 ||
      spawnSync('git', ['cat-file', '-e', `${replaySha}^^{commit}`], { cwd: root }).status !== 0) {
    git('fetch', '--no-tags', '--depth=2', 'origin', replaySha);
  }
  const beforeScript = runBlock(git('show', `${base}:.github/workflows/checks.yml`).toString(), recordStep, 10);
  const branchPaths = git('diff', '--name-only', '--no-renames', '-z', `${base}...${replay}`, '--').toString().split('\0').filter(Boolean);

  // Materialize only the files read by the real hash check, without a historical checkout or a Blender bake.
  const fixture = 'godot/fx/test/fixtures/C19_51_unbaked';
  write('a16-replay/' + hashScript, git('show', `${base}:${hashScript}`));
  const cwd = path.join(tmp, 'a16-replay');
  const files = execFileSync(python, ['-B', hashScript, '--files'], { cwd, encoding: 'utf8' }).trim().split(/\r?\n/);
  assert.deepEqual(branchPaths.filter(file => files.includes(file)), ['tools/recipe/export7.py']);
  for (const file of [...files, 'godot/rules/data/tables.json', fixture + '.sheet.txt', fixture + '.glb.gz']) {
    write('a16-replay/' + file, git('show', `${base}:${file}`));
  }
  const runRecord = (body, plan, ref = 'refs/heads/codex/issue-2988') => {
    fs.writeFileSync(output, '');
    fs.writeFileSync(summary, '');
    const r = spawnSync(bash, ['-e', '-c', `python3() { command ${python} -B "$@"; }\n${body}`], {
      cwd, encoding: 'utf8', timeout: 60000,
      env: { ...process.env, GITHUB_REF: ref, REQUIRE_FRESH_A16: String(plan.require_fresh_a16),
        GITHUB_OUTPUT: output.replace(/\\/g, '/'), GITHUB_STEP_SUMMARY: summary.replace(/\\/g, '/') },
    });
    assert.ifError(r.error);
    return { status: r.status, state: values(fs.readFileSync(output, 'utf8')).state, log: r.stdout + r.stderr };
  };
  const prHead = 'b'.repeat(40);
  const changed = makePlan({ paths: branchPaths, prHead }).outputs;
  assert.equal(changed.run_a16, true);
  const fresh = runRecord(script, changed);
  assert.equal(fresh.status, 0, fresh.log);
  assert.equal(fresh.state, 'fresh', 'a fresh record passes even when required');
  write('a16-replay/tools/recipe/export7.py', git('show', `${replay}:tools/recipe/export7.py`));
  const before = runRecord(beforeScript, changed);
  assert.equal(before.status, 0, before.log);
  assert.equal(before.state, 'stale', 'old branch check proceeds to the temporary bake');
  const failed = runRecord(script, changed);
  assert.equal(failed.status, 1);
  assert.equal(failed.state, undefined, 'failure cannot trigger the temporary bake');
  assert.match(failed.log, /refresh with sheet_fixture_hash\.py --bake on the PC/);
  const unrelated = makePlan({ paths: ['godot/fx/fx_death.gd'], prHead }).outputs;
  assert.equal(unrelated.run_a16, true);
  assert.deepEqual(runRecord(script, unrelated), runRecord(beforeScript, unrelated), 'unrelated branch still gets the temporary bake');
  const main = makePlan({ main: true }).outputs;
  assert.deepEqual(runRecord(script, main, 'refs/heads/main'), runRecord(beforeScript, main, 'refs/heads/main'));
  console.log('PASS 84b8018ee replay: stale A16 record now fails on the input-changing branch, with unrelated branch and main unchanged');
}

function standingPlan(skipRows, { planRows = skipRows, status = 0 } = {}) {
  const r = spawnSync(process.execPath, [path.join(__dirname, 'run_all_checks.js'), '--dry-run', '--skip-rows', skipRows], {
    cwd: root, env: { ...process.env, GITHUB_ACTIONS: 'true', SKIP_ROWS: planRows }, encoding: 'utf8', timeout: 15000,
  });
  assert.ifError(r.error);
  assert.equal(r.status, status, r.stdout + r.stderr);
  if (status) return r.stderr;
  const skipped = [...r.stdout.matchAll(/^([^\r\n]+) \| SKIP \| /gm)].map(match => match[1]);
  assert.deepEqual(skipped.sort(), skipRows.split(',').filter(Boolean).sort());
  assert.match(r.stdout, /^fast_selection_test \| RUN\r?$/m);
}

function standingCoverage() {
  const workflow = prepareTexts().get('checks.yml');
  const checks = buildChecks();
  const seconds = require('../../../tools/ci/standing_seconds.json');
  // Auto-discovered tests can land before their first timing. Explicit rows
  // need a declaration, and every declaration must correspond to a real row.
  const names = new Set(checks.map(c => c.name));
  for (const { name } of buildChecks([])) assert.ok(Object.hasOwn(seconds, name), 'Undeclared standing row: ' + name);
  for (const name of Object.keys(seconds)) assert.ok(names.has(name), 'Unregistered standing row: ' + name);
  // Hosted Linux skips these rows (issue 4430), so a real time here would leave their runner idle.
  for (const name of LINUX_CI_WINDOWS_HARNESS_SKIPS) assert.equal(seconds[name], 1, name + ' is skipped on hosted Linux');
  // Equal times keep table order. After the two lightest runners catch up,
  // the waived row costs zero and lands on the first of four tied runners.
  const sample = { waived: 100, small: 2, z: 8, a: 8, fourth: 5, third: 6, medium: 3 };
  const split = standingShards(Object.keys(sample).map(name => ({ name })), new Set(['waived']), sample);
  assert.deepEqual(split.map(rows => rows.map(c => c.name)), [['z', 'waived'], ['a'], ['third', 'small'], ['fourth', 'medium']]);
  const tree = 'c'.repeat(40);
  const script = runBlock(workflow, 'Verify prepared trees and exact standing coverage', 10);
  const verifyCoverage = (results, pass) => {
    const r = spawnSync(bash, ['-e', '-c', script], { cwd: tmp, encoding: 'utf8', timeout: 15000,
      env: { ...process.env, RESULTS: JSON.stringify(results) } });
    assert.ifError(r.error);
    assert.equal(r.status, pass ? 0 : 1, r.stdout + r.stderr);
    if (pass) assert.match(r.stdout, /standing rows exactly once/);
    else assert.match(r.stderr, /AssertionError|SyntaxError/);
  };
  for (const file of ['.github/ISSUE_TEMPLATE/job.md', 'docs/notes.md', 'core.js']) {
    const plan = makePlan({ paths: [file], pin: 'a'.repeat(40), prHead: 'b'.repeat(40), prepare: true, tree }).outputs;
    const skips = selectionSkips(checks, plan.skip_rows, plan.skip_rows);
    const shards = standingShards(checks, skips);
    assert.equal(shards.length, 4);
    assert.deepEqual(standingShards(checks, skips), shards);
    const proof = rows => JSON.stringify(rows.map(c => [c.name, skips.has(c.name)]));
    const outputs = Object.fromEntries(shards.map((rows, i) => ['suite' + (i + 1), proof(rows)]));
    const results = {
      changes: { outputs: { merged_tree: tree, run_godot_prepare: String(plan.run_godot_prepare) } },
      prepare: { outputs: { tree, rows: proof(checks) } },
      'godot-prepare': { outputs: plan.run_godot_prepare ? { tree } : {} },
      'standing-checks': { outputs },
    };
    verifyCoverage(results, true);
    const cost = rows => rows.reduce((sum, c) => sum + (skips.has(c.name) ? 0 : seconds[c.name] || 1), 0);
    // A single row can outweigh a fair share of the work on browser changes.
    // Check the remaining runners still balance when that row runs alone.
    const loads = shards.map(cost).sort((a, b) => b - a);
    const longest = Math.max(...checks.map(c => cost([c])));
    if (longest > cost(checks) / shards.length) {
      assert.equal(loads.shift(), longest, 'the longest row must have its own runner');
    }
    assert.ok(Math.max(...loads) - Math.min(...loads) <= 1, 'standing loads differ by over one second for ' + file);
    if (file !== '.github/ISSUE_TEMPLATE/job.md') continue;
    const badSuites = overrides => verifyCoverage({ ...results, 'standing-checks': { outputs: { ...outputs, ...overrides } } }, false);
    for (const key of Object.keys(outputs)) badSuites({ [key]: undefined });
    const last = shards[3];
    badSuites({ suite4: proof([]) });
    badSuites({ suite4: proof(last.slice(1)) });
    badSuites({ suite4: proof([shards[0][0], ...last.slice(1)]) });
    badSuites({ suite4: proof([{ name: 'unplanned' }, ...last.slice(1)]) });
    const wrongWaiver = JSON.parse(outputs.suite4);
    wrongWaiver[0][1] = !wrongWaiver[0][1];
    badSuites({ suite4: JSON.stringify(wrongWaiver) });
    badSuites({ suite5: outputs.suite1 });
    for (const job of ['prepare', 'godot-prepare']) {
      verifyCoverage({ ...results, [job]: { outputs: { ...results[job].outputs, tree: 'd'.repeat(40) } } }, false);
    }
  }
  assert.throws(() => standingShards([...checks, checks[0]], new Map()), /Duplicate standing row/);
  for (const name of ['__proto__', 'constructor', 'prototype', 'toString', 'valueOf', 'hasOwnProperty']) {
    assert.throws(() => standingShards([{ name }], new Map(), { [name]: 1 }), /Invalid standing declaration/);
  }
  for (const time of [0, -1, Infinity, NaN, '1', null]) {
    assert.throws(() => standingShards([{ name: 'row' }], new Map(), { row: time }), /Invalid standing declaration/);
  }
  console.log('PASS standing coverage: balanced replay, docs and browser plans, missing, extra, duplicate, waived and wrong-tree results');
}

// The main checks runs GitHub would answer with, for the preloaded gh stub. A plain commit is a green push run that ended long ago.
const mainRun = run => ({ event: 'push', head_branch: 'main', status: 'completed', conclusion: 'success', updated_at: '2000-01-01T00:00:00Z',
  ...typeof run === 'object' ? run : { head_sha: run } });
const greenAt = (...runs) => ({ MAIN_RUNS: JSON.stringify({ workflow_runs: runs.map(mainRun) }) });
// The reviews of the PRs that landed as these commits. Every other commit is the squash of a PR with no reviews.
const reviewed = reviews => ({ MAIN_REVIEWS: JSON.stringify(reviews) });
// The number of the PR that landed as a commit, here and in the gh stub.
const prOf = commit => parseInt(commit.slice(0, 8), 16);

// Issue 4427: a push to main runs what changed since the last green run. No proved diff, or a CI change, runs everything.
function mainPushes({ pin, pushes, batch, six, mainDocs, mainRules, mainA16, mainEnv, runChanges, land }) {
  const plan = (sha, runs, extra = {}) => runChanges({ ...mainEnv, CI_PREPARE: '1', GITHUB_SHA: sha, ...runs, ...extra });
  const planned = (sha, green, extra) => plan(sha, greenAt(green), extra).values;
  const shape = p => [p.run_standing, p.run_game, p.run_a16, p.run_parity, p.run_rules_safety, p.run_godot_prepare, p.game_mode, p.game_shards, p.skip_rows];
  const slim = (...groups) => skippedExcept(...groups) + ',' + browserRows;
  const t = 'true', f = 'false';
  for (const [file, ...want] of [
    ['docs/notes.md', t, f, f, f, f, f, 'none', '[]', slim('retired_names_lint')],
    ['tools/pc/runner.ps1', t, f, f, f, f, f, 'none', '[]',
      slim('PC tool tests', 'PC Windows fixtures', 'Where Ryan Plays', 'ephemeral cleanup', 'GPU slots', 'CI fixtures',
        'ship job tests', 'VFX bake tests')],
    ['godot/audio/cues.json', t, t, f, f, f, t, 'area:4', '[1]', slim('naming lint')],
    ['godot/ui/battle/hud.gd', t, t, f, f, f, t, 'area:2,6', '[1,2,3,4,5]', slim('GPU slots', 'naming lint')],
    ['godot/rules/rules.gd', t, t, f, t, t, t, 'full', allShards, slim('GPU slots', 'ship export tests', 'ship job tests', 'naming lint')],
    ['tools/ci/plan.js', t, t, t, t, t, t, 'full', allShards, browserRows],
  ]) {
    land(pushes[file]);
    assert.deepEqual(shape(planned(pushes[file], pin)), want, 'main push of ' + file);
  }
  // Each sweep lands on an audio push whose own diff would be slim, so only the missing proof can force it full.
  const audio = pushes['godot/audio/cues.json'];
  land(audio);
  assert.equal(planned(audio, pin, { GODOT_CHANGED_AREA_CHECKS: 'full' }).game_shards, allShards, 'the area switch works on main too');
  const everything = [t, t, t, t, t, t, 'full', allShards, ''];
  for (const event of ['schedule', 'workflow_dispatch']) {
    assert.deepEqual(shape(planned(audio, pin, { GITHUB_EVENT_NAME: event })), everything, event);
  }
  const unproved = (runs, label) => {
    const r = plan(audio, runs);
    assert.deepEqual(shape(r.values), everything, label);
    assert.match(r.log, /Full sweep: the last green main commit could not be proved\./, label);
  };
  for (const sha of [undefined, 'bad', '0'.repeat(40), 'd'.repeat(40)]) unproved(greenAt(sha), 'unreadable green commit: ' + sha);
  unproved(greenAt(pushes['docs/notes.md']), 'a green commit that is not an ancestor');
  for (const [answer, label] of [['', 'the API call fails'], ['not json', 'an unreadable answer'], ['{}', 'no run list'], ['{"workflow_runs":[]}', 'no green run']]) {
    unproved({ MAIN_RUNS: answer }, label);
  }
  // GitHub filters the list, but a run that is not a finished green push run of main must never become the base.
  for (const odd of [{ conclusion: 'failure' }, { conclusion: 'cancelled' }, { status: 'in_progress' }, { event: 'schedule' }, { head_branch: 'x' }]) {
    unproved(greenAt({ head_sha: pin, ...odd }), 'not a green push run: ' + JSON.stringify(odd));
  }
  assert.match(plan(audio, greenAt(pin)).log, new RegExp('Compared with the last green main commit ' + pin));

  // Issue 4462: the rules push failed and the A16 push was dropped. Both stay in the next plan until a run passes.
  const docs = pushes['docs/notes.md'];
  land(docs);
  assert.deepEqual(shape(planned(docs, pin)), [t, f, f, f, f, f, 'none', '[]', slim('retired_names_lint')], 'nothing failed before the docs push');
  assert.deepEqual(shape(planned(docs, mainRules)).slice(0, 5), [t, f, t, f, f], 'only the A16 push was dropped');
  const red = [{ head_sha: mainA16, conclusion: 'cancelled' }, { head_sha: mainRules, conclusion: 'failure' }];
  assert.deepEqual(shape(plan(docs, greenAt(...red, mainDocs)).values).slice(0, 8), [t, t, t, t, t, t, 'full', allShards],
    'a docs repair must not hide the failed rules push or the dropped A16 push');

  // Issue 4609: a rules PR and a docs PR landed five seconds apart. Whatever became of the first run, the last one covers both.
  const { rules, last, repair } = batch, before = { head_sha: pin, updated_at: '2030-01-01T09:50:00Z' }, ran = (head_sha, time, conclusion = 'success') => ({ head_sha, updated_at: `2030-01-01T${time}Z`, conclusion });
  const docsOnly = [t, f, f, f, f, f, 'none', '[]', slim('retired_names_lint')], passedOver = /Passed over 1 newer green run\(s\) that ended after the next merge had landed, or stand inside a batch/;
  land(last);
  const both = shape(planned(last, pin));
  assert.deepEqual(both.slice(0, 8), [t, t, f, t, t, t, 'full', allShards], 'the batch has the rules PR in it');
  for (const [label, first] of [['green', ran(rules, '10:20:00')], ['green in the same second', ran(rules, '10:00:05')], ['green with no end time', { head_sha: rules, updated_at: undefined }]]) {
    const { values: plan1, log } = plan(last, greenAt(first, before));
    assert.deepEqual(shape(plan1), both, 'a first run that ended ' + label);
    assert.match(log, new RegExp('Compared with the last green main commit ' + pin));
    assert.match(log, passedOver);
  }
  assert.deepEqual(shape(plan(last, greenAt(before)).values), both, 'a first run that was dropped');
  assert.deepEqual(shape(plan(last, greenAt(ran(rules, '10:20:00', 'failure'), before)).values), both, 'a first run that failed');
  assert.deepEqual(shape(plan(last, greenAt(ran(rules, '10:00:04'), before)).values), docsOnly, 'a first run that ended before the second PR landed is a base');
  const alone = plan(last, greenAt(ran(rules, '10:20:00')));
  assert.deepEqual(shape(alone.values), everything, 'no green run from before the batch');
  assert.match(alone.log, /Full sweep: .*Every green push run ended after the next merge had landed/);
  // R1 on PR 4629: the helper looked at the first run one last time, that run ended green, and a second later the last PR landed. By the
  // times alone that is an ordinary merge on a green main. The approval says it was a batch, so its PRs are still tested together.
  const listed = prs => prs.map((pr, i) => `PR ${pr} (${i ? '' : 'tier 0, '}CODE PASS from codex and neon)`).join(', ') + '.';
  const order = (start, more = {}, prs = [rules, last].map(prOf)) => ({ user: { login: 'fixture' }, state: 'APPROVED', body: 'Board (review): MERGE at ' + 'e'.repeat(40) + '\n\nNotes.\n\n' + (start && BATCH_ON + start + ': ' + listed(prs)) + '\n\n<!-- review_verdict run x -->', ...more });
  const early = greenAt(ran(rules, '10:00:04'), before), landedBy = (...reviews) => reviewed({ [rules]: [order(pin)], [last]: reviews });
  const inBatch = plan(last, early, landedBy(order(pin)));
  assert.deepEqual(shape(inBatch.values), both, 'a last PR approved in a batch');
  assert.match(inBatch.log, new RegExp('Compared with the last green main commit ' + pin));
  assert.match(inBatch.log, passedOver);
  assert.deepEqual(shape(plan(last, early, landedBy(order(rules))).values), docsOnly, 'a last PR approved in a batch that started at the first one');
  // R2 on PR 4629: somebody else landed the last PR before the batch could approve it. Then only the approval of the first PR names both.
  for (const [label, ...reviews] of [['no approval'], ['a single merge order', order('')], ['an approval by somebody else', order(pin, { user: { login: 'someone' } })]]) {
    const { values: plan1, log } = plan(last, early, landedBy(...reviews));
    assert.deepEqual(shape(plan1), both, 'a last PR with ' + label + ' that the first one names');
    assert.match(log, passedOver);
  }
  assert.deepEqual(shape(plan(last, early, reviewed({ [rules]: [order(pin, {}, [prOf(rules), 4])] })).values), docsOnly, 'a batch that stopped, and then another PR');
  // Which approval says so. Without one, the plan above for two single merges holds.
  const swap = (from, to) => { const all = order(pin, {}, [1, 2]); return { ...all, body: all.body.replace(from, to) }; }, found = { start: pin, prs: [1, 2] };
  const one = (more = {}) => order(pin, more, [1, 2]), three = order(pin, {}, [1, 2, 3]);
  for (const [label, want, ...reviews] of [
    ['one', found, one()], ['one of three', { start: pin, prs: [1, 2, 3] }, three], ['one dismissed too late', found, one({ state: 'DISMISSED' })], ['one after a single merge order', found, order(''), one()], ['one before a look review', found, one(), one({ body: 'Neon (review): PASS' })],
    ['one with the line ends of a browser', found, swap(/\n/g, '\r\n')], ['one with old line ends', found, swap(/\n/g, '\r')], ['one with mixed line ends', found, swap('\n\n' + BATCH_ON, '\r' + BATCH_ON)], ['one under notes that name another', found, swap('Notes.', BATCH_ON + 'f'.repeat(7) + ': PR 9')],
    ['none', null], ['a single merge order', null, order('')], ['a batch that was stopped before a single merge order', null, one(), order('')], ['one by somebody else', null, one({ user: { login: 'someone' } })], ['a plain comment', null, one({ body: BATCH_ON + pin })],
    ['a single merge order that talks about a batch', null, swap(/Batch .*/, 'Batch (R598) stopped, so this one lands alone.')],
  ]) assert.deepEqual(batchIn(reviews, 'fixture', 2), want, 'batch approval: ' + label);
  // A line that is not all there could be any batch.
  for (const [label, from, to] of [['a short commit', pin, pin.slice(1)], ['an abbreviated commit', pin, pin.slice(0, 7)], ['a commit in capitals', pin, 'A'.repeat(40)], ['no commit', pin + ':', ''], ['a cut list', /, PR 2.*/, ''], ['one PR', /, PR 2 \([^)]*\)/, ''], ['no final mark', 'neon).', 'neon)'], ['more after it', 'neon).', 'neon). And PR 9.'], ['a list without this PR', 'PR 2', 'PR 22'], ['small letters', 'Batch', 'batch'], ['a list item', 'Batch', '- Batch']]) {
    assert.throws(() => batchIn([swap(from, to)], 'fixture', 2), /The batch line in the approval of PR 2 could not be read/, 'batch approval: ' + label);
  }
  // What cannot be known is no proof.
  const cutLine = order(pin.slice(1)), noLine = /The batch line in the approval of PR \d+ could not be read/;
  for (const [label, extra, why] of [['a commit with no PR', reviewed({ [last]: null }), /No merged PR was found for /], ['reviews that do not load', reviewed({ [last]: 'gone' }), /Full sweep/], ['a cut list of reviews', reviewed({ [last]: Array(100).fill(order('')) }), /could not be read whole/], ['a start nobody knows', landedBy(order('d'.repeat(40))), /or stands inside a batch/],
    ['a short start on the last PR', landedBy(cutLine), noLine], ['a short start on the last PR alone', reviewed({ [last]: [cutLine] }), noLine], ['a short start on the first PR', reviewed({ [rules]: [cutLine] }), noLine], ['a first run with no PR', reviewed({ [rules]: null }), /No merged PR was found for /]]) {
    const { values: plan1, log } = plan(last, early, extra);
    assert.deepEqual(shape(plan1), everything, label);
    assert.match(log, why, label);
  }
  // The next docs PR, after a log-only commit that starts no run.
  land(repair);
  const all = shape(planned(repair, pin));
  assert.deepEqual(all.slice(0, 8), both.slice(0, 8));
  assert.deepEqual(shape(plan(repair, greenAt(ran(last, '10:45:00', 'failure'), ran(rules, '10:00:04'), before), landedBy(order(pin))).values), all, 'a repair after a batch whose last run failed');
  assert.deepEqual(shape(plan(repair, greenAt(ran(rules, '10:00:04'), before), reviewed({ [repair]: [order(pin, {}, [rules, repair].map(prOf))] })).values), all, 'a batch that another merge slipped into');
  assert.deepEqual(shape(plan(repair, greenAt(ran(rules, '10:00:04'), before), reviewed({ [rules]: [order(pin, {}, [rules, repair].map(prOf))] })).values), all, 'the same when somebody else landed its last PR');
  for (const [label, second] of [['failed', ran(last, '10:45:00', 'failure')], ['was dropped', ran(last, '10:45:00', 'cancelled')], ['turned green in a rerun after the repair landed', ran(last, '11:30:00')]]) {
    assert.deepEqual(shape(plan(repair, greenAt(second, ran(rules, '10:20:00'), before)).values), all, 'a repair after a last run that ' + label);
  }
  const settled = plan(repair, greenAt(ran(last, '10:45:00'), ran(rules, '10:20:00'), before));
  assert.deepEqual(shape(settled.values).slice(0, 8), docsOnly.slice(0, 8), 'a log-only commit does not end the green base');
  assert.match(settled.log, new RegExp('Compared with the last green main commit ' + last + '$', 'm'));
  // Issue 4736: on the account's own PR the merge order is a review that only comments, and it says the same.
  land(last);
  const receipt = (...rest) => ({ ...order(...rest), state: 'COMMENTED' });
  assert.deepEqual(shape(plan(last, early, reviewed({ [rules]: [receipt(pin)], [last]: [receipt(pin)] })).values), both, 'a last PR with a COMMENTED order in a batch');
  assert.deepEqual(shape(plan(last, early, reviewed({ [rules]: [receipt(pin)], [last]: [receipt('')] })).values), both, 'a last PR with a COMMENTED order of its own that the first one names');
  assert.deepEqual(batchIn([one({ state: 'COMMENTED' })], 'fixture', 2), found, 'batch order that only comments');
  // Up to 6 PRs, and more than 3 only when the line gives each of them tier 0 or 1.
  assert.deepEqual([BATCH_MAX, TIER_2_MAX], [6, 3]);
  const tiered = (prs, plain = [], named = {}) => prs.map((pr, i) => `PR ${pr} (${named[pr] ?? (plain.includes(pr) ? '' : `tier ${i % 2}, `)}CODE PASS from codex and neon)`).join(', ') + '.';
  const wide = (prs, { start = pin, plain, named, ...more } = {}) => ({ ...receipt(''), body: 'Board (review): MERGE at ' + 'e'.repeat(40) + '\n\nNotes.\n\n' + BATCH_ON + start + ': ' + tiered(prs, plain, named) + '\n\n<!-- review_verdict run x -->', ...more });
  for (const count of [2, 3, 4, 5, 6]) {
    const prs = [1, 2, 3, 4, 5, 6].slice(0, count);
    for (const state of ['COMMENTED', 'APPROVED', 'DISMISSED']) for (const pr of prs) assert.deepEqual(batchIn([wide(prs, { state })], 'fixture', pr), { start: pin, prs }, count + ' PRs, ' + state + ', PR ' + pr);
    const oneHigh = () => batchIn([wide(prs, { plain: [2] })], 'fixture', 1);
    if (count > 3) assert.throws(oneHigh, /could not be read/, count + ' PRs with one of tier 2'); else assert.deepEqual(oneHigh(), { start: pin, prs });
    // Two tiers on one PR prove no low one, whichever comes first.
    for (const label of ['tier 1, tier 2, ', 'tier 2, tier 1, ', 'tier 0, Tier 2, ', 'tier 1, tier 1, ', 'tier 1, no tier 2 seat, ', 'tier 2, ', 'tier 10, ', 'tier 3, ']) {
      const two = () => batchIn([wide(prs, { named: { 2: label } })], 'fixture', 1);
      if (count > 3) assert.throws(two, /could not be read/, count + ' PRs with one of ' + label); else assert.deepEqual(two(), { start: pin, prs }, label);
    }
  }
  for (const [label, prs, options] of [['7 PRs', [1, 2, 3, 4, 5, 6, 7]], ['a PR twice', [1, 2, 2]], ['4 PRs with no tier', [1, 2, 3, 4], { plain: [1, 2, 3, 4] }]]) assert.throws(() => batchIn([wide(prs, options)], 'fixture', 1), /could not be read/, label);
  {
    const [, , third, fourth, fifth, sixth, after] = six, names = six.slice(0, 6).map(prOf), start6 = { head_sha: pin, updated_at: '2030-01-01T11:50:00Z' };
    // Every run of the batch ended green one second before the next PR landed, so no time gives the batch away.
    const quick = count => greenAt(...six.slice(0, count).map((sha, n) => ({ head_sha: sha, updated_at: `2030-01-01T12:00:${String(n * 5 + 4).padStart(2, '0')}Z` })).reverse(), start6);
    const orders = (landed, said) => reviewed(Object.fromEntries(landed.map(n => [six[n], [said]])));
    land(sixth);
    const whole = shape(planned(sixth, pin)), last6 = shape(planned(sixth, fifth));
    assert.deepEqual([whole.slice(0, 8), last6.slice(0, 8)], [both.slice(0, 8), docsOnly.slice(0, 8)], 'the batch of 6 has the rules PR in it, and its last PR is docs only');
    assert.deepEqual(shape(plan(sixth, quick(5)).values), last6, '6 single merges, each on a green main');
    for (const [label, extra] of [['every order', orders([0, 1, 2, 3, 4, 5], wide(names))], ['every order, landed in another sequence', orders([0, 1, 2, 3, 4, 5], wide([...names].reverse()))], ['the last order alone', orders([5], wide(names))], ['approvals', orders([0, 1, 2, 3, 4, 5], wide(names, { state: 'APPROVED' }))]]) {
      const { values, log } = plan(sixth, quick(5), extra);
      assert.deepEqual(shape(values), whole, 'a batch of 6 with ' + label);
      assert.match(log, new RegExp('Compared with the last green main commit ' + pin + '\\. Passed over 5 newer green'), label);
    }
    assert.deepEqual(shape(plan(sixth, quick(1), orders([0], wide(names))).values), whole, 'the first run of a batch whose other PRs somebody else landed');
    // What cannot be right proves nothing: a tier 2 PR among 6, too many PRs, a start nobody knows, and one from before the last green run.
    for (const [label, bad] of [['one PR of tier 2', wide(names, { plain: [names[3]] })], ['7 PRs', wide([...names, 7])], ['an unknown start', wide(names, { start: 'd'.repeat(40) })], ['a start older than the green main', wide(names, { start: mainDocs })]]) {
      const { values, log } = plan(sixth, quick(5), orders([0, 1, 2, 3, 4, 5], bad));
      assert.deepEqual(shape(values), everything, 'a batch of 6 with ' + label);
      assert.match(log, /Full sweep: /, label);
    }
    // A second batch, on the green main that the third PR left.
    assert.deepEqual(shape(plan(sixth, quick(3), orders([3, 4, 5], wide(names.slice(3), { start: third }))).values).slice(0, 8), docsOnly.slice(0, 8), 'a batch that starts at the newest green run');
    // It stopped after 3 of its 6. The third PR is the tip then, and the one after that lands by itself.
    land(third);
    assert.deepEqual(shape(plan(third, quick(2), orders([0, 1, 2], wide(names))).values), shape(planned(third, pin)), 'a batch of 6 that stopped after 3');
    land(fourth);
    const stopped = orders([0, 1, 2], wide([...names.slice(0, 3), 7, 8, 9]));
    assert.deepEqual(shape(plan(fourth, quick(3), stopped).values).slice(0, 8), docsOnly.slice(0, 8), 'another PR after a green stopped batch');
    assert.deepEqual(shape(plan(fourth, quick(2), stopped).values), shape(planned(fourth, pin)), 'another PR after a stopped batch whose last run is not green');
    // A base is asked about the 5 merges after it, which is every other PR of a batch, and about no more.
    land(after);
    const later = shape(planned(after, pin));
    assert.deepEqual(shape(plan(after, greenAt(start6), reviewed({ [sixth]: null, [after]: null })).values), later, 'the sixth merge after the base is not looked up');
    assert.deepEqual(shape(plan(after, greenAt(start6), reviewed({ [fifth]: null })).values), everything, 'the fifth one is');
    assert.deepEqual(shape(plan(after, quick(1), orders([5], wide(names))).values), later, 'a merge after a batch whose first run is the newest green one');
  }
  land(pin);
  assert.deepEqual(shape(planned(pin, mainA16)), everything, 'a push with no changed files');
  const workflow = prepareTexts().get('main_checks.yml');
  assert.match(workflow, /^  schedule:\n    - cron: '0 9 \* \* \*'/m);
  assert.match(workflow, /^  workflow_dispatch:/m);
  assert.match(workflow, /^  group: main-checks-\$\{\{ github\.event_name == 'schedule' && 'nightly' \|\| github\.event_name == 'workflow_dispatch' && 'manual' \|\| 'push' \}\}\n  cancel-in-progress: false/m,
    'a merge push must not evict a waiting nightly sweep');
  console.log('PASS main pushes: docs, tool and one-area diffs stay slim; CI edits, nightly, manual, empty and unproved diffs run everything');
  console.log('PASS last green base: failed and dropped pushes stay in the diff; a failed, empty or unproved lookup runs the full sweep');
  console.log('PASS batch coverage: a green, dropped or red first push never narrows the last push of a batch, or the repair after it, also when it ended just before the last PR landed');
}

async function realGit() {
  const cwd = path.join(tmp, 'candidate');
  const trusted = path.join(tmp, 'trusted-main');
  fs.mkdirSync(cwd);
  const git = (...args) => execFileSync('git', ['-c', 'user.name=CI Fixture', '-c', 'user.email=ci@example.invalid',
    '-c', 'commit.gpgsign=false', ...args], { cwd, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'], timeout: 15000 }).trim();
  const commit = (name, contents) => {
    write('candidate/' + name, contents);
    git('add', '--', name);
    git('commit', '-qm', name);
    return git('rev-parse', 'HEAD');
  };
  git('init', '-q', '-b', 'main');
  const skill = '.agents/skills/fixture/SKILL.md';
  write('candidate/' + skill, '# Markdown fixture\n');
  const sample = ['--sample', write('mode-paths', skill + '\n')];
  // Inspect the candidate index from a subdirectory, even when the classifier lives in another checkout.
  const subdir = path.join(cwd, 'tools/ci');
  fs.mkdirSync(subdir, { recursive: true });
  const isSkillDoc = () => {
    const previous = process.cwd();
    process.chdir(subdir);
    try { return isDoc(skill); } finally { process.chdir(previous); }
  };
  git('add', '--chmod=-x', '--', skill);
  assert.equal(isSkillDoc(), true, 'plain Markdown from a subdirectory');
  assert.equal(runPlan(sample, { cwd }).values.run_game, 'false');
  git('update-index', '--chmod=+x', '--', skill);
  assert.equal(isSkillDoc(), false, 'executable Markdown from a subdirectory');
  assert.equal(runPlan(sample, { cwd }).values.run_game, 'true', 'executable Markdown cannot waive Godot');
  // Write a mode directly so Windows does not require privileges to create a real symlink.
  git('update-index', '--cacheinfo', '120000,' + git('rev-parse', ':' + skill) + ',' + skill);
  assert.equal(isSkillDoc(), false, 'symlink Markdown from a subdirectory');
  assert.equal(runPlan(sample, { cwd }).values.run_game, 'true', 'symlink Markdown cannot waive Godot');
  git('rm', '-qf', '--', skill);
  for (const file of policyFiles) write('candidate/' + file, fs.readFileSync(path.join(root, file)));
  // PR 2746's older selector could waive these two rows. Today's policy runs them on any diff.
  const changedPolicy = ['memory_lint_tests', 'doc_check_tests'].map(row => 'contrib/opus/tools/' + row + '.js');
  for (const file of changedPolicy) write('candidate/' + file, "exports.inputGlobs = ['HANDOFF.md'];\n");
  git('add', '--', ...policyFiles);
  const base = commit('README.md', 'start');
  const mainDocs = commit('README.md', 'main docs edit');
  for (const file of changedPolicy) write('candidate/' + file, fs.readFileSync(path.join(root, file)));
  git('add', '--', ...changedPolicy);
  const mainRules = commit('godot/rules/core.gd', 'main code edit');
  const mainA16 = commit('tools/recipe/export7.py', 'main-only A16 input edit');
  for (let i = 3; i < 47; i++) git('commit', '-qm', 'advance main ' + i, '--allow-empty');
  const pin = git('rev-parse', 'HEAD');
  // Issue 4427: one-file pushes on top of main. The branches let the trusted clone fetch them.
  const pushOf = (name, contents) => {
    git('checkout', '-q', '--detach', pin);
    const sha = commit(name, contents);
    git('branch', 'push-' + path.posix.basename(name), sha);
    return sha;
  };
  const pushes = Object.fromEntries([
    ...['docs/notes.md', 'tools/pc/runner.ps1', 'godot/audio/cues.json', 'godot/ui/battle/hud.gd', 'godot/rules/rules.gd']
      .map(file => [file, pushOf(file, 'pushed to main')]),
    ['tools/ci/plan.js', pushOf('tools/ci/plan.js', fs.readFileSync(planFile, 'utf8') + '// pushed to main\n')],
  ]);
  // Issue 4609: two PRs of a batch, a Board log and a repair, each on top of the one before, at set times.
  const landAt = (time, name, contents) => {
    process.env.GIT_COMMITTER_DATE = `2030-01-01T${time}Z`;
    try { return commit(name, contents); } finally { delete process.env.GIT_COMMITTER_DATE; }
  };
  git('checkout', '-q', '--detach', pin);
  const batch = { rules: landAt('10:00:00', 'godot/rules/rules.gd', 'the first PR of a batch'), last: landAt('10:00:05', 'docs/notes.md', 'the last PR of a batch') };
  landAt('10:30:00', 'HANDOFF.md', 'a Board log');
  batch.repair = landAt('11:00:00', 'docs/repair.md', 'a repair');
  git('branch', 'push-batch', batch.repair);
  // Issue 4736: the 6 PRs of a batch, five seconds apart, and one more merge after it.
  git('checkout', '-q', '--detach', pin);
  const six = [0, 1, 2, 3, 4, 5].map(n => landAt(`12:00:${String(n * 5).padStart(2, '0')}`, n ? `docs/six_${n}.md` : 'godot/rules/rules.gd', 'PR ' + (n + 1) + ' of 6'));
  six.push(landAt('12:30:00', 'docs/after_six.md', 'after the batch'));
  git('branch', 'push-six', six.at(-1));
  git('checkout', '-q', 'main');
  git('remote', 'add', 'origin', '.');
  git('clone', '-q', cwd, trusted);
  git('-C', trusted, 'sparse-checkout', 'set', 'tools/ci');
  assert.ok(!fs.existsSync(path.join(trusted, 'tools/pc/facts.json')), 'hosted checkout omits the facts file');
  const trust = sha => git('-C', trusted, 'checkout', '-q', '--detach', sha);

  // Use the proposed workflow's command paths and the same two-checkout layout, with real Git history.
  const checks = prepareTexts().get('checks.yml');
  const [, changesScript] = /^ +run: node (\S+\/plan\.js)$/m.exec(checks);
  const [, verifyScript] = /^ +run: node (\S+\/plan\.js) --verify$/m.exec(checks);
  // Stub only the run lookup, so no test reaches GitHub. An unset or empty answer is a failed call.
  const runsStub = write('runs-stub.cjs', `const cp = require('node:child_process');
const exec = cp.execFileSync;
cp.execFileSync = (command, args, ...rest) => {
  if (command !== 'gh') return exec(command, args, ...rest);
  const [, commit, pr] = /^repos\\/fixture\\/game\\/(?:commits\\/(\\w{40})\\/pulls|pulls\\/(\\d+)\\/reviews)$/.exec(args[3]) || [], reviews = JSON.parse(process.env.MAIN_REVIEWS || '{}'), prOf = ${prOf};
  if (commit) return JSON.stringify([{ number: 1, merge_commit_sha: 'f'.repeat(40) }, ...reviews[commit] === null ? [] : [{ number: prOf(commit), merge_commit_sha: commit }]]);
  if (pr && args.includes('per_page=100')) return JSON.stringify(Object.entries(reviews).find(([its]) => prOf(its) === Number(pr))?.[1] ?? []);
  if (!process.env.MAIN_RUNS || !args.includes('repos/fixture/game/actions/workflows/main_checks.yml/runs')) throw new Error('gh failed');
  for (const want of ['branch=main', 'event=push', 'status=success']) if (!args.includes(want)) throw new Error('missing ' + want);
  return process.env.MAIN_RUNS;
};
`);
  const runChanges = (env, dataDir = cwd, nodeArgs = ['--require', runsStub]) => runPlan([], { cwd: dataDir, env, script: changesScript, nodeArgs });
  const checkCandidate = (env, options) => checkPlan(env, { planRoot: trusted, ...options });
  const mainEnv = { GITHUB_REF: 'refs/heads/main', GITHUB_REF_NAME: 'main', GITHUB_EVENT_NAME: 'push', GITHUB_REPOSITORY: 'fixture/game' };
  git('checkout', '-q', '--detach', mainDocs);
  trust(mainDocs);
  const env = { ...mainEnv, GITHUB_SHA: mainDocs, ...greenAt(base) };
  const main = runChanges(env).values;
  assert.equal(main.main_sha, mainDocs, 'pin the event SHA even though main already moved');
  assert.equal(main.run_standing, 'true');
  assert.equal(main.run_game, 'false');
  assert.equal(main.run_a16, 'false', 'a docs-only main push skips A16');
  assert.equal(runChanges({ ...env, ...greenAt('bad') }).values.game_shards, allShards);
  git('checkout', '-q', '--detach', mainA16);
  trust(mainA16);
  const a16OnlyEnv = { ...env, CI_PREPARE: '1', GITHUB_SHA: mainA16, ...greenAt(mainRules) };
  const a16Only = runChanges(a16OnlyEnv).values;
  assert.equal(a16Only.run_game, 'false');
  assert.equal(a16Only.game_shards, '[]');
  assert.equal(a16Only.run_parity, 'false');
  assert.equal(a16Only.run_rules_safety, 'false');
  assert.equal(a16Only.run_a16, 'true');
  assert.equal(a16Only.run_prepare, 'true');
  assert.equal(a16Only.run_godot_prepare, 'true', 'A16 alone needs the prepared Godot import');
  assert.equal(a16Only.merged_tree, git('rev-parse', 'HEAD^{tree}'));
  git('checkout', '-q', '--detach', pin);
  trust(pin);
  assert.equal(runChanges({ ...env, GITHUB_SHA: pin, ...greenAt(mainDocs) }).values.run_parity, 'true');
  mainPushes({ pin, pushes, batch, six, mainDocs, mainRules, mainA16, mainEnv, runChanges, land: sha => { git('checkout', '-q', '--detach', sha); trust(sha); } });
  git('checkout', '-q', '--detach', pin);
  const shallow = path.join(tmp, 'shallow');
  git('branch', 'main-docs', mainDocs);
  git('clone', '-q', '--depth=1', '--branch', 'main-docs', pathToFileURL(cwd).href, shallow);
  trust(mainDocs);
  const shallowMain = runChanges(env, shallow).values;
  assert.equal(shallowMain.run_game, 'false', 'a shallow checkout fetches history for the last green comparison');
  trust(pin);

  const branch = 'codex/issue-2787';
  const repo = 'fixture/game';
  git('checkout', '-q', '--detach', base);
  const head = commit('godot/audio/cues.json', 'changed cues');
  const pr = { number: 1, state: 'open', base: { repo: { full_name: repo }, ref: 'main' },
    head: { repo: { full_name: repo }, ref: branch, sha: head } };
  const branchEnv = { GITHUB_REF: `refs/heads/${branch}`, GITHUB_REF_NAME: branch, GITHUB_SHA: head,
    GITHUB_REPOSITORY: repo, GITHUB_EVENT_NAME: 'push' };
  const original = process.cwd();
  process.chdir(cwd);
  try {
    let calls = 0, waits = 0;
    const stale = { ...pr, head: { ...pr.head, sha: base } };
    const exact = await checkCandidate(branchEnv, { pulls: () => ++calls <= 2 ? [stale] : [pr], wait: async () => { waits++; } });
    assert.equal(calls, 3);
    assert.equal(waits, 2);
    assert.equal(exact.outputs.main_sha, pin);
    assert.equal(exact.outputs.pr_head_sha, head);
    assert.equal(exact.outputs.game_mode, 'area:4', 'main-only code must not pollute branch selection');
    assert.equal(exact.outputs.game_shards, '[1]');
    assert.equal(exact.outputs.game_core_shard, 1);
    assert.equal(exact.outputs.require_fresh_a16, false, 'a hashed input changed only on main');
    assert.equal(git('rev-list', '--count', `${head}..${pin}`), '47');
    const tree = git('merge-tree', '--write-tree', head, pin);
    const branchDiff = git('diff', '--name-only', `${pin}...${head}`);
    assert.equal(branchDiff, 'godot/audio/cues.json');
    assert.equal(git('diff', '--name-only', pin, tree), branchDiff);
    // The old workflow selected on the branch, then loaded the standing runner from the merged tree.
    const legacy = spawnSync(process.execPath, [path.join(cwd, 'tools/ci/select_checks.js'), write('legacy-paths', branchDiff + '\n')],
      { cwd, encoding: 'utf8', timeout: 15000 });
    assert.ifError(legacy.error);
    assert.equal(legacy.status, 0, legacy.stdout + legacy.stderr);
    const legacyRows = /^skip_rows=([^\r\n]+)$/m.exec(legacy.stdout)[1];
    for (const row of ['memory_lint_tests', 'doc_check_tests']) {
      assert.ok(legacyRows.split(',').includes(row));
      assert.ok(!exact.outputs.skip_rows.split(',').includes(row));
    }
    standingPlan(legacyRows);
    standingPlan(exact.outputs.skip_rows);
    standingPlan('');
    assert.match(standingPlan(legacyRows, { planRows: exact.outputs.skip_rows, status: 1 }), /does not match the CI plan/);
    assert.match(standingPlan('no_such_row', { status: 1 }), /unknown row/);
    assert.throws(() => selectionSkips([{ name: 'fixture_gate', gate: true }], 'fixture_gate', 'fixture_gate'), /gate row/);
    console.log('PASS standing handoff: old and current plans are accepted on a Godot-only branch 47 commits behind main');
    const orphan = await checkCandidate(branchEnv, { pulls: () => [stale], wait: async () => {} });
    assert.equal(orphan.outputs.pr_head_sha, '');
    assert.equal(orphan.outputs.game_shards, '[]');
    await assert.rejects(checkCandidate(branchEnv, { pulls: () => { throw Error('API unavailable'); } }), /API unavailable/);
    const manual = await checkCandidate({ ...branchEnv, GITHUB_EVENT_NAME: 'workflow_dispatch' }, { pulls: () => [pr] });
    assert.equal(manual.outputs.game_shards, allShards);
    assert.equal(manual.outputs.run_a16, true);
    assert.equal(manual.outputs.require_fresh_a16, false, 'forcing A16 does not require a fresh record');
    const a16Head = commit('tools/recipe/paint_guard.py', 'branch A16 input edit');
    const a16Pr = { ...pr, head: { ...pr.head, sha: a16Head } };
    const a16 = await checkCandidate({ ...branchEnv, GITHUB_SHA: a16Head }, { pulls: () => [a16Pr] });
    assert.equal(a16.outputs.run_a16, true);
    assert.equal(a16.outputs.require_fresh_a16, true, 'a branch-only hashed edit requires a fresh record');
    git('checkout', '-q', '--detach', head);

    const resultsFor = outputs => Object.fromEntries([
      ['changes', { result: 'success', outputs: Object.fromEntries(Object.entries(outputs).map(([k, v]) => [k, String(v)])) }],
      ...Object.entries(JOBS).map(([job, key]) => [job, { result: outputs[key] === false || outputs[key] === 'false' ? 'skipped' : 'success' }]),
    ]);
    assert.equal(verify(resultsFor(exact.outputs), branchEnv, pin).at(-1), 'PASS');
    assert.equal(verify(resultsFor(main), env, mainDocs).at(-1), 'PASS', 'planned docs-only main jobs');
    const a16OnlyJobs = { ...resultsFor(a16Only), prepare: { result: 'success' }, 'godot-prepare': { result: 'success' } };
    assert.equal(verify(a16OnlyJobs, a16OnlyEnv, mainA16).at(-1), 'PASS', 'prepared A16-only main jobs');
    const missingImport = { ...a16Only, run_godot_prepare: 'false' };
    assert.throws(() => verify({ ...a16OnlyJobs, ...resultsFor(missingImport) }, a16OnlyEnv, mainA16), /invalid check plan/);
    console.log('PASS A16-only main push: no game shards or rules jobs, but the plan and verdict both require the Godot import');
    assert.throws(() => verify(resultsFor(orphan.outputs), branchEnv, pin), /No open PR was verified/);
    for (const [job, value] of [['standing-checks', 'skipped'], ['godot-parity', 'failure'], ['godot-game', 'skipped'], ['future-job', 'cancelled']]) {
      assert.throws(() => verify({ ...resultsFor(exact.outputs), [job]: { result: value } }, branchEnv, pin), new RegExp(job));
    }
    const noPlan = resultsFor(exact.outputs);
    delete noPlan.changes.outputs.run_parity;
    assert.throws(() => verify(noPlan, branchEnv, pin), /invalid check plan/);

    // A branch's planner and imports must never load, even while main advances between checkout and planning.
    git('checkout', '-q', 'main');
    const laterMain = commit('docs/later.md', 'main moved after the trusted checkout');
    // Start the policy edit from the clean merged tree so it does not conflict with main's bookkeeping changes.
    const policyBase = git('commit-tree', tree, '-p', head, '-p', pin, '-m', 'start the policy edit');
    git('checkout', '-q', '--detach', policyBase);
    for (const file of policyFiles) write('candidate/' + file, 'throw new Error("candidate CI code ran");\n');
    git('add', '--', ...policyFiles);
    git('commit', '-qm', 'candidate edits CI policy');
    const changed = git('rev-parse', 'HEAD');
    const changedEnv = { ...branchEnv, GITHUB_SHA: changed, GITHUB_EVENT_NAME: 'workflow_dispatch', BASE: 'main' };
    const changedPr = { ...pr, head: { ...pr.head, sha: changed } };
    // Stub only the REST lookup. The planner command and both Git checkouts are real.
    const ghStub = write('gh-stub.cjs', `const cp = require('node:child_process');
const exec = cp.execFileSync;
cp.execFileSync = (command, ...args) => command === 'gh' ? ${JSON.stringify(JSON.stringify([changedPr]))} : exec(command, ...args);
`);
    const full = runChanges(changedEnv, cwd, ['--require', ghStub]).values;
    assert.notEqual(laterMain, pin);
    assert.equal(full.main_sha, pin);
    assert.equal(full.pr_head_sha, changed);
    assert.equal(full.run_game, 'true');
    assert.equal(full.game_shards, allShards, 'the candidate CI edit must trigger full checks');
    assert.equal(full.skip_rows, browserRows);
    const runVerify = (results, status = 0) => runPlan(['--verify'], { cwd: tmp, script: verifyScript, status,
      env: { ...changedEnv, RESULTS: JSON.stringify(results) } }).log;
    const complete = resultsFor(full);
    assert.match(runVerify(complete), /PASS/);
    assert.match(runVerify({ ...complete, 'godot-game': { result: 'skipped' } }, 1), /unexpectedly skipped: godot-game/);
    trust(mainDocs);
    assert.match(runVerify(complete, 1), /invalid check plan/);
    trust(pin);
    git('checkout', '-q', '--detach', head);
    console.log('PASS trust: the pinned main planner and verifier ignore candidate CI code, reject unplanned skips and require the same pin');

    const saved = commit('godot/rules/test/saved/results.json', 'changed results');
    const savedPr = { ...pr, head: { ...pr.head, sha: saved } };
    const savedEnv = { ...branchEnv, GITHUB_SHA: saved, GITHUB_EVENT_NAME: 'workflow_dispatch' };
    await assert.rejects(checkCandidate(savedEnv, { pulls: () => [savedPr] }), /nonempty "Rules change:" line/);
    assert.equal((await checkCandidate(savedEnv, { pulls: () => [{ ...savedPr, body: 'Rules change: fixture diff' }] })).outputs.run_parity, true);

    git('checkout', '-q', '--detach', base);
    const conflict = commit('README.md', 'branch docs edit');
    const conflictEnv = { ...branchEnv, GITHUB_SHA: conflict, GITHUB_STEP_SUMMARY: summary };
    await assert.rejects(checkCandidate(conflictEnv, { pulls: () => assert.fail('conflict before PR lookup') }), /could not merge with pinned main/);
    assert.match(fs.readFileSync(summary, 'utf8'), /CONFLICT.*README\.md/);

    // An edit made to an fx path can land under rules when main moved the file.
    git('checkout', '-q', 'main');
    const source = 'godot/fx/moved.gd', target = 'godot/rules/moved.gd';
    const sourceText = 'start\nleft\ncenter\nright\nend\n';
    const moveBase = commit(source, sourceText);
    git('mv', source, target);
    git('commit', '-qm', 'main moves fx into rules');
    git('-C', trusted, 'fetch', '-q', 'origin', 'main');
    trust('FETCH_HEAD');
    git('checkout', '-q', '--detach', moveBase);
    const moved = commit(source, sourceText.replace('center', 'branch edit'));
    const movedPr = { ...pr, head: { ...pr.head, sha: moved } };
    const movedPlan = await checkCandidate({ ...branchEnv, GITHUB_SHA: moved }, { pulls: () => [movedPr] });
    assert.equal(movedPlan.outputs.run_parity, true);
    assert.equal(movedPlan.outputs.game_shards, allShards);

    // Separate runners with blobless checkouts. A clean merge of two edits in one file creates
    // both a new tree and a new blob that the prepare runner could not fetch from origin.
    git('checkout', '-q', 'main');
    const shared = ['first', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'last'].join('\n') + '\n';
    const starting = commit('shared.txt', shared);
    const prepPin = commit('shared.txt', shared.replace('last', 'on main'));
    git('checkout', '-q', '-b', 'prep-fixture', starting);
    // An untimed test added by the PR must be discovered without loading its code.
    commit('contrib/opus/tools/untimed_tests.js', 'throw Error("candidate test loaded");');
    commit('tools/ci/standing_seconds.json', '{}');
    const prepHead = commit('shared.txt', shared.replace('first', 'on branch'));
    git('config', 'uploadpack.allowFilter', 'true');
    git('config', 'uploadpack.allowAnySHA1InWant', 'true');
    git('-C', trusted, 'fetch', '-q', 'origin', 'main');
    trust(prepPin);
    const partial = name => {
      const dir = path.join(tmp, name);
      git('clone', '-q', '--no-local', '--depth=1', '--filter=blob:none', '--branch', 'prep-fixture',
        pathToFileURL(cwd).href, dir);
      return dir;
    };
    const worker = partial('partial-prepare');
    git('-C', worker, 'sparse-checkout', 'set', '--no-cone', '/shared.txt');
    process.chdir(partial('partial-plan'));
    const prepEnv = { ...branchEnv, CI_PREPARE: '1', RUNNER_TEMP: tmp, GITHUB_SHA: prepHead };
    const planned = (await checkCandidate(prepEnv, { pulls: () => [{ ...pr, head: { ...pr.head, sha: prepHead } }] })).outputs;
    assert.equal(planned.run_prepare, true);
    const preparedJobs = { ...resultsFor(planned), prepare: { result: 'success' }, 'godot-prepare': { result: 'success' } };
    assert.equal(verify(preparedJobs, prepEnv, prepPin).at(-1), 'PASS');
    assert.throws(() => verify(resultsFor(planned), prepEnv, prepPin), /unexpectedly skipped: prepare/);
    for (const job of ['prepare', 'godot-prepare', 'standing-checks']) {
      for (const result of ['skipped', 'failure', 'cancelled', undefined]) {
        assert.throws(() => verify({ ...preparedJobs, [job]: { result } }, prepEnv, prepPin), new RegExp(job));
      }
    }
    const docs = makePlan({ paths: ['docs/notes.md'], pin: prepPin, prHead: prepHead, prepare: true, tree: planned.merged_tree }).outputs;
    const docsJobs = { ...resultsFor(docs), prepare: { result: 'success' }, 'godot-prepare': { result: 'skipped' } };
    assert.equal(verify(docsJobs, prepEnv, prepPin).at(-1), 'PASS');
    assert.throws(() => verify({ ...docsJobs, prepare: { result: 'skipped' } }, prepEnv, prepPin), /unexpectedly skipped: prepare/);
    assert.throws(() => verify({ ...docsJobs, 'godot-prepare': { result: 'failure' } }, prepEnv, prepPin), /godot-prepare/);

    const shell = process.platform === 'win32' ? path.join(process.env.ProgramFiles, 'Git/bin/bash.exe') : 'sh';
    const prepareScript = path.join(root, 'tools/ci/prepare_tree.sh').replace(/\\/g, '/');
    const materialize = tree => spawnSync(shell, [prepareScript], { cwd: worker, encoding: 'utf8', timeout: 30000,
      env: { ...process.env, ...prepEnv, RUNNER_TEMP: tmp.replace(/\\/g, '/'), PINNED_MAIN: prepPin, MERGED_TREE: tree } });
    assert.notEqual(materialize('0'.repeat(40)).status, 0, 'the prepare checkout rejects the wrong tree');
    const prepared = materialize(planned.merged_tree);
    assert.ifError(prepared.error);
    assert.equal(prepared.status, 0, prepared.stdout + prepared.stderr);
    assert.equal(git('-C', worker, 'rev-parse', 'HEAD^{tree}'), planned.merged_tree);
    assert.equal(git('-C', worker, 'rev-parse', 'origin/main'), prepPin);
    assert.equal(git('-C', worker, 'show', '-s', '--format=%P'), prepHead + ' ' + prepPin);
    assert.equal(git('-C', worker, 'show', 'HEAD:shared.txt'), shared.replace('first', 'on branch').replace('last', 'on main').trim());
    // The worker omits candidate tests. Only the trusted checkout has the
    // baseline files, so the new test name has to come from the merged tree.
    git('clone', '-q', trusted, path.join(worker, 'trusted-main'));
    write('partial-prepare/trusted-main/contrib/opus/tools/run_all_checks.js', fs.readFileSync(path.join(__dirname, 'run_all_checks.js')));
    fs.writeFileSync(output, '');
    const inventory = spawnSync(bash, ['-e', '-c', runBlock(checks, 'Record the trusted standing inventory', 10)], {
      cwd: worker, encoding: 'utf8', timeout: 15000, env: { ...process.env, PINNED_MAIN: prepPin,
        GITHUB_OUTPUT: output.replace(/\\/g, '/'), SKIP_ROWS: 'seat_facts_tests' },
    });
    assert.ifError(inventory.error);
    assert.equal(inventory.status, 0, inventory.stdout + inventory.stderr);
    const published = values(fs.readFileSync(output, 'utf8'));
    assert.equal(published.tree, planned.merged_tree);
    const expected = buildChecks(policyFiles.map(f => path.basename(f))).map(c => [c.name, c.name === 'seat_facts_tests']);
    expected.push(['untimed_tests', false]);
    assert.deepEqual(JSON.parse(published.rows), expected);
    const consumer = path.join(tmp, 'prepared-consumer');
    fs.cpSync(path.join(worker, '.git'), path.join(consumer, '.git'), { recursive: true });
    git('-C', consumer, 'checkout-index', '--all', '--index');
    const checkedOut = fs.readFileSync(path.join(consumer, 'shared.txt'), 'utf8').replace(/\r\n/g, '\n');
    assert.equal(checkedOut, shared.replace('first', 'on branch').replace('last', 'on main'));
    assert.ok(!fs.existsSync(path.join(consumer, 'README.md')), 'the sparse index does not materialize omitted paths');
    assert.equal(git('-C', consumer, 'status', '--porcelain'), '', 'the restored Git index is usable by standing checks');
    console.log('PASS prepare: one blobless merge hands the new tree and blob to a different checkout, and All checks requires prepare');
  } finally {
    process.chdir(original);
  }
  console.log('PASS real Git: main push docs skip, failed comparison fallback, pinned branch merge, late/stale PR, saved note, conflict and verdict');
}

function areaUnions() {
  const dir = path.join(root, 'godot');
  const calls = new Map();
  for (const line of listText(dir).split('\n')) {
    const [kind, script, setup, args] = line.split('|');
    if (kind !== 'headless' || setup.startsWith('step:')) continue;
    const name = path.posix.basename(script, '.gd');
    assert(!calls.has(name), 'ambiguous invocation: ' + name);
    calls.set(name, JSON.stringify([script, setup, args]));
  }
  const invocation = name => {
    assert(calls.has(name), 'unknown check or separate workflow step: ' + name);
    return calls.get(name);
  };
  const times = new Map(fs.readFileSync(path.join(dir, 'tools/ci/godot_check_times.txt'), 'utf8').split(/\r?\n/).map(line => line.split(' ')));
  const cost = name => Number(times.get(name) ?? 10);
  const music = ['godot/music/CREDITS.md', 'godot/music/README.md', 'godot/music/music_player.gd',
    'godot/music/stem_pairs.json', 'godot/music/test/music_check.gd', 'godot/music/tracks/title_hollow_sun_3525.ogg',
    'godot/ui/test/front_end_test.gd'];
  const map = ['godot/ui/campaign/map3d.gd'];
  const hud = ['godot/ui/battle/hud.gd'];
  for (const [label, paths, areas, runners, audited] of [
    ['#4074', music, [2, 4], 5, 18],
    ['campaign map', map, [2, 3], 5, 88],
    ['theme', ['godot/ui/theme/tokens.gd'], [2], 5, 0],
    ['campaign', ['godot/campaign/data/shop.json'], [3], 3, 0],
    ['audio', ['godot/audio/cues.json'], [4], 1, 0],
    ['portraits', ['godot/portraits/portrait.gd'], [5], 1, 0],
    ['battle screens', hud, [2, 6], 5, 50],
    ['four areas', [...music, ...map, 'godot/portraits/portrait.gd'], [2, 3, 4, 5], 5, 0],
    ['five areas', [...music, ...map, ...hud, 'godot/portraits/portrait.gd'], [2, 3, 4, 5, 6], 5, 0],
  ]) {
    const plan = makePlan({ paths, prHead: 'b'.repeat(40) }).outputs;
    const shards = Array.from({ length: runners }, (_, i) => i + 1);
    assert.equal(plan.game_mode, 'area:' + areas.join(','), label);
    assert.deepEqual(JSON.parse(plan.game_shards), shards, label);
    assert.equal(plan.game_shard_count, runners);
    assert.equal(plan.game_core_shard, 1);
    assert.equal(plan.run_campaign_reads, !plan.run_parity);
    const oldBatches = areas.map(i => checksForShard(i, dir).map(invocation));
    const before = oldBatches.flat();
    const batches = shards.map(i => gameChecks(plan.game_mode, i, plan.game_shard_count, dir));
    const after = batches.flat().map(invocation);
    assert.deepEqual(after.sort(), [...new Set(before)].sort(), label + ' exact invocation coverage');
    // The audit measured 18 and 88. Later dependency coverage can add further overlaps.
    if (areas.length === 2) {
      const overlap = oldBatches[0].filter(call => oldBatches[1].includes(call));
      assert.equal(before.length - after.length, overlap.length, label);
      assert(overlap.length >= audited, label);
    }
    const loads = batches.map(batch => batch.reduce((sum, name) => sum + cost(name), 0));
    assert(Math.max(...loads) - Math.min(...loads) <= Math.max(...batches.flat().map(cost)), label);
    // Three checks run at a time. The slowest runner must stay well inside the 600 s budget checks.yml gives a shard.
    assert(Math.max(...loads) / 3 <= 480, label + ' overloads a runner: ' + loads);
    if (label === 'battle screens') {
      for (const line of listText(dir).split('\n')) {
        const [kind, script, setup] = line.split('|');
        if (kind !== 'headless' || setup.startsWith('step:') || !/^(?:ui\/battle|scenes\/battle\/test)\//.test(script)) continue;
        assert(batches.flat().includes(path.posix.basename(script, '.gd')), 'a battle screen change must run ' + script);
      }
    }
    console.log('PASS ' + label + ': ' + before.length + ' calls -> ' + after.length + ' unique, ' +
      (before.length - after.length) + ' duplicates removed, loads ' + loads.join('/'));
  }
  for (const mode of ['area', 'area:', 'area:0', 'area:2,2', 'area:3,2', 'area:2,']) {
    assert.throws(() => gameChecks(mode, 2, 3, dir), /Invalid Godot/, mode);
  }
  assert.throws(() => gameChecks('area:2', 5, 4, dir), /Invalid Godot/, 'a runner past the count');
  assert.throws(() => gameChecks('area:2,9', 1, 3, dir), /unknown Godot area/);
  const workflow = prepareTexts().get('checks.yml');
  assert.match(workflow, /Bot battle from a real campaign start[^\n]*\n +if: .*matrix.shard == fromJSON\(needs.changes.outputs.game_core_shard\)/);
  assert.match(workflow, /Campaign read checks [^\n]*\n +if: .*run_campaign_reads == 'true' && matrix.shard == fromJSON\(needs.changes.outputs.game_core_shard\)/);
}

function godotWiring() {
  const prefix = 'game/';
  for (const file of policyFiles) write('game-plan/' + file, fs.readFileSync(path.join(root, file)));
  for (const file of ['tools/ci/campaign_checks.sh', 'tools/ci/prepare_godot.sh', 'tools/ci/import_shadow.js', 'tools/ci/godot_registry.js',
    'godot/tools/ci/run_checks.sh', 'godot/tools/ci/check_scratch.js',
    'godot/tools/ci/check_godot_log.sh']) write(prefix + file, fs.readFileSync(path.join(root, file)));
  const checks = ['fx/test/fx_fixture.gd', 'audio/test/audio_fixture.gd'];
  for (const check of checks) write(prefix + 'godot/' + check, 'extends SceneTree\n');
  write(prefix + 'godot/tools/ci/godot_checks.txt', checks.map(check => `headless|${check}|-|-|fixture`).join('\n') + '\n');
  const fakeGodot = write(prefix + 'godot-stub', '#!/bin/sh\n' +
    'case "$*" in\n' +
    '  *--import*)\n' +
    '    [ ! -d godot/fx/test ] || [ -f godot/fx/test/.gdignore ] || exit 21\n' +
    '    if [ "${EXPECT_RESTORE:-0}" = 1 ]; then [ -f godot/.godot/imported/asset.ctex ] && [ -f godot/asset.png.import ] || exit 22; fi\n' +
    '    mkdir -p godot/.godot/imported && touch godot/.godot/imported/asset.ctex godot/asset.png.import godot/fx/test/fx_fixture.gd.uid || exit 23 ;;\n' +
    '  *load_all.gd*) echo "load all: 2 scripts, 1 scenes, 0 failed" ;;\n' +
    '  *tree_handoff_test.gd*) echo "PASS: real campaign picks reach the battle for all six factions" ;;\n' +
    '  *hunter_read_test.gd*) echo "Hunter read: PASS" ;;\n' +
    '  *map_readonly_test.gd*) echo "Map read-only: PASS" ;;\n' +
    'esac\n[ "${DIRTY:-0}" = 0 ] || echo "SCRIPT ERROR: fixture with exit zero"\nexit 0\n');
  fs.chmodSync(fakeGodot, 0o755);
  const cwd = path.join(tmp, 'game');
  const windows = process.platform === 'win32';
  const shellPath = p => windows ? p.replace(/\\/g, '/') : p;
  const bin = windows ? path.join(process.env.ProgramFiles, 'Git', 'bin') : '';
  const env = { PATH: bin ? bin + path.delimiter + process.env.PATH : process.env.PATH, RUNNER_TEMP: shellPath(tmp),
    GODOT: shellPath(fakeGodot), GAME_MODE: 'area:4', GAME_SHARD: '1', GAME_SHARD_COUNT: '1' };
  const game = runPlan(['--game'], { cwd, env, script: path.join(tmp, 'game-plan/tools/ci/plan.js') }).log;
  assert.match(game, /list: PASS/);
  assert.match(game, /audio_fixture: PASS/);
  assert.doesNotMatch(game, /fx_fixture: PASS/);
  // Issue 4408: trusted main picks the checks and the candidate runs them. Both must find a new test that has no row.
  const added = path.join(tmp, prefix, 'godot/audio/test/new_sound_check.gd');
  fs.writeFileSync(added, 'extends SceneTree\n');
  const found = runPlan(['--game'], { cwd, env, script: path.join(tmp, 'game-plan/tools/ci/plan.js') }).log;
  assert.match(found, /list: PASS \(3 test scripts: 3 headless/);
  assert.match(found, /new_sound_check: PASS/);
  assert.match(found, /audio_fixture: PASS/);
  fs.unlinkSync(added);
  const tree = 'c'.repeat(40);
  const gameArgs = { cwd, env: { ...env, GODOT_CI_TREE: tree }, script: path.join(tmp, 'game-plan/tools/ci/plan.js') };
  assert.match(runPlan(['--game'], { ...gameArgs, status: 1 }).log, /missing Godot import for the planned tree/);
  fs.mkdirSync(path.join(cwd, 'godot/.godot/imported'), { recursive: true });
  write('ci-godot-tree', 'b'.repeat(40) + '\n');
  assert.match(runPlan(['--game'], { ...gameArgs, status: 1 }).log, /missing Godot import for the planned tree/);
  write('ci-godot-tree', tree + '\n');
  assert.match(runPlan(['--game'], gameArgs).log, /audio_fixture: PASS/);
  const git = (...args) => execFileSync('git', ['-c', 'user.name=CI Fixture', '-c', 'user.email=ci@example.invalid',
    '-c', 'commit.gpgsign=false', ...args], { cwd, stdio: 'pipe' });
  git('init', '-q');
  write(prefix + 'godot/asset.png', 'fixture');
  write(prefix + 'godot/authored.png.import', 'tracked settings');
  write(prefix + 'godot/.gitignore', '.godot/\n');
  git('add', 'godot');
  git('commit', '-qm', 'project inputs');
  const sh = windows ? path.join(bin, 'bash.exe') : 'sh';
  const prepare = (args, extra = {}, status = 0) => {
    const r = spawnSync(sh, ['tools/ci/prepare_godot.sh', ...args], { cwd, encoding: 'utf8', timeout: 20000,
      env: { ...process.env, ...env, GITHUB_STEP_SUMMARY: shellPath(summary), MERGED_TREE: tree, ...extra } });
    assert.ifError(r.error);
    assert.equal(r.status, status, r.stdout + r.stderr);
    return r.stdout;
  };
  const key = prepare(['key']).trim();
  assert.match(prepare(['import', 'false']), /cache miss/);
  assert.match(prepare(['load']), /0 failed/);
  prepare(['load'], { DIRTY: '1' }, 1);
  prepare(['pack']);
  for (const file of ['.godot/imported/asset.ctex', 'asset.png.import', 'fx/test/fx_fixture.gd.uid']) {
    fs.unlinkSync(path.join(cwd, 'godot', file));
  }
  write(prefix + 'godot/authored.png.import', 'do not restore this tracked file');
  assert.match(prepare(['import', 'true'], { EXPECT_RESTORE: '1' }), /cache exact/);
  assert.ok(fs.existsSync(path.join(cwd, 'godot/fx/test/fx_fixture.gd.uid')));
  assert.ok(!fs.existsSync(path.join(cwd, 'godot/fx/test/.gdignore')));
  assert.equal(fs.readFileSync(path.join(cwd, 'godot/authored.png.import'), 'utf8'), 'do not restore this tracked file');
  git('mv', 'godot/asset.png', 'godot/renamed.png');
  git('commit', '-qm', 'asset moved without changing bytes');
  assert.notEqual(prepare(['key']).trim(), key, 'moving an import input must change its key');
  console.log('PASS import cache: cold and exact restore, generated sidecars only, path-sensitive key, and load error rejection');
  for (const mode of ['tree', 'reads']) {
    for (const dirty of ['0', '1']) {
      const result = spawnSync(windows ? path.join(bin, 'bash.exe') : 'sh', ['tools/ci/campaign_checks.sh', mode], {
        cwd, env: { ...process.env, ...env, GITHUB_STEP_SUMMARY: shellPath(summary), DIRTY: dirty }, encoding: 'utf8', timeout: 15000,
      });
      assert.ifError(result.error);
      assert.equal(result.status, Number(dirty), result.stdout + result.stderr);
      if (dirty === '1') assert.match(result.stdout, /SCRIPT ERROR: fixture with exit zero/);
    }
  }
  console.log('PASS Godot wiring: real named-check runner selected audio only, and both campaign routes rejected zero-exit SCRIPT ERROR logs');
}

function sparseNoLazyFetch() {
  // Issue 4099: prove checks.yml's trusted-main sparse checkout materializes tools/ci, facts.json, and all
  // bookkeeping modules so loading plan.js / select_checks.js performs zero promisor fetches under GIT_NO_LAZY_FETCH=1.
  const origin = path.join(tmp, 'blobless-origin');
  const clone = path.join(tmp, 'blobless-trusted');
  fs.mkdirSync(origin, { recursive: true });
  const git = (dir, ...args) => execFileSync('git', ['-C', dir, '-c', 'user.name=CI Fixture',
    '-c', 'user.email=ci@example.invalid', '-c', 'commit.gpgsign=false', ...args], { encoding: 'utf8', stdio: 'pipe' });
  git(origin, 'init', '-q');
  git(origin, 'config', 'uploadpack.allowFilter', 'true');
  for (const file of [...policyFiles, 'contrib/opus/tools/sparse_check_inputs.js']) {
    const dest = path.join(origin, file);
    fs.mkdirSync(path.dirname(dest), { recursive: true });
    fs.writeFileSync(dest, fs.readFileSync(path.join(root, file)));
  }
  fs.mkdirSync(path.join(origin, 'docs'), { recursive: true });
  fs.writeFileSync(path.join(origin, 'docs/unfetched.txt'), 'stays omitted on blobless sparse checkout\n');
  git(origin, 'add', '.');
  git(origin, 'commit', '-qm', 'seed blobless fixture');

  const sparsePatterns = [
    '/tools/ci/',
    '/tools/pc/facts.json',
    '/contrib/opus/tools/memory_lint_tests.js',
    '/contrib/opus/tools/doc_check_tests.js',
    '/contrib/opus/tools/seat_facts_tests.js',
    '/contrib/opus/tools/retired_names_lint.js',
    '/contrib/opus/tools/board_logs.js',
    '/contrib/opus/tools/sparse_check_inputs.js',
  ];
  const checksYml = prepareTexts().get('checks.yml');
  for (const pat of sparsePatterns) {
    assert.ok(checksYml.includes(pat), 'checks.yml trusted-main sparse checkout missing ' + pat);
  }
  execFileSync('git', ['clone', '-q', '--filter=blob:none', '--no-checkout', pathToFileURL(origin).href, clone], { stdio: 'pipe' });
  git(clone, 'sparse-checkout', 'set', '--no-cone', ...sparsePatterns);
  git(clone, 'checkout', '-q', 'HEAD');
  assert.ok(!fs.existsSync(path.join(clone, 'docs/unfetched.txt')), 'omitted file stays off disk');
  // Sever origin so any promisor fetch is impossible even beyond GIT_NO_LAZY_FETCH=1.
  git(clone, 'remote', 'set-url', 'origin', pathToFileURL(path.join(tmp, 'missing-remote')).href);
  const res = runPlan(['--auto-pr', 'neon/issue-4099'], {
    cwd: clone,
    script: path.join(clone, 'tools/ci/plan.js'),
    env: { GIT_NO_LAZY_FETCH: '1' },
  });
  assert.equal(res.values.open_pr, 'true');
  const sel = spawnSync(process.execPath, [path.join(clone, 'tools/ci/select_checks.js'), '--self-test'], {
    cwd: clone, encoding: 'utf8', timeout: 30000, windowsHide: true,
    env: { ...process.env, GIT_NO_LAZY_FETCH: '1' },
  });
  assert.ifError(sel.error);
  assert.equal(sel.status, 0, sel.stdout + sel.stderr);
  console.log('PASS sparse blobless trusted-main: zero promisor fetches under GIT_NO_LAZY_FETCH=1');
}

(async () => {
  try {
    samples();
    areaUnions();
    toolPlans();
    standingCoverage();
    a16Inputs();
    replayA16();
    await realGit();
    godotWiring();
    sparseNoLazyFetch();
  } finally {
    // Windows can hold a file for a moment. An error here would hide the one that ended the tests.
    fs.rmSync(tmp, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
  }
})().catch(error => { console.error(error); process.exitCode = 1; });
