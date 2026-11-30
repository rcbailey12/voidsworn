'use strict';
const assert = require('node:assert/strict');
const { assess, savedResultsChanged, hasRulesChange } = require('../../../tools/ci/pr_checks.js');
const { selectChecks } = require('./run_all_checks.js');
const repo = 'test/game', branch = 'codex/issue-2341', sha = '1'.repeat(40);
const pull = { number: 7, state: 'open', base: { ref: 'main', repo: { full_name: repo } }, head: { ref: branch, sha, repo: { full_name: repo } } };
const paths = ['godot/rules/test/saved/results.json'];
assert.equal(savedResultsChanged(['godot/rules/test/saved/records/t1.jsonl.br']), true);
assert.equal(savedResultsChanged(['godot/campaign/test/saved/nem.txt.br']), true);
assert.equal(savedResultsChanged(['godot/campaign/test/saved/results.json']), true);
assert.equal(savedResultsChanged(['godot/rules/test/saved/diff_vs_main.js', 'godot/campaign/test/saved/changes_2205.txt']), false);
assert.equal(hasRulesChange('````text\n```\nRules change: copied example\n````\n<!-- Rules change: hidden -->\nRules change: \t'), false);
assert.equal(hasRulesChange('## Results\r\nRules change: ship fit changes the saved battle\r\n'), true);
assert.deepEqual(assess([], repo, branch, sha, []), { prHeadSha: '', error: '' });
assert.match(assess([], repo, branch, sha, paths).error, /not yet the head/);
assert.match(assess([pull], repo, branch, sha, paths).error, /Add a nonempty/);
assert.deepEqual(assess([{ ...pull, body: 'Rules change: explain the new results' }], repo, branch, sha, paths), { prHeadSha: sha, error: '' });
for (const p of [{ ...pull, state: 'closed' }, { ...pull, head: { ...pull.head, sha: '2'.repeat(40) } }, { ...pull, head: { ...pull.head, repo: { full_name: 'other/fork' } } }]) {
  assert.equal(assess([p], repo, branch, sha, []).prHeadSha, '');
}
assert.throws(() => assess({ message: 'API unavailable' }, repo, branch, sha, []), /did not return/);

for (const [label, changed, rules, pc_tools, naming] of [
  ['FX-only PR', ['godot/fx/fx_weapons.gd'], false, false, true],
  ['sound-only PR', ['godot/audio/cues.json'], false, false, true],
  ['battle tables PR', ['godot/rules/data/tables.json'], true, false, true],
  ['campaign tables PR', ['godot/campaign/data/campaign_tables.json'], true, false, true],
  ['tools/pc PR', ['tools/pc/runner_common.ps1'], false, true, false],
  ['Opus tools PR', ['contrib/opus/tools/runner_cleanup_tests.js'], false, true, false],
  ['recipe PR', ['tools/recipe/stage5_fail_selftest.js'], false, true, false],
  ['workflow PR', ['.github/workflows/checks.yml'], true, true, true],
  ['action change', ['.github/actions/setup-godot/action.yml'], true, true, true],
  ['selector change', ['contrib/opus/tools/run_all_checks.js'], true, true, true],
  ['main or full run', null, true, true, true],
  ['no changes', [], false, false, false],
  ['review docs', ['docs/RULEBOOK.md'], false, false, false],
  ['rename text', ['contrib/opus/compute/rename_map_final.md'], false, false, true],
  ['lore vocabulary', ['contrib/opus/compute/lore_bible_r8.md'], false, false, true],
  ['old game text', ['ui3d.js'], false, false, true],
  ['not tool or rules paths', ['tools/pc-other/a.js', 'godot/rules-notes.txt'], false, false, true],
]) {
  const { plan, messages } = selectChecks(changed);
  assert.deepEqual(plan, { rules, pc_tools, naming }, label);
  assert.ok(messages.every(line => /^(RUN|SKIP): .+ \| .+/.test(line)), label);
}
for (const dependency of ['godot/project.godot', 'godot/build_info.json', 'godot/tools/ci/check_guard.gd',
  'godot/story/data/voices.json', 'godot/scenes/battle/battle.gd', 'godot/ui/campaign/map_intel.gd',
  'godot/ui/campaign/map3d_props.gd', 'godot/render/hull_table.gd']) {
  assert.equal(selectChecks([dependency]).plan.rules, true, dependency);
}
console.log('PASS: exact PR heads, saved-result notes and rules, PC tool and naming path fixtures');
