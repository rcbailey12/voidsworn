'use strict';
// Issue 3562 Stage 1 (Pick A): verification suite for RTX 5080 Blender 4.5 per-faction death
// flipbook builders, anti-stub quality gates, contact strip/crop packer, and staged PC GPU job.
// Auto-discovered by contrib/opus/tools/run_all_checks.js (and included in FAST_AUTO).
// Runs in isolated TEMP with PC_RUNNER_TEST=1, PC_GPU_MODE=none and ZERO GPU captures.
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const ROOT = process.env.VS_ROOT || path.resolve(__dirname, '../../..');
const { findPackerPython, runPackerMath } = require('../../../tools/ci/vfx_packer_math_test');
const jobBatLint = require('./job_bat_lint');
const pcEphemeralLint = require('./pc_ephemeral_lint');
const soloStepsLint = require(path.join(ROOT, 'tools/pc/solo_steps_lint.js'));
const gpuQueue = require(path.join(ROOT, 'tools/pc/gpu_queue.js'));
const gpuSlots = require(path.join(ROOT, 'tools/pc/gpu_slots.js'));

const BAT_PATH = path.join(ROOT, 'tools/pc/jobs/NEON3562_DEATH_FLIPBOOKS.bat');
const VFX_DIR = path.join(ROOT, 'tools/blender/vfx/death_pick_a');
const SELFTEST_PY = path.join(VFX_DIR, 'selftest_3562.py');
const PACK_PY = path.join(VFX_DIR, 'pack_and_sheets.py');
const REGISTRY_GD = path.join(ROOT, 'godot/fx/fx_death_vfx.gd');
const LIVE_MANIFEST = path.join(ROOT, 'godot/fx/atlases/death_vfx/bake_manifest.json');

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

// 1. Validate required modular Python files exist and keep Stage 1 boundary (never overwrite live godot/fx/atlases).
for (const name of REQUIRED_PY_FILES) {
  const p = path.join(VFX_DIR, name);
  assert.ok(fs.existsSync(p), `Missing required builder file: ${p}`);
  const src = fs.readFileSync(p, 'utf8');
  assert.ok(!src.includes('\u2014'), `Em dash found in ${name}`);
  assert.ok(!src.includes('\u2013'), `En dash found in ${name}`);
}
pass('file layout and dash hygiene for all 13 death_pick_a Python modules');

// Issue 4580 Neon R1: AdvectScale guard. Sunward and Hullbreaker must use the ported
// `1.0 - 0.16 * (i / 15.0)` formula so the Position SCALE never collapses to 0 on frame 0
// (which evaluates all 3D Noise + Voronoi at origin and produces a flat 88% beige blob).
// Keeps the AAA volume shader's procedural detail genuinely evolving across the 16 frames.
for (const builder of ['build_sunward.py', 'build_hullbreaker.py']) {
  const p = path.join(VFX_DIR, builder);
  const src = fs.readFileSync(p, 'utf8');
  assert.ok(
    !src.includes('advect_val.outputs[0].default_value = i * 0.055'),
    `${builder} still contains the broken \`i * 0.055\` AdvectScale (issue 4580 Neon R1 blocker)`,
  );
  assert.ok(
    src.includes('advect_val.outputs[0].default_value = 1.0 - 0.16 * (i / 15.0)'),
    `${builder} must set advect_val with the ported \`1.0 - 0.16 * (i / 15.0)\` formula (issue 4580 Neon R1)`,
  );
}
// Mathematical invariant: monotonically decreasing in [0.75, 1.05] across 16 frames.
{
  const vals = Array.from({ length: 16 }, (_, i) => 1.0 - 0.16 * (i / 15.0));
  for (let i = 0; i < 15; i++) {
    assert.ok(vals[i + 1] < vals[i], `AdvectScale not monotonic at i=${i}: ${vals[i]} -> ${vals[i + 1]}`);
  }
  assert.ok(Math.min(...vals) >= 0.75, `AdvectScale min ${Math.min(...vals)} < 0.75`);
  assert.ok(Math.max(...vals) <= 1.05, `AdvectScale max ${Math.max(...vals)} > 1.05`);
}
pass('AdvectScale monotonic guard for Sunward and Hullbreaker builders');

// Issue 4612: the game's registry repeats each core's peak and hero frame, so a new bake must move both copies.
// flow_range_uv is left out on purpose. It is tuned by hand and differs from the encoder's range.
{
  const block = /^const ASSETS := \{\r?\n([\s\S]*?)^\}/m.exec(fs.readFileSync(REGISTRY_GD, 'utf8'));
  assert.ok(block, 'fx_death_vfx.gd must declare const ASSETS := { ... }');
  const registry = {};
  for (const [, name, body] of block[1].matchAll(/^\t"(\w+)": \{\r?\n([\s\S]*?)^\t\},/gm)) {
    registry[name] = {};
    for (const key of ['peak_frame', 'hero_frame']) {
      const found = [...body.matchAll(new RegExp(`^\\t\\t"${key}": (\\d+),`, 'gm'))];
      assert.equal(found.length, 1, `fx_death_vfx.gd ${name} must set ${key} once`);
      registry[name][key] = Number(found[0][1]);
    }
  }
  const baked = {};
  for (const [name, asset] of Object.entries(JSON.parse(fs.readFileSync(LIVE_MANIFEST, 'utf8')).assets)) {
    baked[name] = { peak_frame: asset.peak_frame, hero_frame: asset.hero_frame };
  }
  assert.equal(Object.keys(baked).length, 7, 'bake_manifest.json must list all 7 death cores');
  assert.deepEqual(registry, baked, 'fx_death_vfx.gd peak_frame and hero_frame must match bake_manifest.json for every core');
}
pass('fx_death_vfx.gd peak and hero frames match bake_manifest.json for all 7 cores');

// Issue 4631: a new bake must move its manifest entry with it, for every core.
{
  const dir = path.dirname(LIVE_MANIFEST);
  let count = 0;
  for (const [name, asset] of Object.entries(JSON.parse(fs.readFileSync(LIVE_MANIFEST, 'utf8')).assets)) {
    for (const [channel, rec] of Object.entries(asset.files)) {
      const png = fs.readFileSync(path.join(dir, rec.file));
      const real = { width: png.readUInt32BE(16), height: png.readUInt32BE(20), bytes: png.length,
        sha256: crypto.createHash('sha256').update(png).digest('hex') };
      const { file, ...listed } = rec;
      assert.deepEqual(listed, real, `bake_manifest.json is out of date for ${name} ${channel} (${file})`);
      count++;
    }
  }
  pass(`bake_manifest.json size and SHA-256 match all ${count} live death atlases`);
}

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
assert.match(batNoRem, /set\s+"PREFLIGHT_RAN="/i,
  'bat must prove preflight ran across redirected log');
assert.match(batNoRem, /if\s+not\s+defined\s+PREFLIGHT_RAN\b/i,
  'bat must fail closed if preflight log redirection is blocked');
assert.match(batNoRem, /if\s+not\s+defined\s+STEP_RAN\b/i,
  'bat must fail closed if sim/render/pack log redirection is blocked');
assert.match(batNoRem, /set\s+"BAKE_RC=%ERRORLEVEL%"/i,
  'bat must capture BAKE_RC before running head tail');
assert.match(batNoRem, /set\s+"FINAL_RC=%TAIL_RC%"\r?\nif\s+not\s+"%BAKE_RC%"=="0"\s+set\s+"FINAL_RC=%BAKE_RC%"\r?\ncall\s+:finalize_scratch\s+%FINAL_RC%\r?\nexit\s+\/b\s+%FINAL_RC%/i,
  'bat must finalize scratch after head tail using BAKE_RC when nonzero and TAIL_RC otherwise');
assert.match(batNoRem, /copied board run missing bake_manifest\.json/i,
  'bat must verify copied bake_manifest.json in BOARD_RUN before updating latest_run.txt');
assert.match(batNoRem, /copied board run missing quality_report\.json/i,
  'bat must verify copied quality_report.json in BOARD_RUN before updating latest_run.txt');
assert.match(batNoRem, /copied board run missing or empty manifests or sheets/i,
  'bat must verify copied manifests and sheets are nonempty in BOARD_RUN before updating latest_run.txt');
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
const pyExe = findPackerPython(findBlender());
runPackerMath(pyExe, path.dirname(VFX_DIR));
pass('VFX packer motion and independent data channels');

// Issue 4612: specs.py decides which cores are simulated. A geometry-only core writes no mantaflow.json, so a sim
// step for it stops a clean job before its first render.
const specRes = spawnSync(pyExe, ['-B', '-c', [
  'import json, sys',
  'sys.path.insert(0, sys.argv[1])',
  'import specs',
  'print(json.dumps([[k, specs.ASSETS[k]["builder"], specs.ASSETS[k]["faction_id"], specs.ASSETS[k]["requires_mantaflow"]] for k in specs.ASSET_ORDER]))',
].join('\n'), VFX_DIR], { encoding: 'utf8', windowsHide: true, timeout: 30000 });
assert.equal(specRes.status, 0, 'specs.py must load: ' + specRes.stderr);
const specRows = JSON.parse(specRes.stdout);
const simRows = specRows.filter(row => row[3]);
assert.deepEqual(simRows.map(row => row[1]), ['sunward', 'hullbreaker'], 'only the two fire cores are simulated');
const batCalls = label => [...batNoRem.matchAll(new RegExp(`^call :${label} (\\S+) (\\S+) (\\S+)\\s*$`, 'gm'))].map(m => m.slice(1, 4));
assert.deepEqual(batCalls('sim_one'), simRows.map(row => row.slice(0, 3)),
  'the bat must simulate exactly the cores with requires_mantaflow in specs.py');
assert.deepEqual(batCalls('render_one'), specRows.map(row => row.slice(0, 3)), 'the bat must render every core in specs.py ASSET_ORDER');
pass('NEON3562_DEATH_FLIPBOOKS.bat sim and render steps match specs.py');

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
    const fakeJwHelper = path.join(batTestDir, 'fake_jw_helper.js');
    fs.writeFileSync(
      fakeJwHelper,
      [
        `'use strict';`,
        `const fs = require('node:fs');`,
        `const path = require('node:path');`,
        `const mode = process.argv[2];`,
        `if (mode === 'run') {`,
        `  const expect = (process.env.JW_EXPECT || '').split(';').filter(Boolean);`,
        `  for (const p of expect) {`,
        `    fs.mkdirSync(path.dirname(p), { recursive: true });`,
        `    fs.writeFileSync(p, '{"ok":true}\\n', 'utf8');`,
        `  }`,
        `  if (process.env.JW_STEP === 'pack verify and signoff sheets' && process.env.P) {`,
        `    const pDir = process.env.P;`,
        `    const sDir = path.join(pDir, 'sheets');`,
        `    fs.mkdirSync(sDir, { recursive: true });`,
        `    const ov = path.join(sDir, 'partial_subset_overview.png');`,
        `    const st = path.join(sDir, 'death_sunward_core_strip_16f.png');`,
        `    const cr = path.join(sDir, 'death_sunward_core_crops_1to1_512.png');`,
        `    for (const sp of [ov, st, cr]) fs.writeFileSync(sp, 'PNGSTUB', 'utf8');`,
        `    fs.writeFileSync(path.join(pDir, 'bake_manifest.json'), JSON.stringify({`,
        `      overview_sheet: { path: ov },`,
        `      assets: { death_sunward_core: { contact_strip: { path: st }, native_crops: { sheet: { path: cr } } } },`,
        `    }), 'utf8');`,
        `    fs.writeFileSync(path.join(pDir, 'quality_report.json'), '{"passed":true}\\n', 'utf8');`,
        `  }`,
        `} else if (mode === 'copy') {`,
        `  const src = process.argv[3];`,
        `  const dst = process.argv[4];`,
        `  if (process.env.FAKE_JW_SKIP_COPY === '1') process.exit(0);`,
        `  if (src && fs.existsSync(src)) {`,
        `    fs.mkdirSync(dst, { recursive: true });`,
        `    fs.cpSync(src, dst, { recursive: true });`,
        `    if (process.env.FAKE_JW_DROP_SHEETS === '1') {`,
        `      const ov = path.join(dst, 'sheets', 'partial_subset_overview.png');`,
        `      if (fs.existsSync(ov)) fs.unlinkSync(ov);`,
        `    }`,
        `    if (process.env.FAKE_JW_EMPTY_MANIFEST === '1') {`,
        `      fs.writeFileSync(path.join(dst, 'quality_report.json'), '', 'utf8');`,
        `    }`,
        `  }`,
        `}`,
      ].join('\n') + '\n',
      'utf8'
    );
    const fakeJw = path.join(batTestDir, 'fake_jw.bat');
    fs.writeFileSync(
      fakeJw,
      [
        '@echo off',
        `>> "${jwLog}" echo JW %*`,
        'if /i "%~1"=="run" goto :jw_run',
        'if /i "%~1"=="copy" goto :jw_copy',
        'exit /b 0',
        ':jw_run',
        `>> "${jwLog}" echo STEP=%JW_STEP% B=%B% P=%P% GPU=%PC_GPU_MODE% WEIGHT=%PC_GPU_WEIGHT%`,
        'if defined FAKE_JW_SIM_EXIT if /i "%JW_STEP:~0,4%"=="sim " exit /b %FAKE_JW_SIM_EXIT%',
        'if defined FAKE_JW_NO_SIM_MARKER if /i "%JW_STEP:~0,4%"=="sim " exit /b 0',
        'if defined FAKE_JW_RENDER_EXIT if /i "%JW_STEP:~0,7%"=="render " exit /b %FAKE_JW_RENDER_EXIT%',
        'if defined FAKE_JW_PACK_EXIT if /i "%JW_STEP%"=="pack verify and signoff sheets" exit /b %FAKE_JW_PACK_EXIT%',
        `"${process.execPath}" "${fakeJwHelper}" run`,
        'exit /b %ERRORLEVEL%',
        ':jw_copy',
        `"${process.execPath}" "${fakeJwHelper}" copy "%~2" "%~3"`,
        'exit /b %ERRORLEVEL%',
      ].join('\r\n') + '\r\n',
      'utf8'
    );

    const makeFullHead = (leaf, pilExe = pyExe) => {
      const p = path.join(batTestDir, `fake_full_head_${leaf}.bat`);
      fs.writeFileSync(
        p,
        [
          '@echo off',
          'if /i "%~1"=="init" (',
          `  set "JW=${fakeJw}"`,
          `  set "JW_TOOLS=${path.join(ROOT, 'tools', 'pc')}"`,
          '  set "JW_BLENDER=blender.exe"',
          `  set "JW_PIL=${pilExe}"`,
          `  set "OJ_REPO=${fakeRepo}"`,
          `  set "OJ_OUT=${fakeOut}"`,
          `  set "OJ_ST=${path.join(fakeOut, 'status.txt')}"`,
          `  set "OJ_LEAF=${leaf}"`,
          `  set "VT=${fakeVt}"`,
          '  exit /b 0',
          ')',
          'if /i "%~1"=="checkout" (',
          `  >> "${jwLog}" echo HEAD_CHECKOUT %2 %3`,
          '  exit /b 0',
          ')',
          'if /i "%~1"=="tail" (',
          `  >> "${jwLog}" echo HEAD_TAIL`,
          '  if defined FAKE_TAIL_EXIT exit /b %FAKE_TAIL_EXIT%',
          `  findstr /b /c:"JW fail " "${jwLog}" >nul 2>&1 && exit /b 1`,
          '  exit /b 0',
          ')',
          'exit /b 0',
        ].join('\r\n') + '\r\n',
        'utf8'
      );
      return p;
    };
    const clearPackDir = () => {
      const packDir = path.join(fakeOut, 'pack');
      if (fs.existsSync(packDir)) {
        for (const f of fs.readdirSync(packDir)) fs.rmSync(path.join(packDir, f), { recursive: true, force: true });
      }
    };
    const clearTempScratches = () => {
      for (const f of fs.readdirSync(fakeTemp)) {
        if (f.startsWith('voidsworn-run-')) fs.rmSync(path.join(fakeTemp, f), { recursive: true, force: true });
      }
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
    const passScratchLog = fs.readFileSync(path.join(batTestDir, 'scratch_leaf_ok.txt'), 'utf8');
    assert.match(passScratchLog, /job scratch removed after PASS:/i,
      'clean pass must log scratch removal outside OJ_OUT:\n' + passScratchLog);
    assert.equal(fs.existsSync(path.join(fakeOut, 'status.txt')), false,
      'post-tail scratch cleanup must not mutate OJ_OUT\\status.txt after tail');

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

    // (v) Artoo review fault probe 1: blocked preflight_py.txt redirect with bad JW_PIL must fail closed BEFORE checkout.
    fs.unlinkSync(jwLog);
    const prefLogPath = path.join(fakeOut, 'preflight_py.txt');
    fs.writeFileSync(prefLogPath, 'blocked', 'utf8');
    spawnSync('attrib', ['+R', prefLogPath], { windowsHide: true });
    try {
      const rBlockedPref = spawnSync(
        process.env.ComSpec || 'cmd.exe',
        ['/d', '/s', '/c', `""${BAT_PATH}" ${pin} voidsworn"`],
        {
          cwd: batTestDir,
          env: { ...testEnv, OPUS_JOB_HEAD_PREMERGE: '1', OPUS_JOB_HEAD: makeFullHead('leaf_blocked_preflight', process.execPath) },
          encoding: 'utf8',
          windowsHide: true,
          windowsVerbatimArguments: true,
          timeout: 30000,
        }
      );
      const jwLogBP = fs.readFileSync(jwLog, 'utf8');
      assert.notEqual(rBlockedPref.status, 0, 'blocked preflight log must exit nonzero:\n' + rBlockedPref.stdout + rBlockedPref.stderr + jwLogBP);
      assert.match(jwLogBP, /JW fail "preflight: failed to open .*preflight_py\.txt"/i,
        'blocked preflight log must call job_wrap fail:\n' + jwLogBP);
      assert.doesNotMatch(jwLogBP, /HEAD_CHECKOUT|^STEP=|^JW run /m,
        'blocked preflight log must stop before checkout/sim/render:\n' + jwLogBP);
    } finally {
      spawnSync('attrib', ['-R', prefLogPath], { windowsHide: true });
    }

    // (vi) Artoo review fault probe 2: blocked sim_sunward.txt redirect must fail closed before render/pack/copy and keep scratch.
    fs.unlinkSync(jwLog);
    clearPackDir();
    clearTempScratches();
    const prevPtrSim = fs.readFileSync(ptrPath, 'utf8').trim();
    const simLogPath = path.join(fakeOut, 'sim_sunward.txt');
    fs.writeFileSync(simLogPath, 'blocked', 'utf8');
    spawnSync('attrib', ['+R', simLogPath], { windowsHide: true });
    try {
      const rBlockedSim = spawnSync(
        process.env.ComSpec || 'cmd.exe',
        ['/d', '/s', '/c', `""${BAT_PATH}" ${pin} voidsworn"`],
        {
          cwd: batTestDir,
          env: { ...testEnv, OPUS_JOB_HEAD_PREMERGE: '1', OPUS_JOB_HEAD: makeFullHead('leaf_blocked_sim') },
          encoding: 'utf8',
          windowsHide: true,
          windowsVerbatimArguments: true,
          timeout: 30000,
        }
      );
      const jwLogBSim = fs.readFileSync(jwLog, 'utf8');
      assert.notEqual(rBlockedSim.status, 0, 'blocked sim log must exit nonzero:\n' + rBlockedSim.stdout + rBlockedSim.stderr + jwLogBSim);
      assert.match(jwLogBSim, /JW fail "failed to open sim log: .*sim_sunward\.txt"/i,
        'blocked sim log must call job_wrap fail:\n' + jwLogBSim);
      assert.doesNotMatch(jwLogBSim, /STEP=render |STEP=pack |JW copy /i,
        'blocked sim log must not advance to render/pack/copy:\n' + jwLogBSim);
      assert.equal(fs.readFileSync(ptrPath, 'utf8').trim(), prevPtrSim, 'blocked sim log must leave latest_run.txt untouched');
      const keptSim = fs.readdirSync(fakeTemp).filter(d => d.startsWith('voidsworn-run-'));
      assert.equal(keptSim.length, 1, 'blocked sim log must keep failed scratch dir (never remove after failure)');
    } finally {
      spawnSync('attrib', ['-R', simLogPath], { windowsHide: true });
    }

    // (vii) Artoo review fault probe 3: blocked render_sunward.txt redirect must fail closed before pack/copy and keep scratch.
    fs.unlinkSync(jwLog);
    clearPackDir();
    clearTempScratches();
    const prevPtrRend = fs.readFileSync(ptrPath, 'utf8').trim();
    const renderLogPath = path.join(fakeOut, 'render_sunward.txt');
    fs.writeFileSync(renderLogPath, 'blocked', 'utf8');
    spawnSync('attrib', ['+R', renderLogPath], { windowsHide: true });
    try {
      const rBlockedRender = spawnSync(
        process.env.ComSpec || 'cmd.exe',
        ['/d', '/s', '/c', `""${BAT_PATH}" ${pin} voidsworn"`],
        {
          cwd: batTestDir,
          env: { ...testEnv, OPUS_JOB_HEAD_PREMERGE: '1', OPUS_JOB_HEAD: makeFullHead('leaf_blocked_render') },
          encoding: 'utf8',
          windowsHide: true,
          windowsVerbatimArguments: true,
          timeout: 30000,
        }
      );
      const jwLogBRend = fs.readFileSync(jwLog, 'utf8');
      assert.notEqual(rBlockedRender.status, 0, 'blocked render log must exit nonzero:\n' + rBlockedRender.stdout + rBlockedRender.stderr + jwLogBRend);
      assert.match(jwLogBRend, /JW fail "failed to open render log: .*render_sunward\.txt"/i,
        'blocked render log must call job_wrap fail:\n' + jwLogBRend);
      assert.doesNotMatch(jwLogBRend, /STEP=pack |JW copy /i,
        'blocked render log must not advance to pack/copy:\n' + jwLogBRend);
      assert.equal(fs.readFileSync(ptrPath, 'utf8').trim(), prevPtrRend, 'blocked render log must leave latest_run.txt untouched');
      const keptRend = fs.readdirSync(fakeTemp).filter(d => d.startsWith('voidsworn-run-'));
      assert.equal(keptRend.length, 1, 'blocked render log must keep failed scratch dir');
    } finally {
      spawnSync('attrib', ['-R', renderLogPath], { windowsHide: true });
    }

    // (viii) Artoo review fault probe 4: blocked pack.txt redirect must fail closed without copying or updating latest_run.txt.
    fs.unlinkSync(jwLog);
    clearPackDir();
    clearTempScratches();
    const prevPtrPack = fs.readFileSync(ptrPath, 'utf8').trim();
    const packLogPath = path.join(fakeOut, 'pack.txt');
    fs.writeFileSync(packLogPath, 'blocked', 'utf8');
    spawnSync('attrib', ['+R', packLogPath], { windowsHide: true });
    try {
      const rBlockedPack = spawnSync(
        process.env.ComSpec || 'cmd.exe',
        ['/d', '/s', '/c', `""${BAT_PATH}" ${pin} voidsworn"`],
        {
          cwd: batTestDir,
          env: { ...testEnv, OPUS_JOB_HEAD_PREMERGE: '1', OPUS_JOB_HEAD: makeFullHead('leaf_blocked_pack') },
          encoding: 'utf8',
          windowsHide: true,
          windowsVerbatimArguments: true,
          timeout: 30000,
        }
      );
      const jwLogBPack = fs.readFileSync(jwLog, 'utf8');
      assert.notEqual(rBlockedPack.status, 0, 'blocked pack log must exit nonzero:\n' + rBlockedPack.stdout + rBlockedPack.stderr + jwLogBPack);
      assert.match(jwLogBPack, /JW fail "failed to open pack log: .*pack\.txt"/i,
        'blocked pack log must call job_wrap fail:\n' + jwLogBPack);
      assert.doesNotMatch(jwLogBPack, /JW copy |JW note "Stage 1 Pick A verified/i,
        'blocked pack log must not copy or publish:\n' + jwLogBPack);
      assert.equal(fs.existsSync(path.join(boardRoot, 'runs', 'leaf_blocked_pack')), false,
        'blocked pack log must not create board run folder');
      assert.equal(fs.readFileSync(ptrPath, 'utf8').trim(), prevPtrPack,
        'blocked pack log must leave latest_run.txt untouched');
      const keptPack = fs.readdirSync(fakeTemp).filter(d => d.startsWith('voidsworn-run-'));
      assert.equal(keptPack.length, 1, 'blocked pack log must keep failed scratch dir');
    } finally {
      spawnSync('attrib', ['-R', packLogPath], { windowsHide: true });
    }

    // (ix) Artoo review fault probe 5: skipped copy (missing manifests) or missing/empty copied sheets MUST fail closed BEFORE advancing latest_run.txt.
    for (const [label, leaf, extraEnv, failRe] of [
      ['skipped copy (no manifests)', 'leaf_skip_copy', { FAKE_JW_SKIP_COPY: '1' }, /JW fail "copied board run missing bake_manifest\.json:/i],
      ['dropped copied sheet PNG', 'leaf_drop_sheet', { FAKE_JW_DROP_SHEETS: '1' }, /JW fail "copied board run missing or empty manifests or sheets:/i],
      ['empty copied quality_report.json', 'leaf_empty_qrep', { FAKE_JW_EMPTY_MANIFEST: '1' }, /JW fail "copied board run missing or empty manifests or sheets:/i],
    ]) {
      fs.unlinkSync(jwLog);
      clearPackDir();
      clearTempScratches();
      const prevPtrCheck = fs.readFileSync(ptrPath, 'utf8').trim();
      const rBadCopy = spawnSync(
        process.env.ComSpec || 'cmd.exe',
        ['/d', '/s', '/c', `""${BAT_PATH}" ${pin} voidsworn"`],
        {
          cwd: batTestDir,
          env: { ...testEnv, ...extraEnv, OPUS_JOB_HEAD_PREMERGE: '1', OPUS_JOB_HEAD: makeFullHead(leaf) },
          encoding: 'utf8',
          windowsHide: true,
          windowsVerbatimArguments: true,
          timeout: 30000,
        }
      );
      const jwLogCopy = fs.readFileSync(jwLog, 'utf8');
      assert.notEqual(rBadCopy.status, 0, `${label} must exit nonzero:\n` + jwLogCopy);
      assert.match(jwLogCopy, failRe, `${label} must trigger expected fail:\n` + jwLogCopy);
      assert.doesNotMatch(jwLogCopy, /JW note "Stage 1 Pick A verified/i, `${label} must not publish note:\n` + jwLogCopy);
      assert.equal(fs.readFileSync(ptrPath, 'utf8').trim(), prevPtrCheck, `${label} must leave latest_run.txt untouched`);
      const keptCopy = fs.readdirSync(fakeTemp).filter(d => d.startsWith('voidsworn-run-'));
      assert.equal(keptCopy.length, 1, `${label} must keep failed scratch dir`);
    }

    // (x) Exit code preservation across tail: preflight exit 9, render watchdog exit 124, pack exit 3, and tail exit 7 on PASS.
    fs.unlinkSync(jwLog);
    const rPref9 = spawnSync(
      process.env.ComSpec || 'cmd.exe',
      ['/d', '/s', '/c', `""${BAT_PATH}" ${pin} voidsworn"`],
      {
        cwd: batTestDir,
        env: { ...testEnv, FAKE_TAIL_EXIT: '0', OPUS_JOB_HEAD_PREMERGE: '1', OPUS_JOB_HEAD: makeFullHead('leaf_pref_9', process.execPath) },
        encoding: 'utf8',
        windowsHide: true,
        windowsVerbatimArguments: true,
        timeout: 30000,
      }
    );
    const jwLogPref9 = fs.readFileSync(jwLog, 'utf8');
    assert.equal(rPref9.status, 9, 'preflight exit 9 must survive tail (even if tail returns 0):\n' + jwLogPref9);
    assert.match(jwLogPref9, /HEAD_TAIL/, 'preflight exit 9 must still run head tail:\n' + jwLogPref9);

    fs.unlinkSync(jwLog);
    clearPackDir();
    clearTempScratches();
    const rRender124 = spawnSync(
      process.env.ComSpec || 'cmd.exe',
      ['/d', '/s', '/c', `""${BAT_PATH}" ${pin} voidsworn"`],
      {
        cwd: batTestDir,
        env: { ...testEnv, FAKE_JW_RENDER_EXIT: '124', FAKE_TAIL_EXIT: '0', OPUS_JOB_HEAD_PREMERGE: '1', OPUS_JOB_HEAD: makeFullHead('leaf_render_124') },
        encoding: 'utf8',
        windowsHide: true,
        windowsVerbatimArguments: true,
        timeout: 30000,
      }
    );
    const jwLogR124 = fs.readFileSync(jwLog, 'utf8');
    assert.equal(rRender124.status, 124, 'render watchdog exit 124 must survive tail:\n' + jwLogR124);
    assert.match(jwLogR124, /HEAD_TAIL/, 'render watchdog exit 124 must still run head tail:\n' + jwLogR124);
    assert.equal(fs.readdirSync(fakeTemp).filter(d => d.startsWith('voidsworn-run-')).length, 1,
      'failed render 124 must keep failed scratch dir');

    fs.unlinkSync(jwLog);
    clearPackDir();
    clearTempScratches();
    const rPack3 = spawnSync(
      process.env.ComSpec || 'cmd.exe',
      ['/d', '/s', '/c', `""${BAT_PATH}" ${pin} voidsworn"`],
      {
        cwd: batTestDir,
        env: { ...testEnv, FAKE_JW_PACK_EXIT: '3', FAKE_TAIL_EXIT: '0', OPUS_JOB_HEAD_PREMERGE: '1', OPUS_JOB_HEAD: makeFullHead('leaf_pack_3') },
        encoding: 'utf8',
        windowsHide: true,
        windowsVerbatimArguments: true,
        timeout: 30000,
      }
    );
    const jwLogP3 = fs.readFileSync(jwLog, 'utf8');
    assert.equal(rPack3.status, 3, 'pack exit 3 must survive tail:\n' + jwLogP3);
    assert.match(jwLogP3, /HEAD_TAIL/, 'pack exit 3 must still run head tail:\n' + jwLogP3);
    assert.equal(fs.readdirSync(fakeTemp).filter(d => d.startsWith('voidsworn-run-')).length, 1,
      'failed pack 3 must keep failed scratch dir');
    const pack3ScratchLog = fs.readFileSync(path.join(batTestDir, 'scratch_leaf_pack_3.txt'), 'utf8');
    assert.match(pack3ScratchLog, /job scratch kept for a day after exit 3 \(newest failure of neon3562death\):/i,
      'pack exit 3 with tail exit 0 must finalize scratch with bake code 3:\n' + pack3ScratchLog);

    fs.unlinkSync(jwLog);
    clearPackDir();
    clearTempScratches();
    const rPack3Tail7 = spawnSync(
      process.env.ComSpec || 'cmd.exe',
      ['/d', '/s', '/c', `""${BAT_PATH}" ${pin} voidsworn"`],
      {
        cwd: batTestDir,
        env: { ...testEnv, FAKE_JW_PACK_EXIT: '3', FAKE_TAIL_EXIT: '7', OPUS_JOB_HEAD_PREMERGE: '1', OPUS_JOB_HEAD: makeFullHead('leaf_pack_3_tail_7') },
        encoding: 'utf8',
        windowsHide: true,
        windowsVerbatimArguments: true,
        timeout: 30000,
      }
    );
    const jwLogP3T7 = fs.readFileSync(jwLog, 'utf8');
    assert.equal(rPack3Tail7.status, 3, 'pack exit 3 must take precedence over tail exit 7:\n' + jwLogP3T7);
    assert.match(jwLogP3T7, /HEAD_TAIL/, 'pack exit 3 + tail exit 7 must still run head tail:\n' + jwLogP3T7);
    assert.equal(fs.readdirSync(fakeTemp).filter(d => d.startsWith('voidsworn-run-')).length, 1,
      'pack exit 3 + tail exit 7 must keep failed scratch dir');
    const pack3Tail7ScratchLog = fs.readFileSync(path.join(batTestDir, 'scratch_leaf_pack_3_tail_7.txt'), 'utf8');
    assert.match(pack3Tail7ScratchLog, /job scratch kept for a day after exit 3 \(newest failure of neon3562death\):/i,
      'pack exit 3 + tail exit 7 must finalize scratch with bake code 3:\n' + pack3Tail7ScratchLog);

    fs.unlinkSync(jwLog);
    clearPackDir();
    clearTempScratches();
    const rTail7 = spawnSync(
      process.env.ComSpec || 'cmd.exe',
      ['/d', '/s', '/c', `""${BAT_PATH}" ${pin} voidsworn"`],
      {
        cwd: batTestDir,
        env: { ...testEnv, FAKE_TAIL_EXIT: '7', OPUS_JOB_HEAD_PREMERGE: '1', OPUS_JOB_HEAD: makeFullHead('leaf_tail_7') },
        encoding: 'utf8',
        windowsHide: true,
        windowsVerbatimArguments: true,
        timeout: 30000,
      }
    );
    const jwLogT7 = fs.readFileSync(jwLog, 'utf8');
    assert.equal(rTail7.status, 7, 'tail exit 7 must surface when bake succeeds:\n' + jwLogT7);
    assert.match(jwLogT7, /HEAD_TAIL/, 'tail exit 7 probe must run head tail:\n' + jwLogT7);
    const tail7ScratchDirs = fs.readdirSync(fakeTemp).filter(d => d.startsWith('voidsworn-run-'));
    assert.equal(tail7ScratchDirs.length, 1, 'tail-only failure (exit 7) must keep scratch directory');
    assert.equal(
      fs.readFileSync(path.join(fakeTemp, tail7ScratchDirs[0], '.voidsworn-run-failed'), 'utf8').trim(),
      'neon3562death',
      'tail-only failure scratch must carry .voidsworn-run-failed job key'
    );
    const tail7ScratchLog = fs.readFileSync(path.join(batTestDir, 'scratch_leaf_tail_7.txt'), 'utf8');
    assert.match(tail7ScratchLog, /job scratch kept for a day after exit 7 \(newest failure of neon3562death\):/i,
      'tail exit 7 must log scratch kept after exit 7:\n' + tail7ScratchLog);
    assert.doesNotMatch(tail7ScratchLog, /job scratch removed after PASS/i,
      'tail exit 7 must never log scratch removed after PASS:\n' + tail7ScratchLog);
    assert.equal(fs.existsSync(path.join(fakeOut, 'status.txt')), false,
      'tail exit 7 post-tail scratch cleanup must not mutate OJ_OUT\\status.txt');

    // (xi) Issue 4612: clean job plans. FAKE_JW_NO_SIM_MARKER makes a sim step exit 0 and write no mantaflow.json, which is
    // what the geometry-only Meridian builder does. Meridian must still finish, and each fire core must still stop.
    const runPlan = (leaf, filter, extraEnv = {}) => {
      fs.unlinkSync(jwLog);
      clearPackDir();
      clearTempScratches();
      const r = spawnSync(
        process.env.ComSpec || 'cmd.exe',
        ['/d', '/s', '/c', `""${BAT_PATH}" ${pin} ${filter}"`],
        {
          cwd: batTestDir,
          env: { ...testEnv, ...extraEnv, OPUS_JOB_HEAD_PREMERGE: '1', OPUS_JOB_HEAD: makeFullHead(leaf) },
          encoding: 'utf8',
          windowsHide: true,
          windowsVerbatimArguments: true,
          timeout: 60000,
        }
      );
      const log = fs.readFileSync(jwLog, 'utf8');
      return { status: r.status, log, steps: [...log.matchAll(/^STEP=(.+?) B=/gm)].map(m => m[1]) };
    };
    const simStep = builder => `sim ${builder} Mantaflow 192`;
    const renderStep = builder => `render ${builder} Cycles GPU 512`;
    const packStep = 'pack verify and signoff sheets';

    const fullPlan = runPlan('leaf_plan_full', '');
    assert.equal(fullPlan.status, 0, 'a clean full job must pass:\n' + fullPlan.log);
    assert.deepEqual(fullPlan.steps,
      [...simRows.map(row => simStep(row[1])), ...specRows.map(row => renderStep(row[1])), packStep],
      'a clean full job must simulate only the fire cores, render all 7 and pack');

    const meridianPlan = runPlan('leaf_plan_meridian', 'meridian', { FAKE_JW_NO_SIM_MARKER: '1' });
    assert.equal(meridianPlan.status, 0, 'a clean Meridian job must pass without mantaflow.json:\n' + meridianPlan.log);
    assert.deepEqual(meridianPlan.steps, [renderStep('meridian'), packStep], 'a Meridian job must render and pack with no sim step');

    for (const [, builder] of simRows) {
      const noMarker = runPlan(`leaf_no_marker_${builder}`, builder, { FAKE_JW_NO_SIM_MARKER: '1' });
      assert.notEqual(noMarker.status, 0, `${builder} without mantaflow.json must exit nonzero:\n` + noMarker.log);
      assert.ok(noMarker.log.includes(`JW fail "sim ${builder} produced no mantaflow.json"`),
        `${builder} must still require its cache marker:\n` + noMarker.log);
      assert.deepEqual(noMarker.steps, [simStep(builder)], `${builder} without its cache marker must stop before render`);
    }

    pass('Windows cmd.exe launcher tests (CSV, preflight, blocked-log guards, copied manifest/sheet check, exit-code preservation, TEMP scratch isolation, atomic latest_run.txt, clean full and Meridian plans)');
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
    'for k in ("death_sunward_core", "death_hullbreaker_core"):',
    '    assert specs.ASSETS[k]["requires_mantaflow"] and specs.ASSETS[k]["mantaflow_res"] == 192 and specs.ASSETS[k]["noise_scale"] == 0',
    'assert not specs.ASSETS["death_meridian_arc_blast"]["requires_mantaflow"] and specs.ASSETS["death_meridian_arc_blast"]["mantaflow_res"] == 0',
    'assert "damage_vent" in specs.ASSETS and "damage_vent" not in specs.ASSET_ORDER',
    'bad1 = dict(mode="cpu-smoke", status="baked_gpu", records={"death_sunward_core": dict(mode="cpu-smoke", backend="CPU", device=["CPU"], tile=512, resolution=192, noise_scale=2)})',
    'assert quality_gate.validate_manifest_provenance(bad1, allow_cpu_selftest=False)',
    'bad2 = dict(mode="optix-full", status="placeholder", records={"death_chorus_ichor": dict(mode="optix-full", status="placeholder", backend="OPTIX", device=["RTX 5080"], tile=512)})',
    'assert quality_gate.validate_manifest_provenance(bad2, allow_cpu_selftest=False)',
    'good = dict(mode="optix-full", status="baked_gpu", records={"death_sunward_core": dict(mode="optix-full", status="baked_gpu", backend="OPTIX", device=["NVIDIA GeForce RTX 5080"], tile=512, resolution=192, noise_scale=0)})',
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
    '            n_arr = np.full((tile, tile, 4), (120, 140, 250, 0), dtype=np.uint8)',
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
    '# A late missing channel on the second asset must stop the entire batch before any writes.',
    'for channel in ("normal", "roughness"):',
    '    frame = src / "death_chorus_ichor" / f"{channel}_15.png"',
    '    hidden = frame.rename(frame.with_suffix(".held"))',
    '    failed_dst = base / f"missing_{channel}"',
    '    try:',
    '        cli = subprocess.run([sys.executable, "-B", str(vfx_dir / "pack_and_sheets.py"), str(src), str(failed_dst),',
    '            "--commit", sha_a, "--assets", "death_sunward_core,death_chorus_ichor", "--allow-cpu-selftest"], capture_output=True, text=True)',
    '        assert cli.returncode != 0 and frame.name in cli.stderr and "death_chorus_ichor" in cli.stderr, (cli.stdout, cli.stderr)',
    '        assert not failed_dst.exists() or not any(failed_dst.iterdir()), list(failed_dst.iterdir())',
    '    finally:',
    '        hidden.rename(frame)',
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
    'for channel, neutral, solid in (("normal", (128, 128, 255), (120, 140, 250)), ("roughness", (153, 153, 153), (40, 40, 40))):',
    '    with Image.open(dst / man["assets"]["death_chorus_ichor"]["files"][channel]["file"]) as aux:',
    '        assert aux.getpixel((0, 0)) == (*neutral, 255)',
    '        assert aux.getpixel((tile // 2, tile // 2)) == (*solid, 255)',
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
    '# The folder also holds the stale Dec 24 Meridian record (issue 4612). It is not selected, so it must not block this pack.',
    '(p15_src / "bake.json").write_text(json.dumps(dict(',
    '    mode="optix-full", status="baked_gpu",',
    '    records={"death_sunward_core": dict(asset="death_sunward_core", mode="optix-full", status="baked_gpu", backend="OPTIX", device=["NVIDIA GeForce RTX 5080"], resolution=192, noise_scale=0, tile=t512, samples=48),',
    '        "death_meridian_arc_blast": dict(asset="death_meridian_arc_blast", mode="optix-full", status="baked_gpu", backend="OPTIX", device=["NVIDIA GeForce RTX 5080"], resolution=192, noise_scale=2, tile=1024, samples=64)}',
    '), indent=2), encoding="utf-8")',
    `cli = subprocess.run([sys.executable, "-B", ${JSON.stringify(packPyPosix)}, str(p15_src), str(p15_dst), "--commit", sha_a, "--assets", "death_sunward_core"], capture_output=True, text=True)`,
    'assert cli.returncode == 0, f"peak-15 512px CLI pack failed ({cli.returncode}): {cli.stdout}\\n{cli.stderr}"',
    'm15 = json.loads((p15_dst / "bake_manifest.json").read_text(encoding="utf-8"))',
    'assert list(m15["source"]["records"]) == ["death_sunward_core"], list(m15["source"]["records"])',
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
    '# Codex Blocking #1 regression: white alpha-24 faint frame (f06, composited RGB 33,37,45) MUST NOT beat opaque bright frame (f00 or f03, RGB 140,140,140)',
    'faint_src = base / "bake_faint_hero"; faint_dst = base / "pack_faint_hero"',
    'ad_fh = faint_src / "death_sunward_core"; ad_fh.mkdir(parents=True, exist_ok=True)',
    'faint_frames_f00 = []',
    'disk_mask = rr5 <= 0.68',
    'for i in range(16):',
    '    arr = np.zeros((t512, t512, 4), dtype=np.uint8)',
    '    if i == 0:',
    '        arr[disk_mask] = (140, 140, 140, 255)',
    '    else:',
    '        arr[disk_mask] = (255, 255, 255, 24)',
    '    faint_frames_f00.append(arr)',
    '    Image.fromarray(arr, mode="RGBA").save(ad_fh / f"lit_{i:02d}.png")',
    'rep_faint_f00 = quality_gate.evaluate_asset_frames("death_sunward_core", faint_frames_f00, allow_cpu_selftest=False)',
    'assert rep_faint_f00["pass"], f"Expected production Sunward gate to pass without threshold changes: {rep_faint_f00}"',
    'assert rep_faint_f00["hero_frame"] == 0, f"Opaque bright f00 must beat white alpha-24 f06: {rep_faint_f00}"',
    'assert rep_faint_f00["frames"][6]["luma_p95"] == 255.0 and rep_faint_f00["frames"][6]["vis_luma_p95"] <= 25.0, rep_faint_f00["frames"][6]',
    '(faint_src / "bake.json").write_text(json.dumps(dict(',
    '    mode="optix-full", status="baked_gpu",',
    '    records={"death_sunward_core": dict(asset="death_sunward_core", mode="optix-full", status="baked_gpu", backend="OPTIX", device=["NVIDIA GeForce RTX 5080"], resolution=192, noise_scale=0, tile=t512, samples=48)}',
    '), indent=2), encoding="utf-8")',
    'man_faint = pack_and_sheets.pack_all(faint_src, faint_dst, assets_arg="death_sunward_core", allow_cpu_selftest=False, commit=sha_a)',
    'a_faint = man_faint["assets"]["death_sunward_core"]',
    'assert a_faint["hero_frame"] == 0, a_faint',
    'assert a_faint["native_crops"]["crops"]["peak"]["frame"] == 0, a_faint["native_crops"]',
    'peak_crop_rgb = np.array(Image.open(faint_dst / "crops" / a_faint["native_crops"]["crops"]["peak"]["file"]))',
    'assert tuple(int(v) for v in peak_crop_rgb[t512 // 2, t512 // 2, :3]) == (140, 140, 140), peak_crop_rgb[t512 // 2, t512 // 2, :3]',
    '# Also verify mid-window opaque f03 beats faint white alpha-24 f06, and late opaque f14 beats faint white alpha-24 f00..f13',
    'faint_frames_f03 = [faint_frames_f00[1].copy() for _ in range(16)]',
    'faint_frames_f03[3] = faint_frames_f00[0].copy()',
    'rep_faint_f03 = quality_gate.evaluate_asset_frames("death_sunward_core", faint_frames_f03, allow_cpu_selftest=False)',
    'assert rep_faint_f03["pass"] and rep_faint_f03["hero_frame"] == 3, rep_faint_f03',
    'faint_frames_f14 = [faint_frames_f00[1].copy() for _ in range(16)]',
    'faint_frames_f14[14] = faint_frames_f00[0].copy()',
    'rep_faint_f14 = quality_gate.evaluate_asset_frames("death_sunward_core", faint_frames_f14, allow_cpu_selftest=False)',
    'assert rep_faint_f14["pass"] and rep_faint_f14["hero_frame"] == 14, rep_faint_f14',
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

  // 3c. Issue 4612: the baker's carry-over and the direct packer refuse the same stale records. Both real paths run here.
  // Blender and the asset builders are stubbed, so bake_all.main() still reads, prunes and writes a real bake.json.
  const specCheck = [
    'import json, pathlib, sys, types',
    'vfx_dir, live_manifest, tmp = (pathlib.Path(a) for a in sys.argv[1:4])',
    'sys.path.insert(0, str(vfx_dir))',
    'import quality_gate, pack_and_sheets, specs',
    'M, S, H, E, V = "death_meridian_arc_blast", "death_sunward_core", "death_hullbreaker_core", "death_eclipse_void", "damage_vent"',
    'cases = [',
    '    ("Dec 24 Meridian sim", M, dict(resolution=192, noise_scale=2), False),',
    '    ("Meridian with a sim resolution", M, dict(resolution=192, noise_scale=0), False),',
    '    ("Meridian with wavelet noise", M, dict(resolution=0, noise_scale=2), False),',
    '    ("Meridian, zero fields", M, dict(resolution=0, noise_scale=0), True),',
    '    ("Meridian, no fields", M, dict(), True),',
    '    ("Eclipse, no fields", E, dict(), True),',
    '    ("damage_vent, zero fields", V, dict(resolution=0, noise_scale=0), True),',
    ']',
    'for fire in (S, H):',
    '    cases += [',
    '        (f"{fire} now", fire, dict(resolution=192, noise_scale=0), True),',
    '        (f"{fire} wavelet", fire, dict(resolution=192, noise_scale=2), False),',
    '        (f"{fire} low resolution", fire, dict(resolution=96, noise_scale=0), False),',
    '        (f"{fire} no noise_scale", fire, dict(resolution=192), False),',
    '        (f"{fire} no fields", fire, dict(), False),',
    '    ]',
    'def gpu(asset, fields):',
    '    return dict(asset=asset, mode="optix-full", status="baked_gpu", backend="OPTIX", device=["NVIDIA GeForce RTX 5080"], tile=1024, samples=64, **fields)',
    'def bake_json(records):',
    '    return dict(mode="optix-full", status="baked_gpu", records=records)',
    '# Blender stand-ins. Each builder returns the record its real one writes for a geometry-only core.',
    'sys.modules["bpy"] = types.SimpleNamespace(app=types.SimpleNamespace(version_string="stub"))',
    'sys.modules["common"] = types.SimpleNamespace(LOOK_FILE=live_manifest)',
    'for name in ("chorus", "damage_vent", "eclipse", "glasswright", "hullbreaker", "meridian", "sunward"):',
    '    sys.modules["build_" + name] = types.SimpleNamespace(run=lambda *a, **k: gpu("death_glasswright_shatter", dict(resolution=0, noise_scale=0)))',
    'import bake_all',
    'assert bake_all.record_matches_live_spec is quality_gate.record_matches_live_spec, "the baker must use the shared predicate"',
    'for n, (label, asset, fields, fresh) in enumerate(cases):',
    '    rec = gpu(asset, fields)',
    '    before = json.dumps(rec)',
    '    assert quality_gate.record_matches_live_spec(asset, rec) is fresh, label',
    '    errors = quality_gate.validate_manifest_provenance(bake_json({asset: rec}))',
    '    assert (errors == []) if fresh else (len(errors) == 1 and "stale record" in errors[0] and asset in errors[0]), (label, errors)',
    '    src = tmp / "spec_units" / str(n)',
    '    src.mkdir(parents=True)',
    '    (src / "bake.json").write_text(json.dumps(bake_json({asset: rec})), encoding="utf-8")',
    '    # Direct pack: a stale record stops at the gate. A fresh one gets past it, to the frames this fixture leaves out.',
    '    try:',
    '        pack_and_sheets.pack_all(src, src / "pack", assets_arg=asset, commit="a" * 40)',
    '        raise AssertionError(label + ": a pack with no frames must fail")',
    '    except ValueError as exc:',
    '        assert ("missing rendered frame" if fresh else "stale record") in str(exc), (label, str(exc))',
    '        assert ("stale record" in str(exc)) is not fresh, (label, str(exc))',
    '    # Bake something else into the same folder: the old record is carried over only when it is fresh.',
    '    sys.argv = ["bake_all.py", "--", str(src), "--phase", "render", "--assets", "death_glasswright_shatter"]',
    '    bake_all.main()',
    '    kept = json.loads((src / "bake.json").read_text(encoding="utf-8"))["records"]',
    '    assert set(kept) == ({asset, "death_glasswright_shatter"} if fresh else {"death_glasswright_shatter"}), (label, list(kept))',
    '    assert json.dumps(rec) == before, label + ": the predicate must not change the record"',
    'assert not quality_gate.record_matches_live_spec("death_unknown", {})',
    '# A stale record blocks its own asset only. The packer leaves unselected records out of the manifest.',
    'mixed = bake_json({S: gpu(S, dict(resolution=192, noise_scale=0)), M: gpu(M, dict(resolution=192, noise_scale=2))})',
    'assert quality_gate.validate_manifest_provenance(mixed, selected=[S]) == []',
    'assert len(quality_gate.validate_manifest_provenance(mixed, selected=[S, M])) == 1',
    'assert len(quality_gate.validate_manifest_provenance(mixed)) == 1',
    '# Every other provenance rule still covers unselected records.',
    'mixed["records"][M]["backend"] = "CPU"',
    'assert any("expected GPU backend" in e for e in quality_gate.validate_manifest_provenance(mixed, selected=[S]))',
    '# The CPU self-test bakes at a tiny resolution, so it skips the live spec.',
    'cpu = dict(mode="cpu-selftest", status="selftest_cpu", records={S: dict(mode="cpu-selftest", status="selftest_cpu", backend="CPU", device=["CPU"], resolution=24, noise_scale=0, tile=64)})',
    'assert quality_gate.validate_manifest_provenance(cpu, allow_cpu_selftest=True) == []',
    'assert quality_gate.validate_manifest_provenance(cpu)',
    '# The records behind the art the game ships today are all fresh.',
    'live = json.loads(live_manifest.read_text(encoding="utf-8"))["source"]',
    'assert set(live["records"]) == set(specs.ASSET_ORDER)',
    'assert quality_gate.validate_manifest_provenance(live) == []',
    'print(f"PY_SPEC_OK cases={len(cases)}")',
  ].join('\n');
  const specPy = path.join(tmpRoot, 'spec_check.py');
  fs.writeFileSync(specPy, specCheck + '\n', 'utf8');
  const specCheckRes = spawnSync(pyExe, ['-B', specPy, VFX_DIR, LIVE_MANIFEST, tmpRoot], {
    cwd: ROOT,
    encoding: 'utf8',
    windowsHide: true,
    env: { ...process.env, PC_RUNNER_TEST: '1', PC_GPU_MODE: 'none', PYTHONDONTWRITEBYTECODE: '1', TEMP: tmpRoot, TMP: tmpRoot },
    timeout: 60000,
  });
  assert.ok(specCheckRes.status === 0 && specCheckRes.stdout.includes('PY_SPEC_OK cases=17'),
    `spec predicate checks failed (exit ${specCheckRes.status}):\n${specCheckRes.stdout}\n${specCheckRes.stderr}`);
  pass('Baker carry-over and direct packer reject the same stale records (17 cases)');

  // 3d. Issue 4631: Ryan rejected the first Meridian lightning as a white six-spoke snowflake with an empty middle.
  // Each fault he named is one rule here, plus one for the heat the game reads from the thickness map. The shipped art
  // passes them all. A drawn white snowflake with a cold thickness map fails them all.
  const arcCheck = [
    'import pathlib, sys',
    'import numpy as np',
    'from PIL import Image',
    'def cells(path, step):',
    '    with Image.open(path) as im:',
    '        a = np.array(im.convert("RGBA"))',
    '    t = a.shape[0] // 4',
    '    return [a[(i // 4) * t:(i // 4 + 1) * t:step, (i % 4) * t:(i % 4 + 1) * t:step] for i in range(16)]',
    'def widest_dark_sector(solid, band, angle):',
    '    count = np.bincount((angle[solid & band] // 10).astype(int) % 36, minlength=36)',
    '    if not count.any():',
    '        return 360',
    '    lit = "".join("1" if n > 0.10 * count.max() else "0" for n in count) * 2',
    '    return 10 * max(len(run) for run in lit.split("1"))',
    'def faults(color, thickness):',
    '    n = color[0].shape[0]',
    '    y, x = (np.indices((n, n)) - (n - 1) / 2) / (n / 2)',
    '    radius, angle = np.hypot(x, y), np.degrees(np.arctan2(-y, x)) % 360',
    '    solid = [f[:, :, 3] >= 250 for f in color]',
    '    out = {}',
    '    def rule(name, ok, seen):',
    '        if not ok:',
    '            out[name] = seen',
    '    # The game keeps thin glow, so every pixel it can show counts.',
    '    rgb = np.concatenate([f[f[:, :, 3] > 16][:, :3] for f in color]).astype(float)',
    '    red, green, blue = rgb.mean(0)',
    '    cyan, white = (rgb[:, 0] < 110).mean(), (rgb[:, 0] > 200).mean()',
    '    rule("bleached", red < 100 and 130 < green < 215 and blue > 225 and cyan >= 0.70 and 0.01 < white < 0.15, [round(float(v), 3) for v in (red, green, blue, cyan, white)])',
    '    band = (radius > 0.18) & (radius < 0.85)',
    '    dark = [widest_dark_sector(solid[i], band, angle) for i in range(11)]',
    '    rule("snowflake", min(dark) >= 60 and sum(dark) / 11 >= 100, dark)',
    '    heart = radius < 0.05',
    '    core = [round(float((f[heart][:, :3] @ (0.2126, 0.7152, 0.0722) * f[heart][:, 3]).mean() / 255 ** 2), 2) for f in color]',
    '    rule("hollow or lingering flash", min(core[:4]) >= 0.70 and max(core[6:]) <= 0.50, core)',
    '    k = n // 24',
    '    coarse = [s[:k * 24, :k * 24].reshape(24, k, 24, k).mean((1, 3)) > 0.01 for s in solid]',
    '    same = [round(float((coarse[a] & coarse[b]).sum() / max(1, (coarse[a] | coarse[b]).sum())), 2) for a, b in ((1, 8), (4, 8), (4, 10))]',
    '    rule("frozen skeleton", max(same) <= 0.40, same)',
    '    # fx_death_vfx heat: thickness red (depth) and blue (heat) keep the arcs lit through the smoke shader.',
    '    t = np.concatenate([f[f[:, :, 3] >= 250] for f in thickness]).astype(float) / 255',
    '    hot = (round(float(t[:, 0].mean()), 3), round(float(t[:, 2].mean()), 3)) if len(t) else (0.0, 0.0)',
    '    rule("cold thickness", hot[0] >= 0.90 and hot[1] >= 0.60, hot)',
    '    return out, dict(rgb=[round(float(v), 1) for v in (red, green, blue)], cyan=round(float(cyan), 3), white=round(float(white), 3), dark=dark, core=core, same=same, hot=hot)',
    'src = pathlib.Path(sys.argv[1])',
    'found, seen = faults(cells(src / "death_meridian_arc_blast_color.png", 2), cells(src / "death_meridian_arc_blast_thickness.png", 1))',
    'assert not found, "the shipped Meridian atlas brought back: " + str(found)',
    'n = 512',
    'y, x = (np.indices((n, n)) - (n - 1) / 2) / (n / 2)',
    'r, spoke = np.hypot(x, y), np.abs((np.degrees(np.arctan2(-y, x)) + 30) % 60 - 30)',
    'flake = np.zeros((n, n, 4), np.uint8)',
    'flake[(r > 0.10) & (r < 0.80) & (r * np.radians(spoke) < 0.02)] = (237, 243, 247, 255)',
    'cold = flake.copy()',
    'cold[:, :, :3] = 40',
    'old, _ = faults([flake] * 16, [cold] * 16)',
    'assert set(old) == {"bleached", "snowflake", "hollow or lingering flash", "frozen skeleton", "cold thickness"}, "the white snowflake must fail every rule: " + str(old)',
    'print("PY_ARC_OK " + str(seen))',
  ].join('\n');
  const arcPy = path.join(tmpRoot, 'arc_check.py');
  fs.writeFileSync(arcPy, arcCheck + '\n', 'utf8');
  const arcRes = spawnSync(pyExe, ['-B', arcPy, path.join(path.dirname(LIVE_MANIFEST), 'death_meridian_arc_blast')], {
    encoding: 'utf8', windowsHide: true, timeout: 120000,
  });
  assert.ok(arcRes.status === 0 && arcRes.stdout.includes('PY_ARC_OK'),
    `Meridian lightning checks failed (exit ${arcRes.status}):\n${arcRes.stdout}\n${arcRes.stderr}`);
  pass('Meridian lightning is cyan, uneven, hot at the breach and re-strikes; a white snowflake fails all five rules');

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
