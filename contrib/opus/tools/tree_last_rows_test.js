'use strict';
// Issue 529: saved-Godot checks for the last seven tree rows and the "you may" prompts.
// Verifies every fixture carries valid lineage from godot/rules/data/tables.json (tree_last_rows_fixtures.js)
// and that every fixture's row fires (or, for a "no" answer, stays quiet) in the saved Godot battle.
const saved = require('../../../godot/rules/test/saved/records');
const FIXT = require('./tree_last_rows_fixtures.js');

let bad = 0;
const ok = (name, cond, msg) => {
  if (cond) console.log('PASS ' + name + ': ' + msg);
  else { console.log('FAIL ' + name + ': ' + msg); bad++; }
};

{
  const f = FIXT.check();
  for (const x of f) ok('fixture', false, x);
  if (!f.length) ok('fixtures', true, Object.keys(FIXT.FIX).length + ' fixtures carry valid Godot lineages');
}
{
  const scen = saved.json(saved.SCENARIOS);
  const battles = saved.manifest().battles;
  for (const [name, f] of Object.entries(FIXT.FIX)) {
    const entry = battles[name];
    if (!scen[name] || !entry || entry.scenario_sha256 !== saved.sha(saved.stable(scen[name]))) {
      ok(name, false, 'missing or stale saved Godot result');
      continue;
    }
    const last = saved.records(saved.unpack(saved.HOME, entry)).at(-1);
    const st = JSON.parse(last.state).b.treeStats || {};
    const fired = (st[f.key] || 0) >= 1;
    ok(name, f.fire === false ? !fired : fired, f.key + (f.fire === false ? ' stays quiet after a "no" answer' : ' fires ' + (st[f.key] || 0) + ' times'));
  }
}

if (bad) {
  console.log('FAIL: ' + bad + ' issue 529 check(s) failed');
  process.exit(1);
}
console.log('PASS: issue 529, all ' + Object.keys(FIXT.FIX).length + ' saved Godot fixtures match their expected firing');
