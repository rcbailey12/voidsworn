'use strict';
// Issue 3080: summary.md for OPUS3080_PROXY.bat. Usage: node proxy_3080_report.js <out folder> <head sha> <control sha> [--hulls A,B]
// Also: node proxy_3080_report.js --compare <a canon.json> <b canon.json>   (prints the differing categories per hull)
// Reads, under <out>:
//   head/probe.txt                       destruct_proxy_probe.gd: times and "geometry MATCH" per hull, stand-in off and on
//   head/canon_off.json, head/canon_on.json, control/canon.json   destruct_canon_dump.gd on the same hulls and marks
//   head/frames_on.json, head/frames_off.json, control/frames.json   destruct_proxy_frames.gd in a game window
//   head/frames_lanes.json (optional)   the same with VS_DESTRUCT_LANES=1, for the lanes decision
//   <side>/look/moments/...              look_bench rows of look_moments_3080.json (copied into <out>)
//   <side>_ships_identity.txt            the measured installed fleet (opus_job_head)
// Verdicts (kept strictly separate):
//   ARTIFACTS: COMPLETE | INCOMPLETE     all required hulls present with non-empty canon maps, probe/geometry match
//                                        (stand-in on vs off identical; vs main only inside_lip may differ), all wound
//                                        phases shown and real death cuts completed on every required frame run, look
//                                        rows complete, step return codes 0, same fleet. Exit 1 if INCOMPLETE.
//   FRAME_GATE_12_5MS: PASS | FAIL       head/frames_on.json meets RULEBOOK section 0 main-thread gate
//                                        (main_frames_over_12_5ms == 0 and worst_main_ms <= 12.5) per hull and overall.
//                                        Exit 2 if ARTIFACTS COMPLETE but FRAME_GATE_12_5MS FAIL; exit 0 only when both pass.
const fs = require('fs');
const path = require('path');

const DEFAULT_HULLS = ['I15_11', 'V16_37'];
const REQUIRED_PHASES = ['cold', 'warm', 'warm2'];
const FRAME_GATE_MS = 12.5;

const read = (p) => { try { return fs.readFileSync(p, 'utf8'); } catch { return null; } };
const readJson = (p) => { const t = read(p); if (t === null) return null; try { return JSON.parse(t); } catch { return undefined; } };
const isObj = (v) => v !== null && typeof v === 'object' && !Array.isArray(v);
const isFiniteNum = (v) => typeof v === 'number' && Number.isFinite(v);

function isRealSplitRow(dc) {
  if (!isObj(dc)) return false;
  const route = String(dc.split_route || 'none');
  return dc.done === true && dc.real_cut === true && !dc.fallback_stage && (route === 'cut' || route === 'labels') && Number(dc.wreck_pieces || 0) >= 2;
}

function isLabelRouteRow(dc) {
  return isRealSplitRow(dc) && String(dc.split_route || '') === 'labels';
}

function isProxyCutRow(dc) {
  if (!isRealSplitRow(dc)) return false;
  if (String(dc.split_route || '') !== 'cut') return false;
  const used = dc.proxy_cut_used === true || dc.proxy_used_for_cut === true;
  return used && isFiniteNum(dc.proxy_surfaces_cut) && dc.proxy_surfaces_cut > 0;
}

function isNonEmptyCanonMap(m) {
  if (!isObj(m)) return false;
  const cats = Object.keys(m);
  if (cats.length === 0) return false;
  let totalTris = 0;
  let totalCells = 0;
  for (const c of cats) {
    const entry = m[c];
    if (!isObj(entry) || !isObj(entry.cells) || !isFiniteNum(entry.tris)) return false;
    totalTris += entry.tris;
    totalCells += Object.keys(entry.cells).length;
  }
  return totalTris > 0 && totalCells > 0;
}

function diffCanon(a, b) {
  // {category: [cells differing, triangles in a, triangles in b]}
  const out = {};
  const cats = new Set([...Object.keys(a || {}), ...Object.keys(b || {})]);
  for (const c of cats) {
    const ca = (a && a[c]) || { cells: {}, tris: 0 };
    const cb = (b && b[c]) || { cells: {}, tris: 0 };
    const cells = new Set([...Object.keys(ca.cells || {}), ...Object.keys(cb.cells || {})]);
    let n = 0;
    for (const x of cells) if (((ca.cells || {})[x] || '') !== ((cb.cells || {})[x] || '')) n += 1;
    if (n > 0) out[c] = [n, ca.tris, cb.tris];
  }
  return out;
}

function diffHulls(A, B, required = []) {
  // per hull: {wound: diff, death: diff}, plus hulls missing on either side
  const res = {};
  const hulls = new Set([...required, ...Object.keys(A || {}), ...Object.keys(B || {})]);
  for (const h of hulls) {
    if (!isObj(A) || !isObj(A[h]) || !isObj(B) || !isObj(B[h])) { res[h] = null; continue; }
    res[h] = { wound: diffCanon(A[h].wound, B[h].wound), death: diffCanon(A[h].death, B[h].death) };
  }
  return res;
}

const fmtDiff = (d) => Object.keys(d).length === 0 ? 'identical' :
  Object.entries(d).map(([c, v]) => `${c}: ${v[0]} cells differ (${v[1]} vs ${v[2]} triangles)`).join('; ');

if (process.argv[2] === '--compare') {
  const A = readJson(process.argv[3]);
  const B = readJson(process.argv[4]);
  if (!isObj(A) || !isObj(B)) { console.error('could not read both canon files'); process.exit(2); }
  const d = diffHulls(A, B);
  const hullNames = Object.keys(d);
  if (hullNames.length === 0) { console.log('no hulls in canon files'); process.exit(1); }
  let same = true;
  for (const [h, v] of Object.entries(d)) {
    if (v === null) { console.log(`${h}: missing on one side`); same = false; continue; }
    if (!isNonEmptyCanonMap(A[h].wound) || !isNonEmptyCanonMap(B[h].wound) || !isNonEmptyCanonMap(A[h].death) || !isNonEmptyCanonMap(B[h].death)) {
      console.log(`${h}: empty wound or death canon map`);
      same = false;
      continue;
    }
    console.log(`${h} wound: ${fmtDiff(v.wound)}`);
    console.log(`${h} death: ${fmtDiff(v.death)}`);
    if (Object.keys(v.wound).length || Object.keys(v.death).length) same = false;
  }
  process.exit(same ? 0 : 1);
}

const rawArgs = process.argv.slice(2);
let explicitHulls = null;
const posArgs = [];
for (let i = 0; i < rawArgs.length; i += 1) {
  if (rawArgs[i] === '--hulls' && i + 1 < rawArgs.length) {
    explicitHulls = rawArgs[i + 1].split(',').map((s) => s.trim()).filter(Boolean);
    i += 1;
  } else {
    posArgs.push(rawArgs[i]);
  }
}
const [out, head, control] = posArgs;
if (!out) { console.error('usage: proxy_3080_report.js <out> <head> <control> [--hulls A,B]'); process.exit(3); }

let spec = null;
try { spec = JSON.parse(read(path.join(out, 'look_moments_3080.json')) || ''); } catch { spec = null; }
const specHulls = Array.isArray(spec && spec.rows)
  ? [...new Set(spec.rows.map((r) => r && r.expect_code).filter((c) => typeof c === 'string' && c.length > 0))]
  : [];
const requiredHulls = (explicitHulls && explicitHulls.length > 0)
  ? explicitHulls
  : (specHulls.length > 0 ? specHulls.sort() : DEFAULT_HULLS.slice());

const problems = [];
const gateProblems = [];
const lines = [
  `# 3080 destruct stand-in: head ${(head || '').slice(0, 8)} vs control ${(control || '').slice(0, 8)}`,
  '',
  `Required pilot hulls: ${requiredHulls.join(', ')}`,
  '',
];

// 1. the probe: worker times and the in-process geometry match, stand-in off and on
const probeText = read(path.join(out, 'head', 'probe.txt'));
lines.push('## Probe on the installed hulls (head, stand-in off then on, worker thread)', '');
if (probeText === null) problems.push('head/probe.txt is missing');
else {
  if (!/PROXY PASS/.test(probeText)) problems.push('the probe did not finish (no PROXY PASS)');
  if (/geometry DIFFERS/.test(probeText)) problems.push('the probe found the stand-in drawing different geometry');
  const want = (probeText.match(/geometry MATCH/g) || []).length;
  const expectMatch = requiredHulls.length * 2;
  if (want < expectMatch) problems.push(`the probe printed ${want} geometry MATCH lines, expected at least ${expectMatch} (wound and death on ${requiredHulls.join(', ')})`);
  for (const h of requiredHulls) {
    if (!probeText.includes(h)) problems.push(`head/probe.txt does not include required hull ${h}`);
  }
  const keep = probeText.split(/\r?\n/).filter((l) => /^PROXY /.test(l)).map((l) => l.replace(/ split=.*/, '').replace(/ moved=.*/, ''));
  lines.push('```', ...keep, '```', '');
}

// 2. geometry: stand-in on vs off on the head, and head vs the unchanged main control
const off = readJson(path.join(out, 'head', 'canon_off.json'));
const on = readJson(path.join(out, 'head', 'canon_on.json'));
const ctl = readJson(path.join(out, 'control', 'canon.json'));
lines.push('## Geometry, triangle by triangle (bench/destruct_canon.gd)', '');
if (!isObj(off) || !isObj(on) || !isObj(ctl)) {
  problems.push(`a canon file is missing or unreadable: head/canon_off ${isObj(off) ? 'ok' : 'missing'}, head/canon_on ${isObj(on) ? 'ok' : 'missing'}, control/canon ${isObj(ctl) ? 'ok' : 'missing'}`);
} else {
  const canonSides = [['head/canon_off.json', off], ['head/canon_on.json', on], ['control/canon.json', ctl]];
  for (const [sideName, data] of canonSides) {
    if (Object.keys(data).length === 0) {
      problems.push(`${sideName} is empty (no hull canon entries)`);
      continue;
    }
    for (const h of requiredHulls) {
      if (!isObj(data[h])) {
        problems.push(`${sideName}: missing required hull ${h}`);
        continue;
      }
      if (!isNonEmptyCanonMap(data[h].wound)) problems.push(`${sideName} ${h}: wound canon map is empty or missing geometry`);
      if (!isNonEmptyCanonMap(data[h].death)) problems.push(`${sideName} ${h}: death canon map is empty or missing geometry`);
    }
  }
  lines.push('| hull | stand-in on vs off (head) | head (stand-in off) vs main | head (stand-in on) vs main |', '|---|---|---|---|');
  const a = diffHulls(off, on, requiredHulls);
  const b = diffHulls(ctl, off, requiredHulls);
  const c = diffHulls(ctl, on, requiredHulls);
  const allHulls = [...new Set([...requiredHulls, ...Object.keys(a), ...Object.keys(b), ...Object.keys(c)])];
  for (const h of allHulls) {
    if (a[h] === null || b[h] === null || c[h] === null) {
      problems.push(`${h}: missing from a canon file`);
      lines.push(`| ${h} | MISSING | MISSING | MISSING |`);
      continue;
    }
    const cell = (v) => `wound ${fmtDiff(v.wound)}; death ${fmtDiff(v.death)}`;
    lines.push(`| ${h} | ${cell(a[h])} | ${cell(b[h])} | ${cell(c[h])} |`);
    if (Object.keys(a[h].wound).length || Object.keys(a[h].death).length) problems.push(`${h}: the stand-in changes the drawn geometry`);
    for (const v of [b[h], c[h]]) {
      const other = Object.keys(v.wound).filter((k) => k !== 'inside_lip');
      if (other.length || Object.keys(v.death).length) problems.push(`${h}: differs from main outside the cut lips (${other.concat(Object.keys(v.death)).join(', ')})`);
    }
    const t = (j) => isObj(j) && isObj(j[h]) ? `${Math.round(Number(j[h].wound_ms || 0))} ms wound, ${Math.round(Number(j[h].death_ms || 0))} ms death` : '-';
    lines.push(`|  | times: on ${t(on)}, off ${t(off)} | main ${t(ctl)} | |`);
  }
  lines.push('', 'Against main, only `inside_lip` may differ: where several triangles share a cut edge, its lip now comes from the',
    'later surface, then the higher triangle (issue 3080), not from whichever the pass visited last.', '');
}

// 3. two dense hulls hit in the same battle, in a game window
lines.push('## Two dense hulls hit together, game window (destruct_proxy_frames.gd)', '');
lines.push('Time to the wound on screen, then frame pacing from the hit frame on (main-thread span covers first _physics_process or pre-trigger/first _process through last _process; RULEBOOK section 0 frame gate = 12.5 ms).', '');
lines.push('| run | phase | time to wound on screen (per hull) | worst frame | worst main | hit frame (sync calls) | frames > 12.5 ms (main) | frames > 33 ms | mean frame |', '|---|---|---|---|---|---|---|---|---|');
const frameRuns = [['head, stand-in on', 'head/frames_on.json', false], ['head, stand-in off', 'head/frames_off.json', false],
  ['main', 'control/frames.json', false], ['head, stand-in on, wound pass on free lanes (VS_DESTRUCT_LANES=1, information)', 'head/frames_lanes.json', true]];
const loadedFrames = [];
let framesOn = null;
for (const [run, file, optional] of frameRuns) {
  const f = readJson(path.join(out, file));
  if (!f && optional) { lines.push(`| ${run} | not run | | | | | | | |`); continue; }
  if (!isObj(f)) {
    problems.push(`${file} is missing or unreadable`);
    lines.push(`| ${run} | INCOMPLETE | | | | | | | |`);
    continue;
  }
  if (file === 'head/frames_on.json') framesOn = f;
  const addRunProblem = (msg) => { if (!optional) problems.push(msg); };
  if (f.display === 'headless') addRunProblem(`${file} ran headless, not in a game window`);
  loadedFrames.push([run, file, f]);

  const phases = Array.isArray(f.phases) ? f.phases : [];
  const phaseByName = new Map();
  for (const p of phases) {
    if (isObj(p) && typeof p.phase === 'string') phaseByName.set(p.phase, p);
    const vis = Object.entries(p.visible_ms || {}).map(([h, ms]) => `${h} ${ms < 0 ? 'NOT SHOWN' : Math.round(ms) + ' ms'}`).join(', ');
    if (!p.shown) addRunProblem(`${file} ${p.phase}: a wound never reached the screen`);
    if (!isFiniteNum(p.hit_frame_ms) || p.hit_frame_ms < 0) addRunProblem(`${file} ${p.phase}: no hit frame timing`);
    if (!isFiniteNum(p.worst_main_ms) || !isFiniteNum(p.main_frames_over_12_5ms)) addRunProblem(`${file} ${p.phase}: missing main-thread frame gate fields`);
    for (const h of requiredHulls) {
      if (!isObj(p.visible_ms) || !isFiniteNum(p.visible_ms[h]) || p.visible_ms[h] < 0) {
        addRunProblem(`${file} ${p.phase}: required hull ${h} wound not shown`);
      }
    }
    const hit = isFiniteNum(p.hit_frame_ms) ? `${p.hit_frame_ms.toFixed(1)} ms (${Number(p.hit_call_ms || 0).toFixed(1)} ms)` : '-';
    const wmain = isFiniteNum(p.worst_main_ms) ? `${p.worst_main_ms.toFixed(1)} ms` : '-';
    const o12 = isFiniteNum(p.frames_over_12_5ms) ? `${p.frames_over_12_5ms} (${p.main_frames_over_12_5ms ?? '-'})` : '-';
    lines.push(`| ${run} | ${p.phase} | ${vis} | ${Number(p.worst_ms || 0).toFixed(1)} ms | ${wmain} | ${hit} | ${o12} | ${p.frames_over_33ms ?? '-'} | ${Number(p.mean_ms || 0).toFixed(1)} ms |`);
  }
  for (const reqPhase of REQUIRED_PHASES) {
    if (!phaseByName.has(reqPhase)) addRunProblem(`${file}: missing required phase ${reqPhase}`);
  }

  const deathCuts = Array.isArray(f.death_cuts) ? f.death_cuts : [];
  const deathByHull = new Map();
  for (const dc of deathCuts) {
    if (isObj(dc) && typeof dc.code === 'string') deathByHull.set(dc.code, dc);
    const isReal = isRealSplitRow(dc);
    const isLabel = isLabelRouteRow(dc);
    const isProxy = isProxyCutRow(dc);
    if (!isReal) {
      addRunProblem(`${file} death ${dc.code}: real death cut did not complete (done=${dc.done}, real_cut=${dc.real_cut}, route=${dc.split_route || 'none'}, fallback=${dc.fallback_stage || 'none'}, pieces=${dc.wreck_pieces ?? 0})`);
    }
    if (!isFiniteNum(dc.cut_ms) || dc.cut_ms < 0) addRunProblem(`${file} death ${dc.code}: missing cut_ms`);
    if (!isFiniteNum(dc.worst_main_ms) || !isFiniteNum(dc.main_frames_over_12_5ms)) addRunProblem(`${file} death ${dc.code}: missing main-thread frame gate fields`);
    const hit = isFiniteNum(dc.hit_frame_ms) ? `${dc.hit_frame_ms.toFixed(1)} ms (${Number(dc.cut_call_ms || 0).toFixed(1)} ms)` : '-';
    const wmain = isFiniteNum(dc.worst_main_ms) ? `${dc.worst_main_ms.toFixed(1)} ms` : '-';
    const o12 = isFiniteNum(dc.frames_over_12_5ms) ? `${dc.frames_over_12_5ms} (${dc.main_frames_over_12_5ms ?? '-'})` : '-';
    let routeTag = ' FALLBACK';
    if (isProxy) routeTag = ` [proxy cut: ${dc.proxy_surfaces_cut} surfs, ${dc.wreck_pieces} pcs]`;
    else if (isLabel) routeTag = ` [label-route: ${dc.wreck_pieces} pcs, proxy bypassed]`;
    else if (isReal) routeTag = ` [cut: ${dc.wreck_pieces} pcs]`;
    const cm = !isFiniteNum(dc.cut_ms) || dc.cut_ms < 0 ? 'NOT SHOWN' : `${Math.round(dc.cut_ms)} ms${routeTag}`;
    const phaseLabel = isLabel ? `death ${dc.code} (label-route)` : `death ${dc.code}`;
    lines.push(`| ${run} | ${phaseLabel} | ${dc.code} ${cm} | ${Number(dc.worst_ms || 0).toFixed(1)} ms | ${wmain} | ${hit} | ${o12} | ${dc.frames_over_33ms ?? '-'} | ${Number(dc.mean_ms || 0).toFixed(1)} ms |`);
  }
  if (deathCuts.length === 0) addRunProblem(`${file}: death_cuts is empty (expected real death cuts for ${requiredHulls.join(', ')})`);
  for (const h of requiredHulls) {
    if (!deathByHull.has(h)) addRunProblem(`${file}: missing death_cuts row for required hull ${h}`);
    if (!isObj(f.per_hull) || !isObj(f.per_hull[h])) {
      addRunProblem(`${file}: missing per_hull summary for required hull ${h}`);
    } else if (!isFiniteNum(f.per_hull[h].worst_main_ms) || !isFiniteNum(f.per_hull[h].main_frames_over_12_5ms)) {
      addRunProblem(`${file}: per_hull[${h}] missing worst_main_ms or main_frames_over_12_5ms`);
    }
  }

  const bmain = isObj(f.baseline) && isFiniteNum(f.baseline.worst_main_ms) ? `${f.baseline.worst_main_ms.toFixed(1)} ms` : '-';
  const bo12 = isObj(f.baseline) && isFiniteNum(f.baseline.frames_over_12_5ms) ? `${f.baseline.frames_over_12_5ms} (${f.baseline.main_frames_over_12_5ms ?? '-'})` : '-';
  lines.push(`| ${run} | baseline | | ${isObj(f.baseline) ? Number(f.baseline.worst_ms || 0).toFixed(1) : '-'} ms | ${bmain} | | ${bo12} | | ${isObj(f.baseline) ? Number(f.baseline.mean_ms || 0).toFixed(1) : '-'} ms |`);
}
lines.push('');

// Evaluate the #3080 12.5 ms main-thread frame gate strictly on head/frames_on.json (separate from artifact completeness)
if (!isObj(framesOn)) {
  gateProblems.push('head/frames_on.json is missing or unreadable');
} else {
  if (framesOn.display === 'headless') gateProblems.push('head/frames_on.json ran headless');
  const phasesOn = Array.isArray(framesOn.phases) ? framesOn.phases : [];
  const phasesByName = new Map(phasesOn.filter((p) => isObj(p) && typeof p.phase === 'string').map((p) => [p.phase, p]));
  for (const reqPhase of REQUIRED_PHASES) {
    const p = phasesByName.get(reqPhase);
    if (!p || !p.shown) {
      gateProblems.push(`phase ${reqPhase}: missing or not shown in head/frames_on.json`);
      continue;
    }
    if (!isFiniteNum(p.worst_main_ms) || !isFiniteNum(p.main_frames_over_12_5ms)) {
      gateProblems.push(`phase ${reqPhase}: missing main-thread frame metrics`);
    } else if (p.main_frames_over_12_5ms > 0 || p.worst_main_ms > FRAME_GATE_MS) {
      gateProblems.push(`phase ${reqPhase}: worst_main_ms=${p.worst_main_ms.toFixed(1)} ms, main_frames_over_12_5ms=${p.main_frames_over_12_5ms} (gate <= ${FRAME_GATE_MS} ms, 0 frames over)`);
    }
  }
  const deathsOn = Array.isArray(framesOn.death_cuts) ? framesOn.death_cuts : [];
  const deathsByHull = new Map(deathsOn.filter((d) => isObj(d) && typeof d.code === 'string').map((d) => [d.code, d]));
  let proxyCutCount = 0;
  for (const h of requiredHulls) {
    const dc = deathsByHull.get(h);
    const isReal = isRealSplitRow(dc);
    const isLabel = isLabelRouteRow(dc);
    const isProxy = isProxyCutRow(dc);
    if (!isReal) {
      gateProblems.push(`death ${h}: missing or fallback (no real cut) in head/frames_on.json`);
      continue;
    }
    if (isProxy) {
      proxyCutCount += 1;
    } else if (!isLabel) {
      const msg = `head/frames_on.json death ${h}: split_route=${dc.split_route} did not execute proxy cut (proxy_cut_used=${dc.proxy_cut_used}, proxy_surfaces_cut=${dc.proxy_surfaces_cut ?? 0})`;
      problems.push(msg);
      gateProblems.push(msg);
    }
    if (!isFiniteNum(dc.worst_main_ms) || !isFiniteNum(dc.main_frames_over_12_5ms)) {
      gateProblems.push(`death ${h}: missing main-thread frame metrics`);
    } else if (dc.main_frames_over_12_5ms > 0 || dc.worst_main_ms > FRAME_GATE_MS) {
      gateProblems.push(`death ${h}${isLabel ? ' (label-route)' : ''}: worst_main_ms=${dc.worst_main_ms.toFixed(1)} ms, main_frames_over_12_5ms=${dc.main_frames_over_12_5ms} (gate <= ${FRAME_GATE_MS} ms, 0 frames over)`);
    }
  }
  if (proxyCutCount === 0) {
    const msg = `head/frames_on.json: no required dense hull executed a proxy death cut (proxy_cut_used=true with proxy_surfaces_cut>0); labels-only or non-proxy death rows cannot pass the proxy-cut gate`;
    problems.push(msg);
    gateProblems.push(msg);
  }
  const perHullOn = isObj(framesOn.per_hull) ? framesOn.per_hull : {};
  const gateHulls = [...new Set([...requiredHulls, ...Object.keys(perHullOn)])];
  for (const code of gateHulls) {
    const h = perHullOn[code];
    if (!isObj(h) || !isFiniteNum(h.worst_main_ms) || !isFiniteNum(h.main_frames_over_12_5ms)) {
      gateProblems.push(`hull ${code}: missing per_hull main-thread gate summary in head/frames_on.json`);
    } else if (h.main_frames_over_12_5ms > 0 || h.worst_main_ms > FRAME_GATE_MS) {
      gateProblems.push(`hull ${code}: worst_main_ms=${h.worst_main_ms.toFixed(1)} ms, main_frames_over_12_5ms=${h.main_frames_over_12_5ms} (gate <= ${FRAME_GATE_MS} ms, 0 frames over)`);
    }
  }
}

const labelRows = [];
for (const [run, , f] of loadedFrames) {
  for (const dc of Array.isArray(f.death_cuts) ? f.death_cuts : []) {
    if (isLabelRouteRow(dc)) labelRows.push([run, dc]);
  }
}
if (labelRows.length > 0) {
  lines.push('### Label-route death timings (proxy bypassed, reported separately)', '');
  lines.push('| run | hull | label split ms | pieces | worst main | worst wall | frames > 12.5 ms (main) |', '|---|---|---|---|---|---|---|');
  for (const [run, dc] of labelRows) {
    lines.push(`| ${run} | ${dc.code} | ${Math.round(Number(dc.cut_ms || 0))} ms | ${dc.wreck_pieces} | ${Number(dc.worst_main_ms || 0).toFixed(1)} ms | ${Number(dc.worst_ms || 0).toFixed(1)} ms | ${dc.main_frames_over_12_5ms ?? '-'} |`);
  }
  lines.push('');
}

if (loadedFrames.some(([, , f]) => isObj(f.per_hull) && Object.keys(f.per_hull).length > 0)) {
  lines.push('### Per-hull frame gate summary (RULEBOOK section 0: 12.5 ms main-thread gate)', '');
  lines.push('| run | hull | cold rebuild ms | total rebuild ms | death cut ms | death route / proxy proof | worst main (rebuild / cut) | worst wall frame | frames > 12.5 ms (wall / main) | 12.5 ms gate |', '|---|---|---|---|---|---|---|---|---|---|');
  for (const [run, file, f] of loadedFrames) {
    const requireProxy = file === 'head/frames_on.json';
    for (const [code, h] of Object.entries(f.per_hull || {})) {
      const cold = !isFiniteNum(h.cold_rebuild_ms) || h.cold_rebuild_ms < 0 ? 'NOT SHOWN' : `${Math.round(h.cold_rebuild_ms)} ms`;
      const tot = `${Math.round(Number(h.total_rebuild_ms || 0))} ms`;
      const cut = !isFiniteNum(h.cut_ms) || h.cut_ms < 0 ? 'NOT SHOWN' : `${Math.round(h.cut_ms)} ms`;
      const route = String(h.split_route || 'none');
      const isProxy = h.real_cut === true && !h.fallback_stage && route === 'cut' && (h.proxy_cut_used === true || h.proxy_used_for_cut === true) && Number(h.proxy_surfaces_cut || 0) > 0 && Number(h.wreck_pieces || 0) >= 2;
      const isLabel = h.real_cut === true && !h.fallback_stage && route === 'labels' && Number(h.wreck_pieces || 0) >= 2;
      let rc = `NO (${h.fallback_stage || route})`;
      if (isProxy) rc = `proxy cut (${h.proxy_surfaces_cut} surfs, ${h.wreck_pieces} pcs)`;
      else if (isLabel) rc = `label-route (${h.wreck_pieces} pcs, no proxy)`;
      else if (h.real_cut === true && !h.fallback_stage && Number(h.wreck_pieces || 0) >= 2) rc = `cut (${h.wreck_pieces} pcs, no proxy)`;
      const routeOk = requireProxy ? (isProxy || isLabel) : (h.real_cut === true && !h.fallback_stage && Number(h.wreck_pieces || 0) >= 2);
      const hGate = routeOk && isFiniteNum(h.worst_main_ms) && isFiniteNum(h.main_frames_over_12_5ms) && h.main_frames_over_12_5ms === 0 && h.worst_main_ms <= FRAME_GATE_MS;
      const gateText = isLabel && requireProxy ? `${hGate ? 'PASS' : 'FAIL'} (label-route)` : (hGate ? 'PASS' : 'FAIL');
      lines.push(`| ${run} | ${code} | ${cold} | ${tot} | ${cut} | ${rc} | ${Number(h.worst_main_rebuild_ms || 0).toFixed(1)} / ${Number(h.worst_main_cut_ms || 0).toFixed(1)} ms | ${Number(h.worst_frame_ms || 0).toFixed(1)} ms | ${h.frames_over_12_5ms ?? '-'} / ${h.main_frames_over_12_5ms ?? '-'} | ${gateText} |`);
    }
  }
  lines.push('');
}

// 4. look rows at cam 170 and 26, control vs head
if (!spec || !Array.isArray(spec.rows) || !Array.isArray(spec.cameras)) problems.push('look_moments_3080.json is missing or unreadable in the out folder');
const expected = [];
for (const row of (spec && spec.rows) || []) {
  const frames = (row.windows || []).reduce((n, w) => n + Number(w[2] || 0), 0);
  for (const cam of (spec && spec.cameras) || []) expected.push({ key: `${row.id}__c${cam}`, clip: !!row.clip, frames });
}
function cell(side, want) {
  const base = path.join(out, side, 'look', 'moments', want.key);
  if (want.clip) {
    if (!fs.existsSync(base)) return { ok: false, text: 'missing' };
    const n = fs.readdirSync(base).filter((f) => f.endsWith('.png')).length;
    return { ok: n >= want.frames, text: `${side}/look/moments/${want.key} (${n} of ${want.frames} frames)` };
  }
  return fs.existsSync(base + '.png') ? { ok: true, text: `${side}/look/moments/${want.key}.png` } : { ok: false, text: 'missing' };
}
lines.push('## Look bench rows (look_moments_3080.json, cameras 170 and 26)', '');
lines.push('| row and camera | control | head |', '|---|---|---|');
for (const want of expected) {
  const c = cell('control', want);
  const h = cell('head', want);
  if (!c.ok) problems.push(`control ${want.key}: ${c.text}`);
  if (!h.ok) problems.push(`head ${want.key}: ${h.text}`);
  lines.push(`| ${want.key} | ${c.ok ? '' : 'INCOMPLETE: '}${c.text} | ${h.ok ? '' : 'INCOMPLETE: '}${h.text} |`);
}
lines.push('');
for (const side of ['head', 'control']) {
  const log = read(path.join(out, side, 'look.txt'));
  if (log === null) { problems.push(`${side}/look.txt is missing`); continue; }
  for (const l of log.split(/\r?\n/)) if (/LOOK_BENCH (FAIL|CODE MISMATCH)|SCRIPT ERROR/.test(l)) problems.push(`${side}: ${l.trim()}`);
}

// 5. every step's return code (the job writes <side>/rc.txt lines "step code")
lines.push('## Step returns', '');
for (const side of ['head', 'control']) {
  const rc = read(path.join(out, side, 'rc.txt'));
  if (rc === null) { problems.push(`${side}/rc.txt is missing`); continue; }
  for (const l of rc.split(/\r?\n/).filter(Boolean)) {
    lines.push(`- ${side}: ${l}`);
    const m = l.match(/\s(-?\d+)\s*$/);
    if (!m || m[1] !== '0') problems.push(`${side} step returned nonzero: ${l.trim()}`);
  }
}
lines.push('');

const ids = ['head', 'control'].map((side) => read(path.join(out, `${side}_ships_identity.txt`)));
if (ids.some((t) => t === null)) problems.push('a side has no ships identity record (head_ships_identity.txt, control_ships_identity.txt)');
else if (ids[0] !== ids[1]) problems.push('head and control measured different installed fleets');
lines.push('## Fleet', '', ids.every((t) => t !== null) && ids[0] === ids[1] ? 'Both sides measured the same installed fleet.' : 'Fleet not proved the same.', '');

const artifactsOk = problems.length === 0;
const gateOk = gateProblems.length === 0;
lines.push('## Verdict', '');
lines.push(`- ARTIFACTS: ${artifactsOk ? 'COMPLETE' : 'INCOMPLETE'}`);
lines.push(`- FRAME_GATE_12_5MS: ${gateOk ? 'PASS' : 'FAIL'}`);
lines.push('');
if (!artifactsOk) {
  lines.push('### Artifact problems', '');
  lines.push(...problems.map((p) => `- ${p}`), '');
} else {
  lines.push('Probe matched, non-empty geometry canon identical with the stand-in and differs from main only at cut lips, all wound phases shown and real death cuts completed for all required hulls, every look row on both sides.', '');
}
if (!gateOk) {
  lines.push('### Frame gate (12.5 ms) findings', '');
  lines.push(...gateProblems.map((p) => `- ${p}`), '');
} else {
  lines.push('All required hulls and phases on head/frames_on.json met the 12.5 ms main-thread frame gate (0 main frames over 12.5 ms, worst_main_ms <= 12.5 ms).', '');
}
lines.push('Stage: PC timing and look, not yet reviewed by eye. Caps (REFINE_MAX_TRIS, MARK_CAP, DEBRIS_CAP) unchanged in this head.', '');
fs.writeFileSync(path.join(out, 'summary.md'), lines.join('\n'));
console.log(`summary.md: ARTIFACTS: ${artifactsOk ? 'COMPLETE' : 'INCOMPLETE'} (${problems.length} problems) | FRAME_GATE_12_5MS: ${gateOk ? 'PASS' : 'FAIL'} (${gateProblems.length} findings)`);
if (!artifactsOk) process.exit(1);
if (!gateOk) process.exit(2);
process.exit(0);
