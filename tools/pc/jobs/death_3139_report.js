'use strict';
// Issue 3139: summary.md for OPUS3139_DEATH.bat. Usage: node death_3139_report.js <out folder> <head sha> <control sha> [ffmpeg]
// Every row of the job's rows file (look_moments_3139.json, copied into <out>) at every camera must exist on both
// sides: a clip row with all its frames, a still row with its strip, and both sides must have measured the same
// installed fleet. Anything missing is INCOMPLETE and the script exits 1 (the debris report's rules, without a probe).
const fs = require('fs');
const path = require('path');

const [out, head, control, ffmpeg] = process.argv.slice(2);
const { spawnSync } = require('child_process');
if (!out) { console.error('usage: death_3139_report.js <out> <head> <control>'); process.exit(2); }
const read = (p) => { try { return fs.readFileSync(p, 'utf8'); } catch { return null; } };
const problems = [];
const lines = [`# 3139 Meridian death: head ${(head || '').slice(0, 8)} vs control ${(control || '').slice(0, 8)}`, ''];

let spec = null;
try { spec = JSON.parse(read(path.join(out, 'look_moments_3139.json')) || ''); } catch { spec = null; }
if (!spec || !Array.isArray(spec.rows) || !Array.isArray(spec.cameras)) problems.push('look_moments_3139.json is missing or unreadable in the out folder');
const expected = [];
for (const row of (spec && spec.rows) || []) {
  const frames = (row.windows || []).reduce((n, w) => n + Number(w[2] || 0), 0);
  for (const cam of (spec && spec.cameras) || []) expected.push({ key: `${row.id}__c${cam}`, clip: !!row.clip, frames });
}

// Artoo on PR 3204: each clip row at each camera becomes a playable 30 fps mp4 (<side>/clips/<key>.mp4). Node runs
// ffmpeg itself, so the f%03d.png frame pattern never passes through a batch "call" (DEATH3139R1 lost its percents).
const encoded = [];
for (const side of ['head', 'control']) {
  for (const want of expected.filter((w) => w.clip)) {
    const frames = path.join(out, side, 'look', 'moments', want.key);
    if (!fs.existsSync(frames)) continue;
    const clips = path.join(out, side, 'clips');
    fs.mkdirSync(clips, { recursive: true });
    const mp4 = path.join(clips, `${want.key}.mp4`);
    if (!ffmpeg) { problems.push(`no ffmpeg given, so ${side}/clips/${want.key}.mp4 was not made`); continue; }
    // libx264 needs even sides: the bench's c170 clip frames were 960x589 (DEATH3139R2).
    const r = spawnSync(ffmpeg, ['-y', '-loglevel', 'error', '-framerate', '30', '-i', path.join(frames, 'f%03d.png'),
      '-vf', 'scale=trunc(iw/2)*2:trunc(ih/2)*2', '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-crf', '18', mp4], { encoding: 'utf8' });
    if (r.status !== 0) problems.push(`ffmpeg failed on ${side}/${want.key}: ${(r.stderr || r.error || '').toString().trim().slice(0, 300)}`);
    else encoded.push(`${side}/clips/${want.key}.mp4`);
  }
}

function cell(side, want) {
  const base = path.join(out, side, 'look', 'moments', want.key);
  if (want.clip) {
    if (!fs.existsSync(base)) return { ok: false, text: 'missing' };
    const n = fs.readdirSync(base).filter((f) => f.endsWith('.png')).length;
    // Artoo on PR 3204: the playable mp4 is the deliverable; the frames only feed it.
    const mp4 = path.join(out, side, 'clips', `${want.key}.mp4`);
    let size = 0;
    try { size = fs.statSync(mp4).size; } catch { size = 0; }
    return { ok: n >= want.frames && size > 0,
      text: `${side}/clips/${want.key}.mp4 (${size > 0 ? Math.round(size / 1024) + ' KB' : 'no mp4'}; ${n} of ${want.frames} frames)` };
  }
  return fs.existsSync(base + '.png') ? { ok: true, text: `${side}/look/moments/${want.key}.png` } : { ok: false, text: 'missing' };
}
lines.push('## Look bench rows (look_moments_3139.json)', '');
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
  for (const l of log.split(/\r?\n/)) if (/LOOK_BENCH (FAIL|CODE MISMATCH)|SCRIPT ERROR|PILOT\.draw: missing registry layer/.test(l)) problems.push(`${side}: ${l.trim()}`);
}

// opus_job_head writes each checkout's measured fleet to <out>\<name>_ships_identity.txt.
const ids = ['head', 'control'].map((side) => read(path.join(out, `${side}_ships_identity.txt`)));
if (ids.some((t) => t === null)) problems.push('a side has no ships identity record (head_ships_identity.txt, control_ships_identity.txt)');
else if (ids[0] !== ids[1]) problems.push('head and control measured different installed fleets');
lines.push('## Fleet', '', ids.every((t) => t !== null) && ids[0] === ids[1] ? 'Both sides measured the same installed fleet.' : 'Fleet not proved the same, see below.', '');

lines.push(`## Verdict: ${problems.length ? 'INCOMPLETE' : 'COMPLETE'}`, '');
lines.push(problems.length ? problems.map((p) => `- ${p}`).join('\n') : 'Every row at both cameras on both sides, one fleet.', '');
lines.push('Stage: PC look, not yet Neon-reviewed. Judge H10_23 against the V17_37 Sunward rows (Neon 3116 sec 3.2):',
  'no round glow ball at the split, a tight cyan-white bar in the gap, blue seam tell, slate mist, late ticks.', '');
fs.writeFileSync(path.join(out, 'summary.md'), lines.join('\n'));
console.log(`summary.md: ${problems.length ? 'INCOMPLETE' : 'COMPLETE'} (${expected.length} cells a side, ${problems.length} problems)`);
process.exit(problems.length ? 1 : 0);
