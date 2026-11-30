'use strict';
// Issue 2404: the destruct v2 payload (segment labels, joint faces, room boxes) and its export check. Runs
// tools/recipe/destruct_v2_selftest.py as a normal row: it builds a small ship from the real C15s_23 ship json, writes v2 with
// the code stage 7 runs, and proves check_export.py passes a good v2 and a v1-only ship and refuses a missing label, a mixed
// label, an unpaired joint face, a room outside the hull, a split machine and a switch that disagrees with the payload.
// Needs numpy (CI installs it); without it the selftest prints SKIP and passes. The real export cases (v2_no_label,
// v2_unpaired in check_export_selftest.py) run on the PC inside stage 7 once a ship switches v2 on.
const path = require('path');
const { spawnSync } = require('child_process');

const ROOT = process.env.VS_ROOT || path.resolve(__dirname, '../../..');
const script = path.join(ROOT, 'tools', 'recipe', 'destruct_v2_selftest.py');
const candidates = process.env.PYTHON
  ? [[process.env.PYTHON, []]]
  : (process.platform === 'win32' ? [['python', []], ['py', ['-3']], ['python3', []]] : [['python3', []], ['python', []]]);

let last = null;
for (const [py, pre] of candidates) {
  const r = spawnSync(py, [...pre, script], { cwd: ROOT, encoding: 'utf8', windowsHide: true, timeout: 240000 });
  if (r.error && r.error.code === 'ENOENT') { last = r; continue; }
  const out = (r.stdout || '') + (r.stderr || '');
  if (r.status !== 0 && !/^(PASS|FAIL|SKIP)\b/m.test(r.stdout || '')) { last = r; continue; }  // a Windows Store alias, not the test
  process.stdout.write(out);
  process.exitCode = r.status === null ? 1 : r.status;
  process.exit();
}
console.log('FAIL no Python 3 found for tools/recipe/destruct_v2_selftest.py: ' + (last && last.error ? last.error.message : 'not found'));
process.exit(1);
