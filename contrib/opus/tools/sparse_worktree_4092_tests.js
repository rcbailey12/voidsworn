'use strict';
// Issue 4092 (Wave 2B): isolated temp-dir unit tests for tools/pc/sparse_worktree.ps1
// negative-refspec clone helper (-ExcludeBoardRelay / -RestoreFullFetch):
//   - Excludes refs/heads/board/* on fresh developer clones (init + remote add AND --single-branch)
//     while keeping origin/main and feature branches untouched and avoiding fetching board/* objects.
//   - Cleanly restores standard full fetch via -RestoreFullFetch (and supports -DryRun and -Status).
//   - STRICTLY refuses bare repos, repo-mirror.git, relay2-mirror.git, linked worktrees of bare
//     mirrors, mirror/relay remotes, board/pc-out-* refs, relay proof marker files, board/* HEAD,
//     and conflicting mode switches.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { removeTestDir } = require('./test_teardown');

const ROOT = path.resolve(__dirname, '../../..');
const HELPER = path.join(ROOT, 'tools/pc/sparse_worktree.ps1');
const shell = process.platform === 'win32' ? 'powershell.exe' : 'pwsh';

const probe = spawnSync(shell, ['-NoProfile', '-Command', 'exit 0'], { encoding: 'utf8', windowsHide: true });
if (probe.error || probe.status !== 0) {
  if (process.env.CI) throw new Error(shell + ' is required in CI');
  console.log('SKIP sparse_worktree_4092_tests: ' + shell + ' unavailable');
  process.exit(0);
}

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'sparse4092-'));
try {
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
  const gitStatus = (cwd, ...args) => spawnSync('git', ['-C', cwd, ...args], { env, encoding: 'utf8', windowsHide: true });
  const ps = args => spawnSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', HELPER, ...args], {
    env, encoding: 'utf8', windowsHide: true, timeout: 60000,
  });
  const put = (base, rel, data) => {
    const full = path.join(base, rel);
    fs.mkdirSync(path.dirname(full), { recursive: true });
    fs.writeFileSync(full, data);
    return full;
  };

  // Seed origin.git with main, a normal feature branch, and two board/* branches (including board/pc-out-*).
  const seed = path.join(tmp, 'seed');
  const origin = path.join(tmp, 'origin.git');
  fs.mkdirSync(seed, { recursive: true });
  git(seed, 'init', '-q', '-b', 'main');
  put(seed, 'godot/main.gd', 'extends Node\n');
  git(seed, 'add', '.');
  git(seed, 'commit', '-qm', 'main commit');
  const mainSha = git(seed, 'rev-parse', 'HEAD');

  git(seed, 'checkout', '-qb', 'neon/feature-4092');
  put(seed, 'godot/feature.gd', 'extends Node\n');
  git(seed, 'add', '.');
  git(seed, 'commit', '-qm', 'feature commit');
  const featSha = git(seed, 'rev-parse', 'HEAD');

  git(seed, 'checkout', '-qb', 'board/pc-out-9999', 'main');
  put(seed, 'shots/heavy.bin', Buffer.alloc(65536, 0xab));
  git(seed, 'add', '.');
  git(seed, 'commit', '-qm', 'legacy board pc-out shot');
  const boardPcOutSha = git(seed, 'rev-parse', 'HEAD');

  git(seed, 'checkout', '-qb', 'board/legacy-archive', 'main');
  put(seed, 'shots/archive.bin', Buffer.alloc(32768, 0xcd));
  git(seed, 'add', '.');
  git(seed, 'commit', '-qm', 'legacy board archive');
  const boardArchiveSha = git(seed, 'rev-parse', 'HEAD');

  git(seed, 'checkout', '-q', 'main');
  const cloneOrigin = spawnSync('git', ['clone', '-q', '--bare', seed, origin], { env, encoding: 'utf8', windowsHide: true });
  assert.equal(cloneOrigin.status, 0, cloneOrigin.stdout + cloneOrigin.stderr);

  // 1. Fresh developer checkout (git init + remote add origin): dry-run, enable, idempotency, fetch, restore.
  const devFresh = path.join(tmp, 'dev-fresh');
  fs.mkdirSync(devFresh, { recursive: true });
  git(devFresh, 'init', '-q', '-b', 'main');
  git(devFresh, 'remote', 'add', 'origin', origin);

  let r = ps(['-RepoPath', devFresh, '-ExcludeBoardRelay', '-DryRun']);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /dry-run: would configure negative fetch refspec \^refs\/heads\/board\/\*/);
  let specs = git(devFresh, 'config', '--local', '--get-all', 'remote.origin.fetch').split(/\r?\n/).filter(Boolean);
  assert(!specs.includes('^refs/heads/board/*'), 'dry-run must not mutate git config');

  r = ps(['-RepoPath', devFresh, '-ExcludeBoardRelay']);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /board relay fetch exclusion enabled/);

  // Idempotent second call must not duplicate the negative refspec.
  r = ps(['-RepoPath', devFresh, '-ExcludeBoardRelay']);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  specs = git(devFresh, 'config', '--local', '--get-all', 'remote.origin.fetch').split(/\r?\n/).filter(Boolean);
  assert.equal(specs.filter(s => s === '^refs/heads/board/*').length, 1, 'must not duplicate ^refs/heads/board/*');
  assert(specs.includes('+refs/heads/*:refs/remotes/origin/*'), 'standard positive refspec preserved');

  // -Status reports exclude_board_relay=enabled.
  r = ps(['-RepoPath', devFresh, '-Status']);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /^exclude_board_relay=enabled$/m);
  assert.match(r.stdout, /^fetch_refspec=\^refs\/heads\/board\/\*$/m);

  // Fetch pulls origin/main and origin/neon/feature-4092 cleanly, while skipping ALL origin/board/* branches and objects!
  git(devFresh, 'fetch', '-q', 'origin');
  assert.equal(git(devFresh, 'rev-parse', 'refs/remotes/origin/main'), mainSha, 'origin/main untouched');
  assert.equal(git(devFresh, 'rev-parse', 'refs/remotes/origin/neon/feature-4092'), featSha, 'feature branch fetched');
  const refsAfterExclude = git(devFresh, 'for-each-ref', '--format=%(refname)');
  assert(!refsAfterExclude.includes('board/'), 'must not fetch any board/* ref:\n' + refsAfterExclude);
  assert.notEqual(gitStatus(devFresh, 'cat-file', '-e', boardPcOutSha).status, 0, 'board/pc-out commit must not be downloaded');
  assert.notEqual(gitStatus(devFresh, 'cat-file', '-e', boardArchiveSha).status, 0, 'board/legacy commit must not be downloaded');

  // -RestoreFullFetch dry-run does not mutate; live restores full fetch cleanly!
  r = ps(['-RepoPath', devFresh, '-RestoreFullFetch', '-DryRun']);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /dry-run: would restore full fetch refspec/);
  specs = git(devFresh, 'config', '--local', '--get-all', 'remote.origin.fetch').split(/\r?\n/).filter(Boolean);
  assert(specs.includes('^refs/heads/board/*'), 'dry-run restore must leave config unchanged');

  r = ps(['-RepoPath', devFresh, '-RestoreFullFetch']);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /full fetch restored/);
  r = ps(['-RepoPath', devFresh, '-Status']);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /^exclude_board_relay=disabled$/m);

  git(devFresh, 'fetch', '-q', 'origin');
  assert.equal(git(devFresh, 'rev-parse', 'refs/remotes/origin/board/pc-out-9999'), boardPcOutSha, 'restored fetch pulls board/pc-out-*');
  assert.equal(git(devFresh, 'rev-parse', 'refs/remotes/origin/board/legacy-archive'), boardArchiveSha, 'restored fetch pulls board/*');

  // 2. Single-branch developer clone (--branch main --single-branch) upgrades cleanly to wildcard + negative refspec!
  const devSingle = path.join(tmp, 'dev-single');
  const cloneSingle = spawnSync('git', ['clone', '-q', '--branch', 'main', '--single-branch', origin, devSingle], { env, encoding: 'utf8', windowsHide: true });
  assert.equal(cloneSingle.status, 0, cloneSingle.stdout + cloneSingle.stderr);
  r = ps(['-RepoPath', devSingle, '-ExcludeBoardRelay']);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  git(devSingle, 'fetch', '-q', 'origin');
  assert.equal(git(devSingle, 'rev-parse', 'refs/remotes/origin/main'), mainSha);
  assert.equal(git(devSingle, 'rev-parse', 'refs/remotes/origin/neon/feature-4092'), featSha);
  assert(!git(devSingle, 'for-each-ref', '--format=%(refname)').includes('board/'));

  // 3. STRICT REFUSALS: bare repo, repo-mirror.git, relay2-mirror.git, linked worktree of mirror, mirror remote, relay URL.
  const repoMirror = path.join(tmp, 'repo-mirror.git');
  const relay2Mirror = path.join(tmp, 'relay2-mirror.git');
  const mirrorClone = spawnSync('git', ['clone', '-q', '--mirror', origin, repoMirror], { env, encoding: 'utf8', windowsHide: true });
  assert.equal(mirrorClone.status, 0, mirrorClone.stdout + mirrorClone.stderr);
  const relay2Clone = spawnSync('git', ['clone', '-q', '--mirror', origin, relay2Mirror], { env, encoding: 'utf8', windowsHide: true });
  assert.equal(relay2Clone.status, 0, relay2Clone.stdout + relay2Clone.stderr);

  for (const [label, target] of [
    ['bare origin.git', origin],
    ['repo-mirror.git', repoMirror],
    ['relay2-mirror.git', relay2Mirror],
  ]) {
    r = ps(['-RepoPath', target, '-ExcludeBoardRelay']);
    assert.notEqual(r.status, 0, `must refuse -ExcludeBoardRelay on ${label}`);
    r = ps(['-RepoPath', target, '-RestoreFullFetch']);
    assert.notEqual(r.status, 0, `must refuse -RestoreFullFetch on ${label}`);
  }

  // Linked worktree attached to repo-mirror.git must be refused.
  const mirrorWt = path.join(tmp, 'mirror-wt');
  git(repoMirror, 'worktree', 'add', '-q', '--detach', mirrorWt, 'main');
  r = ps(['-RepoPath', mirrorWt, '-ExcludeBoardRelay']);
  assert.notEqual(r.status, 0, 'must refuse linked worktree of repo-mirror.git');

  // Non-bare clone whose remote points to repo-mirror.git or voidsworn-relay-2 must be refused.
  const fromMirror = path.join(tmp, 'from-mirror');
  fs.mkdirSync(fromMirror, { recursive: true });
  git(fromMirror, 'init', '-q', '-b', 'main');
  git(fromMirror, 'remote', 'add', 'origin', repoMirror);
  r = ps(['-RepoPath', fromMirror, '-ExcludeBoardRelay']);
  assert.notEqual(r.status, 0, 'must refuse clone targeting repo-mirror.git');

  const fromRelayUrl = path.join(tmp, 'from-relay-url');
  fs.mkdirSync(fromRelayUrl, { recursive: true });
  git(fromRelayUrl, 'init', '-q', '-b', 'main');
  git(fromRelayUrl, 'remote', 'add', 'origin', 'https://github.com/rcbailey12/voidsworn-relay-2.git');
  r = ps(['-RepoPath', fromRelayUrl, '-ExcludeBoardRelay']);
  assert.notEqual(r.status, 0, 'must refuse clone targeting voidsworn-relay-2');

  // Non-bare repo with remote.origin.mirror=true must be refused.
  const mirrorFlagRepo = path.join(tmp, 'mirror-flag-repo');
  fs.mkdirSync(mirrorFlagRepo, { recursive: true });
  git(mirrorFlagRepo, 'init', '-q', '-b', 'main');
  git(mirrorFlagRepo, 'remote', 'add', 'origin', origin);
  git(mirrorFlagRepo, 'config', '--local', 'remote.origin.mirror', 'true');
  r = ps(['-RepoPath', mirrorFlagRepo, '-ExcludeBoardRelay']);
  assert.notEqual(r.status, 0, 'must refuse remote.origin.mirror=true');

  // Non-bare repo configured via git remote add --mirror=fetch (+refs/*:refs/*) must be refused on BOTH switches!
  const mirrorFetchRepo = path.join(tmp, 'mirror-fetch-repo');
  fs.mkdirSync(mirrorFetchRepo, { recursive: true });
  git(mirrorFetchRepo, 'init', '-q', '-b', 'main');
  git(mirrorFetchRepo, 'remote', 'add', '--mirror=fetch', 'origin', origin);
  r = ps(['-RepoPath', mirrorFetchRepo, '-ExcludeBoardRelay']);
  assert.notEqual(r.status, 0, 'must refuse -ExcludeBoardRelay on --mirror=fetch remote');
  assert.match(r.stdout + r.stderr, /mirror fetch refspec/);
  r = ps(['-RepoPath', mirrorFetchRepo, '-RestoreFullFetch']);
  assert.notEqual(r.status, 0, 'must refuse -RestoreFullFetch on --mirror=fetch remote');
  assert.match(r.stdout + r.stderr, /mirror fetch refspec/);

  // Secondary relay URL (multi-valued remote.origin.url) and relay pushurl must be refused on BOTH switches!
  const multiUrlRepo = path.join(tmp, 'multi-url-relay');
  fs.mkdirSync(multiUrlRepo, { recursive: true });
  git(multiUrlRepo, 'init', '-q', '-b', 'main');
  git(multiUrlRepo, 'remote', 'add', 'origin', origin);
  git(multiUrlRepo, 'remote', 'set-url', '--add', 'origin', 'https://github.com/rcbailey12/voidsworn-relay-2.git');
  r = ps(['-RepoPath', multiUrlRepo, '-ExcludeBoardRelay']);
  assert.notEqual(r.status, 0, 'must refuse -ExcludeBoardRelay when secondary remote URL targets relay');
  assert.match(r.stdout + r.stderr, /relay or PC mirror/);
  r = ps(['-RepoPath', multiUrlRepo, '-RestoreFullFetch']);
  assert.notEqual(r.status, 0, 'must refuse -RestoreFullFetch when secondary remote URL targets relay');
  assert.match(r.stdout + r.stderr, /relay or PC mirror/);

  const pushUrlRepo = path.join(tmp, 'pushurl-relay');
  fs.mkdirSync(pushUrlRepo, { recursive: true });
  git(pushUrlRepo, 'init', '-q', '-b', 'main');
  git(pushUrlRepo, 'remote', 'add', 'origin', origin);
  git(pushUrlRepo, 'config', '--local', 'remote.origin.pushurl', 'https://github.com/rcbailey12/voidsworn-relay.git');
  r = ps(['-RepoPath', pushUrlRepo, '-ExcludeBoardRelay']);
  assert.notEqual(r.status, 0, 'must refuse -ExcludeBoardRelay when remote pushurl targets relay');
  assert.match(r.stdout + r.stderr, /relay or PC mirror/);
  r = ps(['-RepoPath', pushUrlRepo, '-RestoreFullFetch']);
  assert.notEqual(r.status, 0, 'must refuse -RestoreFullFetch when remote pushurl targets relay');
  assert.match(r.stdout + r.stderr, /relay or PC mirror/);

  // 3b. Child subdirectory AND linked worktree of a NON-BARE repo-mirror.git must be refused on BOTH switches!
  const nonBareMirror = path.join(tmp, 'non-bare-parent', 'repo-mirror.git');
  const nbClone = spawnSync('git', ['clone', '-q', '--branch', 'main', '--single-branch', origin, nonBareMirror], { env, encoding: 'utf8', windowsHide: true });
  assert.equal(nbClone.status, 0, nbClone.stdout + nbClone.stderr);
  const nonBareChild = path.join(nonBareMirror, 'nested', 'sub');
  fs.mkdirSync(nonBareChild, { recursive: true });
  r = ps(['-RepoPath', nonBareChild, '-ExcludeBoardRelay']);
  assert.notEqual(r.status, 0, 'must refuse -ExcludeBoardRelay from child subdir of non-bare repo-mirror.git');
  assert.match(r.stdout + r.stderr, /mirror repository/);
  r = ps(['-RepoPath', nonBareChild, '-RestoreFullFetch']);
  assert.notEqual(r.status, 0, 'must refuse -RestoreFullFetch from child subdir of non-bare repo-mirror.git');
  assert.match(r.stdout + r.stderr, /mirror repository/);
  // Also test invoking with cwd inside the child dir and default -RepoPath!
  const rCwd = spawnSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', HELPER, '-ExcludeBoardRelay'], {
    cwd: nonBareChild, env, encoding: 'utf8', windowsHide: true, timeout: 60000,
  });
  assert.notEqual(rCwd.status, 0, 'must refuse -ExcludeBoardRelay when cwd is child subdir of non-bare repo-mirror.git');
  assert.match(rCwd.stdout + rCwd.stderr, /mirror repository/);

  const nonBareMirrorWt = path.join(tmp, 'clean-looking-wt');
  git(nonBareMirror, 'worktree', 'add', '-q', '-b', 'wt-branch', nonBareMirrorWt, 'main');
  r = ps(['-RepoPath', nonBareMirrorWt, '-ExcludeBoardRelay']);
  assert.notEqual(r.status, 0, 'must refuse -ExcludeBoardRelay from linked worktree of non-bare repo-mirror.git');
  assert.match(r.stdout + r.stderr, /mirror repository/);
  r = ps(['-RepoPath', nonBareMirrorWt, '-RestoreFullFetch']);
  assert.notEqual(r.status, 0, 'must refuse -RestoreFullFetch from linked worktree of non-bare repo-mirror.git');
  assert.match(r.stdout + r.stderr, /mirror repository/);

  // 3c. Git url.<mirror>.insteadOf AND url.<relay>.pushInsteadOf aliases must be caught via resolved git remote get-url!
  const insteadOfRepo = path.join(tmp, 'insteadof-mirror');
  fs.mkdirSync(insteadOfRepo, { recursive: true });
  git(insteadOfRepo, 'init', '-q', '-b', 'main');
  git(insteadOfRepo, 'config', '--local', `url.${repoMirror.replace(/\\/g, '/')}/.insteadOf`, 'alias-mirror:');
  git(insteadOfRepo, 'remote', 'add', 'origin', 'alias-mirror:');
  r = ps(['-RepoPath', insteadOfRepo, '-ExcludeBoardRelay']);
  assert.notEqual(r.status, 0, 'must refuse -ExcludeBoardRelay when url.<mirror>.insteadOf resolves to repo-mirror.git');
  assert.match(r.stdout + r.stderr, /relay or PC mirror/);
  r = ps(['-RepoPath', insteadOfRepo, '-RestoreFullFetch']);
  assert.notEqual(r.status, 0, 'must refuse -RestoreFullFetch when url.<mirror>.insteadOf resolves to repo-mirror.git');
  assert.match(r.stdout + r.stderr, /relay or PC mirror/);

  const pushInsteadOfRepo = path.join(tmp, 'pushinsteadof-relay');
  fs.mkdirSync(pushInsteadOfRepo, { recursive: true });
  git(pushInsteadOfRepo, 'init', '-q', '-b', 'main');
  git(pushInsteadOfRepo, 'remote', 'add', 'origin', origin);
  git(pushInsteadOfRepo, 'config', '--local', 'url.https://github.com/rcbailey12/voidsworn-relay-2.git.pushInsteadOf', origin);
  r = ps(['-RepoPath', pushInsteadOfRepo, '-ExcludeBoardRelay']);
  assert.notEqual(r.status, 0, 'must refuse -ExcludeBoardRelay when pushInsteadOf resolves to voidsworn-relay-2');
  assert.match(r.stdout + r.stderr, /relay or PC mirror/);
  r = ps(['-RepoPath', pushInsteadOfRepo, '-RestoreFullFetch']);
  assert.notEqual(r.status, 0, 'must refuse -RestoreFullFetch when pushInsteadOf resolves to voidsworn-relay-2');
  assert.match(r.stdout + r.stderr, /relay or PC mirror/);

  // 4. STRICT REFUSALS: repos with board/pc-out-* refs, relay proof markers (including common dir of linked worktree), or board/* HEAD.
  // 4a. Local ref refs/heads/board/pc-out-*
  const withLocalBoardRef = path.join(tmp, 'with-local-board-ref');
  const c1 = spawnSync('git', ['clone', '-q', '--branch', 'main', '--single-branch', origin, withLocalBoardRef], { env, encoding: 'utf8', windowsHide: true });
  assert.equal(c1.status, 0, c1.stdout + c1.stderr);
  git(withLocalBoardRef, 'branch', 'board/pc-out-5555', 'main');
  r = ps(['-RepoPath', withLocalBoardRef, '-ExcludeBoardRelay']);
  assert.notEqual(r.status, 0, 'must refuse repo with refs/heads/board/pc-out-*');
  assert.match(r.stdout + r.stderr, /board\/pc-out-\*/);

  // 4b. Remote tracking ref refs/remotes/origin/board/pc-out-* (devFresh now has it after full fetch!)
  r = ps(['-RepoPath', devFresh, '-ExcludeBoardRelay']);
  assert.notEqual(r.status, 0, 'must refuse repo with refs/remotes/origin/board/pc-out-*');
  assert.match(r.stdout + r.stderr, /board\/pc-out-\*/);

  // 4c. Relay proof marker file (relay_receipt.txt naming board/pc-out-*)
  const withMarker = path.join(tmp, 'with-relay-marker');
  const c2 = spawnSync('git', ['clone', '-q', '--branch', 'main', '--single-branch', origin, withMarker], { env, encoding: 'utf8', windowsHide: true });
  assert.equal(c2.status, 0, c2.stdout + c2.stderr);
  put(withMarker, 'relay_receipt.txt', 'board/pc-out-7777 out_leaf\n');
  r = ps(['-RepoPath', withMarker, '-ExcludeBoardRelay']);
  assert.notEqual(r.status, 0, 'must refuse repo with board/pc-out-* relay_receipt.txt marker');
  assert.match(r.stdout + r.stderr, /relay proof marker/);

  // 4c-ii. Linked worktree whose shared Git common dir holds a relay proof marker must be refused!
  const wtBase = path.join(tmp, 'wt-common-base');
  const cWt = spawnSync('git', ['clone', '-q', '--branch', 'main', '--single-branch', origin, wtBase], { env, encoding: 'utf8', windowsHide: true });
  assert.equal(cWt.status, 0, cWt.stdout + cWt.stderr);
  const linkedWt = path.join(tmp, 'wt-common-linked');
  git(wtBase, 'worktree', 'add', '-q', '-b', 'dev-wt', linkedWt, 'main');
  put(path.join(wtBase, '.git'), 'relay_receipt.txt', 'board/pc-out-8888 out_leaf\n');
  r = ps(['-RepoPath', linkedWt, '-ExcludeBoardRelay']);
  assert.notEqual(r.status, 0, 'must refuse linked worktree when shared git common dir holds relay proof marker');
  assert.match(r.stdout + r.stderr, /relay proof marker/);

  // 4d. Checked-out branch under board/*
  const onBoardHead = path.join(tmp, 'on-board-head');
  const c3 = spawnSync('git', ['clone', '-q', '--branch', 'main', '--single-branch', origin, onBoardHead], { env, encoding: 'utf8', windowsHide: true });
  assert.equal(c3.status, 0, c3.stdout + c3.stderr);
  git(onBoardHead, 'checkout', '-qb', 'board/review-branch');
  r = ps(['-RepoPath', onBoardHead, '-ExcludeBoardRelay']);
  assert.notEqual(r.status, 0, 'must refuse repo with HEAD under refs/heads/board/');
  assert.match(r.stdout + r.stderr, /current branch is under board\//);

  // 4e. Conflicting mode switches and invalid remote name refused.
  r = ps(['-RepoPath', devSingle, '-ExcludeBoardRelay', '-RestoreFullFetch']);
  assert.notEqual(r.status, 0, 'must refuse conflicting -ExcludeBoardRelay and -RestoreFullFetch');
  r = ps(['-RepoPath', devSingle, '-ExcludeBoardRelay', '-Remote', '-bad']);
  assert.notEqual(r.status, 0, 'must refuse invalid remote name');

  console.log('PASS sparse_worktree_4092_tests: -ExcludeBoardRelay, -RestoreFullFetch, -DryRun, -Status, object-level board/* skip, and all bare/mirror/mirror=fetch/multi-URL/pushurl/commonDir/relay/pc-out-* refusals verified');
} finally {
  removeTestDir(tmp);
}
