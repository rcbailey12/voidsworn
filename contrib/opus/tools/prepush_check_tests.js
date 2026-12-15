'use strict';
// Refs #4013. Only a temporary Git repository and fake child processes are run.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { changedFiles, makePlan, main, execute } = require('./prepush_check');
const { buildChecks } = require('./run_all_checks');
const { select, checksForShard } = require('../../../tools/ci/select_checks');

function verifyPlan(files, shards) {
  const plan = makePlan(files);
  const skips = new Set(select(files, true).skipRows);
  assert.deepEqual(plan.node, buildChecks().map(c => c.name).filter(name => !skips.has(name)));
  const names = shards.flatMap(shard => checksForShard(shard)).filter(name => /_(check|test)$/.test(name));
  assert.deepEqual(plan.godot.map(c => c.name).sort(), [...new Set(names)].sort());
  return plan;
}

const pc = verifyPlan(['tools/pc/jobs/publish_station.ps1'], []);
assert(pc.node.includes('publish_station_tests') && pc.node.includes('prepush_check_tests'));
const docs = verifyPlan(['docs/notes.md'], []);
assert(!docs.node.includes('publish_station_tests') && !docs.node.includes('prepush_check_tests'));
const ui = verifyPlan(['godot/ui/campaign/map_intel.gd'], [2, 3]);
assert(ui.godot.some(c => c.script === 'ui/campaign/test/ui_overflow_3005_check.gd'));
assert(!ui.godot.some(c => c.name === 'late_shader_check'));
const fx = verifyPlan(['godot/fx/fx_weapons.gd'], [1]);
assert(fx.node.includes('authored_fx_lint'));
assert(fx.godot.some(c => c.script === 'fx/test/late_shader_check.gd'));
assert(!fx.godot.some(c => c.name === 'death_seam_check')); // Dedicated workflow step.
assert.deepEqual(makePlan([...fx.files, ...docs.files, ...pc.files]).godot, fx.godot);
assert.deepEqual(makePlan(ui.files, true), { ...ui, godot: [] });
assert.deepEqual(makePlan([]), { files: [], node: [], godot: [] });
console.log('PASS PC, docs, campaign UI, FX and mixed plans match the standing inventory and named headless checks');

// A caller inside a Git hook can pass its own index or worktree to child processes.
for (const key of ['GIT_DIR', 'GIT_COMMON_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE', 'GIT_OBJECT_DIRECTORY',
  'GIT_ALTERNATE_OBJECT_DIRECTORIES']) delete process.env[key];
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'prepush-4013-'));
try {
  const git = (...args) => execFileSync('git', ['-c', 'user.name=fixture', '-c', 'user.email=test@example.invalid',
    '-c', 'commit.gpgsign=false', '-c', 'core.hooksPath=' + path.join(tmp, 'hooks'),
    '-c', 'core.autocrlf=false', ...args], { cwd: tmp, windowsHide: true });
  const put = (file, content = 'fixture') => {
    fs.mkdirSync(path.dirname(path.join(tmp, file)), { recursive: true });
    fs.writeFileSync(path.join(tmp, file), content);
  };
  git('init', '-q', '-b', 'main');
  put('docs/old.md');
  put('.gitignore', 'ignored.js\n');
  git('add', '.');
  git('commit', '-qm', 'base');
  git('branch', 'work');
  put('upstream.js');
  git('add', '.');
  git('commit', '-qm', 'main moved');
  git('switch', '-q', 'work');
  put(ui.files[0]);
  git('add', '.');
  git('commit', '-qm', 'branch');
  put(pc.files[0]);
  git('add', '.');
  fs.unlinkSync(path.join(tmp, 'docs/old.md'));
  put('docs/with spaces.md');
  put('ignored.js');
  put(ui.files[0], 'unstaged too');
  const preview = (...args) => {
    const lines = [];
    main(['--base', 'main', ...args], tmp, () => assert.fail('preview executed checks'), line => lines.push(line));
    return lines.join('\n');
  };
  assert.deepEqual(JSON.parse(preview('--committed-only', '--json')), ui);
  const all = JSON.parse(preview('--json'));
  assert.deepEqual(all.files, ['docs/old.md', 'docs/with spaces.md', ...ui.files, ...pc.files]);
  assert(all.node.includes('publish_station_tests'));
  assert.deepEqual(JSON.parse(preview('--json', '--no-godot')).godot, []);
  const dry = preview('--dry-run');
  assert.match(dry, /authored_fx_lint\b/);
  assert.match(dry, /godot\/ui\/campaign\/test\/ui_overflow_3005_check\.gd/);
  assert.deepEqual(changedFiles('HEAD', true, tmp), []);
  assert.throws(() => preview('--bogus'), /Unknown option/);
  let executed;
  main(['--base', 'main', '--committed-only'], tmp, plan => { executed = plan; }, () => {});
  assert.deepEqual(executed, ui);
} finally {
  fs.rmSync(tmp, { recursive: true, force: true });
}
console.log('PASS merge base, staged, unstaged, deleted, untracked, ignored, committed-only and both preview modes');

const onboarding = ui.godot.find(c => c.name === 'onboarding_test');
const plan = { node: ['authored_fx_lint'], godot: [onboarding] };
const ok = { status: 0, stdout: '', stderr: '' };
const locate = () => 'fake-godot';
let profile;
const calls = [];
execute(plan, (exe, args, options) => {
  calls.push(exe);
  if (exe === process.execPath) {
    assert.deepEqual(args.slice(1), ['--no-godot', '--only', 'authored_fx_lint']);
  } else {
    profile = options.env.APPDATA;
    assert.equal(options.env.XDG_DATA_HOME, profile);
    assert(fs.existsSync(profile));
    assert.deepEqual(args.slice(0, 3), ['--headless', '--path', 'godot']);
    assert.deepEqual(args.slice(-4), ['--script', 'res://' + onboarding.script, '--', profile]);
  }
  return ok;
}, locate, message => assert.match(message, /^PASS /));
assert.deepEqual(calls, [process.execPath, 'fake-godot']);
assert(!fs.existsSync(profile));
const wiring = buildChecks(undefined, { noGodot: true }).filter(c => c.args.includes('--wiring-only'));
assert.deepEqual(wiring.map(c => c.name), ['fx_death_spawn_tests', 'fx_late_shader_tests']);
assert(!buildChecks().some(c => c.args.includes('--wiring-only')));
assert.throws(() => execute(plan, () => ({ status: 1 }), locate), /Standing checks failed/);
const gameOnly = { node: [], godot: [onboarding] };
execute(gameOnly, () => ({ ...ok, stdout: 'CI_CHECK_SKIPPED: fixture missing' }), locate,
  message => assert.match(message, /^SKIP .*fixture missing/));
for (const result of [{ ...ok, stdout: 'SCRIPT ERROR: fixture' }, { ...ok, stderr: 'Parse Error: fixture' },
  { ...ok, status: 1 }, { ...ok, error: new Error('timed out') }]) {
  assert.throws(() => execute(gameOnly, () => result, locate), /onboarding_test\.gd failed/);
}
assert.throws(() => execute(gameOnly, (_, args) => {
  fs.writeFileSync(args[args.indexOf('--log-file') + 1], 'SCRIPT ERROR: log only');
  return ok;
}, locate), /SCRIPT ERROR: log only/);
execute(gameOnly, () => assert.fail('missing engine ran'), () => null, message => assert.match(message, /^SKIP /));
console.log('PASS isolated profiles, standing failures, engine failures and zero-exit errors on stdout, stderr and disk');
