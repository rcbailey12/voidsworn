'use strict';
// Refs #3773. Real Git, isolated local origins and the production PowerShell entry point.
const assert = require('node:assert/strict');
const { createHash } = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { removeTestDir } = require('./test_teardown');
const shell = process.platform === 'win32' ? 'powershell.exe' : 'pwsh';
const fixture = fs.mkdtempSync(path.join(os.tmpdir(), 'j3773-'));
const profile = path.join(fixture, 'p');
const root = path.join(profile, 'Downloads', 'voidsworn_test');
const mirror = path.join(root, 'repo-mirror.git');
const origin = path.join(fixture, 'origin.git');
const seed = path.join(fixture, 'seed');
const temp = path.join(fixture, 'tmp');
const janitor = path.resolve(__dirname, '../../../tools/pc/janitor.ps1');
const env = { ...process.env, USERPROFILE: profile, TEMP: temp, TMP: temp, PC_RUNNER_TEST: '1', PC_GPU_MODE: 'none',
  PC_RUN_TEMP: temp, PC_TEST_JANITOR_TEMP_BASE: fixture, PC_RUN_SCRATCH: '', PC_TEST_GIT: '', PC_TEST_MIRROR: mirror,
  PC_TEST_SOURCE: origin, PC_TEST_RELAY_SOURCE: origin, PC_TEST_RELAY2_SOURCE: origin, PC_TEST_SPACE_FREE_MB: '25600',
  PC_TEST_NOW: '2026-12-13T12:00:00Z', PC_TEST_COMMAND_LINES: 'fixture', GIT_CONFIG_NOSYSTEM: '1',
  GIT_CONFIG_GLOBAL: path.join(fixture, 'gitconfig'), GIT_AUTHOR_NAME: 'Fixture', GIT_COMMITTER_NAME: 'Fixture',
  GIT_AUTHOR_EMAIL: 'fixture@example.invalid', GIT_COMMITTER_EMAIL: 'fixture@example.invalid' };
function run(exe, args, extra = {}) {
  const r = spawnSync(exe, args, { env: { ...env, ...extra }, cwd: fixture, encoding: 'utf8', timeout: 120000, windowsHide: true });
  assert.equal(r.status, 0, [r.error, r.stderr, r.stdout].join('\n'));
  return r.stdout;
}
const git = (...args) => run('git', ['-c', 'core.longpaths=true', ...args]).trim();
const clean = (mode, extra) => run(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', janitor, mode], extra);
const read = f => fs.readFileSync(f, 'utf8');
const sha256 = bytes => createHash('sha256').update(bytes).digest('hex').toUpperCase();
function put(file, data) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, data);
  return file;
}
function restoreMirror(file) {
  const blob = spawnSync('git', ['--git-dir=' + mirror, 'cat-file', 'blob', file.blob], { env, cwd: fixture, windowsHide: true });
  assert.equal(blob.status, 0);
  return file.transform === 'none' ? blob.stdout : Buffer.from(blob.stdout.toString('latin1').replace(/\n/g, '\r\n'), 'latin1');
}
const jobs = new Map();
function job(name, hold, verdict = 'done PASS Tue 12/09/2026 09:45\nall done\nscratch closed\n', day = 9) {
  const home = path.join(root, name);
  const repo = path.join(home, 'repo');
  put(path.join(home, 'ship_job_running.bat'), 'rem original');
  put(path.join(home, 'out_before_1/still.png'), 'old');
  put(path.join(home, 'out/still.png'), 'new');
  const result = 'start ship code branch\n' + verdict;
  const receipt = put(path.join(home, 'out/result.txt'), result);
  const stamp = new Date(Date.UTC(2026, 11, day, 12));
  fs.utimesSync(receipt, stamp, stamp);
  git('clone', '-q', '--no-hardlinks', origin, repo);
  git('-C', repo, 'switch', '-q', '-c', 'shipjob');
  jobs.set(name, { home, repo, hold, receipt, result });
  return repo;
}
try {
  fs.mkdirSync(temp);
  // Dec 13: refresh had already rotated every older backup. The ship jobs had no repo left.
  const quietProfile = path.join(fixture, 'quiet');
  const quietRoot = path.join(quietProfile, 'Downloads', 'voidsworn_test');
  const quiet = { USERPROFILE: quietProfile };
  const quietBackups = path.join(quietRoot, 'runner_backups');
  fs.mkdirSync(path.join(quietRoot, 'board'), { recursive: true });
  const quietReceipts = put(path.join(quietBackups, 'rotated_backups.jsonl'), '{"backup":"earlier"}\n');
  put(path.join(quietBackups, 'rotated_stamps/earlier.tools_version.json'), 'saved');
  put(path.join(quietRoot, 'old_pilot/ship_job_running.bat'), 'finished');
  const quietFile = n => path.join(quietBackups, `build_b_2026120${n}_123456`, 'tools/current');
  for (const n of [1, 2, 3]) put(quietFile(n), 'same');
  put(path.join(quietBackups, 'build_20261201_123456/tools/only'), 'only');
  const empty = clean('--low-space', quiet);
  assert.match(empty, /ship checkouts: candidates 0.*no repo 1/, empty);
  assert.match(empty, /lane backup rotation skipped: candidates 0.*backups 4.*lanes 2.*newest 3/, empty);
  assert.equal(read(quietReceipts), '{"backup":"earlier"}\n');
  put(quietFile(4), 'same');
  const quietDry = clean('--dry-run', quiet);
  assert.match(quietDry, /ship checkout skipped: .*old_pilot.*no repo/, quietDry);
  assert.match(quietDry, /lane backup rotation for build_b: candidates in this pass 1/, quietDry);
  assert.match(quietDry, /lane backup rotation skipped for build: candidates 0.*newest 3/, quietDry);
  assert.match(quietDry, /would rotate backup build_b_20261201/, quietDry);
  assert.equal(read(quietReceipts), '{"backup":"earlier"}\n');
  const rotated = clean('--low-space', { ...quiet, PC_TEST_NOW: '2026-12-13T14:00:00Z' });
  assert.match(rotated, /rotated out backup build_b_20261201.*disk free before \d+ bytes, after \d+ bytes/, rotated);
  assert.equal(read(quietReceipts).trim().split('\n').length, 2);
  assert(!fs.existsSync(quietFile(1)));
  for (const n of [2, 3, 4]) assert.equal(read(quietFile(n)), 'same');
  git('init', '-q', '-b', 'main', seed);
  const manifest = 'godot/assets/ships/manifest.json';
  put(path.join(seed, manifest), 'original\n');
  put(path.join(seed, 'godot/a.import'), 'original\n');
  put(path.join(seed, 'real.txt'), 'real\n');
  put(path.join(seed, '.gitignore'), '.godot/\n*.ignored\n');
  const historic = Buffer.from([0, 255, 42, 13, 10]);
  put(path.join(seed, 'previous.bin'), historic);
  const bat = 'echo one\necho two\n';
  const tree = {
    'tools/pc/old.bat': Buffer.from(bat.replace(/\n/g, '\r\n')),
    'tools/pc/older.CMD': Buffer.from('echo cmd\r\n'),
    'tools/pc/old data.bin': Buffer.concat([Buffer.alloc(80000, 255), historic]),
    'tools/empty': Buffer.alloc(0)
  };
  for (const [rel, bytes] of Object.entries(tree)) {
    put(path.join(seed, rel), /\.(bat|cmd)$/i.test(rel) ? bytes.toString().replace(/\r\n/g, '\n') : bytes);
  }
  put(path.join(seed, 'tools/old.bin'), historic);
  put(path.join(seed, 'tools/old.bat'), bat);
  put(path.join(seed, 'tools/pc/work_issue.bat'), 'echo work\n');
  git('-C', seed, 'add', '.');
  git('-C', seed, 'commit', '-qm', 'first');
  const first = git('-C', seed, 'rev-parse', 'HEAD');
  git('-C', seed, 'rm', '-qr', 'tools');
  git('-C', seed, 'commit', '-qm', 'tip without the old tools');
  git('clone', '-q', '--bare', seed, origin);
  git('clone', '-q', '--mirror', origin, mirror);
  const good = job('pilot_alpha');
  git('-C', good, 'switch', '-q', '-C', 'shipjob', first);
  put(path.join(good, manifest), 'staged\n');
  git('-C', good, 'add', manifest);
  put(path.join(good, manifest), 'generated\n');
  put(path.join(good, 'godot/a.import'), 'imported\n');
  put(path.join(good, 'godot/.godot/imported/x.ctex'), 'rebuildable');
  const replaced = '.stage7-replaced-old/previous/model.ignored';
  put(path.join(good, 'godot', replaced), historic);
  put(path.join(root, 'wait_idle.ps1'), good);
  job('opus3773pilot', null, 'done FAILED: stage 7\nall done\n');
  job('too_young', /72 hours/, 'PASS\n', 11);
  job('at_limit', /72 hours/, 'FAIL\n', 10);
  job('no_result', /no final ship verdict/, 'step PASS\n');
  job('restarted', /no final ship verdict/, 'done PASS\nall done\nstart ship code branch\n');
  for (const [i, queue] of ['queue', 'queue/running', 'queue_b', 'queue_b/running'].entries()) {
    const queued = job('queued_' + i, /queue bat/);
    put(path.join(root, queue, 'hold.bat'), 'call "' + queued + '"');
  }
  const waiting = job('ship_waiting', /live waiter/);
  const waiter = put(path.join(root, 'board/waiters/wait_live.ps1'), waiting);
  const busy = job('in_use', /running process/);
  env.PC_TEST_COMMAND_LINES = '145 powershell -File "' + waiter + '"\n146 git -C "' + busy + '" status';
  const local = job('private_head', /not confirmed on GitHub/);
  git('-C', local, 'commit', '-q', '--allow-empty', '-m', 'local');
  const reflog = job('private_log', /not confirmed on GitHub/);
  git('-C', reflog, 'commit', '-q', '--allow-empty', '-m', 'unpublished');
  git('-C', reflog, 'reset', '--soft', 'HEAD^');
  const stash = job('stashed', /stash/);
  put(path.join(stash, 'real.txt'), 'unsaved');
  git('-C', stash, 'stash', '-q');
  const worktree = job('shared_tree', /worktree/);
  git('-C', worktree, 'worktree', 'add', '-q', '--detach', path.join(fixture, 'linked'));
  const other = job('other_branch', /branch shipjob/);
  git('-C', other, 'switch', '-q', 'main');
  put(path.join(job('tracked', /tracked change/), 'real.txt'), 'edit');
  put(path.join(job('unknown', /unknown untracked/), 'notes.txt'), 'notes');
  put(path.join(job('ignored', /unknown untracked/), 'notes.ignored'), 'notes');
  const hidden = job('hidden', /hidden, sparse/);
  git('-C', hidden, 'update-index', '--assume-unchanged', 'real.txt');
  put(path.join(hidden, 'real.txt'), 'hidden edit');
  const linked = job('junction', /linked path/);
  fs.symlinkSync(seed, path.join(linked, 'external'), process.platform === 'win32' ? 'junction' : 'dir');
  const collision = job('collision', /existing ship save/);
  const previous = put(path.join(root, 'board/saved_20261213/collision/HEAD.txt'), 'old proof');
  put(path.join(collision, 'godot', replaced), historic);
  const kept = job('listed', /keep list/);
  const backup = (lane, n) => path.join(root, 'runner_backups', lane + '_2026120' + n + '_123456');
  const receipts = path.join(root, 'runner_backups/rotated_backups.jsonl');
  const rotatedStamps = path.join(root, 'runner_backups/rotated_stamps');
  const savedStamp = dir => path.join(rotatedStamps, path.basename(dir) + '.tools_version.json');
  const candidate = n => backup('build_e', n);
  for (const [rel, bytes] of Object.entries(tree)) put(path.join(candidate(1), rel), bytes);
  put(path.join(candidate(2), 'old.bin'), historic); // Outside tools, even though the bytes are on main.
  put(path.join(candidate(3), 'tools/pc/old.bat'), 'echo one\r\necho two\n');
  put(path.join(candidate(4), 'tools/Old.bin'), historic); // Git paths are case sensitive.
  const loose = put(path.join(candidate(5), 'tools/loose'), 'only a loose object');
  git('--git-dir=' + mirror, 'hash-object', '-w', '--no-filters', loose);
  put(path.join(candidate(6), 'tools/old.bin'), historic);
  put(path.join(candidate(6), 'tools/unknown'), 'unpublished');
  put(path.join(backup('work217', 1), 'tools/work_issue.bat'), 'echo work\r\n');
  for (const n of [7, 8, 9]) {
    put(path.join(candidate(n), 'tools/retained'), 'keep');
    put(path.join(backup('work217', n), 'tools/retained'), 'keep');
  }
  put(path.join(root, 'lane_tools_source', 'a'.repeat(40), 'historic'), 'saved');
  put(path.join(backup('build_d', 4), 'tools/historic'), 'saved');
  for (const lane of ['build', 'build_d']) {
    put(path.join(root, lane, 'tools/current'), 'live');
    for (let i = 1; i <= 7; i++) put(path.join(backup(lane, i), 'tools/current'), 'live');
    put(path.join(backup(lane, 1), 'tools/old.bin'), historic);
    put(path.join(backup(lane, 2), 'tools/unique'), 'only here');
    put(path.join(backup(lane, 2), 'extra'), 'also unique');
  }
  const stamped = n => backup('build_g', n);
  const version = '1234abcdef56';
  const stamp = (files, overrides = {}) => JSON.stringify({ version, files, runnerHashes: 'fixture hashes', ...overrides });
  const batHash = sha256(tree['tools/pc/old.bat']);
  const validStamp = '\uFEFF' + stamp({ 'OLD.bat': batHash.toLowerCase(), current: sha256('live') }) + '\r\n';
  const stampCases = new Map([
    [1, [validStamp]],
    [2, [stamp({ 'old.bat': batHash, current: sha256('live'), missing: sha256('missing') }), /missing \(missing\)/]],
    [3, [stamp({ 'old.bat': batHash }), /current \(unexpected\)/]],
    [4, [stamp({ 'old.bat': sha256('changed'), current: sha256('live') }), /old\.bat \(changed\)/i]],
    [5, ['{ malformed', /invalid lane stamp/]],
    [6, [stamp({ current: 'oops' }), /invalid lane stamp hash/]],
    [7, [stamp({ 'old.bat': batHash, current: sha256('live') }, { runnerHashes: '' }), /invalid lane stamp/]]
  ]);
  put(path.join(root, 'build_g/tools/current'), 'live');
  for (const [n, [record]] of stampCases) {
    put(path.join(stamped(n), 'tools/old.bat'), tree['tools/pc/old.bat']);
    put(path.join(stamped(n), 'tools/current'), 'live');
    put(path.join(stamped(n), 'tools/tools_version.json'), record);
  }
  // A list of matching hashes may prove the stamp, while a separately unproved file keeps the backup.
  put(path.join(stamped(8), 'tools/unique'), 'never published');
  put(path.join(stamped(8), 'tools/tools_version.json'), stamp({ unique: sha256('never published') }));
  for (const n of [9, 10, 11]) {
    put(path.join(root, 'runner_backups', `build_g_202612${String(n).padStart(2, '0')}_123456`, 'tools/retained'), 'keep');
  }
  const blockedStamp = n => backup('build_h', n);
  const copyOnlyStamp = stamp({ current: sha256('live') });
  for (let n = 1; n <= 5; n++) put(path.join(blockedStamp(n), 'tools/current'), 'live');
  for (const n of [1, 2]) put(path.join(blockedStamp(n), 'tools/tools_version.json'), copyOnlyStamp);
  put(path.join(root, 'janitor_keep.txt'), [kept, backup('build_d', 3)].join('\n'));
  const saved = path.join(root, 'board/saved_20261213/pilot_alpha');
  const unreadable = clean('--dry-run', { PC_TEST_PROCESS_LIST_UNREADABLE: '1' });
  assert.match(unreadable, /kept .*pilot_alpha.*running processes could not be checked/, unreadable);
  const dry = clean('--dry-run');
  assert.match(dry, /would remove .*pilot_alpha.*ship checkout/, dry);
  assert.match(dry, /kept .*collision.*existing ship save/, dry);
  assert.match(dry, /would rotate backup build_d_20261201/, dry);
  assert.match(dry, /would rotate backup build_e_20261201/, dry);
  assert.match(dry, /would rotate backup build_g_20261201/, dry);
  assert(dry.includes(`would save lane stamp ${savedStamp(stamped(1))}`), dry);
  assert.equal((dry.match(/^would save lane stamp /gm) || []).length, 3, dry);
  assert(!fs.existsSync(rotatedStamps), 'dry run leaves the stamp store absent');
  assert.equal((dry.match(/backup history index [\d.,]+ s/g) || []).length, 1, dry);
  assert.match(dry, /backup timing build_e_20261201_123456: hashing [\d.,]+ s, read-back [\d.,]+ s\r?$/m);
  assert.doesNotMatch(dry, /backup timing .*delete/);
  assert(!fs.existsSync(receipts) && fs.existsSync(candidate(1)));
  assert(!fs.existsSync(saved) && fs.existsSync(path.join(good, 'godot', replaced)) && fs.existsSync(backup('build', 1)));
  const mismatchedBytes = 'earlier stamp bytes';
  put(savedStamp(blockedStamp(1)), mismatchedBytes);
  fs.mkdirSync(savedStamp(blockedStamp(2)));
  const trace = path.join(temp, 'git-trace.jsonl');
  const log = clean('--low-space', { GIT_TRACE2_EVENT: trace });
  const commands = read(trace).trim().split('\n').map(line => JSON.parse(line)).filter(e => e.event === 'start');
  const count = arg => commands.filter(e => e.argv.includes(arg)).length;
  assert.equal(count('--full-history'), 1, 'one main path index across all lanes');
  assert.equal(count('--stdin-paths'), 12, 'one hash batch per backup needing the mirror');
  assert.equal(count('--batch'), 5, 'one restore batch per mirror-backed rotation');
  for (const { home, repo, hold, receipt, result } of jobs.values()) {
    const decision = log.split(/\r?\n/).find(line => line.includes(repo + ' (ship checkout'));
    assert(decision, log);
    assert.equal(fs.existsSync(repo), !!hold, decision);
    assert.match(decision, hold || /^removed /);
    assert.equal(read(receipt), result);
    assert.equal(read(path.join(home, 'ship_job_running.bat')), 'rem original');
    assert.equal(read(path.join(home, 'out_before_1/still.png')), 'old');
    assert.equal(read(path.join(home, 'out/still.png')), 'new');
  }
  assert.equal(read(path.join(saved, 'HEAD.txt')).trim(), first);
  assert.equal(read(previous), 'old proof');
  assert.deepEqual(fs.readFileSync(path.join(collision, 'godot', replaced)), historic);
  assert.match(read(path.join(saved, 'status.txt')), /MM godot\/assets\/ships\/manifest.json/);
  assert.deepEqual(fs.readFileSync(path.join(saved, 'stage7_replaced', replaced)), historic);
  git('-C', seed, 'apply', path.join(saved, 'generated.patch'));
  git('-C', seed, 'apply', '--cached', path.join(saved, 'staged.patch'));
  assert.equal(read(path.join(seed, manifest)), 'generated\n');
  assert.equal(read(path.join(seed, 'godot/a.import')), 'imported\n');
  assert.equal(git('-C', seed, 'show', ':' + manifest), 'staged');
  for (const lane of ['build', 'build_d']) {
    for (let i = 1; i <= 7; i++) {
      assert.equal(fs.existsSync(backup(lane, i)), i === 2 || (i === 3 && lane === 'build_d') || i >= 5, log);
    }
  }
  assert.match(log, /rotated out backup build_20261201_123456 .*1 by mirror blob/);
  assert.match(log, /backup timing build_20261201_123456: hashing [\d.,]+ s, read-back [\d.,]+ s, delete [\d.,]+ s/);
  assert.match(log, /rotated out backup build_d_20261201_123456 .*disk free before \d+ bytes, after \d+ bytes/);
  assert.match(log, /kept backup build_d_20261202_123456.*2 files found nowhere else/);
  for (let n = 1; n <= 9; n++) assert.equal(fs.existsSync(candidate(n)), n !== 1, log);
  assert.deepEqual(fs.readFileSync(path.join(candidate(6), 'tools/old.bin')), historic);
  assert.match(log, /kept backup build_e_20261206.*1 files found nowhere else/);
  const rows = read(receipts).trim().split('\n').map(line => JSON.parse(line));
  assert.equal(rows.length, 8, log);
  const receiptFor = dir => rows.find(r => r.backup === path.basename(dir));
  assert.equal(receiptFor(backup('build', 4)).files[0].proof, 'copy');
  assert.equal(receiptFor(backup('build_d', 4)).files.find(f => f.rel === 'tools/historic').proof, 'snapshot');
  assert.equal(receiptFor(backup('work217', 1)).files[0].repoPath, 'tools/pc/work_issue.bat');
  assert(!fs.existsSync(stamped(1)), log);
  const stampFiles = receiptFor(stamped(1)).files;
  assert.deepEqual(stampFiles.find(f => f.proof === 'lane stamp'), {
    rel: 'tools/tools_version.json', sha256: sha256(validStamp), proof: 'lane stamp', version, fileCount: 2,
    savedPath: savedStamp(stamped(1))
  });
  assert.equal(stampFiles.find(f => f.rel === 'tools/current').proof, 'copy');
  assert.equal(stampFiles.find(f => f.rel === 'tools/old.bat').proof, 'mirror');
  const restoredLane = path.join(fixture, 'restored-lane');
  for (const file of stampFiles) {
    const bytes = file.proof === 'mirror' ? restoreMirror(file) :
      fs.readFileSync(file.proof === 'lane stamp' ? file.savedPath : path.join(root, 'build_g', file.rel));
    assert.equal(sha256(bytes), file.sha256);
    put(path.join(restoredLane, file.rel), bytes);
  }
  const restoredStamp = read(path.join(restoredLane, 'tools/tools_version.json'));
  assert.equal(restoredStamp, validStamp);
  put(path.join(restoredLane, 'runner_hashes.txt'), JSON.parse(restoredStamp.trim()).runnerHashes + '\r\n');
  const verifyStamp = put(path.join(fixture, 'verify-stamp.ps1'), `
$ErrorActionPreference = 'Stop'
$ast = [System.Management.Automation.Language.Parser]::ParseFile($env:CODEX_RUNNER_FILE, [ref]$null, [ref]$null)
foreach ($name in @('Get-CodexToolFiles', 'Assert-CodexToolsVersion')) {
  $definition = $ast.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name }, $false)
  . ([scriptblock]::Create($definition.Extent.Text))
}
Assert-CodexToolsVersion $env:RESTORED_TOOLS
`);
  assert.equal(run(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', verifyStamp], {
    CODEX_RUNNER_FILE: path.join(path.dirname(janitor), 'codex_issue.ps1'), RESTORED_TOOLS: path.join(restoredLane, 'tools')
  }).trim(), version);
  for (const [n, reason] of [[1, 'SHA-256 mismatch'], [2, 'saved path is not a file']]) {
    const dir = blockedStamp(n);
    assert(log.includes(`kept backup ${path.basename(dir)}: could not save its lane stamp (${reason})`), log);
    assert.equal(read(path.join(dir, 'tools/tools_version.json')), copyOnlyStamp);
    assert.equal(read(path.join(dir, 'tools/current')), 'live');
    assert.equal(receiptFor(dir), undefined);
  }
  assert.equal(read(savedStamp(blockedStamp(1))), mismatchedBytes);
  for (const [n, [record, reason]] of stampCases) {
    if (!reason) continue;
    const decision = log.split(/\r?\n/).find(line => line.startsWith(`kept backup ${path.basename(stamped(n))}:`));
    assert.match(decision || '', reason, log);
    if (n <= 4) assert.match(decision, /lane stamp does not match its files/);
    assert.equal(read(path.join(stamped(n), 'tools/tools_version.json')), record);
  }
  assert.match(log, /kept backup build_g_20261208_123456: it holds 1 files found nowhere else/);
  assert(fs.existsSync(stamped(8)));
  const receipt = receiptFor(candidate(1));
  assert(Number.isFinite(Date.parse(receipt.time)));
  assert.deepEqual(receipt.files.map(f => f.rel).sort(), Object.keys(tree).sort());
  for (const file of receipt.files) {
    assert.equal(file.proof, 'mirror');
    assert.equal(file.commit, first);
    assert.equal(file.repoPath, file.rel);
    assert.equal(git('--git-dir=' + mirror, 'rev-parse', file.commit + ':' + file.repoPath), file.blob);
    assert.equal(file.transform, /\.(bat|cmd)$/i.test(file.rel) ? 'lf_to_crlf' : 'none');
    const bytes = restoreMirror(file);
    const restored = put(path.join(fixture, 'restored', file.rel), bytes);
    assert.equal(sha256(fs.readFileSync(restored)), file.sha256);
    assert.equal(file.sha256, sha256(tree[file.rel]));
  }
  assert.match(log, /free space before: \d+ bytes/);
  assert.match(log, /free space after: \d+ bytes/);
  // Simulate a bad restore by replaying a real CRLF receipt without its transform.
  const replay = put(path.join(fixture, 'replay.ps1'), `
. $env:REFRESH -Build build_e -BackupLibrary
$file = ConvertFrom-Json -InputObject $env:RECORDED_FILE
Assert-BackupRestore $env:PC_TEST_MIRROR @($file)
$file.transform = 'none'
try { Assert-BackupRestore $env:PC_TEST_MIRROR @($file) }
catch {
  if ($_.Exception.Message -like 'restore mismatch for *') { exit 0 }
  throw
}
throw 'accepted the wrong restore bytes'
`);
  run(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', replay], {
    REFRESH: path.join(path.dirname(janitor), 'lane_tools_refresh.ps1'),
    RECORDED_FILE: JSON.stringify(receipt.files.find(f => f.rel.endsWith('.bat')))
  });
  // Drive the real janitor and resume file through a capped pass. Only the clock and the slow hash are simulated.
  const timedProfile = path.join(fixture, 'timed-profile');
  const timedRoot = path.join(timedProfile, 'Downloads', 'voidsworn_test');
  const timedTools = path.join(fixture, 'timed-tools');
  const timedJanitor = path.join(timedTools, 'janitor.ps1');
  const timedRefresh = path.join(timedTools, 'lane_tools_refresh.ps1');
  const resumeFile = path.join(timedRoot, 'janitor_resume.txt');
  const timedName = (lane, n) => `${lane}_2026120${n}_123456`;
  for (const lane of ['build_h', 'build_i']) {
    for (let n = 1; n <= 6; n++) {
      const name = timedName(lane, n);
      put(path.join(timedRoot, 'runner_backups', name, 'local'), name);
    }
  }
  fs.cpSync(path.dirname(janitor), timedTools, { recursive: true });
  function instrument(file, find, newText) {
    const source = read(file);
    assert.equal(source.split(find).length, 2, `expected one hook in ${file}`);
    put(file, source.replace(find, newText));
  }
  instrument(timedJanitor, '$script:clock = [Diagnostics.Stopwatch]::StartNew()',
    '$script:clock = [pscustomobject]@{ Elapsed = [TimeSpan]::FromSeconds(2) }');
  for (const [call, stage] of [
    ['Invoke-FinishedOutputCleanup $dryRun $capSeconds', 'finished outputs'],
    ['Invoke-RelayStageCleanup $dryRun $capSeconds', 'relay stage'],
    ['if ($deepRun) { Invoke-DeepCleanup $dryRun $mirror ([int]($capSeconds * 0.72)) }', 'deep folders']
  ]) {
    instrument(timedJanitor, call, `${call}\n  Log "time: ${stage} done at $([int]$script:clock.Elapsed.TotalSeconds) s"`);
  }
  instrument(timedRefresh, 'function Get-BackupFileKeys([string]$Directory) {', `function Get-BackupFileKeys([string]$Directory) {
  if ((Split-Path -Leaf $Directory) -eq $env:FIX_SLOW_BACKUP) {
    Write-Step 'fixture: slow backup hash'
    $script:clock.Elapsed = [TimeSpan]::FromSeconds(301)
  }`);
  const timed = (mode, hour, slow, cap = '300') => run(shell,
    ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', timedJanitor, mode], {
      USERPROFILE: timedProfile, PC_TEST_NOW: `2026-12-13T${hour}:00:00Z`, PC_JANITOR_CAP_SECONDS: cap, FIX_SLOW_BACKUP: slow
    });
  const h1 = timedName('build_h', 1), h2 = timedName('build_h', 2), h3 = timedName('build_h', 3);
  const i1 = timedName('build_i', 1), i2 = timedName('build_i', 2), i3 = timedName('build_i', 3);
  const backupDecisions = output => [...output.matchAll(/^kept backup (build_[hi]_\d{8}_\d{6}):/gm)].map(match => match[1]);
  const firstPass = timed('--low-space', '12', h3);
  assert.match(firstPass, /lane backup rotation stopped: time cap of 300 s.*candidates 6/, firstPass);
  const slowAt = firstPass.indexOf('fixture: slow backup hash');
  assert(slowAt >= 0, firstPass);
  for (const [stage, cap] of [
    ['finished outputs', 300], ['relay stage', 300], ['Neon worktrees', 135], ['deep folders', 216],
    ['lanes and runner records', 75], ['TEMP folders', 180], ['job folders', 300], ['abandoned ship checkouts', 300]
  ]) {
    const done = new RegExp(`time: ${stage} done at (\\d+) s`).exec(firstPass);
    assert(done && done.index < slowAt && Number(done[1]) < cap, firstPass);
  }
  assert.deepEqual(backupDecisions(firstPass), [h3]);
  const stopped = name => `time cap: stopped the backup folders at ${name} after 301 s (cap 300 s); the next run starts there`;
  assert(firstPass.includes(stopped(h2)), firstPass);
  assert.equal(read(resumeFile).trim(), `backup ${h2}`);
  const preview = timed('--dry-run', '13', h2);
  assert.deepEqual(backupDecisions(preview), [h2]);
  assert(preview.includes(stopped(h1)), preview);
  assert.equal(read(resumeFile).trim(), `backup ${h2}`, 'dry run does not advance the cursor');
  const nextPass = timed('--low-space', '13', h2);
  assert.deepEqual(backupDecisions(nextPass), [h2]);
  assert(nextPass.includes(stopped(h1)), nextPass);
  assert.equal(read(resumeFile).trim(), `backup ${h1}`);
  const wrap = timed('--low-space', '14', '');
  assert.deepEqual(backupDecisions(wrap), [h1, i3, i2, i1, h3, h2]);
  assert(!fs.existsSync(resumeFile), wrap);

  // A stop after the older passes still gives each checkout a reason and counts the backups.
  for (const name of ['pilot_one', 'pilot_two']) {
    put(path.join(timedRoot, name, 'ship_job_running.bat'), 'finished');
    put(path.join(timedRoot, name, 'repo/keep'), 'untouched');
  }
  instrument(timedJanitor, 'Clear-AbandonedShipCheckouts $dryRun $mirror $capSeconds', `
  if ($env:FIX_HOLD -eq 'target') { $env:PC_TEST_SPACE_FREE_MB = '500000' }
  if ($env:FIX_HOLD -eq 'lock') {
    $held = [IO.File]::Open((Join-Path $root 'lane_tools_refresh.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
  }
  Clear-AbandonedShipCheckouts $dryRun $mirror $capSeconds`);
  const heldRun = (hold, hour, cap = '300') => run(shell,
    ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', timedJanitor, '--low-space'], {
      USERPROFILE: timedProfile, PC_TEST_NOW: `2026-12-13T${hour}:00:00Z`, PC_JANITOR_CAP_SECONDS: cap, FIX_HOLD: hold
    });
  const target = heldRun('target', '15');
  const capped = heldRun('cap', '16', '1');
  const locked = heldRun('lock', '17');
  assert.match(locked, /lane backup rotation stopped: lane_tools_refresh\.lock unavailable.*candidates 6/, locked);
  assert.deepEqual(backupDecisions(locked), []);
  put(path.join(timedRoot, 'gpu_go.txt'), 'GPU not cleared: paused by the Board');
  const paused = timed('--dry-run', '18', '');
  for (const [report, reason] of [[target, 'free space meets target'], [capped, 'time cap'], [paused, 'PC pause']]) {
    assert.match(report, new RegExp(`lane backup rotation stopped: ${reason}.*candidates 6`), report);
    for (const name of ['pilot_one', 'pilot_two']) {
      assert.match(report, new RegExp(`kept .*${name}.*ship checkout: ${reason}`), report);
      assert.equal(read(path.join(timedRoot, name, 'repo/keep')), 'untouched');
    }
    assert.deepEqual(backupDecisions(report), []);
  }
  put(path.join(timedRoot, 'gpu_go.txt'), 'GPU cleared');

  // Stand in for two sandbox accounts without changing any ownership or ACLs.
  const blocked = path.join(temp, 'voidsworn_report');
  put(path.join(blocked, 'small/data'), 'abc');
  put(path.join(blocked, 'large/nested/data'), 'a'.repeat(321));
  put(path.join(blocked, 'middle/data'), 'b'.repeat(70));
  fs.symlinkSync(seed, path.join(blocked, 'small/link'), process.platform === 'win32' ? 'junction' : 'dir');
  instrument(timedJanitor, '$trigger = $args[0]', `
function Get-FolderOwner($directory) {
  if ($directory.Name -in @('small','large')) { return 'sandbox-a' }
  if ($directory.Name -eq 'middle') { return 'sandbox-b' }
  return ''
}
function Test-FolderCleanupAccess { return $false }
$trigger = $args[0]`);
  const owners = process.platform === 'win32'
    ? run(process.env.ComSpec, ['/d', '/c', 'timed-tools\\janitor.bat', '--dry-run'], { USERPROFILE: timedProfile })
    : timed('--dry-run', '19', '');
  assert.match(owners, /owner sandbox-a \(folders 2, listed bytes 324, incomplete sizes 0\)/, owners);
  assert.match(owners, /owner sandbox-b \(folders 1, listed bytes 70/, owners);
  const ranked = owners.split(/\r?\n/).filter(line => /bytes, owner sandbox-/.test(line));
  assert.deepEqual(ranked.map(line => Number(/\((\d+) bytes/.exec(line)[1])), [321, 70, 3], owners);
  assert.match(owners, /space would be freed: 0 bytes.*3 folders another account owns/, owners);
  assert.equal(read(path.join(blocked, 'large/nested/data')), 'a'.repeat(321));

  // Probe the lock inside each step of the real rotation. Only the timed-out cat-file uses a fake Git.
  const probe = backup('build_f', 1);
  put(path.join(probe, 'tools/old.bin'), historic);
  for (const n of [2, 3, 4]) put(path.join(backup('build_f', n), 'tools/new'), 'keep');
  const bin = path.join(fixture, 'fake');
  const fake = put(path.join(bin, 'git.js'), `#!/usr/bin/env node
const child = require('node:child_process').spawn(process.execPath, ['-e', 'setTimeout(() => {}, 20000)'], { stdio: 'inherit' });
require('node:fs').writeFileSync(process.env.FIX_PIDS, process.pid + ' ' + child.pid);
process.stdout.write(Buffer.alloc(100000));
process.stderr.write(Buffer.alloc(100000));
setTimeout(() => {}, 20000);
`);
  if (process.platform === 'win32') put(path.join(bin, 'git.cmd'), '@"' + process.execPath + '" "%~dp0git.js"\r\n');
  else { fs.renameSync(fake, path.join(bin, 'git')); fs.chmodSync(path.join(bin, 'git'), 0o755); }
  const lockProbe = put(path.join(fixture, 'lock.ps1'), `
. $env:REFRESH -Build build_f -BackupLibrary
function Log($line) { Write-Host $line }
function Read-PcFreeBytes { return 0L }
function Add-WouldFree {}
$mirror = $env:PC_TEST_MIRROR
$lockPath = "$mirror.lock"
function Assert-Free($stage) {
  [IO.File]::Open($lockPath, 'OpenOrCreate', 'ReadWrite', 'None').Dispose()
  Write-Host "unlocked $stage"
}
$realGit = (Get-Command Invoke-BackupGit).ScriptBlock
$realKeys = (Get-Command Get-BackupFileKeys).ScriptBlock
function Get-BackupFileKeys($Directory) {
  if ($scenario -eq 'success' -and $Directory -eq $env:FIX_BACKUP) { Assert-Free hash }
  return & $realKeys $Directory
}
function Invoke-BackupGit($Directory, $Arguments, $Lines, $TimeoutSeconds = 120) {
  if ($Arguments -like '*--full-history*') { Assert-Free history }
  if ($Arguments -like '*cat-file*') {
    try { Assert-Free restore; throw 'read-back did not own the lock' }
    catch [IO.IOException] { Write-Host 'locked restore' }
    if ($scenario -eq 'timeout') {
      $savedPath = $env:PATH
      try {
        $env:PATH = $env:FIX_BIN + [IO.Path]::PathSeparator + $savedPath
        return & $realGit $Directory $Arguments $Lines 2
      } finally { $env:PATH = $savedPath }
    }
  }
  return & $realGit $Directory $Arguments $Lines $TimeoutSeconds
}
function Write-BackupReceipt { Assert-Free receipt }
function Remove-Item($LiteralPath, [switch]$Recurse, [switch]$Force) {
  if ($LiteralPath -ne $env:FIX_BACKUP) { throw 'unexpected delete target' }
  Assert-Free delete
}
$scenario = 'timeout'
$cache = @{}
Remove-OldBackups -mirror $mirror -history $cache
Assert-Free timeout
foreach ($id in ([IO.File]::ReadAllText($env:FIX_PIDS) -split ' ')) {
  $p = Get-Process -Id $id -ErrorAction SilentlyContinue
  if ($p -and !$p.WaitForExit(1000)) {
    if ($IsLinux -and (Get-Content -LiteralPath "/proc/$id/stat") -match '\\) Z ') { continue }
    throw "fake Git process $id survived timeout"
  }
}
$scenario = 'busy'
$held = [IO.File]::Open($lockPath, 'Open', 'ReadWrite', 'None')
try {
  $elapsed = [Diagnostics.Stopwatch]::StartNew()
  Remove-OldBackups -mirror $mirror -history $cache
  if ($elapsed.Elapsed.TotalSeconds -lt 30 -or $elapsed.Elapsed.TotalSeconds -gt 40) { throw 'wrong lock deadline' }
} finally { $held.Dispose() }
$scenario = 'success'
Remove-OldBackups -mirror $mirror
`);
  const scratch = fs.readdirSync(temp).sort();
  const checks = run(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', lockProbe], {
    REFRESH: path.join(path.dirname(janitor), 'lane_tools_refresh.ps1'),
    FIX_PIDS: path.join(temp, 'pids'), FIX_BIN: bin, FIX_BACKUP: probe
  });
  assert.match(checks, /kept backup build_f_20261201_123456: git timed out after 2 s \(--git-dir=\. cat-file --batch\)/);
  assert.match(checks, /kept backup build_f_20261201_123456: mirror lock busy after 30 s/);
  assert.equal((checks.match(/unlocked history/g) || []).length, 2, checks);
  assert.equal((checks.match(/unlocked hash/g) || []).length, 2, checks);
  assert.equal((checks.match(/locked restore/g) || []).length, 2, checks);
  for (const stage of ['receipt', 'delete']) assert.equal(checks.split('unlocked ' + stage).length, 2, checks);
  assert.deepEqual(fs.readFileSync(path.join(probe, 'tools/old.bin')), historic);
  assert.deepEqual(fs.readdirSync(temp).filter(name => name !== 'pids').sort(), scratch, checks);
  console.log('PASS #3773 ship checkout, patch restoration, stage 7 recovery, activity and history holds, batched rotation, receipt replay, Codex lane restore, stamp copy holds and dry run, cleanup order and backup resume, disk report, Git tree timeout and lock scope');
} finally { removeTestDir(fixture); }
