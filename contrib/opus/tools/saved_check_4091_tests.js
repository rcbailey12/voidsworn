'use strict';
// Mutate only a temporary copy. Exercise the real manifest, batch evidence, Brotli and record validators.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const R = require('../../../godot/rules/test/saved/records');
const { check } = require('../../../godot/rules/test/saved/check');

const root = fs.mkdtempSync(path.join(os.tmpdir(), 'saved-check-4091-'));
const out = path.join(root, 'out'), saved = path.join(root, 'saved');
const write = (name, data) => fs.writeFileSync(path.join(root, name), data);
const jsonl = rows => Buffer.from(rows.map(r => JSON.stringify(r)).join('\n') + '\n');
const records = R.records;
const summary = process.env.GITHUB_STEP_SUMMARY;
delete process.env.GITHUB_STEP_SUMMARY;
try {
  fs.mkdirSync(out);
  fs.mkdirSync(path.join(root, 'golden'));
  const manifest = R.manifest();
  const scenarios = R.json(R.SCENARIOS);
  const name = Object.keys(manifest.battles).find(key => manifest.battles[key].records >= 3);
  const names = [name], file = path.join(root, 'part.json'), log = path.join(root, 'worker.log');
  write('part.json', JSON.stringify({ [name]: scenarios[name] }));
  write('worker.log', 'batch result ' + name + ' exit 0\nbatch 1 battles -> ' + out + '\n');
  write('batches.json', JSON.stringify({ names, workers: [{ names, file, log, godot: { code: 0 } }] }));
  for (const key of R.FILES) {
    const bytes = R.unpack(R.HOME, manifest.files[key]);
    manifest.files[key] = R.pack(saved, key, bytes);
    write(key === 'math.txt' ? 'golden/math.txt' : 'out/' + (key === 'math_verdict.txt' ? 'math.txt' : key), bytes);
  }
  const turns = records(R.unpack(R.HOME, manifest.battles[name])).slice(0, 2);
  turns.push({ ...turns[1], turn: 2, actor: 'end win' });
  const good = jsonl(turns);
  let count = 0, parses = 0;
  R.records = bytes => { parses++; return records(bytes); };
  function test(pattern, { before = good, actual = before, change = () => {} } = {}) {
    write('out/' + name + '.jsonl', actual);
    const entry = { ...manifest.battles[name], ...R.pack(saved, name, before), records: turns.length };
    change(entry);
    write('saved/results.json', JSON.stringify({ ...manifest, battles: { [name]: entry } }));
    parses = 0;
    const result = check(root, { names, saved, print() {} });
    const report = fs.readFileSync(path.join(root, 'changed-battles.txt'), 'utf8');
    assert.equal(result.failures, pattern ? 1 : 0, report);
    if (pattern) assert.match(report, pattern);
    else assert.equal(parses, 1, 'byte-identical turns must be validated exactly once');
    count++;
  }
  test();
  for (const key of ['bytes', 'sha256']) test(/archive hash\/size differs/, { change: entry => { entry[key] += 1; } });
  test(/record count differs/, { change: entry => { entry.records++; } });
  test(/scenario changed/, { change: entry => { entry.scenario_sha256 = '0'.repeat(64); } });
  test(/FAIL battle /, { change: entry => write('saved/records/' + entry.archive, 'broken Brotli') });
  const reordered = jsonl([turns[1], turns[0], turns[2]]);
  test(/invalid record at turn 0/, { before: reordered });
  test(/invalid record at turn 0/, { before: reordered, actual: good });
  test(/invalid record at turn 0/, { actual: reordered });
  test(/invalid record at turn 0/, { before: jsonl([{ ...turns[0], hash: 'bad' }, ...turns.slice(1)]) });
  const state = '{"units":{},"b":{},"g":{}}';
  test(/invalid state at turn 0/, { before: jsonl([{ ...turns[0], state, hash: R.sha(state) }, ...turns.slice(1)]) });
  test(/no end record/, { before: jsonl(turns.slice(0, 2)) });
  test(/turn 0,[\s\S]*record.rng: [\s\S]*later changed records: 0/, {
    actual: jsonl([{ ...turns[0], rng: (turns[0].rng + 1) >>> 0 }, ...turns.slice(1)]),
  });
  console.log('PASS saved check: ' + count + ' single-parse, archive, turn, state, input and diagnostic cases');
} finally {
  R.records = records;
  if (summary !== undefined) process.env.GITHUB_STEP_SUMMARY = summary;
  fs.rmSync(root, { recursive: true, force: true });
}
