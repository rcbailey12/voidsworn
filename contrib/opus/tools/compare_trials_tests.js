'use strict';

const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const comparator = path.resolve(__dirname, '../../../godot/rules/sim/compare_trials.js');
const reporter = path.resolve(__dirname, '../../../godot/rules/sim/persona_report.js');
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'compare-trials-'));
const controlPath = path.join(dir, 'control.log');
const treatmentPath = path.join(dir, 'treatment.log');
const extraPaths = [];

function trial(arm, seed) {
  return 'TRIAL ' + JSON.stringify({
    faction: 'deathless', difficulty: 'veteran', arm, seed,
    cell: { mode: 'campaign', sector: 1, kind: 'battle', column: 1 },
    terminal_reason: 'completed_win', rounds: 4, hull: 0.75, lost: 0, abilities_fired: { phase: 1 },
  });
}

const controlRows = [trial('control', 1706), trial('control', 1707)];
const treatmentRows = [trial('treatment', 1706), trial('treatment', 1707)];
const done = 'TRIALS_COMPLETE 2';

function campaignRun(arm, seed, overrides = {}) {
  return 'RUN ' + JSON.stringify({
    faction: 'deathless', difficulty: 'veteran', admiral: 'khaz', arm, seed,
    terminal_reason: 'won', sector: 3, boss_fights: 3, battles_fought: 12,
    boss_credits: 80, boss_biomass: 0, abilities_fired: { phase: 5 }, shop_buys: { hull: 2 },
    ...overrides,
  });
}

function run(control, treatment) {
  fs.writeFileSync(controlPath, control.join('\n') + '\n');
  fs.writeFileSync(treatmentPath, treatment.join('\n') + '\n');
  const result = spawnSync(process.execPath, [comparator, controlPath, treatmentPath], { encoding: 'utf8' });
  if (result.error) throw result.error;
  return result;
}

function rejects(control, treatment, error) {
  const result = run(control, treatment);
  assert.equal(result.status, 1, `expected rejection (${error}), got ${result.stdout || result.stderr}`);
  assert.match(result.stderr, error);
  assert.equal(result.stdout, '');
}

try {
  rejects([controlRows[0]], [treatmentRows[0]], /missing TRIALS_COMPLETE/);
  rejects([...controlRows, done], treatmentRows, /treatment\.log.*missing TRIALS_COMPLETE/);
  rejects([controlRows[0], done], [treatmentRows[0], done], /expected 2 TRIAL records, found 1/);
  rejects([...controlRows, 'TRIALS_COMPLETE 1'], [...treatmentRows, done], /expected 1 TRIAL records, found 2/);
  rejects([...controlRows, 'TRIALS_COMPLETE 0'], [...treatmentRows, done], /invalid TRIALS_COMPLETE/);
  rejects([...controlRows, done, done], [...treatmentRows, done], /duplicate TRIALS_COMPLETE/);
  rejects([controlRows[0], done, controlRows[1]], [...treatmentRows, done], /TRIAL after TRIALS_COMPLETE/);
  const complete = run([...controlRows, done], [...treatmentRows, done]);
  assert.equal(complete.status, 0, complete.stderr);
  assert.match(complete.stdout, /^PAIRED /);
  assert.equal(JSON.parse(complete.stdout.slice('PAIRED '.length)).pairs, 2);
  const runDone = 'RUNS_COMPLETE 2';
  const runControl = [campaignRun('control', 1), campaignRun('control', 2)];
  const runTreatment = [campaignRun('treatment', 1),
    campaignRun('treatment', 2, { terminal_reason: 'lost', sector: 2, boss_fights: 2, boss_credits: null, boss_biomass: null })];
  rejects([runControl[0]], [runTreatment[0]], /missing RUNS_COMPLETE/);
  rejects([runControl[0], runDone], [runTreatment[0], runDone], /expected 2 RUN records, found 1/);
  rejects([...runControl, runDone], [...runTreatment, runDone, runDone], /duplicate RUNS_COMPLETE/);
  rejects([...runControl, runDone], [runTreatment[0], runDone, runTreatment[1]], /RUN after RUNS_COMPLETE/);
  rejects([...runControl, runDone], [runTreatment[0], campaignRun('treatment', 2, { admiral: 'another' }), runDone], /RUN key sets differ/);
  rejects([...runControl, runDone], [runTreatment[0], campaignRun('treatment', 2, { terminal_reason: 'engine_error' }), runDone], /engine error in RUN/);
  rejects([...runControl, done], [...runTreatment, runDone], /mixed RUN and TRIAL/);
  rejects([...controlRows, done], [...runTreatment, runDone], /same type of record/);
  const completeRuns = run([...runControl, runDone], [...runTreatment, runDone]);
  assert.equal(completeRuns.status, 0, completeRuns.stderr);
  assert.match(completeRuns.stdout, /^PAIRED_RUN /);
  const summary = JSON.parse(completeRuns.stdout.slice('PAIRED_RUN '.length));
  assert.equal(summary.pairs, 2);
  assert.equal(summary.delta.win_pp, -50);
  assert.equal(summary.delta.loss_s2_pp, 50);
  assert.equal(summary.turn_modes, undefined);
  assert.equal(summary.lock_react, undefined);
  assert.equal(summary.blast, undefined);
  assert.equal(summary.delta.blast_stats, undefined);

  // Issue 5079: turn_mode / bot_lock_react arm consistency and pooled blast telemetry.
  rejects([...runControl, runDone], [runTreatment[0], campaignRun('treatment', 2, { turn_mode: 'classic' }), runDone], /expected turn_mode/);
  rejects([...runControl, runDone], [runTreatment[0], campaignRun('treatment', 2, { bot_lock_react: true }), runDone], /expected bot_lock_react/);
  rejects([...runControl, runDone], [campaignRun('treatment', 1, { turn_mode: 'bogus' }), runTreatment[1], runDone], /invalid turn_mode/);
  rejects([...runControl, runDone], [campaignRun('treatment', 1, { bot_lock_react: 'yes' }), runTreatment[1], runDone], /invalid bot_lock_react/);

  const zeroBlast = {
    locks_announced: 0, shots_fired: 0, shots_hit: 0, shots_dodged: 0,
    first_shot_round_sum: 0, first_shot_battles: 0,
    cancel_wing: 0, cancel_escort: 0, cancel_invalid_aim: 0, cancel_death: 0, cancel_battle_end: 0,
    ships_acted_in_lock: 0, ships_with_exit: 0, ships_escaped_lock: 0, ships_braced_lock: 0,
  };
  const blastControl = [
    campaignRun('control', 1, { blast_stats: { ...zeroBlast, first_shot_round_sum: 2, first_shot_battles: 1, shots_fired: 2, shots_hit: 2, shots_dodged: 0 } }),
    campaignRun('control', 2, { blast_stats: { ...zeroBlast } }),
  ];
  const blastTreatment = [
    campaignRun('treatment', 1, {
      turn_mode: 'classic', bot_lock_react: true,
      blast_stats: {
        ...zeroBlast, first_shot_round_sum: 3, first_shot_battles: 1, locks_announced: 2,
        shots_fired: 2, shots_hit: 1, shots_dodged: 1, cancel_escort: 0,
        ships_acted_in_lock: 2, ships_with_exit: 2, ships_escaped_lock: 1, ships_braced_lock: 1,
      },
    }),
    campaignRun('treatment', 2, { turn_mode: 'classic', bot_lock_react: true, blast_stats: { ...zeroBlast } }),
  ];
  const pairedBlast = run([...blastControl, runDone], [...blastTreatment, runDone]);
  assert.equal(pairedBlast.status, 0, pairedBlast.stderr);
  const blastOut = JSON.parse(pairedBlast.stdout.slice('PAIRED_RUN '.length));
  assert.deepEqual(blastOut.turn_modes, { control: 'alternating', treatment: 'classic' });
  assert.deepEqual(blastOut.lock_react, { control: false, treatment: true });
  assert.equal(blastOut.blast.delta.first_shot_round, 1);
  assert.equal(blastOut.blast.treatment.dodge_rate_pct, 50);
  assert.equal(blastOut.blast.treatment.ally_cancels, 0);
  assert.equal(blastOut.blast.treatment.escape_rate_pct, 50);
  assert.equal(blastOut.blast.treatment.brace_lock_pct, 50);
  assert.equal(blastOut.blast.treatment.cancel_per_lock, 0);

  const econ = { currency: 'credits', start: 0, end: 0, sectors: { '1': { start: 0, end: 0, income: {}, spend: {}, ships_lost: 0, hunter: null, boss: null } }, s3_boss: null, unexplained: [] };
  fs.writeFileSync(treatmentPath, [
    campaignRun('cls_react', 1, { turn_mode: 'classic', bot_lock_react: true, economy: econ, blast_stats: { ...zeroBlast, first_shot_round_sum: 3, first_shot_battles: 1, shots_fired: 2, shots_hit: 1, shots_dodged: 1 } }),
    'RUNS_COMPLETE 1',
  ].join('\n') + '\n');
  const summ = spawnSync(process.execPath, [comparator, '--summary', treatmentPath], { encoding: 'utf8' });
  assert.equal(summ.status, 0, summ.stderr);
  assert.match(summ.stdout, /\| Mode \| Blast 1st rd \| Blast dodge \| Ally cancels \|/);
  assert.match(summ.stdout, /\| classic\+react \| 3\.0 \| 50% \| 0 \|/);

  // Round 2: --summary must reject cross-file mode or bot_lock_react mixing for the same arm & cohort in both file orders.
  const sumAlt = [campaignRun('pooled', 1, { economy: econ, blast_stats: { ...zeroBlast } }), 'RUNS_COMPLETE 1'];
  const sumCls = [campaignRun('pooled', 2, { turn_mode: 'classic', terminal_reason: 'lost', sector: 2, economy: econ, blast_stats: { ...zeroBlast } }), 'RUNS_COMPLETE 1'];
  const sumReactOn = [campaignRun('pooled', 2, { bot_lock_react: true, economy: econ, blast_stats: { ...zeroBlast } }), 'RUNS_COMPLETE 1'];
  const sumCls2 = [campaignRun('cls_react', 2, { turn_mode: 'classic', bot_lock_react: true, economy: econ, blast_stats: { ...zeroBlast } }), 'RUNS_COMPLETE 1'];
  for (const [a, b] of [[sumAlt, sumCls], [sumCls, sumAlt], [sumAlt, sumReactOn], [sumReactOn, sumAlt]]) {
    fs.writeFileSync(controlPath, a.join('\n') + '\n');
    fs.writeFileSync(treatmentPath, b.join('\n') + '\n');
    const mixed = spawnSync(process.execPath, [comparator, '--summary', controlPath, treatmentPath], { encoding: 'utf8' });
    assert.equal(mixed.status, 1, `expected --summary rejection, got ${mixed.stdout || mixed.stderr}`);
    assert.match(mixed.stderr, /mixes turn_mode\/bot_lock_react/);
    assert.equal(mixed.stdout, '');
  }
  fs.writeFileSync(controlPath, [
    campaignRun('cls_react', 1, { turn_mode: 'classic', bot_lock_react: true, economy: econ, blast_stats: { ...zeroBlast, first_shot_round_sum: 3, first_shot_battles: 1, shots_fired: 2, shots_hit: 1, shots_dodged: 1 } }),
    'RUNS_COMPLETE 1',
  ].join('\n') + '\n');
  fs.writeFileSync(treatmentPath, sumCls2.join('\n') + '\n');
  const pooledOk = spawnSync(process.execPath, [comparator, '--summary', controlPath, treatmentPath], { encoding: 'utf8' });
  assert.equal(pooledOk.status, 0, pooledOk.stderr);
  assert.match(pooledOk.stdout, /\| cls_react \| fresh \| deathless \| veteran \| 2 \|/);

  // Issue 5111: compare_trials.js persona arm guard, metricsSummary, partial coverage, and --summary columns.
  const mkMetrics = (overrides = {}) => ({
    battle_rounds: [4, 5], max_battle_rounds: 5, idle_rounds: 1, kited_rounds: 2,
    hull_loss_delta: 40, min_fleet_hull_pct: 60.0, min_fleet_ships: 3, sub35_dips: 0,
    comeback_win: false, s3_boss_loss: false, mk2_plus: 1, mk3_plus: 0, duos: [],
    keystone: null, keystone_ii: false, boss_relics: [], shop_visits: 2, acquisition_battle: {},
    ...overrides,
  });
  const mRun = (arm, seed, overrides = {}) => campaignRun(arm, seed, {
    battles_fought: 2, boss_fights: 1, battle_timeouts: 0, retreats: 0, economy: econ, blast_stats: { ...zeroBlast },
    sim_metrics: mkMetrics(overrides.sim_metrics), ...overrides,
  });
  rejects([mRun('control', 1, { persona: 'baseline' }), mRun('control', 2, { persona: 'minmax' }), runDone],
    [mRun('treatment', 1), mRun('treatment', 2), runDone], /expected persona/);
  rejects([mRun('control', 1), mRun('control', 2, { persona: 'minmax' }), runDone],
    [mRun('treatment', 1), mRun('treatment', 2), runDone], /expected persona/);
  rejects([mRun('control', 1, { persona: 'bogus' }), mRun('control', 2), runDone],
    [mRun('treatment', 1), mRun('treatment', 2), runDone], /invalid persona/);
  rejects([mRun('control', 1, { persona: 'novice', bot_lock_react: true, bot_lock_react_effective: true }), mRun('control', 2, { persona: 'novice', bot_lock_react: true }), runDone],
    [mRun('treatment', 1), mRun('treatment', 2), runDone], /invalid bot_lock_react_effective/);
  rejects([mRun('control', 1, { sim_metrics: { duos: null } }), mRun('control', 2), runDone],
    [mRun('treatment', 1), mRun('treatment', 2), runDone], /invalid sim_metrics battle_rounds/);
  rejects([mRun('control', 1, { sim_metrics: mkMetrics({ duos: null }) }), mRun('control', 2), runDone],
    [mRun('treatment', 1), mRun('treatment', 2), runDone], /invalid sim_metrics counts/);
  // Astra R1 Blocker 2: compare_trials.js paired and --summary must reject conflicting pace/sim_metrics and 800-step timeouts.
  const pace29 = { rounds: 29, idle_rounds: 1, positions: 10, sheltered: 0, unused_abilities: 0 };
  const pace28 = { rounds: 28, idle_rounds: 1, positions: 10, sheltered: 0, unused_abilities: 0 };
  const paceBadIdle = { rounds: 28, idle_rounds: 2, positions: 10, sheltered: 0, unused_abilities: 0 };
  const paceM14 = mkMetrics({ battle_rounds: [14, 14], max_battle_rounds: 14, idle_rounds: 1 });
  const badCmpRows = [
    [mRun('control', 1, { sim_metrics: paceM14, pace: pace29 }), /sim_metrics disagrees with pace/],
    [mRun('control', 1, { sim_metrics: paceM14, pace: paceBadIdle }), /sim_metrics disagrees with pace/],
    [mRun('control', 1, { sim_metrics: paceM14, pace: null }), /invalid pacing counts/],
    [mRun('control', 1, { terminal_reason: 'timeout', error: 'Campaign step limit reached.', battle_timeouts: 0 }), /800-step cap/],
    [mRun('control', 1, { terminal_reason: 'timeout', error: 'Campaign step limit reached.', battle_timeouts: 1 }), /800-step cap/],
    [mRun('control', 1, { terminal_reason: 'timeout', battle_timeouts: 0 }), /800-step cap/],
    [mRun('control', 1, { error: 'Unhandled campaign modal: bogus' }), /campaign error/],
  ];
  for (const [badRow, re] of badCmpRows) {
    rejects([badRow, mRun('control', 2), runDone], [mRun('treatment', 1), mRun('treatment', 2), runDone], re);
    fs.writeFileSync(controlPath, [badRow, 'RUNS_COMPLETE 1'].join('\n') + '\n');
    const badSum = spawnSync(process.execPath, [comparator, '--summary', controlPath], { encoding: 'utf8' });
    assert.equal(badSum.status, 1, `expected --summary rejection (${re}), got ${badSum.stdout || badSum.stderr}`);
    assert.match(badSum.stderr, re);
    assert.equal(badSum.stdout, '');
  }
  // Positive controls: matching pace+sim_metrics and genuine boss battle timeout (battle_timeouts >= 1, no error) still pass paired and --summary.
  const validPaceBoss = mRun('control', 1, {
    terminal_reason: 'timeout', sector: 3, battle_timeouts: 1,
    economy: { ...econ, s3_boss: { funds: 0, ships: 1, slots_filled: 0, slots: 2 } },
    sim_metrics: mkMetrics({ battle_rounds: [14, 14], max_battle_rounds: 14, idle_rounds: 1, s3_boss_loss: true }),
    pace: pace28, decisions: { combat: { move: [2, 2] } },
  });
  const validCmp = run([validPaceBoss, mRun('control', 2), runDone], [mRun('treatment', 1), mRun('treatment', 2), runDone]);
  assert.equal(validCmp.status, 0, validCmp.stderr);
  fs.writeFileSync(controlPath, [validPaceBoss, 'RUNS_COMPLETE 1'].join('\n') + '\n');
  const validSum = spawnSync(process.execPath, [comparator, '--summary', controlPath], { encoding: 'utf8' });
  assert.equal(validSum.status, 0, validSum.stderr);
  // Implicit + explicit baseline accepted in one arm.
  const baseMixOk = run(
    [mRun('control', 1), mRun('control', 2, { persona: 'baseline' }), runDone],
    [mRun('treatment', 1, { persona: 'minmax', turn_mode: 'classic', bot_lock_react: false, bot_lock_react_effective: true, shop_buys: { mk: 2 },
      sim_metrics: mkMetrics({ battle_rounds: [6, 10], max_battle_rounds: 10, sub35_dips: 1, min_fleet_hull_pct: 25, comeback_win: true, mk2_plus: 2, mk3_plus: 1, duos: ['d_arcflash'] }) }),
    mRun('treatment', 2, { persona: 'minmax', turn_mode: 'classic', bot_lock_react: false, bot_lock_react_effective: true, terminal_reason: 'lost', sector: 3, shop_buys: { mk: 1 },
      economy: { ...econ, s3_boss: { funds: 50, ships: 3, slots_filled: 2, slots: 4 } },
      sim_metrics: mkMetrics({ battle_rounds: [8, 12], max_battle_rounds: 12, s3_boss_loss: true }) }), runDone]);
  assert.equal(baseMixOk.status, 0, baseMixOk.stderr);
  const mOut = JSON.parse(baseMixOk.stdout.slice('PAIRED_RUN '.length));
  assert.deepEqual(mOut.personas, { control: 'baseline', treatment: 'minmax' });
  assert.deepEqual(mOut.turn_modes, { control: 'alternating', treatment: 'classic' });
  assert.deepEqual(mOut.lock_react_effective, { control: false, treatment: true });
  assert.equal(mOut.metrics.treatment.p95_battle_rounds, 12);
  assert.equal(mOut.metrics.treatment.s3b_loss_pp, 50);
  assert.equal(mOut.metrics.treatment.comeback_wins, 1);
  assert.equal(mOut.metrics.treatment.comeback_rate_pct, 100);
  assert.equal(mOut.metrics.treatment.mk_bought_mean, 1.5);
  // Partial coverage omits paired metrics deltas.
  const partialMet = run([mRun('control', 1), mRun('control', 2), runDone],
    [campaignRun('treatment', 1, { battles_fought: 2, boss_fights: 1 }), campaignRun('treatment', 2, { battles_fought: 2, boss_fights: 1 }), runDone]);
  assert.equal(partialMet.status, 0, partialMet.stderr);
  assert.equal(JSON.parse(partialMet.stdout.slice('PAIRED_RUN '.length)).metrics, undefined);
  // --summary rejects mixed personas for same arm/cohort in both orders, accepts implicit+explicit baseline, appends 4 cols right of Ally cancels.
  const sBase = [mRun('same_arm', 1, { persona: 'baseline' }), 'RUNS_COMPLETE 1'];
  const sImpBase = [mRun('same_arm', 2), 'RUNS_COMPLETE 1'];
  const sMinmax = [mRun('same_arm', 2, { persona: 'minmax', shop_buys: { mk: 3 }, sim_metrics: mkMetrics({ battle_rounds: [7, 11], max_battle_rounds: 11, sub35_dips: 1, comeback_win: true, min_fleet_hull_pct: 22 }) }), 'RUNS_COMPLETE 1'];
  for (const [a, b] of [[sBase, sMinmax], [sMinmax, sBase]]) {
    fs.writeFileSync(controlPath, a.join('\n') + '\n');
    fs.writeFileSync(treatmentPath, b.join('\n') + '\n');
    const r = spawnSync(process.execPath, [comparator, '--summary', controlPath, treatmentPath], { encoding: 'utf8' });
    assert.equal(r.status, 1);
    assert.match(r.stderr, /mixes turn_mode\/bot_lock_react\/persona/);
    assert.equal(r.stdout, '');
  }
  fs.writeFileSync(controlPath, sBase.join('\n') + '\n');
  fs.writeFileSync(treatmentPath, sImpBase.join('\n') + '\n');
  const sumMet = spawnSync(process.execPath, [comparator, '--summary', controlPath, treatmentPath], { encoding: 'utf8' });
  assert.equal(sumMet.status, 0, sumMet.stderr);
  assert.match(sumMet.stdout, /\| Mode \| Blast 1st rd \| Blast dodge \| Ally cancels \| Persona \| P95 rds \| Mk \| Comebacks \|/);
  assert.match(sumMet.stdout, /\| baseline \| 5 \| 0\.0 \| 0\/0 \|/);

  // Issue 5111: persona_report.js unified identity, stream partitioning, validation, and all 9 outlier screens + boundaries.
  const writeLog = (name, rows) => {
    const p = path.join(dir, name);
    extraPaths.push(p);
    fs.writeFileSync(p, [...rows.map(r => 'RUN ' + JSON.stringify(r)), `RUNS_COMPLETE ${rows.length}`].join('\n') + '\n');
    return p;
  };
  const runReport = args => {
    const res = spawnSync(process.execPath, [reporter, ...args], { encoding: 'utf8' });
    if (res.error) throw res.error;
    return res;
  };
  const pRow = (overrides = {}) => {
    const rounds = overrides.sim_metrics?.battle_rounds ?? [5, 5];
    const base = {
      faction: 'sunward', difficulty: 'standard', admiral: 'vex', seed: 1, arm: 'arm1', cohort: 'fresh',
      terminal_reason: 'won', sector: 3, battles_fought: rounds.length, boss_fights: 1, battle_timeouts: 0, retreats: 0,
      shop_buys: { mk: 2, hull: 1 }, blast_stats: { ...zeroBlast, shots_fired: 2, shots_dodged: 1 }, economy: econ,
      sim_metrics: mkMetrics({ battle_rounds: rounds, max_battle_rounds: rounds.length ? Math.max(...rounds) : 0, ...overrides.sim_metrics }),
    };
    return { ...base, ...overrides, sim_metrics: base.sim_metrics };
  };
  // 1. Artoo #5098 mixed-stream rejection (both orders) + --partition (2 streams, 6 cells) + same-seed cross-mode + individual axis changes.
  const fileAlt1 = writeLog('alt1.log', [
    pRow({ persona: 'novice', seed: 1, turn_mode: 'alternating', bot_lock_react: true }),
    pRow({ persona: 'baseline', seed: 1, turn_mode: 'alternating', bot_lock_react: true }),
    pRow({ persona: 'minmax', seed: 1, turn_mode: 'alternating', bot_lock_react: true }),
  ]);
  const fileCls2 = writeLog('cls2.log', [
    pRow({ persona: 'novice', seed: 2, turn_mode: 'classic', bot_lock_react: true }),
    pRow({ persona: 'baseline', seed: 2, turn_mode: 'classic', bot_lock_react: true }),
    pRow({ persona: 'minmax', seed: 2, turn_mode: 'classic', bot_lock_react: true }),
  ]);
  for (const pair of [[fileAlt1, fileCls2], [fileCls2, fileAlt1]]) {
    const r = runReport(pair);
    assert.equal(r.status, 1);
    assert.match(r.stderr, /mixed stream settings/);
    assert.equal(r.stdout, '');
  }
  const part2 = runReport(['--partition', '--json', fileAlt1, fileCls2]);
  assert.equal(part2.status, 0, part2.stderr);
  const part2Json = JSON.parse(part2.stdout);
  assert.equal(part2Json.streams.length, 2);
  assert.equal(part2Json.streams.reduce((s, st) => s + st.cells.length, 0), 6);
  // Same seed 1 across Classic (req=false) and Alternating (req=true): 6 cells, novice on->off, minmax off->on, zero cross-stream matches.
  const fileCls1Off = writeLog('cls1_off.log', [
    pRow({ persona: 'novice', seed: 1, turn_mode: 'classic', bot_lock_react: false }),
    pRow({ persona: 'baseline', seed: 1, turn_mode: 'classic', bot_lock_react: false }),
    pRow({ persona: 'minmax', seed: 1, turn_mode: 'classic', bot_lock_react: false }),
  ]);
  const sameSeedPart = runReport(['--partition', '--json', fileAlt1, fileCls1Off]);
  assert.equal(sameSeedPart.status, 0, sameSeedPart.stderr);
  const ssJson = JSON.parse(sameSeedPart.stdout);
  assert.equal(ssJson.streams.length, 2);
  assert.equal(ssJson.streams.reduce((s, st) => s + st.cells.length, 0), 6);
  const altNovice = ssJson.streams.find(s => s.stream.turn_mode === 'alternating').cells.find(c => c.cell.persona === 'novice').cell;
  const clsMinmax = ssJson.streams.find(s => s.stream.turn_mode === 'classic').cells.find(c => c.cell.persona === 'minmax').cell;
  assert.equal(altNovice.bot_lock_react, true);
  assert.equal(altNovice.bot_lock_react_effective, false);
  assert.equal(clsMinmax.bot_lock_react, false);
  assert.equal(clsMinmax.bot_lock_react_effective, true);
  // Plain & Markdown show on->off and off->on labels cleanly.
  const ssMd = runReport(['--partition', '--markdown', fileAlt1, fileCls1Off]);
  assert.equal(ssMd.status, 0, ssMd.stderr);
  assert.match(ssMd.stdout, /on->off/);
  assert.match(ssMd.stdout, /off->on/);
  // Vary requested react, cohort, and arm individually on seed 1: each rejected without --partition, accepted with --partition.
  for (const [tag, patch] of [
    ['react', { bot_lock_react: false }],
    ['cohort', { cohort: 'playtest_unlock', bot_lock_react: true }],
    ['arm', { arm: 'arm2', bot_lock_react: true }],
  ]) {
    const f = writeLog(`vary_${tag}.log`, [pRow({ persona: 'baseline', seed: 1, ...patch })]);
    const rej = runReport([fileAlt1, f]);
    assert.equal(rej.status, 1, `expected mixed stream rejection for ${tag}`);
    assert.match(rej.stderr, /mixed stream settings/);
    assert.equal(rej.stdout, '');
    const ok = runReport(['--partition', '--json', fileAlt1, f]);
    assert.equal(ok.status, 0, ok.stderr);
    assert.equal(JSON.parse(ok.stdout).streams.length, 2);
  }
  // Repeat same file, mixed settings inside a single file (even with --partition), bad footer, unbalanced ledger, 800-step timeout, invalid types, pace disagreement.
  assert.equal(runReport(['--partition', fileAlt1, fileAlt1]).status, 1);
  const inFileMix = writeLog('infile_mix.log', [pRow({ seed: 1, turn_mode: 'alternating' }), pRow({ seed: 2, turn_mode: 'classic' })]);
  assert.equal(runReport(['--partition', inFileMix]).status, 1);
  const badFooter = path.join(dir, 'bad_footer.log'); extraPaths.push(badFooter);
  fs.writeFileSync(badFooter, 'RUN ' + JSON.stringify(pRow({ seed: 1 })) + '\nRUNS_COMPLETE 2\n');
  assert.equal(runReport([badFooter]).status, 1);
  const badCases = [
    [pRow({ economy: { ...econ, end: 99 } }), /unbalanced economy ledger/],
    [pRow({ terminal_reason: 'timeout', error: 'Campaign step limit reached.', battle_timeouts: 0 }), /800-step cap/],
    [pRow({ terminal_reason: 'timeout', battle_timeouts: 0 }), /800-step cap/],
    [pRow({ persona: 'bogus' }), /invalid persona/],
    [pRow({ persona: null }), /invalid persona/],
    [pRow({ cohort: 'bad' }), /invalid cohort/],
    [pRow({ turn_mode: 'bad' }), /invalid turn_mode/],
    [pRow({ bot_lock_react: 'yes' }), /invalid arm or bot_lock_react/],
    [pRow({ persona: 'novice', bot_lock_react: true, bot_lock_react_effective: true }), /contradictory bot_lock_react_effective/],
    [pRow({ persona: 'minmax', bot_lock_react: false, bot_lock_react_effective: false }), /contradictory bot_lock_react_effective/],
    [{ ...pRow(), sim_metrics: undefined }, /missing telemetry/],
    [pRow({ pace: { rounds: 10, idle_rounds: 1, positions: 2, sheltered: 0, unused_abilities: 0 } }), /decisions and pace must appear together/],
    [pRow({ pace: { rounds: 9, idle_rounds: 1, positions: 2, sheltered: 0, unused_abilities: 0 }, decisions: { combat: { move: [2, 2] } } }), /sim_metrics disagrees with pace/],
  ];
  for (const [idx, [row, re]] of badCases.entries()) {
    const f = writeLog(`bad_${idx}.log`, [row]);
    const r = runReport([f]);
    assert.equal(r.status, 1, `expected bad_${idx} rejection (${re})`);
    assert.match(r.stderr, re);
    assert.equal(r.stdout, '');
  }
  // Like shards combine cleanly without --partition; missing persona normalizes to baseline.
  const sh1 = writeLog('shard1.log', [pRow({ seed: 10, arm: 'sh', bot_lock_react: false })]);
  const sh2 = writeLog('shard2.log', [pRow({ persona: 'baseline', seed: 11, arm: 'sh', bot_lock_react: false })]);
  const shOk = runReport(['--json', sh1, sh2]);
  assert.equal(shOk.status, 0, shOk.stderr);
  assert.equal(JSON.parse(shOk.stdout).streams[0].cells[0].summary.n, 2);

  // 2. Plant all 9 outlier flags and boundary controls in BOTH alternating and classic modes!
  const facs = ['sunward', 'meridian', 'hullbreakers', 'chorus', 'glasswrights', 'eclipse'];
  const adms = ['vex', 'kade', 'grax', 'matriarch', 'saro', 'khaz'];
  for (const mode of ['alternating', 'classic']) {
    const m = (o = {}) => pRow({ turn_mode: mode, ...o });
    const runF = (name, rows, failFlag = true) => runReport([...(failFlag ? ['--fail-on-flag'] : []), '--json', writeLog(`${mode}_${name}.log`, rows)]);
    // ADMIRAL_OVERPOWERED & FACTION_OVERPOWERED: 4/4 Std -> HIGH (exit 2); 17/20 Std (85.0%) & 13/20 Vet (65.0%) & n=3 -> clean (exit 0).
    const afHigh = runF('af_hi', [1, 2, 3, 4].map(s => m({ seed: s, faction: 'sunward', admiral: 'vex', terminal_reason: 'won' })));
    assert.equal(afHigh.status, 2);
    const afFlags = JSON.parse(afHigh.stdout).outlier_flags.map(f => f.flag);
    assert.ok(afFlags.includes('ADMIRAL_OVERPOWERED') && afFlags.includes('FACTION_OVERPOWERED'));
    const afEqStd = runF('af_eq_std', Array.from({ length: 20 }, (_, i) => m({ seed: i + 1, faction: 'sunward', admiral: 'vex', terminal_reason: i < 17 ? 'won' : 'lost' })));
    assert.equal(afEqStd.status, 0);
    assert.equal(JSON.parse(afEqStd.stdout).outlier_flags.length, 0);
    const afEqVet = runF('af_eq_vet', Array.from({ length: 20 }, (_, i) => m({ seed: i + 1, difficulty: 'veteran', faction: 'sunward', admiral: 'vex', terminal_reason: i < 13 ? 'won' : 'lost' })));
    assert.equal(afEqVet.status, 0);
    assert.equal(JSON.parse(afEqVet.stdout).outlier_flags.length, 0);
    const afThin = runF('af_thin', [1, 2, 3].map(s => m({ seed: s, faction: 'sunward', admiral: 'vex', terminal_reason: 'won' })));
    assert.equal(afThin.status, 0);
    assert.ok(JSON.parse(afThin.stdout).insufficient_n.some(x => x.check === 'ADMIRAL_OVERPOWERED'));

    // COMBO_OUTLIER: Keystone Duo counted ONCE per run! 4 runs -> INSUFFICIENT_N (not 8!); 5 runs (5/5 Std) -> HIGH with denom 5.
    const kd4 = runF('kd4', [1, 2, 3, 4].map(s => m({ seed: s, faction: facs[s % 6], admiral: adms[s % 6], terminal_reason: 'won', sim_metrics: { duos: ['d_jugg'], keystone: 'd_jugg' } })));
    assert.equal(kd4.status, 0);
    assert.equal(JSON.parse(kd4.stdout).outlier_flags.filter(f => f.flag === 'COMBO_OUTLIER').length, 0);
    assert.ok(JSON.parse(kd4.stdout).insufficient_n.some(x => x.check === 'COMBO_OUTLIER' && x.combo === 'd_jugg' && x.n === 4));
    const kd5 = runF('kd5', [1, 2, 3, 4, 5].map(s => m({ seed: s, faction: facs[s % 6], admiral: adms[s % 6], terminal_reason: 'won', sim_metrics: { duos: ['d_jugg'], keystone: 'd_jugg', boss_relics: ['b_unfinished'] } })));
    assert.equal(kd5.status, 2);
    const cFlags = JSON.parse(kd5.stdout).outlier_flags.filter(f => f.flag === 'COMBO_OUTLIER');
    assert.equal(cFlags.find(f => f.combo === 'd_jugg').denom, 5);
    assert.equal(cFlags.find(f => f.combo === 'b_unfinished').denom, 5);

    // TURN_CAP_STALEMATE: recovered retreat timeout -> HIGH (exit 2), boss timeout -> HIGH (exit 2), legal round-30 win -> WARN (exit 0).
    const toRet = runF('to_ret', [m({ seed: 1, terminal_reason: 'won', battle_timeouts: 1, sim_metrics: { battle_rounds: [30, 5], max_battle_rounds: 30 } })]);
    assert.equal(toRet.status, 2);
    assert.equal(JSON.parse(toRet.stdout).outlier_flags.find(f => f.flag === 'TURN_CAP_STALEMATE').severity, 'HIGH');
    const toBoss = runF('to_boss', [m({ seed: 1, terminal_reason: 'timeout', sector: 3, battle_timeouts: 1, economy: { ...econ, s3_boss: { funds: 0, ships: 1, slots_filled: 0, slots: 2 } }, sim_metrics: { battle_rounds: [30], max_battle_rounds: 30, s3_boss_loss: true } })]);
    assert.equal(toBoss.status, 2);
    assert.equal(JSON.parse(toBoss.stdout).outlier_flags.find(f => f.flag === 'TURN_CAP_STALEMATE').severity, 'HIGH');
    const r30Win = runF('r30_win', [m({ seed: 1, terminal_reason: 'won', battle_timeouts: 0, sim_metrics: { battle_rounds: [30, 4], max_battle_rounds: 30 } })]);
    assert.equal(r30Win.status, 0);
    assert.equal(JSON.parse(r30Win.stdout).outlier_flags.find(f => f.flag === 'TURN_CAP_STALEMATE').severity, 'WARN');

    // NOVICE_FREE_WIN: 3/10 & 4/10 -> WARN (exit 0); 5/10 -> HIGH (exit 2); 2/10 -> clean.
    const novRows = wins => Array.from({ length: 10 }, (_, i) => m({ persona: 'novice', seed: i + 1, faction: facs[i % 6], admiral: adms[i % 6], terminal_reason: i < wins ? 'won' : 'lost' }));
    assert.equal(JSON.parse(runF('nov2', novRows(2)).stdout).outlier_flags.filter(f => f.flag === 'NOVICE_FREE_WIN').length, 0);
    for (const w of [3, 4]) {
      const r = runF(`nov${w}`, novRows(w));
      assert.equal(r.status, 0);
      assert.equal(JSON.parse(r.stdout).outlier_flags.find(f => f.flag === 'NOVICE_FREE_WIN').severity, 'WARN');
    }
    const nov5 = runF('nov5', novRows(5));
    assert.equal(nov5.status, 2);
    assert.equal(JSON.parse(nov5.stdout).outlier_flags.find(f => f.flag === 'NOVICE_FREE_WIN').severity, 'HIGH');

    // BLAST_ALLY_CANCEL: cancel_escort > 0 -> HIGH (exit 2) retaining arm and seed.
    const bCancel = runF('bcancel', [m({ seed: 77, arm: 'blast_arm', blast_stats: { ...zeroBlast, cancel_escort: 1 } })]);
    assert.equal(bCancel.status, 2);
    const bf = JSON.parse(bCancel.stdout).outlier_flags.find(f => f.flag === 'BLAST_ALLY_CANCEL');
    assert.equal(bf.arm, 'blast_arm');
    assert.equal(bf.seeds[0].seed, 77);

    // KITE_STALL_EXPLOIT: p95>=18, mean>1.35x, idle>base+15pp -> MEDIUM (exit 0 with --fail-on-flag); exact boundaries clean.
    const kP95 = runF('kp95', [m({ persona: 'kite', seed: 1, sim_metrics: { battle_rounds: [18, 5], max_battle_rounds: 18 } })]);
    assert.equal(kP95.status, 0);
    assert.ok(JSON.parse(kP95.stdout).outlier_flags.some(f => f.flag === 'KITE_STALL_EXPLOIT' && f.reasons.includes('p95>=18')));
    const kP95Eq = runF('kp95_17', [m({ persona: 'kite', seed: 1, sim_metrics: { battle_rounds: [17, 5], max_battle_rounds: 17 } })]);
    assert.equal(JSON.parse(kP95Eq.stdout).outlier_flags.filter(f => f.flag === 'KITE_STALL_EXPLOIT').length, 0);
    const kMeanEq = runF('kmean_eq', [
      m({ persona: 'baseline', seed: 1, sim_metrics: { battle_rounds: [10, 10], max_battle_rounds: 10, idle_rounds: 2 } }),
      m({ persona: 'kite', seed: 1, sim_metrics: { battle_rounds: [13, 14], max_battle_rounds: 14, idle_rounds: 6 } }),
    ]);
    assert.equal(JSON.parse(kMeanEq.stdout).outlier_flags.filter(f => f.flag === 'KITE_STALL_EXPLOIT').length, 0);
    const kMeanHi = runF('kmean_hi', [
      m({ persona: 'baseline', seed: 1, sim_metrics: { battle_rounds: [10, 10], max_battle_rounds: 10, idle_rounds: 2 } }),
      m({ persona: 'kite', seed: 1, sim_metrics: { battle_rounds: [14, 14], max_battle_rounds: 14, idle_rounds: 8 } }),
    ]);
    const kmFlag = JSON.parse(kMeanHi.stdout).outlier_flags.find(f => f.flag === 'KITE_STALL_EXPLOIT');
    assert.ok(kmFlag && kmFlag.reasons.includes('mean>1.35x_baseline') && kmFlag.reasons.includes('idle>baseline+15pp'));

    // Astra R1 Blocker 1: mixed telemetry shards (seed 1 DECISION_LOG-only + seed 2 SIM_METRICS-only) still flag KITE_STALL_EXPLOIT & kite pacing, while keeping p95 null without complete fight lengths.
    const decOnly = (persona, seed, rounds, idle) => {
      const row = m({ persona, seed, battles_fought: 2, pace: { rounds, idle_rounds: idle, positions: 10, sheltered: 0, unused_abilities: 0 }, decisions: { combat: { move: [2, 2] } } });
      delete row.sim_metrics;
      return row;
    };
    const mixShard1 = writeLog(`${mode}_mix_dec.log`, [decOnly('baseline', 1, 20, 2), decOnly('kite', 1, 28, 8)]);
    const mixShard2 = writeLog(`${mode}_mix_met.log`, [
      m({ persona: 'baseline', seed: 2, sim_metrics: { battle_rounds: [10, 10], max_battle_rounds: 10, idle_rounds: 2 } }),
      m({ persona: 'kite', seed: 2, sim_metrics: { battle_rounds: [14, 14], max_battle_rounds: 14, idle_rounds: 8 } }),
    ]);
    const mixJsonRes = runReport(['--json', mixShard1, mixShard2]);
    assert.equal(mixJsonRes.status, 0, mixJsonRes.stderr);
    const mixJson = JSON.parse(mixJsonRes.stdout);
    const mixKiteFlag = mixJson.outlier_flags.find(f => f.flag === 'KITE_STALL_EXPLOIT');
    assert.ok(mixKiteFlag && mixKiteFlag.reasons.includes('mean>1.35x_baseline') && mixKiteFlag.reasons.includes('idle>baseline+15pp'));
    assert.equal(mixKiteFlag.p95, null);
    assert.ok(mixJson.streams[0].gradients.some(g => g.startsWith('standard kite pacing vs baseline FLAG') && g.includes('long fights') && g.includes('stalling')));
    const mixPlain = runReport([mixShard1, mixShard2]);
    assert.equal(mixPlain.status, 0, mixPlain.stderr);
    assert.match(mixPlain.stdout, /14\.00\/N\/A\/N\/A/);
    // Negative control: partial fight lengths must NOT trigger p95>=18 even when the SIM_METRICS-only shard has round 18.
    const mixNoP95A = writeLog(`${mode}_mix_nop95_a.log`, [decOnly('baseline', 1, 20, 2), decOnly('kite', 1, 10, 1)]);
    const mixNoP95B = writeLog(`${mode}_mix_nop95_b.log`, [
      m({ persona: 'baseline', seed: 2, sim_metrics: { battle_rounds: [10, 10], max_battle_rounds: 10, idle_rounds: 2 } }),
      m({ persona: 'kite', seed: 2, sim_metrics: { battle_rounds: [18, 10], max_battle_rounds: 18, idle_rounds: 2 } }),
    ]);
    const mixNoP95 = runReport(['--json', mixNoP95A, mixNoP95B]);
    assert.equal(mixNoP95.status, 0, mixNoP95.stderr);
    assert.equal(JSON.parse(mixNoP95.stdout).outlier_flags.filter(f => f.flag === 'KITE_STALL_EXPLOIT').length, 0);

    // SKILL_GRADIENT_BROKEN: novice>=baseline, baseline>=minmax, hoard>spend+15pp (n>=6); exact 15pp control clean.
    const sgRows = [];
    for (let i = 0; i < 20; i++) {
      const f = facs[i % 6], a = adms[i % 6];
      sgRows.push(m({ persona: 'novice', seed: i + 1, faction: f, admiral: a, terminal_reason: i < 5 ? 'won' : 'lost' }));
      sgRows.push(m({ persona: 'baseline', seed: i + 1, faction: f, admiral: a, terminal_reason: i < 5 ? 'won' : 'lost' }));
      sgRows.push(m({ persona: 'minmax', seed: i + 1, faction: f, admiral: a, terminal_reason: i < 5 ? 'won' : 'lost' }));
      sgRows.push(m({ persona: 'econ_hoard', seed: i + 1, faction: f, admiral: a, terminal_reason: i < 14 ? 'won' : 'lost' }));
      sgRows.push(m({ persona: 'econ_spend', seed: i + 1, faction: f, admiral: a, terminal_reason: i < 10 ? 'won' : 'lost' }));
    }
    const sgRes = runF('sg_bad', sgRows);
    assert.equal(sgRes.status, 0);
    const sgPairs = JSON.parse(sgRes.stdout).outlier_flags.filter(f => f.flag === 'SKILL_GRADIENT_BROKEN').map(f => f.pair);
    assert.ok(sgPairs.includes('novice>=baseline') && sgPairs.includes('baseline>=minmax') && sgPairs.includes('econ_hoard>econ_spend+15pp'));
    const sgEq15 = runF('sg_eq15', Array.from({ length: 20 }, (_, i) => [
      m({ persona: 'econ_hoard', seed: i + 1, faction: facs[i % 6], admiral: adms[i % 6], terminal_reason: i < 13 ? 'won' : 'lost' }),
      m({ persona: 'econ_spend', seed: i + 1, faction: facs[i % 6], admiral: adms[i % 6], terminal_reason: i < 10 ? 'won' : 'lost' }),
    ]).flat());
    assert.equal(JSON.parse(sgEq15.stdout).outlier_flags.filter(f => f.flag === 'SKILL_GRADIENT_BROKEN').length, 0);

    // ECON_STARVATION: econ_spend 10 dips & 0 comebacks -> INFO; minmax avg <1 Mk -> INFO; controls clean.
    const esSpend = runF('es_spend', Array.from({ length: 10 }, (_, i) => m({ persona: 'econ_spend', seed: i + 1, faction: facs[i % 6], admiral: adms[i % 6], terminal_reason: 'lost', sim_metrics: { sub35_dips: 1, min_fleet_hull_pct: 25, comeback_win: false } })));
    assert.equal(esSpend.status, 0);
    assert.ok(JSON.parse(esSpend.stdout).outlier_flags.some(f => f.flag === 'ECON_STARVATION' && f.reason === 'no_comeback_wins'));
    const esMm = runF('es_mm', [1, 2, 3, 4].map(s => m({ persona: 'minmax', seed: s, faction: facs[s % 6], admiral: adms[s % 6], terminal_reason: s <= 2 ? 'won' : 'lost', shop_buys: { mk: s === 1 ? 0 : 1 } })));
    assert.ok(JSON.parse(esMm.stdout).outlier_flags.some(f => f.flag === 'ECON_STARVATION' && f.reason === 'low_mk_bought'));

    // Clean 7-pilot matrix control: 0 flags, exit 0 with --fail-on-flag.
    const cleanRows = [];
    const winPlan = { novice: 2, aggro: 6, kite: 6, econ_hoard: 5, baseline: 6, econ_spend: 7, minmax: 9 };
    for (const [pilot, wins] of Object.entries(winPlan)) {
      for (let i = 0; i < 12; i++) {
        const won = i < wins;
        const dipped = pilot === 'econ_spend' && i < 10;
        cleanRows.push(m({
          persona: pilot, seed: i + 1, faction: facs[i % 6], admiral: adms[i % 6],
          terminal_reason: won ? 'won' : 'lost', shop_buys: { mk: pilot === 'minmax' ? 2 : 1 },
          sim_metrics: {
            battle_rounds: [5, 6], max_battle_rounds: 6, idle_rounds: 1, kited_rounds: 1,
            sub35_dips: dipped ? 1 : 0, min_fleet_hull_pct: dipped ? 28 : 70, comeback_win: dipped && won,
          },
        }));
      }
    }
    const cleanRes = runF('clean7', cleanRows);
    assert.equal(cleanRes.status, 0, cleanRes.stderr);
    assert.equal(JSON.parse(cleanRes.stdout).outlier_flags.length, 0);
  }
  console.log('PASS: paired trials, runs, persona partitioning, and all 9 outlier screens verified');
} finally {
  for (const file of [controlPath, treatmentPath, ...extraPaths]) {
    if (fs.existsSync(file)) fs.unlinkSync(file);
  }
  fs.rmdirSync(dir);
}
