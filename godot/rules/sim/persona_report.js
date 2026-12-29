'use strict';

// Each input is one complete balance_sim -- run N stream. Pool across sharded seeds
// or personas, but never silently weight a duplicated campaign twice.
const fs = require('node:fs');
const count = n => Number.isSafeInteger(n) && n >= 0;
const object = value => value && typeof value === 'object' && !Array.isArray(value);
const text = value => typeof value === 'string' && value.length > 0;
const total = (rows, value) => rows.reduce((sum, row) => sum + value(row), 0);
const pct = (n, d) => d ? (100 * n / d).toFixed(1) + '%' : '-';
const sample = r => JSON.stringify([r.faction, r.admiral, r.seed]);
const outcomes = ['won', 'lost', 'bot_concession', 'timeout'];
const { parseArgs } = require('node:util');
const { ledgerError, isCounts, pilots: PILOTS, effReact, blastSummary, metricsError, metricsSummary } = require('./compare_trials');
const ENUMS = { persona: [PILOTS, 'baseline'], cohort: [['fresh', 'playtest_unlock'], 'fresh'], turn_mode: [['alternating', 'classic'], 'alternating'], difficulty: [['standard', 'veteran']] };
const streamOf = r => JSON.stringify([r.arm, r.cohort, r.turn_mode, r.bot_lock_react]);
const cellOf = r => JSON.stringify([r.cohort, r.turn_mode, r.bot_lock_react, r.bot_lock_react_effective, r.persona, r.difficulty]);
const reactTag = (req, eff) => req === eff ? (eff ? 'on' : 'off') : `${req ? 'on' : 'off'}->${eff ? 'on' : 'off'}`;
const seedRef = r => ({ arm: r.arm, faction: r.faction, admiral: r.admiral, seed: r.seed });
const isS3BossLoss = r => r.sim_metrics ? r.sim_metrics.s3_boss_loss : ((r.terminal_reason === 'lost' || r.terminal_reason === 'timeout') && r.sector === 3 && r.economy?.s3_boss != null);
const need = (ok, msg) => { if (!ok) throw Error(msg); };
const groupBy = (rows, fn) => [...rows.reduce((m, r) => { const k = fn(r); (m.get(k) || m.set(k, []).get(k)).push(r); return m; }, new Map()).entries()].sort((a, b) => a[0].localeCompare(b[0]));

function validate(r) {
  need(object(r) && [r.faction, r.admiral].every(text) && [1, 2, 3].includes(r.sector) && outcomes.includes(r.terminal_reason) && [r.seed, r.battles_fought, r.battle_timeouts, r.retreats].every(count) && r.battle_timeouts <= r.battles_fought, 'invalid campaign or engine error');
  need(!(r.terminal_reason === 'timeout' && (r.error === 'Campaign step limit reached.' || r.battle_timeouts === 0)), 'campaign step-limit timeout (800-step cap)');
  need(r.error === undefined, 'campaign error: ' + r.error);
  const norm = { ...r, arm: r.arm ?? 'single', bot_lock_react: r.bot_lock_react ?? false };
  need(r.arm !== null && r.bot_lock_react !== null && text(norm.arm) && typeof norm.bot_lock_react === 'boolean', 'invalid arm or bot_lock_react');
  for (const [k, [vals, def]] of Object.entries(ENUMS)) { const v = r[k] === undefined && def !== undefined ? def : r[k]; need(vals.includes(v), `invalid ${k} ${r[k]}`); norm[k] = v; }
  const eff = effReact(norm.persona, norm.bot_lock_react);
  need(r.bot_lock_react_effective === undefined || (typeof r.bot_lock_react_effective === 'boolean' && r.bot_lock_react_effective === eff), 'contradictory bot_lock_react_effective');
  norm.bot_lock_react_effective = eff;
  const le = r.economy !== undefined ? ledgerError(r.economy) : '';
  need(!le, 'unbalanced economy ledger: ' + le);
  for (const k of ['shop_buys', 'blast_stats']) need(r[k] === undefined || isCounts(r[k]), 'invalid ' + k);
  const hasDec = r.decisions !== undefined, hasPace = r.pace !== undefined, hasMet = r.sim_metrics !== undefined;
  need(hasDec === hasPace, 'decisions and pace must appear together');
  need(hasDec || hasMet, 'missing telemetry (use DECISION_LOG=1 or SIM_METRICS=1)');
  if (!hasDec) { const me = metricsError(r, r.sim_metrics, false); need(!me, me); return norm; }
  if (!object(r.pace) || !object(r.decisions) || !object(r.decisions.combat)) {
    throw Error('missing telemetry (use DECISION_LOG=1)');
  }
  const p = r.pace;
  if (![p.rounds, p.idle_rounds, p.positions, p.sheltered, p.unused_abilities].every(count) ||
      p.idle_rounds > p.rounds || p.sheltered > p.positions || r.battle_timeouts > r.battles_fought) {
    throw Error('invalid pacing counts');
  }
  for (const [group, options] of Object.entries(r.decisions)) {
    if (!object(options)) throw Error('invalid decision group ' + group);
    for (const [id, pair] of Object.entries(options)) {
      if (!Array.isArray(pair) || pair.length !== 2 || !pair.every(count) || !pair[0] || pair[1] > pair[0]) {
        throw Error('invalid [offered, chosen] for ' + group + '/' + id);
      }
    }
  }
  if (r.sim_metrics !== undefined) { const me = metricsError(r, r.sim_metrics, true); need(!me, me); }
  return norm;
}

function readLogs(paths, opts = {}) {
  const rows = new Map();
  let globalStream;
  for (const path of paths) {
    const log = fs.readFileSync(path === '-' ? 0 : path, 'utf8').replace(/^\uFEFF/, '');
    const before = rows.size;
    let expected, fileStream;
    for (const [i, line] of log.split(/\r?\n/).entries()) {
      try {
        if (/^(SCRIPT ERROR:|ERROR:|Balance sim:)/.test(line)) throw Error(line);
        if (line.startsWith('RUNS_COMPLETE')) {
          if (expected !== undefined || !/^RUNS_COMPLETE [1-9]\d*$/.test(line)) throw Error('bad or duplicate footer');
          expected = Number(line.slice('RUNS_COMPLETE '.length));
        } else if (line.startsWith('RUN ')) {
          if (expected !== undefined) throw Error('RUN after footer');
          const r = validate(JSON.parse(line.slice(4)));
          const sk = streamOf(r);
          need((fileStream ??= sk) === sk, `mixed stream settings in file: expected ${fileStream}, got ${sk}`);
          need(opts.partition || (globalStream ??= sk) === sk, `mixed stream settings: expected ${globalStream}, got ${sk}`);
          const key = JSON.stringify([r.arm, r.cohort, r.turn_mode, r.bot_lock_react, r.bot_lock_react_effective, r.persona, r.difficulty, sample(r)]);
          if (rows.has(key)) throw Error('duplicate campaign ' + key);
          rows.set(key, r);
        }
      } catch (err) {
        throw Error(path + ':' + (i + 1) + ' ' + err.message);
      }
    }
    if (rows.size - before !== expected) throw Error(path + ' missing or mismatched RUNS_COMPLETE count');
  }
  return [...rows.values()];
}

function summarize(rows) {
  const n = rows.length, battles = total(rows, r => r.battles_fought), cnt = fn => rows.filter(fn).length, wins = cnt(r => r.terminal_reason === 'won'), s3_boss = cnt(isS3BossLoss);
  const losses = [1, 2, 3].map(s => cnt(r => r.terminal_reason === 'lost' && r.sector === s && !(s === 3 && isS3BossLoss(r))));
  const concessions = cnt(r => r.terminal_reason === 'bot_concession'), terminal_timeouts = cnt(r => r.terminal_reason === 'timeout' && !isS3BossLoss(r));
  const hasMet = rows.every(r => r.sim_metrics !== undefined), hasPace = rows.every(r => r.pace !== undefined), hasShop = rows.every(r => r.shop_buys !== undefined);
  const rounds_total = hasMet ? total(rows, r => total(r.sim_metrics.battle_rounds, x => x)) : hasPace ? total(rows, r => r.pace.rounds) : null;
  const idle_rounds = hasMet ? total(rows, r => r.sim_metrics.idle_rounds) : hasPace ? total(rows, r => r.pace.idle_rounds) : null;
  const mk_bought = hasShop ? total(rows, r => r.shop_buys.mk ?? 0) : null;
  return { n, wins, rate: wins / n, losses, s3_boss, concessions, terminal_timeouts, other: concessions + terminal_timeouts, battles,
    retreats: total(rows, r => r.retreats), timeouts: total(rows, r => r.battle_timeouts), rounds_total, rounds: rounds_total !== null && battles ? rounds_total / battles : null,
    idle_rounds, idle: idle_rounds !== null && rounds_total ? idle_rounds / rounds_total : null, mk_bought, mk_bought_mean: mk_bought !== null ? mk_bought / n : null,
    purchases_mean: hasShop ? total(rows, r => Object.values(r.shop_buys).reduce((a, b) => a + b, 0)) / n : null,
    dips: hasMet ? total(rows, r => r.sim_metrics.sub35_dips) : null, dipped_runs: hasMet ? cnt(r => r.sim_metrics.sub35_dips > 0) : null,
    keystones: hasMet ? cnt(r => r.sim_metrics.keystone !== null) : null, keystones_ii: hasMet ? cnt(r => r.sim_metrics.keystone_ii) : null,
    metrics: hasMet ? metricsSummary(rows) : null, blast: rows.every(r => r.blast_stats !== undefined) ? blastSummary(rows) : null,
    shelter: hasPace ? pct(total(rows, r => r.pace.sheltered), total(rows, r => r.pace.positions)) : 'N/A', unused: hasPace ? total(rows, r => r.pace.unused_abilities) : null };
}

function table(header, lines, markdown = false) {
  if (markdown) { console.log('| ' + header.join(' | ') + ' |\n|' + ' --- |'.repeat(header.length)); for (const row of lines) console.log('| ' + row.join(' | ') + ' |'); return; }
  const widths = header.map((h, col) => lines.reduce((w, row) => Math.max(w, String(row[col]).length), h.length));
  for (const row of [header, ...lines]) {
    console.log(row.map((cell, i) => String(cell).padEnd(widths[i])).join('  ').trimEnd());
  }
}

function analyze(rows) {
  const streams = [], outlier_flags = [], insufficient_n = [];
  const flag = (name, severity, extra) => outlier_flags.push({ flag: name, severity, ...extra });
  const thin = (check, extra) => insufficient_n.push({ code: 'INSUFFICIENT_N', check, ...extra });
  const checkRate = (name, field, groups, minN, ctx) => groups.forEach(([val, list]) => {
    const w = list.filter(r => r.terminal_reason === 'won').length;
    if (list.length < minN) thin(name, { ...ctx, [field]: val, n: list.length, min_n: minN });
    else if (w * 100 > list.length * (ctx.cell.difficulty === 'standard' ? 85 : 65)) flag(name, 'HIGH', { ...ctx, [field]: val, wins: w, denom: list.length, seeds: list.map(seedRef) });
  });
  for (const [, sRows] of groupBy(rows, streamOf)) {
    const s0 = sRows[0], stream = { arm: s0.arm, cohort: s0.cohort, turn_mode: s0.turn_mode, bot_lock_react: s0.bot_lock_react }, cells = [], by_faction = [], gradients = [];
    for (const [, cRows] of groupBy(sRows, cellOf)) {
      const c0 = cRows[0], sum = summarize(cRows), cell = { cohort: c0.cohort, turn_mode: c0.turn_mode, bot_lock_react: c0.bot_lock_react, bot_lock_react_effective: c0.bot_lock_react_effective, persona: c0.persona, difficulty: c0.difficulty }, ctx = { stream, cell };
      cells.push({ cell, summary: sum, convergence: cRows.every(r => r.decisions !== undefined) ? convergence(cRows) : null });
      const facGroups = groupBy(cRows, r => r.faction), combos = new Map();
      facGroups.forEach(([fac, fRows]) => by_faction.push({ cell, faction: fac, summary: summarize(fRows) }));
      checkRate('FACTION_OVERPOWERED', 'faction', facGroups, 4, ctx);
      checkRate('ADMIRAL_OVERPOWERED', 'admiral', groupBy(cRows, r => r.admiral), 4, ctx);
      cRows.forEach(r => r.sim_metrics && new Set([...r.sim_metrics.duos, ...(r.sim_metrics.keystone ? [r.sim_metrics.keystone] : []), ...r.sim_metrics.boss_relics]).forEach(id => (combos.get(id) || combos.set(id, []).get(id)).push(r)));
      checkRate('COMBO_OUTLIER', 'combo', [...combos.entries()].sort((a, b) => a[0].localeCompare(b[0])), 5, ctx);
      const toRuns = cRows.filter(r => r.battle_timeouts > 0), capRuns = cRows.filter(r => r.battle_timeouts === 0 && (r.sim_metrics?.max_battle_rounds ?? 0) >= 30);
      if (toRuns.length) flag('TURN_CAP_STALEMATE', 'HIGH', { ...ctx, reason: 'battle_timeout', timeouts: total(toRuns, r => r.battle_timeouts), denom: cRows.length, seeds: toRuns.map(seedRef) });
      if (capRuns.length) flag('TURN_CAP_STALEMATE', 'WARN', { ...ctx, reason: 'round_30_finish', count: capRuns.length, denom: cRows.length, seeds: capRuns.map(seedRef) });
      if (cell.persona === 'novice' && cell.difficulty === 'standard') {
        if (sum.n < 6) thin('NOVICE_FREE_WIN', { ...ctx, n: sum.n, min_n: 6 });
        else if (sum.wins * 100 >= sum.n * 30) flag('NOVICE_FREE_WIN', sum.wins * 100 > sum.n * 40 ? 'HIGH' : 'WARN', { ...ctx, wins: sum.wins, denom: sum.n, seeds: cRows.map(seedRef) });
      }
      const bRows = cRows.filter(r => r.blast_stats !== undefined), allyC = r => (r.blast_stats.cancel_wing ?? 0) + (r.blast_stats.cancel_escort ?? 0), cRuns = bRows.filter(r => allyC(r) > 0);
      if (cRuns.length) flag('BLAST_ALLY_CANCEL', 'HIGH', { ...ctx, arm: stream.arm, cancels: total(cRuns, allyC), denom: bRows.length, seeds: cRuns.map(seedRef) });
      if (cell.persona === 'econ_spend' && sum.dips !== null && sum.metrics.comeback_wins === 0) {
        if (sum.dips >= 10) flag('ECON_STARVATION', 'INFO', { ...ctx, reason: 'no_comeback_wins', dips: sum.dips, denom: sum.n, seeds: cRows.map(seedRef) });
        else if (sum.dips > 0) thin('ECON_STARVATION', { ...ctx, dips: sum.dips, min_dips: 10 });
      }
      if (cell.persona === 'minmax' && sum.mk_bought !== null && sum.mk_bought < sum.n) flag('ECON_STARVATION', 'INFO', { ...ctx, reason: 'low_mk_bought', mk_bought: sum.mk_bought, denom: sum.n, seeds: cRows.map(seedRef) });
    }
    for (const [diff, dRows] of groupBy(sRows, r => r.difficulty)) {
      const kiteRows = dRows.filter(r => r.persona === 'kite'), kPair = kiteRows.length ? matched(dRows, ['baseline', 'kite']) : null;
      if (kiteRows.length) {
        const kSum = summarize(kiteRows), [b, k] = kPair || [], reasons = [
          (kSum.metrics?.p95_battle_rounds ?? 0) >= 18 && 'p95>=18',
          kPair && b.rounds_total !== null && k.rounds_total !== null && b.battles > 0 && k.battles > 0 && BigInt(k.rounds_total) * BigInt(b.battles) * 100n > BigInt(b.rounds_total) * BigInt(k.battles) * 135n && 'mean>1.35x_baseline',
          kPair && b.rounds_total > 0 && k.rounds_total > 0 && (BigInt(k.idle_rounds) * BigInt(b.rounds_total) - BigInt(b.idle_rounds) * BigInt(k.rounds_total)) * 100n > BigInt(k.rounds_total) * BigInt(b.rounds_total) * 15n && 'idle>baseline+15pp',
        ].filter(Boolean);
        if (reasons.length) flag('KITE_STALL_EXPLOIT', 'MEDIUM', { stream, difficulty: diff, reasons, p95: kSum.metrics?.p95_battle_rounds ?? null, denom: kiteRows.length, seeds: kiteRows.map(seedRef) });
      }
      for (const [aId, bId, fail, desc] of [['novice', 'baseline', (a, b) => a.wins >= b.wins, 'novice>=baseline'], ['baseline', 'minmax', (a, b) => a.wins >= b.wins, 'baseline>=minmax'], ['econ_hoard', 'econ_spend', (a, b) => (a.wins - b.wins) * 100 > a.n * 15, 'econ_hoard>econ_spend+15pp']]) {
        const pair = matched(dRows, [aId, bId]);
        if (!pair) continue;
        if (pair[0].n < 6) thin('SKILL_GRADIENT_BROKEN', { stream, difficulty: diff, pair: desc, n: pair[0].n, min_n: 6 });
        else if (fail(pair[0], pair[1])) flag('SKILL_GRADIENT_BROKEN', 'MEDIUM', { stream, difficulty: diff, pair: desc, wins: [pair[0].wins, pair[1].wins], denom: pair[0].n, seeds: dRows.filter(r => r.persona === aId || r.persona === bId).map(seedRef) });
      }
      gradients.push(...gradient(dRows, diff));
    }
    streams.push({ stream, cells, by_faction, gradients });
  }
  return { streams, outlier_flags, insufficient_n };
}

function convergence(rows) {
  const options = new Map();
  for (const row of rows) {
    for (const [group, counts] of Object.entries(row.decisions)) {
      for (const [id, [offered, chosen]] of Object.entries(counts)) {
        const key = JSON.stringify([group, id]);
        if (!options.has(key)) options.set(key, { group, id, offered: 0, chosen: 0 });
        const item = options.get(key);
        item.offered += offered;
        item.chosen += chosen;
      }
    }
  }
  return [...options.values()].map(o => ({
    ...o, flag: o.chosen * 100 > o.offered * 85 ? 'AUTO' : o.chosen * 100 < o.offered * 5 ? 'DEAD' : '',
  })).sort((a, b) => a.group.localeCompare(b.group) || b.offered - a.offered || a.id.localeCompare(b.id));
}

// Compare only identical faction/admiral/seed sets. A partial matrix must not
// make different starting fleets look like a skill or pacing effect.
function matched(rows, pilots) {
  const groups = pilots.map(id => rows.filter(r => (r.persona ?? 'baseline') === id));
  const keys = groups.map(group => group.map(sample).sort().join('\n'));
  return keys[0] && keys.every(k => k === keys[0]) ? groups.map(summarize) : null;
}

function gradient(level, difficulty) {
  const out = [['novice', 'casual', 'baseline'], ['novice', 'casual', 'tactician'], ['novice', 'baseline', 'minmax']].map(pilots => {
    const g = matched(level, pilots), label = `${difficulty} ${pilots.join(' < ')}`;
    return g ? `${label} ${g[0].wins < g[1].wins && g[1].wins < g[2].wins ? 'PASS' : 'FLAG'} ${g.map(s => pct(s.wins, s.n)).join(' / ')} (n=${g[0].n} each)` : `${label} N/A (missing or unmatched runs)`;
  });
  for (const pilot of ['turtle', 'shark', 'kite']) {
    const g = matched(level, ['baseline', pilot]), label = `${difficulty} ${pilot} pacing vs baseline`;
    if (!g) { out.push(`${label} N/A (missing or unmatched runs)`); continue; }
    const [b, t] = g, flags = [b.rounds !== null && t.rounds !== null && t.rounds > b.rounds * 1.25 && 'long fights', b.idle !== null && t.idle !== null && t.idle > b.idle + 0.15 && 'stalling',
      t.timeouts > b.timeouts && 'extra timeouts', t.retreats >= b.retreats + t.n && 'repeated retreats', (t.wins - b.wins) * 100 > t.n * 10 && 'win advantage'].filter(Boolean);
    out.push(`${label} ${flags.length ? 'FLAG ' + flags.join(', ') : 'OK'}`);
  }
  return out;
}

const fmt = (v, d = 2, u = '') => v === null || v === undefined ? 'N/A' : Number(v).toFixed(d) + u;
const cellRow = (c, fac, s) => [c.persona, c.difficulty, fac, c.cohort, c.turn_mode, reactTag(c.bot_lock_react, c.bot_lock_react_effective),
  s.n, pct(s.wins, s.n), `${s.losses.join('/')}/${s.s3_boss}`, `${s.concessions}/${s.terminal_timeouts}`, s.battles,
  `${fmt(s.rounds)}/${s.metrics?.p95_battle_rounds ?? 'N/A'}/${s.metrics?.max_battle_rounds ?? 'N/A'}`, s.idle === null ? 'N/A' : pct(s.idle, 1),
  fmt(s.metrics?.kited_pct, 1, '%'), fmt(s.metrics?.hull_loss_per_battle, 1), s.timeouts, `${fmt(s.mk_bought_mean, 1)}/${fmt(s.purchases_mean, 1)}`,
  s.metrics ? `${fmt(s.metrics.mk2_plus_mean, 1)}/${fmt(s.metrics.mk3_plus_mean, 1)}` : 'N/A', s.metrics ? `${fmt(s.metrics.duos_mean, 1)}d/${s.keystones}k/${fmt(s.metrics.boss_relics_mean, 1)}b` : 'N/A',
  fmt(s.blast?.dodge_rate_pct, 1, '%'), s.dipped_runs === null ? 'N/A' : `${s.metrics.comeback_wins}/${s.dipped_runs} (${fmt(s.metrics.comeback_rate_pct, 1, '%')})`];

function report(res, { markdown = false, json = false } = {}) {
  if (json) return console.log(JSON.stringify(res, null, 2));
  const cols = ['Persona', 'Diff', 'Faction', 'Cohort', 'Mode', 'React', 'Runs', 'Win', 'S1/S2/S3/S3B', 'Conc/TO', 'Fights', 'Rds m/p95/max', 'Idle', 'Kite', 'Hull/F', 'TO', 'Mk/Buys', 'Mk2+/3+', 'Builds', 'BlastDodge', 'Comebacks'];
  const head = (label, lvl = '####') => console.log(markdown ? `\n${lvl} ${label}` : `\n${label}`);
  for (const st of res.streams) {
    head(`Stream arm=${st.stream.arm} cohort=${st.stream.cohort} mode=${st.stream.turn_mode} react_req=${st.stream.bot_lock_react ? 'on' : 'off'}`, '###');
    table(cols, st.cells.map(c => cellRow(c.cell, 'all', c.summary)), markdown);
    head('By faction');
    table(cols, st.by_faction.map(f => cellRow(f.cell, f.faction, f.summary)), markdown);
    head('Skill Gradient Check and pacing (descriptive only)');
    st.gradients.forEach(line => console.log(line));
    head('Decision Convergence Table. Auto-picks >85%, dead/ignored <5%. * means fewer than 10 offers.');
    const withConv = st.cells.filter(c => c.convergence !== null);
    if (!withConv.length) console.log('N/A (no decision logs)');
    for (const c of withConv) {
      console.log(`Cell ${c.cell.persona}/${c.cell.difficulty}/${reactTag(c.cell.bot_lock_react, c.cell.bot_lock_react_effective)}`);
      for (const t of [1, 10]) { const s = c.convergence.filter(o => o.offered >= t); console.log(t === 1 ? 'All offers' : '10+ offers', '|', s.length, 'options,', s.filter(o => o.flag === 'AUTO').length, 'AUTO,', s.filter(o => o.flag === 'DEAD').length, 'DEAD'); }
      table(['Decision', 'Option', 'Picked', 'Offered', 'Rate', 'Flag'], c.convergence.map(o => [o.group, o.id, o.chosen, o.offered, pct(o.chosen, o.offered), o.flag + (o.offered < 10 ? '*' : '')]), markdown);
    }
  }
  head('Outlier Flags', '###');
  if (!res.outlier_flags.length) console.log('None');
  res.outlier_flags.forEach(f => console.log('OUTLIER_FLAG ' + JSON.stringify(f)));
  if (res.insufficient_n.length) console.log(`INSUFFICIENT_N ${res.insufficient_n.length} undersized check(s)`);
}

if (require.main === module) {
  try {
    const { values, positionals: paths } = parseArgs({ args: process.argv.slice(2), allowPositionals: true, options: { partition: { type: 'boolean' }, markdown: { type: 'boolean' }, json: { type: 'boolean' }, 'fail-on-flag': { type: 'boolean' } } });
    need(!(values.markdown && values.json), 'choose at most one of --markdown or --json');
    need(paths.length || !process.stdin.isTTY, 'Usage: node persona_report.js [--partition] [--markdown|--json] [--fail-on-flag] <log> [more logs...]');
    const res = analyze(readLogs(paths.length ? paths : ['-'], values));
    report(res, values);
    if (values['fail-on-flag'] && res.outlier_flags.some(f => f.severity === 'HIGH')) process.exitCode = 2;
  } catch (err) {
    console.error('Persona report: ' + err.message);
    process.exitCode = 1;
  }
}

module.exports = { readLogs, convergence, matched, analyze };
