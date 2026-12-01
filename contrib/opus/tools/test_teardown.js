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

function killTestPid(pid, signal = 'SIGTERM') {
  try {
    return process.kill(pid, signal);
  } catch (error) {
    if (!killRace(error)) throw error;
    return false;
  }
}

function testPidExists(pid) {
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
      encoding: 'utf8', windowsHide: true, timeout: 5000,
    });
    return rows.split(/\r?\n/).some(row => row.match(/^"[^"]*","(\d+)"/)?.[1] === String(pid));
  }
}

function onTestChildError(child, report = error => { throw error; }) {
  child.on('error', error => {
    if (error.syscall !== 'kill' || !killRace(error)) report(error);
  });
}

function killTestChild(child, signal = 'SIGTERM') {
  if (child.exitCode !== null || child.signalCode !== null) return false;
  if (!child.listenerCount('error')) onTestChildError(child);
  try {
    return child.kill(signal);
  } catch (error) {
    if (!killRace(error) || (error.syscall && error.syscall !== 'kill')) throw error;
    return false;
  }
}

module.exports = { removeTestDir, killTestPid, testPidExists, onTestChildError, killTestChild };
