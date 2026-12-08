'use strict';
// Issue 3062: summary.md for OPUS3062_LIGHT.bat. Usage: node light_3062_report.js <out folder> <head sha> <control sha>
// Every expected row must exist on both sides: a missing picture or timing mode makes the verdict INCOMPLETE.
const fs = require('fs');
const path = require('path');

const [out, head, control] = process.argv.slice(2);
if (!out) { console.error('usage: light_3062_report.js <out> <head> <control>'); process.exit(2); }
const read = (p) => { try { return fs.readFileSync(p, 'utf8'); } catch { return ''; } };
const has = (p) => { try { return fs.statSync(p).size > 0; } catch { return false; } };
const missing = [];
const L = [`# 3062 landmark light, post effects, gas wisps: head ${(head || '').slice(0, 8)} vs control ${(control || '').slice(0, 8)}`, ''];
L.push('Stage: PC look, not yet Neon-reviewed. Everything ran with PC_GPU_MODE=solo.', '');

// Every step's return code, as the bat recorded it.
const rcs = read(path.join(out, 'returns.txt')).split(/\r?\n/).filter(Boolean);
const bad = rcs.filter((l) => !/ rc=0$/.test(l.trim()));
L.push('## Step returns', '', rcs.length ? '```\n' + rcs.join('\n') + '\n```' : 'No returns recorded.', '');
L.push(bad.length ? `Nonzero: ${bad.length} step(s).` : 'Every step returned 0.', '');

const probe = read(path.join(out, 'head', 'probe.txt')).split(/\r?\n/).filter((l) => /^(dead-star|open map|no landmark|planet)|^\s+(key|fill|rim|disc|plus)|FAIL|landmark light probe:/.test(l));
L.push('## Landmark probe (head)', '', probe.length ? '```\n' + probe.join('\n') + '\n```' : 'No probe output (see head/probe.txt).', '');
if (!/landmark light probe: PASS/.test(read(path.join(out, 'head', 'probe.txt')))) missing.push('head probe PASS line');

function rowsTable(title, file, sides) {
  let cfg;
  try { cfg = JSON.parse(read(path.join(out, file))); } catch { missing.push(`${file} (rows file)`); L.push(`## ${title}`, '', `No ${file}.`, ''); return; }
  L.push(`## ${title}`, '', `| row and camera | ${sides.join(' | ')} |`, `|---|${sides.map(() => '---').join('|')}|`);
  for (const row of cfg.rows) {
    for (const cam of cfg.cameras) {
      const name = `${row.id}__c${cam}.png`;
      const cells = sides.map((s) => {
        const rel = `${s}/look_${file.includes('gas') ? 'gas' : 'light'}/moments/${name}`;
        if (has(path.join(out, rel))) return rel;
        missing.push(rel);
        return 'MISSING';
      });
      L.push(`| ${name} | ${cells.join(' | ')} |`);
    }
  }
  L.push('');
}
rowsTable('Look bench: landmark light (bench/look_moments_3062.json), cameras 170 and 26', 'look_moments_3062.json', ['control', 'head']);
rowsTable('Look bench: gas over hulls (bench/look_moments_3062_gas.json)', 'look_moments_3062_gas.json', ['control', 'head_wisps_off', 'head_wisps_on']);

// Issue 3020's last five Neon boxes (pc-out-3020r5 neon_boxes.txt), world sky, camera 26: pure-black (#000000) share.
// Target (Board): under about 3 percent. Run 5 c497eb5e numbers are shown for reference.
const BOXES = [
  ['C14s_23_nozzle_cone', '14.64%'], ['C14s_23_fluted_nozzle_core', '21.42%'], ['O1_37_upper_left_overhang_fold', '9.11%'],
  ['O1_37_lower_right_metal_groove', '7.31%'], ['O1_37_upper_right_bay', '5.29%'],
];
function boxes(side) {
  const found = {};
  for (const f of ['black_boxes_C14s_23.txt', 'black_boxes_O1_37.txt']) {
    for (const l of read(path.join(out, side, f)).split(/\r?\n/)) {
      const m = /^BLACK_BOX (\S+) ([\d.]+) (\d+)\/(\d+)/.exec(l.trim());
      if (m) found[m[1]] = { pct: parseFloat(m[2]), px: `${m[3]}/${m[4]}` };
    }
  }
  return found;
}
const bc = boxes('control');
const bh = boxes('head');
L.push('## Pure-black share in the five Neon boxes (world sky, camera 26, target under about 3%)', '',
  '| box | 3020 run 5 | control (main) | head | head under 3% |', '|---|---|---|---|---|');
for (const [box, r5] of BOXES) {
  const c = bc[box];
  const h = bh[box];
  if (!c) missing.push(`control black box ${box}`);
  if (!h) missing.push(`head black box ${box}`);
  L.push(`| ${box} | ${r5} | ${c ? `${c.pct.toFixed(2)}% (${c.px})` : 'MISSING'} | ${h ? `${h.pct.toFixed(2)}% (${h.px})` : 'MISSING'} | ${h ? (h.pct < 3 ? 'yes' : 'NO') : ''} |`);
}
L.push('');

// Ryan's shot 8 (station_T2 black blotches, Neon blocker 8): the station items at cameras 170 and 26, control vs head.
L.push('## station_T2 (Ryan shot 8): look_bench --part props, control vs head', '', '| item and camera | control | head |', '|---|---|---|');
for (const item of ['ST1_teaching_3hex', 'ST2_big_19hex', 'ST3_hole_1hex', 'ST4_hole_19hex', 'ST5_hole_37hex']) {
  for (const cam of [170, 26]) {
    const name = `${item}_new__c${cam}.png`;
    const cells = ['control', 'head'].map((side) => {
      const rel = `${side}/props/props/${name}`;
      if (has(path.join(out, rel))) return rel;
      missing.push(rel);
      return 'MISSING';
    });
    L.push(`| ${name} | ${cells.join(' | ')} |`);
  }
}
L.push('');

// Post effects: each effect alone, after side vs before side (battle_post_fx_bench --treat).
const STILLS = ['dead_star_lens', 'ssr_ithar', 'ssr_deathless', 'ssr_chorus', 'capital_death', 'station_T2', 'asteroid', 'flagship_podium'];
const EFFECTS = ['LUT', 'DOF', 'SSR', 'SHOCKWAVE', 'LENSING', 'DECALS', 'WISPS'];
L.push('## Post effects, each on (right) vs off (left), head', '', '| effect | sheets | status |', '|---|---|---|');
for (const fx of EFFECTS) {
  const dir = path.join(out, 'head', 'postfx', fx);
  const got = fs.existsSync(dir) ? fs.readdirSync(dir).filter((f) => f.endsWith('.png')) : [];
  const want = STILLS.map((s) => `1779_${s}.png`);
  const lost = want.filter((w) => !got.includes(w));
  if (fx === 'LUT' && !got.some((f) => f.startsWith('1779_c170_'))) lost.push('1779_c170_<region>.png');
  lost.forEach((f) => missing.push(`head/postfx/${fx}/${f}`));
  L.push(`| ${fx}${['LENSING', 'DECALS', 'WISPS'].includes(fx) ? ' (opt in, Ryan picks)' : ''} | head/postfx/${fx}/ (${got.length}) | ${lost.length ? 'MISSING ' + lost.join(', ') : 'all sheets'} |`);
}
L.push('');

// Solo GPU timing per effect and per lifted render cap (R555, R556: measure then raise; targets 12.5 ms and 16 GB).
L.push('## Solo GPU timing per effect and per lifted cap (head, camera 170, dead-star fixture)', '');
let timing = null;
try { timing = JSON.parse(read(path.join(out, 'head', 'timing', '1779_timing.json'))); } catch { /* reported below */ }
const MODES = ['ssr', 'well', 'shock', 'lut', 'dof', 'decals', 'wisps', 'ssr_all', 'ssr_64', 'pearl_free', 'atlas_8192', 'defaults'];
const name = {
  ssr: 'SSR (ithar, deathless, 32 steps)', well: 'LENSING', shock: 'SHOCKWAVE (core window)', lut: 'LUT', dof: 'DOF',
  decals: 'DECALS', wisps: 'gas WISPS', ssr_all: 'cap: SSR on every faction (look.gd SSR_HULLS)',
  ssr_64: 'cap: SSR at 64 steps (look.gd MAX_SSR_STEPS)', pearl_free: 'cap: pearl glow uncapped (look.gd pearl_glow_cap)',
  atlas_8192: 'cap: sun shadow atlas 8192 (battle.gd 4096)', defaults: 'every approved effect on together (POST_FX_APPROVED)',
};
if (!timing) { missing.push('head/timing/1779_timing.json'); L.push('No timing report.', ''); }
else {
  const t = timing.targets || { frame_ms: 12.5, vram_mb: 16384 };
  L.push(`GPU: ${timing.gpu}. These are the viewport's GPU render times only, not total frame time: "under" means GPU render p95`,
    `at or under ${t.frame_ms} ms and measured video memory at or under ${t.vram_mb} MB. Total frame time with the chosen settings`,
    'comes from the #3087 slice stress run. The shock row uses its core window for every column.', '');
  L.push(`| mode | what | GPU render p50 ms | GPU render p95 ms | delta p50 vs baseline ms | VRAM MB | GPU render p95 vs ${t.frame_ms} ms (not total frame time) | VRAM vs ${t.vram_mb} MB |`,
    '|---|---|---|---|---|---|---|---|');
  for (const m of ['baseline_a', ...MODES, 'baseline_b']) {
    const s = timing.modes && timing.modes[m];
    if (!s) { missing.push(`timing mode ${m}`); L.push(`| ${m} | ${name[m] || 'baseline'} | MISSING | | | | | |`); continue; }
    const w = m === 'shock' ? s.core : s.all;
    const vram = typeof s.vram_mb === 'number' && Number.isFinite(s.vram_mb) && s.vram_mb > 0 ? s.vram_mb : null;
    const gpu = w.p95_ms <= t.frame_ms ? 'under' : 'OVER';
    const mem = vram === null ? 'not measured' : (vram <= t.vram_mb ? 'under' : 'OVER');
    L.push(`| ${m} | ${name[m] || 'baseline'} | ${w.p50_ms.toFixed(2)} | ${w.p95_ms.toFixed(2)} | ${s.delta_p50_ms === undefined ? '' : s.delta_p50_ms.toFixed(2)} | ${vram === null ? 'not measured' : vram.toFixed(0)} | ${gpu} | ${mem} |`);
  }
  L.push('');
}

const fails = [];
for (const f of ['control/look_light.txt', 'head/look_light.txt', 'control/look_gas.txt', 'head/look_gas_off.txt', 'head/look_gas_on.txt', 'control/props.txt', 'head/props.txt', 'control/fleet_c26.txt', 'head/fleet_c26.txt']) {
  for (const l of read(path.join(out, f)).split(/\r?\n/)) if (/LOOK_BENCH (FAIL|CODE MISMATCH)|SCRIPT ERROR/.test(l)) fails.push(`${f}: ${l.trim()}`);
}
L.push('## Bench failures', '', fails.length ? fails.map((f) => `- ${f}`).join('\n') : 'None logged.', '');

const verdict = missing.length ? 'INCOMPLETE' : (bad.length || fails.length ? 'FAILED' : 'COMPLETE');
L.splice(2, 0, `**Verdict: ${verdict}**${missing.length ? ` (${missing.length} missing: ${missing.slice(0, 12).join('; ')}${missing.length > 12 ? '; ...' : ''})` : ''}`, '');
fs.writeFileSync(path.join(out, 'summary.md'), L.join('\n'));
console.log(`summary.md written: ${verdict}, ${missing.length} missing, ${bad.length} nonzero returns, ${fails.length} bench failures`);
process.exit(verdict === 'COMPLETE' ? 0 : 1);
