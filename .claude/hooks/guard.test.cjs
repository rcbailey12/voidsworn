'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const settings = require('../settings.json');

const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'voidsworn-hooks-'));
const work = path.join(temp, 'fixture');
const remote = path.join(temp, 'origin.git');
const root = path.resolve(__dirname, '../..');
const session_id = path.basename(temp);
const ruling = 'contrib/opus/findings/R1.md';
const latest = 'contrib/opus/loop/2026-12-02T2140Z.md';
const loop = 'contrib/opus/LOOP.md';
// Main seat: no seat variable, as every cloud Opus thread (Board and workers) launches.
const mainEnv = { ...process.env, CLAUDE_PROJECT_DIR: work };
delete mainEnv.VOIDSWORN_CLAUDE_SEAT;
delete mainEnv.VOIDSWORN_BOARD_SESSION_ID;
delete mainEnv.VOIDSWORN_CLOUD_MERGE;
const cloudMergeEnv = { ...mainEnv, VOIDSWORN_CLOUD_MERGE: '1' };
// Fenced seat: a launch that names a non-main seat keeps the contrib/<seat>/ fence.
const fencedEnv = { ...mainEnv, VOIDSWORN_CLAUDE_SEAT: 'fable' };
const opusEnv = { ...mainEnv, VOIDSWORN_CLAUDE_SEAT: 'opus' };

function git(...args) {
  const result = spawnSync('git', args, { cwd: work, encoding: 'utf8', windowsHide: true });
  assert.equal(result.status, 0, result.stderr || String(result.error));
  return result.stdout.trim();
}

function write(file, content) {
  const target = path.join(work, file);
  fs.mkdirSync(path.dirname(target), { recursive: true });
  fs.writeFileSync(target, content);
}

function hook(hook_event_name, tool_name, tool_input, options = {}) {
  const { env = mainEnv, ...extra } = options;
  options = extra;
  const spec = settings.hooks[hook_event_name].find(group => !group.matcher ||
    new RegExp('^(?:' + group.matcher + ')$').test(tool_name));
  assert.ok(spec, 'Missing configured hook for ' + hook_event_name + ' ' + tool_name);
  const [handler] = spec.hooks;
  assert.equal(handler.command, 'node');
  const args = handler.args.map(arg => arg.replace('${CLAUDE_PROJECT_DIR}', root));
  const input = JSON.stringify({ hook_event_name, tool_name, tool_input, session_id, cwd: work, ...options });
  return spawnSync(process.execPath, args, { input, env, encoding: 'utf8', timeout: 120000, windowsHide: true });
}

function permit(result) {
  assert.equal(result.status, 0, result.stderr || String(result.error));
}

function deny(result, reason) {
  assert.equal(result.status, 2, result.stderr || String(result.error));
  assert.match(result.stderr, reason);
}

function pre(tool, input, options) {
  return hook('PreToolUse', tool, input, options);
}

function shell(command, options) {
  return pre('Bash', { command }, options);
}

fs.mkdirSync(work);
try {
  git('init', '-b', 'main');
  git('config', 'user.name', 'Hook Test');
  git('config', 'user.email', 'hooks@example.invalid');
  git('init', '--bare', remote);
  git('remote', 'add', 'origin', remote);
  write('README.md', 'fixture\n');
  write('.gitignore', 'godot/.godot/\n');
  write(loop, 'before\n');
  write(ruling, '| R1 | First ruling. |\n');
  write(latest, '- LATEST First note.\n');
  // Stand-ins exercise hook dispatch and exit handling. The standing rows run the real lints.
  const lintInputs = [['memory_lint_tests.js', ruling], ['doc_check_tests.js', latest], ['seat_facts_tests.js', loop]];
  for (const [lint, log] of lintInputs) {
    write('contrib/opus/tools/' + lint, `
      const fs = require('node:fs');
      const path = require('node:path');
      const log = fs.readFileSync(path.join(process.env.VS_ROOT, ${JSON.stringify(log)}), 'utf8');
      if (log.includes('planted lint error')) {
        console.error('FAIL: planted lint error');
        process.exitCode = 1;
      }
    `);
  }
  write('godot/project.godot', 'config_version=5\n');
  write('godot/tools/ci/load_all.gd', fs.readFileSync(path.join(root, 'godot/tools/ci/load_all.gd')));
  git('add', '.');
  git('commit', '-m', 'Seed isolated fixture');
  git('--git-dir', remote, 'fetch', work, 'HEAD:refs/heads/main');
  git('fetch', 'origin', 'main');

  const main = {};
  const fence = { env: fencedEnv };
  const subagent = { agent_id: 'helper' };
  const preGuard = settings.hooks.PreToolUse[0].hooks[0];
  assert.equal(preGuard.onFailure, 'block');
  assert.ok(settings.permissions.deny.includes('Read(//**/.env)'));
  assert.ok(settings.permissions.deny.includes('Read(//**/secrets/**)'));
  deny(pre('Read', { file_path: path.join(work, 'nested/.env') }, main), /protected files/);
  deny(pre('Read', { file_path: 'nested/.envrc' }, main), /protected files/);
  deny(pre('Grep', { path: 'nested/SECRETS/readme.txt' }, main), /protected files/);
  deny(pre('Read', { file_path: 'nested/server.key' }, fence), /protected files/);
  deny(shell('cat "nested/.env.local"', main), /protected files/);
  deny(pre('PowerShell', { command: 'Get-Content -LiteralPath secrets/credentials.json' }, main), /protected files/);
  deny(shell('git show HEAD:.env', main), /protected files/);
  permit(pre('Read', { file_path: 'README.md' }, main));
  permit(shell('git commit -m "Move secrets note to the README"', main));
  permit(shell('grep -rn secrets .github/workflows', main));
  // Fable's audit of PR 1706: code such as board.key( is not a key file; a path or an existing file still is
  permit(shell('grep -n "board.key(" godot/battle.gd', main));
  deny(shell('cat certs/server.key', main), /protected files/);
  deny(shell('cat HEAD:server.pem', main), /protected files/);
  write('server.key', 'not really\n');
  deny(shell('cat server.key', main), /protected files/);
  fs.rmSync(path.join(work, 'server.key'));
  deny(shell('cat .env.key', main), /protected files/);
  console.log('PASS credential guard: blocked file, search, Bash, PowerShell and Git reads; plain word "secrets" allowed');

  // Must pass: main seats (no seat variable, or seat opus) work anywhere in the repo, as Opus helper threads do.
  permit(pre('Edit', { file_path: 'godot/rules/battle.gd' }, main));
  permit(pre('Write', { file_path: 'tools/new_tool.js' }, main));
  permit(pre('Edit', { file_path: 'docs/RULEBOOK.md' }, subagent));
  permit(pre('Edit', { file_path: 'godot/rules/battle.gd' }, { env: opusEnv }));
  permit(shell('godot --headless --path godot --script res://tools/ci/load_all.gd', main));
  permit(shell('node contrib/opus/tools/sync_skills.js && node tools/checks.js', main));
  permit(shell('echo changed > README.md', main));
  console.log('PASS main seat: edits in godot/, tools/ and docs/, and ordinary shell, all allowed with no seat set');

  assert.deepEqual(settings.permissions.deny.filter(rule => rule.includes('build/export')), ['Edit(//**/build/export/**)']);
  for (const tool of ['Edit', 'Write', 'MultiEdit', 'NotebookEdit']) {
    const key = tool === 'NotebookEdit' ? 'notebook_path' : 'file_path';
    for (const target of ['build/export/state.txt', 'BUILD\\EXPORT\\game.pck', path.join(work, 'build/export/new.txt'),
      'build/other/../export/a.ipynb']) {
      deny(pre(tool, { [key]: target }), /build\/export/);
    }
    permit(pre(tool, { [key]: 'build/export-scratch/game.pck' }));
  }
  permit(pre('Read', { file_path: 'build/export/state.txt' }));
  const exportDir = path.join(work, 'build/export');
  const linkedExport = path.join(work, 'linked-export');
  fs.mkdirSync(exportDir, { recursive: true });
  fs.symlinkSync(exportDir, linkedExport, process.platform === 'win32' ? 'junction' : 'dir');
  deny(pre('Write', { file_path: 'linked-export/new.txt' }), /build\/export/);
  deny(shell('echo changed > linked-export/new.txt'), /build\/export/);
  fs.unlinkSync(linkedExport);
  const linkedBuild = path.join(work, 'linked-build');
  fs.symlinkSync(path.dirname(exportDir), linkedBuild, process.platform === 'win32' ? 'junction' : 'dir');
  deny(shell('mv linked-build elsewhere'), /build\/export/);
  fs.unlinkSync(linkedBuild);
  fs.mkdirSync(path.join(work, 'scratch'));
  for (const tool of ['Bash', 'PowerShell']) {
    const run = (command, options) => pre(tool, { command }, options);
    for (const rule of ['taskkill */IM *', 'git push *--force *', 'git push *-f *',
      'git push *--force-with-lease* main', 'git reset *--hard origin/main']) {
      assert.ok(settings.permissions.deny.includes(tool + '(' + rule + ')'));
    }
    for (const command of ['taskkill /IM Godot.exe', 'taskkill.exe /F /im godot*', 'taskkill -im game.exe',
      'echo harmless && TASKKILL /iM *', 'Stop-Process -Force -Name godot', 'kill -ProcessName:game',
      'spps -nAmE game', 'Get-Process | Stop-Process -ProcessName game', 'cmd /c taskkill /im game.exe',
      'powershell.exe -NoProfile -Command "Stop-Process -Name game"',
      'Stop-Process godot', 'Stop-Process -Force godot', 'spps godot', 'kill godot',
      'Stop-Process -N godot', 'spps -na:godot', 'kill -nam=godot', 'Stop-Process -Name:1234',
      'Stop-Process -p godot', 'spps -ProcessN:1234', 'kill -ProcessName=1234',
      'Get-Process godot | Stop-Process', 'Get-Process -Name godot | Stop-Process -Force',
      'ps godot | spps', 'ps godot | kill 1234', 'Get-Process godot |\n Stop-Process',
      'taskkill /FI "IMAGENAME eq godot.exe"', 'taskkill.exe -fi "ImageName ne game.exe" /f']) {
      deny(run(command), /verified PID/);
    }
    for (const command of ['taskkill /F /PID 1234', 'Stop-Process -Id 1234', 'kill -Id 1234', 'spps -Id 1234',
      'kill -9 1234', 'kill 1234', 'spps 1234', 'Stop-Process 1234', 'Stop-Process -Id 1234 -Force',
      'Stop-Process -Force -Id:1234', 'Get-Process -Name godot', 'Get-Process | Stop-Process -Id 1234',
      'taskkill /FI "PID eq 1234" /PID 1234', 'git grep "taskkill /IM"', 'Get-Content build/export/state.txt',
      'Get-Content build/log', 'ls build', 'Test-Path build', 'git status -- build build/export',
      'git clean -ndfx', 'git clean --dry-run -f -- build', 'git clean -fdx -- scratch',
      'git -C scratch clean -fdx', 'git clean -fdx -e build/export/', 'git clean -fdx --exclude=build/export -- build',
      'rm -rf scratch', 'mv build_old build_backup', 'Remove-Item -Recurse build/tmp',
      'Test-Path build/export/Voidsworn.exe', 'ls build/export', 'Get-ChildItem .\\build\\export',
      'rm -rf build/export-old', 'cat build/export/state.txt > scratch.txt', 'echo ok > build/scratch']) {
      permit(run(command));
    }
    for (const command of ['rm -rf build/export', 'Remove-Item -Force .\\build\\export\\Voidsworn.exe',
      'mv build/export/Voidsworn.pck old', 'Move-Item game "C:\\Game folder\\BUILD\\EXPORT\\game.exe"',
      'cp game build/export/', 'Copy-Item -Destination build/export game', 'touch build/export/state',
      'Rename-Item build/export old', 'echo ok; Set-Content -LiteralPath build/export/state.txt ok',
      'echo ok >build/export/state.txt', 'echo ok 2>> "build/export/log.txt"', 'echo ok | tee build/export/log',
      'ls | Out-File build/export/list', 'cd build && rm -r export', 'cd build/export; del game.pck',
      'Get-ChildItem build/export | Remove-Item', '[IO.File]::WriteAllText("build/export/state", "ok")',
      'Get-Item build | Remove-Item -Recurse', 'Remove-Item build\\export\\ -Recurse', 'rm build/export/a=b',
      'Remove-Item "build\\export\\"', 'Remove-Item "build\\export\\" -Recurse', 'Remove-Item -Recurse -Force build',
      'rm -rf build', 'rm -rf build/*', 'rmdir /s /q build', 'mv build build_old', 'Rename-Item build build_old',
      'git clean -fd -- build/export', 'git clean -fdx', 'git clean -f', 'git clean -df -- build',
      'git clean --force build/', 'git clean -fx -e scratch', 'git clean -fdxe scratch', 'git -C build clean -fdx',
      'git clean -fdX -e build/export/', 'git clean -fdx -- .',
      'sed -i s/a/b/ build/export/state.txt', 'bash -c "rm -rf build/export"']) {
      deny(run(command), /build\/export/);
    }
    deny(run('rm game.exe', { cwd: path.join(work, 'build/export') }), /build\/export/);
    deny(run('git reset --hard'), /reset --hard/);
    deny(run('git reset --hard HEAD~1'), /reset --hard/);
    permit(run('git reset --soft HEAD~1'));
  }
  assert.ok(settings.permissions.deny.includes('PowerShell(Stop-Process *-Name *)'));
  assert.ok(settings.permissions.deny.includes('PowerShell(Stop-Process *-ProcessName *)'));
  console.log('PASS process, export and main reset guards on both shells and all file edit tools');

  deny(pre('Edit', { file_path: 'README.md' }, fence), /edits only under contrib\/fable/);
  deny(pre('Write', { file_path: 'contrib/muse/notes.md' }, fence), /contrib\/fable/);
  deny(pre('NotebookEdit', { notebook_path: 'contrib/fable/../../README.md' }, fence), /contrib\/fable/);
  deny(pre('Write', { file_path: path.join(temp, 'outside.txt') }, fence), /contrib\/fable/);
  deny(shell('echo changed > README.md', fence), /Fenced seats use Claude file tools/);
  permit(pre('Write', { file_path: 'contrib/fable/new/notes.md' }, fence));
  fs.mkdirSync(path.join(work, 'contrib/fable'), { recursive: true });
  fs.symlinkSync(temp, path.join(work, 'contrib/fable/link'), process.platform === 'win32' ? 'junction' : 'dir');
  deny(pre('Write', { file_path: 'contrib/fable/link/new.txt' }, fence), /contrib\/fable/);
  fs.unlinkSync(path.join(work, 'contrib/fable/link'));
  console.log('PASS fenced seat: a named non-main seat is held to contrib/<seat>/, traversal and symlink escapes blocked');

  // Must pass: ordinary pushes, never checked beyond "does it land on main".
  git('switch', '-q', '-c', 'opus/issue-1660');
  permit(shell('git push -q origin opus/issue-1660', main));
  permit(shell('git push -u origin HEAD:refs/heads/opus/issue-1660', main));
  permit(shell('git push origin A:refs/heads/board/pin-a B:refs/heads/board/pin-b', main));
  permit(shell('git push --force-with-lease origin opus/issue-1660', main));
  permit(shell('git reset --hard'));
  permit(shell('git reset --hard origin/opus/issue-1660'));
  permit(shell('git reset --hard feature/main-menu'));
  permit(shell('git push --force-with-lease=refs/heads/opus/issue-1660 origin opus/issue-1660'));
  for (const flag of ['--force', '-f', '-uf', '--force-with-lease -f']) {
    deny(shell('git push ' + flag + ' origin opus/issue-1660'), /force pushes/);
  }
  deny(shell('git push origin +HEAD:refs/heads/opus/issue-1660'), /force pushes/);
  deny(shell('git push --force-with-lease origin HEAD:refs/heads/main'), /fast-forward/);
  deny(shell('git push --force-with-lease=main origin opus/issue-1660'), /fast-forward/);
  deny(pre('PowerShell', { command: 'git push origin opus/issue-1660 --force' }), /force pushes/);
  for (const ref of ['main', 'origin/main', 'refs/heads/main', 'refs/remotes/origin/main~1']) {
    deny(shell('git status && git reset --hard ' + ref), /reset --hard/);
  }
  deny(shell('git switch main && git reset --hard'), /reset --hard/);
  deny(shell('pwsh -Command "git push -f origin opus/issue-1660"'), /force pushes/);
  permit(shell('cd ' + work + ' && git push -u origin opus/issue-1660', main));
  permit(shell('for i in 1 2 3; do git push -u origin opus/issue-1660 && break; sleep 2; done', main));
  deny(shell('git push origin', main), /explicit remote/);
  deny(shell('git push origin HEAD', main), /named branch or refspec/);
  deny(shell('git --git-dir .git push origin', main), /explicit remote/);
  deny(shell('git push origin "$BRANCH"', main), /plain git push/);
  deny(shell('git push origin HEAD:heads/main', main), /named branch or refspec/);
  git('config', 'push.default', 'upstream');
  deny(shell('git push', main), /explicit remote/);
  git('config', 'remote.origin.push', 'refs/heads/opus/issue-1660:refs/heads/board/fixture');
  deny(shell('git push origin opus/issue-1660', main), /named branch or refspec/);
  permit(shell('git push origin HEAD:refs/heads/opus/issue-1660', main));
  git('config', '--unset', 'remote.origin.push');
  permit(shell('git push relay HEAD:refs/heads/pc-out-proof', main));
  permit(shell('git push -q origin opus/issue-1660', fence));
  permit(shell('git commit -m "main menu push fix"', main));
  console.log('PASS ordinary pushes: -q, -u, two pins in one call, lease, compound and retry loops all go through');

  deny(shell('git push origin HEAD:refs/heads/main', fence), /Only a main seat/);
  deny(shell('git push --mirror origin', main), /named branches/);
  deny(shell("git push origin 'refs/heads/*:refs/heads/*'", main), /wildcard/);
  deny(shell('git push origin :', main), /matching refspec/);
  deny(shell('git push --repo origin +HEAD:main', main), /explicit remote/);
  deny(shell('git -c alias.ship=push ship origin opus/issue-1660:main', main), /not through an alias/);
  git('config', 'alias.ship', 'push');
  deny(shell('git ship origin opus/issue-1660:main', main), /not through an alias/);
  git('config', 'alias.deliver', 'ship');
  deny(shell('git deliver origin opus/issue-1660:main', main), /not through an alias/);
  git('config', 'alias.st', 'status --short');
  permit(shell('git st', main));
  git('config', 'alias.pushlog', 'log --grep=push');
  permit(shell('git pushlog', main));
  git('config', 'alias.lg', '!git log --oneline --grep="git push"');
  permit(shell('git lg', main));
  git('config', 'alias.apinotes', "!printf '%s' 'gh api repos/team/game/merges'");
  permit(shell('git apinotes', main));
  for (const name of ['status', 'diff', 'log']) {
    permit(shell('git -c alias.' + name + '=push ' + name, main));
  }
  permit(shell('git log --grep="example; git push origin main"', main));
  for (const expansion of [
    '!git -c color.ui=never push', '!git send-pack', '!gh api repos/team/game/merges',
    '!f() { git log -1 && git push; }; f', '!echo "$(git status)"',
  ]) {
    git('config', 'alias.shellship', expansion);
    deny(shell('git shellship', main), /not through an alias/);
  }
  deny(shell('git push origin :main', main), /cannot be deleted/);
  deny(shell('git push origin --delete main', main), /cannot be deleted/);
  deny(shell('git push -f origin HEAD:main', main), /fast-forward/);
  deny(shell('git push origin +HEAD:main', main), /fast-forward/);
  write('godot/feature.gd', 'extends Node\n');
  git('add', 'godot/feature.gd');
  git('commit', '-m', 'Feature work on the issue branch');
  deny(shell('git push origin opus/issue-1660:main', main), /Each commit/);
  deny(shell('git push origin "$B":main', main), /plain git push/);
  deny(pre('mcp__github__push_files', { branch: 'main' }, main), /Direct writes to main/);
  deny(pre('mcp__github__create_or_update_file', { path: 'x' }, main), /Name the branch/);
  permit(pre('mcp__github__push_files', { branch: 'opus/issue-1660' }, main));
  permit(pre('mcp__github__create_branch', { branch: 'opus/issue-1660', from_branch: 'main' }, main));
  deny(shell('gh api -X PATCH repos/team/game/git/refs/heads/main -f sha=abc', main), /Direct writes to main/);
  deny(shell('gh api -X PUT repos/team/game/contents/README.md -f message=x -f content=eA==', main), /Direct writes to main/);
  permit(shell('gh api -X PUT repos/team/game/contents/README.md -f message=x -f content=eA== -f branch=opus/issue-1660', main));
  permit(shell('gh api -X GET repos/team/game/git/refs/heads/main', main));
  deny(shell('gh api -X POST repos/team/game/merges -f base=main -f head=opus/issue-1660', main), /review_verdict\.js/);
  deny(shell('gh api repos/team/game/merges -f base=main -f head=opus/issue-1660', main), /review_verdict\.js/);
  deny(shell('gh api -XPOST repos/team/game/merges --input payload.json', main), /review_verdict\.js/);
  deny(shell('gh api --raw-field base=main --method=POST "repos/{owner}/{repo}/merges?test=1" -f head=opus/issue-1660', main), /review_verdict\.js/);
  deny(shell('gh api -X POST repos/team/game/merges -f base=main -f head=opus/issue-1660', { env: cloudMergeEnv }), /review_verdict\.js/);
  for (const flag of ['-f', '-F', '--field', '--raw-field']) {
    permit(shell('gh api ' + flag + ' body="blocks /merges; /contents; /git/refs/heads/main" repos/team/game/issues/1/comments', main));
  }
  permit(shell('gh api repos/team/game/issues/1/comments --raw-field=body="see /merges"', main));
  permit(shell('gh api repos/team/game/contents/merges -F branch=opus/issue-1660 -f message="branch=main"', main));
  deny(shell('gh api repos/team/game/git/refs -f ref=refs/heads/main -f sha=abc', main), /Direct writes to main/);
  deny(shell('gh api -X PUT repos/team/game/pulls/1660/merge', main), /review_verdict\.js/);
  deny(shell('gh api repos/team/game/pulls/1660/merge -f merge_method=squash', main), /review_verdict\.js/);
  deny(shell('gh api -X PUT repos/team/game/pulls/$n/merge', main), /review_verdict\.js/);
  deny(shell('gh api -X PUT "repos/team/game/pulls/${pr}/merge"', main), /review_verdict\.js/);
  deny(shell('for n in 1660 1661; do gh api -X PUT repos/team/game/pulls/$n/merge; done', main), /review_verdict\.js/);
  permit(shell('gh api -X PUT repos/team/game/pulls/1660/merge', { env: cloudMergeEnv }));
  permit(shell('gh api -X GET repos/team/game/pulls/1660/merge', main));
  permit(shell('gh api -X GET repos/team/game/pulls/$n/merge', main));
  permit(shell('gh api repos/team/game/pulls/1660/merge', main));
  console.log('PASS main guard: force, delete, mirror, unverifiable and direct API writes to main blocked; branch writes allowed');

  git('switch', '-q', 'main');
  write(ruling, '| R1 | Updated ruling. |\n');
  write(latest, '- LATEST Updated note.\n');
  git('add', 'contrib');
  git('commit', '-m', 'Change only both Board logs');
  permit(shell('git push origin main', main));
  permit(shell('git push origin HEAD:refs/heads/main', main));
  deny(shell('git push', main), /explicit remote/);
  permit(shell('cd ' + work + ' && git push origin main 2>&1', main));
  const goodLogTip = git('rev-parse', 'HEAD');
  for (const [lint, file] of lintInputs) {
    write(file, 'planted lint error\n');
    git('add', file);
    git('commit', '-m', 'Plant a Board log lint error');
    const blocked = shell('git push origin main', main);
    deny(blocked, /FAIL: planted lint error/);
    assert.ok(blocked.stderr.includes(lint));
    write(file, 'unstaged fix\n');
    deny(shell('git push origin main', main), /no tracked changes/);
    git('reset', '-q', '--hard', goodLogTip);
  }
  write('contrib/opus/findings/R2.md', '| R2 | Uncommitted. |\n');
  deny(shell('git push origin main', main), /untracked Board log/);
  fs.unlinkSync(path.join(work, 'contrib/opus/findings/R2.md'));
  write('contrib/opus/FINDINGS.md', 'Do not commit a generated index.\n');
  git('add', 'contrib/opus/FINDINGS.md');
  git('commit', '-m', 'Try a shared Findings edit');
  deny(shell('git push origin main', main), /Each commit/);
  git('reset', '-q', '--hard', goodLogTip);
  write('README.md', 'planted outside change\n');
  git('add', 'README.md');
  git('commit', '-m', 'Plant a disallowed change');
  deny(shell('git push origin main', main), /Each commit/);
  deny(shell('git push', main), /explicit remote/);
  deny(shell('git status && git push origin main', main), /Bash call of its own/);
  deny(shell("git commit -qam 'x' && git push origin main 2>&1", main), /Bash call of its own/);
  deny(shell('git push origin main 2>&1', main), /Each commit/);
  deny(shell('git -C "' + work.split(path.sep).join('/') + '" push origin main', main), /Each commit/);
  git('revert', '--no-edit', 'HEAD');
  deny(shell('git push origin main', main), /Each commit/);
  const boardWorktree = path.join(temp, 'board-worktree');
  git('worktree', 'add', '-b', 'board-log-fixture', boardWorktree, 'origin/main');
  assert.ok(fs.statSync(path.join(boardWorktree, '.git')).isFile());
  permit(shell('git -C "' + boardWorktree + '" reset --hard HEAD'));
  deny(shell('git -C "' + work + '" reset --hard HEAD', { cwd: boardWorktree }), /reset --hard/);
  permit(shell('git reset --hard HEAD', { cwd: boardWorktree }));
  for (const file of [ruling, latest, loop]) {
    fs.appendFileSync(path.join(boardWorktree, file), 'Board worktree update\n');
    git('-C', boardWorktree, 'add', file);
    git('-C', boardWorktree, 'commit', '-m', 'Update ' + file);
    permit(shell('git push origin HEAD:refs/heads/main', { cwd: boardWorktree }));
    git('--git-dir', remote, 'fetch', boardWorktree, 'HEAD:refs/heads/main');
    assert.equal(git('-C', boardWorktree, 'rev-parse', 'HEAD'), git('--git-dir', remote, 'rev-parse', 'main'));
  }
  console.log('PASS Board log push: valid record tips allowed; broken, dirty or out-of-scope tips blocked');

  const dash = String.fromCharCode(0x2014);
  const warning = hook('PostToolUse', 'Edit', { new_string: 'one' + dash + 'two' });
  permit(warning);
  assert.match(JSON.parse(warning.stdout).hookSpecificOutput.additionalContext, /em dash/);
  const fixed = hook('PostToolUse', 'Edit', { old_string: 'one' + dash + 'two', new_string: 'one, two' });
  permit(fixed);
  assert.equal(fixed.stdout, '');
  console.log('PASS punctuation hook: flagged the planted em dash and cleared after replacement');

  git('reset', '-q', '--hard', 'origin/main');
  const installed = path.join(os.homedir(), 'Downloads', 'voidsworn_test', 'godot', 'Godot_v4.7.2-stable_win64_console.exe');
  const godot = mainEnv.GODOT_EXE || mainEnv.GODOT ||
    (process.platform === 'win32' && fs.existsSync(installed) ? installed : 'godot');
  const version = spawnSync(godot, ['--headless', '--version'], { encoding: 'utf8', timeout: 30000, windowsHide: true });
  if (version.error?.code === 'ENOENT' && godot === 'godot') {
    console.log('Godot not installed: real parse subprocess not exercised. Missing-engine behavior is tested below.');
  } else {
  assert.ifError(version.error);
  assert.equal(version.status, 0, version.stderr);
  const loaderPath = 'godot/tools/ci/load_all.gd';
  const loader = fs.readFileSync(path.join(work, loaderPath), 'utf8');
  const cache = path.join(work, 'godot/.godot/imported');
  const freshPass = (event, count) => {
    const result = hook(event);
    permit(result);
    const note = JSON.parse(result.stdout).systemMessage;
    assert.match(note, /fresh worktree without \.godot\/imported/);
    assert.ok(note.includes('parse-checked ' + count + ' changed .gd file(s)'));
    assert.match(note, /load_all\.gd runs once imported or in CI/);
  };
  write('godot/unrelated.gd', 'extends Node\nconst IMAGE = preload("res://unimported.png")\n');
  permit(hook('UserPromptSubmit'));
  assert.ok(!fs.existsSync(cache));
  write('godot/scene.tscn', '[gd_scene format=3]\n[node name="Test" type="Node"]\n');
  write('godot/project.godot', 'config_version=5\n; changed\n');
  freshPass('Stop', 0);
  write('godot/first.gd', 'extends Node\n');
  freshPass('SubagentStop', 1);
  write('godot/.godot/imported', 'not a directory\n');
  freshPass('Stop', 1);
  fs.unlinkSync(cache);
  fs.mkdirSync(cache, { recursive: true });
  write('godot/sub/second.gd', 'extends Node\nfunc unfinished(\n');
  deny(hook('Stop'), /res:\/\/sub\/second\.gd[\s\S]*Parse Error/);
  const retry = hook('Stop', undefined, undefined, { stop_hook_active: true });
  permit(retry);
  assert.match(JSON.parse(retry.stdout).systemMessage, /still fails after one retry/);
  write('godot/sub/second.gd', 'extends Node\n');
  freshPass('Stop', 2);
  fs.unlinkSync(path.join(work, 'godot/first.gd'));
  freshPass('Stop', 1);
  // Same changes, now imported: the full loader must see the unrelated missing preload.
  write('godot/.godot/imported/fixture', 'populated\n');
  deny(hook('Stop'), /load all: FAILED res:\/\/unrelated\.gd/);
  fs.unlinkSync(path.join(work, 'godot/unrelated.gd'));
  console.log('PASS fresh Godot hook: missing/empty cache, scene-only, unrelated preload, real syntax failure and retry');

  write(loaderPath, loader + '\n# Earlier edit\n');
  write('godot/probe.gd', 'extends Node\nfunc unfinished(\n');
  permit(hook('UserPromptSubmit'));
  write('README.md', 'docs only this turn\n');
  const clean = hook('Stop');
  permit(clean);
  assert.equal(clean.stdout, '');
  write(loaderPath, loader + '\n# Further edit\n');
  deny(hook('Stop'), /Godot parse check failed/);
  write(loaderPath, loader + '\n# Earlier edit\n');
  write('godot/probe.gd', 'extends Node\nfunc broken(\n');
  deny(hook('Stop'), /Godot parse check failed[\s\S]*(?:Parse Error|load all: FAILED)/);
  git('add', 'godot/probe.gd');
  git('commit', '-m', 'Commit the planted script while the turn is open');
  deny(hook('Stop'), /Godot parse check failed[\s\S]*(?:Parse Error|load all: FAILED)/);
  // The retry the hook caused, with the same failure: end the turn with a visible note instead of looping.
  const looped = hook('Stop', undefined, undefined, { stop_hook_active: true });
  permit(looped);
  assert.match(JSON.parse(looped.stdout).systemMessage, /still fails after one retry/);
  write('godot/probe.gd', 'extends Node\n');
  const fixedGodot = hook('Stop', undefined, undefined, { stop_hook_active: true });
  permit(fixedGodot);
  assert.match(fixedGodot.stdout, /Godot parse check passed/);
  console.log('PASS Godot hook: skipped a clean turn, blocked a real parse error, ended after one unchanged retry, passed the fix');
  }

  // Godot missing: never block, on the first stop or the retry; say it was skipped.
  write('godot/probe.gd', 'extends Node\nfunc broken(\n');
  const noGodotEnv = { ...mainEnv, GODOT_EXE: path.join(temp, 'no-such-godot') };
  for (const stop_hook_active of [false, true]) {
    const missing = hook('Stop', undefined, undefined, { env: noGodotEnv, stop_hook_active });
    permit(missing);
    assert.match(JSON.parse(missing.stdout).systemMessage, /Godot parse check skipped/);
  }
  // A folder with no git repo must not block a prompt or a stop either.
  const outside = { cwd: temp, env: { ...mainEnv, CLAUDE_PROJECT_DIR: temp } };
  permit(hook('UserPromptSubmit', undefined, undefined, outside));
  permit(hook('Stop', undefined, undefined, outside));
  console.log('PASS setup failures: missing Godot or no repo never blocks a prompt or a stop, so no turn can loop');
  console.log('PASS all Claude hook checks');
} finally {
  permit(hook('SessionEnd'));
  fs.rmSync(temp, { recursive: true, force: true });
}
