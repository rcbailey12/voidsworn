'use strict';
// Issue 4387: the "Where Ryan Plays" job. CPU only, no network. Every file it writes is in a scratch folder it removes, with
// a made-up home folder and profile, so Ryan's gpu_go.txt, Desk and game profile are never opened. Where Godot and an
// imported project are at hand it also runs the capture script's own headless --selftest.
// Found by run_all_checks.js through its name.
const assert = require('node:assert/strict');
const { spawn } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { verdictsAt, looseAt, timeline, round4ChairGate, CLAUSE_PARTS } = require('../../../tools/pc/review_verdict.js');
const { headReviewed } = require('./waiting_work.js');

const ROOT = path.resolve(__dirname, '../../..');
const at = (...parts) => path.join(ROOT, ...parts);
const read = file => fs.readFileSync(at(file), 'utf8');
const BAT = 'tools/pc/jobs/where_ryan_plays.bat';
const PY = 'tools/pc/jobs/where_ryan_plays_sheets.py';
const GD = 'godot/bench/where_ryan_plays.gd';
const SHA = 'a'.repeat(40);
const VERSION = '0123456789ab';   // tools_live folders are 12 characters of main's tools tree
const GROUPS = ['ships', 'sun_stills', 'sun_clip', 'flagships', 'craft_trails', 'stopped_wake', 'one_shot_kill', 'battle_end_kill'];
const SHIPS = ['V18_51', 'V16_37', 'I8_37', 'D20_23', 'D22_23', 'H8_23', 'C14s_23', 'B22_11'];
const FLAGSHIPS = ['V17_37', 'H10_23', 'C16s_23', 'I16_11', 'D22_23', 'B22_11'];
const FACTIONS = ['chorus', 'eclipse', 'glasswrights', 'hullbreakers', 'meridian', 'sunward'];

let failures = 0;
function check(name, test) {
  try {
    test();
    console.log('PASS: ' + name);
  } catch (err) {
    failures++;
    console.log('FAIL: ' + name + '\n' + String(err.message || err).split('\n').slice(0, 25).map(l => '      ' + l).join('\n'));
  }
}
async function inScratch(test) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'where ryan plays '));   // a space, so unquoted paths show
  try {
    return await test(dir);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
  }
}
const put = (file, text) => {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, text);
};

// ------------------------------------------------------------------ the shot list
const plan = JSON.parse(read('godot/bench/where_ryan_plays.json'));
const group = Object.fromEntries(plan.groups.map(g => [g.id, g]));
const gd = read(GD);
const bat = read(BAT);
const code = bat.split(/\r\n/).filter(line => !/^\s*rem\b/i.test(line));
const steps = code.join('\n');

check('the shot list has the 8 groups, in order', () => assert.deepEqual(plan.groups.map(g => g.id), GROUPS));
check('the shot list has the 12 hull codes', () => {
  assert.deepEqual(group.ships.codes, SHIPS);
  assert.deepEqual(group.flagships.ships.map(s => s.code), FLAGSHIPS);
  const all = new Set([...SHIPS, ...FLAGSHIPS, group.stopped_wake.code, group.one_shot_kill.code, group.battle_end_kill.code,
    ...group.craft_trails.rows.map(r => r.code).filter(Boolean)]);
  assert.deepEqual([...all].sort(), [...new Set([...SHIPS, ...FLAGSHIPS])].sort());
  assert.equal(all.size, 12);
});
check('the shot list has the cameras, clocks and lengths the issue names', () => {
  assert.deepEqual(group.ships.cams, [26, 60, 170]);
  assert.deepEqual(group.stopped_wake.cams, [26, 60, 170]);
  assert.equal(group.stopped_wake.code, 'D22_23');
  assert.equal(group.stopped_wake.hold_s, 6);
  assert.deepEqual(group.sun_stills.clocks_s, [0, 600, 3600, 7200]);
  assert.equal(plan.clip_fps, 30);
  assert.equal(group.sun_clip.frames, 600);
  assert.equal(group.sun_clip.seconds * plan.clip_fps, group.sun_clip.frames);
  assert.deepEqual(group.craft_trails.rows.map(r => r.fac).sort(), FACTIONS);
  assert.equal(group.battle_end_kill.tail_s, 3);
  assert.equal(group.battle_end_kill.scenario.enemies.length, 1, 'the last enemy must be the only one');
  assert.equal(group.battle_end_kill.ends_battle, true);
  for (const id of ['one_shot_kill', 'battle_end_kill']) assert(group[id].min_size >= 0.6, id);
  assert.deepEqual(plan.sheet, { width: 1280, max_height: 720 });
});
check('the driver refuses a real profile and draws every group that is not the look bench', () => {
  assert.match(gd, /PROFILE\.refusal\("where_ryan_plays\.gd"\)[\s\S]{0,60}if refusal != "":\s*\n\s*_refuse\(refusal\)\s*\n\s*return/);
  for (const g of plan.groups.filter(g => g.driver !== 'look_bench')) assert(gd.includes('"' + g.id + '"'), g.id + ' is not in the driver');
  assert.match(gd, /quit\(3 if blocks else 4\)/);
  assert.match(gd, /hs_spin_offset/);
  // both are run for real by --selftest below, where there is a Godot
  assert.match(gd, /"3_core", func\(\) -> bool: return core_gone\(b\.gfx, victim\)/, 'the core still must wait for the real core');
  assert.match(gd, /func core_gone[\s\S]{0,260}not ship\.death_core_pending/);
  assert.match(read(GD + '.uid'), /^uid:\/\/[a-y0-8]{10,13}\r?\n$/);
});
check('the bench README names the job, every group and the dry run', () => {
  const readme = read('godot/bench/README.md');
  for (const word of ['where_ryan_plays.bat', '--rehearse', ...GROUPS]) assert(readme.includes(word), word);
});

// ------------------------------------------------------------------ the job file, as text
check('the job is CRLF, queued as staged, and has no solo step', () => {
  assert(!/[^\r]\n/.test(bat) && !/\r(?!\n)/.test(bat), 'line endings are not all CRLF');
  assert(/^[\t\r\n\x20-\x7e]*$/.test(bat), 'not plain ASCII');
  const modes = bat.match(/^\s*rem\s+PC_GPU_QUEUE=.*$/gim) || [];
  assert.equal(modes.length, 1);
  assert.match(modes[0].trim(), /^rem PC_GPU_QUEUE=staged \d+ \d+$/);
  assert.doesNotMatch(steps, /\bsolo\b/i);
  assert.match(steps, /^set "OJ_SLOTS=1"$/m);
  assert.match(steps, /^set "OJ_SLOT_KIND=gpu"$/m);
  assert.match(steps, /^set "JW_CAPTURE_FIRST=1"$/m);
});
check('the job takes its head, gate and gpu_go.txt check only from the installed version the queue prepared', () => {
  assert.doesNotMatch(steps, /current\.txt|set "HEAD=%OPUS_JOB_HEAD%"/);
  assert.match(steps, /^set "LIVE=%USERPROFILE%\\Downloads\\voidsworn_test\\tools_live\\%TLV%\\pc"$/m);
  assert.match(steps, /^set "HEAD=%LIVE%\\jobs\\opus_job_head\.bat"$/m);
  assert.match(steps, /"%LIVE%\\jobs\\where_ryan_plays_sheets\.py" gate --commit %PIN_HEAD% /);
  assert.match(steps, /-File "%LIVE%\\capture_preflight\.ps1" -Gpu /);
});
check('the job never turns the real profile on and never writes to the Desk', () => {
  assert.doesNotMatch(steps, /set\s+"?PC_REAL_PROFILE/i);
  assert.doesNotMatch(steps, /PC_KEEP_GODOT_PROFILE|TMO_REAL|voidsworn_test\\desk/i);
});
check('every Godot start goes through the watchdog and every label exists', () => {
  const starts = code.filter(line => line.includes('--path "%OJ_REPO%\\godot"'));
  assert.equal(starts.length, 2);
  for (const line of starts) {
    assert.match(line, /call "%JW%" run \d+ "%JW_GODOT%" --path /);
    assert.match(line, /set "JW_CONTINUE=1"/);
    assert.match(line, /set "JW_EXPECT=%RAW%\\/);
  }
  assert.equal(code.filter(line => /"%JW_GODOT%"/.test(line) && !/call "%JW%" run |slotpayloads/.test(line)).length, 0);
  for (const [, label] of steps.matchAll(/\b(?:call\s+:|goto\s+:?)(\w+)/gi)) assert.match(steps, new RegExp('^:' + label + '$', 'm'), label);
  for (const [, name] of steps.matchAll(/set "JW_STEP=([^"]*)"/g)) assert.doesNotMatch(name, /[()]/);
});
check('the job draws the shot list: the same ships and cameras, and one step a group', () => {
  assert(steps.includes('--fleet-codes ' + SHIPS.join(',') + ' '), 'ship codes');
  assert(steps.includes('--fleet-skies ' + group.ships.sky + ' --fleet-cams ' + group.ships.cams.join(',') + ' '), 'sky or cameras');
  const loop = steps.match(/^for %%G in \(([^)]*)\) do call :group %%G$/m);
  assert.deepEqual(loop && loop[1].split(' '), GROUPS.filter(g => g !== 'ships'));
  const need = steps.match(/set "OJ_NEED_HULLS=([^"]*)"/)[1].split(' ');
  for (const hull of [...SHIPS, ...FLAGSHIPS]) assert(need.includes(hull), hull + ' is not required up front');
});

check('the packet expects the names and sizes look_bench really writes', () => {
  const bench = read('godot/bench/look_bench.gd');
  for (const line of ['const FLEET_CELL := Vector2i(400, 240)', 'var name := "%02d_%s.png" % [n, fc[1]] if cr == 170 else "%02d_%s__c%d.png" % [n, fc[1], cr]',
    'Vector2i(mini(W, roundi(FLEET_CELL.x * 170.0 / cr)), mini(H, roundi(FLEET_CELL.y * 170.0 / cr)))', '"file": "fleet/%s/%s" % [sky[0], name]']) assert(bench.includes(line), 'look_bench.gd changed: ' + line);
  assert(read(PY).includes('BENCH_CELL, BENCH_CAM = (400, 240), 170 '), 'the packet script no longer uses that cell');
});

// ------------------------------------------------------------------ the gate, in Python with a made-up GitHub
const py = require('./find_python').findPython(['PIL']);
// Issue 4736: one table of pull requests for every reader: review_verdict.js, the hourly sweep in waiting_work.js, and the gate of this job.
// "want" is each family's word at HEAD: "pass", "hold", or "gone" for a pass with more words on its line, which review_verdict.js counts as a
// hold. Neither lets the PR through with it, whoever else passed. "gate" says if the Chair gate stops the PR. The texts of the first rows are real comments, by their number. Every reader also has to
// give the same last answer on each row, let it through or not, and here that is what the job's own gate says with green checks.
const HEAD = 'a1'.repeat(20), PAST = 'b2'.repeat(20), OLDER = 'c3'.repeat(20);
const verdictTag = (who, word, at = HEAD, round = 2) => `<!-- vs-verdict reviewer=${who} round=${round} verdict=${word} at=${at} -->`;
const holdTag = (who, at = HEAD) => `<!-- vs-hold reviewer=${who} at=${at} -->`, chairTag = (action, round, at = HEAD) => `<!-- vs-chair action=${action} round=${round} at=${at} -->`;
const cleared = (round, at = HEAD, top = 'Chair Gate: cleared', notes = '') => [top, notes, chairTag('clear', round, at)].filter(Boolean).join('\n\n');
const passLine = (who, at = HEAD) => `${who} blind review R2: CODE PASS at ${at}`, tagged = (who, notes = '', at = HEAD) => [passLine(who, at), ...notes ? [notes] : [], verdictTag(who, 'CODE_PASS', at)].join('\n\n');
const ARTOO = '**Artoo’s review:** Small remaining live sweep classification gap (not a new merge gate). The 18:13 UTC [#3222](https://github.com/rcbailey12/voidsworn/issues/3222) report puts #4697 in `Needs fix (Artoo)` even though its exact R4 [All checks](https://github.com/rcbailey12/voidsworn/actions/runs/51981530057/job/160733446919) passed on rerun. I\'ve marked the [original CI observation](https://github.com/rcbailey12/voidsworn/pull/4697#issuecomment-8099281242) RESOLVED, explicitly not a code verdict. At R2 `' + HEAD + '`, `contrib/opus/tools/waiting_work.js:424-426,443,458,472` still treats every exact-head Artoo review opener as a standing fix, regardless of its actual text; the resolved comment still matches. Please retain real Artoo technical findings but distinguish explicitly resolved CI observations (and informational notes) from actionable holds. A fixture with the actual #4697 comment, successful rerun and outstanding independent review would prevent sending another fix job when a review is needed. If deliberately outside this parser consolidation, keep as a narrow follow-up rather than adding review rounds.';
const CHAIR = {
  8090688774: 'Chair Gate: cleared (R6 cached-deal R._end_hold reset and full blow() ship restore).\n\nRound 5 blind review returned Neon Seat 2 `CODE PASS` (9/9 planted probes caught & shrunk cleanly) and Astra Seat 1 `FIX FIRST` on one pinpoint 1-line shrinker bug + 1 clean follow-up:\n1. `godot/tools/ci/fuzz_kit.gd:167`: when N10 catches an open blow (`R._end_hold == true`), `_half_done` stayed false, so a cached deal restored the board while keeping `R._end_hold == true`, causing the shrinker to blame an unrelated step whose replay passed cleanly.\n\nInvariant & self-test for R6:\n- `fuzz_kit.gd:167` refreshes rules whenever `_half_done or R._end_hold` (and check any other persistent `R.*` hold/transient flag!), pinned by a `c_kit` self-test.',
  8090569666: 'Chair Gate: cleared (R5 mid-sentence stop clauses and independent full-sweep gate).\n\nRound 4 blind review returned Neon Seat 2 `CODE PASS` (396 adversarial parity cases, 1,800+ ReDoS probes, all 5 suites) and Astra Seat 1 `FIX FIRST` on 2 pinpoint remaining gaps:\n1. Mid-sentence explicit stop clauses: `BARE` required sentence-start anchoring, so introductory prose before a hold (`"The test failed, so please hold this PR."` or `"..., so keep auto-merge off"`) bypassed the stop in both readers.',
  8092238801: 'Chair Gate: cleared. Invariant: automated front_end_shots / C37 campaign entry stays synchronous like the recorder so scripted captures open immediately, and every showcase and FX atlas request (including already-THREAD_LOAD_FAILED entries) retires cleanly inside the shared timed drain without bypassing the drain cap. Fuzzer: godot/main/test/campaign_host_prefetch_burn6_check.gd.',
  8092232722: 'Chair Gate: cleared. Invariant: map3d.gd never invokes synchronous main-thread load(path) or SV.collect_prefetched(p) unless the resource is already cached or at THREAD_LOAD_LOADED; every unresolved, retired, forgotten, or failed worker path returns the stand-in and stays strictly worker-only through retirement and handoff. Fuzzer: godot/ui/campaign/test/map3d_slice_burn6_check.gd.',
  8089617430: 'Chair Gate: cleared (R4 map3d failed-read, escort-token refresh, and cover-wait detach invariants).\n\nRound 3 blind review returned Neon Seat 2 `CODE PASS` (112/112 slice checks, 9/9 adjacent checks) and Astra Seat 1 `FIX FIRST` on 2 blockers + 1 teardown edge.',
};
// What the Chair could write after "cleared" and still leave the ruling open. The first two and the first of the last line are Astra's repros on 4757.
const CONDITIONS = ['(R4 only if tests pass)', '(R4 pending test results)', '(R4 _pending_)', '(R4 __HOLD__)', '(R4 _not yet_)', '(R4 __DO_NOT_MERGE__)', '(R4 awaiting tests)', '(R4 as soon as the suite is green)', '(R4 with tests to follow)', '(R4 provided the lint is green)', '(R4 in principle)', '(R4 provisional)', '(R4 only after the bench)',
  '(R4 stop)', '(R4 STOP the queue)', '(R4). Invariant: pending.', '(R4). Invariant: to follow.', '(R4). Invariant: fine if the suite passes.', '(R4). Invariant: pending test results.', '(R4). Invariant: STOP.', '(R4). Invariant: FIX FIRST.', '(R4). Invariant: FIX FIRST - holds', '(R4 CI: FIX FIRST)', '(R4), pending tests', 'if tests pass',
  // An order is no sentence about the code, however long it is and wherever in the sentence it stands.
  ...['WAIT for the rerun before starting R5.', 'WAIT until the old caches hold.', 'no. Fuzzer: x.gd.', 'hold for the rerun before starting R5.', 'please hold R5 for the rerun to come back.', 'HOLD R5 while the old caches hold.', 'pending the rerun of the long lane tonight.', 'pause R5 for the rerun to come back.', 'request another rerun before anyone starts R5.', 'all seats wait for the rerun before starting R5.', 'the split starts unless the rerun turns red.', 'the FX atlas request waits for the rerun of R4.'].map(text => '(R4). Invariant: ' + text)];
const SHARED = (() => {
  const failed = (round, who = 'Astra', at = PAST) => `${who} blind review R${round}: FIX FIRST at ${at}`, LOUD = 'It returns `[]` (never passing `{}`).\n\nStop. This is a request: DO NOT MERGE unless R._end_hold is off (not a new merge gate).\n\nWithdrawn.\n\nVerdict: FIX FIRST';
  const row = (name, want, posts, gate = false) => ({ name, want, gate, posts: posts.map((post, i) => ({ body: post, minute: 10 * (i + 1), ...typeof post === 'string' ? {} : post })) });
  return [
    ...Object.entries(CHAIR).flatMap(([id, text]) => [row('Chair ruling ' + id, {}, [failed(6), text]), row('Chair ruling ' + id + ' before the last failed round', {}, [text, failed(6)], true), row('Chair ruling ' + id + ' beside two passes', { neon: 'pass', codex: 'pass' }, [failed(4), text, passLine('Neon'), tagged('Astra')])]),
    row('Neon review 8097406045', { neon: 'pass' }, [tagged('Neon', 'It takes the `kit_override is Array` branch and returns `[]` without invoking `LIVING.wreck_pieces_strict()` (never passing `{}`). All three call sites pass it.')]),
    row('Artoo note 8100199749', {}, [ARTOO]), row('Artoo note 8100199749 after two passes', { neon: 'pass', codex: 'pass' }, [passLine('Neon'), passLine('Astra'), ARTOO]),
    // The label only takes away its own words. A real stop beside it still holds.
    ...['Do not merge this PR.', 'Verdict: FIX FIRST', 'Hold this PR.', 'Please keep auto-merge off.', 'DO NOT MERGE - blocker: the shield row crashes.', 'Do not merge. Blocker in row 4.'].map(stop => row('an Artoo note under that label with ' + stop, { board: 'hold' }, ['**Artoo’s review:** A small gap (not a new merge gate). ' + stop])),
    ...['a clean note, non-blocking.', 'one gap, not merge-blocking.', 'one gap, not a merge blocker.', 'one gap, NOT A BLOCKER.'].map(text => row('an Artoo note: ' + text, {}, ['**Artoo’s review:** ' + text])),
    // A valid tag is all that is read, and the same words with no tag still count.
    row('a tagged pass over loud words', { neon: 'pass' }, [tagged('Neon', LOUD)]), row('the same words with no tag', { neon: 'hold' }, [passLine('Neon') + '\n\n' + LOUD]),
    row('a tagged pass with a second commit below', { neon: 'pass' }, [`Neon blind review R2: CODE PASS\n\nHead: ${HEAD}\nBase: ${PAST}\n\n${verdictTag('neon', 'CODE_PASS')}`]),
    row('a tagged pass and an older hold', { neon: 'pass' }, ['Neon: HOLD', tagged('Neon', LOUD)]),
    row('a tagged pass of the past', {}, [tagged('Neon', '', PAST)]),
    // A tag that says something else than its first line is no valid one.
    row('a tag of another reviewer', {}, [passLine('Neon') + '\n\n' + verdictTag('astra', 'CODE_PASS')]), row('a tag of another commit', {}, [passLine('Neon') + '\n\n' + verdictTag('neon', 'CODE_PASS', PAST)]),
    row('a tag of a pass under a hold', { neon: 'hold' }, ['Neon blind review R2: FIX FIRST at ' + HEAD + '\n\n' + verdictTag('neon', 'CODE_PASS')]), row('a tag of a pass under notes that hold', { neon: 'hold' }, ['Notes.\n\nVerdict: FIX FIRST\n\n' + verdictTag('neon', 'CODE_PASS')]),
    row('a pass taken back on its own line', { neon: 'gone' }, [passLine('Neon') + ', withdrawn\n\n' + verdictTag('neon', 'CODE_PASS')]), row('a lone tag of a pass', {}, [verdictTag('neon', 'CODE_PASS')]),
    row('a tagged pass that is an example', {}, ['Post it like this.\n\n```\n' + tagged('Neon') + '\n```']),
    // FIX_FIRST holds its own commit, whatever the text says.
    row('a FIX_FIRST tag under a pass', { neon: 'hold' }, [passLine('Neon') + '\n\n' + verdictTag('neon', 'FIX_FIRST')]), row('a lone FIX_FIRST tag', { codex: 'hold' }, [verdictTag('astra', 'FIX_FIRST')]),
    row('a FIX_FIRST tag of the past that names the head', {}, ['Neon blind review R2: FIX FIRST at ' + PAST + '\n\nThe next push is ' + HEAD + '.\n\n' + verdictTag('neon', 'FIX_FIRST', PAST)]),
    row('a FIX_FIRST tag beside a hold of another reviewer', { neon: 'hold', codex: 'hold' }, ['Neon blind review R2: FIX FIRST at ' + HEAD + '\n\n' + verdictTag('astra', 'FIX_FIRST')]),
    // vs-hold holds every head until that family passes this one.
    row('a vs-hold on the past', { neon: 'hold' }, [holdTag('neon', PAST)]), row('a vs-hold under a pass', { neon: 'hold' }, [passLine('Neon') + '\n\n' + holdTag('neon')]), row('a vs-hold above other words', { neon: 'hold' }, [holdTag('neon') + '\n\nMore to come. All good so far.']),
    row('a vs-hold and a pass of the same reviewer', { neon: 'pass' }, [holdTag('neon', PAST), tagged('Neon')]), row('a vs-hold and a pass of the same family', { codex: 'pass' }, [holdTag('codex', PAST), tagged('Astra')]), row('a vs-hold and a pass of the past', { neon: 'hold' }, [holdTag('neon'), tagged('Neon', '', PAST)]),
    row('a vs-hold and a pass of another family', { neon: 'hold', codex: 'pass' }, [holdTag('neon'), tagged('Astra')]), row('a vs-hold by another name of the family', { neon: 'hold' }, [holdTag('Gemini')]),
    ...['artoo', 'nean', 'board'].map(who => row('a vs-hold of ' + who, { board: 'hold' }, [holdTag(who)])), row('two vs-holds', { neon: 'hold', codex: 'hold' }, [holdTag('neon') + '\n' + holdTag('astra')]),
    row('a vs-hold above a tagged pass', { neon: 'hold' }, [passLine('Neon') + '\n\n' + holdTag('neon') + '\n\n' + verdictTag('neon', 'CODE_PASS')]),
    row('a vs-hold in a review of the past', { neon: 'hold' }, [{ body: 'Not yet.\n\n' + holdTag('neon', PAST), state: 'COMMENTED', on: PAST }]), row('a tagged pass in a review', { neon: 'pass' }, [{ body: tagged('Neon', LOUD), state: 'COMMENTED', on: HEAD }]), row('a tagged pass in a review of the past', {}, [{ body: tagged('Neon'), state: 'COMMENTED', on: PAST }]),
    ...[['a quote', '> ' + holdTag('neon')], ['a code span', '`' + holdTag('neon') + '`'], ['a code block', '```\n' + holdTag('neon') + '\n```\n\nSo.'], ['a placeholder', holdTag('NAME', 'SHA')], ['one in brackets', holdTag('<name>', '<head>')], ['no line of its own', 'See ' + holdTag('neon')]].map(([name, text]) => row('no vs-hold: ' + name, {}, ['Notes.\n\n' + text])),
    // A hold with a slip in it still holds. A clear with one clears nothing.
    ...[['a short commit', holdTag('neon', HEAD.slice(1))], ['eight digits', holdTag('neon', HEAD.slice(0, 8))], ['no commit', holdTag('neon').replace(/ at=\w+/, '')], ['a word more', holdTag('neon').replace(' at=', ' soon at=')], ['a longer name', holdTag('gemini-neon')]].map(([name, text]) => row('a vs-hold with ' + name, { neon: 'hold' }, [passLine('Neon'), 'Notes.\n\n' + text])),
    row('a vs-chair hold with no commit', { chair: 'hold' }, ['<!-- vs-chair action=hold round=2 -->'], true), row('a vs-chair clear with a short commit', {}, [failed(3), 'Split.\n\n' + chairTag('clear', 3, HEAD.slice(1))], true),
    // vs-chair: only its own clear lifts its hold, and it lifts nothing else.
    row('a vs-chair clear', {}, [failed(3), cleared(3, HEAD, undefined, LOUD)]), row('a vs-chair clear of an older round', {}, [failed(3), failed(4), cleared(3)], true),
    row('a vs-chair clear with loud words above it', { board: 'hold' }, [failed(3), LOUD + '\n\n' + chairTag('clear', 3)], true),
    row('a vs-chair hold', { chair: 'hold' }, [chairTag('hold', 1)], true), row('a vs-chair hold and a pass', { chair: 'hold', neon: 'pass' }, [chairTag('hold', 1, PAST), tagged('Neon')], true), row('a vs-chair hold and its clear', { neon: 'pass' }, [chairTag('hold', 1), tagged('Neon'), cleared(1)]),
    row('a vs-chair hold and a ruling in words', { chair: 'hold' }, [chairTag('hold', 1), CHAIR[8089617430]], true), row('a vs-chair clear and a Board veto', { board: 'hold' }, ['Board: VETO', cleared(9)]),
    row('a vs-chair clear under words that stop', { board: 'hold' }, [failed(3), 'Chair Gate: NOT cleared\n\n' + chairTag('clear', 3)], true), row('a vs-chair clear above other words', {}, [failed(3), chairTag('clear', 3) + '\n\nMore.'], true),
    // Line 1 of a clear is the plain ruling and nothing else (RULEBOOK 2.10). "(R3)." is the first real one, comment 8105561777. With any other first
    // line, or none, the tag clears nothing. What the ruling was about goes below it, so a condition has no place on it (Astra on 4757).
    ...['Chair Gate: cleared', 'Chair Gate: cleared.', 'Chair Gate: cleared (R3).', 'Chair Gate: cleared for R4.', 'Board Chair: cleared', '**Chair Gate: cleared.**', '### Chair Gate: cleared'].map(top => row('a vs-chair clear under ' + top, {}, [failed(3), cleared(3, HEAD, top)])),
    ...['', ...CONDITIONS.map(words => `Chair Gate: cleared ${words}`), 'Chair Gate: cleared (R4 stop clauses and R._end_hold).', 'Chair Gate: cleared (R3). Invariant: it returns `null` unless it is cached. Fuzzer: x.gd.', 'Chair Gate: cleared (R3 of the queue)', 'Chair Gate: cleared `now`', 'Chair Gate (R3): cleared', 'Stop-clause parser split into #4800.', 'Hold lifted.', 'No blockers left, the PR is split.', 'Chair Gate: stop clauses and the hold flag are split out.', 'Chair Gate: cleared, not a new merge gate.', 'The PR is split.', 'Chair Gate: cleared (R4 pending).', 'Chair Gate: cleared (R4 provisional).', 'Chair Gate: cleared (R4). Invariant: DO NOT MERGE - blocker in row 4.', 'Chair Gate: ~~cleared~~', '> Chair Gate: cleared', 'Notes.\n\nChair Gate: cleared',
      'HOLD', 'Chair Gate: hold.', 'Chair Gate: hold until CI is green', 'Not cleared.', 'Chair Gate: not yet cleared', 'Do not merge this.', 'Board Chair: stop the merge', 'Wait for Ryan.', 'Pending.', 'Withdrawn',
      // Neon's repros on 4757: a second word on the line takes the ruling back.
      'Chair Gate: cleared, but DO NOT MERGE.', 'Chair Gate: cleared, but FIX FIRST.', 'Chair Gate: cleared (R4 the queue). FIX FIRST.', 'Chair Gate: cleared conditionally', 'Chair Gate: cleared subject to CI', 'Chair Gate: cleared (conditional on green checks)', 'Chair Gate: not a new merge gate.', 'Not a merge blocker.\n\nDo not merge.',
      'Chair Gate: cleared (R4 the queue). Invariant: it is final subject to a second look.'].map(top => ({ ...row('no vs-chair clear under ' + top, {}, [failed(3), passLine('Neon'), passLine('Astra'), cleared(3, HEAD, top)], true), any: true })),
    // The same rulings with no tag. The brackets there may say what the ruling is about, and no more.
    ...CONDITIONS.map(words => row('no ruling in words: Chair Gate: cleared ' + words, { neon: 'pass', board: 'hold' }, [failed(4), 'Chair Gate: cleared ' + words, tagged('Neon')], true)),
    // The commit that failed is the one on the plain FIX FIRST line, never the one of a tag that says something else. PAST failed here.
    ...Object.entries({ 'a leftover pass tag': [failed(3), verdictTag('astra', 'CODE_PASS', OLDER)], 'a FIX_FIRST tag of another commit': [failed(3), verdictTag('astra', 'FIX_FIRST', OLDER, 3)], 'the start of a delta': [`Astra blind review R3 (delta from ${OLDER}): FIX FIRST at ${PAST}`],
      'a hidden note': [`<!-- after ${OLDER} -->\n${failed(3)}`], 'a Head line': [`Astra blind review R3: FIX FIRST\n\nBase: ${OLDER}\nHead: ${PAST}`, verdictTag('astra', 'CODE_PASS', OLDER)], 'pipes': [`FIX FIRST | Astra 6.3 blind review R3 | ${PAST}`, verdictTag('astra', 'CODE_PASS', OLDER)] })
      .flatMap(([name, lines]) => [[PAST, false], [OLDER, true], [HEAD, false]].map(([at, gate]) => row(`round 3 failed under ${name}, two passes and a clear at ${at.slice(0, 2)}`, { neon: 'pass', codex: 'pass' }, [lines.join('\n\n'), tagged('Neon'), tagged('Astra'), cleared(3, at)], gate))),
    // Where the plain line names no commit, a tag that counts for nothing gives it none, and only a clear of the head will do.
    ...[verdictTag('astra', 'CODE_PASS', OLDER), chairTag('clear', 3, OLDER)].flatMap(tag => [[OLDER, true], [HEAD, false]].map(([at, gate]) => row(`round 3 failed with no commit over ${tag.slice(5, 14)} and a clear at ${at.slice(0, 2)}`, { neon: 'pass', codex: 'pass' }, ['Astra blind review R3: FIX FIRST\n\n' + tag, tagged('Neon'), tagged('Astra'), cleared(3, at)], gate))),
    row('a FIX FIRST with no commit over a leftover pass tag holds every head', { codex: 'hold', neon: 'pass' }, ['Astra blind review R1: FIX FIRST\n\n' + verdictTag('astra', 'CODE_PASS', OLDER), tagged('Neon')]),
    // A clear is for one stop: of its round or a later one, at the commit that failed or this head. An older commit clears nothing.
    ...[[3, HEAD, false], [3, PAST, false], [4, HEAD, false], [3, OLDER, true], [2, HEAD, true], [2, PAST, true], [9, OLDER, true]].map(([round, at, gate]) => row(`round 3 failed, two passes and a vs-chair clear of round ${round} at ${at.slice(0, 2)}`, { neon: 'pass', codex: 'pass' }, [failed(3), tagged('Neon'), tagged('Astra'), cleared(round, at)], gate)),
    row('a round 3 that failed here and a clear of an older commit', { neon: 'pass', codex: 'pass' }, [failed(3, 'Astra', HEAD), tagged('Neon'), tagged('Astra'), cleared(3, OLDER)], true), row('the newer commit of one failed round', {}, [failed(3, 'Neon', OLDER), failed(3), cleared(3, OLDER)], true),
    row('a tagged round 3 that failed and the clear of its commit', { codex: 'pass' }, [`${failed(3)}\n\n${verdictTag('astra', 'FIX_FIRST', PAST, 3)}`, cleared(3, PAST), tagged('Astra')]),
    ...[[3, HEAD, 1, HEAD, true], [2, HEAD, 1, HEAD, true], [3, HEAD, 3, OLDER, true], [3, PAST, 3, PAST, false], [3, PAST, 5, HEAD, false], [3, HEAD.slice(1), 3, HEAD, false], [3, HEAD.slice(1), 3, PAST, true]].map(([on, held, round, at, gate]) => row(`a vs-chair hold of round ${on} at ${held.slice(0, 2)}, ${held.length} long, and a clear of round ${round} at ${at.slice(0, 2)}`, gate ? { chair: 'hold', neon: 'pass' } : { neon: 'pass' }, [tagged('Neon'), chairTag('hold', on, held), cleared(round, at)], gate)),
    row('a newer hold of an older round', { chair: 'hold' }, [chairTag('hold', 3), chairTag('hold', 1), cleared(2)], true), row('a hold with no round and a clear of round 1', {}, [chairTag('hold', 1).replace(' round=1', ''), cleared(1)]),
    // R597: passes do not open the gate of round 3. Only the Chair does.
    row('three failed rounds and two passes with no ruling', { neon: 'pass', codex: 'pass' }, [failed(1), failed(2), failed(3), tagged('Neon'), tagged('Astra')], true), row('the same without tags', { neon: 'pass', codex: 'pass' }, [failed(1), failed(2), failed(3), passLine('Neon'), passLine('Astra')], true),
    row('the same with a ruling', { neon: 'pass', codex: 'pass' }, [failed(1), failed(2), failed(3), CHAIR[8089617430], tagged('Neon'), tagged('Astra')]), row('two failed rounds and two passes', { neon: 'pass', codex: 'pass' }, [failed(1), failed(2), tagged('Neon'), tagged('Astra')]),
    // Line 1 of a tagged pass is the plain verdict. The first nine are Neon's repros on 4757. None of them is one, and each stops the PR that
    // another seat has passed.
    ...[' - FIX FIRST', ', FIX FIRST', ' (DO NOT MERGE)', ' (HOLD)', ' (conditional on fixing crash)', ': no longer a pass', ' - VETO', '|FIX FIRST', ', or ' + PAST, ' once CI is green', ', provisionally', ' and ' + PAST, '. Not final', ' (for the first half)', ', see below'].map(tail => ({ ...row('no tagged pass with a first line that ends in "' + tail + '"', {}, [passLine('Opus'), `Neon blind review R2: CODE PASS at ${HEAD}${tail}\n\n${verdictTag('neon', 'CODE_PASS')}`]), any: true })),
    ...['', '.', ` (base main ${PAST})`, ` (delta ${PAST}..${HEAD})`, ` (delta from R1 ${PAST}, Refs #1)`].map(tail => row('a tagged pass with a first line that ends in "' + tail + '"', { neon: 'pass' }, [`Neon blind review R2: CODE PASS at ${HEAD}${tail}\n\n${verdictTag('neon', 'CODE_PASS')}`])),
    // Its own clauses can name a second commit too. That is a pass for neither, and it stops no other seat, as on main before the tags.
    ...[', ' + PAST, ', commit ' + PAST, ' (' + PAST + ')', `, delta ${OLDER}..${PAST}`].map(tail => row('a tagged pass that also names a second commit: "' + tail + '"', {}, [`Neon blind review R2: CODE PASS at ${HEAD}${tail}\n\n${verdictTag('neon', 'CODE_PASS')}`])),
    row('a pass with more words and then the plain one', { neon: 'pass', claude: 'pass' }, [passLine('Opus'), passLine('Neon') + ' (HOLD)', tagged('Neon')]), row('the plain one and then more words', { neon: 'gone', claude: 'pass' }, [passLine('Opus'), tagged('Neon'), passLine('Neon') + ', provisionally']),
    // A header with a version is one too, so its FIX FIRST is not lost beside a tag that clears.
    ...['Astra 6.3', 'Opus 5.6', 'Neon'].map(who => ({ ...row('a FIX FIRST of ' + who + ' beside a vs-chair clear', {}, [passLine('Neon'), passLine('Opus'), `${who} blind review R3: FIX FIRST at ${HEAD}\n\n${chairTag('clear', 3)}`], true), any: true })), row('a tagged pass of Astra 6.3', { codex: 'pass' }, [tagged('Astra').replace('Astra', 'Astra 6.3')]),
    row('Neon on a hold beside a clear that says it is no gate', { chair: 'hold', neon: 'pass', board: 'hold' }, [chairTag('hold', 1), tagged('Neon'), cleared(1, HEAD, 'Chair Gate: not a new merge gate.')], true), row('Neon on round 3 beside a clear that says do not merge', { neon: 'pass', board: 'hold' }, [failed(3), tagged('Neon'), cleared(3, HEAD, 'Not a merge blocker.\n\nDo not merge.')], true),
    // An invariant describes the code, so a hold or a "not ready" in it is about the code. The first three cleared before issue 4736 too.
    ...['stale entries ignore the old key.', 'workers that are not ready return early.', 'the cache path hold entries cleanly.', 'the render pass holds the target until swap. Fuzzer: test.gd.', 'holds for every hull in the fleet.', 'it returns `null` unless it is cached.', 'every FX atlas request retires cleanly inside the drain.'].map(text => row('a ruling with the invariant ' + text, { neon: 'pass' }, [failed(4), 'Chair Gate: cleared (R4). Invariant: ' + text, passLine('Neon')])),
    row('an Artoo note whose next line blocks', { board: 'hold' }, ['**Artoo’s review:** Rows 1 to 3 pass and row 4 does not\n\nBlocking: the shield row crashes.\n\nVerdict: FIX FIRST']),
    // An edit makes a word that stops newer, and one that lets through not.
    row('a pass and an older comment edited into a vs-hold', { neon: 'hold' }, [{ body: holdTag('neon'), minute: 5, edited: 30 }, tagged('Neon')]), row('a vs-chair hold and an older clear with a later edit', { chair: 'hold' }, [{ body: cleared(1), minute: 5, edited: 30 }, chairTag('hold', 1)], true),
    row('tags from an outside account', {}, [tagged('Neon'), holdTag('neon'), chairTag('hold', 1)].map(body => ({ body, who: 'someone' }))),
    ...['Board Chair (HOLD): cleared.', 'Chair Gate (blocked): cleared (R5 the queue).', 'Chair Gate: cleared (R5 the queue), but hold this PR.', 'Chair Gate: cleared (R5 the queue). Invariant: it retires once Ryan approves. Fuzzer: x.gd.', 'Chair Gate: cleared (R5 the queue). Invariant: it retires cleanly. Do not merge yet.'].map(text => row('no ruling: ' + text, { board: 'hold' }, [failed(5), text], true)),
  ];
})();
// Threads of tagged comments at random. The words in them are loud and say nothing. The rule they are judged by is plain: the newest tag of each
// family wins, a pass and a FIX_FIRST are on their own commit, and a vs-hold and a vs-chair hold are on every one.
const RANDOM = (() => {
  let seed = 4736;
  const next = () => { seed = seed + 0x6D2B79F5 | 0; let t = Math.imul(seed ^ seed >>> 15, 1 | seed); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) / 4294967296; };
  const pick = list => list[Math.floor(next() * list.length)], SEATS = [['Neon', 'neon'], ['Astra', 'codex'], ['Codex', 'codex'], ['Opus', 'claude'], ['Claude', 'claude']];
  const NOISE = ['', 'No blockers.', 'DO NOT MERGE.', 'Withdrawn.', 'Verdict: FIX FIRST', 'It is never passing `{}`, and R._end_hold stops it.', 'Hold this PR unless the request is pending.', '```js\ncode\n```', '<!-- a note -->', '> Neon blind review R1: FIX FIRST at ' + PAST, 'Chair Gate: HOLD', '- [ ] hold\n- [x] stop', 'Head: ' + PAST, 'This is no longer a pass.'];
  return Array.from({ length: 1500 }, (none, n) => {
    const posts = Array.from({ length: 1 + Math.floor(next() * 7) }, (_, i) => {
      const [name, family] = pick(SEATS), at = pick([HEAD, HEAD, PAST, OLDER]), round = 1 + Math.floor(next() * 5), noise = () => pick(NOISE), kind = pick(['pass', 'pass', 'pass', 'fix', 'fix', 'fix over a pass tag', 'hold', 'chair hold', 'chair clear', 'chair clear', 'chair clear', 'chair says']);
      const head = `${name} blind review R${round}: ${kind === 'pass' ? 'CODE PASS' : 'FIX FIRST'} at ${at}`;
      // Its own line names the commit that failed. The void tag below it opens nothing, and the hold is on the commit of the tag too.
      const over = kind === 'fix over a pass tag', also = over && pick([HEAD, PAST, OLDER]);
      const tag = over ? verdictTag(name.toLowerCase(), 'CODE_PASS', also, 1 + Math.floor(next() * round)) : kind === 'pass' ? verdictTag(name.toLowerCase(), 'CODE_PASS', at, round) : kind === 'fix' ? verdictTag(name.toLowerCase(), 'FIX_FIRST', at, round) : kind === 'hold' ? holdTag(name.toLowerCase(), at) : chairTag(kind === 'chair hold' ? 'hold' : 'clear', round, at);
      const top = kind === 'pass' || over || (kind === 'fix' && next() < 0.7) ? head : kind === 'chair clear' ? pick(['Chair Gate: cleared', 'Chair Gate: cleared for R4.', 'Chair Gate: cleared (R4).']) : kind === 'chair says' ? pick(['The PR is split.', '', 'Cleared by the Chair.']) : pick(['Notes.', 'All fine here.', 'CODE PASS soon.']);
      const minute = 10 * (i + 1), edited = next() < 0.2 ? minute + 1 + Math.floor(next() * 60) : undefined, stops = !['pass', 'chair clear', 'chair says'].includes(kind);
      // With no valid first line the tag says nothing, and the text would count. So that one has no other words.
      return { body: [top, ...kind === 'chair says' || over ? [] : [noise(), noise()], tag].filter(Boolean).join('\n\n').replace(/\n/g, pick(['\n', '\n', '\r\n'])), minute, edited, said: { family: kind.startsWith('chair') ? 'chair' : family, kind: over ? 'fix' : kind, also, at, round, stops, time: (stops ? edited ?? minute : minute) + (stops ? 0.5 : 0) } };
    });
    const want = {};
    let failed = null, open = false, held = null;
    for (const { family, kind, at, round, also } of posts.map(({ said }) => said).sort((a, b) => a.time - b.time)) {
      const lifts = stop => stop && round >= stop.round && [stop.at, HEAD].includes(at);
      if (kind === 'chair clear') { if (lifts(held)) held = null; if (lifts(failed)) open = false; }
      else if (kind === 'chair hold') held = { round: Math.max(round, held?.round ?? 0), at };
      else if (kind === 'chair says') continue;
      else if (kind === 'hold') want[family] = 'hold';
      else if (at === HEAD || also === HEAD) want[family] = kind === 'pass' ? 'pass' : 'hold';
      if (kind === 'fix') { open = true; if (round >= (failed?.round ?? 0)) failed = { round, at }; }
    }
    if (held) want.chair = 'hold';
    // Two events in one minute have no order that the model could know.
    const times = posts.map(({ said }) => Math.floor(said.time));
    return { name: 'random ' + n, want, gate: Boolean(held) || (open && failed.round >= 3), posts, tie: new Set(times).size !== times.length };
  }).filter(({ tie }) => !tie).map(({ tie, posts, ...row }) => ({ ...row, posts: posts.map(({ said, ...post }) => post) }));
})();
// First lines of a pass and of a clear, and invariants, put together at random. No model says what each one means. The readers have to give the
// same answer to all of them, and none of them lets a PR through with a word on line 1 that is no part of the plain verdict.
const LOOSE = (() => {
  let seed = 4757;
  const pick = list => list[(seed = Math.imul(seed ^ seed >>> 13, 0x5bd1e995) + 0x6D2B79F5 | 0, seed >>> 4) % list.length];
  const WORDS = ['hold', 'HOLD', 'holds', 'FIX FIRST', 'fixed first', 'not', 'no', 'never', 'cleared', 'merge', 'DO NOT MERGE', 'veto', 'blocked', 'no blockers', 'blocker', 'pending', 'until', 'unless', 'once', 'CI', 'green', 'Ryan', 'the queue', 'stale entries', 'ignore', 'ready', 'withdrawn', 'void', 'cancel', 'a merge gate', 'not a merge blocker', 'request', 'stop', 'stops', 'wait', 'R4', 'PR #4757', 'conditional on', 'subject to', 'invariant', 'cached', 'it returns `null`', 'the hold flag', 'R._end_hold', PAST, OLDER.slice(0, 8), 'provisional', 'later', 'superseded', 'no longer', 'a pass', 'look', 'review', 'only if tests pass', 'test results', '_pending_', '__HOLD__', 'provided', 'the suite'];
  // After two failed rounds the gate is open, so there the words alone decide.
  const JOINS = [' ', ' ', ' ', ', ', '. ', ' - ', ': ', '; ', ' (', ') ', '|', ', but '], phrase = most => Array.from({ length: 1 + (pick([0, 1, 2, 3, 4, 5]) % most) }, () => pick(WORDS)).reduce((text, word) => text + pick(JOINS) + word);
  const thread = (name, body, extra = {}, last = pick([2, 4]), over = pick(['', '', '<!-- a note -->\n'])) => ({ name, loose: true, ...extra, posts: [`Astra blind review R${last}: FIX FIRST at ${PAST}`, passLine('Opus'), over + body].map((body, i) => ({ body, minute: 10 * (i + 1) })) });
  return Array.from({ length: 700 }, (none, n) => {
    const said = phrase(5), end = pick(['', '.', ')', '. Fuzzer: x.gd.']), kind = n % 5, top = kind === 0 ? `Neon blind review R5: CODE PASS at ${HEAD}` : `Chair Gate: cleared`;
    if (kind === 0) return { ...thread('a pass, ' + n, `${top}${pick(JOINS)}${said}${end}\n\n${verdictTag('neon', 'CODE_PASS', HEAD, 5)}`, {}, 2), gate: false };
    // Over a tag nothing but the round may follow "cleared", so after round 4 all of these stay shut but one: "cleared (R4)."
    if (kind === 1) { const line = `${top}${pick(JOINS)}${said}${end}`; return thread('a clear, ' + n, cleared(4, HEAD, line), { gate: !['Chair Gate: cleared (R4)', 'Chair Gate: cleared (R4).'].includes(line) }, 4, ''); }
    if (kind === 2) return thread('a clear and an invariant, ' + n, cleared(4, HEAD, `${top} (R4 ${phrase(2)}). Invariant: ${said}${end}`), { gate: true }, 4);
    if (kind === 3) return thread('a ruling and an invariant, ' + n, `${top}. Invariant: ${said}${end}`);
    return thread('a ruling, ' + n, `${pick(['Chair Gate: cleared', 'Board Chair: cleared', 'Chair Gate: not a new merge gate', 'Board Chair (T3):'])}${pick(JOINS)}${said}${end}\n\n${pick(['', 'Do not merge.', 'chair_override=true', 'Not a merge blocker.'])}`);
  });
})();
const stamp = minute => `2026-12-26T${String(Math.floor(minute / 60)).padStart(2, '0')}:${String(minute % 60).padStart(2, '0')}:00Z`;
// The posts of a row as GitHub gives them: [comments, reviews].
function asPosted({ posts }) {
  const made = posts.map(({ body, minute, edited, state, on, who = 'rcbailey12' }) => ({ user: { login: who }, body, ...state ? { state, commit_id: on, submitted_at: stamp(minute) } : { created_at: stamp(minute), updated_at: stamp(edited ?? minute) } }));
  return [made.filter(({ state }) => !state), made.filter(({ state }) => state)];
}

const PROBE_HEAD = String.raw`
import json, os, pathlib, shutil, subprocess, sys
sys.dont_write_bytecode = True
root, temp = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
sys.path.insert(0, str(root / 'tools/pc/jobs'))
import where_ryan_plays_sheets as w
SHA, OLD = 'a1' * 20, 'b2' * 20

def refused(call, *words):
    try:
        got = call()
    except w.Refused as exc:
        assert all(word in str(exc) for word in words), (words, str(exc))
        return
    raise AssertionError('not refused: %s gave %s' % (words, got))
def link(target, at):
    """A folder link: a junction on Windows, which needs no rights, else a symlink."""
    if os.name == 'nt':
        import _winapi
        _winapi.CreateJunction(str(target), str(at))
    else:
        os.symlink(target, at)
def unlink(at):
    (os.rmdir if os.name == 'nt' else os.unlink)(at)
`;
const GATE_PROBE = PROBE_HEAD + String.raw`
# Issue 4609: every comment read below is kept, with what this job made of it, so review_verdict.js can be asked the same.
heard, reads = {}, w.read_verdicts
def read_verdicts(body, own=()):
    said = reads(body, own)
    heard[body or '', tuple(sorted(own))] = said[0][:3] if said else None
    return said
w.read_verdicts = read_verdicts
# what needs no network
home = temp / 'home'
go = home / 'Downloads/voidsworn_test/gpu_go.txt'
go.parent.mkdir(parents=True)
env = {'USERPROFILE': str(home)}
assert 'gpu_go' in w.local_refusal(SHA, env)
for line, clear in (('GPU cleared', True), ('GPU cleared: Board, by hand', True), ('gpu cleared\n', True), ('', False),
                    ('GPU not cleared', False), ('Ryan is playing\nGPU cleared', False), ('GPU cleared until noon', False)):
    go.write_text(line, encoding='utf-8')
    assert bool(w.local_refusal(SHA, env)) != clear, line
go.write_text('GPU cleared', encoding='utf-8')
for bad in ('', 'a' * 7, 'a' * 39, 'a' * 41, 'A' * 40, 'main', SHA + '\n'):
    assert '40-character' in w.local_refusal(bad, env), bad
real = dict(env)
real['PC_REAL_PROFILE'] = 'yes'
assert 'PC_REAL_PROFILE' in w.local_refusal(SHA, real)
def no_network(*a):
    raise AssertionError('asked GitHub before the local checks passed')
refused(lambda: w.gate('a' * 7, env, no_network), '40-character')
refused(lambda: w.gate(SHA, real, no_network), 'PC_REAL_PROFILE')
refused(lambda: w.gate(SHA, {'USERPROFILE': str(temp / 'nobody')}, no_network), 'gpu_go')

# what GitHub says
clock = [0]
def note(body, who=w.OWNER):
    clock[0] += 1
    return {'user': {'login': who}, 'body': body, 'created_at': '2026-01-01T%04d:%02d:00Z' % divmod(clock[0], 60)}   # wide enough to stay in order as text
def review(state, body='', on=SHA):
    said = note(body)
    return {'user': said['user'], 'body': body, 'state': state, 'commit_id': on, 'submitted_at': said['created_at']}
def pull(number=7, **changes):
    base = {'number': number, 'state': 'open', 'merged_at': None, 'base': {'ref': 'main'},
            'head': {'sha': SHA, 'ref': 'opus/issue-1', 'repo': {'full_name': w.REPO}}}
    base['head'].update(changes.pop('head', {}))
    return dict(base, **changes)
def github(comments=(), reviews=(), pulls=None, conclusion='success', job='All checks', job_ends='success'):
    def api(route, pages=None):
        if route.startswith('repos/%s/commits/' % w.REPO):
            return pulls or [pull()]
        if '/runs?' in route:
            assert 'branch=opus%2Fissue-1' in route, route
            return {'workflow_runs': [{'id': 5, 'run_attempt': 2, 'head_sha': SHA, 'status': 'completed', 'conclusion': conclusion}]}
        if '/jobs?' in route:
            assert '/attempts/2/' in route
            return [{'name': job, 'head_sha': SHA, 'status': 'completed', 'conclusion': job_ends}]
        rows = comments if '/comments?' in route else reviews
        return list(rows if isinstance(rows, (list, tuple)) else rows[int(route.split('/')[4])])
    return lambda: w.gate(SHA, env, api)
passed = 'Neon blind review R3: CODE PASS at ' + SHA

# headers reviewers really post, each a plain technical pass of one commit
for seat, body in (('Neon', passed), ('Codex', 'Codex (review): CODE PASS at ' + SHA), ('Astra', 'Codex Astra (review): CODE PASS at ' + SHA),
                   ('Opus', 'Opus via Antigravity (review): CODE PASS at ' + SHA), ('Astra', 'Astra 5.6 blind review R2 | CODE PASS | ' + SHA),
                   ('Astra', 'CODE PASS | Astra 5.6 blind review R2 | ' + SHA), ('Opus', '**Opus 5.6 blind review R1 (head ' + SHA + '):** CODE PASS'),
                   ('Neon', '**Neon blind review R2: CODE PASS** (pinned to ${'`'}' + SHA + '${'`'})'),
                   ('Neon', '### Neon blind review R1: CODE PASS at head ${'`'}' + SHA + '${'`'} (PR #7, Issue #1, Refs #2)'),
                   ('Artoo', '**Artoo\u2019s review: CODE PASS** at ' + SHA)):
    assert github([note(body)])()['passed_by'] == [seat], body
# Issue 4609: a pass stands on the first line the page shows. One below a heading or a note passes nothing, and below a
# plain heading of a seat it ends that seat's older pass too.
BELOW_TOP = [top + '\n\n' + said + end for top in ('## Neon blind review R2', '### Neon blind review R2 (code)', 'Neon review', 'Neon blind review R2 of the gate', '## Neon blind review R2\n\nReviewed head: ${'`'}' + SHA + '${'`'}')
             for said in ('**Verdict: CODE PASS** (pinned to ${'`'}' + SHA + '${'`'})', 'CODE PASS at ' + SHA, '**Verdict: CODE PASS**', passed)
             for end in ('', '\n\nThe R1 FIX FIRST items are gone.', '\n<!-- vs-verdict reviewer=neon round=2 verdict=CODE_PASS at=' + SHA + ' -->')]
for body in BELOW_TOP:
    refused(github([note(body)]), 'no code review has passed')
    refused(github([], [review('APPROVED', body)]), 'no code review has passed')
    refused(github([note('Neon blind review R1: FIX FIRST at ' + SHA), note(body)]), 'held at', 'Neon (code')
    if 'of the gate' not in body:   # only a plain heading says whose pass it is
        refused(github([note(passed), note(body)]), 'no code review has passed')
    assert github([note(body), note(passed)])()['passed_by'] == ['Neon'], body   # one plain first line is all it takes
# blocker 2: one exact commit, and only a technical pass
for body in ('Neon blind review R3: CODE PASS at ' + OLD + ' (next head ' + SHA + ')', 'Neon blind review R3: CODE PASS at ' + SHA + ' (delta from ' + OLD + ')',
             'Neon blind review R3: CODE PASS at ' + SHA + ' (delta b2b2b2b2b..a1a1a1a1a)', 'Neon blind review R3: CODE PASS at ' + OLD,
             'Neon blind review R3: CODE PASS', 'Neon blind review R3: CODE PASS at a1a1a1a1a1',
             'Neon blind review R3: CODE PASS withdrawn at ' + SHA,
             'Neon (visual review): PASS at ' + SHA, 'Neon (visual review): CODE PASS at ' + SHA, 'Neon look r2: PASS at ' + SHA, 'Neon (review): PASS at ' + SHA,
             'Neon (review): MERGE at ' + SHA, 'Board (review): MERGE at ' + SHA, 'Board verdict: APPROVED at ' + SHA, 'Board merge verdict: PASS at ' + SHA, 'Merged PR #7 at ' + SHA + ' (dual blind review CODE PASS: Neon and Astra)', 'I think this should PASS at ' + SHA,
             '> ' + passed, 'Builder note\n' + passed):
    refused(github([note(body)]), 'no code review has passed')
refused(github([note(passed, 'stranger')]), 'no code review has passed')
refused(github([note('Neon blind review R3: CODE PASS at ' + SHA + ' (delta from ' + OLD + ')')]), 'exactly this one commit')
# blocker 2: every hold word, in every header a seat uses, from a comment or the body of a review
HOLDS = ('FIX FIRST', 'BLOCKING', 'REQUEST CHANGES', 'CHANGES REQUESTED', 'APPROVE WITH CHANGES', 'DO NOT MERGE', 'COMBINE FIRST')
SAID = ('Astra (review): %s at ' + SHA, '## Astra blind review R4: %s at ' + SHA, '**Codex Astra (review):** %s at ${'`'}' + SHA + '${'`'}', '%s | Astra 5.6 blind review R4 | ' + SHA,
        '### Astra blind review R4\n\n**Verdict: %s** (commit ' + SHA + ')', 'Astra (visual review): %s at ' + SHA, 'Astra look r2: %s', 'Astra blind review R4: %s',
        'Astra (review): %s at ' + SHA + ' (was ' + OLD + ')')
for word in HOLDS:
    for shape in SAID:
        body = shape % word
        refused(github([note(passed), note(body)]), 'held at', 'Astra')
        refused(github([note(body), note(passed)]), 'held at', 'Astra')
        refused(github([note(passed)], [review('COMMENTED', body)]), 'held at', 'Astra')
refused(github([note(passed), note('Opus via Antigravity (review): fix first at ' + SHA)]), 'Opus')
refused(github([note(passed), note('**Artoo\u2019s review: R2 still FIX FIRST** at ' + SHA)]), 'Artoo')
refused(github([note(passed), note('Blind review R4: FIX FIRST at ' + SHA)]), 'no name')
refused(github([note(passed), note('DO NOT MERGE')]), 'no name')
refused(github([note(passed), note('Neon blind review R4: FIX FIRST at ' + SHA)]), 'Neon')
refused(github([note(passed), note('Neon blind review R4: CODE PASS at ' + SHA + ' withdrawn')]), 'no code review has passed')
refused(github([note(passed)], [review('CHANGES_REQUESTED', on=OLD)]), 'GitHub review')
# a visual pass lifts a visual hold and never a technical one
astra = lambda body: note('Astra ' + body + ' at ' + SHA)
early = passed.replace('R3', 'R1')   # in the first rounds a FIX FIRST beside it is no matter for the Chair gate yet (R597)
refused(github([note(passed), astra('blind review R1: FIX FIRST'), astra('(visual review): PASS')]), 'Astra (code')
assert github([note(early), astra('(visual review): FIX FIRST'), astra('(visual review): PASS')])()['passed_by'] == ['Neon']
# and what does not hold: an old commit's hold, a lifted one, and a comment that only talks about one
for comments in ([note('Astra blind review R1: FIX FIRST at ' + OLD), note(passed)], [astra('blind review R1: FIX FIRST'), astra('blind review R2: CODE PASS'), note(passed)],
                 [note(passed), note('**Artoo\u2019s review:** the immediate blocking timeout is gone at ' + SHA)], [note(passed), note('R2 pushed. All FIX FIRST items are done.')]):
    assert 'Neon' in github(comments)()['passed_by'], comments
# R3 item 1: an approval or a merge order is not a code review. Only the plain line is, wherever it stands.
NOT_CODE = ('', 'Visual review only', 'Neon (visual review): PASS at ' + SHA, 'Board (review): MERGE at ' + SHA, 'APPROVED at ' + SHA, 'Looks good. CODE PASS',
            'Neon blind review R3: CODE PASS', 'Neon blind review R3: CODE PASS at ' + SHA + ' (base ' + OLD + ')', 'Neon blind review R3: CODE PASS at ' + OLD)
for body in NOT_CODE:
    refused(github([], [review('APPROVED', body)]), 'no code review has passed')
    refused(github([note(passed)], [review('CHANGES_REQUESTED'), review('APPROVED', body)]), 'held at', 'GitHub review')
refused(github([], [review('APPROVED', passed, on=OLD)]), 'no code review has passed')
refused(github([], [review('DISMISSED', passed)]), 'no code review has passed')
refused(github([note(passed)], [review('CHANGES_REQUESTED'), review('DISMISSED')]), 'GitHub review')
for said in ([review('APPROVED', passed)], [review('COMMENTED', passed)], [review('CHANGES_REQUESTED'), review('APPROVED', passed)]):
    assert github([], said)()['passed_by'] == ['Neon'], said
assert github([note(passed), note('Board (review): MERGE at ' + SHA)])()['passed_by'] == ['Neon'], 'a merge order took a code pass away'
refused(github([note(passed), note('Board (review): FIX FIRST at ' + SHA), note('Board (review): MERGE at ' + SHA)]), 'Board (code')
# R3 item 2: a review heading with its verdict below, picture reviews too
HEADINGS = ('## Astra visual review R2', '## Astra look R2', '**Astra (visual review)**', '# Codex Astra picture review R3', '## Astra visual review R2 (cameras 26, 60 and 170)',
            '## Astra look R2: craft trails', '## Astra blind review R2', '## Astra blind review R2 of the wake')
BELOW = ('%s at ' + SHA, '**Verdict: %s** (commit ${'`'}' + SHA + '${'`'})', '%s', 'Camera 60: %s', '- camera 60 %s', 'Looked at 24 pictures.\n\nBase ' + OLD + '\n\n### Verdict\n\n%s',
         '\n'.join('Camera %d is fine.' % i for i in range(20)) + '\n%s')
for word in HOLDS:
    for heading in HEADINGS:
        kind = 'Astra (code' if 'blind' in heading else 'Astra (visual'
        for below in BELOW:
            body = heading + '\n\n' + below % word
            refused(github([note(passed), note(body)]), 'held at', kind)
        refused(github([note(passed)], [review('COMMENTED', body)]), 'held at', kind)
for heading in HEADINGS[:6]:   # it stays a picture verdict: it opens nothing, and one held picture outweighs a passed one
    refused(github([note(heading + '\n\nCODE PASS at ' + SHA)]), 'no code review has passed')
    refused(github([note(passed), note(heading + '\n\nCamera 26: PASS at ' + SHA + '\nCamera 60: FIX FIRST')]), 'Astra (visual')
refused(github([note(passed), note(HEADINGS[0] + '\n\nFIX FIRST at ' + SHA), note('Astra blind review R2: CODE PASS at ' + SHA)]), 'Astra (visual')
assert github([note(passed), note(HEADINGS[0] + '\n\nFIX FIRST at ' + SHA), astra('visual review R2: PASS')])()['passed_by'] == ['Neon']
refused(github([note(passed), note(HEADINGS[0] + '\n\nFIX FIRST at ' + SHA), note(HEADINGS[0] + '\n\nPASS at ' + SHA)]), 'held at', 'Astra (visual')
refused(github([note(passed), note('Board: FIX FIRST at ' + SHA)]), 'Board (code')
# R4 item 1: no passing line, wherever it stands, hides a hold further down
UNDER = ('Lint: PASS\nVerdict: %s at ' + SHA, '- Scope & hygiene: PASS\n- Pre-push lint: PASS\n\n**Verdict: %s** at ' + SHA, '| Check | Result |\n|---|---|\n| pre_push_lint | PASS |\n\nVerdict: %s at ' + SHA,
         'Prior R2: CODE PASS at ' + OLD + '\n\nVerdict: %s at ' + SHA, 'Prior R2: %s at ' + OLD + '\nLint: PASS\nVerdict: %s', 'Visual check: PASS\nCode verdict: %s at ' + SHA, 'Lint: PASS\n\nI say %s.',
         'CODE PASS at ' + SHA + '\n\nVerdict: %s', 'CODE PASS at ' + SHA + '\n\n| Captures | %s |', 'CODE PASS at ' + SHA + '\n\n%s: the wake', 'CODE PASS at ' + SHA + '\n\nFinal decision %s')
TOPS = ('## Astra blind review R3', '## Astra review R3 (head ' + SHA + ')', '## Astra blind review R3 (checks: PASS)', '## Astra blind review R3 (prior R2: CODE PASS at ' + OLD + ')', 'Astra blind review R3: PASS',
        '<!-- posted by a script -->\n## Astra blind review R3')
for word in HOLDS + ('VETO',):
    for top in TOPS:
        for under in UNDER:
            body = top + '\n\n' + under.replace('%s', word)
            refused(github([note(passed), note(body)]), 'held at', 'Astra (code')
        refused(github([note(passed)], [review('COMMENTED', body)]), 'held at', 'Astra (code')
        refused(github([note('Astra blind review R2: CODE PASS at ' + SHA), note(body)]), 'held at', 'Astra (code')   # it takes back its own pass
    refused(github([note(passed + '\n\nVerdict: ' + word)]), 'held at', 'Neon (code')
for old in ('## Astra blind review R1 (head ' + OLD + ')\n\nLint: PASS\n\nVerdict: FIX FIRST', 'Astra blind review R1: FIX FIRST at ' + OLD + '\n\n1. BLOCKING: the wake.\n\nSo this is FIX FIRST.'):
    assert github([note(passed), note(old)])()['passed_by'] == ['Neon'], 'an old round still holds'
refused(github([note(passed), note('Astra blind review R3: the FIX FIRST at ' + OLD + ' is done, a new one is not\n\nVerdict: FIX FIRST')]), 'held at', 'Astra (code')
for body in ('Lint: PASS\nVerdict: fix first at ' + SHA, 'Head: ' + SHA + '\nVerdict: FIX FIRST (delta from ' + OLD + ')', 'Verdict: FIX FIRST (base ' + OLD + ')', 'Verdict: FIX FIRST at a1a1a1a1a'):
    refused(github([note(passed), note('## Astra blind review R3\n\n' + body)]), 'held at', 'Astra (code')
# and what is only history, or says there is none, does not hold
for more in ('This supersedes my earlier FIX FIRST verdict.', 'The R1 FIX FIRST items are gone.', 'BLOCKING: none.', 'Blocking findings: none', 'R1: FIX FIRST at ' + OLD, 'R1: FIX FIRST at b2b2b2b2b',
             'Tested on ' + OLD + '.', '- rules check reads ${'`'}r.TB.BLOCKING[kind]${'`'}', 'Not checked visually. Only the tests ran.'):
    for top in (passed, '**Neon blind review R3: CODE PASS** (pinned to ' + SHA + ')'):
        assert github([note(top + '\n\n' + more)])()['passed_by'] == ['Neon'], more
    assert w.read_verdict('## Neon blind review R3\n\n**Verdict: CODE PASS** (pinned to ' + SHA + ')\n\n' + more)[2] == ('hold' if more.startswith('R1: ') else 'unclear'), more   # below a heading the pass names no commit to weigh R1 against
# R4 item 1: a comment limited to the pictures stays a picture verdict, whatever line says so
for body in ('## Astra review R3\n\nVisual review only\n\nCODE PASS at ' + SHA, '## Astra review R3\n\nVisual review only.\nVerdict: CODE PASS at ' + SHA, '## Astra review R3\n\nScope: pictures only\n\nCODE PASS at ' + SHA,
             '## Astra review R3\n\nCODE PASS at ' + SHA + '\n\nVisual review only', 'Astra review R3: CODE PASS at ' + SHA + '\n\nI only looked at the pictures, so visual only.', '## Astra review R3\n\nVisual review\n\nCODE PASS at ' + SHA,
             '## Astra review R3\n\nLint: PASS\n\nCODE PASS at ' + SHA, '## Astra review R3\n\nRead half of the files so far\n\nCODE PASS at ' + SHA):
    refused(github([note(body)]), 'no code review has passed')
    refused(github([], [review('APPROVED', body)]), 'no code review has passed')
refused(github([note(passed), note('Neon (review): pass withdrawn at ' + SHA)]), 'no code review has passed')
refused(github([note('Neon blind review R3: CODE PASS at ' + SHA + ' 1234567')]), 'no code review has passed')
refused(github([note('Neon blind review R3: CODE PASS at ' + SHA + ' (5308)')]), 'no code review has passed')
assert github([note(passed), note('Board Chair (T3 Neon) merge authorization after review on head ' + SHA + '\n\n- Blind review (Neon): CODE PASS on ' + OLD)])()['passed_by'] == ['Neon']
refused(github([note(passed), note('## Blind review R2\n\nFIX FIRST at ' + SHA)]), 'no name')
# R5 item 1: only a commit the hold is pinned to makes it another commit's. A run, a comment, a date, a link or a file hash does not.
def hold_on(who, body):
    said = w.read_verdict(body, (7, 1))
    assert said and said[2] == 'hold', (body, said)
    refused(github([note(passed), note(body)]), 'held at', who)
RUNS = 'https://github.com/rcbailey12/voidsworn/actions/runs/20456789012'
for tail in ('(see ' + RUNS + ')', '(captured 20261223)', '(run 51466514497 failed)', 'at 20456789012', 'at 1234567', 'on 20261223', RUNS, '(job 159046527021)', 'see https://github.com/rcbailey12/voidsworn/pull/7#issuecomment-8014160244',
             'https://github.com/rcbailey12/voidsworn/commit/' + OLD, 'at https://github.com/rcbailey12/voidsworn/blob/' + OLD + '/x.py', '(thread t3-c59f5662-b68e8cd355cd5729)', ': the glb hash is 24bd12a00b5f',
             ': commit ' + OLD + ' broke the wake', ': ' + OLD + ', where the wake broke', '[1], see ' + OLD, '(R2 head ' + OLD + ')', '(R4). Head ' + OLD + ', now gone', '(R4): commit ' + OLD + ', where it broke', '(was ' + OLD + ')', 'since b2b2b2b2b', '. ' + OLD + ' was fine', ', ' + OLD + ' had it right'):
    hold_on('Astra (code', 'Astra blind review R4: FIX FIRST ' + tail)
    hold_on('Astra (code', '## Astra blind review R4\n\nLint: PASS\n\nVerdict: FIX FIRST ' + tail)
    hold_on('Neon (code', passed + '\n\nVerdict: FIX FIRST ' + tail)
    assert w.read_verdict('Astra blind review R4: FIX FIRST ' + tail)[2:] == ('hold', set()), tail
for before in ('Astra blind review R4 (delta from ' + OLD + ')', 'Astra blind review R4, not fixed since ' + OLD, 'Astra blind review R4 (' + OLD + ' was fine)', 'Astra blind review R4 (R3 head ' + OLD + ')', 'Astra blind review, R3 at ' + OLD + '. R4'):
    hold_on('Astra (code', before + ': FIX FIRST')
hold_on('Astra (code', '## Astra blind review R4 (R3 head ' + OLD + ')\n\nVerdict: FIX FIRST')
for more in ('R1: FIX FIRST at ' + OLD + '. BLOCKING: the wake', 'FIX FIRST at ' + OLD + ', DO NOT MERGE', 'Refs ' + OLD + '. Verdict: FIX FIRST'):
    hold_on('Neon (code', passed + '\n\n' + more)
for old in (OLD, OLD[:9]):   # and these are pinned to an old round, so they hold only that
    for body in ('Astra blind review R1: FIX FIRST at ' + old, 'Astra blind review R1: FIX FIRST (head ' + old + ')', 'Astra blind review R1 | FIX FIRST | ' + old, 'Astra (review): FIX FIRST on ${'`'}opus/issue-1${'`'} at ' + old,
                 'Astra (review): FIX FIRST (2 small items) at ' + old + ' (relay 1145ee25)', 'Astra blind review R1 (head ' + old + '): FIX FIRST', 'Astra review on ${'`'}opus/issue-1 @ ' + old + '${'`'}: **FIX FIRST**. The wake is gone.',
                 'Neon (Board PC hardware gate): HOLD / DO NOT MERGE at ' + old):
        assert github([note(early), note(body)])()['passed_by'] == ['Neon'], body
        hold_on('at ' + SHA, body.replace(old, SHA[:len(old)]))
    hold_on('Board (code', 'Board Chair: DO NOT MERGE at ' + old)   # the Chair's word holds every head, as its tag does
# R5 item 2: the Board's hold is read however its comment opens, and a seat's own pass does not lift it
CHAIR = ('Board', 'Board Chair', 'The Board', 'Board (T3 Neon)', 'Board Chair (T3 Neon)', 'Board Chair (T3 Opus)', 'Board, Dec 14 00:40 UTC', '**Board Chair (T3 Neon)**')
for word in HOLDS + ('VETO', 'HOLD'):
    for chair in CHAIR:
        for body in (chair + ': ' + word + ' at ' + SHA, chair + ': ' + word, '## ' + chair + '\n\nVerdict: ' + word + ' at ' + SHA, '## ' + chair + '\nVerdict: ' + word, chair + ':\n\nThe wake is gone.\n\n1. ' + word + ': the wake'):
            hold_on('Board (code', body)
            refused(github([note(body), note(passed)]), 'held at', 'Board (code')
for body in ('## Board\n\nI say DO NOT MERGE.', 'Board hold (Dec 13, main b2b2b2b2): do not merge this before the playtest.', 'Board hold at ' + SHA + ': the wake is gone', 'Board review at a1a1a1a1a: HOLD. Artoo is right.', 'Board Chair (T3 Neon): on reflection, FIX FIRST', 'Board Chair: on hold', 'Board: hold this until the playtest',
             'Board Chair (T3 Neon): CODE PASS withdrawn', 'Board Chair: waiting for a second look', 'Chair Gate: not a new merge gate.', 'Chair Gate: NOT cleared', 'Chair (T3 Neon): DO NOT MERGE at ' + SHA, 'Board Chair (T3 Neon) at ' + SHA + '\n\nThis pull request is on HOLD.'):
    hold_on('Board (code', body)
for body in ('T3 Neon, Board Chair\n\nI say DO NOT MERGE', 'Neon (T3): FIX FIRST at ' + SHA, '## Neon\n\nVerdict: FIX FIRST at ' + SHA, '## Neon\n\nI say FIX FIRST', 'R5, Neon\n\nOn reflection, FIX FIRST.', 'Neon FIX FIRST at ' + SHA, 'Neon (Board PC hardware gate): HOLD / FIX NEEDED at ' + SHA):
    hold_on('Neon (code', body)
hold_on('no name', 'Summary\n\nCode verdict (R4): FIX FIRST at ' + SHA)
for body in ('Board Chair (T3 Neon): MERGE at ' + SHA, 'Board: queued in lane C at ' + SHA, 'Board: BLOCKING: none.', 'Board hold lifted at ' + SHA, 'Board hold is lifted.', 'Board: all FIX FIRST items are done.', 'Board: merging now, #3077 stays open on HOLD for Stage 2.', 'Board: nothing publishes tonight (#3804 on hold).', 'R2 pushed. It answers every FIX FIRST item of R1.'):
    assert github([note(passed), note(body)])()['passed_by'] == ['Neon'], body
# R5 item 3: below a plain pass any hold word counts, unless its own sentence says there is none or that it is over
for more in ('Verdict: I say FIX FIRST.', 'Verdict (code): FIX FIRST', 'Verdict (code, R5): FIX FIRST', '1. FIX FIRST: broken wake', '2) FIX FIRST: broken wake', '2) P1 blocking: broken wake', 'I veto the wake change.', '- P0 BLOCKING: broken wake', '- [ ] FIX FIRST: broken wake', 'On reflection this is FIX FIRST.', 'I say fix first.',
             'Please do not merge this.', '_FIX FIRST_', '__Verdict:__ _FIX FIRST_', 'FIX\u2011FIRST: broken wake', 'My earlier FIX FIRST still stands.', 'This does not lift my FIX FIRST.', 'Nothing here clears my FIX FIRST.', 'The R1 FIX FIRST items are not fixed.', 'The R1 FIX FIRST items are fixed, all but the wake.',
             'The R1 FIX FIRST items are gone. Verdict: FIX FIRST', 'This supersedes my earlier PASS: FIX FIRST', 'BLOCKING: no validation on gpu_go', 'BLOCKING: none of the tests ran', 'BLOCKING: nothing is drawn at camera 60', 'BLOCKING: 0 frames in the clip', 'BLOCKING: none, except the wake', 'BLOCKING: none? No, the wake.', 'The R1 FIX FIRST items are fixed? Not all.', 'Hold: the wake', 'This is on hold.', '<b>FIX FIRST</b>', 'FIX FIRST[1]', '- Blocking: the wake', 'Verdict: HOLD', '| Captures | HOLD |', 'CODE FAIL: the wake', 'BLOCKING[1]: the wake', 'Fine so far...BLOCKING: the wake'):
    for top in (passed, '## Neon blind review R3\n\nCODE PASS at ' + SHA, '## Neon blind review R3\n\n**Verdict: CODE PASS** (pinned to ' + SHA + ')'):
        body = top + '\n\n' + more
        refused(github([note(body)]), 'held at', 'Neon (code')
        assert github([note(body), note(passed)])()['passed_by'] == ['Neon']   # a plain line lifts it
for more in ('BLOCKING: no', 'BLOCKING: no.', 'BLOCKING: none', 'BLOCKING: 0', 'BLOCKING: n/a', '| BLOCKING | none |', '- BLOCKING: none found.', 'No BLOCKING findings.', '0 BLOCKING items', 'BLOCKING: none. The two nits are below.', 'This supersedes my FIX FIRST.', 'All FIX FIRST items are fixed.', 'The 2 R1 FIX FIRST blockers are now closed.',
             'My R1 FIX FIRST is lifted.', 'R1: FIX FIRST at ' + OLD + ', since fixed'):
    assert github([note(passed + '\n\n' + more)])()['passed_by'] == ['Neon'], more
# R5 item 3: visual only, however it is spelled
for scope in ('Scope: visual-only', 'Scope: visual_only', 'Scope: visual only', 'Scope: visual\u2011only', 'Scope: visual \u2013 only', 'Scope: Visual', 'Scope: pictures', 'Visual-only review.', 'visual-review only', 'Pictures-only.', 'Look-only', 'Screenshots_only', 'Only-visual', 'I looked at only the pictures', 'Only looked at the clips.', 'Only visually checked.', 'Visually reviewed only.', 'Just the pictures.', 'Purely visual.', 'Scope: visual (cameras 26 and 60)',
              'Kind: visual', 'Scope: images only', 'Not a code review.', 'No code review was done.', 'Code not read.'):
    for body in ('## Astra review R3\n\nCODE PASS at ' + SHA + '\n\n' + scope, '## Astra review R3\n\n' + scope + '\n\nCODE PASS at ' + SHA, 'Astra review R3: CODE PASS at ' + SHA + '\n' + scope):
        refused(github([note(body)]), 'no code review has passed')
        refused(github([], [review('APPROVED', body)]), 'no code review has passed')
        refused(github([note('Astra blind review R1: FIX FIRST at ' + SHA), note(body)]), 'held at', 'Astra (code')
for more in ('Ran look_bench only as a rehearsal.', 'A read-only look at the installed tools.', 'Scope: code and pictures', 'Not checked visually. Only the tests ran.', 'No visual changes.', 'The HOLD button is gunmetal.', 'It holds the camera for 2 seconds.', 'This can only be judged by eye on the PC.'):
    assert github([note(passed + '\n\n' + more)])()['passed_by'] == ['Neon'], more
# R6 item 2: a decision counts without the word "review" or a label before it, in the Board's text, below any accepted pass, and
# after a seat's name
DECIDES = ('Verdict: I say %s.', 'I say %s', '%s', '%s: the wake', 'Final: %s', 'My call is %s', 'So: %s!', '1. %s the wake', '| Wake | %s |', 'The wake is gone, %s', 'Verdict - %s', '%s. The wake is gone.', '(%s)', '"%s"', 'Wake is off; %s; more later')
for word in HOLDS + ('HOLD', 'VETO', 'BLOCK', 'BLOCKED', 'REJECT', 'REJECTED', 'NO MERGE', 'NO-GO', 'NOT READY', "DON'T MERGE", 'DO NOT AUTO MERGE', 'CANNOT MERGE', 'NEVER MERGE', 'HELD'):
    for shape in DECIDES:
        said = shape.replace('%s', word)
        for top in ('CODE PASS | Astra | ' + SHA, 'Astra 5.6 blind review R5 | CODE PASS | ' + SHA, '## Astra blind review R5\n\nCODE PASS at ' + SHA):
            assert w.read_verdict(top + '\n' + said)[:3] == ('Astra', 'code', 'hold'), (top, said)
        for board in ('## Board\n', 'Board: ', 'Board Chair (T3 Neon): ', '## Board Chair\n\nThe wake is gone.\n\n'):
            assert w.read_verdict(board + said)[:3] == ('Board', 'code', 'hold'), (board, said)
        assert w.read_verdict('Astra: ' + said)[:3] == ('Astra', 'code', 'hold'), said
hold_on('Board (code', '## Board\nVerdict: I say HOLD.')
refused(github([note('CODE PASS | Astra | ' + SHA + '\nVerdict: I say FIX FIRST.')]), 'held at', 'Astra (code')
for body in ('## Board\nVerdict: hold.', '## Board\nI say hold.', 'Board: I veto this.', 'Board: I reject this.', 'Board: PR #7 is on hold', 'Board: #7 is on HOLD', 'Board: keep on hold', 'Board: put this on HOLD', 'Board: let us hold', 'Board: blocked', 'Board verdict: FAIL at ' + SHA,
             'Board: this is not a code pass', 'Board: Refs #4366. Verdict: HOLD', 'Merging later.\n\nBoard verdict: I say HOLD.'):
    hold_on('Board (code', body)
hold_on('no name', 'Update: I say FIX FIRST.')
for said in ('do not auto-merge PR 12 while the bench row is red', "don't enable auto-merge, the bench row is red"):
    hold_on('no name', 'Notes on the tree.\n\n' + said)
    refused(github([note(passed + '\n\n' + said)]), 'held at', 'Neon (code')
# and these words in passing are no decision: another number's hold, a button, or a plain word
for body in ('Board: merging now, #3077 stays open on HOLD for Stage 2.', 'Board: queued in lane C. No merge performed.', 'CI pending. No merge.', 'Board: blocked slots are cleared', 'Opus R5 pushed. All 4 FIX FIRST items are fixed.'):
    assert github([note(passed), note(body)])()['passed_by'] == ['Neon'], body
for more in ('### NON-BLOCKING', 'NON-BLOCKING: the label', 'No BLOCKERS.', 'HOLD: none', 'NO MERGE CONFLICTS', 'No merge conflicts.', 'It rejects a bad map.', '- Reject path tested', 'Block compression is BC7.', '"JUMP TO HOLD THE STATION" fits', 'HOLD label fits', 'DISK_HOLD is logged',
             'No GPU run. No merge.', 'The camera held for 2 s', 'My R1 FIX FIRST is withdrawn.', 'This supersedes R4.'):
    assert github([note(passed + '\n\n' + more)])()['passed_by'] == ['Neon'], more
# R6 item 3: a pass taken back, on any line of its own comment or in a later one
BACK = ('Update: CODE PASS withdrawn.', 'Withdrawn.', 'Retracted.', 'I retract this.', 'I withdraw my pass.', 'This pass is rescinded', 'Pass revoked.', 'Superseded by R6 below.', 'Cancelled.', 'Canceled: found a bug', '[retracted]', '**WITHDRAWN**', '_withdrawn_', '<b>withdrawn</b>', 'with\u00addrawn', 'Withdrawal: found a bug',
        'My verdict is void.', 'This CODE PASS is invalid.', 'I take this back.', 'CODE PASS no longer stands', 'Disregard the pass above.', 'I no longer pass this.',
        'Verdict: No longer a pass.', 'The new row fails, so this is no longer a pass.', 'Sorry, no longer a pass: the lead row fails.', 'The new row fails, so I can no longer approve this.', 'The new row fails, so I withdraw this.', 'This is no longer a clean pass.', 'Verdict: no longer approved', 'No longer valid since the rebase.', 'I can no longer approve this.', 'I no longer consider this a pass.', 'My verdict no longer stands.')   # R2 on PR 4629
for back in BACK:
    for top in (passed, 'CODE PASS | Neon | ' + SHA, '## Neon blind review R3\n\nCODE PASS at ' + SHA + '\n\nLint: PASS'):
        body = top + '\n\n' + back
        refused(github([note(body)]), 'no code review has passed', "Neon's pass was taken back")
        refused(github([], [review('APPROVED', body)]), 'no code review has passed')
        refused(github([note(passed), note(body)]), 'no code review has passed')
        assert github([note(body), note(passed)])()['passed_by'] == ['Neon']   # a plain line gives it again
    for who in ('Neon: ', 'Neon blind review R4: ', '## Neon\n\n'):   # that seat's pass goes, another's stays
        refused(github([note(passed), note(who + back)]), 'no code review has passed')
        assert github([astra('blind review R3: CODE PASS'), note(passed), note(who + back)])()['passed_by'] == ['Astra'], (who, back)
        assert github([note(who + back), note(passed)])()['passed_by'] == ['Neon'], (who, back)
    for who in ('', 'Board: '):   # nobody is named, or the Board says it: every pass so far goes
        refused(github([astra('blind review R3: CODE PASS'), note(passed), note(who + back)]), 'no code review has passed', 'every earlier pass')
refused(github([note(passed + '\n\nNot a pass any more.')]), 'held at', 'Neon (code')
refused(github([note(passed), note('Neon: not a pass any more.')]), 'held at', 'Neon (code')
assert github([note(passed), note('Neon blind review R1: CODE PASS withdrawn at ' + OLD)])()['passed_by'] == ['Neon'], "an old round's pass was taken back, not this one"
refused(github([note(passed), note('Neon blind review R3: CODE PASS withdrawn, see ' + OLD)]), 'no code review has passed')
assert github([note(passed), note('Neon (visual review): PASS at ' + SHA + '\n\nWithdrawn.')])()['passed_by'] == ['Neon'], 'a picture verdict took the code pass with it'
for body in ('Cancelled the old run and started another.', 'Superseded probes are gone.', 'R5 pushed: the superseded plan is gone', 'Artoo\u2019s review: the tracker still names a superseded plan.', 'Board: the job was cancelled and requeued'):
    assert github([note(passed), note(body)])()['passed_by'] == ['Neon'], body
for more in ('Ships withdraw past the edge.', 'The withdrawal banner shows.', 'Cancelling the tween frees it.', 'Esc cancels: PASS', 'It no longer clips.', 'Invalid maps are refused: PASS', 'The function returns void.', 'This supersedes my earlier FIX FIRST verdict.', 'The old test no longer passes on main.', 'The bloom is no longer a pass of its own.', 'The glow is no longer a separate pass.', 'I no longer see the flicker.', 'I no longer consider this a blocker.',
             'The old fixture is no longer valid.', 'Final verdict: no longer blocking', 'Do not use merge commits here.', 'The helper no longer auto-merges.', 'Auto-merge is off.'):
    assert github([note(passed + '\n\n' + more)])()['passed_by'] == ['Neon'], more
# R6 item 4: a space, a hyphen and an underscore are one in a scope
for words in ('visual review only', 'visual only', 'picture only', 'screenshot only', 'pictures only', 'look only', 'only visual', 'just pictures', 'visual pass only', 'audio only', 'visual check only'):
    for gap in (' ', '_', '-', '__', ' - ', '_-'):
        for line in ('Scope: ' + words.replace(' ', gap), words.replace(' ', gap).upper(), '(' + words.replace(' ', gap) + ')'):
            refused(github([note(passed + '\n\n' + line)]), 'no code review has passed', 'passed the pictures')
for line in ('Scope: visual_review', 'Scope: visual (no code)', 'Scope: visual, not code', 'Scope: visual (code not read)', 'Mode: visual', 'Limited to the pictures.', 'I did not read the code.'):
    refused(github([note(passed + '\n\n' + line)]), 'no code review has passed')
for line in ('Scope: visual and code', 'Scope: code + visual', 'The only visual change is the wake.', '${'`'}visual_check.gd${'`'} only runs headless', 'ran screenshot_tests.js only', 'look_bench only rehearsed', 'A read_only look at the tools.'):
    assert github([note(passed + '\n\n' + line)])()['passed_by'] == ['Neon'], line
# R7 item 2: each HTML comment is cut out by itself, so nothing between two of them is lost. What GitHub hides says nothing.
FIX = 'Astra blind review R6: FIX FIRST'
for body in ('<!-- bot --> ' + FIX + ' at ' + SHA + ' <!-- end -->', '<!-- bot --> ' + FIX + '\nDetails\n<!-- end -->', '<!-- a --><!-- b -->' + FIX + '<!-- c -->', '<!-- a\nb\n--> ' + FIX + '\n<!-- c -->', '<!-- bot -->\n## Astra blind review R6\n\nFIX FIRST\n<!-- end -->',
             'Astra blind review R6: FIX<!-- x --> FIRST', '<!--> ' + FIX + ' -->', '<!-- a --!> ' + FIX + ' <!-- b -->', '<!-- never closed ' + FIX):
    hold_on('Astra (code', body)
hold_on('Board (code', '<!-- bot -->\n## Board\n\nHold.\n\n<!-- end -->')
assert github([note(passed + '\n\n<!-- say CODE PASS or FIX FIRST -->')])()['passed_by'] == ['Neon']
for body in ('<!-- bot --> ' + passed + ' <!-- end -->', '<!-- bot -->\n' + passed + '\n<!-- end -->'):   # R3 on PR 4629: review_verdict.js takes no pass from below a hidden comment
    refused(github([note(body)]), 'no code review has passed')
# R8 item 2: a comment inside a word leaves the word whole, and one between two words does not join them out of sight
for said in ('HO<!-- x -->LD.', 'FIX F<!-- x -->IRST.', 'FIX FIR<!-- a\nb -->ST', 'HO<!-- a --><!-- b -->LD.', '**HO**<!-- x -->**LD**', 'Not re<!-- x -->ady.', 'The wake is off.<!-- x -->HOLD', 'Refs #4387<!-- x -->HOLD', 'FIX<!-- x -->FIRST'):
    hold_on('Board (code', '## Board\n\n' + said)
    refused(github([note(passed + '\n\n' + said)]), 'held at', 'Neon (code')
refused(github([note(passed + '\n\nwith<!-- x -->drawn')]), 'no code review has passed')
refused(github([note(passed + '\n\nScope: vis<!-- x -->ual')]), 'no code review has passed')
refused(github([note(passed + '\n\nScope: visual<!-- x -->ly')]), 'no code review has passed')   # the two readings differ
assert github([note(passed + '<!-- x -->\n\nNo<!-- x --> blockers.')])()['passed_by'] == ['Neon']
for gone in ('<del>' + passed + '</del>', '<s>' + passed + '</s>', '~~' + passed + '~~'):
    refused(github([note(gone)]), 'no code review has passed')
assert github([note('<b>Neon</b> blind review R3: CODE&nbsp;PASS at <kbd>' + SHA + '</kbd>')])()['passed_by'] == ['Neon'], 'tags and spaces do not spoil a pass'
# R7 item 3: a HOLD is another number's only inside one sentence that says so. #1 is this pull request's issue, from its branch.
for body in ('Refs #4387. HOLD.', 'Refs #4387, HOLD', 'Refs #4387: HOLD', 'Refs #4387 - HOLD', '(#4387) HOLD.', '#4387 HOLD', 'see #99! HOLD', '#99 is done. HOLD', 'Refs #99.\nHOLD.', 'HOLD, see #99', 'issue #1 is on HOLD', 'PR #7 / issue #1 is on HOLD', '#7, #3077 on HOLD', 'this and #3077 is on HOLD'):
    hold_on('Board (code', 'Board: ' + body)
for body in ('Board: PR 99 is on HOLD.', 'Board: this pull request is fine. PR 99 is on HOLD.', 'Board: PR #99 is not ready.', 'Board: #99 is still on HOLD', 'Board: nothing publishes tonight (#3804 on hold).'):
    assert github([note(passed), note(body)])()['passed_by'] == ['Neon'], body
# R7 item 3: a decision that is a whole sentence counts in any case, with any mark after it, and so does a named verdict that is no pass
SHORT = ('Do not auto-merge until I recheck.', "Don't automerge this.", 'Please do not enable auto-merge yet.', 'Never auto-merge.', 'No auto-merge.', 'Hold auto-merge until I recheck.', 'Disable auto-merge.', 'Must not auto-merge yet.', 'Hold', 'Hold.', 'Hold!', 'Hold for now.', 'On hold.', 'Reject.', 'Rejected.', 'Blocked.', 'Fail.', 'Failed.', 'Not ready.', 'Not ready yet.', 'Not approved.', 'Cannot merge.', 'Cannot merge', "Can't merge yet.", 'Cannot be merged.', 'Do not land.', 'Do not capture.', 'Needs work.', 'Fixes needed.', 'No pass.', 'Not a pass.', 'Not a code pass.',
         'Still blocked.', 'It is not ready.', 'The wake is gone. Hold.', '1. Hold.', '- Blocked.', '**Not ready.**', '(Hold.)', 'Verdict: NOT A CODE PASS', 'Verdict: not a pass', 'Verdict (R6): not a code pass', 'Verdict - NOT A CODE PASS', 'Final verdict: NOT CODE PASS', 'Verdict: needs another look', 'Verdict: pending', 'Verdict: no', 'Verdict: CODE PASS, but the wake leaks', 'Verdict: pass unless the wake leaks')
# and these, tried after the R6 reviews: the same decisions in other words
MORE = ('Please hold.', 'Hold the merge.', 'Hold off.', 'Holding.', 'Hold for R8.', 'Holding for the wake fix.', 'Hold, the wake is off.', 'This is a hold.', 'A hold from me.', 'I am holding this.', 'Blocking this.', 'This blocks.', 'Merge is blocked.', 'Rejecting this.', 'Failing this.', 'This fails review.', 'I cannot pass this.', "I'm not passing this.",
        'I can\u2019t approve this.', 'I do not approve.', 'This PR cannot merge.', 'PR #7 is not ready.', "This isn't ready.", 'Not ready to merge.', 'Not good to go.', 'Not cleared.', 'Not safe to capture.', 'Not acceptable.', 'Unacceptable.', 'Incomplete.', 'We should not merge this.', 'It must not land.', 'Do not run this.', 'Do not use this head.',
        'Fix before merge.', 'Must fix first.', 'Needs fixes before merge.', 'Changes are required.', 'I want changes.', 'Needs rework.', 'Needs re-review.', 'This head needs a new review.', 'Review again.', 'All reviews reset.', 'Wait for R8.', 'Stop here.', 'Stop the merge.', 'NOGO', 'I vote no.', 'This is a no from me.', 'Send it back.', 'Back to the author.',
        'No approval yet.', 'Approval denied.', 'Pass withheld.', 'Withholding my pass.', 'CODE PASS refused.', '1 blocker.', 'There is a blocker.', 'Two blockers remain.', 'Blocker: the wake is off.', 'Open blocker: the wake', 'Conditional pass.', 'My pass is pending.', 'This pass is conditional.', 'CODE PASS once the wake is fixed.', 'CODE PASS after R8.', 'Correction: this is a hold.',
        'FIX <b>FIRST</b>', 'FIX&nbsp;FIRST', 'FIX<br>FIRST', 'FIX\nFIRST', 'HO<b></b>LD', 'DO\\_NOT\\_MERGE')
for said in MORE:
    refused(github([note(passed + '\n\n' + said)]), 'held at', 'Neon (code')
    hold_on('Board (code', 'Board: ' + said)
    hold_on('Astra (code', '## Astra blind review R4\n\n' + said)
for said in SHORT:
    for top in (passed, 'CODE PASS | Neon | ' + SHA, '## Neon blind review R3\n\nCODE PASS at ' + SHA):
        refused(github([note(top + '\n\n' + said)]), 'held at', 'Neon (code')
    for board in ('## Board\n\n', 'Board: ', 'Board Chair (T3 Neon): ', 'Board, Dec 14 00:40 UTC: '):
        hold_on('Board (code', board + said)
    for seat in ('Astra: ', '## Astra\n\n', 'Astra blind review R4\n\n', 'Astra blind review R4: '):
        hold_on('Astra (code', seat + said)
for said in ('Hold.', 'Not ready.', 'Cannot merge.', 'Rejected.'):
    hold_on('no name', said)
hold_on('Neon (code', 'Neon blind review R3: NOT CODE PASS at ' + SHA)
# R8 item 1: what else is said beside a verdict that is no pass does not hide it, on its line or below it
for said in ('Verdict: pending. No blockers.', 'Verdict: pending.\nNo blockers.', 'Verdict: pending, no blockers so far.', 'Verdict: pending (nothing was cancelled).', 'Verdict: needs another look. The old hold is void.', 'Verdict: not sure yet. The R5 FIX FIRST items are fixed.'):
    for top in ('## Board\n\n', '## Astra blind review R4\n\n'):
        hold_on(top[3:8].strip() + ' (code', top + said)
    refused(github([note(passed + '\n\n' + said)]), 'held at', 'Neon (code')
for said in ('Verdict: CODE PASS. No blockers.', 'Verdict: all R5 blockers are closed.', 'Verdict: no blockers. Nothing was cancelled there.'):
    got = w.read_verdict('## Astra blind review R4\n\n' + said, (7, 1))
    assert not got or got[2] != 'hold', said
hold_on('Neon (code', 'Neon blind review R3: CODE PASS pending at ' + SHA)
hold_on('Astra (code', '## Astra review R3\n\nNot finished, do not use this yet\n\nCODE PASS at ' + SHA)
for more in ('Hold time is 6 s', '- Hold button: PASS', 'Blocked slots are cleared.', '- Bad map: rejected.', 'Failed runs are named.', '- Failed: 0', 'Failed: none', 'Fail closed on a bad map: PASS', 'Not ready hulls are skipped.', 'It cannot merge two maps.', 'It does not mention this merge.', 'The wait at world.gd is short.', 'Still refused: a short commit.',
             '### Blockers\n\nNone.', 'No GPU run. No merge.', 'Verdict: CODE PASS', 'Verdict: merge when green', 'Verdict: no blockers', 'Verdict table: 7 rows', 'It holds.', 'Still holds on the new head.', 'Overlap drops to 0.21% unapproved.', 'Holding for the pictures on the PC.', 'The guard rejects a link.', '0 blockers.', 'No open blockers.', 'New blockers: none', '| Path | <b>PASS</b> |', 'Decision: keep the old camera.', 'Refs #4387. No holds.'):
    assert github([note(passed + '\n\n' + more)])()['passed_by'] == ['Neon'], more
for body in ('Codex on the PC: delivered. No merge.', 'Opus worker: delivered. Waiting on Board review; not merged.', 'Neon\u2019s review: #3682 supersedes the shared kit, not this one.', 'Artoo\u2019s review: do not count the printed PASS as a green result.', 'Board verdict: MERGE at ' + SHA, 'Owner decision: keep Phase 4A as the target.', 'Board merge verdict (CODE PASS, pinned to ' + SHA + '): Neon returned CODE PASS'):
    assert github([note(passed), note(body)])()['passed_by'] == ['Neon'], body
# R7 item 4: the Board takes back every pass, also where its comment names the pass it takes back. So does one that names two seats.
both = lambda: [astra('blind review R3: CODE PASS'), note(passed)]
for body in ('Board review: CODE PASS withdrawn', '## Board review\n\nCODE PASS withdrawn', 'Board review R7: CODE PASS withdrawn at ' + SHA, 'Board (review): CODE PASS at ' + SHA + ' withdrawn', 'Board review: CODE PASS at ' + SHA + '\n\nWithdrawn.',
             'Neon and Astra: CODE PASS withdrawn', 'CODE PASS withdrawn', 'All code passes are withdrawn.', 'Board: I withdraw the review above.'):
    refused(github(both() + [note(body)]), 'no code review has passed', 'every earlier pass')
    assert github(both() + [note(body), note(passed)])()['passed_by'] == ['Neon'], body   # and one plain line gives it again
assert github(both() + [note('Board review: CODE PASS withdrawn at ' + OLD)])()['passed_by'] == ['Astra', 'Neon'], 'that was another commit'
# R7 item 4: a seat takes back its pass in its own words, or its review
for back in ('I withdraw my review.', 'I retract my blind review.', 'I take my R6 pass back.', 'voiding my pass.', 'I am voiding my pass', 'I void my review.', 'I take back my pass.', 'I take my review back.', 'I take that back.', 'Taking my pass back.', "I'm retracting this.", 'My review is withdrawn.', 'My review is void.', 'My R6 review is no longer valid.',
             'Ignore my review.', 'Disregard my last pass.', 'I revoke my R6 code review.', 'I rescind my approval.', 'Cancelling my review.', 'Withdrawing this.', 'Retraction: found a bug.', 'Retraction', 'Retraction (R6): found a bug', 'Retraction of my pass', 'Withdrawal of my review', 'Revocation: found a bug', 'My verdict is void.', 'The R6 pass is withdrawn.', 'Second look at the packet: retraction - found a bug',
             'I was wrong to pass this.', 'I should not have passed this.', 'My pass was a mistake.', 'My R6 pass was premature.', 'My review was wrong.', 'My review is stale.', 'Do not use my pass.', 'Do not count my pass.', 'Don\u2019t rely on my review.', 'Remove my pass.', 'I am pulling my approval.', 'Never mind my pass.', 'My pass does not count.', 'My pass does not stand.', 'I unapprove.',
             'I take back what I said.', 'I need to take my blind R6 review of the gate back.', 'Treat my review as void.', 'Consider my pass withdrawn.', 'Approval withdrawn.', 'Sign-off withdrawn.', 'The above is withdrawn.', 'That pass is void.', 'All passes are withdrawn.', 'Both passes are void.', 'All reviews are withdrawn.', 'No pass stands.', 'Please disregard my last comment.', 'Ignore the above.', 'I was wrong.', 'I changed my mind.'):
    refused(github([note(passed + '\n\n' + back)]), 'no code review has passed', "Neon's pass was taken back")
    for who in ('Neon: ', 'Neon blind review R7: ', '## Neon blind review R7\n\n'):
        assert github(both() + [note(who + back)])()['passed_by'] == ['Astra'], (who, back)
    refused(github(both() + [note('Board: ' + back)]), 'no code review has passed', 'every earlier pass')
refused(github([note('DeepSeek blind review R3: CODE PASS at ' + SHA), note('DeepSeek: withdrawn.')]), 'no code review has passed')
refused(github([note(passed), note('Neon blind review R7 (visual gate): CODE PASS withdrawn')]), 'no code review has passed')
for more in ('This supersedes my R2 review.', 'The second pass takes the camera back.', 'The blur pass no longer runs twice.', 'It returns -> void'):
    assert github([note(passed + '\n\n' + more)])()['passed_by'] == ['Neon'], more
for body in ('Artoo\u2019s review: #3682 supersedes the shared kit, not this one.', 'Board: the job was cancelled and requeued'):
    assert github([note(passed), note(body)])()['passed_by'] == ['Neon'], body
# R7 item 5: a declared scope is read before look_bench and its like are taken out
for scope in ('Scope: look_check_only', 'Scope: look check only', 'Scope: look-check-only', 'look_check_only', 'Scope: look_pass_only', 'Scope (R6): visual', 'Scope (R6): look_check_only', 'Scope: picture_check_only', 'My scope was visual only.', 'Scope is visual', '| Scope | look_check_only |', 'Mode: look_check_only', 'Scope: look_bench pictures',
              'Scope: pixels', 'Scope: stills only', 'Scope: only captures', 'Scope: the look', 'Scope: visual&nbsp;only', 'Scope: <b>visual</b>', 'Visual, only.', 'Eyes only.', 'This is a visual review.', 'This is only a look pass.', 'I just watched the clip.', 'Pictures alone.', 'I did not review the code.', 'I have not looked at the code.', 'No code was read.', 'Code: not reviewed', 'Code review: none',
              'Code still to be reviewed.', 'Code is out of scope.', 'Skipped the code.', 'Without reading the code.', 'Pictures reviewed, code not.', 'This covers the pictures, not the code.', 'Not code.'):
    for body in (passed + '\n\n' + scope, '## Neon blind review R3\n\n' + scope + '\n\nCODE PASS at ' + SHA):
        refused(github([note(body)]), 'no code review has passed')
for more in ('Ran look_bench only as a rehearsal.', 'look_bench_import.bat only runs on the CPU', 'The guard skipped the code path for links.', 'Code review: no blockers', 'Scope: look_bench.gd and the gate code', 'Scope: 7 files'):
    assert github([note(passed + '\n\n' + more)])()['passed_by'] == ['Neon'], more
# R7 item 6: a code review of something with "visual" or "picture" in its name holds the code. A look does not lift that, a code pass does.
SEEN, READ = '(visual review): PASS', 'blind review R2: CODE PASS'
for topic in ('(visual gate)', '(picture gate)', '(audio)', '(sound)', '(clip)', '(visual review gate)', 'of the look bench'):
    for body in ('## Astra blind review R1 ' + topic + '\n\nVerdict: FIX FIRST at ' + SHA, 'Astra blind review R1 ' + topic + ': FIX FIRST at ' + SHA, '## Astra code review R1 ' + topic + '\n\nFIX FIRST'):
        hold_on('Astra (code', body)
        refused(github([note(passed), note(body), astra(SEEN)]), 'held at', 'Astra (code')
        assert github([note(early), note(body), astra(READ)])()['passed_by'] == ['Astra', 'Neon'], body
for body in ('Astra (visual review): FIX FIRST at ' + SHA, 'Astra look r2 (delta): FIX FIRST (head ' + SHA + ')', '## Astra review R6\n\nScope: visual_only\n\nVerdict: FIX FIRST at ' + SHA, '## Astra review R6\n\nVisual review only\n\nFIX FIRST'):
    hold_on('Astra (visual', body)
    assert github([note(early), note(body), astra(SEEN)])()['passed_by'] == ['Neon'], body
    refused(github([note(passed), note(body), astra(READ)]), 'Astra (visual')
# no line may be slow to read, however long it is
import time
for line in ('a' * 60000, '-' * 60000, 'visual_' * 8500, 'a.' * 30000 + ': FIX FIRST', 'Verdict: ' + 'I say this is ' * 4500, 'cancel. ' * 7500, 'withdraw ' * 6600, '|' * 60000, 'my x ' * 12000, '<!--' * 15000, '<!--' * 15000 + '-->', 'hold ' * 12000, 'board: ' * 8500, 'so then ' * 7500, 'my review ' * 6000, 'take my old ' * 5000, 'verdict (' * 6600, '#99 is ' * 8500,
             '<b ' * 20000, '<b a="' * 10000, '<b' + ' a' * 30000, '<b' + ' ' * 60000, ' x<!--' * 10000 + '\n-->', ' '.join('${'`'}' * n for n in range(1, 340)) + ' -->', '&' * 60000, '&#' * 30000, '&lt' * 20000):
    began = time.process_time()
    w.read_verdict(passed + '\n\n' + line)
    assert time.process_time() - began < 6, 'slow to read: ' + line[:20]
for said in ('\n\na' + '_' * 65000 + 'a', ' ' + '${'`'}' * 65000 + 'a', ' ' + '<' * 65000, '\n\n' + ' ' * 65000 + 'a', '\n\n' + ' .' * 32500, ' ' + ' .' * 32500, '\n\n' + 'Verdict: ' * 7200, '\n\n' + ('a: ' * 1660 + '\n') * 13,
             '\n\n' + 'a - ' * 16250, '\n\n' + '\u2014a' * 32500, '\n\n' + ('I think that ' * 380 + '\n') * 13, '\n\n' + 'so hold it ' * 5900):   # 8,000 characters of the fifth took 8 seconds
    began = time.process_time()
    w.read_verdict(passed + said)
    assert time.process_time() - began < 6, 'slow to read: ' + said[:20]
# Issue 4434 (R597): the verdict tag on the last line, read as review_verdict.js reads it
def tag(who, verdict, at=SHA, turn=3):
    return '\n<!-- vs-verdict reviewer=%s round=%d verdict=%s at=%s -->' % (who, turn, verdict, at)
GOOD = tag('neon', 'CODE_PASS')
for body in (passed + GOOD, passed + '\n\nNo blockers.\n' + GOOD + '\n\n  \n', (passed + '\n' + GOOD).replace('\n', '\r\n'), 'Neon blind review R3: CODE PASS\n\nHead: ' + SHA + GOOD):
    assert w.read_verdicts(body) == [('Neon', 'code', 'pass', {SHA})] and github([note(body)])()['passed_by'] == ['Neon'], body
assert github([note('Codex Astra (review): CODE PASS at ' + SHA + tag('codex', 'CODE_PASS'))])()['passed_by'] == ['Astra'], 'one family'
# the text and the tag have to say the same, and a tag with no verdict in the text above it passes nothing (issue 4609)
for body in (GOOD.strip(), '## Neon blind review R3\n\n**Verdict: CODE PASS**' + GOOD, 'Notes of the review.' + GOOD, 'Notes of the review.\n\nHead: ' + SHA + '\nBase: ' + OLD + GOOD, 'All fine here.\n\nNo blockers.' + GOOD, tag('board', 'CODE_PASS').strip(),
             'Neon (visual review): PASS at ' + SHA + GOOD, 'Neon look R3: PASS' + GOOD, 'Visual PASS at ' + SHA + GOOD, '## Visual review\n\nLooks right.' + GOOD, 'Neon visual review R2: looks right' + GOOD, 'Notes.\n\nVisual review only' + GOOD,
             passed + ', withdrawn' + GOOD, passed + tag('astra', 'CODE_PASS'), passed + tag('neon', 'CODE_PASS', OLD), passed.replace(SHA, OLD) + GOOD, passed + tag('neon', 'PASS'), 'Notes.' + tag('muse', 'CODE_PASS'), '~~CODE PASS~~' + GOOD, 'Notes.\n' + 'x ' * 4000 + GOOD,
             'Neon blind review R3: CODE PASS\n\nHead: ' + OLD + GOOD, 'Notes.\n\nHead: 5308' + GOOD, 'Verified against cafe.' + GOOD, 'The head moved after this.' + GOOD, '> ' + passed + GOOD, tag('neon', 'PASS').strip(), tag('neon', 'CODE_PASS', OLD).strip()):
    refused(github([note(body)]), 'no code review has passed')
    refused(github([note('Neon blind review R2: FIX FIRST at ' + SHA), note(body)]), 'held at', 'Neon (code')   # so it lifts nothing either
for more in (' moved after review', ' -> 5308', ' => 5308', ' ~> 5308', ' \u2192 5308', ' &rarr; 5308', ' -> 1234567', ' or 5308', '/5308', ' | 5308', ' (5308)', '\nor 5308', '\n5308', ' or cafe'):   # R1 on PR 4435
    for top in ('Notes.\n\nHead: ', 'Notes.\n\nThe head is ', 'Notes.\n\nReviewed commit: '):
        assert w.read_verdicts(top + SHA + more + GOOD) == [('Neon', 'code', 'unclear', {SHA})], (top, more)
    # Issue 4736: under the plain pass the tag names the one commit, and nothing else there is read.
    assert w.read_verdicts('Neon blind review R3: CODE PASS\n\nHead: ' + SHA + more + GOOD) == [('Neon', 'code', 'pass', {SHA})], more
    assert w.read_verdicts('Neon blind review R3: CODE PASS\n\nHead: ' + OLD + more + GOOD)[0][2] != 'pass', more
assert w.read_verdict('Neon blind review R3: CODE PASS\n\nHead: ' + SHA + ' (PR #7, PR 4435, issue 4434, 2026-12-24)' + GOOD)[2] == 'pass'
for body in ('Neon look R1: lighting looks clean.', 'Verified cam 26 and 170 stills against main ' + OLD + '.', 'The stills look right.', 'Neon look R1: PASS at ' + OLD):   # a look leaves the code pass alone
    assert github([note(passed), note(body + tag('neon', 'PASS'))])()['passed_by'] == ['Neon'], body
    refused(github([note(passed), note(passed + '\n\n' + body + tag('neon', 'PASS'))]), 'no code review has passed')   # a code claim its tag denies does not
# a FIX_FIRST tag holds its commit, whatever stands above it
for top in ('', 'All fine here.', passed, 'Neon look R3: PASS at ' + SHA, 'Neon (visual review): FIX FIRST at ' + SHA, 'Neon: withdrawn.'):
    assert w.read_verdict(top + tag('neon', 'FIX_FIRST')) == ('Neon', 'code', 'hold', {SHA}), top
    hold_on('Neon (code', top + tag('neon', 'FIX_FIRST'))
refused(github([note('Neon blind review R3: FIX FIRST at ' + SHA + tag('astra', 'FIX_FIRST'))]), 'Astra (code', 'Neon (code')
assert github([note(tag('neon', 'FIX_FIRST', OLD).strip().replace('round=3', 'round=2')), note(passed)])()['passed_by'] == ['Neon']
# a hold or a withdrawal in the text beats a tag that its first line does not agree with, and is not read under one it agrees with (issue 4736)
for said in ('Neon blind review R3: FIX FIRST at ' + SHA, 'Board: VETO', 'DO NOT MERGE', 'Notes.\n\nOn reflection, FIX FIRST.', passed.replace(SHA, OLD) + '\n\nVerdict: FIX FIRST'):
    refused(github([note(passed), note(said + GOOD)]), 'held at')
for said in ('Neon blind review R3: withdrawn', 'I retract this.', passed + ', withdrawn'):
    refused(github([note(passed), note(said + GOOD)]), 'no code review has passed')
for said in ('Verdict: FIX FIRST', 'Withdrawn.'):
    assert github([note(passed + '\n\n' + said + GOOD)])()['passed_by'] == ['Neon'], said
    refused(github([note(passed + '\n\n' + said)]), 'held at' if 'FIX' in said else 'no code review has passed')
# a named verdict that is dead, in a way that takes no pass back, is no pass either
for said in ('Verdict: void at ' + SHA, 'Verdict: no longer holds.', 'Verdict: now void after the push', 'Wake' + ' ' * 12 + 'verdict: maybe'):
    refused(github([note(passed + '\n\n' + said)]), 'held at', 'Neon (code')
# only the last line with text is a tag, on its own. In a code fence that may still be open only a FIX_FIRST is one: a hold always counts.
FENCE = '${'```'}'
for above, still_open in ((FENCE, True), ('x\n' + FENCE + 'html', True), ('~~~\n' + FENCE, True), ('- ' + FENCE + '\n  x', True), ('> ~~~\n> x', True), (FENCE + '\nx\n    ' + FENCE, True), (FENCE + '\nx\n' + FENCE + 'js', True), ('<!--\n' + FENCE + '\n-->\n' + FENCE, True),
                          ('- ' + FENCE + '\n  x\n\n' + FENCE, True), ('- ' + FENCE + '\n  x\ny\n  ' + FENCE, True), ('1. ' + FENCE + '\n   <!--\n   ' + FENCE + '\n~~~\n-->\n   ' + FENCE, True), (FENCE + '${'`'}\n' + FENCE, True), (FENCE + '\nx\n' + FENCE, False), (FENCE + '\nx\n' + FENCE + '${'``'}  ', False), ('1. ' + FENCE + 'js\n   x\n\n   ' + FENCE, False), ('> ' + FENCE + '\n>\n> x\n> ' + FENCE, False),
                          (FENCE + '\nx\n' + FENCE + '\n\n~~~\n' + FENCE + '\n~~~', False), (FENCE + 'x' + FENCE, False)):
    for eol in ('\n', '\r\n'):
        said = lambda text: (text + '\n\n' + above).replace('\n', eol)
        fix = GOOD.replace('CODE_PASS', 'FIX_FIRST').replace('\n', eol)
        assert w.split_tag(said('Notes.') + GOOD)[1] == (None if still_open else ('Neon', '3', 'CODE_PASS', SHA)), (above, eol)
        assert w.split_tag(said('Notes.') + fix)[1] == ('Neon', '3', 'FIX_FIRST', SHA), (above, eol)
        assert w.read_verdict(said('Neon blind review R3: CODE PASS') + GOOD) == ('Neon', 'code', 'unclear' if still_open else 'pass', set() if still_open else {SHA}), (above, eol)
        hold_on('Neon (code', said('Notes.') + fix)
for body in (GOOD + '\n\nMore.', '\n' + FENCE + GOOD + '\n' + FENCE, '\n> ' + GOOD.strip(), '\n    ' + GOOD.strip(), GOOD + ' x', GOOD.replace(SHA, SHA[1:]), GOOD.replace('=3', '=0')):
    for said in (body, body.replace('CODE_PASS', 'FIX_FIRST')):
        assert w.split_tag('Notes.' + said)[1] is None and w.read_verdict('Notes.' + said) is None, said
# R2 on PR 4629: a pass in code shows what one looks like. Read before the marks are taken off, it is none, and no older pass rests on it.
for top in ('', '\n', '\ufeff', '\ufeff\n', '<!-- bot -->\n', '<!-- a\nb -->\n\n', '&nbsp;\n', '<div>\n\n'):
    for sample in (FENCE + '\n%s\n' + FENCE, FENCE + '\n%s', FENCE + '\n%s\n' + FENCE + '\n\nPost it like this.', '    %s', '\t%s', '${'`'}%s${'`'}', '**${'`'}%s${'`'}**', '<pre>%s</pre>', '<pre>\n%s\n</pre>', '<code>%s</code>', '<b><kbd>%s</kbd></b>', FENCE + '\n%s\n\nNo blockers.\n' + FENCE):
        for eol in ('\n', '\r\n'):
            body = (top + sample % passed).replace('\n', eol)
            refused(github([note(body)]), 'no code review has passed')
            refused(github([], [review('APPROVED', body)]), 'no code review has passed')
            refused(github([note('Neon blind review R1: FIX FIRST at ' + SHA), note(body)]), 'held at', 'Neon (code')
            assert github([note(body), note(passed)])()['passed_by'] == ['Neon'], body
            hold_on('Neon (code', (top + sample % passed.replace('CODE PASS', 'FIX FIRST')).replace('\n', eol))   # a hold still holds
for sample in (FENCE + 'text\n%s\n' + FENCE, '~~~\n%s\n~~~', '- ' + FENCE + '\n  %s\n  ' + FENCE, '> ' + FENCE + '\n> %s\n> ' + FENCE, '1. ${'`'}%s${'`'}', '12) ${'`'}%s${'`'}', '1. <code>%s</code>', '1. **${'`'}%s${'`'}**', '1. %s', '- ${'`'}%s${'`'}', '- %s'):
    refused(github([note(sample % passed)]), 'no code review has passed')
# R3 on PR 4629: code marks around the verdict itself show one, wherever the span starts. Around the commit alone they are fine, and so is
# a byte order mark before the first word.
for tick, tock in (('${'`'}', '${'`'}'), ('${'``'} ', ' ${'``'}'), ('<code>', '</code>'), ('<kbd>', '</kbd>'), ('**${'`'}', '${'`'}**')):
    for shape in ('Neon blind review R3: %sCODE PASS at ' + SHA + '%s', 'Neon blind review R3: %sCODE PASS%s at ' + SHA, 'Neon blind review R3: CODE %sPASS%s at ' + SHA, '%sNeon%s blind review R3: CODE PASS at ' + SHA, 'Neon %sblind review R3: CODE PASS at ' + SHA + '%s',
                  '## Neon blind review R3: %sCODE PASS at ' + SHA + '%s', 'Neon blind review R3 | %sCODE PASS%s | ' + SHA, 'Neon 5 blind review R3: verdict %sCODE PASS at ' + SHA + '%s', '%sCODE PASS%s | Neon blind review R3 | ' + SHA):
        for mark in ('', '\ufeff'):
            body = mark + shape % (tick, tock)
            refused(github([note(body)]), 'no code review has passed')
            refused(github([note(passed), note(body + GOOD)]), 'no code review has passed')
            hold_on('Neon (code', body.replace('CODE PASS', 'FIX FIRST').replace('CODE ' + tick + 'PASS', 'FIX ' + tick + 'FIRST'))
for body in (passed.replace(SHA, '${'`'}' + SHA + '${'`'}'), '**Neon blind review R3: CODE PASS** at ${'`'}' + SHA + '${'`'}', '## Neon blind review R3: CODE PASS (${'`'}' + SHA + '${'`'})', passed + '\n\n${'`'}npm test${'`'} is green.', passed + '\n\n1. ${'`'}rules.gd${'`'}: fine.', '<b>Neon blind review R3:</b> CODE PASS at ' + SHA):
    for mark in ('', '\ufeff', '\n', '\ufeff \n\n'):
        for end in ('', GOOD):
            assert github([note(mark + body + end)])()['passed_by'] == ['Neon'], (mark, body, end)
    hold_on('Neon (code', '\ufeff' + body.replace('CODE PASS', 'FIX FIRST'))
import itertools, random, re
# R3 on PR 4629: a line end inside a sentence does not end it. Wrapped at any space a stop still stops, under a pass and in a comment of its
# own, whatever its heading says and whatever stands before it. Above a valid tag none of it is read (issue 4736), here and in the rows below.
STOPS = ('Do not auto-merge.', 'Do not merge this yet.', 'Please do not auto-merge this until I recheck.', "Don't enable auto-merge.", 'Never auto-merge this.', 'No auto-merge.', 'Hold auto-merge until I recheck.', 'Disable auto-merge.', 'Fix first.', 'Request changes.', 'Not ready.', 'I say hold.',
         'On reflection this is FIX FIRST.', 'This is on hold.', 'This is not a pass any more.', 'Combine first.', 'My verdict is hold.', 'Please keep auto-merge off.', 'Auto-merge must stay off.', 'Auto-merge is not allowed here.',
         # R4 on PR 4629: and after other words of its sentence
         'The test failed, so please hold this PR.', 'The test failed, so keep auto-merge off.', 'The lead row is red; hold the merge until I look.', 'The bench is red, and this is not ready.', 'I ran it twice, which means that this must not land.', 'The test failed - please wait.', 'The bench is red (keep auto-merge off for now).')
TAKES = ('No longer a pass.', 'This is no longer a pass.', 'This is no longer a clean pass.', 'So this is no longer approved.', 'I can no longer approve this.', 'I no longer consider this a pass.', 'My verdict no longer stands.', 'I withdraw my pass.', 'I retract this.', 'I take this back.', 'Please disregard the pass above.', 'My code pass is withdrawn.', 'The bench is red, so this is no longer mergeable.')
UPDATES = ('## Neon update\n\n', '## Neon update\n\nRegression found. ', 'Neon update\n\nThe lead row fails again. ', '### Neon, after a second look\n\n- The bench is red.\n\nThe lead row fails again. ', 'Regression found, says Neon. ', 'Neon found a regression.\n')
for said in STOPS + TAKES:
    spaces, held = [m.start() for m in re.finditer(' ', said)], said in STOPS
    cuts = [said] + [said[:at] + '\n' + said[at + 1:] for at in spaces] + [said.replace(' ', '\n'), said.replace(' ', ' \n'), said.replace(' ', '  \n  ')]
    for n, cut in enumerate(cuts):
        for eol in ('\n', '\r\n', '\r'):
            for body in (passed + '\n\n' + cut, passed + '\n' + cut, passed + '\n\nThe lead row fails again. ' + cut, passed + '\n\n> ' + cut.replace('\n', '\n> '), passed + '\n\n- ' + cut.replace('\n', '\n  ') + '\n- Lint is green.', passed + '\n\n' + cut + '\n\nNo other findings.'):
                assert w.read_verdict(body.replace('\n', eol), (7, 1))[2] in (('hold',) if held else ('withdrawn', 'hold')), (body, eol)
                assert w.read_verdicts((body + GOOD).replace('\n', eol), (7, 1)) == [('Neon', 'code', 'pass', {SHA})], (body, eol)
            for top in UPDATES:
                got = w.read_verdict((top + cut).replace('\n', eol), (7, 1))
                assert got and got[2] in (('hold',) if held else ('withdrawn', 'hold')), (top, cut, eol, got)
        for eol in ('\n', '\r\n', '\r') if n in (0, 1) else ():
            for top in UPDATES[:3]:
                body = (top + cut).replace('\n', eol)
                refused(github([note(passed), note(body)]), 'held at' if held else 'no code review has passed')
                refused(github([note(passed)], [review('COMMENTED', body)]), 'held at' if held else 'no code review has passed')
                assert github([note(body), note(passed)])()['passed_by'] == ['Neon'] or not held, body
# A line or a paragraph of over 5,000 characters is read in pieces, and a long run of marks is one mark.
for said in ('row green ' * 520 + '. I take this back.', 'I take this back. ' + 'row green ' * 520, 'No longer a\npass. ' + 'row green ' * 250, '. ' * 45 + 'Keep auto-merge off.', 'The old test fails' + ' .' * 45 + ' I take this back.', 'Do not' + ' -' * 45 + ' merge.', *('row green ' * n + '. keep auto-merge off. ' + 'row green ' * 400 for n in range(120, 220))):
    for top in (passed + '\n\n', UPDATES[0]):
        got = w.read_verdict(top + said, (7, 1))
        assert got and got[2] == ('hold' if 'merge' in said else 'withdrawn'), (top, said[:20], said[-40:], got)
assert w.read_verdict(passed + '\n\n' + 'row green ' * 520)[2] == 'unclear', 'nobody writes a line this long under a pass'
assert w.read_verdict(passed + '\n\n' + 'row green ' * 480)[2] == 'pass'
for said in STOPS + TAKES:   # and typed Like This, where each new line starts with a capital
    typed = re.sub(r'(^| )([a-z])', lambda m: m[1] + m[2].upper(), said)
    for at in (m.start() for m in re.finditer(' ', typed)):
        for cut in (typed[:at] + '\n' + typed[at + 1:], '_' + typed[:at] + '\n' + typed[at + 1:] + '_'):
            for top in (passed + '\n\n', UPDATES[0]):
                got = w.read_verdict(top + cut, (7, 1))
                assert got and got[2] in (('hold',) if said in STOPS else ('withdrawn', 'hold')), (top, cut, got)
# Where a paragraph starts and where it goes on: each of these is heard only when that is read right.
for said in ('I take back the\nNeon pass.', 'Ran on Node 22\nKeep auto-merge\noff.', 'Ran on Node 22\nI want\nchanges.', '- ran the suite\n- keep auto-merge\n  off', 'the old note said\n> keep auto-merge\n> off', '## checks\nkeep auto-merge\noff', 'Keep auto-\nmerge off.', 'Do not\n${'`'}auto-merge${'`'}.',
             FENCE + 'js\ncode()\n\nKeep auto-merge\noff.', 'the five suites are green\nhold', '| Result | Withdrawn. |', '| Result | No longer a pass. |', 'the row is green and\n' * 300 + 'so on. keep auto-merge\noff.', *('row green\n' * n + '. keep\nauto-merge\noff.' for n in range(180, 216))):
    for eol in ('\n', '\r\n', '\r'):
        for top in (passed + '\n\n', '## Neon update\n\nLint is green.\n\n'):
            refused(github([note(passed), note((top + said).replace('\n', eol))]), 'no code review has passed' if 'pass.' in said or 'Withdrawn' in said else 'held at')
refused(github([note(passed + '\nkeep auto-merge\noff.')]), 'held at', 'Neon (code')   # the line of the pass stands by itself
# Two blocks are no sentence, and a wrap turns no plain sentence into a stop.
for gap in ('\n\n', '\n- ', '\n1. ', '\n> ', '\n## ', '\n' + FENCE + '\nx\n' + FENCE + '\n', '\n| ', '\n<!-- x -->\n', ' '):
    for eol in ('\n', '\r\n', '\r'):
        body = (passed + '\n\nWhat to do and what to do not' + gap + 'auto-merge by itself is listed.').replace('\n', eol)
        assert w.read_verdict(body)[2] == ('hold' if gap == ' ' else 'pass'), (gap, eol)
for said in ('_FIX\nFIRST_', '__Do not\nmerge__', '_Request\nChanges_', '_Do\nnot use\nmerge commits here._', 'We do\n_not merge_ this.'):   # these were joined before, and Markdown around them parts nothing
    refused(github([note(passed + '\n\n' + said)]), 'held at', 'Neon (code')
for said in ('BLOCKING: none\nand the lint is green', 'the five suites are green\nno FIX FIRST items left', FENCE + '\nkeep auto-merge\noff\n' + FENCE, '~~~js\nKeep auto-merge\noff.\n~~~\n\nThat is the new row.'):
    assert github([note(passed + '\n\n' + said)])()['passed_by'] == ['Neon'], said
for said in ('The old test no longer passes on\nmain.', 'The old test no longer\npasses on main.', 'The bloom is no\nlonger a pass of its own.', 'The bloom is\nno longer a pass of its own.', 'The glow is no longer\na separate pass.', 'Do not\nuse merge commits here.', 'The helper no\nlonger auto-merges.',
             'The camera\nheld for two seconds.', 'The camera held for\ntwo seconds.', 'It answers every FIX FIRST item\nof R1.', 'The next row does not\nwait: no merge\nconflicts there.', 'Auto-merge\nis off.', 'The helper checks that this\nis so.'):
    for eol in ('\n', '\r\n', '\r'):
        assert github([note((passed + '\n\n' + said).replace('\n', eol))])()['passed_by'] == ['Neon'], (said, eol)
# R4 on PR 4629: a stop after other words of its sentence, in more of the words that people use, and with another sentence after it.
for lead in ('The test failed, so ', 'The test failed; ', 'The test failed: ', 'The test failed, ', 'The test failed and ', 'The test failed - ', 'The test failed\u2014', 'The test failed, but ', 'The gate is red (', 'The test failed, therefore ', 'The test failed, which means ', 'The lead row fails now, and the queue is stuck, so ', 'The row fails -> ', ''):
    for said in ('please hold this PR', 'hold this PR while I look', 'hold off on merging', 'please hold #7', 'keep auto-merge off', 'keep auto-merge off while the bench is red', 'turn off auto-merge', 'do not land this and wait for the bench', 'this PR is not ready to merge', 'I cannot approve this', 'please stop', 'I am holding', 'hold this pull request #7', 'stop the merge', 'this stays blocked', 'the PR should be held',
                 'this needs a new review', 'we should hold this PR', 'I think we should hold this PR', 'nobody should merge this', 'treat this as a hold', 'no merge yet', 'fix the wake before merging', 'wait with the merge'):
        said = (lead + said if lead else said[0].upper() + said[1:]) + (')' if lead.endswith('(') else '') + '.'
        for body in (passed + '\n\n' + said, passed + '\n\nThe rows were read. ' + said + ' All the others are green.', UPDATES[0] + said + ' All the others are green.'):
            got = w.read_verdict(body, (7, 1))
            assert got and got[2] == 'hold', (body, got)
        assert w.read_verdict(passed + '\n\nThe rows were read. ' + said + GOOD, (7, 1))[2] == 'pass', said
for said in ('Nobody can read the lead row, so hold the merge.', 'You can not read the lead row, hold this PR.', 'The lead picture is blurry, so hold.', 'The bench failed to read the lead row, hold the merge.', 'The test failed;hold this PR.', 'The test failed, so turn off auto-merge while I look.', 'The test failed, so disable auto-merge while I look.', 'The test failed, so abort the merge.', 'The test failed, so do not proceed with the merge.', 'The test failed, so I have decided to hold this PR.', 'The test failed, so I am changing this to a hold.'):
    assert w.read_verdict(passed + '\n\n' + said, (7, 1))[2] == 'hold', said
for said in ('Do not count this pass.', 'The test failed, so do not use this pass.', 'The test failed, so please do not rely on this review.'):
    refused(github([note(passed + '\n\n' + said)]), 'no code review has passed', "Neon's pass was taken back")
# An example in quotes or in code, a "no need to", a rule, a list of what a tool does, a word on another PR and a count are no stops.
for said in ('Both "The test failed, so please hold this PR." and "..., so keep auto-merge off" stop it now.', 'The new row says ${'`'}The test failed, so please hold this PR.${'`'} twice.', 'The reader hears \u201cThe test failed, so hold this PR.\u201d now.', "It reads 'so hold this PR' as one.", 'The test passed, so there is no need to hold this PR.', 'The rows are green, so do not hold this PR.',
             'The bench is green, so auto-merge can stay on.', 'When main is red, hold the merge.', 'On a red main it is one rule: hold the merge if the nightly is red.', 'The helper can approve, turn off auto-merge and post.', 'PR #99 is red, so hold that one.', 'The wake is off, so hold PR #99 for now.', "The wake is off, so hold PR #99's merge.", 'The new rule stops merge conflicts, so stop merge conflicts there too.', 'PR #99 is not ready, so it must wait.', 'All 380 battles ran, 0 failed.', 'It reads fight, hold, and break.', 'The fixture has no tag, so it is refused.',
             'The PC was busy, so I stopped.', 'Two nits, not blocking.', 'No tag there is a gap, not a pass.', 'The old rule was: hold the merge button for two seconds.', 'The card holds, and the wake is clean.', 'The lane is queued, but not finished.', 'The batch stopped, so it does not proceed.', 'Both battles had gone, and drain_build() did not clear it.', 'The old flag was set, and it did not clear.', 'It seeds a cache fixture, not a capture.', 'The checkout should reserve it again or stop, not proceed without it.', 'The old hold is gone, so please go ahead.'):
    for body in (passed + '\n\n' + said, passed + '\n\nAll rows were read. ' + said + ' No blockers.'):
        for eol in ('\n', '\r\n', '\r'):
            assert w.read_verdict(body.replace('\n', eol), (7, 1))[2] == 'pass', (said, eol)
    assert github([note(passed)], [review('COMMENTED', '## Neon update\n\n' + said)])()['passed_by'] == ['Neon'], said
# R5 on PR 4629: words that are only shown in quotes or in code, a sentence that opens with another PR, and "do not" above "hold this PR."
# stop nothing, edited into a tagged pass or said in a later review. Each one counts when it is the writer's own word or about this PR.
for said in ('The parser handles "do not use this pass".', 'The parser handles "I withdraw my pass" and "my pass is withdrawn".', 'The parser handles \u201cthis is no longer a pass\u201d.', "The parser handles 'do not use this pass'.", 'The parser handles ${'`'}do not use this pass${'`'}.', 'The rows cover ${'`'}FIX FIRST${'`'}, "HOLD" and "do not merge".', '"FIX FIRST" and "HOLD" stop a pass.',
             'Both "I was wrong." and "Do not count my pass." are heard.', '${'`'}Do not merge${'`'} is read as a stop.', 'I removed "keep auto-merge off" from the list.', 'Row 4: "do not use this pass" is refused.', '| ${'`'}do not use this pass${'`'} | refused |', 'A line such as "do not merge" holds.', 'The parser handles "do not\nuse this pass".',
             'The parser handles ${'`'}I withdraw\nmy pass${'`'} now.', 'Tests read "do not merge" as a hold.', '- Tested: "do not merge", "FIX FIRST" and "HOLD".', 'The parser handles \u2018do not use this pass\u2019.',
             'For PR #99, keep auto-merge off.', 'For PR 99, keep auto-merge off.', 'For #99, do not merge yet.', 'On PR #99, do not merge.', 'In PR #99, please wait.', 'As for PR #99, this is not ready.', 'PR #99: keep auto-merge off.',
             '**For PR #99**, FIX FIRST.', '- For PR #99 (the fog job), hold the merge.', 'For PRs #98 and #99, keep auto-merge off.', 'For PR #99, I withdraw my pass.', 'For PR #99, do not use this pass.', 'Keep auto-merge off for PR #99.', 'Keep auto-merge off on #99.',
             'FIX FIRST on PR #99.', 'For PR #99 please keep auto-merge off.', 'For the other PR (#99), keep auto-merge off.', 'PR #99 only: keep auto-merge off.', 'For PR\n#99, keep auto-merge off.',
             'do not\nhold this PR.', 'Please do not\nhold this PR.', 'The rows are green, so do not\nhold this PR.', "Please don't\nhold this PR.", 'You should not\nhold the merge.', 'There is no need to\nhold this PR.', 'There is no need\nto hold this\nPR.',
             'There are no\nfixes needed.', 'Nothing must\nwait.', 'It is not a stop, so it\nwaits for nothing.', 'Do not\nkeep auto-merge off.', '> do not\n> hold this PR.', '- do not\n  hold this PR.', 'The PC was busy, so\nI stopped.',
             'The fog job is\non hold, not this one.', 'PR #99 is red, so\nhold that one.', '## There are no\nchanges there. PR #99 is red, so it must\nwait.', 'This is no longer\nblocked.'):
    for eol in ('\n', '\r\n', '\r'):
        body = passed + '\n\nThe rows were read.\n\n' + said + '\n'
        assert w.read_verdict(body.replace('\n', eol), (7, 1))[2] == 'pass', (said, eol)
        assert github([note(passed)], [review('COMMENTED', ('## Results\n\n' + said).replace('\n', eol))])()['passed_by'] == ['Neon'], (said, eol)
for said in ('Verdict: "FIX FIRST"', 'In short: "do not merge".', 'Sorry, "FIX FIRST".', 'So "do not merge".', 'All rows were read. "FIX FIRST".', 'My verdict is "FIX FIRST".', '"FIX FIRST"', '"FIX FIRST" is my verdict.', '"Do not merge", says Ryan.', 'Ryan says "do not merge".', 'The Chair ruled: "FIX FIRST".',
             'Ryan\'s words: "do not merge".', 'As Ryan put it, "do not merge".', 'This is a "FIX FIRST".', 'I change my verdict to "FIX FIRST".', 'Treat this as "FIX FIRST".', 'Please read this as "FIX FIRST".', 'I set the label "do not merge".',
             '**Verdict:** ${'`'}FIX FIRST${'`'}', 'This is ${'`'}FIX FIRST${'`'}.', 'My "CODE PASS" is withdrawn.', 'The parser handles "a", so hold this PR.', 'The parser misses "do not merge", so do not use this pass.', 'The parser misses "do not merge". Hold this PR.', '"FIX FIRST." Hold this PR.',
             'The parser misses ${'`'}do not merge${'`'}: FIX FIRST.',
             'For PR #99, the row fails, so keep auto-merge off for PR #7.', 'On hold for PR #99.', 'For PR #99, the row fails, so keep auto-merge off for https://github.com/rcbailey12/voidsworn/pull/7.', 'BLOCKING on PR #99.', 'Hold the merge for PR #99.', 'Do not merge PR #99.', 'Keep auto-merge off for PRs #99 and 7.', 'Keep auto-merge off for PR #99 and this one.', 'This is on hold for PR #99.', 'For PR #7, keep auto-merge off.', 'For this PR, keep auto-merge off.', 'For PR #99 and this one, keep auto-merge off.', 'For PR #99 and #7, keep auto-merge off.', 'For PR #99, keep auto-merge off here too.', 'For PR #99, the row fails, so hold this PR.', 'For PR #99, keep auto-merge off. Hold this PR as well.',
             'For PR #99, keep auto-merge off; do not merge this PR.', 'Do not merge PR #7.', 'Do not merge PR #99 or this one.', 'Keep auto-merge off for PR #7.', 'Do not merge before PR #99.', 'Keep auto-merge off until PR #99 lands.', 'Because of PR #99, keep auto-merge off.',
             'PR #99 is red, so keep auto-merge off.', 'For 2 reasons, hold this PR.', 'For PR #99, keep auto-merge off.\nHold this PR.', 'In PR #99, the same row fails, so do not use this pass.',
             'Please do\nnot merge this PR.', 'The row fails, so\nhold this PR.', 'My verdict is\nFIX FIRST.', 'My pass is\nwithdrawn.', 'Do not\nuse this pass.',
             'The row is red and\nHold this PR.', 'It ends with not\n\nhold this PR', 'It ends with not\n- hold this PR', 'It ends with not\n## Hold this PR', 'The gap is 5" wide\nHold this PR.', 'There are 3 of\nthem. Hold this PR.',
             'The row fails => hold this PR.', 'The row fails -> hold this PR.', 'failed => hold', 'failed -> hold'):
    for eol in ('\n', '\r\n', '\r'):
        body = passed + '\n\nThe rows were read.\n\n' + said + '\n'
        assert w.read_verdict(body.replace('\n', eol), (7, 1))[2] in ('hold', 'withdrawn'), (said, eol)
        assert w.read_verdict((body + GOOD).replace('\n', eol), (7, 1))[2] == 'pass', (said, eol)
        refused(github([note(passed)], [review('COMMENTED', ('## Results\n\n' + said).replace('\n', eol))]), 'no code review has passed' if 'pass' in said.lower() else 'held at')
# The first line is the verdict of its comment, so there a stop counts in doubt: with another number, or in quotes.
for said in ('PR #99: Neon blind review R2: FIX FIRST at ' + SHA, 'Neon blind review R2: FIX FIRST on PR #99 at ' + SHA, 'Neon blind review R2: DO NOT MERGE PR #99', 'PR #99: HOLD', 'Neon: "FIX FIRST" and "HOLD" are in.', 'For PR #99: Neon withdraws the pass.'):
    for more in ('', '\n\nThe rows were read.'):
        refused(github([note(passed), note(said + more)]), 'no code review has passed' if 'withdraws' in said else 'held at')
assert github([note(passed), note('The parser handles "do not use this pass".')])()['passed_by'] == ['Neon'], 'an example of a withdrawal as the first line'
assert w.read_verdict(passed + '\nto be landed by the Board.', (7, 1))[2] == 'pass', 'the line of a pass stands by itself'
# Under a pass a line that starts like a stop is one, unless the line above surely goes on in it.
for said in ('The answer is no\nHold this PR.', 'I think not\nHold this PR.', 'The row is red\nhold this PR.', 'The ${'`'}key is broken.\nHold this PR.\nPress ${'`'}enter${'`'} again.', 'My "pass" is withdrawn.'):
    for eol in ('\n', '\r\n', '\r'):
        body = passed + '\n\nThe rows were read.\n\n' + said + '\n'
        assert w.read_verdict(body.replace('\n', eol), (7, 1))[2] in ('hold', 'withdrawn'), (said, eol)
        assert w.read_verdict((body + GOOD).replace('\n', eol), (7, 1))[2] == 'pass', (said, eol)
# R5 on PR 4629: a mark that opens a clause was a filler too, so 65,000 characters of "=>" were read from every arrow on. Whatever OPENER takes,
# after any text, no run of fillers may pass over. Every row of up to three marks is tried, and every word.
opener, words = re.compile(w.OPENER, re.I), ('so', 'therefore', 'thus', 'hence', 'please', 'means', 'means that', 'I think', 'we still believe that', 'I say', 'and', 'but', 'then')
marks = [' ', '\t', 'a', '9', '\u2192', '\u2014', '\u201c', *'!"#$%&\'()*+,-./:;<=>?@[\\]^_{|}~', chr(96)]
def overlaps(filler, last=('', *marks)):
    seen, bad, filler = set(), [], re.compile(filler, re.I)
    for middle in [a + b + c for a in marks for b in ['', *marks] for c in last] + list(words):
        for text in (middle, 'x ' + middle + ' x', 'x' + middle + 'x'):
            for took in opener.finditer(text):
                if took[0]:
                    seen.add(took[0])
                    at = took.start()
                    while at < took.end():
                        fills = filler.match(text, at)
                        if not fills:
                            break
                        at = fills.end()
                    else:
                        bad.append((text, took[0]))
    return seen, bad
seen, bad = overlaps(w.NEAR + r'|\b(?:' + w.FILLER + '|' + w.ASKS + r')\b')
assert not bad and seen >= {',', ';', ':', '|', '(', '\u2192', '=>', '->', '--', '---', '-', *words}, (bad[:5], seen)
assert any(took == '=>' for _, took in overlaps(w.NEAR.replace('>', ''), [''])[1]), 'the overlap of round 5 would be found'
for unit in ('=>', '=>i', 'a => a + 1 ', 'my => ', '-> ', '->i', '> ', '"do not merge" ', '${'`'}hold${'`'} ', 'For PR #99, ', 'do not\n', 'say "a" ', 'please ! ', 'edit! '):
    for long in (unit * (65000 // len(unit)), ((unit * 5000)[:4990] + '\n') * 13):
        began = time.process_time()
        w.read_verdict(passed + '\n\n' + long, (7, 1))
        assert time.process_time() - began < (3 if unit == 'edit! ' else 6), 'slow to read: ' + unit
(temp / 'clause.json').write_text(json.dumps([w.OPENER, w.NEAR]), encoding='utf-8')
# Notes that only quote the words, or tell of a hold that is over, stop nothing.
for body in ('## Builder notes\n\nBoth readers hear ${'`'}Do not auto-merge.${'`'} now, and ${'`'}No longer a pass.${'`'} too.', 'R3 pushed. It answers every FIX FIRST item of R2.', '## Neon update\n\nThe rows for ${'`'}FIX FIRST${'`'} and ${'`'}HOLD${'`'} are in.', '## Notes\n\nThe reader says ${'`'}Do not auto-merge.${'`'} is a stop, and that ${'``'}Withdrawn.${'``'} is one.'):
    assert github([note(passed), note(body)])()['passed_by'] == ['Neon'], body
assert github([note(passed + '\n\n' + FENCE + '\n' + passed.replace(SHA, OLD) + '\n' + FENCE)])()['passed_by'] == ['Neon'], 'a sample below a pass'
# One model family is one reviewer. Whichever of its names takes a pass back, or gives one that is not plain, no older pass of it stands.
for kin in (('Codex', 'Astra'), ('Claude', 'Opus', 'Fable', 'Sonnet'), ('Gemini', 'Neon')):
    other = 'Neon' if 'Codex' in kin else 'Astra'
    for gave in kin:
        for took in kin:
            both_said = [note(gave + passed[4:]), note(other + passed[4:])]
            for back in (': withdrawn.', ' blind review R4: withdrawn', ' blind review R4: CODE PASS'):
                assert github(both_said + [note(took + back)])()['passed_by'] == [other], (gave, took, back)
                assert github(both_said, [review('COMMENTED', took + back)])()['passed_by'] == [other], (gave, took, back)
            assert sorted(github(both_said + [note(took + ': withdrawn.'), note(gave + passed[4:])])()['passed_by']) == sorted((gave, other)), (gave, took)
            assert sorted(github(both_said + [note(other + ' (visual review): withdrawn.')])()['passed_by']) == sorted((gave, other)), 'a look that is taken back'
# Every line end is one, before a comment is cut out: a fence closes in a comment from a browser too, so what Markdown hides below it
# stays hidden, and what stands right after a hidden comment is heard.
for eol in ('\n', '\r\n', '\r'):
    for top in (passed, 'Chair Gate: cleared after the R4 FIX FIRST, split PR'):
        below = lambda text: note((top + '\n\n' + FENCE + 'js\ncode\n' + FENCE + '\n\n' + text).replace('\n', eol))
        held = 'Neon (code' if top == passed else 'Board (code'
        refused(github([note(passed), below('Checked.<!-- note -->Hold.')]), 'held at', held)
        refused(github([note(passed), note(top + eol + 'Hold.')]), 'held at', held)
        for hidden in ('<!-- earlier note: FIX FIRST -->', '<!-- Withdrawn. -->', '<!-- a\nHold.\nb -->'):
            assert github([note(passed), below(hidden)])()['passed_by'] == ['Neon'], (top, eol, hidden)
    assert github([note((passed + '\n\n' + FENCE + '\ncode\n' + FENCE + '\n<!-- Hold. -->' + GOOD).replace('\n', eol))])()['passed_by'] == ['Neon'], eol
# a Chair ruling may name the FIX FIRST it settles, and is no Board hold. Anything else the Chair says there still is.
for body in ('Chair Gate: cleared after the R4 FIX FIRST, split PR', 'Board Chair: cleared after the R4 FIX FIRST, one invariant + fuzzer', '**Board Chair (T3 Neon):** the R4 FIX FIRST is overruled, override', 'Chair Gate: cleared, the queue invariant holds over 1e6 fuzz steps',
             'Chair Gate: cleared, split\n\nThis settles the R4 FIX FIRST.'):
    assert w.read_verdict(body) is None and github([note(passed), note(body)])()['passed_by'] == ['Neon'], body
    refused(github([note('Board: VETO'), note(passed), note(body)]), 'held at', 'Board (code')   # and it lifts no veto
    for more in ('\n\nVerdict: HOLD', '\n\nBoard: DO NOT MERGE', '\n\nThe R5 FIX FIRST still stands.', tag('board', 'FIX_FIRST')):
        hold_on('Board (code', body + more)
for said in ('VETO', 'HOLD', 'BLOCK, cleared nothing', 'STOP, split this PR', 'WAIT for the ruling', 'waiting on the fuzzer', 'NOT CLEARED', 'hasn\u2019t cleared', 'DO NOT MERGE, ruling below', 'ruling: FIX FIRST, split', 'cleared after the R4 FIX FIRST? No.', 'will be cleared after the R4 FIX FIRST is fixed', 'cleared after the R4 FIX FIRST, VETO on the rest'):
    for chair in ('Board Chair: ', 'Chair Gate: ', '**Board Chair (T3 Neon):** '):
        hold_on('Board (code', chair + said)
# R6 on PR 4629: a stop beside a ruling holds on the line of the ruling, on the next one, and cut in two between them. An example does not.
rulings, chair_rows = ('cleared for R5', 'cleared for R5 after the R4 FIX FIRST', 'override, proceed to R5', 'the R4 ${'`'}FIX FIRST${'`'} is cleared, proceed to round 5'), []
stops = ('please delay the merge.', 'delay the merge.', 'keep auto-merge off.', 'please hold this PR.', 'do not merge this PR.', 'do not use this pass.', 'FIX FIRST.', 'this is not ready.')
examples = ('the parser hears "delay the merge" now.', 'the rows cover ${'`'}keep auto-merge off${'`'}.', 'all fixes stay in two files.', 'the merge order stays the same.')
for who, ruling, joins, (said, stop) in itertools.product(('Board Chair: ', 'Chair Gate: ', '**Board Chair (T3 Neon):** ', '## Chair Gate: '), rulings, (', but ', '; ', ', ', ', and ', '. ', ', so ', '.\n', '.\n\n'), [(said, True) for said in stops] + [(said, False) for said in examples]):
    head, line = who + ruling, who + ruling + joins + (said[0].upper() + said[1:] if joins[0] == '.' else said)
    cuts = [at for at, mark in enumerate(line) if mark == ' ' and at > len(head)] if who[0] != '#' else []
    for body in (line, *(line[:at] + '\n' + line[at + 1:] for at in cuts[len(chair_rows) % 3::3])):
        for eol in ('\n', '\r\n', '\r'):
            got = w.read_verdict(body.replace('\n', eol), (7, 1))
            assert (got and got[2] in ('hold', 'withdrawn')) if stop else got is None, (body, eol, got)
        chair_rows.append((body, stop))
for body, stop in chair_rows[::9]:
    if stop:
        refused(github([note(passed), note(body)]), 'held at' if w.read_verdict(body, (7, 1))[2] == 'hold' else 'no code review has passed')
    else:
        assert github([note(passed), note(body)])()['passed_by'] == ['Neon'], body
(temp / 'chair.json').write_text(json.dumps(chair_rows), encoding='utf-8')
for body in ('Chair Gate: cleared for R7.', 'Board Chair: the R4 FIX FIRST. Cleared for R5.', 'Chair Gate: cleared for R5, FIX FIRST settled.', 'Chair Gate: cleared for R5, but FIX FIRST of R4 stays in the notes.', 'Chair Gate: cleared for R5 after the R4 CODE PASS and FIX FIRST.', 'Chair Gate: cleared for R5 (${'`'}delay the merge${'`'} is heard now).',
             'Chair Gate: cleared for R5. For PR #999, keep auto-merge off.', 'Chair Gate: cleared for R5, one invariant that holds, and a fuzzer.', 'Chair Gate: cleared for R5.\n\nScope: fix ${'`'}Board Chair: cleared for R5, but please delay the merge.${'`'} only.'):
    assert w.read_verdict(body, (7, 1)) is None, body
for more in (', but please delay the merge.', '. Please delay the merge.', '\nPlease delay the merge.', '\n\nBut please delay the merge.', ', but please\ndelay the merge.'):
    refused(github([note(passed + more)]), 'held at')
for unit in ('invariant ', 'Invariant holds ', 'but FIX FIRST. ', 'FIX FIRST ', 'to R5, ', 'to the next ', '${'`'}delay the merge${'`'} ', '. ', '.:(', '/,:* '):
    for long in (unit * (65000 // len(unit)), unit * (4900 // len(unit))):
        began = time.process_time()
        w.read_verdict('Board Chair: cleared for R5, ' + long, (7, 1))
        w.chair_gate(SHA, [note('Board Chair: cleared for R5, ' + long)], [])
        assert time.process_time() - began < 3, 'slow to read on a ruling line: ' + unit
for long in ('Head:' + '*' * 65000, ('Head:' + '*' * 4900 + '\n') * 13, '<!--' * 16000):   # the gate looks for the commit of a failed round on every line
    began = time.process_time()
    w.chair_gate(SHA, [note('Astra blind review R3: FIX FIRST\n\n' + long)], [])
    assert time.process_time() - began < 3, 'slow to read under a failed round: ' + long[:7]
for body in ('> %s', '~~%s~~', FENCE + '\n%s\n' + FENCE, '    %s', '${'`'}%s${'`'}'):
    refused(github([note(passed), note(body % 'Chair Gate: cleared after the R4 FIX FIRST, split PR')]), 'held at')
# Issue 4609: "<" in a review is code as often as it is a tag. No line between a "<" and a ">" further down may get lost.
ANGLES = (('Checked ${'`'}if i<n:${'`'} in battle.gd.', 'Checked ${'`'}func apply() -> void:${'`'} in rules.gd.'), ('Checked ${'`'}a<b${'`'} in plan.js.', 'Checked ${'`'}runs.find(r => r.ok)${'`'}.'), ('Checked ${'`'}<!--${'`'} handling in splitTag.', '> see line 71'),
          ('Checked ${'`'}<!--${'`'} handling.', 'Then ${'`'}-->${'`'} too.'), ('It is a <b and c there.', 'x -> y'), ('Even x<p here', 'so r => r.ok'), ('Checked <!-- by hand', 'and --> too'), ('<n', '>'), ('for i<count', '<!-- end -->'), ('A <a href=x', '> quoted'),
          (FENCE + '\n<!--\n' + FENCE, FENCE + '\n-->\n' + FENCE), ('~~~html\n<!--\n~~~', '-->'), ('- ' + FENCE + '\n  <!--\n  ' + FENCE, '-->'), ('    <!--', '    -->'), ('Dictionary<string, int> is read', 'Array<Unit> too'),
          ('Checked ${'`'}<!--${'`'} in i <n.', 'c > d and ${'`'}-->${'`'}'))
for above, below in ANGLES:
    for gap in ('\n', '\n\n'):
        plain = passed + '\n\n' + above + gap + 'All fine.' + gap + below
        assert github([note(plain)])()['passed_by'] == ['Neon'], plain
        for said in ('Withdrawn.', 'I retract this.'):
            refused(github([note(plain.replace('All fine.', said))]), 'no code review has passed', "Neon's pass was taken back")
        for said in ('Verdict: FIX FIRST', 'DO NOT MERGE', 'Hold.', 'Not ready.'):
            refused(github([note(plain.replace('All fine.', said))]), 'held at', 'Neon (code')
# and HTML that parts two lines, or stands for a letter, parts and stands for them here
for said in ('Checked files<br>Hold.', 'Checked files.<br/>Hold.', '<p>Checked files</p><p>Hold.</p>', '<p align="center">Checked files</p>\n<p>Hold.</p>', '<div>Checked</div><div>Hold.</div>', '<ul><li>Checked</li><li>Hold.</li></ul>', '<table><tr><td>Verdict</td><td>HOLD</td></tr></table>', '<h3>Checked</h3>Hold.',
             '<section>Checked</section><section>Hold.</section>', '<dl><dt>Checked</dt><dd>Hold.</dd></dl>', '<center>Hold.</center>', '<ins>Hold.</ins>', '<foo>Hold.</foo>', 'Checked.<b>Hold.</b>', 'Checked.<img src="x.png">Hold.', 'HO<wbr>LD', '<span title="a > b">Hold.</span>', '<details>\n<summary>More</summary>\n\nHold.\n</details>',
             'for i <n.\nFIX<!-- x -->FIRST\nwhile j> 0', 'for i <n.\nDo<!-- x -->not<!-- y -->merge.\nwhile j> 0', 'if a <b, FIX<!-- x -->FIRST, c > d', 'It is <b off<!-- x -->\nHold.\nc >', 'It is <b HO<!-- x -->LD c > there', 'It is <b FIX<!-- x -->FIRST c > there', 'FIX<foo\nbar=1>FIRST',
             'Don&#39;t merge.', 'Don&#x27;t merge.', 'Don&#X27;t merge.', 'Don&#039;t merge.', 'Don&#39t merge.', 'Don&apos;t merge.', 'Don&rsquo;t merge.', 'Don&#8217;t merge.', 'Don&#146;t merge.', 'DO&nbsp;NOT&nbsp;MERGE', 'FIX&#32;FIRST', 'FIX&NonBreakingSpace;FIRST', '&#72;OLD', '&#x48;&#x4F;LD', 'HO&shy;LD', 'HO&ZeroWidthSpace;LD', 'HO&#8203;LD', 'Checked.&#10;Hold.',
             'Verdict&colon; needs another look', '&copy; Hold.', '&Hold;', '&amp; Hold.', 'FIX&ndash;FIRST: the wake', 'Checked. &check; Hold.'):
    refused(github([note(passed + '\n\n' + said)]), 'held at', 'Neon (code')
    hold_on('Board (code', '## Board\n\n' + said)
for said in ('With<b></b>drawn.', 'Checked<br>Withdrawn.', '<p>Withdrawn.</p>', '&#87;ithdrawn.', 'I don&#39;t mind. My pass is void.'):
    refused(github([note(passed + '\n\n' + said)]), 'no code review has passed', "Neon's pass was taken back")
for more in ('<!-- FIX FIRST -->', '<!--\nHold.\n\nWithdrawn.\n-->', 'Checked <!-- HOLD --> all.', '  <!-- Hold. -->', '<details><summary>Checks</summary>\n\nAll green.\n</details>', 'a<b && c>d', '${'`'}Array<int>${'`'} -> void', 'Tom &amp; Ann', 'x &lt; y &rarr; z', '<img src="hold.png" alt="the wake">', '<a href="https://x/hold">log</a>'):
    assert github([note(passed + '\n\n' + more)])()['passed_by'] == ['Neon'], more
# Issue 4609: a hold on another commit, edited in under a pass, holds that commit and not the one that passed
for more in ('R4: FIX FIRST at ', 'Update: DO NOT MERGE at ', '<p>R4: FIX FIRST at '):
    late = passed.replace(SHA, OLD) + '\n\nNo blockers.\n\n' + more + SHA
    refused(github([note(passed), note(late)]), 'held at', 'Neon (code')
    assert github([note(late), note(passed)])()['passed_by'] == ['Neon'] == github([note(passed + '\n\n' + more + OLD)])()['passed_by'], more
# Issue 4609: a word that stops counts from the last edit of its comment, a pass from when it was posted, and in one second the first
# one wins. Three thousand threads at random, by that rule, and review_verdict.js is asked for the same ones below.
WORDS = {'pass': ' blind review R3: CODE PASS at ' + SHA, 'hold': ' blind review R3: FIX FIRST at ' + SHA, 'edited': ' blind review R3: CODE PASS at ' + SHA + '\n\nChecked ${'`'}a<b${'`'}.\n\nVerdict: HOLD\n\nx -> y',
         'withdrawn': ' blind review R3: CODE PASS at ' + SHA + '\n\nWithdrawn.', 'late': ' blind review R2: CODE PASS at ' + OLD + '\n\nNo blockers.\n\nR3: FIX FIRST at ' + SHA}
roll, timed, ends = random.Random(4609), [], {True: 0, False: 0}
minute = lambda n: '2026-02-01T10:%02d:00Z' % n
for thread in range(3000):
    comments, reviews, want = [], [], []
    says = {'Neon': [], 'Astra': []}
    for turn in range(roll.randint(1, 5)):
        seat, word, posted = roll.choice(('Neon', 'Astra')), roll.choice(('pass', 'pass', 'pass', 'hold', 'edited', 'withdrawn', 'late')), roll.randint(0, 6)
        said = {'user': {'login': w.OWNER}, 'body': seat + WORDS[word]}
        if roll.random() < 0.3:
            state = roll.choice(('COMMENTED', 'COMMENTED', 'PENDING', 'DISMISSED'))
            reviews.append(dict(said, state=state, commit_id=SHA, submitted_at=minute(posted)))
            if state != 'COMMENTED':
                continue
            edited = posted
        else:
            edited = roll.choice((posted, posted, roll.randint(posted, 8)))
            comments.append(dict(said, created_at=minute(posted), updated_at=minute(edited)))
        says[seat].append((word == 'pass', posted if word == 'pass' else edited))
    comments.sort(key=lambda c: c['created_at'])   # as GitHub lists them
    for seat, rows in says.items():
        last = max((at for good, at in rows if not good), default=-1)
        if any(good and at > last for good, at in rows):
            want.append(seat)
        ends[seat in want] += 1
    got = w.standing_verdicts(SHA, comments, reviews, (7, 1))[0]
    assert sorted(who[0] for who, word in got.items() if word == 'pass') == sorted(want), (comments, reviews, want, got)
    timed.append([comments, reviews, sorted(want)])
assert min(ends.values()) > 1000, ends
for posted, changed, seconds, opens in ((1, 5, 3, False), (1, 3, 3, False), (1, 2, 3, True)):   # posted, edited into a hold, a passing review in between
    old = dict(note(passed.replace('CODE PASS', 'FIX FIRST')), created_at=minute(posted), updated_at=minute(changed))
    newer = dict(review('COMMENTED', passed), submitted_at=minute(seconds))
    assert ([*w.standing_verdicts(SHA, [old], [newer])[0].values()] == ['pass']) == opens, (posted, changed, seconds)
hold, typo = dict(note('Neon blind review R4: FIX FIRST at ' + SHA), created_at=minute(4)), dict(note(passed), created_at=minute(1), updated_at=minute(9))
refused(github([typo, hold]), 'held at', 'Neon (code')   # a typo mended in the old pass
(temp / 'timed.json').write_text(json.dumps(timed), encoding='utf-8')
# Issue 4609: a hold on its own line is heard whatever stray signs stand around it, unless a comment opens above it, and the signs alone
# hold nothing. Three thousand comments at random. review_verdict.js is asked for these too.
SIGNS = ('i<n', 'a <b', 'c > d', 'x -> y', 'r => r.ok', '${'`'}', '${'`'}${'`'}', FENCE, '~~~', '<!--', '-->', '<!-- x -->', '<br>', '<p>', '</td>', '<foo x="', '">', '<b ', '&lt;', '"', '**', '\n', '    ', '> ', '- ', 'the wake')
# Each one says the same with the line ends of a browser, and with old ones.
heeded = 0
for turn in range(3000):
    above, below = (''.join(roll.choice(SIGNS) + roll.choice(('', ' ', '\n')) for _ in range(roll.randint(0, 5))) for side in range(2))
    said = roll.choice(('Hold.', 'Withdrawn.', 'DO NOT MERGE', 'Verdict: FIX FIRST', 'Do<foo>not merge.', 'Don&#39;t merge.', 'Verdict: No longer a pass.', 'Do not auto-merge.'))
    assert read_verdicts(passed + '\n\n' + above + '\n' + below)[0][2] == 'pass', (above, below)
    text = roll.choice((passed + '\n\n' + above + '\n' + below, above + '\n' + said + '\n' + below, passed + '\n\n' + above + said + below, passed + '\n\n' + above + said + below + GOOD))
    assert read_verdicts(text.replace('\n', '\r\n'), (7, 1)) == reads(text, (7, 1)) == reads(text.replace('\n', '\r'), (7, 1)), text
    if not re.search(r'(?m)^ {0,3}<!--', above):
        heeded += 1
        assert read_verdicts(passed + '\n\n' + above + '\n' + said + '\n' + below)[0][2] in ('hold', 'withdrawn'), (above, said, below)
assert heeded > 2000, heeded
# blocker 2: which pull request counts
for wrong in (dict(head={'sha': OLD}), dict(base={'ref': 'other'}), dict(head={'repo': {'full_name': 'fork/voidsworn'}}), dict(head={'repo': None}), dict(state='closed')):
    refused(github([note(passed)], pulls=[pull(**wrong)]), 'no open or merged pull request')
assert github([note(passed)], pulls=[pull(state='closed', merged_at='2026-01-01T00:00:00Z')])()['pr'] == 7
refused(github({7: [note(passed)], 8: [note('Astra blind review R1: FIX FIRST at ' + SHA)]}, pulls=[pull(), pull(8)]), 'Astra (code, PR 8)')
# the checks
refused(github([note(passed)], conclusion='failure'), 'All checks')
refused(github([note(passed)], job='Lint'), 'All checks')
refused(github([note(passed)], job_ends='skipped'), 'All checks')
refused(lambda: w.gate(SHA, env, lambda *a: {'message': 'rate limited'}), 'does not understand')

# the real plan's own lengths. The packet checks below use a copy of it with short clips.
for row in w.load_plan()['groups']:
    clips = w.planned(row, w.load_plan())[1]
    if row['id'] == 'sun_clip':
        assert clips == {'sun_20s': ('HOLLOW_SUN', 600, 600)}, clips
    elif row['id'] == 'stopped_wake':
        assert {least for _, least, _ in clips.values()} == {180} and len(clips) == 3, clips
    elif 'kill' in row['id']:
        assert clips[row['id']][1] >= 60, clips

# where a packet may go, and what a receipt may name
for desk in ('C:/Users/x/Downloads/voidsworn_test/desk', 'C:\\Users\\x\\Downloads\\Voidsworn_Test\\DESK\\batch', '/h/voidsworn_test/x/../desk'):
    assert w.is_desk(desk), desk
    refused(lambda: w.packet_folder(desk), 'never in')
refused(lambda: w.packet_folder(home / 'Downloads/voidsworn_test'), 'never in')
assert not w.is_desk(home / 'Downloads/voidsworn_test/where_ryan_plays/out_1/desk')
for bad in ('', '.', '..', '../x', '..\\x', 'a/b', 'a\\b', 'C:x', '/x', 'x.png.', 'x ', 'NUL', 'con.png', 'a..b', 'x\n', None, 7):
    try:
        w.leaf(bad)
    except ValueError:
        continue
    raise AssertionError('%r was taken as a file name' % (bad,))
assert w.leaf('stopped_wake_c26_D22_23_way.png')
# R3 item 3: the packet folder itself must be real, whether its target is empty, full or gone
job, away = temp / 'job', temp / 'away'
job.mkdir()
away.mkdir()
link(away, job / 'desk')
refused(lambda: w.packet_folder(job), 'link that leads out')
away.rmdir()
refused(lambda: w.packet_folder(job), 'link that leads out')
unlink(job / 'desk')
assert w.packet_folder(job) == job / 'desk'
# Issue 4736: the shared table, as this gate hears it. The test asks the other readers the same.
families = {'Neon': 'neon', 'Codex': 'codex', 'Claude': 'claude', 'Board': 'board', 'Artoo': 'board', 'Chair': 'chair', 'a reviewer with no name': 'board'}
w.read_verdicts, shared = reads, []   # two names of one family can both stand here, and any hold refuses
kept = {}
def keep(name):
    real = getattr(w, name)
    def call(*a):
        kept[name] = real(*a)
        return kept[name]
    setattr(w, name, call)
keep('standing_verdicts')
keep('chair_gate')
for comments, reviews in json.loads((temp / 'shared.json').read_text(encoding='utf-8')):
    try:
        allowed = bool(github(comments, reviews)())
    except w.Refused:
        allowed = False
    words = {families[w.family(seat)]: word for (seat, kind), word in sorted(kept['standing_verdicts'][0].items(), key=lambda had: had[1] == 'hold') if kind == 'code'}
    shared.append([words, kept['chair_gate'][1], allowed])
(temp / 'shared_said.json').write_text(json.dumps(shared), encoding='utf-8')
(temp / 'heard.json').write_text(json.dumps([[body, own, said] for (body, own), said in heard.items()]), encoding='utf-8')
print('PROBE_OK')
`;

// ------------------------------------------------------------------ the packet, from made-up pictures
const PACKET_PROBE = PROBE_HEAD + String.raw`
import ast
from PIL import Image
plan, tools = w.load_plan(), w.picture_tools()
# Noise is slow to pack and a stamp slow to draw. Pack it lightly and draw each stamp once: the pictures are the same.
real_save, real_strip, strips = Image.Image.save, tools.strip_for, {}
def save(self, to, format=None, **options):
    if str(to).endswith('.png') or format == 'PNG':
        options.setdefault('compress_level', 1)
    return real_save(self, to, format, **options)
def strip_for(record, size):
    key = (*tools.text_lines(record), *size, 'build_sha256' in record)
    if key not in strips:
        strips[key] = real_strip(record, size)
    return strips[key].copy()
Image.Image.save, tools.strip_for = save, strip_for
raw, count = temp / 'raw', [0]
def source(commit):
    one = {'source_commit': commit, 'source_dirty': False, 'source_diff_sha256': '', 'source_dirty_files': {}, 'stage': 'pre-merge capture'}
    return dict(one, picture_name='t', date='2026-01-01T00:00:00Z', image_sha256='0' * 64, sources=[one])
def picture(path, size, commit=SHA, flat=None, below=120):
    count[0] += 1
    image = Image.new('RGB', (size[0], size[1] + below), (9, 9, 9))
    image.paste(Image.new('RGB', tuple(size), flat) if flat else Image.effect_noise(tuple(size), 40 + count[0] % 40).convert('RGB'), (0, 0))
    tools.save_picture(image, path, 'pre-merge capture', sources=[source(commit)])
def write(path, data):
    path.write_text(json.dumps(data), encoding='utf-8')
def frame(path, flat=None, size=None, commit=SHA):
    count[0] += 1
    image = Image.new('RGB', tuple(size or plan['resolution']), flat) if flat else drawn.resize(tuple(size or plan['resolution']))
    tools.save_picture(image, path, 'pre-merge capture', sources=[source(commit)])
drawn = Image.effect_noise(tuple(plan['resolution']), 60).convert('RGB')
def frames(folder, n):
    folder.mkdir(parents=True)
    for i in range(n):
        frame(folder / ('f_%04d.jpg' % i))
rows, order = {row['id']: row for row in plan['groups']}, w.fleet_order()
# The table is also a plain Python dict, so it is read here without the job's own pattern. A new hull needs no edit.
table = (root / 'godot/render/hull_table.gd').read_text(encoding='utf-8').split('const AI_HULLS := ', 1)[1].split('\n}', 1)[0]
hulls = list(dict.fromkeys(ast.literal_eval(table + '\n}').values()))
assert order == hulls, ('fleet_order() is not the hulls of hull_table.gd, in order', order, hulls)
assert len(set(order)) == len(order) and {'E15', *rows['ships']['codes']} <= set(order), order
for gid, row in rows.items():
    stills, clips, _ = w.planned(row, plan)
    folder = raw / gid
    if gid == 'ships':
        listed = []
        for code in row['codes']:
            for cam in row['cams']:
                name = 'fleet/world/%02d_%s%s.png' % (order.index(code), code, '' if cam == 170 else '__c%d' % cam)
                picture(folder / name, (400, 240) if cam == 170 else (480, 270), below=0)
                listed.append({'code': code, 'cam': cam, 'sky': row['sky'], 'file': name})
        write(folder / 'bench.json', {'commit': SHA, 'stills': listed})
        continue
    size = row.get('size', plan['resolution'])
    for name in stills:
        picture(folder / name, size)
    for name, (_, least, _) in clips.items():
        frames(folder / name, least)
    write(folder / 'receipt.json', {'schema': 1, 'group': gid, 'commit': SHA, 'rehearsal': False, 'facts': {}, 'problems': [], 'ok': True,
        'stills': [{'file': f, 'sheet': sheet, 'code': code, 'label': 'x', 'size': size} for f, (code, sheet) in stills.items()],
        'clips': [{'id': c, 'code': code, 'label': 'x', 'fps': 30, 'frames': least, 'bad': 0, 'cues': []} for c, (code, least, _) in clips.items()]})
def ffmpeg(self, *args):   # stands in for the encoder: the "mp4" holds how many frames went in
    if args[-1].endswith('.mp4'):
        pathlib.Path(args[-1]).write_text(str(len(list(pathlib.Path(args[args.index('-i') + 1]).parent.glob('f_*.jpg')))))
    return 'frame= %s' % pathlib.Path(args[-1] if args[-1].endswith('.mp4') else args[args.index('-i') + 1]).read_text()
w.Packet.run_ffmpeg = ffmpeg

def job(out, groups, logs=None, steps=None):
    """The two things the job file leaves beside the raw pictures."""
    out.mkdir()
    done = {g: 'LOOK_BENCH_DONE\n' if g == 'ships' else 'WHERE_RYAN_PLAYS_DONE %s\n' % g for g in groups}
    for g, text in dict(done, **(logs or {})).items():
        if text is not None:
            (out / (g + '.txt')).write_text(text, encoding='utf-8')
    (out / 'steps.txt').write_text(''.join('%s 0\n' % g for g in groups) if steps is None else steps, encoding='utf-8')
    return out
def packet_of(out):
    return json.loads((out / 'desk/packet.json').read_text(encoding='utf-8'))

# the positive control: everything the plan asks for, and nothing else, is a complete packet
full = job(temp / 'full', rows)
assert w.build(raw, full, SHA, 'x', plan) == 0, packet_of(full)['groups']
whole = packet_of(full)
assert whole['complete'] is True and whole['commit'] == SHA and all(g['ok'] for g in whole['groups'].values()) and len(whole['groups']) == 8
kinds = {k: [f for f in whole['files'] if f['kind'] == k] for k in ('sheet', 'crop', 'clip')}
assert (len(kinds['sheet']), len(kinds['crop']), len(kinds['clip'])) == (18, 24 + 4 + 6 + 12 + 12 + 4 + 5, 6), {k: len(v) for k, v in kinds.items()}
assert all(f['width'] == 1280 and f['height'] <= 720 for f in kinds['sheet'])
assert next(f for f in kinds['clip'] if f['shots'] == ['sun_20s'])['frames'] == 40
with Image.open(raw / 'flagships/refit_V17_37.png') as a, Image.open(full / 'desk/crops/flagships_refit_V17_37.png') as b:
    box = (0, 0, *rows['flagships']['size'])
    assert a.convert('RGB').crop(box).tobytes() == b.convert('RGB').crop(box).tobytes(), 'the crop is not the captured pixels'
assert w.check(full) == 0
refused(lambda: w.build(raw, full, SHA, 'x', plan), 'own folder')
refused(lambda: w.build(raw, temp / 'short', SHA[:7], 'x', plan), '40-character')
def forged(change):
    """check() on the finished packet with its list changed."""
    files = [dict(f) for f in whole['files']]
    write(full / 'desk/packet.json', dict(whole, files=change(files) or files))
    try:
        return w.check(full)
    finally:
        write(full / 'desk/packet.json', whole)
row_of = lambda files, path: next(f for f in files if f['path'] == path)
assert forged(lambda files: None) == 0
assert forged(lambda files: [f for f in files if f['shots'] != ['sun_00600s.png']]) == 1, 'a packet with one clock taken out still checked as complete'
# R4 item 4: another picture's file under this one's name, a row that is there twice, and one the plan never asked for
NEAR, MID = 'crops/ships_V18_51_c26.png', 'crops/ships_V18_51_c60.png'
def pasted(files):
    row_of(files, NEAR).update({k: row_of(files, MID)[k] for k in ('path', 'sha256', 'bytes', 'width', 'height')})
assert forged(pasted) == 1, 'the camera 60 crop stood in for camera 26'
assert forged(lambda files: row_of(files, NEAR).update(codes=['V16_37'])) == 1
assert forged(lambda files: files + [dict(row_of(files, NEAR))]) == 1
assert forged(lambda files: files + [dict(row_of(files, NEAR), group='extra')]) == 1
assert forged(lambda files: row_of(files, 'sheets/sun_stills.png').update(shots=['sun_00000s.png'])) == 1
os.link(full / 'desk' / NEAR, temp / 'twin.png')   # R4 item 3
try:
    w.check(full)
except ValueError as exc:
    assert 'hard link' in str(exc)
else:
    raise AssertionError('a file shared with another folder was accepted')
(temp / 'twin.png').unlink()
assert w.check(full) == 0

# one change at a time, one group at a time: the control passes, every change is named and fails the packet
runs = [0]
def one(gid, *words, change=None, files=(), every=False, **kwargs):
    """Builds one group after change(receipt) and puts everything back. Of the ships only the first three, unless every."""
    row = rows[gid] if gid != 'ships' or every else dict(rows[gid], codes=rows[gid]['codes'][:3])
    runs[0] += 1
    path = raw / gid / ('bench.json' if gid == 'ships' else 'receipt.json')
    before = {p: p.read_bytes() for p in (path, *files, *(tools.sidecar(p) for p in files))}
    try:
        if change:
            receipt = json.loads(before[path])
            change(receipt)
            write(path, receipt)
        out = job(temp / ('one_%d' % runs[0]), [gid], **kwargs)
        outside = {p for p in temp.iterdir()} | {p for p in raw.iterdir()}
        code = w.build(raw, out, SHA, 'x', dict(plan, groups=[row]))
        assert outside == {p for p in temp.iterdir()} | {p for p in raw.iterdir()} and {p.name for p in out.iterdir()} <= {'desk', 'steps.txt', gid + '.txt'}, 'wrote outside the packet'
        assert {p.name for p in (out / 'desk').iterdir()} == {'sheets', 'crops', 'clips', 'packet.json'}, 'wrote outside its folder'
    finally:
        for p, data in before.items():
            p.write_bytes(data)
    packet = packet_of(out)
    said = '; '.join(packet['groups'][gid]['problems'])
    assert (code, packet['complete'], packet['groups'][gid]['ok']) == ((1, False, False) if words else (0, True, True)), (gid, words, said)
    assert all(word in said for word in words), (words, said)
    return packet
# blocker 4: each shot by itself, the job's own result and the log
one('sun_stills')
one('sun_clip')
part = one('sun_stills', 'sun_00600s.png', change=lambda r: r['stills'].pop(1))
assert [f['shots'] for f in part['files'] if f['kind'] == 'sheet'] == [['sun_00000s.png', 'sun_03600s.png', 'sun_07200s.png']], 'the good stills were thrown away'
one('sun_stills', 'came twice', 'sun_00600s.png', change=lambda r: r['stills'].__setitem__(1, r['stills'][0]))
one('sun_stills', 'not a still the plan asks for', change=lambda r: r['stills'][1].update(code='V17_37'))
one('sun_stills', 'SCRIPT ERROR', logs={'sun_stills': 'SCRIPT ERROR: x\nWHERE_RYAN_PLAYS_DONE sun_stills\n'})
one('sun_stills', 'SHADER ERROR', logs={'sun_stills': 'SHADER ERROR: x\nWHERE_RYAN_PLAYS_DONE sun_stills\n'})
one('sun_stills', 'does not end in', logs={'sun_stills': 'WHERE_RYAN_PLAYS_REHEARSED sun_stills\n'})
one('sun_stills', 'left no log', logs={'sun_stills': None})
one('sun_stills', 'ended with: 124', steps='sun_stills 124\n')
one('sun_stills', 'ended with: not-drawn', steps='sun_stills not-drawn-gpu-not-cleared\n')
one('sun_stills', 'recorded no result', steps='sun_clip 0\n')
one('sun_stills', 'does not say ok', change=lambda r: r.update(ok=False))
one('sun_stills', 'the disc stood still', change=lambda r: r.update(ok=False, problems=['the disc stood still']))
one('ships', 'no picture of I8_37 at camera 60', change=lambda r: r['stills'].pop(7))
# blocker 4: the frames on disk, not the receipt's word
last = raw / 'sun_clip/sun_20s/f_0039.jpg'
def drop_last(receipt, say=40):
    last.unlink()
    receipt['clips'][0]['frames'] = say
one('sun_clip', '39 frames on disk, 40 in the receipt', 'no clip sun_20s', change=drop_last, files=[last])
one('sun_clip', 'the plan needs 40', change=lambda r: drop_last(r, 39), files=[last])
# R4 item 5: every frame is looked at, not only the first, middle and last
clip = raw / 'sun_clip/sun_20s'
for i, flat in ((2, (0, 0, 0)), (27, (15, 26, 63)), (38, (128, 128, 128))):
    bad = clip / ('f_%04d.jpg' % i)
    one('sun_clip', bad.name + ' is blank', 'no clip sun_20s', change=lambda r: frame(bad, flat), files=[bad])
bad = clip / 'f_0007.jpg'
one('sun_clip', 'f_0007.jpg was drawn from ' + OLD, change=lambda r: frame(bad, commit=OLD), files=[bad])
one('sun_clip', 'f_0007.jpg is 320x180', change=lambda r: frame(bad, size=(320, 180)), files=[bad])
one('sun_clip', 'wrong picture name', change=lambda r: (shutil.copyfile(clip / 'f_0008.jpg', bad), shutil.copyfile(tools.sidecar(clip / 'f_0008.jpg'), tools.sidecar(bad))), files=[bad])
one('sun_clip', '3 of them bad', change=lambda r: r['clips'][0].update(bad=3))
one('sun_clip', 'at 25 a second', change=lambda r: r['clips'][0].update(fps=25))
one('one_shot_kill', 'no clip one_shot_kill', change=lambda r: r['clips'].clear())
# blocker 3: names that climb out
for name in ('../../escaped', '..\\..\\escaped', '../crops/escaped', str(temp / 'escaped')):
    one('sun_stills', 'not a plain file name', change=lambda r: r['stills'][0].update(sheet=name))
    one('sun_stills', 'not a plain file name', change=lambda r: r['stills'][0].update(file=name + '.png'))
    one('sun_clip', 'not a plain file name', change=lambda r: r['clips'][0].update(id=name))
one('ships', 'is not the look_bench picture', change=lambda r: r['stills'][0].update(file='../sun_stills/sun_00000s.png'))
# R3 item 3: a folder that is really somewhere else. Nothing may land there, at the start or at the last write.
elsewhere, odd = temp / 'elsewhere', job(temp / 'odd', ['sun_stills'])
elsewhere.mkdir()
def untouched(call):
    refused(call, 'link that leads out')
    assert not list(elsewhere.iterdir()), 'wrote through the link'
only = dict(plan, groups=[rows['sun_stills']])
link(elsewhere, odd / 'desk')
untouched(lambda: w.build(raw, odd, SHA, 'x', only))
unlink(odd / 'desk')
here = w.Packet(raw, odd / 'desk', SHA, plan, 'x')
here.make_folders()
(odd / 'desk/sheets').rmdir()
link(elsewhere, odd / 'desk/sheets')
untouched(lambda: here.place('sheets', 'x.png'))
untouched(lambda: here.folders['sheets'].create('x.png', b'x'))
unlink(odd / 'desk/sheets')
shutil.rmtree(odd / 'desk')
real_group = w.Packet.build_group
def swapped(self, row, say):
    """The folder is real at the start and a link by the time packet.json is due."""
    real_group(self, row, say)
    (odd / 'desk').rename(temp / 'odd_real')
    link(elsewhere, odd / 'desk')
w.Packet.build_group = swapped
untouched(lambda: w.build(raw, odd, SHA, 'x', only))
w.Packet.build_group = real_group
unlink(odd / 'desk')
link(full / 'desk', odd / 'desk')
refused(lambda: w.check(odd), 'link that leads out')
unlink(odd / 'desk')
# R7 item 1, Astra's R6 repro: the folder is real when its place is chosen and leads to the shared Desk once the encode is done.
# Then the same at every other moment: before a sheet, a crop, a stamp record, as a file is opened, and with the whole packet folder.
shared, real_ffmpeg, real_picture, real_create = temp / 'Downloads/voidsworn_test/desk', w.Packet.run_ffmpeg, tools.save_picture, w.Folder.create
shared.mkdir(parents=True)
def swap(run, kind, to=shared):
    """The packet's folder is moved away and a link, or another real folder, put in its place."""
    at = run / 'desk' / kind
    at.rename(temp / ('away_%s_%s' % (run.name, kind or 'desk')))
    link(to, at) if to else at.mkdir()
def diverted(name, gid, arrange, *words):
    run, done = job(temp / ('divert_' + name), [gid]), []
    def once(kind, to=shared):
        if not done:
            done.append(swap(run, kind, to))
    arrange(once)
    try:
        refused(lambda: w.build(raw, run, SHA, 'x', dict(plan, groups=[rows[gid]])), *(words or ('never in Downloads/voidsworn_test/desk',)))
    finally:
        w.Packet.run_ffmpeg, tools.save_picture, w.Folder.create = real_ffmpeg, real_picture, real_create
        vars(w).pop('open', None)
    assert done, name + ' never swapped the folder'
    assert not list(shared.rglob('*')), '%s: the packet wrote %s to the Desk' % (name, list(shared.rglob('*')))
    assert not (run / 'desk/packet.json').exists() and not list(run.glob('making_*')), name + ' ended as if nothing had happened'
def while_encoding(kind, to=shared):
    def arrange(once):
        def encode(self, *args):
            said = real_ffmpeg(self, *args)
            if args[-1].endswith('.mp4'):
                once(kind, to)
            return said
        w.Packet.run_ffmpeg = encode
    return arrange
def while_drawing(kind, prefix, to=shared):
    def arrange(once):
        def draw(image, path, *args, **more):
            real_picture(image, path, *args, **more)
            if path.name.startswith(prefix):
                once(kind, to)
        tools.save_picture = draw
    return arrange
def after_the_file(kind):   # its stamp record is next
    def arrange(once):
        def create(self, name, data):
            real_create(self, name, data)
            if self.path.name == kind:
                once(kind)
        w.Folder.create = create
    return arrange
def as_it_opens(kind):   # after the check before it
    def arrange(once):
        def opened(path, mode='r', *args, **more):
            if mode == 'xb' and pathlib.Path(path).parent.name == kind:
                once(kind)
            return open(path, mode, *args, **more)
        w.open = opened
    return arrange
def opens_and_is_back(kind, ending):   # R8 item 3, Astra's R7 repro: the link is there only while the file is opened
    def arrange(once):
        def opened(path, mode='r', *args, **more):
            path = pathlib.Path(path)
            if mode != 'xb' or path.parent.name != (kind or 'desk') or not path.name.endswith(ending):
                return open(path, mode, *args, **more)
            once(kind)
            new = open(path, mode, *args, **more)
            assert (shared / path.name).exists(), 'the file was not opened through the link'
            os.unlink(path.parent)
            (temp / ('away_%s_%s' % (path.parents[2 if kind else 1].name, kind or 'desk'))).rename(path.parent)
            return new
        w.open = opened
    return arrange
diverted('clip', 'sun_clip', while_encoding('clips'))
opened = []
def then_watch(once):   # with the folder already swapped, not even an empty file is opened in it
    while_encoding('clips')(once)
    w.open = lambda path, mode='r', *args, **more: (opened.append(pathlib.Path(path)), open(path, mode, *args, **more))[1]
diverted('clip_opened', 'sun_clip', then_watch)
assert opened and not [path for path in opened if path.parent.name == 'clips'], opened
diverted('clip_desk', 'sun_clip', while_encoding(''))
diverted('clip_other', 'sun_clip', while_encoding('clips', None), 'not the folder this run made')
diverted('crop', 'sun_stills', while_drawing('crops', 'sun_stills_sun_00000s'))
diverted('sheet', 'sun_stills', while_drawing('sheets', 'sun_stills.'))
diverted('crop_record', 'sun_stills', after_the_file('crops'))
diverted('sheet_record', 'sun_stills', after_the_file('sheets'))
for kind, gid in (('clips', 'sun_clip'), ('crops', 'sun_stills'), ('sheets', 'sun_stills')):
    diverted('open_' + kind, gid, as_it_opens(kind))
for kind, gid, ending in (('clips', 'sun_clip', '.mp4'), ('sheets', 'sun_stills', '.png'), ('crops', 'sun_stills', '.png'), ('sheets', 'sun_stills', '.provenance.json'), ('', 'sun_stills', 'packet.json')):
    diverted('back_%s%s' % (kind or 'desk', ending.replace('.', '_')), gid, opens_and_is_back(kind, ending), 'is not where it was put')
# and when the write itself goes wrong, nothing half written stays
half = w.Folder(shared.parent)
try:
    half.create('half.txt', 'text where bytes belong')
except TypeError:
    assert not (shared.parent / 'half.txt').exists(), 'a file with nothing in it was left behind'
else:
    raise AssertionError('text was written as bytes')
half.create('whole.txt', b'whole')
assert (shared.parent / 'whole.txt').read_bytes() == b'whole'
(shared.parent / 'whole.txt').unlink()
diverted('last', 'sun_stills', while_drawing('clips', 'sun_stills.'))   # nothing more is due there, but packet.json speaks for it
if os.name == 'nt':   # the folder an encoder writes in cannot be moved from under it, nor the packet folder while a file in it is open
    run = job(temp / 'pinned', ['sun_clip'])
    held = w.Packet(raw, run / 'desk', SHA, plan, 'x')
    held.make_folders()
    with held.making() as new:
        for move in (lambda: new.rename(temp / 'gone'), lambda: run.rename(temp / 'gone'), lambda: os.rmdir(new)):
            try:
                move()
            except OSError:
                continue
            raise AssertionError('the folder was moved under the encoder')
one('sun_clip')
# R4 item 3: a hard link put at a place the packet is about to write. The file it shares must keep its words.
real_place, outside = w.Packet.place, temp / 'outside.txt'
outside.write_text('keep me')
def planted(number, call, gid='sun_stills'):
    run = job(temp / ('planted_%d' % number), [gid])
    call(run)
    refused(lambda: w.build(raw, run, SHA, 'x', dict(plan, groups=[rows[gid]])), 'was already there')
    assert outside.read_text() == 'keep me' and os.stat(outside).st_nlink == 2, 'wrote through a hard link'
    assert not list(run.glob('making_*')), 'left its working folder behind'
def at_place(kind, suffix=''):
    def place(self, want, name):
        path = real_place(self, want, name)
        if want == kind:
            os.link(outside, str(path) + suffix)
        return path
    w.Packet.place = place
for number, (kind, suffix, gid) in enumerate((('crops', '', 'sun_stills'), ('crops', '.provenance.json', 'sun_stills'), ('sheets', '', 'sun_stills'), ('sheets', '.provenance.json', 'sun_stills'), ('clips', '', 'one_shot_kill'))):
    planted(number, lambda run: at_place(kind, suffix), gid)
    w.Packet.place = real_place
    next((temp / ('planted_%d' % number) / 'desk' / kind).glob('*' + suffix if suffix else '*.[pm][np][g4]')).unlink()
def at_the_end(run):
    def group(self, row, say):
        real_group(self, row, say)
        os.link(outside, run / 'desk/packet.json')
    w.Packet.build_group = group
planted(9, at_the_end)
w.Packet.build_group = real_group
# R4 item 3: one group's pictures, or all of them, in a linked folder
for at in (raw / 'sun_stills', raw):
    at.rename(temp / 'raw_real')
    link(temp / 'raw_real', at)
    out = job(temp / ('linked_' + at.name), ['sun_stills'])
    assert w.build(raw, out, SHA, 'x', only) == 1 and 'link that leads out' in packet_of(out)['groups']['sun_stills']['problems'][0], packet_of(out)
    unlink(at)
    (temp / 'raw_real').rename(at)
one('sun_stills')
# R3 item 4: 24 rows, 24 pictures, each the one look_bench draws for that ship at that camera
one('ships')
def all_one(receipt):
    for still in receipt['stills']:
        still['file'] = receipt['stills'][2]['file']
same = one('ships', *['the look_bench picture of %s at camera %d' % (c, cam) for c in rows['ships']['codes'] for cam in rows['ships']['cams'] if (c, cam) != ('V18_51', 170)], change=all_one, every=True)
assert [f['shots'] for f in same['files'] if f['kind'] == 'crop'] == [['V18_51_c170.png']], 'one picture stood in for others'
one('ships', 'the look_bench picture of V16_37 at camera 26', change=lambda r: r['stills'][3].update(file=r['stills'][0]['file']))   # another ship
one('ships', 'the look_bench picture of V18_51 at camera 26', change=lambda r: r['stills'][0].update(file=r['stills'][1]['file']))   # another camera
one('ships', 'the look_bench picture of V18_51 at camera 170', change=lambda r: r['stills'][2].update(file=r['stills'][1]['file']))
one('ships', 'two pictures of V18_51 at camera 26', change=lambda r: r['stills'].append(dict(r['stills'][0])))
place = order.index('V18_51')
near, far = (raw / 'ships/fleet/world' / (name % place) for name in ('%02d_V18_51__c26.png', '%02d_V18_51.png'))
# R4 item 4: the number is the hull's own place in hull_table.gd
for number in ('999', '%02d' % (place + 1), '0%02d' % place):
    name = number + '_V18_51__c26.png'
    copy = near.with_name(name)
    picture(copy, (480, 270), below=0)
    one('ships', name + ' is not the look_bench picture of V18_51 at camera 26', near.name, change=lambda r: r['stills'][0].update(file='fleet/world/' + name))
    copy.unlink()
    tools.sidecar(copy).unlink()
for path, size in ((near, (400, 240)), (near, (480, 300)), (far, (480, 270)), (far, (240, 144))):
    one('ships', '%s is %dx%d, not the' % (('fleet/world/' + path.name,) + size), change=lambda r: picture(path, size, below=0), files=[path])
(raw / 'ships/fleet').rename(temp / 'fleet_real')
link(temp / 'fleet_real', raw / 'ships/fleet')
one('ships', 'leads out of', 'no full-size picture of')
unlink(raw / 'ships/fleet')
(temp / 'fleet_real').rename(raw / 'ships/fleet')
one('ships')
# blocker 5: a flat tint is not a picture. Another commit's picture is not ours.
still = raw / 'sun_stills/sun_00600s.png'
for flat in ((15, 26, 63), (240, 120, 10), (40, 40, 40)):
    one('sun_stills', 'is blank', 'sun_00600s.png', change=lambda r: picture(still, plan['resolution'], flat=flat), files=[still])
one('sun_stills', 'was drawn from ' + OLD, change=lambda r: picture(still, plan['resolution'], commit=OLD), files=[still])
one('sun_stills')
print('PROBE_OK')
`;

function run(exe, args, options = {}) {
  return new Promise((done, fail) => {
    let text = '';
    const child = spawn(exe, args, { cwd: ROOT, windowsHide: true, timeout: 200000, stdio: ['ignore', 'pipe', 'pipe'], ...options });
    for (const pipe of [child.stdout, child.stderr]) pipe.on('data', data => { text += data; });
    child.on('error', fail);
    child.on('close', status => done({ status, text }));
  });
}
const python = args => run(py, args, { env: { ...process.env, PYTHONDONTWRITEBYTECODE: '1', PYTHONIOENCODING: 'utf-8' } });
const passes = (got, words) => {
  assert.equal(got.status, 0, got.text.slice(-3000));
  assert.match(got.text, words);
};
const probe = (dir, name, text, root = ROOT) => {
  put(path.join(dir, name), text);
  return python([path.join(dir, name), root, path.join(dir, 'work')]);
};
async function pythonChecks() {
  await inScratch(async dir => {
    fs.mkdirSync(path.join(dir, 'work'));
    const rows = [...SHARED.flatMap(row => ['\n', '\r\n', '\r'].map(eol => ({ ...row, name: row.name + ' ' + JSON.stringify(eol), posts: row.posts.map(post => ({ ...post, body: post.body.replace(/\n/g, eol) })) }))), ...RANDOM, ...LOOSE], table = rows.map(asPosted);
    fs.writeFileSync(path.join(dir, 'work', 'shared.json'), JSON.stringify(table));
    const got = await probe(dir, 'gate.py', GATE_PROBE);
    check('the gate takes one plain code pass of one commit, and every hold word stops it', () => passes(got, /PROBE_OK/));
    // Issue 4736: a tag means the same to every reader, and so does an old comment with none.
    check('the three readers agree on the shared table and on random threads of tags', () => {
      const said = JSON.parse(fs.readFileSync(path.join(dir, 'work', 'shared_said.json'), 'utf8')), apart = [], sorted = words => JSON.stringify(Object.entries(words).sort()), let_ = { through: 0, not: 0 };
      assert.equal(said.length, rows.length);
      for (const [i, { name, want = {}, gate, any, loose }] of rows.entries()) {
        const [comments, reviews] = table[i], posts = timeline(comments, reviews), stops = ([, word]) => word !== 'CODE PASS', [heard, stopped, allowed] = said[i];
        const js = Object.fromEntries([...verdictsAt(posts, HEAD, ['7', '1']), ...[...looseAt(posts, [HEAD], ['7', '1'])].filter(stops)].map(([who, word]) => [who, word === 'CODE PASS' ? 'pass' : 'hold']));
        const mapped = word => Object.fromEntries(Object.entries(want).map(([who, is]) => [who, is === 'gone' ? word : is])), ready = (words, blocked) => words.includes('pass') && words.every(word => word === 'pass') && !blocked;
        const blocked = round4ChairGate(comments, reviews, HEAD).blocked, helper = ready(Object.values(js), blocked), lets = any ? false : loose ? helper : ready(Object.values(want), gate), closed = gate ?? blocked;
        // The gates and the last answers of the helper that merges, the hourly sweep and this job.
        const got = [blocked, stopped, helper, headReviewed(HEAD, reviews, comments), allowed], right = [closed, closed, lets, lets, lets];
        // What a loose first line holds by its words is an older rule, and not the same word everywhere. That it lets nothing through is.
        if (!any && !loose) { got.push(sorted(js), sorted(heard)); right.push(sorted(mapped('hold')), sorted(want)); }
        if (JSON.stringify(got) !== JSON.stringify(right)) apart.push({ name, got, right, js: sorted(js), heard: sorted(heard), posts: posts.map(({ body }) => body.slice(0, 300)) });
        if (loose) let_[lets ? 'through' : 'not']++;
      }
      assert.deepEqual(apart.slice(0, 4), [], apart.length + ' apart');
      assert.ok(SHARED.length > 150 && RANDOM.length > 1000 && RANDOM.filter(({ gate }) => gate).length > 200 && RANDOM.filter(({ want }) => Object.values(want).join() === 'pass').length > 50 && let_.through > 40 && let_.not > 300, 'too few rows ' + JSON.stringify(let_));
    });
    // Issue 4609: the helper that merges reads the same comments by the same rules. It credits no pass that this gate hears a hold or a
    // withdrawal in, and hears no hold under a plain pass that stands here.
    check('review_verdict.js hears the same holds and withdrawals under a pass', () => {
      const heard = JSON.parse(fs.readFileSync(path.join(dir, 'work', 'heard.json'), 'utf8')), count = { pass: 0, held: 0, both: 0, sample: 0 }, apart = [];
      for (const [body, own, said] of heard) {
        const says = verdictsAt([{ user: { login: 'rcbailey12' }, body }], undefined, own), holds = [...says.values()].some(verdict => verdict !== 'CODE PASS');
        const passes = says.size > 0 && !holds, held = ['hold', 'withdrawn'].includes(said?.[2]), plain = /^Neon blind review R3: CODE PASS at [a-f0-9]{40}(?:\n|$)/.test(body);
        // Under the documented header, in code or not, with one commit in the whole comment the two agree on every pass. Python also knows
        // some older headers, lets later lines name other commits, and reads a pass that is about the pictures alone as such.
        const header = /^\W*Neon blind review R\d+:\W*CODE PASS\W+at\W+[a-f0-9]{40}\W*?(?:[\r\n]|$)/.test(body) && new Set(body.match(/\b(?=[a-f]*\d)[a-f0-9]{7,40}\b/g)).size === 1;
        const same = header && said?.[1] !== 'visual' && !/<!-- vs-verdict|\nScope:/.test(body), code = said?.[2] === 'pass';
        if ((passes && held) || (plain && holds && said?.[2] === 'pass') || (same && passes !== code)) apart.push([body, said, [...says]]);
        if (plain) { count.pass += passes; count.held += holds && held; }
        if (same) { count.both += code; count.sample += !code && !plain; }
      }
      assert.deepEqual(apart, []);
      assert.ok(count.pass > 200 && count.held > 200 && count.both > 200 && count.sample > 20, 'too few comments were compared: ' + JSON.stringify(count));
    });
    // R6 on PR 4629: whatever the Chair adds to a ruling, on its line, below it or cut in two, is heard by both readers or by none.
    check('review_verdict.js hears the same stops beside a Chair ruling', () => {
      const rows = JSON.parse(fs.readFileSync(path.join(dir, 'work', 'chair.json'), 'utf8')), apart = [];
      for (const [body, stop] of rows) for (const eol of ['\n', '\r\n', '\r']) {
        const says = [...verdictsAt([{ user: { login: 'rcbailey12' }, body: body.replace(/\n/g, eol) }], undefined, ['7', '1']).values()];
        if (stop ? !says.length || /UNCLEAR|PASS/.test(says) : says.length) apart.push([body, eol, stop, says]);
      }
      assert.deepEqual(apart, []);
      assert.ok(rows.filter(([, stop]) => stop).length > 1000 && rows.filter(([, stop]) => !stop).length > 500, 'too few rulings were compared: ' + rows.length);
    });
    check('both readers open a clause at the same marks and pass over the same ones', () => {
      assert.deepEqual(JSON.parse(fs.readFileSync(path.join(dir, 'work', 'clause.json'), 'utf8')), [CLAUSE_PARTS.OPENER, CLAUSE_PARTS.NEAR]);
    });
    check('review_verdict.js lets the same passes stand after edits, reviews and holds in one second', () => {
      const timed = JSON.parse(fs.readFileSync(path.join(dir, 'work', 'timed.json'), 'utf8')), names = { neon: 'Neon', codex: 'Astra' };
      for (const [comments, reviews, want] of timed) {
        const says = verdictsAt(timeline(comments, reviews), 'a1'.repeat(20), ['7', '1']);
        assert.deepEqual([...says].filter(([, verdict]) => verdict === 'CODE PASS').map(([signer]) => names[signer]).sort(), want, JSON.stringify([comments, reviews]));
      }
      assert.equal(timed.length, 3000);
    });
  });
  const own = await python([at(PY), 'selftest']);
  check('the sheet builder passes its own selftest', () => passes(own, /SELFTEST_OK/));
}
const packetChecks = () => inScratch(async dir => {
  fs.mkdirSync(path.join(dir, 'work'));
  // The real scripts beside a plan with small pictures and clips of a second or so. A full one is about 2,000 frames.
  const root = path.join(dir, 'checkout');
  for (const file of [PY, 'tools/picture_provenance.py', 'tools/picture_font.json', 'godot/render/hull_table.gd']) put(path.join(root, file), read(file));
  const short = JSON.parse(read('godot/bench/where_ryan_plays.json'));
  short.resolution = [480, 270];
  for (const g of short.groups) Object.assign(g, g.id === 'sun_clip' && { frames: 40 }, g.size && { size: [480, 400] }, 'hold_s' in g && { hold_s: 1 }, 'tail_s' in g && { tail_s: 0 });
  put(path.join(root, 'godot/bench/where_ryan_plays.json'), JSON.stringify(short));
  const got = await probe(dir, 'packet.py', PACKET_PROBE, root);
  check('a packet is complete only when every planned still, clip, log and step is', () => passes(got, /PROBE_OK/));
  if (got.status !== 0) return;
  // the finished packet once more from the command line, with one extra sheet beside its own
  const full = path.join(dir, 'work', 'full');
  const sheet = height => python(['-c', 'import sys; from PIL import Image; Image.new("RGB", (1280, int(sys.argv[2])), (40, 60, 80)).save(sys.argv[1])',
    path.join(full, 'desk', 'sheets', 'x.png'), String(height)]);
  await sheet(720);
  const good = await python([path.join(root, PY), 'check', '--out', full]);
  await sheet(721);
  const bad = await python([path.join(root, PY), 'check', '--out', full]);
  check('a 720 px sheet passes and a 721 px sheet exits 3', () => {
    passes(good, /PACKET_CHECKED \d+ files, complete=True/);
    assert.equal(bad.status, 3, bad.text);
    assert.match(bad.text, /SHEET_TOO_TALL: x\.png is 721 px tall/);
  });
});

// ------------------------------------------------------------------ the capture script's own selftest, in Godot
// The blank check and the core cue, run by the engine that uses them. Headless, in a profile shaped like the watchdog's.
async function godotCheck() {
  const godot = [process.env.GODOT, path.join(process.env.USERPROFILE || '', 'Downloads/voidsworn_test/godot/Godot_v4.7.2-stable_win64_console.exe')]
    .find(file => file && fs.existsSync(file));
  if (!godot || !fs.existsSync(at('godot/.godot/global_script_class_cache.cfg'))) {
    console.log('NOTE: the capture script\'s own selftest was not run here. It needs Godot and an imported project.');
    return;
  }
  const start = (dir, ...args) => {
    const profile = path.join(dir, 'godot-profile-selftest');
    fs.mkdirSync(profile);
    put(path.join(dir, '.voidsworn-run-owner'), 'where_ryan_plays_tests');
    return run(godot, ['--headless', '--path', at('godot'), '--log-file', path.join(dir, 'godot.log'), '--script', 'res://bench/where_ryan_plays.gd', '--', ...args],
      { env: { ...process.env, APPDATA: profile, LOCALAPPDATA: profile, XDG_DATA_HOME: profile } });
  };
  const own = inScratch(dir => start(dir, '--selftest'));
  // R4 item 3: a group folder that leads somewhere else is refused before a single file is made
  const link = (target, file) => { fs.mkdirSync(target, { recursive: true }); fs.mkdirSync(path.dirname(file), { recursive: true }); fs.symlinkSync(target, file, 'junction'); };
  const PLANTS = [['a linked group folder', /is a link/, (dir, raw) => link(path.join(dir, 'away'), path.join(raw, 'flagships'))],
    ['a linked raw folder', /is a link/, (dir, raw) => link(path.join(dir, 'away'), raw)],
    ['a folder that leads to the Desk', /leads to the shared Desk/, (dir, raw) => link(path.join(dir, 'voidsworn_test', 'desk'), path.dirname(raw))],
    ['a group folder with something in it', /is already there/, (dir, raw) => put(path.join(raw, 'flagships', 'receipt.json'), 'old')],
    ['a group folder that is there and empty', /is already there/, (dir, raw) => fs.mkdirSync(path.join(raw, 'flagships'), { recursive: true })]];
  const files = dir => fs.readdirSync(dir, { recursive: true }).map(String).filter(name => !/godot-profile|^godot|^\.voidsworn|logs/.test(name)).sort();
  const planted = PLANTS.map(([, , plant]) => inScratch(async dir => {
    const raw = path.join(dir, 'job', 'raw');
    plant(dir, raw);
    const before = files(dir);
    const got = await start(dir, '--group', 'flagships', '--out', raw, '--commit', SHA, '--rehearse');
    return { ...got, before, after: files(dir) };
  }));
  const selftest = await own;
  check('in Godot, a flat tint is blank, a planned core is not a core yet, and no file is written twice', () => passes(selftest, /WHERE_RYAN_PLAYS_SELFTEST_OK/));
  for (const [i, [what, words]] of PLANTS.entries()) {
    const got = await planted[i];
    check('the capture script refuses ' + what + ' and writes nothing', () => {
      assert.equal(got.status, 2, got.text.slice(-1500));
      assert.match(got.text, words);
      assert.deepEqual(got.after, got.before);
    });
  }
}

// ------------------------------------------------------------------ the job file, run for real with a stand-in harness
// The head, job_wrap and the group draws are stand-ins that write down what they were asked. The gate script, the preflight
// that reads gpu_go.txt and the job itself are the real files.
const crlf = lines => lines.join('\r\n') + '\r\n';
const FAKE_HEAD = crlf(['@echo off', '>> "%FAKE_TRACE%" echo %*', 'goto %1', ':init', 'set "OJ_HERE=%~dp0"', 'if defined FAKE_HERE set "OJ_HERE=%FAKE_HERE%"', 'set "OJ_PS=%~dp0none.ps1"',
  'set "OJ_OUT=%FAKE_OUT%"', 'set "OJ_ST=%FAKE_OUT%\\status.txt"', 'set "OJ_SIDE=%FAKE_OUT%\\side"', 'set "JW=%~dp0..\\job_wrap.bat"',
  'set "JW_PIL=%FAKE_PYTHON%"', 'set "JW_GODOT=no godot"', 'set "JW_FFMPEG=no ffmpeg"',
  'if not exist "%OJ_OUT%" mkdir "%OJ_OUT%"', '>> "%OJ_ST%" echo job start', 'exit /b 0',   // the real one writes here before any gate
  ':checkout', 'set "OJ_REPO=%FAKE_REPO%"', 'exit /b 0', ':ships', 'exit /b 0', ':tail', 'if defined FAKE_FAILED exit /b 1', 'exit /b 0']);
const FAKE_WRAP = crlf(['@echo off', 'if "%~1"=="fail" goto fail', '>> "%FAKE_TRACE%" echo run %JW_STEP% continue=%JW_CONTINUE% gpu=%PC_GPU_MODE% real=%PC_REAL_PROFILE%',
  'set "NOW=%JW_STEP%"', 'set "RAW_ARGS=%*"', 'set "JW_STEP="', 'set "JW_CONTINUE="', 'set "JW_EXPECT="',
  'if "%NOW%"=="gate" if not "%FAKE_GATE%"=="pass" goto real', 'if "%NOW%"=="%FAKE_UNCLEAR%" del "%USERPROFILE%\\Downloads\\voidsworn_test\\gpu_go.txt"',
  'if "%NOW%"=="%FAKE_BAD%" goto bad', 'if "%NOW%"=="ships" echo LOOK_BENCH_DONE',
  'if "%NOW%"=="ships" if defined FAKE_PLANT for %%P in (%FAKE_PLANT%) do mklink /J "%FAKE_OUT%\\raw\\%%P" "%FAKE_PLANT_AT%\\%%P" > nul', 'if not "%NOW%"=="ships" echo WHERE_RYAN_PLAYS_DONE %NOW%',
  'if "%NOW%"=="%FAKE_ERROR%" echo SCRIPT ERROR: made up', 'exit /b 0', ':bad', 'set "FAKE_FAILED=1"', 'exit /b 4',
  ':real', '%RAW_ARGS:~8%', 'if errorlevel 1 goto bad', 'exit /b 0', ':fail', '>> "%FAKE_TRACE%" echo fail %~2', 'set "FAKE_FAILED=1"', 'set "JW_CONTINUE="', 'exit /b 1']);

// A throwaway profile for every run here, so nothing a job starts could reach the real one.
function isolated(dir, extra) {
  const profile = path.join(dir, 'godot-profile-test');
  return { APPDATA: profile, LOCALAPPDATA: profile, XDG_DATA_HOME: profile, ...extra };
}
function realProfileAsked(dir) {
  const profile = path.join(dir, 'godot-profile-test');
  return {
    APPDATA: profile,
    PC_REAL_PROFILE: '1',
  };
}

const sha256 = file => require('node:crypto').createHash('sha256').update(fs.readFileSync(file)).digest('hex');
// Astra's R3 repro: the folder is moved away and linked back, and the gate in it swapped for one that always says yes.
const relinked = (...where) => ({ vt, pc }) => {
  put(path.join(pc, 'jobs', 'where_ryan_plays_sheets.py'), 'print("GATE_PASSED {}")\n');
  const folder = path.join(vt, ...where);
  fs.renameSync(folder, folder + '_moved');
  fs.symlinkSync(folder + '_moved', folder, 'junction');
};
function runJob(args, { go = 'GPU cleared', env = {}, installed = () => {} } = {}) {
  return inScratch(async dir => {
    const vt = path.join(dir, 'home', 'Downloads', 'voidsworn_test');
    const pc = path.join(vt, 'tools_live', VERSION, 'pc');
    const out = path.join(vt, 'where_ryan_plays', 'out_1');   // where the real head puts it
    put(path.join(vt, 'tools_live', 'current.txt'), VERSION + '\r\n');
    put(path.join(vt, 'desk', 'keep.txt'), 'untouched');
    if (go) put(path.join(vt, 'gpu_go.txt'), go);
    put(path.join(pc, 'capture_preflight.ps1'), read('tools/pc/capture_preflight.ps1'));
    put(path.join(pc, 'runner_common.ps1'), 'exit 0\r\n');
    put(path.join(pc, 'job_wrap.bat'), FAKE_WRAP);
    put(path.join(pc, 'jobs', 'opus_job_head.bat'), FAKE_HEAD);
    put(path.join(pc, 'jobs', 'none.ps1'), 'exit 0\r\n');
    put(path.join(pc, 'jobs', 'look_bench_import.bat'), crlf(['@echo off', '>> "%FAKE_TRACE%" echo import', 'exit /b 0']));
    put(path.join(pc, 'jobs', 'where_ryan_plays_sheets.py'), read(PY));
    const hashes = ['job_wrap.bat', 'runner_common.ps1', 'jobs/opus_job_head.bat'].map(name => sha256(path.join(pc, name)) + '  ' + name + '\n').join('');
    put(path.join(vt, 'tools_live', VERSION, 'hashes.txt'), hashes);
    installed({ vt, pc, dir, hashes: path.join(vt, 'tools_live', VERSION, 'hashes.txt') });
    // another head and gate that say yes to everything, for the overrides to point at
    put(path.join(dir, 'other', 'opus_job_head.bat'), FAKE_HEAD);
    put(path.join(dir, 'other', 'where_ryan_plays_sheets.py'), 'print("GATE_PASSED")\n');
    put(path.join(dir, 'godot.exe'), 'not a program');
    const all = () => fs.readdirSync(dir, { recursive: true }).map(String).filter(name => !/^home[\\/]AppData\b/.test(name)).sort();   // PowerShell keeps its own start cache there
    const before = all();
    const clean = Object.fromEntries(Object.entries(process.env).filter(([k]) => !/^(PC|OPUS|OJ|JW|LB|CODEX|TMO|FAKE)_|^(APPDATA|LOCALAPPDATA|XDG_DATA_HOME)$/i.test(k)));
    const got = await run('cmd.exe', ['/d', '/c', at(BAT).replace(/\//g, '\\'), ...args], { cwd: dir,
      env: { ...clean, ...isolated(dir), USERPROFILE: path.join(dir, 'home'), GODOT_EXE: path.join(dir, 'godot.exe'), PYTHONDONTWRITEBYTECODE: '1',
        FAKE_TRACE: path.join(dir, 'trace.txt'), FAKE_OUT: out, FAKE_REPO: ROOT, FAKE_PYTHON: py,
        PC_GPU_QUEUE_MODE: 'staged', PC_PREPARED_TOOLS_VERSION: VERSION, ...(typeof env === 'function' ? env(dir) : env) } });
    const lines = file => fs.existsSync(file) ? fs.readFileSync(file, 'utf8').trim().split(/\r?\n/).map(l => l.trim()) : [];
    assert.deepEqual(fs.readdirSync(path.join(vt, 'desk')), ['keep.txt'], 'the job wrote to the Desk');
    return { ...got, wrote: all().filter(name => !before.includes(name)), trace: lines(path.join(dir, 'trace.txt')), steps: lines(path.join(out, 'steps.txt')), log: lines(path.join(out, 'status.txt')).join('\n') };
  });
}
const drawn = trace => trace.filter(l => l.startsWith('run ')).map(l => l.split(' continue=')[0].slice(4)).filter(s => GROUPS.includes(s));
const stepsOf = trace => trace.map(l => l.split(' continue=')[0]);
const INIT = 'init "where_ryan_plays" "4387" "godot pil ffmpeg"';
const INSTALLED = /installed tools only/;
const REFUSALS = [['a short commit', ['abc1234'], {}, /40-character/], ['no commit', [], {}, /40-character/],
  ['a commit in capitals', ['A'.repeat(40)], {}, /40-character/], ['the real game profile', [SHA], realProfileAsked, /PC_REAL_PROFILE is set/],
  ['a start outside the queue', [SHA], { PC_GPU_QUEUE_MODE: '' }, /from the PC queue/], ['a solo queue', [SHA], { PC_GPU_QUEUE_MODE: 'solo' }, /staged/],
  ['a shared queue', [SHA], { PC_GPU_QUEUE_MODE: 'shared' }, /staged/], ['a Codex slot', [SHA], { CODEX_SLOT_ATTEMPT: 'x' }, /Codex slot/],
  ['another job head, even as a pre-merge smoke', [SHA], dir => ({ OPUS_JOB_HEAD: path.join(dir, 'other', 'opus_job_head.bat'), OPUS_JOB_HEAD_PREMERGE: '1' }), INSTALLED],
  ['the pre-merge switch alone', [SHA], { OPUS_JOB_HEAD_PREMERGE: '1' }, INSTALLED],
  ['the job head\'s test root', [SHA], dir => ({ PC_TEST_HELPER: '1', PC_TEST_HELPER_VT: dir }), INSTALLED],
  ['no prepared tools version', [SHA], { PC_PREPARED_TOOLS_VERSION: '' }, /tools_live version/],
  ['a tools version that climbs out', [SHA], { PC_PREPARED_TOOLS_VERSION: '..\\..\\..\\other' }, /tools_live version/]];
const CHANGED = /installed tools or this job's own folder are missing, linked or changed\. Nothing was written/;
const TAMPERED = [...[['jobs', 'tools_live', VERSION, 'pc', 'jobs'], ['pc', 'tools_live', VERSION, 'pc'], ['version', 'tools_live', VERSION], ['tools_live', 'tools_live']]
  .map(([what, ...where]) => ['a linked ' + what + ' folder', relinked(...where), /is a link/]),
['a linked voidsworn_test folder', relinked(), /is a link/],
['a changed job head', ({ pc }) => fs.appendFileSync(path.join(pc, 'jobs', 'opus_job_head.bat'), 'rem\r\n'), /opus_job_head\.bat differs from hashes\.txt/],
['a gate file that hashes.txt lists otherwise', ({ hashes }) => fs.appendFileSync(hashes, '1'.repeat(64) + '  jobs/where_ryan_plays_sheets.py\n'), /sheets\.py differs from hashes\.txt/],
['a hashes.txt without the job head', ({ hashes }) => fs.writeFileSync(hashes, ''), /does not list the job head/],
['a missing import helper', ({ pc }) => fs.rmSync(path.join(pc, 'jobs', 'look_bench_import.bat')), CHANGED]];
// R6 item 1, Astra's R5 repro: the job's own folder leads to the shared Desk, so the head's first line of status.txt lands there.
const folderLink = (target, file) => { fs.mkdirSync(target, { recursive: true }); fs.mkdirSync(path.dirname(file), { recursive: true }); fs.symlinkSync(target, file, 'junction'); };
const OWN = 'where_ryan_plays';
const toDesk = ({ vt }) => folderLink(path.join(vt, 'desk'), path.join(vt, OWN));
const MISPLACED = [['its own folder linked to the Desk', toDesk, /where_ryan_plays is a link/], ['its own folder linked to the Desk while the GPU is not cleared', toDesk, /where_ryan_plays is a link/, ''],
  ['its own folder linked to another place', ({ vt, dir }) => folderLink(path.join(dir, 'away'), path.join(vt, OWN)), /where_ryan_plays is a link/],
  ['its own folder linked to nowhere', ({ vt, dir }) => { folderLink(path.join(dir, 'gone'), path.join(vt, OWN)); fs.rmdirSync(path.join(dir, 'gone')); }, /where_ryan_plays is a link/],
  ['an output folder that is there and linked to the Desk', ({ vt }) => folderLink(path.join(vt, 'desk'), path.join(vt, OWN, 'out_1')), /out_1 is a link/],
  ['a Desk linked to its own folder', ({ vt }) => { fs.renameSync(path.join(vt, 'desk'), path.join(vt, OWN)); folderLink(path.join(vt, OWN), path.join(vt, 'desk')); }, /desk is a link/],
  ['a file in the place of its own folder', ({ vt }) => put(path.join(vt, OWN), 'x'), /where_ryan_plays is a file/],
  ['a linked Downloads folder', ({ dir }) => { fs.renameSync(path.join(dir, 'home', 'Downloads'), path.join(dir, 'home', 'real')); folderLink(path.join(dir, 'home', 'real'), path.join(dir, 'home', 'Downloads')); }, /Downloads is a link/]];
const stopsBeforeTheGate = words => got => {
  assert.notEqual(got.status, 0);
  assert.deepEqual(stepsOf(got.trace), [INIT, 'fail ' + words, 'tail']);
};
// [name, arguments, options, what must be true]
const RUNS = [
  ...REFUSALS.map(([what, args, env, words]) => ['the job refuses ' + what + ' before anything starts', args, { env }, got => {
    assert.equal(got.status, 2, JSON.stringify(got));
    assert.match(got.text, words);
    assert.deepEqual(got.trace, [], 'something ran first');
  }]),
  ['the job stops when the head is not the installed copy', [SHA], { env: dir => ({ FAKE_GATE: 'pass', FAKE_HERE: path.join(dir, 'other') + '\\' }) },
    stopsBeforeTheGate('the job head is not the installed copy')],
  ...MISPLACED.map(([what, installed, words, go = 'GPU cleared']) => ['the job refuses ' + what + ' and writes nothing', [SHA], { go, env: { FAKE_GATE: 'pass' }, installed }, got => {
    assert.equal(got.status, 2, JSON.stringify(got));
    assert.match(got.text, words);
    assert.match(got.text, CHANGED);
    assert.deepEqual(got.trace, [], 'something ran first');
    assert.deepEqual(got.wrote, []);
  }]),
  ['the job stops when the head puts its output anywhere but this job\'s folder', [SHA], { env: dir => ({ FAKE_GATE: 'pass', FAKE_OUT: path.join(dir, 'job out') }) },
    stopsBeforeTheGate('the installed gate files or this run\'s own folder are missing, linked or changed')],
  ...TAMPERED.map(([what, installed, words]) => ['the job refuses ' + what + ' before it calls the head', [SHA], { env: { FAKE_GATE: 'pass' }, installed }, got => {
    assert.equal(got.status, 2, JSON.stringify(got));
    assert.match(got.text, words);
    assert.match(got.text, CHANGED);
    assert.deepEqual(got.trace, [], 'something ran first');
  }]),
  ['the job does not draw into a picture folder that was already there, even a link to nowhere', [SHA],
    { env: dir => ({ FAKE_GATE: 'pass', FAKE_PLANT: 'sun_clip stopped_wake', FAKE_PLANT_AT: path.join(dir, 'nowhere') }) }, got => {
      assert.notEqual(got.status, 0);
      assert.deepEqual(drawn(got.trace), GROUPS.filter(g => !['sun_clip', 'stopped_wake'].includes(g)));
      assert.deepEqual(got.steps, GROUPS.map(g => ['sun_clip', 'stopped_wake'].includes(g) ? g + ' not-drawn-folder-was-there' : g + ' 0'));
    }],
  ['the job stops at the gate when gpu_go.txt is missing, before any checkout or draw', [SHA], { go: '' }, got => {
    assert.notEqual(got.status, 0);
    assert.match(got.text, /REFUSED: no gpu_go\.txt/);
    assert.deepEqual(stepsOf(got.trace), [INIT, 'run gate', 'tail']);
  }],
  ['a clean run beside an older one does every group once, in order, on one pinned checkout, and records each exit code', [SHA],
    { env: { FAKE_GATE: 'pass' }, installed: ({ vt }) => put(path.join(vt, OWN, 'out_0', 'desk', 'packet.json'), '{}') }, got => {
    assert.equal(got.status, 0, JSON.stringify(got));
    assert.deepEqual(stepsOf(got.trace), [INIT, 'run gate', 'checkout new ' + SHA, 'ships', 'import', ...GROUPS.map(g => 'run ' + g),
      'run packet', 'run packet check', 'tail']);
    for (const line of got.trace.filter(l => l.startsWith('run '))) {
      assert.match(line, /^run (gate|packet)/.test(line) ? /gpu=none real=$/ : /continue=1 gpu= real=$/, line);
    }
    assert.deepEqual(got.steps, GROUPS.map(g => g + ' 0'));
    assert.equal((got.log.match(/^installed [0-9a-f]{64} /gm) || []).length, 3, got.log);
  }],
  ['a group that fails is marked and the next ones are still drawn, until gpu_go.txt is taken away. What was drawn is packed', [SHA],
    { env: { FAKE_GATE: 'pass', FAKE_BAD: 'sun_clip', FAKE_ERROR: 'flagships', FAKE_UNCLEAR: 'craft_trails' } }, got => {
      const cut = ['stopped_wake', 'one_shot_kill', 'battle_end_kill'];
      assert.notEqual(got.status, 0);
      assert.deepEqual(drawn(got.trace), ['ships', 'sun_stills', 'sun_clip', 'flagships', 'craft_trails']);
      assert.deepEqual(got.trace.filter(l => l.startsWith('fail ')), ['fail sun_clip did not finish, see sun_clip.txt',
        'fail flagships logged a script or shader error, see script_errors.txt', ...cut.map(g => 'fail ' + g + ' not drawn, the GPU is no longer cleared')]);
      assert.deepEqual(got.steps, ['ships 0', 'sun_stills 0', 'sun_clip 4', 'flagships 0', 'craft_trails 0', ...cut.map(g => g + ' not-drawn-gpu-not-cleared')]);
      assert(stepsOf(got.trace).includes('run packet'));
    }],
];

async function jobChecks() {
  const results = [];
  let next = 0;
  // Each run has its own home folder and output folder, so four can go at once.
  await Promise.all(Array.from({ length: 4 }, async () => {
    while (next < RUNS.length) {
      const i = next++;
      results[i] = await runJob(RUNS[i][1], RUNS[i][2]).catch(error => ({ error }));
    }
  }));
  RUNS.forEach(([name, , , test], i) => check(name, () => {
    if (results[i].error) throw results[i].error;
    test(results[i]);
  }));
}

(async () => {
  if (!py) {
    failures++;
    console.log('FAIL: Python with Pillow is required for the gate, sheet and job checks');
  } else {
    if (process.platform !== 'win32') console.log('NOTE: the job file itself was not run here. Those runs need Windows cmd.exe and PowerShell.');
    await Promise.all([pythonChecks(), packetChecks(), godotCheck(), process.platform === 'win32' ? jobChecks() : null]);
  }
  console.log(failures ? failures + ' check(s) failed' : 'All where_ryan_plays checks passed');
  process.exitCode = failures ? 1 : 0;
})();
