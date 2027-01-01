'use strict';
const assert = require('node:assert/strict');
const { execFileSync, spawnSync } = require('node:child_process');
const fs = require('node:fs');
const Module = require('node:module');
const os = require('node:os');
const path = require('node:path');
const { makePlan: hostedPlan, gameChecks } = require('../../../tools/ci/plan');
const { select, WIDE_READ_CHECKS } = require('../../../tools/ci/select_checks');
const { INVARIANT_ANCHORS, selectLocalChecks } = require('../../../tools/ci/select_local_checks');
const registry = require('../../../tools/ci/godot_registry');
const { makePlan: localPlan } = require('./prepush_check');
const { buildChecks } = require('./run_all_checks');

// Refs #4083. Compare both planners to the full list: the rows plus the checks found by name (issue 4408).
const root = path.resolve(__dirname, '../../..');
const manifest = registry.listText(path.join(root, 'godot'))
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

// Issue 5325: every live GA1/C13 file loaded by test_phase0_kit_plumbing.py selects phase0_kit_plumbing_tests.
const phase0Row = 'phase0_kit_plumbing_tests';
const phase0Inputs = [
  'tools/blender/kits/shared/shard_pack.py',
  'tools/blender/kits/shared/geometry_guards.py',
  'tools/blender/kits/shared/pbr_layer0.py',
  'tools/blender/kits/shared/test_phase0_kit_plumbing.py',
  'tools/ci/phase0_kit_plumbing_tests.js',
  'tools/blender/build_sheets/ships/ithar_GA1.py',
  'tools/blender/kits/ithar/stack.py',
  'tools/blender/kits/ithar/blown_body.py',
  'tools/blender/kits/chorus/stack.py',
  'tools/blender/build_sheets/ships/chorus_C13.py',
  'tools/blender/kits/chorus/body.py',
  'tools/blender/kits/chorus/plates.py',
  'tools/blender/kits/chorus/armour_variants.py',
];
for (const file of phase0Inputs) {
  assert(fs.existsSync(path.join(root, file)), 'missing phase0 input: ' + file);
  assert(!select([file]).skipRows.includes(phase0Row), 'select(): ' + file + ' must run ' + phase0Row);
  const plan = plan4620(file);
  assert(plan.run_standing && !plan.skip_rows.split(',').includes(phase0Row), 'hostedPlan(): ' + file + ' must run ' + phase0Row);
}
assert(select(['docs/RYANS_BAR.md']).skipRows.includes(phase0Row), 'an unrelated doc skips ' + phase0Row);
console.log('PASS issue 5325: all ' + phase0Inputs.length + ' phase0_kit_plumbing_tests inputs (including Chorus C13 kit files) select ' + phase0Row);

// Issue 4735: the five narrower plans. Each law below takes a selector and states what it must do from facts that are not the
// selector's own: a written list, the files in Git, or a plain search of the sources. The faults at the end are planted in a
// copy of the selector, and the named law must fail on each one. An unchanged copy goes first and must pass every law.
const selectorFile = path.join(root, 'tools/ci/select_checks.js');
const docsFile = path.join(root, 'tools/ci/docs_only.js');
function copyOf(file, edits = [], swap = {}) {
  let text = fs.readFileSync(file, 'utf8');
  for (const [from, to] of edits) {
    assert.equal(text.split(from).length, 2, 'a planted fault must change exactly one place: ' + from);
    text = text.replace(from, () => to);
  }
  const copy = new Module(file, module);
  copy.filename = file;
  copy.paths = module.paths;
  const load = Module.createRequire(file);
  copy.require = id => swap[id] ?? load(id);
  copy._compile(text, file);
  return copy.exports;
}
const real = require(selectorFile);
const godot = path.join(root, 'godot');
const tracked = execFileSync('git', ['ls-files', '-z'], { cwd: root, encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 }).split('\0').filter(Boolean);
const under = prefix => tracked.filter(file => file.startsWith(prefix));
const textOf = file => fs.readFileSync(path.join(root, file), 'utf8');
const nameOf = file => path.posix.basename(file, '.gd');
const FULL = '1,2,3,4,5,6,7,8';
// Every file counts as tracked, so a case can name one that does not exist. The list and times are the live ones.
const live = { list: textOf('godot/tools/ci/godot_checks.txt'), times: textOf('godot/tools/ci/godot_check_times.txt') };
const index = files => ({ tracked: files, ...live });
const isNarrow = plan => plan.runGame && plan.gameMode === 'area' && plan.gameCoreShard === 0;
const inLane = plan => isNarrow(plan) && plan.gameShards.join() === '1' && !plan.rules;
const isFull = plan => plan.runGame && plan.gameMode === 'full' && plan.gameShards.join() === FULL && plan.gameCoreShard === 1;
const runsAll = plan => isFull(plan) && plan.rules && plan.skipRows.every(row => real.BROWSER_ROWS.includes(row));
const isArc = file => /^godot\/story\/data\/arcs\/[^/]+\.json$/.test(file);
const ARC = 'godot/story/data/arcs/chorus.json', TEST = 'godot/fx/test/seam_4735_check.gd';
const NODE_ONLY_JSON = ['ui_voice_lint_baseline.json', 'big_files_allowlist.json'].map(name => 'tools/ci/' + name);
const NODE_ONLY = ['audio_lint.js', 'audio_lint_tests.js', 'ceilings_guard.js', 'ceilings_guard_tests.js', 'date_near.js', 'pre_push_lint.js',
  'rules_data_audit.js', 'rules_data_audit_tests.js', 'ui_font_lint.js', 'ui_font_lint_tests.js', 'ui_static_laws_lint.js',
  'ui_static_laws_lint_tests.js', 'ui_unused_symbols.js', 'ui_unused_symbols_tests.js', 'ui_voice_lint.js', 'ui_voice_lint_tests.js']
  .map(name => 'tools/ci/' + name);
const CI_CORE = ['plan.js', 'select_checks.js', 'docs_only.js', 'pr_preflight.js', 'godot_registry.js', 'import_shadow.js', 'import_shadow.sh',
  'prepare_godot.sh', 'prepare_tree.sh', 'campaign_checks.sh', 'late_pr_retry.js', 'select_local_checks.js', 'standing_seconds.json',
  'big_files.js', 'requirements.txt'].map(name => 'tools/ci/' + name);

// Every file a script loads through a relative require, itself included, each with the file that loads it.
function loads(file) {
  const found = new Map([[path.join(root, file), null]]);
  for (const from of found.keys()) {
    if (!/\.c?js$/.test(from)) continue;
    for (const [, id] of fs.readFileSync(from, 'utf8').matchAll(/\brequire\(\s*(?:path\.\w+\(\w+,\s*)?['"]([^'"]+)['"]/g)) {
      for (const base of [path.dirname(from), root]) {
        const to = ['', '.js'].map(end => path.resolve(base, id + end)).find(p => fs.statSync(p, { throwIfNoEntry: false })?.isFile());
        if (to && !found.has(to)) found.set(to, from);
      }
    }
  }
  return [...found.keys()].map(p => path.relative(root, p).split(path.sep).join('/'));
}

const laws = {
  // Fix 2: a linter starts no Godot job. The CI core, a new file and every workflow still start everything.
  ciTools(s) {
    for (const file of NODE_ONLY) {
      assert(fs.existsSync(path.join(root, file)), 'missing tool: ' + file);
      const plan = s.select([file], true, index);
      assert(!plan.runGame && !plan.rules, file + ' starts a Godot job');
    }
    // Issue 5012: exact Node-only lint allowlist JSONs stay inside RUN_EVERYTHING and waive Godot only on pure doc/tool/allowlist diffs.
    for (const file of NODE_ONLY_JSON) {
      assert(fs.existsSync(path.join(root, file)), 'missing allowlist: ' + file);
      assert(s.covers(s.RUN_EVERYTHING, file), file + ' must stay in RUN_EVERYTHING');
      for (const pure of [[file], NODE_ONLY_JSON, [file, 'docs/a.md'], [file, NODE_ONLY[0]],
        [file, 'tools/pc/runner.ps1'], [file, '.claude/rules/ships.md']]) {
        const plan = s.select(pure, true, index);
        assert(!plan.runGame && !plan.rules, pure.join(' + ') + ' starts a Godot job');
      }
      for (const other of ['godot/audio/cues.json', 'godot/ui/battle/hud.gd', 'godot/campaign/data/campaign_tables.json',
        'godot/fx/fx_shaders.gd', 'godot/fx/fx_damage_plume.gd', 'godot/rules/data/tables.json', 'godot/bench/look_moments.json',
        ARC, TEST, 'tools/ci/plan.js', 'contrib/opus/tools/run_all_checks.js', 'tools/pc/godot_check_profile.js',
        'contrib/opus/tools/authored_fx_allow.json']) {
        assert(runsAll(s.select([file, other], true, index)), file + ' + ' + other + ' must run everything');
        assert(runsAll(s.select([other, file], true, index)), other + ' + ' + file + ' must run everything');
      }
      for (const spoof of [' ' + file, '\t' + file]) {
        assert(isFull(s.select([spoof], true, index)), JSON.stringify(spoof) + ' must not waive Godot');
      }
      for (const spoof of [file + ' ', file + '\t', file + '\r']) {
        assert(runsAll(s.select([spoof], true, index)), JSON.stringify(spoof) + ' must run everything');
      }
    }
    const core = [...CI_CORE, ...under('.github/'), 'contrib/opus/tools/run_all_checks.js', 'tools/ci/new_core.js', 'tools/ci/lib/x_lint.js',
      'tools/ci/x_lint.sh', 'tools/ci/x_lint.json', 'tools/ci/unknown_allowlist.json', 'tools/ci/ui_voice_lint_baseline.json.bak',
      'tools/ci/big_files_allowlist.json.bak', 'tools/ci/prefix_ui_voice_lint_baseline.json', 'tools/ci/prefix_big_files_allowlist.json',
      'tools/ci/sub/ui_voice_lint_baseline.json', 'tools/ci/sub/big_files_allowlist.json', 'tools/ci/date_near_plan.js',
      'tools/ci/plan_ceilings_guard.js', '.github/workflows/x_lint.js'];
    for (const file of core) {
      assert(runsAll(s.select([file], true, index)), file + ' must run everything');
      assert(runsAll(s.select([NODE_ONLY[0], ARC, file], true, index)), file + ' must run everything beside other files');
    }
    for (const file of ['ui_voice_lint_baseline.json', 'big_files_allowlist.json']) {
      assert(isFull(s.select([file], true, index)), file + ' outside tools/ci must not waive Godot');
    }
  },
  // Fix 2: a skippable row that loads a tool runs when the tool changes. The rest of the rows never skip.
  toolReaders(s) {
    const skippable = new Set(s.ROW_GROUPS.flatMap(group => group.rows));
    let links = 0;
    for (const { name, file } of buildChecks().filter(row => skippable.has(row.name))) {
      for (const tool of loads(path.relative(root, path.resolve(root, file))).filter(to => NODE_ONLY.includes(to))) {
        links++;
        assert(!s.select([tool]).skipRows.includes(name), name + ' loads ' + tool + ' and must run');
      }
    }
    assert(links >= 3, 'found only ' + links + ' rows that load a tool');
    assert(!s.select(['tools/ci/pre_push_lint.js']).skipRows.includes('prepush_check_tests'), 'prepush_check_tests starts the pre-push lint');
    // Issue 5012: every standing check that enforces the Node-only JSON allowlists must stay unskippable.
    for (const row of ['ui_voice_lint', 'ui_voice_lint_tests', 'big_files', 'big_files_4085_tests', 'ceilings_guard_tests', 'pre_push_lint_tests']) {
      assert(!skippable.has(row) && buildChecks().some(c => c.name === row), row + ' must stay an unskippable standing check');
    }
  },
  // Fix 3: a tool beside a game file adds no shards and hides none.
  mixedEdits(s) {
    for (const tool of [...NODE_ONLY, 'tools/recipe/kit.py', 'tools/pc/runner.ps1', 'tools/blender/kits/shared/turrets.py',
      'contrib/opus/tools/story_copy_tests.js', 'docs/a.md', '.claude/rules/ships.md']) {
      for (const [file, areas, runners] of [['godot/ui/battle/hud.gd', '2,6', '1,2,3,4,5'], ['godot/audio/a.wav', '4', '1'],
        ['godot/campaign/data/campaign_tables.json', '3', '1,2,3']]) {
        const plan = s.select([file, tool], true, index);
        assert(plan.runGame && plan.gameMode === 'area' && plan.gameAreas.join() === areas && plan.gameShards.join() === runners &&
          plan.gameCoreShard === 1, file + ' with ' + tool + ' gave areas ' + plan.gameAreas + ' on ' + plan.gameShards);
      }
      assert(isFull(s.select(['godot/fx/fx.gd', tool], true, index)), 'an effects edit with ' + tool + ' runs every shard');
    }
    for (const file of ['tools/pc/godot_check_profile.js', 'contrib/opus/tools/authored_fx_allow.json', 'tools/ci/plan.js', 'new_folder/a.js',
      'tools/blender/vfx/weapon_layers/a.json']) assert(isFull(s.select(['godot/ui/battle/hud.gd', file], true, index)), file + ' is a game input');
  },
  // Fix 1: rules and skills Markdown starts no Godot job. Its readers run, and anything else beside it is code.
  documents(s) {
    const rules = under('.claude/rules/'), skills = [...under('.claude/skills/').filter(f => f.endsWith('/SKILL.md')).slice(0, 2),
      ...under('.agents/skills/').filter(f => f.endsWith('.md')).slice(0, 2)];
    assert(rules.length >= 4 && skills.length === 4, 'missing rules or skills');
    for (const files of [...[...rules, ...skills].map(file => [file]), [...rules, ...skills]]) {
      const plan = s.select(files, true, index);
      assert(!plan.runGame && !plan.rules, files + ' starts a Godot job');
      assert(!plan.skipRows.includes('seat_facts_tests') && !plan.skipRows.includes('skills_mirror_tests'), files + ' skips its reader');
    }
    assert(!s.ROW_GROUPS.some(group => group.rows.includes('skills_mirror_tests')) && buildChecks().some(row => row.name === 'skills_mirror_tests'),
      'the skills mirror check must run on every change');
    for (const file of ['.claude/settings.json', '.claude/hooks/README.md', '.claude/rules/a.js', '.claude/rules/a.md.js', '.claude/rules/a.png',
      '.claude/rules/deep/a.md', '.claude/rules/../settings.md', '.claude/skills/setup.bat', '.agents/skills/tool.js', '.claude/a.md']) {
      assert(isFull(s.select([rules[0], file], true, index)), file + ' is code');
    }
  },
  // Fix 4: story arc text runs every check of the story layer, on one runner, with no bot battle and no campaign reads.
  storyLane(s) {
    const arcs = under('godot/story/data/arcs/');
    assert(arcs.length >= 6 && arcs.every(file => file.endsWith('.json')), 'the arcs folder holds only arcs');
    for (const files of [...arcs.map(file => [file]), arcs, [...arcs, 'docs/a.md']]) {
      const plan = s.select(files, true, index);
      assert(inLane(plan) && plan.gameAreas.join() === String(s.STORY_LANE), files + ' must use the story lane');
    }
    const names = s.checksForShard(s.STORY_LANE);
    const written = ['story_test', 'arc_hook_test', 'run_resume_test', 'beat3_paths_test', 'narrative_3616_test', 'story_beat3_test',
      'story_buff_resume_test', 'faction_bridge_check', 'faction_name_check', 'pkg1a_4049_check', 'pkg2a_4049_check', 'wave3_save_migrate_test',
      'save_test', 'narrative_modal_3649_test', 'career_honours_test', 'pause_menu_4302_check', 'text_playtest_test', 'pkg3a_4049_check'];
    // The words that name the arcs, found in the check itself, and the story folder's own checks.
    const found = distributed.filter(script => script.startsWith('story/') ||
      /story\/data|load_arc|bind_story_arcs|story\/story\.gd|story\/arc\.gd|text_playtest\.gd/.test(textOf('godot/' + script))).map(nameOf);
    assert(found.length >= 30, 'found only ' + found.length + ' story checks');
    for (const name of new Set([...written, ...found])) assert(names.includes(name), 'the story lane lost ' + name);
    // A run played through the real campaign meets the arcs too, and its check may name neither.
    const players = campaignPlayers();
    assert(players.length >= 25, 'found only ' + players.length + ' checks that play a campaign run');
    for (const name of players) {
      assert(names.includes(name) || Object.hasOwn(MEETS_NO_ARC, name), name + ' opens the campaign and plays a run: add it to STORY_CHECKS in ' +
        'select_checks.js, or to MEETS_NO_ARC here with the reason it reads no story arc');
    }
    assert.deepEqual(Object.keys(MEETS_NO_ARC).filter(name => names.includes(name) || !players.includes(name)), [], 'MEETS_NO_ARC names a check it need not');
    assert.equal(new Set(names).size, names.length, 'a check runs twice');
    assert(names.every(name => distributed.some(script => nameOf(script) === name)), 'the story lane names an unknown check');
    for (const name of ['unlocked_bot_test', 'round_save_stress', 'map_travel_test']) assert(!names.includes(name), 'the story lane runs ' + name);
    assert(names.length * 3 < s.checksForShard(3).length, 'the story lane is no smaller than the campaign area');
    const seconds = new Map(live.times.split(/\r?\n/).map(line => line.split(' ')));
    const work = names.reduce((sum, name) => sum + Number(seconds.get(name) ?? 10), 0);
    assert(work > 0 && work <= 1440, 'the story lane holds ' + work + ' s of checks, more than one runner takes');
  },
  // Fix 4: each plain test script keeps its wider plan or runs in a lane with itself, its users and the source scans.
  testLane(s) {
    const refused = new Map([...manifest.filter(row => row[2].startsWith('step:')).map(row => [row[1], 'its own step']),
      ...['rules/test/parity_main.gd', 'rules/test/thread_test.gd', 'rules/test/safety/ruled_numbers_test.gd', 'campaign/test/parity_campaign.gd',
        'campaign/test/hunter_scenarios.gd', 'campaign/test/tree_handoff_test.gd'].map(script => [script, 'a rules job'])]);
    const seen = new Map();
    for (const script of tests.keys()) {
      const plan = s.select(['godot/' + script], true, index);
      if (!isNarrow(plan)) continue;
      assert(inLane(plan), script + ' has half a lane');
      assert(!refused.has(script), script + ' has ' + refused.get(script) + ' and must keep its wider plan');
      assert(distributed.includes(script), script + ' is not a shard check, so a lane cannot run it');
      assert.equal(plan.gameAreas.length, 1, script);
      assert(!seen.has(plan.gameAreas[0]), script + ' shares a number with ' + seen.get(plan.gameAreas[0]));
      seen.set(plan.gameAreas[0], script);
    }
    assert(seen.size >= 500, 'only ' + seen.size + ' tests use a lane');
    // Two edited tests together: the plan carries both numbers, in the order the runner accepts.
    const lanes = [...seen], [first, last] = [lanes[0], lanes.at(-1)];
    const both = s.select(['godot/' + first[1], 'godot/' + last[1]], true, index);
    assert(inLane(both) && both.gameAreas.join() === [first[0], last[0]].sort((a, b) => a - b).join(), 'two tests need two numbers');
    // The runner's side: every script that another one names, those with the most users first, and every 60th of the rest.
    const checked = lanes.filter(([, script], i) => i % 60 === 0 || named.has(script)).sort((a, b) => usersOf(b[1]).size - usersOf(a[1]).size);
    assert(checked.some(([, script]) => usersOf(script).size > (named.get(script)?.length ?? 0)), 'no test with a user of a user was checked');
    for (const [lane, script] of checked) {
      const want = new Set([script, ...[...usersOf(script)].filter(user => distributed.includes(user)), ...READS_TESTS].map(nameOf));
      assert.deepEqual([...s.checksForShard(lane)].sort(), [...want].sort(), script + ' must run itself, its users and the source scans');
    }
  },
  // Fix 4: any shipped, saved or unknown file beside a story arc or a test ends the lane.
  production(s) {
    assert(inLane(s.select([ARC], true, index)) && inLane(s.select([TEST], true, index)), 'the two samples must use a lane');
    const plain = file => /(?:^|\/)test\/(?:.*\/)?[\w-]+_(?:check|test)\.gd$/.test(file);
    const others = ['data.js', 'bin/x.bat', 'package.json', 'tools/ci/plan.js', 'tools/ci/x_lint.json', ...NODE_ONLY_JSON, 'contrib/opus/tools/run_all_checks.js',
      '.github/workflows/checks.yml', '.claude/settings.json', 'tools/pc/godot_check_profile.js', 'contrib/opus/tools/authored_fx_allow.json',
      'tools/blender/kits/hegemony_station/debris.py', 'tools/blender/vfx/weapon_layers/a.json', 'godot/story/data/arcs/deep/a.json',
      'godot/story/data/arcs/a.json.import', 'godot/story/data/arcs/a.gd', 'godot/fx/check.gd', 'godot/new/a_check.gd', 'godot/a_test.gd',
      'godot/rules/test/saved/a_check.gd', 'godot/campaign/test/fixtures/a_test.gd', 'godot/campaign/test/saves/a_test.gd', TEST + '.uid', TEST + '.import'];
    let files = 0;
    for (const file of [...under('godot/'), ...others]) {
      files++;
      if (!isArc(file)) assert(!isNarrow(s.select([ARC, file], true, index)), file + ' beside a story arc must end the lane');
      if (!plain(file) || others.includes(file)) assert(!isNarrow(s.select([TEST, file], true, index)), file + ' beside a test must end the lane');
      if (!isArc(file) && !plain(file)) assert(!isNarrow(s.select([file], true, index)), file + ' alone must not use a lane');
    }
    assert(files > 4000, 'read only ' + files + ' files');
    assert(isFull(s.select(['godot/rules/test/saved/results.json', TEST], true, index)), 'a saved baseline runs everything');
  },
  // Fix 4: a lane needs proof. A plan with areas off, a deleted test, an unreadable index or a large change has none.
  proof(s) {
    const listed = extra => files => ({ tracked: files, list: live.list + extra, times: live.times });
    for (const file of [ARC, TEST]) {
      for (const plan of [s.select([file], false, index), s.select([file])]) assert(isFull(plan), file + ' with the areas off runs every shard');
    }
    const many = Array.from({ length: 41 }, (_, i) => `godot/ui/test/many_${i}_check.gd`);
    for (const [what, files, read] of [
      ['an unreadable index', [TEST], () => { throw new Error('no index'); }],
      ['a deleted test', [TEST], () => ({ tracked: [], ...live })],
      ['a test beside a deleted one', [TEST, 'godot/ui/test/gone_check.gd'], () => ({ tracked: [TEST], ...live })],
      ['a gpu row', [TEST], listed('gpu|fx/test/seam_4735_check.gd|-|-|x\n')],
      ['a retired row', [TEST], listed('retired|fx/test/seam_4735_check.gd|-|-|x\n')],
      ['a step row', [TEST], listed('headless|fx/test/seam_4735_check.gd|step:its own|-|x\n')],
      ['a name used twice', [TEST, 'godot/ui/test/seam_4735_check.gd'], index],
      ['more than 40 tests', many, index],
      ['more seconds than one runner has', [TEST], files => ({ tracked: files, list: live.list, times: 'seam_4735_check 1441\n' })],
      ['a time that is not a number', [TEST], files => ({ tracked: files, list: live.list, times: 'seam_4735_check soon\n' })],
      ['a time that is not a number beside a good one', [TEST, 'godot/ui/test/good_4735_check.gd'],
        files => ({ tracked: files, list: live.list, times: 'seam_4735_check 5\ngood_4735_check 5s\n' })],
    ]) assert(!isNarrow(s.select(files, true, read)), what + ' must keep the wider plan');
    // The live reader, with this checkout's own index.
    const kept = 'godot/' + distributed.find(script => script.startsWith('ui/test/') && tracked.includes('godot/' + script));
    assert(inLane(s.select([kept], true)) && !isNarrow(s.select([kept, 'godot/ui/test/never_tracked_4735_check.gd'], true)), 'the Git index decides');
    for (const lane of [0, 7, 99, 101, 999, 1000, NaN]) {
      assert.throws(() => s.checksForShard(lane), /unknown Godot area/, 'number ' + lane + ' must fail, not run nothing');
    }
  },
};

// The test scripts and, by plain search, which other test scripts hold each one's file name in a string.
const tests = new Map(under('godot/').filter(file => /\/test\/(?:.*\/)?[^/]+\.gd$/.test(file)).map(file => [file.slice(6), textOf(file)]));
const named = new Map();
for (const [script, text] of tests) {
  for (const base of new Set([...text.matchAll(/["'](?:[^"'\r\n]*\/)?([\w.-]+\.gd)["']/g)].map(m => m[1]))) {
    for (const other of tests.keys()) if (other !== script && path.posix.basename(other) === base) named.set(other, [...(named.get(other) ?? []), script]);
  }
}
function usersOf(script) {
  const users = new Set(named.get(script));
  for (const user of users) for (const next of named.get(user) ?? []) if (next !== script) users.add(next);
  return users;
}

// Checks that open the real campaign (Main, its host, its scene or the text playtest, which attach the story) and play a run, by
// a plain search of each one and the helpers it names. The story lane runs them, or this list says why they read no arc.
const MEETS_NO_ARC = {
  unlocked_bot_test: 'a bot battle, whose campaign has no story', enemy_boss_bot_test: 'a bot battle, whose campaign has no story',
  r_guard_4093_check: 'a bot battle, whose campaign has no story', campaign_saves_1556_test: 'a campaign beside a host that never starts',
  ai_level_fleet_check: 'a campaign beside a host that never starts', music_reward_burn5_check: 'a campaign beside a host that never starts',
  phase05_2565_check: 'a campaign beside a host that never starts', front_end_test: 'a stand-in Main whose new_run only takes a note',
  release_recovery_check: 'the host stops at broken tables, before the run', campaign_host_prefetch_burn6_check: 'stops at the admiral page',
  title_boot_order_burn6_check: 'a stand-in player path, and no run', playtest_notes_check: 'a stand-in Main and host',
  export_identity_4287_check: 'names files and plays nothing', battle_feel_ux1_burn5_check: 'presses Continue after a battle',
  ship_warm_2466_check: 'borrows the bench battle, and starts no run',
};
let playersFound;
function campaignPlayers() {
  if (playersFound) return playersFound;
  const texts = new Map(), exists = new Set(under('godot/'));
  const read = script => {
    if (!texts.has(script)) texts.set(script, textOf('godot/' + script).replace(/^\s*#.*$/gm, ''));
    return texts.get(script);
  };
  const opens = /main\/main\.(?:gd|tscn)|campaign_host\.gd|campaign_scene\.gd|campaign\/campaign\.tscn|text_playtest\.gd|"Story"/;
  const plays = /\b(?:pickAspect|continueRun|new_run|introModal|_advance_sector|pendingArc|player_path)\b|"continue"/;
  return playersFound = distributed.filter(script => {
    const seen = new Set([script]);
    for (const from of seen) {
      for (const [, ref] of read(from).matchAll(/["']([^"'\r\n]+\.gd)["']/g)) {
        for (const to of [ref.replace(/^res:\/\//, ''), path.posix.join(path.posix.dirname(from), ref)]) {
          if (/(?:^|\/)(?:test|bench)\/|^tools\/ci\/|^rules\/sim\//.test(to) && exists.has('godot/' + to)) seen.add(to);
        }
      }
    }
    const all = [...seen].map(read).join('\n');
    return opens.test(all) && plays.test(all);
  }).map(nameOf);
}

// Checks that list folders and look for .gd files. A new one lands here until someone says what it reads.
const READS_TESTS = ['faction_colour_source_check.gd', 'hud_svg_keep_4297_check.gd'];
const READS_NO_TESTS = {
  'pkg1a_4049_check.gd': 'skips test folders', 'pixel_scale_check.gd': 'skips test folders', 'shared_spark_check.gd': 'skips test folders',
  'faction_name_check.gd': 'skips test folders', 'wave6c_1542_perf_check.gd': 'copies no test folder', 'fx_kind_registry_check.gd': 'lists godot/fx only',
  'substance_drives_4154_check.gd': 'lists four source folders', 'export_identity_4287_check.gd': 'reads packed files, and the package leaves tests out',
  'runtime_imports_check.gd': 'follows links from shipped files', 'title_boot_order_burn6_check.gd': 'lists names and reads no text',
};
function staticFacts() {
  const lists = [...tests].filter(([script, text]) => distributed.includes(script) &&
    /get_files_at|\.get_files\(\)|list_dir_begin/.test(text) && /["']\.?gd["']/.test(text)).map(([script]) => path.posix.basename(script));
  assert.deepEqual(lists.sort(), [...READS_TESTS, ...Object.keys(READS_NO_TESTS)].sort(),
    'a check lists .gd files: add it to SOURCE_SCANS in select_checks.js if it reads test scripts, and to one of the two lists here');
  // The runner finds a test's users by its file name, so no test may be reachable by a class name.
  for (const [script, text] of tests) assert(!/^\s*class_name\s/m.test(text), script + ' has a class_name, so a check can use it without naming its file');
  // No shipped scene, script or setting names a plain test, so no other check can reach one except through a test script.
  const shipped = under('godot/').filter(file => /\.(?:gd|tscn|tres|cfg|godot|sh)$/.test(file) && !tests.has(file.slice(6)));
  for (const file of shipped) {
    for (const [, name] of textOf(file).replace(/^\s*[#;].*$/gm, '').matchAll(/["'](?:res:\/\/)?((?:[\w.-]+\/)*test\/[\w./-]+_(?:check|test)\.gd)["']/g)) {
      assert(!isNarrow(real.select(['godot/' + name], true, index)), file + ' names ' + name + ', so that test may not use a lane');
    }
  }
  // The planner and the Godot jobs load no tool from the narrow list, and no script of theirs names one.
  const jobs = [...under('.github/').filter(file => !/stale_work\.yml$/.test(file)), ...under('tools/ci/').filter(file => /\.sh$/.test(file)),
    ...under('godot/').filter(file => /\.(?:sh|js)$/.test(file))];
  const started = new Set(jobs.flatMap(file => [...textOf(file).matchAll(/\btools\/ci\/[\w.-]+\.js\b/g)].map(m => m[0])).filter(file => tracked.includes(file)));
  for (const file of ['tools/ci/plan.js', 'tools/ci/select_checks.js', 'tools/ci/godot_registry.js']) assert(started.has(file), 'no job starts ' + file);
  for (const file of started) {
    const tools = loads(file).filter(to => NODE_ONLY.includes(to));
    assert.deepEqual(tools, [], file + ' runs in a CI job and loads a tool that starts no Godot job');
  }
  // Issue 5012: prove Godot and the workflow jobs never read either Node-only CI lint allowlist JSON.
  const allowJson = /\b(?:ui_voice_lint_baseline|big_files_allowlist)\.json\b/;
  for (const file of [...under('godot/'), ...jobs]) {
    if (!/\.(?:gd|gdshader|tscn|tres|cfg|godot|json|sh|js|ya?ml)$/.test(file)) continue;
    assert(!allowJson.test(textOf(file)), file + ' references a Node-only CI lint allowlist JSON');
  }
  return lists.length;
}

const faults = [
  ['ciTools', 'the planner counted as a linter', '|date_near|(?:', '|date_near|plan|(?:'],
  ['ciTools', 'a linter in a new folder', `'(?:[^/]*_lint[^/]*|`, `'(?:.*_lint[^/]*|`],
  ['ciTools', 'ui_voice_lint_baseline falls back to full', `NODE_ALLOWLIST_JSONS = ['tools/ci/ui_voice_lint_baseline.json', 'tools/ci/big_files_allowlist.json'];`, `NODE_ALLOWLIST_JSONS = ['tools/ci/big_files_allowlist.json'];`],
  ['ciTools', 'big_files_allowlist falls back to full', `NODE_ALLOWLIST_JSONS = ['tools/ci/ui_voice_lint_baseline.json', 'tools/ci/big_files_allowlist.json'];`, `NODE_ALLOWLIST_JSONS = ['tools/ci/ui_voice_lint_baseline.json'];`],
  ['ciTools', 'allowlist waiver leaks to mixed diffs', 'list.every(p => NODE_ALLOWLIST_JSONS.includes(p) ||', 'list.some(p => NODE_ALLOWLIST_JSONS.includes(p) ||'],
  ['ciTools', 'allowlist waiver leaks to run_all_checks', '!covers(RUN_EVERYTHING, p) && ', ''],
  ['ciTools', 'allowlist JSON excluded from RUN_EVERYTHING', `const RUN_EVERYTHING = ['.github/', new RegExp('^tools/ci/(?!' + NODE_TOOL_NAMES + ')')`, `const RUN_EVERYTHING = ['.github/', new RegExp('^tools/ci/(?!ui_voice_lint_baseline\\\\.json$|' + NODE_TOOL_NAMES + ')')`],
  ['ciTools', 'trimmed paths spoof the allowlist waiver', 'const list = paths.filter(Boolean);', 'const list = paths.map(p => p.trim()).filter(Boolean);'],
  ['ciTools', 'workflows no longer run everything', `['.github/', new RegExp`, '[new RegExp'],
  ['ciTools', 'the standing runner no longer runs everything', `, 'contrib/opus/tools/run_all_checks.js'];\n\n// Keep`, '];\n\n// Keep'],
  ['toolReaders', 'a row that loads the pre-push lint is skipped', 'board_events_review_tests: LINT_READER, ', ''],
  ['toolReaders', 'the pre-push row is skipped', ', prepush_check_tests: LINT_READER', ''],
  ['mixedEdits', 'a tool forces all shards again', 'if (isDoc(file) || isToolOnly(file)) continue;', 'if (isDoc(file)) continue;'],
  ['mixedEdits', 'a game input counts as a tool', ' && !covers(GAME_TOOLS, p)', ''],
  ['mixedEdits', 'an unknown path is ignored', 'if (!groups.length) return full(', 'if (!groups.length) continue; else if (0) return full('],
  ['storyLane', 'the lane runs the bot battle', 'gameCoreShard: 0, why: [\n    story', 'gameCoreShard: 1, why: [\n    story'],
  ['storyLane', 'the campaign story checks are dropped', `STORY_CHECKS = ['story_beat3_test', 'story_buff_resume_test', `, 'STORY_CHECKS = ['],
  ['storyLane', 'the pause menu run is dropped', `'pause_menu_4302_check', `, ''],
  // No list above names this one: only the search for checks that play a campaign run finds it.
  ['storyLane', 'a continued run is dropped', `, 'title_continue_test'];`, '];'],
  ['storyLane', 'the text playtest no longer counts', String.raw`|\btext_playtest\.gd\b/;`, '/;'],
  ['storyLane', 'the scan for story readers is dropped', '||\n    STORY_LAYER.test(readSource(script))', ''],
  ['testLane', 'a check that reads every script is dropped', `, 'hud_svg_keep_4297_check'];`, '];'],
  ['testLane', 'the users of a test are dropped', 'needed.has(script) || SOURCE_SCANS', 'script === changed[0] || SOURCE_SCANS'],
  ['testLane', 'the users of a user are dropped', 'for (const script of needed) for (', 'for (const script of changed) for ('],
  ['testLane', 'the numbers are out of order', 'scripts.map(testLane).sort((a, b) => a - b)', 'scripts.map(testLane).sort((a, b) => b - a)'],
  ['production', 'any story file is arc text', '^godot\\/story\\/data\\/arcs\\/[\\w-]+\\.json$', '^godot\\/story\\/'],
  ['production', 'a story arc folder below the first', 'arcs\\/[\\w-]+\\.json$', 'arcs\\/.+\\.json$'],
  ['production', 'one arc is enough for the lane', 'game.every(file => STORY_ARCS', 'game.some(file => STORY_ARCS'],
  ['production', 'saved battles count as tests', '(?:saves?|saved|fixtures)\\/', '(?:never)\\/'],
  ['production', 'a CI file beside a lane', '|| list.some(file => covers(RUN_EVERYTHING, file))) return null', ') return null'],
  ['proof', 'the area switch is ignored', 'if (!enabled || list.some(', 'if (list.some('],
  ['proof', 'an unreadable index is trusted', '} catch { return null; }', '} catch {}'],
  ['proof', 'a deleted test is trusted', 'if (!files.every(file => tracked.includes(file))) return null;', ''],
  ['proof', 'a gpu row is trusted', 'if (!scripts.every(script => rows.has(script))) return null;', ''],
  ['proof', 'one runner takes any amount of work', 'TEST_LANE_SECONDS = 1440', 'TEST_LANE_SECONDS = 14400'],
  ['proof', 'a time that is not a number is trusted', '!Number.isFinite(total) || ', ''],
  ['proof', 'one lane takes any number of tests', 'TEST_LANE_SCRIPTS = 40', 'TEST_LANE_SCRIPTS = 400'],
  ['proof', 'an unknown number runs nothing', 'if (changed.length !== 1) throw new Error(', 'if (changed.length !== 1) return []; if (0) throw new Error('],
];
const docFaults = [
  ['documents', 'the rules folder counts as code again', '|^\\.claude\\/rules\\/[^/]*$/', '/'],
  ['documents', 'a folder below the rules counts as docs', 'rules\\/[^/]*$/', 'rules\\//'],
  ['documents', 'a picture counts as a rule', `if (!path.endsWith('.md') || `, 'if ('],
];
const started4735 = Date.now();
const scanners = staticFacts();
// The copies share one answer per Git question and one walk of the unchanged godot folder, so the faults stay quick.
const once = run => {
  const answers = new Map();
  return (...call) => {
    const key = JSON.stringify(call);
    if (!answers.has(key)) answers.set(key, run(...call));
    return answers.get(key);
  };
};
const git = { execFileSync: once(execFileSync) };
const lists = { ...registry, listText: once(registry.listText), testScripts: once(registry.testScripts) };
const parts = edits => ({ './docs_only': copyOf(docsFile, edits, { 'node:child_process': git }), './godot_registry': lists });
// The same text as the live selector, loaded the way the faults are.
const control = copyOf(selectorFile, [], parts());
for (const law of Object.values(laws)) law(control);
const planted = [...faults.map(([law, what, from, to]) => [law, what, () => copyOf(selectorFile, [[from, to]], parts())]),
  ...docFaults.map(([law, what, from, to]) => [law, what, () => copyOf(selectorFile, [], parts([[from, to]]))])];
for (const [law, what, load] of planted) {
  const copy = load();
  assert.throws(() => laws[law](copy), { code: 'ERR_ASSERTION' }, `planted fault not caught by ${law}: ${what}`);
}
console.log(`PASS issue 4735: ${Object.keys(laws).length} selection laws, ${planted.length} planted faults and ${scanners} checks that list scripts ` +
  `(${((Date.now() - started4735) / 1000).toFixed(1)} s)`);

// The hosted plan. A PR and a main push with a proved diff use a lane. plan.js asks for a full run for the nightly sweep, a hand
// run and any diff it could not prove or that holds a CI input, and nothing narrows that one.
const pr = paths => hostedPlan({ paths, prHead: 'b'.repeat(40), prepare: true }).outputs;
const arcPlan = pr([ARC]);
assert.equal([arcPlan.game_mode, arcPlan.game_shards, arcPlan.game_core_shard, arcPlan.game_shard_count].join(' '), 'area:100 [1] 0 1');
const pushed = hostedPlan({ main: true, paths: [ARC], prepare: true }).outputs;
assert.equal([pushed.game_mode, pushed.game_shards, pushed.game_core_shard].join(' '), 'area:100 [1] 0', 'a main push of arc text alone');
// Checks that meet the arcs inside a played run. The local plan has its own rule and leaves the text playtest to the hosted one.
verifyDependencies(['ui/test/pause_menu_4302_check.gd', 'main/test/title_continue_test.gd', 'campaign/test/pkg3a_4049_check.gd'].map(script => [ARC, script]));
assert(gameChecks(arcPlan.game_mode, 1, 1, godot).includes('text_playtest_test'), 'hosted: an arc edit needs text_playtest_test');
assert(arcPlan.run_game && arcPlan.run_godot_prepare && arcPlan.run_standing && !arcPlan.run_parity && !arcPlan.run_rules_safety && !arcPlan.run_a16);
for (const file of [NODE_ONLY[0], ...NODE_ONLY_JSON, '.claude/rules/ships.md']) {
  const plan = pr([file]);
  assert(plan.run_standing && !plan.run_game && !plan.run_godot_prepare && !plan.run_parity && !plan.run_rules_safety && !plan.run_a16,
    file + ' needs the standing rows only');
}
// Issue 5012: pure Node-only JSON allowlist diffs route standing-only on PRs, while game/rules/fx/audio/bench JSONs,
// unknown tools/ci/*.json files, spoofed paths, mixed diffs (both orders) and main pushes keep full RUN_EVERYTHING parity.
{
  const mainPush = paths => hostedPlan({ main: true, paths,
    forceFull: !paths.length || paths.some(p => real.covers(real.RUN_EVERYTHING, p)), prepare: true }).outputs;
  for (const pure of [NODE_ONLY_JSON, [NODE_ONLY_JSON[0], 'docs/a.md'], [NODE_ONLY_JSON[1], 'tools/ci/ui_voice_lint.js']]) {
    const plan = pr(pure);
    assert(plan.run_standing && plan.run_prepare && !plan.run_game && !plan.run_godot_prepare && !plan.run_parity && !plan.run_rules_safety && !plan.run_a16,
      pure.join(' + ') + ' needs standing rows only');
    assert.equal(plan.game_mode, 'none');
    assert.equal(plan.game_shards, '[]');
    const skipped = new Set(plan.skip_rows.split(',').filter(Boolean));
    for (const row of ['ui_voice_lint', 'ui_voice_lint_tests', 'big_files', 'big_files_4085_tests', 'ceilings_guard_tests', 'pre_push_lint_tests']) {
      assert(!skipped.has(row), row + ' must run when allowlist JSONs change');
    }
  }
  for (const [file, mode, parity, a16] of [
    ['godot/rules/data/tables.json', 'full', true, true],
    ['godot/rules/data/faction_ids.json', 'full', true, true],
    ['godot/campaign/data/campaign_tables.json', 'area:3', true, false],
    ['godot/audio/cues.json', 'area:4', false, false],
    ['godot/bench/look_moments.json', 'full', false, false],
    ['godot/fx/test/fixtures/sample.json', 'full', false, true],
    ['godot/render/palette.json', 'full', false, false],
    ['tools/ci/standing_seconds.json', 'full', true, false],
    ['tools/ci/unknown_lint.json', 'full', true, false],
    ['tools/ci/big_files.js', 'full', true, false],
    ['contrib/opus/tools/authored_fx_allow.json', 'full', false, false],
  ]) {
    const solo = pr([file]);
    assert(solo.run_game && solo.run_godot_prepare && solo.game_mode === mode &&
      solo.run_parity === parity && solo.run_rules_safety === parity && solo.run_a16 === a16,
    file + ' gave mode=' + solo.game_mode + ' parity=' + solo.run_parity + ' a16=' + solo.run_a16);
    if (file.startsWith('tools/ci/')) {
      assert(solo.skip_rows.split(',').filter(Boolean).every(row => real.BROWSER_ROWS.includes(row)),
        file + ' must skip no live standing row');
    }
  }
  for (const json of NODE_ONLY_JSON) {
    const mainSolo = mainPush([json]);
    assert(mainSolo.run_game && mainSolo.run_godot_prepare && mainSolo.game_mode === 'full' && mainSolo.game_shards === `[${FULL}]` &&
      mainSolo.run_parity && mainSolo.run_rules_safety && mainSolo.run_a16, json + ' on main stays full');
    for (const [game, prA16] of [
      ['godot/audio/cues.json', false],
      ['godot/ui/battle/hud.gd', false],
      ['godot/campaign/data/campaign_tables.json', false],
      ['godot/fx/fx_shaders.gd', true],
      ['godot/fx/fx_damage_plume.gd', true],
      ['godot/rules/data/tables.json', true],
      ['godot/bench/look_moments.json', false],
      ['tools/ci/unknown_lint.json', false],
    ]) {
      for (const paths of [[json, game], [game, json]]) {
        const mixedPr = pr(paths);
        assert(mixedPr.run_game && mixedPr.run_godot_prepare && mixedPr.game_mode === 'full' && mixedPr.game_shards === `[${FULL}]` &&
          mixedPr.game_core_shard === 1 && mixedPr.run_parity && mixedPr.run_rules_safety && mixedPr.run_a16 === prA16,
        'PR ' + paths.join(' + ') + ' gave mode=' + mixedPr.game_mode + ' parity=' + mixedPr.run_parity + ' a16=' + mixedPr.run_a16);
        assert(mixedPr.skip_rows.split(',').filter(Boolean).every(row => real.BROWSER_ROWS.includes(row)),
          'PR ' + paths.join(' + ') + ' must skip no live standing row');
        const mixedMain = mainPush(paths);
        assert(mixedMain.run_game && mixedMain.run_godot_prepare && mixedMain.game_mode === 'full' && mixedMain.game_shards === `[${FULL}]` &&
          mixedMain.game_core_shard === 1 && mixedMain.run_parity && mixedMain.run_rules_safety && mixedMain.run_a16,
        'main ' + paths.join(' + ') + ' must run full shards, both rules jobs and A16');
      }
    }
    const leadSpoof = pr([' ' + json]);
    assert(leadSpoof.run_game && leadSpoof.run_godot_prepare && leadSpoof.game_mode === 'full' && leadSpoof.game_shards === `[${FULL}]`,
      'leading-space spoof for ' + json + ' must not waive Godot');
    const trailSpoof = pr([json + ' ']);
    assert(trailSpoof.run_game && trailSpoof.run_godot_prepare && trailSpoof.game_mode === 'full' && trailSpoof.game_shards === `[${FULL}]` &&
      trailSpoof.run_parity && trailSpoof.run_rules_safety, 'trailing-space spoof for ' + json + ' must run full Godot and rules');
  }
  console.log('PASS issue 5012: pure allowlist diffs select standing-only; mixed diffs (both orders), main pushes and spoofed paths keep full RUN_EVERYTHING parity');
}
for (const paths of [[], [ARC], ['.claude/rules/ships.md'], [NODE_ONLY[0]], ...NODE_ONLY_JSON.map(f => [f]), ['godot/' + distributed[0]]]) {
  for (const main of [true, false]) {
    const plan = hostedPlan({ main, paths, branchPaths: null, prHead: 'b'.repeat(40), forceFull: true, prepare: true }).outputs;
    assert(plan.game_mode === 'full' && plan.game_shards === `[${FULL}]` && plan.game_core_shard === 1 && plan.run_parity &&
      plan.run_rules_safety && plan.run_a16 && plan.run_godot_prepare, 'a full run is never narrowed: ' + paths);
    assert(plan.skip_rows.split(',').filter(Boolean).every(row => real.BROWSER_ROWS.includes(row)), 'a full run skips no live row');
  }
}
// The rule plan.js uses for a main push, with the live list: a CI input beside an arc or a test asks for the full run.
for (const file of [...CI_CORE, ...NODE_ONLY_JSON, '.github/workflows/checks.yml', 'contrib/opus/tools/run_all_checks.js']) {
  assert(real.covers(real.RUN_EVERYTHING, file), file + ' on main must ask for a full run');
}
console.log('PASS issue 4735: hosted plans, with nightly, hand and unproved runs always full');

// The real runner on a small tree, with a stand-in for Godot. Planner and runner agree on a number only through the file's path.
function runnerWiring() {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'lane-4735-'));
  try {
    const put = (rel, data) => { fs.mkdirSync(path.dirname(path.join(tmp, rel)), { recursive: true }); fs.writeFileSync(path.join(tmp, rel), data); };
    for (const file of ['tools/ci/godot_registry.js', 'godot/tools/ci/run_checks.sh', 'godot/tools/ci/check_scratch.js',
      'godot/tools/ci/check_godot_log.sh']) put(file, fs.readFileSync(path.join(root, file)));
    const scripts = { 'fx/test/seam_4735_check.gd': '', 'fx/test/user_4735_check.gd': 'extends "seam_4735_check.gd"', 'ui/test/other_4735_check.gd': '',
      'ui/test/helper_4735.gd': 'const A = preload("res://fx/test/seam_4735_check.gd")', 'ui/test/last_4735_test.gd': 'const H = preload("helper_4735.gd")',
      'story/test/tale_4735_test.gd': '', 'campaign/test/bot_4735_check.gd': '', 'render/test/faction_colour_source_check.gd': '',
      'ui/test/hud_svg_keep_4297_check.gd': '' };
    for (const [script, text] of Object.entries(scripts)) put('godot/' + script, 'extends SceneTree\n' + text + '\n');
    const list = 'retired|ui/test/helper_4735.gd|-|-|loaded by a test\n';
    put('godot/tools/ci/godot_checks.txt', list);
    put('godot-stub', '#!/bin/sh\nexit 0\n');
    fs.chmodSync(path.join(tmp, 'godot-stub'), 0o755);
    const bin = process.platform === 'win32' ? path.join(process.env.ProgramFiles, 'Git', 'bin') + path.delimiter : '';
    const slash = p => p.split(path.sep).join('/');
    const run = mode => {
      const env = { ...process.env, PATH: bin + process.env.PATH, RUNNER_TEMP: slash(tmp), GODOT: slash(path.join(tmp, 'godot-stub')),
        GAME_MODE: mode, GAME_SHARD: '1', GAME_SHARD_COUNT: '1' };
      for (const name of ['GODOT_CI_TREE', 'GITHUB_OUTPUT', 'GITHUB_STEP_SUMMARY', 'GODOT_CHECKS_TIMES']) delete env[name];
      const r = spawnSync(process.execPath, [path.join(root, 'tools/ci/plan.js'), '--game'], { cwd: tmp, env, encoding: 'utf8', timeout: 60000, windowsHide: true });
      assert.ifError(r.error);
      return { status: r.status, log: r.stdout + r.stderr, ran: [...r.stdout.matchAll(/^\s*([\w-]+): PASS\b/gm)].map(m => m[1]).filter(name => name !== 'list').sort() };
    };
    const lane = 'area:' + real.testLane('fx/test/seam_4735_check.gd');
    const test = run(lane);
    assert.equal(test.status, 0, test.log);
    assert.match(test.log, /list: PASS/, 'a test lane proves the check list');
    assert.deepEqual(test.ran, ['faction_colour_source_check', 'hud_svg_keep_4297_check', 'last_4735_test', 'seam_4735_check', 'user_4735_check']);
    const story = run('area:' + real.STORY_LANE);
    assert.equal(story.status, 0, story.log);
    assert.match(story.log, /list: PASS/, 'the story lane proves the check list');
    assert.deepEqual(story.ran, ['tale_4735_test']);
    // A lane whose test is gone from the merged tree, or that reaches a check with its own step, fails before anything runs.
    const gone = run('area:' + real.testLane('fx/test/never_4735_check.gd'));
    assert(gone.status !== 0 && !gone.ran.length && /unknown Godot area/.test(gone.log), gone.log);
    put('godot/tools/ci/godot_checks.txt', list + 'headless|ui/test/last_4735_test.gd|step:its own|-|x\n');
    const step = run(lane);
    assert(step.status !== 0 && !step.ran.length && /last_4735_test\.gd, which runs in its own workflow step/.test(step.log), step.log);
    // The registry check still fails the lane for a problem in a file the lane does not run.
    put('godot/tools/ci/godot_checks.txt', list);
    put('godot/audio/test/no row.gd', 'extends SceneTree\n');
    const problem = run(lane);
    assert(problem.status !== 0 && /list: FAIL/.test(problem.log), problem.log);
  } finally { fs.rmSync(tmp, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 }); }
}
runnerWiring();
console.log('PASS issue 4735: the real runner starts only the lane\'s checks, proves the list and refuses an unknown lane');
