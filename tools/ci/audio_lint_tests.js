'use strict';
const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
const { load, inspect, audit, STEREO_2D, STEREO_PINS } = require('./audio_lint');

const run = spawnSync(process.execPath, [require.resolve('./audio_lint')], { encoding: 'utf8', windowsHide: true });
assert.equal(run.status, 0, run.stderr);
assert.match(run.stdout, /PASS audio_lint/);

// Use the real catalog and production references. Never edit a checkout or import audio.
const live = load();
// Cache real 312-byte headers after the live CLI run so repeated fault probes stay fast.
const rawHeaders = new Map([...live.files].map(file => [file, live.header(file)]));
const cached = { ...live, header: file => rawHeaders.get(file) || live.header(file) };
// Exercise the boundary even if a cleanup has already beaten a committed limit.
const limits = Object.fromEntries(Object.entries(inspect(live).items).map(([k, list]) => [k, list.length]));
let faults = 0;
function cloneInput(change) {
  const cues = JSON.parse(live.cues), index = JSON.parse(live.index);
  const input = { ...cached, files: new Set(live.files), references: new Set(live.references), calls: [...live.calls] };
  change(cues, index, input);
  if (input.cues === live.cues) input.cues = JSON.stringify(cues);
  if (input.index === live.index) input.index = JSON.stringify(index);
  return input;
}
function plant(change, pattern) {
  assert.throws(() => audit(cloneInput(change), limits), pattern);
  faults++;
}
function mutateHeaders(input, edits) {
  for (const file of Object.keys(edits)) assert.ok(input.files.has(file), 'unknown clip file ' + file);
  const base = input.header;
  input.header = file => {
    const fn = edits[file];
    if (!fn) return base(file);
    const copy = Buffer.from(base(file));
    const replaced = fn(copy, 27 + copy[26]);
    return replaced === undefined ? copy : replaced;
  };
}

plant((c, i, a) => a.files.delete(i[c.ui_click.layers[0].s][0]), /missing clip file/);
plant((c, i, a) => a.files.add('orphan.ogg'), /unindexed clip orphan/);
plant((c, i) => { i.orphan = i.boomLow.splice(0, 1); }, /unused clip set orphan/);
plant((c, i) => i.boomLow.push(i.boomLow[0]), /duplicate take/);
plant((c, i) => { i.boomLow = []; }, /expected nonempty clip set/);
plant(c => { c.ui_click.layers[0].s = 'missing'; }, /missing clip set missing/);
plant(c => { c.gun_shell.variants['voidsworn.battery'].layers[0].s = 'missing'; }, /battery.*missing clip set/);
plant(c => { c.ui_click.bus = 'Typo'; }, /invalid bus Typo/);
plant((c, i, a) => { a.sfx = a.sfx.replace('"weapons": 1.0', '"different": 1.0'); }, /unknown audio bus weapons/);
plant((c, i, a) => { a.music += '\np.bus = "typo"'; }, /unknown audio bus typo/);
plant((c, i, a) => { a.cues = '{'; }, /cues.json:/);
plant((c, i, a) => { a.cues = '[]'; }, /expected a nonempty object/);
plant((c, i, a) => { a.cues = '{"hit":{},"h\\u0069t":{}}'; }, /duplicate key hit/);
plant((c, i, a) => { a.index = '{"set":[],"set":[]}'; }, /duplicate key set/);
plant(c => { c['bad id'] = {}; }, /invalid cue id/);
plant(c => { c.shot_pass_by = {}; }, /duplicate runtime cue/);
plant(c => { c.unused_cue = c.ui_click; }, /no production cue reference/);
plant((c, i, a) => a.calls.push({ file: 'sfx.gd', id: 'typo' }), /unknown play cue typo/);
plant(c => { c.ui_click = null; }, /ui_click: expected object/);
plant(c => { delete c.ui_click.g; }, /missing or invalid g/);
plant(c => { c.ui_click.max = 0; }, /invalid max/);
plant(c => { delete c.gun_shell.tail; }, /invalid tail/);
plant(c => { c.ui_click.layers = []; }, /nonempty layers/);
plant(c => { delete c.ui_click.layers[0].pj; }, /layers.*invalid pj/);
plant(c => { c.gun_shell.variants.typo = {}; }, /invalid variant id/);
plant(c => { c.gun_sq.variants['bogus.guns'] = c.gun_sq.variants['chorus.guns']; }, /invalid variant id/);
plant(c => { c.gun_shell.variants['chorus.guns'] = c.gun_sq.variants['chorus.guns']; }, /invalid variant id/);
plant(c => { c.gun_shell.variants = []; }, /invalid variants/);
plant(c => { c.hit.take_gain_db.typo = {}; }, /unknown mix variant/);
plant(c => { c.hit.take_gain_db[''][0] = [null]; }, /invalid trims/);
plant(c => { c.ui_click.misspelled = 1; }, /unknown.*drift \+1.*ui_click.misspelled/);
plant(c => { c.ui_click.layers[0].misspelled = 1; }, /unknown.*layers.*misspelled/);
plant(c => { c.hit.take_gain_db[''][0].boom_small_metal.length = 3; }, /<4 takes.*drift \+1.*hit=3/);
plant((c, i, a) => {
  const takes = i[c.lance_charge.variants['ithar.pulsar'].layers[0].s];
  for (const file of takes.splice(3)) a.files.delete(file);
}, /<4 takes.*drift \+1.*lance_charge:ithar.pulsar=3/);

// A standalone variant uses both fields at runtime. Neither is unread debt.
const expanded = JSON.parse(live.cues);
const layer = { ...expanded.death_bed.layers[0], s: 'wreck_deathless_j1', end_rate: 0.8 };
assert.ok(JSON.parse(live.index)[layer.s].length >= 4);
expanded.death_bed.variants = { ...expanded.death_bed.variants, deathless: { replace: true, layers: [layer] } };
assert.doesNotThrow(() => audit({ ...live, cues: JSON.stringify(expanded) }));
plant(c => { c.gun_shell.variants['voidsworn.battery'].replace = 'true'; }, /invalid replace/);
plant(c => { c.death_bed.layers[0].end_rate = 'slow'; }, /invalid end_rate/);

// A new non-combat cue tests the unread fields independently of take counts.
plant((c, i, a) => {
  c.extra = { ...c.ui_click, synth: [], pj: 0, tail: 1 };
  a.references.add('extra');
}, /synth.*drift \+1[\s\S]*pj.*drift \+1[\s\S]*idleTail.*drift \+1/);

// Model the previous ceiling one higher, even once there are no short cues.
const report = audit(live, { ...limits, short: limits.short + 1, synth: limits.synth + 1 });
assert.match(report, /<4 takes.*drift -1/);
assert.match(report, /synth.*drift -1/);

// Stereo leak lint guard (Issue #5168, cleared in Issue #5331): explicit 2D allowlist, 0 combat stereo pins, Ogg/Vorbis ID checks.
assert.equal(STEREO_2D.size, 13);
assert.equal(STEREO_PINS.size, 0);
const setCh = ch => (b, p) => { b[p + 11] = ch; };

// 1. Stereo combat takes rejected (former pinned _more_, waveh _more_, and non-_more_), plus unallowlisted 2D set.
plant((c, i, a) => mutateHeaders(a, { 'wep_sunward_hbattery_more_0.ogg': setCh(2) }), /wep_sunward_hbattery\[1\].*stereo clip not allowed/);
plant((c, i, a) => mutateHeaders(a, { 'wep_sunward_battery_waveh_more_t1.ogg': setCh(2) }), /stereo clip not allowed/);
plant((c, i, a) => mutateHeaders(a, { 'boomLow_0.ogg': setCh(2) }), /stereo clip not allowed/);
plant((c, i, a) => mutateHeaders(a, { [i[c.ui_hover.layers[0].s][0]]: setCh(2) }), /stereo clip not allowed/);

// 2. 3-channel and 0-channel clips rejected even on pinned combat triples and 2D stereo UI allowlist keys.
plant((c, i, a) => mutateHeaders(a, { 'wep_sunward_hbattery_more_0.ogg': setCh(3) }), /got 3 channels/);
plant((c, i, a) => mutateHeaders(a, { 'ui_click_switch_0.ogg': setCh(3) }), /got 3 channels/);
plant((c, i, a) => mutateHeaders(a, { 'wep_sunward_hbattery_more_0.ogg': setCh(0) }), /got 0 channels/);
plant((c, i, a) => mutateHeaders(a, { 'ui_click_switch_0.ogg': setCh(0) }), /got 0 channels/);

// 3. Malformed Ogg/Vorbis ID headers rejected (all 7 required classes plus version/segment checks).
const malformed = [
  b => b.subarray(0, 20),
  (b, p) => b.subarray(0, p + 29),
  () => Buffer.from('version https://git-lfs.github.com/spec/v1\noid sha256:0000\nsize 1234\n'),
  b => { b.write('RIFF', 0, 'latin1'); },
  (b, p) => { b.write('OpusHe', p + 1, 'latin1'); },
  (b, p) => { b[p] = 3; },
  (b, p) => { b.writeUInt32LE(1, p + 7); },
  b => { b[5] &= ~2; },
  b => { b[5] |= 1; },
  b => { b.writeUInt32LE(1, 18); },
  (b, p) => { b.writeUInt32LE(0, p + 12); },
  (b, p) => { b[p + 29] &= ~1; },
  b => { b[4] = 1; },
  b => { b[26] = 0; },
  b => { b[27] = 29; },
];
for (const corrupt of malformed) {
  plant((c, i, a) => mutateHeaders(a, { 'boomLow_0.ogg': corrupt }), /invalid Ogg\/Vorbis header/);
}

// 4. Moved pin (shifted index, injecting stereo so test stays independent of disk mono conversion)
// and different filename at pinned slot both rejected.
plant((c, i, a) => {
  const takes = i.wep_sunward_hbattery;
  [takes[0], takes[1]] = [takes[1], takes[0]];
  mutateHeaders(a, { 'wep_sunward_hbattery_more_0.ogg': setCh(2) });
}, /wep_sunward_hbattery\[0\].*stereo clip not allowed/);
plant((c, i, a) => {
  const takes = i.wep_sunward_hbattery;
  [takes[0], takes[1]] = [takes[1], takes[0]];
  mutateHeaders(a, { 'wep_sunward_hbattery_more_0.ogg': setCh(1), 'wep_sunward_hbattery_0.ogg': setCh(2) });
}, /wep_sunward_hbattery\[1\].*stereo clip not allowed/);

// 5. Same-count swap (one pinned clip converted to mono + one unpinned combat clip turned stereo) rejected.
plant((c, i, a) => mutateHeaders(a, {
  'wep_sunward_hbattery_more_0.ogg': setCh(1),
  'boomLow_0.ogg': setCh(2),
}), /boomLow\[0\].*stereo clip not allowed/);

// 6. Stereo 2D UI/ambient keys reused in combat cues, combat variants, mix maps, or built-in sfx.gd combat sets.
plant(c => { c.gun_shell.layers.push({ ...c.gun_shell.layers[0], s: 'ui_click_switch' }); },
  /ui_click_switch\[0\].*stereo clip not allowed in combat/);
plant(c => {
  const v = c.gun_shell.variants['voidsworn.battery'];
  v.layers.push({ ...v.layers[0], s: 'ui_click_switch' });
}, /ui_click_switch\[0\].*stereo clip not allowed in combat/);
plant(c => {
  const bands = c.hit.take_gain_db[''][0];
  bands.ui_click_switch = [...bands.boom_small_metal];
}, /ui_click_switch\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx = a.sfx.replace('"s": "evt_pass_by_slug"', '"s": "evt_pass_by_slug"}, {"s": "ui_click_switch"');
}, /ui_click_switch\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx = a.sfx.replace('"s": "evt_pass_by_slug"', '"s": "evt_pass_by_slug"}, {"s": \'ui_click_switch\'');
}, /ui_click_switch\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx = a.sfx.replace('"s": "evt_pass_by_slug"', '"s": "evt_pass_by_slug"}, {"s": &"ui_click_switch"');
}, /ui_click_switch\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx += '\nfunc _install_inline_combat():\n\t_cue_data["inline_combat_probe"] = {"bus": "impacts", "layers": [{"s": "ui_click_switch"}]}\n';
}, /ui_click_switch\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx += '\nconst COND_BUS_CUE := {"bus": "ui" if legacy else "weapons", "layers": [{"s": "ui_click_switch"}]}\n' +
    'func _install_cond_bus():\n\t_cue_data["cond_bus_probe"] = COND_BUS_CUE\n';
}, /ui_click_switch\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx += '\nconst ML_BUS_CUE := {\n\t"bus": "ui"\n\tif OS.is_debug_build() else "weapons",\n\t"layers": [{"s": "ui_click_switch"}]\n}\n' +
    'func _install_ml_bus():\n\t_cue_data["ml_bus_probe"] = ML_BUS_CUE\n';
}, /ui_click_switch\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx += '\nconst UI_BASE := {"bus": "ui", "layers": [{"s": "ui_click_switch"}]}\n' +
    'func _install_merged():\n\t_cue_data["merged_probe"] = UI_BASE.merged({"bus": "weapons"})\n';
}, /ui_click_switch\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx = a.sfx.replace('_cue_data["shot_pass_by"] = PASS_BY_CUE',
    '_cue_data["shot_pass_by"] = {"s": "ui_click_switch", "bus": "ui"}.merged({"bus": "weapons"}, true)');
}, /ui_click_switch\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx += '\nconst SHARED_UI := {"bus": "ui", "layers": [{"s": "ui_click_switch"}]}\n' +
    'func _install_shared():\n\t_cue_data["shared_ui_probe"] = SHARED_UI\n\t_cue_data["shared_combat_probe"] = SHARED_UI.merged({"bus": "weapons"}, true)\n';
}, /ui_click_switch\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx += '\nfunc _install_mutated_inline():\n\t_cue_data["mut_inline_probe"] = {"bus": "ui", "layers": [{"s": "ui_click_switch"}]}\n' +
    '\t_cue_data["mut_inline_probe"]["bus"] = "weapons"\n';
}, /ui_click_switch\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx += '\nconst MUT_BASE := {"bus": "ui", "layers": [{"s": "ui_click_switch"}]}\n' +
    'func _install_mut_base():\n\t_cue_data["mut_a"] = MUT_BASE\n\t_cue_data["mut_b"] = MUT_BASE\n\t_cue_data["mut_b"]["bus"] = "weapons"\n';
}, /ui_click_switch\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx = a.sfx.replace('var catalog_cues := _cue_data.duplicate()',
    'var catalog_cues := _cue_data.duplicate()\n\tcatalog_cues["combat_probe"]["bus"] = "weapons"') +
    '\nvar ALIAS_MUT := {"bus": "ui", "layers": [{"s": "ui_click_switch"}]}\n' +
    'func _install_alias_mut():\n\t_cue_data["ui_probe"] = ALIAS_MUT\n\t_cue_data["combat_probe"] = ALIAS_MUT\n';
}, /ui_click_switch\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx += '\nvar MEM_MUT := {"bus": "ui", "layers": [{"s": "ui_click_switch"}]}\n' +
    'func _install_mem_mut():\n\t_cue_data["ui_probe"] = MEM_MUT\n\t_cue_data["combat_probe"] = MEM_MUT\n\t_cue_data.combat_probe["bus"] = "weapons"\n';
}, /ui_click_switch\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx = a.sfx.replace('var catalog_cues := _cue_data.duplicate()',
    'var catalog_cues := _cue_data.duplicate()\n\tcatalog_cues.combat_probe.bus = "weapons"') +
    '\nvar MEM_ALIAS := {"bus": "ui", "layers": [{"s": "ui_click_switch"}]}\n' +
    'func _install_mem_alias():\n\t_cue_data["ui_probe"] = MEM_ALIAS\n\t_cue_data["combat_probe"] = MEM_ALIAS\n';
}, /ui_click_switch\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx = a.sfx.replace('var catalog_cues := _cue_data.duplicate()',
    'var catalog_cues := _cue_data.duplicate()\n\tcatalog_cues.get("combat_probe")["bus"] = "weapons"') +
    '\nvar GET_ALIAS := {"bus": "ui", "layers": [{"s": "ui_click_switch"}]}\n' +
    'func _install_get_alias():\n\t_cue_data["ui_probe"] = GET_ALIAS\n\t_cue_data["combat_probe"] = GET_ALIAS\n';
}, /ui_click_switch\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx = a.sfx.replace('var catalog_cues := _cue_data.duplicate()',
    'var catalog_cues := _cue_data.duplicate()\n\tvar key := "combat_probe"\n\tcatalog_cues[key]["bus"] = "weapons"') +
    '\nvar VAR_KEY_ALIAS := {"bus": "ui", "layers": [{"s": "ui_click_switch"}]}\n' +
    'func _install_var_key():\n\t_cue_data["ui_probe"] = VAR_KEY_ALIAS\n\t_cue_data["combat_probe"] = VAR_KEY_ALIAS\n';
}, /ui_click_switch\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx += '\nfunc _probe_combat_clip():\n\tvar p := AudioStreamPlayer3D.new()\n\tp.stream = clips["ui_click_switch"][0]\n\tp.bus = "weapons"\n';
}, /ui_click_switch\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx += '\nfunc _probe_single_quote_clip():\n\tvar p := AudioStreamPlayer3D.new()\n\tp.stream = clips[\'ui_click_switch\'][0]\n\tp.bus = "weapons"\n';
}, /ui_click_switch\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx += '\nfunc _probe_sn_clip():\n\tvar p := AudioStreamPlayer3D.new()\n\tp.stream = clips[&"ui_click_switch"][0]\n\tp.bus = "weapons"\n';
}, /ui_click_switch\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx += '\nfunc _probe_sn_clip_sq():\n\tvar p := AudioStreamPlayer3D.new()\n\tp.stream = clips[&\'ui_click_switch\'][0]\n\tp.bus = "weapons"\n';
}, /ui_click_switch\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx += '\nfunc _probe_get_clip():\n\tvar p := AudioStreamPlayer3D.new()\n\tp.stream = clips.get("ui_click_switch", [])[0]\n\tp.bus = "weapons"\n';
}, /ui_click_switch\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx += '\nfunc _probe_get_clip_sq():\n\tvar p := AudioStreamPlayer3D.new()\n\tp.stream = clips.get(\'ui_click_switch\', [])[0]\n\tp.bus = "weapons"\n';
}, /ui_click_switch\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx += '\nfunc _probe_get_clip_sn():\n\tvar p := AudioStreamPlayer3D.new()\n\tp.stream = clips.get(&"ui_click_switch", [])[0]\n\tp.bus = "weapons"\n';
}, /ui_click_switch\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx += '\nfunc _probe_get_clip_sn_sq():\n\tvar p := AudioStreamPlayer3D.new()\n\tp.stream = clips.get(&\'ui_click_switch\', [])[0]\n\tp.bus = "weapons"\n';
}, /ui_click_switch\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx = a.sfx.replace('_amb.bus = "ambient"', '_amb.bus = "weapons"');
}, /ambient\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx = a.sfx.replace('_amb.bus = "ambient"', '_amb.bus = "ambient" if legacy else "weapons"');
}, /ambient\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx = a.sfx.replace('_amb.bus = "ambient"', '_amb.bus = "ambient" \\\n\tif legacy else "weapons"');
}, /ambient\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx = a.sfx.replace('_amb.bus = "ambient"', '_amb.bus = "ambient"\n\tif legacy else "weapons"');
}, /ambient\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx = a.sfx.replace('_amb.bus = "ambient"', '_amb.bus = (\n\t"ambient"\n\tif legacy else "weapons"\n)');
}, /ambient\[0\].*stereo clip not allowed in combat/);
plant((c, i, a) => {
  a.sfx = a.sfx.replace('_amb = AudioStreamPlayer.new()', '_amb = AudioStreamPlayer3D.new()');
}, /ambient\[0\].*stereo clip not allowed in combat/);
for (const builtIn of ['evt_pass_by_slug', 'acid_sizzle_j1', 'shield_sputter_j1']) {
  plant((c, i, a) => mutateHeaders(a, { [i[builtIn][0]]: setCh(2) }), /stereo clip not allowed/);
}

// 7. Positive controls: 48 kHz mono combat clip, stereo 2D UI, built-in 2D UI cue,
// and missing-file ordering (missing clip fails before any header read).
assert.doesNotThrow(() => audit(cloneInput((c, i, a) => {
  mutateHeaders(a, {
    'boomLow_0.ogg': (b, p) => { b[p + 11] = 1; b.writeUInt32LE(48000, p + 12); },
    'ui_click_switch_0.ogg': setCh(2),
  });
}), limits));
assert.doesNotThrow(() => audit(cloneInput((c, i, a) => {
  a.sfx += '\nconst UI_PROBE := {\n\t"layers": [{"s": "ui_click_switch", "d": 0.0, "g": 1.0, "r": 1.0, "pj": null}],\n\t"bus": "ui"\n}\n' +
    'func _install_ui_probe():\n\t_cue_data["ui_probe_builtin"] = UI_PROBE\n\tplay("ui_probe_builtin")\n' +
    'func _probe_2d_with_if():\n\tvar p := AudioStreamPlayer.new()\n\tp.stream = clips.get(&"ui_click_switch", [])[0]\n\tp.bus = "ui"\n\tif legacy:\n\t\tpass\n';
}), limits));
let headerRead = false;
plant((c, i, a) => {
  a.files.delete(i[c.ui_click.layers[0].s][0]);
  a.header = f => { headerRead = true; return cached.header(f); };
}, /missing clip file/);
assert.equal(headerRead, false, 'missing clip file must fail before reading headers');

// 8. Deterministic seeded LCG sweep across all 22 formerly-pinned mono-fixed clips, combat clips, and all 13 stereo 2D allowlist keys.
const FORMER_PINS = [
  ['wep_sunward_hbattery', 1, 'wep_sunward_hbattery_more_0.ogg'], ['wep_directorate_laser', 1, 'wep_directorate_laser_b_more_0.ogg'],
  ['wep_directorate_turbo', 2, 'wep_directorate_turbo_more_0.ogg'], ['wep_directorate_hturbo', 1, 'wep_directorate_hturbo_more_0.ogg'],
  ['wep_flak_airburst', 1, 'wep_flak_airburst_more_0.ogg'], ['wep_directorate_picket', 1, 'wep_directorate_picket_more_0.ogg'],
  ['wep_chorus_spore_cloud', 1, 'wep_chorus_spore_cloud_more_0.ogg'], ['wep_hullbreaker_scatter', 1, 'wep_hullbreaker_scatter_more_0.ogg'],
  ['wep_chorus_spines', 1, 'wep_chorus_spines_more_0.ogg'], ['wep_ithar_shard', 1, 'wep_ithar_shard_more_0.ogg'],
  ['wep_ithar_needle', 1, 'wep_ithar_needle_more_0.ogg'], ['wep_ithar_needle', 2, 'wep_ithar_needle_more_1.ogg'],
  ['wep_eclipse_gauss_fire', 1, 'wep_eclipse_gauss_fire_ctl_more_0.ogg'], ['wep_chorus_sporeb', 1, 'wep_chorus_sporeb_more_0.ogg'],
  ['imp_metal_light', 1, 'imp_metal_light_more_0.ogg'], ['imp_metal_heavy', 2, 'imp_metal_heavy_more_0.ogg'],
  ['imp_las', 1, 'imp_las_more_0.ogg'], ['imp_bio_flesh', 2, 'imp_bio_flesh_more_0.ogg'],
  ['imp_bio_flesh', 3, 'imp_bio_flesh_more_1.ogg'], ['imp_glass_armor', 1, 'imp_glass_armor_more_0.ogg'],
  ['imp_glass_armor', 2, 'imp_glass_armor_more_1.ogg'], ['shd_hit_absorb', 1, 'shd_hit_absorb_more_0.ogg'],
];
let seed = 0x5168c0de;
const next = () => (seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0);
const order = [...FORMER_PINS];
for (let i = order.length - 1; i > 0; i--) {
  const j = next() % (i + 1);
  [order[i], order[j]] = [order[j], order[i]];
}
const liveCues = JSON.parse(live.cues);
const liveIndex = JSON.parse(live.index);
const combatKeys = new Set();
for (const cue of Object.values(liveCues)) {
  if (cue.bus === 'ui' || cue.bus === 'ambient') continue;
  for (const row of [cue, ...Object.values(cue.variants || {})])
    for (const l of row.layers || []) if (l.s) combatKeys.add(l.s);
}
const combatFiles = [...new Set([...combatKeys].flatMap(k => liveIndex[k]))];
assert.ok(combatFiles.length > 300);
for (const f of combatFiles) {
  const hdr = rawHeaders.get(f);
  assert.equal(hdr[27 + hdr[26] + 11], 1, 'all combat clips must be mono on disk: ' + f);
}
for (const [key, idx, file] of order) {
  assert.ok(idx > 0 && liveIndex[key][idx] === file, `former pin slot mismatch for ${key}[${idx}]`);
  // Any regression back to stereo (in place or on another combat clip) must fail.
  plant((c, i, a) => mutateHeaders(a, { [file]: setCh(2) }), /stereo clip not allowed/);
  const sampleTarget = combatFiles[next() % combatFiles.length];
  plant((c, i, a) => mutateHeaders(a, { [sampleTarget]: setCh(2) }), /stereo clip not allowed/);
}
for (const key of STEREO_2D) {
  plant(c => { c.gun_shell.layers.push({ ...c.gun_shell.layers[0], s: key }); }, /stereo clip not allowed in combat/);
}

console.log('PASS audio_lint_tests: live CLI, ' + faults + ' planted faults, 0-pin combat mono sweep and both downward ratchets');
