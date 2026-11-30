'use strict';
// Keep authored key and array order. Only the top level of each table is split into rows.
const crypto = require('crypto');
const fs = require('fs');
const { execFileSync } = require('child_process');
const { isDeepStrictEqual: equal } = require('util');
const TABLE_PATHS = ['godot/rules/data/tables.json', 'godot/campaign/data/campaign_tables.json'];
const object = v => v !== null && typeof v === 'object' && !Array.isArray(v);
const field = (k, v) => `${JSON.stringify(k)}: ${v}`;

function formatTables({ tables, ...metadata }) {
  const lines = Object.entries(metadata).map(([k, v]) => `  ${field(k, JSON.stringify(v))},`);
  const blocks = Object.entries(tables).map(([name, table]) => {
    const rows = Array.isArray(table) ? table.map(v => JSON.stringify(v)) :
      object(table) ? Object.entries(table).map(([k, v]) => field(k, JSON.stringify(v))) : [];
    if (!rows.length) return `    ${field(name, JSON.stringify(table))}`;
    const [open, close] = Array.isArray(table) ? '[]' : '{}';
    return `    ${field(name, open)}\n      ${rows.join(',\n      ')}\n    ${close}`;
  });
  return ['{', ...lines, '  "tables": {', blocks.join(',\n'), '  }', '}', ''].join('\n');
}

// Match JSM.canon(..., plain=true) after the Godot table loader decodes the #d: strings.
function canonical(v) {
  if (typeof v === 'string' && v.startsWith('#d:')) {
    if (!/^#d:[0-9a-f]{16}$/i.test(v)) throw new Error('invalid encoded number');
    return canonical(Buffer.from(v.slice(3), 'hex').readDoubleBE());
  }
  if (typeof v === 'number' && !Number.isSafeInteger(v)) {
    const bytes = Buffer.alloc(8);
    bytes.writeDoubleBE(v);
    return `"d:${bytes.toString('hex')}"`;
  }
  if (Array.isArray(v)) return `[${v.map(canonical).join(',')}]`;
  if (object(v)) return '{' + Object.keys(v).filter(k => v[k] != null).sort()
    .map(k => `${JSON.stringify(k)}:${canonical(v[k])}`).join(',') + '}';
  return JSON.stringify(v);
}

const seal = tables => crypto.createHash('sha256').update(canonical(tables)).digest('hex');

// Missing members use undefined, so a deletion and an explicit JSON null are distinct.
// Only disjoint or identical edits combine. Two different edits to one entry (edit vs delete included) are left for the
// agent with the entry named, so a fresh seal never certifies a merge that dropped one side's work (issue 2380, Artoo).
const pick = (base, main, other, where) => {
  if (equal(base, main)) return other;
  if (equal(base, other) || equal(main, other)) return main;
  throw new Error(`both sides changed ${where} differently`);
};
function mergeKeys(base, main, other, merge = pick, where = 'tables') {
  const keys = new Set([...Object.keys(main), ...Object.keys(other)]);
  const get = (doc, k) => Object.hasOwn(doc, k) ? doc[k] : undefined;
  return Object.fromEntries([...keys].flatMap(k => {
    const value = merge(get(base, k), get(main, k), get(other, k), `${where}.${k}`);
    return value === undefined ? [] : [[k, value]];
  }));
}

function mergeTable(base, main, other, where) {
  if (equal(base, main)) return other;
  if (equal(base, other) || equal(main, other)) return main;
  if ((base === undefined || object(base)) && object(main) && object(other)) return mergeKeys(base ?? {}, main, other, pick, where);
  if ([base, main, other].every(Array.isArray)) {
    if (base.length !== main.length || base.length !== other.length) throw new Error(`both sides edited ${where} and its length changed`);
    // An insert paired with a delete can keep the length but shift positions. Defer a detected move.
    const moved = side => side.some((row, i) => !equal(row, base[i]) && base.some((old, j) => i !== j && equal(row, old)));
    if (moved(main) || moved(other)) throw new Error(`both sides edited ${where} and entries moved`);
    return main.map((row, i) => pick(base[i], row, other[i], `${where}[${i}]`));
  }
  throw new Error(`both sides changed ${where} differently`);
}

function mergeTables(base, main, other) {
  for (const doc of [base, main, other]) {
    if (!object(doc?.tables) || seal(doc.tables) !== doc.sha256) throw new Error('a merge input has an invalid table seal');
  }
  const tables = mergeKeys(base.tables, main.tables, other.tables, mergeTable);
  const metadata = ({ tables, sha256, ...rest }) => rest;
  return { sha256: seal(tables), ...mergeKeys(metadata(base), metadata(main), metadata(other), pick, 'metadata'), tables };
}

if (require.main === module) {
  try {
    const [mode, priority, ...paths] = process.argv.slice(2);
    if (mode !== 'merge' || !['ours', 'theirs'].includes(priority) || !paths.length || paths.some(p => !TABLE_PATHS.includes(p))) {
      throw new Error('usage: table_layout.js merge <ours|theirs> <conflicted table paths>');
    }
    const stage = (n, p) => JSON.parse(execFileSync('git', ['cat-file', 'blob', `:${n}:${p}`], { encoding: 'utf8' }));
    // Read and validate every stage before touching any file. Git keeps all stages until the runner adds the result.
    const writes = paths.map(p => {
      const [base, ours, theirs] = [1, 2, 3].map(n => stage(n, p));
      return [p, formatTables(priority === 'ours' ? mergeTables(base, ours, theirs) : mergeTables(base, theirs, ours))];
    });
    for (const [p, body] of writes) fs.writeFileSync(p, body);
  } catch (e) {
    console.error(`Table merge left for the agent: ${e.message}`);
    process.exitCode = 1;
  }
}

module.exports = { TABLE_PATHS, formatTables, seal, mergeTables };
