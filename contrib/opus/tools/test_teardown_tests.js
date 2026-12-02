'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawn } = require('node:child_process');
const { EventEmitter, once } = require('node:events');
const { removeTestDir, killTestPid, testPidExists, onTestChildError, killTestChild } = require('./test_teardown');

const fault = (code, syscall) => Object.assign(new Error(syscall + ' ' + code), { code, syscall });

async function heldDirectory() {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'test-teardown-2609-'));
  const dir = path.join(root, 'held');
  const ready = path.join(root, 'ready');
  const release = path.join(root, 'release');
  const rm = fs.rmSync;
  let holder, closed, attempts = 0, released = false;
  try {
    fs.mkdirSync(dir);
    holder = spawn(process.execPath, ['-e', `
      const fs = require('node:fs');
      const timer = setInterval(() => {
        if (fs.existsSync(process.argv[2])) clearInterval(timer);
      }, 20);
      fs.writeFileSync(process.argv[1], '');
      setTimeout(() => process.exit(1), 30000).unref();
    `, ready, release], { cwd: dir, stdio: 'ignore', windowsHide: true });
    closed = once(holder, 'close');
    const deadline = Date.now() + 10000;
    while (!fs.existsSync(ready) && Date.now() < deadline) {
      await new Promise(resolve => setTimeout(resolve, 20));
    }
    assert(fs.existsSync(ready), 'the child must hold the folder before removal');

    // Windows refuses to remove a child's working directory. Also inject all
    // three codes while the child holds it so the same cases run on other hosts.
    const nativeBlocked = process.platform === 'win32' ? 1 : 0;
    const codes = ['EBUSY', 'ENOTEMPTY', 'EPERM'];
    fs.rmSync = (file, options) => {
      assert.equal(file, dir);
      const attempt = attempts++;
      if (attempt < nativeBlocked) return rm(file, options);
      const code = codes[attempt - nativeBlocked];
      if (code) {
        assert(fs.existsSync(file));
        throw fault(code, 'rmdir');
      }
      if (!released) {
        fs.writeFileSync(release, '');
        released = true;
      }
      return rm(file, options);
    };
    removeTestDir(dir);
    assert(attempts >= nativeBlocked + codes.length + 1);
    assert(!fs.existsSync(dir));
    fs.rmSync = () => { throw fault('EACCES', 'rmdir'); };
    assert.throws(() => removeTestDir(dir), { code: 'EACCES' });
    assert.deepEqual(await closed, [0, null]);
    return holder;
  } finally {
    fs.rmSync = rm;
    try {
      if (closed) {
        if (!released) fs.writeFileSync(release, '');
        await closed;
      }
    } finally {
      removeTestDir(root);
    }
  }
}

async function exitedChild(child) {
  assert.equal(testPidExists(child.pid), false);
  child.kill = () => assert.fail('attempted to signal a child known to have exited');
  assert.equal(await killTestChild(child), false);

  const kill = process.kill;
  try {
    for (const code of ['ESRCH', 'EPERM']) {
      process.kill = (pid, signal) => {
        if (signal === 0) return kill(pid, signal);
        throw fault(code, 'kill');
      };
      assert.equal(killTestPid(child.pid), false);
    }
    if (process.platform === 'win32') {
      process.kill = () => { throw fault('EPERM', 'kill'); };
      assert.equal(testPidExists(child.pid), false, 'EPERM still checks that the PID is gone');
      assert.equal(testPidExists(process.pid), true, 'EPERM must not mark a live PID gone');
    }
    process.kill = () => { throw fault('EINVAL', 'kill'); };
    assert.throws(() => killTestPid(child.pid), { code: 'EINVAL' });
  } finally {
    process.kill = kill;
  }
}

async function lateKillError() {
  for (const code of ['ESRCH', 'EPERM']) {
    // Node has not reported the exit yet. A kill error can also arrive after it does.
    const child = Object.assign(new EventEmitter(), { exitCode: null, signalCode: null });
    child.kill = () => {
      setImmediate(() => {
        child.exitCode = 0;
        child.emit('exit', 0, null);
      });
      if (code === 'ESRCH') throw fault(code, 'kill');
      setImmediate(() => child.emit('error', fault(code, 'kill')));
      return false;
    };
    assert.equal(await killTestChild(child), false);
    assert.equal(child.exitCode, 0, 'teardown waits for the exit event');
    await new Promise(resolve => setImmediate(resolve));
    assert.throws(() => child.emit('error', fault('EPERM', 'spawn')), { code: 'EPERM', syscall: 'spawn' });
  }

  const watched = new EventEmitter();
  const errors = [];
  onTestChildError(watched, error => errors.push(error));
  watched.emit('error', fault('ESRCH', 'kill'));
  watched.emit('error', fault('EINVAL', 'kill'));
  assert.deepEqual(errors.map(error => error.code), ['EINVAL']);
}

async function deniedLiveChild() {
  const child = spawn(process.execPath, ['-e', `
    process.once('message', () => process.exit(0));
    setTimeout(() => process.exit(1), 15000);
    process.send('ready');
  `], { stdio: ['ignore', 'ignore', 'ignore', 'ipc'], windowsHide: true });
  const closed = new Promise(resolve => child.once('close', (...status) => resolve(status)));
  try {
    const [ready] = await once(child, 'message');
    assert.equal(ready, 'ready');
    const denied = { code: 'ETIMEDOUT', message: new RegExp(`PID ${child.pid} did not exit within 200 ms.*EPERM`) };
    for (const emitted of [false, true]) {
      child.kill = () => {
        if (!emitted) throw fault('EPERM', 'kill');
        setImmediate(() => child.emit('error', fault('EPERM', 'kill')));
        return false;
      };
      await assert.rejects(async () => killTestChild(child, 'SIGTERM', { timeoutMs: 200 }), denied);
      assert.equal(testPidExists(child.pid), true, 'the denied kill did not stop the child');
    }

    const kill = process.kill;
    try {
      process.kill = (pid, signal) => {
        if (pid === child.pid && signal !== 0) throw fault('EPERM', 'kill');
        return kill(pid, signal);
      };
      assert.throws(() => killTestPid(child.pid, 'SIGTERM', 200), denied);
    } finally {
      process.kill = kill;
    }
  } finally {
    if (child.connected) child.send('stop');
    assert.deepEqual(await closed, [0, null]);
  }
}

(async () => {
  await exitedChild(await heldDirectory());
  await deniedLiveChild();
  await lateKillError();
  console.log('PASS teardown retries held folders, tolerates late kill errors and fails on a denied kill with a live child');
})().catch(error => { console.error(error); process.exitCode = 1; });
