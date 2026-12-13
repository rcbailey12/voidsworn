'use strict';
const { createHash } = require('node:crypto');
// Issue 3267. The relay_push suite supplies a private TEMP root and bare fixture origins.
function testFinishedAttemptProof({ assert, fs, path, vt, tmp, write, run, git, relaySource, dryJanitor, runScript }) {
  const stamp = 'out_20261207_062216_12671';
  const at = (job, file) => path.join(vt, job, stamp, file);
  const seed = (job) => {
    write(at(job, 'done.txt'), 'PASS\r\n');
    write(at(job, 'status.txt'), 'step capture ok\r\n');
    write(at(job, 'out_render/shot.png'), 'unique picture');
    return at(job, '');
  };
  const verdict = (report, job) => report.split(/\r?\n/).find(row => row.startsWith('relayed results ') && row.includes(at(job, '') + ' ('));
  const relay = (...args) => {
    const result = run(...args);
    assert.equal(result.status, 0, result.out);
  };

  const complete = 'opus3267complete';
  const data = seed(complete);
  const paths = [{ path: 'bakes/world.data', kind: 'bake' }];
  for (const entry of paths) write(at(complete, entry.path), `rebuildable ${entry.kind}`);
  const exclusions = path.join(tmp, 'rebuildable.json');
  write(exclusions, JSON.stringify(paths));
  write(at(complete, 'out_render/slot_leftovers/changes.patch'), 'saved slot patch');
  write(at(complete, 'out_render/slot_leftovers/leftovers.txt'), 'patch inventory');
  relay('3267r2', data, 'results', '-TreePath', 'renamed/packet', '-RebuildableList', exclusions);
  fs.appendFileSync(at(complete, 'status.txt'), 'note: tools_live moved from abcd to ef01 during the job; every step stayed on abcd\r\n' +
    "Ryan's real options unchanged (battle_opts.json, board_look.cfg)\r\ndone PASS\r\nall done Mon 12/07/2026 13:39:15.74\r\n" +
    '[Mon 12/07/2026 14:13:13.83] relay end gpu=none exit=0\r\n');
  assert.match(fs.readFileSync(at(complete, 'relay_receipt.txt'), 'utf8'), /relay2\/pc-out-3267r2 renamed\/packet/);
  const manifest = JSON.parse(git(['--git-dir', relaySource, 'show', 'pc-out-3267r2:renamed/packet/relay_manifest/cleanup-v1.json']));
  assert.equal(manifest.source, `${complete}/${stamp}`);
  assert.deepEqual(manifest.excluded.map(e => e.path).sort(), paths.map(e => e.path).sort());
  assert(manifest.included.includes('out_render/slot_leftovers/changes.patch'));

  const legacy = 'opus3268legacy';
  const legacyDir = seed(legacy);
  const staged = path.join(vt, 'renamed_hand_relay');
  fs.cpSync(legacyDir, staged, { recursive: true });
  write(path.join(staged, 'README_pc.md'), `Job output folder: ${legacyDir} (text, json, md and pictures under 20 MB copied here, same layout).\r\nExpected files: done.txt. Missing: none.\r\nqueue failed: False\r\n`);
  relay('3268r3', staged, 'results');

  const missing = 'opus3269missing';
  relay(missing, seed(missing), 'results');
  write(at(missing, 'new.bin'), 'not listed as rebuildable');
  const late = 'opus3270late';
  relay(late, seed(late), 'results');
  write(at(late, 'out_render/slot_leftovers/changes.patch'), 'local work not saved on relay yet');
  const edited = 'opus3271edited';
  relay(edited, seed(edited), 'results');
  write(at(edited, 'status.txt'), 'step capture changed\r\ndone PASS\r\n');
  const failed = 'opus3272failed';
  const failedDir = seed(failed);
  write(at(failed, 'done.txt'), 'FAILED: capture\r\n');
  relay(failed, failedDir, 'results');
  for (const [job, name, isComplete] of [['opus3273partial', '3273r1', false], ['opus3274missing', '3274r1', true]]) {
    const stagedAttempt = path.join(vt, name + '-packet');
    fs.cpSync(seed(job), stagedAttempt, { recursive: true });
    write(path.join(stagedAttempt, 'relay_manifest/cleanup-v1.json'), JSON.stringify({ version: 1, complete: isComplete,
      source: `${job}/${stamp}`, included: ['done.txt', 'out_render/unpublished.png'], excluded: [] }));
    relay(name, stagedAttempt, 'results');
  }
  const unsafe = [['opus3275clip', '3275r1', 'out_render/compare.mp4', 'mp4'],
    ['opus3276bin', '3276r1', 'out_render/raw.bin', 'bin'],
    ['opus3277bakeclip', '3277r1', 'bakes/compare.webm', 'bake'],
    ['opus3278bakepicture', '3278r1', 'bakes/compare.png', 'bake']];
  for (const [job, name, rel, kind] of unsafe) {
    const dir = seed(job);
    const bytes = Buffer.alloc(11 * 1024 * 1024, job.length);
    write(at(job, rel), bytes);
    write(exclusions, JSON.stringify([{ path: rel, kind }]));
    const rejected = run(name, dir, 'results', '-RebuildableList', exclusions);
    assert.notEqual(rejected.status, 0, rejected.out);
    assert.match(rejected.out, /invalid rebuildable relay exclusion/);
    // Model a historical relay with a complete manifest and an exact hash, but no copy of the file.
    const packet = path.join(vt, name + '-packet');
    for (const file of ['done.txt', 'status.txt', 'out_render/shot.png']) write(path.join(packet, file), fs.readFileSync(at(job, file)));
    write(path.join(packet, 'relay_manifest/cleanup-v1.json'), JSON.stringify({ version: 1, complete: true, source: `${job}/${stamp}`,
      included: ['done.txt', 'status.txt', 'out_render/shot.png'],
      excluded: [{ path: rel, kind, bytes: bytes.length, sha256: createHash('sha256').update(bytes).digest('hex') }] }));
    relay(name, packet, 'results');
  }

  let report = dryJanitor();
  assert.match(verdict(report, complete), /would remove/);
  assert.match(verdict(report, legacy), /would remove/);
  assert.match(verdict(report, missing), /unproven result stays local: new\.bin/);
  assert.match(verdict(report, late), /unproven result stays local: out_render\/slot_leftovers\/changes\.patch/);
  assert.match(verdict(report, edited), /result differs on the relay/);
  assert.equal(verdict(report, failed), undefined);
  assert.match(verdict(report, 'opus3273partial'), /relay manifest is incomplete/);
  assert.match(verdict(report, 'opus3274missing'), /relay manifest includes a missing or invalid result: out_render\/unpublished\.png/);
  for (const [job, , rel] of unsafe) {
    assert(verdict(report, job)?.includes(`unproven result stays local: ${rel} (manifest exclusion is not a rebuildable cache)`), report);
    assert(fs.existsSync(at(job, rel)));
  }

  // A local locator is optional for a machine receipt naming the source. A replacement omitted file is not covered.
  fs.unlinkSync(at(complete, 'relay_receipt.txt'));
  write(at(complete, paths[0].path), 'a different bake');
  report = dryJanitor();
  assert.match(verdict(report, complete), /unproven result stays local: bakes\/world\.data/);
  write(at(complete, paths[0].path), 'rebuildable bake');
  relay(late, at(late, ''), 'results');
  const live = runScript('janitor.ps1', '--live');
  assert.equal(live.status, 0, live.out);
  assert.match(verdict(live.out, complete), /removed/);
  assert.match(verdict(live.out, legacy), /removed/);
  assert.match(verdict(live.out, late), /removed/);
  for (const job of [complete, legacy, late]) assert(!fs.existsSync(at(job, '')), `removed ${job} without a named target`);
  for (const job of [missing, edited, failed, 'opus3273partial', 'opus3274missing']) assert(fs.existsSync(at(job, '')), `kept ${job}`);
  for (const [job, , rel] of unsafe) assert(fs.existsSync(at(job, rel)), `kept the only copy of ${rel}`);
  console.log('PASS janitor_relay_proof: automatic live cleanup of complete GPU attempts; status suffix, renamed receipts and README, exact typed exclusions, slot work and incomplete relays');
}

function testRelay1Fallback({ assert, fs, path, vt, tmp, write, git, oldRelay, dryJanitor, runScript }) {
  const work = path.join(tmp, 'relay1-seed');
  const job = path.join(vt, 'opus3267out_legacy');
  const mirror = path.join(vt, 'relay-mirror.git');
  const cache = path.join(vt, 'relay1-proof.git');
  const shot = 'a unique picture relayed only to the old repo';
  const publish = (file, text) => { write(path.join(work, file), text); write(path.join(job, file), text); };
  assert(!fs.existsSync(mirror), 'fixture must have no relay-1 mirror');
  git(['init', '-q', work]);
  git(['--git-dir', oldRelay, 'config', 'uploadpack.allowFilter', 'true']);
  publish('done.txt', 'PASS\n');
  publish('out_scene/relay1-only.png', shot);
  git(['-C', work, 'add', '.']);
  git(['-C', work, '-c', 'user.name=fixture', '-c', 'user.email=fixture@example.invalid', 'commit', '-qm', 'relay 1 fixture']);
  const tip = git(['-C', work, 'rev-parse', 'HEAD']);
  const blob = git(['-C', work, 'rev-parse', 'HEAD:out_scene/relay1-only.png']);
  git(['--git-dir', oldRelay, 'fetch', '-q', work, 'HEAD:refs/heads/pc-out-3267legacy']);
  const verdict = report => report.split(/\r?\n/).find(line => line.includes(job + ' ('));
  assert.match(verdict(dryJanitor()), /would remove/);
  assert(!fs.existsSync(cache), 'dry run must not leave a proof cache in the PC root');
  const live = runScript('janitor.ps1', '--live');
  assert.equal(live.status, 0, live.out);
  assert.match(live.out.split(/\r?\n/).find(line => line.includes(`removed ${job} (`)), /removed/);
  assert(!fs.existsSync(job));
  assert(!fs.existsSync(mirror));
  assert.equal(git(['--git-dir', cache, 'rev-parse', `refs/relay-tips/${tip}`]), tip);
  assert(!git(['--git-dir', cache, 'cat-file', '--batch-all-objects', '--batch-check=%(objectname)']).split(/\r?\n/).includes(blob),
    'the proof cache must not download the result blob');

  publish('done.txt', 'PASS\n');
  publish('out_scene/relay1-only.png', shot);
  git(['--git-dir', oldRelay, 'config', 'uploadpack.allowFilter', 'false']);
  assert.match(verdict(dryJanitor()), /would remove/, 'an already cached tip does not need another fetch');
  // Keep even with cached data when the origin cannot confirm its tips.
  const offline = oldRelay + '.offline';
  fs.renameSync(oldRelay, offline);
  try {
    assert.match(verdict(dryJanitor()), /would keep .*relay 1 GitHub proof unavailable/);
    assert(fs.existsSync(job));
  } finally { fs.renameSync(offline, oldRelay); }
  // Audit Dec 8: a job's one-branch relay-1 mirror (Update-RelayMirror makes it on first use) must not turn the
  // GitHub fallback off for every other relay-1 result.
  git(['init', '-q', '--bare', mirror]);
  git(['--git-dir', mirror, 'remote', 'add', '--mirror=fetch', 'origin', oldRelay]);
  try {
    assert.match(verdict(dryJanitor()), /would remove/, 'a partial relay-1 mirror still uses the GitHub fallback');
  } finally { fs.rmSync(mirror, { recursive: true, force: true }); }
  // Keep the duplicate out of the other fixture passes.
  fs.renameSync(job, path.join(tmp, 'kept-relay1-fixture'));
  console.log('PASS janitor_relay1_fallback: no mirror or a partial one, blobless per-tip cache, and origin failure keeps results');
}

module.exports = { testFinishedAttemptProof, testRelay1Fallback };
