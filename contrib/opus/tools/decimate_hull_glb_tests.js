'use strict';
// Issue 4043 pass 3B: the hull decimation tool (tools/recipe/decimate_hull_glb.py). Runs its selftest as a normal row in
// plain Python: the strict glb reader, the plan and its refusals (destruct v2, skins, morph targets, shared or interleaved
// storage), the whole decimate, verify and stage pipeline through a numpy stand-in decimator, the path guards (never in
// place, never inside a Godot project, never overwriting a shared map), every verify mutation and the PR 4060 round 2
// hardening (Windows name aliases, links and junctions, exclusive publication, glTF 2.0 layout, the plain NumPy
// surface deviation that fails closed past its budget, the max check, degenerate triangles). Needs numpy (CI
// installs it); without it the selftest prints SKIP and passes. The Blender end-to-end decimation runs on the PC:
// blender -b --factory-startup --python-exit-code 1 -P tools/recipe/decimate_hull_glb_selftest.py
const path = require('path');
const { spawnSync } = require('child_process');

const ROOT = process.env.VS_ROOT || path.resolve(__dirname, '../../..');
const script = path.join(ROOT, 'tools', 'recipe', 'decimate_hull_glb_selftest.py');
const candidates = process.env.PYTHON
  ? [[process.env.PYTHON, []]]
  : (process.platform === 'win32' ? [['python', []], ['py', ['-3']], ['python3', []]] : [['python3', []], ['python', []]]);

let last = null;
for (const [py, pre] of candidates) {
  const r = spawnSync(py, [...pre, script], { cwd: ROOT, encoding: 'utf8', windowsHide: true, timeout: 240000 });
  if (r.error && r.error.code === 'ENOENT') { last = r; continue; }
  if (r.status !== 0 && !/^(PASS|FAIL|SKIP)\b/m.test(r.stdout || '')) { last = r; continue; }  // a Windows Store alias, not the test
  process.stdout.write((r.stdout || '') + (r.stderr || ''));
  process.exitCode = r.status === null ? 1 : r.status;
  process.exit();
}
console.log('FAIL no Python 3 found for tools/recipe/decimate_hull_glb_selftest.py: ' + (last && last.error ? last.error.message : 'not found'));
process.exit(1);
