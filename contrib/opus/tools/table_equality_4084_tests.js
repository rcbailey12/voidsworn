'use strict';
// Issue 4084 (Tech Debt Wave 1B) & Issue 4099 (Tech Debt Wave 3B):
// godot/rules/data/tables.json is the sole source of truth for all shared and battle tables (166 tables).
// godot/campaign/data/campaign_tables.json is a strictly disjoint overlay storing ONLY the 18 campaign-only tables.
// At runtime godot/rules/tables_loader.gd loads tables.json and overlays campaign_tables.json cleanly in memory,
// making dual-table drift structurally impossible.
// This standing lint verifies:
//   1. Both files adhere strictly to the sealed layout written by reseal_tables.gd / table_layout.js.
//   2. Both files carry valid SHA-256 seals verified by table_layout.js seal().
//   3. ZERO overlapping table keys exist between tables.json and campaign_tables.json.
//   4. campaign_tables.json carries the exact 18 expected campaign-only keys and the merged union has 181 unique tables.
//   5. Synthetic negative self-tests prove duplicate keys, bad seals, missing/extra overlay keys, and bad layouts fail loudly.
//   node contrib/opus/tools/table_equality_4084_tests.js
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { CAMPAIGN_ONLY_KEYS, formatTables, seal, findOverlap, loadMergedTables } = require('../../../godot/rules/tools/table_layout');

const ROOT = path.resolve(__dirname, '..', '..', '..');
const RULES = 'godot/rules/data/tables.json';
const CAMPAIGN = 'godot/campaign/data/campaign_tables.json';
const EXPECTED_UNION_COUNT = 181;

const TABLE_HEAD = /^ {4}("(?:[^"\\]|\\.)*"): /;

// Split one sealed table file into Map(name -> the table's raw text), plus parsed doc and tables.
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
  const doc = JSON.parse(text);
  const tables = doc.tables;
  assert.deepEqual([...blocks.keys()], Object.keys(tables), `${label}: the table blocks do not match its parsed tables`);
  for (const [table, block] of blocks) {
    assert.deepEqual(JSON.parse(`{${block}}`)[table], tables[table], `${label}: block ${table} does not read back to its table`);
  }
  return { doc, blocks, tables };
}

// Verify a rules + campaign overlay pair for layout, SHA-256 seals, zero key overlap, and exact campaign-only key set.
function checkDisjointTables(rulesText, campaignText, expectedCampaignOnly = CAMPAIGN_ONLY_KEYS) {
  const r = tableBlocks(rulesText, RULES);
  const c = tableBlocks(campaignText, CAMPAIGN);
  const failures = [];

  for (const [label, parsed, rawText] of [[RULES, r, rulesText], [CAMPAIGN, c, campaignText]]) {
    const wantSeal = seal(parsed.tables);
    if (parsed.doc.sha256 !== wantSeal) {
      failures.push(`FAIL ${label} has an invalid sha256 seal (${parsed.doc.sha256} vs ${wantSeal}); run reseal_tables.gd`);
    }
    const normalized = rawText.replace(/\r\n/g, '\n');
    if (formatTables(parsed.doc) !== normalized) {
      failures.push(`FAIL ${label} formatting differs from table_layout.js formatTables(); run reseal_tables.gd`);
    }
  }

  const overlap = findOverlap(r.tables, c.tables);
  if (overlap.length) {
    failures.push(`FAIL duplicate table keys between ${RULES} and ${CAMPAIGN}: ${overlap.join(', ')}; ` +
      'shared tables belong solely in tables.json');
  }

  const expectedSet = new Set(expectedCampaignOnly);
  const campKeys = Object.keys(c.tables);
  const missingCampaign = expectedCampaignOnly.filter(k => !Object.hasOwn(c.tables, k));
  const unexpectedCampaign = campKeys.filter(k => !expectedSet.has(k));
  if (missingCampaign.length) {
    failures.push(`FAIL ${CAMPAIGN} is missing expected campaign-only table(s): ${missingCampaign.join(', ')}`);
  }
  if (unexpectedCampaign.length) {
    failures.push(`FAIL ${CAMPAIGN} carries unexpected non-overlay table(s): ${unexpectedCampaign.join(', ')}`);
  }

  const rulesKeys = Object.keys(r.tables);
  const unionKeys = [...new Set([...rulesKeys, ...campKeys])];
  return {
    failures,
    overlap,
    rulesCount: rulesKeys.length,
    campaignCount: campKeys.length,
    unionCount: unionKeys.length,
    rulesTables: r.tables,
    campaignTables: c.tables,
  };
}

// ---------------------------------------------------------------- synthetic self-tests
const sealedDoc = (tables, extra = {}) => formatTables({ sha256: seal(tables), ...extra, tables });
const sampleRules = () => ({
  HULLS: { frig: { hp: 100, sh: '#d:3fe0000000000000' }, dread: { hp: 900, sh: 40 } },
  TREE_FX: { 'khepra:A:0:0': { k: 'platesShadow' }, 'vex:cap:0': { k: 'volley' } },
  RARITY: [{ n: 'Common', m: 1 }, { n: 'Rare', m: '#d:3ff8000000000000' }],
  MK_CAP: 3,
});
const sampleCampaign = () => ({
  BOON_FX: { s_cap: [{ shPct: '#d:3fc999999999999a' }] },
  TIPS: ['Keep moving.'],
});
const sampleExpected = ['BOON_FX', 'TIPS'];

{
  // 1. Valid disjoint sealed pair passes (LF and CRLF alike)
  const rText = sealedDoc(sampleRules(), { required: ['HULLS'] });
  const cText = sealedDoc(sampleCampaign(), { source: 'repo root' });
  const ok = checkDisjointTables(rText, cText, sampleExpected);
  assert.deepEqual(ok.failures, []);
  assert.deepEqual(ok.overlap, []);
  assert.equal(ok.rulesCount, 4);
  assert.equal(ok.campaignCount, 2);
  assert.equal(ok.unionCount, 6);
  assert.deepEqual(checkDisjointTables(rText.replace(/\n/g, '\r\n'), cText.replace(/\n/g, '\r\n'), sampleExpected).failures, []);
}
{
  // 2. Planted duplicate key between tables.json and campaign_tables.json fails loudly
  const dupCamp = { ...sampleCampaign(), TREE_FX: sampleRules().TREE_FX };
  const res = checkDisjointTables(sealedDoc(sampleRules()), sealedDoc(dupCamp), sampleExpected);
  assert.deepEqual(res.overlap, ['TREE_FX']);
  assert.ok(res.failures.some(line => /^FAIL duplicate table keys .*TREE_FX/.test(line)), res.failures.join('\n'));
}
{
  // 3. Planted bad sha256 seal in either file fails loudly
  const badRules = formatTables({ sha256: '0'.repeat(64), tables: sampleRules() });
  const goodCamp = sealedDoc(sampleCampaign());
  const rBad = checkDisjointTables(badRules, goodCamp, sampleExpected);
  assert.ok(rBad.failures.some(line => line.includes(RULES) && line.includes('invalid sha256 seal')), rBad.failures.join('\n'));

  const goodRules = sealedDoc(sampleRules());
  const badCamp = formatTables({ sha256: 'f'.repeat(64), tables: sampleCampaign() });
  const cBad = checkDisjointTables(goodRules, badCamp, sampleExpected);
  assert.ok(cBad.failures.some(line => line.includes(CAMPAIGN) && line.includes('invalid sha256 seal')), cBad.failures.join('\n'));
}
{
  // 4. Missing or unexpected campaign-only table key fails loudly
  const missingCamp = { BOON_FX: sampleCampaign().BOON_FX };
  const rMissing = checkDisjointTables(sealedDoc(sampleRules()), sealedDoc(missingCamp), sampleExpected);
  assert.ok(rMissing.failures.some(line => line.includes('missing expected campaign-only table(s): TIPS')), rMissing.failures.join('\n'));

  const extraCamp = { ...sampleCampaign(), EXTRA_KEY: { a: 1 } };
  const rExtra = checkDisjointTables(sealedDoc(sampleRules()), sealedDoc(extraCamp), sampleExpected);
  assert.ok(rExtra.failures.some(line => line.includes('unexpected non-overlay table(s): EXTRA_KEY')), rExtra.failures.join('\n'));
}
{
  // 5. File outside the sealed layout fails loudly
  const pretty = JSON.stringify({ sha256: seal(sampleRules()), tables: sampleRules() }, null, 2) + '\n';
  assert.throws(() => checkDisjointTables(pretty, sealedDoc(sampleCampaign()), sampleExpected), /not in the sealed table layout|outside the sealed table layout/);
  const stray = sealedDoc(sampleRules()).replace('  "tables": {\n', '  "tables": {\n  "stray": 1,\n');
  assert.throws(() => checkDisjointTables(stray, sealedDoc(sampleCampaign()), sampleExpected), /outside the sealed table layout/);
}

// ---------------------------------------------------------------- the real files
const read = rel => fs.readFileSync(path.join(ROOT, rel), 'utf8');
const result = checkDisjointTables(read(RULES), read(CAMPAIGN), CAMPAIGN_ONLY_KEYS);
const failures = [...result.failures];

for (const core of ['HULLS', 'MODULES', 'PERKS', 'BOONS', 'TREE_FX', 'FX_CAPS', 'MAP_ARCHETYPES']) {
  if (!Object.hasOwn(result.rulesTables, core)) {
    failures.push(`FAIL ${RULES} is missing canonical core table ${core}`);
  }
  if (Object.hasOwn(result.campaignTables, core)) {
    failures.push(`FAIL ${CAMPAIGN} must not carry a duplicate copy of ${core}`);
  }
}
if (result.unionCount !== EXPECTED_UNION_COUNT) {
  failures.push(`FAIL merged table union has ${result.unionCount} tables, expected ${EXPECTED_UNION_COUNT} ` +
    `(${result.rulesCount} in ${RULES} + ${result.campaignCount} in ${CAMPAIGN})`);
}
const merged = loadMergedTables(ROOT);
assert.equal(Object.keys(merged).length, EXPECTED_UNION_COUNT, 'loadMergedTables() union size mismatch');

for (const line of failures) console.error(line);
if (failures.length) {
  process.exitCode = 1;
} else {
  console.log(`PASS table_equality_4084: 0 overlapping keys (${result.rulesCount} canonical in tables.json + ` +
    `${result.campaignCount} campaign-only overlay in campaign_tables.json = ${result.unionCount} unique tables, both seals verified)`);
}

module.exports = { checkDisjointTables, compareTables: checkDisjointTables, tableBlocks };
