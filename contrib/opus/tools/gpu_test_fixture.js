'use strict';
// Preloaded only by tests. Feed the real Windows resource sampler synthetic readings.
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const cp = require('node:child_process');
const { promisify } = require('node:util');
const fixture = process.env.PC_TEST_GPU_ROOT || process.argv[3];
function readings(root) {
  const defaults = { ram: 64, vram: 8, disk: 500, diskFloor: 60 };
  if (!root) return defaults;
  try { return { ...defaults, ...JSON.parse(fs.readFileSync(path.join(root, 'gpu_test_resources.json'), 'utf8')) }; }
  catch (e) { if (e.code !== 'ENOENT') throw e; return defaults; }
}
if (process.env.PC_GPU_FIXTURE === '1') {
  const native = cp.execFile;
  const asyncExec = promisify(native);
  cp.execFile = Object.assign((...args) => native(...args), {
    [promisify.custom]: (...args) => args[0] === 'nvidia-smi' ?
      Promise.resolve({ stdout: `NVIDIA GeForce RTX 5080, ${Math.floor(readings(fixture).vram * 1024)}\n` }) : asyncExec(...args)
  });
  os.freemem = () => readings(fixture).ram * 2 ** 30;
  const statfs = fs.statfsSync;
  fs.statfsSync = (name, ...args) => name === 'C:\\' || name === fixture ?
    { bavail: readings(fixture).disk * 1024, bsize: 2 ** 20 } : statfs(name, ...args);
}
function fixtureEnv(root) {
  return { PC_GPU_FIXTURE: '1', PC_TEST_GPU_ROOT: root,
    NODE_OPTIONS: `--require "${__filename.replaceAll('\\', '/')}"` };
}
function seedWarmSlot(root, name = 'slot_gpu_1') {
  const dir = path.join(root, 'slots', name);
  const repo = path.join(dir, 'repo');
  fs.mkdirSync(path.join(repo, 'godot'), { recursive: true });
  const git = (...args) => cp.execFileSync('git', ['-C', repo, ...args], { encoding: 'utf8', windowsHide: true }).trim();
  git('init', '-q');
  fs.writeFileSync(path.join(repo, 'godot/project.godot'), 'fixture');
  git('add', 'godot/project.godot');
  git('-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid', 'commit', '-qm', 'slot');
  const head = git('rev-parse', 'HEAD');
  const last = 'attempt fixture\r\nname new\r\npin ' + head + '\r\n';
  fs.writeFileSync(path.join(dir, 'last_use.txt'), last);
  const clean = require('node:crypto').createHash('sha256').update(last).digest('hex');
  fs.writeFileSync(path.join(dir, 'write_ledger.json'), JSON.stringify({ token: 'a'.repeat(32), head, clean, pending: null }));
  return dir;
}
module.exports = { readings, fixtureEnv, seedWarmSlot };
