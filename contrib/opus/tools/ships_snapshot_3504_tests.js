'use strict';
// Issue 3504: freeze one installed ship asset set per paired PC job, verify each side against the snapshot hash list
// and identity, check free disk before creating a second checkout, and prove a mid-run ship publish neither stops nor
// skews the pair. Runs PowerShell fixtures on Windows PowerShell 5.1 and Linux pwsh CI, plus an end-to-end Windows
// cmd.exe opus_job_head.bat fixture on Windows (all isolated in TEMP with PC_RUNNER_TEST=1 and PC_TEST_HELPER=1).
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const ROOT = path.resolve(__dirname, '../../..');
const JOBS = path.join(ROOT, 'tools/pc/jobs');
const PC = path.join(ROOT, 'tools/pc');
const read = rel => fs.readFileSync(path.join(ROOT, rel), 'utf8').replace(/\r\n/g, '\n');
const sha256 = data => crypto.createHash('sha256').update(data).digest('hex');

// ---------------------------------------------------------------- 1. Static contracts
const headBat = read('tools/pc/jobs/opus_job_head.bat');
const headPs = read('tools/pc/jobs/opus_job_head.ps1');
const exeBat = read('tools/pc/jobs/OPUS3055_EXE.bat');
const facts = JSON.parse(read('tools/pc/facts.json'));
const thresholdGb = facts.disk.floorGb + facts.gpu.warmSlotGiB;

assert(headBat.includes('shipsnapshot "%OJ_OUT%" "%OJ_SHIPS_LIVE%" "%OJ_NEED_HULLS%"'), 'opus_job_head.bat snapshots installed ships at init');
assert(headBat.includes('set "OJ_SHIPS_SNAPSHOT=%OJ_OUT%\\ships_snapshot"'), 'opus_job_head.bat records the job snapshot path');
assert(headBat.includes('shipverify "%OJ_REPO%" "%OJ_OUT%\\ships_snapshot_hashes.txt" "%OJ_OUT%\\ships_snapshot_identity.txt" "%OJ_SIDE%_ships_identity.txt"'),
  'opus_job_head.bat verifies every side against the snapshot hash list and identity');
assert(headBat.includes('dropships "%OJ_OUT%"'), 'opus_job_head.bat drops the temporary snapshot copy in tail');
assert(headBat.indexOf('dropships "%OJ_OUT%"') < headBat.indexOf('relay_push.ps1'),
  'opus_job_head.bat removes the temporary snapshot folder before relay_push.ps1 runs');

assert(headPs.includes('function Assert-CheckoutDiskSpace'), 'opus_job_head.ps1 checks free disk before second checkout');
assert(headPs.includes('function New-ShipsSnapshot'), 'opus_job_head.ps1 creates the job-owned ship snapshot');
assert(headPs.includes('function Test-ShipsAgainstSnapshot'), 'opus_job_head.ps1 verifies each side against the snapshot list');
assert(headPs.includes('function Remove-ShipsSnapshot'), 'opus_job_head.ps1 removes the snapshot safely');
assert(headPs.includes("Join-Path $attempt 'ships_snapshot'") && headPs.includes('.opus-ships-snapshot'),
  'warm slot reset reads the frozen attempt snapshot when present');

// Every Test-Path in our added functions in opus_job_head.ps1 must be parenthesized in conditions.
const addedStart = headPs.indexOf('function Assert-CheckoutDiskSpace');
const addedEnd = headPs.indexOf('\nswitch ($Action)');
assert(addedStart > 0 && addedEnd > addedStart, 'added helper section found in opus_job_head.ps1');
headPs.slice(addedStart, addedEnd).split('\n').forEach((line, i) => {
  const code = line.replace(/#.*$/, '');
  if (!/\bTest-Path\b/i.test(code)) return;
  assert(/\(\s*Test-Path\b/i.test(code) && !/-not\s+Test-Path\b/i.test(code) && !/(?:-and|-or)\s+Test-Path\b/i.test(code),
    `opus_job_head.ps1 added line ${i + 1} has unparenthesized Test-Path: ${line.trim()}`);
});

assert(exeBat.includes('set "PIN_CONTROL=%~2"'), 'OPUS3055_EXE.bat accepts an optional second control commit');
assert(exeBat.includes('diskcheck "%OJ_OUT%" control'), 'OPUS3055_EXE.bat checks free disk early for a paired run');
assert(exeBat.includes('call :one new "%PIN_NEW%" exe') && exeBat.includes('call :one control "%PIN_CONTROL%" control'),
  'OPUS3055_EXE.bat runs both new and control sides under one job head and snapshot');

console.log('PASS static: opus_job_head snapshots once at init, verifies both sides against snapshot, checks second-checkout disk, OPUS3055_EXE pairs cleanly');

// ---------------------------------------------------------------- 2. Live PowerShell fixtures (Win PS 5.1 + Linux pwsh)
const windows = process.platform === 'win32';
const shell = windows ? 'powershell.exe' : 'pwsh';
const probe = spawnSync(shell, ['-NoProfile', '-Command', '$PSVersionTable.PSVersion.ToString()'], { encoding: 'utf8', windowsHide: true });
if (probe.error || probe.status !== 0) {
  if (process.env.CI) throw new Error(`${shell} is required in CI`);
  throw new Error(`${shell} unavailable`);
}
const psVersion = (probe.stdout || '').trim();

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'ships-snap-3504-'));
const writeFile = (file, data) => { fs.mkdirSync(path.dirname(file), { recursive: true }); fs.writeFileSync(file, data); };
function git(args, cwd = tmp) {
  const r = spawnSync('git', args, { cwd, encoding: 'utf8', windowsHide: true });
  assert.equal(r.status, 0, `git ${args.join(' ')}: ${r.stderr}`);
  return r.stdout.trim();
}
function runPs(env, ...args) {
  const r = spawnSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(JOBS, 'opus_job_head.ps1'), ...args], {
    env, encoding: 'utf8', windowsHide: true, timeout: 60000,
  });
  if (r.error) throw r.error;
  return { status: r.status, out: `${r.stdout || ''}\n${r.stderr || ''}` };
}
function writeShipSet(rootDir, variant) {
  const genShips = path.join(rootDir, 'gen', 'ships');
  const csDir = path.join(rootDir, 'assets', 'ships', 'chorus_CS1BA2');
  const s1Dir = path.join(rootDir, 'assets', 'ships', 'S1');
  const glb1 = variant === 'v1' ? 'chorus-v1-glb-bytes' : 'chorus-v2-published-glb-bytes-longer';
  const scn1 = variant === 'v1' ? 'chorus-v1-scene' : 'chorus-v2-published-scene-bigger';
  const mtime1 = variant === 'v1' ? 1700000100 : 1700000900;
  const s1Glb = 's1-constant-glb';
  const s1Mtime = 1700000050;

  writeFile(path.join(csDir, 'chorus_CS1BA2.glb'), glb1);
  fs.utimesSync(path.join(csDir, 'chorus_CS1BA2.glb'), mtime1, mtime1);
  writeFile(path.join(genShips, 'chorus_CS1BA2.scn'), scn1);

  writeFile(path.join(s1Dir, 'S1.glb'), s1Glb);
  fs.utimesSync(path.join(s1Dir, 'S1.glb'), s1Mtime, s1Mtime);
  writeFile(path.join(genShips, 'S1.scn'), 's1-scene');

  // Tracked/excluded files that must NOT enter the snapshot
  writeFile(path.join(rootDir, 'assets', 'ships', 'manifest.json'), '{"tracked":true}\n');
  writeFile(path.join(rootDir, 'assets', 'ships', 'a4_props.gd'), 'extends Node\n');
  writeFile(path.join(rootDir, 'assets', 'ships', 'test', 'ignore.txt'), 'skip\n');
  writeFile(path.join(rootDir, 'gen', 'v3.txt'), 'v3\n');

  const ships = {
    S1: { v: 9, res: 'res://gen/ships/S1.scn', src: `${s1Mtime}:${Buffer.byteLength(s1Glb)};` },
    chorus_CS1BA2: {
      v: 9,
      res: 'res://gen/ships/chorus_CS1BA2.scn',
      src: JSON.stringify({ 'chorus_CS1BA2.glb': [mtime1, Buffer.byteLength(glb1), sha256(glb1)] }),
    },
  };

  // Also model BAKES3458R2: a ship with no-glb at job start that gets published mid-run.
  if (variant === 'v1') {
    writeFile(path.join(genShips, 'chorus_LATE.scn'), 'late-placeholder-scene');
    ships.chorus_LATE = { v: 9, res: 'res://gen/ships/chorus_LATE.scn', src: '' };
  } else {
    const lateDir = path.join(rootDir, 'assets', 'ships', 'chorus_LATE');
    const lateGlb = 'chorus-late-published-mid-run';
    const lateMtime = 1700000950;
    writeFile(path.join(lateDir, 'chorus_LATE.glb'), lateGlb);
    fs.utimesSync(path.join(lateDir, 'chorus_LATE.glb'), lateMtime, lateMtime);
    writeFile(path.join(genShips, 'chorus_LATE.scn'), 'late-real-scene');
    ships.chorus_LATE = {
      v: 9,
      res: 'res://gen/ships/chorus_LATE.scn',
      src: JSON.stringify({ 'chorus_LATE.glb': [lateMtime, Buffer.byteLength(lateGlb), sha256(lateGlb)] }),
    };
  }
  writeFile(path.join(rootDir, 'gen', 'manifest.json'), JSON.stringify({ ships }, null, 2) + '\n');
  return { glb1, scn1, s1Glb };
}

function copyTree(from, to) {
  for (const e of fs.readdirSync(from, { withFileTypes: true })) {
    const src = path.join(from, e.name);
    const dst = path.join(to, e.name);
    if (e.isDirectory()) { fs.mkdirSync(dst, { recursive: true }); copyTree(src, dst); }
    else {
      fs.mkdirSync(path.dirname(dst), { recursive: true });
      fs.copyFileSync(src, dst);
      const st = fs.statSync(src);
      fs.utimesSync(dst, st.atime, st.mtime);
    }
  }
}

try {
  const vt = path.join(tmp, 'vt');
  const source = path.join(tmp, 'source.git');
  const work = path.join(tmp, 'work');
  const realu = path.join(tmp, 'realu');
  fs.mkdirSync(realu, { recursive: true });

  git(['init', '-q', '-b', 'main', work]);
  writeFile(path.join(work, 'godot', 'project.godot'), 'config_version=5\n');
  writeFile(path.join(work, 'godot', 'assets', 'ships', 'a4_props.gd'), 'extends Node\n');
  writeFile(path.join(work, 'godot', 'assets', 'ships', 'manifest.json'), '{"tracked":"pin"}\n');
  git(['add', '-A'], work);
  git(['-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid', 'commit', '-q', '-m', 'control'], work);
  const pinControl = git(['rev-parse', 'HEAD'], work);
  writeFile(path.join(work, 'godot', 'project.godot'), 'config_version=5\n# head\n');
  git(['-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid', 'commit', '-qam', 'head'], work);
  const pinHead = git(['rev-parse', 'HEAD'], work);
  git(['clone', '-q', '--bare', work, source]);

  const baseEnv = {
    ...process.env,
    PC_RUNNER_TEST: '1',
    PC_TEST_HELPER: '1',
    PC_TEST_HELPER_VT: vt,
    PC_TEST_SOURCE: source,
    PC_TEST_REALU: realu,
    POWERSHELL_TELEMETRY_OPTOUT: '1',
    PC_TEST_SPACE_FREE_MB: String((thresholdGb + 10) * 1024),
  };

  // 2a. Mid-snapshot mismatch fails closed and cleans up staging.
  const liveShips = path.join(vt, 'build', 'godot');
  writeShipSet(liveShips, 'v1');
  const badAttempt = path.join(vt, 'opus3504bad', 'out_20261209_140000_1');
  fs.mkdirSync(badAttempt, { recursive: true });
  writeFile(path.join(liveShips, 'assets', 'ships', 'chorus_CS1BA2', 'chorus_CS1BA2.glb'), 'corrupt-mid-publish');
  let r = runPs(baseEnv, 'shipsnapshot', badAttempt, liveShips);
  assert.notEqual(r.status, 0, 'mid-publish mismatch in live build must fail snapshot');
  assert(!fs.existsSync(path.join(badAttempt, 'ships_snapshot')), 'failed snapshot leaves no ships_snapshot dir');
  assert(!fs.existsSync(path.join(badAttempt, 'ships_snapshot.staging')), 'failed snapshot cleans up staging dir');
  assert(!fs.existsSync(path.join(badAttempt, 'ships_snapshot_hashes.txt')), 'failed snapshot leaves no hash list');

  // 2b. Good snapshot at job start -> side 1 -> publish v2 -> side 2 -> both match snapshot; tamper fails closed.
  fs.rmSync(liveShips, { recursive: true, force: true });
  const v1 = writeShipSet(liveShips, 'v1');
  const attempt = path.join(vt, 'opus3504', 'out_20261209_140100_1');
  fs.mkdirSync(attempt, { recursive: true });

  r = runPs(baseEnv, 'shipsnapshot', attempt, liveShips, 'S1 chorus_CS1BA2');
  assert.equal(r.status, 0, `shipsnapshot failed: ${r.out}`);
  assert.match(r.out, /ships snapshot frozen:/);
  const snapDir = path.join(attempt, 'ships_snapshot');
  const hashFile = path.join(attempt, 'ships_snapshot_hashes.txt');
  const snapIdent = path.join(attempt, 'ships_snapshot_identity.txt');
  assert(fs.existsSync(path.join(snapDir, '.opus-ships-snapshot')), 'snapshot marker created');
  assert(fs.existsSync(hashFile) && fs.existsSync(snapIdent), 'hash list and identity list created');
  assert(!fs.existsSync(path.join(snapDir, 'assets', 'ships', 'manifest.json')), 'tracked assets/ships/manifest.json excluded from snapshot');
  assert(!fs.existsSync(path.join(snapDir, 'assets', 'ships', 'test')), 'assets/ships/test excluded from snapshot');

  // Checkout side 1 (head) and copy ships from snapshot
  r = runPs(baseEnv, 'checkout', attempt, 'head', pinHead);
  assert.equal(r.status, 0, `head checkout failed: ${r.out}`);
  const headRepo = path.join(attempt, 'head');
  copyTree(path.join(snapDir, 'gen'), path.join(headRepo, 'godot', 'gen'));
  copyTree(path.join(snapDir, 'assets', 'ships'), path.join(headRepo, 'godot', 'assets', 'ships'));
  const headIdent = path.join(attempt, 'head_ships_identity.txt');
  r = runPs(baseEnv, 'shipcheck', headRepo, headIdent, 'S1 chorus_CS1BA2');
  assert.equal(r.status, 0, `head shipcheck failed: ${r.out}`);
  r = runPs(baseEnv, 'shipverify', headRepo, hashFile, snapIdent, headIdent);
  assert.equal(r.status, 0, `head shipverify failed: ${r.out}`);

  // Publish a changed chorus_CS1BA2 and a newly installed chorus_LATE into live build\godot between side 1 and side 2!
  writeShipSet(liveShips, 'v2');

  // 2c. Low free disk before creating second checkout fails early without creating control folder!
  const lowDiskEnv = { ...baseEnv, PC_TEST_SPACE_FREE_MB: String(33 * 1024) };
  r = runPs(lowDiskEnv, 'checkout', attempt, 'control', pinControl);
  assert.notEqual(r.status, 0, 'second checkout must fail early when free disk is 33 GiB (below threshold)');
  assert.match(r.out, /not enough free disk space for second checkout control/i);
  assert(!fs.existsSync(path.join(attempt, 'control')), 'failed disk check must not create the second checkout folder');

  // With sufficient disk space, second checkout succeeds and copies from the frozen snapshot (NOT live v2).
  r = runPs(baseEnv, 'checkout', attempt, 'control', pinControl);
  assert.equal(r.status, 0, `control checkout failed: ${r.out}`);
  const controlRepo = path.join(attempt, 'control');
  copyTree(path.join(snapDir, 'gen'), path.join(controlRepo, 'godot', 'gen'));
  copyTree(path.join(snapDir, 'assets', 'ships'), path.join(controlRepo, 'godot', 'assets', 'ships'));
  const controlIdent = path.join(attempt, 'control_ships_identity.txt');
  r = runPs(baseEnv, 'shipcheck', controlRepo, controlIdent, 'S1 chorus_CS1BA2');
  assert.equal(r.status, 0, `control shipcheck failed: ${r.out}`);
  r = runPs(baseEnv, 'shipverify', controlRepo, hashFile, snapIdent, controlIdent);
  assert.equal(r.status, 0, `control shipverify failed: ${r.out}`);
  assert.equal(fs.readFileSync(headIdent, 'utf8'), fs.readFileSync(controlIdent, 'utf8'), 'head and control ship identities match exactly');
  assert.equal(fs.readFileSync(path.join(controlRepo, 'godot', 'assets', 'ships', 'chorus_CS1BA2', 'chorus_CS1BA2.glb'), 'utf8'), v1.glb1,
    'control got frozen v1 glb, not live published v2');
  assert(!fs.existsSync(path.join(controlRepo, 'godot', 'assets', 'ships', 'chorus_LATE', 'chorus_LATE.glb')),
    'control did not pick up mid-run published chorus_LATE glb');

  // 2d. Identity guard stays active: tampering control with live v2 fails shipverify!
  copyTree(path.join(liveShips, 'gen'), path.join(controlRepo, 'godot', 'gen'));
  copyTree(path.join(liveShips, 'assets', 'ships'), path.join(controlRepo, 'godot', 'assets', 'ships'));
  const tamperedIdent = path.join(attempt, 'tampered_ships_identity.txt');
  r = runPs(baseEnv, 'shipcheck', controlRepo, tamperedIdent);
  assert.equal(r.status, 0, 'tampered control is internally self-consistent against v2');
  r = runPs(baseEnv, 'shipverify', controlRepo, hashFile, snapIdent, tamperedIdent);
  assert.notEqual(r.status, 0, 'shipverify must reject checkout whose ships drifted from job snapshot');
  assert.match(r.out, /differs from the job snapshot/i);

  // 2e. dropships honors Board PC pause, then removes snapshot while keeping hash list and identity.
  const pauseFile = path.join(tmp, 'gpu_go.txt');
  writeFile(pauseFile, 'GPU not cleared: paused by the Board for test\n');
  r = runPs({ ...baseEnv, PC_CLEANUP_PAUSE_FILE: pauseFile }, 'dropships', attempt);
  assert.equal(r.status, 0, r.out);
  assert(fs.existsSync(snapDir), 'dropships must keep snapshot while PC pause is active');
  fs.writeFileSync(pauseFile, 'GPU cleared\n');
  r = runPs({ ...baseEnv, PC_CLEANUP_PAUSE_FILE: pauseFile }, 'dropships', attempt);
  assert.equal(r.status, 0, r.out);
  assert(!fs.existsSync(snapDir), 'dropships removed temporary ships_snapshot dir');
  assert(fs.existsSync(hashFile) && fs.existsSync(snapIdent), 'dropships kept ships_snapshot_hashes.txt and ships_snapshot_identity.txt');

  // 2f. Warm slot (OJ_SLOTS=1) uses the attempt's frozen snapshot across a mid-run ship publish!
  fs.rmSync(liveShips, { recursive: true, force: true });
  writeShipSet(liveShips, 'v1');
  const slotAttempt = path.join(vt, 'opus3504slot', 'out_20261209_140200_1');
  fs.mkdirSync(slotAttempt, { recursive: true });
  const slotEnv = { ...baseEnv, OJ_SLOTS: '1', OJ_SLOT_KIND: 'cpu', OJ_SLOT_WAIT_MINUTES: '0' };
  if (windows) slotEnv.PC_TEST_SLOT_OWNER_PID = String(process.pid);
  try {
    r = runPs(slotEnv, 'shipsnapshot', slotAttempt, liveShips, 'S1 chorus_CS1BA2');
    assert.equal(r.status, 0, `slot shipsnapshot failed: ${r.out}`);
    r = runPs(slotEnv, 'slot', slotAttempt, 'head', pinHead);
    assert.equal(r.status, 0, `slot head checkout failed: ${r.out}`);
    const slotRepo = fs.readFileSync(path.join(slotAttempt, 'slot_repo.txt'), 'utf8').trim();
    const slotHeadId = path.join(slotAttempt, 'head_ships_identity.txt');
    assert.equal(runPs(slotEnv, 'shipcheck', slotRepo, slotHeadId, 'S1 chorus_CS1BA2').status, 0);
    assert.equal(runPs(slotEnv, 'shipverify', slotRepo, path.join(slotAttempt, 'ships_snapshot_hashes.txt'),
      path.join(slotAttempt, 'ships_snapshot_identity.txt'), slotHeadId).status, 0);

    // Publish v2 into live build\godot mid-run!
    writeShipSet(liveShips, 'v2');

    r = runPs(slotEnv, 'slot', slotAttempt, 'control', pinControl);
    assert.equal(r.status, 0, `slot control checkout failed: ${r.out}`);
    const slotCtrlId = path.join(slotAttempt, 'control_ships_identity.txt');
    assert.equal(runPs(slotEnv, 'shipcheck', slotRepo, slotCtrlId, 'S1 chorus_CS1BA2').status, 0);
    r = runPs(slotEnv, 'shipverify', slotRepo, path.join(slotAttempt, 'ships_snapshot_hashes.txt'),
      path.join(slotAttempt, 'ships_snapshot_identity.txt'), slotCtrlId);
    assert.equal(r.status, 0, `slot control shipverify failed after live publish: ${r.out}`);
    assert.equal(fs.readFileSync(path.join(slotRepo, 'godot', 'assets', 'ships', 'chorus_CS1BA2', 'chorus_CS1BA2.glb'), 'utf8'), v1.glb1,
      'warm slot control kept frozen v1 ship after live publish');
  } finally {
    if (fs.existsSync(path.join(slotAttempt, 'slot.txt'))) runPs(slotEnv, 'slotrelease', slotAttempt);
  }

  console.log(`PASS ps1 fixtures: snapshot freeze, mid-run publish isolation (fresh + warm slot), identity guard, low-disk early fail, safe dropships (${shell} ${psVersion})`);

  // ---------------------------------------------------------------- 3. Windows end-to-end cmd.exe fixture
  if (windows) {
    const winRoot = path.join(tmp, 'win_e2e');
    const winProfile = path.join(winRoot, 'profile');
    const winVt = path.join(winProfile, 'Downloads', 'voidsworn_test');
    const winAppData = path.join(winProfile, 'AppData', 'Roaming');
    const winLocalApp = path.join(winProfile, 'AppData', 'Local');
    const winRealU = path.join(winAppData, 'Godot', 'app_userdata', 'Voidsworn');
    const winTemp = path.join(winRoot, 't');
    for (const d of [winVt, winAppData, winLocalApp, winRealU, winTemp]) fs.mkdirSync(d, { recursive: true });
    writeFile(path.join(winRealU, 'battle_opts.json'), '{"fixture":true}\n');

    // Stage an isolated tools_live\v1 copy of ONLY this worktree's PC head/wrap scripts (a few KB).
    const tlv = 'v3504test';
    const tlDir = path.join(winVt, 'tools_live', tlv);
    const tlPc = path.join(tlDir, 'pc');
    const pcFiles = [
      'tmo.bat', 'run_timeout.ps1', 'gpu_slots.js', 'job_wrap.bat', 'runner_common.ps1', 'facts.json',
      'gpu_queue.js', 'disk_space.ps1', 'capture_preflight.ps1',
      'jobs/opus_job_head.bat', 'jobs/opus_job_head.ps1', 'jobs/slot_payloads.ps1',
    ];
    for (const rel of pcFiles) {
      const dst = path.join(tlPc, ...rel.split('/'));
      fs.mkdirSync(path.dirname(dst), { recursive: true });
      fs.copyFileSync(path.join(PC, ...rel.split('/')), dst);
    }
    const hashLines = facts.tools.hashed.map(name => {
      const data = fs.readFileSync(path.join(tlPc, ...name.split('\\')));
      return `${sha256(data)}  ${name}`;
    });
    writeFile(path.join(tlDir, 'hashes.txt'), hashLines.join('\r\n') + '\r\n');
    writeFile(path.join(winVt, 'tools_live', 'current.txt'), tlv + '\r\n');

    // Seed live build\godot ships v1
    const winLiveShips = path.join(winVt, 'build', 'godot');
    const winV1 = writeShipSet(winLiveShips, 'v1');

    // Helper script invoked mid-job to simulate publish_ship.bat updating live build\godot between side 1 and side 2!
    const publishHelper = path.join(winRoot, 'publish_v2.js');
    writeFile(publishHelper, `
const fs = require('node:fs'), path = require('node:path'), crypto = require('node:crypto');
const rootDir = process.argv[2];
const sha = d => crypto.createHash('sha256').update(d).digest('hex');
const wf = (p, d) => { fs.mkdirSync(path.dirname(p), { recursive: true }); fs.writeFileSync(p, d); };
const csGlb = 'chorus-v2-published-mid-run-glb';
const csPath = path.join(rootDir, 'assets', 'ships', 'chorus_CS1BA2', 'chorus_CS1BA2.glb');
wf(csPath, csGlb); fs.utimesSync(csPath, 1700000999, 1700000999);
wf(path.join(rootDir, 'gen', 'ships', 'chorus_CS1BA2.scn'), 'chorus-v2-published-scene');
const lateGlb = 'chorus-late-published-mid-run';
const latePath = path.join(rootDir, 'assets', 'ships', 'chorus_LATE', 'chorus_LATE.glb');
wf(latePath, lateGlb); fs.utimesSync(latePath, 1700000998, 1700000998);
wf(path.join(rootDir, 'gen', 'ships', 'chorus_LATE.scn'), 'late-v2-scene');
const s1Path = path.join(rootDir, 'assets', 'ships', 'S1', 'S1.glb');
const s1St = fs.statSync(s1Path);
const man = { ships: {
  S1: { v: 9, res: 'res://gen/ships/S1.scn', src: Math.floor(s1St.mtimeMs / 1000) + ':' + s1St.size + ';' },
  chorus_CS1BA2: { v: 9, res: 'res://gen/ships/chorus_CS1BA2.scn', src: JSON.stringify({ 'chorus_CS1BA2.glb': [1700000999, Buffer.byteLength(csGlb), sha(csGlb)] }) },
  chorus_LATE: { v: 9, res: 'res://gen/ships/chorus_LATE.scn', src: JSON.stringify({ 'chorus_LATE.glb': [1700000998, Buffer.byteLength(lateGlb), sha(lateGlb)] }) },
}};
wf(path.join(rootDir, 'gen', 'manifest.json'), JSON.stringify(man, null, 2) + '\\n');
`);

    // Paired job batch wrapper calling the real opus_job_head.bat end-to-end
    const pairBat = path.join(winRoot, 'paired_fixture.bat');
    writeFile(pairBat, [
      '@echo off',
      'setlocal EnableExtensions DisableDelayedExpansion',
      'set "OJ_SLOTS=0"',
      'set "OJ_COLD_SLOT_REASON=fixture paired checkouts"',
      'set "OJ_SHARED_WORLD=0"',
      'set "OJ_COLD_WORLD_REASON=fixture"',
      'set "OJ_TEMPLATE_DEFAULTS=1"',
      'set "OJ_NO_DROPWAIT=1"',
      'set "OJ_KEEP_CHECKOUTS=1"',
      'set "OJ_NEED_HULLS=S1 chorus_CS1BA2"',
      'set "VT=%USERPROFILE%\\Downloads\\voidsworn_test"',
      'set /p TLV=<"%VT%\\tools_live\\current.txt"',
      'set "HEAD=%VT%\\tools_live\\%TLV%\\pc\\jobs\\opus_job_head.bat"',
      'call "%HEAD%" init "%~1" "3504" "node"',
      'if errorlevel 1 exit /b %ERRORLEVEL%',
      'call "%HEAD%" checkout head "%~2"',
      'if errorlevel 1 goto finish',
      'call "%HEAD%" ships',
      'if errorlevel 1 goto finish',
      'if not "%~4"=="" "%JW_NODE%" "%~4" "%VT%\\build\\godot"',
      'if errorlevel 1 (call "%JW%" fail "mid-run publish helper failed" & goto finish)',
      'call "%HEAD%" checkout control "%~3"',
      'if errorlevel 1 goto finish',
      'call "%HEAD%" ships',
      'if errorlevel 1 goto finish',
      ':finish',
      'call "%HEAD%" tail',
      'exit /b %ERRORLEVEL%',
    ].join('\r\n') + '\r\n');

    const winEnv = {
      ...process.env,
      USERPROFILE: winProfile,
      APPDATA: winAppData,
      LOCALAPPDATA: winLocalApp,
      TEMP: winTemp,
      TMP: winTemp,
      PC_RUNNER_TEST: '1',
      PC_TEST_HELPER: '1',
      PC_TEST_HELPER_VT: winVt,
      PC_TEST_SOURCE: source,
      PC_TEST_REALU: winRealU,
      PC_TEST_SPACE_FREE_MB: String((thresholdGb + 10) * 1024),
      POWERSHELL_TELEMETRY_OPTOUT: '1',
    };

    // 3a. Paired run with mid-run ship publish between head and control -> PASS, both sides match v1!
    const runPair = spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', pairBat, 'opus3504e2e', pinHead, pinControl, publishHelper], {
      env: winEnv, encoding: 'utf8', windowsHide: true, timeout: 120000,
    });
    assert.equal(runPair.status, 0, `Windows paired fixture failed (exit ${runPair.status}):\n${runPair.stdout}\n${runPair.stderr}`);
    const attempts = fs.readdirSync(path.join(winVt, 'opus3504e2e')).filter(n => n.startsWith('out_'));
    assert.equal(attempts.length, 1, 'one attempt folder created');
    const attDir = path.join(winVt, 'opus3504e2e', attempts[0]);
    const doneTxt = fs.readFileSync(path.join(attDir, 'done.txt'), 'utf8').trim();
    assert.equal(doneTxt, 'PASS', `expected PASS, got: ${doneTxt}\n${fs.readFileSync(path.join(attDir, 'status.txt'), 'utf8')}`);
    assert(!fs.existsSync(path.join(attDir, 'ships_snapshot')), 'tail removed temporary ships_snapshot folder');
    assert(fs.existsSync(path.join(attDir, 'ships_snapshot_hashes.txt')), 'ships_snapshot_hashes.txt kept');
    assert(fs.existsSync(path.join(attDir, 'ships_snapshot_identity.txt')), 'ships_snapshot_identity.txt kept');
    assert.equal(fs.readFileSync(path.join(attDir, 'head', 'godot', 'assets', 'ships', 'chorus_CS1BA2', 'chorus_CS1BA2.glb'), 'utf8'), winV1.glb1,
      'head got v1 glb');
    assert.equal(fs.readFileSync(path.join(attDir, 'control', 'godot', 'assets', 'ships', 'chorus_CS1BA2', 'chorus_CS1BA2.glb'), 'utf8'), winV1.glb1,
      'control got v1 glb despite mid-run publish to live build\\godot');
    assert.equal(fs.readFileSync(path.join(attDir, 'head_ships_identity.txt'), 'utf8'),
      fs.readFileSync(path.join(attDir, 'control_ships_identity.txt'), 'utf8'), 'both sides produced identical ship identity');
    assert.equal(fs.readFileSync(path.join(attDir, 'control_ships_identity.txt'), 'utf8'),
      fs.readFileSync(path.join(attDir, 'ships_snapshot_identity.txt'), 'utf8'), 'both sides match snapshot identity');
    // Confirm live build\godot actually moved to v2 during the job!
    assert.equal(fs.readFileSync(path.join(winLiveShips, 'assets', 'ships', 'chorus_CS1BA2', 'chorus_CS1BA2.glb'), 'utf8'),
      'chorus-v2-published-mid-run-glb', 'live build\\godot did receive the v2 ship publish');

    // 3b. Low free disk (33 GiB) before second checkout fails early without creating control!
    const runLowDisk = spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', pairBat, 'opus3504disk', pinHead, pinControl], {
      env: { ...winEnv, PC_TEST_SPACE_FREE_MB: String(33 * 1024) }, encoding: 'utf8', windowsHide: true, timeout: 120000,
    });
    assert.notEqual(runLowDisk.status, 0, 'low-disk paired run must fail');
    const diskAttempts = fs.readdirSync(path.join(winVt, 'opus3504disk')).filter(n => n.startsWith('out_'));
    assert.equal(diskAttempts.length, 1);
    const diskAtt = path.join(winVt, 'opus3504disk', diskAttempts[0]);
    const diskStatus = fs.readFileSync(path.join(diskAtt, 'status.txt'), 'utf8');
    assert.match(diskStatus, /not enough free disk space for second checkout control/i, diskStatus);
    assert(fs.existsSync(path.join(diskAtt, 'head')), 'head checkout existed');
    assert(!fs.existsSync(path.join(diskAtt, 'control')), 'control checkout was never created on low disk');
    assert(!fs.existsSync(path.join(diskAtt, 'ships_snapshot')), 'tail cleaned up ships_snapshot even on failure');

    // 3c. OPUS3055_EXE.bat argument validation for optional second control commit
    const badArg = spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', path.join(JOBS, 'OPUS3055_EXE.bat'), pinHead, 'not-a-sha'], {
      env: winEnv, encoding: 'utf8', windowsHide: true, timeout: 30000,
    });
    assert.equal(badArg.status, 2, 'OPUS3055_EXE.bat must reject an invalid control commit with exit 2');

    console.log('PASS Windows cmd.exe e2e: paired head+control survived mid-run chorus_CS1BA2 + chorus_LATE publish, low-disk second checkout failed early, OPUS3055_EXE validates paired commit');
  }
} finally {
  fs.rmSync(tmp, { recursive: true, force: true });
}
