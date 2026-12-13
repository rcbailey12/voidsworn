'use strict';
// Issue 3055 run 4-9: self-test for stage_soak_report.js and OPUS3055_EXE.bat report wiring
// (separate cold/repeat-speed/memory/paired verdict lines, RAM/VRAM/texture bounds, unexplained parked and scene node
// growth net of pooled debris from the post-battle-1 baseline, positive cold timing and matched workload across paired
// candidate/control pins, control exemption from candidate-only thresholds, and fail-closed REPORT_RC in OPUS3055_EXE.bat).
const assert = require('assert');
const cp = require('child_process');
const fs = require('fs');
const os = require('os');
const path = require('path');

const REPORT = path.join(__dirname, 'stage_soak_report.js');
const EXE_BAT = path.join(__dirname, 'OPUS3055_EXE.bat');
const WORKLOAD = { seed: 1001, map: 'storm', ships: ['a', 'b'], terrain: 33 };

function runCase(label, battles, rows, extraArgs = ['--packaged']) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'soak_report_test_'));
  try {
    fs.writeFileSync(path.join(dir, 'exe.jsonl'), battles.map((b) => JSON.stringify(b)).join('\n') + '\n');
    fs.writeFileSync(path.join(dir, 'exe_soak.jsonl'), rows.map((r) => JSON.stringify(r)).join('\n') + '\n');
    const res = cp.spawnSync(process.execPath, [REPORT, dir, 'exe', String(battles.length), ...extraArgs], { encoding: 'utf8' });
    const md = fs.readFileSync(path.join(dir, 'exe.md'), 'utf8');
    return { status: res.status, md, stdout: res.stdout, stderr: res.stderr };
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

function runPairedCase(label, primary, peerBattles, extraArgs, wantOverride) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'soak_paired_test_'));
  try {
    const primaryDir = path.join(root, 'primary');
    const peerDir = path.join(root, 'peer');
    fs.mkdirSync(primaryDir, { recursive: true });
    fs.mkdirSync(peerDir, { recursive: true });
    fs.writeFileSync(path.join(primaryDir, 'exe.jsonl'), primary.battles.map((b) => JSON.stringify(b)).join('\n') + '\n');
    fs.writeFileSync(path.join(primaryDir, 'exe_soak.jsonl'), primary.rows.map((r) => JSON.stringify(r)).join('\n') + '\n');
    const peerPath = path.join(peerDir, 'exe.jsonl');
    fs.writeFileSync(peerPath, peerBattles.map((b) => JSON.stringify(b)).join('\n') + '\n');
    const want = wantOverride != null ? wantOverride : primary.battles.length;
    const res = cp.spawnSync(process.execPath, [REPORT, primaryDir, 'exe', String(want), ...extraArgs, '--pair', peerPath], {
      encoding: 'utf8',
    });
    const md = fs.readFileSync(path.join(primaryDir, 'exe.md'), 'utf8');
    return { status: res.status, md, stdout: res.stdout, stderr: res.stderr };
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
}

function makeBattles(n, repeatMs = 1600, opts = {}) {
  const coldMs = opts.coldMs !== undefined ? opts.coldMs : 28000;
  const kind = opts.kind !== undefined ? opts.kind : 'quick';
  const workload = opts.workload !== undefined ? opts.workload : WORKLOAD;
  const out = [];
  for (let i = 0; i < n; i++) {
    out.push({
      n: i + 1,
      kind,
      repeat: i > 0,
      total_ms: i === 0 ? coldMs : repeatMs + i * 10,
      cover_drop_ms: i === 0 ? 25000 : 950,
      workload,
    });
  }
  return out;
}

function makeRows(n, vramSeries, ramSeries, texSeries, mutate) {
  const out = [];
  for (let i = 0; i <= n; i++) {
    const row = {
      before_battle: i + 1,
      nodes: i === 0 ? 300 : 700,
      orphans: 0,
      objects: 4000,
      resources: 500,
      stager_keys: 40,
      stage_plates_shown: 0,
      ram_mb: ramSeries[i],
      ram_source: 'windows_working_set',
      vram_mb: vramSeries[i],
      tex_mb: texSeries[i],
      buf_mb: 400,
      backdrop_nodes: 200,
      stage_nodes: i === 0 ? 0 : 126,
      stage_battles: i,
      stage_models: i === 0 ? 0 : 5,
      stage_shield_poses: i === 0 ? 0 : 7,
      stage_debris_stock: 0,
      stage_damage_templates: 20,
      stage_power_templates: 18,
      hull_geometry: 5,
      hull_room_partitions: 5,
      world_bake_textures: 5,
      terrain_keep: 6,
    };
    if (mutate) mutate(row, i);
    out.push(row);
  }
  return out;
}

const FLAT_VRAM_12 = [1400, 2750, 2780, 2740, 2790, 2770, 2810, 2760, 2790, 2755, 2800, 2785, 2770];
const FLAT_RAM_12 = [3200, 4930, 4920, 4910, 4925, 4905, 4915, 4900, 4910, 4905, 4895, 4900, 4898];
const FLAT_TEX_12 = [900, 2000, 2020, 1995, 2030, 2010, 2040, 2005, 2025, 2010, 2035, 2020, 2015];

// 1. Clean pass: fast repeats, flat RAM/VRAM/textures and flat parked nodes
{
  const r = runCase('pass', makeBattles(12, 1550), makeRows(12, FLAT_VRAM_12, FLAT_RAM_12, FLAT_TEX_12));
  assert.strictEqual(r.status, 0, 'clean soak must exit 0');
  assert(r.md.includes('- Cold battle 1: **PASS**'), 'missing Cold battle 1 PASS line');
  assert(r.md.includes('- Repeat speed: **PASS**'), 'missing Repeat speed PASS line');
  assert(r.md.includes('- Memory: **PASS**'), 'missing Memory PASS line');
  assert(!r.md.includes('\u2014'), 'must not contain em dashes');
}

// 2. R8-like regression: fast repeats PASS, VRAM +713 MB FAILS memory
{
  const vram = [1386, 2747, 2900, 3050, 3180, 3290, 3360, 3410, 3440, 3455, 3480, 3503, 3460];
  const ram = [3200, 4934, 4930, 4920, 4915, 4910, 4905, 4900, 4902, 4899, 4901, 4900, 4898];
  const tex = [900, 1950, 2100, 2220, 2320, 2400, 2460, 2500, 2520, 2529, 2550, 2576, 2540];
  const r = runCase('vram-grow', makeBattles(12, 1550), makeRows(12, vram, ram, tex));
  assert.strictEqual(r.status, 1, 'VRAM growth +713 MB must exit 1');
  assert(r.md.includes('- Repeat speed: **PASS**'), 'repeat speed line should still report PASS');
  assert(r.md.includes('- Memory: **FAIL**'), 'memory line must report FAIL');
  assert(r.md.includes('VRAM grew 713 MB'), 'must explain VRAM growth failure');
}

// 3. Speed fail with flat memory: speed FAIL, memory PASS
{
  const vram = [1400, 2750, 2760, 2755, 2765, 2750, 2760];
  const ram = [3200, 4900, 4905, 4900, 4910, 4902, 4900];
  const tex = [900, 2000, 2010, 2005, 2015, 2000, 2010];
  const r = runCase('speed-fail', makeBattles(6, 2300), makeRows(6, vram, ram, tex));
  assert.strictEqual(r.status, 1, 'slow repeats must exit 1');
  assert(r.md.includes('- Repeat speed: **FAIL**'), 'repeat speed line must report FAIL');
  assert(r.md.includes('- Memory: **PASS**'), 'memory line should still report PASS');
}

// 4. Peak VRAM spike (+450 MB mid-soak then settles to +100 MB): must fail peak bound
{
  const vram = [1400, 2700, 2900, 3150, 3050, 2850, 2800];
  const ram = [3200, 4900, 4900, 4900, 4900, 4900, 4900];
  const tex = [900, 2000, 2050, 2100, 2080, 2050, 2040];
  const r = runCase('peak-vram', makeBattles(6, 1500), makeRows(6, vram, ram, tex));
  assert.strictEqual(r.status, 1, 'peak VRAM spike +450 MB must exit 1');
  assert(r.md.includes('- Memory: **FAIL**'), 'memory line must report FAIL on peak spike');
  assert(r.md.includes('VRAM peaked +450 MB'), 'must cite peak VRAM delta');
}

// 5. Missing GPU measurement in --packaged mode still fails memory
{
  const vram = [0, 0, 0, 0, 0, 0, 0];
  const ram = [3200, 4900, 4900, 4900, 4900, 4900, 4900];
  const tex = [0, 0, 0, 0, 0, 0, 0];
  const r = runCase('missing-gpu', makeBattles(6, 1500), makeRows(6, vram, ram, tex));
  assert.strictEqual(r.status, 1, 'missing GPU metrics in --packaged mode must exit 1');
  assert(r.md.includes('- Memory: **FAIL**'), 'memory line must report FAIL');
}

// 6. Artoo PR 3506 synthetic catch 1: nodes 700 -> 744, parked stage_nodes 126 -> 170, pooled debris unchanged -> FAIL
{
  const rows = makeRows(12, FLAT_VRAM_12, FLAT_RAM_12, FLAT_TEX_12, (row, i) => {
    if (i >= 1) {
      const leak = (i - 1) * 4; // 0 at row 2 (after battle 1) up to +44 at row 13
      row.nodes = 700 + leak;
      row.stage_nodes = 126 + leak;
      row.stage_debris_stock = 0;
    }
  });
  const r = runCase('parked-node-growth', makeBattles(12, 1550), rows);
  assert.strictEqual(r.status, 1, 'unexplained parked stage_nodes growth (126 -> 170) must exit 1');
  assert(r.md.includes('- Repeat speed: **PASS**'), 'repeat speed line should still report PASS');
  assert(r.md.includes('- Memory: **FAIL**'), 'memory line must report FAIL on parked node growth');
  assert(r.md.includes('parked stage_nodes grew from 126 (after battle 1) to 170'), `missing parked stage_nodes failure detail:\n${r.md}`);
  assert(r.md.includes('unexplained +44'), `missing unexplained +44 detail:\n${r.md}`);
}

// 7. Non-stage scene node leak (stage_nodes flat, backdrop flat, total nodes 700 -> 720, debris unchanged) -> FAIL
{
  const rows = makeRows(12, FLAT_VRAM_12, FLAT_RAM_12, FLAT_TEX_12, (row, i) => {
    if (i >= 1) {
      row.nodes = 700 + (i === 12 ? 20 : 0);
      row.stage_nodes = 126;
      row.backdrop_nodes = 200;
      row.stage_debris_stock = 0;
    }
  });
  const r = runCase('scene-node-leak', makeBattles(12, 1550), rows);
  assert.strictEqual(r.status, 1, 'unexplained non-backdrop scene node growth must exit 1');
  assert(r.md.includes('- Memory: **FAIL**'), 'memory line must report FAIL on non-backdrop scene node leak');
  assert(r.md.includes('scene nodes (ex-backdrop) grew from 500 (after battle 1) to 520'), `missing scene node leak detail:\n${r.md}`);
}

// 8. Real-world EXE3055R9 rotating random title backdrop & legitimate pooled debris growth vs leak beyond debris
{
  // 8a. Rotating backdrop_nodes varies 534..950 while non-backdrop nodes stay 264 and stage_nodes stay 230 -> PASS
  const backdrops = [450, 534, 950, 612, 880, 540, 910, 720, 646, 805, 590, 930, 646];
  const rowsBackdrop = makeRows(12, FLAT_VRAM_12, FLAT_RAM_12, FLAT_TEX_12, (row, i) => {
    row.backdrop_nodes = backdrops[i];
    if (i >= 1) {
      row.stage_nodes = 230;
      row.stage_debris_stock = 3;
      row.nodes = backdrops[i] + 264;
    } else {
      row.nodes = backdrops[i] + 34;
    }
  });
  const rBackdrop = runCase('rotating-backdrop', makeBattles(12, 1550), rowsBackdrop);
  assert.strictEqual(rBackdrop.status, 0, `rotating random title_backdrop with flat non-backdrop/stage nodes must pass:\n${rBackdrop.md}`);

  // 8b. Legitimate pooled debris growth (+4 debris bodies = +12 nodes) -> PASS
  const rowsDebrisOk = makeRows(12, FLAT_VRAM_12, FLAT_RAM_12, FLAT_TEX_12, (row, i) => {
    row.backdrop_nodes = 534;
    if (i >= 1) {
      const addedDebris = i >= 4 ? 4 : 0;
      row.stage_debris_stock = 3 + addedDebris;
      row.stage_nodes = 230 + addedDebris * 3;
      row.nodes = 534 + 264 + addedDebris * 3;
    } else {
      row.nodes = 534 + 34;
    }
  });
  const rDebrisOk = runCase('debris-growth-ok', makeBattles(12, 1550), rowsDebrisOk);
  assert.strictEqual(rDebrisOk.status, 0, `pooled debris growth explained by stage_debris_stock * 3 must pass:\n${rDebrisOk.md}`);

  // 8c. Debris grows +2 bodies (+6 allowed nodes), but stage_nodes grows +16 (+10 unexplained) -> FAIL
  const rowsDebrisLeak = makeRows(12, FLAT_VRAM_12, FLAT_RAM_12, FLAT_TEX_12, (row, i) => {
    row.backdrop_nodes = 534;
    if (i >= 1) {
      const addedDebris = i >= 5 ? 2 : 0;
      const extraLeak = i >= 5 ? 10 : 0;
      row.stage_debris_stock = 3 + addedDebris;
      row.stage_nodes = 230 + addedDebris * 3 + extraLeak;
      row.nodes = 534 + 264 + addedDebris * 3 + extraLeak;
    } else {
      row.nodes = 534 + 34;
    }
  });
  const rDebrisLeak = runCase('debris-plus-leak', makeBattles(12, 1550), rowsDebrisLeak);
  assert.strictEqual(rDebrisLeak.status, 1, 'node growth exceeding pooled debris allowance must fail');
  assert(rDebrisLeak.md.includes('unexplained +10'), `must report unexplained +10 beyond debris:\n${rDebrisLeak.md}`);
}

// 9. Artoo PR 3506 catch 2a: total_ms: 0 on battle 1 fails on candidate and on paired control
{
  const candZero = makeBattles(12, 1550, { coldMs: 0 });
  const candGood = makeBattles(12, 1550, { coldMs: 28000 });
  const candRows = makeRows(12, FLAT_VRAM_12, FLAT_RAM_12, FLAT_TEX_12);
  const ctrlRows = makeRows(2, [1400, 2750, 2800], [3200, 4900, 4950], [900, 2000, 2050]);

  const rCandZero = runCase('cand-cold-zero', candZero, candRows);
  assert.strictEqual(rCandZero.status, 1, 'candidate battle 1 total_ms: 0 must exit 1');
  assert(rCandZero.md.includes('- Cold battle 1: **FAIL**'), 'candidate cold line must report FAIL');
  assert(rCandZero.md.includes('battle 1 (cold): click to first order 0 ms, needs > 0 ms'), `missing cold zero detail:\n${rCandZero.md}`);

  const ctrlZero = makeBattles(2, 2600, { coldMs: 0 });
  const rCtrlZero = runPairedCase('ctrl-cold-zero', { battles: ctrlZero, rows: ctrlRows }, candGood, ['--control']);
  assert.strictEqual(rCtrlZero.status, 1, 'paired control battle 1 total_ms: 0 must exit 1');
  assert(rCtrlZero.md.includes('- Cold battle 1: **FAIL**'), 'control cold line must report FAIL');
  assert(rCtrlZero.md.includes('battle 1 (cold): click to first order 0 ms, needs > 0 ms'), `missing control cold zero detail:\n${rCtrlZero.md}`);

  const rCandPairedCtrlZero = runPairedCase('cand-paired-ctrl-zero', { battles: candGood, rows: candRows }, ctrlZero, ['--packaged']);
  assert.strictEqual(rCandPairedCtrlZero.status, 1, 'candidate paired with zero-cold control must exit 1');
  assert(rCandPairedCtrlZero.md.includes('- Paired comparison: **FAIL**'), 'paired comparison must report FAIL');
  assert(rCandPairedCtrlZero.md.includes('paired battle 1 (cold): click to first order 0 ms'), `missing paired cold zero detail:\n${rCandPairedCtrlZero.md}`);

  const ctrlGood = makeBattles(2, 2600, { coldMs: 31000 });
  const rCtrlPairedCandZero = runPairedCase('ctrl-paired-cand-zero', { battles: ctrlGood, rows: ctrlRows }, candZero, ['--control']);
  assert.strictEqual(rCtrlPairedCandZero.status, 1, 'control paired with zero-cold candidate must exit 1');
  assert(rCtrlPairedCandZero.md.includes('- Paired comparison: **FAIL**'), 'paired comparison must report FAIL');
}

// 10. Artoo PR 3506 catch 2b: mismatched workload/mode or truncated battle count between paired arms fails
{
  const candGood = makeBattles(12, 1550, { coldMs: 28000 });
  const candRows = makeRows(12, FLAT_VRAM_12, FLAT_RAM_12, FLAT_TEX_12);
  const ctrlRows = makeRows(2, [1400, 2750, 2800], [3200, 4900, 4950], [900, 2000, 2050]);

  const ctrlDiffMap = makeBattles(2, 2600, { coldMs: 30000, workload: { ...WORKLOAD, map: 'planet' } });
  const rDiffMap = runPairedCase('ctrl-diff-map', { battles: ctrlDiffMap, rows: ctrlRows }, candGood, ['--control']);
  assert.strictEqual(rDiffMap.status, 1, 'control with different map must exit 1');
  assert(rDiffMap.md.includes('- Paired comparison: **FAIL**'), 'paired comparison must report FAIL');
  assert(rDiffMap.md.includes('paired workload mismatch'), `missing workload mismatch message:\n${rDiffMap.md}`);

  const ctrlDiffShips = makeBattles(2, 2600, { coldMs: 30000, workload: { ...WORKLOAD, ships: ['a', 'b', 'c'] } });
  const rDiffShips = runPairedCase('ctrl-diff-ships', { battles: ctrlDiffShips, rows: ctrlRows }, candGood, ['--control']);
  assert.strictEqual(rDiffShips.status, 1, 'control with different ship roster must exit 1');
  assert(rDiffShips.md.includes('paired workload mismatch'), `missing ship workload mismatch message:\n${rDiffShips.md}`);

  const ctrlDiffKind = makeBattles(2, 2600, { coldMs: 30000, kind: 'campaign' });
  const rDiffKind = runPairedCase('ctrl-diff-kind', { battles: ctrlDiffKind, rows: ctrlRows }, candGood, ['--control']);
  assert.strictEqual(rDiffKind.status, 1, 'control with different mode (campaign vs quick) must exit 1');
  assert(rDiffKind.md.includes('paired mode mismatch'), `missing mode mismatch message:\n${rDiffKind.md}`);

  const rCandDiffCtrl = runPairedCase('cand-diff-ctrl', { battles: candGood, rows: candRows }, ctrlDiffMap, ['--packaged']);
  assert.strictEqual(rCandDiffCtrl.status, 1, 'candidate paired with mismatched control workload must exit 1');
  assert(rCandDiffCtrl.md.includes('paired workload mismatch'), `missing candidate paired mismatch message:\n${rCandDiffCtrl.md}`);

  const ctrlShort = makeBattles(1, 2600, { coldMs: 30000 });
  const rCtrlShort = runPairedCase('ctrl-short-count', { battles: ctrlShort, rows: ctrlRows }, candGood, ['--control'], 2);
  assert.strictEqual(rCtrlShort.status, 1, 'control with 1 of 2 battles timed must exit 1');
  assert(rCtrlShort.md.includes('1 of 2 battles timed'), `missing battle count failure:\n${rCtrlShort.md}`);
}

// 11. Artoo PR 3506 catch 2c: slower control with positive cold timing and matching workload STILL passes
// (exempt from candidate-only repeat speed, Windows RAM source, VRAM/RAM growth, orphans/plates, and parked node growth)
{
  const candGood = makeBattles(12, 1550, { coldMs: 28000 });
  const candRows = makeRows(12, FLAT_VRAM_12, FLAT_RAM_12, FLAT_TEX_12);
  // Same workload values with different key order to prove canonical comparison.
  const reorderedWorkload = { terrain: 33, ships: ['a', 'b'], map: 'storm', seed: 1001 };
  const slowCtrlBattles = makeBattles(2, 3400, { coldMs: 31500, workload: reorderedWorkload });
  const slowCtrlRows = makeRows(2, [1400, 2700, 3300], [0, 0, 0], [900, 1950, 2500], (row, i) => {
    delete row.ram_source; // mimics origin/main release export without windows_working_set
    row.orphans = 2;
    row.stage_plates_shown = 1;
    row.stage_battles = 0; // even a non-stage control arm stays valid
    if (i === 2) {
      row.nodes = 744;
      row.stage_nodes = 170;
    }
  });

  const rCtrlPass = runPairedCase('slow-ctrl-pass', { battles: slowCtrlBattles, rows: slowCtrlRows }, candGood, ['--control']);
  assert.strictEqual(rCtrlPass.status, 0, `slower control with positive cold timing and matching workload must pass:\n${rCtrlPass.md}`);
  assert(rCtrlPass.md.includes('- Cold battle 1: **PASS**'), 'control cold line must report PASS');
  assert(rCtrlPass.md.includes('- Repeat speed: **EXEMPT**'), 'control repeat speed must report EXEMPT');
  assert(rCtrlPass.md.includes('- Memory: **EXEMPT**'), 'control memory must report EXEMPT');
  assert(rCtrlPass.md.includes('- Paired comparison: **PASS**'), 'control paired comparison must report PASS');
  assert(!rCtrlPass.md.includes('\u2014'), 'control report must not contain em dashes');

  const rCandPairedPass = runPairedCase('cand-paired-pass', { battles: candGood, rows: candRows }, slowCtrlBattles, ['--packaged']);
  assert.strictEqual(rCandPairedPass.status, 0, `candidate paired with slower valid control must pass:\n${rCandPairedPass.md}`);
  assert(rCandPairedPass.md.includes('- Paired comparison: **PASS**'), 'candidate paired comparison must report PASS');

  // 1-battle control (cold only, OPUS3055_CONTROL_BATTLES=1) paired with 12-battle candidate also passes.
  const oneBattleCtrl = makeBattles(1, 3400, { coldMs: 30200, workload: reorderedWorkload });
  const oneBattleRows = makeRows(1, [1400, 2700], [0, 0], [900, 1950], (row) => { delete row.ram_source; });
  const rOnePass = runPairedCase('one-battle-ctrl-pass', { battles: oneBattleCtrl, rows: oneBattleRows }, candGood, ['--control']);
  assert.strictEqual(rOnePass.status, 0, `1-battle control with positive cold timing must pass:\n${rOnePass.md}`);
}

// 12. OPUS3055_EXE.bat control report wiring: fail closed into REPORT_RC (no JW_OPTIONAL=1, prefers NEW_REPO reporter)
{
  const batText = fs.readFileSync(EXE_BAT, 'utf8').replace(/\r\n/g, '\n');
  const reportMatch = batText.match(/^rem Prefer the candidate stage_soak_report\.js[\s\S]*?^exit \/b %REPORT_RC%$/m);
  assert(reportMatch, 'OPUS3055_EXE.bat missing :side report block');
  const reportBlock = reportMatch[0];
  assert(!/JW_OPTIONAL/i.test(reportBlock), 'OPUS3055_EXE.bat control report must not use JW_OPTIONAL');
  assert(reportBlock.includes('if defined NEW_REPO if exist "%NEW_REPO%\\tools\\pc\\jobs\\stage_soak_report.js" set "REP_JS=%NEW_REPO%\\tools\\pc\\jobs\\stage_soak_report.js"'),
    'OPUS3055_EXE.bat must prefer NEW_REPO stage_soak_report.js so a main control checkout runs the updated reporter');
  assert(reportBlock.includes('--control --pair "%OJ_OUT%\\exe\\exe.jsonl"'),
    'OPUS3055_EXE.bat control report must pass --control --pair "%OJ_OUT%\\exe\\exe.jsonl"');
  const ctrlSection = reportBlock.slice(reportBlock.indexOf(':side_control_report'));
  assert(ctrlSection.includes('set "REPORT_RC=%ERRORLEVEL%"'),
    'OPUS3055_EXE.bat :side_control_report must fold exit code into REPORT_RC');

  if (process.platform === 'win32') {
    const work = fs.mkdtempSync(path.join(os.tmpdir(), 'exe3055_report_bat_'));
    try {
      const newRepo = path.join(work, 'repo_new');
      const oldRepo = path.join(work, 'repo_old_main');
      const ojOut = path.join(work, 'out');
      const candDir = path.join(ojOut, 'exe');
      const ctrlDir = path.join(ojOut, 'control');
      for (const d of [
        path.join(newRepo, 'tools', 'pc', 'jobs'),
        path.join(oldRepo, 'tools', 'pc', 'jobs'),
        candDir,
        ctrlDir,
      ]) {
        fs.mkdirSync(d, { recursive: true });
      }
      // Put the real updated reporter in NEW_REPO and a decoy always-0 old reporter in OJ_REPO (main).
      fs.copyFileSync(REPORT, path.join(newRepo, 'tools', 'pc', 'jobs', 'stage_soak_report.js'));
      fs.writeFileSync(path.join(oldRepo, 'tools', 'pc', 'jobs', 'stage_soak_report.js'), 'process.exit(0);\n');

      // Minimal fake job_wrap.bat that executes `run <sec> <exe> <args...>` directly and returns its exit code.
      const fakeJw = path.join(work, 'fake_jw.bat');
      fs.writeFileSync(fakeJw, [
        '@echo off',
        'if /i "%~1"=="fail" exit /b 1',
        'if /i not "%~1"=="run" exit /b 0',
        'shift',
        'shift',
        'set "CMD_EXE=%~1"',
        'shift',
        '"%CMD_EXE%" %1 %2 %3 %4 %5 %6 %7 %8 %9',
        'exit /b %ERRORLEVEL%',
      ].join('\r\n') + '\r\n');

      const writeLogs = (dir, battles, rows) => {
        fs.writeFileSync(path.join(dir, 'exe.jsonl'), battles.map((b) => JSON.stringify(b)).join('\n') + '\n');
        fs.writeFileSync(path.join(dir, 'exe_soak.jsonl'), rows.map((r) => JSON.stringify(r)).join('\n') + '\n');
      };

      const harness = path.join(work, 'report_harness.bat');
      fs.writeFileSync(harness, [
        '@echo off',
        'setlocal EnableExtensions DisableDelayedExpansion',
        `set "OJ_REPO=${oldRepo}"`,
        `set "NEW_REPO=${newRepo}"`,
        `set "OJ_OUT=${ojOut}"`,
        `set "O=${ctrlDir}"`,
        'set "SIDE_NAME=old"',
        'set "SIDE_GATE=0"',
        'set "SIDE_N=2"',
        `set "JW=${fakeJw}"`,
        `set "JW_NODE=${process.execPath}"`,
        'if not defined TEST_EXE_RC set "TEST_EXE_RC=0"',
        'set "EXE_RC=%TEST_EXE_RC%"',
        'call :run_report',
        'exit /b %ERRORLEVEL%',
        '',
        ':run_report',
        reportBlock,
        '',
      ].join('\r\n'));

      const runHarness = (exeRc = '0') => cp.spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', harness], {
        encoding: 'utf8',
        env: { ...process.env, PC_RUNNER_TEST: '1', PC_GPU_MODE: 'none', TEST_EXE_RC: exeRc },
      });

      const candGood = makeBattles(12, 1550, { coldMs: 28000 });
      const candRows = makeRows(12, FLAT_VRAM_12, FLAT_RAM_12, FLAT_TEX_12);
      const ctrlRows = makeRows(2, [1400, 2700, 3300], [0, 0, 0], [900, 1950, 2500], (row, i) => {
        delete row.ram_source;
        if (i === 2) { row.nodes = 744; row.stage_nodes = 170; }
      });
      writeLogs(candDir, candGood, candRows);

      // 12a. Valid slow control passes with exit 0.
      writeLogs(ctrlDir, makeBattles(2, 3400, { coldMs: 31500 }), ctrlRows);
      const rBatPass = runHarness('0');
      assert.strictEqual(rBatPass.status, 0, `valid paired control bat block must exit 0 (${rBatPass.status}): ${rBatPass.stdout}\n${rBatPass.stderr}`);

      // 12b. Control battle 1 total_ms: 0 MUST fail closed (proves NEW_REPO reporter ran and REPORT_RC failed closed).
      writeLogs(ctrlDir, makeBattles(2, 3400, { coldMs: 0 }), ctrlRows);
      const rBatZero = runHarness('0');
      assert.strictEqual(rBatZero.status, 1, `zero-cold control bat block must exit 1 (${rBatZero.status}): ${rBatZero.stdout}\n${rBatZero.stderr}`);

      // 12c. Control mismatched workload MUST fail closed.
      writeLogs(ctrlDir, makeBattles(2, 3400, { coldMs: 31500, workload: { ...WORKLOAD, map: 'planet' } }), ctrlRows);
      const rBatMismatch = runHarness('0');
      assert.strictEqual(rBatMismatch.status, 1, `workload-mismatched control bat block must exit 1 (${rBatMismatch.status}): ${rBatMismatch.stdout}\n${rBatMismatch.stderr}`);

      // 12d. Valid control report with nonzero EXE_RC still fails closed.
      writeLogs(ctrlDir, makeBattles(2, 3400, { coldMs: 31500 }), ctrlRows);
      const rBatExeFail = runHarness('1');
      assert.strictEqual(rBatExeFail.status, 1, `nonzero EXE_RC must still fail closed (${rBatExeFail.status})`);
    } finally {
      fs.rmSync(work, { recursive: true, force: true });
    }
  }
}

// 13. Codex catch: packaged rows omitting backdrop_nodes entirely MUST fail closed (preventing a shrinking
// backdrop from hiding leaked non-backdrop scene nodes), while non-packaged legacy logs keep fallback.
{
  const missingBackdropRows = makeRows(12, FLAT_VRAM_12, FLAT_RAM_12, FLAT_TEX_12, (row, i) => {
    if (i >= 1) {
      // Simulate shrinking backdrop hiding +44 leaked non-backdrop nodes when backdrop_nodes is omitted.
      row.nodes = 700;
    }
    delete row.backdrop_nodes;
  });
  const rPackagedMissing = runCase('packaged-missing-backdrop', makeBattles(12, 1550), missingBackdropRows, ['--packaged']);
  assert.strictEqual(
    rPackagedMissing.status,
    1,
    `packaged rows missing backdrop_nodes must exit 1, got ${rPackagedMissing.status}:\n${rPackagedMissing.md}\n${rPackagedMissing.stdout}`
  );
  assert.match(rPackagedMissing.md, /missing backdrop_nodes measurements on packaged repeat rows/);

  const rLegacyMissing = runCase('legacy-missing-backdrop', makeBattles(12, 1550), missingBackdropRows, []);
  assert.strictEqual(
    rLegacyMissing.status,
    0,
    `non-packaged legacy rows without backdrop_nodes should keep fallback, got ${rLegacyMissing.status}:\n${rLegacyMissing.md}\n${rLegacyMissing.stdout}`
  );
}

console.log('PASS: stage_soak_report_selftest (13 cases)');
