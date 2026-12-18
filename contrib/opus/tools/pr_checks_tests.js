'use strict';
const assert = require('node:assert/strict');
const { assess, savedResultsChanged, hasRulesChange, keepRulesChange } = require('../../../tools/ci/pr_checks.js');
const repo = 'test/game', branch = 'codex/issue-2341', sha = '1'.repeat(40);
const pull = { number: 7, state: 'open', base: { ref: 'main', repo: { full_name: repo } }, head: { ref: branch, sha, repo: { full_name: repo } } };
const paths = ['godot/rules/test/saved/results.json'];
assert.equal(savedResultsChanged(['godot/rules/test/saved/records/t1.jsonl.br']), true);
assert.equal(savedResultsChanged(['godot/campaign/test/saved/hunter.txt.br']), true);
assert.equal(savedResultsChanged(['godot/campaign/test/saved/results.json']), true);
assert.equal(savedResultsChanged(['godot/rules/test/saved/diff_vs_main.js', 'godot/campaign/test/saved/changes_2205.txt']), false);
assert.equal(hasRulesChange('````text\n```\nRules change: copied example\n````\n<!-- Rules change: hidden -->\nRules change: \t'), false);
assert.equal(hasRulesChange('## Results\r\nRules change: ship fit changes the saved battle\r\n'), true);
assert.equal(keepRulesChange('Refreshed summary\n', 'Rules change: explain the saved battle\r\n'),
  'Rules change: explain the saved battle\n\nRefreshed summary\n');
assert.equal(keepRulesChange('Rules change: newer reason\n', 'Rules change: old reason\n'), 'Rules change: newer reason\n');
assert.equal(keepRulesChange('Refreshed summary\n', '~~~text\nRules change: example only\n~~~\n'), 'Refreshed summary\n');
assert.equal(keepRulesChange('Refreshed summary\n', '<!-- Rules change: hidden -->'), 'Refreshed summary\n');
assert.deepEqual(assess([], repo, branch, sha, []), { prHeadSha: '', error: '' });
assert.match(assess([], repo, branch, sha, paths).error, /not yet the head/);
assert.match(assess([pull], repo, branch, sha, paths).error, /Add a nonempty/);
assert.deepEqual(assess([{ ...pull, body: 'Rules change: explain the new results' }], repo, branch, sha, paths), { prHeadSha: sha, error: '' });
// Issue 3215: a stacked PR into another same-repo branch is verified by its exact head too; a base in another repo is not.
assert.equal(assess([{ ...pull, base: { ref: 'claude/project-thread-x', repo: { full_name: repo } } }], repo, branch, sha, []).prHeadSha, sha);
for (const p of [{ ...pull, base: { ref: 'main', repo: { full_name: 'other/fork' } } }, { ...pull, state: 'closed' }, { ...pull, head: { ...pull.head, sha: '2'.repeat(40) } }, { ...pull, head: { ...pull.head, repo: { full_name: 'other/fork' } } }]) {
  assert.equal(assess([p], repo, branch, sha, []).prHeadSha, '');
}
assert.throws(() => assess({ message: 'API unavailable' }, repo, branch, sha, []), /did not return/);
console.log('PASS: exact open PR heads and required rules notes for saved result changes');
