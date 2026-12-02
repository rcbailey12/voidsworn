'use strict';
// The copied batch files use this client. The parent balances calls over warm
// Windows PowerShell processes, each handling one request at a time.
const fs = require('fs');
const net = require('net');
const path = require('path');
const readline = require('readline');
const { randomUUID } = require('crypto');
const { spawn } = require('child_process');

function request(options, env, cwd) {
  return { ...options, env, cwd };
}

if (require.main === module) {
  const [flag, target, ...args] = process.argv.slice(2);
  const invocation = flag === '-File' ? { file: target, args } : { command: target, args };
  const socket = net.createConnection(process.env.RUNNER_FIXTURE_PIPE);
  let output = '';
  socket.setEncoding('utf8');
  socket.on('connect', () => socket.write(JSON.stringify(request(invocation, process.env, process.cwd())) + '\n'));
  socket.on('data', chunk => output += chunk);
  socket.on('end', () => {
    try {
      const { code, stdout, stderr, error } = JSON.parse(output);
      if (error) throw new Error(error);
      for (const line of stdout) console.log(line);
      for (const line of stderr) console.error(line);
      process.exitCode = code;
    } catch (e) {
      console.error('Runner fixture shell: ' + e.message);
      process.exitCode = 125;
    }
  });
}

module.exports = async function startShell(root, size, scriptDirs, stepTimeoutMs = 180000) {
  const pipe = '\\\\.\\pipe\\voidsworn-runner-selftest-' + randomUUID();
  const replyDir = path.join(root, 'shell-replies');
  fs.mkdirSync(replyDir, { recursive: true });
  const allowedFiles = new Set(scriptDirs.flatMap(dir => ['runner_common.ps1', 'codex_issue.ps1', 'work_issue.ps1', 'review_evidence.ps1']
    .map(name => path.join(dir, name).toLowerCase())));
  const allowedCommands = new Set(["(Get-Date).ToString('s')", 'Get-Date -Format yyyyMMdd_HHmmss']);
  const queue = [];
  const nestedQueue = [];
  const hosts = [];
  const clients = new Set();
  const maxHosts = size * 2;
  let seq = 0;
  let stopped = false;
  let fault;

  function killTree(child) {
    if (!child || child.exitCode !== null || child.signalCode !== null) return;
    if (process.platform === 'win32' && child.pid) {
      const killer = spawn('taskkill', ['/PID', String(child.pid), '/T', '/F'], { windowsHide: true, stdio: 'ignore' });
      killer.on('error', () => { try { child.kill(); } catch { } });
    } else {
      try { child.kill(); } catch { }
    }
  }

  function spawnHost() {
    const child = spawn('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(__dirname, 'runner_selftest_shell.ps1')], {
      cwd: root, windowsHide: true
    });
    const host = { child };
    let errors = '';
    const closed = new Promise(resolve => child.once('close', resolve));
    host.closed = closed;
    host.fail = error => {
      if (!stopped) fault ??= error;
      host.dead = true;
      clearTimeout(host.timer);
      if (host.pending) {
        try { fs.rmSync(host.pending.replyFile, { force: true }); } catch { }
        host.pending.reject(error);
      }
      host.pending = null;
      if (hosts.every(h => h.dead)) {
        for (const item of [...nestedQueue.splice(0), ...queue.splice(0)]) item.reject(error);
      } else drain();
    };
    hosts.push(host);
    child.stderr.setEncoding('utf8');
    child.stderr.on('data', chunk => errors += chunk);
    child.on('error', host.fail);
    child.stdin.on('error', host.fail);
    child.once('close', code => host.fail(new Error('PowerShell fixture host exited (' + code + '): ' + errors)));
    readline.createInterface({ input: child.stdout }).on('line', line => {
      if (!host.pending) return;
      const expected = 'RUNNER_FIXTURE_DONE ' + host.pending.id;
      if (line.trim() !== expected) return;
      const { resolve, replyFile } = host.pending;
      try {
        const raw = fs.readFileSync(replyFile, 'utf8');
        try { fs.unlinkSync(replyFile); } catch { }
        const result = JSON.parse(raw);
        if (!Number.isInteger(result.code)) throw new Error('Missing PowerShell exit code');
        clearTimeout(host.timer);
        host.pending = null;
        resolve(result);
        drain();
      } catch (e) {
        host.fail(new Error('Invalid PowerShell fixture reply: ' + e.message + '\n' + line));
        killTree(child);
      }
    });
    return host;
  }

  function drain() {
    // Issue 2657: nested calls (depth > 0, e.g. agent-run -> openai-agent) take priority and can
    // grow an overflow warm host up to maxHosts so re-entrant runner phases can never deadlock the pool.
    for (const host of hosts) {
      if (stopped || (!nestedQueue.length && !queue.length)) break;
      if (host.pending || host.dead) continue;
      const item = nestedQueue.length ? nestedQueue.shift() : queue.shift();
      host.pending = item;
      host.timer = setTimeout(() => {
        host.fail(new Error('PowerShell fixture step timed out: ' + item.input));
        killTree(host.child);
      }, stepTimeoutMs);
      host.child.stdin.write(item.payload + '\n');
    }
    while (!stopped && nestedQueue.length && hosts.filter(h => !h.dead).length < maxHosts) {
      const host = spawnHost();
      const item = nestedQueue.shift();
      host.pending = item;
      host.timer = setTimeout(() => {
        host.fail(new Error('PowerShell fixture step timed out: ' + item.input));
        killTree(host.child);
      }, stepTimeoutMs);
      host.child.stdin.write(item.payload + '\n');
    }
  }

  // Keep the original launcher paths in child environments so the real helpers
  // still launch their own subprocesses, including the preflight kill test.
  for (let i = 0; i < size; i++) spawnHost();

  function invoke(input) {
    return new Promise((resolve, reject) => {
      if (stopped || hosts.every(h => h.dead)) return reject(new Error('No PowerShell fixture hosts are available'));
      const id = String(++seq);
      const replyFile = path.join(replyDir, 'reply-' + id + '.json');
      const depth = Number(input.env?.RUNNER_FIXTURE_SHELL_DEPTH || 0) || 0;
      const item = {
        id,
        replyFile,
        input: input.file ? path.basename(input.file) + ':' + input.args[0] : '-Command',
        payload: JSON.stringify({ ...input, id, replyFile }),
        resolve,
        reject
      };
      if (depth > 0) nestedQueue.push(item);
      else queue.push(item);
      drain();
    });
  }

  const server = net.createServer(socket => {
    clients.add(socket);
    socket.on('close', () => clients.delete(socket));
    socket.on('error', () => socket.destroy());
    const input = readline.createInterface({ input: socket });
    input.once('line', async raw => {
      input.close();
      try {
        const call = JSON.parse(raw);
        if (call.file ? !allowedFiles.has(call.file.toLowerCase()) : !allowedCommands.has(call.command)) {
          throw new Error('Unexpected PowerShell fixture command');
        }
        socket.end(JSON.stringify(await invoke(call)));
      }
      catch (e) {
        fault ??= e;
        socket.end(JSON.stringify({ error: e.message }));
      }
    });
  });
  await new Promise((resolve, reject) => {
    server.once('error', reject);
    server.listen(pipe, resolve);
  });
  return {
    env: { RUNNER_FIXTURE_PIPE: pipe, RUNNER_FIXTURE_PS: __filename },
    assertHealthy() { if (fault) throw fault; },
    async run(file, args, env, cwd) {
      const result = await invoke(request({ file, args }, { ...process.env, ...env }, cwd));
      return { code: result.code, text: [...result.stdout, ...result.stderr].join('\n') };
    },
    async close() {
      stopped = true;
      for (const socket of clients) socket.destroy();
      for (const host of hosts) {
        clearTimeout(host.timer);
        if (host.pending) killTree(host.child);
        else try { host.child.stdin.end(); } catch { }
      }
      await Promise.all([new Promise(resolve => server.close(resolve)), ...hosts.map(h => h.closed)]);
    }
  };
};
