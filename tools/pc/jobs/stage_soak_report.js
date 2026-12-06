// Issue 3055 (Artoo on PR 3079): soak.md from a kept-stage soak launch (load_clock_drive.gd quick:N with the stage on).
// node stage_soak_report.js <folder> <log name> <battles>
// Pass or fail is only whether the soak finished: N timed battles in <name>.jsonl, N + 1 rows in <name>_soak.jsonl
// (one before each battle and one after the last return to the title), and the last row showing the stage was used for
// N battles. The leak numbers (nodes, orphans, stager keys, RAM, video memory) are measurements for the Board to judge
// against issue 3055's abandon bars; the report marks a rise from the row after battle 1 to the last row, nothing more.
'use strict';
const fs = require('fs');
const path = require('path');

const [dir, name, wantArg] = process.argv.slice(2);
const want = parseInt(wantArg, 10);
if (!dir || !name || !(want > 0)) { console.error('usage: node stage_soak_report.js <folder> <log name> <battles>'); process.exit(2); }
const read = (f) => (fs.existsSync(f) ? fs.readFileSync(f, 'utf8').split(/\r?\n/).filter(Boolean).map((l) => JSON.parse(l)) : null);
const battles = read(path.join(dir, name + '.jsonl'));
const rows = read(path.join(dir, name + '_soak.jsonl'));
const out = [`# Kept battle stage soak, ${want} Quick battles (issue 3055)`, ''];
const fails = [];
if (!battles) fails.push(`no ${name}.jsonl: the launch timed no battle (see ${name}_console.txt)`);
else if (battles.length !== want) fails.push(`${battles.length} of ${want} battles timed`);
if (!rows) fails.push(`no ${name}_soak.jsonl`);
else {
  if (rows.length !== want + 1) fails.push(`${rows.length} soak rows, want ${want + 1} (one before each battle and one after the last)`);
  rows.forEach((r, i) => { if (r.before_battle !== i + 1) fails.push(`soak row ${i + 1} is before battle ${r.before_battle}`); });
  const last = rows[rows.length - 1];
  if (last && last.stage_battles !== want) fails.push(`the last row shows ${last ? last.stage_battles : 0} battles on the kept stage, want ${want}`);
}
out.push(fails.length ? '**FAIL: the soak did not finish**' : `**PASS: ${want} battles finished on one kept stage**`, '');
for (const f of fails) out.push('- ' + f);
if (rows && rows.length) {
  const cols = ['nodes', 'orphans', 'objects', 'resources', 'stager_keys', 'stage_plates_shown', 'ram_mb', 'vram_mb', 'tex_mb', 'buf_mb', 'stage_nodes', 'stage_battles'];
  out.push('', 'Measurements, taken on the title before each battle (row 1 is before any battle):', '');
  out.push('| Before battle | ' + cols.join(' | ') + ' |', '|' + ' --- |'.repeat(cols.length + 1));
  for (const r of rows) out.push(`| ${r.before_battle} | ` + cols.map((c) => (r[c] == null ? '-' : r[c])).join(' | ') + ' |');
  if (rows.length >= 3) {
    const a = rows[1];
    const z = rows[rows.length - 1];
    out.push('', 'From the row after battle 1 to the last row:', '');
    for (const c of ['nodes', 'orphans', 'objects', 'resources', 'stager_keys', 'ram_mb', 'vram_mb']) {
      if (a[c] == null || z[c] == null) continue;
      const d = Math.round((z[c] - a[c]) * 10) / 10;
      out.push(`- ${c}: ${a[c]} to ${z[c]} (${d > 0 ? 'rose ' + d : d < 0 ? 'fell ' + -d : 'flat'})`);
    }
  }
}
if (battles && battles.length) {
  out.push('', 'Click to first order per battle (s): ' + battles.map((b) => (b.total_ms / 1000).toFixed(1)).join(', '));
}
const shots = fs.readdirSync(dir).filter((f) => f.startsWith(name + '_b') && f.endsWith('.png'));
if (shots.length) out.push('', 'Pictures for the battle 1 vs later comparison: ' + shots.sort().join(', '));
fs.writeFileSync(path.join(dir, name + '.md'), out.join('\n') + '\n');
console.log(out.join('\n'));
process.exit(fails.length ? 1 : 0);
