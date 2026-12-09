'use strict';
// One owner per recipe or job folder. The record follows the cmd that runs the
// stages, not the short-lived Node process that acquires or releases it.
const fs = require('fs');
const path = require('path');
const { processIdentities, validIdentity, matches, transaction } = require('./gpu_slots');

const hullId = /^[a-z0-9][a-z0-9_-]*$/i;
const clock = { now: () => performance.now(), sleep: ms => new Promise(resolve => setTimeout(resolve, ms)) };

function lockFile(folder, jobFolder = false) {
  const resolved = path.resolve(folder);
  if (jobFolder) return path.join(resolved, '.ship-job-lock.json');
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

async function identify(pid, jobFolder) {
  try { return await processIdentities([pid], []); }
  catch (e) {
    // A slow PowerShell startup is not evidence that a job died. Retry a timed-out job lookup once.
    if (!jobFolder || !e.killed) throw e;
    return processIdentities([pid], []);
  }
}

async function acquire(folder, pid, job, waitSeconds, report, jobFolder) {
  if (!job || !Number.isInteger(waitSeconds) || waitSeconds < 1 || waitSeconds > 3600) {
    throw new Error('set a job name and a recipe lock wait from 1 to 3600 seconds');
  }
  const file = lockFile(folder, jobFolder);
  const hull = path.basename(folder);
  const deadline = clock.now() + waitSeconds * 1000;
  const identifySelf = async () => {
    const owner = { ...(await identify(pid, jobFolder)).get(pid), job, since: new Date().toISOString() };
    if (!validIdentity(owner)) throw new Error('could not identify the ship job process');
    return owner;
  };
  let self = jobFolder ? null : await identifySelf();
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
    if (!owner || !matches(owner, await identify(owner.pid, jobFolder))) {
      self ??= await identifySelf();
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
    if (jobFolder) throw new Error(`${hull} is already running; held by ${describe(owner)}`);
    if (lastHolder?.pid !== owner.pid || lastHolder?.startTime !== owner.startTime || clock.now() - lastReport >= 60000) {
      report(`waiting for ${hull}; held by ${describe(owner)} (up to ${waitSeconds}s)`);
      lastReport = clock.now();
    }
    lastHolder = owner;
    await clock.sleep(Math.min(1000, Math.max(0, deadline - clock.now())));
  }
}

async function release(folder, pid, jobFolder) {
  const file = lockFile(folder, jobFolder);
  const identities = await identify(pid, jobFolder);
  await transaction(() => {
    const record = readRecord(file);
    if (record?.owner.pid === pid && matches(record.owner, identities)) writeRecord(file, null);
  });
}

if (require.main === module) {
  const { J, RECIPE, RES, SHIP, JOB_DIR, SHIP_LOCK_WAIT_SECONDS } = process.env;
  const action = process.argv[2];
  const jobFolder = action === 'acquire-job' || action === 'release-job';
  const report = line => {
    const message = (jobFolder ? 'Ship job folder lock: ' : 'Ship recipe lock: ') + line;
    console.log(message);
    if (!jobFolder) fs.appendFileSync(RES, message + '\r\n');
  };
  Promise.resolve().then(() => {
    if (jobFolder) {
      if (!J || !path.isAbsolute(J)) throw new Error('expected an absolute job folder');
      if (action === 'acquire-job') return acquire(J, process.ppid, JOB_DIR, 20, report, true);
      return release(J, process.ppid, true);
    }
    if (!hullId.test(SHIP || '')) throw new Error('invalid recipe hull id');
    if (action === 'acquire') {
      return acquire(RECIPE, process.ppid, JOB_DIR, Number(SHIP_LOCK_WAIT_SECONDS || 3600), report);
    }
    if (action === 'release') return release(RECIPE, process.ppid);
    throw new Error('expected acquire or release');
  }).catch(e => {
    report(e.message);
    process.exitCode = 1;
  });
}

module.exports = { hullId, liveOwner };
