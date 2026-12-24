'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { makePlan: hostedPlan, gameChecks } = require('../../../tools/ci/plan');
const { select, WIDE_READ_CHECKS } = require('../../../tools/ci/select_checks');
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
console.log('PASS 6 producer dependencies and 2 mixed edits in hosted and local plans');
