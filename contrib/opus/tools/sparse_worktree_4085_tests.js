'use strict';
// Issue 4085 (Wave 1C): tests tools/pc/sparse_worktree.ps1 on isolated standalone and linked
// Git worktrees, verifying docs/shots and hulls_hi exclusion, sibling worktree isolation,
// dirty-work refusal, protected-path refusal, clean -Disable restoration, and compatibility
// with sparse_check_inputs.js.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const ROOT = path.resolve(__dirname, '../../..');
const HELPER = path.join(ROOT, 'tools/pc/sparse_worktree.ps1');
const checkInputs = require('./sparse_check_inputs');

const shell = process.platform === 'win32' ? 'powershell.exe' : 'pwsh';
const probe = spawnSync(shell, ['-NoProfile', '-Command', 'exit 0'], { encoding: 'utf8', windowsHide: true });
if (probe.error || probe.status !== 0) {
  if (process.env.CI) throw new Error(shell + ' is required in CI');
  console.log('SKIP sparse_worktree_4085_tests: ' + shell + ' unavailable');
  process.exit(0);
}

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'sparse4085-'));
try {
  const mainRepo = path.join(tmp, 'main-repo');
  const linkedWt = path.join(tmp, 'linked-wt');
  fs.mkdirSync(mainRepo, { recursive: true });
  const env = {
    ...process.env,
    GIT_CONFIG_NOSYSTEM: '1',
    GIT_CONFIG_GLOBAL: path.join(tmp, 'gitconfig'),
    GIT_AUTHOR_NAME: 'Fixture',
    GIT_COMMITTER_NAME: 'Fixture',
    GIT_AUTHOR_EMAIL: 'fixture@example.invalid',
    GIT_COMMITTER_EMAIL: 'fixture@example.invalid',
    POWERSHELL_TELEMETRY_OPTOUT: '1',
  };
  const git = (cwd, ...args) => {
    const r = spawnSync('git', ['-C', cwd, '-c', 'commit.gpgsign=false', ...args], { env, encoding: 'utf8', windowsHide: true });
    assert.equal(r.status, 0, 'git ' + args.join(' ') + ': ' + r.stdout + r.stderr);
    return r.stdout.trim();
  };
  const ps = (args) => spawnSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', HELPER, ...args], {
    env, encoding: 'utf8', windowsHide: true, timeout: 60000,
  });
  const put = (base, rel, data) => {
    const full = path.join(base, rel);
    fs.mkdirSync(path.dirname(full), { recursive: true });
    fs.writeFileSync(full, data);
  };

  git(mainRepo, 'init', '-q', '-b', 'main');
  put(mainRepo, 'AGENTS.md', '# Agents\nSee docs/shots/shot.png and hulls_hi/mesh.glb and godot/main.gd.\n');
  put(mainRepo, 'godot/main.gd', 'extends Node\n');
  put(mainRepo, 'tools/pc/tool.ps1', '# tool\n');
  put(mainRepo, 'docs/notes.md', '# Notes\n');
  put(mainRepo, 'docs/shots/shot.png', 'png-bytes');
  put(mainRepo, 'docs/shots/README.md', '# Shots README\n');
  put(mainRepo, 'hulls_hi/mesh.glb', 'glb-bytes');
  const omitted = ['png', 'jpg', 'jpeg', 'webp', 'mp4', 'gif', 'blend'].map(ext => 'contrib/neon/reviews/art.' + ext);
  omitted.push('contrib/root.png', 'contrib/opus/sound-old/sub/clip.mp4');
  const live = ['contrib/codex/picket_astra_1122/export/normal.png', 'contrib/opus/enginetest/starfield.png',
    'contrib/opus/enginetest/assets/env/sky.png', 'contrib/opus/sound/test/clip.mp4',
    'contrib/neon/reviews/notes.md', 'contrib/opus/tools/test.js', 'hulls/manifest.json', 'docs/other.png'];
  for (const file of [...omitted, ...live]) put(mainRepo, file, file);
  function checkMedia(repo) {
    for (const file of omitted) assert(!fs.existsSync(path.join(repo, file)), 'must omit ' + file);
    for (const file of live) assert.equal(fs.readFileSync(path.join(repo, file), 'utf8'), file);
    assert.equal(git(repo, 'write-tree'), git(repo, 'rev-parse', 'HEAD^{tree}'));
  }
  git(mainRepo, 'add', '.');
  git(mainRepo, 'commit', '-qm', 'initial fixture');
  git(mainRepo, 'worktree', 'add', '-q', '-b', 'code-wt', linkedWt);

  // 1. Dry-run previews without modifying the linked worktree.
  let r = ps(['-RepoPath', linkedWt, '-DryRun']);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /dry-run: would enable --no-cone sparse-checkout/);
  assert(fs.existsSync(path.join(linkedWt, 'docs/shots/shot.png')), 'dry-run must not remove files');

  // 2. Protected path refusal (cannot exclude godot or tools).
  for (const bad of ['godot', 'tools', 'contrib/opus/tools', 'contrib/opus/sound', '../outside']) {
    r = ps(['-RepoPath', linkedWt, '-Exclude', bad]);
    assert.notEqual(r.status, 0, 'must refuse excluding ' + bad);
  }

  // 3. Dirty-work refusal (untracked file under docs/shots prevents enabling sparse-checkout).
  put(linkedWt, 'docs/shots/untracked_work.png', 'unsaved');
  r = ps(['-RepoPath', linkedWt]);
  assert.notEqual(r.status, 0, 'must refuse enabling when docs/shots has untracked work');
  assert.match(r.stdout + r.stderr, /uncommitted or untracked files exist under excluded path/);
  fs.unlinkSync(path.join(linkedWt, 'docs/shots/untracked_work.png'));
  put(linkedWt, omitted[0], 'edited');
  r = ps(['-RepoPath', linkedWt]);
  assert.notEqual(r.status, 0, 'must refuse to hide changed contributor media');
  assert.match(r.stdout + r.stderr, /uncommitted or untracked files exist under excluded path/);
  assert.equal(fs.readFileSync(path.join(linkedWt, omitted[0]), 'utf8'), 'edited');
  put(linkedWt, omitted[0], omitted[0]);

  // 4. Enable sparse-checkout on linked worktree: docs/shots and hulls_hi leave disk; mainRepo stays full!
  r = ps(['-RepoPath', linkedWt]);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /sparse-checkout enabled/);
  checkMedia(linkedWt);
  assert(fs.existsSync(path.join(mainRepo, omitted[0])), 'sibling retains contributor media');
  assert(!fs.existsSync(path.join(linkedWt, 'docs/shots/shot.png')), 'docs/shots must be omitted from sparse worktree');
  assert(!fs.existsSync(path.join(linkedWt, 'hulls_hi/mesh.glb')), 'hulls_hi must be omitted from sparse worktree');
  assert(fs.existsSync(path.join(linkedWt, 'godot/main.gd')), 'godot/ must stay checked out');
  assert(fs.existsSync(path.join(linkedWt, 'tools/pc/tool.ps1')), 'tools/ must stay checked out');
  assert(fs.existsSync(path.join(linkedWt, 'docs/notes.md')), 'other docs/ must stay checked out');
  // Sibling mainRepo must remain completely unaffected.
  assert(fs.existsSync(path.join(mainRepo, 'docs/shots/shot.png')), 'sibling worktree must stay full');
  assert(fs.existsSync(path.join(mainRepo, 'hulls_hi/mesh.glb')), 'sibling worktree must stay full');

  // 5. -Status reports enabled, cone=false, and runner-compatible patterns.
  r = ps(['-RepoPath', linkedWt, '-Status']);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /^sparse_checkout=enabled$/m);
  assert.match(r.stdout, /^cone=false$/m);
  assert.match(r.stdout, /^pattern=\/\*$/m);
  assert.match(r.stdout, /^pattern=!\/docs\/shots\/$/m);
  assert.match(r.stdout, /^pattern=!\/hulls_hi\/$/m);

  // 6. sparse_check_inputs.js (used by doc_check_tests.js) still sees excluded paths via the Git index!
  const sparseInputs = checkInputs(linkedWt);
  assert.equal(sparseInputs.exists(path.join(linkedWt, 'docs/shots/shot.png')), true, 'index fallback sees omitted shot.png');
  assert.equal(sparseInputs.exists(path.join(linkedWt, 'hulls_hi/mesh.glb')), true, 'index fallback sees omitted mesh.glb');
  assert.equal(sparseInputs.read(path.join(linkedWt, 'docs/shots/README.md')), '# Shots README\n', 'index fallback reads omitted README');
  assert.equal(sparseInputs.exists(path.join(linkedWt, 'docs/shots/nonexistent.png')), false, 'missing path still returns false');
  assert(sparseInputs.exists(path.join(linkedWt, omitted[0])), 'index sees omitted review art');

  // 7. -Disable cleanly restores the full checkout.
  r = ps(['-RepoPath', linkedWt, '-Disable']);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /sparse-checkout disabled; full checkout restored/);
  assert.equal(fs.readFileSync(path.join(linkedWt, 'docs/shots/shot.png'), 'utf8'), 'png-bytes');
  assert.equal(fs.readFileSync(path.join(linkedWt, 'hulls_hi/mesh.glb'), 'utf8'), 'glb-bytes');
  for (const file of omitted) assert.equal(fs.readFileSync(path.join(linkedWt, file), 'utf8'), file);

  r = ps(['-RepoPath', linkedWt, '-Status']);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /^sparse_checkout=disabled$/m);

  // 8. Standalone repo also enables and disables cleanly.
  r = ps(['-RepoPath', mainRepo]);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert(!fs.existsSync(path.join(mainRepo, 'docs/shots/shot.png')));
  checkMedia(mainRepo);
  const helperPatterns = git(mainRepo, 'sparse-checkout', 'list').split(/\r?\n/);
  r = ps(['-RepoPath', mainRepo, '-Disable']);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert(fs.existsSync(path.join(mainRepo, 'docs/shots/shot.png')));

  // Exercise the actual Prepare source block, then the runner's profile and cleanup checks.
  const workflow = fs.readFileSync(path.join(ROOT, '.github/workflows/checks.yml'), 'utf8').replace(/\r/g, '');
  const prepare = workflow.split('\n  prepare:\n')[1].split('\n  godot-prepare:')[0];
  const patterns = prepare.match(/sparse-checkout: \|\n((?: {12}\S.*\n)+)/)[1].trim().split(/\n +/);
  assert.deepEqual(patterns.slice(patterns.indexOf('!/rocks_hi/') + 1), helperPatterns.slice(3));
  git(mainRepo, 'sparse-checkout', 'set', '--no-cone', ...patterns);
  checkMedia(mainRepo);
  git(mainRepo, 'sparse-checkout', 'disable');
  r = spawnSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', `
    $ErrorActionPreference = 'Stop'
    . $env:RUNNER cleanup-library
    $repo = $env:FIXTURE
    $dirs = @(Code-CheckoutExclusions 'Deliver to: contrib/opus/tools/test.js')
    $patterns = @(Code-CheckoutPatterns $dirs)
    if ((Code-CheckoutExclusions 'Brief: contrib/neon/reviews/art.png') -contains 'contrib') { throw 'named media omitted' }
    if ((Code-CheckoutExclusions 'Deliver to: contrib/neon/reviews/') -contains 'contrib') { throw 'named folder omitted' }
    Set-RunnerSparseProfile $repo @('/*','!/docs/shots/')
    Assert-SparseProfileChangeSafe $repo @(Get-ManagedSparseExclusions $repo) $patterns
    Set-RunnerSparseProfile $repo $patterns
    $actual = @(Get-ManagedSparseExclusions $repo)
    Assert-NoHiddenSparseEdits $repo $actual @(Read-CleanupGit @('-C',$repo,'ls-files','-v'))
    foreach ($file in @('contrib/neon/reviews/notes.md','contrib/opus/enginetest/starfield.png')) {
      if (Test-CheckoutExclusion $file $actual) { throw "unsafe skip-worktree allowance for $file" }
    }
    if (-not (Test-CheckoutExclusion 'contrib/neon/reviews/art.png' $actual)) { throw 'missing media filter' }
    $art = Join-Path $repo 'contrib/neon/reviews/new work.png'
    $text = Join-Path $repo 'contrib/neon/reviews/new work.md'
    [IO.File]::WriteAllText($art, 'work')
    [IO.File]::WriteAllText($text, 'notes')
    $pending = @(Get-DeliverySparseChanges $repo $actual)
    if ($pending.Count -ne 1 -or $pending[0] -cne 'contrib/neon/reviews/new work.png') { throw "wrong delivery paths: $pending" }
    Remove-Item -LiteralPath $art,$text
  `], { env: { ...env, RUNNER: path.join(ROOT, 'tools/pc/runner_common.ps1'), FIXTURE: mainRepo },
    encoding: 'utf8', windowsHide: true, timeout: 60000 });
  assert.equal(r.status, 0, r.stdout + r.stderr);
  checkMedia(mainRepo);
  assert.deepEqual(git(mainRepo, 'sparse-checkout', 'list').split(/\r?\n/).slice(6), helperPatterns.slice(3));
  git(mainRepo, 'sparse-checkout', 'disable');

  // 9. Fresh --no-checkout linked worktree enables sparse-checkout before first checkout.
  const noCheckoutWt = path.join(tmp, 'nocheckout-wt');
  git(mainRepo, 'worktree', 'add', '-q', '--no-checkout', '--detach', noCheckoutWt, 'HEAD');
  r = ps(['-RepoPath', noCheckoutWt]);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  git(noCheckoutWt, 'checkout', '-q', 'HEAD');
  assert(!fs.existsSync(path.join(noCheckoutWt, 'docs/shots/shot.png')), '--no-checkout sparse worktree omits docs/shots');
  assert(!fs.existsSync(path.join(noCheckoutWt, 'hulls_hi/mesh.glb')), '--no-checkout sparse worktree omits hulls_hi');
  assert(fs.existsSync(path.join(noCheckoutWt, 'godot/main.gd')), '--no-checkout sparse worktree checks out godot/');
  assert(fs.existsSync(path.join(mainRepo, 'docs/shots/shot.png')), 'mainRepo remains full after --no-checkout sparse sibling');

  // 10. Bare-repo linked worktree must refuse safely without setting extensions.worktreeConfig=true or breaking git status!
  const bareRepo = path.join(tmp, 'bare.git');
  const bareLinkedWt = path.join(tmp, 'bare-linked-wt');
  const cloneBare = spawnSync('git', ['clone', '-q', '--bare', mainRepo, bareRepo], { env, encoding: 'utf8', windowsHide: true });
  assert.equal(cloneBare.status, 0, cloneBare.stdout + cloneBare.stderr);
  git(bareRepo, 'worktree', 'add', '-q', '-b', 'bare-wt-branch', bareLinkedWt, 'main');
  r = ps(['-RepoPath', bareLinkedWt]);
  assert.notEqual(r.status, 0, 'sparse_worktree must refuse bare-repo linked worktree without migrating core.bare');
  assert.match(r.stdout + r.stderr, /core\.bare=true/);
  // Confirm git commands in bareLinkedWt STILL work cleanly (exit 0) and extensions.worktreeConfig was NOT set.
  const wtStatus = spawnSync('git', ['-C', bareLinkedWt, 'status', '--short'], { env, encoding: 'utf8', windowsHide: true });
  assert.equal(wtStatus.status, 0, 'bare-repo linked worktree must remain unbroken:\n' + wtStatus.stdout + wtStatus.stderr);
  const wtCfgCheck = spawnSync('git', ['-C', bareLinkedWt, 'config', '--bool', 'extensions.worktreeConfig'], { env, encoding: 'utf8', windowsHide: true });
  assert.notEqual(wtCfgCheck.stdout.trim(), 'true', 'extensions.worktreeConfig must not be set on unmigrated bare repo');

  console.log('PASS sparse_worktree_4085_tests: CI and PC media filters, runner profile migration and delivery, linked/standalone/--no-checkout enable, sibling isolation, bare-repo safety refusal, dirty/protected refusal, sparse_check_inputs index fallback, and clean -Disable restore verified');
} finally {
  fs.rmSync(tmp, { recursive: true, force: true });
}
