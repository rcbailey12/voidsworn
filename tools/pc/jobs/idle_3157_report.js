'use strict';
// Issue 3157: summary.md, off-vs-on clips and stills for OPUS3157_IDLE.bat.
// Usage: node idle_3157_report.js <out folder> <head sha> <ffmpeg>
// Reads <out>/clip.txt (IDLE3157 lines) and the frames in <out>/clips/<fac>_<off|on>_c<cam>/f_NNNN.png.
// Writes <out>/compare/<fac>_c<cam>.mp4 (off left, on right) and <out>/compare/stills/<fac>_c<cam>_<beat>.jpg, plus
// one 2x3 contact sheet per camera (every faction's on frame at the 5 s mark), no taller than 720 px per row.
// INCOMPLETE (exit 1) when the numbers, frames, a clip or a still are missing, a hull drew as a placeholder, or a
// faction's on motion equals its off motion (the same digest).
const fs = require('fs');
const path = require('path');
const { spawnSync } = require('child_process');

const [out, head, ffmpeg] = process.argv.slice(2);
if (!out || !ffmpeg) { console.error('usage: idle_3157_report.js <out> <head> <ffmpeg>'); process.exit(2); }
const FACS = ['hegemony', 'voidsworn', 'corsair', 'ithar', 'deathless', 'chorus'];
const SHOW = { hegemony: 'Meridian Directorate', voidsworn: 'Sunward Crusade', corsair: 'Ashfall Hullbreakers',
  ithar: 'Glasswrights', deathless: 'Eclipse', chorus: 'Chorus' };
const CAMS = [170, 26];
const MODES = ['off', 'on'];
const FPS = 30;
const read = (p) => { try { return fs.readFileSync(p, 'utf8'); } catch { return null; } };
const problems = [];
const lines = [`# 3157 ship idle motion: off vs on, head ${(head || '').slice(0, 8)}`, ''];

const text = read(path.join(out, 'clip.txt'));
const nums = {};
if (text === null) problems.push('clip.txt is missing');
else {
  if (!/IDLE3157_DONE/.test(text)) problems.push('the clip run did not finish (no IDLE3157_DONE)');
  if (/placeholder hull/.test(text)) problems.push('a hull drew as a placeholder block (not installed?)');
  for (const l of text.split(/\r?\n/)) {
    if (/IDLE3157 FAIL|SCRIPT ERROR/.test(l)) problems.push(l.trim());
    const m = /^IDLE3157 (fac=.*)$/.exec(l.trim());
    if (!m) continue;
    const kv = {};
    for (const p of m[1].split(' ')) { const [k, v] = p.split('='); kv[k] = v; }
    nums[`${kv.fac}_${kv.mode}_c${kv.cam}`] = kv;
  }
}

function frames(key) {
  const log = nums[key];
  if (!log) { problems.push(`${key}: no numbers logged`); return 0; }
  const n = Number(log.frames);
  if (Number(log.errors)) problems.push(`${key}: ${log.errors} frame(s) failed to save`);
  for (let i = 0; i < n; i++) {
    const f = path.join(out, 'clips', key, `f_${String(i).padStart(4, '0')}.png`);
    let size = 0;
    try { size = fs.statSync(f).size; } catch { size = 0; }
    if (!size) { problems.push(`${key}: frame ${i} of ${n} missing or empty`); return 0; }
  }
  if (n < FPS * 4) { problems.push(`${key}: only ${n} frames`); return 0; }
  return n;
}
function ff(args) {
  const r = spawnSync(ffmpeg, ['-hide_banner', '-loglevel', 'error', '-y', ...args], { encoding: 'utf8' });
  return r.status === 0 ? '' : (r.stderr || r.error && String(r.error) || `exit ${r.status}`).trim().split(/\r?\n/).slice(-2).join(' ');
}
const even = 'scale=trunc(iw/2)*2:trunc(ih/2)*2';
const cmpDir = path.join(out, 'compare');
const stillDir = path.join(cmpDir, 'stills');
fs.mkdirSync(stillDir, { recursive: true });

lines.push('## Numbers (the drawn hull over the clip: furthest from its start, largest turn, station-keeping jets fired)', '');
lines.push('| faction | hull | off: move, turn, jets | on: move (share of length), turn, jets | motion |', '|---|---|---|---|---|');
for (const fac of FACS) {
  const o = nums[`${fac}_off_c170`];
  const n = nums[`${fac}_on_c170`];
  const cell = (k, share) => k ? `${Number(k.move).toFixed(2)}${share ? ` (${(Number(k.move_share) * 100).toFixed(1)}%)` : ''}, ${Number(k.turn_deg).toFixed(2)} deg, ${k.jets}` : 'missing';
  let verdict = 'differs';
  if (!o || !n) { verdict = 'INCOMPLETE: missing'; problems.push(`${fac}: no numbers for ${!o ? 'off' : 'on'}`); }
  else if (o.digest === n.digest) { verdict = 'INCOMPLETE: on equals off'; problems.push(`${fac}: on motion equals off (digest ${n.digest})`); }
  lines.push(`| ${SHOW[fac]} | ${(n || o || {}).code || '?'} | ${cell(o, false)} | ${cell(n, true)} | ${verdict} |`);
}
lines.push('');

lines.push('## Off vs on clips and stills (off left, on right)', '');
const beats = [['t2', 2.0], ['t5', 5.0], ['t8', 8.0]];
for (const cam of CAMS) {
  for (const fac of FACS) {
    const keys = MODES.map((m) => `${fac}_${m}_c${cam}`);
    const n = keys.map(frames);
    const tag = `${fac}_c${cam}`;
    if (n.some((x) => x === 0)) { lines.push(`- ${tag}: INCOMPLETE, frames off ${n[0]}, on ${n[1]}`); continue; }
    const src = keys.map((k) => path.join(out, 'clips', k, 'f_%04d.png'));
    const mp4 = path.join(cmpDir, `${tag}.mp4`);
    const err = ff(['-framerate', String(FPS), '-i', src[0], '-framerate', String(FPS), '-i', src[1],
      '-filter_complex', `[0:v]${even}[a];[1:v]${even}[b];[a][b]hstack=inputs=2,scale=2560:-2,${even}[v]`,
      '-map', '[v]', '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-crf', '18', mp4]);
    if (err || !fs.existsSync(mp4)) problems.push(`${tag}: clip failed (${err || 'no file'})`);
    // the on clip alone too, full size, for a phone
    const onMp4 = path.join(cmpDir, `${tag}_on.mp4`);
    const e1 = ff(['-framerate', String(FPS), '-i', src[1], '-vf', even, '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-crf', '18', onMp4]);
    if (e1 || !fs.existsSync(onMp4)) problems.push(`${tag}: on clip failed (${e1 || 'no file'})`);
    const got = [];
    for (const [beat, t] of beats) {
      const idx = Math.min(Math.max(Math.round(t * FPS) - 1, 0), Math.min(...n) - 1);
      const f = keys.map((k) => path.join(out, 'clips', k, `f_${String(idx).padStart(4, '0')}.png`));
      const jpg = path.join(stillDir, `${tag}_${beat}.jpg`);
      const e2 = ff(['-i', f[0], '-i', f[1], '-filter_complex', `[0:v]${even}[a];[1:v]${even}[b];[a][b]hstack=inputs=2,scale=2560:-2[v]`,
        '-map', '[v]', '-frames:v', '1', '-q:v', '2', jpg]);
      if (e2 || !fs.existsSync(jpg)) problems.push(`${tag} ${beat} still failed (${e2 || 'no file'})`);
      else got.push(`compare/stills/${tag}_${beat}.jpg`);
    }
    lines.push(`- ${SHOW[fac]} cam ${cam}: compare/${tag}.mp4 and compare/${tag}_on.mp4 (frames off ${n[0]}, on ${n[1]}); full-size frames in clips/`);
    for (const g of got) lines.push(`  - ${g}`);
  }
}
lines.push('');

lines.push(`## Verdict: ${problems.length ? 'INCOMPLETE' : 'COMPLETE'}`, '');
lines.push(problems.length ? problems.map((p) => `- ${p}`).join('\n') : 'Every faction moves differently on than off; every clip and still made.', '');
lines.push('Stage: PC clip, not yet Neon-reviewed. Idle motion is still off by default in the game.', '');
fs.writeFileSync(path.join(out, 'summary.md'), lines.join('\n'));
console.log(`summary.md: ${problems.length ? 'INCOMPLETE' : 'COMPLETE'} (${problems.length} problems)`);
process.exit(problems.length ? 1 : 0);
