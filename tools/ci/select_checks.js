'use strict';
// Issue 2383: decides which slow checks a pull request needs, from the files it changes against its merge base with main.
// tools/ci/plan.js uses this for the workflow plan. The direct CLI is also useful for replays and fixtures.
// Usage: node tools/ci/select_checks.js <file with one changed path per line>
//   prints rules=true|false, skip_rows=<comma list of run_all_checks.js rows> and one "why:" line per decision.
//   Also prints game_mode=full|area, game_shards=<JSON array>, and game_core_shard=<first selected shard>.
//   Run the seeded bot battle and the fallback campaign reads on game_core_shard, even if shard 1 was skipped.
//   Only GODOT_CHANGED_AREA_CHECKS=1 enables the area plan. Full mode keeps the existing timing-based shards.
//   --group-checks <shard number> prints the named arguments for run_checks.sh with SHARD=1/1 in area mode.
//   --replay [main ref] prints a 30-PR replay from local main history, with the area flag forced on.
// Self-test: node tools/ci/select_checks.js --self-test
// plan.js requests the full selection for main code pushes, a hand dispatch without a base and a non-main base.
// Kept narrow on purpose: an empty or unreadable list, a workflow change or a change to this selection runs everything.
// Never weakens what a check tests; it only chooses when a check runs. A path ending in '/' covers that whole folder.
const fs = require('fs');
const path = require('path');
const { execFileSync } = require('child_process');
const { classify } = require('./docs_only');

// Any of these runs every check, whatever else changed.
const RUN_EVERYTHING = ['.github/', 'tools/ci/', 'contrib/opus/tools/run_all_checks.js'];

// Keep the hashed paths in sync with sheet_fixture_hash.py --files. The planner's trusted sparse
// checkout has only tools/ci, so it cannot read Python or the fixture record when planning a run.
const A16_HASHED_INPUTS = [
  'tools/blender/build_sheets/ships/corsair_A16.py',
  'tools/blender/build_sheets/kit.py',
  'tools/blender/build_sheets/interior_kit.py',
  'tools/blender/kits/hullbreakers/parts.py',
  'tools/blender/kits/hullbreakers/identity.py',
  'tools/blender/build_sheets/contract.py',
  'tools/blender/build_sheets/variants.py',
  'tools/recipe/export7.py',
  'tools/blender/r209/sheet_hull.py',
  'tools/recipe/ships/corsair_A16.json',
  'tools/blender/kits/shared/hardpoints.py',
  'tools/blender/kits/shared/turrets.py',
  'tools/recipe/gamedata.py',
  'tools/recipe/paint_guard.py',
  'tools/blender/kits/shared/contrast_pilot.py',
];
const A16_INPUTS = [
  ...A16_HASHED_INPUTS,
  // The CI hash check and the seam test's direct inputs in fixture mode.
  'tools/recipe/sheet_fixture_hash.py',
  'godot/fx/test/fixtures/',
  // Artoo on PR 2820: the seam test runs through the shared plume material and shaders too, so any effects
  // script is an input; a hand list of fx files missed fx_damage_plume.gd and fx_shaders.gd.
  'godot/fx/',
  'godot/render/hull_table.gd',
  'godot/rules/data/tables.json',
  'godot/tools/ci/craft_glb.gd',
  'godot/tools/ci/check_guard.gd',
  'godot/tools/ci/world_root.gd',
];
const a16InputChanged = paths => paths.some(file => covers(A16_INPUTS, file));
const a16HashedInputChanged = paths => paths.some(file => A16_HASHED_INPUTS.includes(file));

// Sources shared by the whole game, including campaign, round and career save owners.
const GAME_CORE = [
  'godot/scenes/battle/battle.gd', 'godot/scenes/battle/battle.tscn', 'godot/world/world.gd',
  'godot/main/main.gd', 'godot/main/main.tscn', 'godot/render/look.gd',
  'godot/campaign/campaign.gd', 'godot/main/campaign_host.gd', 'godot/story/career.gd',
  'godot/rules/', 'godot/autoload/', 'godot/autoloads/', 'godot/project.godot', 'godot/tools/ci/',
];
const isCore = file => file.startsWith('godot/') && (
  covers(GAME_CORE, file.replace(/\.uid$/, '')) ||
  /(?:^|\/)(?:autoloads?|saves?|saved)\//i.test(file) ||
  /(?:^|[/_])save[sd]?(?:[_.-]|$)/i.test(file)
);

// Numbers are stable for CI, but only have these names in area mode. A path can select more than one area.
const GAME_GROUPS = [
  { shard: 1, name: 'battle/fx', inputs: ['godot/fx/', 'godot/render/', 'godot/world/', 'godot/scenes/battle/',
    'godot/assets/ships/', 'godot/assets/luts/', 'godot/ui/battle/', 'godot/rules/'] },
  { shard: 2, name: 'ui', inputs: ['godot/ui/', 'godot/main/', 'godot/scenes/campaign/'] },
  { shard: 3, name: 'campaign', inputs: ['godot/campaign/', 'godot/story/', 'godot/scenes/campaign/',
    'godot/ui/campaign/', 'godot/ui/career/'] },
  { shard: 4, name: 'audio', inputs: ['godot/audio/', 'godot/music/'] },
  { shard: 5, name: 'portraits', inputs: ['godot/portraits/'] },
];
const ALL_GAME_SHARDS = GAME_GROUPS.map(g => g.shard);
const GODOT_DIR = path.join(__dirname, '../../godot');
const checkList = dir => path.join(dir, 'tools/ci/godot_checks.txt');
const CHECK_LIST = checkList(GODOT_DIR);
const readGodotSource = (script, dir = GODOT_DIR) => fs.readFileSync(path.join(dir, script), 'utf8');

// Cross-area coverage not explained by a literal preload or extends in the test script.
const EXTRA_CHECKS = {
  1: ['projectile_contact_check', 'flash_verdict_check'],
  2: ['hud_overlap_check', 'ship_state_plates_check', 'menu_modal_check', 'battle_overlay_walk_2463_check',
    'skill_target_picker_test', 'forecast_1444_test', 'onboarding_test', 'aaa_ui_data_test'],
  3: ['campaign_music_1482_check', 'title_continue_test', 'nemesis_hail_check'],
  4: ['runtime_imports_check', 'campaign_music_1482_check', 'nemesis_hail_check', 'volley_voice_check'],
  5: ['runtime_imports_check', 'aaa_ui_data_test'],
};

function gamePlan(list, enabled) {
  const full = why => ({ gameMode: 'full', gameShards: ALL_GAME_SHARDS, gameCoreShard: ALL_GAME_SHARDS[0], why: [why] });
  if (!enabled) return full('changed-area Godot checks are off (GODOT_CHANGED_AREA_CHECKS is not 1)');
  if (!list.length) return full('no changed files found, so all five Godot shards run');
  const core = list.find(file => covers(RUN_EVERYTHING, file) || isCore(file));
  if (core) return full(`${core} is a core or CI input, so all five Godot shards run`);
  const hits = new Map();
  for (const file of list) {
    if (classify([file]).docsOnly) continue;
    const groups = GAME_GROUPS.filter(g => covers(g.inputs, file));
    if (!groups.length) return full(`${file} is not mapped to a game area, so all five Godot shards run`);
    for (const group of groups) if (!hits.has(group.shard)) hits.set(group.shard, file);
  }
  if (!hits.size) return full('no game paths found, so no area plan is issued (the docs-only gate is separate)');
  if (hits.size === ALL_GAME_SHARDS.length) return full('all five Godot areas changed, so all five shards run');
  // The battle/fx group selects about three quarters of the list (over 2,000 s by the recorded times), far past one area
  // job's 600 s budget, so it would run as one overloaded job (PR 2824, Dec 3 2026). Balance it over the five shards.
  if (hits.has(1)) return full(`${hits.get(1)} is a battle/fx input; that group is most of the list, so all five shards run`);
  const gameShards = ALL_GAME_SHARDS.filter(i => hits.has(i));
  return {
    gameMode: 'area',
    gameShards,
    gameCoreShard: gameShards[0],
    why: GAME_GROUPS.map(({ shard, name }) => hits.has(shard)
      ? `Godot ${name} group runs: ${hits.get(shard)} is one of its inputs`
      : `Godot ${name} group skipped: no changed path matches its inputs`),
  };
}

// Read literal GDScript links, including nested-class extends. Skip comments and unrelated strings.
function scriptInputs(script, source) {
  const tokens = /#[^\r\n]*|"""[\s\S]*?"""|'''[\s\S]*?'''|(?:\bextends[ \t]+|\bpreload\s*\(\s*)(["'])([^"'\r\n]+)\1|"(?:\\.|[^"\\\r\n])*"|'(?:\\.|[^'\\\r\n])*'/g;
  const inputs = [];
  for (const [, , ref] of source.matchAll(tokens)) {
    if (!ref) continue;
    const file = ref.startsWith('res://') ? path.posix.normalize(ref.slice(6))
      : ref.includes('://') ? '' : path.posix.join(path.posix.dirname(script), ref);
    if (file && !file.startsWith('../') && !path.posix.isAbsolute(file)) inputs.push(`godot/${file}`);
  }
  return inputs;
}

function groupChecks(list, shard, readSource = readGodotSource) {
  const group = GAME_GROUPS.find(g => g.shard === shard);
  if (!group) throw new Error(`unknown Godot shard: ${shard}`);
  const names = new Set();
  const selected = [];
  for (const line of list.split(/\r?\n/)) {
    if (!line.startsWith('headless|')) continue;
    const [, script, setup] = line.split('|');
    if (setup?.startsWith('step:')) continue; // The workflow owns these, not the named runner.
    const name = path.posix.basename(script, '.gd');
    if (!setup || !/^[a-zA-Z0-9_-]+$/.test(name) || names.has(name)) {
      throw new Error(`invalid or duplicate headless check name: ${script}`);
    }
    names.add(name);
    const groups = GAME_GROUPS.filter(g => covers(g.inputs, `godot/${script}`) || EXTRA_CHECKS[g.shard]?.includes(name));
    // An unclassified test stays in every group. Follow direct links to non-core inputs only, since a change to a
    // core input already runs the full suite and must not pull its consumers into an unrelated area run.
    if (!groups.length || groups.includes(group) ||
        scriptInputs(script, readSource(script)).some(file => !isCore(file) && covers(group.inputs, file))) {
      selected.push(name);
    }
  }
  if (!selected.length) throw new Error(`no named checks for Godot shard ${shard}`);
  return selected;
}

const checksForShard = (shard, dir = GODOT_DIR) =>
  groupChecks(fs.readFileSync(checkList(dir), 'utf8'), shard, script => readGodotSource(script, dir));

function replay(ref) {
  const git = (...args) => execFileSync('git', args, {
    cwd: path.join(__dirname, '../..'), encoding: 'utf8', maxBuffer: 16 * 1024 * 1024,
  });
  const tip = git('rev-parse', '--verify', '--end-of-options', `${ref}^{commit}`).trim();
  const rows = [];
  const seen = new Set();
  const batch = 128;
  for (let offset = 0; rows.length < 30; offset += batch) {
    // One Git invocation per page, with a leading NUL on each heading. Paths cannot contain NULs.
    const history = git('log', '--first-parent', '--diff-merges=first-parent', '--name-only', '--no-renames',
      '-z', '--format=%x00%H%x09%s', `--max-count=${batch}`, `--skip=${offset}`, tip);
    if (!history) break;
    for (const record of history.slice(1).split('\0\0')) {
      const [header, ...paths] = record.split('\0');
      if (paths.length) paths[0] = paths[0].replace(/^\n/, ''); // Git inserts one LF before the first file.
      const sha = header.slice(0, header.indexOf('\t'));
      const subject = header.slice(sha.length + 1);
      // Board merges use "Merge PR #N" or GitHub's merge/squash titles. Do not count direct Board pushes.
      const pr = (subject.match(/^Merge (?:pull request|PR) #(\d+)\b/) || subject.match(/\(#(\d+)\)$/))?.[1];
      if (!pr || seen.has(pr) || !paths.some(file => file.startsWith('godot/'))) continue;
      seen.add(pr);
      const plan = gamePlan(paths.filter(Boolean), true);
      const skip = GAME_GROUPS.filter(g => !plan.gameShards.includes(g.shard)).map(g => g.name);
      const reason = plan.gameMode === 'full' ? plan.why[0] : 'no changed path matches the skipped groups';
      rows.push(`| #${pr} | ${sha.slice(0, 9)} | ${skip.join(', ') || 'None'} | ${reason.replace(/\|/g, '\\|')} |`);
      if (rows.length === 30) break;
    }
  }
  if (rows.length !== 30) throw new Error(`found only ${rows.length} merged game PRs at ${tip}; need 30`);
  return [`Changed-area replay at ${tip} (landed diffs touching godot/, latest first).`, '',
    '| PR | Merge | Groups skipped | Why |', '|---|---|---|---|', ...rows].join('\n');
}

// The two rules jobs in checks.yml ("Godot rules (saved results)" and "Rules safety net"). Their runner scripts start these
// Godot scripts (contrib/opus/tools/workflow_config_tests.js reads every res:// script the runners name and fails on a new
// one that is not listed here).
const RULES_ENTRY_SCRIPTS = [
  'rules/test/parity_main.gd', 'rules/test/thread_test.gd', 'rules/test/safety/ruled_numbers_test.gd',
  'rules/tools/reseal_tables.gd', 'campaign/test/parity_campaign.gd', 'campaign/test/nem_scenarios.gd',
  'campaign/test/tree_handoff_test.gd',
];
// The campaign checks also run two read checks that load the campaign UI and the battle script, so they reach most of
// the game. When the rules jobs are skipped, the core game shard must run these two. In full mode that is shard 1.
const WIDE_READ_CHECKS = ['campaign/test/nem_read_test.gd', 'campaign/test/map_readonly_test.gd'];
// Every file the entry scripts load or read, directly or through what they load (the test above walks the res://
// references and fails on any file outside this list). The two table files sit inside the first two folders.
const RULES_INPUTS = [
  'godot/rules/', 'godot/campaign/', 'godot/portraits/', 'godot/tools/ci/check_guard.gd', 'godot/project.godot',
  'godot/build_info.json',
];

// Rows of contrib/opus/tools/run_all_checks.js that run only when one of their inputs changes. Measured Nov 27 to 29 on
// GitHub: about 1,000 of the standing checks' 1,549 s, plus 139 s of naming lint.
const PC_TOOL_OPUS_ROWS = [
  'opus_job_head_tests', 'runner_cleanup_tests', 'opus_job_slots_tests', 'janitor_free_space_1739_tests',
  'janitor_r455_tests', 'runner_job_tests', 'janitor_r505_tests', 'helper_clone_tests', 'relay_push_tests', 'mirror_lock_tests',
];
const PC_TOOL_INPUTS = [
  'tools/pc/', ...PC_TOOL_OPUS_ROWS.map(row => `contrib/opus/tools/${row}.js`), 'contrib/opus/tools/test_teardown.js',
  // opus_job_slots_tests reads the two launchers and runs the file-list helper.
  'contrib/opus/pc/sky/capture_sky_2662.bat', 'contrib/opus/pc/sky/timing_sky_2662.bat',
  'contrib/opus/pc/sky/sky_2662_files.py',
];
const OLD_GAME_FILES = ['data.js', 'core.js', 'battle.js', 'campaign_meta.js', 'campaign_run.js', 'campaign3d.js', 'ui3d.js',
  'main3d.js', 'head.html'];
// R405: these fixtures exercise the retired browser game. Do not waive rows that also check live Godot
// behavior or saved Godot output (for example eclipse_violet, nemesis_122, and the saved tree fixtures).
const BROWSER_ROWS = [
  'b1_tests', 'b3_tests', 'b4_tests', 'backlog_tests', 'campaign_saves_1556_tests', 'campaign_start_test',
  'capstone_mastery_tests', 'chorus_biomass_1484_tests', 'chorus_eat_core_tests', 'cinder_prizes_tests',
  'core_sync_tests', 'effect_caps_tests', 'event_fight_retreat_1628_tests', 'free_exit_tests', 'heat_tests',
  'inheritance_tests', 'ion_pulse_ai_tests', 'ion_tests', 'late_campaign_1384_tests', 'late_stock_1290_tests',
  'lineage_tests', 'montecarlo_bot_tests', 'nem_unknown_key_tests', 'nemesis_121_tests', 'nemesis_395_tests',
  'nemesis_clash_tests', 'nemesis_teach_tests', 'relic_trade_1449_tests', 'retreat_nemesis_1480_tests',
  'rules_1479_tests', 'rules_1481_tests', 'rules_1560_tests', 'shadow_xp_tests', 'shield_pool_tests',
  'squadron_auto_tests', 'story_beat3_tests', 'teaching_strip_1393_tests', 'tree_handoff_test', 'tree_table_walk_test',
];
const BROWSER_INPUTS = [...OLD_GAME_FILES, 'fx3d.js', 'gfx3d.js', 'meshopt3d.js', 'perf3d.js', 'scene3d.js',
  'sfx.js', 'sfx_data.js', 'ships3d.js', 'sim3d.js', 'tbot3.js', 'vfx3d.js', 'wfx3d.js',
  ...BROWSER_ROWS.map(row => `contrib/opus/tools/${row}.js`),
  'contrib/opus/tools/sparse_check_inputs.js', 'godot/campaign/test/node/env.js',
  'contrib/muse/design/story_beat3_2026_11/', 'contrib/muse/design/nemesis_writing_2026_11/crusade_voice.md',
  'godot/rules/test/ion_pulse_ai_cases.json',
  'godot/campaign/test/fixtures/issue_1290/old_yard.json',
  'godot/campaign/test/fixtures/issue_1449/relic_trade.json',
  'godot/campaign/test/fixtures/issue_1480/retreat_nemesis.json',
  'godot/campaign/test/fixtures/issue_1628/event_fight_retreat.json',
  'contrib/muse/tools/montecarlo/'];
// naming_lint_game.js scans the old game files and godot/, with the rename map and lore bible as its word lists; its
// allow list and baseline live in contrib/opus/tools/.
const WORD_LISTS = ['contrib/opus/compute/rename_map_final.md', 'contrib/opus/compute/lore_bible_r8.md'];
const NAMING_INPUTS = ['godot/', ...OLD_GAME_FILES, ...WORD_LISTS, 'contrib/opus/tools/'];
function loadOpusTool(name) {
  const rel = 'contrib/opus/tools/' + name + '.js';
  const root = path.resolve(__dirname, '../..');
  const file = path.join(root, rel);
  if (fs.existsSync(file)) return require(file);
  // The hosted changes job omits the lint modules and their sibling helpers. Load the
  // same tracked code from the index without widening the checkout.
  const Module = require('node:module');
  const tool = new Module(file, module);
  tool.filename = file;
  const requireFromTool = tool.require.bind(tool);
  tool.require = id => /^\.\/[\w-]+(?:\.js)?$/.test(id) ? loadOpusTool(id.slice(2).replace(/\.js$/, '')) : requireFromTool(id);
  tool._compile(execFileSync('git', ['show', ':' + rel], { cwd: root, encoding: 'utf8' }), file);
  return tool.exports;
}
const BOOKKEEPING = ['memory_lint_tests', 'doc_check_tests', 'seat_facts_tests', 'retired_names_lint']
  .map(row => [row, loadOpusTool(row).inputGlobs]);
const ROW_GROUPS = [
  { what: 'PC tool tests', inputs: PC_TOOL_INPUTS, rows: [...PC_TOOL_OPUS_ROWS, 'lane_tools_refresh_selftest'] },
  // r1_tests runs the old browser game files, reads the Nemesis scar list, and wants zero naming lint hard hits in the old
  // game files, godot/rules, godot/campaign and godot/ui/campaign (the lint judges each file on its own).
  { what: 'R1 rules fix tests',
    inputs: ['contrib/opus/tools/r1_tests.js', 'contrib/opus/tools/naming_lint_game.js', 'contrib/opus/tools/naming_lint_allow.json',
      ...OLD_GAME_FILES, ...WORD_LISTS, 'godot/rules/', 'godot/campaign/', 'godot/ui/campaign/',
      'godot/portraits/nemesis/scars/scars.json'],
    rows: ['r1_tests'] },
  { what: 'naming lint', inputs: NAMING_INPUTS, rows: ['naming_lint_game'] },
  ...BOOKKEEPING.filter(([, inputs]) => !inputs.includes('**'))
    .map(([row, inputs]) => ({ what: row, inputs, rows: [row] })),
];

const covers = (list, file) => list.some(entry => (entry.endsWith('/') ? file.startsWith(entry) : file === entry));
const named = list => list.slice(0, 3).join(', ') + (list.length > 3 ? ' and ' + (list.length - 3) + ' more' : '');

function select(paths, areaEnabled = false) {
  const list = paths.map(p => p.trim()).filter(Boolean);
  const { why: gameWhy, ...game } = gamePlan(list, areaEnabled);
  const browserSkips = list.length && !list.some(p => covers(BROWSER_INPUTS, p)) ? BROWSER_ROWS : [];
  const browserWhy = browserSkips.length ? ['Frozen browser rows skipped: none of their inputs changed.'] : [];
  const everything = why => ({ rules: true, skipRows: browserSkips, browserSkips, ...game, why: [why, ...browserWhy, ...gameWhy] });
  if (!list.length) return everything('no changed files found, so every check runs');
  const trigger = list.find(p => covers(RUN_EVERYTHING, p));
  if (trigger) return everything(`${trigger} changes the workflow or the check selection, so every check runs`);
  const why = [];
  const rulesHit = list.find(p => covers(RULES_INPUTS, p));
  why.push(rulesHit ? `rules jobs run: ${rulesHit} is a rules input`
    : `rules jobs skipped: none of the ${list.length} changed file(s) is under ${named(RULES_INPUTS)}`);
  const skipRows = [];
  for (const group of ROW_GROUPS) {
    const hit = list.find(p => covers(group.inputs, p));
    if (hit) why.push(`${group.what} run: ${hit} is one of their inputs`);
    else {
      skipRows.push(...group.rows);
      why.push(`${group.what} skipped (${group.rows.join(', ')}): nothing changed under ${named(group.inputs)}`);
    }
  }
  return { rules: Boolean(rulesHit), skipRows: [...skipRows, ...browserSkips], browserSkips, ...game,
    why: [...why, ...browserWhy, ...gameWhy] };
}

// The reason a row is skipped, for run_all_checks.js; undefined for a row the selection never skips.
function skipReason(row) {
  if (BROWSER_ROWS.includes(row)) return 'Frozen browser fixture not needed: none of its inputs changed';
  const group = ROW_GROUPS.find(g => g.rows.includes(row));
  return group && `${group.what} not needed: nothing changed under ${named(group.inputs)}`;
}

function selfTest() {
  const tools = ROW_GROUPS[0].rows;
  const bookkeeping = ['seat_facts_tests', 'retired_names_lint'];
  const retired = ['retired_names_lint'];
  const seat = ['seat_facts_tests'];
  const skipDocs = [...tools, 'r1_tests', 'naming_lint_game'];
  const skipRules = [...tools, 'r1_tests', ...bookkeeping];
  const skipTools = [...tools, ...bookkeeping];
  const cases = [
    ['an fx-only PR', ['godot/fx/fx_weapons.gd', 'godot/fx/test/fx_weapons_test.gd'], false, skipRules],
    ['a sound and docs PR', ['godot/audio/cues.json', 'docs/a.md'], false, [...tools, 'r1_tests', ...seat]],
    ['a docs-only PR', ['contrib/muse/reviews/x/PACK.md'], false, [...skipDocs, ...bookkeeping]],
    ['a tables PR', ['godot/rules/data/tables.json'], true, skipTools],
    ['a campaign tables PR', ['godot/campaign/data/campaign_tables.json'], true, skipTools],
    ['a portraits PR', ['godot/portraits/index.json'], true, skipRules],
    ['a scar list PR', ['godot/portraits/nemesis/scars/scars.json'], true, skipTools],
    ['a campaign UI PR', ['godot/ui/campaign/map_intel.gd'], false, skipTools],
    ['a project settings PR', ['godot/project.godot'], true, skipRules],
    ['a tools/pc PR', ['tools/pc/runner_common.ps1'], false, ['r1_tests', 'naming_lint_game', ...bookkeeping]],
    ['a recipe PR', ['tools/recipe/kit.py'], false, [...skipDocs, ...bookkeeping]],
    ['an unrelated Opus tool PR', ['contrib/opus/tools/memory_lint.js'], false, skipRules],
    ['a PC test PR', ['contrib/opus/tools/helper_clone_tests.js'], false, ['r1_tests', ...bookkeeping]],
    ['a PC test helper PR', ['contrib/opus/tools/test_teardown.js'], false, ['r1_tests', ...bookkeeping]],
    ['a job slots fixture PR', ['contrib/opus/pc/sky/sky_2662_files.py'], false, ['r1_tests', 'naming_lint_game', ...bookkeeping]],
    ['an R1 test PR', ['contrib/opus/tools/r1_tests.js'], false, skipTools],
    ['a naming allow list PR', ['contrib/opus/tools/naming_lint_allow.json'], false, skipTools],
    ['an old game file PR', ['ui3d.js'], false, skipTools],
    ['a rename map PR', ['contrib/opus/compute/rename_map_final.md'], false, skipTools],
    ['a workflow PR', ['docs/a.md', '.github/workflows/checks.yml'], true, []],
    ['a local action PR', ['.github/actions/setup-godot/action.yml'], true, []],
    ['a selection PR', ['tools/ci/select_checks.js'], true, []],
    ['a runner PR', ['contrib/opus/tools/run_all_checks.js'], true, []],
    ['an empty list', [], true, []],
    ['a handbook example', ['docs/examples/AGENTS.md'], false, [...skipDocs, ...seat]],
    ['a plan edit', ['docs/plans/pc/guard.md'], false, skipDocs],
    ['a playbook edit', ['docs/playbooks/pc.md'], false, skipDocs],
    ['an agent skill edit', ['.agents/skills/ship-kit/SKILL.md'], false, skipDocs],
    ['a facts edit', ['tools/pc/facts.json'], false, ['r1_tests', 'naming_lint_game', ...retired]],
    ['a Codex runner model edit', ['tools/pc/codex_issue.bat'], false, ['r1_tests', 'naming_lint_game', ...retired]],
    ['a Board log reader edit', ['contrib/opus/tools/board_logs.js'], false, [...tools, 'r1_tests', ...retired]],
    ['a bookkeeping doc plus rules', ['HANDOFF.md', 'godot/rules/data/tables.json'], true, tools],
  ];
  for (const p of ['contrib/opus/LOOP.md', 'HANDOFF.md', 'AGENTS.md', 'CLAUDE.md', 'GLOSSARY.md',
    'docs/RULEBOOK.md', '.claude/rules/pc-harness.md']) cases.push([p, [p], false, skipDocs]);
  for (const p of ['contrib/opus/FINDINGS.md', 'contrib/opus/findings/R540.md', 'contrib/opus/loop/2026-12-03T0000Z.md']) {
    cases.push([p, [p], false, [...skipDocs, ...retired]]);
  }
  let bad = 0;
  for (const [what, paths, rules, skip] of cases) {
    const got = select(paths);
    const want = paths.length && !paths.some(p => covers(BROWSER_INPUTS, p)) ? [...skip, ...BROWSER_ROWS] : skip;
    if (got.rules !== rules || got.skipRows.join() !== want.join()) {
      bad++;
      console.log(`FAIL: ${what} gave rules=${got.rules} skip_rows=${got.skipRows.join()}, want rules=${rules} skip_rows=${skip.join()}`);
    }
  }
  for (const row of ROW_GROUPS.flatMap(g => g.rows)) if (!skipReason(row)) { bad++; console.log(`FAIL: no reason for ${row}`); }
  if (skipReason('naming_lint_game.test') || skipReason('fast_selection_test')) { bad++; console.log('FAIL: a row outside the groups has a skip reason'); }
  const areaCases = [
    [['godot/fx/fx_weapons.gd'], ALL_GAME_SHARDS],
    [['godot/ui/test/front_end_test.gd'], [2]],
    [['godot/campaign/data/campaign_tables.json'], [3]],
    [['godot/audio/a.wav', 'godot/music/b.ogg', 'docs/a.md'], [4]],
    [['godot/portraits/a.webp'], [5]],
    [['godot/ui/battle/hud.gd', 'godot/ui/campaign/map_intel.gd', 'godot/audio/a.wav'], ALL_GAME_SHARDS],
    [['godot/ui/campaign/map_intel.gd', 'godot/audio/a.wav'], [2, 3, 4]],
    [['godot/portraits/a.webp', 'godot/new_area/foo.gd'], ALL_GAME_SHARDS],
    [['godot/fx/a.gd', '.github/workflows/checks.yml'], ALL_GAME_SHARDS],
    [['godot/audio/a.wav', 'tools/ci/select_checks.js'], ALL_GAME_SHARDS],
    [['docs/a.md'], ALL_GAME_SHARDS],
    [[], ALL_GAME_SHARDS],
    ...GAME_CORE.map(p => [[p.endsWith('/') ? `${p}input.gd` : p], ALL_GAME_SHARDS]),
    ...['godot/main/main.gd.uid', 'godot/campaign/round_save.gd', 'godot/campaign/test/saved/a.json',
      'godot/scenes/battle/save_quit_handoff.gd'].map(p => [[p], ALL_GAME_SHARDS]),
  ];
  for (const [paths, want] of areaCases) {
    const off = select(paths);
    const on = select(paths, true);
    const mode = want.length === ALL_GAME_SHARDS.length ? 'full' : 'area';
    const skipped = GAME_GROUPS.filter(g => !want.includes(g.shard));
    if (off.gameMode !== 'full' || off.gameShards.join() !== ALL_GAME_SHARDS.join() || off.gameCoreShard !== 1 ||
        on.gameMode !== mode || on.gameShards.join() !== want.join() || on.gameCoreShard !== want[0] ||
        off.rules !== on.rules || off.skipRows.join() !== on.skipRows.join() ||
        skipped.some(g => !on.why.some(line => line.startsWith(`Godot ${g.name} group skipped: `)))) {
      bad++;
      console.log(`FAIL: ${JSON.stringify(paths)} gave game_mode=${on.gameMode} game_shards=${on.gameShards}, want ${mode} ${want}`);
    }
  }
  // The existing changes job has a sparse checkout without the Godot list.
  const battleTests = 'scenes/battle/test/';
  const fixture = ['fx/test/effect.gd', 'ui/test/menu.gd', 'campaign/test/map.gd', 'audio/test/sound.gd',
    'portraits/test/campaign_face_check.gd', `${battleTests}volley_voice_check.gd`, `${battleTests}hit_timing_check.gd`,
    `${battleTests}audio_preload_check.gd`, 'tools/test/shared.gd']
    .map(script => `headless|${script}|-|-|test`).concat(WIDE_READ_CHECKS.map(script => `headless|${script}|step:fixture|-|test`)).join('\n');
  const sources = new Map([
    [`${battleTests}hit_timing_check.gd`, 'class RecSfx extends "res://audio/sfx.gd":\n\tpass'],
    [`${battleTests}audio_preload_check.gd`, "const CUES = preload('../../../audio/cues.gd')"],
    ['fx/test/effect.gd', '# preload("res://audio/sfx.gd")\nconst TEXT = \'extends "res://audio/sfx.gd"\''],
  ]);
  const readFixture = script => sources.get(script) ?? '';
  const audio = select(['godot/audio/sfx.gd'], true);
  const audioRuns = audio.gameShards.flatMap(shard => groupChecks(fixture, shard, readFixture));
  const wantAudio = ['sound', 'volley_voice_check', 'hit_timing_check', 'audio_preload_check', 'shared'];
  if (audio.gameMode !== 'area' || audio.gameShards.join() !== '4' || audio.gameCoreShard !== 4 || audio.rules ||
      audioRuns.join() !== wantAudio.join()) {
    bad++;
    console.log(`FAIL: audio-only fixture gave shards=${audio.gameShards}, core=${audio.gameCoreShard}, rules=${audio.rules}, named checks=${audioRuns}`);
  }
  // A checkout whose list holds no headless rows (the godot_shard_tests merge fixture) uses the fixture too (Board a5de94a2).
  const real = fs.existsSync(CHECK_LIST) ? fs.readFileSync(CHECK_LIST, 'utf8') : '';
  const hasGodot = /^headless\|/m.test(real);
  const list = hasGodot ? real : fixture;
  const byGroup = ALL_GAME_SHARDS.map(shard => groupChecks(list, shard, hasGodot ? readGodotSource : readFixture));
  const names = new Set(byGroup.flat());
  const runnable = list.split(/\r?\n/).filter(line => line.startsWith('headless|') && !line.split('|')[2]?.startsWith('step:'));
  if (names.size !== runnable.length || !byGroup[3].includes('volley_voice_check') ||
      !byGroup[3].includes('hit_timing_check') || !byGroup[4].includes('campaign_face_check')) {
    bad++;
    console.log('FAIL: area groups did not cover the runnable list or dropped a cross-area check');
  }
  console.log(bad ? `FAIL: ${bad} selection or group checks` :
    `PASS: ${cases.length} existing selection cases, ${areaCases.length} area cases, ${names.size} headless checks covered\n` +
    `PASS: audio-only fixture runs named checks ${audioRuns.join(', ')} with the core on shard ${audio.gameCoreShard} and rules jobs off`);
  return bad ? 1 : 0;
}

if (require.main === module) {
  const [mode, arg] = process.argv.slice(2);
  if (mode === '--self-test') process.exit(selfTest());
  try {
    if (mode === '--replay') console.log(replay(arg ?? 'origin/main'));
    else if (mode === '--group-checks') console.log(checksForShard(Number(arg)).join(' '));
    else {
      const r = select(fs.readFileSync(mode, 'utf8').split('\n'), process.env.GODOT_CHANGED_AREA_CHECKS === '1');
      console.log(`rules=${r.rules}`);
      console.log(`skip_rows=${r.skipRows.join(',')}`);
      console.log(`game_mode=${r.gameMode}`);
      console.log(`game_shards=${JSON.stringify(r.gameShards)}`);
      console.log(`game_core_shard=${r.gameCoreShard}`);
      for (const line of r.why) console.log('why: ' + line);
    }
  } catch (err) {
    console.error(`FAIL: ${err.message}`);
    process.exitCode = 1;
  }
}

module.exports = { select, checksForShard, skipReason, covers, a16InputChanged, a16HashedInputChanged, RUN_EVERYTHING, RULES_ENTRY_SCRIPTS, WIDE_READ_CHECKS,
  RULES_INPUTS, ROW_GROUPS, BROWSER_ROWS, BROWSER_INPUTS };
