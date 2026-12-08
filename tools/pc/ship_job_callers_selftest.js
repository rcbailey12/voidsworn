'use strict';
// Windows smoke with a fake profile. No bake, GPU, relay or live queue.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

if (process.platform !== 'win32') {
  console.log('SKIP ship job caller smoke (cmd.exe only)');
  process.exit(0);
}

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'ship-callers-3305-'));
const profile = path.join(tmp, 'test profile');
const vt = path.join(profile, 'Downloads', 'voidsworn_test');
const current = 'a'.repeat(12);
const prepared = 'b'.repeat(12);
const live = path.join(vt, 'tools_live');
const log = path.join(tmp, 'calls.txt');
const pin = '1'.repeat(40);
const write = (file, contents) => {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, contents.replace(/\r?\n/g, '\r\n'));
};
const blender = path.join(tmp, 'not-run.bat');
write(blender, '@echo off\nexit /b 9\n');
write(path.join(live, 'current.txt'), current + '\n');
write(path.join(vt, 'ship_job', 'ship_job.bat'), '@echo off\n>>"' + log + '" echo frozen\nexit /b 1\n');
const stills = path.join(vt, 'job2851r22', 'r2_20261206_164720', 'out', 'frames', 'after', 'fleet', 'frontier');
for (const name of ['07_V16_37.png', '07_V16_37__c26.png']) write(path.join(stills, name), '');
for (const version of [current, prepared]) {
  const pc = path.join(live, version, 'pc');
  write(path.join(pc, 'jobs', 'ship_job.bat'), '@echo off\n>>"' + log + '" echo ' + version + ' %CODE%\nexit /b 1\n');
  write(path.join(pc, 'jobs', 'ship_receipt_source.bat'), '@echo off\nexit /b 9\n');
  write(path.join(pc, 'relay_push.ps1'), 'exit 0\n');
  write(path.join(pc, 'job_wrap.bat'), '@echo off\nset "JW_PIL=stub"\nexit /b 0\n');
}

function run(job, args, version, resultDir, code) {
  // Each wrapper runs twice in this fake profile, rotating its first result on the second call.
  fs.writeFileSync(log, '');
  const env = { ...process.env, USERPROFILE: profile, D2_BLENDER: blender, D2_REUSE: '', PC_PREPARED_TOOLS_VERSION: version };
  const r = spawnSync('cmd.exe', ['/d', '/c', 'call "' + path.join(__dirname, 'jobs', job) + '" ' + args], {
    windowsVerbatimArguments: true, env, encoding: 'utf8', timeout: 30000,
  });
  assert.ifError(r.error);
  assert.equal(r.status, code, r.stdout + r.stderr);
  const result = fs.readFileSync(path.join(vt, resultDir, 'pc-out', 'result.txt'), 'utf8');
  assert.match(result, /all done FAILED/);
  return fs.readFileSync(log, 'utf8').trim();
}

assert.equal(run('PILOTD2.bat', pin + ' ' + pin + ' V17_37', '', 'd2r1', 1), current + ' V17_37');
assert.equal(run('FINAL2851.bat', pin, prepared, 'final2851', 1), prepared + ' V16_37');
assert.equal(run('PILOTD2.bat', pin + ' ' + pin + ' V17_37', 'c'.repeat(12), 'd2r1', 2), '');
assert.equal(run('FINAL2851.bat', pin, 'c'.repeat(12), 'final2851', 2), '');
console.log('PASS both real callers use tools_live and refuse a missing version even with the frozen copy present');

// The real archive helper must take an older pin from the mirror, not its current HEAD.
const repo = path.join(tmp, 'fixture repo');
fs.mkdirSync(repo);
const git = (...args) => {
  const r = spawnSync('git', args, { cwd: repo, encoding: 'utf8', timeout: 30000 });
  assert.ifError(r.error);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  return r.stdout.trim();
};
git('init', '-q');
const receipt = 'contrib/opus/tools/issue3155/forged_receipt.py';
for (const name of [receipt, 'tools/blender/stub.py', 'tools/recipe/stub.json', 'godot/rules/data/tables.json', 'godot/fx/faction_looks.json']) {
  write(path.join(repo, name), 'pinned');
}
const commit = (message) => {
  git('add', '.');
  git('-c', 'user.name=Test', '-c', 'user.email=test@localhost', 'commit', '-qm', message);
  return git('rev-parse', 'HEAD');
};
const built = commit('bake');
write(path.join(repo, receipt), 'new HEAD');
commit('after bake');
git('clone', '--bare', '-q', '.', path.join(vt, 'repo-mirror.git'));
const dest = path.join(tmp, 'receipt inputs');
const helper = path.join(__dirname, 'jobs', 'ship_receipt_source.bat');
const r = spawnSync('cmd.exe', ['/d', '/c', 'call "' + helper + '" ' + built + ' "' + receipt + '" "' + dest + '"'], {
  windowsVerbatimArguments: true, env: { ...process.env, USERPROFILE: profile }, encoding: 'utf8', timeout: 30000,
});
assert.ifError(r.error);
assert.equal(r.status, 0, r.stdout + r.stderr);
assert.equal(fs.readFileSync(path.join(dest, receipt), 'utf8'), 'pinned');
assert.equal(fs.readFileSync(path.join(dest, 'tools', 'recipe', 'stub.json'), 'utf8'), 'pinned');
console.log('PASS receipt helper uses the build pin after the slot is released');
