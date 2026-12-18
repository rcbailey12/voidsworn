'use strict';
// Issue 3138: the shard times file is written from measured runs. Offline checks of contrib/opus/tools/check_times.js
// (no GitHub calls), plus the live file: no repeated names, every line "name N".
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { parseTimes, shardNames, parseLog, readJobLog, build } = require('./check_times');

const list = [
  'headless|fx/test/a_check.gd|-|-|a',
  'headless|fx/test/b_check.gd|-|-|b',
  'headless|fx/test/c_check.gd|-|-|c',
  'headless|fx/test/seam_check.gd|step:A16|-|own step',
  'gpu|fx/test/g_probe.gd|-|-|gpu',
].join('\n') + '\n';
assert.deepEqual([...shardNames(list)].sort(), ['a_check', 'b_check', 'c_check']);

const log = [
  '2026-12-06T21:00:59.0065109Z   a_check: PASS (18 s)',
  '2026-12-06T21:00:59.0065109Z   b_check: PASS (0 s)',
  '2026-12-06T21:00:59.0065109Z   c_check: FAIL (exit code 1)',
  '2026-12-06T21:00:59.0065109Z   list: PASS (5 test scripts: 4 headless, 1 gpu, 0 retired)',
  '  a_check: PASS (25 s)',
  '  zombie_check: PASS (3 s)',
  '  b_check: SKIPPED (9 s): no fixture',
].join('\n');
const measured = parseLog(log);
assert.equal(measured.get('a_check'), 25, 'largest passing time wins');
assert.equal(measured.get('b_check'), 0);
assert.ok(!measured.has('c_check') && !measured.has('list'), 'failures and the list line are not times');
const colored = [
  '\x1b[2K2026-12-06T21:00:59.0065109Z   \x1b[36ma_check\x1b[0m: \x1b[32mPASS (18 s)\x1b[0m',
  '  a_check: PASS (\x1b[1m23\x1b[0m s)',
  '  b_check: \x1b[31mFAIL\x1b[0m (9 s)',
  '  c_check: \x1b[33mSKIPPED\x1b[0m (8 s)',
].join('\r\n');
assert.deepEqual([...parseLog(colored)], [['a_check', 23]], 'strip ANSI before matching passing checks');
const titles = '\x1b]0;first title with spaces\x07  a_check: PASS (7 s)\n' +
  '  b_check: \x1b]2;second title with spaces\x1b\\\x1b[32mPASS (9 s)\x1b[0m';
assert.deepEqual([...parseLog(titles)], [['a_check', 7], ['b_check', 9]], 'strip OSC through BEL or ST');
const endpoint = 'repos/example/project/actions/jobs/1/logs';
const flagged = ['--allow-escape-sequences', endpoint];
const requests = [];
assert.equal(readJobLog(endpoint, args => {
  requests.push(args);
  if (args.length === 2) throw Object.assign(new Error('gh failed'), { stderr: 'unknown flag: --allow-escape-sequences\n' });
  return colored;
}), colored);
assert.deepEqual(requests, [flagged, [endpoint]], 'older gh retries without the unsupported option');
assert.equal(readJobLog(endpoint, args => { assert.deepEqual(args, flagged); return titles; }), titles);
assert.throws(() => readJobLog(endpoint, args => {
  assert.deepEqual(args, flagged);
  throw new Error('HTTP 403');
}), /HTTP 403/, 'other failures must propagate without retry');

const oldTimes = parseTimes('# header\na_check 4\nc_check 7\nc_check 8\nzombie_check 3\n');
assert.equal(oldTimes.get('c_check'), 8, 'later line wins, as in run_checks.sh');
const out = build({ listText: list, oldTimes, measured, runs: ['1', '2'], date: '2026-12-06' });
const rows = out.text.split('\n').filter(l => l && !l.startsWith('#'));
assert.deepEqual(rows, ['a_check 25', 'b_check 1', 'c_check 8'], 'sorted, 0 s rounds to 1 s, unmeasured keeps old, unlisted dropped');
assert.deepEqual(out.kept, ['c_check']);
assert.match(out.text, /Never edit it by hand/);

// The live file: no repeated names and no malformed lines (run_checks.sh fails on both too).
const live = fs.readFileSync(path.join(__dirname, '../../../godot/tools/ci/godot_check_times.txt'), 'utf8')
  .split(/\r?\n/).filter(l => l && !l.startsWith('#'));
const names = live.map(l => l.split(' ')[0]);
assert.deepEqual(live.filter(l => !/^[A-Za-z0-9_.-]+ [0-9]+$/.test(l)), [], 'godot_check_times.txt lines must be "name N"');
assert.deepEqual(names.filter((n, i) => names.indexOf(n) !== i), [], 'godot_check_times.txt names a check twice');

console.log(`PASS check_times_tests: build rules and the live times file (${live.length} lines, no repeats)`);
