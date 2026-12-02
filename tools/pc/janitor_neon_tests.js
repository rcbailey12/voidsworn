'use strict';
// Driven by janitor_r455_tests.js. All worktrees, Git refs and T3 state are in its TEMP fixture.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

function fixtureGitHub(fixture, put) {
  const records = put(path.join(fixture, 'neon-pulls.json'), '{}');
  const exe = put(path.join(fixture, 'neon-gh.ps1'), `
$global:LASTEXITCODE = 1
if ($args[0] -ne 'api' -or $args[1] -ne '--method' -or $args[2] -ne 'GET' -or
    $args[3] -cnotmatch '^repos/rcbailey12/voidsworn/pulls\\?state=all&head=([^&]+)&per_page=100$' -or
    $args -notcontains '--paginate' -or $args -notcontains '--slurp') { return }
$head = [uri]::UnescapeDataString($Matches[1])
$property = (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'neon-pulls.json') -Raw | ConvertFrom-Json).PSObject.Properties[$head]
if ($property -and $null -eq $property.Value) { return }
$page = @()
if ($property) { $page = @($property.Value) }
$global:LASTEXITCODE = 0
'[[],' + (ConvertTo-Json -InputObject $page -Depth 10 -Compress) + ']'
`);
  return { exe, records };
}

function testNeonDryRun({ git, workspace, t3, source, old, put, dateTree, seedThreads, simulate, github }) {
  const worktreeRoot = path.join(t3, 'worktrees', 't3_neon');
  const pulls = {};
  const threads = [];
  const refspecs = [];
  const base = git('-C', workspace, 'rev-parse', 'main');
  const tree = git('-C', workspace, 'rev-parse', 'main^{tree}');
  const topic = git('-C', workspace, 'commit-tree', tree, '-p', base, '-m', 'published fixture work');
  const privateTip = git('-C', workspace, 'commit-tree', tree, '-p', base, '-m', 'unpushed fixture work');
  const repo = { full_name: 'rcbailey12/voidsworn' };
  const marker = 'fedcba9876543210';
  function add(branch, { close = false, publish = true, changed = true, pullHead = false, state = 'completed', leaf } = {}) {
    const local = path.join(worktreeRoot, leaf || branch.replace('/', '-') + '-' + marker);
    const sha = !changed ? base : publish || pullHead ? topic : privateTip;
    git('-C', workspace, 'worktree', 'add', '-qb', branch, local, sha);
    const number = 900 + threads.length;
    if (publish || pullHead) refspecs.push(`refs/heads/${branch}:${pullHead ? `refs/pull/${number}/head` : `refs/heads/${branch}`}`);
    const pr = (state, head = sha) => ({ number, state, head: { ref: branch, sha: head, repo } });
    if (close) pulls['rcbailey12:' + branch] = [pr('closed')];
    const id = '23456789-1234-4567-89ab-' + String(threads.length).padStart(12, '0');
    const t = { local, branch, id, state, finished: old, pr };
    threads.push(t);
    return t;
  }
  const review = add('neon/review-art', { close: true });
  const round = add('neon/issue-900-r2', { publish: false, changed: false }); // reachable from origin/main
  const picks = add('neon/issue-901-picks', { close: true });
  const prompts = add('neon/issue-902-prompts', { close: true });
  const squash = add('neon/review-squashed', { close: true, publish: false, pullHead: true });
  const locked = add('neon/review-locked', { close: true });
  git('-C', workspace, 'worktree', 'lock', locked.local);
  add('neon/review-active', { close: true, state: 'running' });
  const seenByProcess = add('neon/review-process', { close: true });
  const shared = add('neon/review-shared', { close: true });
  threads.push({ ...shared, id: '23456789-1234-4567-89ab-999999999999', state: 'running',
    local: shared.local + path.sep + '.' });
  const open = add('neon/issue-903-r2', { close: true, changed: false });
  pulls['rcbailey12:' + open.branch].push(open.pr('open'));
  add('neon/review-no-close-proof');
  const stale = add('neon/issue-904-picks');
  pulls['rcbailey12:' + stale.branch] = [stale.pr('closed', base)];
  add('neon/issue-905-prompts', { close: true, publish: false });
  const unknown = add('neon/review-no-pr-answer', { changed: false });
  pulls['rcbailey12:' + unknown.branch] = null;
  const reflog = add('neon/review-reflog', { publish: false });
  git('-C', reflog.local, 'reset', '-q', '--hard', 'main');
  const dirty = add('neon/review-ignored', { close: true });
  put(path.join(dirty.local, 'godot/gen/local.bin'), 'not published');
  const hidden = add('neon/review-hidden', { close: true });
  git('-C', hidden.local, 'update-index', '--skip-worktree', 'tracked.txt');
  put(path.join(hidden.local, 'tracked.txt'), 'not published');
  add('neon/review-name', { close: true, leaf: 'neon-review-unrelated-' + marker });
  git('--git-dir', source, 'fetch', '-q', '--no-tags', workspace, ...refspecs);
  for (const t of threads) dateTree(path.resolve(t.local), new Date(old));
  put(github.records, JSON.stringify(pulls));
  seedThreads(threads);

  const log = simulate(`T3 Code (Beta).exe C:/fixture/t3code/server.asar/app\nagent "${seenByProcess.local}"`, `
$source = [IO.File]::ReadAllText((Join-Path $env:R455_TOOLS 'janitor.ps1'))
$definitions = $source.Substring(0, $source.IndexOf(([string][char]10) + '$trigger = $args[0]')).Replace('$PSScriptRoot', '$env:R455_TOOLS')
. ([scriptblock]::Create($definitions))
$root = Join-Path $env:USERPROFILE 'Downloads/voidsworn_test'
$script:clock = [Diagnostics.Stopwatch]::StartNew()
$script:commandLines = Get-CommandLines
# The full R455 test exercises the network timeout wrapper. This preview only reads a local bare Git fixture.
function Invoke-BoundedMirrorGit([string[]]$words, $seconds, $step, [switch]$NativeGit) {
  $lines = @(Read-CleanupGit $words)
  return @{ Code = $gitExit; Lines = $lines }
}
Clear-NeonThreads ([DateTime]::Parse($env:PC_TEST_JANITOR_NOW).ToUniversalTime()) $true '' 300

# Exercise live decisions for one eligible worktree without ever calling Git remove.
function Get-Rotated($items, $names, $start) { $items | Where-Object { $_.branch -ceq 'neon/review-art' } }
$readGit = (Get-Item Function:Read-CleanupGit).ScriptBlock
$t3Open = 'T3 Code (Beta).exe C:/fixture/t3code/server.asar/app'
function Read-CleanupGit([string[]]$words) {
  if ($words[2] -eq 'worktree' -and $words[3] -eq 'remove') { throw 'fixture intercepted Git remove' }
  & $readGit $words
  if ($script:openDuringStatus -and $words[2] -eq 'status') {
    $env:PC_TEST_COMMAND_LINES = $t3Open
    Log 'fixture opened T3 after Git status'
  }
}
$now = [DateTime]::Parse($env:PC_TEST_JANITOR_NOW).ToUniversalTime()
foreach ($scenario in @('already open', 'opens after status', 'closed')) {
  Log "fixture live: $scenario"
  $env:PC_TEST_COMMAND_LINES = if ($scenario -eq 'already open') { $t3Open } else { 'fixture' }
  $script:commandLines = Get-CommandLines
  $script:openDuringStatus = $scenario -eq 'opens after status'
  Clear-NeonThreads $now $false '' 300
}
`);
  const actual = log.split(/\r?\n/).flatMap(line => {
    const match = /^Neon worktree would remove: (.*) \(.*\)$/.exec(line);
    return match ? [match[1]] : [];
  });
  assert.deepEqual(actual.sort(), [review, round, picks, prompts, squash].map(t => t.local).sort(), log);
  for (const t of threads) assert(fs.existsSync(t.local), `preview touched ${t.local}`);
  assert.match(log, /Neon branch has an open pull request/);
  assert.match(log, /worktree HEAD or reflog is not proven on origin/);
  const [, alreadyOpen, opensLate, closed] = log.split(/^fixture live: .*\r?\n/m);
  assert.match(opensLate, /fixture opened T3 after Git status/, log);
  assert.match(closed, /fixture intercepted Git remove/, log);
  for (const live of [alreadyOpen, opensLate]) {
    assert.doesNotMatch(live, /fixture intercepted Git remove/, log);
    assert.match(live, /Neon kept: .*T3 is open/, log);
  }
  console.log('PASS janitor_neon_tests: T3-open preview nominates only finished worktrees, and live removal requires T3 to be closed');
}

module.exports = { fixtureGitHub, testNeonDryRun };
