'use strict';

const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const comparator = path.resolve(__dirname, '../../../godot/rules/sim/compare_trials.js');
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'compare-trials-'));
const controlPath = path.join(dir, 'control.log');
const treatmentPath = path.join(dir, 'treatment.log');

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
  console.log('PASS: paired trials and runs require a completion marker, planned count and matching keys');
} finally {
  for (const file of [controlPath, treatmentPath]) {
    if (fs.existsSync(file)) fs.unlinkSync(file);
  }
  fs.rmdirSync(dir);
}
