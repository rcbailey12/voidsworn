'use strict';
// Driven by janitor_r455_tests.js. All worktrees, Git refs and T3 state are in its TEMP fixture.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

function fixtureGitHub(fixture, put) {
  const records = put(path.join(fixture, 'neon-pulls.json'), '{}');
  put(path.join(fixture, 'issue-states.json'), '{}');
  const exe = put(path.join(fixture, 'neon-gh.ps1'), `
$global:LASTEXITCODE = 1
# Issue 3076: KEEP notes on export folders look up one issue's state.
if ($args[0] -eq 'api' -and $args[3] -cmatch '^repos/rcbailey12/voidsworn/issues/([1-9][0-9]*)$') {
  $state = (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'issue-states.json') -Raw | ConvertFrom-Json).PSObject.Properties[$Matches[1]]
  if (-not $state) { return }
  $global:LASTEXITCODE = 0
  return (ConvertTo-Json -Compress -InputObject @{ number = [int]$Matches[1]; state = $state.Value })
}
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
  // Issue 3076: T3 stays open. A finished thread's worktree goes once idle 2 h with its branch pushed and its tree clean
  // (ignored caches allowed, an open PR allowed); unpushed or changed work is saved as patches first and goes after 24 h.
  const now = Date.parse('2026-11-25T09:30:00Z');
  const hoursAgo = h => new Date(now - h * 3600e3).toISOString();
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
  function add(branch, { close = false, publish = true, changed = true, pullHead = false, state = 'completed', leaf, finished = old } = {}) {
    const local = path.join(worktreeRoot, leaf || branch.replace('/', '-') + '-' + marker);
    const sha = !changed ? base : publish || pullHead ? topic : privateTip;
    git('-C', workspace, 'worktree', 'add', '-qb', branch, local, sha);
    const number = 900 + threads.length;
    if (publish || pullHead) refspecs.push(`refs/heads/${branch}:${pullHead ? `refs/pull/${number}/head` : `refs/heads/${branch}`}`);
    const pr = (state, head = sha) => ({ number, state, head: { ref: branch, sha: head, repo } });
    if (close) pulls['rcbailey12:' + branch] = [pr('closed')];
    const id = '23456789-1234-4567-89ab-' + String(threads.length).padStart(12, '0');
    const t = { local, branch, id, state, finished, pr };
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
  const active = add('neon/review-active', { close: true, state: 'running' });
  const seenByProcess = add('neon/review-process', { close: true });
  const shared = add('neon/review-shared', { close: true });
  threads.push({ ...shared, id: '23456789-1234-4567-89ab-999999999999', state: 'running',
    local: shared.local + path.sep + '.' });
  const open = add('neon/issue-903-r2', { close: true });
  pulls['rcbailey12:' + open.branch].push(open.pr('open'));
  const noPr = add('neon/review-no-close-proof');
  const stale = add('neon/issue-904-picks');
  pulls['rcbailey12:' + stale.branch] = [stale.pr('closed', base)];
  const unknown = add('neon/review-no-pr-answer', { changed: false });
  pulls['rcbailey12:' + unknown.branch] = null;
  const ignored = add('neon/review-ignored', { close: true });
  put(path.join(ignored.local, 'godot/gen/local.bin'), 'rebuildable cache');
  const hidden = add('neon/review-hidden', { close: true });
  git('-C', hidden.local, 'update-index', '--skip-worktree', 'tracked.txt');
  put(path.join(hidden.local, 'tracked.txt'), 'not published');
  add('neon/review-name', { close: true, leaf: 'neon-review-unrelated-' + marker });
  // Work that is not on GitHub: saved, then removed after a day idle; kept (saved) before that.
  const oldWork = add('neon/issue-905-prompts', { close: true, publish: false });
  put(path.join(oldWork.local, 'notes/new.md'), 'unpushed note\n');
  put(path.join(oldWork.local, 'tracked.txt'), 'edited\n');
  const reflog = add('neon/review-reflog', { publish: false });
  git('-C', reflog.local, 'reset', '-q', '--hard', 'main');
  const freshWork = add('neon/issue-906-fresh', { close: true, finished: hoursAgo(5) });
  put(path.join(freshWork.local, 'tracked.txt'), 'edited five hours ago\n');
  const freshClean = add('neon/issue-907-clean', { close: true, finished: hoursAgo(3) });
  const tooFresh = add('neon/issue-908-busy', { close: true, finished: hoursAgo(1) });
  git('--git-dir', source, 'fetch', '-q', '--no-tags', workspace, ...refspecs);
  for (const t of threads) dateTree(path.resolve(t.local), new Date(t.finished));
  put(github.records, JSON.stringify(pulls));
  seedThreads(threads);

  const t3Open = 'T3 Code (Beta).exe C:/fixture/t3code/server.asar/app';
  const log = simulate(`${t3Open}\nagent "${seenByProcess.local}"`, `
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
$now = [DateTime]::Parse($env:PC_TEST_JANITOR_NOW).ToUniversalTime()
Log 'fixture: dry run'
Clear-NeonThreads $now $true '' 300
Log 'fixture: live run with T3 open'
Clear-NeonThreads $now $false '' 300
`);
  const [, dry, live] = log.split(/^fixture: .*\r?\n/m);
  assert(live, log);
  const listed = (text, verb) => text.split(/\r?\n/).flatMap(line => {
    const match = new RegExp(`^Neon worktree ${verb}: (.*?) \\(`).exec(line);
    return match ? [match[1]] : [];
  }).sort();
  const removable = [review, round, picks, prompts, squash, open, noPr, stale, unknown, ignored, oldWork, reflog, freshClean];
  assert.deepEqual(listed(dry, 'would remove'), removable.map(t => t.local).sort(), log);
  assert.deepEqual(listed(live, 'removed'), removable.map(t => t.local).sort(), log);
  for (const t of removable) assert(!fs.existsSync(t.local), `live run kept ${t.local}\n${log}`);
  for (const t of [locked, active, seenByProcess, shared, hidden, freshWork, tooFresh]) {
    assert(fs.existsSync(t.local), `live run removed ${t.local}\n${log}`);
  }
  assert.match(live, /a running process names this folder/);
  assert.match(live, /worktree index could not prove that all tracked files are visible/);
  assert.doesNotMatch(live, /Neon (?:pass )?kept: .*T3 is open/, log);
  assert.match(live, new RegExp(`Neon kept: ${freshWork.local.replace(/[\\^$.*+?()[\]{}|]/g, '\\$&')} \\(unpushed or changed work saved in .*goes after 24 hours idle\\)`), log);

  // The saved work: commit patches and a change patch that applies to HEAD, one folder per worktree state.
  const saves = path.join(path.dirname(t3), 'Downloads', 'voidsworn_test', 'board', 'saved_neon_patches');
  const folders = fs.readdirSync(saves).sort();
  const savedFor = t => folders.filter(f => f.startsWith(path.basename(t.local) + '-')).map(f => path.join(saves, f));
  const [freshSave] = savedFor(freshWork);
  assert(freshSave && fs.existsSync(path.join(freshSave, 'worktree.patch')), `fresh work saved\n${folders}\n${log}`);
  assert.match(fs.readFileSync(path.join(freshSave, 'worktree.patch'), 'utf8'), /\+edited five hours ago/);
  const [oldSave] = savedFor(oldWork);
  assert(oldSave, `old work saved before removal\n${folders}\n${log}`);
  assert.match(fs.readFileSync(path.join(oldSave, 'worktree.patch'), 'utf8'), /notes\/new\.md[\s\S]*\+unpushed note/);
  assert.equal(fs.readdirSync(path.join(oldSave, 'commits')).length, 1, 'the unpushed commit is saved as a patch');
  assert.match(fs.readFileSync(path.join(oldSave, 'info.txt'), 'utf8'), /branch: neon\/issue-905-prompts/);
  assert.equal(git('-C', workspace, 'rev-parse', 'refs/heads/neon/issue-905-prompts'), privateTip, 'the branch ref stays in the T3 clone');
  assert.equal(savedFor(reflog).length, 1, 'a reset-away commit is saved too');
  assert.equal(folders.filter(f => f.startsWith('.')).length, 0, `no staging left behind: ${folders}`);
  console.log('PASS janitor_neon_tests: with T3 open, idle finished worktrees go (pushed and clean after 2 h; other work saved as patches, then after 24 h); live, locked, hidden and process-named ones stay');
}

module.exports = { fixtureGitHub, testNeonDryRun };
