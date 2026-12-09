'use strict';
// Issue 3055 run 5: self-test for exe3055_ships_snapshot.ps1 (matched ship snapshot, shared hash log,
// mid-copy publish detection, candidate vs control byte verification, and safe TEMP-only cleanup).
const assert = require('assert');
const cp = require('child_process');
const crypto = require('crypto');
const fs = require('fs');
const os = require('os');
const path = require('path');

const PS1 = path.join(__dirname, 'exe3055_ships_snapshot.ps1');
const PS = process.platform === 'win32'
  ? path.join(process.env.SystemRoot || 'C:\\Windows', 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe')
  : 'pwsh';

function runPs(args) {
  return cp.spawnSync(PS, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', PS1, ...args], { encoding: 'utf8' });
}

function sha256(buf) {
  return crypto.createHash('sha256').update(buf).digest('hex');
}

function makeFakeShips(root, glbText) {
  fs.mkdirSync(path.join(root, 'gen', 'ships'), { recursive: true });
  fs.mkdirSync(path.join(root, 'assets', 'ships', 'CS1BA2'), { recursive: true });
  const glbPath = path.join(root, 'assets', 'ships', 'CS1BA2', 'CS1BA2.glb');
  const scnPath = path.join(root, 'gen', 'ships', 'CS1BA2.scn');
  fs.writeFileSync(glbPath, glbText);
  fs.writeFileSync(scnPath, 'fake scene bytes ' + glbText);
  const st = fs.statSync(glbPath);
  const stamp = `${Math.floor(st.mtimeMs / 1000)}:${st.size};`;
  const manifest = {
    ships: {
      CS1BA2: {
        res: 'res://gen/ships/CS1BA2.scn',
        src: stamp,
      },
    },
  };
  fs.writeFileSync(path.join(root, 'gen', 'manifest.json'), JSON.stringify(manifest, null, 2));
  return { glbPath, scnPath };
}

const work = fs.mkdtempSync(path.join(os.tmpdir(), 'exe3055_snap_test_'));
try {
  const src = path.join(work, 'source_build_godot');
  const snap = path.join(work, 'snap_run1');
  const hashFile = path.join(work, 'ships_snapshot_hashes.txt');
  makeFakeShips(src, 'old-chorus-glb-bytes-7b5c4dfa');

  // 1. Snapshot freezes source bytes and logs shared hashes
  const r1 = runPs(['-Action', 'snapshot', '-Source', src, '-Destination', snap, '-HashFile', hashFile]);
  assert.strictEqual(r1.status, 0, `snapshot failed: ${r1.stdout}\n${r1.stderr}`);
  assert(r1.stdout.includes('snapshot_sha256='), 'missing snapshot_sha256 summary');
  const hashes1 = fs.readFileSync(hashFile, 'utf8');
  assert(hashes1.includes('assets/ships/CS1BA2/CS1BA2.glb'), 'hash manifest missing glb');
  assert(hashes1.includes('gen/ships/CS1BA2.scn'), 'hash manifest missing scn');

  // 2. Simulate a mid-proof publish changing source_build_godot AFTER snapshot was taken
  makeFakeShips(src, 'new-chorus-glb-bytes-5712cd11-published-later');
  const snapGlb = fs.readFileSync(path.join(snap, 'assets', 'ships', 'CS1BA2', 'CS1BA2.glb'), 'utf8');
  assert.strictEqual(snapGlb, 'old-chorus-glb-bytes-7b5c4dfa', 'snapshot must stay frozen after later publish');

  // 3. Verify two sides whose shiprecord files match the snapshot
  const glbBuf = fs.readFileSync(path.join(snap, 'assets', 'ships', 'CS1BA2', 'CS1BA2.glb'));
  const scnBuf = fs.readFileSync(path.join(snap, 'gen', 'ships', 'CS1BA2.scn'));
  const recLineGlb = `${sha256(glbBuf)} ${glbBuf.length} godot/assets/ships/CS1BA2/CS1BA2.glb`;
  const recLineScn = `${sha256(scnBuf)} ${scnBuf.length} godot/gen/ships/CS1BA2.scn`;
  const sideA = path.join(work, 'new_ships_copied.txt');
  const sideB = path.join(work, 'old_ships_copied.txt');
  fs.writeFileSync(sideA, `${recLineGlb}\n${recLineScn}\n`);
  fs.writeFileSync(sideB, `${recLineGlb}\n${recLineScn}\n`);
  const rVerify = runPs(['-Action', 'verify', '-HashFile', hashFile, '-SideA', sideA, '-SideB', sideB]);
  assert.strictEqual(rVerify.status, 0, `verify failed: ${rVerify.stdout}\n${rVerify.stderr}`);
  assert(rVerify.stdout.includes('1 shared glb files'), 'verify must report shared glb count');

  // 4. Verify rejects a drifted side (as happened between R9 candidate and main control)
  const badBuf = Buffer.from('drifted-glb-bytes');
  const badSideB = path.join(work, 'old_bad_ships_copied.txt');
  fs.writeFileSync(badSideB, `${sha256(badBuf)} ${badBuf.length} godot/assets/ships/CS1BA2/CS1BA2.glb\n${recLineScn}\n`);
  const rBad = runPs(['-Action', 'verify', '-HashFile', hashFile, '-SideA', sideA, '-SideB', badSideB]);
  assert.notStrictEqual(rBad.status, 0, 'drifted side must fail verify');

  // 5. Cleanup removes only marked snapshot under TEMP and refuses unmarked folders
  const unmarked = path.join(work, 'not_a_snapshot');
  fs.mkdirSync(unmarked, { recursive: true });
  const rRefuse = runPs(['-Action', 'cleanup', '-Destination', unmarked]);
  assert.notStrictEqual(rRefuse.status, 0, 'cleanup must refuse unmarked folder');
  assert(fs.existsSync(unmarked), 'unmarked folder must stay untouched');

  const rClean = runPs(['-Action', 'cleanup', '-Destination', snap]);
  assert.strictEqual(rClean.status, 0, `cleanup failed: ${rClean.stdout}\n${rClean.stderr}`);
  assert(!fs.existsSync(snap), 'marked snapshot folder should be removed');

  console.log('exe3055_ships_snapshot_selftest: PASS (5 cases)');
} finally {
  fs.rmSync(work, { recursive: true, force: true });
}
