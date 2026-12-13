'use strict';
// Driven by janitor_r455_tests.js. All worktrees, Git refs and T3 state are in its TEMP fixture.
const assert = require('node:assert/strict');
const { spawn } = require('node:child_process');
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

function testJanitorBatCacheRedirect({ fixture, temp, tools, run, put }) {
  if (process.platform !== 'win32' || !fixture || !tools || !run) return;
  const fakeCheckout = path.join(fixture, 'cache-redirect-checkout');
  const fakePc = path.join(fakeCheckout, 'tools', 'pc');
  fs.mkdirSync(path.join(fakeCheckout, '.git'), { recursive: true });
  fs.mkdirSync(fakePc, { recursive: true });
  put(path.join(fakePc, 'janitor.bat'), fs.readFileSync(path.join(tools, 'janitor.bat'), 'utf8'));
  put(path.join(fakePc, 'janitor.ps1'), `
Get-CimInstance Win32_OperatingSystem | Out-Null
Write-Host ("LOCALAPPDATA=" + $env:LOCALAPPDATA)
Write-Host ("PSCACHE=" + $env:PSModuleAnalysisCachePath)
`);
  const bat = path.join(fakePc, 'janitor.bat');
  const redirectTemp = path.join(temp, 'bat-cache-temp');
  fs.mkdirSync(redirectTemp, { recursive: true });
  for (const [label, badLocal] of [
    ['relative', '.'],
    ['script-dir', fakePc],
    ['checkout-root', fakeCheckout],
    ['empty', ''],
  ]) {
    const out = run('cmd.exe', ['/d', '/c', bat, '--dry-run'], undefined, {
      LOCALAPPDATA: badLocal,
      PSModuleAnalysisCachePath: badLocal,
      PC_RUN_TEMP: redirectTemp,
    }, fakePc);
    const expectedLocal = path.join(redirectTemp, 'voidsworn-janitor-localappdata');
    const expectedCache = path.join(redirectTemp, 'voidsworn-janitor-ModuleAnalysisCache');
    assert(out.includes('LOCALAPPDATA=' + expectedLocal), `${label}: expected redirected LOCALAPPDATA\n${out}`);
    assert(out.includes('PSCACHE=' + expectedCache), `${label}: expected redirected PSModuleAnalysisCachePath\n${out}`);
    assert(!fs.existsSync(path.join(fakePc, 'Microsoft')), `${label}: wrote stray Microsoft folder in tools/pc`);
    assert(!fs.existsSync(path.join(fakeCheckout, 'Microsoft')), `${label}: wrote stray Microsoft folder in checkout`);
  }
  const safeLocal = path.join(temp, 'safe-external-localappdata');
  fs.mkdirSync(safeLocal, { recursive: true });
  const keptOut = run('cmd.exe', ['/d', '/c', bat, '--dry-run'], undefined, {
    LOCALAPPDATA: safeLocal,
    PSModuleAnalysisCachePath: path.join(safeLocal, 'cache'),
    PC_RUN_TEMP: redirectTemp,
  }, fakePc);
  assert(keptOut.includes('LOCALAPPDATA=' + safeLocal), `valid external LOCALAPPDATA should be preserved\n${keptOut}`);
  console.log('PASS janitor_bat_cache_redirect: relative, empty, script-dir and checkout-local LOCALAPPDATA redirect to TEMP with zero stray ModuleAnalysisCache');
}

function testNeonDryRun({ git, workspace, t3, source, relay2, fixture, temp, tools, run, old, put, dateTree, seedThreads, github, simulate }) {
  // Issue 3076 / 3475: T3 stays open. A finished clean worktree goes once idle 3 h when HEAD is reachable from any
  // GitHub branch or PR head and ignored files are only relay-2 clones or rebuildable caches; dirty, unpushed, recent,
  // process-held, or unknown-relay worktrees stay.
  const now = Date.parse('2026-11-25T09:30:00Z');
  const hoursAgo = h => new Date(now - h * 3600e3).toISOString();
  const worktreeRoot = path.join(t3, 'worktrees', 't3_neon');
  const pulls = {};
  const threads = [];
  const refspecs = [];
  const existingIgnore = fs.readFileSync(path.join(workspace, '.gitignore'), 'utf8');
  put(path.join(workspace, '.gitignore'), existingIgnore + '*.uid\n*.import\n__pycache__/\n/Microsoft/\n.relay*\n');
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

  // Seed fixture relay2 with a real commit for .relay* clone verification, plus a separate unknown bare repo.
  const relay2Seed = path.join(t3, 'relay2-seed');
  git('init', '-q', '-b', 'pc-out-look-r1', relay2Seed);
  put(path.join(relay2Seed, 'shot.png'), 'relay2 picture bytes');
  git('-C', relay2Seed, 'add', '.');
  git('-C', relay2Seed, 'commit', '-qm', 'relay2 picture commit');
  git('-C', relay2Seed, 'remote', 'add', 'origin', relay2);
  git('-C', relay2Seed, 'push', '-q', 'origin', 'pc-out-look-r1');
  git('--git-dir', relay2, 'symbolic-ref', 'HEAD', 'refs/heads/pc-out-look-r1');
  const relay2Sha = git('-C', relay2Seed, 'rev-parse', 'HEAD');
  git('-C', relay2Seed, 'tag', '-a', 'published-annotated', '-m', 'published annotated tag', relay2Sha);
  git('-C', relay2Seed, 'push', '-q', 'origin', 'refs/tags/published-annotated');
  const unknownRepo = path.join(t3, 'unknown-relay.git');
  git('init', '-q', '--bare', unknownRepo);
  git('-C', relay2Seed, 'remote', 'add', 'unknown', unknownRepo);
  git('-C', relay2Seed, 'push', '-q', 'unknown', 'pc-out-look-r1');
  git('--git-dir', unknownRepo, 'symbolic-ref', 'HEAD', 'refs/heads/pc-out-look-r1');

  const repo = { full_name: 'rcbailey12/voidsworn' };
  const marker = 'fedcba9876543210';
  function add(branch, { close = false, publish = true, changed = true, pullHead = false, state = 'completed', leaf, dir = worktreeRoot, finished = old } = {}) {
    const local = path.join(dir, leaf || branch.replace('/', '-') + '-' + marker);
    const sha = !changed ? base : publish || pullHead ? topic : privateTip;
    git('-C', workspace, 'worktree', 'add', '-qb', branch, local, sha);
    const number = 900 + threads.length;
    if (publish || pullHead) refspecs.push(`refs/heads/${branch}:${pullHead ? `refs/pull/${number}/head` : `refs/heads/${branch}`}`);
    const pr = (prState, head = sha) => ({ number, state: prState, head: { ref: branch, sha: head, repo } });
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
  const squash = add('neon/review-squashed', { publish: false, changed: false, finished: hoursAgo(4) });
  git('-C', squash.local, 'mv', 'tracked.txt', 'landed binary.bin');
  const landed = Buffer.from([0, 0xff, 3, 10]);
  put(path.join(squash.local, 'landed binary.bin'), Buffer.from([0, 1]));
  git('-C', squash.local, 'add', '.');
  git('-C', squash.local, 'commit', '-qm', 'intermediate version');
  put(path.join(squash.local, 'landed binary.bin'), landed);
  git('-C', squash.local, 'commit', '-qam', 'landed version');
  const notLanded = add('neon/review-not-landed', { publish: false, changed: false, finished: hoursAgo(4) });
  git('-C', notLanded.local, 'mv', 'tracked.txt', 'landed binary.bin');
  put(path.join(notLanded.local, 'landed binary.bin'), Buffer.from([0, 0xff, 2, 10]));
  git('-C', notLanded.local, 'add', '.');
  git('-C', notLanded.local, 'commit', '-qm', 'one different byte');
  const oldPathSurvives = add('neon/review-retained-rename-source', { publish: false, changed: false, finished: hoursAgo(4) });
  git('-C', oldPathSurvives.local, 'mv', '.gitignore', 'landed binary.bin');
  put(path.join(oldPathSurvives.local, 'landed binary.bin'), landed);
  git('-C', oldPathSurvives.local, 'add', '.');
  git('-C', oldPathSurvives.local, 'commit', '-qm', 'main did not delete this source path');
  const locked = add('neon/review-locked', { close: true });
  git('-C', workspace, 'worktree', 'lock', locked.local);
  // Active within last 3 hours: kept as active.
  const active = add('neon/review-active', { close: true, state: 'running', finished: hoursAgo(1) });
  const seenByProcess = add('neon/review-process', { close: true });
  const finishedAgent = add('neon/review-agent-done', { close: true });
  const failedAgent = add('neon/review-agent-failed', { close: true, state: 'failed' });
  const newerAgent = add('neon/review-agent-newer', { close: true });
  const shared = add('neon/review-shared', { close: true });
  threads.push({ ...shared, id: '23456789-1234-4567-89ab-999999999999', state: 'running', finished: hoursAgo(1),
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
  // Issue 3475 (c): *.uid and PowerShell ModuleAnalysisCache are allowlisted rebuildable ignored files.
  // Non-.uid ship .import sidecars and orphan .pyc stay kept.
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
  const psCache = add('neon/issue-922-ps-cache', { close: true, finished: hoursAgo(4) });
  put(path.join(psCache.local, 'Microsoft/Windows/PowerShell/ModuleAnalysisCache'), 'cached modules');

  // Issue 3475 (a): .relay*/ clones of voidsworn-relay-2 count as rebuildable; non-clones, unknown origins,
  // unpushed relay commits, and dirty relay clones stay kept with reason logged.
  const relayScratch = add('neon/issue-922-relay', { close: true });
  put(path.join(relayScratch.local, '.relay/pic.png'), 'downloaded relay picture');
  const relayDirectClone = add('neon/issue-923-relay-clone', { close: true, finished: hoursAgo(4) });
  git('clone', '-q', '--no-tags', relay2, path.join(relayDirectClone.local, '.relay'));
  // Issue 3475 run 3: a lightweight tag on a published relay-2 commit still proves direct-clone removal.
  git('-C', path.join(relayDirectClone.local, '.relay'), 'tag', 'published-lightweight', relay2Sha);
  const relayPublishedAnnotatedTag = add('neon/issue-941-relay-pub-tag', { close: true, finished: hoursAgo(4) });
  git('clone', '-q', relay2, path.join(relayPublishedAnnotatedTag.local, '.relay_pub_tag'));
  const relayLocalAnnotatedTag = add('neon/issue-942-relay-local-ann', { close: true, finished: hoursAgo(4) });
  git('clone', '-q', '--no-tags', relay2, path.join(relayLocalAnnotatedTag.local, '.relay_local_ann'));
  // Local-only annotated tag on an already-published commit must be kept (tag object is not on relay-2).
  git('-C', path.join(relayLocalAnnotatedTag.local, '.relay_local_ann'), 'tag', '-a', 'published-proof', '-m', 'published', relay2Sha);
  const relayMismatchedAnnotatedTag = add('neon/issue-943-relay-ann-mismatch', { close: true, finished: hoursAgo(4) });
  git('clone', '-q', relay2, path.join(relayMismatchedAnnotatedTag.local, '.relay_ann_mismatch'));
  // Same tag ref name and published commit, but different unpeeled annotated tag object ID: must be kept.
  git('-C', path.join(relayMismatchedAnnotatedTag.local, '.relay_ann_mismatch'), 'tag', '-f', '-a', 'published-annotated', '-m', 'local retag message', relay2Sha);
  const relayExtraRef = add('neon/issue-944-relay-other-ref', { close: true, finished: hoursAgo(4) });
  git('clone', '-q', '--no-tags', relay2, path.join(relayExtraRef.local, '.relay_notes'));
  // Refs outside refs/heads/, refs/tags/, refs/remotes/origin/, and refs/stash must be kept.
  git('-C', path.join(relayExtraRef.local, '.relay_notes'), 'notes', 'add', '-m', 'local review note', 'HEAD');
  const relayWorktreeLayout = add('neon/issue-924-relay-wt', { close: true, finished: hoursAgo(4) });
  const unbornRelay = path.join(relayWorktreeLayout.local, '.relay');
  git('init', '-q', unbornRelay);
  git('-C', unbornRelay, 'remote', 'add', 'origin', relay2);
  git('-C', unbornRelay, 'fetch', '-q', 'origin', 'pc-out-look-r1');
  git('-C', unbornRelay, 'worktree', 'add', '-q', '--detach', path.join(relayWorktreeLayout.local, '.relay_pics'), relay2Sha);
  const relayUnknown = add('neon/issue-925-relay-unknown', { close: true, finished: hoursAgo(4) });
  git('clone', '-q', '--no-tags', unknownRepo, path.join(relayUnknown.local, '.relay_unknown'));
  const relayUnpushed = add('neon/issue-926-relay-unpushed', { close: true, finished: hoursAgo(4) });
  git('clone', '-q', '--no-tags', relay2, path.join(relayUnpushed.local, '.relay_local'));
  put(path.join(relayUnpushed.local, '.relay_local', 'local_crop.png'), 'only local');
  git('-C', path.join(relayUnpushed.local, '.relay_local'), 'add', '.');
  git('-C', path.join(relayUnpushed.local, '.relay_local'), 'commit', '-qm', 'unpushed relay commit');
  const relayDirty = add('neon/issue-927-relay-dirty', { close: true, finished: hoursAgo(4) });
  git('clone', '-q', '--no-tags', relay2, path.join(relayDirty.local, '.relay_dirty'));
  put(path.join(relayDirty.local, '.relay_dirty', 'crop.py'), 'print("keep")');
  // Issue 3475 run 2 (Artoo + Opus): clean relay clone at published HEAD whose HEAD reflog or refs/tags/* holds an
  // unpublished commit, or a linked relay worktree with an unpublished HEAD reflog commit, must stay kept.
  const relayReflogUnpushed = add('neon/issue-938-relay-reflog', { close: true, finished: hoursAgo(4) });
  const relayReflogDir = path.join(relayReflogUnpushed.local, '.relay_reflog');
  git('clone', '-q', '--no-tags', relay2, relayReflogDir);
  put(path.join(relayReflogDir, 'discarded_crop.png'), 'reset-away proof');
  git('-C', relayReflogDir, 'add', '.');
  git('-C', relayReflogDir, 'commit', '-qm', 'unpublished relay reflog commit');
  git('-C', relayReflogDir, 'reset', '-q', '--hard', relay2Sha);
  const relayTagUnpushed = add('neon/issue-939-relay-tag', { close: true, finished: hoursAgo(4) });
  const relayTagDir = path.join(relayTagUnpushed.local, '.relay_tag');
  git('clone', '-q', '--no-tags', relay2, relayTagDir);
  const relayTagTree = git('-C', relayTagDir, 'rev-parse', 'HEAD^{tree}');
  const relayTagCommit = git('-C', relayTagDir, 'commit-tree', relayTagTree, '-p', relay2Sha, '-m', 'unpushed tagged relay commit');
  git('-C', relayTagDir, 'tag', 'local-proof', relayTagCommit);
  const relayWtReflogUnpushed = add('neon/issue-940-relay-wt-reflog', { close: true, finished: hoursAgo(4) });
  const unbornRelayReflog = path.join(relayWtReflogUnpushed.local, '.relay');
  const linkedRelayReflog = path.join(relayWtReflogUnpushed.local, '.relay_pics');
  git('init', '-q', unbornRelayReflog);
  git('-C', unbornRelayReflog, 'remote', 'add', 'origin', relay2);
  git('-C', unbornRelayReflog, 'fetch', '-q', 'origin', 'pc-out-look-r1');
  git('-C', unbornRelayReflog, 'worktree', 'add', '-q', '--detach', linkedRelayReflog, relay2Sha);
  put(path.join(linkedRelayReflog, 'wt_discarded.png'), 'linked worktree reset-away proof');
  git('-C', linkedRelayReflog, 'add', '.');
  git('-C', linkedRelayReflog, 'commit', '-qm', 'unpublished linked relay reflog commit');
  git('-C', linkedRelayReflog, 'reset', '-q', '--hard', relay2Sha);
  // Issue 3475 run 4 (Artoo): hidden index entries (--assume-unchanged / --skip-worktree) inside a nested relay clone
  // or its attached relay worktree hide local edits from git status and must keep the outer worktree intact.
  const relayHiddenAssumeUnchanged = add('neon/issue-945-relay-hidden', { close: true, finished: hoursAgo(4) });
  const relayHiddenDir = path.join(relayHiddenAssumeUnchanged.local, '.relay_hidden');
  git('clone', '-q', '--no-tags', relay2, relayHiddenDir);
  git('-C', relayHiddenDir, 'update-index', '--assume-unchanged', 'shot.png');
  put(path.join(relayHiddenDir, 'shot.png'), 'local hidden relay edit');
  assert.equal(git('-C', relayHiddenDir, 'status', '--porcelain=v1'), '');
  const relayWtHiddenSkipWorktree = add('neon/issue-946-relay-wt-hidden', { close: true, finished: hoursAgo(4) });
  const unbornRelayHidden = path.join(relayWtHiddenSkipWorktree.local, '.relay');
  const linkedRelayHidden = path.join(relayWtHiddenSkipWorktree.local, '.relay_pics');
  git('init', '-q', unbornRelayHidden);
  git('-C', unbornRelayHidden, 'remote', 'add', 'origin', relay2);
  git('-C', unbornRelayHidden, 'fetch', '-q', 'origin', 'pc-out-look-r1');
  git('-C', unbornRelayHidden, 'worktree', 'add', '-q', '--detach', linkedRelayHidden, relay2Sha);
  git('-C', linkedRelayHidden, 'update-index', '--skip-worktree', 'shot.png');
  put(path.join(linkedRelayHidden, 'shot.png'), 'local hidden linked wt edit');
  assert.equal(git('-C', linkedRelayHidden, 'status', '--porcelain=v1'), '');

  // Issue 3475 (b): HEAD reachable from ANY GitHub branch or PR head (not only exact tip) goes after 3 h idle.
  // 1. Local branch neon/issue-928-r1209 is an ancestor of origin/neon/issue-928 (branch moved on).
  const ancestorBranch = add('neon/issue-928-r1209', { publish: false, changed: false, finished: hoursAgo(4) });
  put(path.join(ancestorBranch.local, 'moved_a.txt'), 'run 1 commit\n');
  git('-C', ancestorBranch.local, 'add', '.');
  git('-C', ancestorBranch.local, 'commit', '-qm', 'run 1 work');
  const ancC1 = git('-C', ancestorBranch.local, 'rev-parse', 'HEAD');
  const movedTipWork = path.join(t3, 'moved-tip-work');
  git('-C', workspace, 'worktree', 'add', '-q', '--detach', movedTipWork, ancC1);
  put(path.join(movedTipWork, 'moved_b.txt'), 'run 2 commit\n');
  git('-C', movedTipWork, 'add', '.');
  git('-C', movedTipWork, 'commit', '-qm', 'run 2 work on top of run 1');
  const ancC2 = git('-C', movedTipWork, 'rev-parse', 'HEAD');
  git('--git-dir', source, 'fetch', '-q', '--no-tags', movedTipWork, `${ancC2}:refs/heads/neon/issue-928`);
  // 2. Local branch neon/issue-929-r1209 has a merge commit pushed to origin/neon/issue-929 (different branch name).
  const publishedMerge = add('neon/issue-929-r1209', { publish: false, changed: false, finished: hoursAgo(4) });
  put(path.join(publishedMerge.local, 'merge_side.txt'), 'merge side\n');
  git('-C', publishedMerge.local, 'add', '.');
  git('-C', publishedMerge.local, 'commit', '-qm', 'branch side commit');
  git('-C', publishedMerge.local, 'merge', '-q', '--no-ff', '-m', 'published merge', ancC1);
  const pubMergeSha = git('-C', publishedMerge.local, 'rev-parse', 'HEAD');
  git('--git-dir', source, 'fetch', '-q', '--no-tags', publishedMerge.local, `${pubMergeSha}:refs/heads/neon/issue-929`);
  // 3. Local branch neon/issue-930-pr-anc is an ancestor of a closed PR head (refs/pull/995/head) with no branch ref.
  const prAncestor = add('neon/issue-930-pr-anc', { publish: false, changed: false, finished: hoursAgo(4) });
  put(path.join(prAncestor.local, 'pr_a.txt'), 'pr step 1\n');
  git('-C', prAncestor.local, 'add', '.');
  git('-C', prAncestor.local, 'commit', '-qm', 'pr step 1');
  const prC1 = git('-C', prAncestor.local, 'rev-parse', 'HEAD');
  const prTipWork = path.join(t3, 'pr-tip-work');
  git('-C', workspace, 'worktree', 'add', '-q', '--detach', prTipWork, prC1);
  put(path.join(prTipWork, 'pr_b.txt'), 'pr step 2\n');
  git('-C', prTipWork, 'add', '.');
  git('-C', prTipWork, 'commit', '-qm', 'pr step 2');
  const prC2 = git('-C', prTipWork, 'rev-parse', 'HEAD');
  git('--git-dir', source, 'fetch', '-q', '--no-tags', prTipWork, `${prC2}:refs/pull/995/head`);

  // Issue 3475 (d): "T3 thread is active" with no process holding folder and no write in 3 hours counts as idle.
  const staleActiveIdle = add('neon/issue-931-stale-active', { close: true, state: 'running', finished: hoursAgo(4) });
  const staleActiveHeld = add('neon/issue-932-active-held', { close: true, state: 'running', finished: hoursAgo(4) });
  const staleActiveRecentWrite = add('neon/issue-933-active-recent', { close: true, state: 'running', finished: hoursAgo(4) });
  const staleActiveDirty = add('neon/issue-934-active-dirty', { close: true, state: 'running', finished: old });
  put(path.join(staleActiveDirty.local, 'tracked.txt'), 'active dirty edit\n');
  const recentWriteTwoHours = add('neon/issue-935-recent-2h', { close: true, finished: hoursAgo(4) });
  const dirtyUntracked = add('neon/issue-936-dirty-untracked', { close: true, finished: hoursAgo(5) });
  put(path.join(dirtyUntracked.local, 'untracked_note.txt'), 'keep untracked non-ignored file\n');
  const unpushedFresh = add('neon/issue-937-unpushed-fresh', { publish: false, finished: hoursAgo(5) });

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
  const freshClean = add('neon/issue-907-clean', { close: true, finished: hoursAgo(4) });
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
  // Touch two worktrees 2 hours ago (inside the 3-hour cutoff) even though their T3 DB rows are 4 hours old.
  dateTree(path.resolve(staleActiveRecentWrite.local), new Date(hoursAgo(2)));
  dateTree(path.resolve(recentWriteTwoHours.local), new Date(hoursAgo(2)));
  put(github.records, JSON.stringify(pulls));
  seedThreads(threads);

  // On Windows, hold staleActiveHeld with a REAL child process whose CWD is staleActiveHeld.local (no path on argv).
  // Always kill this fixture-owned child process in finally.
  let holder = null;
  let log = '';
  try {
    if (process.platform === 'win32') {
      holder = spawn(process.execPath, ['-e', 'setTimeout(() => {}, 300000)'], {
        cwd: staleActiveHeld.local,
        stdio: 'ignore',
        windowsHide: true,
      });
    }
    const syntheticHolder = process.platform === 'win32' ? '' :
      `  [pscustomobject]@{ Id = 106; ParentId = 1; Created = $old; Name = 'node'; Cwd = '${staleActiveHeld.local}'; Line = 'node -e sleep' }`;
    const probeHeader = `
$source = [IO.File]::ReadAllText((Join-Path $env:R455_TOOLS 'janitor.ps1'))
$definitions = $source.Substring(0, $source.IndexOf(([string][char]10) + '$trigger = $args[0]')).Replace('$PSScriptRoot', '$env:R455_TOOLS')
. ([scriptblock]::Create($definitions))
$root = Join-Path $env:USERPROFILE 'Downloads/voidsworn_test'
$script:clock = [Diagnostics.Stopwatch]::StartNew()
$script:commandLines = Get-CommandLines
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
${syntheticHolder}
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
# The full R455 test exercises the network timeout wrapper. This preview only reads local bare Git fixtures.
function Invoke-BoundedMirrorGit([string[]]$words, $seconds, $step, [switch]$NativeGit) {
  $lines = @(Read-CleanupGit $words)
  return @{ Code = $gitExit; Lines = $lines }
}
$now = [DateTime]::Parse($env:PC_TEST_JANITOR_NOW).ToUniversalTime()
`;
    const dryLog = simulate(`agent "${seenByProcess.local}"`, `
$source = [IO.File]::ReadAllText((Join-Path $env:R455_TOOLS 'janitor.ps1'))
$definitions = $source.Substring(0, $source.IndexOf(([string][char]10) + '$trigger = $args[0]')).Replace('$PSScriptRoot', '$env:R455_TOOLS')
. ([scriptblock]::Create($definitions))
if ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT -and [IntPtr]::Size -eq 8) {
  $self = Get-Process -Id $PID
  $cwd = Get-NeonProcessDirectory ([pscustomobject]@{ Id = $PID; Created = $self.StartTime })
  if ($cwd.TrimEnd([char]92,[char]47) -ne [Environment]::CurrentDirectory.TrimEnd([char]92,[char]47)) { throw 'Windows process directory proof failed' }
}
${probeHeader.replace(/^\n\$source[\s\S]*?\.\s*\(\[scriptblock\]::Create\(\$definitions\)\)\n/, '')}
Log 'fixture: dry run'
Clear-NeonThreads $now $true '' 300
`);
    const liveLog = simulate(`agent "${seenByProcess.local}"`, `${probeHeader}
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
Log 'fixture: live run with T3 open'
Clear-NeonThreads $now $false '' 300
# Issue 3475 run 3: prove fail-closed when ls-remote --tags fails, and prove per-clone origin-ref caching.
$script:neonRelay2Tags = $null
function Invoke-BoundedMirrorGit([string[]]$words, $seconds, $step, [switch]$NativeGit) {
  if ($words.Count -ge 2 -and $words[0] -eq 'ls-remote' -and $words[1] -eq '--tags') {
    return @{ Code = 128; Lines = @('fatal: simulated network error') }
  }
  $lines = @(Read-CleanupGit $words)
  return @{ Code = $gitExit; Lines = $lines }
}
$tagFailClosed = $false
try {
  Assert-NeonRelay2Tags '${path.join(relayLocalAnnotatedTag.local, '.relay_local_ann')}' '.relay_local_ann/' (Get-NeonRelay2Refs) @{}
} catch {
  if ($_.Exception.Message -eq 'voidsworn-relay-2 tags could not be verified') { $tagFailClosed = $true }
  else { throw }
}
if (-not $tagFailClosed) { throw 'expected fail-closed throw when ls-remote --tags fails' }
$script:originRefCalls = 0
$origReadCleanupGit = (Get-Item Function:Read-CleanupGit).ScriptBlock
function Read-CleanupGit([string[]]$words) {
  if ($words -contains 'for-each-ref' -and $words -contains 'refs/remotes/origin/') { $script:originRefCalls++ }
  return & $origReadCleanupGit $words
}
$cacheProbe = @{}
$probeRefs = Get-NeonRelay2Refs
$null = Test-NeonRelay2Commit '${path.join(relayLocalAnnotatedTag.local, '.relay_local_ann')}' ('1' * 40) $probeRefs $cacheProbe
$null = Test-NeonRelay2Commit '${path.join(relayLocalAnnotatedTag.local, '.relay_local_ann')}' ('2' * 40) $probeRefs $cacheProbe
if ($script:originRefCalls -ne 1) { throw "expected 1 for-each-ref origin call per clone, got $($script:originRefCalls)" }
# Issue 3475 run 4: prove fail-closed when ls-files -v fails on a relay clone.
function Read-CleanupGit([string[]]$words) {
  if ($words -contains 'ls-files' -and $words -contains '-v') {
    $script:gitExit = 128
    $script:gitStderr = @('fatal: simulated index error')
    return @()
  }
  return & $origReadCleanupGit $words
}
$indexFailClosed = $false
try {
  Assert-NeonVisibleIndex '${path.join(relayLocalAnnotatedTag.local, '.relay_local_ann')}' 'unproven ignored file: .relay_local_ann/ (relay clone index could not prove that all tracked files are visible)'
} catch {
  if ($_.Exception.Message -eq 'unproven ignored file: .relay_local_ann/ (relay clone index could not prove that all tracked files are visible)') { $indexFailClosed = $true }
  else { throw }
}
if (-not $indexFailClosed) { throw 'expected fail-closed throw when ls-files -v fails' }
# Issue 3475 run 5: prove defensive guards for invalid LOCALAPPDATA chars, 1s creation-time tolerance, and null head.repo PRs.
$savedLocalAppData = [Environment]::GetEnvironmentVariable('LOCALAPPDATA')
try {
  [Environment]::SetEnvironmentVariable('LOCALAPPDATA', 'C:\\bad<path>|invalid')
  Set-JanitorSafeProfileEnv $env:R455_TOOLS
  $redirected = [Environment]::GetEnvironmentVariable('LOCALAPPDATA')
  $expectedRedirect = Join-Path ($env:PC_RUN_TEMP.TrimEnd('\\', '/')) 'voidsworn-janitor-localappdata'
  if ($redirected -ne $expectedRedirect) { throw "expected invalid LOCALAPPDATA redirect to $expectedRedirect, got $redirected" }
} finally {
  [Environment]::SetEnvironmentVariable('LOCALAPPDATA', $savedLocalAppData)
}
$probeDir = Get-Item -LiteralPath '${relayLocalAnnotatedTag.local}' -Force
$t0 = [DateTime]::Parse('2026-11-25T08:00:00Z').ToUniversalTime()
function Get-NeonLiveProcessCwds([switch]$fresh) {
  return ,@([pscustomobject]@{ Id = 7777; Name = 'agy.exe'; Cwd = $probeDir.FullName.TrimEnd('\\', '/'); CreatedUtc = $t0.ToFileTimeUtc() })
}
Assert-NoProcessHoldsDir $probeDir @() @([pscustomobject]@{ Id = 7777; Created = $t0.AddMilliseconds(500) })
$tolRejected = $false
try {
  Assert-NoProcessHoldsDir $probeDir @() @([pscustomobject]@{ Id = 7777; Created = $t0.AddMilliseconds(1500) })
} catch {
  if ($_.Exception.Message -match 'a running process holds this folder \\(process 7777 agy\\.exe\\)') { $tolRejected = $true }
  else { throw }
}
if (-not $tolRejected) { throw 'expected Assert-NoProcessHoldsDir to reject >1s creation-time skew' }
$script:capturedCandidates = @()
function Gh-Pages($endpoint) {
  return @(
    [pscustomobject]@{ number = 998; head = [pscustomobject]@{ ref = 'neon/issue-999'; repo = $null } }
    [pscustomobject]@{ number = 999; head = [pscustomobject]@{ ref = 'neon/issue-999'; repo = [pscustomobject]@{ full_name = 'rcbailey12/voidsworn' } } }
  )
}
function Import-NeonCandidateRefs($workspace, $originState, $refNames) {
  $script:capturedCandidates = @($refNames)
  return ,[Collections.Generic.List[string]]::new()
}
$probeOrigin = [pscustomobject]@{
  Workspace = '${workspace}'
  Refs = @{ 'refs/pull/998/head' = ('a' * 40); 'refs/pull/999/head' = ('b' * 40) }
  HeadRefs = @{}
  PullRefs = @{ 'refs/pull/998/head' = ('a' * 40); 'refs/pull/999/head' = ('b' * 40) }
  TipSet = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  LocalTips = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  PublishedCommits = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  Main = '${base}'
  FetchedBranches = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  FetchedAllHeads = $true
}
$null = Test-NeonPublished (Get-Item -LiteralPath '${workspace}' -Force) ('c' * 40) $probeOrigin 'neon/issue-999'
if (($script:capturedCandidates -notcontains 'refs/pull/999/head') -or ($script:capturedCandidates -contains 'refs/pull/998/head')) {
  throw "deleted-fork PR filter mismatch: $($script:capturedCandidates -join ',')"
}
Log 'fixture: tag-fail-closed-and-origin-cache OK'
`);
    log = dryLog + '\n' + liveLog;
  } finally {
    if (holder && !holder.killed) {
      try { holder.kill(); } catch { }
    }
  }
  const [, dry, live] = log.split(/^fixture: .*\r?\n/m);
  assert(live, log);
  const listed = (text, verb) => text.split(/\r?\n/).flatMap(line => {
    const match = new RegExp(`^Neon worktree ${verb}: (.*?) \\(`).exec(line);
    return match ? [match[1]] : [];
  }).sort();
  const removable = [
    review, round, picks, prompts, squash, pullOnly, open, noPr, stale, unknown, ignored, copiedHull, oldWork, reflog,
    freshClean, staged, finishedAgent, truncatedLeaf, truncatedDashLeaf, renamedT3Code, shortHexLeaf, pycCache,
    shipSidecar, genSidecar, psCache, relayDirectClone, relayPublishedAnnotatedTag, relayWorktreeLayout, ancestorBranch, publishedMerge, prAncestor, staleActiveIdle,
  ];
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
  assert.match(live, /neon-issue-919-orphan-sidecar-[0-9a-f]+ \(unproven ignored file: godot\/assets\/ships\/fixture\/orphan\.glb\.import\)/);
  assert.match(live, /neon-issue-921-orphan-pyc-[0-9a-f]+ \(unproven ignored file: tools\/fixture\/__pycache__\/orphan\.cpython-312\.pyc\)/);
  assert.match(live, /neon-issue-922-relay-[0-9a-f]+ \(unproven ignored file: \.relay\//);
  assert.match(live, /neon-issue-925-relay-unknown-[0-9a-f]+ \(unproven ignored file: \.relay_unknown\/ \(relay clone origin is not voidsworn-relay-2\)\)/);
  assert.match(live, /neon-issue-926-relay-unpushed-[0-9a-f]+ \(unproven ignored file: \.relay_local\/ \(relay clone HEAD [0-9a-f]{40} is not on voidsworn-relay-2\)\)/);
  assert.match(live, /neon-issue-927-relay-dirty-[0-9a-f]+ \(unproven ignored file: \.relay_dirty\/ \(relay clone has local changes or untracked files\)\)/);
  assert.match(live, /neon-issue-938-relay-reflog-[0-9a-f]+ \(unproven ignored file: \.relay_reflog\/ \(relay clone HEAD reflog commit [0-9a-f]{40} is not on voidsworn-relay-2\)\)/);
  assert.match(live, /neon-issue-939-relay-tag-[0-9a-f]+ \(unproven ignored file: \.relay_tag\/ \(relay clone tag refs\/tags\/local-proof \([0-9a-f]{40}\) is not on voidsworn-relay-2\)\)/);
  assert.match(live, /neon-issue-940-relay-wt-reflog-[0-9a-f]+ \(unproven ignored file: \.relay(?:_pics)?\/ \(relay clone HEAD reflog commit [0-9a-f]{40} is not on voidsworn-relay-2\)\)/);
  assert.match(live, /neon-issue-942-relay-local-ann-[0-9a-f]+ \(unproven ignored file: \.relay_local_ann\/ \(relay clone annotated tag refs\/tags\/published-proof \([0-9a-f]{40}\) is not on voidsworn-relay-2\)\)/);
  assert.match(live, /neon-issue-943-relay-ann-mismatch-[0-9a-f]+ \(unproven ignored file: \.relay_ann_mismatch\/ \(relay clone annotated tag refs\/tags\/published-annotated \([0-9a-f]{40}\) is not on voidsworn-relay-2\)\)/);
  assert.match(live, /neon-issue-944-relay-other-ref-[0-9a-f]+ \(unproven ignored file: \.relay_notes\/ \(relay clone has unproven ref refs\/notes\/commits\)\)/);
  assert.match(live, /neon-issue-945-relay-hidden-[0-9a-f]+ \(unproven ignored file: \.relay_hidden\/ \(relay clone index could not prove that all tracked files are visible\)\)/);
  assert.match(live, /neon-issue-946-relay-wt-hidden-[0-9a-f]+ \(unproven ignored file: \.relay\/ \(linked relay worktree index could not prove that all tracked files are visible\)\)/);
  assert.equal(fs.readFileSync(path.join(relayHiddenDir, 'shot.png'), 'utf8'), 'local hidden relay edit');
  assert.equal(fs.readFileSync(path.join(linkedRelayHidden, 'shot.png'), 'utf8'), 'local hidden linked wt edit');
  assert.match(log, /fixture: tag-fail-closed-and-origin-cache OK/);
  assert.match(live, /neon-issue-928-r1209-[0-9a-f]+ .*HEAD is reachable from GitHub/);
  assert.match(live, /neon-issue-929-r1209-[0-9a-f]+ .*GitHub ref matches HEAD/);
  assert.match(live, /neon-issue-930-pr-anc-[0-9a-f]+ .*HEAD is reachable from GitHub/);
  assert.match(live, /neon-issue-931-stale-active-[0-9a-f]+ .*stale active T3 record idle 3\+ h with no live process/);
  assert.match(live, /neon-issue-932-active-held-[0-9a-f]+ \(a running process holds this folder/);
  assert.match(live, /neon-issue-933-active-recent-[0-9a-f]+ \(T3 thread is active \(worktree files changed in the last 3 hours\)\)/);
  assert.match(live, /neon-issue-934-active-dirty-[0-9a-f]+ \(T3 thread is active with unpushed or uncommitted work\)/);
  assert.match(live, /neon-issue-935-recent-2h-[0-9a-f]+ \(worktree files changed in the last 3 hours\)/);
  assert.match(live, /neon-issue-936-dirty-untracked-[0-9a-f]+ \(unpushed or changed work saved in .*goes after 24 hours idle\)/);
  assert.match(live, /neon-issue-937-unpushed-fresh-[0-9a-f]+ \(unpushed or changed work saved in .*goes after 24 hours idle\)/);
  for (const t of [
    locked, active, seenByProcess, shared, hidden, freshWork, tooFresh, raced, merged, notLanded,
    oldPathSurvives, failedAgent, newerAgent, unmanagedLeaf, outsideRoot, unregisteredDir,
    orphanSidecar, orphanPyc, relayScratch, relayUnknown, relayUnpushed, relayDirty,
    relayReflogUnpushed, relayTagUnpushed, relayWtReflogUnpushed,
    relayLocalAnnotatedTag, relayMismatchedAnnotatedTag, relayExtraRef,
    relayHiddenAssumeUnchanged, relayWtHiddenSkipWorktree,
    staleActiveHeld, staleActiveRecentWrite, staleActiveDirty, recentWriteTwoHours, dirtyUntracked, unpushedFresh,
  ]) {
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
  testJanitorBatCacheRedirect({ fixture, temp, tools, run, put });
  console.log('PASS janitor_neon_tests: relay-2 clones (direct lightweight tag, published annotated tag and worktree) vs unknown/dirty/unpushed/reflog/lightweight-tag/local-annotated-tag/mismatched-annotated-tag/other-ref/linked-wt-reflog/hidden-index/linked-wt-hidden-index relay holds, ls-remote --tags and ls-files -v fail-closed and origin-ref caching, defensive guards (invalid LOCALAPPDATA chars, 1s process-creation tolerance, null head.repo PRs), GitHub ancestor/PR/merge reachability, allowlisted *.uid/ModuleAnalysisCache/.godot caches, stale-active 3h idle vs live-CWD/recent-write/dirty/unpushed holds, and byte-exact patch restore');
}

module.exports = { fixtureGitHub, testNeonDryRun };
