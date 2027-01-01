'use strict';
// Issue 5325: hosted CI wrapper for Stage 3 Phase 0 pure-NumPy kit plumbing tests
// (tools/blender/kits/shared/test_phase0_kit_plumbing.py). Fails closed if Python 3 or NumPy is missing.
const path = require('path');
const { spawnSync } = require('child_process');

const ROOT = process.env.VS_ROOT || path.resolve(__dirname, '../..');
const script = path.join(ROOT, 'tools', 'blender', 'kits', 'shared', 'test_phase0_kit_plumbing.py');
const candidates = process.env.PYTHON
  ? [[process.env.PYTHON, []]]
  : (process.platform === 'win32'
    ? [['python', []], ['py', ['-3']], ['python3', []]]
    : [['python3', []], ['python', []]]);

let lastErr = 'no Python 3 executable with numpy found';
for (const [py, pre] of candidates) {
  const probe = spawnSync(py, [...pre, '-B', '-c', 'import sys, numpy; print(sys.version_info[0])'], {
    cwd: ROOT, encoding: 'utf8', windowsHide: true, timeout: 30000,
  });
  if (probe.error) {
    lastErr = `${py}: ${probe.error.message}`;
    continue;
  }
  if (probe.status !== 0 || (probe.stdout || '').trim() !== '3') {
    lastErr = `${py}: exit ${probe.status} (${(probe.stderr || probe.stdout || '').trim().slice(0, 160)})`;
    continue;
  }
  const run = spawnSync(py, [...pre, '-B', script, '-v'], {
    cwd: ROOT, encoding: 'utf8', windowsHide: true, timeout: 180000,
  });
  const out = (run.stdout || '') + (run.stderr || '');
  process.stdout.write(out);
  if (run.error) {
    console.log('FAIL phase0_kit_plumbing_tests: ' + run.error.message);
    process.exit(1);
  }
  if (run.status !== 0 || !/^OK\b/m.test(out)) {
    console.log('FAIL phase0_kit_plumbing_tests: python unittest exited ' + (run.status === null ? 'signal' : run.status));
    process.exit(run.status || 1);
  }
  const ran = /^Ran (\d+) tests?/m.exec(out);
  console.log('PASS phase0_kit_plumbing_tests: ' + (ran ? ran[1] + ' tests' : 'all tests') + ' passed via ' + py);
  process.exit(0);
}
console.log('FAIL phase0_kit_plumbing_tests: Python 3 with numpy is required (' + lastErr + ')');
process.exit(1);
