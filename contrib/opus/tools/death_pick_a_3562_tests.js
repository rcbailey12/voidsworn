'use strict';
// Issue 3562 Stage 1 (Pick A): verification suite for RTX 5080 Blender 4.5 per-faction death
// flipbook builders, anti-stub quality gates, contact strip/crop packer, and staged PC GPU job.
// Auto-discovered by contrib/opus/tools/run_all_checks.js (and included in FAST_AUTO).
// Runs in isolated TEMP with PC_RUNNER_TEST=1, PC_GPU_MODE=none and ZERO GPU captures.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const ROOT = process.env.VS_ROOT || path.resolve(__dirname, '../../..');
const { findPython } = require('./find_python');
const jobBatLint = require('./job_bat_lint');
const pcEphemeralLint = require('./pc_ephemeral_lint');
const soloStepsLint = require(path.join(ROOT, 'tools/pc/solo_steps_lint.js'));
const gpuQueue = require(path.join(ROOT, 'tools/pc/gpu_queue.js'));
const gpuSlots = require(path.join(ROOT, 'tools/pc/gpu_slots.js'));

const BAT_PATH = path.join(ROOT, 'tools/pc/jobs/NEON3562_DEATH_FLIPBOOKS.bat');
const VFX_DIR = path.join(ROOT, 'tools/blender/vfx/death_pick_a');
const SELFTEST_PY = path.join(VFX_DIR, 'selftest_3562.py');
const PACK_PY = path.join(VFX_DIR, 'pack_and_sheets.py');

const REQUIRED_PY_FILES = [
  '__init__.py',
  'specs.py',
  'common.py',
  'quality_gate.py',
  'build_sunward.py',
  'build_hullbreaker.py',
  'build_eclipse.py',
  'build_glasswright.py',
  'build_chorus.py',
  'build_meridian.py',
  'bake_all.py',
  'pack_and_sheets.py',
  'selftest_3562.py',
];

let passed = 0;
function pass(msg) {
  passed++;
  console.log('PASS ' + msg);
}

function findBlender() {
  const candidates = [];
  if (process.env.BLENDER) candidates.push(process.env.BLENDER);
  if (process.platform === 'win32' && process.env.USERPROFILE) {
    candidates.push(path.join(
      process.env.USERPROFILE,
      'Downloads', 'voidsworn_test', 'blender', 'blender-4.5.14-windows-x64', 'blender.exe'
    ));
  }
  for (const c of candidates) {
    if (c && fs.existsSync(c)) return c;
  }
  return null;
}

function findPythonWithPilAndNumpy() {
  const found = findPython(['PIL', 'numpy']);
  if (found) return found;
  const blender = findBlender();
  if (blender) {
    const bpyExe = path.join(path.dirname(blender), '4.5', 'python', 'bin',
      process.platform === 'win32' ? 'python.exe' : 'python3');
    if (fs.existsSync(bpyExe)) {
      const r = spawnSync(bpyExe, ['-c', 'import PIL, numpy; print(3)'], { encoding: 'utf8', windowsHide: true });
      if (!r.error && r.status === 0 && (r.stdout || '').trim() === '3') return bpyExe;
    }
  }
  return null;
}

// 1. Validate required modular Python files exist and keep Stage 1 boundary (never overwrite live godot/fx/atlases).
for (const name of REQUIRED_PY_FILES) {
  const p = path.join(VFX_DIR, name);
  assert.ok(fs.existsSync(p), `Missing required builder file: ${p}`);
  const src = fs.readFileSync(p, 'utf8');
  assert.ok(!src.includes('\u2014'), `Em dash found in ${name}`);
  assert.ok(!src.includes('\u2013'), `En dash found in ${name}`);
}
pass('file layout and dash hygiene for all 13 death_pick_a Python modules');

// 2. Validate NEON3562_DEATH_FLIPBOOKS.bat via job_bat_lint, solo_steps_lint, pc_ephemeral_lint, and GPU booking checks.
assert.ok(fs.existsSync(BAT_PATH), `Missing staged GPU job bat: ${BAT_PATH}`);
const batRaw = fs.readFileSync(BAT_PATH, 'utf8');
const batNoRem = batRaw.replace(/^\s*rem\b.*$/gim, '');
assert.ok(!batRaw.startsWith('\uFEFF'), 'NEON3562_DEATH_FLIPBOOKS.bat must be BOM-free');
assert.ok(!batRaw.includes('\u2014') && !batRaw.includes('\u2013'), 'NEON3562_DEATH_FLIPBOOKS.bat must have zero em/en dashes');
assert.match(batRaw, /^@echo off\r\nrem PC_GPU_QUEUE=staged 2 8\r\n/i,
  'NEON3562_DEATH_FLIPBOOKS.bat must start with @echo off and rem PC_GPU_QUEUE=staged 2 8 in CRLF');

const qSpec = gpuQueue.queueSpec(batRaw, 'NEON3562_DEATH_FLIPBOOKS.bat');
assert.deepEqual(qSpec, { mode: 'staged', needs: { ram: 2, vram: 8 } },
  'queueSpec must parse staged 2 GiB RAM / 8 GiB VRAM cleanly');
const blenderWeight = gpuSlots.weightFor('blender.exe', '', 'shared');
assert.equal(blenderWeight, 2, 'Blender default shared GPU weight should be 2');
assert.deepEqual(gpuSlots.needsFor('3562', blenderWeight, '2', '8'), { ram: 2, vram: 8 },
  'queued staged 2 8 allowance must match Blender 8 GiB VRAM');
assert.equal(gpuSlots.needsFor('3562', blenderWeight, '', '').vram, 8,
  'direct Blender GPU claim must also reserve 8 GiB VRAM');
assert.doesNotMatch(batNoRem, /\bset\s+"?PC_GPU_WEIGHT=/i,
  'bat must not set a conflicting manual PC_GPU_WEIGHT override');
assert.match(batRaw, /parameterless staged outer/i,
  'header comment must note queueing via a parameterless staged outer .bat passing the exact reviewed SHA');

assert.ok(batRaw.includes('death_pick_a/bake_all.py'), 'bat must invoke death_pick_a/bake_all.py');
assert.ok(batRaw.includes('death_pick_a/pack_and_sheets.py'), 'bat must invoke death_pick_a/pack_and_sheets.py');
assert.match(batNoRem, /import PIL, numpy/i, 'bat must preflight both PIL and numpy via JW_PIL before baking');
assert.match(batNoRem, /pack_and_sheets\.py\s+"%B%"\s+"%P%"\s+--commit\s+%PIN_NEW%/i,
  'bat must pass --commit %PIN_NEW% to pack_and_sheets.py');
assert.doesNotMatch(batNoRem, /set\s+"?B=%OJ_OUT%\\bake"?/i,
  'bake scratch B must NOT live under OJ_OUT (which enters relay_push.ps1)');
assert.match(batNoRem, /set\s+"B=%RUN_SCRATCH%\\bake"/i,
  'bake scratch B must live inside owned per-run TEMP scratch outside OJ_OUT');
assert.match(batNoRem, /scratch_done\.ps1/i,
  'bat must clean up owned per-run scratch via scratch_done.ps1');
assert.ok(batRaw.includes('board\\death_vfx_3562_stage1'), 'bat must deliver sign-off strips to board\\death_vfx_3562_stage1');
assert.ok(batRaw.includes('BOARD_DEST%\\runs\\%OJ_LEAF%'), 'bat must deliver into immutable run-specific folder');
assert.ok(!batRaw.includes('copy_board_latest.txt'), 'bat must not overlay subset runs into a shared latest folder');
assert.match(batNoRem, /\[IO\.File\]::Replace\(\$tmp,\s*\$dst,\s*\[NullString\]::Value\)/i,
  'bat must atomically replace latest_run.txt via [IO.File]::Replace');
assert.match(batNoRem, /call\s+"%JW%"\s+fail\s+"failed to atomically update latest_run\.txt pointer/i,
  'bat must fail closed via job_wrap fail if latest_run.txt update fails');
assert.ok(!/godot[\\/]+fx[\\/]+atlases/i.test(batNoRem),
  'Stage 1 bat must not write to live godot/fx/atlases/');

const batLint = jobBatLint.lintFiles([BAT_PATH], { preQueue: true, followCalls: false, runSoloSteps: true });
assert.deepEqual(batLint.problems, [], 'job_bat_lint failed: ' + batLint.problems.join('; '));
const soloProblems = soloStepsLint.lintFiles([BAT_PATH], { allSolo: true });
assert.deepEqual(soloProblems, [], 'solo_steps_lint failed: ' + soloProblems.join('; '));
const ephemeralWarnings = pcEphemeralLint.lintText(batRaw, 'tools/pc/jobs/NEON3562_DEATH_FLIPBOOKS.bat');
assert.deepEqual(ephemeralWarnings, [], 'pc_ephemeral_lint warnings: ' + ephemeralWarnings.join('; '));
pass('NEON3562_DEATH_FLIPBOOKS.bat passed job_bat_lint, solo_steps_lint, pc_ephemeral_lint, GPU booking, and contract checks');

// 3. Pure-Python + Windows cmd.exe launcher + Blender 4.5 verification in isolated TEMP.
const pyExe = findPythonWithPilAndNumpy();
assert.ok(pyExe, 'Python 3 with PIL and numpy is required for death_pick_a_3562_tests');

const tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'death3562-js-'));
try {
  // 3a. Windows cmd.exe launcher tests: unquoted/quoted CSV parsing, PIL+numpy preflight, scratch isolation, and atomic latest_run.txt.
  if (process.platform === 'win32') {
    const batTestDir = path.join(tmpRoot, 'bat_tests');
    const fakeTemp = path.join(batTestDir, 'scratch_temp');
    fs.mkdirSync(fakeTemp, { recursive: true });
    const pin = 'a1b2c3d4e5'.repeat(4);
    const testEnv = {
      ...process.env,
      PC_RUNNER_TEST: '1',
      PC_GPU_MODE: 'none',
      PC_CLEANUP_PAUSE_FILE: path.join(batTestDir, 'no_pause_file.txt'),
      PYTHONDONTWRITEBYTECODE: '1',
      TEMP: fakeTemp,
      TMP: fakeTemp,
    };

    const fakeInitHead = path.join(batTestDir, 'fake_init_head.bat');
    fs.writeFileSync(
      fakeInitHead,
      '@echo off\r\nif /i "%~1"=="init" (echo CAPTURED ASSETS_NORM=%ASSETS_NORM% ASSET_ARG=%ASSET_ARG% & exit /b 99)\r\nexit /b 99\r\n',
      'utf8'
    );

    const runInitCmd = rawCmdLine => spawnSync(
      process.env.ComSpec || 'cmd.exe',
      ['/d', '/s', '/c', `""${BAT_PATH}" ${rawCmdLine}"`],
      {
        cwd: batTestDir,
        env: { ...testEnv, OPUS_JOB_HEAD_PREMERGE: '1', OPUS_JOB_HEAD: fakeInitHead },
        encoding: 'utf8',
        windowsHide: true,
        windowsVerbatimArguments: true,
        timeout: 30000,
      }
    );

    // Unquoted comma-separated CSV (cmd.exe splits voidsworn,chorus into %2 and %3): MUST preserve BOTH!
    const rUnquoted = runInitCmd(`${pin} voidsworn,chorus`);
    assert.equal(rUnquoted.status, 99, 'unquoted voidsworn,chorus should reach init:\n' + rUnquoted.stdout + rUnquoted.stderr);
    assert.match(rUnquoted.stdout, /CAPTURED ASSETS_NORM=voidsworn,chorus ASSET_ARG=--assets voidsworn,chorus/,
      'unquoted voidsworn,chorus must preserve BOTH selections:\n' + rUnquoted.stdout);

    // Quoted CSV with spaces: MUST trim and normalize space-free!
    const rQuoted = runInitCmd(`${pin} "voidsworn, chorus"`);
    assert.equal(rQuoted.status, 99, 'quoted "voidsworn, chorus" should reach init:\n' + rQuoted.stdout + rQuoted.stderr);
    assert.match(rQuoted.stdout, /CAPTURED ASSETS_NORM=voidsworn,chorus ASSET_ARG=--assets voidsworn,chorus/,
      'quoted "voidsworn, chorus" must normalize both tokens cleanly:\n' + rQuoted.stdout);

    // Unquoted 3-token mix of asset, faction, builder
    const rThree = runInitCmd(`${pin} death_sunward_core,chorus,meridian`);
    assert.equal(rThree.status, 99, 'unquoted 3-token filter should reach init:\n' + rThree.stdout + rThree.stderr);
    assert.match(rThree.stdout, /CAPTURED ASSETS_NORM=death_sunward_core,chorus,meridian ASSET_ARG=--assets death_sunward_core,chorus,meridian/,
      'unquoted 3-token filter must preserve all 3 tokens:\n' + rThree.stdout);

    // Full run (no subset arg)
    const rFull = runInitCmd(`${pin}`);
    assert.equal(rFull.status, 99, 'full run without filter should reach init:\n' + rFull.stdout + rFull.stderr);
    assert.match(rFull.stdout, /CAPTURED ASSETS_NORM=\s+ASSET_ARG=\s*$/m,
      'full run should leave ASSETS_NORM and ASSET_ARG empty:\n' + rFull.stdout);

    // Invalid token in unquoted CSV -> exit 2
    const rBadUnq = runInitCmd(`${pin} voidsworn,bogus_faction`);
    assert.equal(rBadUnq.status, 2, 'invalid unquoted subset token must exit 2:\n' + rBadUnq.stdout + rBadUnq.stderr);

    // Invalid token in quoted CSV -> exit 2
    const rBadQuot = runInitCmd(`${pin} "voidsworn, bogus_faction"`);
    assert.equal(rBadQuot.status, 2, 'invalid quoted subset token must exit 2:\n' + rBadQuot.stdout + rBadQuot.stderr);

    // Explicit empty quoted arg before extra token -> exit 2
    const rEmptyArg = runInitCmd(`${pin} "" bogus`);
    assert.equal(rEmptyArg.status, 2, 'empty quoted asset argument must exit 2:\n' + rEmptyArg.stdout + rEmptyArg.stderr);

    // End-to-end stubbed launcher test: PIL+numpy preflight failure, scratch isolation outside OJ_OUT,
    // --commit forwarding, subset dispatch, read-only latest_run.txt failure, and writable latest_run.txt success.
    const fakeVt = path.join(batTestDir, 'fake_vt');
    const fakeRepo = path.join(batTestDir, 'fake_repo');
    const fakeOut = path.join(batTestDir, 'fake_out');
    const boardRoot = path.join(fakeVt, 'board', 'death_vfx_3562_stage1');
    fs.mkdirSync(path.join(fakeRepo, 'tools', 'blender', 'vfx', 'death_pick_a'), { recursive: true });
    fs.writeFileSync(path.join(fakeRepo, 'tools', 'blender', 'vfx', 'death_pick_a', 'bake_all.py'), '# stub\n', 'utf8');
    fs.writeFileSync(path.join(fakeRepo, 'tools', 'blender', 'vfx', 'death_pick_a', 'pack_and_sheets.py'), '# stub\n', 'utf8');
    fs.mkdirSync(path.join(fakeOut, 'pack'), { recursive: true });
    fs.mkdirSync(path.join(boardRoot, 'runs'), { recursive: true });
    const ptrPath = path.join(boardRoot, 'latest_run.txt');
    fs.writeFileSync(ptrPath, 'C:\\old_death_run\\kept\r\n', 'utf8');

    const jwLog = path.join(batTestDir, 'jw_log.txt');
    const fakeJw = path.join(batTestDir, 'fake_jw.bat');
    fs.writeFileSync(
      fakeJw,
      [
        '@echo off',
        `>> "${jwLog}" echo JW %*`,
        'if /i "%~1"=="run" (',
        `  >> "${jwLog}" echo STEP=%JW_STEP% B=%B% P=%P% GPU=%PC_GPU_MODE% WEIGHT=%PC_GPU_WEIGHT%`,
        '  exit /b 0',
        ')',
        'exit /b 0',
      ].join('\r\n') + '\r\n',
      'utf8'
    );

    const makeFullHead = leaf => {
      const p = path.join(batTestDir, `fake_full_head_${leaf}.bat`);
      fs.writeFileSync(
        p,
        [
          '@echo off',
          'if /i "%~1"=="init" (',
          `  set "JW=${fakeJw}"`,
          `  set "JW_TOOLS=${path.join(ROOT, 'tools', 'pc')}"`,
          '  set "JW_BLENDER=blender.exe"',
          `  set "JW_PIL=${pyExe}"`,
          `  set "OJ_REPO=${fakeRepo}"`,
          `  set "OJ_OUT=${fakeOut}"`,
          `  set "OJ_ST=${path.join(fakeOut, 'status.txt')}"`,
          `  set "OJ_LEAF=${leaf}"`,
          `  set "VT=${fakeVt}"`,
          '  exit /b 0',
          ')',
          'if /i "%~1"=="checkout" exit /b 0',
          'if /i "%~1"=="tail" (',
          `  findstr /b /c:"JW fail " "${jwLog}" >nul 2>&1 && exit /b 1`,
          '  exit /b 0',
          ')',
          'exit /b 0',
        ].join('\r\n') + '\r\n',
        'utf8'
      );
      return p;
    };

    // (i) Missing numpy preflight MUST fail closed BEFORE sim or render!
    const badPyPath = path.join(batTestDir, 'broken_numpy_site');
    fs.mkdirSync(badPyPath, { recursive: true });
    fs.writeFileSync(path.join(badPyPath, 'numpy.py'), 'raise ImportError("simulated missing numpy")\n', 'utf8');
    const rNoNumpy = spawnSync(
      process.env.ComSpec || 'cmd.exe',
      ['/d', '/s', '/c', `""${BAT_PATH}" ${pin} voidsworn,chorus"`],
      {
        cwd: batTestDir,
        env: { ...testEnv, PYTHONPATH: badPyPath, OPUS_JOB_HEAD_PREMERGE: '1', OPUS_JOB_HEAD: makeFullHead('leaf_nonumpy') },
        encoding: 'utf8',
        windowsHide: true,
        windowsVerbatimArguments: true,
        timeout: 30000,
      }
    );
    const jwLogNoNumpy = fs.readFileSync(jwLog, 'utf8');
    assert.notEqual(rNoNumpy.status, 0, 'missing numpy preflight must exit nonzero:\n' + rNoNumpy.stdout + rNoNumpy.stderr);
    assert.match(jwLogNoNumpy, /JW fail "preflight: JW_PIL missing PIL or numpy/i,
      'missing numpy must trigger job_wrap fail preflight:\n' + jwLogNoNumpy);
    assert.doesNotMatch(jwLogNoNumpy, /^JW run /m,
      'missing numpy preflight must stop BEFORE any sim or render step:\n' + jwLogNoNumpy);

    // (ii) Read-only latest_run.txt + unquoted voidsworn,chorus: proves both selections dispatch,
    // scratch B is under fakeTemp\voidsworn-run-* (outside OJ_OUT), --commit is passed, and pointer failure fails closed.
    fs.unlinkSync(jwLog);
    spawnSync('attrib', ['+R', ptrPath], { windowsHide: true });
    try {
      const rRo = spawnSync(
        process.env.ComSpec || 'cmd.exe',
        ['/d', '/s', '/c', `""${BAT_PATH}" ${pin} voidsworn,chorus"`],
        {
          cwd: batTestDir,
          env: { ...testEnv, OPUS_JOB_HEAD_PREMERGE: '1', OPUS_JOB_HEAD: makeFullHead('leaf_ro') },
          encoding: 'utf8',
          windowsHide: true,
          windowsVerbatimArguments: true,
          timeout: 45000,
        }
      );
      const jwLogRo = fs.readFileSync(jwLog, 'utf8');
      assert.notEqual(rRo.status, 0, 'read-only latest_run.txt must exit nonzero:\n' + rRo.stdout + rRo.stderr + jwLogRo);
      assert.match(fs.readFileSync(path.join(fakeOut, 'preflight_py.txt'), 'utf8'), /PIL_NUMPY_OK/,
        'preflight_py.txt must record PIL_NUMPY_OK');
      assert.match(jwLogRo, /STEP=sim sunward Mantaflow 192 /i, 'sunward sim must run for voidsworn,chorus');
      assert.doesNotMatch(jwLogRo, /STEP=sim (hullbreaker|meridian)/i, 'unselected sims must not run');
      assert.match(jwLogRo, /STEP=render sunward Cycles GPU 512 .*GPU=shared WEIGHT=\s*$/m,
        'sunward render must run shared with no manual PC_GPU_WEIGHT override:\n' + jwLogRo);
      assert.match(jwLogRo, /STEP=render chorus_rupture Cycles GPU 512 /i,
        'unquoted chorus_rupture must NOT be dropped:\n' + jwLogRo);
      assert.match(jwLogRo, /STEP=render chorus_ichor Cycles GPU 512 /i,
        'unquoted chorus_ichor must NOT be dropped:\n' + jwLogRo);
      assert.doesNotMatch(jwLogRo, /STEP=render (hullbreaker|eclipse|glasswright|meridian)/i,
        'unselected renders must not run');
      assert.match(jwLogRo, new RegExp(`--commit ${pin} --assets voidsworn,chorus`),
        'pack_and_sheets.py must receive --commit <pin> and normalized --assets:\n' + jwLogRo);
      assert.ok(!fs.existsSync(path.join(fakeOut, 'bake')), 'OJ_OUT\\bake must never be created');
      const stepLines = jwLogRo.split(/\r?\n/).filter(l => l.startsWith('STEP='));
      assert.ok(stepLines.length === 5, `expected 1 sim + 3 render + 1 pack = 5 steps, got ${stepLines.length}:\n${jwLogRo}`);
      for (const sl of stepLines) {
        assert.ok(sl.includes(path.join(fakeTemp, 'voidsworn-run-')),
          `B scratch path must live under isolated TEMP voidsworn-run-*: ${sl}`);
        assert.ok(!sl.includes(`B=${fakeOut}`), `B scratch path must stay outside OJ_OUT: ${sl}`);
      }
      assert.match(jwLogRo, /JW fail "failed to atomically update latest_run\.txt pointer/i,
        'read-only latest_run.txt must call job_wrap fail:\n' + jwLogRo);
      assert.doesNotMatch(jwLogRo, /JW note "Stage 1 Pick A verified/i,
        'must not announce publication when pointer update fails:\n' + jwLogRo);
      assert.equal(fs.readFileSync(ptrPath, 'utf8').trim(), 'C:\\old_death_run\\kept',
        'old latest_run.txt pointer must stay intact on failure');
      const leftoverTmps = fs.readdirSync(boardRoot).filter(f => f.endsWith('.tmp'));
      assert.deepEqual(leftoverTmps, [], 'failed pointer update must leave zero .tmp files');
      // scratch_done.ps1 keeps newest failed scratch tagged with .voidsworn-run-failed = neon3562death.
      const failedDirs = fs.readdirSync(fakeTemp).filter(d => d.startsWith('voidsworn-run-'));
      assert.equal(failedDirs.length, 1, 'failed run should keep one failed scratch dir under RULEBOOK 3.3');
      assert.equal(
        fs.readFileSync(path.join(fakeTemp, failedDirs[0], '.voidsworn-run-failed'), 'utf8').trim(),
        'neon3562death',
        'failed scratch must carry .voidsworn-run-failed job key'
      );
    } finally {
      spawnSync('attrib', ['-R', ptrPath], { windowsHide: true });
    }

    // (iii) Writable latest_run.txt + quoted "voidsworn, chorus": succeeds, updates latest_run.txt atomically,
    // and scratch_done.ps1 removes the PASS scratch dir immediately!
    fs.unlinkSync(jwLog);
    const beforePassDirs = new Set(fs.readdirSync(fakeTemp).filter(d => d.startsWith('voidsworn-run-')));
    const rOk = spawnSync(
      process.env.ComSpec || 'cmd.exe',
      ['/d', '/s', '/c', `""${BAT_PATH}" ${pin} "voidsworn, chorus""`],
      {
        cwd: batTestDir,
        env: { ...testEnv, OPUS_JOB_HEAD_PREMERGE: '1', OPUS_JOB_HEAD: makeFullHead('leaf_ok') },
        encoding: 'utf8',
        windowsHide: true,
        windowsVerbatimArguments: true,
        timeout: 45000,
      }
    );
    const jwLogOk = fs.readFileSync(jwLog, 'utf8');
    assert.equal(rOk.status, 0, 'writable latest_run.txt should succeed:\n' + rOk.stdout + rOk.stderr + jwLogOk);
    assert.match(jwLogOk, /JW note "Stage 1 Pick A verified raw strips and 1:1 512px crops ready in .*leaf_ok and recorded in latest_run\.txt"/i,
      'success run must record publish note:\n' + jwLogOk);
    assert.equal(
      fs.readFileSync(ptrPath, 'utf8').trim(),
      path.join(boardRoot, 'runs', 'leaf_ok'),
      'latest_run.txt must point atomically to the new immutable run folder'
    );
    assert.ok(!fs.existsSync(path.join(fakeOut, 'bake')), 'OJ_OUT\\bake must not exist after PASS');
    const afterPassDirs = fs.readdirSync(fakeTemp).filter(d => d.startsWith('voidsworn-run-'));
    const newRemaining = afterPassDirs.filter(d => !beforePassDirs.has(d));
    assert.deepEqual(newRemaining, [], 'scratch_done.ps1 must remove the PASS scratch directory immediately');

    // (iv) Codex review fault probe: if opening %RUN_SCRATCH%\.voidsworn-run-active fails (Access is denied),
    // launcher MUST fail closed via job_wrap fail (never silent RUN_RC=0 PASS).
    fs.unlinkSync(jwLog);
    const lockedScratch = path.join(fakeTemp, 'voidsworn-run-' + 'd'.repeat(32));
    fs.mkdirSync(lockedScratch, { recursive: true });
    fs.writeFileSync(path.join(lockedScratch, '.voidsworn-run-owner'), 'd'.repeat(32), 'utf8');
    const lockedActive = path.join(lockedScratch, '.voidsworn-run-active');
    fs.writeFileSync(lockedActive, 'locked', 'utf8');
    spawnSync('attrib', ['+R', lockedActive], { windowsHide: true });
    const faultBat = path.join(batTestDir, 'fault_lease_death.bat');
    fs.writeFileSync(
      faultBat,
      fs.readFileSync(BAT_PATH, 'utf8').replace(
        /for \/f "usebackq delims=" %%D in \(`powershell\.exe[^\r\n]+\) do set "RUN_SCRATCH=%%D"/,
        `set "RUN_SCRATCH=${lockedScratch}"`
      ),
      'utf8'
    );
    try {
      const rLease = spawnSync(
        process.env.ComSpec || 'cmd.exe',
        ['/d', '/s', '/c', `""${faultBat}" ${pin} voidsworn"`],
        {
          cwd: batTestDir,
          env: { ...testEnv, OPUS_JOB_HEAD_PREMERGE: '1', OPUS_JOB_HEAD: makeFullHead('leaf_lease_fail') },
          encoding: 'utf8',
          windowsHide: true,
          windowsVerbatimArguments: true,
          timeout: 30000,
        }
      );
      const jwLogLease = fs.readFileSync(jwLog, 'utf8');
      assert.notEqual(rLease.status, 0, 'blocked scratch lease must exit nonzero:\n' + rLease.stdout + rLease.stderr + jwLogLease);
      assert.match(jwLogLease, /JW fail "failed to open private TEMP scratch lease:/i,
        'blocked scratch lease must record job_wrap fail before tail:\n' + jwLogLease);
      assert.doesNotMatch(jwLogLease, /^STEP=|^JW run /m,
        'blocked scratch lease must not run any sim/render/pack steps:\n' + jwLogLease);
    } finally {
      spawnSync('attrib', ['-R', lockedActive], { windowsHide: true });
    }
    pass('Windows cmd.exe launcher tests (unquoted/quoted CSV, PIL+numpy preflight, TEMP scratch isolation, lease fail-closed, atomic latest_run.txt)');
  }

  // 3b. Pure-Python compile + specs + quality_gate (incl. hidden-RGB) + packer (incl. peak-15 512px + rev stamp).
  const vfxPosix = VFX_DIR.replace(/\\/g, '/');
  const tmpPosix = tmpRoot.replace(/\\/g, '/');
  const packPyPosix = PACK_PY.replace(/\\/g, '/');
  const pyCheck = [
    'import json, math, pathlib, py_compile, subprocess, sys',
    'import numpy as np',
    'from PIL import Image',
    `vfx_dir = pathlib.Path(${JSON.stringify(vfxPosix)})`,
    'sys.path.insert(0, str(vfx_dir))',
    'for f in sorted(vfx_dir.glob("*.py")):',
    '    py_compile.compile(str(f), doraise=True)',
    'import specs, quality_gate, pack_and_sheets',
    'assert len(specs.ASSET_ORDER) == 7',
    'factions = {specs.ASSETS[k]["faction_id"] for k in specs.ASSET_ORDER}',
    'assert factions == {"voidsworn", "corsair", "deathless", "ithar", "chorus", "hegemony"}',
    'for k in ("death_sunward_core", "death_hullbreaker_core", "death_meridian_arc_blast"):',
    '    assert specs.ASSETS[k]["mantaflow_res"] == 192 and specs.ASSETS[k]["noise_scale"] == 2',
    'bad1 = dict(mode="cpu-smoke", status="baked_gpu", records={"death_sunward_core": dict(mode="cpu-smoke", backend="CPU", device=["CPU"], tile=512, resolution=192, noise_scale=2)})',
    'assert quality_gate.validate_manifest_provenance(bad1, allow_cpu_selftest=False)',
    'bad2 = dict(mode="optix-full", status="placeholder", records={"death_chorus_ichor": dict(mode="optix-full", status="placeholder", backend="OPTIX", device=["RTX 5080"], tile=512)})',
    'assert quality_gate.validate_manifest_provenance(bad2, allow_cpu_selftest=False)',
    'good = dict(mode="optix-full", status="baked_gpu", records={"death_sunward_core": dict(mode="optix-full", status="baked_gpu", backend="OPTIX", device=["NVIDIA GeForce RTX 5080"], tile=512, resolution=192, noise_scale=2)})',
    'assert not quality_gate.validate_manifest_provenance(good, allow_cpu_selftest=False)',
    'tile = 64',
    'dot_frames = []',
    'for _ in range(16):',
    '    a = np.zeros((tile, tile, 4), dtype=np.uint8)',
    '    a[30:33, 30:33] = (255, 255, 255, 255)',
    '    dot_frames.append(a)',
    'assert not quality_gate.evaluate_asset_frames("death_sunward_core", dot_frames, allow_cpu_selftest=True)["pass"]',
    'clip_frames = [np.full((tile, tile, 4), 255, dtype=np.uint8) for _ in range(16)]',
    'assert not quality_gate.evaluate_asset_frames("death_sunward_core", clip_frames, allow_cpu_selftest=True)["pass"]',
    '# Anti-hidden-RGB frozen-frame regression (alpha == 0 RGB toggling must yield mean_temporal_delta == 0.0)',
    'yy, xx = np.indices((tile, tile))',
    'cx = cy = (tile - 1) * 0.5',
    'rr = np.hypot(xx - cx, yy - cy) / (tile * 0.5)',
    'base_al = np.clip(1.0 - (rr / 0.68) ** 2.2, 0.0, 1.0)',
    'base_al[rr > 0.72] = 0.0',
    'base_frame = np.zeros((tile, tile, 4), dtype=np.uint8)',
    'base_frame[:, :, 0] = np.uint8(np.clip(235 * (base_al > 0.05), 0, 255))',
    'base_frame[:, :, 1] = np.uint8(np.clip(165 * (base_al > 0.05), 0, 255))',
    'base_frame[:, :, 2] = np.uint8(np.clip(75 * (base_al > 0.05), 0, 255))',
    'base_frame[:, :, 3] = np.uint8(np.clip(base_al * 255, 0, 255))',
    'hidden_rgb_frames = []',
    'for i in range(16):',
    '    fr = base_frame.copy()',
    '    z = fr[:, :, 3] == 0',
    '    fr[z, 0] = 255 if (i % 2 == 0) else 0',
    '    fr[z, 1] = 0 if (i % 2 == 0) else 255',
    '    fr[z, 2] = 255 if (i % 2 == 0) else 0',
    '    hidden_rgb_frames.append(fr)',
    'rep_hidden = quality_gate.evaluate_asset_frames("death_sunward_core", hidden_rgb_frames, allow_cpu_selftest=True)',
    'assert not rep_hidden["pass"], rep_hidden',
    'assert rep_hidden["mean_temporal_delta"] == 0.0 and rep_hidden["mean_rgb_vis_delta"] == 0.0, rep_hidden',
    '# Visible RGB evolution inside non-zero alpha MUST register in mean_rgb_vis_delta and mean_temporal_delta',
    'vis_rgb_frames = []',
    'for i in range(16):',
    '    fr = base_frame.copy()',
    '    nz = fr[:, :, 3] > 0',
    '    fr[nz, 0] = 250 if (i % 2 == 0) else 40',
    '    fr[nz, 1] = 220 if (i % 2 == 0) else 30',
    '    fr[nz, 2] = 190 if (i % 2 == 0) else 20',
    '    vis_rgb_frames.append(fr)',
    'rep_vis = quality_gate.evaluate_asset_frames("death_sunward_core", vis_rgb_frames, allow_cpu_selftest=True)',
    'assert rep_vis["mean_alpha_delta"] == 0.0 and rep_vis["mean_rgb_vis_delta"] > 0.05 and rep_vis["pass"], rep_vis',
    '# Exhaustive crop-frame index bounds check for every peak_i in 0..15 across all 7 assets',
    'for ak in specs.ASSET_ORDER:',
    '    for pk in range(16):',
    '        picks = pack_and_sheets._select_crop_frames(specs.ASSETS[ak], pk, 16)',
    '        assert len(picks) == 3, (ak, pk, picks)',
    '        idxs = [fi for _, fi in picks]',
    '        roles = [r for r, _ in picks]',
    '        assert len(set(idxs)) == 3 and len(set(roles)) == 3, (ak, pk, picks)',
    '        assert all(0 <= fi < 16 for fi in idxs), (ak, pk, picks)',
    '        assert pk in idxs, (ak, pk, picks)',
    `base = pathlib.Path(${JSON.stringify(tmpPosix)}) / "py_units"`,
    'src = base / "bake"; dst = base / "pack"',
    'recs = {}',
    'for asset_key in ("death_sunward_core", "death_chorus_ichor"):',
    '    ad = src / asset_key; ad.mkdir(parents=True, exist_ok=True)',
    '    for i in range(16):',
    '        rad = 0.28 + 0.44 * math.sin((i + 1) / 16.0 * math.pi)',
    '        al = np.clip(1.0 - (rr / max(rad, 0.05)) ** 2.2, 0.0, 1.0)',
    '        arr = np.zeros((tile, tile, 4), dtype=np.uint8)',
    '        arr[:, :, 0] = np.uint8(np.clip(245 * (al > 0.02), 0, 255))',
    '        arr[:, :, 1] = np.uint8(np.clip(175 * (al > 0.02), 0, 255))',
    '        arr[:, :, 2] = np.uint8(np.clip(85 * (al > 0.02), 0, 255))',
    '        arr[:, :, 3] = np.uint8(np.clip(al * 255, 0, 255))',
    '        Image.fromarray(arr, mode="RGBA").save(ad / f"lit_{i:02d}.png")',
    '        if asset_key == "death_chorus_ichor":',
    '            n_arr = np.full((tile, tile, 4), (128, 128, 255, 0), dtype=np.uint8)',
    '            n_arr[:, :, 3] = arr[:, :, 3]',
    '            Image.fromarray(n_arr, mode="RGBA").save(ad / f"normal_{i:02d}.png")',
    '            r_arr = np.full((tile, tile, 4), (40, 40, 40, 0), dtype=np.uint8)',
    '            r_arr[:, :, 3] = arr[:, :, 3]',
    '            Image.fromarray(r_arr, mode="RGBA").save(ad / f"roughness_{i:02d}.png")',
    '    recs[asset_key] = dict(asset=asset_key, mode="cpu-selftest", status="selftest_cpu", backend="CPU", device=["CPU"], resolution=24, noise_scale=0, tile=tile, samples=2)',
    '(src / "bake.json").write_text(json.dumps(dict(mode="cpu-selftest", status="selftest_cpu", records=recs), indent=2), encoding="utf-8")',
    'try:',
    '    pack_and_sheets.pack_all(src, base / "pack_unfiltered_should_fail", assets_arg="", allow_cpu_selftest=True)',
    '    raise AssertionError("unfiltered pack_all must fail when ASSET_ORDER is incomplete")',
    'except ValueError as exc:',
    '    assert "missing record in bake.json" in str(exc), str(exc)',
    'try:',
    '    pack_and_sheets.pack_all(src, base / "pack_bad_commit", assets_arg="death_sunward_core", allow_cpu_selftest=True, commit="not-a-sha")',
    '    raise AssertionError("invalid --commit must fail closed")',
    'except ValueError as exc:',
    '    assert "Invalid --commit" in str(exc), str(exc)',
    'sha_a = "aaaa111122223333444455556666777788889999"',
    'sha_b = "bbbb999988887777666655554444333322221111"',
    'man = pack_and_sheets.pack_all(src, dst, assets_arg="death_sunward_core,death_chorus_ichor", allow_cpu_selftest=True, commit=sha_a)',
    'man_b = pack_and_sheets.pack_all(src, base / "pack_b", assets_arg="death_sunward_core,death_chorus_ichor", allow_cpu_selftest=True, commit=sha_b)',
    'assert man["scope"] == "partial"',
    'assert man["source_commit"] == sha_a and man["rev_short"] == sha_a[:10]',
    'assert man["stage_tag"] == "raw_stage1"',
    'qrep = json.loads((dst / "quality_report.json").read_text(encoding="utf-8"))',
    'assert qrep["source_commit"] == sha_a and qrep["rev_short"] == sha_a[:10]',
    'assert man["gate_scope"] == "peak_anti_stub_pass"',
    'assert man["station_policy"]["included_in_fleet_clips"] is False',
    'assert "PARTIAL SUBSET (2/7 ASSETS)" in man["overview_sheet"]["heading"]',
    'assert "RAW STAGE 1" in man["overview_sheet"]["heading"] and f"rev {sha_a[:10]}" in man["overview_sheet"]["heading"]',
    'assert man["overview_sheet"]["height"] <= 720',
    'assert set(man["assets"]["death_chorus_ichor"]["files"].keys()) == {"color", "flow", "thickness", "normal", "roughness"}',
    'for k, info in man["assets"].items():',
    '    assert info["contact_strip"]["height"] <= 720',
    '    assert "RAW STAGE 1" in info["contact_strip"]["title"] and f"rev {sha_a[:10]}" in info["contact_strip"]["title"]',
    '    assert info["native_crops"]["sheet"]["height"] <= 720',
    '    assert "RAW STAGE 1" in info["native_crops"]["sheet"]["title"] and f"rev {sha_a[:10]}" in info["native_crops"]["sheet"]["title"]',
    '    assert len(info["native_crops"]["crops"]) == 3',
    '# Prove rev SHA is actually rendered into the header banner pixels of strip, crop sheet, and overview',
    'for rel_pair in (',
    '    (man["overview_sheet"]["path"], man_b["overview_sheet"]["path"]),',
    '    (man["assets"]["death_sunward_core"]["contact_strip"]["path"], man_b["assets"]["death_sunward_core"]["contact_strip"]["path"]),',
    '    (man["assets"]["death_sunward_core"]["native_crops"]["sheet"]["path"], man_b["assets"]["death_sunward_core"]["native_crops"]["sheet"]["path"]),',
    '):',
    '    im_a = np.array(Image.open(rel_pair[0]))[:62, :, :]',
    '    im_b = np.array(Image.open(rel_pair[1]))[:62, :, :]',
    '    assert not np.array_equal(im_a, im_b), f"Header banner pixels did not stamp revision SHA: {rel_pair}"',
    '# Codex regression: loose 1:1 crop PNGs must keep unscaled native tile pixels untouched AND stamp revision SHA in footer',
    'for role, cinfo_a in man["assets"]["death_sunward_core"]["native_crops"]["crops"].items():',
    '    cinfo_b = man_b["assets"]["death_sunward_core"]["native_crops"]["crops"][role]',
    '    assert "RAW STAGE 1" in cinfo_a["label"] and sha_a[:10] in cinfo_a["label"], cinfo_a',
    '    assert cinfo_a["tile_width"] == tile and cinfo_a["tile_height"] == tile and cinfo_a["height"] <= 720, cinfo_a',
    '    ca = np.array(Image.open(dst / "crops" / cinfo_a["file"]))',
    '    cb = np.array(Image.open(base / "pack_b" / "crops" / cinfo_b["file"]))',
    '    assert ca.shape == cb.shape and ca.shape[1] == tile and ca.shape[0] > tile, (ca.shape, cb.shape)',
    '    assert np.array_equal(ca[:tile, :, :], cb[:tile, :, :]), f"Loose crop tile pixels altered unexpectedly: {role}"',
    '    assert not np.array_equal(ca[tile:, :, :], cb[tile:, :, :]), f"Loose crop footer did not stamp rev SHA: {role}"',
    '# Default --commit omission falls back to git HEAD SHA',
    'man_git = pack_and_sheets.pack_all(src, base / "pack_git", assets_arg="death_sunward_core", allow_cpu_selftest=True)',
    'assert len(man_git["source_commit"]) >= 7 and len(man_git["rev_short"]) >= 7 and man_git["source_commit"] != "unknown"',
    '# Regression: 16-frame 512px PRODUCTION fixture whose peak frame is frame 15 MUST pass gate and pack cleanly via CLI exit 0!',
    'p15_src = base / "bake_peak15"; p15_dst = base / "pack_peak15"',
    'ad15 = p15_src / "death_sunward_core"; ad15.mkdir(parents=True, exist_ok=True)',
    't512 = 512',
    'yy5, xx5 = np.indices((t512, t512))',
    'c5 = (t512 - 1) * 0.5',
    'rr5 = np.hypot(xx5 - c5, yy5 - c5) / (t512 * 0.5)',
    'for i in range(16):',
    '    # Monotonically expanding fireball peaking cleanly on final frame 15 (bbox ~78%, border alpha 0)',
    '    rad = 0.14 + (0.64 * i / 15.0)',
    '    al = np.clip(1.0 - (rr5 / rad) ** 3.2, 0.0, 1.0)',
    '    al[rr5 > min(rad, 0.78)] = 0.0',
    '    arr = np.zeros((t512, t512, 4), dtype=np.uint8)',
    '    arr[:, :, 0] = np.uint8(np.clip(250 * (al > 0.02), 0, 255))',
    '    arr[:, :, 1] = np.uint8(np.clip((185 - 3 * i) * (al > 0.02), 0, 255))',
    '    arr[:, :, 2] = np.uint8(np.clip(85 * (al > 0.02), 0, 255))',
    '    arr[:, :, 3] = np.uint8(np.clip(al * 255, 0, 255))',
    '    Image.fromarray(arr, mode="RGBA").save(ad15 / f"lit_{i:02d}.png")',
    '(p15_src / "bake.json").write_text(json.dumps(dict(',
    '    mode="optix-full", status="baked_gpu",',
    '    records={"death_sunward_core": dict(asset="death_sunward_core", mode="optix-full", status="baked_gpu", backend="OPTIX", device=["NVIDIA GeForce RTX 5080"], resolution=192, noise_scale=2, tile=t512, samples=48)}',
    '), indent=2), encoding="utf-8")',
    `cli = subprocess.run([sys.executable, "-B", ${JSON.stringify(packPyPosix)}, str(p15_src), str(p15_dst), "--commit", sha_a, "--assets", "death_sunward_core"], capture_output=True, text=True)`,
    'assert cli.returncode == 0, f"peak-15 512px CLI pack failed ({cli.returncode}): {cli.stdout}\\n{cli.stderr}"',
    'm15 = json.loads((p15_dst / "bake_manifest.json").read_text(encoding="utf-8"))',
    'a15 = m15["assets"]["death_sunward_core"]',
    'assert a15["peak_frame"] == 15, a15["peak_frame"]',
    'assert 2 <= a15["hero_frame"] <= 11, a15["hero_frame"]',
    'crop_frames = [v["frame"] for v in a15["native_crops"]["crops"].values()]',
    'assert len(crop_frames) == 3 and len(set(crop_frames)) == 3 and a15["hero_frame"] in crop_frames and all(0 <= f <= 15 for f in crop_frames), a15["native_crops"]',
    'assert a15["native_crops"]["sheet"]["height"] <= 720 and a15["contact_strip"]["height"] <= 720 and m15["overview_sheet"]["height"] <= 720',
    'assert m15["source_commit"] == sha_a and f"rev {sha_a[:10]}" in a15["native_crops"]["sheet"]["title"]',
    '# Hero drama regression: blazing mid-detonation blast MUST beat larger cold dark grey smoke on f14..f15',
    'cooling_frames = []',
    'for i in range(16):',
    '    rad = 0.22 + 0.54 * (i / 15.0)',
    '    al = np.clip(1.0 - (rr / max(rad, 0.05)) ** 2.6, 0.0, 1.0)',
    '    al[rr > min(rad, 0.78)] = 0.0',
    '    arr = np.zeros((tile, tile, 4), dtype=np.uint8)',
    '    heat = max(0.0, 1.0 - max(0, i - 5) / 6.0)',
    '    arr[:, :, 0] = np.uint8(np.clip((48 + 202 * heat) * (al > 0.02), 0, 255))',
    '    arr[:, :, 1] = np.uint8(np.clip((46 + 150 * heat) * (al > 0.02), 0, 255))',
    '    arr[:, :, 2] = np.uint8(np.clip((50 + 60 * heat) * (al > 0.02), 0, 255))',
    '    arr[:, :, 3] = np.uint8(np.clip(al * 255, 0, 255))',
    '    cooling_frames.append(arr)',
    'rep_cool = quality_gate.evaluate_asset_frames("death_sunward_core", cooling_frames, allow_cpu_selftest=True)',
    'assert rep_cool["pass"] and rep_cool["peak_frame"] == 15 and 3 <= rep_cool["hero_frame"] <= 7, rep_cool',
    '# Full 7/7 unfiltered pack',
    'for asset_key in specs.ASSET_ORDER:',
    '    if asset_key in recs: continue',
    '    ad = src / asset_key; ad.mkdir(parents=True, exist_ok=True)',
    '    for i in range(16):',
    '        rad = 0.28 + 0.44 * math.sin((i + 1) / 16.0 * math.pi)',
    '        al = np.clip(1.0 - (rr / max(rad, 0.05)) ** 2.2, 0.0, 1.0)',
    '        arr = np.zeros((tile, tile, 4), dtype=np.uint8)',
    '        arr[:, :, 0] = np.uint8(np.clip(245 * (al > 0.02), 0, 255))',
    '        arr[:, :, 1] = np.uint8(np.clip(175 * (al > 0.02), 0, 255))',
    '        arr[:, :, 2] = np.uint8(np.clip(85 * (al > 0.02), 0, 255))',
    '        arr[:, :, 3] = np.uint8(np.clip(al * 255, 0, 255))',
    '        Image.fromarray(arr, mode="RGBA").save(ad / f"lit_{i:02d}.png")',
    '        if "normal" in specs.ASSETS[asset_key]["channels"]:',
    '            n_arr = np.full((tile, tile, 4), (128, 128, 255, 0), dtype=np.uint8); n_arr[:, :, 3] = arr[:, :, 3]',
    '            Image.fromarray(n_arr, mode="RGBA").save(ad / f"normal_{i:02d}.png")',
    '        if "roughness" in specs.ASSETS[asset_key]["channels"]:',
    '            r_arr = np.full((tile, tile, 4), (40, 40, 40, 0), dtype=np.uint8); r_arr[:, :, 3] = arr[:, :, 3]',
    '            Image.fromarray(r_arr, mode="RGBA").save(ad / f"roughness_{i:02d}.png")',
    '    recs[asset_key] = dict(asset=asset_key, mode="cpu-selftest", status="selftest_cpu", backend="CPU", device=["CPU"], resolution=24, noise_scale=0, tile=tile, samples=2)',
    '(src / "bake.json").write_text(json.dumps(dict(mode="cpu-selftest", status="selftest_cpu", records=recs), indent=2), encoding="utf-8")',
    'full_man = pack_and_sheets.pack_all(src, base / "pack_full", assets_arg="", allow_cpu_selftest=True, commit=sha_a)',
    'assert full_man["scope"] == "full" and len(full_man["assets"]) == 7',
    'assert "ALL 6 FACTION DEATH PEAK FRAMES (7/7 ASSETS)" in full_man["overview_sheet"]["heading"]',
    'assert "RAW STAGE 1" in full_man["overview_sheet"]["heading"] and f"rev {sha_a[:10]}" in full_man["overview_sheet"]["heading"]',
    'print("PY_UNIT_OK")',
  ].join('\n');

  const pyRes = spawnSync(pyExe, ['-B', '-c', pyCheck], {
    cwd: ROOT,
    encoding: 'utf8',
    windowsHide: true,
    env: { ...process.env, PC_RUNNER_TEST: '1', PC_GPU_MODE: 'none', PYTHONDONTWRITEBYTECODE: '1', TEMP: tmpRoot, TMP: tmpRoot },
    timeout: 90000,
  });
  if (pyRes.status !== 0 || !(pyRes.stdout || '').includes('PY_UNIT_OK')) {
    console.error(pyRes.stdout || '');
    console.error(pyRes.stderr || '');
    throw new Error(`Python unit checks failed (exit ${pyRes.status})`);
  }
  pass('Python compile + specs + anti-stub/hidden-RGB gate + peak-15 512px CLI pack + rev-stamp checks');

  // 4. Live Blender 4.5 CPU selftest when Blender is present on this host (Windows PC).
  const blenderExe = findBlender();
  if (blenderExe) {
    const blRes = spawnSync(blenderExe, ['-b', '--python-exit-code', '1', '-P', SELFTEST_PY], {
      cwd: ROOT,
      encoding: 'utf8',
      windowsHide: true,
      env: { ...process.env, PC_RUNNER_TEST: '1', PC_GPU_MODE: 'none', PYTHONDONTWRITEBYTECODE: '1', TEMP: tmpRoot, TMP: tmpRoot },
      timeout: 180000,
    });
    if (blRes.status !== 0 || !(blRes.stdout || '').includes('PASS selftest_3562:')) {
      console.error(blRes.stdout || '');
      console.error(blRes.stderr || '');
      throw new Error(`Blender selftest_3562.py failed (exit ${blRes.status})`);
    }
    const summaryLine = (blRes.stdout || '').split(/\r?\n/).find(l => l.startsWith('PASS selftest_3562:'));
    pass('Blender 4.5 live CPU selftest (' + summaryLine + ')');
  } else {
    console.log('NOTE: Blender 4.5 not installed on this host; pure-Python, quality gate, packer, and bat lint checks passed');
  }
} finally {
  fs.rmSync(tmpRoot, { recursive: true, force: true });
}

console.log(`PASS death_pick_a_3562_tests: ${passed} check groups passed`);
