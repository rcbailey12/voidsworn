'use strict';
// The standing runner discovers this wrapper automatically. Refs #2956.
const path = require('path');
const { spawnSync } = require('child_process');
const root = process.env.VS_ROOT || path.resolve(__dirname, '../../..');
const script = path.join(__dirname, 'look_variants_selftest.py');
const candidates = process.env.PYTHON ? [[process.env.PYTHON]] :
  (process.platform === 'win32' ? [['python'], ['py', '-3']] : [['python3'], ['python']]);
for (const [py, ...args] of candidates) {
  const run = spawnSync(py, [...args, '-B', script], { cwd: root, stdio: 'inherit', windowsHide: true });
  if (run.error?.code === 'ENOENT') continue;
  if (run.error) console.error(run.error.message);
  process.exit(run.status ?? 1);
}
console.error('FAIL no Python 3 found for look_variants_selftest.py');
process.exitCode = 1;
