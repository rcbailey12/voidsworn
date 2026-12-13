'use strict';
// Issue 3192. Driven by contrib/opus/tools/janitor_r455_tests.js, inside its TEMP fixture (local Git remotes only).
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

// Load the janitor's functions without running a pass, as the r455 race harness does.
const prelude = [
  "$source = [IO.File]::ReadAllText((Join-Path $env:R455_TOOLS 'janitor.ps1'))",
  "$definitions = $source.Substring(0, $source.IndexOf([string][char]10 + '$trigger = $args[0]')).Replace('$PSScriptRoot', '$env:R455_TOOLS')",
  '. ([scriptblock]::Create($definitions))',
  "$root = Join-Path $env:USERPROFILE 'Downloads/voidsworn_test'",
  '$now = [DateTime]::Parse($env:PC_TEST_JANITOR_NOW).ToUniversalTime()',
  '$disk = @{ Floor = 1; Target = 1 }',
  '$drive = New-Object IO.DriveInfo([IO.Path]::GetPathRoot($root))',
].join('\n');

function testRelayTrim({ root, relay, put, run, shell, tools, fixture, publish }) {
  const relayMirror = path.join(root, 'relay-mirror.git');
  // Dec 7 2026: relay_push.ps1 now sends to voidsworn-relay-2, so the old relay's PC mirror is set up here as the PC
  // already has it, with one branch under 14 days old.
  if (!fs.existsSync(path.join(relayMirror, 'HEAD'))) {
    run('git', ['init', '-q', '--bare', relayMirror]);
    run('git', ['--git-dir', relayMirror, 'remote', 'add', '--mirror=fetch', 'origin', relay]);
  }
  const git = (args, extra = {}) => run('git', ['--git-dir', relayMirror, ...args], undefined, extra);
  {
    const freshSha = git(['commit-tree', run('git', ['--git-dir', relayMirror, 'mktree'], ''), '-m', 'fresh relay']);
    git(['update-ref', 'refs/heads/pc-out-trimfresh-results', freshSha]);
    git(['push', '-q', relay, `${freshSha}:refs/heads/pc-out-trimfresh-results`]);
  }
  const tree = run('git', ['--git-dir', relayMirror, 'mktree'], '');
  const oldDate = { GIT_COMMITTER_DATE: '2026-10-01T00:00:00Z', GIT_AUTHOR_DATE: '2026-10-01T00:00:00Z' };
  const branch = (name, { local = true, origin = true, moved = false } = {}) => {
    const sha = git(['commit-tree', tree, '-m', name], oldDate);
    if (local) git(['update-ref', `refs/heads/${name}`, sha]);
    if (origin) {
      git(['push', '-q', relay, `${sha}:refs/heads/${name}`]);
      if (moved) {
        // Move the branch on the fixture origin itself, so the PC copy is behind it.
        const otherTree = run('git', ['--git-dir', relay, 'mktree'], '');
        const at = run('git', ['--git-dir', relay, 'commit-tree', otherTree, '-p', sha, '-m', name + ' moved'], undefined, oldDate);
        run('git', ['--git-dir', relay, 'update-ref', `refs/heads/${name}`, at]);
        assert.notEqual(run('git', ['ls-remote', relay, `refs/heads/${name}`]).slice(0, 40), sha);
      }
    }
    return sha;
  };
  const gone = branch('pc-out-oldsaved');
  // Artoo on 412c66e3: dropped here, then deleted on GitHub before the retry. Its commit must stay on the PC.
  const lastCopy = branch('pc-out-oldlastcopy');
  const kept = {
    'pc-out-oldlocal': branch('pc-out-oldlocal', { origin: false }),
    'pc-out-oldmoved': branch('pc-out-oldmoved', { moved: true }),
    'pc-out-oldkept': branch('pc-out-oldkept'),
    'pc-out-trimjob': branch('pc-out-trimjob'),
    'pc-out-oldnamed': branch('pc-out-oldnamed'),
    'pc-out-neon-issue-1': branch('pc-out-neon-issue-1'),
    'pc-out-oldqueued': branch('pc-out-oldqueued'),
    'board-logs-old': branch('board-logs-old'),
  };
  // Artoo on PR 3193: recovery history no branch selected for removal reaches stays through the immediate prune: a
  // commit only a reflog reaches, and a commit nothing reaches at all.
  git(['config', 'core.logAllRefUpdates', 'always']);
  const reflogOnly = branch('pc-out-scratch-a', { local: false, origin: false });
  git(['update-ref', 'refs/heads/pc-out-scratch', reflogOnly]);
  kept['pc-out-scratch'] = branch('pc-out-scratch', { origin: false });
  const dangling = branch('pc-out-dangling', { local: false, origin: false });
  put(path.join(root, 'relay_mirror_keep.txt'), '# Board keep\nrelay/pc-out-oldkept\n');
  fs.mkdirSync(path.join(root, 'trimjob'), { recursive: true });
  put(path.join(root, 'opus3192', 'out_20261201_000000_1', 'relay_branch.txt'), 'relay/pc-out-oldnamed out_20261201_000000_1\r\n');
  put(path.join(root, 'queue_trim3192', 'NEXT.bat'), 'call relay_push.bat oldqueued out (pc-out-oldqueued)\n');
  const script = put(path.join(fixture, 'relay-trim.ps1'), [prelude,
    "Log 'fixture: dry'", 'Invoke-RelayMirrorTrim $true',
    "Log 'fixture: off'", 'Invoke-RelayMirrorTrim $false',
    "[IO.File]::WriteAllText((Join-Path $root 'relay_mirror_trim_on.txt'), 'Board fixture')",
    // Low space: admission fails before any branch changes.
    "$env:PC_TEST_SPACE_FREE_MB = '1'",
    "Log 'fixture: low'", 'Invoke-RelayMirrorTrim $false',
    // Git stops at once: the branches are gone, the receipt stays, the next run with nothing to drop compacts.
    // A live gc.pid (this shell's own process) makes git gc refuse before it touches anything. A zero-second limit alone
    // raced: on a fast runner a tiny mirror's repack and prune could finish before the kill (PR 3196 CI).
    "$env:PC_TEST_SPACE_FREE_MB = '100000'; $env:PC_TEST_RELAY_GC_SECONDS = '0'",
    "$gcPid = Join-Path $root 'relay-mirror.git/gc.pid'; [IO.File]::WriteAllText($gcPid, \"$PID $([Environment]::MachineName)\")",
    "Log 'fixture: stopped'", 'try { Invoke-RelayMirrorTrim $false } catch { Log "trim error: $($_.Exception.Message)" }',
    "[IO.File]::Delete($gcPid)",
    "Log ('pending receipt: ' + (Test-Path (Join-Path $root 'relay_mirror_trim_pending.txt')))",
    "Remove-Item Env:PC_TEST_RELAY_GC_SECONDS",
    "& (Get-Command git -CommandType Application | Select-Object -First 1).Source --git-dir $env:PC_TEST_RELAY_SOURCE update-ref -d refs/heads/pc-out-oldlastcopy",
    "Log 'fixture: live'", 'Invoke-RelayMirrorTrim $false',
    "Log ('pending receipt: ' + (Test-Path (Join-Path $root 'relay_mirror_trim_pending.txt')))",
  ].join('\n'));
  const log = run(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', script], undefined,
    { R455_TOOLS: tools, PC_TEST_SPACE_FREE_MB: '100000' });
  const [, dry, off, low, stopped, live] = log.split(/^fixture: .*\r?\n/m);
  assert.match(dry, /^relay mirror trim preview \(dry run\): \d+ local branches, 2 would go, kept: .*not on GitHub at the same commit [2-9]/m, log);
  assert.match(dry, /^relay mirror trim would drop: pc-out-oldsaved /m, log);
  assert.match(dry, /^relay mirror trim would drop: pc-out-oldlastcopy /m, log);
  assert.equal((dry.match(/would drop: /g) || []).length, 2, log);
  assert.match(off, /preview \(switched off until relay_mirror_trim_on\.txt exists\)/, log);
  assert.doesNotMatch(off, /dropped/, log);
  assert.match(low, /^relay mirror trim deferred: .* GB free, need more than .*; no branch changed/m, log);
  assert.doesNotMatch(low, /dropped|compaction done/, log);
  assert.match(stopped, /^relay mirror trim live: .*2 would go/m, log);
  assert.match(stopped, /^relay mirror trim kept [1-9][0-9]* groups of objects no branch reached .* under refs\/relay-recovery\//m, log);
  assert.match(stopped, /^relay mirror trim dropped 2 local branches/m, log);
  assert.match(stopped, /^trim error: git gc exit (?:124|128), compaction stays pending/m, log);
  assert.match(stopped, /^pending receipt: True/m, log);
  assert.match(live, /^relay mirror trim live: .*0 would go.*an earlier compaction is still pending/m, log);
  assert.match(live, /^relay mirror trim keeps pc-out-oldlastcopy [0-9a-f]{40}: GitHub no longer shows that branch/m, log);
  assert.match(live, /^relay mirror trim kept 1 groups of objects no branch reached/m, 'only the branch GitHub lost is kept as recovery history');
  assert.match(live, /^relay mirror compaction done: /m, log);
  assert.match(live, /^pending receipt: False/m, log);
  const local = run('git', ['--git-dir', relayMirror, 'for-each-ref', '--format=%(refname:lstrip=2) %(objectname)']);
  assert.doesNotMatch(local, /^pc-out-oldsaved /m, 'the saved old branch left the PC mirror');
  for (const [name, sha] of Object.entries(kept)) assert.match(local, new RegExp(`^${name} ${sha}$`, 'm'), `${name} kept\n${log}`);
  assert.match(local, /^pc-out-trimfresh-results [0-9a-f]{40}$/m, 'a branch under 14 days old stays');
  const remote = run('git', ['ls-remote', relay, 'refs/heads/pc-out-oldsaved']);
  assert(remote.startsWith(gone), 'GitHub (the fixture origin) still has the dropped branch');
  const probe = require('node:child_process').spawnSync('git', ['--git-dir', relayMirror, 'cat-file', '-e', gone]);
  assert.notEqual(probe.status, 0, 'compaction removed the dropped commit from the PC mirror');
  for (const [what, sha] of [['reflog-only', reflogOnly], ['unreachable', dangling], ['GitHub-deleted', lastCopy]]) {
    const r = require('node:child_process').spawnSync('git', ['--git-dir', relayMirror, 'cat-file', '-e', sha]);
    assert.equal(r.status, 0, `the ${what} recovery commit survived the immediate prune\n${log}`);
  }
  for (const f of ['relay_mirror_trim_on.txt', 'relay_mirror_keep.txt']) fs.rmSync(path.join(root, f));
  fs.rmSync(path.join(root, 'queue_trim3192'), { recursive: true });
  console.log('PASS janitor_trim_tests: the relay mirror trim previews when off, drops only old branches GitHub holds at the same commit that nothing on the PC names, and compacts');
}

function testRelay2Trim({ root, relay, relay2, put, run, shell, tools, fixture }) {
  // Issue 3397: relay2-mirror.git trim uses its own switch (relay2_mirror_trim_on.txt), reuses the writer lock and
  // pending-receipt machinery (relay2_mirror_trim_pending.txt), keeps relay2/ receipts and pc-status, and never touches
  // refs/relay2-deleted/* (negative fixture: ancient recovery ref survives trim + compaction byte-identical).
  const relay2Mirror = path.join(root, 'relay2-mirror.git');
  if (!fs.existsSync(path.join(relay2Mirror, 'HEAD'))) {
    run('git', ['init', '-q', '--bare', relay2Mirror]);
    run('git', ['--git-dir', relay2Mirror, 'remote', 'add', '--mirror=fetch', 'origin', relay2]);
  }
  const git = (args, extra = {}) => run('git', ['--git-dir', relay2Mirror, ...args], undefined, extra);
  const oldDate = { GIT_COMMITTER_DATE: '2026-10-01T00:00:00Z', GIT_AUTHOR_DATE: '2026-10-01T00:00:00Z' };
  const ancientDate = { GIT_COMMITTER_DATE: '2024-01-01T00:00:00Z', GIT_AUTHOR_DATE: '2024-01-01T00:00:00Z' };
  const emptyTree = run('git', ['--git-dir', relay2Mirror, 'mktree'], '');
  const branch = (name, { origin = true, date = oldDate } = {}) => {
    const sha = git(['commit-tree', emptyTree, '-m', name], date);
    git(['update-ref', `refs/heads/${name}`, sha]);
    if (origin) git(['push', '-q', relay2, `${sha}:refs/heads/${name}`]);
    return sha;
  };
  const dropSaved = branch('pc-out-r2trim-oldsaved');
  const dropLastCopy = branch('pc-out-r2trim-lastcopy');
  const keptNamed = branch('pc-out-r2trim-receipt');
  const keptStatus = branch('pc-status');
  const keptFresh = branch('pc-out-r2trim-fresh', { date: { GIT_COMMITTER_DATE: '2026-11-20T00:00:00Z', GIT_AUTHOR_DATE: '2026-11-20T00:00:00Z' } });
  const keptKeepFile = branch('pc-out-r2trim-keep2');
  // Negative fixture: ancient recovery refs in both forms (<name> and <name>@<short sha>) with unique blob bytes +
  // deletion-times TSV must survive trim + compaction byte-identical.
  const recoveryBytes = 'unique-recovery-payload-3397\n';
  const recoveryBlob = run('git', ['--git-dir', relay2Mirror, 'hash-object', '-w', '--stdin'], recoveryBytes);
  const recoveryTree = run('git', ['--git-dir', relay2Mirror, 'mktree'], `100644 blob ${recoveryBlob}\trecovery.png\n`);
  const recoverySha = git(['commit-tree', recoveryTree, '-m', 'ancient recovery ref'], ancientDate);
  const recoveryRef = 'refs/relay2-deleted/pc-out-r2trim-ancient';
  git(['update-ref', recoveryRef, recoverySha]);
  const recoveryBytes2 = 'unique-recovery-payload-3397-copy2\n';
  const recoveryBlob2 = run('git', ['--git-dir', relay2Mirror, 'hash-object', '-w', '--stdin'], recoveryBytes2);
  const recoveryTree2 = run('git', ['--git-dir', relay2Mirror, 'mktree'], `100644 blob ${recoveryBlob2}\trecovery2.png\n`);
  const recoverySha2 = git(['commit-tree', recoveryTree2, '-m', 'ancient recovery ref copy 2'], ancientDate);
  const recoveryRef2 = `${recoveryRef}@${recoverySha2.slice(0, 8)}`;
  git(['update-ref', recoveryRef2, recoverySha2]);
  const tsvPath = path.join(relay2Mirror, 'relay2_deleted_times.tsv');
  const tsvBefore = [
    `${recoveryRef}\t2024-02-01T00:00:00.0000000Z\t${recoverySha}`,
    `${recoveryRef2}\t2024-02-02T00:00:00.0000000Z\t${recoverySha2}`,
  ].join('\n') + '\n';
  put(tsvPath, tsvBefore);
  put(path.join(root, 'opus3397r2trim', 'out_20261101_000000_1', 'relay_receipt.txt'), 'relay2/pc-out-r2trim-receipt out_20261101_000000_1\r\n');
  put(path.join(root, 'relay2_keep.txt'), 'relay2/pc-out-r2trim-keep2\n');
  const script = put(path.join(fixture, 'relay2-trim.ps1'), [prelude,
    // Turning on relay_mirror_trim_on.txt alone must NOT turn on relay2-mirror.git trim.
    "[IO.File]::WriteAllText((Join-Path $root 'relay_mirror_trim_on.txt'), 'Board fixture')",
    "Log 'fixture: old-switch-only'", 'Invoke-RelayMirrorTrim $false -Second',
    "[IO.File]::Delete((Join-Path $root 'relay_mirror_trim_on.txt'))",
    // Turning on relay2_mirror_trim_on.txt alone must NOT turn on relay-mirror.git trim.
    "[IO.File]::WriteAllText((Join-Path $root 'relay2_mirror_trim_on.txt'), 'Board fixture')",
    "Log 'fixture: r1-still-off'", 'Invoke-RelayMirrorTrim $false',
    // Busy writer lock defers cleanly.
    "$busy = [IO.File]::Open((Join-Path $root 'relay2-mirror.git.lock'), 'OpenOrCreate', 'ReadWrite', 'None')",
    "try { Log 'fixture: busy'; Invoke-RelayMirrorTrim $false -Second } finally { $busy.Dispose() }",
    // Interrupted compaction writes relay2_mirror_trim_pending.txt, then next run finishes compaction.
    "$env:PC_TEST_SPACE_FREE_MB = '100000'; $env:PC_TEST_RELAY_GC_SECONDS = '0'",
    "$gcPid = Join-Path $root 'relay2-mirror.git/gc.pid'; [IO.File]::WriteAllText($gcPid, \"$PID $([Environment]::MachineName)\")",
    "Log 'fixture: stopped'", 'try { Invoke-RelayMirrorTrim $false -Second } catch { Log "trim error: $($_.Exception.Message)" }',
    "[IO.File]::Delete($gcPid)",
    "Log ('r2 pending receipt: ' + (Test-Path -LiteralPath (Join-Path $root 'relay2_mirror_trim_pending.txt')))",
    "Remove-Item Env:PC_TEST_RELAY_GC_SECONDS",
    "& (Get-Command git -CommandType Application | Select-Object -First 1).Source --git-dir $env:PC_TEST_RELAY2_SOURCE update-ref -d refs/heads/pc-out-r2trim-lastcopy",
    "Log 'fixture: live'", 'Invoke-RelayMirrorTrim $false -Second',
    "Log ('r2 pending receipt: ' + (Test-Path -LiteralPath (Join-Path $root 'relay2_mirror_trim_pending.txt')))",
  ].join('\n'));
  const log = run(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', script], undefined,
    { R455_TOOLS: tools, PC_TEST_SPACE_FREE_MB: '100000' });
  const [, oldSwitchOnly, r1StillOff, busy, stopped, live] = log.split(/^fixture: .*\r?\n/m);
  assert.match(oldSwitchOnly, /relay2 mirror trim preview \(switched off until relay2_mirror_trim_on\.txt exists\)/, log);
  assert.doesNotMatch(oldSwitchOnly, /dropped/, log);
  assert.match(r1StillOff, /relay mirror trim preview \(switched off until relay_mirror_trim_on\.txt exists\)/, log);
  assert.match(busy, /relay2 mirror trim deferred: relay2-mirror\.git is busy/, log);
  assert.match(stopped, /^relay2 mirror trim live: .*2 would go/m, log);
  assert.match(stopped, /^relay2 mirror trim dropped 2 local branches/m, log);
  assert.match(stopped, /^trim error: git gc exit (?:124|128), compaction stays pending/m, log);
  assert.match(stopped, /^r2 pending receipt: True/m, log);
  assert.match(live, /^relay2 mirror trim live: .*0 would go.*an earlier compaction is still pending/m, log);
  assert.match(live, /^relay2 mirror trim keeps pc-out-r2trim-lastcopy [0-9a-f]{40}: GitHub no longer shows that branch/m, log);
  assert.match(live, /^relay2 mirror compaction done: /m, log);
  assert.match(live, /^r2 pending receipt: False/m, log);
  const localHeads = run('git', ['--git-dir', relay2Mirror, 'for-each-ref', '--format=%(refname:lstrip=2) %(objectname)', 'refs/heads/']);
  assert.doesNotMatch(localHeads, /^pc-out-r2trim-oldsaved /m, 'dropped branch left relay2-mirror.git');
  assert.match(localHeads, new RegExp(`^pc-out-r2trim-receipt ${keptNamed}$`, 'm'), 'relay2/ receipt keeps local branch');
  assert.match(localHeads, new RegExp(`^pc-status ${keptStatus}$`, 'm'), 'pc-status stays');
  assert.match(localHeads, new RegExp(`^pc-out-r2trim-fresh ${keptFresh}$`, 'm'), 'branch under 14 days stays');
  assert.match(localHeads, new RegExp(`^pc-out-r2trim-keep2 ${keptKeepFile}$`, 'm'), 'relay2_keep.txt keeps branch');
  const goneProbe = require('node:child_process').spawnSync('git', ['--git-dir', relay2Mirror, 'cat-file', '-e', dropSaved]);
  assert.notEqual(goneProbe.status, 0, 'compaction pruned dropped relay2 commit');
  const lastCopyProbe = require('node:child_process').spawnSync('git', ['--git-dir', relay2Mirror, 'cat-file', '-e', dropLastCopy]);
  assert.equal(lastCopyProbe.status, 0, 'GitHub-deleted pending tip anchored in relay2-mirror.git');
  // Negative fixture check: refs/relay2-deleted/* (both <name> and <name>@<short sha>) and their objects + TSV survive trim + compaction byte-identical.
  assert.equal(run('git', ['--git-dir', relay2Mirror, 'rev-parse', recoveryRef]), recoverySha, 'recovery ref untouched by relay2 trim');
  assert.equal(run('git', ['--git-dir', relay2Mirror, 'show', `${recoveryRef}:recovery.png`]), recoveryBytes.trim(), 'recovery ref payload survived compaction byte-identical');
  assert.equal(run('git', ['--git-dir', relay2Mirror, 'rev-parse', recoveryRef2]), recoverySha2, '@<short sha> recovery ref untouched by relay2 trim');
  assert.equal(run('git', ['--git-dir', relay2Mirror, 'show', `${recoveryRef2}:recovery2.png`]), recoveryBytes2.trim(), '@<short sha> recovery ref payload survived compaction byte-identical');
  assert.equal(fs.readFileSync(tsvPath, 'utf8'), tsvBefore, 'relay2_deleted_times.tsv survived trim byte-identical');
  // Clean up test-only refs and files before subsequent tests share relay2-mirror.git.
  for (const r of ['refs/heads/pc-out-r2trim-receipt', 'refs/heads/pc-out-r2trim-fresh', 'refs/heads/pc-out-r2trim-keep2', 'refs/heads/pc-status']) {
    git(['update-ref', '-d', r]);
    run('git', ['--git-dir', relay2, 'update-ref', '-d', r]);
  }
  run('git', ['--git-dir', relay2, 'update-ref', '-d', 'refs/heads/pc-out-r2trim-oldsaved']);
  git(['update-ref', '-d', recoveryRef]);
  git(['update-ref', '-d', recoveryRef2]);
  fs.rmSync(tsvPath, { force: true });
  for (const f of ['relay2_mirror_trim_on.txt', 'relay2_keep.txt']) fs.rmSync(path.join(root, f), { force: true });
  fs.rmSync(path.join(root, 'opus3397r2trim'), { recursive: true, force: true });
  console.log('PASS janitor_trim_tests: relay2-mirror.git trim uses its own switch, writer lock and pending receipt, keeps relay2/ receipts and pc-status, and never touches refs/relay2-deleted/*');
}

function testVanishedPasses({ root, put, run, shell, tools, fixture, temp }) {
  // Dec 6 21:30 UTC: one folder removed mid-scan stopped the whole run. Each pass now logs and skips it.
  const bench = path.join(root, 'look_bench', 'runs', 'vanishing_bench');
  put(path.join(bench, 'DONE.txt'), '0123abcd\n');
  const lanes = path.join(root, 'work217', 'issue-3192', '20261201_000000');
  put(path.join(lanes, 'repo', 'file.txt'), 'checkout');
  const script = put(path.join(fixture, 'vanish.ps1'), [prelude,
    '$script:clock = [Diagnostics.Stopwatch]::StartNew(); $script:resume = @{}; $resumeAt = @{ bench = "" }',
    'function Clear-DirectRelayResult($dir, $guard, $branch, $donePattern, $issue, $dryRun, $activeLegacy, $temp, [switch]$recordedRunner, $doneName) {',
    '  [IO.Directory]::Delete($dir.FullName, $true)',
    '  throw [IO.DirectoryNotFoundException]::new("Could not find a part of the path $($dir.FullName)")',
    '}',
    'function Clear-KeptCheckout($copy) {',
    '  [IO.Directory]::Delete($copy.FullName, $true)',
    '  throw [Management.Automation.ItemNotFoundException]::new("Cannot find path $($copy.FullName)")',
    '}',
    'Clear-BenchResults $now $true $env:PC_RUN_TEMP 9999',
    '$run = [pscustomobject]@{ Issue = "3192"; State = [pscustomobject]@{ finished = "x"; status = "checked_push" }',
    "  Repo = (Join-Path $root 'work217/issue-3192/20261201_000000/repo'); Lane = 'work217'; Name = 'issue-3192_20261201_000000' }",
    'Clear-WorkRunRepos @($run) "" $true $now $env:PC_RUN_TEMP "" @()',
    "Log 'fixture: finished'",
  ].join('\n'));
  const log = run(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', script], undefined, { R455_TOOLS: tools, PC_RUN_TEMP: temp });
  assert.match(log, new RegExp(`skipped .*vanishing_bench: it vanished during the scan`), log);
  assert.match(log, /skipped .*20261201_000000[\\/]repo: it vanished during the scan/, log);
  assert.doesNotMatch(log, /look bench kept/, log);
  assert.match(log, /^fixture: finished/m, log);
  fs.rmSync(path.join(root, 'work217', 'issue-3192'), { recursive: true });
  console.log('PASS janitor_trim_tests: folders that vanish mid-scan in the bench and Workhorse passes are logged and skipped');
}

module.exports = { testRelayTrim, testRelay2Trim, testVanishedPasses };
