'use strict';

const fs = require('node:fs');
const { execFileSync } = require('node:child_process');

const removalRaces = new Set(['EBUSY', 'ENOTEMPTY', 'EPERM']);
const sleeper = new Int32Array(new SharedArrayBuffer(4));

function removeTestDir(dir) {
  for (let retries = 0; ; retries++) {
    try {
      fs.rmSync(dir, { recursive: true, force: true });
      return;
    } catch (error) {
      if (retries === 15 || !removalRaces.has(error.code)) throw error;
      // Retry the whole tree. Node's inner rmdir retries do not re-read its children.
      Atomics.wait(sleeper, 0, 0, (retries + 1) * 100);
    }
  }
}

const killRace = error => error.code === 'ESRCH' || error.code === 'EPERM';
const defaultExitTimeoutMs = 5000;

function exitTimeout(label, pid, timeoutMs, killError) {
  const detail = killError ? ` after kill returned ${killError.code}` : '';
  return Object.assign(new Error(`${label} PID ${pid} did not exit within ${timeoutMs} ms${detail}`), { code: 'ETIMEDOUT' });
}

function killTestPid(pid, signal = 'SIGTERM', timeoutMs = defaultExitTimeoutMs) {
  try {
    return process.kill(pid, signal);
  } catch (error) {
    if (!killRace(error)) throw error;
    if (error.code === 'ESRCH') return false;
    const deadline = performance.now() + timeoutMs;
    for (;;) {
      const remaining = Math.ceil(deadline - performance.now());
      if (remaining <= 0) throw exitTimeout('test process', pid, timeoutMs, error);
      if (!probeTestPid(pid, remaining)) return false;
      Atomics.wait(sleeper, 0, 0, Math.min(50, remaining));
    }
  }
}

function testPidExists(pid) {
  return probeTestPid(pid, defaultExitTimeoutMs);
}

function probeTestPid(pid, timeoutMs) {
  try {
    process.kill(pid, 0);
    return true;
  } catch (error) {
    if (error.code === 'ESRCH') return false;
    if (error.code !== 'EPERM') throw error;
    if (process.platform !== 'win32') return true;
    // Windows can refuse the process handle during exit. Check the process list
    // instead of mistaking permission denied for proof that a live fixture died.
    const rows = execFileSync('tasklist.exe', ['/FI', 'PID eq ' + pid, '/FO', 'CSV', '/NH'], {
      encoding: 'utf8', windowsHide: true, timeout: timeoutMs,
    });
    return rows.split(/\r?\n/).some(row => row.match(/^"[^"]*","(\d+)"/)?.[1] === String(pid));
  }
}

function onTestChildError(child, report = error => { throw error; }) {
  child.on('error', error => {
    if (error.syscall !== 'kill' || !killRace(error)) report(error);
  });
}

function childHasExited(child) {
  return child.exitCode !== null || child.signalCode !== null;
}

async function killTestChild(child, signal = 'SIGTERM', { timeoutMs = defaultExitTimeoutMs, label = 'test child' } = {}) {
  if (childHasExited(child)) return false;
  if (!child.listenerCount('error')) onTestChildError(child);
  let sent = false, killError, timer, onExit, onError;
  try {
    await new Promise((resolve, reject) => {
      onExit = resolve;
      onError = error => {
        if (error.syscall === 'kill' && killRace(error)) killError = error;
        else reject(error);
      };
      child.once('exit', onExit);
      child.on('error', onError);
      try {
        sent = child.kill(signal);
      } catch (error) {
        if (!killRace(error) || (error.syscall && error.syscall !== 'kill')) throw error;
        killError = error;
      }
      // A kill result only describes the signal. Do not report success until the child exits.
      if (childHasExited(child)) resolve();
      else timer = setTimeout(() => reject(exitTimeout(label, child.pid, timeoutMs, killError)), timeoutMs);
    });
    return sent;
  } finally {
    clearTimeout(timer);
    child.off('exit', onExit);
    child.off('error', onError);
  }
}

module.exports = { removeTestDir, killTestPid, testPidExists, onTestChildError, killTestChild };
