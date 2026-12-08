'use strict';
// One owner per recipe folder. The record follows the cmd that runs the stages,
// not the short-lived Node process that acquires or releases it.
const fs = require('fs');
const path = require('path');
const { processIdentities, validIdentity, matches, transaction } = require('./gpu_slots');

const hullId = /^[a-z0-9][a-z0-9_-]*$/i;
const clock = { now: () => performance.now(), sleep: ms => new Promise(resolve => setTimeout(resolve, ms)) };

function lockFile(folder) {
  const resolved = path.resolve(folder);
  const hull = path.basename(resolved);
  if (!hullId.test(hull)) throw new Error('invalid recipe hull id');
  return path.join(path.dirname(resolved), '.ship-job-locks', hull.toLowerCase() + '.json');
}

function readRecord(file) {
  let raw;
  try { raw = fs.readFileSync(file, 'utf8'); }
  catch (e) { if (e.code === 'ENOENT') return null; throw e; }
  if (!raw) return null;
  const owner = JSON.parse(raw);
  if (!validIdentity(owner) || typeof owner.job !== 'string' || !owner.job || typeof owner.since !== 'string' || !owner.since) {
    throw new Error('invalid recipe lock record: ' + file);
  }
  return { raw, owner };
}

function writeRecord(file, owner) {
  // Only under transaction(). A crash during the write leaves the old record intact.
  const next = file + '.next';
  fs.writeFileSync(next, owner ? JSON.stringify(owner) + '\n' : '');
  fs.renameSync(next, file);
}

async function liveOwner(folder) {
  const record = readRecord(lockFile(folder));
  if (!record) return null;
  return matches(record.owner, await processIdentities([record.owner.pid], [])) ? record.owner : null;
}

const describe = owner => `${owner.job} (PID ${owner.pid}, started ${owner.since})`;

async function acquire(folder, pid, job, waitSeconds, report) {
  if (!job || !Number.isInteger(waitSeconds) || waitSeconds < 1 || waitSeconds > 3600) {
    throw new Error('set a job name and a recipe lock wait from 1 to 3600 seconds');
  }
  const file = lockFile(folder);
  const hull = path.basename(folder);
  const deadline = clock.now() + waitSeconds * 1000;
  const self = { ...(await processIdentities([pid], [])).get(pid), job, since: new Date().toISOString() };
  if (!validIdentity(self)) throw new Error('could not identify the ship job process');
  fs.mkdirSync(path.dirname(file), { recursive: true });
  let lastReport = -Infinity;
  let lastHolder;
  const check = () => {
    if (clock.now() >= deadline) throw new Error(`wait timed out after ${waitSeconds}s for ${hull}` +
      (lastHolder ? `; held by ${describe(lastHolder)}` : ''));
  };
  for (;;) {
    check();
    const before = readRecord(file);
    const owner = before?.owner;
    if (!owner || !matches(owner, await processIdentities([owner.pid], []))) {
      // The liveness lookup can be slow. Do it outside the short GPU transaction,
      // then check that nobody has changed the record before replacing it.
      const acquired = await transaction(() => {
        if (readRecord(file)?.raw !== before?.raw) return false;
        writeRecord(file, self);
        return true;
      }, check, deadline);
      if (!acquired) continue;
      if (owner) report(`reclaimed ${hull} lock from dead holder ${describe(owner)}`);
      report(`acquired ${hull} lock for ${describe(self)}`);
      return;
    }
    if (lastHolder?.pid !== owner.pid || lastHolder?.startTime !== owner.startTime || clock.now() - lastReport >= 60000) {
      report(`waiting for ${hull}; held by ${describe(owner)} (up to ${waitSeconds}s)`);
      lastReport = clock.now();
    }
    lastHolder = owner;
    await clock.sleep(Math.min(1000, Math.max(0, deadline - clock.now())));
  }
}

async function release(folder, pid) {
  const file = lockFile(folder);
  const identities = await processIdentities([pid], []);
  await transaction(() => {
    const record = readRecord(file);
    if (record?.owner.pid === pid && matches(record.owner, identities)) writeRecord(file, null);
  });
}

if (require.main === module) {
  const { RECIPE, RES, SHIP, JOB_DIR, SHIP_LOCK_WAIT_SECONDS } = process.env;
  const report = line => {
    const message = 'Ship recipe lock: ' + line;
    console.log(message);
    fs.appendFileSync(RES, message + '\r\n');
  };
  Promise.resolve().then(() => {
    if (!hullId.test(SHIP || '')) throw new Error('invalid recipe hull id');
    if (process.argv[2] === 'acquire') {
      return acquire(RECIPE, process.ppid, JOB_DIR, Number(SHIP_LOCK_WAIT_SECONDS || 3600), report);
    }
    if (process.argv[2] === 'release') return release(RECIPE, process.ppid);
    throw new Error('expected acquire or release');
  }).catch(e => {
    report(e.message);
    process.exitCode = 1;
  });
}

module.exports = { hullId, liveOwner };
