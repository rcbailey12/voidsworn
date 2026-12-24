'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { affectsTree, allowKey, filesToCheck, overBudget, scan, scanFiles } = require('./authored_fx_lint');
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
for (const dir of ['world', 'render', 'ui/campaign']) {
  assert.deepEqual(scan(`godot/${dir}/new_layer.gd`, plain).map(h => h.shape), ['QuadMesh', 'GPUParticles3D draw_pass_1']);
}
assert.deepEqual(scan('godot/render/board.gd', 'func _hex_mesh():\n\tvar st := SurfaceTool.new()\n\treturn ArrayMesh.new()'), []);
assert.deepEqual(scan('godot/render/shaders/board_fill.gdshader', 'shader_type spatial; void fragment() { ALBEDO = vec3(1.0); }'), []);
assert.deepEqual(scan('godot/render/shaders/board_fill.tres', '[gd_resource type="ShaderMaterial" format=3]\n[resource]\n'), []);
assert.deepEqual(
  scan('godot/render/shaders/board_fill.tres', '[gd_resource type="ShaderMaterial" format=3]\n[sub_resource type="SphereMesh" id="2"]\n[resource]\n').map(h => h.shape),
  ['SphereMesh'],
);
assert.equal(scan('godot/render/shaders/new_fx.gdshader', 'shader_type spatial; void fragment() { ALBEDO = vec3(1.0); }').length, 1);
assert.equal(scan('godot/render/shaders/new_fx.tres', '[gd_resource type="ShaderMaterial" format=3]\n[resource]\n').length, 1);
assert.deepEqual(scan('godot/ui/campaign/map3d.gd', 'func _torus(): return TorusMesh.new()'), []);
assert.deepEqual(scan('godot/ui/campaign/map3d.gd', 'func _draw_overlay():\n\tdraw_rect(rect, color)'), []);
assert.equal(scan('godot/ui/campaign/map3d.gd', 'func wake():\n\tdraw_rect(rect, color)').length, 1);
assert.deepEqual(scan('godot/world/nebula_wake.gd', 'func _field():\n\t_field_mat = ShaderMaterial.new()'), []);
assert.equal(scan('godot/world/nebula_wake.gd', 'func _field():\n\tvar q := QuadMesh.new()').length, 1);
assert.equal(scan('godot/world/nebula_wake.gd', 'func draw_visible():\n\tvar m := ShaderMaterial.new()').length, 1);

const authored = `extends Node3D
const FLIPBOOK := "res://fx/bakes/meridian_flipbook.png"
func play() -> void:
\tvar quad := QuadMesh.new()
\tvar material := StandardMaterial3D.new()
\tmaterial.albedo_texture = preload(FLIPBOOK)
\tquad.material = material
`;
assert.deepEqual(scan(file, authored), []);
assert.deepEqual(scan(file, authored.replace('preload(FLIPBOOK)', 'preload("res://fx/bakes/meridian_flipbook.png")')), []);
assert.equal(scan(file, authored.replace('preload(FLIPBOOK)', 'null')).length, 2);

assert.deepEqual(scan(file, authored + 'func unrelated():\n\tvar raw := QuadMesh.new()\n').map(h => h.function), ['unrelated']);
assert.deepEqual(scan(file, authored.replace('quad.material = material', 'var unrelated_quad := QuadMesh.new()'))
  .map(h => h.shape), ['QuadMesh', 'QuadMesh']);
assert.deepEqual(scan(file, 'const UNUSED = preload("res://fx/art.png")\nfunc play():\n\tvar q := QuadMesh.new()')
  .map(h => h.shape), ['QuadMesh']);
assert.deepEqual(scan(file, authored.replace('quad.material = material', 'quad = QuadMesh.new()\n\tquad.material = material'))
  .map(h => h.line), [4]);

const flipbook = `const CARD := """
shader_type spatial;
""" + COMMON + """
uniform sampler2D atlas : source_color;
uniform sampler2D unused;
void fragment() { ALBEDO = texture(atlas, UV).rgb; }
"""
static func card_material(fx, maps: Dictionary) -> ShaderMaterial:
\tvar m := fx.mat(CARD)
\tfor uniform in maps:
\t\tm.set_shader_parameter(uniform, maps[uniform])
\treturn m
const CHANNELS := {"atlas": "color", "motion": "flow", "thickness": "thickness"}
static func _path(kind: String, channel: String) -> String:
\treturn "res://fx/atlases/layer_pilots/" + "%s/%s_%s.png" % [kind, kind, channel]
static func bindings(kind: String) -> Dictionary:
\tvar out := {}
\tfor uniform in CHANNELS:
\t\tvar p := _path(kind, CHANNELS[uniform])
\t\tvar tex := load(p) as Texture2D
\t\tout[uniform] = tex
\treturn out
func draw(fx):
\tvar maps := bindings("sunward_heavy_hit")
\treturn fx.picture("core", card_material.bind(fx, maps), "core")
`;
// Reduced Sunward heavy-hit layer from pilot.gd, keeping its bake path and
// bindings -> card_material -> picture chain.
assert.deepEqual(scan(file, flipbook), []);
const noBinding = flipbook.replace('out[uniform] = tex', 'out[uniform] = null');
assert.ok(scan(file, noBinding).some(h => h.shader === 'CARD'));
assert.ok(scan(file, noBinding).some(h => h.shape === 'fx.picture (CARD)'));
const wrongUniform = flipbook.replace('"atlas": "color"', '"unused": "color"');
assert.ok(scan(file, wrongUniform).some(h => h.shader === 'CARD'));
const split = flipbook + `func raw(fx):
\treturn fx.picture("raw", card_material.bind(fx, {"atlas": null}), "raw")
`;
assert.deepEqual(scan(file, split).map(h => [h.function, h.shape]), [['raw', 'fx.picture (CARD)']]);

const shaderFile = 'godot/fx/layers/shared.gd';
const declarations = flipbook.split('static func card_material')[0];
const mixed = declarations + `const RAW := "shader_type particles; void process() { COLOR = vec4(1.0); }"
const FLIPBOOK := "res://fx/atlases/layer_pilots/sunward/color.png"
func make(fx):
\tvar m := fx.mat(CARD)
\tm.set_shader_parameter("atlas", load(FLIPBOOK))
\treturn m
func raw(fx):
\tvar n := fx.mat(RAW)
\tn.set_shader_parameter("atlas", load(FLIPBOOK))
\treturn n
`;
assert.deepEqual(scan(file, mixed).map(h => h.shape), ['inline shader RAW', 'fx.mat (RAW)']);
// Artoo on 4df64782: a mask a script writes (godot/fx/textures/make_kit.py) is code-drawn, not authored; the baked
// flipbook beside it still passes.
const baked = declarations + `const FLIPBOOK := "res://fx/atlases/layer_pilots/sunward/color.png"
func make(fx):
\tvar m := fx.mat(CARD)
\tm.set_shader_parameter("atlas", load(FLIPBOOK))
\treturn m
`;
assert.deepEqual(scan(file, baked), []);
const generated = baked.replace('res://fx/atlases/layer_pilots/sunward/color.png', 'res://fx/textures/beam_flow.png');
assert.deepEqual(scan(file, generated).map(h => h.shape), ['inline shader CARD', 'fx.mat (CARD)']);
const sceneGenerated = `[gd_scene format=3]
[ext_resource type="Texture2D" path="res://fx/textures/beam_flow.png" id="1"]
[sub_resource type="StandardMaterial3D" id="2"]
albedo_texture = ExtResource("1")
[sub_resource type="QuadMesh" id="3"]
material = SubResource("2")
[node name="Card" type="MeshInstance3D"]
mesh = SubResource("3")
`;
assert(scan('godot/fx/layers/new_card.tscn', sceneGenerated).length > 0, 'a scene card on a generated mask fails');
assert.deepEqual(scan('godot/fx/layers/new_card.tscn', sceneGenerated.replace('res://fx/textures/beam_flow.png',
  'res://fx/atlases/layer_pilots/sunward/color.png')), []);
const caller = `const SH := preload("res://fx/layers/shared.gd")
func make(fx):
\tvar m := fx.mat(SH.CARD)
\tm.set_shader_parameter("atlas", load("res://fx/color.png"))
\treturn m
`;
const crossFile = scanFiles(new Map([[shaderFile, declarations], [file, caller]]));
assert.deepEqual([...crossFile.values()], [[], []]);

const manual = `func draw():
\tvar code := "shader_type canvas_item; uniform sampler2D image; void fragment() { COLOR = texture(image, UV); }"
\tvar s := Shader.new()
\ts.code = code
\tvar m := ShaderMaterial.new()
\tm.shader = s
\tm.set_shader_parameter("image", load("res://fx/color.webp"))
`;
assert.deepEqual(scan(file, manual), []);
assert.deepEqual(scan(file, manual.replace('texture(image, UV)', 'vec4(1.0)')).map(h => h.shape),
  ['inline shader code', 'ShaderMaterial']);

const cached = `const HULL := preload("res://fx/fx_hull.gd")
const CUT = "shader_type spatial; uniform sampler2D iron; void fragment() { ALBEDO = texture(iron, UV).rgb; }"
func cut_material():
\tvar m := ShaderMaterial.new()
\tm.shader = HULL.shared_shader(CUT, "cut")
\tm.set_shader_parameter("iron", preload("res://fx/color.webp"))
`;
assert.deepEqual(scan(file, cached), []);
assert.deepEqual(scan(file, cached.replace('set_shader_parameter("iron"', 'set_shader_parameter("unused"')).map(h => h.shape),
  ['inline shader CUT', 'ShaderMaterial']);
assert.deepEqual(scan(file, cached.replace('res://fx/fx_hull.gd', 'res://fx/fake.gd')).map(h => h.shape),
  ['inline shader CUT', 'ShaderMaterial']);

// Issue 4106: FxAtlasStock.fetch() counts as a texture load when traced to an authored
// texture path, while generated masks, non-authored paths, wrong scripts and un-backed shaders fail.
const stockBaked = declarations + `const ATLAS_STOCK := preload("res://fx/fx_atlas_stock.gd")
const FLIPBOOK := "res://fx/atlases/layer_pilots/sunward/color.png"
func make(fx):
\tvar m := fx.mat(CARD)
\tm.set_shader_parameter("atlas", ATLAS_STOCK.fetch(FLIPBOOK, "sunward"))
\treturn m
`;
assert.deepEqual(scan(file, stockBaked), []);
assert.deepEqual(
  scan(file, 'const ATLAS_STOCK := preload("res://fx/fx_atlas_stock.gd")\n' +
    flipbook.replace('load(p) as Texture2D', 'ATLAS_STOCK.fetch(p, "sunward")')),
  [],
);
assert.deepEqual(
  scan(file, stockBaked.replace('res://fx/atlases/layer_pilots/sunward/color.png', 'res://fx/textures/beam_flow.png'))
    .map(h => h.shape),
  ['inline shader CARD', 'fx.mat (CARD)'],
);
assert.deepEqual(
  scan(file, stockBaked.replace('res://fx/atlases/layer_pilots/sunward/color.png', 'res://fx/data/not_a_texture.json'))
    .map(h => h.shape),
  ['inline shader CARD', 'fx.mat (CARD)'],
);
assert.deepEqual(
  scan(file, stockBaked.replace('res://fx/fx_atlas_stock.gd', 'res://fx/fake_stock.gd')).map(h => h.shape),
  ['inline shader CARD', 'fx.mat (CARD)'],
);
assert.deepEqual(
  scan(file, stockBaked.replace('set_shader_parameter("atlas"', 'set_shader_parameter("unused"')).map(h => h.shape),
  ['inline shader CARD', 'fx.mat (CARD)'],
);
const stockUnbacked = stockBaked + `const RAW := "shader_type spatial; void fragment() { ALBEDO = vec3(1.0); }"
func raw(fx):
\tvar n := fx.mat(RAW)
\tn.set_shader_parameter("atlas", ATLAS_STOCK.fetch(FLIPBOOK, "sunward"))
\treturn n
`;
assert.deepEqual(scan(file, stockUnbacked).map(h => h.shape), ['inline shader RAW', 'fx.mat (RAW)']);

const meshLayer = `const MESH = preload("res://fx/meshes/baked_mesh.tres")
const FINISH = "shader_type spatial; void fragment() { ALBEDO = vec3(1.0); }"
func draw(fx):
\tvar item := MeshInstance3D.new()
\titem.mesh = MESH
\titem.material_override = fx.mat(FINISH)
`;
assert.deepEqual(scan(file, meshLayer), []);
assert.ok(scan(file, meshLayer.replace('item.mesh = MESH', 'other.mesh = MESH')).some(h => h.shader === 'FINISH'));
const packedLayer = meshLayer.replace('baked_mesh.tres', 'baked.glb').replace(
  'var item := MeshInstance3D.new()\n\titem.mesh = MESH',
  'var group := MESH.instantiate()\n\tvar item := group.get_node("Shape") as MeshInstance3D');
assert.deepEqual(scan(file, packedLayer), []);

const scene = `[gd_scene]
[ext_resource type="Texture2D" path="res://fx/art.png" id="1"]
[sub_resource type="StandardMaterial3D" id="2"]
albedo_texture = ExtResource("1")
[sub_resource type="QuadMesh" id="3"]
material = SubResource("2")
[sub_resource type="SphereMesh" id="4"]
[node name="Authored" type="MeshInstance3D"]
mesh = SubResource("3")
[node name="Raw" type="MeshInstance3D"]
mesh = SubResource("4")
`;
assert.deepEqual(scan('godot/fx/mixed.tscn', scene).map(h => h.shape), ['SphereMesh']);

const meridian = fs.readFileSync(path.join(__dirname, 'fixtures/authored_fx_meridian_a70d7bb0.gd.txt'), 'utf8');
const meridianHits = scan('godot/fx/layers/meridian.gd', meridian);
assert.ok(meridianHits.some(h => h.shader === 'GAP'), 'Meridian a70d7bb0 must name GAP');
assert.ok(meridianHits.some(h => h.shape === 'fx.picture (GAP)'), 'Meridian a70d7bb0 must name the raw picture');
assert.ok(meridianHits.some(h => h.shape === 'SPARKS.spray'), 'Meridian a70d7bb0 must name the spark call');
const gap = meridianHits.find(h => h.shader === 'GAP');
assert.notEqual(allowKey(gap), allowKey({ file: gap.file, function: gap.function }));

const mesh = 'func single():\n\tvar mesh := QuadMesh.new()';
const meshAllow = [{ file, function: 'single', shapes: { QuadMesh: 1 } }];
assert.deepEqual(overBudget(scan(file, mesh), meshAllow), []);
assert.equal(overBudget(scan(file, mesh + '; var other := QuadMesh.new()'), meshAllow).length, 1);
assert.equal(overBudget(scan(file, mesh.replace('QuadMesh', 'SphereMesh')), meshAllow).length, 1);
assert.equal(overBudget(scan(file, mesh + '\n\tdraw_mesh(other, texture)'), meshAllow).length, 1);
assert.deepEqual(scan(file, 'func show():\n\tdraw_mesh(preload("res://fx/card.glb"), null)'), []);
const raw = 'const RAW = "shader_type spatial; void fragment() { if (kind == 1) { } }"';
const shaderAllow = [{ file, shader: 'RAW', shapes: { 'inline shader RAW': 1, 'shader kind kind==1': 1 } }];
assert.deepEqual(overBudget(scan(file, raw), shaderAllow), []);
assert.deepEqual(overBudget(scan(file, raw.replace('kind == 1', 'kind == 1 || kind == 2')), shaderAllow).map(h => h.shape),
  ['shader kind kind==2']);

// Refs #4225: step() and smoothstep() kind selectors are tracked alongside comparisons.
const stepRaw = 'const STEP_RAW = "shader_type spatial; void fragment() { float a = step(2.5, jet_kind); float b = smoothstep(0.5, 1.5, kind); float c = step(0.5, UV.x); }"';
assert.deepEqual(
  scan(file, stepRaw).map(h => h.shape),
  ['inline shader STEP_RAW', 'shader kind step(2.5,jet_kind)', 'shader kind smoothstep(0.5,1.5,kind)'],
);
const stepAllow = [{
  file, shader: 'STEP_RAW',
  shapes: { 'inline shader STEP_RAW': 1, 'shader kind step(2.5,jet_kind)': 1, 'shader kind smoothstep(0.5,1.5,kind)': 1 },
}];
assert.deepEqual(overBudget(scan(file, stepRaw), stepAllow), []);
assert.deepEqual(
  overBudget(scan(file, stepRaw.replace('UV.x)', 'UV.x); float d = step(3.5, jet_kind)')), stepAllow).map(h => h.shape),
  ['shader kind step(3.5,jet_kind)'],
);

// Refs #4225: fx.ring() and fx.spark() call sites are tracked against the baseline allowlist.
const ringSpark = `func burst(fx):
\t# fx.ring(ignored)
\tvar note := "fx.spark(ignored)"
\tfx.ring(p, n, t, 0.5)
\tfx.spark(p, t, 0.4)
`;
assert.deepEqual(scan(file, ringSpark).map(h => [h.function, h.shape]), [['burst', 'fx.ring'], ['burst', 'fx.spark']]);
const ringAllow = [{ file, function: 'burst', shapes: { 'fx.ring': 1 } }];
assert.deepEqual(overBudget(scan(file, ringSpark), ringAllow).map(h => h.shape), ['fx.spark']);
assert.deepEqual(
  overBudget(scan(file, 'func burst(fx):\n\tfx.ring(a)\n\tfx.ring(b)\n'), ringAllow).map(h => h.shape),
  ['fx.ring'],
);

// Refs #4225: per-branch uber-shader check rejects untextured sibling branches even when one branch samples an authored texture.
const uberWrap = body => `const UBER := """
shader_type spatial;
uniform sampler2D atlas : source_color;
uniform sampler2D depth_tex : hint_depth_texture;
uniform int kind = 0;
void fragment() {
${body}
}
"""
func make(fx):
\tvar m := fx.mat(UBER)
\tm.set_shader_parameter("atlas", load("res://fx/atlases/layer_pilots/sunward/color.png"))
\treturn m
`;
assert.deepEqual(
  scan(file, uberWrap('if (kind == 0) { ALBEDO = texture(atlas, UV).rgb; } else if (kind == 1) { ALBEDO = vec3(1.0); }')).map(h => h.shape),
  ['shader branch kind==1 (no texture sample)'],
);
assert.deepEqual(
  scan(file, uberWrap('if (kind == 0) { ALBEDO = texture(atlas, UV).rgb; } else { ALBEDO = vec3(1.0); }')).map(h => h.shape),
  ['shader branch else (no texture sample)'],
);
assert.deepEqual(
  scan(file, uberWrap('switch (kind) { case 0: ALBEDO = texture(atlas, UV).rgb; break; case 1: ALBEDO = vec3(1.0); break; }')).map(h => h.shape),
  ['shader branch case 1 (no texture sample)'],
);
assert.deepEqual(
  scan(file, uberWrap('if (kind == 1) { ALBEDO = vec3(1.0); return; } ALBEDO = texture(atlas, UV).rgb;')).map(h => h.shape),
  ['shader branch kind==1 (no texture sample)'],
);
assert.deepEqual(
  scan(file, uberWrap('vec3 c = vec3(1.0); if (kind == 0) { c = texture(atlas, UV).rgb; } ALBEDO = c;')).map(h => h.shape),
  ['shader branch fallthrough (no texture sample)'],
);
assert.deepEqual(
  scan(file, uberWrap('float z = texture(depth_tex, SCREEN_UV).r; if (kind == 0) { ALBEDO = texture(atlas, UV).rgb; } else { ALBEDO = vec3(z); }')).map(h => h.shape),
  ['shader branch else (no texture sample)'],
);
// Nested untextured else inside a sampling outer arm and textured/procedural ternary must fail.
assert.deepEqual(
  scan(file, uberWrap('if (kind >= 0) { if (kind == 0) { ALBEDO = texture(atlas, UV).rgb; } else { ALBEDO = vec3(1.0); } } else { ALBEDO = texture(atlas, UV * 2.0).rgb; }')).map(h => h.shape),
  ['shader branch else (no texture sample)'],
);
assert.deepEqual(
  scan(file, uberWrap('ALBEDO = (kind == 0) ? texture(atlas, UV).rgb : vec3(1.0);')).map(h => h.shape),
  ['shader branch ternary (no texture sample)'],
);
assert.deepEqual(
  scan(file, uberWrap('vec3 c = kind == 1 ? vec3(0.5) : texture(atlas, UV).rgb; ALBEDO = c;')).map(h => h.shape),
  ['shader branch ternary (no texture sample)'],
);
// Precision-qualified helper sampling atlas works and else-if is not misparsed as a function definition.
const qualifiedHelper = `const UBER_H := """
shader_type spatial;
uniform sampler2D atlas : source_color;
uniform int kind = 0;
highp vec3 sample_it(vec2 uv) { return texture(atlas, uv).rgb; }
void fragment() {
\tif (kind == 0) { ALBEDO = sample_it(UV); }
\telse if (kind == 1) { ALBEDO = vec3(1.0); }
\telse { ALBEDO = sample_it(UV * 0.5); }
}
"""
func make(fx):
\tvar m := fx.mat(UBER_H)
\tm.set_shader_parameter("atlas", load("res://fx/atlases/layer_pilots/sunward/color.png"))
\treturn m
`;
assert.deepEqual(scan(file, qualifiedHelper).map(h => h.shape), ['shader branch kind==1 (no texture sample)']);
// Positive uber-shader guards: unconditional sample before branch, all branches sampling, balanced ternary, or discard-only guard pass cleanly.
assert.deepEqual(
  scan(file, uberWrap('vec3 base = texture(atlas, UV).rgb; if (kind == 0) { ALBEDO = base; } else { ALBEDO = base * 2.0; }')),
  [],
);
assert.deepEqual(
  scan(file, uberWrap('ALBEDO = (kind == 0) ? texture(atlas, UV).rgb : texture(atlas, UV * 2.0).rgb;')),
  [],
);
assert.deepEqual(
  scan(file, uberWrap('if (kind == 0) { ALBEDO = texture(atlas, UV).rgb; } else { ALBEDO = texture(atlas, UV * 2.0).rgb; }')),
  [],
);
assert.deepEqual(
  scan(file, uberWrap('if (UV.x < 0.01) { discard; } ALBEDO = texture(atlas, UV).rgb;')),
  [],
);

assert.equal(scan('godot/world/new_sky.gdshader', 'shader_type sky; void sky() { COLOR = vec3(1.0); }').length, 1);
const audio = 'godot/audio/new_cue.gd';
const playback = 'func play():\n\tplayer.stream = preload("res://audio/clips/take.ogg")\n\tplayer.pitch_scale += randf()';
assert.deepEqual(scan(audio, playback), []);
assert.deepEqual(scan(audio, playback + '\n\t# AudioStreamGenerator.new()'), []);
assert.equal(scan(audio, playback.replace('/clips/', '/synth/'))[0].rule, '8.5a');
assert.deepEqual(scan(audio, 'const CUES := {"sting": {"synth": ["sting.ogg"]}}').map(h => h.shape), ['synth cue table']);
const generator = 'func play():\n\tvar gen := AudioStreamGenerator.new()\n\tgen.push_frame(Vector2(sin(phase), randf()))';
assert.deepEqual(scan(audio, generator).map(h => [h.rule, h.shape]), [
  ['8.5a', 'AudioStreamGenerator.new'], ['8.5a', 'push_frame'], ['8.5a', 'sample sin'], ['8.5a', 'sample randf'],
]);
const table = 'godot/audio/cues.json';
assert.deepEqual(scan(table, JSON.stringify({ cue: { synth: [], layers: [{ s: 'hit' }] } })), []);
assert.deepEqual(scan(table, JSON.stringify({ cue: { synth: ['a.ogg'], variants: { test: { layers: [{ syn: 1 }] } } } }))
  .map(h => h.shape), ['synth take "a.ogg"', 'synth layer']);

// Audit Dec 8: a main push pins main to HEAD itself, and cancelled main runs can skip pushes, so on main the lint
// checks every effect file, not only the last push's (Artoo on PR 3391).
{
  const os = require('node:os');
  const { execFileSync } = require('node:child_process');
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'fx-lint-main-'));
  const git = (...args) => execFileSync('git', args, { cwd: root, encoding: 'utf8', windowsHide: true }).trim();
  const commit = message => git('-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.test', '-c', 'commit.gpgsign=false',
    'commit', '-qm', message);
  const older = 'godot/fx/layers/older_layer.gd';
  try {
    git('init', '-q');
    git('config', 'core.autocrlf', 'false');
    for (const name of [older, file]) {
      fs.mkdirSync(path.join(root, path.dirname(name)), { recursive: true });
      fs.writeFileSync(path.join(root, name), 'extends Node3D\n');
      git('add', '.');
      commit('Push ' + name);
    }
    assert.deepEqual(filesToCheck(root, false, git('rev-parse', 'HEAD')), [file, older].sort());
    assert.deepEqual(filesToCheck(root, false, git('rev-parse', 'HEAD^')), [file]);

    // Issue 4361: on a PR the whole tree is checked once any effect, audio, shader or rule file changes. Here the PR
    // edits only the caller, which stops binding the bake, so the finding lands in the unchanged shader file.
    const tools = 'contrib/opus/tools';
    const caller = 'godot/fx/layers/caller.gd', shader = 'godot/fx/layers/shared.gdshader';
    const put = (name, text) => {
      fs.mkdirSync(path.join(root, path.dirname(name)), { recursive: true });
      fs.writeFileSync(path.join(root, name), text);
    };
    for (const name of ['authored_fx_lint.js', 'ci_diff_base.js']) put(tools + '/' + name, fs.readFileSync(path.join(__dirname, name)));
    put(tools + '/authored_fx_allow.json', '[]');
    put(shader, 'shader_type spatial;\nuniform sampler2D atlas : source_color;\nvoid fragment() { ALBEDO = texture(atlas, UV).rgb; }\n');
    const bound = `const CARD := preload("res://fx/layers/shared.gdshader")
func make():
\tvar m := ShaderMaterial.new()
\tm.shader = CARD
\tm.set_shader_parameter("atlas", preload("res://fx/atlases/layer_pilots/sunward/color.png"))
\treturn m
`;
    put(caller, bound);
    put('notes.md', 'one\n');
    git('add', '.');
    commit('Main');
    const main = git('rev-parse', 'HEAD');
    const lint = (...args) => {
      const r = require('node:child_process').spawnSync(process.execPath, [path.join(root, tools, 'authored_fx_lint.js'), ...args],
        { cwd: root, encoding: 'utf8', windowsHide: true, env: { ...process.env, CI_PLAN_MAIN: main } });
      return { code: r.status, text: r.stdout + r.stderr };
    };
    put('notes.md', 'two\n');
    git('add', '.');
    commit('Docs only');
    assert.match(lint().text, /^PASS: authored_fx_lint \(0 changed/);
    assert.match(lint('--all').text, /^PASS: authored_fx_lint \(whole tree, 4 /);
    put(caller, bound.replace(/^\tm\.set_shader_parameter.*\n/m, ''));
    git('add', '.');
    commit('Unbind the bake');
    assert.deepEqual(filesToCheck(root, false, main), [caller]);
    const failed = lint();
    assert.equal(failed.code, 1, failed.text);
    assert.ok(failed.text.includes(shader + ':'), 'the unchanged shader file is reported: ' + failed.text);
    assert.equal(lint('--all').code, 1);
    // Deleting the caller, or editing only the allow list, checks the tree too.
    git('rm', '-q', caller);
    commit('Delete the caller');
    assert.deepEqual(filesToCheck(root, false, main), [caller]);
    assert.equal(lint().code, 1);
    git('reset', '-q', '--hard', main);
    put(tools + '/authored_fx_allow.json', '[ ]');
    git('add', '.');
    commit('Allow list');
    assert.deepEqual(filesToCheck(root, false, main), [tools + '/authored_fx_allow.json']);
    assert.match(lint().text, /whole tree/);
    // R8 on PR 4364: a picture script that starts to draw the bake turns the unchanged effects into findings.
    git('reset', '-q', '--hard', main);
    const maker = 'godot/fx/atlases/layer_pilots/sunward/make_kit.py';
    put(maker, "im.save(ROOT / 'other.png')\n");
    git('add', '.');
    commit('Picture script');
    assert.equal(lint().code, 0);
    const scripted = git('rev-parse', 'HEAD');
    put(maker, "im.save(ROOT / 'color.png')\n");
    git('add', '.');
    commit('Draw the bake');
    assert.deepEqual(filesToCheck(root, false, scripted), [maker]);
    const drawn = lint();
    assert.equal(drawn.code, 1, drawn.text);
    assert.ok(drawn.text.includes(shader + ':') && drawn.text.includes(caller + ':'), 'both unchanged files are reported: ' + drawn.text);
    for (const name of [maker, 'godot/world/sky/make_sky.py', 'godot/render/make_x.py', 'godot/ui/campaign/make_x.py']) assert.ok(affectsTree(name), name);
    for (const name of ['godot/fx/textures/kit.py', 'godot/fx/remake_kit.py', 'godot/story/make_x.py', 'tools/make_kit.py', 'godot/fx/make_kit.md']) assert.ok(!affectsTree(name), name);
    // The standing row always asks for the whole tree.
    const row = require('./run_all_checks').buildChecks([]).find(c => c.name === 'authored_fx_lint');
    assert.deepEqual([row.args, row.gate], [['--all'], true]);
  } finally { fs.rmSync(root, { recursive: true, force: true }); }
}

console.log('PASS: authored_fx_lint rejects Meridian GAP and SPARKS.spray, rejects mixed raw layers, and accepts the baked Pilot layer');
