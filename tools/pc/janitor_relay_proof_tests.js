'use strict';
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
  const paths = [{ path: 'out_render/preview.mp4', kind: 'mp4' }, { path: 'out_render/raw.bin', kind: 'bin' },
    { path: 'bakes/world.data', kind: 'bake' }];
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

  let report = dryJanitor();
  assert.match(verdict(report, complete), /would remove/);
  assert.match(verdict(report, legacy), /would remove/);
  assert.match(verdict(report, missing), /unproven result stays local: new\.bin/);
  assert.match(verdict(report, late), /unproven result stays local: out_render\/slot_leftovers\/changes\.patch/);
  assert.match(verdict(report, edited), /result differs on the relay/);
  assert.equal(verdict(report, failed), undefined);
  assert.match(verdict(report, 'opus3273partial'), /relay manifest is incomplete/);
  assert.match(verdict(report, 'opus3274missing'), /relay manifest includes a missing or invalid result: out_render\/unpublished\.png/);

  // A local locator is optional for a machine receipt naming the source. A replacement omitted file is not covered.
  fs.unlinkSync(at(complete, 'relay_receipt.txt'));
  write(at(complete, paths[0].path), 'a different video');
  report = dryJanitor();
  assert.match(verdict(report, complete), /unproven result stays local: out_render\/preview\.mp4/);
  write(at(complete, paths[0].path), 'rebuildable mp4');
  relay(late, at(late, ''), 'results');
  const live = runScript('janitor.ps1', '--live');
  assert.equal(live.status, 0, live.out);
  assert.match(verdict(live.out, complete), /removed/);
  assert.match(verdict(live.out, legacy), /removed/);
  assert.match(verdict(live.out, late), /removed/);
  for (const job of [complete, legacy, late]) assert(!fs.existsSync(at(job, '')), `removed ${job} without a named target`);
  for (const job of [missing, edited, failed, 'opus3273partial', 'opus3274missing']) assert(fs.existsSync(at(job, '')), `kept ${job}`);
  console.log('PASS janitor_relay_proof: automatic live cleanup of complete GPU attempts; status suffix, renamed receipts and README, exact typed exclusions, slot work and incomplete relays');
}
module.exports = { testFinishedAttemptProof };
