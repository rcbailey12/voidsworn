'use strict';
// Issue 4387: the "Where Ryan Plays" job. Pure Node and Python, no GPU, no Godot, no network. Every file it writes is in a
// scratch folder it removes, with a made-up home folder, so Ryan's gpu_go.txt, Desk and game profile are never opened.
// Found by run_all_checks.js through its name.
const assert = require('node:assert/strict');
const { spawn, spawnSync } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const ROOT = path.resolve(__dirname, '../../..');
const at = (...parts) => path.join(ROOT, ...parts);
const read = file => fs.readFileSync(at(file), 'utf8');
const BAT = 'tools/pc/jobs/where_ryan_plays.bat';
const PY = 'tools/pc/jobs/where_ryan_plays_sheets.py';
const GD = 'godot/bench/where_ryan_plays.gd';
const SHA = 'a'.repeat(40);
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

// ------------------------------------------------------------------ the gate and the sheets, in Python
const py = require('./find_python').findPython(['PIL']);
const PROBE = String.raw`
import json, pathlib, sys
sys.dont_write_bytecode = True
root, temp = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
sys.path.insert(0, str(root / 'tools/pc/jobs'))
import where_ryan_plays_sheets as w
from PIL import Image
SHA, OLD = 'a' * 40, 'b' * 40

def refused(call, *words):
    try:
        call()
    except w.Refused as exc:
        assert all(word in str(exc) for word in words), exc
        return
    raise AssertionError('not refused: %s' % (words,))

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
assert 'PC_REAL_PROFILE' in w.local_refusal(SHA, dict(env, PC_REAL_PROFILE='1'))
def no_network(*a):
    raise AssertionError('asked GitHub before the local checks passed')
refused(lambda: w.gate('a' * 7, env, no_network), '40-character')
refused(lambda: w.gate(SHA, dict(env, PC_REAL_PROFILE='1'), no_network), 'PC_REAL_PROFILE')
refused(lambda: w.gate(SHA, {'USERPROFILE': str(temp / 'nobody')}, no_network), 'gpu_go')

# what GitHub says
def note(body, who=w.OWNER):
    return {'user': {'login': who}, 'body': body}
def github(comments=(), reviews=(), head=SHA, base='main', conclusion='success', job='All checks', job_ends='success'):
    def api(route, pages=None):
        if '/pulls?' in route:
            return [{'number': 7, 'head': {'sha': head}, 'base': {'ref': base}}]
        if '/runs?' in route:
            return {'workflow_runs': [{'id': 5, 'run_attempt': 2, 'head_sha': SHA, 'status': 'completed', 'conclusion': conclusion}]}
        if '/jobs?' in route:
            assert '/attempts/2/' in route
            return [{'name': job, 'head_sha': SHA, 'status': 'completed', 'conclusion': job_ends}]
        return list(comments if '/comments?' in route else reviews)
    return lambda: w.gate(SHA, env, api)
passed = note('Neon blind review R3: CODE PASS at ' + SHA)
assert github([passed])()['passed_by'] == ['Neon']
for body in ('Neon (review): PASS at ' + SHA, 'Astra blind review R2: CODE PASS at ${'`'}' + SHA + '${'`'}', '**Artoo’s review: MERGE** on PR 7 at ' + SHA):
    assert github([note(body)])()['pr'] == 7, body
assert github([], [{'user': {'login': w.OWNER}, 'state': 'APPROVED', 'commit_id': SHA}])()['commit'] == SHA
refused(github(), 'no review has passed')
refused(github([passed], head=OLD), 'pull request')
refused(github([passed], base='other'), 'pull request')
refused(github([passed], conclusion='failure'), 'All checks')
refused(github([passed], job='Lint'), 'All checks')
refused(github([passed], job_ends='skipped'), 'All checks')
refused(github([note('Neon blind review R3: CODE PASS at ' + OLD)]), 'no review has passed')
refused(github([note('Neon blind review R3: CODE PASS')]), 'no review has passed')
refused(github([note(passed['body'], 'stranger')]), 'no review has passed')
refused(github([note('I think this should PASS at ' + SHA)]), 'no review has passed')
refused(github([passed, note('Artoo (technical review): FIX FIRST at ' + SHA)]), 'Artoo')
refused(github([passed, note('**Artoo’s review: FIX FIRST** on PR 7')]), 'Artoo')
refused(github([passed, note('Neon blind review R4: FIX FIRST at ' + SHA)]), 'Neon')
refused(github([passed], [{'user': {'login': w.OWNER}, 'state': 'CHANGES_REQUESTED', 'commit_id': OLD}]), 'GitHub review')
assert github([note('Neon blind review R2: FIX FIRST at ' + OLD), passed])()['passed_by'] == ['Neon']
refused(lambda: w.gate(SHA, env, lambda *a: {'message': 'rate limited'}), 'does not understand')

# where a packet may go
for desk in ('C:/Users/x/Downloads/voidsworn_test/desk', 'C:\\Users\\x\\Downloads\\Voidsworn_Test\\DESK\\batch', '/h/voidsworn_test/x/../desk'):
    assert w.is_desk(desk), desk
    refused(lambda: w.packet_folder(desk), 'never in')
refused(lambda: w.packet_folder(home / 'Downloads/voidsworn_test'), 'never in')
assert not w.is_desk(home / 'Downloads/voidsworn_test/where_ryan_plays/out_1/desk')

# one group drawn, seven missing: the good one is kept whole and the packet says what is not there
plan = w.load_plan()
row = next(g for g in plan['groups'] if g['id'] == 'flagships')
tools = w.picture_tools()
raw, out = temp / 'raw', temp / 'out_1'
def source(commit):
    one = {'source_commit': commit, 'source_dirty': False, 'source_diff_sha256': '', 'source_dirty_files': {}, 'stage': 'pre-merge capture'}
    return dict(one, picture_name='t', date='2026-01-01T00:00:00Z', image_sha256='0' * 64, sources=[one])
def draw(commit):
    stills = []
    for i, ship in enumerate(row['ships']):
        name = '%s.png' % ship['code']
        tall = Image.new('RGB', (row['size'][0], row['size'][1] + 200))
        tall.paste(Image.effect_noise(tuple(row['size']), 50 + i).convert('RGB'), (0, 0))
        tools.save_picture(tall, raw / 'flagships' / name, 'pre-merge capture', sources=[source(commit)])
        stills.append({'file': name, 'sheet': 'flagships', 'code': ship['code'], 'label': ship['tpl'], 'size': row['size']})
    (raw / 'flagships/receipt.json').write_text(json.dumps({'schema': 1, 'group': 'flagships', 'commit': SHA, 'rehearsal': False,
        'stills': stills, 'clips': [], 'facts': {}, 'problems': [], 'ok': True}), encoding='utf-8')
draw(SHA)
assert w.build(raw, out, SHA, 'no-ffmpeg') == 1
packet = json.loads((out / 'desk/packet.json').read_text(encoding='utf-8'))
assert packet['complete'] is False and packet['commit'] == SHA
assert [k for k, g in packet['groups'].items() if g['ok']] == ['flagships'], packet['groups']
sheets = [f for f in packet['files'] if f['kind'] == 'sheet']
assert len(sheets) == 1 and sheets[0]['codes'] == sorted(s['code'] for s in row['ships'])
assert sheets[0]['width'] == 1280 and sheets[0]['height'] <= 720
crops = [f for f in packet['files'] if f['kind'] == 'crop']
assert len(crops) == 6 and all((f['width'], f['height']) == tuple(row['size']) for f in crops)
with Image.open(raw / 'flagships/V17_37.png') as a, Image.open(out / 'desk' / next(f['path'] for f in crops if f['codes'] == ['V17_37'])) as b:
    box = (0, 0, *row['size'])
    assert a.convert('RGB').crop(box).tobytes() == b.convert('RGB').crop(box).tobytes(), 'the crop is not the captured pixels'
assert w.check(out) == 1
refused(lambda: w.build(raw, out, SHA, 'no-ffmpeg'), 'own folder')
refused(lambda: w.build(raw, temp / 'out_2', SHA[:7], 'no-ffmpeg'), '40-character')
draw(OLD)
assert w.build(raw, temp / 'out_3', SHA, 'no-ffmpeg') == 1
assert not json.loads((temp / 'out_3/desk/packet.json').read_text(encoding='utf-8'))['groups']['flagships']['ok'], 'pictures of another commit passed'

# a finished packet with one sheet a pixel too tall
for height in (720, 721):
    desk = temp / ('tall_%d' % height) / 'desk'
    (desk / 'sheets').mkdir(parents=True)
    Image.new('RGB', (1280, height), (40, 60, 80)).save(desk / 'sheets/x.png')
    (desk / 'packet.json').write_text('{"complete": true, "files": []}', encoding='utf-8')
print('PROBE_OK')
`;
const python = args => {
  const got = spawnSync(py, args, { cwd: ROOT, encoding: 'utf8', windowsHide: true, timeout: 120000,
    env: { ...process.env, PYTHONDONTWRITEBYTECODE: '1', PYTHONIOENCODING: 'utf-8' } });
  return { status: got.status, text: (got.stdout || '') + (got.stderr || '') + (got.error || '') };
};
const sheetChecks = () => inScratch(dir => {
  check('the sheet builder passes its own selftest', () => {
    const got = python([at(PY), 'selftest']);
    assert.equal(got.status, 0, got.text);
    assert.match(got.text, /SELFTEST_OK/);
  });
  check('the gate, the packet folder and a partly failed packet behave', () => {
    put(path.join(dir, 'probe.py'), PROBE);
    const got = python([path.join(dir, 'probe.py'), ROOT, dir]);
    assert.equal(got.status, 0, got.text);
    assert.match(got.text, /PROBE_OK/);
  });
  check('a 720 px sheet passes and a 721 px sheet exits 3', () => {
    const good = python([at(PY), 'check', '--out', path.join(dir, 'tall_720')]);
    assert.equal(good.status, 0, good.text);
    const bad = python([at(PY), 'check', '--out', path.join(dir, 'tall_721')]);
    assert.equal(bad.status, 3, bad.text);
    assert.match(bad.text, /SHEET_TOO_TALL: x\.png is 721 px tall/);
  });
});

// ------------------------------------------------------------------ the job file, run for real with a stand-in harness
// The head, job_wrap and the group draws are stand-ins that write down what they were asked. The gate script, the preflight
// that reads gpu_go.txt and the job itself are the real files.
const crlf = lines => lines.join('\r\n') + '\r\n';
const FAKE_HEAD = crlf(['@echo off', '>> "%FAKE_TRACE%" echo %*', 'goto %1', ':init', 'set "OJ_HERE=%~dp0"', 'set "OJ_PS=%~dp0none.ps1"',
  'set "OJ_OUT=%FAKE_OUT%"', 'set "OJ_ST=%FAKE_OUT%\\status.txt"', 'set "OJ_SIDE=%FAKE_OUT%\\side"', 'set "JW=%~dp0..\\job_wrap.bat"',
  'set "JW_PIL=%FAKE_PYTHON%"', 'set "JW_GODOT=no godot"', 'set "JW_FFMPEG=no ffmpeg"', 'exit /b 0',
  ':checkout', 'set "OJ_REPO=%FAKE_REPO%"', 'exit /b 0', ':ships', 'exit /b 0', ':tail', 'if defined FAKE_FAILED exit /b 1', 'exit /b 0']);
const FAKE_WRAP = crlf(['@echo off', 'if "%~1"=="fail" goto fail', '>> "%FAKE_TRACE%" echo run %JW_STEP% continue=%JW_CONTINUE% gpu=%PC_GPU_MODE% real=%PC_REAL_PROFILE%',
  'set "NOW=%JW_STEP%"', 'set "RAW_ARGS=%*"', 'set "JW_STEP="', 'set "JW_CONTINUE="', 'set "JW_EXPECT="',
  'if "%NOW%"=="gate" if not "%FAKE_GATE%"=="pass" goto real', 'if "%NOW%"=="%FAKE_UNCLEAR%" del "%USERPROFILE%\\Downloads\\voidsworn_test\\gpu_go.txt"',
  'if "%NOW%"=="%FAKE_BAD%" goto bad', 'if "%NOW%"=="ships" echo LOOK_BENCH_DONE', 'if not "%NOW%"=="ships" echo WHERE_RYAN_PLAYS_DONE %NOW%',
  'if "%NOW%"=="%FAKE_ERROR%" echo SCRIPT ERROR: made up', 'exit /b 0', ':bad', 'set "FAKE_FAILED=1"', 'exit /b 4',
  ':real', '%RAW_ARGS:~8%', 'if errorlevel 1 goto bad', 'exit /b 0', ':fail', '>> "%FAKE_TRACE%" echo fail %~2', 'set "FAKE_FAILED=1"', 'set "JW_CONTINUE="', 'exit /b 1']);

function runJob(args, { go = 'GPU cleared', env = {} } = {}) {
  return inScratch(async dir => {
    const vt = path.join(dir, 'home', 'Downloads', 'voidsworn_test');
    const pc = path.join(vt, 'tools_live', 'v1', 'pc');
    const out = path.join(dir, 'job out');
    put(path.join(vt, 'tools_live', 'current.txt'), 'v1\r\n');
    put(path.join(vt, 'desk', 'keep.txt'), 'untouched');
    if (go) put(path.join(vt, 'gpu_go.txt'), go);
    put(path.join(pc, 'capture_preflight.ps1'), read('tools/pc/capture_preflight.ps1'));
    put(path.join(pc, 'runner_common.ps1'), 'exit 0\r\n');
    put(path.join(pc, 'job_wrap.bat'), FAKE_WRAP);
    put(path.join(pc, 'jobs', 'opus_job_head.bat'), FAKE_HEAD);
    put(path.join(pc, 'jobs', 'none.ps1'), 'exit 0\r\n');
    put(path.join(pc, 'jobs', 'look_bench_import.bat'), crlf(['@echo off', '>> "%FAKE_TRACE%" echo import', 'exit /b 0']));
    put(path.join(pc, 'jobs', 'where_ryan_plays_sheets.py'), read(PY));
    put(path.join(dir, 'godot.exe'), 'not a program');
    fs.mkdirSync(out);
    const clean = Object.fromEntries(Object.entries(process.env).filter(([k]) => !/^(PC|OPUS|OJ|JW|LB|CODEX|TMO|FAKE)_/i.test(k)));
    const got = await new Promise((done, fail) => {
      let text = '';
      const child = spawn('cmd.exe', ['/d', '/c', at(BAT).replace(/\//g, '\\'), ...args], { cwd: dir, windowsHide: true, timeout: 200000,
        stdio: ['ignore', 'pipe', 'pipe'],
        env: { ...clean, USERPROFILE: path.join(dir, 'home'), GODOT_EXE: path.join(dir, 'godot.exe'), PYTHONDONTWRITEBYTECODE: '1',
          FAKE_TRACE: path.join(dir, 'trace.txt'), FAKE_OUT: out, FAKE_REPO: ROOT, FAKE_PYTHON: py, ...env } });
      for (const pipe of [child.stdout, child.stderr]) pipe.on('data', data => { text += data; });
      child.on('error', fail);
      child.on('close', status => done({ status, text }));
    });
    const trace = fs.existsSync(path.join(dir, 'trace.txt')) ? fs.readFileSync(path.join(dir, 'trace.txt'), 'utf8').trim().split(/\r?\n/).map(l => l.trim()) : [];
    assert.deepEqual(fs.readdirSync(path.join(vt, 'desk')), ['keep.txt'], 'the job wrote to the Desk');
    return { ...got, trace };
  });
}
const drawn = trace => trace.filter(l => l.startsWith('run ')).map(l => l.split(' continue=')[0].slice(4)).filter(s => GROUPS.includes(s));

const stepsOf = trace => trace.map(l => l.split(' continue=')[0]);
const INIT = 'init "where_ryan_plays" "4387" "godot pil ffmpeg"';
const REFUSALS = [['a short commit', ['abc1234'], {}, /40-character/], ['no commit', [], {}, /40-character/],
  ['a commit in capitals', ['A'.repeat(40)], {}, /40-character/], ['PC_REAL_PROFILE=1', [SHA], { PC_REAL_PROFILE: '1' }, /PC_REAL_PROFILE is set/],
  ['a solo queue', [SHA], { PC_GPU_QUEUE_MODE: 'solo' }, /staged/], ['a Codex slot', [SHA], { CODEX_SLOT_ATTEMPT: 'x' }, /Codex slot/],
  ['a swapped job head', [SHA], { OPUS_JOB_HEAD: 'x' }, /pre-merge/]];
// [name, arguments, options, what must be true]
const RUNS = [
  ...REFUSALS.map(([what, args, env, words]) => ['the job refuses ' + what + ' before anything starts', args, { env }, got => {
    assert.equal(got.status, 2, JSON.stringify(got));
    assert.match(got.text, words);
    assert.deepEqual(got.trace, [], 'something ran first');
  }]),
  ['the job stops at the gate when gpu_go.txt is missing, before any checkout or draw', [SHA], { go: '' }, got => {
    assert.notEqual(got.status, 0);
    assert.match(got.text, /REFUSED: no gpu_go\.txt/);
    assert.deepEqual(stepsOf(got.trace), [INIT, 'run gate', 'tail']);
  }],
  ['a clean run does every group once, in order, on one pinned checkout', [SHA], { env: { FAKE_GATE: 'pass', PC_GPU_QUEUE_MODE: 'staged' } }, got => {
    assert.equal(got.status, 0, JSON.stringify(got));
    assert.deepEqual(stepsOf(got.trace), [INIT, 'run gate', 'checkout new ' + SHA, 'ships', 'import', ...GROUPS.map(g => 'run ' + g),
      'run packet', 'run packet check', 'tail']);
    for (const line of got.trace.filter(l => l.startsWith('run '))) {
      assert.match(line, /^run (gate|packet)/.test(line) ? /gpu=none real=$/ : /continue=1 gpu= real=$/, line);
    }
  }],
  ['a group that fails is marked and the next ones are still drawn, until gpu_go.txt is taken away. What was drawn is packed', [SHA],
    { env: { FAKE_GATE: 'pass', FAKE_BAD: 'sun_clip', FAKE_ERROR: 'flagships', FAKE_UNCLEAR: 'craft_trails' } }, got => {
      assert.notEqual(got.status, 0);
      assert.deepEqual(drawn(got.trace), ['ships', 'sun_stills', 'sun_clip', 'flagships', 'craft_trails']);
      assert.deepEqual(got.trace.filter(l => l.startsWith('fail ')), ['fail sun_clip did not finish, see sun_clip.txt',
        'fail flagships logged a script or shader error, see script_errors.txt',
        ...['stopped_wake', 'one_shot_kill', 'battle_end_kill'].map(g => 'fail ' + g + ' not drawn, the GPU is no longer cleared')]);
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
    await sheetChecks();
    if (process.platform === 'win32') await jobChecks();
    else console.log('NOTE: the job file itself was not run here. Those runs need Windows cmd.exe and PowerShell.');
  }
  console.log(failures ? failures + ' check(s) failed' : 'All where_ryan_plays checks passed');
  process.exitCode = failures ? 1 : 0;
})();
