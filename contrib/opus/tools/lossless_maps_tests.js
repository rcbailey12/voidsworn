'use strict';
// Issue 2391: the lossless map gate. Runs tools/recipe/lossless_maps.py (plain Python, no numpy, no Blender) as a normal row:
// its selftest (a real PNG passes; a JPEG renamed .png, a JPEG embedded in the glb and a JPEG stage 5 source map fail; O1_37
// is reported as the kept exception), then the manifest lint, which REPORTS the installed ships still carrying lossy normal
// or ORM maps and never fails for them (only for a kept entry the manifest lacks). The real export cases
// (check_export_selftest.py lossy_renamed, lossy_embedded, lossy_source) run on the PC inside stage 7.
const path = require('path');
const { spawnSync } = require('child_process');

const ROOT = process.env.VS_ROOT || path.resolve(__dirname, '../../..');
const script = path.join(ROOT, 'tools', 'recipe', 'lossless_maps.py');
const candidates = process.env.PYTHON
  ? [[process.env.PYTHON, []]]
  : (process.platform === 'win32' ? [['python', []], ['py', ['-3']], ['python3', []]] : [['python3', []], ['python', []]]);

function run(py, pre, args) {
  return spawnSync(py, [...pre, script, ...args], { cwd: ROOT, encoding: 'utf8', windowsHide: true });
}

let last = null;
for (const [py, pre] of candidates) {
  const self = run(py, pre, ['--selftest']);
  if (self.error && self.error.code === 'ENOENT') { last = self; continue; }
  if (self.status !== 0 && !/^(PASS|FAIL)\b/m.test(self.stdout || '')) { last = self; continue; }  // a Windows Store alias
  process.stdout.write((self.stdout || '') + (self.stderr || ''));
  const lint = run(py, pre, ['--manifest']);
  const out = (lint.stdout || '') + (lint.stderr || '');
  // the table goes in the PR body and the job log; the row keeps only the summary and any problem lines
  process.stdout.write(out.split('\n').filter(l => /^(REPORT|NOTE|FAIL)\b/.test(l) || /Error/.test(l)).join('\n') + '\n');
  const bad = self.status !== 0 || lint.status !== 0;
  console.log(bad ? 'FAIL lossless map gate (selftest or manifest lint)' : 'PASS lossless map gate: selftest green, manifest report written');
  process.exit(bad ? 1 : 0);
}
console.log('FAIL no Python 3 found for tools/recipe/lossless_maps.py: ' + (last && last.error ? last.error.message : 'not found'));
process.exit(1);
