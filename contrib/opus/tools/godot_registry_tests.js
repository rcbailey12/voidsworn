'use strict';
// Issue 4408 (R595): tools/ci/godot_registry.js is the one reader of the Godot check list. These checks run its CLI and the
// real run_checks.sh on throwaway projects with a fake Godot, then read the live list.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { headlessRows } = require('../../../tools/ci/select_checks');
const { shardNames } = require('./check_times');

const root = path.resolve(__dirname, '../../..');
const REGISTRY = 'tools/ci/godot_registry.js';
const windows = process.platform === 'win32';
const sh = windows ? path.join(process.env.ProgramFiles, 'Git', 'bin', 'bash.exe') : 'sh';
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'godot-registry-4408-'));
const env = { ...process.env };
for (const key of Object.keys(env)) if (/^GODOT/.test(key)) delete env[key];
let made = 0;

// A project with these rows, test scripts and recorded times.
function project(rows, scripts, times) {
  const dir = path.join(tmp, 'p' + ++made);
  const put = (file, text) => {
    fs.mkdirSync(path.dirname(path.join(dir, file)), { recursive: true });
    fs.writeFileSync(path.join(dir, file), text);
  };
  put('godot/tools/ci/godot_checks.txt', '# header\n' + rows.map(row => row + '\n').join(''));
  if (times) put('godot/tools/ci/godot_check_times.txt', '# header\n' + times.map(line => line + '\n').join(''));
  for (const script of scripts) put('godot/' + script, 'extends SceneTree\n');
  return dir;
}
function cli(cwd, args = ['--list', 'godot'], extra = {}) {
  const r = spawnSync(process.execPath, [path.join(root, REGISTRY), ...args], { cwd, env: { ...env, ...extra }, encoding: 'utf8',
    windowsHide: true, timeout: 20000 });
  assert.ifError(r.error);
  return r;
}
function refused(rows, scripts, times, ...wanted) {
  const r = cli(project(rows, scripts, times));
  assert.equal(r.status, 1, r.stdout + r.stderr);
  for (const want of wanted) assert.match(r.stderr, want);
  assert.equal(r.stderr.match(/^  list: FAIL, /gm).length, 1, 'one planted fault gives one problem:\n' + r.stderr);
  return r.stdout.split('\n').filter(Boolean);
}
const row = script => `headless|${script}|-|-|why`;
const auto = script => `headless|${script}|-|-|found by name (R595)`;

function discovery() {
  const explicit = ['headless|fx/test/slow_check.gd|userdir|--fast|needs a profile', 'gpu|fx/test/window_check.gd|-|{out}|needs a window',
    'retired|fx/test/old_test.gd|-|-|replaced', row('ui/test/hud_probe.gd'), 'headless|fx/test/seam_check.gd|step:A16|-|own step'];
  const files = ['fx/test/slow_check.gd', 'fx/test/window_check.gd', 'fx/test/old_test.gd', 'ui/test/hud_probe.gd', 'fx/test/seam_check.gd',
    'ui/battle/test/new_check.gd', 'fx/test/deep/folder/other_test.gd', 'test/top_check.gd'];
  // None of these is a test script of the project.
  const ignored = ['.godot/test/cache_check.gd', 'gen/test/built_check.gd', 'fx/not_a_test_folder_check.gd', 'fx/test/notes.txt',
    'fx/test/new_check.gd.uid', 'fx/latest/near_check.gd'];
  const dir = project(explicit, [...files, ...ignored], ['slow_check 9', 'old_test 3', 'new_check 4']);
  const r = cli(dir);
  assert.equal(r.status, 0, r.stderr);
  assert.equal(r.stderr, '');
  assert.deepEqual(r.stdout.split('\n').filter(Boolean), [...explicit, auto('fx/test/deep/folder/other_test.gd'), auto('test/top_check.gd'),
    auto('ui/battle/test/new_check.gd')], 'explicit rows win and come first, then the found checks in path order');
  assert.deepEqual([...shardNames(r.stdout)].sort(), ['hud_probe', 'new_check', 'other_test', 'slow_check', 'top_check'],
    'the times refresh measures the found checks too');
  // A list checked out with Windows line endings reads the same.
  const list = path.join(dir, 'godot/tools/ci/godot_checks.txt');
  fs.writeFileSync(list, fs.readFileSync(list, 'utf8').replace(/\n/g, '\r\n'));
  assert.equal(cli(dir).stdout, r.stdout);
  console.log('PASS discovery: a plain *_check.gd or *_test.gd needs no row, and a row still decides setup, arguments, gpu and retired');
}

function refusals() {
  const ok = 'fx/test/good_check.gd';
  for (const odd of ['fx/test/shield_probe.gd', 'fx/test/helper.gd', 'fx/test/good_checks.gd', 'fx/test/with space_check.gd']) {
    const rows = refused([], [ok, odd], null, /test scripts not in godot_checks\.txt/, new RegExp('^    ' + odd.replace('.', '\\.') + '$', 'm'));
    assert.deepEqual(rows, [auto(ok)], 'an odd name is refused, never guessed at');
  }
  refused([row('fx/test/gone_check.gd')], [ok], null, /listed but missing/, /^    fx\/test\/gone_check\.gd$/m);
  refused([row(ok), row(ok).replace('why', 'again')], [ok], null, /listed twice/, /^    fx\/test\/good_check\.gd$/m);
  refused([], ['fx/test/same_check.gd', 'ui/test/same_check.gd'], null, /headless checks that share a file name/, /^    same_check$/m);
  for (const bad of [`headless|${ok}|-|-`, `headless|${ok}|-|-|why|more`, `later|${ok}|-|-|why`, `headless|${ok}||-|why`,
    `removed|fx/test/gone_check.gd|-|-|-`, 'removed', 'headless']) {
    refused([bad], [ok], null, /lines that are not class\|script\|setup\|args\|reason/);
  }
  refused([], [ok], ['good_check 4', 'good_check 5'], /names a check twice/);
  refused([], [ok], ['good_check four'], /lines that are not "name N"/);
  for (const args of [[], ['--list'], ['--list', 'nowhere'], ['--list', 'godot', 'extra'], ['--check', 'godot']]) {
    const r = cli(project([], [ok]), args);
    assert.equal(r.status, 2, args.join(' '));
    assert.equal(r.stdout, '', 'no list, so nothing that could pass for one');
  }
  console.log('PASS refusals: odd names, missing files, duplicates, malformed rows and times lines, and no list at all');
}

function deletions() {
  const ok = 'fx/test/good_check.gd', gone = 'removed|fx/test/gone_check.gd|-|-|merged into good_check';
  const times = ['good_check 4', 'gone_check 7'];
  refused([], [ok], times, /godot_check_times\.txt names a check that no longer exists/, /^    gone_check$/m);
  const explained = cli(project([gone], [ok], times));
  assert.equal(explained.status, 0, explained.stderr);
  assert.equal(explained.stdout, auto(ok) + '\n', 'a removed row explains the deletion and is never run');
  assert.equal(cli(project([gone], [ok], times.slice(0, 1))).status, 0, 'the row may outlive the next times refresh');
  refused([gone], [ok, 'fx/test/gone_check.gd'], times, /marked removed but still there/);
  assert.equal(cli(project([], ['ui/test/gone_check.gd', ok], times)).status, 0, 'a moved check keeps its name and its time');
  // Astra on PR 4411: only a real test script path may excuse a deletion. Each bad row is reported and excuses nothing.
  for (const script of ['gone_check', 'gone_check.gd', '../gone_check.gd', '../fx/test/gone_check.gd', 'fx/test/../gone_check.gd',
    'fx/test/../../fx/test/gone_check.gd', './fx/test/gone_check.gd', 'fx//test/gone_check.gd', '/fx/test/gone_check.gd', 'C:/fx/test/gone_check.gd',
    'fx\\test\\gone_check.gd', ' fx/test/gone_check.gd', 'fx/gone_check.gd', 'fx/test/gone_check', 'fx/test/gone_check.gd.uid']) {
    const r = cli(project([`removed|${script}|-|-|replaced`], [ok], times));
    assert.equal(r.status, 1, script + '\n' + r.stderr);
    assert.ok(r.stderr.includes(`    removed|${script}|-|-|replaced\n`), r.stderr);
    assert.match(r.stderr, /names a check that no longer exists[^\n]*:\n    gone_check\n/, script + ' must not excuse the deletion');
    assert.equal(r.stdout, auto(ok) + '\n', 'a malformed removed row is never run');
  }
  const bare = cli(project(['removed'], [ok], times));
  assert.equal(bare.status, 1, 'a bare removed line is a malformed row, not a crash:\n' + bare.stderr);
  assert.match(bare.stderr, /lines that are not class[^\n]*:\n    removed\n/);
  assert.equal(bare.stdout, auto(ok) + '\n');
  assert.equal(cli(project(['removed|test/gone_check.gd|-|-|replaced'], [ok], times)).status, 0, 'a test folder at the top is a real path');
  const other = path.join(tmp, 'other_times.txt');
  fs.writeFileSync(other, 'gone_check 7\n');
  assert.equal(cli(project([], [ok]), undefined, { GODOT_CHECKS_TIMES: other }).status, 1, 'GODOT_CHECKS_TIMES is checked like the default file');
  // A relative path starts at the godot folder, wherever the command runs.
  const moved = project([], [ok]);
  fs.writeFileSync(path.join(moved, 'godot/tools/ci/other_times.txt'), 'gone_check 7\n');
  for (const [cwd, dir] of [[moved, 'godot'], [path.join(moved, 'godot'), '.']]) {
    const r = cli(cwd, ['--list', dir], { GODOT_CHECKS_TIMES: 'tools/ci/other_times.txt' });
    assert.equal(r.status, 1, 'a relative GODOT_CHECKS_TIMES skipped the deletion guard from ' + dir);
    assert.match(r.stderr, /^    gone_check$/m);
  }
  console.log('PASS deletion guard: a timed check cannot vanish without a removed row');
}

// The real runner on a project with a fake Godot that fails any script not named good.
function runner() {
  const run = (dir, args = [], extra = {}) => {
    for (const file of ['godot/tools/ci/run_checks.sh', 'godot/tools/ci/check_scratch.js', REGISTRY]) {
      fs.mkdirSync(path.dirname(path.join(dir, file)), { recursive: true });
      if (!fs.existsSync(path.join(dir, file))) fs.copyFileSync(path.join(root, file), path.join(dir, file));
    }
    const fake = path.join(dir, 'fake godot');
    fs.writeFileSync(fake, '#!/bin/sh\ncase "$*" in *good*) exit 0 ;; esac\nexit 1\n', { mode: 0o755 });
    const slash = p => p.replace(/\\/g, '/');
    const r = spawnSync(sh, [slash(path.join(dir, 'godot/tools/ci/run_checks.sh')), ...args], { cwd: dir, encoding: 'utf8',
      windowsHide: true, timeout: 60000, env: { ...env, GODOT: slash(fake), RUNNER_TEMP: tmp, GITHUB_REF: '', ...extra } });
    assert.ifError(r.error);
    return { status: r.status, out: r.stdout + r.stderr };
  };
  const good = ['fx/test/good_check.gd', 'ui/test/good_look_test.gd'];
  const passed = run(project([row(good[0])], good, ['good_check 4']));
  assert.equal(passed.status, 0, passed.out);
  assert.match(passed.out, /^  list: PASS \(2 test scripts: 2 headless, 0 gpu, 0 retired\)$/m);
  assert.match(passed.out, /^  good_look_test: PASS/m, 'the check without a row ran');
  const one = run(project([], good), ['good_look_test']);
  assert.equal(one.status, 0, one.out);
  assert.match(one.out, /^Ran 1 headless/m, 'a found check can be named on its own');
  const broken = run(project([row(good[0])], good, ['good_check 4', 'gone_check 7']));
  assert.equal(broken.status, 1, broken.out);
  assert.match(broken.out, /^  list: FAIL, godot_check_times\.txt names a check that no longer exists[^\n]*:\n    gone_check$/m);
  assert.match(broken.out, /^  good_check: PASS/m, 'a list problem still lets the checks report');
  assert.match(broken.out, /^FAIL: 1 Godot check\(s\) failed\.$/m);
  // Astra on PR 4411: the list proof and the shard plan must read the same times file when its path is relative.
  for (const [lines, want] of [[['good_check 23', 'gone_check 7'], /names a check that no longer exists[^\n]*:\n    gone_check$/m],
    [['good_check 23', 'good_check 23'], /names a check twice[^\n]*:\n    good_check$/m]]) {
    const dir = project([row(good[0])], [good[0]], ['good_check 4']);
    fs.writeFileSync(path.join(dir, 'godot/tools/ci/other_times.txt'), lines.join('\n') + '\n');
    const r = run(dir, [], { GODOT_CHECKS_TIMES: 'tools/ci/other_times.txt' });
    assert.match(r.out, /1 checks, about 23 s by the recorded times/, 'the plan read the relative file');
    assert.equal(r.status, 1, r.out);
    assert.match(r.out, want);
  }
  const odd = run(project([], [...good, 'fx/test/probe.gd']), [], { SHARD: '2/2' });
  assert.equal(odd.status, 0, 'only shard 1 reports the list, as before:\n' + odd.out);
  for (const stub of ['process.exit(0);', 'throw new Error("fixture crash");']) {
    const dir = project([row(good[0])], good);
    fs.mkdirSync(path.join(dir, 'tools/ci'), { recursive: true });
    fs.writeFileSync(path.join(dir, REGISTRY), stub);
    const none = run(dir);
    assert.equal(none.status, 1, none.out);
    assert.match(none.out, /^FAIL: could not make the Godot check list/m);
    assert.doesNotMatch(none.out, /^PASS|: PASS/m);
  }
  console.log('PASS runner: run_checks.sh runs found checks, fails on a broken list and never passes without one');
}

function live() {
  const r = cli(root);
  assert.equal(r.status, 0, 'the live list has problems:\n' + r.stderr);
  const names = [...headlessRows(r.stdout, true)].map(check => check.name);
  assert.ok(names.length > 400, 'the live list lost its checks');
  // R595 moved no row. Readers outside the registry (approved_effects_check.gd among them) still search the file itself.
  const rows = fs.readFileSync(path.join(root, 'godot/tools/ci/godot_checks.txt'), 'utf8').split(/\r?\n/)
    .filter(line => line && !line.startsWith('#') && !line.startsWith('removed|'));
  assert.deepEqual(r.stdout.split('\n').slice(0, rows.length), rows);
  const covered = JSON.parse(fs.readFileSync(path.join(root, 'godot/fx/test/approved_effects.json'), 'utf8')).covered || [];
  for (const { check } of covered) assert.ok(rows.some(line => line.startsWith(`headless|${check}|`)), check + ' needs its own row');
  console.log(`PASS live list: ${names.length} headless checks, ${rows.length} rows`);
}

try {
  discovery();
  refusals();
  deletions();
  runner();
  live();
  console.log('PASS godot_registry_tests');
} finally {
  fs.rmSync(tmp, { recursive: true, force: true });
}
