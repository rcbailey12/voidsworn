// Issue 1641: Eclipse has no green anywhere (Ryan, Nov 21). Godot rules print the Eclipse revive, reclaim and phase
// callouts in Eclipse violet, the sRGB form of godot/fx/faction_looks.json deathless.weapon, and keep green for every
// other faction. Checks Godot rules.gd, faction_looks.json, and the battle.gd "Risen" float.
'use strict';
const fs = require('fs'), path = require('path');
const ROOT = path.resolve(__dirname, '..', '..', '..');
const read = f => fs.readFileSync(path.join(ROOT, f), 'utf8');
const GD = read('godot/rules/rules.gd'), BGD = read('godot/scenes/battle/battle.gd');
let pass = 0, fail = 0;
function check(name, fn) {
  try {
    const r = fn();
    if (r === false) throw new Error('returned false');
    pass++;
    console.log('ok    ' + name);
  } catch (e) {
    fail++;
    console.log('FAIL  ' + name + ': ' + (e && e.message));
  }
}

const looks = JSON.parse(read('godot/fx/faction_looks.json'));
const srgb = c => (c <= 0.0031308 ? 12.92 * c : 1.055 * Math.pow(c, 1 / 2.4) - 0.055);
const want = '#' + looks.deathless.weapon.map(c => Math.round(srgb(c) * 255).toString(16).padStart(2, '0')).join('');
// Issue 1649: Godot replaced Phase shift with Fold skip.
const GD_CALLOUTS = ['Reassembled', 'Rebuilding', 'Reassembling: rises next round', 'Fold skip'];

check('Godot ECL_VIOLET is faction_looks deathless.weapon in sRGB (' + want + ')', () => new RegExp('const ECL_VIOLET := "' + want + '"').test(GD));
// R590: the Godot rule names Eclipse by its game id (eclipse).
check('Godot eclCol gives Eclipse violet and other factions green', () => /func eclCol\(u\) -> String: return ECL_VIOLET if u != null and String\(u\.get\("fac", ""\)\) == "eclipse" else "#7dff9b"/.test(GD));
for (const w of GD_CALLOUTS) {
  check('Godot: "' + w.trim() + '" uses eclCol, never a fixed green', () => {
    const lines = GD.split('\n').filter(l => l.includes('"' + w + '"'));
    return lines.length > 0 && lines.every(l => /eclCol\(/.test(l) && !new RegExp('"' + w.replace(/[.*+?^${}()|[\]\\]/g, '\\$&') + '", "#7dff9b"').test(l));
  });
}
check('reclaim "+N hull" uses eclCol in Godot rules', () => /flt\(t, "\+" \+ ns\(h\) \+ " hull", eclCol\(t\), -24\)/.test(GD));
check('"Restarts" (generic revive) stays green in Godot rules', () => /"Restarts", "#7dff9b"/.test(GD));
check('battle.gd "Risen" float is Eclipse violet', () => BGD.includes('_float(e["unit"], "Risen", Color("' + want + '")'));
console.log(`\neclipse violet 1641: ${pass} ok, ${fail} failed`);
process.exit(fail ? 1 : 0);
