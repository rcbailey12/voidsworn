'use strict';
// Issue 3562 Stage 1 (Pick A): verification suite for RTX 5080 Blender 4.5 per-faction death
// flipbook builders, anti-stub quality gates, contact strip/crop packer, and staged PC GPU job.
// Auto-discovered by contrib/opus/tools/run_all_checks.js (and included in FAST_AUTO).
// Runs in isolated TEMP with PC_GPU_MODE=none and ZERO GPU captures.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const ROOT = process.env.VS_ROOT || path.resolve(__dirname, '../../..');
const { findPython } = require('./find_python');
const jobBatLint = require('./job_bat_lint');
const soloStepsLint = require(path.join(ROOT, 'tools/pc/solo_steps_lint.js'));

const BAT_PATH = path.join(ROOT, 'tools/pc/jobs/NEON3562_DEATH_FLIPBOOKS.bat');
const VFX_DIR = path.join(ROOT, 'tools/blender/vfx/death_pick_a');
const SELFTEST_PY = path.join(VFX_DIR, 'selftest_3562.py');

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

// 2. Validate NEON3562_DEATH_FLIPBOOKS.bat via job_bat_lint and solo_steps_lint + contract checks.
assert.ok(fs.existsSync(BAT_PATH), `Missing staged GPU job bat: ${BAT_PATH}`);
const batRaw = fs.readFileSync(BAT_PATH, 'utf8');
assert.ok(!batRaw.startsWith('\uFEFF'), 'NEON3562_DEATH_FLIPBOOKS.bat must be BOM-free');
assert.ok(!batRaw.includes('\u2014') && !batRaw.includes('\u2013'), 'NEON3562_DEATH_FLIPBOOKS.bat must have zero em/en dashes');
assert.match(batRaw, /^@echo off\r\nrem PC_GPU_QUEUE=staged 1 4\r\n/i,
  'NEON3562_DEATH_FLIPBOOKS.bat must start with @echo off and rem PC_GPU_QUEUE=staged 1 4 in CRLF');
assert.ok(batRaw.includes('death_pick_a/bake_all.py'), 'bat must invoke death_pick_a/bake_all.py');
assert.ok(batRaw.includes('death_pick_a/pack_and_sheets.py'), 'bat must invoke death_pick_a/pack_and_sheets.py');
assert.ok(batRaw.includes('board\\death_vfx_3562_stage1'), 'bat must deliver sign-off strips to board\\death_vfx_3562_stage1');
assert.ok(batRaw.includes('BOARD_DEST%\\runs\\%OJ_LEAF%'), 'bat must deliver into immutable run-specific folder');
assert.ok(!batRaw.includes('copy_board_latest.txt'), 'bat must not overlay subset runs into a shared latest folder');
assert.ok(!/godot[\\/]+fx[\\/]+atlases/i.test(batRaw.replace(/^\s*rem\b.*$/gim, '')),
  'Stage 1 bat must not write to live godot/fx/atlases/');

const batLint = jobBatLint.lintFiles([BAT_PATH], { preQueue: true, followCalls: false, runSoloSteps: true });
assert.deepEqual(batLint.problems, [], 'job_bat_lint failed: ' + batLint.problems.join('; '));
const soloProblems = soloStepsLint.lintFiles([BAT_PATH], { allSolo: true });
assert.deepEqual(soloProblems, [], 'solo_steps_lint failed: ' + soloProblems.join('; '));
pass('NEON3562_DEATH_FLIPBOOKS.bat passed job_bat_lint, solo_steps_lint, CRLF, BOM, and staged queue checks');

// 3. Pure-Python compile + specs/quality_gate/pack_and_sheets unit tests in isolated TEMP.
const pyExe = findPythonWithPilAndNumpy();
assert.ok(pyExe, 'Python 3 with PIL and numpy is required for death_pick_a_3562_tests');

const tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'death3562-js-'));
try {
  const pyCheck = [
    'import json, math, pathlib, py_compile, sys, tempfile',
    'import numpy as np',
    'from PIL import Image',
    `vfx_dir = pathlib.Path(${JSON.stringify(VFX_DIR)})`,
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
    `base = pathlib.Path(${JSON.stringify(tmpRoot)})`,
    'src = base / "bake"; dst = base / "pack"',
    'yy, xx = np.indices((tile, tile))',
    'cx = cy = (tile - 1) * 0.5',
    'rr = np.hypot(xx - cx, yy - cy) / (tile * 0.5)',
    'recs = {}',
    'for asset_key in ("death_sunward_core", "death_chorus_ichor"):',
    '    ad = src / asset_key; ad.mkdir(parents=True, exist_ok=True)',
    '    for i in range(16):',
    '        rad = 0.28 + 0.44 * math.sin((i + 1) / 16.0 * math.pi)',
    '        al = np.clip(1.0 - (rr / max(rad, 0.05)) ** 2.2, 0.0, 1.0)',
    '        arr = np.zeros((tile, tile, 4), dtype=np.uint8)',
    '        arr[:, :, 0] = np.uint8(np.clip(235 * al, 0, 255))',
    '        arr[:, :, 1] = np.uint8(np.clip(165 * al, 0, 255))',
    '        arr[:, :, 2] = np.uint8(np.clip(75 * al, 0, 255))',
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
    'man = pack_and_sheets.pack_all(src, dst, assets_arg="death_sunward_core,death_chorus_ichor", allow_cpu_selftest=True)',
    'assert man["scope"] == "partial"',
    'assert man["gate_scope"] == "peak_anti_stub_pass"',
    'assert man["station_policy"]["included_in_fleet_clips"] is False',
    'assert "PARTIAL SUBSET (2/7 ASSETS)" in man["overview_sheet"]["heading"]',
    'assert man["overview_sheet"]["height"] <= 720',
    'assert set(man["assets"]["death_chorus_ichor"]["files"].keys()) == {"color", "flow", "thickness", "normal", "roughness"}',
    'for k, info in man["assets"].items():',
    '    assert info["contact_strip"]["height"] <= 720',
    '    assert info["native_crops"]["sheet"]["height"] <= 720',
    '    assert len(info["native_crops"]["crops"]) == 3',
    'for asset_key in specs.ASSET_ORDER:',
    '    if asset_key in recs: continue',
    '    ad = src / asset_key; ad.mkdir(parents=True, exist_ok=True)',
    '    for i in range(16):',
    '        rad = 0.28 + 0.44 * math.sin((i + 1) / 16.0 * math.pi)',
    '        al = np.clip(1.0 - (rr / max(rad, 0.05)) ** 2.2, 0.0, 1.0)',
    '        arr = np.zeros((tile, tile, 4), dtype=np.uint8)',
    '        arr[:, :, 0] = np.uint8(np.clip(235 * al, 0, 255))',
    '        arr[:, :, 1] = np.uint8(np.clip(165 * al, 0, 255))',
    '        arr[:, :, 2] = np.uint8(np.clip(75 * al, 0, 255))',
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
    'full_man = pack_and_sheets.pack_all(src, base / "pack_full", assets_arg="", allow_cpu_selftest=True)',
    'assert full_man["scope"] == "full" and len(full_man["assets"]) == 7',
    'assert "ALL 6 FACTION DEATH PEAK FRAMES (7/7 ASSETS)" in full_man["overview_sheet"]["heading"]',
    'print("PY_UNIT_OK")',
  ].join('\n');

  const pyRes = spawnSync(pyExe, ['-B', '-c', pyCheck], {
    cwd: ROOT,
    encoding: 'utf8',
    windowsHide: true,
    env: { ...process.env, PC_GPU_MODE: 'none', PYTHONDONTWRITEBYTECODE: '1', TEMP: tmpRoot, TMP: tmpRoot },
    timeout: 60000,
  });
  if (pyRes.status !== 0 || !(pyRes.stdout || '').includes('PY_UNIT_OK')) {
    console.error(pyRes.stdout || '');
    console.error(pyRes.stderr || '');
    throw new Error(`Python unit checks failed (exit ${pyRes.status})`);
  }
  pass('Python compile + specs + anti-stub quality_gate + packer/contact-strip unit checks');

  // 4. Live Blender 4.5 CPU selftest when Blender is present on this host (Windows PC).
  const blenderExe = findBlender();
  if (blenderExe) {
    const blRes = spawnSync(blenderExe, ['-b', '--python-exit-code', '1', '-P', SELFTEST_PY], {
      cwd: ROOT,
      encoding: 'utf8',
      windowsHide: true,
      env: { ...process.env, PC_GPU_MODE: 'none', PYTHONDONTWRITEBYTECODE: '1', TEMP: tmpRoot, TMP: tmpRoot },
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
