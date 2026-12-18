'use strict';
// Issue 4084 (Tech Debt Wave 1B): the battle port reads godot/rules/data/tables.json and the campaign port reads
// godot/campaign/data/campaign_tables.json. Since R405 both are edited by hand, and 150 or so tables (HULLS, MODULES,
// TREE_FX and the rest) live in both, so an edit to one copy silently splits the battle from the campaign.
// TREE_FX["khepra:A:0:0"] drifted that way: both files matched at a99d895c3, then "stacked" and "spread" went into
// tables.json only.
// This standing lint fails unless every table present in both files has byte-identical text in both, in the sealed
// layout reseal_tables.gd writes (one table entry per line, issue 2380).
// To fix a failure, copy the table's block from the file you meant to edit into the other one, then reseal both:
//   godot --headless --path godot --script res://rules/tools/reseal_tables.gd
// A difference that must stay goes in REVIEWED_DRIFT with its reason and is reviewed on the pull request. It is empty
// today, and an entry whose table matches again fails as stale.
//   node contrib/opus/tools/table_equality_4084_tests.js
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { formatTables } = require('../../../godot/rules/tools/table_layout');

const ROOT = path.resolve(__dirname, '..', '..', '..');
const RULES = 'godot/rules/data/tables.json';
const CAMPAIGN = 'godot/campaign/data/campaign_tables.json';
const REVIEWED_DRIFT = {};   // table name -> why the two copies may differ (reviewed on the pull request)

const TABLE_HEAD = /^ {4}("(?:[^"\\]|\\.)*"): /;
const isObject = v => v !== null && typeof v === 'object' && !Array.isArray(v);

// Split one sealed table file into Map(name -> the table's raw text). A block runs from its `    "NAME": ` line to the
// line before the next table, without the comma that separates tables, so two copies compare byte for byte.
// Throws when the file is not in the sealed layout, so a hand-formatted file cannot pass by parsing to nothing.
function tableBlocks(text, label) {
  const lines = text.replace(/\r\n/g, '\n').split('\n');   // reseal_tables.gd reads a CRLF copy the same way
  const open = lines.indexOf('  "tables": {');
  const close = lines.length - 3;
  if (open < 0 || lines[close] !== '  }' || lines[close + 1] !== '}' || lines[close + 2] !== '') {
    throw new Error(`${label} is not in the sealed table layout (run reseal_tables.gd)`);
  }
  const blocks = new Map();
  let name = null;
  let body = [];
  const flush = () => {
    if (name === null) return;
    body[body.length - 1] = body[body.length - 1].replace(/,$/, '');
    blocks.set(name, body.join('\n'));
  };
  for (let i = open + 1; i < close; i++) {
    const line = lines[i];
    const head = TABLE_HEAD.exec(line);
    if (head) {
      flush();
      name = JSON.parse(head[1]);
      if (blocks.has(name)) throw new Error(`${label} lists table ${name} twice`);
      body = [line];
    } else if (name !== null && /^( {6}\S| {4}[\]}],?$)/.test(line)) {
      body.push(line);
    } else {
      throw new Error(`${label} line ${i + 1} is outside the sealed table layout (run reseal_tables.gd)`);
    }
  }
  flush();
  // The blocks must be exactly the parsed tables, in order, each block reading back to its own table.
  const tables = JSON.parse(text).tables;
  assert.deepEqual([...blocks.keys()], Object.keys(tables), `${label}: the table blocks do not match its parsed tables`);
  for (const [table, block] of blocks) {
    assert.deepEqual(JSON.parse(`{${block}}`)[table], tables[table], `${label}: block ${table} does not read back to its table`);
  }
  return { blocks, tables };
}

// Which entries of one table differ between the two copies (object keys or array positions), for the failure message.
function rowsThatDiffer(a, b) {
  if (isObject(a) && isObject(b)) {
    const keys = [...new Set([...Object.keys(a), ...Object.keys(b)])];
    const changed = keys.filter(k => JSON.stringify(a[k]) !== JSON.stringify(b[k]));
    if (changed.length) return changed;
    return ['(same entries, different order)'];
  }
  if (Array.isArray(a) && Array.isArray(b)) {
    const n = Math.max(a.length, b.length);
    const changed = [];
    for (let i = 0; i < n; i++) if (JSON.stringify(a[i]) !== JSON.stringify(b[i])) changed.push(`[${i}]`);
    return changed.length ? changed : ['(same entries, different layout)'];
  }
  return ['(whole value)'];
}

// Compare two sealed table files. Returns the shared table names, each unreviewed drift with its differing rows, and
// each REVIEWED_DRIFT entry that no longer drifts (stale) or names a table the files do not share (unknown).
function compareTables(rulesText, campaignText, reviewed = {}) {
  const r = tableBlocks(rulesText, RULES);
  const c = tableBlocks(campaignText, CAMPAIGN);
  const shared = [...r.blocks.keys()].filter(name => c.blocks.has(name));
  const drift = [];
  const differs = new Set();
  for (const name of shared) {
    if (r.blocks.get(name) === c.blocks.get(name)) continue;
    differs.add(name);
    if (!Object.hasOwn(reviewed, name)) drift.push({ name, rows: rowsThatDiffer(r.tables[name], c.tables[name]) });
  }
  const stale = Object.keys(reviewed).filter(name => shared.includes(name) && !differs.has(name));
  const unknown = Object.keys(reviewed).filter(name => !shared.includes(name));
  const rulesOnly = [...r.blocks.keys()].filter(name => !c.blocks.has(name));
  const campaignOnly = [...c.blocks.keys()].filter(name => !r.blocks.has(name));
  return { shared, drift, stale, unknown, rulesOnly, campaignOnly };
}

function report(result) {
  const lines = [];
  for (const d of result.drift) {
    lines.push(`FAIL table ${d.name} differs between ${RULES} and ${CAMPAIGN} (rows: ${d.rows.slice(0, 8).join(', ')}` +
      `${d.rows.length > 8 ? `, and ${d.rows.length - 8} more` : ''}); copy one block over the other, then run reseal_tables.gd`);
  }
  for (const name of result.stale) lines.push(`FAIL REVIEWED_DRIFT.${name} is stale: the two copies match again, so remove it`);
  for (const name of result.unknown) lines.push(`FAIL REVIEWED_DRIFT.${name} names a table the two files do not share`);
  return lines;
}

// ---------------------------------------------------------------- synthetic files, written by the real layout writer
const doc = tables => formatTables({ sha256: '0'.repeat(64), tables });
const base = () => ({
  HULLS: { frig: { hp: 100, sh: '#d:3fe0000000000000' }, dread: { hp: 900, sh: 40 } },
  TREE_FX: { 'khepra:A:0:0': { k: 'platesShadow' }, 'vex:cap:0': { k: 'volley' } },
  RARITY: [{ n: 'Common', m: 1 }, { n: 'Rare', m: '#d:3ff8000000000000' }],
  MK_CAP: 3,
});

{
  // identical shared tables, each side with a table of its own: no drift
  const rules = base();
  rules.CALLED_SHOT = { aim: 10 };
  const campaign = base();
  campaign.BOON_FX = { s_cap: [{ shPct: 0.2 }] };
  const result = compareTables(doc(rules), doc(campaign));
  assert.deepEqual(result.shared, ['HULLS', 'TREE_FX', 'RARITY', 'MK_CAP']);
  assert.deepEqual(result.drift, []);
  assert.deepEqual(result.rulesOnly, ['CALLED_SHOT']);
  assert.deepEqual(result.campaignOnly, ['BOON_FX']);
  assert.deepEqual(report(result), []);
}
{
  // the issue 4084 drift itself: stacked and spread added to one copy of TREE_FX["khepra:A:0:0"]
  const rules = base();
  rules.TREE_FX['khepra:A:0:0'] = { k: 'platesShadow', stacked: ['#d:3fe4cccccccccccd'], spread: ['#d:3fc3333333333333'] };
  const result = compareTables(doc(rules), doc(base()));
  assert.deepEqual(result.drift, [{ name: 'TREE_FX', rows: ['khepra:A:0:0'] }]);
  assert.match(report(result)[0], /^FAIL table TREE_FX differs .*rows: khepra:A:0:0\)/);
}
{
  // byte identity, not value identity: the same number written two ways, the same entries in another order,
  // a changed array entry and a changed scalar table all fail
  const encoded = base();
  encoded.HULLS.dread.sh = '#d:4044000000000000';   // 40 as an encoded double
  assert.deepEqual(compareTables(doc(encoded), doc(base())).drift, [{ name: 'HULLS', rows: ['dread'] }]);
  const reordered = base();
  reordered.HULLS = { dread: reordered.HULLS.dread, frig: reordered.HULLS.frig };
  assert.deepEqual(compareTables(doc(reordered), doc(base())).drift, [{ name: 'HULLS', rows: ['(same entries, different order)'] }]);
  const rarity = base();
  rarity.RARITY[1].m = 2;
  assert.deepEqual(compareTables(doc(base()), doc(rarity)).drift, [{ name: 'RARITY', rows: ['[1]'] }]);
  const scalar = base();
  scalar.MK_CAP = 4;
  assert.deepEqual(compareTables(doc(base()), doc(scalar)).drift, [{ name: 'MK_CAP', rows: ['(whole value)'] }]);
}
{
  // a reviewed difference passes; a reviewed entry that matches again, or names no shared table, fails
  const rules = base();
  rules.MK_CAP = 4;
  assert.deepEqual(report(compareTables(doc(rules), doc(base()), { MK_CAP: 'test reason' })), []);
  const stale = compareTables(doc(base()), doc(base()), { MK_CAP: 'test reason', NOPE: 'test reason' });
  assert.deepEqual(stale.stale, ['MK_CAP']);
  assert.deepEqual(stale.unknown, ['NOPE']);
  assert.equal(report(stale).length, 2);
}
{
  // a file outside the sealed layout fails loudly instead of comparing nothing
  const pretty = JSON.stringify({ sha256: '0'.repeat(64), tables: base() }, null, 2) + '\n';
  assert.throws(() => compareTables(pretty, doc(base())), /not in the sealed table layout|outside the sealed table layout/);
  const stray = doc(base()).replace('  "tables": {\n', '  "tables": {\n  "stray": 1,\n');
  assert.throws(() => compareTables(stray, doc(base())), /outside the sealed table layout/);
  // a CRLF copy reads like its LF original, as reseal_tables.gd reads it
  assert.deepEqual(compareTables(doc(base()).replace(/\n/g, '\r\n'), doc(base())).drift, []);
}

// ---------------------------------------------------------------- the real files
const read = rel => fs.readFileSync(path.join(ROOT, rel), 'utf8');
for (const [name, why] of Object.entries(REVIEWED_DRIFT)) {
  assert.ok(typeof why === 'string' && why.trim().length >= 20, `REVIEWED_DRIFT.${name} needs a real reason`);
}
const result = compareTables(read(RULES), read(CAMPAIGN), REVIEWED_DRIFT);
for (const core of ['HULLS', 'MODULES', 'PERKS', 'BOONS', 'TREE_FX', 'FX_CAPS']) {
  assert.ok(result.shared.includes(core), `${core} should be a table both files share`);
}
const failures = report(result);
for (const line of failures) console.error(line);
if (failures.length) {
  process.exitCode = 1;
} else {
  console.log(`PASS table_equality_4084: ${result.shared.length} shared tables byte-identical ` +
    `(${result.rulesOnly.length} rules-only, ${result.campaignOnly.length} campaign-only, ` +
    `${Object.keys(REVIEWED_DRIFT).length} reviewed differences)`);
}

module.exports = { compareTables, tableBlocks };
