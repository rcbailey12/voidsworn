'use strict';
// Issue 3507: isolated TEMP fixture tests for relay_stage_* proof and cleanup on voidsworn-relay-2.
// Runs ONLY on isolated TEMP fixtures with PC_RUNNER_TEST=1; never touches live voidsworn_test.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { removeTestDir } = require('./test_teardown');

const shell = process.platform === 'win32' ? 'powershell.exe' : 'pwsh';
if (spawnSync(shell, ['-NoProfile', '-Command', 'exit 0']).status !== 0) {
  console.log('SKIP janitor_relay_stage_tests: PowerShell is unavailable');
  process.exit(0);
}

const repoRoot = path.resolve(__dirname, '../../..');
const tools = path.join(repoRoot, 'tools', 'pc');
const janitor = path.join(tools, 'janitor.ps1');
const runnerCommon = path.join(tools, 'runner_common.ps1');

const fixture = fs.mkdtempSync(path.join(os.tmpdir(), 'j3507-'));
const temp = path.join(fixture, 'scratch');
fs.mkdirSync(temp, { recursive: true });

const baseEnv = {
  ...process.env,
  PC_RUNNER_TEST: '1',
  PC_RUN_TEMP: temp,
  PC_TEST_JANITOR_TEMP_BASE: fixture,
  PC_RUN_SCRATCH: '',
  PC_TEST_GIT: '',
  PC_TEST_SPACE_FREE_MB: String(40 * 1024),
  PC_TEST_COMMAND_LINES: 'fixture',
  GIT_AUTHOR_NAME: 'Fixture',
  GIT_AUTHOR_EMAIL: 'f@example.invalid',
  GIT_COMMITTER_NAME: 'Fixture',
  GIT_COMMITTER_EMAIL: 'f@example.invalid',
};

function runRaw(exe, args, extra = {}) {
  return spawnSync(exe, args, {
    env: { ...baseEnv, ...extra },
    cwd: fixture,
    encoding: 'utf8',
    timeout: 180000,
    windowsHide: true,
  });
}

function run(exe, args, extra = {}) {
  const r = runRaw(exe, args, extra);
  assert.equal(r.status, 0, `${exe} ${args.join(' ')}: ${r.error ?? ''}\n${r.stderr}\n${r.stdout}`);
  return r.stdout;
}

const git = (...args) => run('git', ['-c', 'core.longpaths=true', ...args]).trim();
const ps = (script, args = [], extra = {}) =>
  run(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', script, ...args], extra);

function put(file, content) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, content);
  return file;
}

const exists = p => fs.existsSync(p);
const decision = (log, target) => log.split(/\r?\n/).find(line => line.includes(target + ' (')) || '';
const sleepMs = ms => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);

function makeFixtureWorld(name) {
  const profile = path.join(fixture, name);
  const pc = path.join(profile, 'Downloads', 'voidsworn_test');
  const codeWork = path.join(fixture, `${name}-code`);
  const codeOrigin = path.join(fixture, `${name}-origin.git`);
  const codeMirror = path.join(pc, 'repo-mirror.git');
  const relay2Origin = path.join(fixture, `${name}-relay2.git`);
  const relay2Mirror = path.join(pc, 'relay2-mirror.git');
  fs.mkdirSync(pc, { recursive: true });

  git('init', '-q', '-b', 'main', codeWork);
  put(path.join(codeWork, 'README.md'), 'fixture code repo\n');
  git('-C', codeWork, 'add', '.');
  git('-C', codeWork, 'commit', '-qm', 'init');
  git('clone', '-q', '--mirror', codeWork, codeOrigin);
  git('clone', '-q', '--mirror', codeOrigin, codeMirror);

  git('init', '-q', '--bare', relay2Origin);
  git('--git-dir', relay2Origin, 'config', 'uploadpack.allowFilter', 'true');
  git('init', '-q', '--bare', relay2Mirror);
  git('--git-dir', relay2Mirror, 'remote', 'add', '--mirror=fetch', 'origin', relay2Origin);

  const stageWork = path.join(fixture, `${name}-stagework`);
  git('init', '-q', '-b', 'seed', stageWork);

  function pushRelay2Branch(branchName, leaf, filesMap, { mirror = true } = {}) {
    // Build a clean tree on branchName containing leaf/<rel> for every entry in filesMap.
    const work = path.join(fixture, `${name}-w-${branchName}-${Math.random().toString(16).slice(2, 8)}`);
    git('init', '-q', '-b', branchName, work);
    for (const [rel, data] of Object.entries(filesMap)) {
      put(path.join(work, leaf, rel), data);
    }
    git('-C', work, 'add', '.');
    git('-C', work, 'commit', '-qm', `relay ${branchName} ${leaf}`);
    const sha = git('-C', work, 'rev-parse', 'HEAD');
    git('-C', work, 'push', '-q', '--force', relay2Origin, `HEAD:refs/heads/${branchName}`);
    if (mirror) {
      git('--git-dir', relay2Mirror, 'fetch', '-q', 'origin', `refs/heads/${branchName}:refs/heads/${branchName}`);
    }
    return sha;
  }

  function writeStagePacket(stageName, packetName, filesMap) {
    const dir = packetName ? path.join(pc, stageName, packetName) : path.join(pc, stageName);
    fs.mkdirSync(dir, { recursive: true });
    for (const [rel, data] of Object.entries(filesMap)) {
      put(path.join(dir, rel), data);
    }
    return dir;
  }

  const opts = {
    USERPROFILE: profile,
    PC_TEST_MIRROR: codeMirror,
    PC_TEST_SOURCE: codeOrigin,
    PC_TEST_RELAY2_SOURCE: relay2Origin,
    PC_TEST_JANITOR_NOW: '2026-12-09T16:00:00Z',
  };

  return { profile, pc, codeOrigin, codeMirror, relay2Origin, relay2Mirror, pushRelay2Branch, writeStagePacket, opts };
}

function testCoreRelayStageProof() {
  const w = makeFixtureWorld('core');
  const binPng = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x01, 0x02, 0xff]);

  // 1. Proven exact match (nested dir + binary + empty file + empty subdir) -> packet & stage shell removed.
  const files3507 = {
    'README_pc.md': 'relay stage proof 3507\n',
    'frames/shot_01.png': binPng,
    'empty.txt': '',
  };
  const sha3507 = w.pushRelay2Branch('pc-out-3507r1', 'pilot_20261209_r1', files3507);
  const pkt3507 = w.writeStagePacket('relay_stage_3507', 'pilot_20261209_r1', files3507);
  fs.mkdirSync(path.join(pkt3507, 'empty_sub'), { recursive: true });

  // 2. Proven via blobless relay2-proof.git fetch when relay2-mirror.git lacks the branch (trimmed locally).
  const files3508 = { 'notes.txt': 'trimmed mirror proof\n', 'frames/c26.png': binPng };
  const sha3508 = w.pushRelay2Branch('pc-out-3508r2', 'look_20261209_r2', files3508, { mirror: false });
  const pkt3508 = w.writeStagePacket('relay_stage_3508', 'look_20261209_r2', files3508);

  // 3. Proven cross-named branch (like relay_stage_3317/hexread_* on pc-out-hexread).
  const files3509 = { 'summary.txt': 'cross named branch\n' };
  const sha3509 = w.pushRelay2Branch('pc-out-customhex', 'hexread_20261209_r1', files3509);
  const pkt3509 = w.writeStagePacket('relay_stage_3509', 'hexread_20261209_r1', files3509);

  // 4. Mixed stage folder: one proven packet removed, one changed-file packet kept, stage shell stays.
  const files3510Good = { 'good.txt': 'identical bytes\n' };
  const files3510Bad = { 'data.bin': Buffer.from('original-bytes-3510') };
  w.pushRelay2Branch('pc-out-3510r1', 'pkt_good', files3510Good);
  w.pushRelay2Branch('pc-out-3510r2', 'pkt_changed', files3510Bad);
  const pkt3510Good = w.writeStagePacket('relay_stage_3510', 'pkt_good', files3510Good);
  const pkt3510Bad = w.writeStagePacket('relay_stage_3510', 'pkt_changed', {
    'data.bin': Buffer.from('ORIGINAL-bytes-3510'), // changed bytes
  });

  // 5. Missing branch on voidsworn-relay-2 (even if stale local relay2-mirror.git still has a deleted branch!).
  const files3511 = { 'orphan.txt': 'branch deleted on origin\n' };
  w.pushRelay2Branch('pc-out-3511r1', 'pkt_nobran', files3511, { mirror: true });
  // Delete branch on origin while leaving it in relay2-mirror.git!
  git('--git-dir', w.relay2Origin, 'update-ref', '-d', 'refs/heads/pc-out-3511r1');
  const pkt3511 = w.writeStagePacket('relay_stage_3511', 'pkt_nobran', files3511);

  // 6. Extra local file not present on remote branch -> kept.
  const files3512 = { 'sent.txt': 'on remote\n' };
  w.pushRelay2Branch('pc-out-3512', 'pkt_extra', files3512);
  const pkt3512 = w.writeStagePacket('relay_stage_3512', 'pkt_extra', {
    ...files3512,
    'local_only.png': 'not relayed yet',
  });

  // 7. Empty stage folder and empty packet -> both kept.
  const emptyStage = path.join(w.pc, 'relay_stage_3513');
  fs.mkdirSync(emptyStage, { recursive: true });
  const emptyPkt = path.join(w.pc, 'relay_stage_3514', 'pkt_empty');
  fs.mkdirSync(emptyPkt, { recursive: true });

  // 8. Safety holds on otherwise-proven packets: keep list, active process, queue bat, nested .git, ElevenLabs takes.
  const holdFiles = { 'ok.txt': 'proven bytes\n' };
  w.pushRelay2Branch('pc-out-3515', 'pkt_keep', holdFiles);
  const pktKeep = w.writeStagePacket('relay_stage_3515', 'pkt_keep', holdFiles);
  put(path.join(w.pc, 'janitor_keep.txt'), pktKeep + '\n');

  w.pushRelay2Branch('pc-out-3516', 'pkt_proc', holdFiles);
  const pktProc = w.writeStagePacket('relay_stage_3516', 'pkt_proc', holdFiles);

  w.pushRelay2Branch('pc-out-3517', 'pkt_queue', holdFiles);
  const pktQueue = w.writeStagePacket('relay_stage_3517', 'pkt_queue', holdFiles);
  put(path.join(w.pc, 'queue', 'q_3517.bat'), `rem staging ${pktQueue}\n`);

  w.pushRelay2Branch('pc-out-3518', 'pkt_git', holdFiles);
  const pktGit = w.writeStagePacket('relay_stage_3518', 'pkt_git', holdFiles);
  fs.mkdirSync(path.join(pktGit, '.git'), { recursive: true });

  const takeFiles = { 'receipts.jsonl': '{}\n', 'manifest.jsonl': '{}\n', 'take.wav': 'RIFF' };
  w.pushRelay2Branch('pc-out-3519', 'pkt_takes', takeFiles);
  const pktTakes = w.writeStagePacket('relay_stage_3519', 'pkt_takes', takeFiles);

  // 9. Stale local mirror matches, but remote tip moved to different bytes -> MUST keep!
  const files3520Old = { 'ver.txt': 'v1 bytes\n' };
  w.pushRelay2Branch('pc-out-3520', 'pkt_moved', files3520Old, { mirror: true });
  // Advance remote branch WITHOUT updating relay2-mirror.git.
  w.pushRelay2Branch('pc-out-3520', 'pkt_moved', { 'ver.txt': 'v2 bytes\n' }, { mirror: false });
  const pktMoved = w.writeStagePacket('relay_stage_3520', 'pkt_moved', files3520Old);

  // 10. Flat stage folder (files directly inside relay_stage_3521) -> proven and removed.
  const files3521 = { 'flat.txt': 'flat stage payload\n' };
  w.pushRelay2Branch('pc-out-3521', 'relay_stage_3521', files3521);
  const flatStage = w.writeStagePacket('relay_stage_3521', '', files3521);

  const runOpts = {
    ...w.opts,
    PC_TEST_COMMAND_LINES: `worker "${pktProc}"`,
  };

  // A. Unreadable process list -> fail closed, nothing deleted.
  const unreadableLog = ps(janitor, ['--low-space'], {
    ...runOpts,
    PC_TEST_PROCESS_LIST_UNREADABLE: '1',
    PC_TEST_JANITOR_NOW: '2026-12-09T14:00:00Z',
  });
  assert(exists(pkt3507), 'unreadable process list must keep proven packet\n' + unreadableLog);
  assert.match(decision(unreadableLog, pkt3507), /kept .*running processes could not be checked/);

  // B. Dry run -> previews decisions, deletes NOTHING, does NOT write relay2-proof.git.
  const dryLog = ps(janitor, ['--dry-run'], runOpts);
  assert(!exists(path.join(w.pc, 'relay2-proof.git')), 'dry run must not create relay2-proof.git');
  for (const [p, re] of [
    [pkt3507, new RegExp(`^would remove .*relay stage: 3 files match voidsworn-relay-2 refs/heads/pc-out-3507r1 at ${sha3507}`)],
    [pkt3508, new RegExp(`^would remove .*relay stage: 2 files match voidsworn-relay-2 refs/heads/pc-out-3508r2 at ${sha3508}`)],
    [pkt3509, new RegExp(`^would remove .*relay stage: 1 files match voidsworn-relay-2 refs/heads/pc-out-customhex at ${sha3509}`)],
    [pkt3510Good, /^would remove .*relay stage: 1 files match/],
    [pkt3510Bad, /^would keep .*relay stage: file changed from refs\/heads\/pc-out-3510r2.*data\.bin/],
    [pkt3511, /^would keep .*relay stage: no matching pc-out branch on voidsworn-relay-2 for 3511/],
    [pkt3512, /^would keep .*relay stage: file missing on refs\/heads\/pc-out-3512.*local_only\.png/],
    [emptyStage, /^would keep .*relay stage: empty stage folder/],
    [emptyPkt, /^would keep .*relay stage: no files in relay stage folder to prove/],
    [pktKeep, /^would keep .*relay stage: on the Board keep list/],
    [pktProc, /^would keep .*relay stage: a running process names this folder/],
    [pktQueue, /^would keep .*relay stage: queue bat names this folder/],
    [pktGit, /^would keep .*relay stage: nested Git metadata/],
    [pktTakes, /^would keep .*relay stage: ElevenLabs take folder is kept/],
    [pktMoved, /^would keep .*relay stage: file changed from refs\/heads\/pc-out-3520.*ver\.txt/],
    [flatStage, /^would remove .*relay stage: 1 files match voidsworn-relay-2 refs\/heads\/pc-out-3521/],
  ]) {
    assert(exists(p), `dry run must not delete ${p}`);
    assert.match(decision(dryLog, p), re, `dry run verdict mismatch for ${p}:\n${dryLog}`);
  }

  // C. Live --low-space pass -> removes proven packets + empty shells, keeps all unproven/guarded ones.
  put(path.join(w.pc, 'janitor.lock'), '0 00000000\n');
  const liveLog = ps(janitor, ['--low-space'], runOpts);
  for (const gone of [
    pkt3507, path.join(w.pc, 'relay_stage_3507'),
    pkt3508, path.join(w.pc, 'relay_stage_3508'),
    pkt3509, path.join(w.pc, 'relay_stage_3509'),
    pkt3510Good,
    flatStage,
  ]) {
    assert(!exists(gone), `live --low-space should have removed ${gone}\n${liveLog}`);
  }
  for (const kept of [
    path.join(w.pc, 'relay_stage_3510'), pkt3510Bad,
    pkt3511, pkt3512, emptyStage, emptyPkt,
    pktKeep, pktProc, pktQueue, pktGit, pktTakes, pktMoved,
  ]) {
    assert(exists(kept), `live --low-space must keep ${kept}\n${liveLog}`);
  }
  assert.match(decision(liveLog, pkt3507), /^removed .*relay stage: 3 files match voidsworn-relay-2 refs\/heads\/pc-out-3507r1/);
  assert.match(decision(liveLog, path.join(w.pc, 'relay_stage_3507')), /^removed .*empty stage shell after all packets proved relayed/);
  assert.match(decision(liveLog, pkt3510Bad), /^kept .*relay stage: file changed from refs\/heads\/pc-out-3510r2.*data\.bin/);
  assert.match(decision(liveLog, pkt3511), /^kept .*relay stage: no matching pc-out branch on voidsworn-relay-2 for 3511/);
  assert.match(decision(liveLog, pktMoved), /^kept .*relay stage: file changed from refs\/heads\/pc-out-3520.*ver\.txt/);
  assert.match(liveLog, /cleanup freed - finished relay stage -/, liveLog);

  console.log('PASS #3507 core: proven (mirror, trimmed blobless, cross-branch, flat), missing-branch (incl. stale mirror), changed-file (incl. moved remote tip), extra-file, empty, and safety holds');
}

function testWatcher250GbPass() {
  const w = makeFixtureWorld('watch250');
  const queue = path.join(w.pc, 'queue');
  for (const sub of ['running', 'done', 'failed', 'logs']) fs.mkdirSync(path.join(queue, sub), { recursive: true });
  fs.mkdirSync(path.join(w.pc, 'board'), { recursive: true });

  // Install the real worktree janitor files into fixture tools_live so watcher-low-space runs the real cleaner.
  const version = '350700000001';
  const livePc = path.join(w.pc, 'tools_live', version, 'pc');
  put(path.join(w.pc, 'tools_live', 'current.txt'), `${version}\n`);
  const janitorFiles = [
    'janitor.ps1', 'runner_common.ps1', 'run_timeout.ps1', 'janitor_salvage.ps1', 'janitor_neon.ps1', 'janitor_relay.ps1',
    'relay_cleanup_manifest.ps1', 'janitor_export.ps1', 'janitor_relay_trim.ps1', 'janitor_relay2_retention.ps1',
    'disk_space.ps1', 'facts.json', 'janitor_shared_godot.ps1', 'shared_godot_import.ps1',
    'jobs/slot_payloads.ps1', 'ephemeral.ps1', 'janitor_ephemeral.ps1',
  ];
  for (const rel of janitorFiles) {
    put(path.join(livePc, rel), fs.readFileSync(path.join(tools, rel)));
  }

  const okFiles = { 'report.txt': 'watcher 250gb proven\n' };
  w.pushRelay2Branch('pc-out-3530', 'pkt_ok', okFiles);
  const pktOk = w.writeStagePacket('relay_stage_3530', 'pkt_ok', okFiles);

  w.pushRelay2Branch('pc-out-3531', 'pkt_dirty', { 'report.txt': 'on relay\n' });
  const pktDirty = w.writeStagePacket('relay_stage_3531', 'pkt_dirty', { 'report.txt': 'edited locally\n' });

  put(path.join(w.pc, 'janitor.lock'), '0 00000000\n');
  const findLogs = () => fs.readdirSync(w.pc).filter(f => /^janitor_.*\.txt$/i.test(f));

  // At 251 GB free: watcher must NOT launch janitor.
  ps(runnerCommon, ['watcher-low-space', queue], {
    ...w.opts,
    PC_TEST_SPACE_FREE_MB: String(251 * 1024),
  });
  assert.equal(findLogs().length, 0, '251 GB free must not launch watcher janitor');
  assert(exists(pktOk), '251 GB must leave stage folder untouched');

  // At 249 GB free: watcher launches real janitor.ps1 --low-space, which clears proven stage and keeps changed one.
  ps(runnerCommon, ['watcher-low-space', queue], {
    ...w.opts,
    PC_TEST_SPACE_FREE_MB: String(249 * 1024),
  });
  const deadline = Date.now() + 90000;
  let finishedLog = '';
  while (Date.now() < deadline) {
    const logs = findLogs();
    if (logs.length) {
      const body = fs.readFileSync(path.join(w.pc, logs[0]), 'utf8');
      if (/janitor exited with code \d+/.test(body)) {
        finishedLog = body;
        break;
      }
    }
    sleepMs(150);
  }
  assert(finishedLog, 'watcher 250 GB background janitor did not finish within 90s');
  assert.match(finishedLog, /janitor exited with code 0/, finishedLog);
  assert(!exists(pktOk), '250 GB watcher pass must remove proven relay stage packet\n' + finishedLog);
  assert(!exists(path.join(w.pc, 'relay_stage_3530')), '250 GB watcher pass must remove now-empty stage shell\n' + finishedLog);
  assert(exists(pktDirty), '250 GB watcher pass must keep changed relay stage packet\n' + finishedLog);
  assert.match(decision(finishedLog, pktOk), /^removed .*relay stage: 1 files match voidsworn-relay-2 refs\/heads\/pc-out-3530/);
  assert.match(decision(finishedLog, pktDirty), /^kept .*relay stage: file changed from refs\/heads\/pc-out-3531/);

  console.log('PASS #3507 watcher: 250 GB watcher pass skips at 251 GB, launches real janitor --low-space at 249 GB, removes proven relay stage, keeps changed packet');
}

try {
  testCoreRelayStageProof();
  testWatcher250GbPass();
} finally {
  removeTestDir(fixture);
}
