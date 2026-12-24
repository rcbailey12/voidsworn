'use strict';
// Issue 3055 run 5-7: self-test for exe3055_ships_snapshot.ps1 and OPUS3055_EXE.bat (matched ship snapshot,
// shared hash log, mid-copy publish detection, full non-glb candidate vs control byte verification, external
// snapshot re-hash before verify, paired control export against main without G2_CANDIDATE=, and safe TEMP cleanup).
const assert = require('assert');
const cp = require('child_process');
const crypto = require('crypto');
const fs = require('fs');
const os = require('os');
const path = require('path');

const PS1 = path.join(__dirname, 'exe3055_ships_snapshot.ps1');
const EXE_BAT = path.join(__dirname, 'OPUS3055_EXE.bat');
const G2_BAT = path.join(__dirname, 'g2_export.bat');
const ROOT = path.resolve(__dirname, '..', '..', '..');
const PS = process.platform === 'win32'
  ? path.join(process.env.SystemRoot || 'C:\\Windows', 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe')
  : 'pwsh';

function runPs(args) {
  return cp.spawnSync(PS, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', PS1, ...args], {
    encoding: 'utf8',
    env: { ...process.env, PC_RUNNER_TEST: '1' },
  });
}

function sha256(buf) {
  return crypto.createHash('sha256').update(buf).digest('hex');
}

function recordLine(snapRoot, rel) {
  const buf = fs.readFileSync(path.join(snapRoot, ...rel.split('/')));
  return `${sha256(buf)} ${buf.length} godot/${rel}`;
}

function makeFakeShips(root, glbText) {
  fs.mkdirSync(path.join(root, 'gen', 'ships'), { recursive: true });
  fs.mkdirSync(path.join(root, 'assets', 'ships', 'CS1BA2'), { recursive: true });
  fs.mkdirSync(path.join(root, 'assets', 'ships', 'detail'), { recursive: true });
  fs.mkdirSync(path.join(root, 'assets', 'ships', 'previews'), { recursive: true });
  fs.mkdirSync(path.join(root, 'assets', 'ships', 'test'), { recursive: true });
  const glbPath = path.join(root, 'assets', 'ships', 'CS1BA2', 'CS1BA2.glb');
  const texPath = path.join(root, 'assets', 'ships', 'CS1BA2', 'CS1BA2_base.png');
  const sidecarPath = path.join(root, 'assets', 'ships', 'CS1BA2', 'CS1BA2.glb.import');
  const scnPath = path.join(root, 'gen', 'ships', 'CS1BA2.scn');
  fs.writeFileSync(glbPath, glbText);
  fs.writeFileSync(texPath, 'fake texture bytes ' + glbText);
  fs.writeFileSync(sidecarPath, '[remap]\nsource="CS1BA2.glb"\n');
  fs.writeFileSync(scnPath, 'fake scene bytes ' + glbText);
  // Tracked repo files that opus_job_head.ps1 shiprecord omits must be excluded from snapshots and hashes.
  fs.writeFileSync(path.join(root, 'assets', 'ships', 'detail', 'chorus_grain.png'), 'tracked detail grain');
  fs.writeFileSync(path.join(root, 'assets', 'ships', 'manifest.json'), '{}');
  fs.writeFileSync(path.join(root, 'assets', 'ships', 'README.md'), 'tracked readme');
  fs.writeFileSync(path.join(root, 'assets', 'ships', 'a4_props.gd'), 'extends Object\n');
  fs.writeFileSync(path.join(root, 'assets', 'ships', 'previews', 'CS1BA2.jpg'), 'tracked preview');
  fs.writeFileSync(path.join(root, 'assets', 'ships', 'test', 'check.gd'), 'extends SceneTree\n');
  fs.writeFileSync(path.join(root, 'assets', 'ships', 'CS1BA2', 'CS1BA2.uid'), 'uid://fake\n');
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
  return { glbPath, texPath, sidecarPath, scnPath };
}

const EXPECTED_KEYS = [
  'assets/ships/CS1BA2/CS1BA2.glb',
  'assets/ships/CS1BA2/CS1BA2.glb.import',
  'assets/ships/CS1BA2/CS1BA2_base.png',
  'gen/manifest.json',
  'gen/ships/CS1BA2.scn',
];

const work = fs.mkdtempSync(path.join(os.tmpdir(), 'exe3055_snap_test_'));
try {
  const src = path.join(work, 'source_build_godot');
  const snap = path.join(work, 'snap_run1');
  const hashFile = path.join(work, 'ships_snapshot_hashes.txt');
  makeFakeShips(src, 'old-chorus-glb-bytes-7b5c4dfa');

  // 1. Snapshot freezes source bytes (glb, scene, texture, sidecar, manifest) and excludes tracked repo files
  const r1 = runPs(['-Action', 'snapshot', '-Source', src, '-Destination', snap, '-HashFile', hashFile]);
  assert.strictEqual(r1.status, 0, `snapshot failed: ${r1.stdout}\n${r1.stderr}`);
  assert(r1.stdout.includes('snapshot_sha256='), 'missing snapshot_sha256 summary');
  const hashes1 = fs.readFileSync(hashFile, 'utf8');
  for (const key of EXPECTED_KEYS) {
    assert(hashes1.includes(key), `hash manifest missing ${key}`);
  }
  assert(!hashes1.includes('assets/ships/detail/'), 'tracked assets/ships/detail/ must be excluded from snapshot');
  assert(!hashes1.includes('assets/ships/manifest.json'), 'tracked assets/ships/manifest.json must be excluded');
  assert(!hashes1.includes('assets/ships/previews/'), 'tracked assets/ships/previews/ must be excluded');
  assert(!hashes1.includes('CS1BA2.uid'), 'excluded .uid file must not enter snapshot');

  // 2. Simulate a mid-proof publish changing source_build_godot AFTER snapshot was taken
  makeFakeShips(src, 'new-chorus-glb-bytes-5712cd11-published-later');
  const snapGlb = fs.readFileSync(path.join(snap, 'assets', 'ships', 'CS1BA2', 'CS1BA2.glb'), 'utf8');
  assert.strictEqual(snapGlb, 'old-chorus-glb-bytes-7b5c4dfa', 'snapshot must stay frozen after later publish');

  // 3. Verify two sides whose shiprecord files match EVERY snapshot key (glb, scene, texture, sidecar, manifest)
  const fullRecord = EXPECTED_KEYS.map((rel) => recordLine(snap, rel));
  const sideA = path.join(work, 'new_ships_copied.txt');
  const sideB = path.join(work, 'old_ships_copied.txt');
  fs.writeFileSync(sideA, fullRecord.join('\n') + '\n');
  fs.writeFileSync(sideB, fullRecord.join('\n') + '\n');
  const rVerify = runPs(['-Action', 'verify', '-Destination', snap, '-HashFile', hashFile, '-SideA', sideA, '-SideB', sideB]);
  assert.strictEqual(rVerify.status, 0, `verify failed: ${rVerify.stdout}\n${rVerify.stderr}`);
  assert(rVerify.stdout.includes(`${EXPECTED_KEYS.length} shared files`), 'verify must report full shared file count');
  assert(rVerify.stdout.includes('1 shared glb files'), 'verify must report shared glb count');

  // 4. Verify rejects a drifted glb on one side (as happened between R9 candidate and main control)
  const badBuf = Buffer.from('drifted-glb-bytes');
  const badGlbSideB = path.join(work, 'old_bad_glb_ships_copied.txt');
  fs.writeFileSync(badGlbSideB, [
    `${sha256(badBuf)} ${badBuf.length} godot/assets/ships/CS1BA2/CS1BA2.glb`,
    ...EXPECTED_KEYS.filter((k) => k !== 'assets/ships/CS1BA2/CS1BA2.glb').map((rel) => recordLine(snap, rel)),
  ].join('\n') + '\n');
  const rBadGlb = runPs(['-Action', 'verify', '-HashFile', hashFile, '-SideA', sideA, '-SideB', badGlbSideB]);
  assert.notStrictEqual(rBadGlb.status, 0, 'drifted glb side must fail verify');

  // 5. Full non-glb verification (Opus blocker 2 / Artoo finding): omitting a scene, texture or sidecar must fail
  const omitSceneSideB = path.join(work, 'old_omit_scene.txt');
  fs.writeFileSync(
    omitSceneSideB,
    EXPECTED_KEYS.filter((k) => k !== 'gen/ships/CS1BA2.scn').map((rel) => recordLine(snap, rel)).join('\n') + '\n'
  );
  const rOmitScene = runPs(['-Action', 'verify', '-HashFile', hashFile, '-SideA', sideA, '-SideB', omitSceneSideB]);
  assert.notStrictEqual(rOmitScene.status, 0, 'omitting a gen scene on one side must fail verify');
  assert(rOmitScene.stdout.includes('gen/ships/CS1BA2.scn'), `missing scene name in output: ${rOmitScene.stdout}`);

  const omitTexSideA = path.join(work, 'new_omit_tex.txt');
  fs.writeFileSync(
    omitTexSideA,
    EXPECTED_KEYS.filter((k) => k !== 'assets/ships/CS1BA2/CS1BA2_base.png').map((rel) => recordLine(snap, rel)).join('\n') + '\n'
  );
  const rOmitTex = runPs(['-Action', 'verify', '-HashFile', hashFile, '-SideA', omitTexSideA, '-SideB', sideB]);
  assert.notStrictEqual(rOmitTex.status, 0, 'omitting a texture on one side must fail verify');
  assert(rOmitTex.stdout.includes('assets/ships/CS1BA2/CS1BA2_base.png'), `missing texture name in output: ${rOmitTex.stdout}`);

  const omitSidecarBoth = path.join(work, 'both_omit_sidecar.txt');
  fs.writeFileSync(
    omitSidecarBoth,
    EXPECTED_KEYS.filter((k) => k !== 'assets/ships/CS1BA2/CS1BA2.glb.import').map((rel) => recordLine(snap, rel)).join('\n') + '\n'
  );
  const rOmitSidecar = runPs(['-Action', 'verify', '-HashFile', hashFile, '-SideA', omitSidecarBoth, '-SideB', omitSidecarBoth]);
  assert.notStrictEqual(rOmitSidecar.status, 0, 'omitting a sidecar on both sides must fail verify');
  assert(rOmitSidecar.stdout.includes('assets/ships/CS1BA2/CS1BA2.glb.import'), `missing sidecar name in output: ${rOmitSidecar.stdout}`);

  // 6. Provided external snapshot path (-Action hash, -Action check, re-hash on verify, and OPUS3055_EXE.bat)
  const extSnap = path.join(work, 'external_snap');
  makeFakeShips(extSnap, 'external-snap-bytes-aaaa1111');
  const extHashFile = path.join(work, 'provided_hashes.txt');
  const rHash = runPs(['-Action', 'hash', '-Destination', extSnap, '-HashFile', extHashFile]);
  assert.strictEqual(rHash.status, 0, `hash failed: ${rHash.stdout}\n${rHash.stderr}`);
  const rCheckOk = runPs(['-Action', 'check', '-Destination', extSnap, '-HashFile', extHashFile]);
  assert.strictEqual(rCheckOk.status, 0, `check failed on unchanged external snapshot: ${rCheckOk.stdout}\n${rCheckOk.stderr}`);

  const extRecord = EXPECTED_KEYS.map((rel) => recordLine(extSnap, rel)).join('\n') + '\n';
  const extSideA = path.join(work, 'ext_side_a.txt');
  const extSideB = path.join(work, 'ext_side_b.txt');
  fs.writeFileSync(extSideA, extRecord);
  fs.writeFileSync(extSideB, extRecord);

  // Mutate an asset inside the external snapshot folder after initial hash: both check and verify -Destination must fail
  fs.writeFileSync(path.join(extSnap, 'assets', 'ships', 'CS1BA2', 'CS1BA2_base.png'), 'tampered texture bytes');
  const rCheckDrift = runPs(['-Action', 'check', '-Destination', extSnap, '-HashFile', extHashFile]);
  assert.notStrictEqual(rCheckDrift.status, 0, 'check must fail when external snapshot changed mid-run');
  const rVerifyDrift = runPs(['-Action', 'verify', '-Destination', extSnap, '-HashFile', extHashFile, '-SideA', extSideA, '-SideB', extSideB]);
  assert.notStrictEqual(rVerifyDrift.status, 0, 'verify -Destination must fail when external snapshot changed mid-run');

  const hashFile2 = path.join(work, 'snap_hashes_2.txt');
  const rHash2 = runPs(['-Action', 'hash', '-Destination', snap, '-HashFile', hashFile2]);
  assert.strictEqual(rHash2.status, 0, `hash failed: ${rHash2.stdout}\n${rHash2.stderr}`);
  const sha1 = (hashes1.match(/^# snapshot_sha256=([0-9a-f]{64})/m) || [])[1];
  const sha2 = (fs.readFileSync(hashFile2, 'utf8').match(/^# snapshot_sha256=([0-9a-f]{64})/m) || [])[1];
  assert(sha1 && sha1 === sha2, `hash action sha mismatch: ${sha1} vs ${sha2}`);

  // 7. Static + live Windows batch checks on OPUS3055_EXE.bat and g2_export.bat
  const batText = fs.readFileSync(EXE_BAT, 'utf8').replace(/\r\n/g, '\n');
  const g2Text = fs.readFileSync(G2_BAT, 'utf8').replace(/\r\n/g, '\n');
  assert(g2Text.includes('if not defined G2_EXPORT_TO goto g2_to_done'),
    'g2_export.bat must keep the G2_EXPORT_TO named-destination branch for old callers');
  assert(g2Text.includes('if exist "%G2_EXPORT_TO%"'),
    'g2_export.bat must refuse an already-existing G2_EXPORT_TO folder');
  assert(g2Text.includes('move "%CANDIDATE_EXPORT%" "%G2_EXPORT_TO%"'),
    'g2_export.bat must move the checked candidate to G2_EXPORT_TO without promoting');
  assert(g2Text.includes('echo G2_CANDIDATE=%G2_EXPORT_TO%'),
    'g2_export.bat must print G2_CANDIDATE=%G2_EXPORT_TO% on the named-destination path');
  assert(g2Text.includes('if "%G2_NO_PROMOTE%"=="1" goto keep_candidate') && g2Text.includes('echo G2_CANDIDATE=%CANDIDATE_EXPORT%'),
    'g2_export.bat must keep the G2_NO_PROMOTE=1 branch and print G2_CANDIDATE=%CANDIDATE_EXPORT%');
  assert(g2Text.indexOf('if not defined G2_EXPORT_TO goto g2_to_done') < g2Text.indexOf(':promote'),
    'g2_export.bat must handle G2_EXPORT_TO before :promote');

  const prepMatch = batText.match(/^:prepare_ships_snapshot[\s\S]*?(?=\nrem ---- one side:)/m);
  assert(prepMatch, 'OPUS3055_EXE.bat missing :prepare_ships_snapshot block');
  assert(batText.includes('set "OJ_FREEZE_SHIPS="'),
    'OPUS3055_EXE.bat must clear OJ_FREEZE_SHIPS so paired runs never double-snapshot with PR 3511 opus_job_head');
  assert(batText.includes('set "SNAP_HASHES=%OJ_OUT%\\exe3055_ships_snapshot_hashes.txt"'),
    'OPUS3055_EXE.bat must keep its hash receipt distinct from opus_job_head ships_snapshot_hashes.txt');
  assert(prepMatch[0].includes('-Destination "%OPUS3055_SHIPS_SNAPSHOT%"'),
    'OPUS3055_EXE.bat :prepare_ships_snapshot must pass %OPUS3055_SHIPS_SNAPSHOT% directly (DisableDelayedExpansion)');
  assert(batText.includes('-Action verify -Destination "%SNAP_DIR%"'),
    'OPUS3055_EXE.bat must pass -Destination "%SNAP_DIR%" to verify so external snapshots are re-hashed');
  assert(batText.includes('-Action check -Destination "%OPUS3055_SHIPS_SNAPSHOT%"'),
    'OPUS3055_EXE.bat must re-hash external OPUS3055_SHIPS_SNAPSHOT even on candidate-only runs');
  assert(batText.includes('if defined NEW_REPO if exist "%NEW_REPO%\\tools\\pc\\jobs\\g2_export.bat" set "EX_BAT=%NEW_REPO%\\tools\\pc\\jobs\\g2_export.bat"'),
    'OPUS3055_EXE.bat must prefer the candidate g2_export.bat so a main control side exports cleanly');

  const exportMatch = batText.match(/^set "G2_EXPORT_TO="\nset "G2_NO_PROMOTE=1"[\s\S]*?(?=\nset "VS_LOAD_CLOCK_QUICK_SEED=)/m);
  assert(exportMatch, 'OPUS3055_EXE.bat missing :side g2_export block');

  if (process.platform === 'win32') {
    const hashFile3 = path.join(work, 'bat_provided_hashes.txt');
    const stLog = path.join(work, 'bat_status.txt');
    const harness = path.join(work, 'prep_harness.bat');
    fs.writeFileSync(harness, [
      '@echo off',
      'setlocal EnableExtensions DisableDelayedExpansion',
      `set "SNAP_PS=${PS1}"`,
      `set "SNAP_HASHES=${hashFile3}"`,
      `set "OJ_ST=${stLog}"`,
      'set "SNAP_OWNED=0"',
      'set "SNAP_DIR="',
      'set "JW=echo"',
      'call :prepare_ships_snapshot',
      'exit /b %ERRORLEVEL%',
      '',
      prepMatch[0],
      '',
    ].join('\r\n'));
    const rBat = cp.spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', harness], {
      encoding: 'utf8',
      env: { ...process.env, PC_RUNNER_TEST: '1', OPUS3055_SHIPS_SNAPSHOT: snap },
    });
    assert.strictEqual(rBat.status, 0, `bat :prepare_ships_snapshot failed (${rBat.status}): ${rBat.stdout}\n${rBat.stderr}`);
    const sha3 = (fs.readFileSync(hashFile3, 'utf8').match(/^# snapshot_sha256=([0-9a-f]{64})/m) || [])[1];
    assert.strictEqual(sha3, sha1, `bat :prepare_ships_snapshot sha mismatch: ${sha3} vs ${sha1}`);

    // 7a. Paired control export: old checkout's g2_export.bat has NO G2_CANDIDATE= line (main);
    // candidate's g2_export.bat must run against "%OJ_REPO%\godot" and resolve X.
    const fakeVt = path.join(work, 'fake_vt');
    const fakeBuild = path.join(fakeVt, 'build');
    const newRepo = path.join(work, 'repo_new');
    const oldRepo = path.join(work, 'repo_old_main');
    const candPaired = path.join(fakeBuild, 'export-candidate-paired');
    const candLogOnly = path.join(fakeBuild, 'export-candidate with spaces');
    const outPaired = path.join(work, 'out_paired');
    const outFallback = path.join(work, 'out_fallback');
    const outMissing = path.join(work, 'out_missing');
    const seenArgFile = path.join(work, 'candidate_g2_arg.txt');
    for (const d of [
      fakeBuild,
      path.join(newRepo, 'tools', 'pc', 'jobs'),
      path.join(newRepo, 'godot'),
      path.join(oldRepo, 'tools', 'pc', 'jobs'),
      path.join(oldRepo, 'godot'),
      candPaired,
      candLogOnly,
      outPaired,
      outFallback,
      outMissing,
    ]) {
      fs.mkdirSync(d, { recursive: true });
    }
    fs.writeFileSync(path.join(candPaired, 'Voidsworn.exe'), 'fake-exe-paired');
    fs.writeFileSync(path.join(candLogOnly, 'Voidsworn.exe'), 'fake-exe-log-only');

    // Candidate g2_export.bat prints G2_CANDIDATE=, refuses an uncleared G2_EXPORT_TO, and records the project path.
    fs.writeFileSync(path.join(newRepo, 'tools', 'pc', 'jobs', 'g2_export.bat'), [
      '@echo off',
      'if defined G2_EXPORT_TO exit /b 91',
      `>"${seenArgFile}" echo %~1`,
      `>>"%G2_LOG%" echo OK: candidate checked and kept in ${candPaired}; the live export was not replaced `,
      `echo G2_CANDIDATE=${candPaired}`,
      'exit /b 0',
    ].join('\r\n') + '\r\n');

    // Main control g2_export.bat prints NO G2_CANDIDATE= line (only writes the log line, just like main).
    fs.writeFileSync(path.join(oldRepo, 'tools', 'pc', 'jobs', 'g2_export.bat'), [
      '@echo off',
      'if "%FAKE_NO_LOG%"=="1" exit /b 0',
      `>"%G2_LOG%" echo export started`,
      `>>"%G2_LOG%" echo OK: candidate checked and kept in ${candLogOnly}; the live export was not replaced `,
      'exit /b 0',
    ].join('\r\n') + '\r\n');

    const makeExportHarness = (filePath, opts) => {
      const resultFile = path.join(opts.outDir, 'resolved_x.txt');
      fs.writeFileSync(filePath, [
        '@echo off',
        'setlocal EnableExtensions DisableDelayedExpansion',
        `set "VT=${fakeVt}"`,
        `set "SIDE_NAME=${opts.sideName}"`,
        `set "SIDE_TAG=${opts.sideTag}"`,
        `set "OJ_REPO=${opts.ojRepo}"`,
        `set "NEW_REPO=${opts.newRepo || ''}"`,
        `set "O=${opts.outDir}"`,
        'set "JW=echo"',
        'call :run_export',
        'set "RC=%ERRORLEVEL%"',
        `if "%RC%"=="0" >"${resultFile}" echo %X%`,
        'exit /b %RC%',
        '',
        ':run_export',
        exportMatch[0],
        'exit /b 0',
        '',
      ].join('\r\n'));
      return resultFile;
    };

    const pairedResult = makeExportHarness(path.join(work, 'export_paired.bat'), {
      sideName: 'old',
      sideTag: 'control',
      ojRepo: oldRepo,
      newRepo,
      outDir: outPaired,
    });
    const rPaired = cp.spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', path.join(work, 'export_paired.bat')], {
      encoding: 'utf8',
      env: { ...process.env, PC_RUNNER_TEST: '1', G2_EXPORT_TO: path.join(work, 'stale_inherited_export_to') },
    });
    assert.strictEqual(rPaired.status, 0, `paired control export failed (${rPaired.status}): ${rPaired.stdout}\n${rPaired.stderr}`);
    assert.strictEqual(fs.readFileSync(pairedResult, 'utf8').trim(), candPaired, 'paired control must resolve candidate path');
    assert.strictEqual(fs.readFileSync(seenArgFile, 'utf8').trim(), path.join(oldRepo, 'godot'),
      'candidate g2_export.bat must receive control checkout godot path');

    // 7b. Fallback when a control g2_export.bat without G2_CANDIDATE= runs directly (NEW_REPO unset):
    // must recover the candidate path from g2_export_log.txt even with spaces in the path.
    const fallbackResult = makeExportHarness(path.join(work, 'export_fallback.bat'), {
      sideName: 'old',
      sideTag: 'control',
      ojRepo: oldRepo,
      newRepo: '',
      outDir: outFallback,
    });
    const rFallback = cp.spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', path.join(work, 'export_fallback.bat')], {
      encoding: 'utf8',
      env: { ...process.env, PC_RUNNER_TEST: '1' },
    });
    assert.strictEqual(rFallback.status, 0, `log-fallback control export failed (${rFallback.status}): ${rFallback.stdout}\n${rFallback.stderr}`);
    assert.strictEqual(fs.readFileSync(fallbackResult, 'utf8').trim(), candLogOnly,
      'fallback must recover candidate path from g2_export_log.txt when no G2_CANDIDATE= line is printed');

    // 7c. Fail closed when neither G2_CANDIDATE= nor the log line is present.
    makeExportHarness(path.join(work, 'export_missing.bat'), {
      sideName: 'old',
      sideTag: 'control',
      ojRepo: oldRepo,
      newRepo: '',
      outDir: outMissing,
    });
    const rMissing = cp.spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', path.join(work, 'export_missing.bat')], {
      encoding: 'utf8',
      env: { ...process.env, PC_RUNNER_TEST: '1', FAKE_NO_LOG: '1' },
    });
    assert.notStrictEqual(rMissing.status, 0, 'missing both G2_CANDIDATE= and log line must fail closed');
  }

  // 8. Cleanup removes only marked snapshot under TEMP and refuses unmarked folders
  const unmarked = path.join(work, 'not_a_snapshot');
  fs.mkdirSync(unmarked, { recursive: true });
  const rRefuse = runPs(['-Action', 'cleanup', '-Destination', unmarked]);
  assert.notStrictEqual(rRefuse.status, 0, 'cleanup must refuse unmarked folder');
  assert(fs.existsSync(unmarked), 'unmarked folder must stay untouched');

  const rClean = runPs(['-Action', 'cleanup', '-Destination', snap]);
  assert.strictEqual(rClean.status, 0, `cleanup failed: ${rClean.stdout}\n${rClean.stderr}`);
  assert(!fs.existsSync(snap), 'marked snapshot folder should be removed');

  // 9. Issue 4440: detail passes only when an export project holds every tracked assets/ships/detail/*.png byte for byte.
  const detail = (to, ...more) => {
    const r = runPs(['-Action', 'detail', '-Destination', to, ...more]);
    assert.ifError(r.error);
    return { status: r.status, out: r.stdout + r.stderr };
  };
  const trackedMaps = path.join(ROOT, 'godot', 'assets', 'ships', 'detail');
  const project = path.join(work, 'export project', 'godot');
  const copiedMaps = path.join(project, 'assets', 'ships', 'detail');
  const copyMaps = () => fs.cpSync(trackedMaps, copiedMaps, { recursive: true });
  copyMaps();
  const maps = fs.readdirSync(trackedMaps, { recursive: true }).filter((f) => f.endsWith('.png'));
  assert(maps.includes('chorus_grain.png') && maps.includes('voidsworn_n.png'), 'the tracked maps are where the game reads them');
  const rSync = detail(project);
  assert.strictEqual(rSync.status, 0, `matching maps must pass: ${rSync.out}`);
  assert(rSync.out.includes(`in sync: ${maps.length} png`), `every map must be counted: ${rSync.out}`);

  // Same size, one byte changed: only a content hash can see it.
  const staleMap = path.join(copiedMaps, 'corsair_grain.png');
  const mapBytes = fs.readFileSync(staleMap);
  mapBytes[mapBytes.length >> 1] ^= 1;
  fs.writeFileSync(staleMap, mapBytes);
  const rStale = detail(project);
  assert.notStrictEqual(rStale.status, 0, 'a stale map must fail');
  assert(/corsair_grain\.png stale/.test(rStale.out), `the stale map must be named: ${rStale.out}`);
  assert(!/chorus_grain\.png/.test(rStale.out), 'a matching map must not be named');

  // Restored, then lost.
  copyMaps();
  assert.strictEqual(detail(project).status, 0, 'the restored map must pass');
  fs.rmSync(path.join(copiedMaps, 'ithar_n.png'));
  const rLost = detail(project);
  assert(rLost.status !== 0 && /ithar_n\.png missing/.test(rLost.out), `a missing map must fail by name: ${rLost.out}`);

  // Nothing to compare is a failure, never a pass.
  const noMaps = path.join(work, 'no_maps');
  fs.mkdirSync(noMaps);
  assert.notStrictEqual(detail(project, '-RepoDetail', noMaps).status, 0, 'an empty repo folder must fail');
  assert.notStrictEqual(detail(path.join(ROOT, 'godot')).status, 0, 'the checkout must not be compared with itself');
  assert.notStrictEqual(detail(path.join(work, 'nowhere')).status, 0, 'a project without the folder must fail');

  console.log('PASS: exe3055_ships_snapshot_selftest (9 cases)');
} finally {
  fs.rmSync(work, { recursive: true, force: true });
}
