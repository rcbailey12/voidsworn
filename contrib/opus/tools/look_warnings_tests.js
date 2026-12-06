'use strict';
// Issue 3069 (R555, R556): look numbers are warnings, map bands are floors, the Glasswright bare-glass cap is gone and a part
// may be more detailed than its hull. This wrapper runs the plain Python planted-case test (tools/recipe/look_warnings_selftest.py:
// check_export.py end to end on the C19_51 fixture painted with flat trim maps, plus the kit caps) as a normal row.
const path = require('path');
const { spawnSync } = require('child_process');

const ROOT = process.env.VS_ROOT || path.resolve(__dirname, '../../..');
const script = path.join(ROOT, 'tools', 'recipe', 'look_warnings_selftest.py');
const candidates = process.env.PYTHON
  ? [[process.env.PYTHON, []]]
  : (process.platform === 'win32' ? [['python', []], ['py', ['-3']], ['python3', []]] : [['python3', []], ['python', []]]);

let last = null;
for (const [py, pre] of candidates) {
  const r = spawnSync(py, [...pre, script], { cwd: ROOT, encoding: 'utf8', windowsHide: true });
  if (r.error && r.error.code === 'ENOENT') { last = r; continue; }
  const out = (r.stdout || '') + (r.stderr || '');
  if (r.status !== 0 && !/^(PASS|FAIL)\b/m.test(r.stdout || '')) { last = r; continue; }  // a Windows Store alias, not the test
  process.stdout.write(out);
  process.exitCode = r.status === null ? 1 : r.status;
  process.exit();
}
console.log('FAIL no Python 3 found for tools/recipe/look_warnings_selftest.py: ' + (last && last.error ? last.error.message : 'not found'));
process.exit(1);
