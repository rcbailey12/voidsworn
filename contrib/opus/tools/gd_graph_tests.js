'use strict';
// Refs #4244.
// Synthetic fixture and live-repo smoke test suite for tools/ci/gd_graph.js.
// Runs purely in memory against temp dirs and the live checkout; zero SKIP lines, zero disk writes to repo.

const assert = require('node:assert/strict');
const { execFileSync, spawnSync } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const CLI_PATH = path.resolve(__dirname, '../../../tools/ci/gd_graph.js');
const {
  DEFAULT_ROOT,
  scanGdScript,
  runOutline,
  runDefs,
  runCallers,
  runDeps,
  runImpact,
  main,
} = require('../../../tools/ci/gd_graph');
const selectChecks = require('../../../tools/ci/select_local_checks');

function writeFixtureFiles(rootDir, files) {
  for (const [rel, content] of Object.entries(files)) {
    const full = path.join(rootDir, rel);
    fs.mkdirSync(path.dirname(full), { recursive: true });
    fs.writeFileSync(full, content, 'utf8');
  }
}

function listTreeFiles(dir, prefix = '', out = []) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const rel = prefix ? prefix + '/' + entry.name : entry.name;
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) listTreeFiles(full, rel, out);
    else out.push(rel);
  }
  return out.sort();
}

// =========================================================================
// 1. Scanner unit tests (comments, strings, triple-quoted strings, line sync)
// =========================================================================
{
  const sample = [
    '# comment with "quotes" and func fake()',
    'const A := """line1',
    'func fake_in_triple():',
    '""" # trailing comment',
    'var b := "unclosed string',
    'func real_after_unclosed() -> void:',
    '\tpass',
  ].join('\r\n');
  const views = scanGdScript(sample);
  assert.equal(views.code.length, views.masked.length);
  assert.equal(views.src.split('\n').length, 7);
  assert.equal(views.lineStarts.length, 7);
  assert.equal(views.lineInString[2], 1, 'line inside triple-quoted string must be flagged');
  assert.equal(views.lineInString[5], 0, 'unclosed single-line string must not bleed onto next line');
  assert(!views.masked.includes('fake_in_triple'), 'triple-quoted contents must be blanked in masked view');
  assert(views.masked.includes('func real_after_unclosed'), 'real code after unclosed string must survive');
}

// =========================================================================
// 2. Synthetic temp-dir fixture tests for all 5 subcommands (text + --json)
// =========================================================================
const tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'gd-graph-test-'));
try {
  writeFixtureFiles(tmpRoot, {
    'godot/core/helper.gd': [
      'extends RefCounted',
      '',
      'static func compute(v: int) -> int:',
      '\treturn v * 2',
      '',
      'static func shared_op() -> void:',
      '\tpass',
      '',
    ].join('\n'),

    'godot/core/other.gd': [
      'extends RefCounted',
      '',
      'static func compute(v: int) -> int:',
      '\treturn v + 100',
      '',
    ].join('\n'),

    'godot/core/widget.gd': [
      'class_name WidgetBase',
      'extends Node3D',
      '',
      'signal fired(dmg: int)',
      '',
      'enum Mode {',
      '\tIDLE,',
      '\tACTIVE,',
      '}',
      '',
      'const HELPER := preload("res://core/helper.gd")',
      'const SHADER_SRC := """',
      'shader_type spatial;',
      'func fake_in_shader():',
      '\tpass',
      '"""',
      '',
      'static var cache := {}',
      'static var limit := 10:',
      '\tget:',
      '\t\treturn limit',
      'static var _plain := 0   # not GPU: plain counter',
      '',
      'class SubItem:',
      '\tvar tag := ""',
      '\tfunc sub_run() -> void:',
      '\t\tpass',
      '',
      'static func clear_static() -> void:',
      '\tcache.clear()',
      '',
      'static func do_work(',
      '\tx: int',
      ') -> int:',
      '\treturn HELPER.compute(x)',
      '',
      'func instance_op() -> void:',
      '\tfired.emit(1)',
      '\tdo_work(3)',
      '',
    ].join('\n'),

    'godot/core/widget.tscn': [
      '[gd_scene load_steps=2 format=3]',
      '[ext_resource type="Script" path="res://core/widget.gd" id="1"]',
      '[node name="Widget" type="Node3D"]',
      'script = ExtResource("1")',
      '',
    ].join('\n'),

    'godot/core/scene_loader.gd': [
      'extends Node',
      'const WIDGET_SCENE := preload("res://core/widget.tscn")',
      'func spawn():',
      '\treturn WIDGET_SCENE.instantiate()',
      '',
    ].join('\n'),

    'godot/core/consumer.gd': [
      'extends Node',
      'const W := preload("res://core/widget.gd")',
      '',
      'func run(w) -> void:',
      '\t# W.do_work(999) comment must not count as caller',
      '\tvar fake_str := "W.do_work(888) has_method(\\"do_work\\")"',
      '\tvar fake_doc := """',
      '\tW.do_work(777)',
      '\tfunc do_work():',
      '\t\tpass',
      '\t"""',
      '\tvar a := W.do_work(5)',
      '\tvar b := WidgetBase.do_work(7)',
      '\tvar c := preload("res://core/helper.gd").compute(3)',
      '\tw.fired.connect(_on_fired)',
      '\tw.fired.emit(a + b + c)',
      '\tif w.has_method("do_work"):',
      '\t\tw.do_work(9)',
      '\tif w.has_method(&"instance_op"):',
      '\t\tw.instance_op()',
      '',
      'func _on_fired(_d: int) -> void:',
      '\tpass',
      '',
    ].join('\n'),

    'godot/core/other_consumer.gd': [
      'extends Node',
      'const O := preload("res://core/other.gd")',
      '',
      'func run() -> int:',
      '\treturn O.compute(10)',
      '',
    ].join('\n'),

    'godot/core/test/widget_check.gd': [
      'extends SceneTree',
      'const W := preload("res://core/widget.gd")',
      '',
      'func _init() -> void:',
      '\tvar w = W.new()',
      '\tw.fired.connect(func(_d): pass)',
      '\tassert(W.do_work(2) == 4)',
      '\tquit(0)',
      '',
    ].join('\n'),

    'godot/tools/ci/godot_checks.txt': [
      'headless|core/test/widget_check.gd|-|-|synthetic fixture',
      '',
    ].join('\n'),

    'godot/render/static_caches.gd': [
      'extends RefCounted',
      'const SCRIPTS := [',
      '\t"res://core/widget.gd",',
      ']',
      '',
    ].join('\n'),

    'godot/fx/fx_death_cut_cache.gd': [
      'extends RefCounted',
      'const CODE := [',
      '\t"res://core/widget.gd",',
      ']',
      '',
    ].join('\n'),

    'godot/render/build_assets.gd': [
      'extends SceneTree',
      'static func collect_production_shaders() -> Dictionary:',
      '\tvar w = load("res://core/widget.gd")',
      '\treturn {"a": w}',
      '',
    ].join('\n'),

    'contrib/opus/tools/source_text_4084_tests.js': [
      "'use strict';",
      'const BASELINE = {',
      "  'godot/core/test/widget_src_check.gd': ['core/widget.gd'],",
      "  'godot/core/test/wildcard_src_check.gd': ['core/%s.gd'],",
      '};',
      '',
    ].join('\n'),

    'contrib/opus/tools/authored_fx_allow.json': JSON.stringify([
      { file: 'godot/core/widget.gd', function: 'do_work', issue: '4244', shapes: { ArrayMesh: 1 } },
    ], null, 2) + '\n',

    'contrib/opus/tools/gpu_statics_tests.js': [
      "'use strict';",
      "const checked = 'core/widget.gd';",
      '',
    ].join('\n'),

    // Regression fixtures for lexical alias scoping (shadowed preload/load aliases across functions/scopes)
    'godot/core/shadow_a.gd': [
      'extends RefCounted',
      'static func ping() -> int:',
      '\treturn 1',
      '',
    ].join('\n'),

    'godot/core/shadow_b.gd': [
      'extends RefCounted',
      'static func ping() -> int:',
      '\treturn 2',
      '',
    ].join('\n'),

    'godot/core/shadow_local_only.gd': [
      'extends Node',
      'func f1() -> int:',
      '\tvar FOO = preload("res://core/shadow_a.gd")',
      '\treturn FOO.ping()',
      '',
      'func f2() -> int:',
      '\tvar FOO = preload("res://core/shadow_b.gd")',
      '\treturn FOO.ping()',
      '',
      'func f3(): var BAR = preload("res://core/shadow_a.gd"); return BAR.ping()',
      'func f4(): var BAR = preload("res://core/shadow_b.gd"); return BAR.ping()',
      '',
    ].join('\n'),

    'godot/core/shadow_with_top.gd': [
      'extends Node',
      'const FOO := preload("res://core/shadow_a.gd")',
      '',
      'func use_top() -> int:',
      '\treturn FOO.ping()',
      '',
      'func override_local() -> int:',
      '\tvar FOO = preload("res://core/shadow_b.gd")',
      '\treturn FOO.ping()',
      '',
      'func nested_if_block(flag: bool) -> int:',
      '\tvar acc := 0',
      '\tif flag:',
      '\t\tvar FOO = preload("res://core/shadow_b.gd")',
      '# column-0 comment inside if branch must not end the if-local binding',
      '\t\tacc += FOO.ping()',
      '\telse:',
      '\t\tacc += FOO.ping()',
      '\tacc += FOO.ping()',
      '\treturn acc',
      '',
      'func inline_if_block(flag: bool) -> int:',
      '\tvar acc := 0',
      '\tif flag: var FOO = preload("res://core/shadow_b.gd"); acc += FOO.ping()',
      '\telse: acc += FOO.ping()',
      '\tacc += FOO.ping()',
      '\treturn acc',
      '',
    ].join('\n'),

    // Regression fixtures for := and : Type = local bindings vs inline suite colons
    'godot/core/typed_a.gd': [
      'extends RefCounted',
      'static func typed_ping() -> int:',
      '\treturn 10',
      '',
      'static func shadow_ping() -> int:',
      '\treturn 11',
      '',
    ].join('\n'),

    'godot/core/typed_b.gd': [
      'extends RefCounted',
      'static func typed_ping() -> int:',
      '\treturn 20',
      '',
      'static func shadow_ping() -> int:',
      '\treturn 22',
      '',
    ].join('\n'),

    'godot/core/typed_bindings.gd': [
      'extends Node',
      'const BAZ := preload("res://core/typed_b.gd")',
      'const FOO := preload("res://core/typed_b.gd")',
      '',
      'func case1_walrus_var() -> int:',
      '\tvar FOO := preload("res://core/typed_a.gd")',
      '\treturn FOO.typed_ping()',
      '',
      'func case2_typed_var() -> int:',
      '\tvar BAR: GDScript = preload("res://core/typed_a.gd")',
      '\treturn BAR.typed_ping()',
      '',
      'func case3_local_const() -> int:',
      '\tconst FOO := preload("res://core/typed_a.gd")',
      '\treturn FOO.typed_ping()',
      '',
      'func case4_nested_if_walrus(flag: bool) -> int:',
      '\tvar acc := 0',
      '\tif flag:',
      '\t\tvar BAZ := preload("res://core/typed_a.gd")',
      '\t\tacc += BAZ.typed_ping()',
      '\telse:',
      '\t\tacc += BAZ.typed_ping()',
      '\tacc += BAZ.typed_ping()',
      '\treturn acc',
      '',
      'func case6_inline_if_walrus(flag: bool) -> int:',
      '\tvar acc := 0',
      '\tif flag: var FOO := preload("res://core/typed_a.gd"); acc += FOO.typed_ping()',
      '\tacc += FOO.typed_ping()',
      '\treturn acc',
      '',
      'func case7_inline_if_dict_arg() -> int:',
      '\tvar acc := 0',
      '\tif check({"a": 1}): var FOO := preload("res://core/typed_a.gd"); acc += FOO.typed_ping()',
      '\tacc += FOO.typed_ping()',
      '\treturn acc',
      '',
      'func case9_inline_lambda_arg() -> int:',
      '\tvar acc := 0',
      '\tconsume(func(): var FOO := preload("res://core/typed_a.gd"); acc += FOO.typed_ping())',
      '\tacc += FOO.typed_ping()',
      '\treturn acc',
      '',
      'func check(_d: Dictionary) -> bool:',
      '\treturn true',
      '',
      'func consume(_cb: Callable) -> void:',
      '\tpass',
      '',
    ].join('\n'),

    'godot/core/typed_shadow_only.gd': [
      'extends Node',
      'const FOO := preload("res://core/typed_b.gd")',
      '',
      'func case5_shadow_override() -> int:',
      '\tvar FOO := preload("res://core/typed_a.gd")',
      '\treturn FOO.shadow_ping()',
      '',
      'func case8_dict_print_before_local() -> int:',
      '\tprint({"a": 1}); var FOO := preload("res://core/typed_a.gd")',
      '\treturn FOO.shadow_ping()',
      '',
      'func case10_closed_lambda_before_local() -> int:',
      '\tconsume(func(): return 1); var FOO := preload("res://core/typed_a.gd")',
      '\treturn FOO.shadow_ping()',
      '',
      'func consume(_cb: Callable) -> void:',
      '\tpass',
      '',
    ].join('\n'),

    // Regression fixture for column-0 comments inside functions and inner classes
    'godot/core/col0_comments.gd': [
      'extends Node',
      'func with_col0_comment() -> int:',
      '\tvar x := 1',
      '# column-0 comment inside function must not terminate block',
      '\treturn x + 41',
      '',
      '# column-0 doc comment before next class must not extend previous function',
      'class InnerWithCol0:',
      '\tfunc first_inner() -> void:',
      '\t\tpass',
      '# column-0 comment inside inner class must not pop classStack or terminate class',
      '\tfunc second_inner() -> int:',
      '\t\treturn 7',
      '',
      'func after_inner_top() -> void:',
      '\tpass',
      '',
    ].join('\n'),
  });

  const beforeFiles = listTreeFiles(tmpRoot);

  // --- 2a. outline (API + CLI text + CLI --json) ---
  {
    const out = runOutline('godot/core/widget.gd', { root: tmpRoot });
    assert.equal(out.command, 'outline');
    assert.equal(out.file, 'godot/core/widget.gd');
    assert.equal(out.className, 'WidgetBase');
    assert.equal(out.extends, 'Node3D');

    const byName = new Map(out.items.map(it => [it.name, it]));
    assert.equal(byName.get('WidgetBase')?.kind, 'class_name');
    assert.equal(byName.get('fired')?.kind, 'signal');
    assert.equal(byName.get('Mode')?.kind, 'enum');
    assert.equal(byName.get('Mode')?.start, 6);
    assert.equal(byName.get('Mode')?.end, 9);
    assert.equal(byName.get('Mode')?.lines, 4);
    assert.equal(byName.get('HELPER')?.preload, 'godot/core/helper.gd');
    assert.equal(byName.get('HELPER')?.preloadRaw, 'res://core/helper.gd');
    assert.equal(byName.get('SHADER_SRC')?.start, 12);
    assert.equal(byName.get('SHADER_SRC')?.end, 16);
    assert(!byName.has('fake_in_shader'), 'func inside triple-quoted shader string must not appear in outline');
    assert.equal(byName.get('limit')?.kind, 'static var');
    assert.equal(byName.get('limit')?.start, 19);
    assert.equal(byName.get('limit')?.end, 21);
    assert.equal(byName.get('SubItem')?.kind, 'class');
    assert.equal(byName.get('SubItem')?.start, 24);
    assert.equal(byName.get('SubItem')?.end, 27);
    assert.equal(byName.get('do_work')?.kind, 'static func');
    assert.equal(byName.get('do_work')?.start, 32);
    assert.equal(byName.get('do_work')?.end, 35);
    assert.equal(byName.get('do_work')?.lines, 4);
    assert.equal(byName.get('instance_op')?.kind, 'func');
    assert.equal(byName.get('instance_op')?.start, 37);
    assert.equal(byName.get('instance_op')?.end, 39);

    // Path normalization forms: res:// and godot-relative
    const viaRes = runOutline('res://core/widget.gd', { root: tmpRoot });
    assert.equal(viaRes.file, 'godot/core/widget.gd');
    const viaRel = runOutline('core/widget.gd', { root: tmpRoot });
    assert.equal(viaRel.file, 'godot/core/widget.gd');

    // CLI text & --json
    const textOut = [];
    main(['outline', 'godot/core/widget.gd', '--root', tmpRoot], line => textOut.push(line));
    const joinedText = textOut.join('\n');
    assert(joinedText.includes('const HELPER -> preload("res://core/helper.gd")'), 'text outline must highlight preload alias');
    assert(joinedText.includes('L32-35'), 'text outline must include exact line range');

    const jsonOut = [];
    main(['outline', 'godot/core/widget.gd', '--root', tmpRoot, '--json'], line => jsonOut.push(line));
    const parsed = JSON.parse(jsonOut.join('\n'));
    assert.equal(parsed.preloadAliases.length, 1);
    assert.equal(parsed.preloadAliases[0].name, 'HELPER');
  }

  // --- 2b. defs ---
  {
    const dWork = runDefs('do_work', { root: tmpRoot });
    assert.equal(dWork.prod.length, 1, 'fake do_work inside triple-quoted string must be ignored');
    assert.equal(dWork.prod[0].file, 'godot/core/widget.gd');
    assert.equal(dWork.prod[0].kind, 'static func');

    const dCompute = runDefs('compute', { root: tmpRoot });
    assert.deepEqual(dCompute.prod.map(d => d.file), ['godot/core/helper.gd', 'godot/core/other.gd']);

    const dInner = runDefs('sub_run', { root: tmpRoot });
    assert.equal(dInner.prod.length, 1);
    assert.equal(dInner.prod[0].enclosingClass, 'SubItem');

    const dClass = runDefs('WidgetBase', { root: tmpRoot });
    assert.equal(dClass.prod.length, 1);
    assert.equal(dClass.prod[0].kind, 'class_name');

    const dSig = runDefs('fired', { root: tmpRoot });
    assert.equal(dSig.prod.length, 1);
    assert.equal(dSig.prod[0].kind, 'signal');
  }

  // --- 2c. callers (preload alias resolution, comment/string stripping, signal, has_method, prod vs test) ---
  {
    const cWork = runCallers('do_work', { root: tmpRoot, file: 'godot/core/widget.gd' });
    const prodKinds = cWork.prod.map(c => `${c.file}:${c.line}:${c.matchKind}:${c.viaAlias || ''}`);
    assert(prodKinds.some(k => k.includes('godot/core/widget.gd:39:direct:')), 'internal direct call expected');
    assert(prodKinds.some(k => k.includes('godot/core/consumer.gd:12:preload_alias:W')), 'W.do_work preload alias expected');
    assert(prodKinds.some(k => k.includes('godot/core/consumer.gd:13:class_name:')), 'WidgetBase.do_work class_name call expected');
    assert(prodKinds.some(k => k.includes('godot/core/consumer.gd:17:has_method:')), 'has_method("do_work") expected');
    assert(prodKinds.some(k => k.includes('godot/core/consumer.gd:18:member_call:')), 'w.do_work member call expected');
    assert(!cWork.prod.some(c => c.file === 'godot/core/consumer.gd' && c.line <= 11),
      'comment, string, and triple-quoted string occurrences must never be reported as callers');
    assert(!cWork.prod.some(c => c.file === 'godot/core/widget.gd' && c.line === 32),
      'definition line itself must not be reported as a caller');
    assert.equal(cWork.test.length, 1, 'test caller must be cleanly separated');
    assert.equal(cWork.test[0].file, 'godot/core/test/widget_check.gd');
    assert.equal(cWork.test[0].matchKind, 'preload_alias');
    assert.equal(cWork.test[0].viaAlias, 'W');

    // Disambiguation via --file for overloaded symbol `compute`
    const cHelperOnly = runCallers('compute', { root: tmpRoot, file: 'godot/core/helper.gd' });
    assert(cHelperOnly.prod.some(c => c.file === 'godot/core/widget.gd' && c.matchKind === 'preload_alias' && c.viaAlias === 'HELPER'));
    assert(cHelperOnly.prod.some(c => c.file === 'godot/core/consumer.gd' && c.matchKind === 'inline_load'));
    assert(!cHelperOnly.prod.some(c => c.file === 'godot/core/other_consumer.gd'),
      'O.compute bound to other.gd must be excluded when filtering --file helper.gd');

    const cAllCompute = runCallers('compute', { root: tmpRoot });
    assert(cAllCompute.prod.some(c => c.file === 'godot/core/other_consumer.gd' && c.resolvedFile === 'godot/core/other.gd'));

    // Signals: .emit() and .connect()
    const cSig = runCallers('fired', { root: tmpRoot, file: 'godot/core/widget.gd' });
    assert(cSig.prod.some(c => c.file === 'godot/core/widget.gd' && c.matchKind === 'signal_emit'));
    assert(cSig.prod.some(c => c.file === 'godot/core/consumer.gd' && c.matchKind === 'signal_connect'));
    assert(cSig.prod.some(c => c.file === 'godot/core/consumer.gd' && c.matchKind === 'signal_emit'));
    assert(cSig.test.some(c => c.file === 'godot/core/test/widget_check.gd' && c.matchKind === 'signal_connect'));

    // StringName &"instance_op" in has_method
    const cInst = runCallers('instance_op', { root: tmpRoot, file: 'godot/core/widget.gd' });
    assert(cInst.prod.some(c => c.file === 'godot/core/consumer.gd' && c.matchKind === 'has_method'));
  }

  // --- 2d. deps ---
  {
    const d = runDeps('godot/core/widget.gd', { root: tmpRoot });
    assert.equal(d.outbound.length, 1);
    assert.equal(d.outbound[0].target, 'godot/core/helper.gd');
    assert.deepEqual(d.outbound[0].aliases, ['HELPER']);
    assert.deepEqual(d.inbound.scenes, ['godot/core/widget.tscn']);
    assert.deepEqual(d.inbound.prod.map(x => x.file), [
      'godot/core/consumer.gd',
      'godot/core/scene_loader.gd',
      'godot/render/build_assets.gd',
    ]);
    const consumerEdge = d.inbound.prod.find(x => x.file === 'godot/core/consumer.gd');
    assert(consumerEdge.kinds.includes('preload') && consumerEdge.kinds.includes('class_name'));
    const sceneEdge = d.inbound.prod.find(x => x.file === 'godot/core/scene_loader.gd');
    assert(sceneEdge.kinds.includes('scene_preload'));
    assert.deepEqual(d.inbound.test.map(x => x.file), ['godot/core/test/widget_check.gd']);
  }

  // --- 2e. impact (both text and --json) ---
  {
    const imp = runImpact('godot/core/widget.gd', { root: tmpRoot });
    assert.equal(imp.command, 'impact');
    assert.equal(imp.reverseDependents.prod.length, 3);
    assert.equal(imp.reverseDependents.test.length, 1);
    assert.equal(imp.godotChecks.available, true);
    assert(imp.godotChecks.selected.some(c => c.name === 'widget_check'), 'select_local_checks must select widget_check');
    assert.equal(imp.sourceTextChecks.matches.length, 2, 'must match both exact and %s wildcard source_text_4084 entries');
    assert(imp.sourceTextChecks.matches.some(m => m.check === 'godot/core/test/widget_src_check.gd' && !m.wildcard));
    assert(imp.sourceTextChecks.matches.some(m => m.check === 'godot/core/test/wildcard_src_check.gd' && m.wildcard));
    assert.equal(imp.staticCaches.registered, true);
    assert.equal(imp.staticCaches.hasClearStatic, true);
    assert.equal(imp.staticCaches.staticVarCount, 3);
    assert.equal(imp.staticCaches.notGpuTaggedCount, 1);
    assert.equal(imp.staticCaches.gpuStaticsDirectCheck, true);
    assert.equal(imp.authoredFxAllow.listed, true);
    assert.equal(imp.authoredFxAllow.count, 1);
    assert.equal(imp.cutCacheCode.listed, true);
    assert.equal(imp.buildAssetsShaders.discovered, true);

    const textLines = [];
    main(['impact', 'godot/core/widget.gd', '--root', tmpRoot], line => textLines.push(line));
    const txt = textLines.join('\n');
    assert(txt.includes('REGISTERED (static_caches.gd:3)'));
    assert(txt.includes('authored_fx_allow.json: 1 entries (do_work)'));
    assert(txt.includes('CUT_CACHE.CODE (fx_death_cut_cache.gd): LISTED'));
    assert(txt.includes('build_assets.gd shader discovery: DISCOVERED'));

    const jsonLines = [];
    main(['impact', 'godot/core/widget.gd', '--root', tmpRoot, '--json'], line => jsonLines.push(line));
    const parsed = JSON.parse(jsonLines.join('\n'));
    assert.equal(parsed.cutCacheCode.listed, true);
    assert.equal(parsed.buildAssetsShaders.discovered, true);
  }

  // --- 2f. CLI validation, fail-closed root, lexical alias scoping, col-0 comments, read-only invariant ---
  {
    // Lexical alias scoping: shadowed local aliases FOO / BAR across functions, nested if/else blocks, and top-level fallback
    const cPingA = runCallers('ping', { root: tmpRoot, file: 'godot/core/shadow_a.gd' });
    const aHits = cPingA.prod.map(c => `${c.file}:${c.line}:${c.viaAlias}:${c.resolvedFile}`);
    assert.deepEqual(aHits, [
      'godot/core/shadow_local_only.gd:4:FOO:godot/core/shadow_a.gd',
      'godot/core/shadow_local_only.gd:10:BAR:godot/core/shadow_a.gd',
      'godot/core/shadow_with_top.gd:5:FOO:godot/core/shadow_a.gd',
      'godot/core/shadow_with_top.gd:18:FOO:godot/core/shadow_a.gd',
      'godot/core/shadow_with_top.gd:19:FOO:godot/core/shadow_a.gd',
      'godot/core/shadow_with_top.gd:25:FOO:godot/core/shadow_a.gd',
      'godot/core/shadow_with_top.gd:26:FOO:godot/core/shadow_a.gd',
    ], 'shadow_a.gd callers must include ONLY calls whose active lexical alias resolves to shadow_a.gd (including else and post-if calls)');

    const cPingB = runCallers('ping', { root: tmpRoot, file: 'godot/core/shadow_b.gd' });
    const bHits = cPingB.prod.map(c => `${c.file}:${c.line}:${c.viaAlias}:${c.resolvedFile}`);
    assert.deepEqual(bHits, [
      'godot/core/shadow_local_only.gd:8:FOO:godot/core/shadow_b.gd',
      'godot/core/shadow_local_only.gd:11:BAR:godot/core/shadow_b.gd',
      'godot/core/shadow_with_top.gd:9:FOO:godot/core/shadow_b.gd',
      'godot/core/shadow_with_top.gd:16:FOO:godot/core/shadow_b.gd',
      'godot/core/shadow_with_top.gd:24:FOO:godot/core/shadow_b.gd',
    ], 'shadow_b.gd callers must include ONLY calls inside the shadowing local/if blocks');

    // Regression tests for := and : Type = local bindings vs inline suite colons (cases 1 to 10)
    const cTypedA = runCallers('typed_ping', { root: tmpRoot, file: 'godot/core/typed_a.gd' });
    assert.deepEqual(
      cTypedA.prod.map(c => `${c.file}:${c.line}:${c.viaAlias}:${c.resolvedFile}`),
      [
        'godot/core/typed_bindings.gd:7:FOO:godot/core/typed_a.gd',   // case 1: var FOO := preload(a)
        'godot/core/typed_bindings.gd:11:BAR:godot/core/typed_a.gd',  // case 2: var BAR: GDScript = preload(a)
        'godot/core/typed_bindings.gd:15:FOO:godot/core/typed_a.gd',  // case 3: const FOO := preload(a)
        'godot/core/typed_bindings.gd:21:BAZ:godot/core/typed_a.gd',  // case 4: nested if var BAZ := preload(a)
        'godot/core/typed_bindings.gd:29:FOO:godot/core/typed_a.gd',  // case 6: inline if flag: var FOO := preload(a); FOO.typed_ping()
        'godot/core/typed_bindings.gd:35:FOO:godot/core/typed_a.gd',  // case 7: inline if check({"a": 1}): var FOO := preload(a); FOO.typed_ping()
        'godot/core/typed_bindings.gd:41:FOO:godot/core/typed_a.gd',  // case 9: consume(func(): var FOO := preload(a); FOO.typed_ping())
      ],
      ':= and : Type = local bindings must survive onto following lines in their block, and inline suite/lambda must resolve on its line'
    );
    const cTypedB = runCallers('typed_ping', { root: tmpRoot, file: 'godot/core/typed_b.gd' });
    assert.deepEqual(
      cTypedB.prod.map(c => `${c.file}:${c.line}:${c.viaAlias}:${c.resolvedFile}`),
      [
        'godot/core/typed_bindings.gd:23:BAZ:godot/core/typed_b.gd',  // case 4: else branch falls back to file-level BAZ -> b.gd
        'godot/core/typed_bindings.gd:24:BAZ:godot/core/typed_b.gd',  // case 4: post-if falls back to file-level BAZ -> b.gd
        'godot/core/typed_bindings.gd:30:FOO:godot/core/typed_b.gd',  // case 6: post-inline-if falls back to file-level FOO -> b.gd
        'godot/core/typed_bindings.gd:36:FOO:godot/core/typed_b.gd',  // case 7: post-inline-if-with-dict falls back to file-level FOO -> b.gd
        'godot/core/typed_bindings.gd:42:FOO:godot/core/typed_b.gd',  // case 9: post-inline-lambda falls back to file-level FOO -> b.gd
      ],
      'else, post-if, and post-inline-lambda calls must fall back to file-level typed_b.gd'
    );

    // Cases 5, 8, 10: file-level const FOO := preload(b) shadowed by local var FOO := preload(a) (plain, after print({"a": 1});, and after consume(func(): return 1);) -> 0 hits for b, 3 hits for a
    const cShadowOnlyB = runCallers('shadow_ping', { root: tmpRoot, file: 'godot/core/typed_b.gd' });
    assert.equal(cShadowOnlyB.prod.length, 0, 'shadowed file-level b.gd binding must get 0 hits (including after print({"a": 1}); and consume(func(): return 1);)');
    const cShadowOnlyA = runCallers('shadow_ping', { root: tmpRoot, file: 'godot/core/typed_a.gd' });
    assert.deepEqual(
      cShadowOnlyA.prod.map(c => `${c.file}:${c.line}:${c.viaAlias}:${c.resolvedFile}`),
      [
        'godot/core/typed_shadow_only.gd:6:FOO:godot/core/typed_a.gd',
        'godot/core/typed_shadow_only.gd:10:FOO:godot/core/typed_a.gd',
        'godot/core/typed_shadow_only.gd:14:FOO:godot/core/typed_a.gd',
      ],
      'local var FOO := preload(a) (plain, after print({"a": 1});, and after consume(func(): return 1);) must shadow file-level const FOO := preload(b) on next line'
    );

    // Column-0 comments inside functions and inner classes (findBlockEnd & findDefsInSource)
    const outCol0 = runOutline('godot/core/col0_comments.gd', { root: tmpRoot });
    const col0ByName = new Map(outCol0.items.map(it => [it.name, it]));
    assert.equal(col0ByName.get('with_col0_comment')?.start, 2);
    assert.equal(col0ByName.get('with_col0_comment')?.end, 5,
      'column-0 comment inside function must not truncate end line, and trailing doc comment must not extend it');
    assert.equal(col0ByName.get('InnerWithCol0')?.start, 8);
    assert.equal(col0ByName.get('InnerWithCol0')?.end, 13,
      'column-0 comment inside inner class must not truncate class range');

    const defSecond = runDefs('second_inner', { root: tmpRoot });
    assert.equal(defSecond.prod.length, 1);
    assert.equal(defSecond.prod[0].enclosingClass, 'InnerWithCol0',
      'column-0 comment inside inner class must not pop classStack in findDefsInSource');
    const defAfter = runDefs('after_inner_top', { root: tmpRoot });
    assert.equal(defAfter.prod.length, 1);
    assert.equal(defAfter.prod[0].enclosingClass, null,
      'top-level func after inner class must have enclosingClass === null');

    // Strict CLI arg & option validation (in-process + child process exit codes)
    assert.throws(() => main(['bogus_cmd', 'foo', '--root', tmpRoot], () => {}), /Unknown command/);
    assert.throws(() => main(['outline', 'godot/does_not_exist.gd', '--root', tmpRoot], () => {}), /File not found/);
    assert.throws(() => main(['deps', 'godot/core/widget.gd', 'junk', '--root', tmpRoot], () => {}), /Unexpected extra positional/);
    assert.throws(() => main(['outline', 'godot/core/widget.gd', '--file', 'godot/core/helper.gd', '--root', tmpRoot], () => {}), /Option --file is only supported for "callers"/);
    assert.throws(() => main(['deps', 'godot/core/widget.gd', '--file', 'godot/core/helper.gd', '--root', tmpRoot], () => {}), /Option --file is only supported for "callers"/);
    assert.throws(() => main(['outline', '--root', tmpRoot], () => {}), /Missing target argument/);
    assert.throws(() => main(['impact', '--root', tmpRoot], () => {}), /Missing target argument/);
    assert.throws(() => main(['deps', 'godot/core/widget.gd', '--checks', '--root', tmpRoot], () => {}), /only supported for "impact"/);
    assert.throws(() => main(['deps', 'godot/core/widget.gd', '--base', 'main', '--root', tmpRoot], () => {}), /only supported for "impact"/);
    assert.throws(() => main(['impact', '--base', ' ', '--root', tmpRoot], () => {}), /--base requires a non-empty ref/);
    assert.throws(() => main(['impact', 'godot/core/widget.gd', 'godot/nope.gd', '--root', tmpRoot], () => {}), /File not found: godot\/nope\.gd/);

    // Fail closed on missing --root and missing <root>/godot directory
    const missingRoot = path.join(tmpRoot, 'does_not_exist_root');
    const emptyNoGodotRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'gd-graph-nogodot-'));
    try {
      assert.throws(() => runDefs('do_work', { root: missingRoot }), /Root directory not found/);
      assert.throws(() => runCallers('do_work', { root: missingRoot }), /Root directory not found/);
      assert.throws(() => runDefs('do_work', { root: emptyNoGodotRoot }), /Godot directory not found under root/);
      assert.throws(() => runCallers('do_work', { root: emptyNoGodotRoot }), /Godot directory not found under root/);

      for (const badArgs of [
        ['deps', 'godot/core/widget.gd', 'junk', '--root', tmpRoot],
        ['outline', 'godot/core/widget.gd', '--file', 'godot/core/helper.gd', '--root', tmpRoot],
        ['defs', 'do_work', '--root', missingRoot],
        ['callers', 'do_work', '--root', emptyNoGodotRoot],
      ]) {
        const res = spawnSync(process.execPath, [CLI_PATH, ...badArgs], { encoding: 'utf8', windowsHide: true });
        assert.notEqual(res.status, 0, `CLI must exit non-zero for: ${badArgs.join(' ')}`);
        assert.match(res.stderr, /^FAIL:/, `CLI stderr must start with FAIL: for: ${badArgs.join(' ')}`);
      }
    } finally {
      fs.rmSync(emptyNoGodotRoot, { recursive: true, force: true, maxRetries: 3 });
    }

    const helpLines = [];
    main(['--help'], line => helpLines.push(line));
    assert(helpLines.join('\n').includes('outline <file>'));

    const afterFiles = listTreeFiles(tmpRoot);
    assert.deepEqual(afterFiles, beforeFiles, 'gd_graph.js must be strictly read-only and write zero files');
  }
} finally {
  fs.rmSync(tmpRoot, { recursive: true, force: true, maxRetries: 3 });
}
console.log('PASS synthetic fixtures: outline, defs, callers (preload aliases + comment/string strip + signals + has_method), deps, impact (text & JSON), read-only check');

// =========================================================================
// 2g. impact on several files, --base, --checks and the selector's caps (issue 4409)
// =========================================================================
{
  const setRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'gd-graph-set-'));
  const git = (...args) => execFileSync('git', ['-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid', ...args],
    { cwd: setRoot, encoding: 'utf8', windowsHide: true });
  const call = (...args) => {
    const lines = [], err = [];
    main(['impact', ...args, '--root', setRoot], line => lines.push(line), line => err.push(line));
    return { out: lines.join('\n'), lines, err };
  };
  try {
    const many = Array.from({ length: 37 }, (_, i) => `core/test/many_${String(i).padStart(2, '0')}_check.gd`);
    // The selector ties these two to look.gd, and to certain words once there is a diff.
    const shadow = ['render/test/phase5e_shadow_load_check.gd', 'render/test/phase5eb_perf_check.gd'];
    const checks = ['core/test/a_check.gd', 'core/test/b_check.gd', 'core/test/slow_check.gd', 'core/test/orbit_test.gd', ...shadow, ...many];
    writeFixtureFiles(setRoot, {
      'godot/core/a.gd': 'extends Node\nfunc a_op() -> int:\n\treturn 1\n',
      'godot/core/b.gd': 'extends Node\nfunc b_op() -> int:\n\treturn 1\n',
      'godot/core/both.gd': 'extends Node\nconst A := preload("res://core/a.gd")\nvar b := load("res://core/b.gd")\n',
      'godot/core/test/a_check.gd': 'extends SceneTree\nconst A := preload("res://core/a.gd")\n',
      'godot/core/test/b_check.gd': 'extends SceneTree\nconst B := preload("res://core/b.gd")\n',
      'godot/core/test/slow_check.gd': 'extends SceneTree\n',
      'godot/core/alpha.gd': 'extends Node\n',
      'godot/core/gamma.gd': 'extends Node\n',
      'godot/core/test/orbit_test.gd': 'extends SceneTree\nfunc _init() -> void:\n\tget_root().get_child(0).alpha_magic_orbit()\n',
      'godot/render/look.gd': 'extends Node\n',
      ...Object.fromEntries([...shadow, ...many].map(name => ['godot/' + name, 'extends SceneTree\n'])),
      'godot/tools/ci/godot_checks.txt': checks.map(name => `headless|${name}|-|-|fixture`).join('\n') + '\n',
      'godot/tools/ci/godot_check_times.txt': checks.map(name => path.posix.basename(name, '.gd') + (name.includes('slow') ? ' 95' : ' 1')).join('\n') + '\n',
      'docs/note.md': 'one\n',
    });
    git('init', '-q');
    git('config', 'core.autocrlf', 'false');
    git('add', '.');
    git('commit', '-qm', 'Fixture');
    const base = git('rev-parse', 'HEAD').trim();

    // One file keeps its shape, also when it is named twice or together with a base.
    const oneShape = ['command', 'file', 'reverseDependents', 'godotChecks', 'sourceTextChecks', 'staticCaches',
      'authoredFxAllow', 'cutCacheCode', 'buildAssetsShaders', 'elapsedMs'];
    for (const args of [['godot/core/a.gd'], ['core/a.gd', 'res://core/a.gd'], ['godot/core/a.gd', '--base', base]]) {
      const one = JSON.parse(call(...args, '--json').out);
      assert.deepEqual(Object.keys(one), oneShape, args.join(' '));
      assert.deepEqual(Object.keys(one.godotChecks), ['available', 'selected', 'totalRegistered', 'matchedCandidates', 'estimatedWallSec']);
      assert.deepEqual(one.reverseDependents.prod, [{ file: 'godot/core/both.gd', kinds: ['preload'], aliases: ['A'], lines: [2] }]);
    }

    // Several files: one selection, dependents merged, and each file's own facts.
    const two = JSON.parse(call('godot/core/a.gd', 'godot/core/b.gd', '--json').out);
    assert.deepEqual(two.files, ['godot/core/a.gd', 'godot/core/b.gd']);
    assert.equal(two.reverseDependents.prod.length, 1);
    assert.deepEqual(two.reverseDependents.prod[0].dependsOn, two.files);
    assert.deepEqual(two.godotChecks.selected.map(c => c.name).sort(), ['a_check', 'b_check']);
    assert.deepEqual(two.omittedRequired, []);
    for (const impact of two.impacts) {
      const { command, godotChecks, elapsedMs, ...alone } = JSON.parse(call(impact.file, '--json').out);
      assert.deepEqual(impact, alone, impact.file + ' reports the same alone and in a set');
    }
    assert.match(call('godot/core/a.gd', 'godot/core/b.gd').out, /^impact 2 files [^]*\ngodot\/core\/a\.gd\n  Source-text[^]*\ngodot\/core\/b\.gd\n/);

    const paths = call('godot/core/a.gd', 'godot/core/b.gd', '--checks');
    assert.deepEqual(paths.lines.slice().sort(), ['res://core/test/a_check.gd', 'res://core/test/b_check.gd']);
    assert.deepEqual(paths.err, []);

    // Over the 35-check cap: every form of the command names what is missing.
    const all = many.map(name => 'godot/' + name);
    const capped = JSON.parse(call(...all, '--json').out);
    assert.equal(capped.godotChecks.selected.length, 35);
    assert.deepEqual(capped.omittedRequired.map(c => c.reason), ['max-checks', 'max-checks']);
    const cappedPaths = call(...all, '--checks');
    assert.equal(cappedPaths.lines.length, 35);
    assert(cappedPaths.lines.every(line => /^res:\/\/core\/test\/many_\d\d_check\.gd$/.test(line)));
    assert.equal(cappedPaths.err.length, 2);
    assert.match(cappedPaths.err[0], /^OMITTED required check res:\/\/core\/test\/many_35_check\.gd \(1s, 35-check cap\)/);
    assert.equal(call(...all).out.match(/OMITTED required check/g).length, 2);
    const both = JSON.parse(call(...all, '--checks', '--json').out);
    assert.deepEqual(Object.keys(both), ['command', 'files', 'checks', 'omittedRequired']);
    assert.deepEqual([both.checks.length, both.omittedRequired.length], [35, 2]);

    // Over the time budget, for one file: its JSON has no field for this, so stderr says it.
    const slow = call('godot/core/test/slow_check.gd', '--json');
    assert.deepEqual(Object.keys(JSON.parse(slow.out)), oneShape);
    assert.match(slow.err.join('\n'), /^OMITTED required check res:\/\/core\/test\/slow_check\.gd \(95s, 60 s budget\)/);
    assert.match(call('godot/core/test/slow_check.gd').out, /OMITTED required check res:\/\/core\/test\/slow_check\.gd/);
    const child = spawnSync(process.execPath, [CLI_PATH, 'impact', 'godot/core/test/slow_check.gd', '--checks', '--root', setRoot],
      { encoding: 'utf8', windowsHide: true });
    assert.equal(child.status, 0, child.stderr);
    assert(!child.stdout.includes('slow_check') && child.stderr.includes('slow_check'), 'stdout holds only checks to run');

    // Changed and unchanged files in one call: the diff still ranks the changed ones, the others go by name.
    const orbit = 'res://core/test/orbit_test.gd';
    const shadowPaths = shadow.map(name => 'res://' + name);
    const mixed = (...args) => call(...args, '--base', 'HEAD', '--checks').lines.sort();
    fs.appendFileSync(path.join(setRoot, 'godot/core/alpha.gd'), 'func alpha_magic_orbit() -> int:\n\treturn 1\n');
    writeFixtureFiles(setRoot, { 'godot/core/untracked.gd': 'extends Node\n' });
    assert.deepEqual(mixed('core/alpha.gd'), [orbit]);
    assert.deepEqual(mixed('core/gamma.gd'), [], 'a change in a file that was not named adds nothing');
    assert.deepEqual(mixed('core/alpha.gd', 'core/gamma.gd'), [orbit]);
    assert.deepEqual(mixed('core/gamma.gd', 'core/alpha.gd'), [orbit]);
    assert.deepEqual(mixed('core/alpha.gd', 'core/untracked.gd'), [orbit]);
    assert.deepEqual(mixed('render/look.gd'), shadowPaths);
    assert.deepEqual(mixed('core/alpha.gd', 'render/look.gd'), [orbit, ...shadowPaths], 'an unchanged file keeps its anchors');
    assert.deepEqual(mixed('core/alpha.gd', 'core/a.gd', 'core/gamma.gd'), ['res://core/test/a_check.gd', orbit]);

    // The caps count the merged list once, and give what the selector gives for the same files.
    const few = ['godot/core/alpha.gd', 'godot/core/gamma.gd', 'godot/core/test/slow_check.gd'];
    const wide = [...few, ...all];
    for (const [set, reasons] of [[few, ['budget']], [wide, ['max-checks', 'max-checks', 'max-checks']]]) {
      const merged = JSON.parse(call(...set, '--base', 'HEAD', '--json').out);
      const plain = selectChecks.selectLocalChecks({ files: set, godotDir: path.join(setRoot, 'godot'),
        diffText: selectChecks.getGitChanges({ base: 'HEAD', cwd: setRoot }).diffText });
      assert.deepEqual(merged.godotChecks.selected.map(c => [c.name, c.score, c.reasons]), plain.selected.map(c => [c.name, c.score, c.reasons]));
      assert.deepEqual(merged.omittedRequired.map(c => [c.name, c.reason]), plain.deferredRequired.map(c => [c.name, c.reason]));
      assert.deepEqual(merged.omittedRequired.map(c => c.reason), reasons);
      for (const key of ['totalRegistered', 'matchedCandidates', 'estimatedWallSec', 'skippedCandidates']) {
        assert.equal(merged.godotChecks[key], plain[key], key);
      }
    }
    const wideLook = JSON.parse(call(...wide, 'godot/render/look.gd', '--base', 'HEAD', '--json').out);
    assert.equal(wideLook.godotChecks.selected.length, 35);
    assert.deepEqual(wideLook.omittedRequired.map(c => c.path).filter(p => p.includes('/render/')), shadow.map(name => 'godot/' + name));

    // Once look.gd has changes of its own, their words decide.
    fs.appendFileSync(path.join(setRoot, 'godot/render/look.gd'), 'func other_words() -> int:\n\treturn 1\n');
    assert.deepEqual(mixed('core/alpha.gd', 'core/gamma.gd', 'render/look.gd'), [orbit]);
    fs.appendFileSync(path.join(setRoot, 'godot/render/look.gd'), 'func shadow_reach() -> int:\n\treturn 1\n');
    assert.deepEqual(mixed('core/alpha.gd', 'core/gamma.gd', 'render/look.gd'), [orbit, ...shadowPaths]);
    git('checkout', '-q', '--', '.');
    fs.rmSync(path.join(setRoot, 'godot/core/untracked.gd'));

    // --base alone: committed, uncommitted, new and deleted files, ranked like select_local_checks.
    fs.appendFileSync(path.join(setRoot, 'godot/core/a.gd'), 'func a_new() -> int:\n\treturn 2\n');
    git('commit', '-qam', 'Change a');
    fs.rmSync(path.join(setRoot, 'godot/core/b.gd'));
    writeFixtureFiles(setRoot, { 'godot/core/fresh.gd': 'extends Node\n', 'docs/note.md': 'two\n' });
    const changed = JSON.parse(call('--base', base, '--json').out);
    assert.deepEqual(changed.files, ['docs/note.md', 'godot/core/a.gd', 'godot/core/b.gd', 'godot/core/fresh.gd']);
    assert.deepEqual(changed.impacts.map(i => i.file), ['godot/core/a.gd', 'godot/core/fresh.gd']);
    const direct = selectChecks.selectLocalChecks({ ...selectChecks.getGitChanges({ base, cwd: setRoot }), godotDir: path.join(setRoot, 'godot') });
    assert.deepEqual(changed.godotChecks.selected.map(c => [c.name, c.score]), direct.selected.map(c => [c.name, c.score]));
    assert(changed.godotChecks.selected.some(c => c.name === 'b_check'), 'a deleted file still selects its check');
    assert(call('--base', base, '--checks').lines.includes('res://core/test/a_check.gd'));
    const badBase = spawnSync(process.execPath, [CLI_PATH, 'impact', '--base', 'no-such-ref', '--root', setRoot], { encoding: 'utf8', windowsHide: true });
    assert.equal(badBase.status, 1);
    assert.match(badBase.stderr, /FAIL: /);
  } finally {
    fs.rmSync(setRoot, { recursive: true, force: true, maxRetries: 3 });
  }
  console.log('PASS impact on several files: merge, one-file shape, --base, --checks, --json and omitted required checks');
}

// =========================================================================
// 3. Live repo smoke assertions on battle.gd and fx_death.gd
// =========================================================================
{
  const outBattle = runOutline('godot/scenes/battle/battle.gd', { root: DEFAULT_ROOT });
  assert(outBattle.elapsedMs < 2000, `outline battle.gd took ${outBattle.elapsedMs} ms (limit < 2000 ms)`);
  assert(outBattle.items.some(i => i.kind === 'signal' && i.name === 'finished'), 'battle.gd outline must list signal finished');
  assert(outBattle.preloadAliases.some(a => a.name === 'API' && a.target === 'godot/rules/battle_api.gd'));

  const outDeath = runOutline('godot/fx/fx_death.gd', { root: DEFAULT_ROOT });
  assert(outDeath.elapsedMs < 2000, `outline fx_death.gd took ${outDeath.elapsedMs} ms (limit < 2000 ms)`);
  assert(outDeath.preloadAliases.some(a => a.name === 'CUT_CACHE' && a.target === 'godot/fx/fx_death_cut_cache.gd'));
  assert(outDeath.items.some(i => i.kind === 'class' && i.name === 'DeathTimeline'));
  assert(outDeath.items.some(i => i.kind === 'static func' && i.name === 'build_pieces'));

  const defsBp = runDefs('build_pieces', { root: DEFAULT_ROOT });
  assert(defsBp.elapsedMs < 2000, `defs build_pieces took ${defsBp.elapsedMs} ms (limit < 2000 ms)`);
  assert(defsBp.prod.some(d => d.file === 'godot/fx/fx_death.gd' && d.kind === 'static func'));

  const callersBp = runCallers('build_pieces', { root: DEFAULT_ROOT, file: 'godot/fx/fx_death.gd' });
  assert(callersBp.elapsedMs < 2000, `callers build_pieces took ${callersBp.elapsedMs} ms (limit < 2000 ms)`);
  assert(callersBp.prod.some(c => c.file === 'godot/fx/fx.gd' && c.matchKind === 'preload_alias' && c.viaAlias === 'DEATH'),
    'fx.gd DEATH.build_pieces caller must resolve as preload_alias');
  assert(callersBp.test.length > 0, 'expected test callers for build_pieces');

  const depsDeath = runDeps('godot/fx/fx_death.gd', { root: DEFAULT_ROOT });
  assert(depsDeath.elapsedMs < 2000, `deps fx_death.gd took ${depsDeath.elapsedMs} ms (limit < 2000 ms)`);
  assert(depsDeath.outbound.some(o => o.target === 'godot/fx/fx_death_cut_cache.gd'));
  assert(depsDeath.inbound.prod.some(i => i.file === 'godot/fx/fx.gd'));
  assert(depsDeath.inbound.test.length > 0);

  const impDeath = runImpact('godot/fx/fx_death.gd', { root: DEFAULT_ROOT });
  assert(impDeath.elapsedMs < 2000, `impact fx_death.gd took ${impDeath.elapsedMs} ms (limit < 2000 ms)`);
  assert.equal(impDeath.cutCacheCode.listed, true, 'fx_death.gd must be listed in fx_death_cut_cache.gd CODE');
  assert.equal(impDeath.staticCaches.registered, true, 'fx_death.gd must be registered in static_caches.gd');
  assert.equal(impDeath.staticCaches.hasClearStatic, true, 'fx_death.gd must define clear_static()');
  assert.equal(impDeath.authoredFxAllow.listed, true, 'fx_death.gd must be listed in authored_fx_allow.json');
  assert(impDeath.authoredFxAllow.count >= 1);
  assert.equal(impDeath.buildAssetsShaders.discovered, true, 'fx_death.gd must be discovered by build_assets.gd shaders');
  assert(impDeath.sourceTextChecks.matches.some(m => m.check === 'godot/fx/test/death_cut_disk_3990_check.gd'));
  assert(impDeath.godotChecks.available && impDeath.godotChecks.selected.length > 0);

  const impBattle = runImpact('godot/scenes/battle/battle.gd', { root: DEFAULT_ROOT });
  assert(impBattle.elapsedMs < 2000, `impact battle.gd took ${impBattle.elapsedMs} ms (limit < 2000 ms)`);
  assert(impBattle.reverseDependents.scenes.includes('godot/scenes/battle/battle.tscn'));
  assert(impBattle.reverseDependents.prod.some(p => p.file === 'godot/main/main.gd'));
  assert(impBattle.sourceTextChecks.matches.length >= 5, 'battle.gd must report its baselined source_text_4084 pins');
  assert.equal(impBattle.staticCaches.gpuStaticsDirectCheck, true, 'battle.gd must show direct gpu_statics_tests quit/exit check');
  assert(impBattle.godotChecks.available && impBattle.godotChecks.selected.length > 0);

  // Verify exact parity between impact's file-only check index and direct select_local_checks.selectLocalChecks()
  const directDeathSel = selectChecks.selectLocalChecks({ files: ['godot/fx/fx_death.gd'] });
  assert.deepEqual(
    impDeath.godotChecks.selected.map(x => ({ name: x.name, score: x.score })),
    directDeathSel.selected.map(x => ({ name: x.name, score: x.score })),
    'impact godotChecks must match select_local_checks.selectLocalChecks() exactly'
  );

  console.log(
    `PASS live repo smoke: outline(battle=${outBattle.elapsedMs}ms, fx_death=${outDeath.elapsedMs}ms), ` +
    `defs(${defsBp.elapsedMs}ms), callers(${callersBp.elapsedMs}ms), deps(${depsDeath.elapsedMs}ms), ` +
    `impact(fx_death=${impDeath.elapsedMs}ms, battle=${impBattle.elapsedMs}ms)`
  );
}

console.log('PASS gd_graph_tests: all synthetic fixture and live repo smoke assertions passed');
