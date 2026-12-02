'use strict';
// Issue 2383: decides which slow checks a pull request needs, from the files it changes against its merge base with main.
// checks.yml's "What changed" job is the only caller that decides; it runs this after tools/ci/docs_only.js.
// Usage: node tools/ci/select_checks.js <file with one changed path per line>
//   prints rules=true|false, skip_rows=<comma list of run_all_checks.js rows> and one "why:" line per decision.
// Self-test: node tools/ci/select_checks.js --self-test
// Main, a hand dispatch without a base and a non-main base never reach this file: checks.yml runs everything there.
// Kept narrow on purpose: an empty or unreadable list, a workflow change or a change to this selection runs everything.
// Never weakens what a check tests; it only chooses when a check runs. A path ending in '/' covers that whole folder.
const fs = require('fs');

// Any of these runs every check, whatever else changed.
const RUN_EVERYTHING = ['.github/', 'tools/ci/', 'contrib/opus/tools/run_all_checks.js'];

// The two rules jobs in checks.yml ("Godot rules (saved results)" and "Rules safety net"). Their runner scripts start these
// Godot scripts (contrib/opus/tools/workflow_config_tests.js reads every res:// script the runners name and fails on a new
// one that is not listed here).
const RULES_ENTRY_SCRIPTS = [
  'rules/test/parity_main.gd', 'rules/test/thread_test.gd', 'rules/test/safety/ruled_numbers_test.gd',
  'rules/tools/reseal_tables.gd', 'campaign/test/parity_campaign.gd', 'campaign/test/nem_scenarios.gd',
  'campaign/test/tree_handoff_test.gd',
];
// The campaign checks also run two read checks that load the campaign UI and the battle script, so they reach most of
// the game. When the rules jobs are skipped, Godot game checks shard 1 runs these two instead (checks.yml), so they run
// on every code PR exactly as before.
const WIDE_READ_CHECKS = ['campaign/test/nem_read_test.gd', 'campaign/test/map_readonly_test.gd'];
// Every file the entry scripts load or read, directly or through what they load (the test above walks the res://
// references and fails on any file outside this list). The two table files sit inside the first two folders.
const RULES_INPUTS = [
  'godot/rules/', 'godot/campaign/', 'godot/portraits/', 'godot/tools/ci/check_guard.gd', 'godot/project.godot',
  'godot/build_info.json',
];

// Rows of contrib/opus/tools/run_all_checks.js that run only when one of their inputs changes. Measured Nov 27 to 29 on
// GitHub: about 1,000 of the standing checks' 1,549 s, plus 139 s of naming lint.
const PC_TOOL_FOLDERS = ['tools/pc/', 'contrib/opus/tools/', 'tools/recipe/'];
const OLD_GAME_FILES = ['data.js', 'core.js', 'battle.js', 'campaign_meta.js', 'campaign_run.js', 'campaign3d.js', 'ui3d.js',
  'main3d.js', 'head.html'];
// naming_lint_game.js scans the old game files and godot/, with the rename map and lore bible as its word lists; its
// allow list and baseline live in contrib/opus/tools/.
const WORD_LISTS = ['contrib/opus/compute/rename_map_final.md', 'contrib/opus/compute/lore_bible_r8.md'];
const NAMING_INPUTS = ['godot/', ...OLD_GAME_FILES, ...WORD_LISTS, 'contrib/opus/tools/'];
// Issue 2731: keep bookkeeping checks on main and branches that change the live bookkeeping docs.
const BOOKKEEPING_INPUTS = [
  'contrib/opus/FINDINGS.md', 'contrib/opus/LOOP.md', 'HANDOFF.md', 'AGENTS.md', 'CLAUDE.md',
  'docs/RULEBOOK.md', '.claude/rules/',
];
const ROW_GROUPS = [
  { what: 'PC tool tests', inputs: PC_TOOL_FOLDERS,
    rows: ['opus_job_head_tests', 'runner_cleanup_tests', 'opus_job_slots_tests', 'janitor_free_space_1739_tests',
      'janitor_r455_tests', 'runner_job_tests'] },
  // r1_tests runs the old browser game files, reads the Nemesis scar list, and wants zero naming lint hard hits in the old
  // game files, godot/rules, godot/campaign and godot/ui/campaign (the lint judges each file on its own).
  { what: 'R1 rules fix tests',
    inputs: [...PC_TOOL_FOLDERS, ...OLD_GAME_FILES, ...WORD_LISTS, 'godot/rules/', 'godot/campaign/', 'godot/ui/campaign/',
      'godot/portraits/nemesis/scars/scars.json'],
    rows: ['r1_tests'] },
  { what: 'naming lint', inputs: NAMING_INPUTS, rows: ['naming_lint_game'] },
  { what: 'bookkeeping checks', inputs: BOOKKEEPING_INPUTS,
    rows: ['memory_lint_tests', 'doc_check_tests', 'seat_facts_tests', 'retired_names_lint'] },
];

const covers = (list, file) => list.some(entry => (entry.endsWith('/') ? file.startsWith(entry) : file === entry));
const named = list => list.slice(0, 3).join(', ') + (list.length > 3 ? ' and ' + (list.length - 3) + ' more' : '');

function select(paths) {
  const list = paths.map(p => p.trim()).filter(Boolean);
  const everything = why => ({ rules: true, skipRows: [], why: [why] });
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
  return { rules: Boolean(rulesHit), skipRows, why };
}

// The reason a row is skipped, for run_all_checks.js; undefined for a row the selection never skips.
function skipReason(row) {
  const group = ROW_GROUPS.find(g => g.rows.includes(row));
  return group && `${group.what} not needed: nothing changed under ${named(group.inputs)}`;
}

function selfTest() {
  const tools = ROW_GROUPS[0].rows;
  const bookkeeping = ['memory_lint_tests', 'doc_check_tests', 'seat_facts_tests', 'retired_names_lint'];
  const skipDocs = [...tools, 'r1_tests', 'naming_lint_game'];
  const skipRules = [...tools, 'r1_tests', ...bookkeeping];
  const skipTools = [...tools, ...bookkeeping];
  const cases = [
    ['an fx-only PR', ['godot/fx/fx_weapons.gd', 'godot/fx/test/fx_weapons_test.gd'], false, skipRules],
    ['a sound and docs PR', ['godot/audio/cues.json', 'docs/a.md'], false, skipRules],
    ['a docs-only PR', ['contrib/muse/reviews/x/PACK.md'], false, [...skipDocs, ...bookkeeping]],
    ['a tables PR', ['godot/rules/data/tables.json'], true, skipTools],
    ['a campaign tables PR', ['godot/campaign/data/campaign_tables.json'], true, skipTools],
    ['a portraits PR', ['godot/portraits/index.json'], true, skipRules],
    ['a scar list PR', ['godot/portraits/nemesis/scars/scars.json'], true, skipTools],
    ['a campaign UI PR', ['godot/ui/campaign/map_intel.gd'], false, skipTools],
    ['a project settings PR', ['godot/project.godot'], true, skipRules],
    ['a tools/pc PR', ['tools/pc/runner.ps1'], false, ['naming_lint_game', ...bookkeeping]],
    ['a recipe PR', ['tools/recipe/kit.py'], false, ['naming_lint_game', ...bookkeeping]],
    ['a contrib/opus/tools PR', ['contrib/opus/tools/memory_lint.js'], false, bookkeeping],
    ['an old game file PR', ['ui3d.js'], false, skipTools],
    ['a rename map PR', ['contrib/opus/compute/rename_map_final.md'], false, skipTools],
    ['a workflow PR', ['docs/a.md', '.github/workflows/checks.yml'], true, []],
    ['a local action PR', ['.github/actions/setup-godot/action.yml'], true, []],
    ['a selection PR', ['tools/ci/select_checks.js'], true, []],
    ['a runner PR', ['contrib/opus/tools/run_all_checks.js'], true, []],
    ['an empty list', [], true, []],
    ['a handbook example', ['docs/examples/AGENTS.md'], false, [...skipDocs, ...bookkeeping]],
    ['a bookkeeping doc plus rules', ['HANDOFF.md', 'godot/rules/data/tables.json'], true, tools],
  ];
  for (const p of ['contrib/opus/FINDINGS.md', 'contrib/opus/LOOP.md', 'HANDOFF.md', 'AGENTS.md', 'CLAUDE.md',
    'docs/RULEBOOK.md', '.claude/rules/pc-harness.md']) cases.push([p, [p], false, skipDocs]);
  let bad = 0;
  for (const [what, paths, rules, skip] of cases) {
    const got = select(paths);
    if (got.rules !== rules || got.skipRows.join() !== skip.join()) {
      bad++;
      console.log(`FAIL: ${what} gave rules=${got.rules} skip_rows=${got.skipRows.join()}, want rules=${rules} skip_rows=${skip.join()}`);
    }
  }
  for (const row of ROW_GROUPS.flatMap(g => g.rows)) if (!skipReason(row)) { bad++; console.log(`FAIL: no reason for ${row}`); }
  if (skipReason('naming_lint_game.test') || skipReason('fast_selection_test')) { bad++; console.log('FAIL: a row outside the groups has a skip reason'); }
  console.log(bad ? `FAIL: ${bad} of ${cases.length} selection cases` : `PASS: ${cases.length} selection cases`);
  return bad ? 1 : 0;
}

if (require.main === module) {
  if (process.argv[2] === '--self-test') process.exit(selfTest());
  const r = select(fs.readFileSync(process.argv[2], 'utf8').split('\n'));
  console.log(`rules=${r.rules}`);
  console.log(`skip_rows=${r.skipRows.join(',')}`);
  for (const line of r.why) console.log('why: ' + line);
}

module.exports = { select, skipReason, covers, RUN_EVERYTHING, RULES_ENTRY_SCRIPTS, WIDE_READ_CHECKS, RULES_INPUTS, ROW_GROUPS };
