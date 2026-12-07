'use strict';
// Dec 7 2026 (Ryan: use voidsworn-relay-2, don't fix the old relay repo). Driven by contrib/opus/tools/janitor_r455_tests.js
// inside its TEMP fixture (local Git remotes and a fake gh only): the janitor logs voidsworn-relay-2's size with early
// warnings, previews the retention prune until relay2_prune_on.txt exists, then deletes only old branches whose issue is
// closed and that nothing keeps; direct relay proofs pick the relay repo that holds the folder.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const prelude = [
  "$source = [IO.File]::ReadAllText((Join-Path $env:R455_TOOLS 'janitor.ps1'))",
  "$definitions = $source.Substring(0, $source.IndexOf([string][char]10 + '$trigger = $args[0]')).Replace('$PSScriptRoot', '$env:R455_TOOLS')",
  '. ([scriptblock]::Create($definitions))',
  "$root = Join-Path $env:USERPROFILE 'Downloads/voidsworn_test'",
  '$now = [DateTime]::Parse($env:PC_TEST_JANITOR_NOW).ToUniversalTime()',
].join('\n');

function testRelay2Retention({ root, relay2, put, run, shell, tools, fixture }) {
  const mirror = path.join(root, 'relay2-mirror.git');
  if (!fs.existsSync(path.join(mirror, 'HEAD'))) {
    run('git', ['init', '-q', '--bare', mirror]);
    run('git', ['--git-dir', mirror, 'remote', 'add', '--mirror=fetch', 'origin', relay2]);
  }
  const git = (args, extra = {}) => run('git', ['--git-dir', mirror, ...args], undefined, extra);
  const tree = run('git', ['--git-dir', mirror, 'mktree'], '');
  const at = when => ({ GIT_COMMITTER_DATE: when, GIT_AUTHOR_DATE: when });
  const branch = (name, { when = '2026-10-01T00:00:00Z', moved = false } = {}) => {
    const sha = git(['commit-tree', tree, '-m', name], at(when));
    git(['update-ref', `refs/heads/${name}`, sha]);
    git(['push', '-q', relay2, `${sha}:refs/heads/${name}`]);
    if (moved) {
      const next = run('git', ['--git-dir', relay2, 'commit-tree', tree, '-p', sha, '-m', name + ' moved'], undefined, at(when));
      run('git', ['--git-dir', relay2, 'update-ref', `refs/heads/${name}`, next]);
    }
    return sha;
  };
  const gone = branch('pc-out-opus3001');
  const kept = {
    'pc-out-opus3002': branch('pc-out-opus3002'), // issue open
    'pc-out-look3003r2': branch('pc-out-look3003r2'), // an open PR names #3003
    'pc-out-opus3004': branch('pc-out-opus3004'), // relay2_keep.txt
    'pc-out-opus3005': branch('pc-out-opus3005'), // a running queue job names it
    'pc-out-board_logs': branch('pc-out-board_logs'), // no issue number
    'pc-out-opus3006': branch('pc-out-opus3006', { moved: true }), // GitHub moved past the PC's copy
    'pc-out-opus3007': branch('pc-out-opus3007', { when: '2026-11-20T00:00:00Z' }), // under 14 days old
    'pc-out-opus3008': branch('pc-out-opus3008'), // GitHub cannot say the issue's state
  };
  const reopened = branch('pc-out-opus3009'); // closed at the plan, open again at the delete-time recheck
  const states = { 3009: 'closed', 3001: 'closed', 3002: 'open', 3003: 'closed', 3004: 'closed', 3005: 'closed', 3006: 'closed', 3007: 'closed' };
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
  // Direct proofs: a folder on voidsworn-relay-2 proves there; one only on the old relay proves on the old mirror.
  const leafTree = run('git', ['--git-dir', mirror, 'mktree'], `100644 blob ${run('git', ['--git-dir', mirror, 'hash-object', '-w', '--stdin'], 'x')}\tf\n`);
  const dirTree = run('git', ['--git-dir', mirror, 'mktree'], `040000 tree ${leafTree}\tnewleaf\n`);
  git(['update-ref', 'refs/heads/pc-out-split', git(['commit-tree', dirTree, '-m', 'split'])]);
  const script = put(path.join(fixture, 'relay2-retention.ps1'), [prelude,
    "foreach ($kb in '1048576', '45000000', '90000000') { $env:R2_SIZE_KB = $kb; Write-Relay2Size }",
    "Log ('pick new: ' + (Split-Path -Leaf (Select-DirectRelayMirror $root 'split' 'newleaf')))",
    "Log ('pick old: ' + (Split-Path -Leaf (Select-DirectRelayMirror $root 'split' 'oldleaf')))",
    "Log 'fixture: dry'", 'Invoke-Relay2Retention $true',
    "Log 'fixture: off'", 'Invoke-Relay2Retention $false',
    "[IO.File]::WriteAllText((Join-Path $root 'relay2_prune_on.txt'), 'Board fixture')",
    // The live plan sees 3009 closed; the recheck right before its delete sees it open again.
    "$original = (Get-Command Get-Relay2Plan -CommandType Function).ScriptBlock",
    "function Get-Relay2Plan($vt, $m, $o, $n) { $p = & $original $vt $m $o $n; $env:R2_REOPEN = '1'; return $p }",
    "Log 'fixture: live'", 'Invoke-Relay2Retention $false',
  ].join('\n'));
  const log = run(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', script], undefined,
    { R455_TOOLS: tools, PC_TEST_GH: gh });
  const [head, dry, off, live] = log.split(/^fixture: .*\r?\n/m);
  assert.match(head, /^relay repo size: voidsworn-relay-2 is 1\.0 GB on GitHub/m, log);
  assert.match(head, /^WARNING: relay repo size: voidsworn-relay-2 is 42\.9 GB/m, log);
  assert.match(head, /^URGENT WARNING: relay repo size: voidsworn-relay-2 is 85\.8 GB/m, log);
  assert.match(head, /^pick new: relay2-mirror\.git$/m, log);
  assert.match(head, new RegExp(`^pick old: ${fs.existsSync(path.join(root, 'relay-mirror.git', 'HEAD')) ? 'relay-mirror' : 'relay2-mirror'}\\.git$`, 'm'), log);
  assert.match(dry, /^relay retention preview \(dry run\): \d+ pc-out branches on voidsworn-relay-2, 2 would go, kept: /m, log);
  assert.match(dry, /^relay retention would delete: pc-out-opus3001 /m, log);
  assert.match(dry, /^relay retention would delete: pc-out-opus3009 /m, log);
  assert.equal((dry.match(/would delete: /g) || []).length, 2, log);
  for (const why of ['its issue is open', 'an open pull request names its issue', 'in relay2_keep.txt', 'named by a queued or running job',
    'no single issue number in its name', 'not in the PC mirror at the GitHub commit', 'under 14 days old', 'its issue state could not be read']) {
    assert(dry.includes(why), `kept because ${why}\n${log}`);
  }
  assert.match(off, /preview \(switched off until relay2_prune_on\.txt exists\)/, log);
  assert.doesNotMatch(off, /deleted/, log);
  assert.match(live, /^relay retention deleted: pc-out-opus3001 /m, log);
  assert.match(live, /^relay retention deleted 1 of 2 branch/m, log);
  assert.equal(run('git', ['ls-remote', relay2, 'refs/heads/pc-out-opus3001']), '', 'the branch left GitHub (the fixture origin)');
  assert.equal(run('git', ['--git-dir', mirror, 'for-each-ref', 'refs/heads/pc-out-opus3001']), '', 'and the PC mirror branch');
  assert.equal(run('git', ['--git-dir', mirror, 'rev-parse', 'refs/relay2-deleted/pc-out-opus3001']), gone, 'the PC keeps a named recovery copy');
  // Artoo on PR 3196: an issue reopened after the plan keeps the branch at the delete-time recheck.
  assert.match(live, /^relay retention kept pc-out-opus3009: its issue is open again/m, log);
  assert.notEqual(run('git', ['ls-remote', relay2, 'refs/heads/pc-out-opus3009']), '', 'the reopened branch stays on GitHub');
  assert.ok(gone);
  for (const name of Object.keys(kept)) assert.notEqual(run('git', ['ls-remote', relay2, `refs/heads/${name}`]), '', `${name} stays on GitHub`);
  for (const f of ['relay2_prune_on.txt', 'relay2_keep.txt']) fs.rmSync(path.join(root, f));
  fs.rmSync(path.join(root, 'queue_r2'), { recursive: true });
  console.log('PASS janitor_relay2_tests: relay-2 size logged with early warnings; retention previews until switched on, then deletes only old branches of closed issues nothing keeps; direct proofs pick the relay repo holding the folder');
}

module.exports = { testRelay2Retention };
