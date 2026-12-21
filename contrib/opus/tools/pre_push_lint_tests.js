'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync, spawnSync } = require('node:child_process');
const { scan, checkCommits } = require('../../../tools/ci/pre_push_lint');
const root = path.resolve(__dirname, '../../..');
const gate = 'tools/ci/pre_push_lint.js';
const gd = 'godot/ship.gd', test = 'godot/fx/test/new.gd', glsl = 'godot/ship.gdshader';
const manifest = 'godot/render/test/shader_bank_manifest.txt';

function expect(file, text, rules = [], added) {
  const got = [];
  scan(file, text, new Set(added || text.split('\n').map((_, i) => i + 1)),
    (rule, line, message, severity) => {
      assert(line && message);
      if (rule === 'L1-SHADER-NORM') assert.equal(severity, 'warning');
      got.push(rule);
    });
  assert.deepEqual(got, rules, text);
}
const meta = ['L1-META'], eager = ['L1-EAGER-GET'], norm = ['L1-SHADER-NORM'];
expect(gd, 's.get_meta("k")', meta);
expect(gd, 'if s.has_meta("other"):\n  s.get_meta("k")', meta);
expect(gd, 'if ships.has_meta("k"):\n  s.get_meta("k")', meta);
expect(gd, 'if n.has_meta("k"):\n  pass\ns.get_meta("k")', meta);
expect(gd, 'if not s.has_meta("k"):\n  s.get_meta("k")', meta);
expect(gd, 'if not s.has_meta("a") and s.has_meta("k"):\n  if ok:\n    s.get_meta("k")', [], [3]);
expect(gd, 'if not s.has_meta("k"):\n  return\nx = s.get_meta("k")');
expect(gd, 'var x = int(s.get_meta("k")) if s.has_meta("k") else 0');
expect(gd, 's.has_meta("k") and s.get_meta("k")');
expect(gd, 's.get_meta("k",\n  f(1, 2)) # s.get_meta("bad")');
expect(gd, 's.get_meta("old")\nvar x = "d.get(k, a[i])"', [], [2]);
expect(gd, 'd.get(f(a, b),\n  other[k])', eager, [2]);
expect(gd, 'd.get("x", a[i])', eager);
expect(gd, 'd.get(k, [])\nd.get(k, {})\nd.get(k, [a,b])\nd.get(k, f(1,2))');
for (const fn of ['_process', '_physics_process', '_update_smoke', 'step', '_board_marks', '_impact_at', '_mod']) {
  for (const name of ['get', 'get_or_add']) for (const value of ['{}','[]'])
    expect(gd, 'static func ' + fn + '():\n  d.' + name + '(k, ' + value + ')', eager, [2]);
  expect(gd, 'func ' + fn + '():\n  load("res://art")', fn === '_mod' ? [] : ['L1-HOT-LOAD']);
}
for (const fn of ['_ready', 'setup_fx', 'warmup_shaders', 'clear_static'])
  expect(gd, 'func step():\n  pass\nfunc ' + fn + '():\n  load("res://art")');
expect(test, 'func _process():\n  load("res://test")');
expect(gd, 'func step():\n  preload("res://a") # load("res://b")\n  d.get(k, null)');
expect(glsl, 'normalize(v);', norm);
expect(glsl, 'normalize(\n  v\n);', norm, [2]);
expect(glsl, 'normalize(vec3(0.0));', norm);
expect(glsl, 'normalize(vec3(-1.0,0.,0.)); snorm(v); // normalize(v)');
expect(glsl, 'if (length(v) > 0.0) {\n return normalize(v);\n}', [], [2]);
expect('godot/fx/fx_shaders.gd', 'const S := """\nnormalize(v);\n"""', norm);
expect(glsl, 'pow(a-b, 2.0)', ['SHADER-POW']);
expect(gd, 'const S = """pow(a-b, 2.0)"""', ['SHADER-POW']);
expect(glsl, 'pow(max(a-b,0.), 2.0)');
expect(glsl, 'pow(a-b, 2.0)\nnormalize(d)\n// new', [], [3]);
const write = 'FileAccess.open("user://a", FileAccess.WRITE)';
expect(test, write, ['L1-TEST-USERDIR']);
expect(test, 'const P := "user://a"\nResourceSaver.save(r, P)', ['L1-TEST-USERDIR']);
expect(test, write + '\nDirAccess.remove_absolute("user://b")', ['L1-TEST-USERDIR']);
expect(test, write + '\nDirAccess.remove_absolute(ProjectSettings.globalize_path("user://a"))');
expect(test, 'if not ProjectSettings.globalize_path("user://").contains("/godot_checks/xdg/"):\n  return\n' + write);
expect(test, 'FileAccess.open("user://a", FileAccess.READ)');
expect(gd, write);
for (const invalid of ['# empty\n', 'fx:', 'bad label', 'a:b\na:b'])
  expect(manifest, invalid, ['L1-SHADER-MANIFEST']);
expect(manifest, fs.readFileSync(path.join(root, manifest), 'utf8'));
for (const msg of ['missing', 'Refs #1\nCLOSES: #2', 'Refs #1\nfixed owner/repo#2',
  'Refs #1\nresolves https://github.com/rcbailey12/voidsworn/issues/2', 'Refs #1, Refs #2']) {
  const got = [];
  checkCommits('abc\0' + msg + '\0', rule => got.push(rule));
  assert.deepEqual(got, msg === 'Refs #1, Refs #2' ? [] : ['COMMIT'], msg);
}
// Refs #4225: merge commits skip Refs #N but still fail on GitHub closing keywords.
{
  const okMerge = [];
  checkCommits("abc\0Merge branch 'main' into neon/issue-4225\0", rule => okMerge.push(rule), { requireRefs: false });
  assert.deepEqual(okMerge, [], 'merge commit without Refs #N should pass when requireRefs is false');
  const badMerge = [];
  checkCommits("abc\0Merge branch 'main' into feat\nCloses #42\0", rule => badMerge.push(rule), { requireRefs: false });
  assert.deepEqual(badMerge, ['COMMIT'], 'merge commit with closing keyword must still fail');
}

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'vs gate '));
const opts = { cwd: tmp, windowsHide: true, encoding: 'utf8' };
const git = (...args) => execFileSync('git', args, opts).trim();
function put(file, text) {
  const out = path.join(tmp, file);
  fs.mkdirSync(path.dirname(out), { recursive: true });
  fs.writeFileSync(out, text);
}
function run(args, expected, body = '') {
  const result = spawnSync(process.execPath, [gate, '--base', 'base', '--json', ...args],
    { ...opts, env: { ...process.env, PR_BODY: body } });
  const { findings, ok } = JSON.parse(result.stdout);
  assert.deepEqual(findings.map(f => f.rule).sort(), expected.sort(), result.stdout);
  assert.equal(result.status, ok ? 0 : 1);
}
try {
  // A small real Git repo exercises all CLI adapters with their production logic.
  git('init', '-q');
  git('config', 'user.name', 'Fixture');
  git('config', 'user.email', 'fixture@example.invalid');
  git('config', 'core.autocrlf', 'false');
  for (const file of [gate, 'tools/ci/big_files.js', 'tools/ci/big_files_allowlist.json', 'tools/ci/pr_checks.js',
    ...['main_commit_lint.js','wired_check.js','check_em_dashes.js','authored_fx_lint.js','authored_fx_allow.json',
      'ci_diff_base.js','gpu_statics_tests.js','shader_pow_2092.js'].map(f => 'contrib/opus/tools/' + f)])
    put(file, fs.readFileSync(path.join(root, file)));
  put('godot/render/static_caches.gd', 'const SCRIPTS := []');
  put('godot/main/main.gd', 'func quit_clean():\n  StaticCaches.clear_all()');
  put('godot/scenes/battle/battle.gd', 'func _quit():\n  StaticCaches.clear_all()\nfunc _exit_tree():\n  clear_look_cache()');
  put('godot/audio/clips/index.json', '{"test":["absent.ogg"]}');
  put('godot/old.gd', 'func sample():\n  get_meta("legacy")\n');
  put(gd, 'func step():\n  get_meta("legacy")\n');
  git('add', '.');
  git('commit', '-qm', 'Fixture');
  git('tag', 'base');
  git('mv', 'godot/old.gd', 'godot/renamed.gd');
  put(gd, 'func step():\n  get_meta("legacy")\n  d.get(k, {})\n');
  put(test, write);
  put(glsl, 'pow(a-b, 2.0);');
  put('godot/fx/bad.gd', 'static var tex: Texture2D\nfunc make():\n  var q = QuadMesh.new()');
  put('godot/rules/test/saved/results.json', '{}');
  put('bad.md', String.fromCodePoint(0x2014));
  const stray = process.platform === 'win32' ? 'stray file.bin' : 'stray\nfile.bin';
  put(stray, Buffer.alloc(2097153));
  git('add', '.');
  put('bad.md', 'clean');
  put(stray, 'clean');
  run(['--staged'], ['EM-DASH','WIRED','GPU-STATICS','AUTHORED-FX','SAVED-RESULTS','BIG-FILE',
    'L1-EAGER-GET','L1-TEST-USERDIR','SHADER-POW']);
  put('godot/tools/ci/godot_checks.txt', 'headless|fx/test/new.gd|-|-|fixture\n');
  put(gd, 'func step():\n  get_meta("legacy")\n  pass\n');
  put(test, '# clean');
  put('godot/fx/bad.gd', 'var tex: Texture2D');
  put(glsl, 'normalize(v);');
  run(['--include-worktree'], ['L1-SHADER-NORM'], 'Rules change: fixture');
  git('add', '.');
  git('commit', '-qm', 'Fixture (Refs #1)');
  put(test, write);
  run([], ['SAVED-RESULTS', 'L1-SHADER-NORM'], 'Rules change: ');
  run(['--include-worktree'], ['SAVED-RESULTS','L1-SHADER-NORM','L1-TEST-USERDIR']);
  run(['--bad'], ['GATE']);

  // Refs #4225: GitHub "Update branch" merge commits without Refs #N pass, while merge commits
  // containing GitHub closing keywords still fail COMMIT.
  put(test, '# clean');
  const branch = git('rev-parse', '--abbrev-ref', 'HEAD');
  git('checkout', '-qb', 'upstream', 'base');
  put('upstream_note.txt', 'upstream change\n');
  git('add', 'upstream_note.txt');
  git('commit', '-qm', 'Upstream commit (Refs #2)');
  git('checkout', '-q', branch);
  git('merge', '--no-ff', '-qm', "Merge branch 'main' into feat", 'upstream');
  run([], ['L1-SHADER-NORM'], 'Rules change: fixture');
  git('checkout', '-q', 'upstream');
  put('upstream_note2.txt', 'upstream change 2\n');
  git('add', 'upstream_note2.txt');
  git('commit', '-qm', 'Upstream commit 2 (Refs #3)');
  git('checkout', '-q', branch);
  git('merge', '--no-ff', '-qm', "Merge branch 'main' into feat\nCloses #99", 'upstream');
  run([], ['COMMIT', 'L1-SHADER-NORM'], 'Rules change: fixture');
} finally {
  fs.rmSync(tmp, { recursive: true, force: true, maxRetries: 3 });
  assert(!fs.existsSync(tmp));
}

const start = Date.now();
const self = execFileSync(process.execPath, [gate, '--base', 'HEAD', '--json'], { ...opts, cwd: root });
const elapsed = Date.now() - start;
assert.deepEqual(JSON.parse(self).findings, []);
// Issue 4256: a busy hosted Linux runner (Standing shard 3/4) can take far longer than this PC; the local bound stays.
const cleanHeadLimit = process.env.CI ? 30000 : 5000;
assert(elapsed < cleanHeadLimit, 'Clean HEAD took ' + elapsed + ' ms (limit ' + cleanHeadLimit + ' ms)');
console.log('PASS pre_push_lint_tests: rules, CLI snapshots and clean HEAD (' + elapsed + ' ms)');
