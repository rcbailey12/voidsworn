// Issue 3055 (Neon FIX FIRST on pc-out-3055r1): combat.md from OPUS3055_COMBAT.bat's two launches of the combat drive
// (load_clock_drive.gd "combat": battles A, B, A fought by the AI), one with the battle stage off, one with it on.
// node stage_combat_report.js <job out folder>   (reads combat_nostage\ and combat_stage\)
// Fails when a launch did not fight all three battles, logged a script error, showed debris plates on the title, or when
// the stage-on launch logs more exit leak lines than the stage-off one (Neon: 11 with the stage on, 0 without, before
// the fix). The pictures are listed in pairs for the look; judging them is Neon's.
'use strict';
const fs = require('fs');
const path = require('path');

const root = process.argv[2];
if (!root) { console.error('usage: node stage_combat_report.js <job out folder>'); process.exit(2); }
const LEAK = /leaked at exit|were never freed|still in use at exit|RIDs? of type .* (?:was|were) leaked|ObjectDB instances (?:were )?leaked/i;
const out = ['# Kept battle stage through combat: A, B, A, stage off and on (issue 3055)', ''];
const fails = [];
const runs = {};
for (const side of ['nostage', 'stage']) {
  const dir = path.join(root, 'combat_' + side);
  const con = path.join(dir, 'combat_console.txt');
  const r = { combat: [], errors: 0, leaks: [], plates: [], pics: [] };
  runs[side] = r;
  if (!fs.existsSync(con)) { fails.push(`${side}: no combat_console.txt`); continue; }
  for (const line of fs.readFileSync(con, 'utf8').split(/\r?\n/)) {
    if (line.includes('[loadclock] combat ')) r.combat.push(line.replace(/^.*\[loadclock\] combat /, ''));
    if (/SCRIPT ERROR|\[loadclock\] FAIL/.test(line)) r.errors++;
    if (LEAK.test(line)) r.leaks.push(line.trim());
    if (line.includes('[loadclock] soak ')) {
      try { r.plates.push(JSON.parse(line.replace(/^.*\[loadclock\] soak /, '')).stage_plates_shown || 0); } catch (e) { /* a cut line */ }
    }
  }
  r.pics = fs.existsSync(dir) ? fs.readdirSync(dir).filter((f) => f.endsWith('.png')).sort() : [];
  if (r.combat.length !== 3) fails.push(`${side}: ${r.combat.length} of 3 battles fought (see combat_${side}\\combat_console.txt)`);
  if (r.errors) fails.push(`${side}: ${r.errors} script error or drive FAIL lines`);
  if (r.plates.some((n) => n > 0)) fails.push(`${side}: debris plates shown on the title (${r.plates.join(', ')})`);
}
if (runs.stage && runs.nostage && runs.stage.leaks.length > runs.nostage.leaks.length) {
  fails.push(`exit leak lines: ${runs.stage.leaks.length} with the stage on, ${runs.nostage.leaks.length} with it off`);
}
out.push(fails.length ? '**FAIL**' : '**PASS: all three battles fought both ways, no script error, no plate on the title, no extra exit leak with the stage on**', '');
for (const f of fails) out.push('- ' + f);
for (const side of ['nostage', 'stage']) {
  const r = runs[side];
  if (!r) continue;
  out.push('', `## Stage ${side === 'stage' ? 'on' : 'off'}`, '');
  for (const c of r.combat) out.push('- ' + c);
  out.push(`- exit leak lines: ${r.leaks.length}`);
  for (const l of r.leaks.slice(0, 12)) out.push('  - `' + l + '`');
}
const names = new Set([...(runs.stage ? runs.stage.pics : []), ...(runs.nostage ? runs.nostage.pics : [])]);
if (names.size) {
  out.push('', '## Picture pairs (stage off | stage on)', '');
  for (const n of [...names].sort()) {
    const a = runs.nostage && runs.nostage.pics.includes(n) ? 'combat_nostage\\' + n : '(none)';
    const b = runs.stage && runs.stage.pics.includes(n) ? 'combat_stage\\' + n : '(none)';
    out.push(`- ${n}: ${a} | ${b}`);
  }
}
fs.writeFileSync(path.join(root, 'combat.md'), out.join('\n') + '\n');
console.log(out.join('\n'));
process.exit(fails.length ? 1 : 0);
