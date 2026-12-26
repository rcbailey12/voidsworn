#!/usr/bin/env node
'use strict';
// Refs #4657. All faults live in cloned JSON documents.
const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const { auditData } = require('./rules_data_audit');

const rules = require('../../godot/rules/data/tables.json');
const campaign = require('../../godot/campaign/data/campaign_tables.json');
const cli = flag => execFileSync(process.execPath, [require.resolve('./rules_data_audit'), flag], { encoding: 'utf8' });
const live = JSON.parse(cli('--json'));
assert.equal(live.ok, true);
assert.deepEqual(live.errors, []);
assert.deepEqual(auditData(), live, 'CLI and in-memory results should agree');
assert.match(cli('--report'), /Advisory inventory \(non-failing\)[\s\S]*structured_events_q/);

function mutate(change) {
  const input = structuredClone({ rules, campaign });
  change(input.rules.tables, input.campaign.tables);
  return auditData(input);
}

let faults = 0;
function reject(name, change) {
  const { ok, errors } = mutate(change);
  assert.equal(ok, false, 'missed ' + name);
  assert.ok(errors.some(error => error.includes(name)), 'expected ' + name + ' in ' + errors.join(', '));
  faults++;
}

// Cover each declaration and both direct read forms, including keys outside the lists.
for (const key of ['FAC_PRICE', 'SHOP_DISCOUNT', 'STORY_BEAT3', 'AXIS_SHAPES', 'CAPSTONE_MASTERY_FX', 'LATE_SHOP'])
  reject(key, r => { delete r[key]; });
reject('NODE_INFO', (r, c) => { delete c.NODE_INFO; });
reject('FAC_PRICE.sunward', r => { delete r.FAC_PRICE.sunward; });
reject('duplicate table', (r, c) => { c.HULLS = r.HULLS; });
reject('tables.json missing HULLS', (r, c) => { c.HULLS = r.HULLS; delete r.HULLS; });
reject('campaign-only key in rules BOON_FX', (r, c) => { r.BOON_FX = c.BOON_FX; delete c.BOON_FX; });

const id = Object.keys(rules.tables.BOONS)[0];
reject('BOON_FX.' + id, (r, c) => { delete c.BOON_FX[id]; });
reject('BOON_D.' + id, (r, c) => { delete c.BOON_D[id]; });
reject('BOON_FX.' + id, (r, c) => { c.BOON_FX[id].pop(); });
reject('BOON_FX.' + id, (r, c) => { c.BOON_FX[id][0] = {}; });
reject('BOON_FX.' + id, (r, c) => { c.BOON_FX[id][0] = { unknown: 1 }; });
reject('bad_effect', (r, c) => { c.REWARD_FACE['boon:' + id].fig = { k: 'bad_effect' }; });
reject('BOONS.orphan', (r, c) => { c.BOON_D.orphan = c.BOON_D[id]; });
reject('FACTIONS.bad_fac', r => { r.RUN_FACTIONS[0] = 'bad_fac'; });
reject('HULLS.bad_hull', r => { r.FACTIONS.sunward.roster[0] = 'bad_hull'; });
reject('W.bad_weapon', r => { Object.values(r.HULLS)[0].w[0][0] = 'bad_weapon'; });
reject('ENCOUNTERS.bad_enc', r => { r.ENC_POOL[0] = 'bad_enc'; });
reject('EVENTS.bad_fallback', r => { r.EVENT_FALLBACK = 'bad_fallback'; });
reject('EVENTS.bad_followup', r => {
  const option = r.EVENTS.flatMap(e => e.o).find(o => o.r?.queue);
  option.r.queue.evId = 'bad_followup';
});
reject('NODE_INFO.bad_stop', (r, c) => { c.SERVICE_STOPS[0] = 'bad_stop'; });

const fallback = mutate((r, c) => { delete r.CLS_NAME; delete c.RUN_ENDING; });
assert.equal(fallback.ok, true);
assert.deepEqual(fallback.errors, []);
for (const name of ['CLS_NAME', 'RUN_ENDING']) {
  assert.equal(live.advisory.defaults[name].present, true);
  assert.equal(fallback.advisory.defaults[name].present, false);
  assert.equal(fallback.advisory.defaults[name].required, false);
}
const { shadowedConstants, candidates, serialization, structured_events_q: queue } = live.advisory;
assert.ok(shadowedConstants.some(row => row.key === 'AI_REACH_W' && row.file === 'rules.gd' && row.lines.length >= 2));
assert.ok(!mutate(r => { delete r.AI_REACH_W; }).advisory.shadowedConstants.some(row => row.key === 'AI_REACH_W'));
for (const name of ['_calledUsed', 'aiActive', 'gravAssist', 'pdRefit', 'emerg']) {
  assert.ok(candidates[name].writes > 0, name);
  assert.equal(candidates[name].otherReferences, 0, name);
}
for (const name of ['log_', 'passable', 'treeInEnemyFront']) {
  assert.equal(candidates[name].definitions, 1, name);
  assert.equal(candidates[name].productionCalls, 0, name);
}
assert.ok(serialization.packsBattleState);
assert.equal(queue.method, 'take_structured_events');
assert.equal(queue.productionCalls, 0);
assert.ok(queue.testCalls > 0);
assert.deepEqual(auditData({ rules, campaign }), live, 'faults must not leak into live data');
console.log('PASS rules_data_audit_tests: live data, ' + faults + ' strict faults, defaults and advisory inventory');
