'use strict';
// Issue 529: the parity fixtures for the last seven tree rows and the "you may" prompts.
// Checks that every fixture exists in godot/rules/test/scenarios.json, names valid TREE_FX picks in
// godot/rules/data/tables.json, and carries the matching RUN.lineage structure.
//   node tree_last_rows_fixtures.js check   fail if any fixture is missing or its lineage mismatches its picks
const fs = require('fs');
const path = require('path');
const ROOT = path.resolve(__dirname, '../../..');
const SCEN = path.join(ROOT, 'godot/rules/test/scenarios.json');
const TABLES = path.join(ROOT, 'godot/rules/data/tables.json');

// key: the row the fixture proves (it must fire, treeStats[key] >= 1); fire: false when the fixture proves the skill stays quiet
const FIX = {
  t529_roles_strike: { key: 'matriarch:B:0:0', admiral: 'matriarch', fac_player: 'chorus', picks: ['matriarch:B:0:0'], fleet: ['b_brood', 'b_drone'], fac: 'hegemony', enemies: ['h_interdictor', 'h_picket'], rounds: 4, seed: 52901,
    note: 'Issue 529: Matriarch Roles Assigned at Hatching (matriarch:B:0:0), the default strike role: +10 aim on every shot' },
  t529_roles_screen: { key: 'razormaw:B:0:0', admiral: 'razormaw', fac_player: 'chorus', picks: ['razormaw:B:0:0'], fleet: ['b_razor', 'b_spitter'], fac: 'hegemony', enemies: ['h_dominion', 'h_picket'], rounds: 4, seed: 52911,
    treeRoles: { x03: 'screen', x04: 'screen' }, note: 'Issue 529: Razormaw Roles Assigned at Hatching (razormaw:B:0:0), both ships answer screen: +10 evasion' },
  t529_roles_mend: { key: 'mending:B:0:0', admiral: 'mending', fac_player: 'chorus', picks: ['mending:B:0:0'], fleet: ['b_razor', 'b_drone'], fac: 'hegemony', enemies: ['h_dominion'], rounds: 5, cmdRound: 2, seed: 52921,
    treeRoles: { x03: 'mend', x04: 'mend' }, note: 'Issue 529: Mending Roles Assigned at Hatching (mending:B:0:0), both ships answer mend: regrowth and the Regrowth tide 10% stronger' },
  t529_roles_change: { key: 'voice:B:0:0', admiral: 'voice', fac_player: 'chorus', picks: ['voice:B:0:0'], fleet: ['b_razor', 'b_spitter', 'b_drone'], fac: 'hegemony', enemies: ['h_dominion', 'h_picket'], rounds: 4, seed: 52931,
    treeRoleChange: { round: 2, id: 'x03', role: 'screen' }, note: 'Issue 529: Voice Roles Assigned at Hatching (voice:B:0:0), strike by default, then the change-role action makes x03 a screen in round 2' },
  t529_spawned: { key: 'matriarch:A:1:1', admiral: 'matriarch', fac_player: 'chorus', picks: ['matriarch:A:0:0', 'matriarch:A:1:1'], fleet: ['b_brood', 'b_drone'], fac: 'hegemony', enemies: ['h_interdictor'], rounds: 5, cmdRound: 1, cmdAfterMove: true, seed: 52941,
    note: 'Issue 529: Matriarch Spawned Before the Strike (matriarch:A:1:1): the brood moves, then Spawning surge; its extra swarms strike at +15%' },
  t529_nostop: { key: 'matriarch:cap:1', admiral: 'matriarch', fac_player: 'chorus', picks: ['matriarch:A:0:0', 'matriarch:B:0:0', 'matriarch:C:0:0', 'matriarch:cap:1'], fleet: ['b_brood', 'b_drone', 'b_drone'], fac: 'hegemony', enemies: ['h_picket', 'h_picket', 'h_picket'], rounds: 6, cmdRound: 2, seed: 52951,
    note: 'Issue 529: Matriarch The Brood Does Not Stop (matriarch:cap:1): an extra swarm that destroys its target strikes another enemy at half damage' },
  t529_scent: { key: 'razormaw:A:1:1', admiral: 'razormaw', fac_player: 'chorus', picks: ['razormaw:A:0:0', 'razormaw:A:1:1'], fleet: ['b_razor', 'b_razor', 'b_spitter'], fac: 'hegemony', enemies: ['h_picket', 'h_picket', 'h_picket'], rounds: 6, cmdRound: 2, seed: 52961,
    note: 'Issue 529: Razormaw Scent in the Dark (razormaw:A:1:1): after a kill in the frenzy the ship\'s next shot at a new target gains +10 aim' },
  t529_may_debt_no: { key: 'vex:A:2:1', fire: false, admiral: 'vex', fac_player: 'voidsworn', picks: ['vex:A:0:0', 'vex:A:1:0', 'vex:A:2:1'], fleet: ['penitent', 'harrow'], fac: 'hegemony', enemies: ['h_picket', 'h_picket'], rounds: 5, cmdRound: 3, seed: 52971,
    treeMay: { 'vex:A:2:1': false }, note: 'Issue 529: Vex Debt Comes Due (vex:A:2:1) answered no at the prompt: the volley fires at once, nothing is delayed' },
  t529_may_grow_no: { key: 'mending:A:0:0', fire: false, admiral: 'mending', fac_player: 'chorus', picks: ['mending:A:0:0'], fleet: ['b_razor', 'b_spitter'], fac: 'hegemony', enemies: ['h_dominion'], rounds: 6, cmdRound: 3, seed: 52981,
    treeMay: { 'mending:A:0:0': false }, note: 'Issue 529: Mending Grow Where It Hurts (mending:A:0:0) answered no: the regrowth is spread as normal' }
};

function lineageFor(f, treeFx) {
  const prefix = f.admiral + ':';
  const picks = [];
  let capstone = null;
  for (const key of f.picks) {
    if (!Object.hasOwn(treeFx, key)) throw new Error('unknown TREE_FX pick: ' + key);
    if (!key.startsWith(prefix)) throw new Error('pick ' + key + ' does not match admiral ' + f.admiral);
    const tail = key.slice(prefix.length);
    if (tail.startsWith('cap:')) capstone = Number(tail.slice(4));
    else picks.push(tail);
  }
  return { id: f.admiral, picks, capstone };
}

let built = null;
function lineages() {
  if (built) return built;
  const treeFx = JSON.parse(fs.readFileSync(TABLES, 'utf8')).tables.TREE_FX;
  built = {};
  for (const [name, f] of Object.entries(FIX)) built[name] = lineageFor(f, treeFx);
  return built;
}

function check() {
  const all = JSON.parse(fs.readFileSync(SCEN, 'utf8'));
  const expected = lineages();
  const fails = [];
  for (const name of Object.keys(FIX)) {
    const s = all[name];
    if (!s) { fails.push(name + ': missing from scenarios.json'); continue; }
    if (JSON.stringify(s.lineage) !== JSON.stringify(expected[name])) {
      fails.push(name + ': lineage ' + JSON.stringify(s.lineage) + ' does not match expected ' + JSON.stringify(expected[name]));
    }
  }
  return fails;
}

module.exports = { FIX, lineages, check };
if (require.main === module) {
  const f = check();
  if (f.length) { f.forEach(x => console.log('FAIL ' + x)); process.exit(1); }
  console.log('PASS: ' + Object.keys(FIX).length + ' issue 529 fixtures carry valid Godot lineages');
}
