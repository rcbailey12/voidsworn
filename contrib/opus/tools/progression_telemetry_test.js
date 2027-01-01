// Issue 27, progression step 11: per run XP earnings by line, saved in the F1 play log, and the report's
// median XP per run per line. The Nemesis escape and compounding rates are read from the #122 run_end
// record; this step keeps no Nemesis counter of its own. Godot writes the run_xp event in campaign.gd.
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const ROOT = path.resolve(__dirname, '..', '..', '..');
const { lineXPSummary, nemesisRates, report } = require('./playlog_report');

const fixtureEvents = [
  {
    t: 0, ev: 'run_xp', sector: 1, build: 'dev', fac: 'ithar', admiral: 'vaelen', victory: false,
    lines: [{ id: 'vaelen', xp: 8 }, { id: 'aelith', xp: 2 }, { id: 'thorne', xp: 2 }, { id: 'mirelle', xp: 2 }]
  },
  {
    t: 0, ev: 'run_xp', sector: 1, build: 'dev', fac: 'ithar', admiral: 'vaelen', victory: false,
    lines: [{ id: 'vaelen', xp: 8 }, { id: 'aelith', xp: 2 }, { id: 'thorne', xp: 2 }, { id: 'mirelle', xp: 2 }]
  },
  {
    t: 0, ev: 'run_xp', sector: 1, build: 'dev', fac: 'ithar', admiral: 'vaelen', victory: true,
    lines: [{ id: 'vaelen', xp: 18 }, { id: 'aelith', xp: 4.5 }, { id: 'thorne', xp: 4.5 }, { id: 'mirelle', xp: 4.5 }]
  },
  {
    t: 0, ev: 'run_xp', sector: 1, build: 'dev', fac: 'voidsworn', admiral: 'vex', victory: false,
    lines: [{ id: 'vex', xp: 6 }, { id: 'malek', xp: 1.5 }, { id: 'ashgrove', xp: 1.5 }, { id: 'thale', xp: 1.5 }]
  }
];

const xp = lineXPSummary(fixtureEvents);
const row = id => xp.lines.find(r => r.id === id);

assert.equal(xp.runs, 4, 'one run_xp event per finished run');
assert.equal(fixtureEvents[0].admiral, 'vaelen');
assert.equal(fixtureEvents[0].fac, 'ithar');
assert.equal(fixtureEvents[0].lines.length, 4, 'the flown line and the faction\'s three benched lines');
assert.deepEqual(fixtureEvents[0].lines.map(l => l.id), ['vaelen', 'aelith', 'thorne', 'mirelle']);
assert.equal(fixtureEvents[0].lines.find(l => l.id === 'aelith').xp, 2, 'a benched line records its shadow share');

assert.equal(row('vaelen').runs, 3);
assert.equal(row('vaelen').flown, 3);
assert.equal(row('vaelen').median, 8, 'median flown XP per run is 8 (8, 8, 18)');
assert.equal(row('vaelen').mean, 34 / 3);
for (const id of ['aelith', 'thorne', 'mirelle']) {
  assert.equal(row(id).runs, 3, id + ' is recorded in all three ithar runs');
  assert.equal(row(id).shadow, 3, id + ' is recorded as shadow only');
  assert.equal(row(id).median, 2, id + ' median shadow XP per run is 2 (2, 2, 4.5)');
}
assert.equal(row('vex').runs, 1, 'a voidsworn run records only its own faction lines');
assert.equal(row('vex').median, 6);

assert.ok(fixtureEvents.every(e => !('escapes' in e) && !('compound' in e)), 'run_xp keeps no Nemesis counter of its own');

const text = report({ battles: [], events: fixtureEvents, campaignEvents: fixtureEvents.length });
assert.ok(text.includes('## Run telemetry (progression step 11)'));
assert.ok(text.includes('| vaelen | glasswrights | 3 | 3 | 0 | 8.00 | 11.33 |'), 'the report prints median XP per run per line');
assert.ok(text.includes('| aelith | glasswrights | 3 | 0 | 3 | 2.00 | 2.83 |'));
assert.ok(text.includes('These are read from the #122 counters; this report keeps no Nemesis counter of its own.'));

// #122 owns the Nemesis counters; the report reads them from run_end and does not rebuild them
const rates = nemesisRates([
  { ev: 'run_end', nem: { escapes: 1, compound: { chorus: 2 } } },
  { ev: 'run_end', nem: { escapes: 0, compound: { chorus: 0 } } }
]);
assert.equal(rates.runs, 2);
assert.equal(rates.escapeRate, 0.5);
assert.equal(rates.compoundRate, 0.5);
assert.equal(rates.compoundMean, 1);

// old saves: no run_xp events, and the summary says so instead of throwing
assert.equal(lineXPSummary([]).runs, 0);
assert.ok(report({ battles: [], events: [] }).includes('No run_xp events in this save'));

// Godot writes the run_xp event from endRun
const gd = fs.readFileSync(path.join(ROOT, 'godot/campaign/campaign.gd'), 'utf8');
assert.ok(/tel\("run_xp", rec\)/.test(gd), 'Godot run_xp event');
assert.ok(/for row in earnings\.get\("shadow", \[\]\)/.test(gd), 'Godot records the shadow rows');
assert.ok(/runXPTel\(RUN, earnings, victory\)/.test(gd), 'Godot endRun emits the event');

console.log('PASS: fixture batch medians per line, old saves, #122 rates read, and Godot campaign.gd run_xp wiring.');
