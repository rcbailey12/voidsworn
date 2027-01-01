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
const { verdictsAt, looseAt, timeline, round4ChairGate, postVerdict, opening } = require('../../../tools/pc/review_verdict.js');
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
// Bundle A3b (issue 5353): one shared machine-tag table for all three readers: review_verdict.js, waiting_work.js,
// and tools/pc/jobs/where_ryan_plays_sheets.py. Only explicit owner (rcbailey12) machine tags outside code fences
// and open HTML comments produce verdicts or holds. Untagged prose and bot comments never emit false holds.
const HEAD = 'a1'.repeat(20), PAST = 'b2'.repeat(20), OLDER = 'c3'.repeat(20);
const verdictTag = (who, word, at = HEAD, round = 2) => `<!-- vs-verdict reviewer=${who} round=${round} verdict=${word} at=${at} -->`;
const holdTag = (who, at = HEAD, round) => `<!-- vs-hold reviewer=${who}${round ? ' round=' + round : ''}${at ? ' at=' + at : ''} -->`;
const chairTag = (action, round, at = HEAD) => `<!-- vs-chair action=${action}${round ? ' round=' + round : ''}${at ? ' at=' + at : ''} -->`;
const tagged = (who, word = 'CODE_PASS', at = HEAD, round = 2, notes = '') => [
  `${who} blind review R${round}: ${word.replace('_', ' ')} at ${at}`,
  ...notes ? [notes] : [],
  verdictTag(who.toLowerCase(), word, at, round),
].join('\n\n');
const cleared = (round, at = HEAD, notes = '') => ['Chair Gate: cleared', notes, chairTag('clear', round, at)].filter(Boolean).join('\n\n');
const LOUD = 'It returns `[]` (never passing `{}`).\n\nStop. DO NOT MERGE unless R._end_hold is off.\n\nWithdrawn.\n\nVerdict: FIX FIRST';
const ARTOO_NOTE = '**Artoo review:** Small live sweep note (not a new merge gate). Please check rerun status at ' + HEAD + '.';

// Round-trip helper: capture exact bodies emitted by review_verdict.js postVerdict() so BOTH JS and Python parsers test them.
function emittedByHelper(reviewer, verdict, notes = 'Reviewed diff.', round = 1) {
  let body = '';
  const run = (args, input) => {
    const route = args.find(a => typeof a === 'string' && a.startsWith('repos/')) || '';
    if (args.includes('-X') && route.endsWith('/comments')) { body = JSON.parse(input).body; return '{}'; }
    if (route.endsWith('/pulls/7')) return JSON.stringify({ state: 'open', draft: false, base: { ref: 'main' }, head: { sha: HEAD, ref: 'opus/issue-1', repo: { full_name: 'rcbailey12/voidsworn' } } });
    return '{}';
  };
  postVerdict({ pr: '7', sha: HEAD, reviewer, verdict, signoff: 'no-ryan-signoff', notes, round }, run);
  return body;
}

const SHARED = (() => {
  const row = (name, want, posts, { held = false, blocked = held, lookOnly = false } = {}) => ({
    name,
    want,
    held,
    blocked,
    lookOnly,
    posts: posts.map((post, i) => ({ body: post, minute: 10 * (i + 1), ...(typeof post === 'string' ? {} : post) })),
  });
  return [
    // Valid owner CODE_PASS tags across all model families and aliases, even beside loud prose noise.
    row('Neon tagged CODE_PASS with loud noise', { neon: 'pass' }, [tagged('Neon', 'CODE_PASS', HEAD, 2, LOUD)]),
    row('Gemini alias maps to neon family', { neon: 'pass' }, [tagged('Gemini', 'CODE_PASS', HEAD, 2)]),
    row('Astra tagged CODE_PASS', { codex: 'pass' }, [tagged('Astra', 'CODE_PASS', HEAD, 2)]),
    row('Codex alias maps to codex family', { codex: 'pass' }, [tagged('Codex', 'CODE_PASS', HEAD, 2)]),
    row('Opus tagged CODE_PASS', { claude: 'pass' }, [tagged('Opus', 'CODE_PASS', HEAD, 2)]),
    row('Claude/Fable/Sonnet aliases map to claude family', { claude: 'pass' }, [tagged('Fable', 'CODE_PASS', HEAD, 2)]),
    row('DeepSeek tagged CODE_PASS', { deepseek: 'pass' }, [tagged('DeepSeek', 'CODE_PASS', HEAD, 2)]),
    row('Dual family tagged CODE_PASS', { neon: 'pass', codex: 'pass' }, [tagged('Neon'), tagged('Astra')]),
    row('Lone machine tag without prose header passes', { neon: 'pass' }, [verdictTag('neon', 'CODE_PASS', HEAD, 2)]),
    row('BOM and leading blank lines before tagged pass', { neon: 'pass' }, ['\ufeff\n\n' + tagged('Neon')]),
    row('Tagged CODE_PASS on past commit does not pass HEAD', {}, [tagged('Neon', 'CODE_PASS', PAST, 1)]),
    row('Visual PASS tag neither passes nor holds code', {}, [tagged('Neon', 'PASS', HEAD, 2)], { lookOnly: true }),
    row('Visual PASS beside code pass leaves code pass intact', { codex: 'pass' }, [tagged('Astra'), tagged('Neon', 'PASS')]),

    // Machine-tag holds: FIX_FIRST, HOLD, BLOCKING, WITHDRAWN.
    row('FIX_FIRST tag at HEAD holds', { neon: 'hold' }, [tagged('Neon', 'FIX_FIRST', HEAD, 2)]),
    row('HOLD tag at HEAD holds', { codex: 'hold' }, [tagged('Astra', 'HOLD', HEAD, 2)]),
    row('BLOCKING tag at HEAD holds', { claude: 'hold' }, [tagged('Opus', 'BLOCKING', HEAD, 2)]),
    row('WITHDRAWN tag at HEAD holds', { neon: 'hold' }, [tagged('Neon', 'CODE_PASS', HEAD, 2), tagged('Neon', 'WITHDRAWN', HEAD, 2)]),
    row('FIX_FIRST tag at PAST does not hold HEAD', { neon: 'pass' }, [tagged('Astra', 'FIX_FIRST', PAST, 1), tagged('Neon')]),
    row('Fresh CODE_PASS at HEAD lifts earlier FIX_FIRST at HEAD', { neon: 'pass' }, [tagged('Neon', 'FIX_FIRST', HEAD, 1), tagged('Neon', 'CODE_PASS', HEAD, 2)]),
    row('Same-family alias CODE_PASS lifts hold', { codex: 'pass' }, [tagged('Codex', 'FIX_FIRST', HEAD, 1), tagged('Astra', 'CODE_PASS', HEAD, 2)]),
    row('Board FIX_FIRST held until Board CODE_PASS', { neon: 'pass', board: 'hold' }, [tagged('Neon'), verdictTag('board', 'FIX_FIRST', HEAD, 1)]),
    row('Board CODE_PASS lifts Board FIX_FIRST beside reviewer pass', { neon: 'pass', board: 'pass' }, [tagged('Neon'), verdictTag('board', 'FIX_FIRST', HEAD, 1), verdictTag('board', 'CODE_PASS', HEAD, 2)]),

    // Whole-PR vs-hold tags.
    row('vs-hold on PAST holds HEAD', { neon: 'hold' }, [holdTag('neon', PAST)]),
    row('vs-hold without commit holds HEAD', { neon: 'hold' }, [holdTag('neon', '')]),
    row('vs-hold with round holds HEAD', { codex: 'hold' }, [holdTag('codex', PAST, 2)]),
    row('vs-hold lifted by same-family CODE_PASS at HEAD', { codex: 'pass' }, [holdTag('codex', PAST), tagged('Astra')]),
    row('vs-hold not lifted by CODE_PASS at PAST', { neon: 'hold' }, [holdTag('neon', HEAD), tagged('Neon', 'CODE_PASS', PAST)]),
    row('vs-hold not lifted by other family CODE_PASS', { neon: 'hold', codex: 'pass' }, [holdTag('neon', PAST), tagged('Astra')]),
    row('Two vs-holds in one comment both hold', { neon: 'hold', codex: 'hold' }, [holdTag('neon') + '\n' + holdTag('astra')]),
    row('vs-hold above CODE_PASS in same comment still holds', { neon: 'hold' }, [holdTag('neon') + '\n\n' + verdictTag('neon', 'CODE_PASS')]),
    row('vs-hold in COMMENTED review of PAST still holds HEAD', { neon: 'hold' }, [{ body: 'Hold.\n\n' + holdTag('neon', PAST), state: 'COMMENTED', on: PAST }]),
    row('vs-hold rejects substring seat name unknown-codex', {}, [holdTag('unknown-codex', PAST)]),
    row('vs-hold rejects hyphenated alias gemini-neon', {}, [holdTag('gemini-neon', PAST)]),
    row('vs-verdict rejects substring seat name unknown-codex', {}, [verdictTag('unknown-codex', 'CODE_PASS', HEAD, 1)]),

    // Case-insensitive owner login matching ('Rcbailey12') for verdicts, holds, and chair tags.
    row('Mixed-case owner login Rcbailey12 CODE_PASS passes', { neon: 'pass' }, [{ body: tagged('Neon'), who: 'Rcbailey12' }]),
    row('Mixed-case owner login Rcbailey12 vs-hold holds', { codex: 'hold' }, [{ body: holdTag('codex', PAST), who: 'Rcbailey12' }]),
    row('Mixed-case owner login Rcbailey12 vs-chair hold sets held=true', { chair: 'hold', neon: 'pass' }, [tagged('Neon'), { body: chairTag('hold', 1, HEAD), who: 'Rcbailey12' }], { held: true, blocked: true }),
    row('Mixed-case owner login Rcbailey12 vs-chair clear lifts hold', { neon: 'pass' }, [tagged('Neon'), chairTag('hold', 2, PAST), { body: cleared(2, HEAD), who: 'Rcbailey12' }], { held: false, blocked: false }),

    // Round 3+ FIX_FIRST telemetry (blocked=true, held=false) vs explicit Chair hold (held=true).
    row('Round 3 FIX_FIRST on PAST is telemetry only when fresh passes land', { neon: 'pass', codex: 'pass' }, [tagged('Astra', 'FIX_FIRST', PAST, 3), tagged('Neon', 'CODE_PASS', HEAD, 4), tagged('Astra', 'CODE_PASS', HEAD, 4)], { held: false, blocked: true }),
    row('Round 3 FIX_FIRST cleared by vs-chair clear resets telemetry too', { neon: 'pass', codex: 'pass' }, [tagged('Astra', 'FIX_FIRST', PAST, 3), cleared(3, PAST), tagged('Neon', 'CODE_PASS', HEAD, 4), tagged('Astra', 'CODE_PASS', HEAD, 4)], { held: false, blocked: false }),
    row('Explicit vs-chair hold blocks even beside two passes', { chair: 'hold', neon: 'pass', codex: 'pass' }, [chairTag('hold', 1, PAST), tagged('Neon'), tagged('Astra')], { held: true, blocked: true }),
    row('Explicit vs-chair hold without commit blocks', { chair: 'hold', neon: 'pass' }, [chairTag('hold', 2, ''), tagged('Neon')], { held: true, blocked: true }),
    row('Explicit vs-chair hold lifted by matching round clear at HEAD', { neon: 'pass' }, [chairTag('hold', 2, PAST), tagged('Neon'), cleared(2, HEAD)], { held: false, blocked: false }),
    row('Explicit vs-chair hold lifted by matching round clear at held sha', { neon: 'pass' }, [chairTag('hold', 2, PAST), tagged('Neon'), cleared(2, PAST)], { held: false, blocked: false }),
    row('vs-chair clear of lower round does not lift higher Chair hold', { chair: 'hold', neon: 'pass' }, [chairTag('hold', 3, PAST), tagged('Neon'), cleared(2, HEAD)], { held: true, blocked: true }),
    row('vs-chair clear of older unrelated commit does not lift Chair hold', { chair: 'hold', neon: 'pass' }, [chairTag('hold', 2, PAST), tagged('Neon'), cleared(2, OLDER)], { held: true, blocked: true }),
    row('vs-chair clear does not lift a Board vs-hold', { board: 'hold', neon: 'pass' }, [holdTag('board', PAST), tagged('Neon'), cleared(9, HEAD)], { held: false, blocked: false }),

    // Untagged prose, advisory Artoo notes, and bot/non-owner comments produce nothing.
    row('Untagged prose CODE PASS is ignored', {}, ['Neon blind review R2: CODE PASS at ' + HEAD]),
    row('Untagged prose FIX FIRST is ignored', { neon: 'pass' }, ['Astra blind review R2: FIX FIRST at ' + HEAD, tagged('Neon')]),
    row('Untagged Board VETO prose is ignored', { neon: 'pass' }, ['Board: VETO\n\nDO NOT MERGE', tagged('Neon')]),
    row('Untagged Chair Gate prose does not hold or clear', { chair: 'hold', neon: 'pass' }, [chairTag('hold', 1, HEAD), 'Chair Gate: cleared', tagged('Neon')], { held: true, blocked: true }),
    row('Advisory Artoo prose note is ignored beside passes', { neon: 'pass', codex: 'pass' }, [tagged('Neon'), tagged('Astra'), ARTOO_NOTE]),
    row('gemini-code-assist[bot] prose comment is ignored', { neon: 'pass' }, [tagged('Neon'), { body: 'FIX FIRST: DO NOT MERGE at ' + HEAD, who: 'gemini-code-assist[bot]' }]),
    row('gemini-code-assist[bot] spoofed machine tag is ignored', { neon: 'pass' }, [tagged('Neon'), { body: verdictTag('astra', 'FIX_FIRST', HEAD, 1), who: 'gemini-code-assist[bot]' }]),
    row('Stranger account tags are ignored', {}, [tagged('Neon'), holdTag('neon'), chairTag('hold', 1)].map(body => ({ body, who: 'someone' }))),

    // Code fences, open HTML comments, quotes, inline code, and malformed tags are rejected.
    row('Tag inside closed triple-backtick fence is ignored', {}, ['Example:\n\n```\n' + verdictTag('neon', 'CODE_PASS') + '\n```']),
    row('Tag after unclosed triple-backtick fence is ignored', {}, ['```\ncode\n' + verdictTag('neon', 'FIX_FIRST')]),
    row('Tag after unclosed tilde fence is ignored', {}, ['~~~\ncode\n' + holdTag('neon')]),
    row('Tag inside open HTML comment is ignored', {}, ['<!-- note\n' + holdTag('neon')]),
    row('Tag after closed HTML comment works', { neon: 'pass' }, ['<!-- note -->\n' + verdictTag('neon', 'CODE_PASS')]),
    row('Lone <!-- inside closed triple-backtick fence does not drop valid tag', { neon: 'pass' }, ['```html\n<!-- example opener\n```\n\n' + verdictTag('neon', 'CODE_PASS')]),
    row('Lone <!-- inside closed triple-tilde fence does not drop valid tag', { neon: 'pass' }, ['~~~html\n<!-- example opener\n~~~\n\n' + verdictTag('neon', 'CODE_PASS')]),
    row('Open <!-- after closed fence still drops tag', {}, ['```html\n<!-- ok\n```\n<!-- open\n' + verdictTag('neon', 'CODE_PASS')]),
    row('Tag in blockquote is ignored', {}, ['> ' + holdTag('neon')]),
    row('Tag in inline code span is ignored', {}, ['`' + holdTag('neon') + '`']),
    row('Tag with trailing text on same line is ignored', {}, [verdictTag('neon', 'CODE_PASS') + ' trailing']),
    row('vs-verdict not on last non-empty line is ignored', {}, [verdictTag('neon', 'CODE_PASS') + '\n\nTrailing line.']),
    row('vs-chair clear not on last non-empty line is ignored', { chair: 'hold', neon: 'pass' }, [chairTag('hold', 1, HEAD), tagged('Neon'), chairTag('clear', 1, HEAD) + '\n\nTrailing line.'], { held: true, blocked: true }),
    row('Malformed short SHA tag is ignored', {}, [verdictTag('neon', 'CODE_PASS', HEAD.slice(1))]),
    row('Malformed round=0 tag is ignored', {}, [verdictTag('neon', 'CODE_PASS', HEAD, 0)]),
    row('Unknown reviewer tag is ignored', {}, [verdictTag('unknownbot', 'CODE_PASS', HEAD, 1)]),

    // Round-trip: bodies emitted directly by postVerdict() parse identically in JS and Python!
    row('postVerdict emitted CODE PASS round-trips in JS and Python', { codex: 'pass' }, [emittedByHelper('codex', 'CODE PASS', 'Clean diff.', 2)]),
    row('postVerdict emitted FIX FIRST round-trips in JS and Python', { neon: 'hold' }, [emittedByHelper('neon', 'FIX FIRST', 'Row 4 fails.', 2)]),
    row('postVerdict emitted FIX FIRST blocks earlier CODE PASS in JS and Python', { codex: 'pass', neon: 'hold' }, [emittedByHelper('codex', 'CODE PASS', 'Clean.', 2), emittedByHelper('neon', 'FIX FIRST', 'Blocking bug.', 2)]),
    row('postVerdict emitted HOLD round-trips in JS and Python', { board: 'hold', codex: 'pass' }, [emittedByHelper('codex', 'CODE PASS', 'Clean.', 2), emittedByHelper('board', 'HOLD', 'Hold.', 1)]),
    // Unclosed fences or bare unclosed HTML comments in notes hide emitted tags identically in JS and Python (and postVerdict refuses them before posting).
    row('Unclosed fence hides FIX_FIRST tag identically in JS and Python', {}, ['Neon (review): FIX FIRST at ' + HEAD + '\n\n```js\nfoo()\n\n' + verdictTag('neon', 'FIX_FIRST', HEAD, 1)]),
    row('Bare unclosed HTML comment hides HOLD tag identically in JS and Python', {}, ['Neon (review): HOLD at ' + HEAD + '\n\nsee <!-- note\n\n' + verdictTag('neon', 'HOLD', HEAD, 1)]),
    row('Unclosed fence hides vs-hold tag identically in JS and Python', {}, ['Neon (review): REWORK at ' + HEAD + '\n\n~~~js\nfoo()\n\n' + holdTag('neon', HEAD)]),
    row('Bare unclosed HTML comment hides vs-hold tag identically in JS and Python', {}, ['Neon (review): REWORK at ' + HEAD + '\n\nsee <!-- note\n\n' + holdTag('neon', HEAD)]),

    // Edit timestamps and review state semantics.
    row('Older comment edited into vs-hold beats earlier pass', { neon: 'hold' }, [{ body: holdTag('neon'), minute: 5, edited: 30 }, tagged('Neon')]),
    row('Older clear edited later does not beat newer chair hold', { chair: 'hold' }, [{ body: cleared(1, HEAD), minute: 5, edited: 30 }, chairTag('hold', 1, HEAD)], { held: true, blocked: true }),
    row('Tagged CODE_PASS in COMMENTED review on HEAD counts', { neon: 'pass' }, [{ body: tagged('Neon'), state: 'COMMENTED', on: HEAD }]),
    row('Tagged CODE_PASS in COMMENTED review on PAST does not count on HEAD', {}, [{ body: tagged('Neon'), state: 'COMMENTED', on: PAST }]),
    row('PENDING and DISMISSED reviews are ignored', {}, [
      { body: tagged('Neon'), state: 'PENDING', on: HEAD },
      { body: tagged('Astra'), state: 'DISMISSED', on: HEAD },
    ]),
  ];
})();

// Randomized threads of machine tags + loud noise prose + bot noise + edits. All three readers must agree 100%.
const RANDOM = (() => {
  let seed = 5353;
  const next = () => { seed = seed + 0x6D2B79F5 | 0; let t = Math.imul(seed ^ seed >>> 15, 1 | seed); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) / 4294967296; };
  const pick = list => list[Math.floor(next() * list.length)];
  const SEATS = [['Neon', 'neon'], ['Gemini', 'neon'], ['Astra', 'codex'], ['Codex', 'codex'], ['Opus', 'claude'], ['Claude', 'claude']];
  const NOISE = ['', 'No blockers.', 'DO NOT MERGE.', 'Withdrawn.', 'Verdict: FIX FIRST', 'Chair Gate: HOLD', '```js\ncode()\n```', '<!-- note -->', '> Neon blind review R1: FIX FIRST at ' + PAST, 'Head: ' + PAST];
  return Array.from({ length: 1200 }, (_, n) => {
    const posts = Array.from({ length: 1 + Math.floor(next() * 7) }, (__, i) => {
      const [name, family] = pick(SEATS);
      const at = pick([HEAD, HEAD, PAST, OLDER]);
      const round = 1 + Math.floor(next() * 5);
      const kind = pick(['pass', 'pass', 'pass', 'fix', 'hold', 'withdrawn', 'vs_hold', 'chair_hold', 'chair_clear', 'chair_clear', 'prose_noise', 'bot_noise']);
      const minute = 10 * (i + 1);
      const edited = next() < 0.2 ? minute + 1 + Math.floor(next() * 60) : undefined;
      if (kind === 'prose_noise') {
        return { body: [pick(NOISE), 'Unformatted note: DO NOT MERGE / FIX FIRST'].join('\n\n'), minute, edited, said: null };
      }
      if (kind === 'bot_noise') {
        return { body: verdictTag(name.toLowerCase(), 'FIX_FIRST', HEAD, round), minute, edited, who: 'gemini-code-assist[bot]', said: null };
      }
      const tag = kind === 'pass' ? verdictTag(name.toLowerCase(), 'CODE_PASS', at, round)
        : kind === 'fix' ? verdictTag(name.toLowerCase(), 'FIX_FIRST', at, round)
        : kind === 'hold' ? verdictTag(name.toLowerCase(), 'HOLD', at, round)
        : kind === 'withdrawn' ? verdictTag(name.toLowerCase(), 'WITHDRAWN', at, round)
        : kind === 'vs_hold' ? holdTag(name.toLowerCase(), at)
        : chairTag(kind === 'chair_hold' ? 'hold' : 'clear', round, at);
      const stops = !['pass', 'chair_clear'].includes(kind);
      const body = [pick(NOISE), pick(NOISE), tag].filter(Boolean).join('\n\n').replace(/\n/g, pick(['\n', '\n', '\r\n']));
      return {
        body,
        minute,
        edited,
        said: {
          family: kind.startsWith('chair') ? 'chair' : family,
          kind,
          at,
          round,
          stops,
          time: (stops ? edited ?? minute : minute) + (stops ? 0.5 : 0),
        },
      };
    });
    const want = {};
    let failed = null, open = false, held = null, lastFixRound = 0;
    for (const { said } of posts.filter(p => p.said).sort((a, b) => a.said.time - b.said.time)) {
      const { family, kind, at, round } = said;
      const lifts = stop => stop && round >= stop.round && [stop.at, HEAD].includes(at);
      if (kind === 'chair_clear') {
        if (lifts(held)) held = null;
        if (lifts(failed)) open = false;
      } else if (kind === 'chair_hold') {
        held = { round: Math.max(round, held?.round ?? 0), at };
      } else if (kind === 'vs_hold') {
        want[family] = 'hold';
      } else if (at === HEAD) {
        want[family] = kind === 'pass' ? 'pass' : 'hold';
      }
      if (kind === 'fix') {
        lastFixRound = Math.max(lastFixRound, round);
        open = true;
        if (round >= (failed?.round ?? 0)) failed = { round, at };
      }
    }
    if (held) want.chair = 'hold';
    const times = posts.filter(p => p.said).map(({ said }) => Math.floor(said.time));
    return {
      name: 'random ' + n,
      want,
      held: Boolean(held),
      blocked: Boolean(held) || (open && Boolean(failed) && lastFixRound >= 3),
      posts,
      tie: new Set(times).size !== times.length,
    };
  }).filter(({ tie }) => !tie).map(({ tie, posts, ...row }) => ({ ...row, posts: posts.map(({ said, ...post }) => post) }));
})();

const stamp = minute => `2026-12-26T${String(Math.floor(minute / 60)).padStart(2, '0')}:${String(minute % 60).padStart(2, '0')}:00Z`;
// The posts of a row as GitHub gives them: [comments, reviews].
function asPosted({ posts }) {
  const made = posts.map(({ body, minute, edited, state, on, who = 'rcbailey12' }) => ({
    user: { login: who },
    body,
    ...(state ? { state, commit_id: on, submitted_at: stamp(minute) } : { created_at: stamp(minute), updated_at: stamp(edited ?? minute) }),
  }));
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
import random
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
    return {'user': {'login': who}, 'body': body, 'created_at': '2026-01-01T%04d:%02d:00Z' % divmod(clock[0], 60)}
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

def vtag(who, word='CODE_PASS', at=SHA, rnd=2):
    return '<!-- vs-verdict reviewer=%s round=%d verdict=%s at=%s -->' % (who, rnd, word, at)
def htag(who, at=SHA, rnd=None):
    return '<!-- vs-hold reviewer=%s%s%s -->' % (who, ' round=%d' % rnd if rnd else '', ' at=%s' % at if at else '')
def ctag(action, rnd=None, at=SHA):
    return '<!-- vs-chair action=%s%s%s -->' % (action, ' round=%d' % rnd if rnd else '', ' at=%s' % at if at else '')

passed = 'Neon blind review R3: CODE PASS at ' + SHA + '\n\n' + vtag('neon', 'CODE_PASS', SHA, 3)

# Valid owner machine tags pass across all model families and aliases.
for seat, who in (('Neon', 'neon'), ('Neon', 'gemini'), ('Codex', 'astra'), ('Codex', 'codex'),
                  ('Claude', 'opus'), ('Claude', 'claude'), ('Claude', 'fable'), ('Claude', 'sonnet'),
                  ('DeepSeek', 'deepseek')):
    assert github([note('Review notes.\n\n' + vtag(who))])()['passed_by'] == [seat], who

# Visual PASS tag, Board CODE_PASS alone, past-commit tag, untagged prose, and non-owner/bot comments do not pass.
for body in (vtag('neon', 'PASS'), vtag('board', 'CODE_PASS'), vtag('neon', 'CODE_PASS', OLD),
             'Neon blind review R3: CODE PASS at ' + SHA,
             'Astra blind review R3: FIX FIRST at ' + SHA,
             'Board: VETO', 'DO NOT MERGE'):
    refused(github([note(body)]), 'no code review has passed')
refused(github([note(passed, 'stranger')]), 'no code review has passed')
refused(github([note(passed, 'gemini-code-assist[bot]')]), 'no code review has passed')

# Bot and untagged prose beside a valid pass never emit false holds.
assert github([note(passed), note('FIX FIRST: DO NOT MERGE', 'gemini-code-assist[bot]')])()['passed_by'] == ['Neon']
assert github([note(passed), note(vtag('astra', 'FIX_FIRST'), 'gemini-code-assist[bot]')])()['passed_by'] == ['Neon']
assert github([note(passed), note('Astra blind review R3: FIX FIRST at ' + SHA)])()['passed_by'] == ['Neon']
assert github([note(passed), note('Board: DO NOT MERGE\n\nWithdrawn.')])()['passed_by'] == ['Neon']

# Machine-tag holds stop the PR at HEAD and are lifted by a later same-family CODE_PASS.
for word in ('FIX_FIRST', 'HOLD', 'BLOCKING', 'WITHDRAWN'):
    refused(github([note(passed), note(vtag('astra', word))]), 'held at', 'Codex (code')
    assert github([note(passed), note(vtag('astra', word)), note(vtag('codex', 'CODE_PASS'))])()['passed_by'] == ['Codex', 'Neon'], word
refused(github([note(passed), note(vtag('neon', 'WITHDRAWN'))]), 'held at', 'Neon (code')
assert github([note(passed), note(vtag('astra', 'FIX_FIRST', OLD, 1))])()['passed_by'] == ['Neon']

# Whole-PR vs-hold and explicit vs-chair hold/clear semantics.
refused(github([note(passed), note(htag('codex', OLD))]), 'held at', 'Codex (code')
assert github([note(passed), note(htag('codex', OLD)), note(vtag('astra', 'CODE_PASS'))])()['passed_by'] == ['Codex', 'Neon']
refused(github([note(passed), note(ctag('hold', 2, OLD))]), 'held at', 'Chair (code')
assert github([note(passed), note(ctag('hold', 2, OLD)), note(ctag('clear', 2, SHA))])()['passed_by'] == ['Neon']
refused(github([note(passed), note(ctag('hold', 3, OLD)), note(ctag('clear', 2, SHA))]), 'held at', 'Chair (code')

# Round 3+ FIX_FIRST on an older commit is telemetry only; fresh CODE_PASS lands without ritual Chair clear.
assert github([note(vtag('astra', 'FIX_FIRST', OLD, 3)), note(vtag('neon', 'CODE_PASS', SHA, 4))])()['passed_by'] == ['Neon']
assert w.chair_gate(SHA, [note(vtag('astra', 'FIX_FIRST', OLD, 3))], []) == (3, True, False)
assert w.chair_gate(SHA, [note(ctag('hold', 2, OLD))], []) == (0, True, True)

# GitHub CHANGES_REQUESTED review state still holds until APPROVED with CODE_PASS.
refused(github([note(passed)], [review('CHANGES_REQUESTED', on=OLD)]), 'GitHub review')
refused(github([], [review('APPROVED', 'Looks good')]), 'no code review has passed')
assert github([], [review('CHANGES_REQUESTED'), review('APPROVED', passed)])()['passed_by'] == ['Neon']
assert github([], [review('COMMENTED', passed)])()['passed_by'] == ['Neon']
refused(github([], [review('COMMENTED', passed, on=OLD)]), 'no code review has passed')

# Code fences, open HTML comments, inline code, blockquotes, and malformed tags are rejected.
FENCE = chr(96) * 3
for above, still_open in (
    (FENCE, True), ('x\n' + FENCE + 'html', True), ('~~~\n' + FENCE, True),
    ('- ' + FENCE + '\n  x', True), ('> ~~~\n> x', True),
    (FENCE + '\nx\n    ' + FENCE, True), (FENCE + '\nx\n' + FENCE + 'js', True),
    ('<!--\n' + FENCE + '\n-->\n' + FENCE, True),
    ('<!-- open comment', True),
    (FENCE + 'html\n<!-- example\n' + FENCE, False),
    ('~~~html\n<!-- example\n~~~', False),
    (FENCE + 'html\n<!-- inside\n' + FENCE + '\n<!-- still open', True),
    (FENCE + '\nx\n' + FENCE, False), ('<!-- closed -->', False),
    ('1. ' + FENCE + 'js\n   x\n\n   ' + FENCE, False),
    ('> ' + FENCE + '\n>\n> x\n> ' + FENCE, False),
):
    for eol in ('\n', '\r\n'):
        body = ('Notes.\n\n' + above + '\n' + vtag('neon', 'CODE_PASS', SHA, 3)).replace('\n', eol)
        assert w.split_tag(body)[1] == (None if still_open else ('Neon', '3', 'CODE_PASS', SHA)), (above, eol)
        fix_body = ('Notes.\n\n' + above + '\n' + vtag('neon', 'FIX_FIRST', SHA, 3)).replace('\n', eol)
        assert w.split_tag(fix_body)[1] == (None if still_open else ('Neon', '3', 'FIX_FIRST', SHA)), (above, eol)

for bad in (
    vtag('neon') + '\n\nMore.',
    FENCE + '\n' + vtag('neon') + '\n' + FENCE,
    '> ' + vtag('neon'),
    '    ' + vtag('neon'),
    vtag('neon') + ' extra',
    vtag('neon', 'CODE_PASS', SHA[1:]),
    vtag('neon', 'CODE_PASS', SHA, 0),
    '<!-- vs-verdict reviewer=unknown round=1 verdict=CODE_PASS at=' + SHA + ' -->',
    '<!-- vs-verdict reviewer=unknown-codex round=1 verdict=CODE_PASS at=' + SHA + ' -->',
    '<!-- vs-hold reviewer=unknown-codex at=' + SHA + ' -->',
):
    assert w.split_tag('Notes.\n\n' + bad)[1] is None and w.read_verdict('Notes.\n\n' + bad) is None, bad

# Unclosed code fences or bare unclosed HTML comments hide emitted tags identically in Python read_verdicts and JS opening.
for hidden_body in (
    'Neon (review): FIX FIRST at ' + SHA + '\n\n' + FENCE + 'js\nfoo()\n\n' + vtag('neon', 'FIX_FIRST', SHA, 1),
    'Neon (review): HOLD at ' + SHA + '\n\nsee <!-- note\n\n' + vtag('neon', 'HOLD', SHA, 1),
    'Neon (review): REWORK at ' + SHA + '\n\n~~~js\nfoo()\n\n' + htag('neon', SHA),
    'Neon (review): REWORK at ' + SHA + '\n\nsee <!-- note\n\n' + htag('neon', SHA),
):
    assert w.read_verdicts(hidden_body) == [], hidden_body

# Mixed-case owner login ('Rcbailey12') matches identically to 'rcbailey12' in chair_gate and standing_verdicts.
assert w.chair_gate(SHA, [note(ctag('hold', 1, SHA), 'Rcbailey12')], []) == (0, True, True)
assert github([note(passed, 'Rcbailey12')])()['passed_by'] == ['Neon']
refused(github([note(passed), note(ctag('hold', 1, SHA), 'Rcbailey12')]), 'held at', 'Chair (code')

# Randomized timestamp/edit/review threads: holds use updated_at, passes use created_at; JS checks parity below.
WORDS = {
    'pass': lambda seat: vtag(seat.lower(), 'CODE_PASS', SHA, 3),
    'hold': lambda seat: vtag(seat.lower(), 'FIX_FIRST', SHA, 3),
    'withdrawn': lambda seat: vtag(seat.lower(), 'WITHDRAWN', SHA, 3),
    'vs_hold': lambda seat: htag(seat.lower(), OLD),
}
roll, timed, ends = random.Random(5353), [], {True: 0, False: 0}
minute = lambda n: '2026-02-01T10:%02d:00Z' % n
for _ in range(1000):
    comments, reviews, want = [], [], []
    says = {'Neon': [], 'Codex': []}
    for _turn in range(roll.randint(1, 5)):
        seat, word, posted = roll.choice(('Neon', 'Codex')), roll.choice(('pass', 'pass', 'pass', 'hold', 'withdrawn', 'vs_hold')), roll.randint(0, 6)
        said = {'user': {'login': w.OWNER}, 'body': 'Notes.\n\n' + WORDS[word](seat)}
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
    comments.sort(key=lambda c: c['created_at'])
    for seat, rows in says.items():
        last = max((at for good, at in rows if not good), default=-1)
        if any(good and at > last for good, at in rows):
            want.append(seat)
        ends[seat in want] += 1
    got = w.standing_verdicts(SHA, comments, reviews, (7, 1))[0]
    assert sorted(who[0] for who, word in got.items() if word == 'pass') == sorted(want), (comments, reviews, want, got)
    timed.append([comments, reviews, sorted(want)])
assert min(ends.values()) > 200, ends
(temp / 'timed.json').write_text(json.dumps(timed), encoding='utf-8')

# PR selection and All checks validation.
for wrong in (dict(head={'sha': OLD}), dict(base={'ref': 'other'}), dict(head={'repo': {'full_name': 'fork/voidsworn'}}), dict(head={'repo': None}), dict(state='closed')):
    refused(github([note(passed)], pulls=[pull(**wrong)]), 'no open or merged pull request')
assert github([note(passed)], pulls=[pull(state='closed', merged_at='2026-01-01T00:00:00Z')])()['pr'] == 7
refused(github({7: [note(passed)], 8: [note(vtag('astra', 'FIX_FIRST'))]}, pulls=[pull(), pull(8)]), 'Codex (code, PR 8)')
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
job, away = temp / 'job', temp / 'away'
job.mkdir()
away.mkdir()
link(away, job / 'desk')
refused(lambda: w.packet_folder(job), 'link that leads out')
away.rmdir()
refused(lambda: w.packet_folder(job), 'link that leads out')
unlink(job / 'desk')
assert w.packet_folder(job) == job / 'desk'

# Shared table parity: capture Python's standing_verdicts, chair_gate, and gate() decision for every row.
families = {'Neon': 'neon', 'Codex': 'codex', 'Claude': 'claude', 'DeepSeek': 'deepseek', 'Board': 'board', 'Chair': 'chair'}
shared, kept = [], {}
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
    shared.append([words, kept['chair_gate'][1], kept['chair_gate'][2], allowed])
(temp / 'shared_said.json').write_text(json.dumps(shared), encoding='utf-8')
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
    const rows = [
      ...SHARED.flatMap(row => ['\n', '\r\n', '\r'].map(eol => ({
        ...row,
        name: row.name + ' ' + JSON.stringify(eol),
        posts: row.posts.map(post => ({ ...post, body: post.body.replace(/\n/g, eol) })),
      }))),
      ...RANDOM,
    ];
    const table = rows.map(asPosted);
    fs.writeFileSync(path.join(dir, 'work', 'shared.json'), JSON.stringify(table));
    const got = await probe(dir, 'gate.py', GATE_PROBE);
    check('the machine-tag gate accepts valid owner passes and stops holds, ignoring bots and prose', () => passes(got, /PROBE_OK/));
    check('all three readers agree 100% on the shared table and random machine-tag threads', () => {
      const said = JSON.parse(fs.readFileSync(path.join(dir, 'work', 'shared_said.json'), 'utf8'));
      const apart = [];
      const sorted = words => JSON.stringify(Object.entries(words).sort());
      assert.equal(said.length, rows.length);
      for (const [i, { name, want = {}, held: wantHeld, blocked: wantBlocked, lookOnly }] of rows.entries()) {
        const [comments, reviews] = table[i];
        const posts = timeline(comments, reviews);
        const stops = ([, word]) => word !== 'CODE PASS';
        const [pyWords, pyBlocked, pyHeld, pyAllowed] = said[i];
        const js = Object.fromEntries(
          [...verdictsAt(posts, HEAD, ['7', '1']), ...[...looseAt(posts, [HEAD], ['7', '1'])].filter(stops)]
            .map(([who, word]) => [who, word === 'CODE PASS' ? 'pass' : 'hold'])
        );
        const gate = round4ChairGate(comments, reviews, HEAD);
        const ready = (words, isHeld) => Object.entries(words).some(([k, v]) => k !== 'board' && v === 'pass') &&
          Object.values(words).every(v => v === 'pass') && !isHeld;
        const jsAllowed = ready(js, gate.held);
        const wantAllowed = ready(want, wantHeld);
        const wantSweep = lookOnly ? true : wantAllowed;
        const gotRow = [gate.blocked, pyBlocked, gate.held, pyHeld, jsAllowed, headReviewed(HEAD, reviews, comments), pyAllowed, sorted(js), sorted(pyWords)];
        const wantRow = [wantBlocked, wantBlocked, wantHeld, wantHeld, wantAllowed, wantSweep, wantAllowed, sorted(want), sorted(want)];
        if (JSON.stringify(gotRow) !== JSON.stringify(wantRow)) {
          apart.push({ name, gotRow, wantRow });
        }
      }
      assert.deepEqual(apart.slice(0, 4), [], apart.length + ' apart');
      assert.ok(SHARED.length >= 50 && RANDOM.length > 800 && RANDOM.filter(r => r.held).length > 100 && RANDOM.filter(r => Object.values(r.want).includes('pass')).length > 100);
    });
    check('review_verdict.js and where_ryan_plays_sheets.py agree on 1000 randomized edit/timestamp threads', () => {
      const timed = JSON.parse(fs.readFileSync(path.join(dir, 'work', 'timed.json'), 'utf8'));
      const names = { neon: 'Neon', codex: 'Codex' };
      const stops = ([, word]) => word !== 'CODE PASS';
      for (const [comments, reviews, want] of timed) {
        const posts = timeline(comments, reviews);
        const merged = new Map([...verdictsAt(posts, HEAD, ['7', '1']), ...[...looseAt(posts, [HEAD], ['7', '1'])].filter(stops)]);
        assert.deepEqual(
          [...merged].filter(([, verdict]) => verdict === 'CODE PASS').map(([signer]) => names[signer]).sort(),
          want,
          JSON.stringify([comments, reviews])
        );
      }
      assert.equal(timed.length, 1000);
    });
    check('postVerdict refuses unclosed fence or bare unclosed HTML comment before any POST (matching JS opening)', () => {
      for (const [verdict, notes, tag] of [
        ['FIX FIRST', 'See:\n```js\nfoo()', verdictTag('neon', 'FIX_FIRST', HEAD, 1)],
        ['HOLD', 'see <!-- note', verdictTag('neon', 'HOLD', HEAD, 1)],
        ['REWORK', 'See:\n~~~js\nfoo()', holdTag('neon', HEAD)],
        ['REWORK', 'see <!-- note', holdTag('neon', HEAD)],
      ]) {
        const calls = [];
        assert.throws(
          () => postVerdict({ pr: '7', sha: HEAD, reviewer: 'neon', verdict, signoff: 'no-ryan-signoff', notes }, a => { calls.push(a); return '{}'; }),
          /hides its vs-(?:verdict|hold) tag.*Nothing was posted/
        );
        assert.deepEqual(calls, []);
        assert.deepEqual(opening(`Neon (review): ${verdict} at ${HEAD}\n\n${notes}\n\n${tag}`).said, []);
      }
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
