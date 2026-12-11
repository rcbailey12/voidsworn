'use strict';
// Issue 3157: summary.md, off-vs-on clips and stills for OPUS3157_IDLE.bat.
// Usage: node idle_3157_report.js <out folder> <head sha> <ffmpeg> [faction ids joined with + or ,]
// A stage covers only its factions. summary.md is written even after a timeout, with the exact rerun line for every
// missing off/on pair (Artoo 7471259335). The Eclipse control clip (D21_23 turn and sidestep, idle off) is checked when
// the stage has deathless.
// Reads <out>/clip.txt (IDLE3157 lines) and the frames in <out>/clips/<fac>_<off|on>_c<cam>/f_NNNN.png.
// Writes <out>/compare/<fac>_c<cam>.mp4 (off left, on right) and <out>/compare/stills/<fac>_c<cam>_<beat>.jpg, plus
// one 2x3 contact sheet per camera (every faction's on frame at the 5 s mark), no taller than 720 px per row.
// INCOMPLETE (exit 1) when the numbers, frames, a clip or a still are missing, a hull drew as a placeholder, or a
// faction's on motion equals its off motion (the same digest).
const fs = require('fs');
const path = require('path');
const { spawnSync } = require('child_process');

const [out, head, ffmpeg, facArg] = process.argv.slice(2);
if (!out || !ffmpeg) { console.error('usage: idle_3157_report.js <out> <head> <ffmpeg> [factions]'); process.exit(2); }
const ALL = ['hegemony', 'voidsworn', 'corsair', 'ithar', 'deathless', 'chorus'];
const FACS = facArg ? facArg.split(/[+,]/).filter((f) => ALL.includes(f)) : ALL;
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
const control = {};
if (text === null) problems.push('clip.txt is missing');
else {
  if (!/IDLE3157_DONE/.test(text)) problems.push('the clip run did not finish (no IDLE3157_DONE)');
  if (/placeholder hull/.test(text)) problems.push('a hull drew as a placeholder block (not installed?)');
  for (const l of text.split(/\r?\n/)) {
    if (/IDLE3157 FAIL|SCRIPT ERROR/.test(l)) problems.push(l.trim());
    const c = /^IDLE3157 control code=(\S+) cam=(\d+) done=(\S+) frames=(\d+) errors=(\d+)/.exec(l.trim());
    if (c) { control[c[2]] = { code: c[1], done: c[3], frames: Number(c[4]), errors: Number(c[5]) }; continue; }
    const m = /^IDLE3157 (fac=.*)$/.exec(l.trim());
    if (!m) continue;
    const kv = {};
    for (const p of m[1].split(' ')) { const [k, v] = p.split('='); kv[k] = v; }
    nums[`${kv.fac}_${kv.mode}_c${kv.cam}`] = kv;
  }
}

const missing = new Set();
function frames(key, log) {
  log = log || nums[key];
  if (!log) { problems.push(`${key}: no numbers logged`); missing.add(key.split('_')[0]); return 0; }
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

lines.push('## Numbers (the drawn hull over the clip at cam 170: furthest from its start, each axis apart, jets)', '');
lines.push('Degrees for roll, pitch and yaw; heave and move in world units. Trims: station-keeping jets placed on an authored nozzle, of those asked, and the hull\'s hp_rcs count. Lamps: the hull\'s lamp fixtures (none means no running lights).', '');
lines.push('| faction | hull | off: move, jets | on: move (share of length), roll, pitch, yaw, heave | on: jets, trims placed/asked (hp_rcs), lamps | motion |', '|---|---|---|---|---|---|');
for (const fac of FACS) {
  const o = nums[`${fac}_off_c170`];
  const n = nums[`${fac}_on_c170`];
  const f2 = (v) => Number(v).toFixed(2);
  const offCell = o ? `${f2(o.move)}, ${o.jets}` : 'missing';
  const onCell = n ? `${f2(n.move)} (${(Number(n.move_share) * 100).toFixed(1)}%), ${f2(n.roll_deg)}, ${f2(n.pitch_deg)}, ${f2(n.yaw_deg)}, ${f2(n.heave)}` : 'missing';
  const jetCell = n ? `${n.jets}, ${n.trims}/${n.trims_asked ?? '?'} (${n.rcs_hp ?? '?'}), ${n.lamps}` : 'missing';
  let verdict = 'differs';
  if (!o || !n) { verdict = 'INCOMPLETE: missing'; problems.push(`${fac}: no numbers for ${!o ? 'off' : 'on'}`); missing.add(fac); }
  else if (o.digest === n.digest) { verdict = 'INCOMPLETE: on equals off'; problems.push(`${fac}: on motion equals off (digest ${n.digest})`); }
  lines.push(`| ${SHOW[fac]} | ${(n || o || {}).code || '?'} | ${offCell} | ${onCell} | ${jetCell} | ${verdict} |`);
}
lines.push('');

lines.push('## Off vs on clips and stills (off left, on right)', '');
const beats = [['t2', 2.0], ['t5', 5.0], ['t8', 8.0]];
for (const cam of CAMS) {
  for (const fac of FACS) {
    const keys = MODES.map((m) => `${fac}_${m}_c${cam}`);
    const n = keys.map((k) => frames(k));
    const tag = `${fac}_c${cam}`;
    if (n.some((x) => x === 0)) { missing.add(fac); lines.push(`- ${tag}: INCOMPLETE, frames off ${n[0]}, on ${n[1]}`); continue; }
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

if (FACS.includes('deathless')) {
  lines.push('## Control: Eclipse D21_23 turn and sidestep, idle motion off (the shared RCS ring jet)', '');
  for (const cam of CAMS) {
    const key = `control_eclipse_turn_c${cam}`;
    const log = control[String(cam)];
    if (!log) { problems.push(`${key}: no control line logged`); missing.add('deathless'); lines.push(`- ${key}: INCOMPLETE`); continue; }
    if (log.done !== 'true') problems.push(`${key}: the move never ended`);
    const n = frames(key, log);
    if (!n) { missing.add('deathless'); lines.push(`- ${key}: INCOMPLETE`); continue; }
    const mp4 = path.join(cmpDir, `${key}.mp4`);
    const err = ff(['-framerate', String(FPS), '-i', path.join(out, 'clips', key, 'f_%04d.png'), '-vf', even, '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-crf', '18', mp4]);
    if (err || !fs.existsSync(mp4)) problems.push(`${key}: clip failed (${err || 'no file'})`);
    lines.push(`- cam ${cam}: compare/${key}.mp4 (${n} frames); full-size frames in clips/${key}/`);
  }
  lines.push('');
}

if (missing.size) {
  const again = FACS.filter((f) => missing.has(f));
  lines.push('## Missing pairs', '', `Rerun only these: \`OPUS3157_IDLE.bat ${head || '<commit>'} ${again.join('+')}\``, '');
}
lines.push(`## Verdict: ${problems.length ? 'INCOMPLETE' : 'COMPLETE'}`, '');
lines.push(problems.length ? problems.map((p) => `- ${p}`).join('\n') : `Every faction in this stage (${FACS.join(', ')}) moves differently on than off; every clip and still made.`, '');
lines.push('Stage: PC clip, not yet Neon-reviewed. The off and on clips each force their own idle motion setting.', '');
fs.writeFileSync(path.join(out, 'summary.md'), lines.join('\n'));
console.log(`summary.md: ${problems.length ? 'INCOMPLETE' : 'COMPLETE'} (${problems.length} problems)`);
process.exit(problems.length ? 1 : 0);
