'use strict';
// Issue 3563 Workstream 2 (Stage 1): CI & isolated TEMP verification for combat_vfx_3563 builders,
// anti-stub provenance/framing gate, full-vs-subset pack scope, staged RTX 5080 job bat, and
// live Blender 4.5 CPU selftest (64px samples=2 in TEMP, PC_RUNNER_TEST=1, PC_GPU_MODE=none).
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const ROOT = path.resolve(__dirname, '../../..');
const VFX_DIR = path.join(ROOT, 'tools', 'blender', 'vfx', 'combat_vfx_3563');
const BAT_PATH = path.join(ROOT, 'tools', 'pc', 'jobs', 'NEON3563_COMBAT_FLIPBOOKS.bat');
const SELFTEST_PY = path.join(VFX_DIR, 'selftest_3563.py');
const jobBatLint = require('./job_bat_lint.js');
const soloStepsLint = require(path.join(ROOT, 'tools', 'pc', 'solo_steps_lint.js'));
const gpuQueue = require(path.join(ROOT, 'tools', 'pc', 'gpu_queue.js'));
const gpuSlots = require(path.join(ROOT, 'tools', 'pc', 'gpu_slots.js'));
const pcEphemeralLint = require('./pc_ephemeral_lint.js');

const TEST_ENV = {
  ...process.env,
  PC_RUNNER_TEST: '1',
  PC_GPU_MODE: 'none',
  PYTHONDONTWRITEBYTECODE: '1',
};

const ASSET_ORDER = [
  'wpn_impact_kinetic_core',
  'wpn_impact_energy_core',
  'wpn_muzzle_flash_heavy',
  'wpn_trail_exhaust_plume',
  'heavy_hit_breach_plume',
  'shield_impact_ripple',
  'shield_break_shatter',
];

let passed = 0;
let failed = 0;

function check(label, fn) {
  try {
    fn();
    passed++;
    console.log('PASS ' + label);
  } catch (err) {
    failed++;
    console.error('FAIL ' + label + ': ' + (err && err.message ? err.message : String(err)));
  }
}

function findBlenderExe() {
  const candidates = [];
  if (process.env.BLENDER_EXE) candidates.push(process.env.BLENDER_EXE);
  const home = process.env.USERPROFILE || os.homedir();
  const vtBlender = path.join(home, 'Downloads', 'voidsworn_test', 'blender');
  if (fs.existsSync(vtBlender)) {
    try {
      for (const entry of fs.readdirSync(vtBlender, { withFileTypes: true })) {
        if (entry.isDirectory()) {
          const exe = path.join(vtBlender, entry.name, 'blender.exe');
          if (fs.existsSync(exe)) candidates.push(exe);
        }
      }
    } catch {
      // Ignore unreadable directories.
    }
  }
  candidates.push('C:\\Program Files\\Blender Foundation\\Blender 4.5\\blender.exe');
  for (const cand of candidates) {
    if (cand && fs.existsSync(cand)) return cand;
  }
  const probe = spawnSync(process.platform === 'win32' ? 'where.exe' : 'which', ['blender'], {
    encoding: 'utf8',
    windowsHide: true,
    timeout: 5000,
  });
  if (!probe.error && probe.status === 0) {
    const first = (probe.stdout || '').split(/\r?\n/).map(s => s.trim()).find(Boolean);
    if (first && fs.existsSync(first)) return first;
  }
  return null;
}

function findPythonWithPil(blenderExe) {
  const candidates = [];
  if (blenderExe) {
    const bDir = path.dirname(blenderExe);
    const bundled = path.join(bDir, '4.5', 'python', 'bin', process.platform === 'win32' ? 'python.exe' : 'python3');
    if (fs.existsSync(bundled)) candidates.push(bundled);
  }
  candidates.push(process.platform === 'win32' ? 'python' : 'python3', 'python');
  for (const exe of candidates) {
    const r = spawnSync(exe, ['-c', 'import PIL, numpy; print("OK")'], {
      env: TEST_ENV,
      encoding: 'utf8',
      windowsHide: true,
      timeout: 15000,
    });
    if (!r.error && r.status === 0 && (r.stdout || '').includes('OK')) {
      return exe;
    }
  }
  return null;
}

function runPython(pyExe, code, extraArgs = []) {
  const r = spawnSync(pyExe, ['-B', '-c', code, ...extraArgs], {
    cwd: ROOT,
    env: TEST_ENV,
    encoding: 'utf8',
    windowsHide: true,
    maxBuffer: 32 * 1024 * 1024,
    timeout: 60000,
  });
  assert.ifError(r.error);
  return { status: r.status, stdout: r.stdout || '', stderr: r.stderr || '' };
}

const blenderExe = findBlenderExe();
const pyExe = findPythonWithPil(blenderExe);

// ------------------------------------------------------------------ 1. Python syntax, dash hygiene, and static code standards
check('all combat_vfx_3563 Python modules compile cleanly and follow O(1)/addon/dash standards', () => {
  assert.ok(pyExe, 'Python with PIL and numpy is required for combat_vfx_3563 tests');
  const pyFiles = fs.readdirSync(VFX_DIR).filter(f => f.endsWith('.py')).sort();
  assert.ok(pyFiles.length >= 9, `expected >= 9 python modules in combat_vfx_3563, got ${pyFiles.length}`);

  const astAuditScript = [
    'import ast, py_compile, sys',
    'for p in sys.argv[1:]:',
    '    py_compile.compile(p, doraise=True)',
    '    tree = ast.parse(open(p, encoding="utf-8").read(), filename=p)',
    '    for node in ast.walk(tree):',
    '        if isinstance(node, ast.Call):',
    '            fn = node.func',
    '            name = fn.attr if isinstance(fn, ast.Attribute) else (fn.id if isinstance(fn, ast.Name) else "")',
    '            if name in ("purge_unused_data", "orphans_purge"):',
    '                raise AssertionError(f"{p}:{node.lineno} calls forbidden global purge {name}()")',
    '        if isinstance(node, (ast.For, ast.While)):',
    '            for sub in ast.walk(node):',
    '                if isinstance(sub, (ast.Import, ast.ImportFrom)):',
    '                    raise AssertionError(f"{p}:{sub.lineno} has inline import inside loop")',
    'print("COMPILED_AND_AUDITED", len(sys.argv) - 1)',
  ].join('\n');
  const fullPaths = pyFiles.map(f => path.join(VFX_DIR, f));
  const res = runPython(pyExe, astAuditScript, fullPaths);
  assert.equal(res.status, 0, 'py_compile / AST audit failed:\n' + res.stdout + res.stderr);

  const allCheckedFiles = [...fullPaths, BAT_PATH, __filename];
  const badDashes = /[\u2014\u2013]/;
  for (const file of allCheckedFiles) {
    const raw = fs.readFileSync(file, 'utf8');
    assert.equal(badDashes.test(raw), false, `em/en dash found in ${path.relative(ROOT, file)}`);
  }

  for (const file of fullPaths) {
    const src = fs.readFileSync(file, 'utf8');
    const base = path.basename(file);
    assert.equal(/\baddons\s*\[\s*["']cycles["']\s*\]/.test(src), false, `${base} must use addons.get("cycles") safely`);
    if (base !== 'selftest_3563.py') {
      assert.equal(/godot\/fx\/atlases/.test(src), false, `${base} must not touch live godot/fx/atlases in Stage 1`);
    }
  }
});

// ------------------------------------------------------------------ 2. Staged PC GPU job bat lint & immutable folder contract
check('NEON3563_COMBAT_FLIPBOOKS.bat passes job_bat_lint, solo_steps_lint, CRLF/BOM, and immutable folder contract', () => {
  const buf = fs.readFileSync(BAT_PATH);
  assert.equal(buf[0] === 0xef && buf[1] === 0xbb && buf[2] === 0xbf, false, 'bat must be BOM-free');
  const text = buf.toString('utf8');
  assert.equal(/(?<!\r)\n/.test(text), false, 'bat must have CRLF line endings only');

  const lines = text.split('\r\n');
  assert.equal(lines[0], '@echo off', 'line 1 must be @echo off');
  assert.equal(lines[1], 'rem PC_GPU_QUEUE=staged 2 8', 'line 2 must be rem PC_GPU_QUEUE=staged 2 8');

  const jbl = jobBatLint.lintFiles([BAT_PATH], { preQueue: true, runSoloSteps: true });
  assert.deepEqual(jbl.problems, [], 'job_bat_lint reported problems:\n' + jbl.problems.join('\n'));

  const ssl = soloStepsLint.lintFiles([BAT_PATH]);
  assert.deepEqual(ssl, [], 'solo_steps_lint reported problems:\n' + ssl.join('\n'));

  const eph = pcEphemeralLint.lintText(text, 'tools/pc/jobs/NEON3563_COMBAT_FLIPBOOKS.bat');
  assert.deepEqual(eph, [], 'pc_ephemeral_lint reported warnings:\n' + eph.join('\n'));

  // Verify GPU queue header matches Blender's default shared VRAM booking (2 GiB RAM / 8 GiB VRAM, no conflicting PC_GPU_WEIGHT override).
  const qSpec = gpuQueue.queueSpec(text, 'NEON3563_COMBAT_FLIPBOOKS.bat');
  assert.ok(qSpec, 'queueSpec must parse rem PC_GPU_QUEUE line');
  assert.equal(qSpec.mode, 'staged', 'queueSpec mode must be staged');
  assert.equal(qSpec.needs.ram, 2, 'queueSpec needs.ram must be 2');
  assert.equal(qSpec.needs.vram, 8, 'queueSpec needs.vram must be 8');
  const blenderNeeds = gpuSlots.needsFor('blender', 2);
  assert.equal(qSpec.needs.vram, blenderNeeds.vram, 'staged queue VRAM must match Blender weight 2 default');

  assert.match(text, /opus_job_head\.bat/i, 'must use tools_live opus_job_head.bat');
  assert.match(text, /set "PC_GPU_MODE=none"/i, 'must set PC_GPU_MODE=none for CPU sim and pack steps');
  assert.match(text, /set "PC_GPU_MODE=shared"/i, 'must set PC_GPU_MODE=shared for GPU render step');
  assert.equal(/set "PC_GPU_WEIGHT=/i.test(text), false, 'must NOT set conflicting PC_GPU_WEIGHT override');
  assert.match(text, /set "PC_GPU_SHARED_WHY=.+"/i, 'must declare PC_GPU_SHARED_WHY');
  assert.match(text, /import PIL, numpy/i, 'must preflight PIL and numpy before checkout/sim/render');
  assert.match(text, /voidsworn-run-/i, 'must isolate Mantaflow/render bake scratch in owned TEMP voidsworn-run-* folder');
  assert.match(text, /scratch_done\.ps1/i, 'must clean TEMP bake scratch via scratch_done.ps1');
  assert.match(
    text,
    /set "RUN_SCRATCH="\r\ncall :bake %PIN_NEW%\r\nset "BAKE_RC=%ERRORLEVEL%"\r\ncall "%HEAD%" tail\r\nset "TAIL_RC=%ERRORLEVEL%"\r\nset "FINAL_RC=%TAIL_RC%"\r\nif not "%BAKE_RC%"=="0" set "FINAL_RC=%BAKE_RC%"\r\ncall :finalize_scratch %FINAL_RC%\r\nexit \/b %FINAL_RC%/i,
    'must clear RUN_SCRATCH before :bake and finalize scratch after head tail using FINAL_RC'
  );
  assert.match(text, /scratch_%OJ_LEAF%\.txt/i, 'must log post-tail scratch cleanup outside OJ_OUT');
  assert.doesNotMatch(text, /scratch_done\.ps1[^\r\n]*%OJ_ST%/i, 'must not log post-tail scratch cleanup into OJ_OUT\\status.txt');
  assert.match(text, /set "B=%RUN_SCRATCH%\\bake"/i, 'must keep bake scratch under RUN_SCRATCH outside OJ_OUT');
  assert.equal(/set "B=%OJ_OUT%\\bake"/i.test(text), false, 'must NOT place bake scratch under OJ_OUT');
  assert.match(
    text,
    /set "BOARD_ROOT=%VT%\\board\\combat_vfx_3563_stage1"/i,
    'must target board\\combat_vfx_3563_stage1'
  );
  assert.match(
    text,
    /set "BOARD_RUN=%BOARD_ROOT%\\runs\\%OJ_LEAF%"/i,
    'must copy only into immutable runs\\%OJ_LEAF% folder'
  );
  assert.match(
    text,
    /\[IO\.File\]::Replace\(\$tmp,\s*\$dst,\s*\[NullString\]::Value\)/i,
    'must atomically replace latest_run.txt via IO.File::Replace'
  );
  assert.match(
    text,
    /call "%JW%" fail "failed to atomically update latest_run\.txt pointer to %BOARD_RUN%"/i,
    'must fail closed through job_wrap if latest_run.txt update fails'
  );
  // Zero shared-latest overlay copies!
  const copyLines = lines.filter(l => /%JW%"\s+copy\b|\brobocopy\b/i.test(l) && !/^\s*rem\b/i.test(l));
  assert.equal(copyLines.length, 1, 'expected exactly one copy command (immutable run folder only)');
  assert.equal(/\\latest\b/i.test(copyLines[0]), false, 'must NOT overlay onto a shared latest folder');

  // Artoo launcher check: spaced subset with a Mantaflow asset after the comma normalizes once for both NEED_SIM and ASSET_ARG.
  assert.match(text, /set "ASSET_ARG=--assets %ASSETS_NORM%"/i, 'must forward normalized space-free ASSETS_NORM');
  if (process.platform === 'win32') {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'bat3563-norm-'));
    try {
      const fakeHead = path.join(tmpDir, 'fake_head.bat');
      fs.writeFileSync(
        fakeHead,
        '@echo off\r\nif /i "%~1"=="init" (echo CAPTURED NEED_SIM=%NEED_SIM% ASSET_ARG=%ASSET_ARG% & exit /b 99)\r\nexit /b 99\r\n',
        'utf8'
      );
      const pin = '0'.repeat(40);
      const runBat = subset => spawnSync(
        process.env.ComSpec || 'cmd.exe',
        ['/d', '/c', BAT_PATH, pin, subset],
        {
          cwd: tmpDir,
          env: { ...TEST_ENV, OPUS_JOB_HEAD_PREMERGE: '1', OPUS_JOB_HEAD: fakeHead },
          encoding: 'utf8',
          windowsHide: true,
          timeout: 30000,
        }
      );
      const rSim = runBat('wpn_impact_kinetic_core, heavy_hit_breach_plume');
      assert.equal(rSim.status, 99, 'spaced Mantaflow subset should reach head init:\n' + rSim.stdout + rSim.stderr);
      assert.match(
        rSim.stdout,
        /CAPTURED NEED_SIM=1 ASSET_ARG=--assets wpn_impact_kinetic_core,heavy_hit_breach_plume/,
        'spaced Mantaflow subset must set NEED_SIM=1 and trimmed space-free ASSET_ARG:\n' + rSim.stdout
      );
      const rNoSim = runBat('wpn_impact_kinetic_core, shield_impact_ripple');
      assert.equal(rNoSim.status, 99, 'spaced non-sim subset should reach head init:\n' + rNoSim.stdout + rNoSim.stderr);
      assert.match(
        rNoSim.stdout,
        /CAPTURED NEED_SIM=0 ASSET_ARG=--assets wpn_impact_kinetic_core,shield_impact_ripple/,
        'spaced non-sim subset must set NEED_SIM=0 and trimmed space-free ASSET_ARG:\n' + rNoSim.stdout
      );
      const rBad = runBat('wpn_impact_kinetic_core, bogus_asset');
      assert.equal(rBad.status, 2, 'invalid asset in spaced subset must exit 2:\n' + rBad.stdout + rBad.stderr);

      // Unquoted CSV subset across multiple cmd args must also normalize cleanly.
      const rUnquoted = spawnSync(
        process.env.ComSpec || 'cmd.exe',
        ['/d', '/c', BAT_PATH, pin, 'wpn_impact_kinetic_core,', 'heavy_hit_breach_plume'],
        {
          cwd: tmpDir,
          env: { ...TEST_ENV, OPUS_JOB_HEAD_PREMERGE: '1', OPUS_JOB_HEAD: fakeHead },
          encoding: 'utf8',
          windowsHide: true,
          timeout: 30000,
        }
      );
      assert.equal(rUnquoted.status, 99, 'unquoted multi-arg subset should reach head init:\n' + rUnquoted.stdout + rUnquoted.stderr);
      assert.match(
        rUnquoted.stdout,
        /CAPTURED NEED_SIM=1 ASSET_ARG=--assets wpn_impact_kinetic_core,heavy_hit_breach_plume/,
        'unquoted multi-arg subset must collect all args:\n' + rUnquoted.stdout
      );

      // Full-head launcher checks: PIL+numpy preflight failure, TEMP scratch isolation + cleanup, and atomic latest_run.txt fail-closed.
      const fakeVt = path.join(tmpDir, 'fake_vt');
      const fakeRepo = path.join(tmpDir, 'fake_repo');
      const fakeOut = path.join(tmpDir, 'fake_out');
      const fakeTemp = path.join(tmpDir, 'fake_temp');
      const boardRoot = path.join(fakeVt, 'board', 'combat_vfx_3563_stage1');
      fs.mkdirSync(path.join(fakeRepo, 'tools', 'blender', 'vfx', 'combat_vfx_3563'), { recursive: true });
      fs.writeFileSync(path.join(fakeRepo, 'tools', 'blender', 'vfx', 'combat_vfx_3563', 'bake_combat_vfx.py'), '# stub\n', 'utf8');
      fs.mkdirSync(path.join(fakeRepo, 'tools', 'pc'), { recursive: true });
      fs.copyFileSync(path.join(ROOT, 'tools', 'pc', 'scratch_done.ps1'), path.join(fakeRepo, 'tools', 'pc', 'scratch_done.ps1'));
      fs.mkdirSync(path.join(fakeOut, 'pack'), { recursive: true });
      fs.mkdirSync(fakeTemp, { recursive: true });
      fs.mkdirSync(path.join(boardRoot, 'runs'), { recursive: true });
      const ptrPath = path.join(boardRoot, 'latest_run.txt');
      fs.writeFileSync(ptrPath, 'C:\\old_run\\kept\r\n', 'utf8');

      const fakeJwLog = path.join(tmpDir, 'jw_log.txt');
      const fakeJw = path.join(tmpDir, 'fake_jw.bat');
      fs.writeFileSync(
        fakeJw,
        [
          '@echo off',
          '>> "' + fakeJwLog + '" echo JW %1 %2 %3 B=%B%',
          'if /i "%~1"=="run" goto :jw_run',
          'if /i "%~1"=="copy" goto :jw_copy',
          'exit /b 0',
          ':jw_run',
          'if defined FAKE_JW_RENDER_EXIT if /i "%JW_STEP%"=="combat vfx Cycles render GPU" exit /b %FAKE_JW_RENDER_EXIT%',
          'if defined JW_EXPECT powershell.exe -NoProfile -Command "$ErrorActionPreference = \'Stop\'; foreach ($p in ($env:JW_EXPECT -split \';\')) { if (-not $p) { continue }; $d = Split-Path -Parent $p; if ($d) { $null = New-Item -ItemType Directory -Force -Path $d }; [IO.File]::WriteAllText($p, \'{\\"ok\\":true}\') }"',
          'exit /b %ERRORLEVEL%',
          ':jw_copy',
          'set "ARG_SRC=%~2"',
          'set "ARG_DST=%~3"',
          'if exist "%~2" powershell.exe -NoProfile -Command "$ErrorActionPreference = \'Stop\'; $null = New-Item -ItemType Directory -Force -Path $env:ARG_DST; Copy-Item -Path (Join-Path $env:ARG_SRC \'*\') -Destination $env:ARG_DST -Recurse -Force"',
          'exit /b %ERRORLEVEL%',
        ].join('\r\n') + '\r\n',
        'utf8'
      );
      const statusPath = path.join(fakeOut, 'status.txt');
      const clearTempScratches = () => {
        for (const f of fs.readdirSync(fakeTemp)) {
          fs.rmSync(path.join(fakeTemp, f), { recursive: true, force: true });
        }
      };
      const writeFullHead = (headPath, leaf, pilExe) => {
        fs.writeFileSync(
          headPath,
          [
            '@echo off',
            'if /i "%~1"=="init" (',
            '  set "JW=' + fakeJw + '"',
            '  set "JW_TOOLS=' + path.join(ROOT, 'tools', 'pc') + '"',
            '  set "JW_BLENDER=cmd"',
            '  set "JW_PIL=' + pilExe + '"',
            '  set "OJ_REPO=' + fakeRepo + '"',
            '  set "OJ_OUT=' + fakeOut + '"',
            '  set "OJ_ST=' + statusPath + '"',
            '  set "OJ_LEAF=' + leaf + '"',
            '  set "VT=' + fakeVt + '"',
            '  exit /b 0',
            ')',
            'if /i "%~1"=="checkout" (',
            '  >> "' + fakeJwLog + '" echo HEAD_CHECKOUT %2 %3',
            '  exit /b 0',
            ')',
            'if /i "%~1"=="tail" (',
            '  >> "' + fakeJwLog + '" echo HEAD_TAIL',
            '  if defined FAKE_TAIL_EXIT exit /b %FAKE_TAIL_EXIT%',
            '  findstr /b /c:"JW fail " "' + fakeJwLog + '" >nul 2>&1 && exit /b 1',
            '  exit /b 0',
            ')',
            'exit /b 0',
          ].join('\r\n') + '\r\n',
          'utf8'
        );
      };

      const pauseFile = path.join(tmpDir, 'no_pause.txt');
      // Negative preflight test: broken JW_PIL must fail closed BEFORE checkout or any sim/render step.
      const fakeBadPilHead = path.join(tmpDir, 'fake_bad_pil_head.bat');
      writeFullHead(fakeBadPilHead, 'run_leaf_bad_pil', process.execPath);
      const rBadPil = spawnSync(
        process.env.ComSpec || 'cmd.exe',
        ['/d', '/c', BAT_PATH, pin, 'wpn_impact_kinetic_core'],
        {
          cwd: tmpDir,
          env: { ...TEST_ENV, TEMP: fakeTemp, TMP: fakeTemp, PC_CLEANUP_PAUSE_FILE: pauseFile, OPUS_JOB_HEAD_PREMERGE: '1', OPUS_JOB_HEAD: fakeBadPilHead },
          encoding: 'utf8',
          windowsHide: true,
          timeout: 30000,
        }
      );
      const jwLogBadPil = fs.readFileSync(fakeJwLog, 'utf8');
      assert.notEqual(rBadPil.status, 0, 'broken JW_PIL preflight must exit nonzero:\n' + jwLogBadPil);
      assert.match(jwLogBadPil, /JW fail "preflight: JW_PIL missing PIL or numpy, see preflight_py\.txt"/, 'must fail via job_wrap preflight:\n' + jwLogBadPil);
      assert.doesNotMatch(jwLogBadPil, /HEAD_CHECKOUT|JW run/, 'preflight failure must stop before checkout or sim/render:\n' + jwLogBadPil);
      assert.ok(fs.existsSync(path.join(fakeOut, 'preflight_py.txt')), 'must write preflight_py.txt');
      fs.unlinkSync(fakeJwLog);

      const fakeFullHead = path.join(tmpDir, 'fake_full_head.bat');
      writeFullHead(fakeFullHead, 'run_leaf_ro_test', pyExe);
      spawnSync('attrib', ['+R', ptrPath], { windowsHide: true });
      try {
        const rRo = spawnSync(
          process.env.ComSpec || 'cmd.exe',
          ['/d', '/c', BAT_PATH, pin, 'wpn_impact_kinetic_core'],
          {
            cwd: tmpDir,
            env: { ...TEST_ENV, TEMP: fakeTemp, TMP: fakeTemp, PC_CLEANUP_PAUSE_FILE: pauseFile, OPUS_JOB_HEAD_PREMERGE: '1', OPUS_JOB_HEAD: fakeFullHead },
            encoding: 'utf8',
            windowsHide: true,
            timeout: 30000,
          }
        );
        const jwLogRo = fs.readFileSync(fakeJwLog, 'utf8');
        assert.notEqual(rRo.status, 0, 'read-only latest_run.txt must exit nonzero:\n' + rRo.stdout + rRo.stderr + jwLogRo);
        assert.match(jwLogRo, /JW fail "failed to atomically update latest_run\.txt pointer/, 'must record job_wrap fail:\n' + jwLogRo);
        assert.doesNotMatch(jwLogRo, /JW note "Stage 1 immutable run published/, 'must not announce publish on pointer failure:\n' + jwLogRo);
        assert.equal(fs.readFileSync(ptrPath, 'utf8').trim(), 'C:\\old_run\\kept', 'old pointer must stay intact');
        const leftoverTmps = fs.readdirSync(boardRoot).filter(f => f.endsWith('.tmp'));
        assert.deepEqual(leftoverTmps, [], 'failed pointer update must clean up temp files');
        assert.equal(fs.existsSync(path.join(fakeOut, 'bake')), false, 'bake scratch must stay outside OJ_OUT');
        const failedScratches = fs.readdirSync(fakeTemp).filter(f => f.startsWith('voidsworn-run-'));
        assert.equal(failedScratches.length, 1, 'failed run should keep newest voidsworn-run scratch under TEMP for a day');
        assert.ok(
          fs.existsSync(path.join(fakeTemp, failedScratches[0], '.voidsworn-run-failed')),
          'failed scratch must be tagged with .voidsworn-run-failed'
        );
      } finally {
        spawnSync('attrib', ['-R', ptrPath], { windowsHide: true });
      }
      // Writable pointer succeeds, runs with bake scratch under TEMP, removes PASS scratch via scratch_done.ps1, and updates latest_run.txt atomically.
      fs.unlinkSync(fakeJwLog);
      clearTempScratches();
      fs.writeFileSync(statusPath, 'TAIL_FROZEN\r\n', 'utf8');
      writeFullHead(fakeFullHead, 'run_leaf_ok_test', pyExe);
      const rOk = spawnSync(
        process.env.ComSpec || 'cmd.exe',
        ['/d', '/c', BAT_PATH, pin, 'wpn_impact_kinetic_core'],
        {
          cwd: tmpDir,
          env: { ...TEST_ENV, TEMP: fakeTemp, TMP: fakeTemp, PC_CLEANUP_PAUSE_FILE: pauseFile, OPUS_JOB_HEAD_PREMERGE: '1', OPUS_JOB_HEAD: fakeFullHead },
          encoding: 'utf8',
          windowsHide: true,
          timeout: 30000,
        }
      );
      const jwLogOk = fs.readFileSync(fakeJwLog, 'utf8');
      assert.equal(rOk.status, 0, 'writable latest_run.txt should succeed:\n' + rOk.stdout + rOk.stderr + jwLogOk);
      assert.match(jwLogOk, /JW note "Stage 1 immutable run published/, 'must record publish note on success:\n' + jwLogOk);
      assert.match(
        jwLogOk,
        new RegExp('B=' + fakeTemp.replace(/[.*+?^${}()|[\]\\]/g, '\\$&') + '\\\\voidsworn-run-[0-9a-f]{32}\\\\bake', 'i'),
        'bake scratch B must be under TEMP\\voidsworn-run-<32hex>\\bake:\n' + jwLogOk
      );
      assert.equal(fs.existsSync(path.join(fakeOut, 'bake')), false, 'PASS run must never create bake scratch under OJ_OUT');
      assert.deepEqual(
        fs.readdirSync(fakeTemp).filter(f => f.startsWith('voidsworn-run-')),
        [],
        'scratch_done.ps1 must remove PASS voidsworn-run-* scratch folder under TEMP'
      );
      const okScratchLog = fs.readFileSync(path.join(tmpDir, 'scratch_run_leaf_ok_test.txt'), 'utf8');
      assert.match(okScratchLog, /job scratch removed after PASS:/i, 'clean pass must log scratch removal outside OJ_OUT:\n' + okScratchLog);
      assert.equal(
        fs.readFileSync(statusPath, 'utf8'),
        'TAIL_FROZEN\r\n',
        'clean pass post-tail scratch cleanup must leave OJ_OUT\\status.txt untouched'
      );
      assert.match(fs.readFileSync(path.join(fakeOut, 'preflight_py.txt'), 'utf8'), /PIL_NUMPY_OK/, 'preflight_py.txt must record PIL_NUMPY_OK');
      assert.equal(
        fs.readFileSync(ptrPath, 'utf8').trim(),
        path.join(boardRoot, 'runs', 'run_leaf_ok_test'),
        'latest_run.txt must point to the new immutable run folder'
      );

      // Codex fault probe: blocked .voidsworn-run-active scratch lease must fail closed via job_wrap fail (never silent PASS).
      fs.unlinkSync(fakeJwLog);
      const lockedScratch = path.join(fakeTemp, 'voidsworn-run-' + 'c'.repeat(32));
      fs.mkdirSync(lockedScratch, { recursive: true });
      fs.writeFileSync(path.join(lockedScratch, '.voidsworn-run-owner'), 'c'.repeat(32), 'utf8');
      const lockedActive = path.join(lockedScratch, '.voidsworn-run-active');
      fs.writeFileSync(lockedActive, 'locked', 'utf8');
      spawnSync('attrib', ['+R', lockedActive], { windowsHide: true });
      const faultBat = path.join(tmpDir, 'fault_lease_combat.bat');
      fs.writeFileSync(
        faultBat,
        fs.readFileSync(BAT_PATH, 'utf8').replace(
          /for \/f "usebackq delims=" %%D in \(`powershell\.exe[^\r\n]+\) do set "RUN_SCRATCH=%%D"/,
          `set "RUN_SCRATCH=${lockedScratch}"`
        ),
        'utf8'
      );
      try {
        writeFullHead(fakeFullHead, 'run_leaf_lease_fail', pyExe);
        const rLease = spawnSync(
          process.env.ComSpec || 'cmd.exe',
          ['/d', '/c', faultBat, pin, 'wpn_impact_kinetic_core'],
          {
            cwd: tmpDir,
            env: { ...TEST_ENV, TEMP: fakeTemp, TMP: fakeTemp, PC_CLEANUP_PAUSE_FILE: pauseFile, OPUS_JOB_HEAD_PREMERGE: '1', OPUS_JOB_HEAD: fakeFullHead },
            encoding: 'utf8',
            windowsHide: true,
            timeout: 30000,
          }
        );
        const jwLogLease = fs.readFileSync(fakeJwLog, 'utf8');
        assert.notEqual(rLease.status, 0, 'blocked scratch lease must exit nonzero:\n' + rLease.stdout + rLease.stderr + jwLogLease);
        assert.match(jwLogLease, /JW fail "failed to open private TEMP scratch lease:/i, 'blocked lease must trigger job_wrap fail:\n' + jwLogLease);
        assert.doesNotMatch(jwLogLease, /JW run /, 'blocked lease must not run any sim/render/pack step:\n' + jwLogLease);
      } finally {
        spawnSync('attrib', ['-R', lockedActive], { windowsHide: true });
      }

      // Codex r3 fault probe 1: blocked preflight_py.txt redirect with bad JW_PIL must fail closed BEFORE checkout.
      fs.unlinkSync(fakeJwLog);
      const prefLogPath = path.join(fakeOut, 'preflight_py.txt');
      fs.writeFileSync(prefLogPath, 'blocked', 'utf8');
      spawnSync('attrib', ['+R', prefLogPath], { windowsHide: true });
      try {
        writeFullHead(fakeBadPilHead, 'run_leaf_blocked_preflight', process.execPath);
        const rBlockedPref = spawnSync(
          process.env.ComSpec || 'cmd.exe',
          ['/d', '/c', BAT_PATH, pin, 'wpn_impact_kinetic_core'],
          {
            cwd: tmpDir,
            env: { ...TEST_ENV, TEMP: fakeTemp, TMP: fakeTemp, PC_CLEANUP_PAUSE_FILE: pauseFile, OPUS_JOB_HEAD_PREMERGE: '1', OPUS_JOB_HEAD: fakeBadPilHead },
            encoding: 'utf8',
            windowsHide: true,
            timeout: 30000,
          }
        );
        const jwLogBP = fs.readFileSync(fakeJwLog, 'utf8');
        assert.notEqual(rBlockedPref.status, 0, 'blocked preflight log must exit nonzero:\n' + rBlockedPref.stdout + rBlockedPref.stderr + jwLogBP);
        assert.match(jwLogBP, /JW fail "preflight: failed to open .*preflight_py\.txt"/i, 'blocked preflight log must call job_wrap fail:\n' + jwLogBP);
        assert.doesNotMatch(jwLogBP, /HEAD_CHECKOUT|JW run /i, 'blocked preflight log must stop before checkout/render:\n' + jwLogBP);
      } finally {
        spawnSync('attrib', ['-R', prefLogPath], { windowsHide: true });
      }

      // Codex r3 fault probe 2: blocked pack.txt redirect must fail closed without copying or updating latest_run.txt.
      fs.unlinkSync(fakeJwLog);
      const packDir = path.join(fakeOut, 'pack');
      for (const f of fs.readdirSync(packDir)) fs.rmSync(path.join(packDir, f), { recursive: true, force: true });
      const prevPtr = fs.readFileSync(ptrPath, 'utf8').trim();
      const packLogPath = path.join(fakeOut, 'pack.txt');
      fs.writeFileSync(packLogPath, 'blocked', 'utf8');
      spawnSync('attrib', ['+R', packLogPath], { windowsHide: true });
      try {
        writeFullHead(fakeFullHead, 'run_leaf_blocked_pack', pyExe);
        const rBlockedPack = spawnSync(
          process.env.ComSpec || 'cmd.exe',
          ['/d', '/c', BAT_PATH, pin, 'wpn_impact_kinetic_core'],
          {
            cwd: tmpDir,
            env: { ...TEST_ENV, TEMP: fakeTemp, TMP: fakeTemp, PC_CLEANUP_PAUSE_FILE: pauseFile, OPUS_JOB_HEAD_PREMERGE: '1', OPUS_JOB_HEAD: fakeFullHead },
            encoding: 'utf8',
            windowsHide: true,
            timeout: 30000,
          }
        );
        const jwLogBPack = fs.readFileSync(fakeJwLog, 'utf8');
        assert.notEqual(rBlockedPack.status, 0, 'blocked pack log must exit nonzero:\n' + rBlockedPack.stdout + rBlockedPack.stderr + jwLogBPack);
        assert.match(jwLogBPack, /JW fail "failed to open pack log: .*pack\.txt"/i, 'blocked pack log must call job_wrap fail:\n' + jwLogBPack);
        assert.doesNotMatch(jwLogBPack, /JW copy |JW note "Stage 1 immutable run published/i, 'blocked pack log must not copy or publish:\n' + jwLogBPack);
        assert.equal(fs.existsSync(path.join(boardRoot, 'runs', 'run_leaf_blocked_pack')), false, 'blocked pack log must not create board run folder');
        assert.equal(fs.readFileSync(ptrPath, 'utf8').trim(), prevPtr, 'blocked pack log must leave latest_run.txt untouched');
      } finally {
        spawnSync('attrib', ['-R', packLogPath], { windowsHide: true });
      }

      // Codex r4 + Artoo fault probes: preserve non-1 preflight (node -B exit 9) and render watchdog (124) exit codes across tail,
      // clear RUN_SCRATCH before :bake, let bake failure win over tail exit 7, and keep scratch on tail-only exit 7 without mutating OJ_OUT\status.txt.
      fs.unlinkSync(fakeJwLog);
      const fakeExit9Head = path.join(tmpDir, 'fake_exit9_head.bat');
      writeFullHead(fakeExit9Head, 'run_leaf_preflight_9', process.execPath);
      const rPref9 = spawnSync(
        process.env.ComSpec || 'cmd.exe',
        ['/d', '/c', BAT_PATH, pin, 'wpn_impact_kinetic_core'],
        {
          cwd: tmpDir,
          env: {
            ...TEST_ENV,
            TEMP: fakeTemp,
            TMP: fakeTemp,
            RUN_SCRATCH: path.join(fakeTemp, 'voidsworn-run-' + 'e'.repeat(32)),
            PC_CLEANUP_PAUSE_FILE: pauseFile,
            OPUS_JOB_HEAD_PREMERGE: '1',
            OPUS_JOB_HEAD: fakeExit9Head,
          },
          encoding: 'utf8',
          windowsHide: true,
          timeout: 30000,
        }
      );
      const jwLogPref9 = fs.readFileSync(fakeJwLog, 'utf8');
      assert.equal(rPref9.status, 9, 'preflight exit 9 must be preserved across tail (not collapsed to 1):\n' + rPref9.stdout + rPref9.stderr + jwLogPref9);
      assert.match(jwLogPref9, /HEAD_TAIL/, 'preflight exit 9 must still run head tail:\n' + jwLogPref9);
      assert.equal(
        fs.existsSync(path.join(tmpDir, 'scratch_run_leaf_preflight_9.txt')),
        false,
        'preflight failure must clear any inherited RUN_SCRATCH before :bake and skip finalize_scratch'
      );

      fs.unlinkSync(fakeJwLog);
      clearTempScratches();
      writeFullHead(fakeFullHead, 'run_leaf_render_124', pyExe);
      const rRender124 = spawnSync(
        process.env.ComSpec || 'cmd.exe',
        ['/d', '/c', BAT_PATH, pin, 'wpn_impact_kinetic_core'],
        {
          cwd: tmpDir,
          env: { ...TEST_ENV, TEMP: fakeTemp, TMP: fakeTemp, PC_CLEANUP_PAUSE_FILE: pauseFile, OPUS_JOB_HEAD_PREMERGE: '1', OPUS_JOB_HEAD: fakeFullHead, FAKE_JW_RENDER_EXIT: '124', FAKE_TAIL_EXIT: '0' },
          encoding: 'utf8',
          windowsHide: true,
          timeout: 30000,
        }
      );
      const jwLogR124 = fs.readFileSync(fakeJwLog, 'utf8');
      assert.equal(rRender124.status, 124, 'render watchdog exit 124 must be preserved across tail:\n' + rRender124.stdout + rRender124.stderr + jwLogR124);
      assert.match(jwLogR124, /HEAD_TAIL/, 'render watchdog exit 124 must still run head tail:\n' + jwLogR124);
      const render124Scratches = fs.readdirSync(fakeTemp).filter(f => f.startsWith('voidsworn-run-'));
      assert.equal(render124Scratches.length, 1, 'render watchdog exit 124 must keep scratch dir');
      assert.equal(
        fs.readFileSync(path.join(fakeTemp, render124Scratches[0], '.voidsworn-run-failed'), 'utf8').trim(),
        'neon3563combat',
        'render watchdog exit 124 scratch must record job key in .voidsworn-run-failed'
      );
      const render124ScratchLog = fs.readFileSync(path.join(tmpDir, 'scratch_run_leaf_render_124.txt'), 'utf8');
      assert.match(
        render124ScratchLog,
        /job scratch kept for a day after exit 124 \(newest failure of neon3563combat\):/i,
        'render watchdog exit 124 with tail exit 0 must finalize scratch with bake code 124:\n' + render124ScratchLog
      );

      fs.unlinkSync(fakeJwLog);
      clearTempScratches();
      writeFullHead(fakeFullHead, 'run_leaf_render_124_tail_7', pyExe);
      const rRender124Tail7 = spawnSync(
        process.env.ComSpec || 'cmd.exe',
        ['/d', '/c', BAT_PATH, pin, 'wpn_impact_kinetic_core'],
        {
          cwd: tmpDir,
          env: { ...TEST_ENV, TEMP: fakeTemp, TMP: fakeTemp, PC_CLEANUP_PAUSE_FILE: pauseFile, OPUS_JOB_HEAD_PREMERGE: '1', OPUS_JOB_HEAD: fakeFullHead, FAKE_JW_RENDER_EXIT: '124', FAKE_TAIL_EXIT: '7' },
          encoding: 'utf8',
          windowsHide: true,
          timeout: 30000,
        }
      );
      const jwLogR124T7 = fs.readFileSync(fakeJwLog, 'utf8');
      assert.equal(rRender124Tail7.status, 124, 'bake failure 124 must win over tail exit 7:\n' + rRender124Tail7.stdout + rRender124Tail7.stderr + jwLogR124T7);
      assert.match(jwLogR124T7, /HEAD_TAIL/, 'bake failure 124 + tail exit 7 must still run head tail:\n' + jwLogR124T7);
      const render124Tail7Scratches = fs.readdirSync(fakeTemp).filter(f => f.startsWith('voidsworn-run-'));
      assert.equal(render124Tail7Scratches.length, 1, 'bake failure 124 + tail exit 7 must keep scratch dir');
      assert.equal(
        fs.readFileSync(path.join(fakeTemp, render124Tail7Scratches[0], '.voidsworn-run-failed'), 'utf8').trim(),
        'neon3563combat',
        'bake failure 124 + tail exit 7 scratch must carry .voidsworn-run-failed job key'
      );
      const render124Tail7ScratchLog = fs.readFileSync(path.join(tmpDir, 'scratch_run_leaf_render_124_tail_7.txt'), 'utf8');
      assert.match(
        render124Tail7ScratchLog,
        /job scratch kept for a day after exit 124 \(newest failure of neon3563combat\):/i,
        'bake failure 124 + tail exit 7 must finalize scratch with bake code 124:\n' + render124Tail7ScratchLog
      );

      fs.unlinkSync(fakeJwLog);
      clearTempScratches();
      fs.writeFileSync(statusPath, 'TAIL_FROZEN\r\n', 'utf8');
      writeFullHead(fakeFullHead, 'run_leaf_tail_fail_7', pyExe);
      const rTail7 = spawnSync(
        process.env.ComSpec || 'cmd.exe',
        ['/d', '/c', BAT_PATH, pin, 'wpn_impact_kinetic_core'],
        {
          cwd: tmpDir,
          env: { ...TEST_ENV, TEMP: fakeTemp, TMP: fakeTemp, PC_CLEANUP_PAUSE_FILE: pauseFile, OPUS_JOB_HEAD_PREMERGE: '1', OPUS_JOB_HEAD: fakeFullHead, FAKE_TAIL_EXIT: '7' },
          encoding: 'utf8',
          windowsHide: true,
          timeout: 30000,
        }
      );
      const jwLogTail7 = fs.readFileSync(fakeJwLog, 'utf8');
      assert.equal(rTail7.status, 7, 'tail exit 7 must surface when bake succeeds:\n' + rTail7.stdout + rTail7.stderr + jwLogTail7);
      assert.match(jwLogTail7, /HEAD_TAIL/, 'tail exit 7 probe must run head tail:\n' + jwLogTail7);
      const tail7Scratches = fs.readdirSync(fakeTemp).filter(f => f.startsWith('voidsworn-run-'));
      assert.equal(tail7Scratches.length, 1, 'tail-only failure (exit 7) must keep raw render/sim scratch on disk');
      assert.equal(
        fs.readFileSync(path.join(fakeTemp, tail7Scratches[0], '.voidsworn-run-failed'), 'utf8').trim(),
        'neon3563combat',
        'tail-only failure scratch must be tagged with .voidsworn-run-failed job key'
      );
      const tail7ScratchLog = fs.readFileSync(path.join(tmpDir, 'scratch_run_leaf_tail_fail_7.txt'), 'utf8');
      assert.match(
        tail7ScratchLog,
        /job scratch kept for a day after exit 7 \(newest failure of neon3563combat\):/i,
        'tail exit 7 must log scratch kept after exit 7 outside OJ_OUT:\n' + tail7ScratchLog
      );
      assert.doesNotMatch(tail7ScratchLog, /job scratch removed after PASS/i, 'tail exit 7 must never remove scratch as PASS:\n' + tail7ScratchLog);
      assert.equal(
        fs.readFileSync(statusPath, 'utf8'),
        'TAIL_FROZEN\r\n',
        'tail exit 7 post-tail scratch finalization must leave OJ_OUT\\status.txt untouched'
      );
    } finally {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  }
});

// ------------------------------------------------------------------ 3. Anti-stub provenance & peak framing gate fixtures
check('quality_gate rejects cpu-smoke, placeholder, CPU backend, dots, border clipping, static frames, and accepts valid sequences', () => {
  const pyCode = `
import json, math, sys
from pathlib import Path
import numpy as np

sys.path.insert(0, str(Path(${JSON.stringify(ROOT.replace(/\\/g, '/'))}) / "tools/blender/vfx"))
from combat_vfx_3563 import quality_gate as QG

def make_valid_frames(tile=64):
    yy, xx = np.indices((tile, tile))
    c = (tile - 1) * 0.5
    frames = []
    for f in range(16):
        u = f / 15.0
        r = tile * (0.14 + 0.21 * math.sin(u * math.pi * 0.85))
        dist = np.hypot(xx - c, yy - c)
        alpha = np.clip((1.0 - (dist / max(r, 1.0)) ** 2) * (0.4 + 0.6 * (1.0 - 0.5 * u)), 0.0, 1.0)
        alpha[dist > tile * 0.36] = 0.0
        rgb = np.stack([
            np.clip(0.95 - 0.2 * u, 0.0, 1.0) * (alpha > 0.05),
            np.clip(0.65 + 0.2 * u, 0.0, 1.0) * (alpha > 0.05),
            np.clip(0.90, 0.0, 1.0) * (alpha > 0.05),
        ], axis=-1)
        rgba = np.uint8(np.clip(np.dstack([rgb, alpha]) * 255.0, 0, 255))
        frames.append(rgba)
    return frames

valid_frames = make_valid_frames()
gpu_rec = {
    "asset_id": "wpn_impact_kinetic_core",
    "mode": "optix-full",
    "status": "baked",
    "render_backend": "OPTIX",
    "render_devices": ["NVIDIA GeForce RTX 5080"],
    "sim_solver": "none",
}

ok = QG.evaluate_sequence("wpn_impact_kinetic_core", valid_frames, gpu_rec, allow_cpu_selftest=False)
assert ok["passed"], f"Expected valid sequence to pass: {ok['failures']}"
assert ok["gate_scope"] == "peak_anti_stub_pass"
assert "peak" in ok["gate_note"].lower() and "55-80%" in ok["gate_note"]

# 1. cpu-smoke rejected
r1 = QG.evaluate_sequence("x", valid_frames, {**gpu_rec, "mode": "cpu-smoke"}, allow_cpu_selftest=False)
assert not r1["passed"] and any("cpu-smoke" in e for e in r1["failures"]), r1["failures"]

# 2. placeholder status rejected
r2 = QG.evaluate_sequence("x", valid_frames, {**gpu_rec, "status": "placeholder"}, allow_cpu_selftest=False)
assert not r2["passed"] and any("placeholder" in e for e in r2["failures"]), r2["failures"]

# 3. CPU backend rejected without allow_cpu_selftest
r3 = QG.evaluate_sequence("x", valid_frames, {**gpu_rec, "render_backend": "CPU", "render_devices": ["CPU"]}, allow_cpu_selftest=False)
assert not r3["passed"] and any("not GPU" in e or "CPU" in e for e in r3["failures"]), r3["failures"]

# 4. Tiny dot stub (0.3% area) rejected
dot_frames = []
for f in range(16):
    arr = np.zeros((64, 64, 4), dtype=np.uint8)
    arr[31:33, 31:33, :] = 255
    dot_frames.append(arr)
r4 = QG.evaluate_sequence("x", dot_frames, gpu_rec, allow_cpu_selftest=False)
assert not r4["passed"] and any("peak bbox too small" in e for e in r4["failures"]) and any("peak visible area too low" in e for e in r4["failures"]), r4["failures"]

# 5. Border clipping rejected
clip_frames = [fr.copy() for fr in valid_frames]
clip_frames[4][0, 32, 3] = 40
r5 = QG.evaluate_sequence("x", clip_frames, gpu_rec, allow_cpu_selftest=False)
assert not r5["passed"] and any("border clipping" in e for e in r5["failures"]), r5["failures"]

# 6. Static zero-motion sequence rejected
static_frames = [valid_frames[6].copy() for _ in range(16)]
r6 = QG.evaluate_sequence("x", static_frames, gpu_rec, allow_cpu_selftest=False)
assert not r6["passed"] and any("temporal motion delta" in e for e in r6["failures"]), r6["failures"]

# 7. Single-frame / 15-empty-tile flipbook rejected
sparse_frames = [np.zeros((64, 64, 4), dtype=np.uint8) for _ in range(16)]
sparse_frames[3] = valid_frames[6].copy()
r7 = QG.evaluate_sequence("x", sparse_frames, gpu_rec, allow_cpu_selftest=False)
assert not r7["passed"] and any("insufficient active frames" in e for e in r7["failures"]), r7["failures"]

# 8. Frozen visible frame with changing hidden RGB under alpha == 0 MUST be rejected (Codex review catch)
hidden_rgb_frames = []
base_fr = valid_frames[6].copy()
for f in range(16):
    fr = base_fr.copy()
    zero_mask = fr[..., 3] == 0
    fr[zero_mask, 0] = 255 if (f % 2 == 0) else 0
    fr[zero_mask, 1] = 0 if (f % 2 == 0) else 255
    fr[zero_mask, 2] = 255 if (f % 2 == 0) else 0
    hidden_rgb_frames.append(fr)
r8 = QG.evaluate_sequence("x", hidden_rgb_frames, gpu_rec, allow_cpu_selftest=False)
assert not r8["passed"] and any("temporal motion delta" in e for e in r8["failures"]), r8["failures"]
assert r8["metrics"]["mean_temporal_delta"] == 0.0, r8["metrics"]

# 9. Alpha-weighted hero/peak frame picker must NOT pick dead trailing smoke f15 or faint low-alpha frames
# even when f15 has the largest bounding box!
hero_test_frames = []
yy, xx = np.indices((64, 64))
c = 31.5
dist = np.hypot(xx - c, yy - c)
for f in range(16):
    arr = np.zeros((64, 64, 4), dtype=np.uint8)
    if f == 3:
        # True peak action frame: rich vivid opaque blast covering r <= 19 (bbox ~ 61%)
        m = dist <= 19.0
        arr[m, 0] = 255
        arr[m, 1] = 210
        arr[m, 2] = 110
        arr[m, 3] = 240
    elif f == 14:
        # Faint low-alpha trap: pure white RGB=255 over huge bbox r <= 23, but alpha=24 (barely visible!)
        m = dist <= 23.0
        arr[m, 0] = 255
        arr[m, 1] = 255
        arr[m, 2] = 255
        arr[m, 3] = 24
    elif f == 15:
        # Dead trailing grey smoke: largest bbox r <= 24 (75%), dim grey RGB=55, low alpha=70
        m = dist <= 24.0
        arr[m, 0] = 55
        arr[m, 1] = 52
        arr[m, 2] = 58
        arr[m, 3] = 70
    else:
        r = 12.0 + 0.5 * f
        m = dist <= r
        arr[m, 0] = 140
        arr[m, 1] = 110
        arr[m, 2] = 90
        arr[m, 3] = 140
    hero_test_frames.append(arr)
r9 = QG.evaluate_sequence("hero_test", hero_test_frames, gpu_rec, allow_cpu_selftest=False)
assert r9["passed"], f"Expected hero_test sequence to pass: {r9['failures']}"
assert r9["metrics"]["peak_bbox_frame"] == 15, f"Expected f15 to have largest bbox, got {r9['metrics']}"
assert r9["metrics"]["hero_frame"] == 3, f"Hero picker must choose dramatic f03 over dead f15 / faint f14, got {r9['metrics']}"

print("QUALITY_GATE_ALL_OK")
`;
  const res = runPython(pyExe, pyCode);
  assert.equal(res.status, 0, 'quality_gate fixture failed:\n' + res.stdout + res.stderr);
  assert.match(res.stdout, /QUALITY_GATE_ALL_OK/);
});

// ------------------------------------------------------------------ 4. Full-vs-subset pack scope fixtures
check('pack_and_sheets enforces full 7/7 requirement, partial subset labeling, <= 720px strips, and 1:1 crops', () => {
  const pyCode = `
import json, math, sys, tempfile
from pathlib import Path
import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(${JSON.stringify(ROOT.replace(/\\/g, '/'))}) / "tools/blender/vfx"))
from combat_vfx_3563 import pack_and_sheets as PS
from combat_vfx_3563.specs import ASSET_ORDER, ASSET_SPECS

assert ASSET_SPECS["shield_break_shatter"]["requires_authored_normal"] is True
for aid in ASSET_ORDER:
    if aid != "shield_break_shatter":
        assert ASSET_SPECS[aid]["requires_authored_normal"] is False, aid

def write_synthetic_bake(bake_dir, asset_ids, tile=64):
    bake_dir.mkdir(parents=True, exist_ok=True)
    yy, xx = np.indices((tile, tile))
    c = (tile - 1) * 0.5
    records = {}
    for idx, aid in enumerate(asset_ids):
        adir = bake_dir / aid
        adir.mkdir(parents=True, exist_ok=True)
        needs_auth_norm = bool(ASSET_SPECS[aid].get("requires_authored_normal", False))
        for f in range(16):
            u = f / 15.0
            r = tile * (0.14 + 0.21 * math.sin(u * math.pi * 0.85))
            dist = np.hypot(xx - c, yy - c)
            alpha = np.clip((1.0 - (dist / max(r, 1.0)) ** 2) * (0.42 + 0.58 * (1.0 - 0.5 * u)), 0.0, 1.0)
            alpha[dist > tile * 0.36] = 0.0
            rgb = np.stack([
                np.clip(0.95 - 0.1 * (idx % 3), 0.0, 1.0) * (alpha > 0.05),
                np.clip(0.65 + 0.15 * u, 0.0, 1.0) * (alpha > 0.05),
                np.clip(0.85, 0.0, 1.0) * (alpha > 0.05),
            ], axis=-1)
            rgba = np.uint8(np.clip(np.dstack([rgb, alpha]) * 255.0, 0, 255))
            Image.fromarray(rgba, mode="RGBA").save(adir / f"lit_{f:02d}.png")
            if needs_auth_norm:
                n_arr = np.zeros((tile, tile, 4), dtype=np.uint8)
                n_arr[:, :] = (128, 128, 255, 0)
                if f < 15:
                    n_mask = dist <= max(r * 0.7, 2.0)
                    n_arr[n_mask] = (180, 90, 220, 255)
                Image.fromarray(n_arr, mode="RGBA").save(adir / f"normal_{f:02d}.png")
        records[aid] = {
            "asset_id": aid,
            "mode": "optix-full",
            "status": "baked",
            "render_backend": "OPTIX",
            "render_devices": ["NVIDIA GeForce RTX 5080"],
            "sim_solver": "Mantaflow CPU" if aid in ("wpn_trail_exhaust_plume", "heavy_hit_breach_plume") else "none",
            "tile": tile,
            "samples": 32,
            "frames": 16,
        }
    (bake_dir / "bake.json").write_text(json.dumps({
        "blender": "4.5.14 LTS",
        "mode": "optix-full",
        "render_backend": "OPTIX",
        "records": records,
    }, indent=2), encoding="utf-8")

with tempfile.TemporaryDirectory(prefix="combat_vfx_pack_test_") as td:
    tmp = Path(td)

    # Case A: unfiltered pack on incomplete 3/7 bake MUST fail with "missing record in bake.json"
    bake_inc = tmp / "bake_inc"
    write_synthetic_bake(bake_inc, ASSET_ORDER[:3], tile=64)
    threw = False
    try:
        PS.pack_all(bake_inc, tmp / "pack_inc_fail", assets_arg="")
    except RuntimeError as exc:
        threw = "missing record in bake.json" in str(exc)
    assert threw, "Expected unfiltered pack_all on 3/7 manifest to fail with 'missing record in bake.json'"

    # Case B: filtered subset run produces scope="partial" and partial_subset_overview.png
    pack_sub = tmp / "pack_sub"
    sub_assets = "wpn_impact_kinetic_core,shield_impact_ripple"
    bake_sub = tmp / "bake_sub"
    write_synthetic_bake(bake_sub, ["wpn_impact_kinetic_core", "shield_impact_ripple"], tile=64)
    man_sub, rep_sub = PS.pack_all(bake_sub, pack_sub, assets_arg=sub_assets)
    assert man_sub["scope"] == "partial" and rep_sub["scope"] == "partial"
    assert man_sub["packed_count"] == 2 and man_sub["expected_count"] == 7
    assert (pack_sub / "sheets" / "partial_subset_overview.png").is_file()
    assert not (pack_sub / "sheets" / "all_7_combat_vfx_overview.png").exists()
    assert "PARTIAL SUBSET (2/7 ASSETS)" in man_sub["overview_sheet"]["heading"]
    assert Image.open(pack_sub / "sheets" / "partial_subset_overview.png").height <= 720

    # Case C: full 7/7 unfiltered run produces scope="full", all_7_combat_vfx_overview.png, strips <= 720, 1:1 crops
    bake_full = tmp / "bake_full"
    pack_full = tmp / "pack_full"
    write_synthetic_bake(bake_full, ASSET_ORDER, tile=64)
    man_full, rep_full = PS.pack_all(bake_full, pack_full, assets_arg="")
    assert man_full["scope"] == "full" and rep_full["scope"] == "full"
    assert rep_full["passed"] is True
    assert rep_full["gate_scope"] == "peak_anti_stub_pass"
    ov = pack_full / "sheets" / "all_7_combat_vfx_overview.png"
    assert ov.is_file() and Image.open(ov).height <= 720
    assert not (pack_full / "sheets" / "partial_subset_overview.png").exists()
    for aid in ASSET_ORDER:
        strip_p = pack_full / "sheets" / f"{aid}_strip.png"
        crop_p = pack_full / "sheets" / f"{aid}_crops_1to1.png"
        assert strip_p.is_file() and Image.open(strip_p).height <= 720
        assert crop_p.is_file() and Image.open(crop_p).height <= 720
        for ch in ("color", "flow", "thickness"):
            assert (pack_full / "atlases" / aid / f"{aid}_{ch}.png").is_file()

    # Verify normal_source tracking in bake_manifest.json and authored Cycles normal preservation in atlas
    saved_manifest = json.loads((pack_full / "bake_manifest.json").read_text(encoding="utf-8"))
    assert saved_manifest["assets"]["shield_break_shatter"]["normal_source"] == "authored_cycles_normal"
    assert saved_manifest["assets"]["shield_break_shatter"]["provenance"]["normal_source"] == "authored_cycles_normal"
    for lit_aid in ("wpn_impact_kinetic_core", "heavy_hit_breach_plume", "shield_impact_ripple"):
        assert saved_manifest["assets"][lit_aid]["normal_source"] == "lit_derived", lit_aid
        assert saved_manifest["assets"][lit_aid]["provenance"]["normal_source"] == "lit_derived", lit_aid
    for none_aid in ("wpn_impact_energy_core", "wpn_muzzle_flash_heavy", "wpn_trail_exhaust_plume"):
        assert saved_manifest["assets"][none_aid]["normal_source"] == "none", none_aid
        assert saved_manifest["assets"][none_aid]["provenance"]["normal_source"] == "none", none_aid

    shatter_norm_atlas = np.array(Image.open(pack_full / "atlases" / "shield_break_shatter" / "shield_break_shatter_normal.png").convert("RGBA"))
    assert tuple(shatter_norm_atlas[32, 32].tolist()) == (180, 90, 220, 255), "cell 0 must preserve authored Cycles normals (not lit-derived)"
    cell15 = shatter_norm_atlas[192:256, 192:256]
    assert np.all(cell15 == np.array([128, 128, 255, 0], dtype=np.uint8)), "cell 15 must preserve transparent neutral normal (128, 128, 255, 0)"

    # Case D (Artoo Finding #2): pack_and_sheets MUST FAIL CLOSED if any authored normal_XX.png is missing or mismatched
    shatter_dir = bake_full / "shield_break_shatter"
    n15_bytes = (shatter_dir / "normal_15.png").read_bytes()
    (shatter_dir / "normal_15.png").unlink()
    threw_n15 = False
    try:
        PS.pack_all(bake_full, tmp / "pack_fail_n15", assets_arg="shield_break_shatter")
    except FileNotFoundError as exc:
        threw_n15 = "normal_15.png" in str(exc) and "incomplete authored normal" in str(exc)
    assert threw_n15, "Deleting normal_15.png must fail closed instead of falling back to lit-derived normals"
    (shatter_dir / "normal_15.png").write_bytes(n15_bytes)

    n07_bytes = (shatter_dir / "normal_07.png").read_bytes()
    (shatter_dir / "normal_07.png").unlink()
    threw_n07 = False
    try:
        PS.pack_all(bake_full, tmp / "pack_fail_n07", assets_arg="shield_break_shatter")
    except FileNotFoundError as exc:
        threw_n07 = "normal_07.png" in str(exc)
    assert threw_n07, "Deleting interior normal_07.png must fail closed"
    (shatter_dir / "normal_07.png").write_bytes(n07_bytes)

    # Wrong size normal_15.png must fail closed
    Image.new("RGBA", (32, 32), (128, 128, 255, 0)).save(shatter_dir / "normal_15.png")
    threw_size = False
    try:
        PS.pack_all(bake_full, tmp / "pack_fail_size", assets_arg="shield_break_shatter")
    except ValueError as exc:
        threw_size = "normal_15.png" in str(exc) and "expected (64, 64)" in str(exc)
    assert threw_size, "Mismatched normal_15.png dimensions must fail closed"
    (shatter_dir / "normal_15.png").write_bytes(n15_bytes)

    # Deleting ALL 16 authored normals for shield_break_shatter must also fail closed
    for fi in range(16):
        (shatter_dir / f"normal_{fi:02d}.png").unlink()
    threw_none = False
    try:
        PS.pack_all(bake_full, tmp / "pack_fail_all", assets_arg="shield_break_shatter")
    except FileNotFoundError as exc:
        threw_none = "requires authored Cycles normal" in str(exc)
    assert threw_none, "Missing all 16 authored normals for shield_break_shatter must fail closed"

    # Direct pack_asset_atlases call with requires_authored_normal=True and aux_normal_frames=None must fail closed
    lit_frames = PS.load_sequence_frames(shatter_dir)
    threw_direct = False
    try:
        PS.pack_asset_atlases(
            "shield_break_shatter",
            lit_frames,
            tmp / "pack_fail_direct",
            extra_channels=("normal",),
            aux_normal_frames=None,
            requires_authored_normal=True,
        )
    except RuntimeError as exc:
        threw_direct = "refusing silent fallback" in str(exc)
    assert threw_direct, "Direct pack_asset_atlases with requires_authored_normal=True and None aux normals must fail closed"

    # Partial normal sequence on a non-required asset (1/16 present) must also fail closed
    ripple_dir = bake_full / "shield_impact_ripple"
    Image.new("RGBA", (64, 64), (128, 128, 255, 0)).save(ripple_dir / "normal_00.png")
    threw_partial = False
    try:
        PS.pack_all(bake_full, tmp / "pack_fail_partial", assets_arg="shield_impact_ripple")
    except FileNotFoundError as exc:
        threw_partial = "incomplete authored normal" in str(exc)
    assert threw_partial, "Partial 1/16 normal sequence must fail closed instead of silently discarding authored frames"

print("PACK_SCOPE_ALL_OK")
`;
  const res = runPython(pyExe, pyCode);
  assert.equal(res.status, 0, 'pack_and_sheets fixture failed:\n' + res.stdout + res.stderr);
  assert.match(res.stdout, /PACK_SCOPE_ALL_OK/);
});

// ------------------------------------------------------------------ 5. Color management (AgX - Punchy), OIDN/OPTIX denoiser, Raw aux save/restore, and 1-slot shared-mesh unit tests
check('common.py enforces AgX - Punchy, OPENIMAGEDENOISE + OPTIX fallback, Raw aux save/restore, and 1-slot shared mesh discipline', () => {
  const pyCode = `
import sys, types
from pathlib import Path

# Mock minimal bpy/bmesh/mathutils so unit test runs cleanly in standalone Python too
bpy_mod = types.ModuleType("bpy")
bmesh_mod = types.ModuleType("bmesh")
mu_mod = types.ModuleType("mathutils")
mu_mod.Euler = lambda r, o="XYZ": (r, o)
mu_mod.Vector = lambda v: v
sys.modules.setdefault("bpy", bpy_mod)
sys.modules.setdefault("bmesh", bmesh_mod)
sys.modules.setdefault("mathutils", mu_mod)

sys.path.insert(0, str(Path(${JSON.stringify(ROOT.replace(/\\/g, '/'))}) / "tools/blender/vfx"))
from combat_vfx_3563 import common as C

class FakeViewSettings:
    def __init__(self, allowed_vt, allowed_look):
        self._allowed_vt = set(allowed_vt)
        self._allowed_look = set(allowed_look)
        self._vt = "Standard"
        self._look = "None"
        self.exposure = 0.0
        self.gamma = 1.0

    @property
    def view_transform(self):
        return self._vt

    @view_transform.setter
    def view_transform(self, val):
        if val not in self._allowed_vt:
            raise TypeError(f"enum {val} not available")
        self._vt = val

    @property
    def look(self):
        return self._look

    @look.setter
    def look(self, val):
        if val not in self._allowed_look:
            raise TypeError(f"enum {val} not available")
        self._look = val

class FakeCycles:
    def __init__(self, allowed_denoisers):
        self._allowed = set(allowed_denoisers)
        self.use_denoising = False
        self._denoiser = "NONE"
        self.denoising_input_passes = ""
        self.denoising_prefilter = ""
        self.samples = 32

    @property
    def denoiser(self):
        return self._denoiser

    @denoiser.setter
    def denoiser(self, val):
        if val not in self._allowed:
            raise TypeError(f"denoiser {val} not available")
        self._denoiser = val

class FakeScene:
    def __init__(self, allowed_vt, allowed_look, allowed_denoisers):
        self.view_settings = FakeViewSettings(allowed_vt, allowed_look)
        self.cycles = FakeCycles(allowed_denoisers)

# A. AgX - Punchy selection + safe Filmic fallback when AgX is unavailable
sc_agx = FakeScene(("AgX", "Raw", "Standard"), ("AgX - Punchy", "None"), ("OPENIMAGEDENOISE", "OPTIX"))
vt, lk = C.configure_color_management(sc_agx)
assert vt == "AgX" and lk == "AgX - Punchy", (vt, lk)

sc_fallback = FakeScene(("Filmic", "Standard", "Raw"), ("None",), ("OPTIX",))
vt2, lk2 = C.configure_color_management(sc_fallback)
assert vt2 == "Filmic" and lk2 == "None", (vt2, lk2)

# B. OPENIMAGEDENOISE (RGB_ALBEDO_NORMAL, ACCURATE) + safe OPTIX fallback
dn1 = C.configure_cycles_denoiser(sc_agx, backend="OPTIX", denoise=True, allow_cpu_selftest=False)
assert dn1 == "OPENIMAGEDENOISE" and sc_agx.cycles.use_denoising is True
assert sc_agx.cycles.denoising_input_passes == "RGB_ALBEDO_NORMAL"
assert sc_agx.cycles.denoising_prefilter == "ACCURATE"

dn2 = C.configure_cycles_denoiser(sc_fallback, backend="OPTIX", denoise=True, allow_cpu_selftest=False)
assert dn2 == "OPTIX" and sc_fallback.cycles.use_denoising is True, dn2

# C. Raw aux save/restore cleanly restores AgX - Punchy + denoiser + samples even on exception!
sc_agx.view_settings.exposure = 0.25
sc_agx.cycles.samples = 32
with C.raw_aux_render_settings(sc_agx, aux_samples=4):
    assert sc_agx.view_settings.view_transform == "Raw"
    assert sc_agx.view_settings.look == "None"
    assert sc_agx.view_settings.exposure == 0.0
    assert sc_agx.cycles.use_denoising is False
    assert sc_agx.cycles.samples == 4
assert sc_agx.view_settings.view_transform == "AgX"
assert sc_agx.view_settings.look == "AgX - Punchy"
assert sc_agx.view_settings.exposure == 0.25
assert sc_agx.cycles.use_denoising is True
assert sc_agx.cycles.samples == 32

threw = False
try:
    with C.raw_aux_render_settings(sc_agx, aux_samples=6):
        assert sc_agx.view_settings.view_transform == "Raw"
        raise RuntimeError("boom")
except RuntimeError:
    threw = True
assert threw
assert sc_agx.view_settings.view_transform == "AgX"
assert sc_agx.view_settings.look == "AgX - Punchy"
assert sc_agx.cycles.use_denoising is True
assert sc_agx.cycles.samples == 32

# D. 1-slot shared-mesh discipline: different materials get separate 1-slot mesh datablocks
class FakePoly:
    def __init__(self):
        self.material_index = 99

class FakeMesh:
    def __init__(self, name):
        self.name = name
        self.materials = []
        self.polygons = [FakePoly(), FakePoly()]
    def update(self):
        pass

class FakeMat:
    def __init__(self, name):
        self.name = name

cache = {}
m1 = FakeMat("hot_gold")
m2 = FakeMat("cool_ember")
me_a = C.get_or_create_shared_mesh(cache, "drop_v0", m1, lambda nm: FakeMesh(nm))
me_b = C.get_or_create_shared_mesh(cache, "drop_v0", m2, lambda nm: FakeMesh(nm))
me_a2 = C.get_or_create_shared_mesh(cache, "drop_v0", m1, lambda nm: FakeMesh(nm))
assert me_a is me_a2, "same (shape, mat) pair should reuse its 1-slot shared mesh"
assert me_a is not me_b, "different materials must NOT share the same mesh datablock"
assert len(me_a.materials) == 1 and me_a.materials[0] is m1
assert len(me_b.materials) == 1 and me_b.materials[0] is m2
assert all(p.material_index == 0 for p in me_a.polygons)
assert all(p.material_index == 0 for p in me_b.polygons)

# E. Stdlib transparent neutral-normal RGBA PNG writer produces exact (128, 128, 255, 0) tile
import tempfile
import numpy as np
from PIL import Image
with tempfile.TemporaryDirectory(prefix="combat_vfx_png_test_") as td_png:
    p_png = Path(td_png) / "normal_15.png"
    C.write_solid_rgba_png(p_png, 64, 64, rgba=(128, 128, 255, 0))
    with Image.open(p_png) as im_png:
        assert im_png.mode == "RGBA" and im_png.size == (64, 64), (im_png.mode, im_png.size)
        arr_png = np.array(im_png, dtype=np.uint8)
        assert np.all(arr_png == np.array([128, 128, 255, 0], dtype=np.uint8))

print("COMMON_UPGRADES_ALL_OK")
`;
  const res = runPython(pyExe, pyCode);
  assert.equal(res.status, 0, 'common.py upgrades unit test failed:\n' + res.stdout + res.stderr);
  assert.match(res.stdout, /COMMON_UPGRADES_ALL_OK/);
});

// ------------------------------------------------------------------ 6. Live Blender 4.5 CPU selftest (64px samples=2 in TEMP)
check('live Blender 4.5 selftest_3563.py verifies all 7 scenes/shaders, AgX/Raw aux, and 16-frame framing + temporal gate in isolated TEMP', () => {
  if (!blenderExe) {
    console.log('NOTE: Blender 4.5 not installed on this host; Python/bat/gate/pack checks verified without live Blender');
    return;
  }
  const r = spawnSync(
    blenderExe,
    ['-b', '-t', '0', '--python-exit-code', '1', '-P', SELFTEST_PY, '--', '--tile', '64', '--samples', '2', '--sim-res', '16'],
    {
      cwd: ROOT,
      env: TEST_ENV,
      encoding: 'utf8',
      windowsHide: true,
      maxBuffer: 32 * 1024 * 1024,
      timeout: 180000,
    }
  );
  assert.ifError(r.error);
  const out = (r.stdout || '') + '\n' + (r.stderr || '');
  assert.equal(r.status, 0, 'Blender selftest_3563.py failed:\n' + out.slice(-3000));
  assert.match(out, /PASS selftest_3563: 7\/7 assets baked and passed full 16-frame gate/, out.slice(-2000));
  assert.match(out, /PACKED shield_break_shatter .*normal_source=authored_cycles_normal/, out.slice(-3000));
  assert.match(out, /PACKED shield_impact_ripple .*normal_source=lit_derived/, out.slice(-3000));
  const mLine = out.split(/\r?\n/).find(l => l.startsWith('SELFTEST_METRICS_JSON='));
  assert.ok(mLine, 'Missing SELFTEST_METRICS_JSON output from selftest_3563.py');
  const metrics = JSON.parse(mLine.slice('SELFTEST_METRICS_JSON='.length));
  for (const aid of ASSET_ORDER) {
    assert.ok(metrics[aid], `Missing selftest metrics for ${aid}`);
    assert.ok(metrics[aid].peak_bbox_frac >= 0.55 && metrics[aid].peak_bbox_frac <= 0.80, `${aid} peak_bbox_frac out of range: ${metrics[aid].peak_bbox_frac}`);
    assert.ok(metrics[aid].peak_visible_area_pct >= 12.0, `${aid} peak_visible_area_pct < 12: ${metrics[aid].peak_visible_area_pct}`);
    assert.ok(metrics[aid].max_border_alpha <= 8, `${aid} max_border_alpha > 8: ${metrics[aid].max_border_alpha}`);
    assert.ok(metrics[aid].mean_temporal_delta >= 0.012, `${aid} mean_temporal_delta < 0.012: ${metrics[aid].mean_temporal_delta}`);
    assert.ok(metrics[aid].hero_frame >= 0 && metrics[aid].hero_frame < 15, `${aid} hero_frame should not be trailing f15: ${metrics[aid].hero_frame}`);
  }
  assert.ok(
    metrics.wpn_muzzle_flash_heavy.mean_temporal_delta >= 0.018,
    `wpn_muzzle_flash_heavy temporal delta should clear 0.012 with margin: ${metrics.wpn_muzzle_flash_heavy.mean_temporal_delta}`
  );
});

if (failed > 0) {
  console.log(`FAIL: combat_vfx_3563_tests (${passed} passed, ${failed} failed)`);
  process.exit(1);
}
console.log(`PASS: combat_vfx_3563_tests (${passed} passed, 0 failed)`);
