'use strict';
// Issue 3080: summary.md for OPUS3080_PROXY.bat. Usage: node proxy_3080_report.js <out folder> <head sha> <control sha>
// Also: node proxy_3080_report.js --compare <a canon.json> <b canon.json>   (prints the differing categories per hull)
// Reads, under <out>:
//   head/probe.txt                       destruct_proxy_probe.gd: times and "geometry MATCH" per hull, stand-in off and on
//   head/canon_off.json, head/canon_on.json, control/canon.json   destruct_canon_dump.gd on the same hulls and marks
//   head/frames_on.json, head/frames_off.json, control/frames.json   destruct_proxy_frames.gd in a game window
//   head/frames_lanes.json (optional)   the same with VS_DESTRUCT_LANES=1, for the lanes decision
//   <side>/look/moments/...              look_bench rows of look_moments_3080.json (copied into <out>)
//   <side>_ships_identity.txt            the measured installed fleet (opus_job_head)
// Verdicts: the stand-in must draw exactly what it draws off (every category, both hulls). Against the unchanged main
// control, only the cut lips (inside_lip, the shared-edge owner rule) may differ; anything else fails. Anything missing
// is INCOMPLETE and the script exits 1.
const fs = require('fs');
const path = require('path');

const read = (p) => { try { return fs.readFileSync(p, 'utf8'); } catch { return null; } };
const readJson = (p) => { const t = read(p); if (t === null) return null; try { return JSON.parse(t); } catch { return undefined; } };

function diffCanon(a, b) {
  // {category: [cells differing, triangles in a, triangles in b]}
  const out = {};
  const cats = new Set([...Object.keys(a || {}), ...Object.keys(b || {})]);
  for (const c of cats) {
    const ca = (a && a[c]) || { cells: {}, tris: 0 };
    const cb = (b && b[c]) || { cells: {}, tris: 0 };
    const cells = new Set([...Object.keys(ca.cells), ...Object.keys(cb.cells)]);
    let n = 0;
    for (const x of cells) if ((ca.cells[x] || '') !== (cb.cells[x] || '')) n += 1;
    if (n > 0) out[c] = [n, ca.tris, cb.tris];
  }
  return out;
}

function diffHulls(A, B) {
  // per hull: {wound: diff, death: diff}, plus hulls missing on either side
  const res = {};
  const hulls = new Set([...Object.keys(A || {}), ...Object.keys(B || {})]);
  for (const h of hulls) {
    if (!A || !A[h] || !B || !B[h]) { res[h] = null; continue; }
    res[h] = { wound: diffCanon(A[h].wound, B[h].wound), death: diffCanon(A[h].death, B[h].death) };
  }
  return res;
}

const fmtDiff = (d) => Object.keys(d).length === 0 ? 'identical' :
  Object.entries(d).map(([c, v]) => `${c}: ${v[0]} cells differ (${v[1]} vs ${v[2]} triangles)`).join('; ');

if (process.argv[2] === '--compare') {
  const A = readJson(process.argv[3]);
  const B = readJson(process.argv[4]);
  if (!A || !B) { console.error('could not read both canon files'); process.exit(2); }
  const d = diffHulls(A, B);
  let same = true;
  for (const [h, v] of Object.entries(d)) {
    if (v === null) { console.log(`${h}: missing on one side`); same = false; continue; }
    console.log(`${h} wound: ${fmtDiff(v.wound)}`);
    console.log(`${h} death: ${fmtDiff(v.death)}`);
    if (Object.keys(v.wound).length || Object.keys(v.death).length) same = false;
  }
  process.exit(same ? 0 : 1);
}

const [out, head, control] = process.argv.slice(2);
if (!out) { console.error('usage: proxy_3080_report.js <out> <head> <control>'); process.exit(2); }
const problems = [];
const lines = [`# 3080 destruct stand-in: head ${(head || '').slice(0, 8)} vs control ${(control || '').slice(0, 8)}`, ''];

// 1. the probe: worker times and the in-process geometry match, stand-in off and on
const probeText = read(path.join(out, 'head', 'probe.txt'));
lines.push('## Probe on the installed hulls (head, stand-in off then on, worker thread)', '');
if (probeText === null) problems.push('head/probe.txt is missing');
else {
  if (!/PROXY PASS/.test(probeText)) problems.push('the probe did not finish (no PROXY PASS)');
  if (/geometry DIFFERS/.test(probeText)) problems.push('the probe found the stand-in drawing different geometry');
  const want = (probeText.match(/geometry MATCH/g) || []).length;
  if (want < 4) problems.push(`the probe printed ${want} geometry MATCH lines, expected 4 (wound and death on two hulls)`);
  const keep = probeText.split(/\r?\n/).filter((l) => /^PROXY /.test(l)).map((l) => l.replace(/ split=.*/, '').replace(/ moved=.*/, ''));
  lines.push('```', ...keep, '```', '');
}

// 2. geometry: stand-in on vs off on the head, and head vs the unchanged main control
const off = readJson(path.join(out, 'head', 'canon_off.json'));
const on = readJson(path.join(out, 'head', 'canon_on.json'));
const ctl = readJson(path.join(out, 'control', 'canon.json'));
lines.push('## Geometry, triangle by triangle (bench/destruct_canon.gd)', '');
if (!off || !on || !ctl) {
  problems.push(`a canon file is missing or unreadable: head/canon_off ${off ? 'ok' : 'missing'}, head/canon_on ${on ? 'ok' : 'missing'}, control/canon ${ctl ? 'ok' : 'missing'}`);
} else {
  lines.push('| hull | stand-in on vs off (head) | head (stand-in off) vs main | head (stand-in on) vs main |', '|---|---|---|---|');
  const a = diffHulls(off, on);
  const b = diffHulls(ctl, off);
  const c = diffHulls(ctl, on);
  for (const h of Object.keys(a)) {
    if (a[h] === null || b[h] === null || c[h] === null) { problems.push(`${h}: missing from a canon file`); continue; }
    const cell = (v) => `wound ${fmtDiff(v.wound)}; death ${fmtDiff(v.death)}`;
    lines.push(`| ${h} | ${cell(a[h])} | ${cell(b[h])} | ${cell(c[h])} |`);
    if (Object.keys(a[h].wound).length || Object.keys(a[h].death).length) problems.push(`${h}: the stand-in changes the drawn geometry`);
    for (const v of [b[h], c[h]]) {
      const other = Object.keys(v.wound).filter((k) => k !== 'inside_lip');
      if (other.length || Object.keys(v.death).length) problems.push(`${h}: differs from main outside the cut lips (${other.concat(Object.keys(v.death)).join(', ')})`);
    }
    const t = (j) => j && j[h] ? `${Math.round(j[h].wound_ms)} ms wound, ${Math.round(j[h].death_ms)} ms death` : '-';
    lines.push(`|  | times: on ${t(on)}, off ${t(off)} | main ${t(ctl)} | |`);
  }
  lines.push('', 'Against main, only `inside_lip` may differ: where several triangles share a cut edge, its lip now comes from the',
    'later surface, then the higher triangle (issue 3080), not from whichever the pass visited last.', '');
}

// 3. two dense hulls hit in the same battle, in a game window
lines.push('## Two dense hulls hit together, game window (destruct_proxy_frames.gd)', '');
lines.push('Time to the wound on screen, then frame pacing from the hit frame on (the hit frame is timed from before the sync/death calls; RULEBOOK section 0 frame gate = 12.5 ms).', '');
lines.push('| run | phase | time to wound on screen (per hull) | worst frame | worst main | hit frame (sync calls) | frames > 12.5 ms (main) | frames > 33 ms | mean frame |', '|---|---|---|---|---|---|---|---|---|');
const frameRuns = [['head, stand-in on', 'head/frames_on.json'], ['head, stand-in off', 'head/frames_off.json'],
  ['main', 'control/frames.json'], ['head, stand-in on, wound pass on free lanes (VS_DESTRUCT_LANES=1, information)', 'head/frames_lanes.json', true]];
const loadedFrames = [];
for (const [run, file, optional] of frameRuns) {
  const f = readJson(path.join(out, file));
  if (!f && optional) { lines.push(`| ${run} | not run | | | | | | | |`); continue; }
  if (!f) { problems.push(`${file} is missing or unreadable`); lines.push(`| ${run} | INCOMPLETE | | | | | | | |`); continue; }
  if (f.display === 'headless') problems.push(`${file} ran headless, not in a game window`);
  loadedFrames.push([run, file, f]);
  for (const p of f.phases || []) {
    const vis = Object.entries(p.visible_ms || {}).map(([h, ms]) => `${h} ${ms < 0 ? 'NOT SHOWN' : Math.round(ms) + ' ms'}`).join(', ');
    if (!p.shown) problems.push(`${file} ${p.phase}: a wound never reached the screen`);
    if (typeof p.hit_frame_ms !== 'number' || p.hit_frame_ms < 0) problems.push(`${file} ${p.phase}: no hit frame timing`);
    const hit = typeof p.hit_frame_ms === 'number' ? `${p.hit_frame_ms.toFixed(1)} ms (${Number(p.hit_call_ms || 0).toFixed(1)} ms)` : '-';
    const wmain = typeof p.worst_main_ms === 'number' ? `${p.worst_main_ms.toFixed(1)} ms` : '-';
    const o12 = typeof p.frames_over_12_5ms === 'number' ? `${p.frames_over_12_5ms} (${p.main_frames_over_12_5ms ?? '-'})` : '-';
    lines.push(`| ${run} | ${p.phase} | ${vis} | ${p.worst_ms.toFixed(1)} ms | ${wmain} | ${hit} | ${o12} | ${p.frames_over_33ms} | ${p.mean_ms.toFixed(1)} ms |`);
  }
  for (const dc of f.death_cuts || []) {
    if (!dc.done) problems.push(`${file} death ${dc.code}: death cut never reached the screen`);
    const hit = typeof dc.hit_frame_ms === 'number' ? `${dc.hit_frame_ms.toFixed(1)} ms (${Number(dc.cut_call_ms || 0).toFixed(1)} ms)` : '-';
    const wmain = typeof dc.worst_main_ms === 'number' ? `${dc.worst_main_ms.toFixed(1)} ms` : '-';
    const o12 = typeof dc.frames_over_12_5ms === 'number' ? `${dc.frames_over_12_5ms} (${dc.main_frames_over_12_5ms ?? '-'})` : '-';
    const cm = dc.cut_ms < 0 ? 'NOT SHOWN' : `${Math.round(dc.cut_ms)} ms`;
    lines.push(`| ${run} | death ${dc.code} | ${dc.code} ${cm} | ${dc.worst_ms.toFixed(1)} ms | ${wmain} | ${hit} | ${o12} | ${dc.frames_over_33ms} | ${dc.mean_ms.toFixed(1)} ms |`);
  }
  if ((f.phases || []).length < 3) problems.push(`${file}: ${(f.phases || []).length} phases, expected cold, warm, warm2`);
  const bmain = f.baseline && typeof f.baseline.worst_main_ms === 'number' ? `${f.baseline.worst_main_ms.toFixed(1)} ms` : '-';
  const bo12 = f.baseline && typeof f.baseline.frames_over_12_5ms === 'number' ? `${f.baseline.frames_over_12_5ms} (${f.baseline.main_frames_over_12_5ms ?? '-'})` : '-';
  lines.push(`| ${run} | baseline | | ${f.baseline ? f.baseline.worst_ms.toFixed(1) : '-'} ms | ${bmain} | | ${bo12} | | ${f.baseline ? f.baseline.mean_ms.toFixed(1) : '-'} ms |`);
}
lines.push('');

if (loadedFrames.some(([, , f]) => f.per_hull && Object.keys(f.per_hull).length > 0)) {
  lines.push('### Per-hull frame gate summary (RULEBOOK section 0: 12.5 ms main-thread gate)', '');
  lines.push('| run | hull | cold rebuild ms | total rebuild ms | death cut ms | worst main (rebuild / cut) | worst wall frame | frames > 12.5 ms (wall / main) |', '|---|---|---|---|---|---|---|---|');
  for (const [run, , f] of loadedFrames) {
    for (const [code, h] of Object.entries(f.per_hull || {})) {
      const cold = h.cold_rebuild_ms < 0 ? 'NOT SHOWN' : `${Math.round(h.cold_rebuild_ms)} ms`;
      const tot = `${Math.round(h.total_rebuild_ms)} ms`;
      const cut = h.cut_ms < 0 ? 'NOT SHOWN' : `${Math.round(h.cut_ms)} ms`;
      lines.push(`| ${run} | ${code} | ${cold} | ${tot} | ${cut} | ${Number(h.worst_main_rebuild_ms).toFixed(1)} / ${Number(h.worst_main_cut_ms).toFixed(1)} ms | ${Number(h.worst_frame_ms).toFixed(1)} ms | ${h.frames_over_12_5ms} / ${h.main_frames_over_12_5ms} |`);
    }
  }
  lines.push('');
}

// 4. look rows at cam 170 and 26, control vs head
let spec = null;
try { spec = JSON.parse(read(path.join(out, 'look_moments_3080.json')) || ''); } catch { spec = null; }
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

lines.push(`## Verdict: ${problems.length ? 'INCOMPLETE' : 'COMPLETE'}`, '');
lines.push(problems.length ? problems.map((p) => `- ${p}`).join('\n') : 'Probe matched, geometry identical with the stand-in and differs from main only at cut lips, both frame runs shown, every look row on both sides.', '');
lines.push('Stage: PC timing and look, not yet reviewed by eye. Caps (REFINE_MAX_TRIS, MARK_CAP, DEBRIS_CAP) unchanged in this head.', '');
fs.writeFileSync(path.join(out, 'summary.md'), lines.join('\n'));
console.log(`summary.md: ${problems.length ? 'INCOMPLETE' : 'COMPLETE'} (${problems.length} problems)`);
process.exit(problems.length ? 1 : 0);
