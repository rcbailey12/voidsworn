'use strict';
// Issue 3503 (Artoo on PR 3204): OPUS3139_DEATH.bat and check_meridian_registry.js must require an external
// bake receipt, require all 3 channels for every requested layer, match SHA-256 hashes against the receipt
// (while untouched layers keep their current registry hashes), and match any requested `variants` count.
// Auto-discovered by run_all_checks.js (every *_tests.js here runs as a row).
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const ROOT = path.resolve(__dirname, '../../..');
const CHECKER = path.join(ROOT, 'tools', 'pc', 'jobs', 'check_meridian_registry.js');
const DEATH_BAT = path.join(ROOT, 'tools', 'pc', 'jobs', 'OPUS3139_DEATH.bat');

const LAYERS = ['flash', 'arc', 'pop', 'sparks', 'smoke'];
const CHANNELS = ['color', 'flow', 'thickness'];
const GOOD_IMPORT = [
  '[remap]',
  'importer="texture"',
  '[params]',
  'compress/mode=0',
  'mipmaps/generate=false',
  'process/fix_alpha_border=false',
  'process/premult_alpha=false',
  '',
].join('\n');

const sha256Buf = buf => crypto.createHash('sha256').update(buf).digest('hex');

function writeFile(filePath, content) {
  fs.mkdirSync(path.dirname(filePath), { recursive: true });
  fs.writeFileSync(filePath, content);
}

function makeFixture(baseDir, opts = {}) {
  const repoDir = path.join(baseDir, 'repo');
  const pilotDir = path.join(repoDir, 'godot', 'fx', 'atlases', 'layer_pilots');
  const maps = {};
  const hashes = {};
  const arcVariants = Object.prototype.hasOwnProperty.call(opts, 'arcVariants') ? opts.arcVariants : 4;

  for (const layer of LAYERS) {
    const kind = `lw_${layer}_meridian_death`;
    const files = {};
    hashes[layer] = {};
    for (const ch of CHANNELS) {
      const name = `${kind}_${ch}.png`;
      const payload = Buffer.from(`fixture:${layer}:${ch}:${opts.salt || 'r8'}`);
      const pngPath = path.join(pilotDir, kind, name);
      writeFile(pngPath, payload);
      writeFile(pngPath + '.import', GOOD_IMPORT);
      const digest = sha256Buf(payload);
      files[ch] = { name, sha256: digest };
      hashes[layer][ch] = { name, sha256: digest, bytes: payload.length };
    }
    const row = {
      kind,
      pixels: 1536,
      origin_uv: [0.5, 0.5],
      life: 0.3,
      flow: layer === 'smoke',
      files,
    };
    if (layer === 'arc' && arcVariants !== undefined) {
      row.variants = arcVariants;
    }
    maps[layer] = row;
  }

  const regPath = path.join(pilotDir, 'registry.json');
  const registry = {
    events: {
      meridian_death: {
        faction: 'hegemony',
        death_style: 'arc',
        hull: 'H10_23',
        mode: 'optix-full',
        maps,
      },
    },
  };
  writeFile(regPath, JSON.stringify(registry, null, 2) + '\n');
  return { repoDir, pilotDir, regPath, registry, hashes };
}

function makeReceipt(hashes, layers, opts = {}) {
  const maps = {};
  for (const layer of layers) {
    const kind = `lw_${layer}_meridian_death`;
    const files = {};
    for (const ch of CHANNELS) {
      files[ch] = { ...hashes[layer][ch] };
    }
    const row = { kind, pixels: 1536, files };
    if (layer === 'arc' && Object.prototype.hasOwnProperty.call(opts, 'arcVariants')) {
      if (opts.arcVariants !== undefined) row.variants = opts.arcVariants;
    } else if (layer === 'arc') {
      row.variants = 4;
    }
    maps[layer] = row;
  }
  const receipt = {
    faction: 'hegemony',
    death_style: 'arc',
    hull: 'H10_23',
    mode: opts.mode || 'optix-full',
    maps,
  };
  if (layers.length < LAYERS.length && opts.omitPartialLayers !== true) {
    receipt.partial_layers = [...layers];
  }
  return receipt;
}

function runChecker(args) {
  return spawnSync(process.execPath, [CHECKER, ...args], {
    encoding: 'utf8',
    windowsHide: true,
  });
}

let passed = 0;
function pass(msg) {
  passed++;
  console.log('PASS ' + msg);
}

const tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'meridian gate 3503 '));
try {
  // 1. Pass: partial arc-only receipt (run 8 shape: arc variants=4, other 4 layers keep registry hashes)
  {
    const caseDir = path.join(tmpRoot, 'pass_partial');
    const fx = makeFixture(caseDir, { arcVariants: 4 });
    const receiptPath = path.join(caseDir, 'pack', 'meridian_event.json');
    writeFile(receiptPath, JSON.stringify(makeReceipt(fx.hashes, ['arc'], { arcVariants: 4 }), null, 2));
    const r = runChecker([fx.repoDir, '--receipt', receiptPath]);
    assert.equal(r.status, 0, 'partial arc receipt should pass: ' + r.stderr + r.stdout);
    assert.match(r.stdout, /^PASS: meridian_death registry gate\b.*receipt 3 files for \[arc\]/m);
    pass('checker pass: arc-only receipt (variants=4) matches disk and untouched layers keep registry hashes');
  }

  // 2. Pass: full 5-layer receipt
  {
    const caseDir = path.join(tmpRoot, 'pass_full');
    const fx = makeFixture(caseDir, { arcVariants: 4 });
    const receiptPath = path.join(caseDir, 'pack', 'meridian_event.json');
    writeFile(receiptPath, JSON.stringify(makeReceipt(fx.hashes, LAYERS, { arcVariants: 4 }), null, 2));
    const r = runChecker([fx.repoDir, `--receipt=${receiptPath}`]);
    assert.equal(r.status, 0, 'full 5-layer receipt should pass: ' + r.stderr + r.stdout);
    assert.match(r.stdout, /15 files verified, receipt 15 files/);
    pass('checker pass: full 5-layer receipt passes with all 15 files verified');
  }

  // 3. No receipt (missing --receipt, missing --receipt arg, nonexistent file, empty maps)
  {
    const caseDir = path.join(tmpRoot, 'no_receipt');
    const fx = makeFixture(caseDir, { arcVariants: 4 });

    const rMissing = runChecker([fx.repoDir]);
    assert.notEqual(rMissing.status, 0, 'omitting --receipt must fail');
    assert.match(rMissing.stderr, /missing required external bake receipt/i);

    const rEmptyFlag = runChecker([fx.repoDir, '--receipt']);
    assert.notEqual(rEmptyFlag.status, 0, 'dangling --receipt must fail');
    assert.match(rEmptyFlag.stderr, /--receipt requires a path/i);

    const rNotFound = runChecker([fx.repoDir, '--receipt', path.join(caseDir, 'does_not_exist.json')]);
    assert.notEqual(rNotFound.status, 0, 'nonexistent receipt file must fail');
    assert.match(rNotFound.stderr, /external bake receipt file not found/i);

    const emptyReceiptPath = path.join(caseDir, 'empty_maps.json');
    writeFile(emptyReceiptPath, JSON.stringify({ mode: 'optix-full', maps: {} }));
    const rEmptyMaps = runChecker([fx.repoDir, '--receipt', emptyReceiptPath]);
    assert.notEqual(rEmptyMaps.status, 0, 'receipt with empty maps must fail');
    assert.match(rEmptyMaps.stderr, /names no layers/i);

    const rSelfReg = runChecker([fx.repoDir, '--receipt', fx.regPath]);
    assert.notEqual(rSelfReg.status, 0, 'passing registry.json as receipt must fail');
    assert.match(rSelfReg.stderr, /must not be registry\.json/i);

    const cpuProofPath = path.join(caseDir, 'cpu_proof.json');
    writeFile(cpuProofPath, JSON.stringify(makeReceipt(fx.hashes, ['arc'], { arcVariants: 4, mode: 'cpu-smoke' }), null, 2));
    const rCpu = runChecker([fx.repoDir, '--receipt', cpuProofPath]);
    assert.notEqual(rCpu.status, 0, 'cpu-smoke receipt must fail');
    assert.match(rCpu.stderr, /external receipt mode must be "optix-full"/);

    const badPartial = makeReceipt(fx.hashes, ['arc'], { arcVariants: 4 });
    badPartial.partial_layers = ['arc', 'pop'];
    const badPartialPath = path.join(caseDir, 'bad_partial.json');
    writeFile(badPartialPath, JSON.stringify(badPartial, null, 2));
    const rPartial = runChecker([fx.repoDir, '--receipt', badPartialPath]);
    assert.notEqual(rPartial.status, 0, 'partial_layers naming missing map must fail');
    assert.match(rPartial.stderr, /partial_layers names "pop" but maps\.pop is missing/);

    pass('checker refusal: missing, dangling, nonexistent, empty, self-registry, proof-mode, and partial-mismatch receipts fail');
  }

  // 4. Missing channel (missing in external receipt, missing PNG on disk, missing in registry)
  {
    const caseDir = path.join(tmpRoot, 'missing_channel');
    const fx = makeFixture(caseDir, { arcVariants: 4 });

    // 4a. Missing channel in external receipt
    const receiptMissingCh = makeReceipt(fx.hashes, ['arc'], { arcVariants: 4 });
    delete receiptMissingCh.maps.arc.files.thickness;
    const recPathA = path.join(caseDir, 'receipt_missing_thickness.json');
    writeFile(recPathA, JSON.stringify(receiptMissingCh, null, 2));
    const rA = runChecker([fx.repoDir, '--receipt', recPathA]);
    assert.notEqual(rA.status, 0, 'receipt missing thickness channel must fail');
    assert.match(rA.stderr, /external receipt map "arc\/thickness" missing valid sha256/);

    // 4b. Missing channel PNG on disk
    const validReceiptPath = path.join(caseDir, 'receipt_valid.json');
    writeFile(validReceiptPath, JSON.stringify(makeReceipt(fx.hashes, ['arc'], { arcVariants: 4 }), null, 2));
    const flowPng = path.join(fx.pilotDir, 'lw_arc_meridian_death', 'lw_arc_meridian_death_flow.png');
    const savedFlow = fs.readFileSync(flowPng);
    fs.unlinkSync(flowPng);
    const rB = runChecker([fx.repoDir, '--receipt', validReceiptPath]);
    assert.notEqual(rB.status, 0, 'missing disk channel PNG must fail');
    assert.match(rB.stderr, /missing atlas file:.*lw_arc_meridian_death_flow\.png/);
    fs.writeFileSync(flowPng, savedFlow);

    // 4c. Missing channel entry in registry.json
    const regCopy = JSON.parse(fs.readFileSync(fx.regPath, 'utf8'));
    delete regCopy.events.meridian_death.maps.arc.files.color;
    writeFile(fx.regPath, JSON.stringify(regCopy, null, 2));
    const rC = runChecker([fx.repoDir, '--receipt', validReceiptPath]);
    assert.notEqual(rC.status, 0, 'registry missing color channel must fail');
    assert.match(rC.stderr, /map "arc\/color" missing valid sha256/);

    pass('checker refusal: missing channel fails whether omitted from receipt, disk, or registry');
  }

  // 5. Hash mismatch (stale installed sheet matching its own registry vs newer receipt, plus untouched layer tamper)
  {
    const caseDir = path.join(tmpRoot, 'hash_mismatch');
    const fx = makeFixture(caseDir, { arcVariants: 4, salt: 'r7' });

    // 5a. Installed arc PNGs match their own registry.json (R7), but external R8 receipt expects different sha256
    const r8Receipt = makeReceipt(fx.hashes, ['arc'], { arcVariants: 4 });
    r8Receipt.maps.arc.files.color.sha256 = 'a'.repeat(64);
    const r8Path = path.join(caseDir, 'r8_receipt.json');
    writeFile(r8Path, JSON.stringify(r8Receipt, null, 2));
    const rA = runChecker([fx.repoDir, '--receipt', r8Path]);
    assert.notEqual(rA.status, 0, 'stale installed sheet must fail against newer receipt');
    assert.match(rA.stderr, /external receipt mismatch on lw_arc_meridian_death_color\.png/);

    // 5b. Untouched layer (smoke) tampered on disk fails against its current registry hash
    const matchingArcPath = path.join(caseDir, 'r7_arc_receipt.json');
    writeFile(matchingArcPath, JSON.stringify(makeReceipt(fx.hashes, ['arc'], { arcVariants: 4 }), null, 2));
    const smokeFlow = path.join(fx.pilotDir, 'lw_smoke_meridian_death', 'lw_smoke_meridian_death_flow.png');
    writeFile(smokeFlow, Buffer.from('corrupted smoke bytes'));
    const rB = runChecker([fx.repoDir, '--receipt', matchingArcPath]);
    assert.notEqual(rB.status, 0, 'tampered untouched layer must fail registry sha256 check');
    assert.match(rB.stderr, /sha256 mismatch on lw_smoke_meridian_death_flow\.png/);

    pass('checker refusal: stale sheet vs receipt hash mismatch and untouched layer drift both fail');
  }

  // 6. Variants mismatch (receipt variants=4 vs registry unset, receipt=4 vs registry=2, receipt unset vs registry=4)
  {
    // 6a. Receipt expects arc variants=4, registry has no variants (exact R7 registry vs R8 code gap)
    const caseA = path.join(tmpRoot, 'variants_unset');
    const fxA = makeFixture(caseA, { arcVariants: undefined });
    const recA = path.join(caseA, 'r8_receipt.json');
    writeFile(recA, JSON.stringify(makeReceipt(fxA.hashes, ['arc'], { arcVariants: 4 }), null, 2));
    const rA = runChecker([fxA.repoDir, '--receipt', recA]);
    assert.notEqual(rA.status, 0, 'missing variants in registry must fail when receipt has variants=4');
    assert.match(rA.stderr, /variants mismatch on map "arc": receipt 4, registry unset/);

    // 6b. Receipt expects arc variants=4, registry has variants=2
    const caseB = path.join(tmpRoot, 'variants_wrong');
    const fxB = makeFixture(caseB, { arcVariants: 2 });
    const recB = path.join(caseB, 'r8_receipt.json');
    writeFile(recB, JSON.stringify(makeReceipt(fxB.hashes, ['arc'], { arcVariants: 4 }), null, 2));
    const rB = runChecker([fxB.repoDir, '--receipt', recB]);
    assert.notEqual(rB.status, 0, 'wrong variants count in registry must fail');
    assert.match(rB.stderr, /variants mismatch on map "arc": receipt 4, registry 2/);

    // 6c. Receipt omits variants (1-variant bake), registry still claims variants=4
    const caseC = path.join(tmpRoot, 'variants_stale_reg');
    const fxC = makeFixture(caseC, { arcVariants: 4 });
    const recC = path.join(caseC, 'r7_receipt.json');
    writeFile(recC, JSON.stringify(makeReceipt(fxC.hashes, ['arc'], { arcVariants: undefined }), null, 2));
    const rC = runChecker([fxC.repoDir, '--receipt', recC]);
    assert.notEqual(rC.status, 0, 'stale variants=4 in registry must fail when receipt omits variants');
    assert.match(rC.stderr, /variants mismatch on map "arc": receipt unset \(1\), registry 4/);

    pass('checker refusal: variants mismatch fails for unset, wrong count, and stale registry variants');
  }

  // 7. Static contract on OPUS3139_DEATH.bat (runs on both Linux CI and Windows)
  {
    const bat = fs.readFileSync(DEATH_BAT, 'utf8').replace(/\r\n/g, '\n');
    const code = bat.split('\n').filter(l => !/^\s*rem\b/i.test(l)).join('\n');
    assert(!bat.includes('\u2014'), 'OPUS3139_DEATH.bat must contain no em dashes');
    assert(!fs.readFileSync(CHECKER, 'utf8').includes('\u2014'), 'check_meridian_registry.js must contain no em dashes');
    assert(code.includes('set "BAKE_RECEIPT=%~3"'), 'OPUS3139_DEATH.bat accepts receipt path as arg 3');
    assert(code.includes('MERIDIAN_BAKE_RECEIPT'), 'OPUS3139_DEATH.bat supports MERIDIAN_BAKE_RECEIPT env fallback');
    const receiptCheckIdx = code.indexOf('if not defined BAKE_RECEIPT');
    const headInitIdx = code.indexOf('call "%HEAD%" init');
    assert(receiptCheckIdx > 0 && receiptCheckIdx < headInitIdx,
      'OPUS3139_DEATH.bat refuses missing receipt before opus_job_head init');
    assert(code.includes('check_meridian_registry.js" "%OJ_REPO%" --receipt "%BAKE_RECEIPT%"'),
      'OPUS3139_DEATH.bat forwards --receipt "%BAKE_RECEIPT%" to check_meridian_registry.js');
    const gateBlock = code.slice(code.indexOf('check_meridian_registry.js'), code.indexOf(':one_import'));
    assert(!gateBlock.includes('JW_CONTINUE=1'),
      'registry gate failure must not set JW_CONTINUE=1 so capture stops before import or control');
    pass('OPUS3139_DEATH.bat static contract: arg/env receipt, fail-closed preflight, --receipt forwarding');
  }

  // 8. Live Windows execution of OPUS3139_DEATH.bat in an isolated temp environment (no live voidsworn_test access)
  if (process.platform === 'win32') {
    const HEAD_SHA = 'a'.repeat(40);
    const CTRL_SHA = 'b'.repeat(40);
    const batDir = path.join(tmpRoot, 'win_bat');
    const fakeHome = path.join(batDir, 'fake_home');
    fs.mkdirSync(fakeHome, { recursive: true });
    const baseEnv = {
      ...process.env,
      USERPROFILE: fakeHome,
      PC_RUNNER_TEST: '1',
      MERIDIAN_BAKE_RECEIPT: '',
      OPUS_JOB_HEAD: '',
      OPUS_JOB_HEAD_PREMERGE: '',
    };
    delete baseEnv.MERIDIAN_BAKE_RECEIPT;
    delete baseEnv.OPUS_JOB_HEAD;
    delete baseEnv.OPUS_JOB_HEAD_PREMERGE;

    const runBat = (args, extraEnv = {}) => spawnSync('cmd.exe', ['/d', '/c', DEATH_BAT, ...args], {
      encoding: 'utf8',
      windowsHide: true,
      env: { ...baseEnv, ...extraEnv },
    });

    // 8a. No receipt (neither arg 3 nor MERIDIAN_BAKE_RECEIPT) stops immediately with exit 2
    const rNoRec = runBat([HEAD_SHA, CTRL_SHA]);
    assert.equal(rNoRec.status, 2, 'OPUS3139_DEATH.bat without receipt must exit 2: ' + rNoRec.stdout + rNoRec.stderr);
    assert.match(rNoRec.stdout, /FAILED: pass the external bake receipt path as arg 3 or MERIDIAN_BAKE_RECEIPT/);

    // 8b. Nonexistent receipt path stops immediately with exit 2
    const rBadPath = runBat([HEAD_SHA, CTRL_SHA, path.join(batDir, 'missing.json')]);
    assert.equal(rBadPath.status, 2, 'OPUS3139_DEATH.bat with missing receipt file must exit 2');
    assert.match(rBadPath.stdout, /FAILED: external bake receipt file not found/);

    // 8c. Directory passed as receipt stops immediately with exit 2
    const rDirPath = runBat([HEAD_SHA, CTRL_SHA, fakeHome]);
    assert.equal(rDirPath.status, 2, 'OPUS3139_DEATH.bat with directory receipt must exit 2');
    assert.match(rDirPath.stdout, /FAILED: external bake receipt file not found/);

    // 8d. End-to-end head registry gate through a temp stub OPUS_JOB_HEAD (OPUS_JOB_HEAD_PREMERGE=1)
    const e2eDir = path.join(batDir, 'e2e');
    const fx = makeFixture(e2eDir, { arcVariants: 4 });
    // Put dummy files expected by OPUS3139_DEATH.bat :one head into our temp fixture repo
    writeFile(path.join(fx.repoDir, 'godot', 'bench', 'look_moments_3139.json'), '{"rows":[],"cameras":[]}\n');
    writeFile(path.join(fx.repoDir, 'tools', 'pc', 'jobs', 'death_3139_report.js'), '// stub\n');
    fs.mkdirSync(path.join(fx.repoDir, 'tools', 'pc', 'jobs'), { recursive: true });
    fs.copyFileSync(CHECKER, path.join(fx.repoDir, 'tools', 'pc', 'jobs', 'check_meridian_registry.js'));

    const stubJw = path.join(e2eDir, 'stub_jw.bat');
    writeFile(stubJw, [
      '@echo off',
      'if /i "%~1"=="fail" goto do_fail',
      'if /i "%~1"=="run" goto do_run',
      'exit /b 0',
      ':do_fail',
      '>> "%STUB_LOG%" echo FAIL:%~2',
      'if not "%JW_CONTINUE%"=="1" set "JW_STOP=1"',
      'set "JW_FAILED=%~2"',
      'set "JW_CONTINUE="',
      'exit /b 1',
      ':do_run',
      'if defined JW_STOP goto do_skip',
      '>> "%STUB_LOG%" echo RUN:%JW_STEP%',
      'if /i "%JW_STEP%"=="head meridian registry gate" goto do_gate',
      'set "JW_STEP="',
      'set "JW_CONTINUE="',
      'exit /b 0',
      ':do_skip',
      '>> "%STUB_LOG%" echo SKIPPED:%JW_STEP%',
      'set "JW_STEP="',
      'set "JW_CONTINUE="',
      'exit /b 1',
      ':do_gate',
      '"%~3" "%~4" "%~5" %6 "%~7"',
      'set "RC=%ERRORLEVEL%"',
      'if "%RC%"=="0" goto do_gate_ok',
      'if not "%JW_CONTINUE%"=="1" set "JW_STOP=1"',
      'set "JW_FAILED=%JW_STEP%"',
      ':do_gate_ok',
      'set "JW_STEP="',
      'set "JW_CONTINUE="',
      'exit /b %RC%',
      '',
    ].join('\r\n'));

    const stubHead = path.join(e2eDir, 'stub_head.bat');
    writeFile(stubHead, [
      '@echo off',
      'if /i "%~1"=="init" (',
      '  set "OJ_SLOTS=0"',
      '  set "OJ_OUT=%STUB_OUT%"',
      '  set "JW=%STUB_JW%"',
      '  set "JW_NODE=%STUB_NODE%"',
      '  set "JW_GODOT=stub_godot"',
      '  set "JW_FFMPEG=stub_ffmpeg"',
      '  set "JW_STOP="',
      '  set "JW_FAILED="',
      '  if not exist "%STUB_OUT%" mkdir "%STUB_OUT%"',
      '  exit /b 0',
      ')',
      'if /i "%~1"=="checkout" (',
      '  if defined JW_STOP (>> "%STUB_LOG%" echo SKIP_CHECKOUT:%~2& exit /b 1)',
      '  >> "%STUB_LOG%" echo CHECKOUT:%~2',
      '  set "OJ_REPO=%STUB_REPO%"',
      '  exit /b 0',
      ')',
      'if /i "%~1"=="ships" (',
      '  if defined JW_STOP exit /b 1',
      '  exit /b 0',
      ')',
      'if /i "%~1"=="tail" (',
      '  if defined JW_FAILED exit /b 1',
      '  exit /b 0',
      ')',
      'exit /b 0',
      '',
    ].join('\r\n'));

    const goodReceiptPath = path.join(e2eDir, 'pack with spaces', 'meridian_event.json');
    writeFile(goodReceiptPath, JSON.stringify(makeReceipt(fx.hashes, ['arc'], { arcVariants: 4 }), null, 2));

    const badReceipt = makeReceipt(fx.hashes, ['arc'], { arcVariants: 4 });
    badReceipt.maps.arc.files.color.sha256 = 'f'.repeat(64);
    const badReceiptPath = path.join(e2eDir, 'pack with spaces', 'bad_receipt.json');
    writeFile(badReceiptPath, JSON.stringify(badReceipt, null, 2));

    const runE2E = (name, args, extraEnv = {}) => {
      const outDir = path.join(e2eDir, 'out_' + name);
      const logFile = path.join(e2eDir, 'log_' + name + '.txt');
      fs.mkdirSync(outDir, { recursive: true });
      const res = runBat(args, {
        OPUS_JOB_HEAD_PREMERGE: '1',
        OPUS_JOB_HEAD: stubHead,
        STUB_OUT: outDir,
        STUB_REPO: fx.repoDir,
        STUB_JW: stubJw,
        STUB_NODE: process.execPath,
        STUB_LOG: logFile,
        ...extraEnv,
      });
      const log = fs.existsSync(logFile) ? fs.readFileSync(logFile, 'utf8').replace(/\r\n/g, '\n') : '';
      const gate = fs.existsSync(path.join(outDir, 'head', 'registry_gate.txt'))
        ? fs.readFileSync(path.join(outDir, 'head', 'registry_gate.txt'), 'utf8').replace(/\r\n/g, '\n')
        : '';
      return { res, log, gate };
    };

    // Failing receipt stops before import, look bench, and control checkout
    const failRun = runE2E('fail', [HEAD_SHA, CTRL_SHA, badReceiptPath]);
    assert.notEqual(failRun.res.status, 0, 'bad receipt must fail OPUS3139_DEATH.bat');
    assert.match(failRun.gate, /FAIL: external receipt mismatch on lw_arc_meridian_death_color\.png/);
    assert(!/^RUN:head import$/m.test(failRun.log), 'head import must not run after registry gate failure');
    assert(!/^CHECKOUT:control$/m.test(failRun.log), 'control checkout must not run after registry gate failure');
    assert(/^SKIP_CHECKOUT:control$/m.test(failRun.log), 'control checkout must be skipped after gate latches JW_STOP');

    // Passing receipt via arg 3 (path with spaces) passes the gate and reaches import
    const passArgRun = runE2E('pass_arg', [HEAD_SHA, CTRL_SHA, goodReceiptPath]);
    assert.equal(passArgRun.res.status, 0, 'valid arg 3 receipt must pass: ' + passArgRun.gate + '\n' + passArgRun.log);
    assert.match(passArgRun.gate, /^PASS: meridian_death registry gate/m);
    assert(/^RUN:head import$/m.test(passArgRun.log), 'valid arg 3 receipt reaches head import');

    // Passing receipt via MERIDIAN_BAKE_RECEIPT env var (no arg 3, path with spaces) passes the gate
    const passEnvRun = runE2E('pass_env', [HEAD_SHA, CTRL_SHA], { MERIDIAN_BAKE_RECEIPT: goodReceiptPath });
    assert.equal(passEnvRun.res.status, 0, 'valid MERIDIAN_BAKE_RECEIPT env must pass: ' + passEnvRun.gate + '\n' + passEnvRun.log);
    assert.match(passEnvRun.gate, /^PASS: meridian_death registry gate/m);
    assert(/^RUN:head import$/m.test(passEnvRun.log), 'valid MERIDIAN_BAKE_RECEIPT env reaches head import');

    pass('Windows OPUS3139_DEATH.bat live probes: missing/bad receipts refuse, valid arg 3 and env pass gate');
  }
} finally {
  fs.rmSync(tmpRoot, { recursive: true, force: true, maxRetries: 3 });
}

console.log(`PASS meridian_registry_gate_tests: ${passed} checks passed`);
