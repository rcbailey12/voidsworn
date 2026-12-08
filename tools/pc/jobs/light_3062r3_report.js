'use strict';
// Issue 3062 run 3: summary.md for OPUS3062R3_LIGHT.bat. Usage: node light_3062r3_report.js <out folder> <head sha> <control sha>
// Every expected picture and number must exist: a missing one makes the verdict INCOMPLETE. A hulk row over 1.5x control
// or a 3020 box at 3% or more makes it FAIL and the exit code 1 (run 4). Hulk rows PASS when head's
// dark share (max RGB at most 4) is within 1.5x of control's (Neon r2 FIX FIRST, Board's run 3 brief).
const fs = require('fs');
const path = require('path');

const [out, head, control] = process.argv.slice(2);
if (!out) { console.error('usage: light_3062r3_report.js <out> <head> <control>'); process.exit(2); }
const read = (p) => { try { return fs.readFileSync(p, 'utf8'); } catch { return ''; } };
const has = (p) => { try { return fs.statSync(p).size > 0; } catch { return false; } };
const missing = [];
const L = [`# 3062 run 3 (LIGHT3062R3): head ${(head || '').slice(0, 8)} vs control ${(control || '').slice(0, 8)}`, ''];
L.push('Stage: PC look, not yet Neon-reviewed. GPU claims as the job bat set them (no timing steps).', '');

const rcs = read(path.join(out, 'returns.txt')).split(/\r?\n/).filter(Boolean);
const bad = rcs.filter((l) => !/ rc=0$/.test(l.trim()));
L.push('## Step returns', '', rcs.length ? '```\n' + rcs.join('\n') + '\n```' : 'No returns recorded.', '');
L.push(bad.length ? `Nonzero: ${bad.length} step(s).` : 'Every step returned 0.', '');

const probeTxt = read(path.join(out, 'head', 'probe.txt'));
const probe = probeTxt.split(/\r?\n/).filter((l) => /^(dead-star|open map|no landmark|planet)|^\s+(key|fill|front)|FAIL|landmark light probe:/.test(l));
L.push('## Landmark probe (head): the fill never comes from under the board', '', probe.length ? '```\n' + probe.join('\n') + '\n```' : 'No probe output.', '');
if (!/landmark light probe: PASS/.test(probeTxt)) missing.push('head probe PASS line');

// Neon r2's dark derelict boxes: max RGB <= 4 share, head vs control
function boxes(side) {
  const found = {};
  for (const f of ['hulk_boxes_corsair.txt', 'hulk_boxes_voidsworn.txt', 'hulk_boxes_wf1.txt']) {
    for (const l of read(path.join(out, side, f)).split(/\r?\n/)) {
      const m = /^BLACK_BOX (\S+) ([\d.]+) (\d+)\/(\d+)/.exec(l.trim());
      if (m) found[m[1]] = { pct: parseFloat(m[2]), px: `${m[3]}/${m[4]}` };
    }
  }
  return found;
}
const HULKS = [['HK_corsair_hulk', '17.23% vs 7.24%'], ['HK_corsair_aft', '22.25% vs 12.70%'], ['HK_voidsworn_hulk', '12.56% vs 3.48%'], ['WF1_left_hulk', '13.85% vs 3.50%']];
const hc = boxes('control');
const hh = boxes('head');
let hulkFail = 0;
L.push('## Dark derelicts at camera 26 (Neon r2 boxes, max RGB at most 4), target head within 1.5x of control', '',
  '| box | r2 head vs control | control | head | ratio | within 1.5x |', '|---|---|---|---|---|---|');
for (const [box, r2] of HULKS) {
  const c = hc[box];
  const h = hh[box];
  if (!c) missing.push(`control hulk box ${box}`);
  if (!h) missing.push(`head hulk box ${box}`);
  const ratio = c && h ? (c.pct > 0 ? h.pct / c.pct : (h.pct > 0 ? Infinity : 1)) : null;
  const ok = ratio !== null && ratio <= 1.5;
  if (ratio !== null && !ok) hulkFail += 1;
  L.push(`| ${box} | ${r2} | ${c ? `${c.pct.toFixed(2)}% (${c.px})` : 'MISSING'} | ${h ? `${h.pct.toFixed(2)}% (${h.px})` : 'MISSING'} | ${ratio === null ? '' : ratio.toFixed(2) + 'x'} | ${ratio === null ? '' : (ok ? 'yes' : 'NO')} |`);
}
L.push('');

// Issue 3020's five boxes (the front fill changed energy and spec): pure-black share, target under about 3%
const B20 = ['C14s_23_nozzle_cone', 'C14s_23_fluted_nozzle_core', 'O1_37_upper_left_overhang_fold', 'O1_37_lower_right_metal_groove', 'O1_37_upper_right_bay'];
function b20(side) {
  const found = {};
  for (const f of ['black_boxes_C14s_23.txt', 'black_boxes_O1_37.txt']) {
    for (const l of read(path.join(out, side, f)).split(/\r?\n/)) {
      const m = /^BLACK_BOX (\S+) ([\d.]+) (\d+)\/(\d+)/.exec(l.trim());
      if (m) found[m[1]] = { pct: parseFloat(m[2]), px: `${m[3]}/${m[4]}` };
    }
  }
  return found;
}
const bc = b20('control');
const bh = b20('head');
L.push('## Issue 3020 boxes (world sky, camera 26, pure black, target under about 3%)', '', '| box | control | head | head under 3% |', '|---|---|---|---|');
for (const box of B20) {
  const c = bc[box];
  const h = bh[box];
  if (!c) missing.push(`control black box ${box}`);
  if (!h) missing.push(`head black box ${box}`);
  L.push(`| ${box} | ${c ? `${c.pct.toFixed(2)}% (${c.px})` : 'MISSING'} | ${h ? `${h.pct.toFixed(2)}% (${h.px})` : 'MISSING'} | ${h ? (h.pct < 3 ? 'yes' : 'NO') : ''} |`);
}
L.push('');

function rows(title, list) {
  L.push(`## ${title}`, '', '| picture | control | head |', '|---|---|---|');
  for (const rel of list) {
    const cells = ['control', 'head'].map((s) => { const p = `${s}/${rel}`; if (has(path.join(out, p))) return p; missing.push(p); return 'MISSING'; });
    L.push(`| ${path.basename(rel)} | ${cells.join(' | ')} |`);
  }
  L.push('');
}
let cfg = null;
try { cfg = JSON.parse(read(path.join(out, 'look_moments_3062.json'))); } catch { missing.push('look_moments_3062.json'); }
if (cfg) rows('Look bench: landmark light, cameras 170 and 26', cfg.rows.flatMap((r) => cfg.cameras.map((c) => `look_light/moments/${r.id}__c${c}.png`)));
const props = [];
for (const item of ['ST1_teaching_3hex', 'ST2_big_19hex', 'ST3_hole_1hex', 'ST4_hole_19hex', 'ST5_hole_37hex', 'HK_corsair', 'HK_voidsworn', 'HK_hegemony', 'HH1_hole_19hex', 'WF1_wreck_field']) {
  for (const cam of [170, 26]) props.push(`props/props/${item}_new__c${cam}.png`);
}
props.push('props/props/HK0_graveyard_new__c170.png');
rows('Stations, hulks and the wreck field (look_bench --part props)', props);

const dec = read(path.join(out, 'head', 'decal_diff.txt')).split(/\r?\n/).find((l) => /^PANE_DIFF station_cylinder /.test(l.trim())) || '';
const dm = /mean ([\d.]+) over5 (\d+)\/(\d+) max (\d+)/.exec(dec);
L.push('## DECALS on station_T2 (head, off left vs on right, station cylinder box 200..420 x 75..235)', '');
if (!dm) { missing.push('head decal_diff.txt'); L.push('No measurement.', ''); }
else L.push(`Mean difference ${dm[1]}, ${dm[2]} of ${dm[3]} pixels differ by more than 5, max ${dm[4]} (r2: mean 0.000, 0 px). ${parseInt(dm[2], 10) > 0 ? 'The mark shows.' : 'NO visible mark.'}`, '');
for (const s of ['1779_station_T2.png', '1779_asteroid.png']) if (!has(path.join(out, 'head', 'postfx', 'DECALS', s))) missing.push(`head/postfx/DECALS/${s}`);

const fails = [];
for (const f of ['control/look_light.txt', 'head/look_light.txt', 'control/props.txt', 'head/props.txt', 'control/fleet_c26.txt', 'head/fleet_c26.txt', 'head/postfx_DECALS.txt']) {
  for (const l of read(path.join(out, f)).split(/\r?\n/)) if (/LOOK_BENCH (FAIL|CODE MISMATCH)|SCRIPT ERROR/.test(l)) fails.push(`${f}: ${l.trim()}`);
}
L.push('## Bench failures', '', fails.length ? fails.map((f) => `- ${f}`).join('\n') : 'None logged.', '');

// Issue 3062 run 4 (Board brief item 3): a hulk row over 1.5x control, or a 3020 box at 3% or more, is a FAIL, never COMPLETE
let box20Fail = 0;
for (const box of B20) if (bh[box] && bh[box].pct >= 3) box20Fail += 1;
const verdict = missing.length ? 'INCOMPLETE' : (bad.length || fails.length ? 'FAILED' : (hulkFail || box20Fail ? 'FAIL' : 'COMPLETE'));
L.splice(2, 0, `**Verdict: ${verdict}**${missing.length ? ` (${missing.length} missing: ${missing.slice(0, 12).join('; ')}${missing.length > 12 ? '; ...' : ''})` : ''}. Hulk rows over 1.5x control: ${hulkFail}. Issue 3020 boxes at 3% or more: ${box20Fail}.`, '');
fs.writeFileSync(path.join(out, 'summary.md'), L.join('\n'));
console.log(`summary.md written: ${verdict}, ${missing.length} missing, ${bad.length} nonzero returns, ${fails.length} bench failures, ${hulkFail} hulk rows over 1.5x`);
process.exit(verdict === 'COMPLETE' ? 0 : 1);
