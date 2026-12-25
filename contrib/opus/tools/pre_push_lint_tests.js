'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync, spawnSync } = require('node:child_process');
const { scan, checkCommits, bodyProblems } = require('../../../tools/ci/pre_push_lint');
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

// Issue 4361: the PR body faults that cost review rounds.
const marker = '<!-- kept on refresh: notes and evidence below -->';
{
  const at = body => bodyProblems(body).map(p => p.line);
  for (const good of [marker, marker + '\nRefs #4361, Refs #4255\n\nfixed the bug in 3 files, closes a gap - done', marker + '\r\nRefs #1\r\n',
    marker + '\nThis fix: see #12 later', marker + '\nprefixes #3']) assert.deepEqual(at(good), [], good);
  for (const bad of ['', 'Refs #1', '\n' + marker, ' ' + marker, marker + ' ', '\ufeff' + marker, 'Text\n' + marker]) assert.deepEqual(at(bad), [1], JSON.stringify(bad));
  for (const mark of ['\u2013', '\u2014', '&mdash;', '&ndash;', '&#8212;', '&#x2013;']) assert.deepEqual(at(marker + '\nok\na ' + mark + ' b'), [3], mark);
  for (const close of ['Closes #1', 'fixes: #2', 'RESOLVED owner/repo#3', 'fix https://github.com/a/b/issues/4', 'closed GH-5',
    '**Fixes** #6', 'Resolves [#7](x)', 'closes\n#8', 'Fix:#9']) assert.deepEqual(at(marker + '\n' + close), [2], close);
  assert.deepEqual(at('x \u2014 y\nCloses #1'), [1, 1, 2]);
}

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'vs gate '));
const opts = { cwd: tmp, windowsHide: true, encoding: 'utf8' };
const git = (...args) => execFileSync('git', args, opts).trim();
function put(file, text) {
  const out = path.join(tmp, file);
  fs.mkdirSync(path.dirname(out), { recursive: true });
  fs.writeFileSync(out, text);
}
function run(args, expected, body = '', env = {}) {
  const result = spawnSync(process.execPath, [gate, '--base', 'base', '--json', ...args],
    { ...opts, env: { ...process.env, PR_BODY: body, ...env } });
  const { findings, ok } = JSON.parse(result.stdout);
  assert.deepEqual(findings.map(f => f.rule).sort(), expected.sort(), result.stdout);
  assert.equal(result.status, ok ? 0 : 1);
  return findings;
}
try {
  // A small real Git repo exercises all CLI adapters with their production logic.
  git('init', '-q');
  git('config', 'user.name', 'Fixture');
  git('config', 'user.email', 'fixture@example.invalid');
  git('config', 'core.autocrlf', 'false');
  for (const file of [gate, 'tools/ci/big_files.js', 'tools/ci/big_files_allowlist.json', 'tools/ci/pr_checks.js',
    'tools/ci/ui_voice_lint.js', 'tools/ci/ui_voice_lint_baseline.json',
    ...['main_commit_lint.js','wired_check.js','check_em_dashes.js','authored_fx_lint.js','authored_fx_allow.json',
      'ci_diff_base.js','gpu_statics_tests.js','shader_pow_2092.js','picture_provenance_selftest.py','find_python.js',
      'gdscript_scan.js','skills_mirror_tests.js','sync_skills.js'].map(f => 'contrib/opus/tools/' + f), 'tools/picture_provenance.py'])
    put(file, fs.readFileSync(path.join(root, file)));
  // The real source-text rule, without the reviewed list of scripts this small repo does not have.
  const sourceText = 'contrib/opus/tools/source_text_4084_tests.js';
  const emptied = fs.readFileSync(path.join(root, sourceText), 'utf8').replace(/const BASELINE = \{[\s\S]*?\n\};/, 'const BASELINE = {};');
  assert.ok(emptied.includes('const BASELINE = {};'));
  put(sourceText, emptied);
  const skill = dir => dir + '/skills/demo/SKILL.md';
  for (const dir of ['.agents', '.claude']) put(skill(dir), '---\nname: demo\ndescription: Demo\n---\n');
  put('godot/fx/shared.gdshader', 'shader_type spatial;\nuniform sampler2D atlas : source_color;\nvoid fragment() { ALBEDO = texture(atlas, UV).rgb; }\n');
  const bound = `const CARD := preload("res://fx/shared.gdshader")
func make():
\tvar m := ShaderMaterial.new()
\tm.shader = CARD
\tm.set_shader_parameter("atlas", preload("res://fx/atlases/layer_pilots/sunward/color.png"))
\treturn m
`;
  put('godot/fx/caller.gd', bound);
  put('godot/tools/picture_provenance.gd', 'extends RefCounted\n# picture_provenance.gd\n');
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

  // Issue 4361: faults that used to reach blind review. The commit is what counts, even when the disk holds a repair.
  git('checkout', '-qf', '-B', 'blind', 'base');
  const plant = (files, expected, detail, env) => {
    git('reset', '-q', '--hard', 'base');
    for (const [file, text] of Object.entries(files)) put(file, text);
    git('add', '.');
    git('commit', '-qm', 'Plant (Refs #1)');
    for (const file of Object.keys(files)) put(file, '');
    const findings = run([], expected, '', env);
    assert.ok(findings.some(f => f.severity === 'error' && (f.file + ' ' + f.message).includes(detail)), detail + '\n' + JSON.stringify(findings));
  };
  plant({ 'godot/ui/shot.gd': 'func snap(img):\n\timg.save_png("out.png")\n' }, ['PICTURE-STAMP'], 'shot.gd:2');
  plant({ 'tools/shot.gd': 'const P := preload("res://tools/picture_provenance.gd")\nfunc snap(img):\n\tP.save_png(img, "out.png")\n' },
    ['PICTURE-STAMP'], 'tools/shot.gd:3');
  plant({ 'godot/ui/test/scrape_check.gd': 'func _init():\n\tvar s := FileAccess.get_file_as_string("res://ship.gd")\n',
    'godot/tools/ci/godot_checks.txt': 'headless|ui/test/scrape_check.gd|-|-|fixture\n' }, ['SOURCE-TEXT'], 'scrape_check.gd');
  plant({ [skill('.agents')]: '---\nname: demo\ndescription: Edited\n---\n' }, ['SKILLS-MIRROR'], 'differs: demo/SKILL.md');
  // Neon R1 Blocker 2: a committed em dash in a godot/ui .gd must still fail UI-VOICE when the disk has been repaired.
  // V01_em_dash is a zero-rule, so the planted violation in the tree snapshot must fire even if the on-disk file is
  // clean. This proves pre_push_lint runs the voice lint against the tree snapshot, not raw disk.
  plant({ 'godot/ui/voice_fault.gd': 'var line := "A short pause \u2014 then the fleet moves."\n' },
    ['EM-DASH', 'UI-VOICE'], 'V01_em_dash em or en dash: 1 found');
  // run_all_checks.js exports VS_ROOT. It must not point the skills check at a clean copy somewhere else.
  plant({ [skill('.agents')]: '---\nname: demo\ndescription: Edited\n---\n' }, ['SKILLS-MIRROR'], 'differs: demo/SKILL.md', { VS_ROOT: root });
  // Neon R2 Blocker 3: an untracked em-dash file under godot/ui/ must NOT fail UI-VOICE or UI-VOICE-TESTS in HEAD-only
  // mode. UI-VOICE's snapshot sees only the committed tree and UI-VOICE-TESTS no longer scans raw working disk.
  // Without this, a scratch file a dev leaves on disk between commits would trip the gate.
  git('reset', '-q', '--hard', 'base');
  put('godot/ui/untracked_dash.gd', 'var line := "A short pause \u2014 then the fleet moves."\n');
  run([], []);
  fs.unlinkSync(path.join(tmp, 'godot/ui/untracked_dash.gd'));
  // Python without Pillow still finds the fault. No Python at all is a failure, not a pass.
  const noPillow = path.join(tmp, '.git/no-pillow');
  fs.mkdirSync(path.join(noPillow, 'PIL'), { recursive: true });
  fs.writeFileSync(path.join(noPillow, 'PIL/__init__.py'), 'raise ImportError("no Pillow here")\n');
  const unstamped = { 'godot/ui/shot.gd': 'func snap(img):\n\timg.save_png("out.png")\n' };
  plant(unstamped, ['PICTURE-STAMP'], 'shot.gd:2', { PYTHONPATH: noPillow });
  plant(unstamped, ['PICTURE-STAMP'], 'no working Python 3', { PYTHON: path.join(noPillow, 'none') });
  // The commit drops an exception and the disk still has it. The commit is what lands.
  const allow = 'contrib/opus/tools/authored_fx_allow.json', shape = 'godot/fx/plain.gd';
  git('reset', '-q', '--hard', 'base');
  put(shape, 'func make():\n\tvar q = QuadMesh.new()\n');
  const list = JSON.parse(fs.readFileSync(path.join(tmp, allow), 'utf8'));
  const excepted = JSON.stringify([...list, { file: shape, function: 'make', issue: 'fixture', shapes: { QuadMesh: 1 } }]);
  const commitAll = message => { git('add', '.'); git('commit', '-qm', message + ' (Refs #1)'); };
  put(allow, excepted);
  commitAll('Excepted');
  put(allow, JSON.stringify(list));
  run([], []);
  commitAll('Exception dropped');
  put(allow, excepted);
  assert.ok(run([], ['AUTHORED-FX']).some(f => f.file === shape), 'an exception only on disk excuses nothing in the commit');
  run(['--include-worktree'], []);
  git('reset', '-q', '--hard', 'base');
  // Only the caller changed. The finding belongs to the shader file nobody touched (PR 4344).
  plant({ 'godot/fx/caller.gd': bound.replace(/^\tm\.set_shader_parameter.*\n/m, '') }, ['AUTHORED-FX', 'AUTHORED-FX'], 'godot/fx/shared.gdshader');
  // R8 on PR 4364: only a picture script changes. It now draws the bake that the unchanged effect binds.
  plant({ 'godot/fx/atlases/layer_pilots/sunward/make_kit.py': "im.save(ROOT / 'color.png')\n" }, ['AUTHORED-FX', 'AUTHORED-FX'], 'godot/fx/shared.gdshader');
  git('reset', '-q', '--hard', 'base');

  const draft = path.join(tmp, 'draft.md');
  for (const [text, code] of [[marker + '\nRefs #1\n', 0], ['Refs #1\n', 1]]) {
    fs.writeFileSync(draft, text);
    const r = spawnSync(process.execPath, [gate, '--check-pr-body', draft, '--json'], opts);
    assert.equal(r.status, code, r.stdout);
    assert.deepEqual(JSON.parse(r.stdout).findings.map(f => f.rule), code ? ['PR-BODY'] : []);
  }
  assert.equal(spawnSync(process.execPath, [gate, '--check-pr-body', path.join(tmp, 'none.md')], opts).status, 1);
} finally {
  fs.rmSync(tmp, { recursive: true, force: true, maxRetries: 3 });
  assert(!fs.existsSync(tmp));
}

const start = Date.now();
const self = execFileSync(process.execPath, [gate, '--base', 'HEAD', '--json'], { ...opts, cwd: root });
const elapsed = Date.now() - start;
assert.deepEqual(JSON.parse(self).findings, []);
// Hosted runners take 13 to 19.2 s on this call, so CI gets a wider budget (Refs #4271).
const budget = process.env.CI ? 60000 : 5000;
assert(elapsed < budget, 'Clean HEAD took ' + elapsed + ' ms (limit ' + budget + ' ms)');
console.log('PASS pre_push_lint_tests: rules, CLI snapshots and clean HEAD (' + elapsed + ' ms)');
