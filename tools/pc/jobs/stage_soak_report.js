// Issue 3055 (Artoo on PR 3079, Board run 4 Dec 9 2026, Artoo on PR 3506): soak.md from a kept-stage soak launch
// (load_clock_drive.gd quick:N with the stage on).
// node stage_soak_report.js <folder> <log name> <battles> [--packaged | --control] [--pair <other.jsonl>]
// Checks N timed battles in <name>.jsonl, N + 1 rows in <name>_soak.jsonl (before each battle and after the last
// return to the title), positive cold and repeat battle timing, and reports cold battle, repeat-speed, memory and
// optional paired-comparison verdicts on separate lines. Candidate runs fail when RAM, VRAM, texture or unexplained
// parked/scene node growth (net of pooled debris bodies) exceeds bounds from the post-battle-1 baseline. Control runs
// (--control) require valid positive cold timing and matched workload when paired, while staying exempt from
// candidate-only repeat speed and memory/node-growth thresholds.
'use strict';
const fs = require('fs');
const path = require('path');

const REPEAT_LIMIT_MS = 2000;
const RAM_GROWTH_MAX_MB = 250;
const RAM_PEAK_GROWTH_MAX_MB = 350;
const VRAM_GROWTH_MAX_MB = 250;
const VRAM_PEAK_GROWTH_MAX_MB = 350;
const TEX_GROWTH_MAX_MB = 250;
const DEBRIS_NODES_PER_BODY = 3; // fx_death.gd _spawn_debris_inner: RigidBody3D + CollisionShape3D + MeshInstance3D

const USAGE = 'usage: node stage_soak_report.js <folder> <log name> <battles> [--packaged | --control] [--pair <other.jsonl>]';

function parseArgs(argv) {
  const [dir, name, wantArg, ...rest] = argv;
  const want = /^\d+$/.test(String(wantArg || '')) ? parseInt(wantArg, 10) : NaN;
  if (!dir || !name || !(want > 0)) return null;
  let packaged = false;
  let control = false;
  let pairPath = null;
  for (let i = 0; i < rest.length; i++) {
    const arg = rest[i];
    if (arg === '--packaged') {
      if (packaged || control) return null;
      packaged = true;
    } else if (arg === '--control') {
      if (control || packaged) return null;
      control = true;
    } else if (arg === '--pair') {
      if (pairPath != null || i + 1 >= rest.length || !rest[i + 1]) return null;
      pairPath = rest[++i];
    } else {
      return null;
    }
  }
  return { dir, name, want, packaged, control, pairPath };
}

const parsed = parseArgs(process.argv.slice(2));
if (!parsed) {
  console.error(USAGE);
  process.exit(2);
}
const { dir, name, want, packaged, control, pairPath } = parsed;

function readJsonl(filePath) {
  if (!fs.existsSync(filePath)) return { rows: null, missing: true, error: null };
  try {
    const lines = fs.readFileSync(filePath, 'utf8').split(/\r?\n/).filter((l) => l.trim().length > 0);
    const items = lines.map((line, idx) => {
      const value = JSON.parse(line);
      if (!value || typeof value !== 'object' || Array.isArray(value)) {
        throw new Error(`line ${idx + 1} is not a JSON object`);
      }
      return value;
    });
    return { rows: items, missing: false, error: null };
  } catch (err) {
    return { rows: null, missing: false, error: err.message };
  }
}

const round1 = (x) => Math.round(x * 10) / 10;
const signedMb = (d) => `${d > 0 ? '+' : ''}${d.toFixed(1)} MB`;
const signedInt = (d) => `${d > 0 ? '+' : ''}${d}`;
const isPosNum = (v) => typeof v === 'number' && Number.isFinite(v) && v > 0;
const median = (vals) => {
  const s = vals.slice().sort((a, b) => a - b);
  const m = Math.floor(s.length / 2);
  return s.length % 2 ? s[m] : (s[m - 1] + s[m]) / 2;
};

function canonicalJson(v) {
  if (v === null || typeof v !== 'object') return JSON.stringify(v);
  if (Array.isArray(v)) return '[' + v.map(canonicalJson).join(',') + ']';
  const keys = Object.keys(v).sort();
  return '{' + keys.map((k) => `${JSON.stringify(k)}:${canonicalJson(v[k])}`).join(',') + '}';
}

function isValidWorkload(w) {
  return Boolean(
    w && typeof w === 'object' && !Array.isArray(w)
    && typeof w.map === 'string' && w.map.length > 0
    && Array.isArray(w.ships) && w.ships.length > 0
  );
}

function workloadSummary(b) {
  const w = b && b.workload;
  if (!isValidWorkload(w)) return 'missing workload';
  const parts = [];
  if (b.kind) parts.push(String(b.kind));
  if (w.seed != null) parts.push(`seed ${w.seed}`);
  if (w.map) parts.push(`map ${w.map}`);
  if (Array.isArray(w.ships)) parts.push(`${w.ships.length} ships`);
  if (w.terrain != null) parts.push(`terrain ${w.terrain}`);
  return parts.join(', ');
}

const battlesRes = readJsonl(path.join(dir, name + '.jsonl'));
const rowsRes = readJsonl(path.join(dir, name + '_soak.jsonl'));
const battles = battlesRes.rows;
const rows = rowsRes.rows;
const out = [
  control
    ? `# Control battle stage soak, ${want} Quick battles (issue 3055)`
    : `# Kept battle stage soak, ${want} Quick battles (issue 3055)`,
  '',
];
const runFails = [];
const coldFails = [];
const speedFails = [];
const memFails = [];
const pairFails = [];

if (battlesRes.missing) runFails.push(`no ${name}.jsonl: the launch timed no battle (see ${name}_console.txt)`);
else if (battlesRes.error) runFails.push(`malformed ${name}.jsonl: ${battlesRes.error}`);
else {
  if (battles.length !== want) runFails.push(`${battles.length} of ${want} battles timed`);
  if (battles.length === 0) {
    coldFails.push('battle 1 (cold): no battle row recorded');
  } else {
    if (!isPosNum(battles[0].total_ms)) {
      coldFails.push(`battle 1 (cold): click to first order ${battles[0].total_ms} ms, needs > 0 ms`);
    }
    const strictQuick = packaged || control;
    const refWorkload = isValidWorkload(battles[0].workload) ? canonicalJson(battles[0].workload) : null;
    for (const [i, b] of battles.entries()) {
      if (b.n != null && b.n !== i + 1) runFails.push(`battle row ${i + 1} has battle number ${b.n}`);
      if (strictQuick) {
        if (b.kind !== 'quick' || !isValidWorkload(b.workload) || b.workload.seed !== 1001 || canonicalJson(b.workload) !== refWorkload) {
          runFails.push(`battle ${i + 1}: expected the same Quick Battle workload at seed 1001`);
        }
      } else if (pairPath) {
        if (!b.kind || b.kind !== battles[0].kind || !isValidWorkload(b.workload) || canonicalJson(b.workload) !== refWorkload) {
          runFails.push(`battle ${i + 1}: inconsistent workload or mode across battles`);
        }
      }
      if (packaged && i >= 1 && i <= 4) {
        if (!isPosNum(b.total_ms) || b.total_ms >= REPEAT_LIMIT_MS) {
          speedFails.push(`battle ${i + 1}: click to first order ${b.total_ms} ms, needs > 0 ms and under ${REPEAT_LIMIT_MS} ms`);
        }
      } else if (i >= 1 && !isPosNum(b.total_ms)) {
        runFails.push(`battle ${i + 1}: click to first order ${b.total_ms} ms, needs > 0 ms`);
      }
    }
  }
}

if (rowsRes.missing) runFails.push(`no ${name}_soak.jsonl`);
else if (rowsRes.error) runFails.push(`malformed ${name}_soak.jsonl: ${rowsRes.error}`);
else {
  if (rows.length !== want + 1) runFails.push(`${rows.length} soak rows, want ${want + 1} (one before each battle and one after the last)`);
  rows.forEach((r, i) => { if (r.before_battle !== i + 1) runFails.push(`soak row ${i + 1} is before battle ${r.before_battle}`); });
  const last = rows[rows.length - 1];
  if (!control && last && last.stage_battles !== want) {
    runFails.push(`the last row shows ${last.stage_battles} battles on the kept stage, want ${want}`);
  }
}

if (packaged) {
  if (want < 5) speedFails.push('need four repeats after the cold battle');
  for (const [idx, r] of (rows || []).entries()) {
    if (!(r.ram_mb > 0) || r.ram_source !== 'windows_working_set') memFails.push(`row ${r.before_battle}: no Windows working set measurement`);
    if (!(r.vram_mb > 0) || !(r.tex_mb > 0)) memFails.push(`row ${r.before_battle}: no GPU memory measurement`);
    if (!Number.isFinite(r.orphans) || !Number.isFinite(r.stage_plates_shown)) {
      memFails.push(`row ${r.before_battle}: missing orphan or parked plate count`);
    } else if (r.orphans !== 0 || r.stage_plates_shown !== 0) {
      memFails.push(`row ${r.before_battle}: ${r.orphans} orphans, ${r.stage_plates_shown} parked plates still shown`);
    }
    if (!Number.isFinite(r.nodes) || r.nodes <= 0) memFails.push(`row ${r.before_battle}: missing scene node count`);
    if (!Number.isFinite(r.stage_nodes) || (idx >= 1 && r.stage_nodes <= 0)) {
      memFails.push(`row ${r.before_battle}: missing parked stage node count`);
    }
    if (!Number.isFinite(r.stage_debris_stock) || r.stage_debris_stock < 0) {
      memFails.push(`row ${r.before_battle}: missing pooled debris count`);
    }
    if (r.backdrop_nodes != null && (!Number.isFinite(r.backdrop_nodes) || r.backdrop_nodes < 0 || (Number.isFinite(r.nodes) && r.backdrop_nodes > r.nodes))) {
      memFails.push(`row ${r.before_battle}: invalid backdrop node count (${r.backdrop_nodes})`);
    }
  }
}

const checkMem = !control;
const memBits = [];
if (rows && rows.length >= 3) {
  const a = rows[1];
  const z = rows[rows.length - 1];
  const repeatRows = rows.slice(1);
  if (a.ram_mb > 0 && z.ram_mb > 0 && a.ram_source === z.ram_source) {
    const d = round1(z.ram_mb - a.ram_mb);
    const vals = repeatRows.filter((r) => r.ram_mb > 0 && r.ram_source === a.ram_source).map((r) => r.ram_mb);
    const peakD = round1(Math.max(...vals) - a.ram_mb);
    memBits.push(`RAM ${a.ram_mb} to ${z.ram_mb} MB (${signedMb(d)}, bound <= ${RAM_GROWTH_MAX_MB} MB; peak ${signedMb(peakD)}, bound <= ${RAM_PEAK_GROWTH_MAX_MB} MB)`);
    if (checkMem && d > RAM_GROWTH_MAX_MB) memFails.push(`RAM grew ${d} MB from after battle 1 (${a.ram_mb} MB) to last (${z.ram_mb} MB), bound <= ${RAM_GROWTH_MAX_MB} MB`);
    if (checkMem && peakD > RAM_PEAK_GROWTH_MAX_MB) memFails.push(`RAM peaked +${peakD} MB over after battle 1 (${a.ram_mb} MB), bound <= ${RAM_PEAK_GROWTH_MAX_MB} MB`);
  }
  if (a.vram_mb > 0 && z.vram_mb > 0) {
    const d = round1(z.vram_mb - a.vram_mb);
    const vals = repeatRows.filter((r) => r.vram_mb > 0).map((r) => r.vram_mb);
    const peakD = round1(Math.max(...vals) - a.vram_mb);
    memBits.push(`VRAM ${a.vram_mb} to ${z.vram_mb} MB (${signedMb(d)}, bound <= ${VRAM_GROWTH_MAX_MB} MB; peak ${signedMb(peakD)}, bound <= ${VRAM_PEAK_GROWTH_MAX_MB} MB)`);
    if (checkMem && d > VRAM_GROWTH_MAX_MB) memFails.push(`VRAM grew ${d} MB from after battle 1 (${a.vram_mb} MB) to last (${z.vram_mb} MB), bound <= ${VRAM_GROWTH_MAX_MB} MB`);
    if (checkMem && peakD > VRAM_PEAK_GROWTH_MAX_MB) memFails.push(`VRAM peaked +${peakD} MB over after battle 1 (${a.vram_mb} MB), bound <= ${VRAM_PEAK_GROWTH_MAX_MB} MB`);
  } else if (!packaged && !control) {
    memBits.push('VRAM not measured (headless)');
  }
  if (a.tex_mb > 0 && z.tex_mb > 0) {
    const d = round1(z.tex_mb - a.tex_mb);
    memBits.push(`textures ${a.tex_mb} to ${z.tex_mb} MB (${signedMb(d)}, bound <= ${TEX_GROWTH_MAX_MB} MB)`);
    if (checkMem && d > TEX_GROWTH_MAX_MB) memFails.push(`texture memory grew ${d} MB from after battle 1 (${a.tex_mb} MB) to last (${z.tex_mb} MB), bound <= ${TEX_GROWTH_MAX_MB} MB`);
  }

  const hasDebris = repeatRows.every((r) => Number.isFinite(r.stage_debris_stock));
  const debrisDeltaFor = (r) => (hasDebris ? Math.max(0, r.stage_debris_stock - a.stage_debris_stock) : 0);

  if (repeatRows.every((r) => Number.isFinite(r.stage_nodes))) {
    let worst = null;
    for (const r of repeatRows) {
      const stageDelta = r.stage_nodes - a.stage_nodes;
      const debrisDelta = debrisDeltaFor(r);
      const allowed = debrisDelta * DEBRIS_NODES_PER_BODY;
      const unexplained = stageDelta - allowed;
      if (!worst || unexplained > worst.unexplained || (unexplained === worst.unexplained && stageDelta > worst.stageDelta)) {
        worst = { r, stageDelta, debrisDelta, allowed, unexplained };
      }
    }
    const endDelta = z.stage_nodes - a.stage_nodes;
    const endDebris = debrisDeltaFor(z);
    memBits.push(
      `parked stage_nodes ${a.stage_nodes} to ${z.stage_nodes} (${signedInt(endDelta)}, debris ${signedInt(endDebris)}, unexplained peak ${signedInt(worst.unexplained)}, bound <= 0)`
    );
    if (checkMem && worst.unexplained > 0) {
      memFails.push(
        `parked stage_nodes grew from ${a.stage_nodes} (after battle 1) to ${worst.r.stage_nodes} at row ${worst.r.before_battle} (${signedInt(worst.stageDelta)}, pooled debris ${signedInt(worst.debrisDelta)} allows <= ${worst.allowed} nodes, unexplained ${signedInt(worst.unexplained)}, bound <= 0)`
      );
    }
  }

  if (repeatRows.every((r) => Number.isFinite(r.nodes))) {
    const backdropCount = repeatRows.filter((r) => Number.isFinite(r.backdrop_nodes)).length;
    if (packaged && backdropCount < repeatRows.length) {
      memFails.push(
        backdropCount === 0
          ? 'missing backdrop_nodes measurements on packaged repeat rows'
          : `inconsistent backdrop_nodes measurements across packaged repeat rows (${backdropCount}/${repeatRows.length})`
      );
    } else if (!packaged && backdropCount > 0 && backdropCount < repeatRows.length) {
      memFails.push(`inconsistent backdrop_nodes measurements across repeat rows (${backdropCount}/${repeatRows.length})`);
    } else {
      const useBackdrop = backdropCount === repeatRows.length;
      const sceneOf = (r) => (useBackdrop ? r.nodes - r.backdrop_nodes : r.nodes);
      const baseScene = sceneOf(a);
      let worst = null;
      for (const r of repeatRows) {
        const rowScene = sceneOf(r);
        const sceneDelta = rowScene - baseScene;
        const debrisDelta = debrisDeltaFor(r);
        const allowed = debrisDelta * DEBRIS_NODES_PER_BODY;
        const unexplained = sceneDelta - allowed;
        if (!worst || unexplained > worst.unexplained || (unexplained === worst.unexplained && sceneDelta > worst.sceneDelta)) {
          worst = { r, rowScene, sceneDelta, debrisDelta, allowed, unexplained };
        }
      }
      const endScene = sceneOf(z);
      const endDelta = endScene - baseScene;
      const endDebris = debrisDeltaFor(z);
      const label = useBackdrop ? 'scene nodes (ex-backdrop)' : 'scene nodes';
      memBits.push(
        `${label} ${baseScene} to ${endScene} (${signedInt(endDelta)}, debris ${signedInt(endDebris)}, unexplained peak ${signedInt(worst.unexplained)}, bound <= 0)`
      );
      if (checkMem && worst.unexplained > 0) {
        const detail = useBackdrop
          ? ` (nodes ${a.nodes} - backdrop ${a.backdrop_nodes} to nodes ${worst.r.nodes} - backdrop ${worst.r.backdrop_nodes})`
          : '';
        memFails.push(
          `${label} grew from ${baseScene} (after battle 1) to ${worst.rowScene} at row ${worst.r.before_battle}${detail} (${signedInt(worst.sceneDelta)}, pooled debris ${signedInt(worst.debrisDelta)} allows <= ${worst.allowed} nodes, unexplained ${signedInt(worst.unexplained)}, bound <= 0)`
        );
      }
    }
  }
}

let peer = null;
if (pairPath) {
  const pairRes = readJsonl(pairPath);
  if (pairRes.missing) pairFails.push(`paired log missing: ${pairPath}`);
  else if (pairRes.error) pairFails.push(`malformed paired log (${pairPath}): ${pairRes.error}`);
  else if (!pairRes.rows.length) pairFails.push(`paired log empty: ${pairPath}`);
  else {
    peer = pairRes.rows;
    if (!isPosNum(peer[0].total_ms)) {
      pairFails.push(`paired battle 1 (cold): click to first order ${peer[0].total_ms} ms, needs > 0 ms`);
    }
    const strictQuick = packaged || control;
    const peerRef = isValidWorkload(peer[0].workload) ? canonicalJson(peer[0].workload) : null;
    for (const [j, pb] of peer.entries()) {
      if (pb.n != null && pb.n !== j + 1) pairFails.push(`paired battle row ${j + 1} has battle number ${pb.n}`);
      if (j >= 1 && !isPosNum(pb.total_ms)) {
        pairFails.push(`paired battle ${j + 1}: click to first order ${pb.total_ms} ms, needs > 0 ms`);
      }
      if (strictQuick) {
        if (pb.kind !== 'quick' || !isValidWorkload(pb.workload) || pb.workload.seed !== 1001 || canonicalJson(pb.workload) !== peerRef) {
          pairFails.push(`paired battle ${j + 1}: expected the same Quick Battle workload at seed 1001`);
        }
      } else if (!pb.kind || pb.kind !== peer[0].kind || !isValidWorkload(pb.workload) || canonicalJson(pb.workload) !== peerRef) {
        pairFails.push(`paired battle ${j + 1}: inconsistent workload or mode across paired battles`);
      }
    }
    if (battles && battles.length > 0) {
      if (battles[0].kind !== peer[0].kind) {
        pairFails.push(`paired mode mismatch: this arm ran "${battles[0].kind}", paired arm ran "${peer[0].kind}"`);
      }
      if (!isValidWorkload(battles[0].workload) || !isValidWorkload(peer[0].workload)) {
        pairFails.push('paired workload missing on one or both arms');
      } else if (canonicalJson(battles[0].workload) !== canonicalJson(peer[0].workload)) {
        pairFails.push(`paired workload mismatch: this arm (${workloadSummary(battles[0])}) vs paired arm (${workloadSummary(peer[0])})`);
      }
    }
  }
}

const coldOk = Boolean(battles && battles.length > 0 && isPosNum(battles[0].total_ms) && !coldFails.length);
const coldStatus = coldOk ? 'PASS' : 'FAIL';
const coldDetail = coldOk
  ? `${(battles[0].total_ms / 1000).toFixed(3)} s (${workloadSummary(battles[0])})`
  : (coldFails[0] || 'missing cold battle timing');

const repeatSlice = (battles || []).slice(1, packaged ? 5 : undefined).map((b) => b.total_ms).filter(isPosNum);
const allRepeatSlice = (battles || []).slice(1).map((b) => b.total_ms).filter(isPosNum);
let speedStatus = 'PASS';
let speedDetail = '';
if (control) {
  speedStatus = 'EXEMPT';
  if (repeatSlice.length) {
    const minS = (Math.min(...repeatSlice) / 1000).toFixed(2);
    const maxS = (Math.max(...repeatSlice) / 1000).toFixed(2);
    const medS = (median(repeatSlice) / 1000).toFixed(2);
    speedDetail = `control arm; battles 2-${1 + repeatSlice.length}: ${minS}-${maxS} s, median ${medS} s`;
  } else {
    speedDetail = 'control arm; no repeat battles measured';
  }
} else if (!battles || battles.length < 2) {
  speedStatus = 'FAIL';
  speedDetail = 'no repeat battles timed';
} else if (speedFails.length) {
  speedStatus = 'FAIL';
  speedDetail = repeatSlice.length
    ? `battles 2-${1 + repeatSlice.length}: ${(Math.min(...repeatSlice) / 1000).toFixed(2)}-${(Math.max(...repeatSlice) / 1000).toFixed(2)} s, median ${(median(repeatSlice) / 1000).toFixed(2)} s (bound < ${(REPEAT_LIMIT_MS / 1000).toFixed(2)} s)`
    : 'missing repeat timings';
} else if (!repeatSlice.length) {
  speedStatus = 'FAIL';
  speedDetail = 'missing repeat timings';
} else {
  speedStatus = packaged ? 'PASS' : 'INFO';
  const minS = (Math.min(...repeatSlice) / 1000).toFixed(2);
  const maxS = (Math.max(...repeatSlice) / 1000).toFixed(2);
  const medS = (median(repeatSlice) / 1000).toFixed(2);
  const allInfo = allRepeatSlice.length > repeatSlice.length
    ? `; all ${allRepeatSlice.length} repeats ${(Math.min(...allRepeatSlice) / 1000).toFixed(2)}-${(Math.max(...allRepeatSlice) / 1000).toFixed(2)} s, median ${(median(allRepeatSlice) / 1000).toFixed(2)} s`
    : '';
  speedDetail = `battles 2-${1 + repeatSlice.length}: ${minS}-${maxS} s, median ${medS} s${packaged ? ` (bound < ${(REPEAT_LIMIT_MS / 1000).toFixed(2)} s)` : ''}${allInfo}`;
}

let memStatus = control ? 'EXEMPT' : 'PASS';
if (!control && (!rows || rows.length < 3 || memFails.length)) memStatus = 'FAIL';
const memDetail = control
  ? (memBits.length ? `control arm; ${memBits.join('; ')}` : 'control arm')
  : (memBits.length ? memBits.join('; ') : 'no repeat memory rows');

const fails = [...runFails, ...coldFails, ...speedFails, ...memFails, ...pairFails];
const passHeadline = control
  ? `**PASS: ${want} control battles finished, cold timing valid${pairPath ? ' and paired workload matched' : ''} (candidate-only speed and memory thresholds exempt)**`
  : `**PASS: ${want} battles finished on one kept stage${packaged ? ', cold timing, repeat speed, memory and parked nodes within bounds' : ''}**`;
out.push(
  fails.length
    ? (control ? '**FAIL: the control soak missed a required check**' : '**FAIL: the soak missed a required check**')
    : passHeadline,
  '',
  `- Cold battle 1: **${coldStatus}** (${coldDetail})`,
  `- Repeat speed: **${speedStatus}** (${speedDetail})`,
  `- Memory: **${memStatus}** (${memDetail})`
);
if (pairPath) {
  const pairOk = Boolean(!pairFails.length && coldOk && peer && peer.length > 0 && isPosNum(peer[0].total_ms));
  const pairStatus = pairOk ? 'PASS' : 'FAIL';
  let pairDetail = pairFails[0] || 'missing cold battle timing';
  if (pairOk) {
    const thisColdS = battles[0].total_ms / 1000;
    const peerColdS = peer[0].total_ms / 1000;
    const deltaS = thisColdS - peerColdS;
    const armLabel = control ? 'control' : 'candidate';
    const peerLabel = control ? 'candidate' : 'control';
    pairDetail = `${armLabel} cold ${thisColdS.toFixed(3)} s vs ${peerLabel} cold ${peerColdS.toFixed(3)} s (delta ${deltaS > 0 ? '+' : ''}${deltaS.toFixed(3)} s); workload matched (${workloadSummary(battles[0])})`;
  }
  out.push(`- Paired comparison: **${pairStatus}** (${pairDetail})`);
}
out.push('');
for (const f of fails) out.push('- ' + f);
if (rows && rows.length) {
  const cols = ['nodes', 'orphans', 'objects', 'resources', 'stager_keys', 'stage_plates_shown', 'ram_mb', 'ram_source', 'vram_mb', 'tex_mb', 'buf_mb',
    'backdrop_nodes', 'stage_nodes', 'stage_battles', 'stage_models', 'stage_shield_poses', 'stage_debris_stock',
    'stage_damage_templates', 'stage_power_templates', 'hull_geometry', 'hull_room_partitions',
    'world_bake_textures', 'world_bake_images', 'world_bake_unsaved', 'terrain_keep'];
  out.push('', 'Measurements, taken on the title before each battle (row 1 is before any battle):', '');
  out.push('| Before battle | ' + cols.join(' | ') + ' |', '|' + ' --- |'.repeat(cols.length + 1));
  for (const r of rows) out.push(`| ${r.before_battle} | ` + cols.map((c) => (r[c] == null ? '-' : r[c])).join(' | ') + ' |');
  if (rows.length >= 3) {
    const a = rows[1];
    const z = rows[rows.length - 1];
    out.push('', 'From the row after battle 1 to the last row:', '');
    for (const c of ['nodes', 'stage_nodes', 'stage_debris_stock', 'orphans', 'objects', 'resources', 'stager_keys', 'ram_mb', 'vram_mb', 'tex_mb', 'buf_mb']) {
      if (a[c] == null || z[c] == null) continue;
      if (c.endsWith('_mb') && !(a[c] > 0 && z[c] > 0)) continue;
      if (c === 'ram_mb' && a.ram_source !== z.ram_source) continue;
      const d = round1(z[c] - a[c]);
      out.push(`- ${c}: ${a[c]} to ${z[c]} (${d > 0 ? 'rose ' + d : d < 0 ? 'fell ' + -d : 'flat'})`);
    }
  }
  if (rows.length >= 5) {
    out.push('', 'Range across the last four samples (MB):');
    for (const c of ['ram_mb', 'vram_mb', 'tex_mb', 'buf_mb']) {
      const values = rows.slice(-4).map((r) => r[c]);
      if (values.every((v) => Number.isFinite(v) && v > 0)) out.push(`- ${c}: ${Math.min(...values)} to ${Math.max(...values)}`);
    }
  }
}
if (battles && battles.length) {
  out.push('', 'Click to first order per battle (s): ' + battles.map((b) => (Number.isFinite(b.total_ms) ? (b.total_ms / 1000).toFixed(3) : '-')).join(', '));
  out.push('Click to cover drop per battle (s): ' + battles.map((b) => (Number.isFinite(b.cover_drop_ms) ? (b.cover_drop_ms / 1000).toFixed(3) : '-')).join(', '));
}
const shots = fs.readdirSync(dir).filter((f) => f.startsWith(name + '_b') && f.endsWith('.png'));
if (shots.length) out.push('', 'Pictures for the battle 1 vs later comparison: ' + shots.sort().join(', '));
fs.writeFileSync(path.join(dir, name + '.md'), out.join('\n') + '\n');
console.log(out.join('\n'));
process.exit(fails.length ? 1 : 0);
