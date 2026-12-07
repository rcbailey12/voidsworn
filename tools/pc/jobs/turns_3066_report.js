'use strict';
// Issue 3066: summary.md, side-by-side clips and stills for OPUS3066_TURNS.bat.
// Usage: node turns_3066_report.js <out folder> <head sha> <control sha> <ffmpeg>
// Reads <out>/<side>/clip.txt (TURN3066 lines) and the frames in <out>/<side>/clips/<route>_c<cam>/f_NNNN.png.
// Writes <out>/compare/<route>_c<cam>.mp4 (control left, head right) and <out>/compare/stills/<route>_c<cam>_<beat>.jpg.
// INCOMPLETE (exit 1) when a side's numbers, frames, clip or still are missing, a hull drew as a placeholder, a glide
// never ended, or a route's head motion equals control's exactly (the same digest): run 1 of Dec 6 matched that way.
const fs = require('fs');
const path = require('path');
const { spawnSync } = require('child_process');

const [out, head, control, ffmpeg] = process.argv.slice(2);
if (!out || !ffmpeg) { console.error('usage: turns_3066_report.js <out> <head> <control> <ffmpeg>'); process.exit(2); }
const ROUTES = ['start60', 'end60', 'both60', 'one_hex60', 'bend90', 'bend60_mid_bb'];
// filmed references (moves this PR leaves alone): head should match control; a difference is reported, not failed
const REFS = ['bend60_mid', 'bend120', 'reverse'];
const CAMS = [170, 26];
const FPS = 30;
const PARK_S = 0.5;
const SIDES = ['control', 'head'];
const read = (p) => { try { return fs.readFileSync(p, 'utf8'); } catch { return null; } };
const problems = [];
const lines = [`# 3066 gentle turns: control ${(control || '').slice(0, 8)} vs head ${(head || '').slice(0, 8)}`, ''];

const logged = { control: {}, head: {} };
function parse(side) {
  const text = read(path.join(out, side, 'clip.txt'));
  if (text === null) { problems.push(`${side}/clip.txt is missing`); return {}; }
  if (!/TURN3066_DONE/.test(text)) problems.push(`${side}: the clip run did not finish (no TURN3066_DONE)`);
  if (/placeholder hull/.test(text)) problems.push(`${side}: a hull drew as a placeholder block (not installed?)`);
  for (const l of text.split(/\r?\n/)) if (/TURN3066 FAIL|SCRIPT ERROR/.test(l)) problems.push(`${side}: ${l.trim()}`);
  const routes = {};
  for (const l of text.split(/\r?\n/)) {
    const f = /^TURN3066 frames route=(\S+) cam=(\d+) n=(\d+)(?: errors=(\d+))?/.exec(l.trim());
    if (f) { logged[side][`${f[1]}_c${f[2]}`] = { n: Number(f[3]), errors: Number(f[4] || 0) }; continue; }
    const m = /^TURN3066 route=(\S+) (.*)$/.exec(l.trim());
    if (!m) continue;
    const kv = {};
    for (const p of m[2].split(' ')) { const [k, v] = p.split('='); kv[k] = v; }
    routes[m[1]] = kv;
  }
  return routes;
}
const nums = { control: parse('control'), head: parse('head') };

// Artoo on d374895d: a side's frames count only as an unbroken f_0000 .. f_<n-1> sequence of nonempty files, where n is
// the count the clip run logged for that route and camera with no write errors, and long enough to show the settled end.
function frames(side, route, cam, dur) {
  const key = `${route}_c${cam}`;
  const d = path.join(out, side, 'clips', key);
  const log = logged[side][key];
  if (!log) { problems.push(`${side} ${key}: no frame count logged`); return 0; }
  if (log.errors) problems.push(`${side} ${key}: ${log.errors} frame(s) failed to save`);
  for (let i = 0; i < log.n; i++) {
    const f = path.join(d, `f_${String(i).padStart(4, '0')}.png`);
    let size = 0;
    try { size = fs.statSync(f).size; } catch { size = 0; }
    if (!size) { problems.push(`${side} ${key}: frame ${i} of ${log.n} missing or empty`); return 0; }
  }
  const need = Math.ceil((PARK_S + dur + 0.4) * FPS);
  if (log.n < need) { problems.push(`${side} ${key}: ${log.n} frames, the settled end needs ${need}`); return 0; }
  return log.n;
}
function ff(args) {
  const r = spawnSync(ffmpeg, ['-hide_banner', '-loglevel', 'error', '-y', ...args], { encoding: 'utf8' });
  return r.status === 0 ? '' : (r.stderr || r.error && String(r.error) || `exit ${r.status}`).trim().split(/\r?\n/).slice(-2).join(' ');
}
const even = 'scale=trunc(iw/2)*2:trunc(ih/2)*2';
const cmpDir = path.join(out, 'compare');
const stillDir = path.join(cmpDir, 'stills');
fs.mkdirSync(stillDir, { recursive: true });

lines.push('## Numbers (seconds; still = time within 0.05 hex of the start or end hex while the move runs)', '');
lines.push('(Neon on r4: swing back = degrees the nose turns back against its own turn, an overshoot or a wrong-way swing; slip = degrees the course runs off the nose above a quarter of top speed; after stop = seconds the nose still turns once the hull has stopped)', '');
lines.push('| route | hull | control: time, still start, still end, bank; swing back, slip, after stop | head: the same | motion |', '|---|---|---|---|---|');
for (const route of [...ROUTES, ...REFS]) {
  const ref = REFS.includes(route);
  const c = nums.control[route];
  const h = nums.head[route];
  const cell = (n) => n ? `${n.dur}, ${n.still_start}, ${n.still_end}, ${n.bank} deg; ${n.swing_back ?? '?'} deg, ${n.slip ?? '?'} deg, ${n.turn_after_stop ?? '?'}` : 'missing';
  let verdict = ref ? 'reference: matches main' : 'differs';
  if (!c || !h) { verdict = 'INCOMPLETE: missing'; problems.push(`${route}: no numbers on ${!c ? 'control' : 'head'}`); }
  else if (ref && c.digest !== h.digest) verdict = 'reference: DIFFERS from main (look)';
  else if (!ref && c.digest === h.digest) { verdict = 'INCOMPLETE: head equals control'; problems.push(`${route}: head motion equals control (digest ${h.digest})`); }
  for (const [side, n] of [['control', c], ['head', h]]) if (n && n.done !== 'true') problems.push(`${side} ${route}: the glide never ended`);
  lines.push(`| ${route} | ${(h || c || {}).ship || '?'} | ${cell(c)} | ${cell(h)} | ${verdict} |`);
}
lines.push('');

lines.push('## Side-by-side clips and stills (control left, head right)', '');
for (const route of [...ROUTES, ...REFS]) {
  const dur = Math.max(Number((nums.control[route] || {}).dur) || 0, Number((nums.head[route] || {}).dur) || 0);
  // the opening swing, the middle of the move and the settled end (after both sides finished)
  const beats = [['open', 0.6], ['mid', dur * 0.5], ['end', dur + 0.4]];
  for (const cam of CAMS) {
    const key = `${route}_c${cam}`;
    const n = SIDES.map((s) => frames(s, route, cam, dur));
    if (n.some((x) => x === 0)) { problems.push(`${key}: frames missing (control ${n[0]}, head ${n[1]})`); lines.push(`- ${key}: INCOMPLETE, frames control ${n[0]}, head ${n[1]}`); continue; }
    const src = SIDES.map((s) => path.join(out, s, 'clips', key, 'f_%04d.png'));
    const mp4 = path.join(cmpDir, `${key}.mp4`);
    const err = ff(['-framerate', String(FPS), '-i', src[0], '-framerate', String(FPS), '-i', src[1],
      '-filter_complex', `[0:v]${even}[a];[1:v]${even}[b];[a][b]hstack=inputs=2,scale=2560:-2,${even}[v]`,
      '-map', '[v]', '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-crf', '18', mp4]);
    if (err || !fs.existsSync(mp4)) problems.push(`${key}: clip failed (${err || 'no file'})`);
    const got = [];
    for (const [beat, t] of beats) {
      const idx = Math.min(Math.max(Math.round((t + PARK_S) * FPS) - 1, 0), Math.min(...n) - 1);
      const f = SIDES.map((s) => path.join(out, s, 'clips', key, `f_${String(idx).padStart(4, '0')}.png`));
      const jpg = path.join(stillDir, `${key}_${beat}.jpg`);
      const e2 = ff(['-i', f[0], '-i', f[1], '-filter_complex', `[0:v]${even}[a];[1:v]${even}[b];[a][b]hstack=inputs=2,scale=2560:-2[v]`,
        '-map', '[v]', '-frames:v', '1', '-q:v', '2', jpg]);
      if (e2 || !fs.existsSync(jpg)) problems.push(`${key} ${beat} still failed (${e2 || 'no file'})`);
      else got.push(`compare/stills/${key}_${beat}.jpg (frame ${idx}, t ${((idx + 1) / FPS - PARK_S).toFixed(2)} s)`);
    }
    lines.push(`- ${key}: compare/${key}.mp4 (frames control ${n[0]}, head ${n[1]}); full-size frames in <side>/clips/${key}/`);
    for (const g of got) lines.push(`  - ${g}`);
  }
}
lines.push('');

const ids = SIDES.map((side) => read(path.join(out, `${side}_ships_identity.txt`)));
if (ids.some((t) => t === null)) problems.push('a side has no ships identity record');
else if (ids[0] !== ids[1]) problems.push('head and control measured different installed fleets');

lines.push(`## Verdict: ${problems.length ? 'INCOMPLETE' : 'COMPLETE'}`, '');
lines.push(problems.length ? problems.map((p) => `- ${p}`).join('\n') : 'Every changed route differs, every clip and still made on both sides, one fleet.', '');
lines.push('Stage: PC look, not yet Neon-reviewed. References (bend60_mid, bend120, reverse) are moves this PR leaves alone.', '');
fs.writeFileSync(path.join(out, 'summary.md'), lines.join('\n'));
console.log(`summary.md: ${problems.length ? 'INCOMPLETE' : 'COMPLETE'} (${problems.length} problems)`);
process.exit(problems.length ? 1 : 0);
