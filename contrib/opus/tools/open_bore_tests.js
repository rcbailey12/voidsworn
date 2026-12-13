'use strict';
// Issue 3752: the stage 7 open torpedo bore check (check_export.py open_bore). Runs tools/recipe/open_bore_selftest.py as a
// normal row: a made-up bore along +X must pass, and a plugged bore, a bore covered by one rim-to-rim triangle, a blocked
// launch path, a halved or doubled radius, a point in front of the mouth and a bore with no back must each fail for their own
// reason; it also loads the real Chorus torpedo body and checks only a fixed forward torpedo can use the branch.
// Needs numpy (CI installs it); without it the selftest prints SKIP and passes.
const path = require('path');
const { spawnSync } = require('child_process');

const ROOT = process.env.VS_ROOT || path.resolve(__dirname, '../../..');
const script = path.join(ROOT, 'tools', 'recipe', 'open_bore_selftest.py');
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
console.log('FAIL no Python 3 found for tools/recipe/open_bore_selftest.py: ' + (last && last.error ? last.error.message : 'not found'));
process.exit(1);
