'use strict';

const fs = require('node:fs');
const outcomes = ['completed_win', 'completed_loss', 'bot_concession', 'timeout', 'engine_error'];
const metrics = {
  win_pp: row => row.terminal_reason === 'completed_win' ? 100 : 0,
  timeout_pp: row => row.terminal_reason === 'timeout' ? 100 : 0,
  bot_concession_pp: row => row.terminal_reason === 'bot_concession' ? 100 : 0,
  rounds: row => row.rounds,
  hull_pp: row => row.hull * 100,
  lost: row => row.lost,
};
// Logs from before issue 4161 lack these counts. They are compared only when every row of both arms has them.
const enemyMaps = ['enemy_abilities_fired', 'enemy_ai', 'blast_stats'];
const blastKeys = ['locks_announced', 'shots_fired', 'shots_hit', 'shots_dodged', 'first_shot_round_sum', 'first_shot_battles', 'cancel_wing', 'cancel_escort', 'cancel_invalid_aim', 'cancel_death', 'cancel_battle_end', 'ships_acted_in_lock', 'ships_with_exit', 'ships_escaped_lock', 'ships_braced_lock'];
const runOutcomes = ['won', 'lost', 'bot_concession', 'timeout', 'engine_error'];
const runMetrics = {
  win_pp: row => row.terminal_reason === 'won' ? 100 : 0,
  timeout_pp: metrics.timeout_pp,
  bot_concession_pp: metrics.bot_concession_pp,
  loss_s1_pp: row => row.terminal_reason === 'lost' && row.sector === 1 ? 100 : 0,
  loss_s2_pp: row => row.terminal_reason === 'lost' && row.sector === 2 ? 100 : 0,
  loss_s3_pp: row => row.terminal_reason === 'lost' && row.sector === 3 ? 100 : 0,
  battles_fought: row => row.battles_fought,
  boss_fights: row => row.boss_fights,
};

function cellKey({ faction, difficulty, cell }) {
  return [faction, difficulty, cell.mode, cell.sector, cell.kind, cell.column];
}

function runKey({ faction, difficulty, admiral }) {
  return [faction, difficulty, admiral];
}

function isText(value) {
  return typeof value === 'string' && value.length > 0;
}

function isCount(value) {
  return Number.isSafeInteger(value) && value >= 0;
}

function isCounts(value) {
  return value && typeof value === 'object' && !Array.isArray(value) && Object.values(value).every(isCount);
}

// The economy ledger (issue 4167). Logs from before it lack `economy` and `cohort`, and still compare as they did.
function isLines(value) {
  return value && typeof value === 'object' && !Array.isArray(value) && Object.values(value).every(Number.isFinite);
}

const sum = values => values.reduce((total, value) => total + value, 0);
const spread = lines => sum(Object.values(lines));

function ledgerError(economy) {
  const sectors = Object.values(economy?.sectors ?? {});
  if (!sectors.length || !Array.isArray(economy.unexplained) ||
      !sectors.every(s => isLines(s.income) && isLines(s.spend) && [s.start, s.end].every(Number.isFinite))) return 'malformed';
  if (economy.unexplained.length) return `unexplained ${JSON.stringify(economy.unexplained[0])}`;
  let carried = economy.start;
  for (const [id, s] of Object.entries(economy.sectors)) {
    if (s.start !== carried) return `sector ${id} starts at ${s.start}, not ${carried}`;
    carried = s.start + spread(s.income) - spread(s.spend);
    if (carried !== s.end) return `sector ${id} books ${carried} but ends at ${s.end}`;
  }
  return carried === economy.end ? '' : `books ${carried} but the run ends at ${economy.end}`;
}

const mean = values => values.length ? sum(values) / values.length : null;
const share = (part, whole) => whole ? 100 * part / whole : null;

function median(values) {
  const sorted = [...values].sort((a, b) => a - b);
  const middle = sorted.length >> 1;
  return !sorted.length ? null : sorted.length % 2 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2;
}

// Flat numbers for one arm. Money is the mean over the runs that reached the sector; a rate with no cases is null.
function economySummary(rows) {
  const out = {};
  for (const id of ['1', '2', '3']) {
    const reached = rows.map(row => row.economy.sectors[id]).filter(Boolean);
    out[`s${id}_runs`] = reached.length;
    for (const side of ['income', 'spend']) {
      out[`s${id}_${side}`] = mean(reached.map(s => spread(s[side])));
      for (const line of new Set(reached.flatMap(s => Object.keys(s[side])))) {
        out[`s${id}_${side}_${line}`] = mean(reached.map(s => s[side][line] ?? 0));
      }
    }
    out[`s${id}_end_funds_median`] = median(reached.map(s => s.end));
    for (const foe of ['hunter', 'boss']) {
      const met = reached.map(s => s[foe]).filter(Boolean);
      out[`s${id}_${foe}_met`] = met.length;
      out[`s${id}_${foe}_first_win_pct`] = share(met.filter(m => m.first === 'win').length, met.length);
    }
  }
  const third = rows.map(row => row.economy.sectors['3']).filter(Boolean);
  out.s3_dead_ship_pct = share(sum(third.map(s => s.spend.replace_ships ?? 0)), sum(third.map(s => spread(s.income))));
  const bosses = rows.map(row => row.economy.s3_boss).filter(Boolean);
  out.s3_boss_funds_median = median(bosses.map(b => b.funds));
  out.s3_boss_slots_pct = share(sum(bosses.map(b => b.slots_filled)), sum(bosses.map(b => b.slots)));
  return out;
}

function blastSummary(rows) {
  const t = Object.fromEntries(blastKeys.map(k => [k, sum(rows.map(r => r.blast_stats[k] ?? 0))]));
  const cancels = t.cancel_wing + t.cancel_escort + t.cancel_invalid_aim + t.cancel_death + t.cancel_battle_end;
  return { locks_announced: t.locks_announced, shots_fired: t.shots_fired, shots_hit: t.shots_hit, shots_dodged: t.shots_dodged,
    first_shot_round: t.first_shot_battles ? t.first_shot_round_sum / t.first_shot_battles : null, dodge_rate_pct: share(t.shots_dodged, t.shots_fired),
    cancel_per_lock: t.locks_announced ? cancels / t.locks_announced : null, ally_cancels: t.cancel_wing + t.cancel_escort,
    escape_rate_pct: share(t.ships_escaped_lock, t.ships_with_exit), brace_lock_pct: share(t.ships_braced_lock, t.ships_acted_in_lock) };
}

function change(before, after) {
  return Object.fromEntries([...new Set([...Object.keys(before), ...Object.keys(after)])].map(key =>
    [key, Number.isFinite(before[key]) && Number.isFinite(after[key]) ? after[key] - before[key] : null]));
}

const formats = {
  TRIAL: {
    marker: 'TRIALS_COMPLETE',
    output: 'PAIRED',
    outcomes,
    metrics,
    maps: ['abilities_fired'],
    key: cellKey,
    group: cellKey,
    fields: ({ faction, difficulty, cell }) => ({ faction, difficulty, cell }),
    validKey: ({ cell }) => [cell?.mode, cell?.kind].every(isText) &&
      [cell.sector, cell.column].every(Number.isSafeInteger),
    validMetrics: row => [row.rounds, row.hull, row.lost].every(Number.isFinite),
  },
  RUN: {
    marker: 'RUNS_COMPLETE',
    output: 'PAIRED_RUN',
    outcomes: runOutcomes,
    metrics: runMetrics,
    maps: ['abilities_fired', 'shop_buys'],
    key: runKey,
    group: ({ faction, difficulty }) => [faction, difficulty],
    fields: ({ faction, difficulty }) => ({ faction, difficulty }),
    validKey: ({ admiral }) => isText(admiral),
    validMetrics: row => [1, 2, 3].includes(row.sector) &&
      [row.battles_fought, row.boss_fights].every(isCount) && row.boss_fights <= row.battles_fought &&
      ((row.boss_credits === null && row.boss_biomass === null) ||
        [row.boss_credits, row.boss_biomass].every(Number.isFinite)),
  },
};

function readArm(path) {
  const rows = new Map();
  let arm;
  let type;
  let expectedCount;
  let cohort;
  let turnMode, lockReact;
  const log = fs.readFileSync(path, 'utf8').replace(/^\uFEFF/, '');
  for (const [index, line] of log.split(/\r?\n/).entries()) {
    const prefix = `${path}:${index + 1}`;
    const token = /^(TRIAL|RUN)( |S_COMPLETE)/.exec(line);
    if (!token) {
      if (/^(SCRIPT ERROR:|Balance sim:)/.test(line)) throw new Error(`${prefix} ${line}`);
      continue;
    }
    type ??= token[1];
    if (type !== token[1]) throw new Error(`${prefix} mixed RUN and TRIAL records`);
    const format = formats[type];
    if (token[2] === 'S_COMPLETE') {
      if (expectedCount !== undefined) throw new Error(`${prefix} duplicate ${format.marker} marker`);
      const match = /^(?:RUNS|TRIALS)_COMPLETE ([1-9]\d*)$/.exec(line);
      expectedCount = Number(match?.[1]);
      if (!Number.isSafeInteger(expectedCount)) throw new Error(`${prefix} invalid ${format.marker} count`);
      continue;
    }
    if (expectedCount !== undefined) throw new Error(`${prefix} ${type} after ${format.marker} marker`);
    let row;
    try {
      row = JSON.parse(line.slice(type.length + 1));
    } catch (error) {
      throw new Error(`${prefix} invalid ${type} JSON: ${error.message}`);
    }
    if (!row || ![row.faction, row.difficulty, row.arm].every(isText) || !Number.isSafeInteger(row.seed) ||
        !format.validKey(row) || !format.outcomes.includes(row.terminal_reason)) {
      throw new Error(`${prefix} invalid ${type} key or terminal reason`);
    }
    const key = JSON.stringify([...format.key(row), row.seed]);
    if (row.terminal_reason === 'engine_error') throw new Error(`${prefix} engine error in ${type} ${key}`);
    if (!format.validMetrics(row) || !format.maps.every(field => isCounts(row[field])) ||
        !enemyMaps.every(field => row[field] === undefined || isCounts(row[field]))) {
      throw new Error(`${prefix} invalid ${type} metrics`);
    }
    if (type === 'RUN' && row.economy !== undefined) {
      const problem = ledgerError(row.economy);
      if (problem) throw new Error(`${prefix} economy ledger does not balance in RUN ${key}: ${problem}`);
    }
    cohort ??= row.cohort ?? 'fresh';
    if (cohort !== (row.cohort ?? 'fresh')) throw new Error(`${prefix} expected cohort ${cohort}, got ${row.cohort ?? 'fresh'}`);
    if (row.turn_mode !== undefined && !['alternating', 'classic'].includes(row.turn_mode)) throw new Error(`${prefix} invalid turn_mode ${row.turn_mode}`);
    if (row.bot_lock_react !== undefined && typeof row.bot_lock_react !== 'boolean') throw new Error(`${prefix} invalid bot_lock_react ${row.bot_lock_react}`);
    const rowMode = row.turn_mode ?? 'alternating', rowReact = Boolean(row.bot_lock_react);
    if ((turnMode ??= rowMode) !== rowMode) throw new Error(`${prefix} expected turn_mode ${turnMode}, got ${rowMode}`);
    if ((lockReact ??= rowReact) !== rowReact) throw new Error(`${prefix} expected bot_lock_react ${lockReact}, got ${rowReact}`);
    arm ??= row.arm;
    if (arm !== row.arm) throw new Error(`${prefix} expected arm ${arm}, got ${row.arm}`);
    if (rows.has(key)) throw new Error(`${prefix} duplicate ${type} key ${key}`);
    rows.set(key, row);
  }
  if (!type) throw new Error(`${path} missing TRIAL or RUN records and completion marker`);
  if (expectedCount === undefined) throw new Error(`${path} missing ${formats[type].marker} marker`);
  if (rows.size !== expectedCount) throw new Error(`${path} expected ${expectedCount} ${type} records, found ${rows.size}`);
  return { arm, cohort, turnMode, lockReact, rows, type };
}

function compare(control, treatment) {
  if (control.type !== treatment.type) throw new Error('Both logs must contain the same type of record.');
  const format = formats[control.type];
  for (const [from, to] of [[control, treatment], [treatment, control]]) {
    const missing = [...from.rows.keys()].filter(key => !to.rows.has(key));
    if (missing.length) {
      throw new Error(`${control.type} key sets differ: ${to.arm} is missing ${missing.length} key(s) from ${from.arm}, first ${missing[0]}`);
    }
  }
  if (control.arm === treatment.arm) throw new Error('Set a different SIM_ARM for each input.');

  const all = [...control.rows.values(), ...treatment.rows.values()];
  const maps = [...format.maps, ...enemyMaps.filter(field => all.every(row => row[field] !== undefined))];
  const economies = all.every(row => row.economy !== undefined), blasts = all.every(row => row.blast_stats !== undefined);
  const cohorts = all.some(row => row.cohort !== undefined);
  const turnModes = all.some(row => row.turn_mode !== undefined), lockReacts = all.some(row => row.bot_lock_react !== undefined);
  const cells = new Map();
  const ledgers = new Map();
  for (const [key, before] of control.rows) {
    const after = treatment.rows.get(key);
    const groupKey = JSON.stringify(format.group(before));
    if (!cells.has(groupKey)) {
      const delta = Object.fromEntries(Object.keys(format.metrics).map(metric => [metric, 0]));
      for (const field of maps) delta[field] = Object.create(null);
      cells.set(groupKey, { ...format.fields(before), control: control.arm, treatment: treatment.arm,
        ...(cohorts && { cohorts: { control: control.cohort, treatment: treatment.cohort } }),
        ...(turnModes && { turn_modes: { control: control.turnMode, treatment: treatment.turnMode } }),
        ...(lockReacts && { lock_react: { control: control.lockReact, treatment: treatment.lockReact } }),
        pairs: 0, delta });
      ledgers.set(groupKey, { control: [], treatment: [] });
    }
    const group = cells.get(groupKey);
    group.pairs++;
    ledgers.get(groupKey).control.push(before);
    ledgers.get(groupKey).treatment.push(after);
    for (const [metric, value] of Object.entries(format.metrics)) group.delta[metric] += value(after) - value(before);
    for (const field of maps) {
      const ids = new Set([...Object.keys(before[field]), ...Object.keys(after[field])]);
      for (const id of ids) {
        const start = Object.hasOwn(before[field], id) ? before[field][id] : 0;
        const end = Object.hasOwn(after[field], id) ? after[field][id] : 0;
        group.delta[field][id] = (group.delta[field][id] ?? 0) + end - start;
      }
    }
  }
  for (const [groupKey, group] of cells) {
    for (const metric of Object.keys(format.metrics)) group.delta[metric] /= group.pairs;
    for (const field of maps) {
      for (const id of Object.keys(group.delta[field])) group.delta[field][id] /= group.pairs;
    }
    if (economies) {
      const before = economySummary(ledgers.get(groupKey).control);
      const after = economySummary(ledgers.get(groupKey).treatment);
      group.economy = { control: before, treatment: after, delta: change(before, after) };
    }
    if (blasts) {
      const before = blastSummary(ledgers.get(groupKey).control), after = blastSummary(ledgers.get(groupKey).treatment);
      group.blast = { control: before, treatment: after, delta: change(before, after) };
    }
    console.log(format.output + ' ' + JSON.stringify(group));
  }
}

// One table over any number of complete run logs, for a baseline with no second arm.
function summarize(paths) {
  const rows = new Map(), policies = new Map();
  for (const path of paths) {
    const arm = readArm(path);
    if (arm.type !== 'RUN') throw new Error(`${path} holds ${arm.type} records; --summary reads full campaigns`);
    const armKey = JSON.stringify([arm.cohort, arm.arm]), policy = `${arm.turnMode}/${arm.lockReact}`;
    const prev = policies.get(armKey);
    if (prev !== undefined && prev !== policy) throw new Error(`${path} mixes turn_mode/bot_lock_react for ${arm.arm} (${arm.cohort}): expected ${prev}, got ${policy}`);
    policies.set(armKey, policy);
    for (const [key, row] of arm.rows) {
      if (row.economy === undefined) throw new Error(`${path} has no economy ledger; record it again with this version`);
      const cohort = row.cohort ?? 'fresh';
      const id = JSON.stringify([cohort, row.arm, key]);
      if (rows.has(id)) throw new Error(`${path} repeats RUN ${key}`);
      rows.set(id, { ...row, cohort });
    }
  }
  const groups = new Map();
  for (const row of rows.values()) {
    const name = [row.arm, row.cohort, row.faction, row.difficulty].join(' | ');
    groups.set(name, [...(groups.get(name) ?? []), row]);
  }
  const show = (value, unit = '') => value === null ? '-' : Math.round(value) + unit;
  const rate = (data, foe) => `${show(data[`s3_${foe}_first_win_pct`], '%')} (${data[`s3_${foe}_met`]})`;
  const hasExtra = [...rows.values()].some(row => row.turn_mode !== undefined || row.bot_lock_react !== undefined || row.blast_stats !== undefined);
  console.log('| Arm | Cohort | Faction | Difficulty | Runs | Win | Ended in S1 / S2 / S3 | S3 dead-ship share | S3 Hunter first try | ' +
    'S3 boss first try | S3 boss funds, median | Slots filled at S3 boss |' + (hasExtra ? ' Mode | Blast 1st rd | Blast dodge | Ally cancels |' : ''));
  console.log('|' + ' --- |'.repeat(hasExtra ? 16 : 12));
  for (const [name, group] of groups) {
    const data = economySummary(group), wins = group.filter(row => row.terminal_reason === 'won').length;
    const ended = [1, 2, 3].map(sector => group.filter(row => row.terminal_reason !== 'won' && row.sector === sector).length);
    const b = hasExtra && group.every(row => row.blast_stats !== undefined) ? blastSummary(group) : null;
    const extra = hasExtra ? ` ${(group[0].turn_mode ?? 'alternating') + (group[0].bot_lock_react ? '+react' : '')} | ${b && b.first_shot_round !== null ? b.first_shot_round.toFixed(1) : '-'} | ${b ? show(b.dodge_rate_pct, '%') : '-'} | ${b ? b.ally_cancels : '-'} |` : '';
    console.log(`| ${name} | ${group.length} | ${show(share(wins, group.length), '%')} | ${ended.join(' / ')} | ` +
      `${show(data.s3_dead_ship_pct, '%')} | ${rate(data, 'hunter')} | ${rate(data, 'boss')} | ` +
      `${show(data.s3_boss_funds_median)} | ${show(data.s3_boss_slots_pct, '%')} |${extra}`);
  }
}

try {
  const args = process.argv.slice(2);
  if (args[0] === '--summary' && args.length > 1) {
    summarize(args.slice(1));
  } else {
    if (args.length !== 2) throw new Error('Usage: node compare_trials.js <control log> <treatment log>, or --summary <run log>...');
    compare(readArm(args[0]), readArm(args[1]));
  }
} catch (error) {
  console.error('Balance comparison: ' + error.message);
  process.exitCode = 1;
}
