// Issue 3010: summary.md from the click-to-first-order logs that OPUS3010_LOAD_CLOCK.bat saves (godot/main/load_clock.gd).
// node load_clock_report.js <folder with quick.jsonl, campaign.jsonl, second.jsonl>
'use strict';
const fs = require('fs');
const path = require('path');

const dir = process.argv[2];
if (!dir) { console.error('usage: node load_clock_report.js <folder>'); process.exit(2); }
// [log name, label, battles the drive times]
const LAUNCHES = [['quick', 'Quick battle, first launch', 4], ['campaign', 'Campaign first battle', 1], ['second', 'Quick battle, second launch', 2]];
const GROUPS = ['scene load', 'fleet build', 'board and world', 'ship import', 'world finish', 'effects', 'UI', 'other'];
const s = (ms) => (ms == null ? '-' : (ms / 1000).toFixed(1));

const out = ['# Battle load: click to first order (issue 3010)', ''];
const rows = [];
let missing = 0;
for (const [name, label, want] of LAUNCHES) {
  const file = path.join(dir, name + '.jsonl');
  if (!fs.existsSync(file)) { out.push(`- ${label}: no log (the launch failed; see ${name}_console.txt)`); missing++; continue; }
  const lines = fs.readFileSync(file, 'utf8').split(/\r?\n/).filter(Boolean).map((l) => JSON.parse(l));
  if (lines.length !== want) { out.push(`- ${label}: ${lines.length} of ${want} battles timed (see ${name}_console.txt)`); missing++; }
  lines.forEach((r, i) => rows.push({ launch: label, which: i === 0 ? 'first' : 'repeat ' + i, r }));
}
out.push('Seconds. "Load" leaves out the player choosing a skill target (the drive skips it after half a second).', '');
out.push('| Launch | Battle | Click to first order | Load | Battle visible | ' + GROUPS.join(' | ') + ' | Top three stages |');
out.push('|' + ' --- |'.repeat(5 + GROUPS.length + 1));
const totals = {};
for (const { launch, which, r } of rows) {
  const g = r.groups_ms || {};
  const top = (r.top3 || []).map(([k, v]) => `${k} ${s(v)}`).join(', ');
  out.push(`| ${launch} | ${which} | ${s(r.total_ms)} | ${s(r.load_ms)} | ${s(r.cover_drop_ms)} | ` + GROUPS.map((k) => s(g[k])).join(' | ') + ` | ${top} |`);
  for (const [k, v] of Object.entries(r.stages_ms || {})) if (k !== 'picker_shown') totals[k] = (totals[k] || 0) + v;
}
const top3 = Object.entries(totals).sort((a, b) => b[1] - a[1]).slice(0, 3);
out.push('', 'Top three stages over every timed battle (summed): ' + top3.map(([k, v]) => `${k} ${s(v)} s`).join(', ') + '.');
out.push('', 'Stage names are battle.gd load phases or load_clock stamps; each stage runs from its stamp to the next.',
  'click: the click to the next stamp (on the map, the fleet\'s jump flight and the campaign\'s battle setup). scene_ready: the title or map cleared and the battle scene made.',
  'cover_drop: the battle on screen until it first takes an order. ships, fx_warmup and the other phases split "start" only on a windowed (sliced) load.');
fs.writeFileSync(path.join(dir, 'summary.md'), out.join('\n') + '\n');
console.log(out.join('\n'));
process.exit(missing ? 1 : 0);
