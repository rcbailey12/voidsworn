'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { makePlan: hostedPlan, gameChecks } = require('../../../tools/ci/plan');
const { select, WIDE_READ_CHECKS } = require('../../../tools/ci/select_checks');
const { INVARIANT_ANCHORS, selectLocalChecks } = require('../../../tools/ci/select_local_checks');
const { listText } = require('../../../tools/ci/godot_registry');
const { makePlan: localPlan } = require('./prepush_check');

// Refs #4083. Compare both planners to the full list: the rows plus the checks found by name (issue 4408).
const root = path.resolve(__dirname, '../../..');
const manifest = listText(path.join(root, 'godot'))
  .split('\n').filter(line => line.startsWith('headless|')).map(line => line.split('|'));
const distributed = manifest.filter(row => !row[2].startsWith('step:')).map(row => row[1]);
const mainPlan = hostedPlan({ main: true, paths: ['godot/project.godot'], forceFull: true }).outputs;
assert.equal(mainPlan.game_mode, 'full');
assert.equal(mainPlan.game_shards, '[1,2,3,4,5,6,7,8]');
assert.equal(mainPlan.game_shard_count, 8);
assert(mainPlan.run_a16 && mainPlan.run_parity && mainPlan.run_rules_safety);
assert(distributed.length >= 439, 'lost a distributed check');
assert.equal(manifest.length - distributed.length, 8, 'review separately scheduled steps');
const full = localPlan(['godot/project.godot']).godot;
assert.deepEqual(full.map(c => c.script), manifest.map(row => row[1]).filter(script =>
  distributed.includes(script) || WIDE_READ_CHECKS.includes(script)));
assert.equal(full.length, distributed.length + 2);
for (const script of WIDE_READ_CHECKS) assert.equal(full.find(c => c.script === script).setup, '-');
assert.equal(full.find(c => c.name === 'round_save_stress').args, '1 8 50 60');
console.log('PASS full main and local coverage: ' + distributed.length + ' distributed, 8 separate workflow steps');

const windowsRows = ['bench3374_restore_3532_tests', 'pc_duet_2178_tests', 'ships_snapshot_3504_tests',
  'issue2320_bats_tests', 'pilot3124_tests', 'runner_stall_tests', 'stop_gpu_job_tests', 'runner_selftest'];
for (const row of windowsRows) {
  assert(select(['godot/fx/fx.gd']).skipRows.includes(row), row);
  const own = (row === 'runner_selftest' ? 'tools/pc/' : 'contrib/opus/tools/') + row + '.js';
  for (const input of [own, 'tools/pc/runner.ps1', 'tools/recipe/kit.py']) {
    assert(!select([input]).skipRows.includes(row), input + ' needs ' + row);
  }
}

const dependencies = [
  ['tools/blender/kits/hegemony_station/debris.py', 'assets/ships/test/station_look_3986_check.gd'],
  ['tools/blender/kits/hegemony_station/production_finish.py', 'assets/ships/test/station_look_3986_check.gd'],
  ['godot/campaign/data/campaign_tables.json', 'render/test/plan_ghost_2464_check.gd'],
  ['godot/rules/data/tables.json', 'fx/test/hit_recipe_check.gd'],
  ['godot/music/music_player.gd', 'ui/test/front_end_test.gd'],
  ['godot/ui/campaign/flagship_podium.gd', 'render/test/landmark_light_probe.gd'],
  ['contrib/opus/tools/authored_fx_allow.json', 'fx/test/fx_polish_4211_check.gd'],
];
function verifyDependencies(rows, extra = []) {
  const paths = [...new Set([...rows.map(([input]) => input), ...extra])];
  for (const input of paths) assert(fs.existsSync(path.join(root, input)), 'missing input: ' + input);
  for (const [, script] of rows) assert(fs.existsSync(path.join(root, 'godot', script)), 'missing check: godot/' + script);
  const hosted = hostedPlan({ paths, prHead: 'b'.repeat(40) }).outputs;
  assert(hosted.run_game, paths.join(', '));
  const names = hosted.game_mode === 'full' ? distributed.map(script => path.posix.basename(script, '.gd'))
    : JSON.parse(hosted.game_shards).flatMap(i => gameChecks(hosted.game_mode, i, hosted.game_shard_count, path.join(root, 'godot')));
  const local = localPlan(paths).godot;
  for (const [input, script] of rows) {
    assert(names.includes(path.posix.basename(script, '.gd')), 'hosted: ' + input + ' needs ' + script);
    assert.equal(local.filter(c => c.script === script).length, 1, 'local: ' + input + ' needs ' + script);
  }
}
for (const row of dependencies) verifyDependencies([row]);
verifyDependencies(dependencies.slice(2), ['docs/RYANS_BAR.md']);
verifyDependencies(dependencies, ['tools/pc/jobs/publish_station.ps1']);
console.log('PASS ' + dependencies.length + ' producer dependencies and 2 mixed edits in hosted and local plans');

// Issue 4620: the selectors must see every input their checks read.
const plan4620 = file => hostedPlan({ paths: [file], prHead: 'b'.repeat(40) }).outputs;
// Read the documents from the test itself, so a third one cannot be left out of the selection.
const falseRed = 'ci_false_red_3050_tests';
const falseRedText = fs.readFileSync(path.join(__dirname, falseRed + '.js'), 'utf8');
const documents = [...falseRedText.matchAll(/readFileSync\(path\.join\(root, '([^']+\.md)'\)/g)].map(m => m[1]);
assert.deepEqual(documents, ['docs/RULEBOOK.md', 'CLAUDE.md'], 'documents that ' + falseRed + ' reads');
for (const file of documents) {
  const plan = plan4620(file), skipped = plan.skip_rows.split(',');
  assert(plan.run_standing && !skipped.includes(falseRed), file + ' needs ' + falseRed);
  for (const row of ['ci_plan_tests', 'godot_shard_tests']) assert(skipped.includes(row), file + ' does not need ' + row);
  assert(!plan.run_game, file + ' needs no Godot shard');
}
assert(plan4620('AGENTS.md').skip_rows.split(',').includes(falseRed), 'an unrelated document needs no ' + falseRed);

const profile = plan4620('tools/pc/godot_check_profile.js');
assert(profile.run_parity && profile.run_rules_safety && profile.run_game, 'saved_campaign.js starts Godot through the profile helper');
assert(!plan4620('tools/pc/runner_common.ps1').run_parity, 'other PC tools start no rules job');

for (const { id, files } of INVARIANT_ANCHORS) {
  for (const file of files) assert(fs.existsSync(path.join(root, file)), 'anchor ' + id + ' names a missing input: ' + file);
}
const bank = selectLocalChecks({ files: ['godot/render/test/shader_bank_manifest.txt'] });
for (const name of INVARIANT_ANCHORS.find(a => a.id === 'fx_shaders_bank').checks) {
  assert(bank.selected.some(c => c.name === name), 'the shader bank manifest needs ' + name);
}
console.log('PASS issue 4620: documents, the profile helper and ' + INVARIANT_ANCHORS.length + ' anchors select the checks that read them');
