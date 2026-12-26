'use strict';
const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
const { load, inspect, audit } = require('./audio_lint');

const run = spawnSync(process.execPath, [require.resolve('./audio_lint')], { encoding: 'utf8', windowsHide: true });
assert.equal(run.status, 0, run.stderr);
assert.match(run.stdout, /PASS audio_lint/);

// Use the real catalog and production references. Never edit a checkout or import audio.
const live = load();
// Exercise the boundary even if a cleanup has already beaten a committed limit.
const limits = Object.fromEntries(Object.entries(inspect(live).items).map(([k, list]) => [k, list.length]));
let faults = 0;
function plant(change, pattern) {
  const cues = JSON.parse(live.cues), index = JSON.parse(live.index);
  const input = { ...live, files: new Set(live.files), references: new Set(live.references), calls: [...live.calls] };
  change(cues, index, input);
  if (input.cues === live.cues) input.cues = JSON.stringify(cues);
  if (input.index === live.index) input.index = JSON.stringify(index);
  assert.throws(() => audit(input, limits), pattern);
  faults++;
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
console.log('PASS audio_lint_tests: live CLI, ' + faults + ' planted faults and both downward ratchets');
