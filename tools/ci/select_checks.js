'use strict';
// Issue 2383: decides which slow checks a pull request needs, from the files it changes against its merge base with main.
// tools/ci/plan.js uses this for the workflow plan. The direct CLI is also useful for replays and fixtures.
// Usage: node tools/ci/select_checks.js <file with one changed path per line>
//   prints rules=true|false, skip_rows=<comma list of run_all_checks.js rows> and one "why:" line per decision.
//   Also prints run_game, game_mode=none|full|area, game_areas=<JSON array of area groups>, game_shards=<JSON array of
//   runners> and game_core_shard=<first runner>, which also runs the seeded bot battle and the fallback campaign reads
//   (0 in a narrow lane, which runs neither).
//   This standalone CLI uses the area plan only with GODOT_CHANGED_AREA_CHECKS=1. The live workflow plan (plan.js
//   areaEnabled) is the other way round: area mode is on unless the variable is 0, false or full (case ignored), and a
//   forced full run (main pushes, a hand dispatch without a base) is never area-scoped. Full mode keeps the timing-based shards.
//   --group-checks <area number> prints the named checks of one area group (plan.js spreads the areas over the runners).
//   --replay [main ref] prints a 30-PR replay from local main history, with the area flag forced on.
// Self-test: node tools/ci/select_checks.js --self-test
// plan.js requests the full selection for main code pushes, a hand dispatch without a base and a non-main base.
// Kept narrow on purpose: an empty or unreadable list, a workflow change or a change to this selection runs everything.
// Never weakens what a check tests; it only chooses when a check runs. A path ending in '/' covers that whole folder.
const fs = require('fs');
const path = require('path');
const { createHash } = require('crypto');
const { execFileSync } = require('child_process');
const { isDoc } = require('./docs_only');
const { build, listText, testScripts } = require('./godot_registry');

// Issue 4735: linters and helpers in tools/ci/ that only Node code loads. The planner, the Godot jobs and the Godot checks
// never do (select_checks_4083_tests proves it), so a change needs the standing rows and no Godot job.
const NODE_TOOL_NAMES = '(?:[^/]*_lint[^/]*|date_near|(?:ceilings_guard|check_em_dashes|rules_data_audit|ui_unused_symbols)[^/]*)\\.js$';
const NODE_TOOLS = new RegExp('^tools/ci/' + NODE_TOOL_NAMES);
// Any of these runs every check, whatever else changed. The rest of tools/ci/ stays here, so a new file there does too.
const RUN_EVERYTHING = ['.github/', new RegExp('^tools/ci/(?!' + NODE_TOOL_NAMES + ')'), 'contrib/opus/tools/run_all_checks.js'];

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
  'tools/recipe/export_map_policy.py',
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
  'godot/rules/data/faction_ids.json',   // R590: gamedata.py maps the tables' faction ids back to asset stems
  'godot/tools/ci/craft_glb.gd',
  'godot/tools/ci/check_guard.gd',
  'godot/tools/ci/world_root.gd',
];
const a16InputChanged = paths => paths.some(file => covers(A16_INPUTS, file));
const a16HashedInputChanged = paths => paths.some(file => A16_HASHED_INPUTS.includes(file));

// Only waive the game for a proved tool-only PR. Unknown paths and mixed game diffs
// keep their existing plan. Godot reads the layer recipes and uses the PC profile
// helper in campaign tests. fx_polish_4211_check reads the authored FX allow list.
// ci_plan_tests also checks the runner's fixture tools.
// Issue 4408: the ship recipe scripts and the A16 build inputs in these folders reach the game only through a
// committed model. run_a16 has its own job for the A16 inputs, so they need no game shard.
const TOOL_DIRS = ['tools/pc/', 'tools/colab/', 'tools/blender/', 'tools/recipe/', 'contrib/opus/tools/'];
// station_look_3986_check builds both paths from KIT outside res://. Route them to
// its ships group even on a tool-only diff, before deciding whether to waive Godot.
const STATION_INPUTS = ['tools/blender/kits/hegemony_station/debris.py', 'tools/blender/kits/hegemony_station/production_finish.py'];
const GAME_TOOLS = ['tools/blender/vfx/weapon_layers/', 'tools/pc/godot_check_profile.js',
  'contrib/opus/tools/authored_fx_allow.json', ...STATION_INPUTS];
const isToolOnly = p => covers([...TOOL_DIRS, NODE_TOOLS], p) && !covers(GAME_TOOLS, p);
const docsOrToolsOnly = list => list.every(p => isDoc(p) || isToolOnly(p));
// Issue 5012: exact Node-only CI lint allowlist JSONs stay in RUN_EVERYTHING so any mixed diff (and main pushes) keep full
// coverage, while pure doc/tool/allowlist diffs waive Godot and rules and run standing guards only.
const NODE_ALLOWLIST_JSONS = ['tools/ci/ui_voice_lint_baseline.json', 'tools/ci/big_files_allowlist.json'];
const isAllowlistOnlyDiff = list => list.length > 0 && list.some(p => NODE_ALLOWLIST_JSONS.includes(p)) &&
  list.every(p => NODE_ALLOWLIST_JSONS.includes(p) || (!covers(RUN_EVERYTHING, p) && (isDoc(p) || isToolOnly(p))));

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

// Area numbers, not runner numbers (AREA_RUNNERS below). A path can select more than one area.
const GAME_GROUPS = [
  { shard: 1, name: 'battle/fx', inputs: ['godot/fx/', 'godot/render/', 'godot/world/', 'godot/scenes/battle/',
    'godot/assets/ships/', 'godot/assets/luts/', 'godot/rules/', ...STATION_INPUTS] },
  { shard: 2, name: 'ui', inputs: ['godot/ui/', 'godot/main/', 'godot/scenes/campaign/'] },
  { shard: 3, name: 'campaign', inputs: ['godot/campaign/', 'godot/story/', 'godot/scenes/campaign/',
    'godot/ui/campaign/', 'godot/ui/career/'] },
  { shard: 4, name: 'audio', inputs: ['godot/audio/', 'godot/music/'] },
  { shard: 5, name: 'portraits', inputs: ['godot/portraits/'] },
  // Issue 4408: the battle screens and the battle scene's own tests. Area 2 covers godot/ui/ too, so both run.
  { shard: 6, name: 'battle screens', inputs: ['godot/ui/battle/', 'godot/scenes/battle/test/'] },
];
const AREA_SHARDS = GAME_GROUPS.map(g => g.shard);
// Runners for each area, by its recorded times. Areas that run together share the largest count, because their check
// lists overlap: a battle screen change (2 and 6) takes 5 runners at about 900 s of checks each, 3 at a time.
// Area 1 has no count: it is most of the list and always runs the full matrix.
const AREA_RUNNERS = { 2: 5, 3: 3, 4: 1, 5: 1, 6: 5 };
const FULL_GAME_SHARDS = [1, 2, 3, 4, 5, 6, 7, 8];
const GODOT_DIR = path.join(__dirname, '../../godot');
const readGodotSource = (script, dir = GODOT_DIR) => fs.readFileSync(path.join(dir, script), 'utf8');

// Cross-area coverage not explained by literal links in the test script.
const EXTRA_CHECKS = {
  1: ['projectile_contact_check', 'flash_verdict_check'],
  2: ['hud_overlap_check', 'ship_state_plates_check', 'menu_modal_check', 'battle_overlay_walk_2463_check',
    'skill_target_picker_test', 'forecast_1444_test', 'onboarding_test', 'aaa_ui_data_test'],
  3: ['campaign_music_1482_check', 'title_continue_test', 'hunter_hail_check'],
  4: ['runtime_imports_check', 'campaign_music_1482_check', 'hunter_hail_check', 'volley_voice_check'],
  5: ['runtime_imports_check', 'aaa_ui_data_test'],
};

function gamePlan(list, enabled, balance = true) {
  const full = why => ({ gameMode: 'full', gameAreas: [], gameShards: FULL_GAME_SHARDS, gameCoreShard: FULL_GAME_SHARDS[0], why: [why] });
  if (!enabled) return full('changed-area Godot checks are off (the workflow plan turns them off for GODOT_CHANGED_AREA_CHECKS=0, ' +
    'false or full, or a forced full run; this standalone CLI needs GODOT_CHANGED_AREA_CHECKS=1)');
  if (!list.length) return full('no changed files found, so all Godot shards run');
  const core = list.find(file => covers(RUN_EVERYTHING, file) || isCore(file));
  if (core) return full(`${core} is a core or CI input, so all Godot shards run`);
  const hits = new Map();
  for (const file of list) {
    if (isDoc(file) || isToolOnly(file)) continue;
    const groups = GAME_GROUPS.filter(g => covers(g.inputs, file));
    if (!groups.length) return full(`${file} is not mapped to a game area, so all Godot shards run`);
    for (const group of groups) if (!hits.has(group.shard)) hits.set(group.shard, file);
  }
  if (!hits.size) return full('no game paths found, so no area plan is issued (the docs-only gate is separate)');
  if (hits.size === AREA_SHARDS.length) return full('all six Godot areas changed, so all shards run');
  // The battle/fx group selects about three quarters of the list (over 2,000 s by the recorded times), far past one area
  // job's 600 s budget, so it would run as one overloaded job (PR 2824, Dec 3 2026). Balance it over the full matrix.
  if (balance && hits.has(1)) return full(`${hits.get(1)} is a battle/fx input; that group is most of the list, so all shards run`);
  const gameAreas = AREA_SHARDS.filter(i => hits.has(i));
  const runners = Math.max(...gameAreas.map(i => AREA_RUNNERS[i] ?? 1));
  return {
    gameMode: 'area',
    gameAreas,
    gameShards: Array.from({ length: runners }, (_, i) => i + 1),
    gameCoreShard: 1,
    why: GAME_GROUPS.map(({ shard, name }) => hits.has(shard)
      ? `Godot ${name} group runs: ${hits.get(shard)} is one of its inputs`
      : `Godot ${name} group skipped: no changed path matches its inputs`),
  };
}

// Issue 4735: two kinds of change need one runner with a few named checks, not an area. Each lane travels in the area plan's
// own numbers, which plan.js hands to the runner. The runner asks checksForShard for the checks behind each number.
//   Story arcs: only godot/story/data/arcs/*.json changed. STORY_LANE runs every check that loads the story layer.
//   Tests: only plain test scripts changed, so no shipped file did. Each script has its own number, made from its path. The
//   runner adds the checks that load the script and the ones that read every script in the game.
// A lane runs the list proof (runner 1 always does), but not the bot battle, the campaign reads or the rules jobs.
// Anything a lane cannot prove, such as a deleted test or one with its own workflow step, keeps the plan it had.
const STORY_ARCS = /^godot\/story\/data\/arcs\/[\w-]+\.json$/;
const STORY_LANE = 100;
// The text playtest binds the arcs itself, so a check that starts it counts as naming them.
const STORY_LAYER = /story\/(?:data\b|arc\.gd|story\.gd)|\b(?:arc_beat|arc_source|bind_story_arcs|load_arc)\b|\btext_playtest\.gd\b/;
// Checks that reach the layer and do not name it: two through the campaign, two through a run that the real Main starts or
// continues, whose host attaches the story. select_checks_4083_tests fails on a new check of that kind until it is placed.
const STORY_CHECKS = ['story_beat3_test', 'story_buff_resume_test', 'pause_menu_4302_check', 'title_continue_test'];
const PLAIN_TEST = /^godot\/(?!(?:.*\/)?(?:saves?|saved|fixtures)\/)(?:[\w.-]+\/)*test\/(?:[\w.-]+\/)*[\w-]+_(?:check|test)\.gd$/;
const TEST_LANE = 1000;
const testLane = script => TEST_LANE + parseInt(createHash('sha256').update(script).digest('hex').slice(0, 12), 16);
// Three checks run at a time, so this is 480 s on the runner: the limit ci_plan_tests sets for an area runner too.
const TEST_LANE_SECONDS = 1440, TEST_LANE_SCRIPTS = 40;
// These checks read the text of every .gd file under godot/, test scripts included (select_checks_4083_tests looks for more).
const SOURCE_SCANS = ['faction_colour_source_check', 'hud_svg_keep_4297_check'];

// The current checkout's index, read as data: which of these files are plain tracked files, the check list and its times.
// In the workflow that is the candidate commit. The runner looks again in the merged tree.
function readIndex(files) {
  const git = (...args) => execFileSync('git', args,
    { encoding: 'utf8', maxBuffer: 16 * 1024 * 1024, stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true });
  return {
    tracked: git('ls-files', '--full-name', '--stage', '-z', '--', ...files.map(file => ':(top,literal)' + file)).split('\0')
      .map(entry => /^100644 [a-f0-9]+ 0\t([^\0]+)$/.exec(entry)?.[1]),
    list: git('show', ':godot/tools/ci/godot_checks.txt'),
    times: git('show', ':godot/tools/ci/godot_check_times.txt'),
  };
}

// The numbers of these test scripts, or null when one runner cannot stand in for the wider plan.
function testLanes(files, read) {
  const scripts = files.map(file => file.slice('godot/'.length));
  if (scripts.length > TEST_LANE_SCRIPTS || scripts.some(script => RULES_ENTRY_SCRIPTS.includes(script))) return null;
  try {
    const { tracked, list, times } = read(files);
    if (!files.every(file => tracked.includes(file))) return null;
    // A step row, a gpu row and a retired row are not in here, so a change to one of those scripts keeps its wider plan.
    const rows = new Map([...headlessRows(build({ text: list, files: scripts }).lines.join('\n'))].map(row => [row.script, row.name]));
    if (!scripts.every(script => rows.has(script))) return null;
    const seconds = new Map(times.split(/\r?\n/).map(line => line.split(' ')));
    const total = scripts.reduce((sum, script) => sum + Number(seconds.get(rows.get(script)) ?? 10), 0);
    if (!Number.isFinite(total) || total > TEST_LANE_SECONDS) return null;   // a time that is not a number proves nothing
  } catch { return null; }
  return scripts.map(testLane).sort((a, b) => a - b);
}

function narrowLane(list, enabled, read = readIndex) {
  if (!enabled || list.some(file => covers(RUN_EVERYTHING, file))) return null;
  const game = [...new Set(list)].filter(file => !isDoc(file) && !isToolOnly(file));
  if (!game.length) return null;
  const story = game.every(file => STORY_ARCS.test(file));
  const gameAreas = story ? [STORY_LANE] : game.every(file => PLAIN_TEST.test(file)) ? testLanes(game, read) : null;
  return gameAreas && { gameMode: 'area', gameAreas, gameShards: [1], gameCoreShard: 0, why: [
    story ? `Godot story lane: only story arc text changed (${named(game)}), so one runner runs the checks that load the story layer`
      : `Godot test lane: only test scripts changed (${named(game)}), so one runner runs them and the checks that read them`] };
}
const hostedGamePlan = (list, enabled, read) => narrowLane(list, enabled, read) ?? gamePlan(list, enabled);

// Read literal GDScript links, including nested-class extends. Skip comments and unrelated strings.
const INPUT_TOKENS = new RegExp([
  /#[^\r\n]*|"""[\s\S]*?"""|'''[\s\S]*?'''/,
  /(?:\bextends[ \t]+|\b(?:preload|load|FileAccess\.(?:get_\w+|file_exists|open(?:_\w+)?))\s*\(\s*)(["'])([^"'\r\n]+)\1/,
  /"(?:\\.|[^"\\\r\n])*"|'(?:\\.|[^'\\\r\n])*'/,
].map(pattern => pattern.source).join('|'), 'g');

function scriptInputs(script, source) {
  const inputs = [];
  for (const [, , ref] of source.matchAll(INPUT_TOKENS)) {
    if (!ref) continue;
    const file = ref.startsWith('res://') ? path.posix.normalize(ref.slice(6))
      : ref.includes('://') ? '' : path.posix.join(path.posix.dirname(script), ref);
    if (file && !file.startsWith('../') && !path.posix.isAbsolute(file)) inputs.push(`godot/${file}`);
  }
  return inputs;
}

function* headlessRows(list, includeReads = false) {
  const names = new Set();
  for (const line of list.split(/\r?\n/)) {
    if (!line.startsWith('headless|')) continue;
    const [, script, manifestSetup, args] = line.split('|');
    // Hosted shards leave step rows to the workflow. Only these reads run standalone locally.
    const setup = includeReads && WIDE_READ_CHECKS.includes(script) ? '-' : manifestSetup;
    if (setup?.startsWith('step:')) continue;
    const name = path.posix.basename(script, '.gd');
    if (!setup || !/^[a-zA-Z0-9_-]+$/.test(name) || names.has(name)) {
      throw new Error(`invalid or duplicate headless check name: ${script}`);
    }
    names.add(name);
    yield { name, script, setup, args };
  }
}

function groupChecks(list, shard, readSource = readGodotSource) {
  const group = GAME_GROUPS.find(g => g.shard === shard);
  if (!group) throw new Error(`unknown Godot area: ${shard}`);
  const selected = [];
  for (const { name, script } of headlessRows(list)) {
    const groups = GAME_GROUPS.filter(g => covers(g.inputs, `godot/${script}`) || EXTRA_CHECKS[g.shard]?.includes(name));
    // An unclassified test stays in every group. Follow direct links to non-core inputs only, since a change to a
    // core input already runs the full suite and must not pull its consumers into an unrelated area run.
    if (!groups.length || groups.includes(group) ||
        scriptInputs(script, readSource(script)).some(file => !isCore(file) && covers(group.inputs, file))) {
      selected.push(name);
    }
  }
  if (!selected.length) throw new Error(`no named checks for Godot area ${shard}`);
  return selected;
}

function storyChecks(list, readSource) {
  const names = [...headlessRows(list)].filter(({ name, script }) => script.startsWith('story/') || STORY_CHECKS.includes(name) ||
    STORY_LAYER.test(readSource(script))).map(({ name }) => name);
  if (!names.length) throw new Error('no named checks for the story lane');
  return names;
}

// The checks behind one changed test script: itself, every check that names it, directly or through another test script,
// and the checks that read every script. An unknown number or a check this lane cannot run must fail, never run nothing.
function changedTestChecks(lane, list, scripts, readSource) {
  const changed = scripts.filter(script => PLAIN_TEST.test('godot/' + script) && testLane(script) === lane);
  if (changed.length !== 1) throw new Error(`unknown Godot area: ${lane}`);
  const users = new Map(scripts.map(script => [script, []]));
  for (const script of scripts) {
    for (const [, ref] of readSource(script).matchAll(/["']([^"'\r\n]+\.gd)["']/g)) {
      for (const file of new Set([path.posix.normalize(ref.replace(/^res:\/\//, '')), path.posix.join(path.posix.dirname(script), ref)])) {
        users.get(file)?.push(script);
      }
    }
  }
  const needed = new Set(changed);
  for (const script of needed) for (const user of users.get(script)) needed.add(user);   // visits what it adds
  const step = list.split(/\r?\n/).map(line => line.split('|')).find(([kind, script, setup]) =>
    kind === 'headless' && needed.has(script) && setup?.startsWith('step:'));
  if (step) throw new Error(`${changed[0]} reaches ${step[1]}, which runs in its own workflow step. Dispatch the full checks`);
  const rows = [...headlessRows(list)];
  if (!rows.some(({ script }) => script === changed[0])) throw new Error(`${changed[0]} is not a headless check in this tree. Dispatch the full checks`);
  return rows.filter(({ name, script }) => needed.has(script) || SOURCE_SCANS.includes(name)).map(({ name }) => name);
}

function checksForShard(shard, dir = GODOT_DIR) {
  const list = listText(dir), readSource = script => readGodotSource(script, dir);
  if (shard === STORY_LANE) return storyChecks(list, readSource);
  if (shard >= TEST_LANE) return changedTestChecks(shard, list, testScripts(dir), readSource);
  return groupChecks(list, shard, readSource);
}

// Local runs target changed game areas. Keep the battle/fx group intact here:
// spreading its work over hosted runners is a scheduling decision.
function localGameChecks(paths, dir = GODOT_DIR) {
  const game = paths.filter(file => file.startsWith('godot/') || covers(GAME_TOOLS, file));
  if (!game.length) return [];
  const plan = gamePlan(game, true, false);
  const list = listText(dir);
  const names = plan.gameMode === 'area' && new Set(plan.gameAreas.flatMap(shard =>
    groupChecks(list, shard, script => readGodotSource(script, dir))));
  // The manifest owns eligibility. Probes, stress runs and smoke checks have no naming convention.
  const includeReads = game.some(file => file.startsWith('godot/'));
  return [...headlessRows(list, includeReads)].filter(({ name, script }) =>
    !names || names.has(name) || (includeReads && WIDE_READ_CHECKS.includes(script)));
}

function replay(ref, makePlan) {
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
      const files = paths.filter(Boolean);
      const plan = hostedGamePlan(files, true);
      const { outputs } = makePlan({ paths: files, prHead: sha, prepare: true, area: true });
      if (!outputs.run_game || !outputs.run_godot_prepare || outputs.game_shards !== JSON.stringify(plan.gameShards) ||
          outputs.game_core_shard !== plan.gameCoreShard) throw new Error(`lost Godot coverage for PR #${pr}`);
      const skip = GAME_GROUPS.filter(g => plan.gameMode === 'area' && !plan.gameAreas.includes(g.shard)).map(g => g.name);
      const reason = plan.gameMode === 'full' || !plan.gameCoreShard ? plan.why[0] : 'no changed path matches the skipped groups';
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
  'rules/tools/reseal_tables.gd', 'campaign/test/parity_campaign.gd', 'campaign/test/hunter_scenarios.gd',
  'campaign/test/tree_handoff_test.gd',
];
// The campaign checks also run two read checks that load the campaign UI and the battle script, so they reach most of
// the game. When the rules jobs are skipped, the core game shard must run these two. In full mode that is shard 1.
const WIDE_READ_CHECKS = ['campaign/test/hunter_read_test.gd', 'campaign/test/map_readonly_test.gd'];
// Every file the entry scripts load or read, directly or through what they load (the test above walks the res://
// references and the runners' Node requires, and fails on any file outside this list). The two table files sit inside
// the first two folders. saved_campaign.js starts Godot through the PC profile helper.
const RULES_INPUTS = [
  'godot/rules/', 'godot/campaign/', 'godot/portraits/', 'godot/tools/ci/check_guard.gd', 'godot/project.godot',
  'godot/build_info.json', 'tools/pc/godot_check_profile.js',
];

// Rows of contrib/opus/tools/run_all_checks.js that run only when one of their inputs changes.
const opusFiles = rows => rows.map(row => `contrib/opus/tools/${row}.js`);
const PC_TOOL_OPUS_ROWS = [
  'opus_job_head_tests', 'runner_cleanup_tests', 'opus_job_slots_tests', 'janitor_free_space_1739_tests',
  'janitor_r455_tests', 'runner_job_tests', 'janitor_r505_tests', 'helper_clone_tests', 'relay_push_tests', 'mirror_lock_tests',
  'waiter_loop_tests', 'janitor_relay_stage_tests', 'janitor_1213_tests',
  'repack_relay_mirror_tests', 'prune_relay_branches_tests', 'mirror_cache_1396_tests', 'storage_upkeep_2181_tests',
  'board_events_review_tests', 'pc_jobs_1194_tests', 'gpu_queue_tests', 'setup_disk_tests',
  'overnight_export_tests', 'job_bat_lint_tests', 'report_paths_tests', 'scratch_done_tests', 'salvage_stdin_tests',
  'janitor_4085_tests', 'sparse_worktree_4085_tests', 'janitor_claude_t3_tests',
  'first10min_3878_wrapper_tests', 'run_local_godot_check_tests', 'shared_godot_3398_tests',
];
const PC_TOOL_INPUTS = [
  'tools/pc/', ...opusFiles(PC_TOOL_OPUS_ROWS), ...opusFiles(['test_teardown', 'gpu_test_fixture', 'job_bat_lint', 'sparse_check_inputs']),
  'contrib/opus/tools/first10min_3878_tests.ps1',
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
  ...opusFiles(BROWSER_ROWS),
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
const WORD_LISTS = ['contrib/opus/compute/rename_map_final.md', 'contrib/opus/compute/lore_bible_r9.md'];
const NAMING_INPUTS = ['godot/', ...OLD_GAME_FILES, ...WORD_LISTS, 'contrib/opus/tools/naming_lint_game.js',
  'contrib/opus/tools/naming_lint_allow.json', 'contrib/opus/tools/checks_baseline.json'];
const BOOKKEEPING_ROWS = ['memory_lint_tests', 'doc_check_tests', 'seat_facts_tests', 'retired_names_lint'];
const BOOKKEEPING_HELPERS = ['board_logs', 'sparse_check_inputs'];
const opusToolCache = new Map();
const opusBlobCache = new Map();

function readIndexBlobs(root, rels, requiredRel) {
  const missing = rels.filter(rel => !opusBlobCache.has(rel));
  if (!missing.length) return;
  // Batch missing tracked blobs into one git cat-file --batch process instead of spawning
  // one git show per file when contrib/opus/tools is omitted from disk. In CI, checks.yml
  // materializes these bookkeeping files in the sparse checkout to avoid promisor fetches.
  const raw = execFileSync('git', ['cat-file', '--batch'], {
    cwd: root,
    input: missing.map(rel => ':' + rel + '\n').join(''),
    maxBuffer: 16 * 1024 * 1024,
  });
  let offset = 0;
  for (const rel of missing) {
    const nl = raw.indexOf(10, offset);
    if (nl < 0) throw new Error('unexpected EOF reading git cat-file --batch for ' + rel);
    const header = raw.subarray(offset, nl).toString('utf8');
    const parts = header.split(' ');
    if (parts[1] !== 'blob') {
      offset = nl + 1;
      if (rel === requiredRel) throw new Error(`missing index blob for ${rel}: ${header}`);
      continue;
    }
    const size = Number(parts[2]);
    const start = nl + 1;
    opusBlobCache.set(rel, raw.subarray(start, start + size).toString('utf8'));
    offset = start + size + 1;   // trailing LF after each blob
  }
}

function loadOpusTool(name) {
  if (opusToolCache.has(name)) return opusToolCache.get(name);
  const rel = 'contrib/opus/tools/' + name + '.js';
  const root = path.resolve(__dirname, '../..');
  const file = path.join(root, rel);
  if (fs.existsSync(file)) {
    const mod = require(file);
    opusToolCache.set(name, mod);
    return mod;
  }
  // Sparse checkout without contrib/opus/tools on disk: read any missing bookkeeping files and sibling helpers
  // in one git cat-file --batch process, and cache compiled exports so shared helpers (board_logs) compile once.
  if (!opusBlobCache.has(rel)) {
    const batch = [...new Set([...BOOKKEEPING_ROWS, ...BOOKKEEPING_HELPERS, name])]
      .map(n => 'contrib/opus/tools/' + n + '.js')
      .filter(r => !fs.existsSync(path.join(root, r)) && !opusBlobCache.has(r));
    readIndexBlobs(root, batch.length ? batch : [rel], rel);
  }
  const Module = require('node:module');
  const tool = new Module(file, module);
  tool.filename = file;
  const requireFromTool = tool.require.bind(tool);
  tool.require = id => /^\.\/[\w-]+(?:\.js)?$/.test(id) ? loadOpusTool(id.slice(2).replace(/\.js$/, '')) : requireFromTool(id);
  tool._compile(opusBlobCache.get(rel), file);
  opusToolCache.set(name, tool.exports);
  return tool.exports;
}
const BOOKKEEPING = BOOKKEEPING_ROWS.map(row => [row, loadOpusTool(row).inputGlobs]);
const opusGroup = (what, rows, inputs) => ({ what, rows, inputs: [...inputs, ...opusFiles(rows)] });
const ROW_GROUPS = [
  { what: 'PC tool tests', inputs: PC_TOOL_INPUTS,
    rows: [...PC_TOOL_OPUS_ROWS, 'lane_tools_refresh_selftest', 'exe3055_ships_snapshot_selftest'] },
  opusGroup('PC Windows fixtures', ['bench3374_restore_3532_tests', 'pc_duet_2178_tests', 'ships_snapshot_3504_tests',
    'issue2320_bats_tests', 'pilot3124_tests', 'runner_stall_tests', 'stop_gpu_job_tests', 'runner_selftest'],
    ['tools/pc/', 'tools/recipe/', 'docs/playbooks/pc.md',
      'godot/rules/tools/table_layout.js', 'godot/rules/data/tables.json', 'godot/campaign/data/campaign_tables.json',
      ...opusFiles(['test_teardown', 'job_bat_lint', 'gpu_test_fixture']),
      'contrib/opus/pc/2533/capture_pilots.bat', 'contrib/opus/pc/2827/capture_rows.json']),
  // Issue 4532: the job reads its shot list and the bench, builds its packet with the picture tools, and names hulls
  // from the hull table. pre_push_lint.js, which it loads, has its own entry in ROW_INPUTS.
  opusGroup('Where Ryan Plays', ['where_ryan_plays_tests'], ['tools/pc/', 'godot/bench/', 'godot/render/hull_table.gd',
    'tools/picture_provenance.py', 'tools/picture_font.json', ...opusFiles(['find_python'])]),
  // The cleanup fixture also asserts the wording of RULEBOOK 3.3. A change to the
  // book needs this row without pulling in the rest of the PC runner fixtures.
  opusGroup('ephemeral cleanup', ['janitor_ephemeral_tests'],
    ['tools/pc/', 'docs/RULEBOOK.md', ...opusFiles(['test_teardown', 'pc_ephemeral_lint'])]),
  // solo_steps_lint follows scene and script arguments in every seat's PC jobs.
  opusGroup('GPU slots', ['gpu_slots_tests'], ['tools/pc/', 'tools/recipe/2_shape_ref.bat',
    ...opusFiles(['test_teardown', 'gpu_test_fixture']), /^contrib\/[^/]+\/pc\/.*\.(bat|tmpl)$/i,
    /^godot\/.*\.(gd|tscn)$/, 'godot/project.godot']),
  // CI fixtures read the standing inventory, workflow copies, runner and hashed A16 inputs.
  opusGroup('CI fixtures', ['ci_plan_tests', 'ci_false_red_3050_tests', 'godot_shard_tests', 'auto_pr_body_tests',
    'run_all_checks_live_tests', 'prepush_check_tests'], ['contrib/opus/tools/', 'tools/pc/', 'godot/tools/ci/', ...A16_HASHED_INPUTS,
    'tools/recipe/sheet_fixture_hash.py', 'godot/fx/test/fixtures/', 'godot/rules/data/tables.json',
    'godot/rules/data/faction_ids.json', 'docs/ci/', 'contrib/opus/workflows/', 'contrib/codex/workflows/', 'contrib/codex/issue-2179/', '.claude/hooks/',
    '.gitattributes']),
  opusGroup('ship manifests', ['build_manifest_tests'], ['docs/ship_pipeline/build_sheets/',
    'docs/ship_pipeline/part_libraries/', 'tools/blender/', 'contrib/opus/tools/fixtures/build_manifest_mismatch/',
    'contrib/opus/tools/sparse_check_inputs.js']),
  // check_export reads live game data, hull sizes, effects and fixture assets.
  opusGroup('ship export tests', ['look_warnings_tests', 'open_bore_tests', 'detail_check_tests', 'destruct_v2_tests'],
    ['tools/recipe/', 'tools/blender/', 'tools/picture_provenance.py', 'tools/picture_font.json',
      'godot/fx/', 'godot/render/', 'godot/rules/']),
  opusGroup('ship job tests', ['ship_job_tests', 'publish_ship_tests', 'publish_station_tests'], ['tools/recipe/', 'tools/blender/', 'tools/pc/',
    'tools/colab/', 'godot/rules/', 'docs/ship_pipeline/ship_job/wrappers/',
    ...opusFiles(['find_python', 'ship_job_folder_lock_fixture', 'ship_job_pin_fixture', 'ship_recipe_lock_fixture',
      'job_bat_lint', 'pc_ephemeral_lint'])]),
  // #4043: the hull decimation selftest builds its ship in a temporary folder and reads no game data.
  opusGroup('hull decimation tests', ['decimate_hull_glb_tests'],
    ['tools/recipe/decimate_hull_glb.py', 'tools/recipe/decimate_hull_glb_selftest.py']),
  // #5325: Stage 3 Phase 0 pure-NumPy kit plumbing tests (shard_pack, geometry_guards, pbr_layer0, real GA1/C13 samples).
  { what: 'phase0 kit plumbing tests', rows: ['phase0_kit_plumbing_tests'],
    inputs: ['tools/blender/kits/shared/', 'tools/ci/phase0_kit_plumbing_tests.js',
      'tools/blender/build_sheets/ships/ithar_GA1.py', 'tools/blender/build_sheets/ships/i16_hybrid/',
      'tools/blender/kits/ithar/stack.py', 'tools/blender/kits/ithar/blown_body.py',
      'tools/blender/kits/chorus/stack.py', 'tools/blender/build_sheets/ships/chorus_C13.py',
      'tools/blender/kits/chorus/body.py', 'tools/blender/kits/chorus/plates.py',
      'tools/blender/kits/chorus/armour_variants.py'] },
  opusGroup('VFX bake tests', ['death_pick_a_3562_tests', 'combat_vfx_3563_tests'],
    ['tools/blender/vfx/', 'tools/pc/', ...opusFiles(['find_python', 'job_bat_lint', 'pc_ephemeral_lint'])]),
  { what: 'Claude hook tests', rows: ['guard.test.cjs'], inputs: ['.claude/hooks/', '.claude/settings.json',
    'godot/tools/ci/load_all.gd', ...opusFiles(['board_logs', 'memory_lint_tests', 'doc_check_tests', 'seat_facts_tests'])] },
  // R1 is browser-only. Keep its existing full-suite slot on main and CI edits:
  // removing it starts four heavy PowerShell fixtures together on the second runner.
  opusGroup('R1 browser tests', ['r1_tests'], OLD_GAME_FILES),
  { what: 'naming lint', inputs: NAMING_INPUTS, rows: ['naming_lint_game'] },
  ...BOOKKEEPING.filter(([, inputs]) => !inputs.includes('**'))
    .map(([row, inputs]) => ({ what: row, inputs, rows: [row] })),
];

// ci_false_red_3050_tests also holds the claude/ PR wording of these two documents. Issue 4735: prepush_check_tests starts
// the pre-push lint, and the other two load it through review_verdict.js. An edit there needs these rows, not their groups. Issue 4736:
// where_ryan_plays_tests also loads waiting_work.js, which reads dates with date_near.js.
const LINT_READER = ['tools/ci/pre_push_lint.js'];
const ROW_INPUTS = { ci_false_red_3050_tests: ['docs/RULEBOOK.md', 'CLAUDE.md'], prepush_check_tests: LINT_READER,
  board_events_review_tests: LINT_READER, where_ryan_plays_tests: [...LINT_READER, 'tools/ci/date_near.js'] };

const covers = (list, file) => list.some(entry => entry instanceof RegExp ? entry.test(file) :
  entry.endsWith('/') ? file.startsWith(entry) : file === entry);
const named = list => list.slice(0, 3).join(', ') + (list.length > 3 ? ' and ' + (list.length - 3) + ' more' : '');

// read replaces the Git index in tests.
function select(paths, areaEnabled = false, read = readIndex) {
  const list = paths.filter(Boolean);
  const { why: gameWhy, ...game } = hostedGamePlan(list, areaEnabled, read);
  const browserSkips = list.length && !list.some(p => covers(BROWSER_INPUTS, p)) ? BROWSER_ROWS : [];
  const browserWhy = browserSkips.length ? ['Frozen browser rows skipped: none of their inputs changed.'] : [];
  const everything = why => ({ rules: true, runGame: true, skipRows: browserSkips, browserSkips, ...game,
    why: [why, ...browserWhy, ...gameWhy] });
  if (!list.length) return everything('no changed files found, so every check runs');
  const allowlistOnly = isAllowlistOnlyDiff(list);
  const trigger = allowlistOnly ? null : list.find(p => covers(RUN_EVERYTHING, p));
  if (trigger) return everything(`${trigger} changes the workflow or the check selection, so every check runs`);
  const why = [];
  // A narrow lane holds no rules input: story arcs are not one, and it refuses the test scripts the rules jobs start.
  const lane = game.gameMode === 'area' && !game.gameCoreShard;
  const rulesHit = !lane && list.find(p => covers(RULES_INPUTS, p));
  why.push(rulesHit ? `rules jobs run: ${rulesHit} is a rules input`
    : lane ? 'rules jobs skipped: this change runs in one narrow Godot lane'
    : `rules jobs skipped: none of the ${list.length} changed file(s) is under ${named(RULES_INPUTS)}`);
  const skipRows = [];
  for (const group of ROW_GROUPS) {
    const hit = list.find(p => covers(group.inputs, p));
    if (hit) why.push(`${group.what} run: ${hit} is one of their inputs`);
    else {
      const skipped = group.rows.filter(row => {
        const own = list.find(p => covers(ROW_INPUTS[row] ?? [], p));
        if (own) why.push(`${row} runs: ${own} is one of its inputs`);
        return !own;
      });
      skipRows.push(...skipped);
      why.push(`${group.what} skipped (${skipped.join(', ')}): nothing changed under ${named(group.inputs)}`);
    }
  }
  const runGame = !allowlistOnly && !docsOrToolsOnly(list);
  return { rules: Boolean(rulesHit), runGame, skipRows: [...skipRows, ...browserSkips], browserSkips, ...game,
    why: [...why, ...browserWhy, ...(runGame ? gameWhy : ['Godot game skipped: only docs or non-game tools changed.'])] };
}

// The reason a row is skipped, for run_all_checks.js; undefined for a row the selection never skips.
function skipReason(row) {
  if (BROWSER_ROWS.includes(row)) return 'Frozen browser fixture not needed: none of its inputs changed';
  const group = ROW_GROUPS.find(g => g.rows.includes(row));
  return group && `${group.what} not needed: nothing changed under ${named(group.inputs)}`;
}

function selfTest() {
  // Specify the groups that must run. Also verify the full ordered list of rows waived.
  const pc = 'PC tool tests', ci = 'CI fixtures', ship = 'ship export tests', jobs = 'ship job tests';
  const naming = 'naming lint', seat = 'seat_facts_tests', retired = 'retired_names_lint';
  const windows = 'PC Windows fixtures', where = 'Where Ryan Plays';
  const falseRed = 'ci_false_red_3050_tests';   // one row of the CI fixtures, through ROW_INPUTS
  const pcGroups = [pc, windows, where, 'ephemeral cleanup', 'GPU slots', ci, jobs, 'VFX bake tests'];
  const cases = [
    [['godot/fx/fx_weapons.gd', 'godot/fx/test/fx_weapons_test.gd'], false, ['GPU slots', ship, naming]],
    [['godot/audio/cues.json', 'docs/a.md'], false, [naming, retired]],
    [['contrib/muse/reviews/x/PACK.md'], false, []],
    [['godot/rules/data/tables.json'], true, [windows, ci, ship, jobs, naming]],
    [['godot/campaign/data/campaign_tables.json'], true, [windows, naming]],
    [['godot/portraits/index.json'], true, [naming]],
    [['godot/portraits/nemesis/scars/scars.json'], true, [naming]],
    [['godot/ui/campaign/map_intel.gd'], false, ['GPU slots', naming]],
    [['godot/project.godot'], true, ['GPU slots', naming]],
    [['tools/pc/runner_common.ps1'], false, pcGroups],
    [['tools/pc/godot_check_profile.js'], true, pcGroups],
    [['contrib/opus/tools/run_local_godot_check_tests.js'], false, [pc, ci]],
    [['contrib/opus/tools/shared_godot_3398_tests.js'], false, [pc, ci]],
    [['contrib/opus/tools/where_ryan_plays_tests.js'], false, [where, ci]],
    [['contrib/opus/tools/find_python.js'], false, [where, ci, jobs, 'VFX bake tests']],
    [['godot/bench/where_ryan_plays.json'], false, [where, naming]],
    [['godot/render/hull_table.gd'], false, [where, 'GPU slots', ship, naming]],
    [['tools/picture_provenance.py'], false, [where, ship]],
    [['tools/ci/run_local_godot_check.ps1'], true],
    [['tools/recipe/kit.py'], false, [windows, ship, jobs]],
    [['tools/recipe/decimate_hull_glb.py'], false, [windows, ship, jobs, 'hull decimation tests']],
    [['tools/blender/kits/shared/shard_pack.py'], false, ['ship manifests', ship, jobs, 'phase0 kit plumbing tests']],
    [['tools/blender/kits/ithar/stack.py'], false, ['ship manifests', ship, jobs, 'phase0 kit plumbing tests']],
    [['tools/blender/build_sheets/ships/chorus_C13.py'], false, ['ship manifests', ship, jobs, 'phase0 kit plumbing tests']],
    [['tools/blender/kits/chorus/armour_variants.py'], false, ['ship manifests', ship, jobs, 'phase0 kit plumbing tests']],
    [['contrib/opus/tools/runner_stall_tests.js'], false, [windows, ci]],
    [['contrib/opus/tools/memory_lint.js'], false, [ci]],
    [['contrib/opus/tools/helper_clone_tests.js'], false, [pc, ci]],
    [['contrib/opus/tools/test_teardown.js'], false, [pc, windows, 'ephemeral cleanup', 'GPU slots', ci]],
    [['contrib/opus/pc/sky/sky_2662_files.py'], false, [pc]],
    [['contrib/opus/tools/r1_tests.js'], false, [ci, 'R1 browser tests']],
    [['contrib/opus/tools/naming_lint_allow.json'], false, [ci, naming]],
    [['contrib/opus/tools/authored_fx_allow.json'], false, [ci]],
    [['ui3d.js'], false, ['R1 browser tests', naming]],
    [['contrib/opus/compute/rename_map_final.md'], false, [naming]],
    [['contrib/opus/compute/lore_bible_r9.md'], false, [naming]],
    [['docs/a.md', '.github/workflows/checks.yml'], true],
    [['.github/actions/setup-godot/action.yml'], true],
    [['tools/ci/select_checks.js'], true],
    [['tools/ci/standing_seconds.json'], true],
    [['tools/ci/ui_voice_lint_baseline.json'], false, []],
    [['tools/ci/big_files_allowlist.json'], false, []],
    [['tools/ci/ui_voice_lint_baseline.json', 'tools/ci/big_files_allowlist.json'], false, []],
    [['tools/ci/ui_voice_lint_baseline.json', 'docs/a.md'], false, [retired]],
    [['tools/ci/ui_voice_lint_baseline.json', 'tools/ci/ui_voice_lint.js'], false, []],
    [['tools/ci/ui_voice_lint_baseline.json', 'tools/ci/plan.js'], true],
    [['tools/ci/ui_voice_lint_baseline.json', 'contrib/opus/tools/run_all_checks.js'], true],
    [['tools/ci/ui_voice_lint_baseline.json', 'godot/audio/cues.json'], true],
    [['godot/ui/battle/hud.gd', 'tools/ci/big_files_allowlist.json'], true],
    [['tools/ci/ui_voice_lint_baseline.json '], true],
    [['tools/ci/ui_voice_lint.js', 'tools/ci/plan.js'], true],
    [['tools/ci/ui_voice_lint.js', 'tools/ci/ceilings_guard_tests.js'], false, []],
    [['tools/ci/date_near.js'], false, [seat, 'where_ryan_plays_tests']],
    [['tools/ci/pre_push_lint.js'], false, ['prepush_check_tests', 'board_events_review_tests', 'where_ryan_plays_tests']],
    [['contrib/opus/tools/run_all_checks.js'], true],
    [[], true],
    [['docs/examples/AGENTS.md'], false, [retired]],
    [['docs/RULEBOOK.md'], false, ['ephemeral cleanup', falseRed, seat, retired]],
    [['CLAUDE.md'], false, [falseRed, seat, retired]],
    [['tools/pc/facts.json'], false, [...pcGroups, seat]],
    [['tools/pc/codex_issue.bat'], false, [...pcGroups, seat]],
    [['contrib/opus/tools/board_logs.js'], false, [ci, 'Claude hook tests', seat]],
    [['HANDOFF.md', 'godot/rules/data/tables.json'], true, [windows, ci, ship, jobs, naming, seat, retired]],
    [['docs/playbooks/pc.md'], false, [windows, seat, retired]],
  ];
  for (const p of ['contrib/opus/LOOP.md', 'HANDOFF.md', 'AGENTS.md', 'GLOSSARY.md',
    '.claude/rules/pc-harness.md', 'docs/plans/pc/guard.md',
    '.agents/skills/ship-kit/SKILL.md']) cases.push([[p], false, [seat, retired]]);
  for (const p of ['contrib/opus/FINDINGS.md', 'contrib/opus/findings/R540.md', 'contrib/opus/loop/2026-12-03T0000Z.md']) {
    cases.push([[p], false, [seat]]);
  }
  let bad = 0;
  for (const [paths, rules, run] of cases) {
    const got = select(paths);
    const want = ROW_GROUPS.filter(g => run && !run.includes(g.what)).flatMap(g => g.rows).filter(row => !run.includes(row));
    if (paths.length && !paths.some(p => covers(BROWSER_INPUTS, p))) want.push(...BROWSER_ROWS);
    if (got.rules !== rules || got.skipRows.join() !== want.join()) {
      bad++;
      console.log(`FAIL: ${paths} gave rules=${got.rules} skip_rows=${got.skipRows.join()}, want rules=${rules} skip_rows=${want.join()}`);
    }
  }
  for (const row of ROW_GROUPS.flatMap(g => g.rows)) if (!skipReason(row)) { bad++; console.log(`FAIL: no reason for ${row}`); }
  if (skipReason('naming_lint_game.test') || skipReason('fast_selection_test')) { bad++; console.log('FAIL: a row outside the groups has a skip reason'); }
  // Changed paths, the runners and (for an area plan) the area groups those runners share.
  const areaCases = [
    [['godot/fx/fx_weapons.gd'], FULL_GAME_SHARDS],
    [['godot/ui/test/front_end_test.gd'], [1, 2, 3, 4, 5], [2]],
    [['godot/ui/theme/tokens.gd'], [1, 2, 3, 4, 5], [2]],
    [['godot/campaign/data/campaign_tables.json'], [1, 2, 3], [3]],
    [['godot/audio/a.wav', 'godot/music/b.ogg', 'docs/a.md'], [1], [4]],
    [['godot/portraits/a.webp'], [1], [5]],
    [['godot/ui/battle/hud.gd'], [1, 2, 3, 4, 5], [2, 6]],
    [['godot/ui/battle/hud.gd', 'tools/recipe/kit.py', 'tools/ci/ui_voice_lint.js'], [1, 2, 3, 4, 5], [2, 6]],
    [['godot/ui/battle/hud.gd', 'tools/ci/ui_voice_lint_baseline.json', 'tools/ci/big_files_allowlist.json'], FULL_GAME_SHARDS],
    [['tools/ci/ui_voice_lint_baseline.json', 'godot/audio/cues.json'], FULL_GAME_SHARDS],
    [[' tools/ci/ui_voice_lint_baseline.json'], FULL_GAME_SHARDS],
    [['godot/ui/battle/hud.gd', 'tools/pc/godot_check_profile.js'], FULL_GAME_SHARDS],
    [['godot/ui/battle/hud.gd', 'contrib/opus/tools/run_all_checks.js'], FULL_GAME_SHARDS],
    [['godot/ui/battle/hud.gd', 'godot/scenes/battle/test/hud_test.gd'], FULL_GAME_SHARDS],
    [['godot/ui/battle/hud.gd', 'godot/ui/campaign/map_intel.gd', 'godot/audio/a.wav'], [1, 2, 3, 4, 5], [2, 3, 4, 6]],
    [['godot/ui/campaign/map_intel.gd', 'godot/audio/a.wav'], [1, 2, 3, 4, 5], [2, 3, 4]],
    [['godot/portraits/a.webp', 'godot/new_area/foo.gd'], FULL_GAME_SHARDS],
    [['godot/fx/a.gd', '.github/workflows/checks.yml'], FULL_GAME_SHARDS],
    [['godot/audio/a.wav', 'tools/ci/select_checks.js'], FULL_GAME_SHARDS],
    [['docs/a.md'], FULL_GAME_SHARDS],
    [[], FULL_GAME_SHARDS],
    ...GAME_CORE.map(p => [[p.endsWith('/') ? `${p}input.gd` : p], FULL_GAME_SHARDS]),
    ...['godot/main/main.gd.uid', 'godot/campaign/round_save.gd', 'godot/campaign/test/saved/a.json',
      'godot/scenes/battle/save_quit_handoff.gd'].map(p => [[p], FULL_GAME_SHARDS]),
  ];
  // No index: a test script keeps its area plan when the check list cannot be read.
  const noIndex = () => { throw new Error('no index'); };
  for (const [paths, want, areas = []] of areaCases) {
    const off = select(paths);
    const on = select(paths, true, noIndex);
    const mode = areas.length ? 'area' : 'full';
    const skipped = GAME_GROUPS.filter(g => areas.length && !areas.includes(g.shard));
    if (off.gameMode !== 'full' || off.gameShards.join() !== FULL_GAME_SHARDS.join() || off.gameCoreShard !== 1 ||
        on.gameMode !== mode || on.gameShards.join() !== want.join() || on.gameCoreShard !== 1 ||
        on.gameAreas.join() !== areas.join() ||
        off.rules !== on.rules || off.skipRows.join() !== on.skipRows.join() ||
        skipped.some(g => !on.why.some(line => line.startsWith(`Godot ${g.name} group skipped: `)))) {
      bad++;
      console.log(`FAIL: ${JSON.stringify(paths)} gave game_mode=${on.gameMode} game_shards=${on.gameShards} areas=${on.gameAreas}, want ${mode} ${want} areas=${areas}`);
    }
  }
  // Issue 4735: the narrow lanes, with a made-up index.
  const arc = 'godot/story/data/arcs/chorus.json', test = 'godot/fx/test/a_check.gd', other = 'godot/rules/test/b_test.gd';
  const index = files => ({ tracked: files.filter(file => !file.includes('gone')), times: 'slow_check 1441\na_check 20\n',
    list: 'headless|fx/test/seam_check.gd|step:its own step|-|x\ngpu|fx/test/window_check.gd|-|-|x\n' });
  const lanes = [
    [[arc, 'godot/story/data/arcs/new_one.json', 'docs/a.md', 'tools/pc/runner.ps1'], [STORY_LANE]],
    [[test, 'contrib/opus/tools/story_copy_tests.js'], [testLane('fx/test/a_check.gd')]],
    [[test, other, test], [testLane('fx/test/a_check.gd'), testLane('rules/test/b_test.gd')].sort((a, b) => a - b)],
    ...[[arc, test], [arc, 'godot/story/data/arcs.json'], [arc, 'godot/story/arc.gd'], [arc, '.github/a.yml'], [test, 'godot/fx/fx.gd'],
      [test, 'godot/fx/test/helper.gd'], [test, 'godot/tools/ci/godot_checks.txt'], [test, 'tools/ci/plan.js'],
      [arc, 'tools/ci/ui_voice_lint_baseline.json'], [test, 'tools/ci/big_files_allowlist.json'],
      ['godot/fx/test/gone_check.gd'], ['godot/fx/test/seam_check.gd'], ['godot/fx/test/window_check.gd'], ['godot/fx/test/slow_check.gd'],
      ['godot/rules/test/saved/a_check.gd'], ['godot/rules/test/safety/ruled_numbers_test.gd'], ['godot/fx/a_check.gd'],
      ['godot/fx/test/a_check.gd.uid'], ['godot/rules/test/saved/results.json'], [], ['docs/a.md'],
      Array.from({ length: TEST_LANE_SCRIPTS + 1 }, (_, i) => `godot/ui/test/n${i}_check.gd`)].map(paths => [paths, null]),
  ];
  for (const [paths, want] of lanes) {
    const on = select(paths, true, index), off = select(paths, false, index), narrow = on.gameMode === 'area' && !on.gameCoreShard;
    if (narrow !== Boolean(want) || off.gameMode !== 'full' || on.skipRows.join() !== off.skipRows.join() ||
        (want ? on.gameAreas.join() !== want.join() || on.gameShards.join() !== '1' || on.rules || !on.runGame : on.rules !== off.rules)) {
      bad++;
      console.log(`FAIL: lane for ${JSON.stringify(paths)} gave areas=${on.gameAreas} shards=${on.gameShards} rules=${on.rules}, want ${want}`);
    }
  }
  // The existing changes job has a sparse checkout without the Godot list.
  const battleTests = 'scenes/battle/test/';
  const fixture = ['fx/test/effect.gd', 'ui/test/menu.gd', 'campaign/test/map.gd', 'audio/test/sound.gd',
    'portraits/test/campaign_face_check.gd', `${battleTests}volley_voice_check.gd`, `${battleTests}hit_timing_check.gd`,
    'fx/test/audio_read.gd', 'fx/test/audio_load.gd', 'fx/test/audio_bytes.gd',
    `${battleTests}audio_preload_check.gd`, 'tools/test/shared.gd']
    .map(script => `headless|${script}|-|-|test`).concat(WIDE_READ_CHECKS.map(script => `headless|${script}|step:fixture|-|test`)).join('\n');
  const sources = new Map([
    [`${battleTests}hit_timing_check.gd`, 'class RecSfx extends "res://audio/sfx.gd":\n\tpass'],
    [`${battleTests}audio_preload_check.gd`, "const CUES = preload('../../../audio/cues.gd')"],
    ['fx/test/audio_read.gd', 'FileAccess.open("res://audio/cues.json", FileAccess.READ)'],
    ['fx/test/audio_load.gd', "load ( '../../audio/sfx.gd' )"],
    ['fx/test/audio_bytes.gd', 'FileAccess.get_file_as_bytes("res://audio/cue.wav")'],
    ['fx/test/effect.gd', '# preload("res://audio/sfx.gd")\nconst TEXT = \'extends "res://audio/sfx.gd"\'\n' +
      '# load("res://audio/sfx.gd")\nconst NOTE = \'FileAccess.get_file_as_string("res://audio/cues.json")\''],
  ]);
  const readFixture = script => sources.get(script) ?? '';
  const audio = select(['godot/audio/sfx.gd'], true);
  const audioRuns = audio.gameAreas.flatMap(shard => groupChecks(fixture, shard, readFixture));
  const wantAudio = ['sound', 'volley_voice_check', 'hit_timing_check', 'audio_read', 'audio_load', 'audio_bytes',
    'audio_preload_check', 'shared'];
  if (audio.gameMode !== 'area' || audio.gameAreas.join() !== '4' || audio.gameShards.join() !== '1' || audio.gameCoreShard !== 1 || audio.rules ||
      audioRuns.join() !== wantAudio.join()) {
    bad++;
    console.log(`FAIL: audio-only fixture gave shards=${audio.gameShards}, core=${audio.gameCoreShard}, rules=${audio.rules}, named checks=${audioRuns}`);
  }
  // A checkout whose list holds no headless rows (the godot_shard_tests merge fixture) uses the fixture too (Board a5de94a2).
  const real = fs.existsSync(path.join(GODOT_DIR, 'tools/ci/godot_checks.txt')) ? listText(GODOT_DIR) : '';
  const hasGodot = /^headless\|/m.test(real);
  const list = hasGodot ? real : fixture;
  const byGroup = AREA_SHARDS.map(shard => groupChecks(list, shard, hasGodot ? readGodotSource : readFixture));
  const names = new Set(byGroup.flat());
  const runnable = list.split(/\r?\n/).filter(line => line.startsWith('headless|') && !line.split('|')[2]?.startsWith('step:'));
  if (names.size !== runnable.length || !byGroup[3].includes('volley_voice_check') ||
      !byGroup[3].includes('hit_timing_check') || !byGroup[4].includes('campaign_face_check')) {
    bad++;
    console.log('FAIL: area groups did not cover the runnable list or dropped a cross-area check');
  }
  console.log(bad ? `FAIL: ${bad} selection or group checks` :
    `PASS: ${cases.length} existing selection cases, ${areaCases.length} area cases, ${lanes.length} lane cases, ${names.size} headless checks covered\n` +
    `PASS: audio-only fixture runs named checks ${audioRuns.join(', ')} with the core on shard ${audio.gameCoreShard} and rules jobs off`);
  return bad ? 1 : 0;
}

// Export before the replay CLI loads the planner, which uses this module.
module.exports = { select, checksForShard, testLane, STORY_LANE, SOURCE_SCANS, NODE_TOOLS, localGameChecks, skipReason, covers, a16InputChanged, a16HashedInputChanged, RUN_EVERYTHING, RULES_ENTRY_SCRIPTS, WIDE_READ_CHECKS,
  RULES_INPUTS, ROW_GROUPS, BROWSER_ROWS, BROWSER_INPUTS, headlessRows };

if (require.main === module) {
  const [mode, arg] = process.argv.slice(2);
  if (mode === '--self-test') process.exit(selfTest());
  try {
    if (mode === '--replay') console.log(replay(arg ?? 'origin/main', require('./plan').makePlan));
    else if (mode === '--group-checks') console.log(checksForShard(Number(arg)).join(' '));
    else {
      const paths = fs.readFileSync(mode, 'utf8').split(/\r?\n/);
      const r = select(paths, process.env.GODOT_CHANGED_AREA_CHECKS === '1');
      const game = r.runGame;
      console.log(`rules=${r.rules}`);
      console.log(`skip_rows=${r.skipRows.join(',')}`);
      console.log(`run_game=${game}`);
      console.log(`game_mode=${game ? r.gameMode : 'none'}`);
      console.log(`game_areas=${JSON.stringify(game ? r.gameAreas : [])}`);
      console.log(`game_shards=${JSON.stringify(game ? r.gameShards : [])}`);
      console.log(`game_core_shard=${game ? r.gameCoreShard : 0}`);
      for (const line of r.why) console.log('why: ' + line);
    }
  } catch (err) {
    console.error(`FAIL: ${err.message}`);
    process.exitCode = 1;
  }
}
