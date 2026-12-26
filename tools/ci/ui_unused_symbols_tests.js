'use strict';
// Refs #4662. Exercise both CLI modes against an isolated, untracked project.
const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const root = fs.mkdtempSync(path.join(os.tmpdir(), 'ui-unused-'));
function write(file, text) {
  const dest = path.join(root, file);
  fs.mkdirSync(path.dirname(dest), { recursive: true });
  fs.writeFileSync(dest, text);
}

function run(strict, expectedExit) {
  const args = [require.resolve('./ui_unused_symbols'), '--root', root];
  if (strict) args.push('--strict');
  const result = spawnSync(process.execPath, args, { encoding: 'utf8' });
  assert.equal(result.status, expectedExit, result.stderr || result.stdout);
  return JSON.parse(result.stdout);
}

try {
  const kit = 'godot/ui/theme/kit.gd';
  write(kit, `extends Node
signal confirmed
static func shared(): pass
func by_type(): pass
func by_call(): pass
func deferred(): pass
func callback(): pass
func by_constant(): pass
func scene_target(): pass
func from_theme(): pass
func from_harness(): pass
func from_unknown_owner(): pass
func inherited(): pass
func local_handler(): pass
func bound(value): pass
func later(): pass
func _ready():
    confirmed.connect(local_handler)
    confirmed.connect(bound.bind(true))
    later.call_deferred()
`);
  write('godot/ui/test/kit_check.gd', `extends SceneTree
const Active := preload("res://ui/theme/kit.gd")
const METHOD := &"by_constant"
var kit: Active
func _initialize():
    Active.shared()
    var loaded := preload("res://ui/theme/kit.gd")
    loaded.shared()
    kit = Active.new()
    kit.by_type()
    kit.call(&"by_call")
    kit.call_deferred('deferred')
    kit.confirmed.connect(Callable(
        kit, &"callback"))
    kit.call(METHOD)
    get_root().get_child(0).from_unknown_owner()
func helper_only_in_test(): pass
`);
  write('godot/ui/child.gd', 'extends "res://ui/theme/kit.gd"\nfunc _ready(): inherited()');
  write('godot/main.tscn', '[connection signal="pressed" from="OK" to="." method="scene_target"]');
  write('godot/styles.tres', 'metadata/method = &"from_theme"');
  write('tools/harness.js', 'assert(source.includes("from_harness"));');
  const clean = run(true, 0);
  assert.equal(clean.helpers, 14);
  assert.deepEqual(clean.candidates, []);

  // A nested type belongs to a different script. A receiver name in a
  // different scope can also refer to something other than its first owner.
  write('godot/ui/layer.gd', `extends Node
func set_ship_live(): pass
func via_untyped(): pass
func via_builtin(): pass
func via_loop(): pass
func via_param(): pass
func via_lambda(): pass
`);
  write('godot/ui/hud.gd', 'extends Node\nconst PlateLayer := preload("res://ui/layer.gd")');
  write('godot/test/owners.gd', `extends SceneTree
const HUD := preload("res://ui/hud.gd")
func first():
    var row := HUD.new()
    var child: HUD
    var item := HUD.new()
    var widget := HUD.new()
    var target := HUD.new()
func second(
    layer: HUD.PlateLayer,
    widget,
    items: Array
):
    var plates: HUD.PlateLayer = layer
    plates.set_ship_live()
    var row = layer
    row.via_untyped()
    var child: Node = layer
    child.call_deferred("via_builtin")
    for item in items:
        item.via_loop()
    Callable(widget, &"via_param").call()
    items.map(func(target): target.via_lambda())
`);
  assert.deepEqual(run(false, 0).candidates, []);
  assert.equal(run(true, 0).unused, 0);

  // The active kit's calls must not mask these namesakes. Comments, string
  // examples and longer identifiers do not rescue the planted dead function.
  const other = 'godot/ui/theme/other.gd';
  write(other, `extends Node
static func shared(): pass
func by_type(): pass
func callback(): pass
func planted_dead(): pass
# planted_dead()
const EXAMPLE := "func pretend(): planted_dead()"
func _ready(): _planted_dead()
func _planted_dead(): pass
`);
  const report = run(false, 0);
  assert.deepEqual(report.candidates, ['shared', 'by_type', 'callback', 'planted_dead']
    .map((name, i) => ({ file: other, line: i + 2, name })));
  assert.equal(report.unused, 4);
  assert.deepEqual(run(true, 1), report);

  write('godot/test/reused_names.gd', `extends SceneTree
const A := preload("res://ui/theme/kit.gd")
const B := preload("res://ui/theme/other.gd")
func first():
    var item := B.new()
    item.by_type()
    item.call("callback")
    B.shared()
func second():
    var item := A.new()
    item.by_type()
`);
  assert.deepEqual(run(false, 0).candidates, [{ file: other, line: 5, name: 'planted_dead' }]);
  console.log('PASS ui_unused_symbols: active references, planted dead helpers and both exit modes');
} finally {
  fs.rmSync(root, { recursive: true, force: true });
}
