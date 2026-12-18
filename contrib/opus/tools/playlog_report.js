#!/usr/bin/env node
'use strict';
const fs = require('node:fs');
const path = require('node:path');

const number = x => typeof x === 'number' && Number.isFinite(x);
const fmt = (x, digits = 2) => number(x) ? x.toFixed(digits) : 'not logged';
const safe = x => String(x ?? 'not logged').replace(/[^\x20-\x7e]/g, '?').replace(/\|/g, '\\|');
const auto = a => ['nothing_left', 'rules'].includes(a.end);
// R590 (issue 4070): logs from before Wave 3.2 name factions by the old ids (voidsworn, corsair, ...); newer logs use the
// game ids. Both read as the game id, so one faction never splits into two rows.
let facIds = null;
const canonFac = fac => {
  if (typeof fac !== 'string') return fac;
  if (!facIds) {
    try { facIds = JSON.parse(fs.readFileSync(path.join(__dirname, '../../../godot/rules/data/faction_ids.json'), 'utf8')).legacy_to_new || {}; }
    catch { facIds = {}; }
  }
  return facIds[fac] || fac;
};
const limitations = [
  'Faction means enemy faction. Player faction is not in battle files.',
  'Screen contents, remaining actions at end, and failed fire attempts with no target in arc are not logged.',
  'Plans, targets, inspections and cancels are counts, without timing or contents. Plan changes cannot be reconstructed.',
  'Enemy time is an aggregate per round, not individual enemy turn lengths.',
  'No-action think_ms is time until close, not time to a first action. Think-time totals and rankings exclude these waits.',
  'Auto-end means end=nothing_left or rules; brace is reported separately. Several cancels means at least 3.',
  'Campaign battle_play entries lack battle metadata and a unique battle ID. Campaign entries are used only when no battle files exist; otherwise the save is context only, to avoid guessing matches or double counting.',
  'Campaign keeps only 600 events and removes activations from battle_play entries older than the newest 40.'
];

function readJson(file) {
  return JSON.parse(fs.readFileSync(file, 'utf8').replace(/^\uFEFF/, ''), (_, v) => {
    if (typeof v === 'string' && /^#d:[0-9a-f]{16}$/i.test(v)) {
      return Buffer.from(v.slice(3), 'hex').readDoubleBE();
    }
    return v;
  });
}

function load(folder, campaignFile, explicitCampaign = false) {
  const warnings = [];
  let names = [];
  try { names = fs.readdirSync(folder).filter(n => /^battle_.*\.json$/i.test(n)).sort(); }
  catch (e) { if (e.code !== 'ENOENT') throw e; warnings.push('Battle log folder not found: ' + folder); }
  const battles = names.map(n => ({ source: n, log: readJson(path.join(folder, n)) }));
  let campaign;
  if (fs.existsSync(campaignFile)) campaign = readJson(campaignFile);
  else if (explicitCampaign) throw new Error('Campaign save not found: ' + campaignFile);
  const events = Array.isArray(campaign?.tel) ? campaign.tel : [];
  if (!battles.length) {
    let start = null;
    for (const e of events) {
      if (e.ev === 'run_start' || e.ev === 'run_end') start = null;
      if (e.ev === 'battle_start') start = e;
      if (e.ev === 'battle_play') {
        battles.push({ source: 'campaign battle_play t=' + e.t, log: { ...e,
          battle: { enemy: canonFac(start?.fac), obj: typeof start?.obj === 'object' ? start.obj?.type : start?.obj } } });
        start = null;
      }
      if (e.ev === 'battle_end') start = null;
    }
  }
  return { battles, warnings, campaignEvents: events.length, campaignTips: events.filter(e => e.ev === 'teaching_tip'), events };
}

// Job 7 step 11: median XP per run per line from the run_xp events the campaign writes to its play log.
// A line is an admiral's lineage. Each run records the flown line's full payout and every benched line of the
// same faction with its shadow share, so a line's median is over the runs where it was in that faction.
function median(values) {
  const sorted = values.slice().sort((a, b) => a - b), n = sorted.length;
  return n ? (sorted[Math.floor((n - 1) / 2)] + sorted[Math.floor(n / 2)]) / 2 : null;
}
function lineXPSummary(events) {
  const runs = (events || []).filter(e => e && e.ev === 'run_xp'), rows = new Map();
  for (const e of runs) {
    for (const line of (Array.isArray(e.lines) ? e.lines : [])) {
      if (!line || typeof line.id !== 'string') continue;
      const xp = number(line.xp) ? line.xp : 0;
      let row = rows.get(line.id);
      if (!row) { row = { id: line.id, fac: typeof e.fac === 'string' ? canonFac(e.fac) : '', runs: 0, flown: 0, shadow: 0, total: 0, values: [] }; rows.set(line.id, row); }
      row.runs++; row.total += xp; row.values.push(xp);
      if (line.id === e.admiral) row.flown++; else row.shadow++;
      if (!row.fac && typeof e.fac === 'string') row.fac = canonFac(e.fac);
    }
  }
  const lines = [...rows.values()].map(r => ({ id: r.id, fac: r.fac, runs: r.runs, flown: r.flown, shadow: r.shadow,
    total: Math.round(r.total * 100) / 100, mean: r.runs ? r.total / r.runs : null, median: median(r.values) }))
    .sort((a, b) => a.fac.localeCompare(b.fac) || a.id.localeCompare(b.id));
  return { runs: runs.length, lines };
}
// Job 7 step 11 reads Nemesis rates from the #122 counters in run_end; it keeps no Nemesis counter of its own.
// Escape rate: share of finished runs with at least one escape. Compounding rate: share of compounding counter
// entries above zero at run end (the Chorus fed counter today).
// R589 (issue 4069): Godot writes the record as run_end "hunter"; saves from before Wave 3 keep "nem". Read either.
const hunterRecord = e => (e.hunter && typeof e.hunter === 'object') ? e.hunter : (e.nem && typeof e.nem === 'object') ? e.nem : null;
function nemesisRates(events) {
  const rows = (events || []).filter(e => e && e.ev === 'run_end' && hunterRecord(e));
  let escapes = 0, escapeRuns = 0, compoundRuns = 0, compoundActive = 0, compoundTotal = 0;
  for (const e of rows) {
    const h = hunterRecord(e);
    const esc = number(h.escapes) ? h.escapes : 0;
    escapes += esc; if (esc > 0) escapeRuns++;
    const comp = h.compound && typeof h.compound === 'object' ? h.compound : {};
    for (const fac of Object.keys(comp)) {
      const n = number(comp[fac]) ? comp[fac] : 0;
      compoundRuns++; compoundTotal += n; if (n > 0) compoundActive++;
    }
  }
  return { runs: rows.length, escapes, escapeRuns, escapeRate: rows.length ? escapeRuns / rows.length : null,
    compoundRuns, compoundActive, compoundRate: compoundRuns ? compoundActive / compoundRuns : null,
    compoundMean: compoundRuns ? compoundTotal / compoundRuns : null };
}
function runTelemetry(events) {
  const xp = lineXPSummary(events), nz = nemesisRates(events);
  const out = ['## Run telemetry (progression step 11)', '', `Finished runs with XP telemetry: ${xp.runs}.`];
  if (xp.lines.length) {
    out.push('', '| Line | Faction | Runs | Flown | Shadow | Median XP per run | Mean XP per run |', '| --- | --- | --- | --- | --- | --- | --- |');
    for (const r of xp.lines) out.push(`| ${safe(r.id)} | ${safe(r.fac)} | ${r.runs} | ${r.flown} | ${r.shadow} | ${fmt(r.median)} | ${fmt(r.mean)} |`);
  } else out.push('', 'No run_xp events in this save (older saves do not contain them).');
  out.push('', '### Nemesis counters (read from issue #122)', '');
  if (nz.runs) out.push(`Runs with a Nemesis record: ${nz.runs}. Escapes: ${nz.escapes}. Escape rate: ${fmt(nz.escapeRate * 100)}% of runs (${nz.escapeRuns} runs with at least one escape).`,
    `Compounding counter entries: ${nz.compoundRuns}; above zero: ${nz.compoundActive}${nz.compoundRuns ? ' (' + fmt(nz.compoundRate * 100) + '%)' : ''}. Mean counter: ${fmt(nz.compoundMean)}.`);
  else out.push('No run_end Nemesis record in this save.');
  out.push('', 'These are read from the #122 counters; this report keeps no Nemesis counter of its own.', '');
  return out;
}

function report({ battles, warnings = [], campaignEvents = 0, campaignTips = [], events = [] }) {
  const out = ['# Battle play report', '', '## Overview', '',
    'Battles played: ' + battles.length + '. Campaign events available: ' + campaignEvents + '.', '',
    '| Battle | Enemy faction | Objective | Result | Rounds | Real minutes |',
    '| --- | --- | --- | --- | --- | --- |'];
  const thinks = [], hesitations = [];
  let activations = 0, automatic = 0, cancels = 0, covered = 0;
  battles.forEach(({ source, log: b }, i) => {
    out.push(`| ${i + 1}: ${safe(source)} | ${safe(canonFac(b.battle?.enemy))} | ${safe(b.battle?.obj)} | ${safe(b.result)} | ${safe(b.rounds)} | ${fmt(number(b.secs) ? b.secs / 60 : null)} |`);
  });
  battles.forEach(({ source, log: b }, i) => {
    out.push('', `## Battle ${i + 1}: ${safe(source)}`, '');
    if (!Array.isArray(b.acts)) out.push('Activation details not retained.');
    else {
      covered++;
      out.push('| Round | Ship | Selected by | Think seconds | Actions (seconds after selection) | End | Cancels | Plans / targets / inspections |',
        '| --- | --- | --- | --- | --- | --- | --- | --- |');
      for (const a of b.acts) {
        const acts = Array.isArray(a.acts) ? a.acts : [];
        activations++; automatic += Number(auto(a)); cancels += number(a.cancels) ? a.cancels : 0;
        if (acts.length && number(a.think_ms)) {
          thinks.push(a.think_ms);
          hesitations.push({ a, battle: i + 1 });
        }
        const actions = acts.map(e => {
          const details = Object.entries(e).filter(([k]) => !['k', 'at'].includes(k)).map(([k, v]) => `${safe(k)}=${safe(v)}`).join(', ');
          return `${safe(e.k)} @ ${fmt(number(e.at) ? e.at / 1000 : null)}s${details ? ' (' + details + ')' : ''}`;
        }).join('; ') || (String(a.end).endsWith('_pass') ? 'pass' : 'no action recorded');
        const end = auto(a) ? 'auto-end (' + a.end + ')' : a.end;
        out.push(`| ${safe(a.r)} | ${safe(a.name || a.ship)} [${safe(a.ship)}] | ${safe(a.how)} | ${fmt(number(a.think_ms) ? a.think_ms / 1000 : null)}${acts.length ? '' : ' (until close)'} | ${actions} | ${safe(end)} | ${safe(a.cancels)} | ${safe(a.plans)} / ${safe(a.targets)} / ${safe(a.inspects)} |`);
      }
    }
    const enemy = Object.entries(b.enemy_s || {});
    out.push('', 'Enemy time per round: ' + (enemy.length ? enemy.map(([r, s]) => `round ${safe(r)}: ${fmt(s)}s`).join('; ') : 'not logged') + '.',
      'Enemy hurries: ' + safe(b.hurries) + '.');
  });
  const tips = [...battles.flatMap(({ log: b }, i) => (b.tips || []).map(e => ({ ...e, place: `Battle ${i + 1}, round ${safe(e.r)}, ${safe(e.activation)}` }))),
    ...campaignTips.map(e => ({ ...e, place: e.screen || 'campaign' }))];
  out.push('', '## Teaching cards', '');
  const counts = { show: 0, dismiss: 0, retire: 0 };
  for (const e of tips) if (Object.hasOwn(counts, e.k)) counts[e.k]++;
  out.push(`Shows: ${counts.show}; dismissals: ${counts.dismiss}; action retirements: ${counts.retire}.`, '');
  if (tips.length) {
    out.push('| Location | Event | Card | Reason | Time |', '| --- | --- | --- | --- | --- |');
    for (const e of tips) out.push(`| ${safe(e.place)} | ${safe(e.k)} | ${safe(e.id)} | ${safe(e.why || '')} | ${number(e.at) ? fmt(e.at / 1000) + 's in battle' : number(e.t) ? safe(e.t) + 'ms timestamp' : 'not logged'} |`);
  } else out.push('No teaching-card events recorded (older logs do not contain them).');
  out.push('', '## Where Ryan hesitated', '');
  hesitations.sort((x, y) => y.a.think_ms - x.a.think_ms).slice(0, 10).forEach(({ a, battle }, i) => {
    out.push(`${i + 1}. Battle ${battle}, round ${safe(a.r)}, ${safe(a.name || a.ship)} [${safe(a.ship)}]: ${fmt(a.think_ms / 1000)}s; first action ${safe(a.acts[0].k)}. Screen: not logged.`);
  });
  if (!hesitations.length) out.push('No timed first actions recorded.');
  out.push('', '## Possible confusion', '');
  let flags = 0;
  battles.forEach(({ log: b }, i) => (b.acts || []).forEach(a => {
    if (a.cancels >= 3) { flags++; out.push(`- Battle ${i + 1}, round ${safe(a.r)}, ${safe(a.name || a.ship)}: ${a.cancels} cancels; ${safe(a.plans)} move previews and ${safe(a.targets)} targets. This is a review cue, not proof of confusion.`); }
  }));
  if (!flags) out.push('No activations with at least 3 cancels.');
  out.push('Unused actions and no-target-in-arc fire attempts: not logged.', '', '## Totals', '');
  const sorted = thinks.slice().sort((a, b) => a - b), n = sorted.length;
  const median = n ? (sorted[Math.floor((n - 1) / 2)] + sorted[Math.floor(n / 2)]) / 2 : null;
  out.push(`- Activations: ${activations}; battles with activation details: ${covered}/${battles.length}.`,
    `- Timed first actions: ${n}. Average think time: ${fmt(n ? thinks.reduce((a, b) => a + b, 0) / n / 1000 : null)}s. Median: ${fmt(n ? median / 1000 : null)}s.`,
    `- Auto-ended ships (activation share): ${automatic}/${activations} (${activations ? fmt(automatic / activations * 100) + '%' : 'not logged'}).`,
    `- Cancels: ${cancels}; average per battle with activation details: ${fmt(covered ? cancels / covered : null)}.`);
  battles.forEach(({ log: b }, i) => out.push(`- Battle ${i + 1} cancels: ${Array.isArray(b.acts) ? b.acts.reduce((s, a) => s + (number(a.cancels) ? a.cancels : 0), 0) : 'not retained'}.`));
  out.push(...runTelemetry(events));
  out.push('', '## Format limits and definitions', '', ...limitations.map(s => '- ' + s), ...warnings.map(s => '- Warning: ' + safe(s)), '');
  return out.join('\n');
}

function main(args) {
  const positional = []; let output;
  for (let i = 0; i < args.length; i++) {
    if (args[i] === '--out') { output = args[++i]; if (!output) throw new Error('--out requires a file'); }
    else if (args[i].startsWith('--')) throw new Error('Unknown option: ' + args[i]);
    else positional.push(args[i]);
  }
  if (positional.length > 2) throw new Error('Usage: node playlog_report.js [log-folder] [campaign-save] [--out report.md]');
  const base = path.join(process.env.APPDATA || path.join(process.env.USERPROFILE || '', 'AppData', 'Roaming'), 'Godot', 'app_userdata', 'Voidsworn');
  const result = report(load(positional[0] || path.join(base, 'play_logs'), positional[1] || path.join(base, 'voidsworn_campaign.json'), !!positional[1]));
  if (output) fs.writeFileSync(output, result, 'utf8');
  process.stdout.write(result);
}
module.exports = { load, report, readJson, lineXPSummary, nemesisRates };
if (require.main === module) {
  try { main(process.argv.slice(2)); } catch (e) { console.error('playlog_report: ' + e.message); process.exitCode = 1; }
}
