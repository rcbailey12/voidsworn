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
  const existingIgnore = fs.readFileSync(path.join(workspace, '.gitignore'), 'utf8');
  put(path.join(workspace, '.gitignore'), existingIgnore + '*.uid\n*.import\n__pycache__/\n.relay/\n');
  put(path.join(workspace, 'godot/assets/ships/a4_props.gd'), 'extends Node\n');
  put(path.join(workspace, 'tools/fixture/helper.py'), 'VALUE = 1\n');
  git('-C', workspace, 'add', '.');
  git('-C', workspace, 'commit', '-qm', 'add tracked ship script, python helper and ignore rules');
  const base = git('-C', workspace, 'rev-parse', 'main');
  const tree = git('-C', workspace, 'rev-parse', 'main^{tree}');
  const topic = git('-C', workspace, 'commit-tree', tree, '-p', base, '-m', 'published fixture work');
  const privateWork = path.join(t3, 'private-fixture');
  git('-C', workspace, 'worktree', 'add', '-q', '--detach', privateWork, base);
  put(path.join(privateWork, 'local-only.txt'), 'unpublished commit');
  git('-C', privateWork, 'add', '.');
  git('-C', privateWork, 'commit', '-qm', 'unpushed fixture work');
  const privateTip = git('-C', privateWork, 'rev-parse', 'HEAD');
  const repo = { full_name: 'rcbailey12/voidsworn' };
  const marker = 'fedcba9876543210';
  function add(branch, { close = false, publish = true, changed = true, pullHead = false, state = 'completed', leaf, dir = worktreeRoot, finished = old } = {}) {
    const local = path.join(dir, leaf || branch.replace('/', '-') + '-' + marker);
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
  const pullOnly = add('neon/review-pull-only', { close: true, publish: false, pullHead: true });
  const squash = add('neon/review-squashed', { publish: false, changed: false, finished: hoursAgo(3) });
  git('-C', squash.local, 'mv', 'tracked.txt', 'landed binary.bin');
  const landed = Buffer.from([0, 0xff, 3, 10]);
  put(path.join(squash.local, 'landed binary.bin'), Buffer.from([0, 1]));
  git('-C', squash.local, 'add', '.');
  git('-C', squash.local, 'commit', '-qm', 'intermediate version');
  put(path.join(squash.local, 'landed binary.bin'), landed);
  git('-C', squash.local, 'commit', '-qam', 'landed version');
  const notLanded = add('neon/review-not-landed', { publish: false, changed: false, finished: hoursAgo(3) });
  git('-C', notLanded.local, 'mv', 'tracked.txt', 'landed binary.bin');
  put(path.join(notLanded.local, 'landed binary.bin'), Buffer.from([0, 0xff, 2, 10]));
  git('-C', notLanded.local, 'add', '.');
  git('-C', notLanded.local, 'commit', '-qm', 'one different byte');
  const oldPathSurvives = add('neon/review-retained-rename-source', { publish: false, changed: false, finished: hoursAgo(3) });
  git('-C', oldPathSurvives.local, 'mv', '.gitignore', 'landed binary.bin');
  put(path.join(oldPathSurvives.local, 'landed binary.bin'), landed);
  git('-C', oldPathSurvives.local, 'add', '.');
  git('-C', oldPathSurvives.local, 'commit', '-qm', 'main did not delete this source path');
  const locked = add('neon/review-locked', { close: true });
  git('-C', workspace, 'worktree', 'lock', locked.local);
  const active = add('neon/review-active', { close: true, state: 'running' });
  const seenByProcess = add('neon/review-process', { close: true });
  const finishedAgent = add('neon/review-agent-done', { close: true });
  const failedAgent = add('neon/review-agent-failed', { close: true, state: 'failed' });
  const newerAgent = add('neon/review-agent-newer', { close: true });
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
  const cache = put(path.join(ignored.local, 'godot/.godot/imported/local.bin'), 'rebuildable cache');
  git('-C', ignored.local, 'check-ignore', '--', cache);
  const copiedHull = add('neon/review-hull-copy');
  const ignoredHull = add('neon/review-ignored-hull');
  const changedHull = add('neon/review-changed-hull');
  const hullPath = 'godot/assets/ships/fixture/hull export.glb';
  const hullBytes = Buffer.from([0x67, 0x6c, 0x54, 0x46, 0, 0xff]);
  const changedBytes = Buffer.from([0x67, 0x6c, 0x54, 0x46, 0, 0xfe]);
  const soleExport = 'godot/assets/ships/fixture/sole export.glb';
  put(path.join(copiedHull.local, hullPath), hullBytes);
  put(path.join(copiedHull.local, hullPath + '.import'), '[remap]\n');
  put(path.join(changedHull.local, hullPath), changedBytes);
  put(path.join(ignoredHull.local, soleExport), hullBytes);
  assert.equal(git('-C', ignoredHull.local, 'check-ignore', '--', soleExport), soleExport);
  assert.equal(git('-C', ignoredHull.local, 'status', '--porcelain=v1'), '');
  const hidden = add('neon/review-hidden', { close: true });
  git('-C', hidden.local, 'update-index', '--skip-worktree', 'tracked.txt');
  put(path.join(hidden.local, 'tracked.txt'), 'not published');
  // Issue 3435: real T3 names (23-char truncated stems, renamed branches, 8..32 hex suffixes) go;
  // hand-named folders, folders outside worktreeRoot, and unregistered folders stay.
  const truncatedLeaf = add('neon/issue-912-look-r13e', { close: true, leaf: 'neon-issue-912-look-r13-' + marker });
  const truncatedDashLeaf = add('neon/issue-912-galaxy-look-r2b', { close: true, leaf: 'neon-issue-912-galaxy--' + marker });
  const renamedT3Code = add('neon/issue-913-renamed', { close: true, leaf: 't3code-a1b2c3d4-' + marker });
  const shortHexLeaf = add('neon/issue-914-short-hex', { close: true, leaf: 't3code-01234567' });
  const unmanagedLeaf = add('neon/review-name', { close: true, leaf: 'manual-checkout' });
  const outsideRoot = add('neon/issue-915-outside', { close: true, dir: path.join(t3, 'worktrees', 'outside-root') });
  const unregisteredLocal = path.join(worktreeRoot, 'neon-issue-916-unreg-' + marker);
  put(path.join(unregisteredLocal, 'note.txt'), 'not a registered git worktree');
  const unregisteredDir = {
    local: unregisteredLocal,
    branch: 'neon/issue-916-unreg',
    id: '23456789-1234-4567-89ab-' + String(threads.length).padStart(12, '0'),
    state: 'completed',
    finished: old,
  };
  threads.push(unregisteredDir);
  // Issue 3435: __pycache__/*.pyc is proven only when its .py source blob exists in HEAD. Ship .uid/.import
  // sidecars stay on exact byte proof (Artoo on PR 3439: they can carry local import settings or IDs).
  const shipSidecar = add('neon/issue-917-ship-sidecar', { close: true });
  put(path.join(shipSidecar.local, 'godot/assets/ships/a4_props.gd.uid'), 'uid://fixture\n');
  const pycCache = add('neon/issue-918-pyc', { close: true });
  put(path.join(pycCache.local, 'tools/fixture/__pycache__/helper.cpython-312.pyc'), Buffer.from([0xde, 0xad, 0xbe, 0xef]));
  const orphanSidecar = add('neon/issue-919-orphan-sidecar', { close: true });
  put(path.join(orphanSidecar.local, 'godot/assets/ships/fixture/orphan.glb.import'), '[remap]\n');
  const genSidecar = add('neon/issue-920-gen-sidecar', { close: true });
  put(path.join(genSidecar.local, 'godot/gen/rebuilt.res.uid'), 'uid://gen\n');
  const orphanPyc = add('neon/issue-921-orphan-pyc', { close: true });
  put(path.join(orphanPyc.local, 'tools/fixture/__pycache__/orphan.cpython-312.pyc'), Buffer.from([0xde, 0xad, 0xbe, 0xef]));
  const relayScratch = add('neon/issue-922-relay', { close: true });
  put(path.join(relayScratch.local, '.relay/pic.png'), 'downloaded relay picture');
  // Work that is not on GitHub: saved, then removed after a day idle; kept (saved) before that.
  const oldWork = add('neon/issue-905-prompts', { close: true, publish: false });
  put(path.join(oldWork.local, 'notes/new.md'), 'unpushed note\n');
  const rawNote = Buffer.from('first line\r\nsecond line\r\n');
  put(path.join(oldWork.local, 'notes/raw note.txt'), rawNote);
  put(path.join(oldWork.local, 'notes/.gitattributes'), '*.txt text eol=lf\n');
  put(path.join(oldWork.local, 'tracked.txt'), 'edited\n');
  const reflog = add('neon/review-reflog', { publish: false });
  git('-C', reflog.local, 'reset', '-q', '--hard', 'main');
  const freshWork = add('neon/issue-906-fresh', { close: true, finished: hoursAgo(5) });
  put(path.join(freshWork.local, 'tracked.txt'), 'edited five hours ago\n');
  const freshClean = add('neon/issue-907-clean', { close: true, finished: hoursAgo(3) });
  const tooFresh = add('neon/issue-908-busy', { close: true, finished: hoursAgo(1) });
  // Artoo on 68673f23: a file with one version staged and another on disk keeps both; a change after the save keeps the tree.
  const raced = add('neon/issue-909-race', { close: true });
  put(path.join(raced.local, 'tracked.txt'), 'before the save\n');
  const racedHull = add('neon/review-race-hull');
  put(path.join(racedHull.local, 'tracked.txt'), 'saved before a new bake\n');
  // Artoo on 9287b2b5: an unpublished merge (here reachable only from the reflog) is never removed.
  const merged = add('neon/issue-911-merge', { publish: false, changed: false });
  put(path.join(merged.local, 'side.txt'), 'side\n');
  git('-C', merged.local, 'add', 'side.txt');
  git('-C', merged.local, 'commit', '-qm', 'side');
  git('-C', merged.local, 'merge', '-q', '--no-ff', '-m', 'local merge', privateTip);
  git('-C', merged.local, 'reset', '-q', '--hard', 'main');
  const staged = add('neon/issue-910-staged', { close: true });
  put(path.join(staged.local, 'tracked.txt'), 'staged version\n');
  git('-C', staged.local, 'add', 'tracked.txt');
  put(path.join(staged.local, 'tracked.txt'), 'working version\n');
  git('-C', workspace, 'rm', '-q', 'tracked.txt');
  put(path.join(workspace, 'landed binary.bin'), landed);
  put(path.join(workspace, 'independent.txt'), 'unrelated main change');
  git('-C', workspace, 'add', '.');
  put(path.join(workspace, hullPath), hullBytes);
  git('-C', workspace, 'add', '-f', '--', hullPath);
  git('-C', workspace, 'commit', '-qm', 'independent squash of the landed files');
  git('--git-dir', source, 'fetch', '-q', '--no-tags', workspace, 'refs/heads/main:refs/heads/main', ...refspecs);
  for (const t of threads) dateTree(path.resolve(t.local), new Date(t.finished));
  put(github.records, JSON.stringify(pulls));
  seedThreads(threads);

  const log = simulate(`agent "${seenByProcess.local}"`, `
$source = [IO.File]::ReadAllText((Join-Path $env:R455_TOOLS 'janitor.ps1'))
$definitions = $source.Substring(0, $source.IndexOf(([string][char]10) + '$trigger = $args[0]')).Replace('$PSScriptRoot', '$env:R455_TOOLS')
. ([scriptblock]::Create($definitions))
$root = Join-Path $env:USERPROFILE 'Downloads/voidsworn_test'
$script:clock = [Diagnostics.Stopwatch]::StartNew()
$script:commandLines = Get-CommandLines
if ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT -and [IntPtr]::Size -eq 8) {
  $self = Get-Process -Id $PID
  $cwd = Get-NeonProcessDirectory ([pscustomobject]@{ Id = $PID; Created = $self.StartTime })
  if ($cwd.TrimEnd([char]92,[char]47) -ne [Environment]::CurrentDirectory.TrimEnd([char]92,[char]47)) { throw 'Windows process directory proof failed' }
}
$installed = Join-Path $env:USERPROFILE '.t3/tools/antigravity-acp/win32-x64/versions/${'a'.repeat(64)}/agy.exe'
$old = [DateTime]::Parse('${hoursAgo(60)}').ToUniversalTime()
$new = [DateTime]::Parse('${hoursAgo(1)}').ToUniversalTime()
function New-Worker($pidValue, $cwd, $created) {
  [pscustomobject]@{ Id = $pidValue; ParentId = 1; Created = $created; Name = 'agy.exe'; Image = $installed; Cwd = $cwd
    Line = '"' + $installed + '" acp --gemini-dir "fixture" --app-data-dir antigravity-acp' }
}
$script:workers = @(
  New-Worker 101 '${finishedAgent.local}' $old
  New-Worker 104 '${failedAgent.local}' $old
  New-Worker 105 '${newerAgent.local}' $new
  [pscustomobject]@{ Id = 102; ParentId = 101; Created = $old.AddMinutes(1); Name = 'T3 Code (Beta).exe'; Line = '"C:/fixture/T3 Code (Beta).exe" "C:/fixture/server.asar/apps/server/dist/bin.mjs" acp-mcp-bridge' }
  [pscustomobject]@{ Id = 103; ParentId = 101; Created = $old.AddMinutes(1); Name = 'T3 Code (Beta).exe'; Line = '"C:/fixture/T3 Code (Beta).exe" "C:/fixture/server.asar/apps/server/dist/bin.mjs" serve' }
)
function Get-CommandLines { return ,@($script:commandLines + $script:workers) }
function Get-NeonProcessDirectory($entry) { return $entry.Cwd }
function Stop-NeonProcess($entry, $dir, [switch]$agent) {
  Log "fixture stopped PID $($entry.Id)"
  $script:workers = @($script:workers | Where-Object { $_.Id -ne $entry.Id })
}
# Keep this worktree test in the T3-open state even on a PC with no T3 process.
# The full R455 fixture checks the real attachment guard with simulated process lists.
function Assert-NeonT3Closed { throw 'T3 is open' }
# The full R455 test exercises the network timeout wrapper. This preview only reads a local bare Git fixture.
function Invoke-BoundedMirrorGit([string[]]$words, $seconds, $step, [switch]$NativeGit) {
  $lines = @(Read-CleanupGit $words)
  return @{ Code = $gitExit; Lines = $lines }
}
$now = [DateTime]::Parse($env:PC_TEST_JANITOR_NOW).ToUniversalTime()
# Edit an already-changed file right after its save: the status text stays ' M', only the bytes differ.
$originalSave = (Get-Item Function:Save-NeonWork).ScriptBlock
function Save-NeonWork($dir, $branch, $head, $tips, $unpushed, $status, $dryRun) {
  $result = & $originalSave $dir $branch $head $tips $unpushed $status $dryRun
  if (-not $dryRun -and $dir.Name -like 'neon-issue-909-race-*') {
    [IO.File]::WriteAllText((Join-Path $dir.FullName 'tracked.txt'), "after the save\`n")
  }
  if (-not $dryRun -and $dir.Name -like 'neon-review-race-hull-*') {
    $export = Join-Path $dir.FullName '${soleExport}'
    $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $export))
    [IO.File]::WriteAllBytes($export, [byte[]]@(${[...hullBytes].join(', ')}))
  }
  return $result
}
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
  const removable = [review, round, picks, prompts, squash, pullOnly, open, noPr, stale, unknown, ignored, copiedHull, oldWork, reflog,
    freshClean, staged, finishedAgent, truncatedLeaf, truncatedDashLeaf, renamedT3Code, shortHexLeaf, pycCache];
  assert.deepEqual(listed(dry, 'would remove'), [...removable, raced, racedHull].map(t => t.local).sort(), log);
  assert.deepEqual(listed(live, 'removed'), removable.map(t => t.local).sort(), log);
  for (const t of removable) assert(!fs.existsSync(t.local), `live run kept ${t.local}\n${log}`);
  assert.deepEqual(fs.readFileSync(path.join(ignoredHull.local, soleExport)), hullBytes);
  assert.deepEqual(fs.readFileSync(path.join(changedHull.local, hullPath)), changedBytes);
  assert.deepEqual(fs.readFileSync(path.join(racedHull.local, soleExport)), hullBytes);
  assert.match(dry, /review-ignored-hull-[0-9a-f]+ \(unproven ignored file: godot\/assets\/ships\/fixture\/sole export\.glb\)/);
  assert.match(live, /review-ignored-hull-[0-9a-f]+ \(unproven ignored file: godot\/assets\/ships\/fixture\/sole export\.glb\)/);
  assert.match(live, /review-changed-hull-[0-9a-f]+ \(unproven ignored file: godot\/assets\/ships\/fixture\/hull export\.glb\)/);
  assert.match(live, /review-race-hull-[0-9a-f]+ \(unproven ignored file: godot\/assets\/ships\/fixture\/sole export\.glb\)/);
  assert.match(live, /manual-checkout \(not a managed Neon worktree path\)/);
  assert.match(live, /neon-issue-915-outside-[0-9a-f]+ \(not a managed Neon worktree path\)/);
  assert.match(live, /neon-issue-916-unreg-[0-9a-f]+ \(not the registered Neon branch or worktree is locked\)/);
  assert.match(live, /neon-issue-917-ship-sidecar-[0-9a-f]+ \(unproven ignored file: godot\/assets\/ships\/a4_props\.gd\.uid\)/);
  assert.equal(fs.readFileSync(path.join(shipSidecar.local, 'godot/assets/ships/a4_props.gd.uid'), 'utf8'), 'uid://fixture\n');
  assert.match(live, /neon-issue-919-orphan-sidecar-[0-9a-f]+ \(unproven ignored file: godot\/assets\/ships\/fixture\/orphan\.glb\.import\)/);
  assert.match(live, /neon-issue-920-gen-sidecar-[0-9a-f]+ \(unproven ignored file: godot\/gen\/rebuilt\.res\.uid\)/);
  assert.match(live, /neon-issue-921-orphan-pyc-[0-9a-f]+ \(unproven ignored file: tools\/fixture\/__pycache__\/orphan\.cpython-312\.pyc\)/);
  assert.match(live, /neon-issue-922-relay-[0-9a-f]+ \(unproven ignored file: \.relay\//);
  for (const t of [locked, active, seenByProcess, shared, hidden, freshWork, tooFresh, raced, merged, notLanded,
    oldPathSurvives, failedAgent, newerAgent, unmanagedLeaf, outsideRoot, unregisteredDir, shipSidecar, orphanSidecar, genSidecar, orphanPyc, relayScratch]) {
    assert(fs.existsSync(t.local), `live run removed ${t.local}\n${log}`);
  }
  assert.match(live, /a running process names this folder/);
  assert.match(live, /review-squashed-[0-9a-f]+ .*changed files match origin\/main byte for byte/);
  assert.match(live, /review-active-[0-9a-f]+ \(T3 thread is active/);
  assert.match(live, /review-agent-failed-[0-9a-f]+ .*not proven to belong to a completed run/);
  assert.match(live, /review-agent-newer-[0-9a-f]+ .*not proven to belong to a completed run/);
  assert.match(dry, /review-agent-done-[0-9a-f]+ .*would stop 2 completed-thread processes/);
  assert.doesNotMatch(dry, /fixture stopped PID/);
  assert.deepEqual([...live.matchAll(/fixture stopped PID (\d+)/g)].map(m => Number(m[1])), [101, 102]);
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
  assert.match(live, /neon-issue-909-race-[0-9a-f]+ \(worktree content changed after its save\)/, log);
  assert.match(live, /neon-issue-911-merge-[0-9a-f]+ \(an unpublished merge commit; kept for the Board, never removed\)/, log);
  assert.equal(fs.readFileSync(path.join(raced.local, 'tracked.txt'), 'utf8'), 'after the save\n');
  const [stagedSave] = savedFor(staged);
  assert(stagedSave, `staged work saved\n${folders}\n${log}`);
  assert.match(fs.readFileSync(path.join(stagedSave, 'index.patch'), 'utf8'), /\+staged version/);
  assert.match(fs.readFileSync(path.join(stagedSave, 'worktree.patch'), 'utf8'), /\+working version/);
  // Restore both versions from the save alone, in a fresh worktree at the same commit.
  const restore = path.join(path.dirname(worktreeRoot), 'restore-check');
  git('-C', workspace, 'worktree', 'add', '-q', '--detach', restore, 'neon/issue-910-staged');
  git('-C', restore, 'apply', '--index', path.join(stagedSave, 'index.patch'));
  assert.equal(git('-C', restore, 'show', ':tracked.txt'), 'staged version');
  git('-C', restore, 'checkout', '-q', 'HEAD', '--', '.');
  git('-C', restore, '-c', 'core.autocrlf=false', 'apply', path.join(stagedSave, 'worktree.patch'));
  assert.equal(fs.readFileSync(path.join(restore, 'tracked.txt'), 'utf8'), 'working version\n');
  const restoreRaw = path.join(path.dirname(worktreeRoot), 'restore-raw');
  git('-C', workspace, 'worktree', 'add', '-q', '--detach', restoreRaw, 'neon/issue-905-prompts');
  git('-C', restoreRaw, '-c', 'core.autocrlf=false', 'apply', path.join(oldSave, 'worktree.patch'));
  assert.deepEqual(fs.readFileSync(path.join(restoreRaw, 'notes/raw note.txt')), rawNote);
  assert.equal(folders.filter(f => f.startsWith('.')).length, 0, `no staging left behind: ${folders}`);
  console.log('PASS janitor_neon_tests: T3 real worktree names, outside/unregistered holds, proven pycache vs unproven ignored holds (ship sidecars kept on byte proof), exact GitHub and squash content proof, completed agent and bridge only, active or unknown processes kept, byte-exact patches restored, and work changed after proof kept');
}

module.exports = { fixtureGitHub, testNeonDryRun };
