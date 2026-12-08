'use strict';

const assert = require('node:assert/strict');
const { scan } = require('./authored_fx_lint');
const file = 'godot/fx/layers/new_layer.gd';

const plain = `extends Node3D
# preload("res://fx/bakes/unused.png")
func play() -> void:
\tvar note := 'load("res://fx/bakes/unused.png")'
\tvar quad := QuadMesh.new()
\tvar gpu := GPUParticles3D.new()
\tgpu.draw_pass_1 = quad
\tgpu.draw_pass_2 = null
`;
assert.deepEqual(scan(file, plain), [
  { file, line: 5, function: 'play', shape: 'QuadMesh' },
  { file, line: 7, function: 'play', shape: 'GPUParticles3D draw_pass_1' },
]);
assert.deepEqual(scan('godot/ui/new_layer.gd', plain), []);
assert.deepEqual(scan('godot/world/hex_draw.gd', plain), []);

const authored = `extends Node3D
const FLIPBOOK := "res://fx/bakes/meridian_flipbook.png"
func play() -> void:
\tvar quad := QuadMesh.new()
\tvar material := StandardMaterial3D.new()
\tmaterial.albedo_texture = preload(FLIPBOOK)
`;
assert.deepEqual(scan(file, authored), []);
assert.deepEqual(scan(file, authored.replace('preload(FLIPBOOK)', 'preload("res://fx/bakes/meridian_flipbook.png")')), []);
assert.equal(scan(file, authored.replace('preload(FLIPBOOK)', 'null')).length, 2);

console.log('PASS: authored_fx_lint rejects a new plain layer and accepts an authored flipbook');
