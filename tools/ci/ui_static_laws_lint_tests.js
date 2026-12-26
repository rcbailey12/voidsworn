'use strict';
// Refs #4677. Exercise the same per-file checks as the CLI and the actual git index in a disposable repo.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync, execFileSync } = require('node:child_process');
const { lint, lintFile, gitEnv } = require('./ui_static_laws_lint');

const screen = 'godot/ui/new.gd';
const engine = 'godot/rules/new.gd';
const kit = 'godot/ui/theme/t3/new.gd';
const ok = (file, code) => assert.deepEqual(lintFile(file, code), [], file + ': ' + code);
function fails(file, code, reason) {
  const found = lintFile(file, code);
  assert.ok(found.some(p => p.includes(reason)), file + ': ' + code + ' expected ' + reason + ', got ' + found);
}

const project = 'godot/project.godot';
ok(project, '[display]\n; window/stretch/mode="viewport"\nwindow/size/width=640\nname="window/stretch/aspect"');
for (const key of ['window/stretch/mode', 'window/stretch/aspect', 'display/window/stretch']) {
  fails(project, '[display]\n  ' + key + ' = "expand"', 'window/stretch');
}
const notes = 'godot/ui/playtest_notes.gd';
const joy = 'if event is InputEventJoypadButton or event is InputEventJoypadMotion: pass';
ok(notes, joy);
fails(notes, joy + '\n' + joy, 'InputEventJoypad');
fails(notes, joy + '\nvar b: InputEventJoypadButton', 'InputEventJoypad');
fails('godot/ui/theme/playtest_notes.gd', joy, 'InputEventJoypad');
fails(engine, 'var e: InputEventJoypadMotion', 'InputEventJoypad');
fails(kit, 't.set_loops (2)', 'set_loops');
ok(engine, 't.set_loops()');
fails(engine, 'var t := get_tree ( ) . create_tween ( )', 'get_tree');
fails(engine, 'get_tree() \\\n .create_tween()', 'get_tree');

const lens = 'godot/ui/campaign/map3d_shaders.gd';
const uniform = 'uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;';
const shader = 'const S = """\nshader_type spatial;\n' + uniform + '\n"""';
ok(lens, shader);
fails(lens, shader + '\n' + shader, 'hint_screen_texture');
fails(lens, shader.replace('screen_tex :', 'new_tex :'), 'hint_screen_texture');
fails(screen, shader, 'hint_screen_texture');
fails(screen, 'var code = "' + uniform + '"', 'hint_screen_texture');
for (const precision of ['lowp', 'mediump', 'highp']) {
  const qualified = uniform.replace('sampler2D', precision + ' sampler2D');
  fails(screen, 'var code = "' + qualified + '"', 'hint_screen_texture');
}
fails(screen, 'hint_screen_texture', 'hint_screen_texture');
ok(screen, shader.replace(uniform, '// ' + uniform));
ok(screen, 'var note = "A uniform with hint_screen_texture"');
ok('godot/ui/p.gdshader', '/* ' + uniform + ' */');
fails('godot/ui/p.gdshaderinc', uniform, 'hint_screen_texture');
ok(engine, shader);
fails('godot/test/old.vsm', '', '.vsm');

for (const name of ['KinematicBody', 'KinematicBody2D', 'Spatial', 'PoolByteArray', 'PoolStringArray', 'PoolIntArray',
  'PoolRealArray', 'PoolVector2Array', 'PoolVector3Array', 'PoolColorArray', 's.instance ()', 'rand_range (0,1)',
  'emit_signal(name)', 'connect("pressed", cb)', "connect( 'tick', cb)", 'n.connect(\n &"tick", cb)']) {
  fails(engine, name, 'Godot 3');
  ok(screen, '# ' + name + '\nvar doc = """' + name + '"""');
}
ok(engine, 'PackedByteArray()\ns.instantiate()\nrandf_range(0, 1)\npressed.emit()\npressed.connect(cb)\nn.disconnect("tick", cb)');
for (const [file, use] of Object.entries({
  'godot/main/player_path.gd': 'n.emit_signal("pressed")',
  'godot/bench/load_1434.gd': 'battle.connect("cover_dropped", cb)',
  'godot/world/world_living.gd': 'presenter.connect("storm_drained", cb)',
  'godot/ui/theme/orders_kit.gd': 'b.connect("pressed", cb)',
})) {
  ok(file, use);
  fails(file, use + '\n' + use, 'Godot 3');
  fails(file, use.replace(/"\w+"/, '"changed"'), 'Godot 3');
  fails(engine, use, 'Godot 3');
  fails(file, 'Spatial', 'Godot 3');
}

const saved = 'var tw := target.create_tween()';
for (const file of ['godot/main/title.gd', 'godot/ui/campaign/campaign_ui.gd', 'godot/ui/campaign/map3d.gd',
  'godot/ui/campaign/flagship_podium.gd', 'godot/ui/theme/another.gd', kit]) {
  ok(file, saved);
  ok(file, 'return create_tween()');
  ok(file, '_t = self.button.create_tween().set_parallel()');
  ok(file, 'var tween = get_node("Content").create_tween()');
  ok(file, 'return $Panel/Row.create_tween()');
  ok(file, '_t = controls[0].create_tween()');
  ok(file, 'node.create_tween().tween_interval(seconds()).tween_callback(node.queue_free)');
  fails(file, 'create_tween().tween_property(lens, "dof_blur_amount", amount, duration)', 'unstored');
  fails(file, 'var a = 1; node.create_tween()', 'unstored');
  fails(file, 'node.create_tween().tween_callback(node.hide)\ntw.tween_callback(node.queue_free)', 'unstored');
  fails(file, 'if t == create_tween(): pass', 'unstored');
  fails(file, 'node.create_tween().tween_interval(1) # .tween_callback(node.queue_free)', 'unstored');
}
for (const file of [screen, 'godot/ui/theme_copy/a.gd', 'godot/ui/other/map3d.gd', 'godot/main/a.gd', 'godot/scenes/b.gd']) {
  fails(file, saved, 'new screen');
}
const faults = 'InputEventJoypadButton set_loops() get_tree().create_tween() hint_screen_texture Spatial';
ok(screen, '# ' + faults + '\nvar s = "' + faults + '"');
ok('godot/ui/test/a.gd', faults + '\n' + shader);
ok('godot/ui/test/a.gdshader', uniform);
assert.match(lintFile(screen, '# header\r\n\r\nset_loops()')[0], /:3:/);

const root = fs.mkdtempSync(path.join(os.tmpdir(), 'ui-laws-'));
try {
  const git = (...args) => execFileSync('git', args, { cwd: root, windowsHide: true, env: gitEnv() });
  git('init', '-q');
  fs.mkdirSync(path.join(root, 'godot/ui'), { recursive: true });
  fs.writeFileSync(path.join(root, project), '[display]\n');
  fs.writeFileSync(path.join(root, '.gitignore'), '*.uid\n');
  const pinned = 'godot/bench/where_ryan_plays.gd.uid';
  const duplicate = 'godot/ui/where_ryan_plays.gd.uid';
  fs.mkdirSync(path.join(root, 'godot/bench'));
  fs.writeFileSync(path.join(root, pinned), '');
  fs.writeFileSync(path.join(root, duplicate), '');
  git('add', '-f', pinned);
  assert.deepEqual(lint(root), []);
  git('add', '-f', duplicate);
  assert.deepEqual(lint(root), [duplicate + ': tracked .uid file']);
  // Even under a hook with a different index, the CLI must find the duplicate in this fixture.
  const redirected = spawnSync(process.execPath, [path.join(__dirname, 'ui_static_laws_lint.js'), root], {
    encoding: 'utf8',
    env: { ...gitEnv(), GIT_DIR: path.join(root, 'absent'), GIT_WORK_TREE: os.tmpdir(), GIT_INDEX_FILE: path.join(root, 'empty') },
  });
  assert.equal(redirected.status, 1);
  assert.equal(redirected.stderr.trim(), duplicate + ': tracked .uid file');
  fs.writeFileSync(path.join(root, 'godot/ui/a.vsm'), '');
  fs.writeFileSync(path.join(root, screen), 'set_loops()');
  const problems = lint(root);
  assert.equal(problems.length, 3);
  for (const file of [duplicate, 'godot/ui/a.vsm', screen]) assert.ok(problems.some(p => p.startsWith(file + ':')));
} finally {
  fs.rmSync(root, { recursive: true, force: true });
}
const cli = spawnSync(process.execPath, [path.join(__dirname, 'ui_static_laws_lint.js')], { encoding: 'utf8' });
assert.equal(cli.status, 0, cli.stderr + cli.stdout);
assert.match(cli.stdout, /^PASS: ui_static_laws_lint/m);
console.log('PASS: ui_static_laws_lint_tests');
