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

function validate(r) {
  if (!object(r) || ![r.persona, r.faction, r.difficulty, r.admiral].every(text) ||
      ![1, 2, 3].includes(r.sector) || !outcomes.includes(r.terminal_reason) ||
      ![r.seed, r.battles_fought, r.battle_timeouts, r.retreats].every(count)) {
    throw Error('invalid campaign or engine error');
  }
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
}

function readLogs(paths) {
  const rows = new Map();
  for (const path of paths) {
    const log = fs.readFileSync(path === '-' ? 0 : path, 'utf8').replace(/^\uFEFF/, '');
    const before = rows.size;
    let expected;
    for (const [i, line] of log.split(/\r?\n/).entries()) {
      try {
        if (/^(SCRIPT ERROR:|ERROR:|Balance sim:)/.test(line)) throw Error(line);
        if (line.startsWith('RUNS_COMPLETE')) {
          if (expected !== undefined || !/^RUNS_COMPLETE [1-9]\d*$/.test(line)) throw Error('bad or duplicate footer');
          expected = Number(line.slice('RUNS_COMPLETE '.length));
        } else if (line.startsWith('RUN ')) {
          if (expected !== undefined) throw Error('RUN after footer');
          const r = JSON.parse(line.slice(4));
          validate(r);
          const key = JSON.stringify([r.persona, r.difficulty, sample(r)]);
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
  const battles = total(rows, r => r.battles_fought);
  const rounds = total(rows, r => r.pace.rounds);
  const wins = rows.filter(r => r.terminal_reason === 'won').length;
  const losses = [1, 2, 3].map(s => rows.filter(r => r.terminal_reason === 'lost' && r.sector === s).length);
  return {
    n: rows.length, wins, rate: wins / rows.length, losses,
    other: rows.length - wins - total(losses, x => x), battles,
    rounds: rounds / Math.max(1, battles), idle: total(rows, r => r.pace.idle_rounds) / Math.max(1, rounds),
    shelter: pct(total(rows, r => r.pace.sheltered), total(rows, r => r.pace.positions)),
    retreats: total(rows, r => r.retreats), timeouts: total(rows, r => r.battle_timeouts),
    unused: total(rows, r => r.pace.unused_abilities),
  };
}

function table(header, lines) {
  const widths = header.map((h, col) => lines.reduce((w, row) => Math.max(w, String(row[col]).length), h.length));
  for (const row of [header, ...lines]) {
    console.log(row.map((cell, i) => String(cell).padEnd(widths[i])).join('  ').trimEnd());
  }
}

function results(rows, byFaction) {
  const cells = new Map();
  for (const r of rows) {
    const key = [r.persona, r.difficulty, byFaction ? r.faction : 'all'].join(' ');
    if (!cells.has(key)) cells.set(key, []);
    cells.get(key).push(r);
  }
  const lines = [...cells.keys()].sort().map(key => {
    const s = summarize(cells.get(key));
    return [...key.split(' '), s.n, pct(s.wins, s.n), ...s.losses, s.other, s.battles, s.rounds.toFixed(2),
      s.retreats, s.timeouts, pct(s.idle, 1), s.shelter, s.unused];
  });
  table(['Persona', 'Difficulty', 'Faction', 'Runs', 'Win', 'S1', 'S2', 'S3', 'Other', 'Fights', 'Rds/F',
    'Ret', 'TO', 'Idle', 'Safe', 'Unused'], lines);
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
  const groups = pilots.map(id => rows.filter(r => r.persona === id));
  const keys = groups.map(group => group.map(sample).sort().join('\n'));
  return keys[0] && keys.every(k => k === keys[0]) ? groups.map(summarize) : null;
}

function gradient(rows) {
  for (const difficulty of [...new Set(rows.map(r => r.difficulty))].sort()) {
    const level = rows.filter(r => r.difficulty === difficulty);
    for (const expert of ['baseline', 'tactician']) {
      const pilots = ['novice', 'casual', expert];
      const group = matched(level, pilots);
      const label = difficulty + ' ' + pilots.join(' < ');
      if (!group) {
        console.log(label, 'N/A (missing or unmatched runs)');
        continue;
      }
      const [a, b, c] = group;
      console.log(label, a.rate < b.rate && b.rate < c.rate ? 'PASS' : 'FLAG',
        group.map(s => pct(s.wins, s.n)).join(' / '), '(n=' + a.n + ' each)');
    }
    for (const pilot of ['turtle', 'shark']) {
      const group = matched(level, ['baseline', pilot]);
      const label = difficulty + ' ' + pilot + ' pacing vs baseline';
      if (!group) {
        console.log(label, 'N/A (missing or unmatched runs)');
        continue;
      }
      const [base, test] = group;
      const flags = [];
      if (test.rounds > base.rounds * 1.25) flags.push('long fights');
      if (test.idle > base.idle + 0.15) flags.push('stalling');
      if (test.timeouts > base.timeouts) flags.push('extra timeouts');
      if (test.retreats >= base.retreats + test.n) flags.push('repeated retreats');
      if (test.rate > base.rate + 0.10) flags.push('win advantage');
      console.log(label, flags.length ? 'FLAG ' + flags.join(', ') : 'OK');
    }
  }
}

function report(rows) {
  console.log('Persona x Difficulty. S1/S2/S3 count losses. Other counts concessions and terminal timeouts.');
  console.log('Ret and TO count retreats and battle timeouts. Idle is rounds without pilot fire. Safe is edge or cover.');
  results(rows, false);
  console.log('\nBy faction');
  results(rows, true);
  console.log('\nSkill Gradient Check and pacing (descriptive only)');
  gradient(rows);
  const items = convergence(rows);
  console.log('\nDecision Convergence Table. Auto-picks >85%, dead/ignored <5%. * means fewer than 10 offers.');
  for (const threshold of [1, 10]) {
    const set = items.filter(o => o.offered >= threshold);
    const label = threshold === 1 ? 'All offers' : '10+ offers';
    console.log(label, '|', set.length, 'options,', set.filter(o => o.flag === 'AUTO').length,
      'AUTO,', set.filter(o => o.flag === 'DEAD').length, 'DEAD');
  }
  table(['Decision', 'Option', 'Picked', 'Offered', 'Rate', 'Flag'], items.map(o =>
    [o.group, o.id, o.chosen, o.offered, pct(o.chosen, o.offered), o.flag + (o.offered < 10 ? '*' : '')]));
}

if (require.main === module) {
  try {
    const paths = process.argv.slice(2);
    if (!paths.length && process.stdin.isTTY) throw Error('Usage: node persona_report.js <log> [more logs...]');
    report(readLogs(paths.length ? paths : ['-']));
  } catch (err) {
    console.error('Persona report: ' + err.message);
    process.exitCode = 1;
  }
}

module.exports = { readLogs, convergence, matched };
