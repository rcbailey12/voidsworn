'use strict';
// Issue 946: --fast runs the rows that are actually fast.
// Proves the selection contract of run_all_checks.js:
//   - row names are unique and retired browser gates are absent;
//   - fastSelected() returns exactly the rows marked fast plus the gate, even with no fast mark on the gate;
//   - representative rows land on the expected side, including the two slow Windows matrices;
//   - the CLI agrees: --fast --only on an unmarked row prints "SKIP: fast".
// A plain run still runs every row; that is proven by the delivery run of the
// suite itself, not inside this test (a nested full run would take minutes).
const path = require('path');
const { spawnSync } = require('child_process');
const { buildChecks, fastSelected, selectionSkips, ROOT } = require('./run_all_checks.js');
const { ROW_GROUPS } = require('../../../tools/ci/select_checks.js');

const failures = [];
function check(label, ok) {
  console.log((ok ? 'ok   ' : 'BAD  ') + label);
  if (!ok) failures.push(label);
}

const checks = buildChecks();
const names = checks.map(c => c.name);
check('row names are unique', new Set(names).size === names.length);

for (const n of ['nem_assign_enum', 'save_fuzz', 'softlock_sweep', 'fleet_invariants', 'table_xref', 'oracle_drift_guard']) {
  check('retired browser row absent: ' + n, !names.includes(n));
}

const selected = new Set(fastSelected(checks).map(c => c.name));
const expected = new Set(checks.filter(c => c.fast || c.gate).map(c => c.name));
check('fastSelected returns exactly the marked rows plus the gate',
  selected.size === expected.size && [...expected].every(n => selected.has(n)));
const unmarkedGate = { name: 'fixture_gate', gate: true, fast: false };
check('gate rows are selected without a fast mark', fastSelected([unmarkedGate])[0] === unmarkedGate);

const mustRun = ['b1_tests', 'gpu_slots_tests',
  'checks', 'findings_tests', 'fixture_check',
  'tree_last_rows_test', 'fast_selection_test'];
for (const n of mustRun) check('selected under --fast: ' + n, selected.has(n));

const mustSkip = ['r1_tests', 'tree_effects_test', 'naming_lint_game',
  'picture_provenance_tests', 'runner_job_tests', 'runner_selftest', 'stage5_fail_selftest'];
for (const n of mustSkip) check('skipped under --fast: ' + n, names.includes(n) && !selected.has(n));

function cliProbe(only) {
  const r = spawnSync(process.execPath, [path.join(__dirname, 'run_all_checks.js'), '--fast', '--only', only],
    { cwd: ROOT, encoding: 'utf8', timeout: 120000 });
  return { status: r.status, output: (r.stdout || '') + (r.stderr || '') };
}
const slowProbe = cliProbe('r1_tests');
check('CLI: --fast --only r1_tests prints SKIP: fast', slowProbe.status === 0 && slowProbe.output.includes('SKIP: fast'));

// Issue 2383: the changes job's --skip-rows list names only real, non-gate rows from tools/ci/select_checks.js.
// The full row list, as a run on main builds it: a branch push leaves memory_lint_tests out (#2731), which is not a
// missing selection row.
const savedEvent = process.env.GITHUB_EVENT_NAME;
delete process.env.GITHUB_EVENT_NAME;
const allChecks = buildChecks();
if (savedEvent !== undefined) process.env.GITHUB_EVENT_NAME = savedEvent;
for (const name of ROW_GROUPS.flatMap(g => g.rows)) {
  const row = allChecks.find(c => c.name === name);
  check('selection row exists and is not a gate: ' + name, Boolean(row) && !row.gate);
}
const skips = selectionSkips(checks, 'naming_lint_game, r1_tests');
check('selectionSkips gives each named row its reason', skips.size === 2 && /^SKIP: naming lint not needed: /.test(skips.get('naming_lint_game')));
check('an empty --skip-rows list skips nothing', selectionSkips(checks, '').size === 0);
const refused = name => { try { selectionSkips(checks, name); return false; } catch (e) { return true; } };
check('a row the selection never skips is refused', refused('b1_tests'));
check('an unknown row is refused', refused('no_such_row'));
// PR 2775: a skippable row the runner already left out (memory_lint_tests on a code-only branch push) is not an error.
const withoutMemoryLint = allChecks.filter(c => c.name !== 'memory_lint_tests');
check('a skippable row already left out is ignored, not refused',
  (() => { try { return selectionSkips(withoutMemoryLint, 'memory_lint_tests, naming_lint_game').size === 1; } catch (e) { return false; } })());
check('an unknown row is still refused when a left-out row is listed',
  (() => { try { selectionSkips(withoutMemoryLint, 'memory_lint_tests, no_such_row'); return false; } catch (e) { return true; } })());
check('a gate row is refused', (() => { try { selectionSkips([{ name: 'naming_lint_game', gate: true }], 'naming_lint_game'); return false; } catch (e) { return true; } })());
function cliRun(args) {
  const r = spawnSync(process.execPath, [path.join(__dirname, 'run_all_checks.js'), ...args],
    { cwd: ROOT, encoding: 'utf8', timeout: 120000 });
  return { status: r.status, output: (r.stdout || '') + (r.stderr || '') };
}
const skipProbe = cliRun(['--only', 'naming_lint_game', '--skip-rows', 'naming_lint_game']);
check('CLI: a selection skip prints its reason and passes', skipProbe.status === 0 && /^SKIP: naming_lint_game .*naming lint not needed/m.test(skipProbe.output));
const badProbe = cliRun(['--only', 'b1_tests', '--skip-rows', 'b1_tests']);
check('CLI: a skip outside the selection fails before any row runs', badProbe.status === 1 && !/Running b1_tests/.test(badProbe.output));

if (failures.length) {
  console.log('FAIL: fast selection broken: ' + failures.join('; '));
  process.exit(1);
}
console.log('PASS: --fast selects ' + selected.size + ' of ' + checks.length + ' rows using fast marks and gates');
