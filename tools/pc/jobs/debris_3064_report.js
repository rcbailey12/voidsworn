'use strict';
// Issue 3064: summary.md for OPUS3064_DEBRIS.bat. Usage: node debris_3064_report.js <out folder> <head sha> <control sha>
const fs = require('fs');
const path = require('path');

const [out, head, control] = process.argv.slice(2);
if (!out) { console.error('usage: debris_3064_report.js <out> <head> <control>'); process.exit(2); }
const read = (p) => { try { return fs.readFileSync(p, 'utf8'); } catch { return ''; } };
const lines = [`# 3064 death debris: head ${(head || '').slice(0, 8)} vs control ${(control || '').slice(0, 8)}`, ''];

const probe = read(path.join(out, 'head', 'probe.txt')).split(/\r?\n/).filter((l) => /DEATH_DEBRIS_HULL|death_debris_hull_probe:|FAIL/.test(l));
lines.push('## Probe on the built V16_37 and I15_11 (head)', '');
lines.push(probe.length ? '```\n' + probe.join('\n') + '\n```' : 'No probe output (see head/probe.txt).', '');

function rows(side) {
  const dir = path.join(out, side, 'look', 'moments');
  const found = {};
  if (!fs.existsSync(dir)) return found;
  for (const name of fs.readdirSync(dir)) {
    const full = path.join(dir, name);
    if (fs.statSync(full).isDirectory()) found[name] = `${fs.readdirSync(full).filter((f) => f.endsWith('.png')).length} frames`;
    else if (name.endsWith('.png')) found[name.replace(/\.png$/, '')] = 'strip';
  }
  return found;
}
const h = rows('head');
const c = rows('control');
lines.push('## Look bench rows (bench/look_moments_3064.json), cameras 170 and 26', '');
lines.push('| row and camera | control | head |', '|---|---|---|');
for (const key of [...new Set([...Object.keys(c), ...Object.keys(h)])].sort()) {
  lines.push(`| ${key} | ${c[key] ? `control/look/moments/${key} (${c[key]})` : 'missing'} | ${h[key] ? `head/look/moments/${key} (${h[key]})` : 'missing'} |`);
}
lines.push('');
const fails = [];
for (const side of ['head', 'control']) {
  for (const l of read(path.join(out, side, 'look.txt')).split(/\r?\n/)) {
    if (/LOOK_BENCH (FAIL|CODE MISMATCH)|SCRIPT ERROR/.test(l)) fails.push(`${side}: ${l.trim()}`);
  }
}
lines.push('## Bench failures', '', fails.length ? fails.map((f) => `- ${f}`).join('\n') : 'None logged.', '');
lines.push('Labels: stage "PC look, not yet Neon-reviewed". V16_37 and I15_11 throw their authored pilot pieces; their Jolt', 'plates are the fallback shard and late beats. H9_23 shows the Jolt plates most clearly.', '');
fs.writeFileSync(path.join(out, 'summary.md'), lines.join('\n'));
console.log(`summary.md written: ${Object.keys(h).length} head rows, ${Object.keys(c).length} control rows, ${fails.length} failures`);
