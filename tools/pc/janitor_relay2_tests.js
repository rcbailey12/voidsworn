'use strict';
// Dec 7 2026 (Ryan: use voidsworn-relay-2, don't fix the old relay repo) and issue 3397 (Dec 9 2026). Driven by
// contrib/opus/tools/janitor_r455_tests.js inside its TEMP fixture (local Git remotes and a fake gh only):
//   - logs voidsworn-relay-2's size with early warnings;
//   - plans GitHub retention from origin (Read-OriginRelayRefs -Second) + blobless relay2-proof.git so branches older
//     than 14 days are still found after a local relay2-mirror.git trim;
//   - stays plan-only (no GitHub deletes, no recovery expiry) until relay2_prune_on.txt exists;
//   - records deletion UTC ISO time + sha atomically in relay2-mirror.git\relay2_deleted_times.tsv and expires
//     refs/relay2-deleted/* 30 days after deletion (never on commit date);
//   - never expires recovery refs with missing, unparseable or sha-mismatched deletion times ("no deletion time, kept");
//   - names every dropped recovery ref in the prune log (exact 1:1 match).
const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');

const prelude = [
  "$source = [IO.File]::ReadAllText((Join-Path $env:R455_TOOLS 'janitor.ps1'))",
  "$definitions = $source.Substring(0, $source.IndexOf([string][char]10 + '$trigger = $args[0]')).Replace('$PSScriptRoot', '$env:R455_TOOLS')",
  '. ([scriptblock]::Create($definitions))',
  "$root = Join-Path $env:USERPROFILE 'Downloads/voidsworn_test'",
  '$now = [DateTime]::Parse($env:PC_TEST_JANITOR_NOW).ToUniversalTime()',
  '$disk = @{ Floor = 1; Target = 1 }',
  '$drive = New-Object IO.DriveInfo([IO.Path]::GetPathRoot($root))',
].join('\n');

function listRecoveryRefs(run, mirror) {
  const out = run('git', ['--git-dir', mirror, 'for-each-ref', '--format=%(refname)', 'refs/relay2-deleted/']);
  return out ? out.split(/\r?\n/).filter(Boolean).sort() : [];
}

function testRelay2Retention({ root, relay2, put, run, shell, tools, fixture }) {
  const mirror = path.join(root, 'relay2-mirror.git');
  if (!fs.existsSync(path.join(mirror, 'HEAD'))) {
    run('git', ['init', '-q', '--bare', mirror]);
    run('git', ['--git-dir', mirror, 'remote', 'add', '--mirror=fetch', 'origin', relay2]);
  }
  run('git', ['--git-dir', relay2, 'config', 'uploadpack.allowFilter', 'true']);
  const git = (args, extra = {}) => run('git', ['--git-dir', mirror, ...args], undefined, extra);
  const tree = run('git', ['--git-dir', mirror, 'mktree'], '');
  const at = when => ({ GIT_COMMITTER_DATE: when, GIT_AUTHOR_DATE: when });
  const branch = (name, { when = '2026-10-01T00:00:00Z', moved = false, payload = null } = {}) => {
    let commitTree = tree;
    let blobSha = '';
    if (payload) {
      blobSha = run('git', ['--git-dir', mirror, 'hash-object', '-w', '--stdin'], payload.bytes);
      commitTree = run('git', ['--git-dir', mirror, 'mktree'], `100644 blob ${blobSha}\t${payload.file}\n`);
    }
    const sha = git(['commit-tree', commitTree, '-m', name], at(when));
    git(['update-ref', `refs/heads/${name}`, sha]);
    git(['push', '-q', relay2, `${sha}:refs/heads/${name}`]);
    if (moved) {
      const next = run('git', ['--git-dir', relay2, 'commit-tree', tree, '-p', sha, '-m', name + ' moved'], undefined, at(when));
      run('git', ['--git-dir', relay2, 'update-ref', `refs/heads/${name}`, next]);
    }
    return { sha, blobSha };
  };
  const gone = branch('pc-out-opus3001').sha;
  const trimmedPayload = 'trimmed-branch-payload-3397\n';
  const trimmedOld = branch('pc-out-opus3010', { payload: { file: 'shot.png', bytes: trimmedPayload } });
  const trimmedFresh = branch('pc-out-opus3011', { when: '2026-11-20T00:00:00Z', payload: { file: 'fresh.png', bytes: 'fresh-payload\n' } });
  const kept = {
    'pc-out-opus3002': branch('pc-out-opus3002').sha, // issue open
    'pc-out-look3003r2': branch('pc-out-look3003r2').sha, // an open PR names #3003
    'pc-out-opus3004': branch('pc-out-opus3004').sha, // relay2_keep.txt
    'pc-out-opus3005': branch('pc-out-opus3005').sha, // a running queue job names it
    'pc-out-board_logs': branch('pc-out-board_logs').sha, // no issue number
    'pc-out-opus3006': branch('pc-out-opus3006', { moved: true }).sha, // GitHub moved past the PC's copy
    'pc-out-opus3007': branch('pc-out-opus3007', { when: '2026-11-20T00:00:00Z' }).sha, // under 14 days old
    'pc-out-opus3008': branch('pc-out-opus3008').sha, // GitHub cannot say the issue's state
    'pc-out-opus3011': trimmedFresh.sha, // locally trimmed, still under 14 days old on GitHub
  };
  const reopened = branch('pc-out-opus3009').sha; // closed at the plan, open again at the delete-time recheck
  const states = {
    3009: 'closed', 3001: 'closed', 3002: 'open', 3003: 'closed', 3004: 'closed',
    3005: 'closed', 3006: 'closed', 3007: 'closed', 3010: 'closed', 3011: 'closed', 3012: 'closed',
  };
  put(path.join(fixture, 'relay2-issues.json'), JSON.stringify(states));
  put(path.join(fixture, 'relay2-pulls.json'), JSON.stringify([[{ title: 'Wound look run 2', body: 'Refs #3003', head: { ref: 'claude/x' } }]]));
  const gh = put(path.join(fixture, 'relay2-gh.ps1'), `
$global:LASTEXITCODE = 1
if ($args[0] -ne 'api') { return }
$rest = @($args | Select-Object -Skip 1)
if ($rest[0] -ceq 'repos/rcbailey12/voidsworn-relay-2') { $global:LASTEXITCODE = 0; return ('{"size":' + $env:R2_SIZE_KB + '}') }
if ($rest[0] -ceq 'repos/rcbailey12/voidsworn/issues/3009' -and $env:R2_REOPEN) { $global:LASTEXITCODE = 0; return '{"state":"open"}' }
if ($rest[0] -cmatch '^repos/rcbailey12/voidsworn/issues/([0-9]+)$') {
  $s = (Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'relay2-issues.json') | ConvertFrom-Json).PSObject.Properties[$Matches[1]]
  if (-not $s) { return }
  $global:LASTEXITCODE = 0; return ('{"state":"' + $s.Value + '"}')
}
if ($rest -contains 'repos/rcbailey12/voidsworn/pulls?state=open&per_page=100' -and $rest -contains '--slurp') {
  $global:LASTEXITCODE = 0; return (Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'relay2-pulls.json'))
}
`);
  put(path.join(root, 'relay2_keep.txt'), '# Board: Ryan has not seen this yet\nrelay2/pc-out-opus3004\n');
  put(path.join(root, 'queue_r2', 'running', 'LOOK3005.bat'), 'call relay_push.bat opus3005 out (pc-out-opus3005)\n');

  // Seed recovery refs to test 30-day expiry, missing time, unparseable time, and sha mismatch fail-safes.
  const makeRecovery = (name, when) => {
    const sha = git(['commit-tree', tree, '-m', `recovery ${name}`], at(when));
    const ref = `refs/relay2-deleted/${name}`;
    git(['update-ref', ref, sha]);
    return { ref, sha };
  };
  const ancientRec = makeRecovery('pc-out-ancient', '2025-01-01T00:00:00Z');
  const legacyNoTime = makeRecovery('pc-out-legacy-notime', '2024-01-01T00:00:00Z');
  const badTimeRec = makeRecovery('pc-out-badtime', '2024-01-01T00:00:00Z');
  const badShaRec = makeRecovery('pc-out-badsha', '2024-01-01T00:00:00Z');
  const tsvPath = path.join(mirror, 'relay2_deleted_times.tsv');
  put(tsvPath, [
    `${ancientRec.ref}\t2026-08-01T00:00:00.0000000Z\t${ancientRec.sha}`,
    `${badTimeRec.ref}\tnot-a-valid-date\t${badTimeRec.sha}`,
    `${badShaRec.ref}\t2025-01-01T00:00:00.0000000Z\t${'0'.repeat(40)}`,
  ].join('\n') + '\n');

  // Stage 1: run the real relay2-mirror.git local trim to drop pc-out-opus3010 and compact it out of relay2-mirror.git.
  put(path.join(root, 'relay_mirror_keep.txt'), [
    'pc-out-opus3001', 'pc-out-opus3002', 'pc-out-look3003r2', 'pc-out-opus3004', 'pc-out-opus3005',
    'pc-out-board_logs', 'pc-out-opus3006', 'pc-out-opus3007', 'pc-out-opus3008', 'pc-out-opus3009',
  ].join('\n') + '\n');
  put(path.join(root, 'relay2_mirror_trim_on.txt'), 'Board fixture');
  const trimScript = put(path.join(fixture, 'relay2-pretrim.ps1'), [prelude,
    'Invoke-RelayMirrorTrim $false -Second',
  ].join('\n'));
  const trimLog = run(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', trimScript], undefined,
    { R455_TOOLS: tools, PC_TEST_SPACE_FREE_MB: '100000', PC_TEST_NOW: '2026-11-25T09:30:00Z' });
  assert.match(trimLog, /^relay2 mirror trim dropped 1 local branches/m, trimLog);
  assert.equal(run('git', ['--git-dir', mirror, 'for-each-ref', 'refs/heads/pc-out-opus3010']), '', 'trimmed branch left relay2-mirror.git');
  assert.notEqual(spawnSync('git', ['--git-dir', mirror, 'cat-file', '-e', trimmedOld.sha]).status, 0, 'compaction dropped trimmed commit from relay2-mirror.git');
  // Also drop local ref of fresh branch pc-out-opus3011 to prove <14d commit dates come from relay2-proof.git too.
  git(['update-ref', '-d', 'refs/heads/pc-out-opus3011', trimmedFresh.sha]);
  for (const f of ['relay2_mirror_trim_on.txt', 'relay_mirror_keep.txt']) fs.rmSync(path.join(root, f), { force: true });

  // Direct proofs: a folder on voidsworn-relay-2 proves there; one only on the old relay proves on the old mirror.
  const leafTree = run('git', ['--git-dir', mirror, 'mktree'], `100644 blob ${run('git', ['--git-dir', mirror, 'hash-object', '-w', '--stdin'], 'x')}\tf\n`);
  const dirTree = run('git', ['--git-dir', mirror, 'mktree'], `040000 tree ${leafTree}\tnewleaf\n`);
  git(['update-ref', 'refs/heads/pc-out-split', git(['commit-tree', dirTree, '-m', 'split'])]);

  // Stage 2: dry run (must not write relay2-proof.git), switch-off run (plan-only, even ancient recovery ref survives),
  // fail-closed blobless fetch test, then live run at T0 = 2026-11-25T09:30:00Z.
  const proofCache = path.join(root, 'relay2-proof.git');
  fs.rmSync(proofCache, { recursive: true, force: true });
  const stage2a = put(path.join(fixture, 'relay2-retention-2a.ps1'), [prelude,
    "foreach ($kb in '1048576', '45000000', '90000000') { $env:R2_SIZE_KB = $kb; Write-Relay2Size }",
    "Log ('pick new: ' + (Split-Path -Leaf (Select-DirectRelayMirror $root 'split' 'newleaf')))",
    "Log ('pick old: ' + (Split-Path -Leaf (Select-DirectRelayMirror $root 'split' 'oldleaf')))",
    "Log 'fixture: dry'", 'Invoke-Relay2Retention $true',
    "Log ('proof cache after dry: ' + (Test-Path -LiteralPath (Join-Path $root 'relay2-proof.git')))",
    "Log 'fixture: off'", 'Invoke-Relay2Retention $false',
    "Log ('proof cache after off: ' + (Test-Path -LiteralPath (Join-Path $root 'relay2-proof.git')))",
  ].join('\n'));
  const log2a = run(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', stage2a], undefined,
    { R455_TOOLS: tools, PC_TEST_GH: gh, PC_TEST_NOW: '2026-11-25T09:30:00Z' });
  const [head, dry, off] = log2a.split(/^fixture: .*\r?\n/m);
  assert.match(head, /^relay repo size: voidsworn-relay-2 is 1\.0 GB on GitHub/m, log2a);
  assert.match(head, /^WARNING: relay repo size: voidsworn-relay-2 is 42\.9 GB/m, log2a);
  assert.match(head, /^URGENT WARNING: relay repo size: voidsworn-relay-2 is 85\.8 GB/m, log2a);
  assert.match(head, /^pick new: relay2-mirror\.git$/m, log2a);
  assert.match(head, new RegExp(`^pick old: ${fs.existsSync(path.join(root, 'relay-mirror.git', 'HEAD')) ? 'relay-mirror' : 'relay2-mirror'}\\.git$`, 'm'), log2a);
  assert.match(dry, /^relay retention preview \(dry run\): \d+ pc-out branches on voidsworn-relay-2, 3 would go, kept: /m, log2a);
  assert.match(dry, /^relay retention would delete: pc-out-opus3001 /m, log2a);
  assert.match(dry, /^relay retention would delete: pc-out-opus3009 /m, log2a);
  assert.match(dry, /^relay retention would delete: pc-out-opus3010 /m, 'trimmed >14d branch still found by retention\n' + log2a);
  assert.equal((dry.match(/would delete: /g) || []).length, 3, log2a);
  for (const why of ['its issue is open', 'an open pull request names its issue', 'in relay2_keep.txt', 'named by a queued or running job',
    'no single issue number in its name', 'not in the PC mirror at the GitHub commit', 'under 14 days old', 'its issue state could not be read']) {
    assert(dry.includes(why), `kept because ${why}\n${log2a}`);
  }
  assert.match(dry, /^proof cache after dry: False/m, 'dry run must not create relay2-proof.git in root\n' + log2a);
  assert.match(dry, new RegExp(`^relay retention recovery kept ${legacyNoTime.ref} ${legacyNoTime.sha}: no deletion time, kept$`, 'm'), log2a);
  assert.match(dry, new RegExp(`^relay retention recovery kept ${badTimeRec.ref} ${badTimeRec.sha}: no deletion time, kept$`, 'm'), log2a);
  assert.match(dry, new RegExp(`^relay retention recovery kept ${badShaRec.ref} ${badShaRec.sha}: no deletion time, kept$`, 'm'), log2a);
  assert.match(dry, new RegExp(`^relay retention recovery would expire: ${ancientRec.ref} ${ancientRec.sha} `, 'm'), log2a);
  assert.match(off, /preview \(switched off until relay2_prune_on\.txt exists\)/, log2a);
  assert.doesNotMatch(off, /^relay retention deleted:/m, log2a);
  assert.doesNotMatch(off, /^relay retention recovery expired:/m, log2a);
  assert.match(off, /^proof cache after off: True/m, log2a);
  // With relay2_prune_on.txt off, even ancient recovery refs survive and GitHub branches stay untouched.
  assert.equal(run('git', ['--git-dir', mirror, 'rev-parse', ancientRec.ref]), ancientRec.sha, 'ancient recovery ref survives when relay2_prune_on.txt is off');
  assert.notEqual(run('git', ['ls-remote', relay2, 'refs/heads/pc-out-opus3010']), '', 'trimmed branch stays on GitHub while switch is off');
  // Verify relay2-proof.git is genuinely blobless: shot.png's blob must NOT be downloaded.
  const proofObjects = run('git', ['--git-dir', proofCache, 'cat-file', '--batch-all-objects', '--batch-check=%(objectname)']).split(/\r?\n/);
  assert(!proofObjects.includes(trimmedOld.blobSha), 'relay2-proof.git must not download the branch payload blob');
  assert(!proofObjects.includes(trimmedFresh.blobSha), 'relay2-proof.git must not download the fresh branch payload blob');

  // Fail-closed check: an uncached locally-absent branch whose blobless fetch fails is kept, never assumed old.
  const uncachedSha = run('git', ['--git-dir', relay2, 'commit-tree', run('git', ['--git-dir', relay2, 'mktree'], ''), '-m', 'uncached'], undefined, at('2026-10-01T00:00:00Z'));
  run('git', ['--git-dir', relay2, 'update-ref', 'refs/heads/pc-out-opus3012', uncachedSha]);
  run('git', ['--git-dir', relay2, 'config', 'uploadpack.allowFilter', 'false']);
  try {
    const failScript = put(path.join(fixture, 'relay2-failclosed.ps1'), [prelude, 'Invoke-Relay2Retention $true'].join('\n'));
    const failLog = run(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', failScript], undefined,
      { R455_TOOLS: tools, PC_TEST_GH: gh, PC_TEST_NOW: '2026-11-25T09:30:00Z' });
    assert.match(failLog, /commit date could not be read from GitHub/, failLog);
    assert.doesNotMatch(failLog, /would delete: pc-out-opus3012 /, failLog);
  } finally {
    run('git', ['--git-dir', relay2, 'config', 'uploadpack.allowFilter', 'true']);
    run('git', ['--git-dir', relay2, 'update-ref', '-d', 'refs/heads/pc-out-opus3012']);
  }

  // Stage 2b: live run at T0 = 2026-11-25T09:30:00Z with relay2_prune_on.txt ON.
  put(path.join(root, 'relay2_prune_on.txt'), 'Board fixture');
  const beforeLiveT0 = listRecoveryRefs(run, mirror);
  const stage2b = put(path.join(fixture, 'relay2-retention-2b.ps1'), [prelude,
    // The live plan sees 3009 closed; the recheck right before its delete sees it open again.
    "$original = (Get-Command Get-Relay2Plan -CommandType Function).ScriptBlock",
    "function Get-Relay2Plan($vt, $m, $o, $n, $d = $false) { $p = & $original $vt $m $o $n $d; $env:R2_REOPEN = '1'; return $p }",
    'Invoke-Relay2Retention $false',
  ].join('\n'));
  const liveT0 = run(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', stage2b], undefined,
    { R455_TOOLS: tools, PC_TEST_GH: gh, PC_TEST_NOW: '2026-11-25T09:30:00Z' });
  assert.match(liveT0, /^relay retention deleted: pc-out-opus3001 /m, liveT0);
  assert.match(liveT0, /^relay retention deleted: pc-out-opus3010 /m, liveT0);
  assert.match(liveT0, /^relay retention deleted 2 of 3 branch/m, liveT0);
  assert.equal(run('git', ['ls-remote', relay2, 'refs/heads/pc-out-opus3001']), '', 'pc-out-opus3001 left GitHub');
  assert.equal(run('git', ['ls-remote', relay2, 'refs/heads/pc-out-opus3010']), '', 'trimmed pc-out-opus3010 left GitHub');
  assert.equal(run('git', ['--git-dir', mirror, 'for-each-ref', 'refs/heads/pc-out-opus3001']), '', 'and the PC mirror branch');
  assert.equal(run('git', ['--git-dir', mirror, 'rev-parse', 'refs/relay2-deleted/pc-out-opus3001']), gone, 'PC keeps recovery copy for pc-out-opus3001');
  assert.equal(run('git', ['--git-dir', mirror, 'rev-parse', 'refs/relay2-deleted/pc-out-opus3010']), trimmedOld.sha, 'PC fetched full recovery copy for trimmed pc-out-opus3010');
  assert.equal(run('git', ['--git-dir', mirror, 'show', 'refs/relay2-deleted/pc-out-opus3010:shot.png']), trimmedPayload.trim(), 'recovery copy for trimmed branch holds full payload bytes');
  // Artoo on PR 3196: an issue reopened after the plan keeps the branch at the delete-time recheck.
  assert.match(liveT0, /^relay retention kept pc-out-opus3009: its issue is open again/m, liveT0);
  assert.notEqual(run('git', ['ls-remote', relay2, 'refs/heads/pc-out-opus3009']), '', 'the reopened branch stays on GitHub');
  for (const name of Object.keys(kept)) assert.notEqual(run('git', ['ls-remote', relay2, `refs/heads/${name}`]), '', `${name} stays on GitHub`);
  // Verify relay2_deleted_times.tsv recorded both new deletions atomically and removed expired ancientRec.
  const tsvAfterT0 = fs.readFileSync(tsvPath, 'utf8');
  assert.match(tsvAfterT0, new RegExp(`^refs/relay2-deleted/pc-out-opus3001\\t2026-11-25T09:30:00\\.0000000Z\\t${gone}$`, 'm'), tsvAfterT0);
  assert.match(tsvAfterT0, new RegExp(`^refs/relay2-deleted/pc-out-opus3010\\t2026-11-25T09:30:00\\.0000000Z\\t${trimmedOld.sha}$`, 'm'), tsvAfterT0);
  assert.doesNotMatch(tsvAfterT0, /pc-out-ancient/, tsvAfterT0);
  const afterLiveT0 = listRecoveryRefs(run, mirror);
  const droppedT0 = beforeLiveT0.filter(r => !afterLiveT0.includes(r)).sort();
  const loggedExpiredT0 = [...liveT0.matchAll(/^relay retention recovery expired: (refs\/relay2-deleted\/\S+) /gm)].map(m => m[1]).sort();
  assert.deepEqual(droppedT0, [ancientRec.ref], 'only the >30d valid-time recovery ref expired at T0');
  assert.deepEqual(loggedExpiredT0, droppedT0, 'prune log expired refs match dropped set exactly at T0');
  for (const r of [legacyNoTime, badTimeRec, badShaRec]) {
    assert.equal(run('git', ['--git-dir', mirror, 'rev-parse', r.ref]), r.sha, `${r.ref} survives missing/bad time`);
  }

  // Stage 3: advance PC_TEST_NOW to T0 + 29 days (2026-12-24). Commit dates are 2026-10-01 (84 days old!),
  // but deletion time is only 29 days ago -> both recovery refs MUST survive!
  // Keep pc-out-opus3007 and pc-out-opus3011 out of future-clock GitHub deletes (they age past 14d by Dec 24).
  put(path.join(root, 'relay2_keep.txt'), '# Board\nrelay2/pc-out-opus3004\nrelay2/pc-out-opus3007\nrelay2/pc-out-opus3011\n');
  const stage3 = put(path.join(fixture, 'relay2-retention-3.ps1'), [prelude, 'Invoke-Relay2Retention $false'].join('\n'));
  const liveT29 = run(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', stage3], undefined,
    { R455_TOOLS: tools, PC_TEST_GH: gh, PC_TEST_NOW: '2026-12-24T09:30:00Z', R2_REOPEN: '1' });
  assert.match(liveT29, /^relay retention recovery live: 5 recovery refs, 0 would expire, kept: .*under 30 days since deletion 2/m, liveT29);
  assert.equal(run('git', ['--git-dir', mirror, 'rev-parse', 'refs/relay2-deleted/pc-out-opus3001']), gone, '29d after deletion survives despite 84d commit date');
  assert.equal(run('git', ['--git-dir', mirror, 'rev-parse', 'refs/relay2-deleted/pc-out-opus3010']), trimmedOld.sha, '29d after deletion survives despite 84d commit date');

  // Stage 4a: advance PC_TEST_NOW to T0 + 31 days (2026-12-26) with relay2_prune_on.txt OFF -> recovery refs survive!
  fs.rmSync(path.join(root, 'relay2_prune_on.txt'), { force: true });
  const offT31 = run(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', stage3], undefined,
    { R455_TOOLS: tools, PC_TEST_GH: gh, PC_TEST_NOW: '2026-12-26T09:30:00Z', R2_REOPEN: '1' });
  assert.match(offT31, /^relay retention recovery preview \(switched off until relay2_prune_on\.txt exists\): 5 recovery refs, 2 would expire/m, offT31);
  assert.doesNotMatch(offT31, /^relay retention recovery expired:/m, offT31);
  assert.equal(run('git', ['--git-dir', mirror, 'rev-parse', 'refs/relay2-deleted/pc-out-opus3001']), gone, '31d recovery ref survives when relay2_prune_on.txt is off');
  assert.equal(run('git', ['--git-dir', mirror, 'rev-parse', 'refs/relay2-deleted/pc-out-opus3010']), trimmedOld.sha, '31d recovery ref survives when relay2_prune_on.txt is off');

  // Stage 4b: T0 + 31 days with relay2_prune_on.txt ON -> 30d+ recovery refs expire and log matches dropped set 1:1.
  put(path.join(root, 'relay2_prune_on.txt'), 'Board fixture');
  const beforeT31 = listRecoveryRefs(run, mirror);
  const liveT31 = run(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', stage3], undefined,
    { R455_TOOLS: tools, PC_TEST_GH: gh, PC_TEST_NOW: '2026-12-26T09:30:00Z', R2_REOPEN: '1' });
  const afterT31 = listRecoveryRefs(run, mirror);
  const droppedT31 = beforeT31.filter(r => !afterT31.includes(r)).sort();
  const loggedExpiredT31 = [...liveT31.matchAll(/^relay retention recovery expired: (refs\/relay2-deleted\/\S+) /gm)].map(m => m[1]).sort();
  assert.deepEqual(droppedT31, ['refs/relay2-deleted/pc-out-opus3001', 'refs/relay2-deleted/pc-out-opus3010'], liveT31);
  assert.deepEqual(loggedExpiredT31, droppedT31, 'prune log expired refs must match dropped set exactly\n' + liveT31);
  assert.match(liveT31, /^relay retention recovery expired 2 of 2 recovery ref\(s\)/m, liveT31);
  for (const r of [legacyNoTime, badTimeRec, badShaRec]) {
    assert.equal(run('git', ['--git-dir', mirror, 'rev-parse', r.ref]), r.sha, `${r.ref} never expires without a valid deletion time`);
    assert.match(liveT31, new RegExp(`^relay retention recovery kept ${r.ref} ${r.sha}: no deletion time, kept$`, 'm'), liveT31);
  }
  const tsvAfterT31 = fs.readFileSync(tsvPath, 'utf8');
  assert.doesNotMatch(tsvAfterT31, /pc-out-opus3001|pc-out-opus3010/, tsvAfterT31);

  for (const r of [legacyNoTime, badTimeRec, badShaRec]) git(['update-ref', '-d', r.ref]);
  fs.rmSync(tsvPath, { force: true });
  for (const f of ['relay2_prune_on.txt', 'relay2_keep.txt']) fs.rmSync(path.join(root, f), { force: true });
  fs.rmSync(path.join(root, 'queue_r2'), { recursive: true, force: true });
  console.log('PASS janitor_relay2_tests: relay-2 size logged with early warnings; retention plans from GitHub + blobless relay2-proof.git after local trim; recovery refs record deletion time atomically, expire 30d after deletion only when switched on, keep missing/unparseable times, and log every dropped ref');
}

function testRelay2RecoveryCollision({ put, run, shell, tools, fixture }) {
  // Issue 3397 run 2 (Artoo on PR 3462): never overwrite or move an existing recovery ref when a relay branch name is
  // reused with a new sha. Keep refs/relay2-deleted/<name>, write the new copy under refs/relay2-deleted/<name>@<short sha>,
  // record each copy by its own ref name, refuse GitHub delete on collision, and expire each copy only by its own receipt.
  const iso = path.join(fixture, 'r2-collision');
  const isoProfile = path.join(iso, 'profile');
  const isoRoot = path.join(isoProfile, 'Downloads', 'voidsworn_test');
  const isoTemp = path.join(iso, 'temp');
  const isoOrigin = path.join(iso, 'relay2-origin.git');
  const isoMirror = path.join(isoRoot, 'relay2-mirror.git');
  fs.mkdirSync(isoTemp, { recursive: true });
  fs.mkdirSync(isoRoot, { recursive: true });
  run('git', ['init', '-q', '--bare', isoOrigin]);
  run('git', ['--git-dir', isoOrigin, 'config', 'uploadpack.allowFilter', 'true']);
  run('git', ['init', '-q', '--bare', isoMirror]);
  run('git', ['--git-dir', isoMirror, 'remote', 'add', '--mirror=fetch', 'origin', isoOrigin]);

  const at = when => ({ GIT_COMMITTER_DATE: when, GIT_AUTHOR_DATE: when });
  const makeCommit = (repoDir, file, bytes, msg, when = '2026-10-01T00:00:00Z') => {
    const blob = run('git', ['--git-dir', repoDir, 'hash-object', '-w', '--stdin'], bytes);
    const tree = run('git', ['--git-dir', repoDir, 'mktree'], `100644 blob ${blob}\t${file}\n`);
    return run('git', ['--git-dir', repoDir, 'commit-tree', tree, '-m', msg], undefined, at(when));
  };

  const gh = put(path.join(iso, 'gh.ps1'), `
$global:LASTEXITCODE = 1
if ($args[0] -ne 'api') { return }
$rest = @($args | Select-Object -Skip 1)
if ($rest[0] -ceq 'repos/rcbailey12/voidsworn/issues/3397') { $global:LASTEXITCODE = 0; return '{"state":"closed"}' }
if ($rest -contains 'repos/rcbailey12/voidsworn/pulls?state=open&per_page=100' -and $rest -contains '--slurp') {
  $global:LASTEXITCODE = 0; return '[[]]'
}
`);
  put(path.join(isoRoot, 'relay2_prune_on.txt'), 'Board fixture');
  const runnerScript = put(path.join(iso, 'run.ps1'), [prelude, 'Invoke-Relay2Retention $false'].join('\n'));
  const baseEnv = {
    USERPROFILE: isoProfile,
    PC_TEST_RELAY2_SOURCE: isoOrigin,
    PC_RUN_TEMP: isoTemp,
    PC_TEST_JANITOR_TEMP_BASE: iso,
    PC_TEST_HELPER_VT: isoRoot,
    PC_TEST_GH: gh,
    R455_TOOLS: tools,
  };
  const runAt = nowIso => run(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', runnerScript], undefined,
    { ...baseEnv, PC_TEST_NOW: nowIso });

  const branchName = 'pc-out-opus3397';
  const primaryRef = `refs/relay2-deleted/${branchName}`;
  const tsvPath = path.join(isoMirror, 'relay2_deleted_times.tsv');

  // 1. First delete at T0 (2026-11-25): sha1 saved at refs/relay2-deleted/pc-out-opus3397.
  const sha1 = makeCommit(isoMirror, 'v1.txt', 'copy-one-3397\n', 'first copy');
  run('git', ['--git-dir', isoMirror, 'update-ref', `refs/heads/${branchName}`, sha1]);
  run('git', ['--git-dir', isoMirror, 'push', '-q', isoOrigin, `${sha1}:refs/heads/${branchName}`]);
  const log1 = runAt('2026-11-25T09:30:00Z');
  assert.match(log1, new RegExp(`^relay retention deleted: ${branchName} ${sha1} .*PC copy ${primaryRef}\\)$`, 'm'), log1);
  assert.equal(run('git', ['ls-remote', isoOrigin, `refs/heads/${branchName}`]), '', 'first branch deleted on GitHub');
  assert.equal(run('git', ['--git-dir', isoMirror, 'rev-parse', primaryRef]), sha1, 'first recovery copy saved');

  // 2. Reuse the SAME branch name with sha2 (local mirror has it) and delete at T1 = T0 + 10d (2026-12-05).
  const sha2 = makeCommit(isoMirror, 'v2.txt', 'copy-two-3397\n', 'second copy');
  assert.notEqual(sha2, sha1);
  const altRef2 = `${primaryRef}@${sha2.slice(0, 8)}`;
  run('git', ['--git-dir', isoMirror, 'update-ref', `refs/heads/${branchName}`, sha2]);
  run('git', ['--git-dir', isoMirror, 'push', '-q', isoOrigin, `${sha2}:refs/heads/${branchName}`]);
  const log2 = runAt('2026-12-05T09:30:00Z');
  assert.match(log2, new RegExp(`^relay retention deleted: ${branchName} ${sha2} .*PC copy ${altRef2}\\)$`, 'm'), log2);
  assert.equal(run('git', ['ls-remote', isoOrigin, `refs/heads/${branchName}`]), '', 'second GitHub delete accepted');
  // Both copies must still be recoverable with their exact bytes!
  assert.equal(run('git', ['--git-dir', isoMirror, 'rev-parse', primaryRef]), sha1, 'first recovery ref was NOT moved');
  assert.equal(run('git', ['--git-dir', isoMirror, 'show', `${primaryRef}:v1.txt`]), 'copy-one-3397', 'first copy bytes intact');
  assert.equal(run('git', ['--git-dir', isoMirror, 'rev-parse', altRef2]), sha2, 'second recovery ref saved under @<short sha>');
  assert.equal(run('git', ['--git-dir', isoMirror, 'show', `${altRef2}:v2.txt`]), 'copy-two-3397', 'second copy bytes intact');

  // 3. Reuse the SAME branch name with sha3 ONLY on origin (not in local mirror: proves the fetch path never overwrites).
  const sha3 = makeCommit(isoOrigin, 'v3.txt', 'copy-three-3397\n', 'third trimmed copy');
  assert.notEqual(sha3.slice(0, 8), sha2.slice(0, 8));
  const altRef3 = `${primaryRef}@${sha3.slice(0, 8)}`;
  run('git', ['--git-dir', isoOrigin, 'update-ref', `refs/heads/${branchName}`, sha3]);
  const log3 = runAt('2026-12-05T09:30:00Z');
  assert.match(log3, new RegExp(`^relay retention deleted: ${branchName} ${sha3} .*PC copy ${altRef3}\\)$`, 'm'), log3);
  assert.equal(run('git', ['ls-remote', isoOrigin, `refs/heads/${branchName}`]), '', 'third (fetched) GitHub delete accepted');
  assert.equal(run('git', ['--git-dir', isoMirror, 'rev-parse', primaryRef]), sha1, 'first ref still untouched after fetch path');
  assert.equal(run('git', ['--git-dir', isoMirror, 'rev-parse', altRef2]), sha2, 'second ref still untouched after fetch path');
  assert.equal(run('git', ['--git-dir', isoMirror, 'rev-parse', altRef3]), sha3, 'third copy fetched into unique @<short sha> ref');
  assert.equal(run('git', ['--git-dir', isoMirror, 'show', `${altRef3}:v3.txt`]), 'copy-three-3397', 'third copy payload intact');

  // Verify all receipts are present in relay2_deleted_times.tsv under their own ref names.
  const tsvAfterDeletes = fs.readFileSync(tsvPath, 'utf8');
  assert.match(tsvAfterDeletes, new RegExp(`^${primaryRef}\\t2026-11-25T09:30:00\\.0000000Z\\t${sha1}$`, 'm'), tsvAfterDeletes);
  assert.match(tsvAfterDeletes, new RegExp(`^${altRef2}\\t2026-12-05T09:30:00\\.0000000Z\\t${sha2}$`, 'm'), tsvAfterDeletes);
  assert.match(tsvAfterDeletes, new RegExp(`^${altRef3}\\t2026-12-05T09:30:00\\.0000000Z\\t${sha3}$`, 'm'), tsvAfterDeletes);

  // 4. Collision fail-closed: if both <name> and <name>@<short sha> already point to other shas, refuse GitHub delete and log collision.
  const sha4 = makeCommit(isoOrigin, 'v4.txt', 'copy-four-3397\n', 'fourth colliding copy');
  const blockerSha = makeCommit(isoMirror, 'blocker.txt', 'blocker-3397\n', 'collision blocker');
  const altRef4 = `${primaryRef}@${sha4.slice(0, 8)}`;
  run('git', ['--git-dir', isoMirror, 'update-ref', altRef4, blockerSha]);
  run('git', ['--git-dir', isoOrigin, 'update-ref', `refs/heads/${branchName}`, sha4]);
  const logCollision = runAt('2026-12-05T09:30:00Z');
  assert.match(logCollision, new RegExp(`^relay retention kept ${branchName}: recovery ref collision: `, 'm'), logCollision);
  assert.equal(run('git', ['ls-remote', isoOrigin, `refs/heads/${branchName}`]).slice(0, 40), sha4, 'GitHub branch NOT deleted on collision');
  assert.equal(run('git', ['--git-dir', isoMirror, 'rev-parse', primaryRef]), sha1, 'primary ref untouched on collision');
  assert.equal(run('git', ['--git-dir', isoMirror, 'rev-parse', altRef4]), blockerSha, 'colliding @<short sha> ref untouched');
  run('git', ['--git-dir', isoOrigin, 'update-ref', '-d', `refs/heads/${branchName}`, sha4]);
  run('git', ['--git-dir', isoMirror, 'update-ref', '-d', altRef4, blockerSha]);

  // 5. At T0 + 29d (2026-12-24): neither copy may expire under 30 days, and documented restore push works for both forms.
  const logT29 = runAt('2026-12-24T09:30:00Z');
  assert.match(logT29, /^relay retention recovery live: 3 recovery refs, 0 would expire, kept: under 30 days since deletion 3$/m, logT29);
  assert.equal(run('git', ['--git-dir', isoMirror, 'rev-parse', primaryRef]), sha1, 'primary ref survives at 29d');
  assert.equal(run('git', ['--git-dir', isoMirror, 'rev-parse', altRef2]), sha2, 'second ref survives at 19d');
  assert.equal(run('git', ['--git-dir', isoMirror, 'rev-parse', altRef3]), sha3, 'third ref survives at 19d');
  run('git', ['--git-dir', isoMirror, 'push', '-q', 'origin', `${primaryRef}:refs/heads/restored-v1`]);
  run('git', ['--git-dir', isoMirror, 'push', '-q', 'origin', `${altRef2}:refs/heads/restored-v2`]);
  assert.equal(run('git', ['--git-dir', isoOrigin, 'rev-parse', 'refs/heads/restored-v1']), sha1, 'primary recovery ref restores cleanly');
  assert.equal(run('git', ['--git-dir', isoOrigin, 'rev-parse', 'refs/heads/restored-v2']), sha2, '@<short sha> recovery ref restores cleanly');
  run('git', ['--git-dir', isoOrigin, 'update-ref', '-d', 'refs/heads/restored-v1']);
  run('git', ['--git-dir', isoOrigin, 'update-ref', '-d', 'refs/heads/restored-v2']);

  // 6. At T0 + 31d (2026-12-26): ONLY the first copy (31d since T0) expires; the @<short sha> copies (21d since T1) survive!
  const beforeT31 = listRecoveryRefs(run, isoMirror);
  const logT31 = runAt('2026-12-26T09:30:00Z');
  const afterT31 = listRecoveryRefs(run, isoMirror);
  const droppedT31 = beforeT31.filter(r => !afterT31.includes(r)).sort();
  const loggedT31 = [...logT31.matchAll(/^relay retention recovery expired: (refs\/relay2-deleted\/\S+) /gm)].map(m => m[1]).sort();
  assert.deepEqual(droppedT31, [primaryRef], logT31);
  assert.deepEqual(loggedT31, droppedT31, 'expired log matches dropped set at T0+31d\n' + logT31);
  assert.equal(run('git', ['--git-dir', isoMirror, 'rev-parse', altRef2]), sha2, 'second copy survives at 21d when first copy expires');
  assert.equal(run('git', ['--git-dir', isoMirror, 'rev-parse', altRef3]), sha3, 'third copy survives at 21d when first copy expires');
  const tsvAtT31 = fs.readFileSync(tsvPath, 'utf8');
  assert.doesNotMatch(tsvAtT31, new RegExp(`^${primaryRef}\\t`, 'm'), tsvAtT31);
  assert.match(tsvAtT31, new RegExp(`^${altRef2}\\t2026-12-05T09:30:00\\.0000000Z\\t${sha2}$`, 'm'), tsvAtT31);
  assert.match(tsvAtT31, new RegExp(`^${altRef3}\\t2026-12-05T09:30:00\\.0000000Z\\t${sha3}$`, 'm'), tsvAtT31);

  // 7. At T1 + 31d (2027-01-05): the @<short sha> copies expire by their own receipt lines and are named in the log.
  const beforeT41 = listRecoveryRefs(run, isoMirror);
  const logT41 = runAt('2027-01-05T09:30:00Z');
  const afterT41 = listRecoveryRefs(run, isoMirror);
  const droppedT41 = beforeT41.filter(r => !afterT41.includes(r)).sort();
  const loggedT41 = [...logT41.matchAll(/^relay retention recovery expired: (refs\/relay2-deleted\/\S+) /gm)].map(m => m[1]).sort();
  assert.deepEqual(droppedT41, [altRef2, altRef3].sort(), logT41);
  assert.deepEqual(loggedT41, droppedT41, 'expired log matches dropped @<short sha> set at T1+31d\n' + logT41);
  assert.deepEqual(afterT41, [], 'all recovery refs expired once past their own 30d window');
  assert.equal(fs.readFileSync(tsvPath, 'utf8').trim(), '', 'TSV receipts removed for expired @<short sha> refs');

  fs.rmSync(iso, { recursive: true, force: true });
  console.log('PASS janitor_relay2_tests: reused branch name never overwrites existing recovery ref; @<short sha> keeps all copies recoverable, logs collisions without deleting on GitHub, and expires each copy only by its own 30d receipt');
}

function testRelay2UncertainDelete({ put, run, shell, tools, fixture }) {
  // Issue 3397 run 3 (Artoo on PR 3462): when a GitHub delete push exits nonzero, check GitHub via ls-remote for
  // refs/heads/<name>. Roll back the newly created recovery ref ONLY when GitHub confirms the branch still exists
  // at the exact sha; otherwise keep the recovery ref with NO expiry receipt line (so it never expires) and log it
  // as "unconfirmed" (not "refused").
  const iso = path.join(fixture, 'r2-uncertain');
  const isoProfile = path.join(iso, 'profile');
  const isoRoot = path.join(isoProfile, 'Downloads', 'voidsworn_test');
  const isoTemp = path.join(iso, 'temp');
  const isoOrigin = path.join(iso, 'relay2-origin.git');
  const isoMirror = path.join(isoRoot, 'relay2-mirror.git');
  fs.mkdirSync(isoTemp, { recursive: true });
  fs.mkdirSync(isoRoot, { recursive: true });
  run('git', ['init', '-q', '--bare', isoOrigin]);
  run('git', ['--git-dir', isoOrigin, 'config', 'uploadpack.allowFilter', 'true']);
  run('git', ['init', '-q', '--bare', isoMirror]);
  run('git', ['--git-dir', isoMirror, 'remote', 'add', '--mirror=fetch', 'origin', isoOrigin]);

  const at = when => ({ GIT_COMMITTER_DATE: when, GIT_AUTHOR_DATE: when });
  const makeCommit = (repoDir, file, bytes, msg, when = '2026-10-01T00:00:00Z') => {
    const blob = run('git', ['--git-dir', repoDir, 'hash-object', '-w', '--stdin'], bytes);
    const tree = run('git', ['--git-dir', repoDir, 'mktree'], `100644 blob ${blob}\t${file}\n`);
    return run('git', ['--git-dir', repoDir, 'commit-tree', tree, '-m', msg], undefined, at(when));
  };

  const gh = put(path.join(iso, 'gh.ps1'), `
$global:LASTEXITCODE = 1
if ($args[0] -ne 'api') { return }
$rest = @($args | Select-Object -Skip 1)
if ($rest[0] -ceq 'repos/rcbailey12/voidsworn/issues/3397') { $global:LASTEXITCODE = 0; return '{"state":"closed"}' }
if ($rest -contains 'repos/rcbailey12/voidsworn/pulls?state=open&per_page=100' -and $rest -contains '--slurp') {
  $global:LASTEXITCODE = 0; return '[[]]'
}
`);
  put(path.join(isoRoot, 'relay2_prune_on.txt'), 'Board fixture');

  const dropName = 'pc-out-opus3397drop';
  const refusedName = 'pc-out-opus3397refused';
  const movedName = 'pc-out-opus3397moved';
  const netErrName = 'pc-out-opus3397neterr';

  // 1. dropName exists ONLY on origin (already trimmed locally): remote drops the ref before push returns an error.
  const shaDrop = makeCommit(isoOrigin, 'lost.txt', 'lost-response-payload-3397\n', 'dropped despite push error');
  run('git', ['--git-dir', isoOrigin, 'update-ref', `refs/heads/${dropName}`, shaDrop]);

  // 2. refusedName stays on origin at its exact sha when push returns an error -> recovery ref must roll back.
  const shaRefused = makeCommit(isoMirror, 'refused.txt', 'refused-payload-3397\n', 'refused delete');
  run('git', ['--git-dir', isoMirror, 'update-ref', `refs/heads/${refusedName}`, shaRefused]);
  run('git', ['--git-dir', isoMirror, 'push', '-q', isoOrigin, `${shaRefused}:refs/heads/${refusedName}`]);

  // 3. movedName changes to a different sha on origin when push fails -> old sha is no longer on origin -> keep pinned.
  const shaMovedOld = makeCommit(isoMirror, 'moved-old.txt', 'moved-old-payload-3397\n', 'moved old copy');
  const shaMovedNew = makeCommit(isoOrigin, 'moved-new.txt', 'moved-new-payload-3397\n', 'moved new copy');
  run('git', ['--git-dir', isoMirror, 'update-ref', `refs/heads/${movedName}`, shaMovedOld]);
  run('git', ['--git-dir', isoMirror, 'push', '-q', isoOrigin, `${shaMovedOld}:refs/heads/${movedName}`]);

  // 4. netErrName fails push AND post-push ls-remote fails -> keep recovery ref pinned as unconfirmed.
  const shaNetErr = makeCommit(isoMirror, 'neterr.txt', 'neterr-payload-3397\n', 'ls-remote failure after push error');
  run('git', ['--git-dir', isoMirror, 'update-ref', `refs/heads/${netErrName}`, shaNetErr]);
  run('git', ['--git-dir', isoMirror, 'push', '-q', isoOrigin, `${shaNetErr}:refs/heads/${netErrName}`]);

  // Install bare-repo pre-receive hook (LF only so both Git Bash on Windows and /bin/sh on Linux run it cleanly).
  const hookPath = path.join(isoOrigin, 'hooks', 'pre-receive');
  put(hookPath, [
    '#!/bin/sh',
    'while read old new ref; do',
    `  if [ "$ref" = "refs/heads/${dropName}" ]; then`,
    '    git update-ref -d "$ref" "$old"',
    '    echo "simulated lost response after remote drop" >&2',
    '    exit 1',
    '  fi',
    `  if [ "$ref" = "refs/heads/${movedName}" ]; then`,
    `    git update-ref "$ref" "${shaMovedNew}" "$old"`,
    '    echo "simulated concurrent branch update" >&2',
    '    exit 1',
    '  fi',
    `  if [ "$ref" = "refs/heads/${refusedName}" ] || [ "$ref" = "refs/heads/${netErrName}" ]; then`,
    '    echo "simulated remote rejection" >&2',
    '    exit 1',
    '  fi',
    'done',
    'exit 0',
    '',
  ].join('\n'));
  fs.chmodSync(hookPath, 0o755);

  const runnerScript = put(path.join(iso, 'run-uncertain.ps1'), [
    prelude,
    '$origReadOrigin = (Get-Command Read-OriginRelayRefs -CommandType Function).ScriptBlock',
    'function Read-OriginRelayRefs($pattern, [switch]$Legacy, [switch]$Second) {',
    `  if ($env:R2_FAIL_LS_REMOTE -eq '1' -and $pattern -ceq 'refs/heads/${netErrName}') { throw 'simulated ls-remote failure' }`,
    '  return (& $origReadOrigin $pattern -Legacy:$Legacy -Second:$Second)',
    '}',
    'Invoke-Relay2Retention $false',
  ].join('\n'));
  const baseEnv = {
    USERPROFILE: isoProfile,
    PC_TEST_RELAY2_SOURCE: isoOrigin,
    PC_RUN_TEMP: isoTemp,
    PC_TEST_JANITOR_TEMP_BASE: iso,
    PC_TEST_HELPER_VT: isoRoot,
    PC_TEST_GH: gh,
    R455_TOOLS: tools,
  };
  const runAt = (nowIso, extra = {}) => run(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', runnerScript], undefined,
    { ...baseEnv, PC_TEST_NOW: nowIso, ...extra });

  const tsvPath = path.join(isoMirror, 'relay2_deleted_times.tsv');
  const logT0 = runAt('2026-11-25T09:30:00Z', { R2_FAIL_LS_REMOTE: '1' });

  // Verify dropName: remote dropped it, recovery ref remains with full payload, NO receipt line, logged as unconfirmed.
  assert.equal(run('git', ['ls-remote', isoOrigin, `refs/heads/${dropName}`]), '', 'remote dropped the ref before push failed');
  assert.equal(run('git', ['--git-dir', isoMirror, 'rev-parse', `refs/relay2-deleted/${dropName}`]), shaDrop, 'recovery ref stays pinned after uncertain drop');
  assert.equal(run('git', ['--git-dir', isoMirror, 'show', `refs/relay2-deleted/${dropName}:lost.txt`]), 'lost-response-payload-3397', 'uncertain recovery ref preserves exact payload bytes');
  assert.match(logT0, new RegExp(`^relay retention unconfirmed: ${dropName} ${shaDrop} .*GitHub no longer shows refs/heads/${dropName}`, 'm'), logT0);
  assert.doesNotMatch(logT0, new RegExp(`^relay retention kept ${dropName}: GitHub refused`, 'm'), logT0);
  assert.match(logT0, new RegExp(`^relay retention recovery kept refs/relay2-deleted/${dropName} ${shaDrop}: no deletion time, kept$`, 'm'), logT0);

  // Verify refusedName: remote still holds the exact sha -> recovery ref rolled back, logged as refused (not unconfirmed).
  assert.equal(run('git', ['ls-remote', isoOrigin, `refs/heads/${refusedName}`]).slice(0, 40), shaRefused, 'remote still holds refused branch at exact sha');
  assert.equal(run('git', ['--git-dir', isoMirror, 'for-each-ref', `refs/relay2-deleted/${refusedName}`]), '', 'recovery ref rolled back when GitHub confirmed exact sha');
  assert.match(logT0, new RegExp(`^relay retention kept ${refusedName}: GitHub refused the delete `, 'm'), logT0);
  assert.doesNotMatch(logT0, new RegExp(`^relay retention unconfirmed: ${refusedName} `, 'm'), logT0);

  // Verify movedName: remote moved to a different sha -> recovery ref for old sha kept with no receipt, logged as unconfirmed.
  assert.equal(run('git', ['ls-remote', isoOrigin, `refs/heads/${movedName}`]).slice(0, 40), shaMovedNew, 'remote moved to new sha');
  assert.equal(run('git', ['--git-dir', isoMirror, 'rev-parse', `refs/relay2-deleted/${movedName}`]), shaMovedOld, 'old sha recovery ref stays pinned when remote moved');
  assert.match(logT0, new RegExp(`^relay retention unconfirmed: ${movedName} ${shaMovedOld} .*GitHub now shows refs/heads/${movedName} at ${shaMovedNew}, not ${shaMovedOld}`, 'm'), logT0);
  assert.doesNotMatch(logT0, new RegExp(`^relay retention kept ${movedName}: GitHub refused`, 'm'), logT0);

  // Verify netErrName: ls-remote failed after push error -> recovery ref kept with no receipt, logged as unconfirmed.
  assert.equal(run('git', ['--git-dir', isoMirror, 'rev-parse', `refs/relay2-deleted/${netErrName}`]), shaNetErr, 'recovery ref stays pinned when ls-remote fails');
  assert.match(logT0, new RegExp(`^relay retention unconfirmed: ${netErrName} ${shaNetErr} .*GitHub ls-remote could not confirm refs/heads/${netErrName}`, 'm'), logT0);
  assert.doesNotMatch(logT0, new RegExp(`^relay retention kept ${netErrName}: GitHub refused`, 'm'), logT0);

  // None of the four failed pushes may write a receipt line in relay2_deleted_times.tsv.
  if (fs.existsSync(tsvPath)) {
    const tsv = fs.readFileSync(tsvPath, 'utf8');
    assert.doesNotMatch(tsv, new RegExp(`${dropName}|${refusedName}|${movedName}|${netErrName}`), tsv);
  }
  assert.match(logT0, /^relay retention deleted 0 of 4 branch\(es\) on voidsworn-relay-2$/m, logT0);

  // Advance 35 days with relay2_prune_on.txt ON: unconfirmed recovery refs have NO receipt line, so they NEVER expire.
  put(path.join(isoRoot, 'relay2_keep.txt'), `${refusedName}\n${movedName}\n${netErrName}\n`);
  const logT35 = runAt('2026-12-30T09:30:00Z');
  assert.match(logT35, /^relay retention recovery live: 3 recovery refs, 0 would expire, kept: no deletion time, kept 3$/m, logT35);
  assert.equal(run('git', ['--git-dir', isoMirror, 'rev-parse', `refs/relay2-deleted/${dropName}`]), shaDrop, 'unconfirmed drop recovery ref survives past 30 days');
  assert.equal(run('git', ['--git-dir', isoMirror, 'rev-parse', `refs/relay2-deleted/${movedName}`]), shaMovedOld, 'unconfirmed moved recovery ref survives past 30 days');
  assert.equal(run('git', ['--git-dir', isoMirror, 'rev-parse', `refs/relay2-deleted/${netErrName}`]), shaNetErr, 'unconfirmed ls-remote-error recovery ref survives past 30 days');

  fs.rmSync(iso, { recursive: true, force: true });
  console.log('PASS janitor_relay2_tests: failed push keeps recovery ref with no receipt as unconfirmed when remote drops, moves, or ls-remote fails, and rolls back only when remote confirms the exact sha');
}

function testRelay2UncertainDeleteReused({ put, run, shell, tools, fixture }) {
  // Issue 3397 runs 4-5 (Artoo on PR 3462): clear and verify any existing receipt line for the recovery ref BEFORE
  // the GitHub delete push (whether reused at the same sha or stale). If clearing or read-back verification fails,
  // skip the GitHub delete so the remote branch and recovery ref survive across passes. Only a confirmed successful
  // delete (push exit 0) writes the new receipt line (starting the 30-day clock); unconfirmed deletes stay receipt-free
  // and remain in the per-run protected set as a second guard.
  const iso = path.join(fixture, 'r2-uncertain-reused');
  const isoProfile = path.join(iso, 'profile');
  const isoRoot = path.join(isoProfile, 'Downloads', 'voidsworn_test');
  const isoTemp = path.join(iso, 'temp');
  const isoOrigin = path.join(iso, 'relay2-origin.git');
  const isoMirror = path.join(isoRoot, 'relay2-mirror.git');
  fs.mkdirSync(isoTemp, { recursive: true });
  fs.mkdirSync(isoRoot, { recursive: true });
  run('git', ['init', '-q', '--bare', isoOrigin]);
  run('git', ['--git-dir', isoOrigin, 'config', 'uploadpack.allowFilter', 'true']);
  run('git', ['init', '-q', '--bare', isoMirror]);
  run('git', ['--git-dir', isoMirror, 'remote', 'add', '--mirror=fetch', 'origin', isoOrigin]);

  const at = when => ({ GIT_COMMITTER_DATE: when, GIT_AUTHOR_DATE: when });
  const makeCommit = (repoDir, file, bytes, msg, when = '2026-10-01T00:00:00Z') => {
    const blob = run('git', ['--git-dir', repoDir, 'hash-object', '-w', '--stdin'], bytes);
    const tree = run('git', ['--git-dir', repoDir, 'mktree'], `100644 blob ${blob}\t${file}\n`);
    return run('git', ['--git-dir', repoDir, 'commit-tree', tree, '-m', msg], undefined, at(when));
  };
  // Seed origin via fetch from isoMirror's recovery ref (read-only on isoMirror) so isoMirror's --mirror=fetch
  // refspec never creates refs/heads/<name> on Linux or Windows, modeling an already-trimmed local mirror head.
  const seedRestoredReused = (name, file, bytes, msg) => {
    const sha = makeCommit(isoMirror, file, bytes, msg);
    const recRef = `refs/relay2-deleted/${name}`;
    run('git', ['--git-dir', isoMirror, 'update-ref', recRef, sha]);
    run('git', ['--git-dir', isoOrigin, 'fetch', '-q', '--no-tags', isoMirror, `${recRef}:refs/heads/${name}`]);
    assert.equal(run('git', ['--git-dir', isoMirror, 'for-each-ref', `refs/heads/${name}`]), '', 'local head is already trimmed');
    assert.equal(run('git', ['--git-dir', isoOrigin, 'rev-parse', `refs/heads/${name}`]), sha, 'origin holds restored branch');
    return { sha, recRef };
  };

  const gh = put(path.join(iso, 'gh.ps1'), `
$global:LASTEXITCODE = 1
if ($args[0] -ne 'api') { return }
$rest = @($args | Select-Object -Skip 1)
if ($rest[0] -ceq 'repos/rcbailey12/voidsworn/issues/3397') { $global:LASTEXITCODE = 0; return '{"state":"closed"}' }
if ($rest -contains 'repos/rcbailey12/voidsworn/pulls?state=open&per_page=100' -and $rest -contains '--slurp') {
  $global:LASTEXITCODE = 0; return '[[]]'
}
`);
  put(path.join(isoRoot, 'relay2_prune_on.txt'), 'Board fixture');

  const reusedName = 'pc-out-opus3397reused';
  const throwName = 'pc-out-opus3397throw';
  const silentVerifyName = 'pc-out-opus3397silent';
  const refusedReusedName = 'pc-out-opus3397refusedreused';
  const normalReusedName = 'pc-out-opus3397normalreused';

  // Variant 1: branch restored at the same sha as an existing recovery ref whose receipt is already past 30 days,
  // local head already trimmed, GitHub drops the branch while push reports an error.
  const { sha: shaReused, recRef: reusedRecRef } = seedRestoredReused(
    reusedName, 'reused.txt', 'reused-recovery-payload-3397\n', 'reused recovery copy',
  );

  // Refused-and-confirmed on an existing recovery ref (fresh receipt): must not roll back existing recovery ref.
  const { sha: shaRefusedReused, recRef: refusedReusedRecRef } = seedRestoredReused(
    refusedReusedName, 'refused-reused.txt', 'refused-reused-payload-3397\n', 'refused reused copy',
  );

  const tsvPath = path.join(isoMirror, 'relay2_deleted_times.tsv');
  put(tsvPath, [
    `${reusedRecRef}\t2026-10-01T00:00:00.0000000Z\t${shaReused}`,
    `${refusedReusedRecRef}\t2026-11-20T00:00:00.0000000Z\t${shaRefusedReused}`,
  ].join('\n') + '\n');

  const deleteAttemptsLog = path.join(isoOrigin, 'delete_attempts.log');
  const preDeleteCheckLog = path.join(isoOrigin, 'pre_delete_check.log');
  const hookPath = path.join(isoOrigin, 'hooks', 'pre-receive');
  put(hookPath, [
    '#!/bin/sh',
    'tsv="../profile/Downloads/voidsworn_test/relay2-mirror.git/relay2_deleted_times.tsv"',
    'while read old new ref; do',
    '  if [ "$new" = "0000000000000000000000000000000000000000" ]; then',
    '    echo "$ref" >> delete_attempts.log',
    `    if [ "$ref" = "refs/heads/${normalReusedName}" ]; then`,
    `      if [ -f "$tsv" ] && grep -F "refs/relay2-deleted/${normalReusedName}\t" "$tsv" >/dev/null 2>&1; then`,
    '        echo "RECEIPT_STILL_PRESENT" >> pre_delete_check.log',
    '        echo "old receipt was not cleared before push" >&2',
    '        exit 1',
    '      fi',
    '      echo "RECEIPT_ALREADY_CLEARED" >> pre_delete_check.log',
    '      exit 0',
    '    fi',
    `    if [ "$ref" = "refs/heads/${reusedName}" ] || [ "$ref" = "refs/heads/${throwName}" ] || [ "$ref" = "refs/heads/${silentVerifyName}" ]; then`,
    '      git update-ref -d "$ref" "$old"',
    '      echo "simulated lost response after remote drop" >&2',
    '      exit 1',
    '    fi',
    `    if [ "$ref" = "refs/heads/${refusedReusedName}" ]; then`,
    '      echo "simulated remote rejection" >&2',
    '      exit 1',
    '    fi',
    '  fi',
    'done',
    'exit 0',
    '',
  ].join('\n'));
  fs.chmodSync(hookPath, 0o755);

  const runnerScript = put(path.join(iso, 'run-uncertain-reused.ps1'), [
    prelude,
    '$origRemove = (Get-Command Remove-Relay2DeletedTimes -CommandType Function).ScriptBlock',
    'function Remove-Relay2DeletedTimes($relay2Mirror, $removed) {',
    "  if ($env:R2_THROW_REMOVE -eq '1') { throw 'simulated receipt removal failure' }",
    "  if ($env:R2_SILENT_NOOP_REMOVE -eq '1') { return }",
    '  return (& $origRemove $relay2Mirror $removed)',
    '}',
    'Invoke-Relay2Retention $false',
  ].join('\n'));
  const baseEnv = {
    USERPROFILE: isoProfile,
    PC_TEST_RELAY2_SOURCE: isoOrigin,
    PC_RUN_TEMP: isoTemp,
    PC_TEST_JANITOR_TEMP_BASE: iso,
    PC_TEST_HELPER_VT: isoRoot,
    PC_TEST_GH: gh,
    R455_TOOLS: tools,
  };
  const runAt = (nowIso, extra = {}) => run(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', runnerScript], undefined,
    { ...baseEnv, PC_TEST_NOW: nowIso, ...extra });

  // Run 1 (prune ON at T0 = 2026-11-25, 55 days after the old receipt): old receipt cleared before push;
  // on unconfirmed delete the reused recovery ref survives with no receipt and is not expired.
  const log1 = runAt('2026-11-25T09:30:00Z');
  assert.equal(run('git', ['ls-remote', isoOrigin, `refs/heads/${reusedName}`]), '', 'remote dropped restored branch before push error');
  assert.equal(run('git', ['--git-dir', isoMirror, 'rev-parse', reusedRecRef]), shaReused, 'reused recovery ref survives unconfirmed delete');
  assert.equal(run('git', ['--git-dir', isoMirror, 'show', `${reusedRecRef}:reused.txt`]), 'reused-recovery-payload-3397', 'reused recovery payload intact');
  const tsvAfter1 = fs.readFileSync(tsvPath, 'utf8');
  assert.doesNotMatch(tsvAfter1, new RegExp(`^${reusedRecRef}\\t`, 'm'), 'stale receipt cleared before delete for reused recovery ref\n' + tsvAfter1);
  assert.match(log1, new RegExp(`^relay retention unconfirmed: ${reusedName} ${shaReused} .*GitHub no longer shows refs/heads/${reusedName}`, 'm'), log1);
  assert.match(log1, new RegExp(`^relay retention recovery kept ${reusedRecRef} ${shaReused}: no deletion time, kept$`, 'm'), log1);
  assert.doesNotMatch(log1, new RegExp(`^relay retention recovery expired: ${reusedRecRef} `, 'm'), log1);

  // Refused-and-confirmed on reused recovery ref kept the existing recovery ref (not rolled back) and wrote no new receipt.
  assert.equal(run('git', ['ls-remote', isoOrigin, `refs/heads/${refusedReusedName}`]).slice(0, 40), shaRefusedReused, 'refused branch still on remote');
  assert.equal(run('git', ['--git-dir', isoMirror, 'rev-parse', refusedReusedRecRef]), shaRefusedReused, 'refused-and-confirmed does not roll back an already-existing recovery ref');
  assert.doesNotMatch(tsvAfter1, new RegExp(`^${refusedReusedRecRef}\\t`, 'm'), 'old receipt cleared before push and no new receipt written on refused delete\n' + tsvAfter1);
  assert.match(log1, new RegExp(`^relay retention kept ${refusedReusedName}: GitHub refused the delete `, 'm'), log1);

  // Run 2 (prune ON, later run): with its receipt gone, the reused recovery ref is still kept as "no deletion time, kept".
  put(path.join(isoRoot, 'relay2_keep.txt'), `${refusedReusedName}\n`);
  const log2 = runAt('2026-12-10T09:30:00Z');
  assert.equal(run('git', ['--git-dir', isoMirror, 'rev-parse', reusedRecRef]), shaReused, 'reused recovery ref still survives second run with prune on');
  assert.match(log2, new RegExp(`^relay retention recovery kept ${reusedRecRef} ${shaReused}: no deletion time, kept$`, 'm'), log2);
  assert.doesNotMatch(log2, new RegExp(`^relay retention recovery expired: ${reusedRecRef} `, 'm'), log2);

  // Variant 2 (run 5 items 4a + 4b): receipt removal throws BEFORE the GitHub delete push on a reused recovery ref
  // whose receipt is already >30d old. The GitHub delete must NOT run, both the remote branch and recovery ref survive
  // pass 1, and a second pass (prune on) over the same state still leaves a recoverable copy.
  const { sha: shaThrow, recRef: throwRecRef } = seedRestoredReused(
    throwName, 'throw.txt', 'reused-throw-payload-3397\n', 'reused recovery copy when receipt clear throws',
  );
  put(tsvPath, `${throwRecRef}\t2026-10-01T00:00:00.0000000Z\t${shaThrow}\n`);
  fs.rmSync(deleteAttemptsLog, { force: true });

  // Pass 1 (throwing): GitHub delete must NOT run; remote branch and recovery ref both survive.
  const logThrow1 = runAt('2026-11-25T09:30:00Z', { R2_THROW_REMOVE: '1' });
  const attemptsAfterThrow1 = fs.existsSync(deleteAttemptsLog) ? fs.readFileSync(deleteAttemptsLog, 'utf8') : '';
  assert.doesNotMatch(attemptsAfterThrow1, new RegExp(`refs/heads/${throwName}`), 'GitHub delete push must not run when receipt removal throws\n' + attemptsAfterThrow1);
  assert.equal(run('git', ['ls-remote', isoOrigin, `refs/heads/${throwName}`]).slice(0, 40), shaThrow, 'remote branch survives when pre-delete receipt removal throws');
  assert.equal(run('git', ['--git-dir', isoMirror, 'rev-parse', throwRecRef]), shaThrow, 'reused recovery ref survives pass 1 when receipt removal throws');
  assert.equal(run('git', ['--git-dir', isoMirror, 'show', `${throwRecRef}:throw.txt`]), 'reused-throw-payload-3397', 'throw-variant payload intact after pass 1');
  assert.match(logThrow1, new RegExp(`^relay retention kept ${throwName}: could not clear old receipt for ${throwRecRef} \\(simulated receipt removal failure\\)$`, 'm'), logThrow1);
  assert.match(logThrow1, new RegExp(`^relay retention recovery kept ${throwRecRef} ${shaThrow}: could not clear old receipt this run$`, 'm'), logThrow1);
  assert.doesNotMatch(logThrow1, new RegExp(`^relay retention recovery expired: ${throwRecRef} `, 'm'), logThrow1);
  assert.match(logThrow1, /^relay retention recovery expired 0 of 1 recovery ref\(s\)$/m, logThrow1);

  // Pass 2a (prune ON, still throwing over the same state): still skips delete, both branch and recovery ref survive.
  const logThrow2a = runAt('2026-11-26T09:30:00Z', { R2_THROW_REMOVE: '1' });
  const attemptsAfterThrow2a = fs.existsSync(deleteAttemptsLog) ? fs.readFileSync(deleteAttemptsLog, 'utf8') : '';
  assert.doesNotMatch(attemptsAfterThrow2a, new RegExp(`refs/heads/${throwName}`), 'pass 2 still must not delete while receipt removal throws');
  assert.equal(run('git', ['ls-remote', isoOrigin, `refs/heads/${throwName}`]).slice(0, 40), shaThrow, 'remote branch still survives pass 2 when receipt removal throws');
  assert.equal(run('git', ['--git-dir', isoMirror, 'rev-parse', throwRecRef]), shaThrow, 'recovery ref still survives pass 2 when receipt removal throws');
  assert.match(logThrow2a, new RegExp(`^relay retention kept ${throwName}: could not clear old receipt for ${throwRecRef} `, 'm'), logThrow2a);

  // Pass 2b (prune ON, throw resolved over the same state; remote still simulates lost-response drop):
  // old receipt is cleared and verified before delete, then unconfirmed delete keeps the recovery ref with no receipt.
  const logThrow2b = runAt('2026-11-27T09:30:00Z');
  assert.equal(run('git', ['ls-remote', isoOrigin, `refs/heads/${throwName}`]), '', 'pass 2b attempted delete once receipt removal succeeded');
  assert.equal(run('git', ['--git-dir', isoMirror, 'rev-parse', throwRecRef]), shaThrow, 'recovery ref remains recoverable after pass 2b');
  assert.equal(run('git', ['--git-dir', isoMirror, 'show', `${throwRecRef}:throw.txt`]), 'reused-throw-payload-3397', 'payload remains intact after pass 2b');
  assert.doesNotMatch(fs.readFileSync(tsvPath, 'utf8'), new RegExp(`^${throwRecRef}\\t`, 'm'), 'old receipt cleared on pass 2b');
  assert.match(logThrow2b, new RegExp(`^relay retention unconfirmed: ${throwName} ${shaThrow} `, 'm'), logThrow2b);
  assert.match(logThrow2b, new RegExp(`^relay retention recovery kept ${throwRecRef} ${shaThrow}: no deletion time, kept$`, 'm'), logThrow2b);

  // Pass 3 (prune ON, 40 days later): recovery ref still survives with no deletion time.
  const logThrow3 = runAt('2027-01-06T09:30:00Z');
  assert.equal(run('git', ['--git-dir', isoMirror, 'rev-parse', throwRecRef]), shaThrow, 'recovery ref still survives pass 3 past 30 days');
  assert.match(logThrow3, new RegExp(`^relay retention recovery kept ${throwRecRef} ${shaThrow}: no deletion time, kept$`, 'm'), logThrow3);

  // Variant 2b (read-back verify catches silent no-op removal): Remove-Relay2DeletedTimes does not throw but leaves
  // the old receipt line in place; verify fails, GitHub delete does not run, and both branch and ref survive.
  const { sha: shaSilent, recRef: silentRecRef } = seedRestoredReused(
    silentVerifyName, 'silent.txt', 'silent-verify-payload-3397\n', 'reused recovery copy when verify fails',
  );
  put(tsvPath, `${silentRecRef}\t2026-10-01T00:00:00.0000000Z\t${shaSilent}\n`);
  fs.rmSync(deleteAttemptsLog, { force: true });
  const logSilent = runAt('2026-11-25T09:30:00Z', { R2_SILENT_NOOP_REMOVE: '1' });
  const attemptsAfterSilent = fs.existsSync(deleteAttemptsLog) ? fs.readFileSync(deleteAttemptsLog, 'utf8') : '';
  assert.doesNotMatch(attemptsAfterSilent, new RegExp(`refs/heads/${silentVerifyName}`), 'GitHub delete must not run when read-back verify fails');
  assert.equal(run('git', ['ls-remote', isoOrigin, `refs/heads/${silentVerifyName}`]).slice(0, 40), shaSilent, 'remote branch survives when read-back verify fails');
  assert.equal(run('git', ['--git-dir', isoMirror, 'rev-parse', silentRecRef]), shaSilent, 'recovery ref survives when read-back verify fails');
  assert.match(logSilent, new RegExp(`^relay retention kept ${silentVerifyName}: could not clear old receipt for ${silentRecRef} \\(old receipt still present in relay2_deleted_times\\.tsv\\)$`, 'm'), logSilent);
  assert.match(logSilent, new RegExp(`^relay retention recovery kept ${silentRecRef} ${shaSilent}: could not clear old receipt this run$`, 'm'), logSilent);
  // Keep silentVerifyName out of Variant 3's clock advances.
  put(path.join(isoRoot, 'relay2_keep.txt'), `${refusedReusedName}\n${silentVerifyName}\n`);
  run('git', ['--git-dir', isoMirror, 'update-ref', '-d', silentRecRef, shaSilent]);

  // Variant 3 (run 5 item 4c): normal reused-ref path where GitHub delete succeeds (exit 0).
  // Old >30d receipt is cleared BEFORE the GitHub delete push (verified by pre-receive hook), and the new receipt
  // is written ONLY after the confirmed delete (restarting the 30-day clock from T0).
  const { sha: shaNormal, recRef: normalRecRef } = seedRestoredReused(
    normalReusedName, 'normal.txt', 'normal-reused-payload-3397\n', 'normal reused recovery copy',
  );
  put(tsvPath, `${normalRecRef}\t2026-10-01T00:00:00.0000000Z\t${shaNormal}\n`);
  fs.rmSync(preDeleteCheckLog, { force: true });

  const logNormalT0 = runAt('2026-11-25T09:30:00Z');
  assert.equal(fs.readFileSync(preDeleteCheckLog, 'utf8').trim(), 'RECEIPT_ALREADY_CLEARED', 'old receipt must be cleared BEFORE GitHub delete push executes');
  assert.equal(run('git', ['ls-remote', isoOrigin, `refs/heads/${normalReusedName}`]), '', 'confirmed delete removed remote branch');
  assert.equal(run('git', ['--git-dir', isoMirror, 'rev-parse', normalRecRef]), shaNormal, 'reused recovery ref survives confirmed delete');
  assert.equal(run('git', ['--git-dir', isoMirror, 'show', `${normalRecRef}:normal.txt`]), 'normal-reused-payload-3397', 'normal reused payload intact');
  assert.match(logNormalT0, new RegExp(`^relay retention deleted: ${normalReusedName} ${shaNormal} `, 'm'), logNormalT0);
  const tsvAfterNormalT0 = fs.readFileSync(tsvPath, 'utf8');
  assert.match(tsvAfterNormalT0, new RegExp(`^${normalRecRef}\\t2026-11-25T09:30:00\\.0000000Z\\t${shaNormal}$`, 'm'), 'new receipt written with T0 after confirmed delete\n' + tsvAfterNormalT0);
  assert.doesNotMatch(tsvAfterNormalT0, /2026-10-01/, 'old receipt date must not remain\n' + tsvAfterNormalT0);

  // At T0 + 29d: reused recovery ref still survives under its restarted 30-day clock.
  const logNormalT29 = runAt('2026-12-24T09:30:00Z');
  assert.equal(run('git', ['--git-dir', isoMirror, 'rev-parse', normalRecRef]), shaNormal, 'reused recovery ref survives at T0+29d');
  assert.match(logNormalT29, /under 30 days since deletion 1/, logNormalT29);

  // At T0 + 31d: reused recovery ref expires on its restarted 30-day receipt.
  const logNormalT31 = runAt('2026-12-26T09:30:00Z');
  assert.equal(run('git', ['--git-dir', isoMirror, 'for-each-ref', normalRecRef]), '', 'reused recovery ref expires at T0+31d');
  assert.match(logNormalT31, new RegExp(`^relay retention recovery expired: ${normalRecRef} ${shaNormal} \\(deleted 2026-11-25T09:30:00\\.0000000Z\\)$`, 'm'), logNormalT31);

  fs.rmSync(iso, { recursive: true, force: true });
  console.log('PASS janitor_relay2_tests: old receipt cleared and verified before GitHub delete (skipping delete if clear or verify fails so branch and ref survive across passes), new receipt written only after confirmed delete, and unconfirmed deletes stay receipt-free and protected');
}

module.exports = { testRelay2Retention, testRelay2RecoveryCollision, testRelay2UncertainDelete, testRelay2UncertainDeleteReused };
