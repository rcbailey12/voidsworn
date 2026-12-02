'use strict';
// Refs #2681: only old, unprotected pc-out heads with current relay or merge proof are eligible.
// Fixture live runs use local bare repos only. Needs PowerShell (Linux CI has pwsh).
const assert = require('assert');
const fs = require('fs'), os = require('os'), path = require('path');
const { spawnSync } = require('child_process');
const ROOT = path.resolve(__dirname, '../..', '..');
const shell = ['pwsh', 'powershell'].find(s => !spawnSync(s, ['-NoProfile', '-Command', 'exit 0']).error);
if (!shell) { console.log('SKIP prune_relay_branches fixtures: they need pwsh (Linux CI runs them)'); process.exit(0); }
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'prune-relay-'));
const vt = path.join(tmp, 'vt'), source = path.join(tmp, 'source.git'), work = path.join(tmp, 'work');
const relay = path.join(tmp, 'relay.git');
const env = { ...process.env, PC_TEST_HELPER: '1', PC_TEST_HELPER_VT: vt, PC_TEST_SOURCE: source,
  PC_TEST_RELAY_SOURCE: relay, PC_TEST_OPEN_HEADS: 'board/pc-out-pr' };
const write = (f, t) => { fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, t); };
const git = (args, cwd = tmp, extra = {}) => { const r = spawnSync('git', args, { cwd, encoding: 'utf8', env: { ...process.env, ...extra } }); assert.equal(r.status, 0, `git ${args.join(' ')}: ${r.stderr}`); return r.stdout.trim(); };
// Git push needs a repository, including when the target is a local bare fixture.
const run = (...a) => { const r = spawnSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(ROOT, 'tools', 'pc', 'prune_relay_branches.ps1'), ...a], { cwd: work, env, encoding: 'utf8', timeout: 120000 }); return { status: r.status, out: `${r.stdout}\n${r.stderr}` }; };
const branches = () => git(['--git-dir', source, 'for-each-ref', '--format=%(refname:lstrip=2)', 'refs/heads/']).split('\n').filter(Boolean).sort();
try {
  git(['init', '-q', '--bare', source]);
  git(['init', '-q', '--bare', relay]);
  git(['init', '-q', '-b', 'fixture-work', work]);
  const old = '2026-11-10T10:00:00Z';
  const fixtureHeads = [];
  const make = (name, date) => {
    write(path.join(work, name.replace(/\//g, '_') + '.txt'), name);
    git(['add', '-A'], work);
    git(['-c', 'user.name=t', '-c', 'user.email=t@example.invalid', 'commit', '-qm', name], work, { GIT_COMMITTER_DATE: date, GIT_AUTHOR_DATE: date });
    if (name !== 'main') {
      git(['branch', name], work);
      fixtureHeads.push('refs/heads/' + name);
    }
  };
  make('main', old);
  make('board/pc-out-merged', old);
  git(['branch', 'main'], work);
  fixtureHeads.push('refs/heads/main');
  for (const n of ['stale', 'queued', 'keep', 'pr', 'opusbusy', 'named', 'keeplate', 'queuelate', 'atprompt', 'moved', 'lost-relay']) make('board/pc-out-' + n, old);
  make('board/pin-stale', old);
  make('board/pc-out-fresh', new Date().toISOString());
  make('board/other-old', old);
  make('board/pc-out-only-here', old);
  make('board/pc-out-no-copy', old);
  write(path.join(work, 'out_1', 'result.txt'), 'exact result');
  write(path.join(work, 'out_1', 'more space.txt'), 'second exact result');
  make('board/pc-out-renamed', old);
  git(['push', '-q', source, ...fixtureHeads, 'refs/heads/board/pc-out-renamed:refs/heads/board/pc-out-partial'], work);
  git(['mv', 'out_1', 'saved'], work);
  git(['-c', 'user.name=t', '-c', 'user.email=t@example.invalid', 'commit', '-qm', 'relayed under a different path'], work);
  git(['branch', 'renamed-copy'], work);
  write(path.join(work, 'saved', 'result.txt'), 'changed result');
  git(['add', '-A'], work);
  git(['-c', 'user.name=t', '-c', 'user.email=t@example.invalid', 'commit', '-qm', 'partial copy'], work);
  // The second candidate has an older marker and a real relay head, but a receipt
  // does not prove it when even one result is changed.
  git(['clone', '-q', '--mirror', source, path.join(vt, 'repo-mirror.git')]);
  const copies = [
    ['stale', 'board/pc-out-opusbusy'], // Relay adds files, but preserves every path in stale.
    ['only-here', 'main'],
    ...['queued', 'keep', 'pr', 'queuelate', 'opusbusy', 'named', 'keeplate', 'atprompt', 'moved', 'lost-relay', 'fresh'].map(n => [n, 'board/pc-out-' + n]),
    ['pin-stale', 'board/pin-stale'],
  ];
  git(['push', '-q', relay, 'renamed-copy:refs/heads/pc-out-renamed-copy', 'HEAD:refs/heads/pc-out-partial-copy',
    ...copies.map(([name, from]) => `${from}:refs/heads/pc-out-${name}`)], work);
  git(['clone', '-q', '--mirror', relay, path.join(vt, 'relay-mirror.git')]);
  write(path.join(vt, 'queue_b', 'job1.bat'), 'git fetch origin board/pc-out-queued\r\n');
  write(path.join(vt, 'prune', 'keep.txt'), 'board/pc-out-keep\r\n');
  // a job whose attempt still holds a checkout: its job-name branch and the branch its relay_branch.txt names stay
  write(path.join(vt, 'opusbusy', 'out_1', 'checkouts.txt'), 'new ' + 'a'.repeat(40) + '\r\n');
  write(path.join(vt, 'opusbusy', 'out_1', 'new', 'x.txt'), 'checkout');
  write(path.join(vt, 'opusbusy', 'out_1', 'relay_branch.txt'), 'board/pc-out-named out_1\r\n');
  write(path.join(vt, 'renamed', 'out_1', 'relay_receipt.txt'), 'relay/pc-out-renamed-copy saved\r\n');
  write(path.join(vt, 'different-job', 'out_2', 'relay_branch.txt'), 'board/pc-out-partial out_1\r\n');
  write(path.join(vt, 'different-job', 'out_2', 'relay_receipt.txt'), 'relay/pc-out-partial-copy saved\r\n');
  const before = branches();
  // Native Git trace writes to stderr even when ls-remote and ls-tree succeed. It must never become a data row.
  env.GIT_TRACE = '1';
  const audit = run('audit');
  delete env.GIT_TRACE;
  assert.equal(audit.status, 0, audit.out);
  assert.match(audit.out, /relay covered board\/pc-out-stale .*all tip paths/);
  assert.match(audit.out, /relay covered board\/pc-out-queuelate .*identical tip/);
  assert.match(audit.out, /relay covered board\/pc-out-merged .*reachable from main/);
  assert.match(audit.out, /relay covered board\/pc-out-renamed .*receipt maps out_1\/ to saved\//);
  assert.match(audit.out, /relay only-here board\/pc-out-only-here[\s\S]*missing board_pc-out-only-here\.txt/);
  assert.match(audit.out, /relay unverified board\/pc-out-no-copy .*no pc-out-no-copy on relay/);
  assert.match(audit.out, /relay unverified board\/pc-out-partial .*receipt pc-out-partial-copy: 1 missing or changed paths/);
  env.PC_TEST_SOURCE = path.join(tmp, 'missing.git');
  const failedRead = run('audit');
  env.PC_TEST_SOURCE = source;
  assert.notEqual(failedRead.status, 0);
  assert.match(failedRead.out, /git failed: ls-remote: fatal: not a Git repository/);
  assert.match(failedRead.out, /git detail: fatal:.*does not appear to be a git repository/);
  assert.match(run('audit-cached').out, /CACHE ONLY \(not live proof\)/);
  assert(!fs.readdirSync(path.join(vt, 'prune')).some(f => /^prune_/.test(f)), 'audit writes no lists');
  let r = run();
  assert.equal(r.status, 0, r.out);
  assert(/would delete 8 branch\(es\)/.test(r.out) && /Nothing was deleted/.test(r.out), 'dry run counts: ' + r.out);
  assert.deepEqual(branches(), before, 'a dry run deletes nothing');
  const list = fs.readdirSync(path.join(vt, 'prune')).filter(f => /^prune_list_/.test(f));
  assert.equal(list.length, 1);
  const rows = fs.readFileSync(path.join(vt, 'prune', list[0]), 'utf8').trim().split(/\r?\n/).map(l => l.split(' ')[0]).sort();
  assert.deepEqual(rows, ['atprompt', 'keeplate', 'lost-relay', 'merged', 'moved', 'queuelate', 'renamed', 'stale'].map(n => 'board/pc-out-' + n));
  const log = fs.readFileSync(path.join(vt, 'prune', fs.readdirSync(path.join(vt, 'prune')).find(f => /^prune_dry_/.test(f))), 'utf8');
  for (const [b, why] of [['board/pc-out-queued', 'named by queued job'], ['board/pc-out-keep', 'in keep.txt'], ['board/pc-out-pr', 'open pull request'], ['board/pc-out-fresh', 'newer than 3 days'], ['board/pc-out-opusbusy', 'still holds a checkout'], ['board/pc-out-named', 'still holds a checkout']]) {
    assert(new RegExp(`keep ${b} \\(.*${why}`).test(log), `${b} kept (${why}): ` + log);
  }
  assert(!/^keep board\/other-old |^would delete board\/other-old /m.test(log), 'other branches are never considered');
  assert.match(log, /keep board\/pc-out-only-here \(content not proven: .*missing or changed/);
  assert.match(log, /keep board\/pc-out-no-copy \(content not proven: no pc-out-no-copy on relay/);
  assert.match(log, /keep board\/pc-out-partial \(content not proven: .*receipt pc-out-partial-copy/);
  assert.notEqual(run('now').status, 0, 'only live is a mode');
  // Plant a genuine old pin row (with identical relay content), and an unproven pc-out row.
  for (const name of ['board/pin-stale', 'board/pc-out-no-copy']) {
    const tip = git(['--git-dir', source, 'rev-parse', 'refs/heads/' + name]);
    fs.appendFileSync(path.join(vt, 'prune', list[0]), `${name} ${tip}\r\n`);
  }
  // Live must also keep branches moved after the list, or whose proof has gone away.
  write(path.join(work, 'moved.txt'), 'moved'); git(['add', '-A'], work);
  git(['-c', 'user.name=t', '-c', 'user.email=t@example.invalid', 'commit', '-qm', 'moved'], work);
  git(['push', '-q', '-f', source, 'HEAD:refs/heads/board/pc-out-moved'], work);
  git(['--git-dir', relay, 'update-ref', '-d', 'refs/heads/pc-out-lost-relay']);
  // Artoo on PR 1672: a keep.txt line or a queued job added after the dry run keeps an unmoved listed branch
  fs.appendFileSync(path.join(vt, 'prune', 'keep.txt'), 'board/pc-out-keeplate\r\n');
  write(path.join(vt, 'queue_c', 'job2.bat'), 'git fetch origin board/pc-out-queuelate\r\n');
  // and a keep line added while the YES prompt waits (Artoo recheck on 6d45329b): live decides only after the prompt
  env.PC_TEST_AT_PROMPT = 'board/pc-out-atprompt';
  r = run('live');
  delete env.PC_TEST_AT_PROMPT;
  assert.equal(r.status, 0, r.out);
  assert.match(r.out, /refused \(pin branches are never eligible\): board\/pin-stale/);
  assert.match(r.out, /kept \(now protected: content not proven: .*\): board\/pc-out-no-copy/);
  assert.match(r.out, /kept \(now protected: content not proven: .*\): board\/pc-out-lost-relay/);
  assert.match(r.out, /kept \(now protected: in keep\.txt\): board\/pc-out-atprompt/);
  assert.match(r.out, /kept \(moved or already gone since the dry run\): board\/pc-out-moved/);
  assert.match(r.out, /kept \(now protected: in keep\.txt\): board\/pc-out-keeplate/);
  assert.match(r.out, /kept \(now protected: named by queued job queue_c.*\): board\/pc-out-queuelate/);
  assert.match(r.out, /deleted 3 branch\(es\), kept 6/);
  const deleted = ['merged', 'renamed', 'stale'].map(n => 'board/pc-out-' + n);
  assert.deepEqual(branches(), before.filter(b => !deleted.includes(b)));
  assert(fs.existsSync(path.join(vt, 'opusbusy', 'out_1', 'new', 'x.txt')), 'nothing on the PC is touched');
  console.log('PASS: prune_relay_branches reads Git stdout only, keeps failure diagnostics, and deletes only unmoved listed branches that still pass every keep rule');
} finally { fs.rmSync(tmp, { recursive: true, force: true }); }
