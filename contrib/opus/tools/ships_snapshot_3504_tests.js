'use strict';
// Issue 3504: freeze one installed ship asset set lazily per paired PC job, verify each side against the snapshot hash
// list and identity, check free disk before creating a second checkout, and prove a mid-run ship publish neither stops
// nor skews the pair. Runs PowerShell fixtures on Windows PowerShell 5.1 and Linux pwsh CI, plus an end-to-end Windows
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
const bakesBat = read('tools/pc/jobs/OPUS3096_BAKES.bat');
const tplBat = read('tools/pc/jobs/opus_job_template.bat');
const relayPs = read('tools/pc/relay_push.ps1');
const pcDoc = read('docs/playbooks/pc.md');
const facts = JSON.parse(read('tools/pc/facts.json'));
const thresholdGb = facts.disk.floorGb + facts.gpu.warmSlotGiB;

const initBlock = headBat.slice(headBat.indexOf(':oj_init'), headBat.indexOf(':oj_ensure_snapshot'));
assert(!initBlock.includes('shipsnapshot'), 'opus_job_head.bat does not snapshot ships eagerly at init (single-side jobs pay zero cost)');
assert(headBat.includes('if "%OJ_SLOTS%"=="1" if "%OJ_FREEZE_SHIPS%"=="1" goto oj_checkout_slot_snap') &&
  headBat.includes('if "%OJ_FREEZE_SHIPS%"=="1" goto oj_ships_freeze'),
  'opus_job_head.bat takes the ships snapshot lazily only when OJ_FREEZE_SHIPS=1');
assert(headBat.includes('shipsnapshot "%OJ_OUT%" "%LB_SHIPS%" "%OJ_NEED_HULLS%"'), 'opus_job_head.bat snapshots installed ships via :oj_ensure_snapshot');
assert(headBat.includes('set "OJ_SHIPS_SNAPSHOT=%OJ_OUT%\\ships_snapshot"'), 'opus_job_head.bat records the job snapshot path');
assert(headBat.includes('shipverify "%OJ_REPO%" "%OJ_OUT%\\ships_snapshot_hashes.txt" "%OJ_OUT%\\ships_snapshot_identity.txt" "%OJ_SIDE%_ships_identity.txt"'),
  'opus_job_head.bat verifies frozen sides against the snapshot hash list and identity');
assert(headBat.includes('dropships "%OJ_OUT%"'), 'opus_job_head.bat drops the temporary snapshot copy in tail');
const tailBlock = headBat.slice(headBat.indexOf(':oj_tail'));
assert(tailBlock.indexOf('dropships "%OJ_OUT%"') >= 0 && tailBlock.indexOf('dropships "%OJ_OUT%"') < tailBlock.indexOf('relay_push.ps1'),
  'opus_job_head.bat removes the temporary snapshot folder before relay_push.ps1 runs');

for (const verb of ['disk_guard', 'disk_release', 'checkpin', 'provenance', 'slotquarantinetrim',
  'attemptimport', 'diskcheck', 'shipsnapshot', 'shipverify', 'dropships']) {
  assert(headPs.includes(`'${verb}'`), `opus_job_head.ps1 ValidateSet preserves/includes '${verb}'`);
}
assert(headPs.includes('function Assert-CheckoutDiskSpace'), 'opus_job_head.ps1 checks free disk before second checkout');
assert(headPs.includes('function Write-ExclusiveLines') && headPs.includes('[IO.FileMode]::CreateNew'),
  'opus_job_head.ps1 writes snapshot receipt files via exclusive CreateNew helper');
assert(headPs.includes('function New-ShipsSnapshot'), 'opus_job_head.ps1 creates the job-owned ship snapshot');
assert(!headPs.includes('IsSidecar'), 'opus_job_head.ps1 hashes frozen .import sidecars instead of skipping them');
assert((headPs.match(/\$driveRoot\.StartsWith\('\\\\'\)/g) || []).length >= 2,
  'opus_job_head.ps1 guards UNC path roots before IO.DriveInfo in Assert-CheckoutDiskSpace and New-ShipsSnapshot');
assert(headPs.includes('foreach ($p in $snapDir, $snapStage, $identStage, $hashFile, $identFile, $sourceFile)'),
  'New-ShipsSnapshot guards all snapshot and receipt output paths including ships_snapshot_source.txt upfront');
assert(headPs.includes('function Test-ShipsAgainstSnapshot'), 'opus_job_head.ps1 verifies each side against the snapshot list');
assert(headPs.includes('function Remove-ShipsSnapshot'), 'opus_job_head.ps1 removes the snapshot safely');
assert(headPs.includes("Join-Path $attempt 'ships_snapshot'") && headPs.includes('.opus-ships-snapshot'),
  'warm slot reset reads the frozen attempt snapshot when present');
assert(headPs.includes('-SnapshotHashes $snapHashes'), 'Save-SlotBeforeRelay classifies slot work against snapshot hashes');
assert(headPs.slice(headPs.indexOf("  'slot' {"), headPs.indexOf("  'slotcompare' {")).includes('Assert-CheckoutDiskSpace'),
  'warm slot second checkout checks free disk space too');
assert(relayPs.includes('function Test-ShipsSnapshotDir') && relayPs.includes("'ships_snapshot'") && relayPs.includes("'ships_snapshot.staging'"),
  'relay_push.ps1 skips kept or interrupted ships_snapshot folders');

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

// OPUS3055_EXE.bat preserves #3506 single-snapshot ownership (exe3055_ships_snapshot.ps1) while adding early paired diskcheck.
assert(exeBat.includes('set "PIN_OLD=%~2"'), 'OPUS3055_EXE.bat accepts an optional second control commit');
assert(exeBat.includes('set "OJ_FREEZE_SHIPS="'), 'OPUS3055_EXE.bat clears OJ_FREEZE_SHIPS so it never double-snapshots with exe3055_ships_snapshot.ps1');
assert(exeBat.includes('diskcheck "%OJ_OUT%" old'), 'OPUS3055_EXE.bat checks free disk early for a paired run');
assert(exeBat.toLowerCase().includes('roughly doubling') || exeBat.toLowerCase().includes('roughly doubles'),
  'OPUS3055_EXE.bat notes paired control roughly doubles job duration');
assert(bakesBat.includes('set "OJ_FREEZE_SHIPS=1"'), 'OPUS3096_BAKES.bat opts into OJ_FREEZE_SHIPS=1');
assert(tplBat.includes('if defined PIN_OLD set "OJ_FREEZE_SHIPS=1"'), 'opus_job_template.bat opts paired jobs into OJ_FREEZE_SHIPS=1');

for (const needle of ['OJ_FREEZE_SHIPS', 'OJ_KEEP_SHIPS_SNAPSHOT', 'ships_snapshot_hashes.txt',
  'ships_snapshot_identity.txt', 'shipverify', 'OPUS3055_EXE.bat', 'roughly doubles']) {
  assert(pcDoc.includes(needle), `docs/playbooks/pc.md documents ${needle}`);
}

console.log('PASS static: opus_job_head freezes lazily under OJ_FREEZE_SHIPS=1, verifies frozen sides, checks fresh+warm second-checkout disk, relay skips ships_snapshot, pc.md updated');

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
  const s1Import = variant === 'v1'
    ? '[remap]\nimporter="scene"\n\n[params]\ngenerate_lods=true\n'
    : '[remap]\nimporter="scene"\n\n[params]\ngenerate_lods=false\n';

  writeFile(path.join(csDir, 'chorus_CS1BA2.glb'), glb1);
  fs.utimesSync(path.join(csDir, 'chorus_CS1BA2.glb'), mtime1, mtime1);
  writeFile(path.join(genShips, 'chorus_CS1BA2.scn'), scn1);

  writeFile(path.join(s1Dir, 'S1.glb'), s1Glb);
  fs.utimesSync(path.join(s1Dir, 'S1.glb'), s1Mtime, s1Mtime);
  writeFile(path.join(s1Dir, 'S1.glb.import'), s1Import);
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
  return { glb1, scn1, s1Glb, s1Import };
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
    PC_PREPARED_TOOLS_VERSION: '',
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
  assert.match(r.out, /ship mismatch: chorus_CS1BA2/, 'shipsnapshot must emit named mismatch diagnostic before throwing');
  assert(!fs.existsSync(path.join(badAttempt, 'ships_snapshot')), 'failed snapshot leaves no ships_snapshot dir');
  assert(!fs.existsSync(path.join(badAttempt, 'ships_snapshot.staging')), 'failed snapshot cleans up staging dir');
  assert(!fs.existsSync(path.join(badAttempt, 'ships_snapshot_hashes.txt')), 'failed snapshot leaves no hash list');

  // 2a-bis. Regression for Artoo PR #3511 (opus_job_head_tests.js:473): Invoke-ShipCheck MUST emit per-hull diagnostics!
  const diagRepo = path.join(tmp, 'diag_sc');
  const diagGlb = path.join(diagRepo, 'godot', 'assets', 'ships', 'S1', 'S1.glb');
  writeFile(diagGlb, 'twelve bytes');
  fs.utimesSync(diagGlb, 1700000000, 1700000000);
  writeFile(path.join(diagRepo, 'godot', 'gen', 'ships', 'S1.scn'), 'scene');
  writeFile(path.join(diagRepo, 'godot', 'gen', 'manifest.json'), JSON.stringify({
    ships: { S1: { v: 9, res: 'res://gen/ships/S1.scn', src: '1700000000:12;' }, GONE: { res: 'res://gen/ships/GONE.scn' } },
  }));
  const diagIdent = path.join(tmp, 'diag_ident.txt');
  r = runPs(baseEnv, 'shipcheck', diagRepo, diagIdent, 'S1 GONE');
  assert.notEqual(r.status, 0, 'shipcheck must fail when a needed hull has no matching ship');
  assert.match(r.out, /GONE is needed by this job/, `shipcheck lost named diagnostic: ${r.out}`);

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
  assert(fs.readFileSync(hashFile, 'utf8').includes('assets/ships/S1/S1.glb.import'),
    'ships_snapshot_hashes.txt includes frozen .glb.import sidecar');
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

  // 2c. Explicit diskcheck and low free disk before creating second checkout fail early without creating control folder!
  const lowDiskEnv = { ...baseEnv, PC_TEST_SPACE_FREE_MB: String(33 * 1024) };
  r = runPs(lowDiskEnv, 'diskcheck', attempt, 'control');
  assert.notEqual(r.status, 0, 'explicit diskcheck must fail at 33 GiB');
  assert.match(r.out, /not enough free disk space for second checkout control/i);
  r = runPs(baseEnv, 'diskcheck', attempt, 'control');
  assert.equal(r.status, 0, `explicit diskcheck should pass above threshold: ${r.out}`);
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
  assert.equal(fs.readFileSync(path.join(controlRepo, 'godot', 'assets', 'ships', 'S1', 'S1.glb.import'), 'utf8'), v1.s1Import,
    'control got frozen v1 S1.glb.import, not live published v2');
  assert(!fs.existsSync(path.join(controlRepo, 'godot', 'assets', 'ships', 'chorus_LATE', 'chorus_LATE.glb')),
    'control did not pick up mid-run published chorus_LATE glb');

  // 2d. Tampering with snapshot files (extra untracked file, altered bytes, or live v2 drift) fails shipverify loudly!
  const strayFile = path.join(controlRepo, 'godot', 'gen', 'stray_extra.scn');
  writeFile(strayFile, 'unexpected-extra');
  r = runPs(baseEnv, 'shipverify', controlRepo, hashFile, snapIdent, controlIdent);
  assert.notEqual(r.status, 0, 'shipverify must reject extra untracked ship file not in snapshot');
  assert.match(r.out, /unexpected untracked ship file not in snapshot: gen\/stray_extra\.scn/i);
  fs.unlinkSync(strayFile);

  const origV3 = fs.readFileSync(path.join(controlRepo, 'godot', 'gen', 'v3.txt'), 'utf8');
  writeFile(path.join(controlRepo, 'godot', 'gen', 'v3.txt'), 'v9\n');
  r = runPs(baseEnv, 'shipverify', controlRepo, hashFile, snapIdent, controlIdent);
  assert.notEqual(r.status, 0, 'shipverify must reject byte-tampered snapshot file even when hull identity matches');
  assert.match(r.out, /sha256 differs: gen\/v3\.txt/i);
  writeFile(path.join(controlRepo, 'godot', 'gen', 'v3.txt'), origV3);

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

    // 2g. Paired warm-slot second checkout also fails early on low disk without resetting the slot!
    r = runPs({ ...slotEnv, PC_TEST_SPACE_FREE_MB: String(33 * 1024) }, 'slot', slotAttempt, 'control', pinControl);
    assert.notEqual(r.status, 0, 'warm-slot second checkout must fail early when free disk is 33 GiB');
    assert.match(r.out, /not enough free disk space for second checkout control/i);
    assert.equal(git(['rev-parse', 'HEAD'], slotRepo), pinHead, 'low-disk warm-slot refusal left slot at head pin');

    r = runPs(slotEnv, 'slot', slotAttempt, 'control', pinControl);
    assert.equal(r.status, 0, `slot control checkout failed: ${r.out}`);
    const slotCtrlId = path.join(slotAttempt, 'control_ships_identity.txt');
    assert.equal(runPs(slotEnv, 'shipcheck', slotRepo, slotCtrlId, 'S1 chorus_CS1BA2').status, 0);
    r = runPs(slotEnv, 'shipverify', slotRepo, path.join(slotAttempt, 'ships_snapshot_hashes.txt'),
      path.join(slotAttempt, 'ships_snapshot_identity.txt'), slotCtrlId);
    assert.equal(r.status, 0, `slot control shipverify failed after live publish: ${r.out}`);
    assert.equal(fs.readFileSync(path.join(slotRepo, 'godot', 'assets', 'ships', 'chorus_CS1BA2', 'chorus_CS1BA2.glb'), 'utf8'), v1.glb1,
      'warm slot control kept frozen v1 ship after live publish');
    assert.equal(fs.readFileSync(path.join(slotRepo, 'godot', 'assets', 'ships', 'S1', 'S1.glb.import'), 'utf8'), v1.s1Import,
      'warm slot control kept frozen v1 S1.glb.import after live publish');

    // 2h. Save-SlotBeforeRelay classifies frozen snapshot files against ships_snapshot_hashes.txt even after live publish!
    // Remove write_ledger.json to prove snapshot hashes alone (not only the ledger) prevent v1 files becoming leftovers.
    fs.mkdirSync(path.join(slotAttempt, 'out_control'), { recursive: true });
    writeFile(path.join(slotAttempt, 'done.txt'), 'PASS\r\n');
    const ledgerFile = path.join(path.dirname(slotRepo), 'write_ledger.json');
    if (fs.existsSync(ledgerFile)) fs.unlinkSync(ledgerFile);
    r = runPs(slotEnv, 'slotrelease', slotAttempt, 'relay');
    assert.equal(r.status, 0, `slotrelease relay failed: ${r.out}`);
    const slotLeftoversNote = fs.readFileSync(path.join(slotAttempt, 'out_control', 'slot_leftovers', 'leftovers.txt'), 'utf8');
    assert.match(slotLeftoversNote, /slot had no work to save before relay/, `frozen snapshot files must not look like leftovers: ${slotLeftoversNote}`);
  } finally {
    if (fs.existsSync(path.join(slotAttempt, 'slot.txt'))) runPs(slotEnv, 'slotrelease', slotAttempt);
  }

  // 2i. relay_push.ps1 skips kept ships_snapshot and ships_snapshot.staging so they can never be pushed to a relay branch.
  const relaySource = path.join(tmp, 'relay2.git');
  git(['init', '-q', '--bare', relaySource]);
  const relayAttempt = path.join(vt, 'opus3504relay', 'out_20261209_140300_1');
  writeFile(path.join(relayAttempt, 'status.txt'), 'done PASS\n');
  writeFile(path.join(relayAttempt, 'done.txt'), 'PASS\r\n');
  writeFile(path.join(relayAttempt, 'ships_snapshot_hashes.txt'), 'abc 1 gen/manifest.json\n');
  writeFile(path.join(relayAttempt, 'out_head', 'shot.png'), 'png-bytes');
  writeFile(path.join(relayAttempt, 'ships_snapshot', '.opus-ships-snapshot'), 'attempt fixture\n');
  writeFile(path.join(relayAttempt, 'ships_snapshot', 'gen', 'manifest.json'), '{"ships":{}}\n');
  writeFile(path.join(relayAttempt, 'ships_snapshot', 'assets', 'ships', 'S1', 'S1.glb'), 'never-relay-glb');
  writeFile(path.join(relayAttempt, 'ships_snapshot.staging', 'gen', 'manifest.json'), '{"staging":true}\n');
  const relayRun = spawnSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(PC, 'relay_push.ps1'),
    'opus3504relay', relayAttempt, 'results'], {
    env: { ...baseEnv, PC_TEST_RELAY2_SOURCE: relaySource }, encoding: 'utf8', windowsHide: true, timeout: 60000,
  });
  assert.equal(relayRun.status, 0, `relay_push failed: ${relayRun.stdout}\n${relayRun.stderr}`);
  const relayedTree = git(['--git-dir', relaySource, 'ls-tree', '-r', '--name-only', 'refs/heads/pc-out-opus3504relay']).split('\n').sort();
  assert.deepEqual(relayedTree, [
    'out_20261209_140300_1/done.txt',
    'out_20261209_140300_1/out_head/shot.png',
    'out_20261209_140300_1/relay_manifest/cleanup-v1.json',
    'out_20261209_140300_1/ships_snapshot_hashes.txt',
    'out_20261209_140300_1/status.txt',
  ], `relay must skip ships_snapshot and ships_snapshot.staging: ${relayedTree.join(', ')}`);

  console.log(`PASS ps1 fixtures: snapshot freeze, mid-run publish isolation (fresh + warm slot), warm-slot low-disk & pre-relay classification, relay skip, identity guard, shipcheck diagnostics, safe dropships (${shell} ${psVersion})`);

  // 2j. Round 2 regression (Astra blocker 1): modifying S1.glb.import (generate_lods=true -> false) in the frozen
  // snapshot between side 1 and side 2 must be caught by shipverify (both fresh and warm-slot) and fail non-zero.
  fs.rmSync(liveShips, { recursive: true, force: true });
  writeShipSet(liveShips, 'v1');
  const impAttempt = path.join(vt, 'opus3504imp', 'out_20261209_140400_1');
  fs.mkdirSync(impAttempt, { recursive: true });
  r = runPs(baseEnv, 'shipsnapshot', impAttempt, liveShips, 'S1 chorus_CS1BA2');
  assert.equal(r.status, 0, `import regression shipsnapshot failed: ${r.out}`);
  const impSnapDir = path.join(impAttempt, 'ships_snapshot');
  const impHashFile = path.join(impAttempt, 'ships_snapshot_hashes.txt');
  const impSnapIdent = path.join(impAttempt, 'ships_snapshot_identity.txt');
  assert(fs.readFileSync(impHashFile, 'utf8').includes('assets/ships/S1/S1.glb.import'),
    'frozen snapshot hash list must record assets/ships/S1/S1.glb.import');

  // Side 1 fresh copy passes shipcheck and shipverify.
  assert.equal(runPs(baseEnv, 'checkout', impAttempt, 'head', pinHead).status, 0);
  const impHeadRepo = path.join(impAttempt, 'head');
  copyTree(path.join(impSnapDir, 'gen'), path.join(impHeadRepo, 'godot', 'gen'));
  copyTree(path.join(impSnapDir, 'assets', 'ships'), path.join(impHeadRepo, 'godot', 'assets', 'ships'));
  const impHeadIdent = path.join(impAttempt, 'head_ships_identity.txt');
  assert.equal(runPs(baseEnv, 'shipcheck', impHeadRepo, impHeadIdent, 'S1 chorus_CS1BA2').status, 0);
  assert.equal(runPs(baseEnv, 'shipverify', impHeadRepo, impHashFile, impSnapIdent, impHeadIdent).status, 0);

  // Unexpected untracked .import sidecar added to side 1 must also fail shipverify.
  const extraImp = path.join(impHeadRepo, 'godot', 'assets', 'ships', 'chorus_CS1BA2', 'chorus_CS1BA2.glb.import');
  writeFile(extraImp, '[params]\ngenerate_lods=false\n');
  r = runPs(baseEnv, 'shipverify', impHeadRepo, impHashFile, impSnapIdent, impHeadIdent);
  assert.notEqual(r.status, 0, 'shipverify must reject unexpected untracked .import sidecar not in snapshot');
  assert.match(r.out, /unexpected untracked ship file not in snapshot: assets\/ships\/chorus_CS1BA2\/chorus_CS1BA2\.glb\.import/i);
  fs.unlinkSync(extraImp);

  // Modify S1.glb.import in the frozen snapshot between side 1 and side 2 (generate_lods=true -> false).
  const snapS1Imp = path.join(impSnapDir, 'assets', 'ships', 'S1', 'S1.glb.import');
  const origS1Imp = fs.readFileSync(snapS1Imp, 'utf8');
  assert(origS1Imp.includes('generate_lods=true'), 'fixture S1.glb.import starts with generate_lods=true');
  writeFile(snapS1Imp, origS1Imp.replace('generate_lods=true', 'generate_lods=false'));

  // Side 2 fresh copy receives modified S1.glb.import: shipcheck alone passes, shipverify MUST fail non-zero!
  assert.equal(runPs(baseEnv, 'checkout', impAttempt, 'control', pinControl).status, 0);
  const impCtrlRepo = path.join(impAttempt, 'control');
  copyTree(path.join(impSnapDir, 'gen'), path.join(impCtrlRepo, 'godot', 'gen'));
  copyTree(path.join(impSnapDir, 'assets', 'ships'), path.join(impCtrlRepo, 'godot', 'assets', 'ships'));
  const impCtrlIdent = path.join(impAttempt, 'control_ships_identity.txt');
  assert.equal(runPs(baseEnv, 'shipcheck', impCtrlRepo, impCtrlIdent, 'S1 chorus_CS1BA2').status, 0,
    'shipcheck passes because S1.glb stamp did not change');
  r = runPs(baseEnv, 'shipverify', impCtrlRepo, impHashFile, impSnapIdent, impCtrlIdent);
  assert.notEqual(r.status, 0, 'shipverify must fail non-zero when S1.glb.import changed between side 1 and side 2');
  assert.match(r.out, /assets\/ships\/S1\/S1\.glb\.import/i, `shipverify must name S1.glb.import: ${r.out}`);

  // Warm-slot parity: stale local S1.glb.import is restored to frozen snapshot bytes, and snapshot tamper fails shipverify!
  fs.rmSync(liveShips, { recursive: true, force: true });
  const slotImpV1 = writeShipSet(liveShips, 'v1');
  const slotImpAttempt = path.join(vt, 'opus3504slotimp', 'out_20261209_140430_1');
  fs.mkdirSync(slotImpAttempt, { recursive: true });
  try {
    assert.equal(runPs(slotEnv, 'shipsnapshot', slotImpAttempt, liveShips, 'S1 chorus_CS1BA2').status, 0);
    assert.equal(runPs(slotEnv, 'slot', slotImpAttempt, 'head', pinHead).status, 0);
    const slotImpRepo = fs.readFileSync(path.join(slotImpAttempt, 'slot_repo.txt'), 'utf8').trim();
    const slotImpHeadId = path.join(slotImpAttempt, 'head_ships_identity.txt');
    assert.equal(runPs(slotEnv, 'shipcheck', slotImpRepo, slotImpHeadId, 'S1 chorus_CS1BA2').status, 0);
    assert.equal(runPs(slotEnv, 'shipverify', slotImpRepo, path.join(slotImpAttempt, 'ships_snapshot_hashes.txt'),
      path.join(slotImpAttempt, 'ships_snapshot_identity.txt'), slotImpHeadId).status, 0);

    // Mutate S1.glb.import inside the frozen snapshot between warm-slot side 1 and side 2.
    const slotSnapImp = path.join(slotImpAttempt, 'ships_snapshot', 'assets', 'ships', 'S1', 'S1.glb.import');
    writeFile(slotSnapImp, slotImpV1.s1Import.replace('generate_lods=true', 'generate_lods=false'));
    assert.equal(runPs(slotEnv, 'slot', slotImpAttempt, 'control', pinControl).status, 0);
    const slotImpCtrlId = path.join(slotImpAttempt, 'control_ships_identity.txt');
    assert.equal(runPs(slotEnv, 'shipcheck', slotImpRepo, slotImpCtrlId, 'S1 chorus_CS1BA2').status, 0);
    r = runPs(slotEnv, 'shipverify', slotImpRepo, path.join(slotImpAttempt, 'ships_snapshot_hashes.txt'),
      path.join(slotImpAttempt, 'ships_snapshot_identity.txt'), slotImpCtrlId);
    assert.notEqual(r.status, 0, 'warm-slot shipverify must fail when snapshot S1.glb.import changed between sides');
    assert.match(r.out, /assets\/ships\/S1\/S1\.glb\.import/i);
  } finally {
    if (fs.existsSync(path.join(slotImpAttempt, 'slot.txt'))) runPs(slotEnv, 'slotrelease', slotImpAttempt);
  }

  // 2k. Round 2 regression (Astra blocker 2): pre-existing ships_snapshot_source.txt and hard link to outside TEMP sentinel.
  // (a1) Pre-existing ships_snapshot_source.txt causes freeze refusal and survives intact.
  fs.rmSync(liveShips, { recursive: true, force: true });
  writeShipSet(liveShips, 'v1');
  const preSrcAttempt = path.join(vt, 'opus3504presrc', 'out_20261209_140500_1');
  fs.mkdirSync(preSrcAttempt, { recursive: true });
  const preSrcPath = path.join(preSrcAttempt, 'ships_snapshot_source.txt');
  const preSrcSentinel = 'pre-existing-source-must-survive\n';
  writeFile(preSrcPath, preSrcSentinel);
  r = runPs(baseEnv, 'shipsnapshot', preSrcAttempt, liveShips, 'S1 chorus_CS1BA2');
  assert.notEqual(r.status, 0, 'pre-existing ships_snapshot_source.txt must cause freeze refusal');
  assert.match(r.out, /ships snapshot already exists/i);
  assert(fs.existsSync(preSrcPath), 'pre-existing ships_snapshot_source.txt must not be deleted');
  assert.equal(fs.readFileSync(preSrcPath, 'utf8'), preSrcSentinel, 'pre-existing ships_snapshot_source.txt bytes must remain intact');
  assert(!fs.existsSync(path.join(preSrcAttempt, 'ships_snapshot')), 'refused freeze must not create ships_snapshot');
  assert(!fs.existsSync(path.join(preSrcAttempt, 'ships_snapshot.staging')), 'refused freeze must not leave ships_snapshot.staging');
  assert(!fs.existsSync(path.join(preSrcAttempt, 'ships_snapshot_hashes.txt')), 'refused freeze must not leave ships_snapshot_hashes.txt');
  assert(!fs.existsSync(path.join(preSrcAttempt, 'ships_snapshot_identity.txt')), 'refused freeze must not leave ships_snapshot_identity.txt');

  // (a2) Even with a corrupt live build that would fail freeze, a pre-existing ships_snapshot_source.txt survives intact.
  writeFile(path.join(liveShips, 'assets', 'ships', 'chorus_CS1BA2', 'chorus_CS1BA2.glb'), 'corrupt-for-failed-freeze');
  const failPreAttempt = path.join(vt, 'opus3504failpre', 'out_20261209_140510_1');
  fs.mkdirSync(failPreAttempt, { recursive: true });
  const failPreSrc = path.join(failPreAttempt, 'ships_snapshot_source.txt');
  writeFile(failPreSrc, 'survive-failed-freeze\n');
  r = runPs(baseEnv, 'shipsnapshot', failPreAttempt, liveShips);
  assert.notEqual(r.status, 0, 'failed freeze with pre-existing ships_snapshot_source.txt must fail');
  assert(fs.existsSync(failPreSrc), 'failed freeze must never delete pre-existing ships_snapshot_source.txt');
  assert.equal(fs.readFileSync(failPreSrc, 'utf8'), 'survive-failed-freeze\n', 'pre-existing file content must stay intact');

  // (b) Hard link at ships_snapshot_source.txt (and hashes/identity) pointing to an outside TEMP sentinel is refused
  // and leaves the outside sentinel completely untouched.
  fs.rmSync(liveShips, { recursive: true, force: true });
  writeShipSet(liveShips, 'v1');
  const outsideSentinel = path.join(tmp, 'outside_sentinel_3504.txt');
  const outsideSentinelText = 'outside-temp-sentinel-untouched\n';
  writeFile(outsideSentinel, outsideSentinelText);
  for (const receiptName of ['ships_snapshot_source.txt', 'ships_snapshot_hashes.txt', 'ships_snapshot_identity.txt']) {
    const hlAttempt = path.join(vt, 'opus3504hl', `out_20261209_140600_${receiptName.replace(/[^a-z]/g, '')}`);
    fs.mkdirSync(hlAttempt, { recursive: true });
    const hlPath = path.join(hlAttempt, receiptName);
    fs.linkSync(outsideSentinel, hlPath);
    r = runPs(baseEnv, 'shipsnapshot', hlAttempt, liveShips, 'S1 chorus_CS1BA2');
    assert.notEqual(r.status, 0, `hard link at ${receiptName} must be refused`);
    assert.match(r.out, /ships snapshot already exists/i);
    assert.equal(fs.readFileSync(outsideSentinel, 'utf8'), outsideSentinelText,
      `outside TEMP sentinel must remain untouched when hard-linked at ${receiptName}`);
    assert(fs.existsSync(hlPath), `hard link at ${receiptName} must not be deleted by refused freeze`);
    assert(!fs.existsSync(path.join(hlAttempt, 'ships_snapshot')), `no snapshot dir created when ${receiptName} is hard-linked`);
  }

  // 2l. Round 2 polish (gemini-code-assist note): UNC path root skips DriveInfo check with a clear message.
  if (windows) {
    const uncVt = '\\\\127.0.0.1\\share\\vt';
    const uncAttempt = `${uncVt}\\opus3504unc\\out_20261209_140700_1`;
    r = runPs({ ...baseEnv, PC_TEST_HELPER_VT: uncVt }, 'diskcheck', uncAttempt, 'control');
    assert.equal(r.status, 0, `UNC diskcheck should skip DriveInfo cleanly instead of throwing: ${r.out}`);
    assert.match(r.out, /disk check skipped for UNC path root \\\\127\.0\.0\.1\\share/i, r.out);
  }

  console.log(`PASS Round 2 regressions: .glb.import sidecar hashing/verify (fresh + warm slot), pre-existing/hard-linked ships_snapshot_source.txt refusal & sentinel preservation, UNC DriveInfo guard (${shell} ${psVersion})`);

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

    // Paired job batch wrapper calling the real opus_job_head.bat end-to-end with OJ_FREEZE_SHIPS=1
    const pairBat = path.join(winRoot, 'paired_fixture.bat');
    writeFile(pairBat, [
      '@echo off',
      'setlocal EnableExtensions DisableDelayedExpansion',
      'set "OJ_SLOTS=0"',
      'set "OJ_COLD_SLOT_REASON=fixture paired checkouts"',
      'set "OJ_SHARED_WORLD=0"',
      'set "OJ_COLD_WORLD_REASON=fixture"',
      'set "OJ_TEMPLATE_DEFAULTS=1"',
      'set "OJ_FREEZE_SHIPS=1"',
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
      PC_PREPARED_TOOLS_VERSION: '',
      PC_GPU_QUEUE_TOKEN: '',
      PC_GPU_QUEUE_JOB: '',
      PC_GPU_QUEUE_MODE: '',
      OJ_FREEZE_SHIPS: '',
      OJ_SLOTS: '',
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

    // 3d. Single-side job (OJ_FREEZE_SHIPS unset) pays zero snapshot cost: no ships_snapshot created, and a job that never calls ships survives even a corrupt live build\godot at init!
    const singleBat = path.join(winRoot, 'single_fixture.bat');
    writeFile(singleBat, [
      '@echo off',
      'setlocal EnableExtensions DisableDelayedExpansion',
      'set "OJ_SLOTS=0"',
      'set "OJ_COLD_SLOT_REASON=fixture single checkout"',
      'set "OJ_SHARED_WORLD=0"',
      'set "OJ_COLD_WORLD_REASON=fixture"',
      'set "OJ_TEMPLATE_DEFAULTS=1"',
      'set "OJ_NO_DROPWAIT=1"',
      'set "OJ_KEEP_CHECKOUTS=1"',
      'set "VT=%USERPROFILE%\\Downloads\\voidsworn_test"',
      'set /p TLV=<"%VT%\\tools_live\\current.txt"',
      'set "HEAD=%VT%\\tools_live\\%TLV%\\pc\\jobs\\opus_job_head.bat"',
      'call "%HEAD%" init "%~1" "3504" "node"',
      'if errorlevel 1 exit /b %ERRORLEVEL%',
      'call "%HEAD%" checkout head "%~2"',
      'if errorlevel 1 goto finish',
      'if not "%~3"=="noships" call "%HEAD%" ships',
      'if errorlevel 1 goto finish',
      ':finish',
      'call "%HEAD%" tail',
      'exit /b %ERRORLEVEL%',
    ].join('\r\n') + '\r\n');

    fs.rmSync(winLiveShips, { recursive: true, force: true });
    writeShipSet(winLiveShips, 'v1');
    const runSingle = spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', singleBat, 'opus3504single', pinHead], {
      env: winEnv, encoding: 'utf8', windowsHide: true, timeout: 120000,
    });
    assert.equal(runSingle.status, 0, `single-side fixture failed (exit ${runSingle.status}):\n${runSingle.stdout}\n${runSingle.stderr}`);
    const singleAtt = path.join(winVt, 'opus3504single', fs.readdirSync(path.join(winVt, 'opus3504single')).find(n => n.startsWith('out_')));
    assert.equal(fs.readFileSync(path.join(singleAtt, 'done.txt'), 'utf8').trim(), 'PASS');
    assert(!fs.existsSync(path.join(singleAtt, 'ships_snapshot')), 'single-side job creates no ships_snapshot dir');
    assert(!fs.existsSync(path.join(singleAtt, 'ships_snapshot_hashes.txt')), 'single-side job creates no ships_snapshot_hashes.txt');
    assert(!fs.existsSync(path.join(singleAtt, 'ships_snapshot_identity.txt')), 'single-side job creates no ships_snapshot_identity.txt');

    // A single-side job that never calls ships succeeds even if live build\godot has a mismatched ship at init.
    writeFile(path.join(winLiveShips, 'assets', 'ships', 'chorus_CS1BA2', 'chorus_CS1BA2.glb'), 'corrupt-never-read');
    const runNoShips = spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', singleBat, 'opus3504noships', pinHead, 'noships'], {
      env: winEnv, encoding: 'utf8', windowsHide: true, timeout: 120000,
    });
    assert.equal(runNoShips.status, 0, `no-ships job must not fail at init on live fleet mismatch:\n${runNoShips.stdout}\n${runNoShips.stderr}`);

    // 3e. Paired warm-slot job (OJ_SLOTS=1 + OJ_FREEZE_SHIPS=1): lazy snapshot runs before first slot reset, survives mid-run publish!
    fs.rmSync(winLiveShips, { recursive: true, force: true });
    const winSlotV1 = writeShipSet(winLiveShips, 'v1');
    const pairSlotBat = path.join(winRoot, 'paired_slot_fixture.bat');
    writeFile(pairSlotBat, [
      '@echo off',
      'setlocal EnableExtensions DisableDelayedExpansion',
      'set "OJ_SLOTS=1"',
      'set "OJ_SLOT_KIND=cpu"',
      'set "OJ_SLOT_WAIT_MINUTES=0"',
      'set "OJ_LEAN_SLOT=0"',
      'set "OJ_PRIVATE_SLOT_REASON=fixture"',
      'set "OJ_SHARED_WORLD=0"',
      'set "OJ_COLD_WORLD_REASON=fixture"',
      'set "OJ_TEMPLATE_DEFAULTS=1"',
      'set "OJ_FREEZE_SHIPS=1"',
      'set "OJ_NO_DROPWAIT=1"',
      'set "OJ_NEED_HULLS=S1 chorus_CS1BA2"',
      'set "VT=%USERPROFILE%\\Downloads\\voidsworn_test"',
      'set /p TLV=<"%VT%\\tools_live\\current.txt"',
      'set "HEAD=%VT%\\tools_live\\%TLV%\\pc\\jobs\\opus_job_head.bat"',
      'call "%HEAD%" init "%~1" "3504" "node"',
      'if errorlevel 1 exit /b %ERRORLEVEL%',
      'if exist "%OJ_OUT%\\ships_snapshot" (call "%JW%" fail "snapshot must not exist at init before first slot checkout" & goto finish)',
      'call "%HEAD%" checkout head "%~2"',
      'if errorlevel 1 goto finish',
      'call "%HEAD%" ships',
      'if errorlevel 1 goto finish',
      '"%JW_NODE%" "%~4" "%VT%\\build\\godot"',
      'if errorlevel 1 (call "%JW%" fail "mid-run publish helper failed" & goto finish)',
      'call "%HEAD%" checkout control "%~3"',
      'if errorlevel 1 goto finish',
      'call "%HEAD%" ships',
      'if errorlevel 1 goto finish',
      ':finish',
      'call "%HEAD%" tail',
      'exit /b %ERRORLEVEL%',
    ].join('\r\n') + '\r\n');
    const runSlotPair = spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', pairSlotBat, 'opus3504slote2e', pinHead, pinControl, publishHelper], {
      env: winEnv, encoding: 'utf8', windowsHide: true, timeout: 120000,
    });
    assert.equal(runSlotPair.status, 0, `Windows paired warm-slot fixture failed (exit ${runSlotPair.status}):\n${runSlotPair.stdout}\n${runSlotPair.stderr}`);
    const slotAtt = path.join(winVt, 'opus3504slote2e', fs.readdirSync(path.join(winVt, 'opus3504slote2e')).find(n => n.startsWith('out_')));
    assert.equal(fs.readFileSync(path.join(slotAtt, 'done.txt'), 'utf8').trim(), 'PASS', fs.readFileSync(path.join(slotAtt, 'status.txt'), 'utf8'));
    assert(!fs.existsSync(path.join(slotAtt, 'ships_snapshot')), 'warm-slot tail removed temporary ships_snapshot dir');
    assert(fs.existsSync(path.join(slotAtt, 'ships_snapshot_hashes.txt')), 'warm-slot tail kept ships_snapshot_hashes.txt');
    assert.equal(fs.readFileSync(path.join(slotAtt, 'head_ships_identity.txt'), 'utf8'),
      fs.readFileSync(path.join(slotAtt, 'control_ships_identity.txt'), 'utf8'), 'warm-slot paired identities match');
    const slotRepoPath = fs.readFileSync(path.join(slotAtt, 'slot_repo.txt'), 'utf8').trim();
    assert.equal(fs.readFileSync(path.join(slotRepoPath, 'godot', 'assets', 'ships', 'chorus_CS1BA2', 'chorus_CS1BA2.glb'), 'utf8'),
      winSlotV1.glb1, 'warm-slot control stayed on frozen v1 ship after mid-run publish');

    console.log('PASS Windows cmd.exe e2e: paired fresh+warm-slot survived mid-run publish, single-side paid zero snapshot cost, low-disk failed early, OPUS3055_EXE validates paired commit');
  }
} finally {
  fs.rmSync(tmp, { recursive: true, force: true });
}
