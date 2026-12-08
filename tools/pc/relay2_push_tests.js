'use strict';

// Called by the standing relay fixtures. The only destination is their temporary bare repo.
function testStagedRelay({ assert, fs, path, vt, write, git, relaySource, runScript, env }) {
  const branch = 'pc-out-3309';
  const ref = 'refs/heads/' + branch;
  const relay = (...args) => git(['--git-dir', relaySource, ...args]);
  const run = src => runScript('relay2_push_1207.ps1', '-Src', src, '-Branch', branch);
  const tip = () => relay('rev-parse', ref);
  const assertReceipt = (result, count) => {
    assert.equal(result.status, 0, result.out);
    const sha = tip();
    assert.equal(result.out.trim().split(/\r?\n/).at(-1), `RELAY2 OK ${branch} ${sha} ${count}`);
    assert(result.out.includes(`receipt commit: ${sha}`), result.out);
    return sha;
  };

  const first = path.join(vt, 'relay_stage_3309', 'first');
  const second = path.join(vt, 'relay_stage_3309', 'second');
  write(path.join(first, 'old.png'), 'old');
  const initial = assertReceipt(run(first), 1);
  write(path.join(second, 'proof.txt'), 'keep this folder');
  const before = assertReceipt(run(second), 1);
  assert.equal(relay('rev-parse', before + '^'), initial);
  // The remote tip, not a stale mirror ref, has to become the parent of the resend.
  git(['--git-dir', path.join(vt, 'relay2-mirror.git'), 'update-ref', ref, initial]);

  fs.unlinkSync(path.join(first, 'old.png'));
  write(path.join(first, 'new.png'), Buffer.alloc(11 * 1024 * 1024, 42));
  write(path.join(first, 'notes', 'notes.txt'), 'new notes');
  const hook = path.join(relaySource, 'hooks', 'pre-receive');
  // Git's push subprocess reports a simulated HTTP 503 once, then the same commit must arrive.
  fs.writeFileSync(hook, '#!/bin/sh\nread old new ref\nif [ ! -f first-try ]; then\n' +
    '  printf "%s\\n" "$new" > first-try\n  echo "error: RPC failed; HTTP 503" >&2\n  exit 1\nfi\n');
  fs.chmodSync(hook, 0o755);
  let resent;
  env.PC_TEST_RELAY_BATCH_BYTES = String(1024 * 1024);
  try { resent = run(first); }
  finally { delete env.PC_TEST_RELAY_BATCH_BYTES; fs.unlinkSync(hook); }
  const after = assertReceipt(resent, 2);
  assert.match(resent.out, /HTTP 5xx, retrying in 2s/);
  assert.match(resent.out, /sent part 2 of 2/);
  assert.equal(relay('rev-parse', after + '^'), fs.readFileSync(path.join(relaySource, 'first-try'), 'utf8').trim());
  assert.equal(relay('rev-parse', after + '^^'), before);
  assert.equal(relay('ls-tree', '-r', '--name-only', after), 'first/new.png\nfirst/notes/notes.txt\nsecond/proof.txt');
  assert.equal(relay('cat-file', '-s', after + ':first/new.png'), String(11 * 1024 * 1024));
  assert.equal(relay('show', after + ':second/proof.txt'), 'keep this folder');
  assert.equal(relay('show', initial + ':first/old.png'), 'old');
  console.log('PASS: staged re-relay keeps history and sibling folders, retries HTTP 503, and receipts the verified final tip');
}

module.exports = { testStagedRelay };
