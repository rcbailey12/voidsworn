'use strict';
// The root watcher owns the queue lock. The scanner tries batches oldest first.
const fs = require('fs');
const os = require('os');
const path = require('path');
const { execFile, spawn } = require('child_process');
const { createHash, randomUUID } = require('crypto');
const { once } = require('events');
const { promisify } = require('util');
const { appendAdmission, admissionLogBytes, Slots, needsFor, transaction, validPid, recordPeakHistory, checkStagedRamAsk, MIN_PEAK_SAMPLES,
  timingClaimPresent, setupPlan, reserveSetupDisk, releaseSetupDisk, diskEvidence, batStem, measuredRamAsk } = require('./gpu_slots');
const warmSlots = [...require('./facts.json').gpu.warmSlots, 'slot_cpu'];
const exec = promisify(execFile);
const batchName = /^[a-z0-9_-][a-z0-9_ .-]*\.bat$/i;
const MiB = 2 ** 20;
const DEFAULT_SAMPLE_INTERVAL_MS = 10000;
const RESERVED_JOB_DIRS = new Set(['queue', 'queue_b', 'build', 'slots', 'tools_live']);
const PS_TREE_QUERY = [
  "$ErrorActionPreference = 'Stop'",
  "[Console]::OutputEncoding = [Text.Encoding]::UTF8",
  "Get-CimInstance Win32_Process -Property ProcessId,ParentProcessId,WorkingSetSize,PrivatePageCount,CreationDate | ForEach-Object {",
  "  $c = if ($_.CreationDate) { $_.CreationDate.ToFileTimeUtc() } else { 0 }",
  "  $ws = if ($null -ne $_.WorkingSetSize) { $_.WorkingSetSize } else { 0 }",
  "  $pv = if ($null -ne $_.PrivatePageCount) { $_.PrivatePageCount } else { 0 }",
  '  "$($_.ProcessId)|$($_.ParentProcessId)|$ws|$pv|$c"',
  "}"
].join('; ');

const PS_SAMPLER_SCRIPT = [
  "$ErrorActionPreference = 'Stop'",
  "$utf8 = New-Object System.Text.UTF8Encoding($false)",
  "[Console]::InputEncoding = $utf8",
  "[Console]::OutputEncoding = $utf8",
  "$seenByJob = @{}",
  "while ($null -ne ($line = [Console]::In.ReadLine())) {",
  "  $cmd = $line.Trim()",
  "  if ($cmd -eq '') { continue }",
  "  if ($cmd -eq 'QUIT') { break }",
  "  $tick = 0",
  "  try {",
  "    $req = $cmd | ConvertFrom-Json",
  "    $tick = $req.tick",
  "    $jobs = @($req.jobs)",
  "    $activeIds = @{}",
  "    foreach ($j in $jobs) {",
  "      if ($null -ne $j -and $null -ne $j.id) { $activeIds[[string]$j.id] = $true }",
  "    }",
  "    foreach ($oldId in @($seenByJob.Keys)) {",
  "      if (-not $activeIds.ContainsKey($oldId)) { $seenByJob.Remove($oldId) }",
  "    }",
  "    $procs = @(Get-CimInstance Win32_Process -Property ProcessId,ParentProcessId,WorkingSetSize,PrivatePageCount,CreationDate)",
  "    $byPid = @{}",
  "    $children = @{}",
  "    foreach ($p in $procs) {",
  "      $procId = [int64]$p.ProcessId",
  "      $ppid = [int64]$p.ParentProcessId",
  "      $ws = if ($null -ne $p.WorkingSetSize) { [int64]$p.WorkingSetSize } else { [int64]0 }",
  "      $pv = if ($null -ne $p.PrivatePageCount) { [int64]$p.PrivatePageCount } else { [int64]0 }",
  "      $cr = if ($p.CreationDate) { [int64]$p.CreationDate.ToFileTimeUtc() } else { [int64]0 }",
  "      $row = @{ pid = $procId; ppid = $ppid; ws = $ws; pv = $pv; cr = $cr }",
  "      $byPid[$procId] = $row",
  "      if (-not $children.ContainsKey($ppid)) {",
  "        $children[$ppid] = New-Object System.Collections.Generic.List[object]",
  "      }",
  "      $children[$ppid].Add($row)",
  "    }",
  "    $roots = @{}",
  "    foreach ($j in $jobs) {",
  "      if ($null -eq $j -or $null -eq $j.id) { continue }",
  "      $id = [string]$j.id",
  "      $rootPid = [int64]$j.pid",
  "      if ($rootPid -le 0) { continue }",
  "      if (-not $seenByJob.ContainsKey($id)) { $seenByJob[$id] = @{} }",
  "      $seen = $seenByJob[$id]",
  "      $visited = @{}",
  "      $q = New-Object System.Collections.Generic.List[object]",
  "      $root = $byPid[$rootPid]",
  "      if ($null -ne $root) {",
  "        $hasPrior = $seen.ContainsKey($rootPid)",
  "        $priorCr = if ($hasPrior) { [int64]$seen[$rootPid] } else { [int64]0 }",
  "        if ((-not $hasPrior) -or $priorCr -eq 0 -or $root.cr -eq 0 -or $root.cr -eq $priorCr) {",
  "          $visited[$rootPid] = $true",
  "          $seen[$rootPid] = $root.cr",
  "          $q.Add($root)",
  "        }",
  "      }",
  "      foreach ($ancPid in @($seen.Keys)) {",
  "        $ancCr = [int64]$seen[$ancPid]",
  "        $liveAnc = $byPid[$ancPid]",
  "        if ($null -ne $liveAnc) {",
  "          if ($ancCr -eq 0 -or $liveAnc.cr -eq 0 -or $liveAnc.cr -eq $ancCr) {",
  "            if (-not $visited.ContainsKey($ancPid)) {",
  "              $visited[$ancPid] = $true",
  "              $seen[$ancPid] = $liveAnc.cr",
  "              $q.Add($liveAnc)",
  "            }",
  "          } elseif ($ancCr -gt 0 -and $children.ContainsKey($ancPid)) {",
  "            foreach ($kid in $children[$ancPid]) {",
  "              if ($kid.pid -ne 0 -and (-not $visited.ContainsKey($kid.pid)) -and $kid.cr -ge $ancCr -and $kid.cr -lt $liveAnc.cr) {",
  "                $visited[$kid.pid] = $true",
  "                $seen[$kid.pid] = $kid.cr",
  "                $q.Add($kid)",
  "              }",
  "            }",
  "          }",
  "        } elseif ($ancCr -gt 0 -and $children.ContainsKey($ancPid)) {",
  "          foreach ($kid in $children[$ancPid]) {",
  "            if ($kid.pid -ne 0 -and (-not $visited.ContainsKey($kid.pid)) -and $kid.cr -ge $ancCr) {",
  "              $visited[$kid.pid] = $true",
  "              $seen[$kid.pid] = $kid.cr",
  "              $q.Add($kid)",
  "            }",
  "          }",
  "        }",
  "      }",
  "      for ($i = 0; $i -lt $q.Count; $i++) {",
  "        $parent = $q[$i]",
  "        if (-not $children.ContainsKey($parent.pid)) { continue }",
  "        foreach ($kid in $children[$parent.pid]) {",
  "          if ($kid.pid -eq 0 -or $visited.ContainsKey($kid.pid)) { continue }",
  "          if ($parent.cr -gt 0 -and $kid.cr -gt 0 -and $kid.cr -lt $parent.cr) { continue }",
  "          $visited[$kid.pid] = $true",
  "          $seen[$kid.pid] = $kid.cr",
  "          $q.Add($kid)",
  "        }",
  "      }",
  "      if ($visited.Count -gt 0) {",
  "        [int64]$wsSum = 0",
  "        [int64]$pvSum = 0",
  "        foreach ($vpid in $visited.Keys) {",
  "          $r = $byPid[$vpid]",
  "          if ($null -ne $r) {",
  "            $wsSum += $r.ws",
  "            $pvSum += $r.pv",
  "          }",
  "        }",
  "        $roots[$id] = @{ pid = $rootPid; wsBytes = $wsSum; privateBytes = $pvSum; procs = $visited.Count }",
  "      }",
  "    }",
  "    $out = @{ tick = $tick; roots = $roots } | ConvertTo-Json -Compress -Depth 5",
  "    [Console]::Out.WriteLine($out)",
  "    [Console]::Out.Flush()",
  "  } catch {",
  "    $errOut = @{ tick = $tick; error = [string]$_.Exception.Message; roots = @{} } | ConvertTo-Json -Compress -Depth 3",
  "    [Console]::Out.WriteLine($errOut)",
  "    [Console]::Out.Flush()",
  "  }",
  "}"
].join('\n');
const PS_SAMPLER_ENCODED = Buffer.from(PS_SAMPLER_SCRIPT, 'utf16le').toString('base64');

function bytesToMb(bytes) {
  return Number.isFinite(bytes) && bytes > 0 ? Math.round(bytes / MiB * 10) / 10 : 0;
}

function parseProcessTable(text) {
  const rows = [];
  for (const rawLine of String(text || '').split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line) continue;
    const m = /^(\d+)\|(\d+)\|(\d+)\|(\d+)(?:\|(\d+))?$/.exec(line);
    if (!m) continue;
    const pid = Number(m[1]), ppid = Number(m[2]), wsBytes = Number(m[3]), privateBytes = Number(m[4]);
    if (!Number.isSafeInteger(pid) || !Number.isSafeInteger(ppid) ||
        !Number.isSafeInteger(wsBytes) || !Number.isSafeInteger(privateBytes)) continue;
    rows.push({ pid, ppid, wsBytes, privateBytes, created: m[5] ? BigInt(m[5]) : 0n });
  }
  return rows;
}

function measureProcessTree(rows, rootPid, seen = new Map()) {
  if (!validPid(rootPid) || !Array.isArray(rows) || !rows.length) return null;
  const byPid = new Map();
  const children = new Map();
  for (const row of rows) {
    byPid.set(row.pid, row);
    let list = children.get(row.ppid);
    if (!list) { list = []; children.set(row.ppid, list); }
    list.push(row);
  }
  const visited = new Set();
  const queue = [];
  const enqueue = row => {
    if (!row || visited.has(row.pid)) return;
    visited.add(row.pid);
    seen.set(row.pid, row.created);
    queue.push(row);
  };
  const root = byPid.get(rootPid);
  if (root) {
    const priorRootCreated = seen.get(rootPid);
    if (priorRootCreated === undefined || priorRootCreated === 0n || root.created === 0n || root.created === priorRootCreated) {
      enqueue(root);
    }
  }
  for (const [ancPid, ancCreated] of [...seen.entries()]) {
    const liveAnc = byPid.get(ancPid);
    if (liveAnc) {
      if (ancCreated === 0n || liveAnc.created === 0n || liveAnc.created === ancCreated) {
        enqueue(liveAnc);
      } else if (ancCreated > 0n) {
        for (const kid of children.get(ancPid) || []) {
          if (kid.pid !== 0 && kid.created >= ancCreated && kid.created < liveAnc.created) enqueue(kid);
        }
      }
    } else if (ancCreated > 0n) {
      for (const kid of children.get(ancPid) || []) {
        if (kid.pid !== 0 && kid.created >= ancCreated) enqueue(kid);
      }
    }
  }
  for (let i = 0; i < queue.length; i++) {
    const parent = queue[i];
    for (const kid of children.get(parent.pid) || []) {
      if (kid.pid === 0 || visited.has(kid.pid)) continue;
      if (parent.created > 0n && kid.created > 0n && kid.created < parent.created) continue;
      enqueue(kid);
    }
  }
  if (!visited.size) return null;
  let wsBytes = 0, privateBytes = 0;
  for (const pid of visited) {
    const row = byPid.get(pid);
    if (!row) continue;
    wsBytes += row.wsBytes;
    privateBytes += row.privateBytes;
  }
  return { wsBytes, privateBytes, wsMb: bytesToMb(wsBytes), privateMb: bytesToMb(privateBytes), procs: visited.size };
}

async function sampleProcessTree(rootPid, seen = new Map()) {
  if (process.platform !== 'win32' || !validPid(rootPid)) return null;
  const { stdout, stderr } = await exec('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', PS_TREE_QUERY],
    { encoding: 'utf8', windowsHide: true, timeout: 4000, maxBuffer: 2 * 1024 * 1024 });
  if (stderr && stderr.trim()) return null;
  return measureProcessTree(parseProcessTable(stdout), rootPid, seen);
}

function sampleIntervalFor(override) {
  const raw = override !== undefined ? override : process.env.PC_GPU_RAM_SAMPLE_MS;
  if (raw === undefined || raw === '') return DEFAULT_SAMPLE_INTERVAL_MS;
  const n = Number(raw);
  return Number.isFinite(n) && n >= 50 ? Math.floor(n) : DEFAULT_SAMPLE_INTERVAL_MS;
}

function minSamplesFor(override) {
  if (override === undefined) return MIN_PEAK_SAMPLES;
  const n = Number(override);
  return Number.isSafeInteger(n) && n >= 1 ? n : MIN_PEAK_SAMPLES;
}

function notMeasuredPeak(reason, samples = 0, { peakWsBytes = 0, peakPrivateBytes = 0, maxProcs = 0, skipped = 0 } = {}) {
  return {
    measured: false,
    notMeasuredReason: reason,
    samples,
    skipped,
    peakWsBytes,
    peakPrivateBytes,
    peakWsMb: bytesToMb(peakWsBytes),
    peakPrivateMb: bytesToMb(peakPrivateBytes),
    maxProcs
  };
}

// skipped counts ticks left out because a timing claim was present (issue 3471 run 3). They are never samples.
function finalizePeakSample({ samples, peakWsBytes, peakPrivateBytes, maxProcs, skipped = 0 }, minSamples = MIN_PEAK_SAMPLES) {
  const required = minSamplesFor(minSamples);
  if (samples < required) {
    const reason = skipped > 0 ? `too few samples (${skipped} ticks skipped for a timing claim)` : 'too few samples';
    return notMeasuredPeak(reason, samples, { peakWsBytes, peakPrivateBytes, maxProcs, skipped });
  }
  return {
    measured: true,
    notMeasuredReason: '',
    samples,
    skipped,
    peakWsBytes,
    peakPrivateBytes,
    peakWsMb: bytesToMb(peakWsBytes),
    peakPrivateMb: bytesToMb(peakPrivateBytes),
    maxProcs
  };
}

// A queue bat in running/ marked solo, PC_GPU_TIMING or PC_GPU_TIMING_AFTER: the same entries soloQueueBusy reads.
function runningTimingBat(root) {
  const running = path.join(root, 'queue', 'running');
  let entries;
  try { entries = fs.readdirSync(running, { withFileTypes: true }); }
  catch (e) { if (e.code === 'ENOENT') return ''; throw e; }
  for (const entry of entries) {
    if (!entry.isFile() || !/\.bat$/i.test(entry.name)) continue;
    let source;
    try { source = fs.readFileSync(path.join(running, entry.name), 'utf8'); }
    catch (e) { if (e.code === 'ENOENT') continue; throw e; }
    let spec;
    try { spec = queueSpec(source, entry.name); } catch { continue; } // A malformed mark never reaches running.
    if (isTimingJob(spec)) return `timing batch ${entry.name} running`;
  }
  return '';
}

// Issue 3471 run 3: every worker process has its own sampler, so each tick asks the shared state, not its own job.
// Returns a reason while any timing claim or timing batch is present; an unreadable state counts as present.
function timingActive(root) {
  try { return timingClaimPresent(root) || runningTimingBat(root); }
  catch (e) { return `timing state unreadable: ${e.message}`; }
}

async function gateReason(gates) {
  for (const gate of gates) {
    try {
      const reason = await gate();
      if (reason) return typeof reason === 'string' ? reason : 'timing claim present';
    } catch (e) { return `timing gate failed: ${e.message}`; }
  }
  return '';
}

function spawnPowerShellSampler() {
  if (process.platform !== 'win32') return null;
  return spawn('powershell.exe', ['-NoProfile', '-NonInteractive', '-EncodedCommand', PS_SAMPLER_ENCODED], {
    windowsHide: true,
    stdio: ['pipe', 'pipe', 'pipe']
  });
}

// One long-lived sampler child shared across every tracked job in the queue process.
// Started when the first job registers and stopped when no tracked jobs remain.
class PeakRamSampler {
  constructor({ spawnSampler, intervalMs, tickTimeoutMs = 10000, stopTimeoutMs = 2000, timingGate } = {}) {
    this._spawnSampler = spawnSampler !== undefined
      ? spawnSampler
      : (process.platform === 'win32' ? spawnPowerShellSampler : null);
    this._defaultIntervalMs = intervalMs !== undefined ? sampleIntervalFor(intervalMs) : null;
    this._tickTimeoutMs = tickTimeoutMs;
    this._stopTimeoutMs = stopTimeoutMs;
    this._tracked = new Map();
    this._nextJobId = 1;
    this._nextTickId = 1;
    this._child = null;
    this._childClose = null;
    this._stdoutBuf = '';
    this._pendingTick = null;
    this._tickInFlight = null;
    this._scheduleTimer = null;
    this._scheduleDueAt = Infinity;
    this._stopping = null;
    this._spawnCount = 0;
    this._timingGate = typeof timingGate === 'function' ? timingGate : null;
    this._skippedTicks = 0;
    this._lastSkipReason = '';
  }

  get spawnCount() { return this._spawnCount; }
  get activeCount() { return this._tracked.size; }
  get isRunning() { return !!this._child; }
  get skippedTicks() { return this._skippedTicks; }
  get lastSkipReason() { return this._lastSkipReason; }

  _currentIntervalMs() {
    let min = Infinity;
    for (const entry of this._tracked.values()) {
      if (entry.intervalMs < min) min = entry.intervalMs;
    }
    return Number.isFinite(min) ? min : (this._defaultIntervalMs ?? sampleIntervalFor(undefined));
  }

  _snapshotEntry(entry, minSamples) {
    return finalizePeakSample(entry, minSamples);
  }

  _ensureChild() {
    if (this._child) return this._child;
    if (!this._spawnSampler) return null;
    const child = this._spawnSampler();
    if (!child) return null;
    this._spawnCount++;
    this._child = child;
    this._stdoutBuf = '';
    const closePromise = new Promise(resolve => {
      let done = false;
      const finish = () => {
        if (done) return;
        done = true;
        if (this._child === child) {
          this._child = null;
          this._childClose = null;
        }
        if (this._pendingTick && this._pendingTick.child === child) {
          const pending = this._pendingTick;
          this._pendingTick = null;
          clearTimeout(pending.timer);
          pending.reject(new Error('sampler exited'));
        }
        resolve();
      };
      child.once('close', finish);
      child.once('error', finish);
    });
    this._childClose = closePromise;
    if (child.stdin) child.stdin.on('error', () => {});
    if (child.stderr) child.stderr.on('data', () => {});
    if (child.stdout) {
      child.stdout.setEncoding('utf8');
      child.stdout.on('data', chunk => {
        if (this._child !== child) return;
        this._stdoutBuf += chunk;
        let idx;
        while ((idx = this._stdoutBuf.indexOf('\n')) !== -1) {
          const rawLine = this._stdoutBuf.slice(0, idx).replace(/\r$/, '').trim();
          this._stdoutBuf = this._stdoutBuf.slice(idx + 1);
          if (rawLine) this._handleLine(child, rawLine);
        }
      });
    }
    return child;
  }

  _handleLine(child, rawLine) {
    let msg;
    try { msg = JSON.parse(rawLine); }
    catch { return; }
    if (!msg || typeof msg !== 'object') return;
    const pending = this._pendingTick;
    if (!pending || pending.child !== child) return;
    if (msg.tick !== undefined && msg.tick !== pending.tick) return;
    this._pendingTick = null;
    clearTimeout(pending.timer);
    pending.resolve(msg);
  }

  _scheduleNextTick() {
    if (this._scheduleTimer) { clearTimeout(this._scheduleTimer); this._scheduleTimer = null; }
    this._scheduleDueAt = Infinity;
    if (this._tracked.size === 0 || this._tickInFlight) return;
    const delay = this._currentIntervalMs();
    this._scheduleDueAt = Date.now() + delay;
    this._scheduleTimer = setTimeout(() => {
      this._scheduleTimer = null;
      this._scheduleDueAt = Infinity;
      if (this._tracked.size > 0) this._triggerTick();
    }, delay);
    if (typeof this._scheduleTimer.unref === 'function') this._scheduleTimer.unref();
  }

  _maybeRescheduleSooner(newIntervalMs) {
    if (!this._scheduleTimer) return;
    if (Date.now() + newIntervalMs < this._scheduleDueAt) this._scheduleNextTick();
  }

  _triggerTick() {
    if (this._tickInFlight || this._tracked.size === 0) return;
    const op = (async () => {
      let child = null;
      try {
        if (this._stopping) await this._stopping;
        if (this._tracked.size === 0) return;
        // Issue 3471 run 3: ask the shared slot state before every tick. While any worker holds a timing claim the
        // tick is skipped and counted as skipped; a running sampler child just waits on its input (no CIM query), and
        // a sampler that has not started yet is not started. The check and the write below run back to back.
        const gates = new Set([...this._tracked.values()].map(entry => entry.timingGate).filter(Boolean));
        if (this._timingGate) gates.add(this._timingGate);
        const skipReason = await gateReason(gates);
        if (this._tracked.size === 0) return;
        if (skipReason) {
          this._skippedTicks++;
          this._lastSkipReason = skipReason;
          for (const entry of this._tracked.values()) entry.skipped++;
          return;
        }
        child = this._ensureChild();
        if (!child || !child.stdin || child.stdin.destroyed) return;
        const jobs = [...this._tracked.values()].map(entry => ({ id: entry.id, pid: entry.pid }));
        if (!jobs.length) return;
        const tick = this._nextTickId++;
        const response = await new Promise((resolve, reject) => {
          const timer = setTimeout(() => {
            if (this._pendingTick && this._pendingTick.tick === tick) {
              this._pendingTick = null;
              reject(new Error('sampler tick timed out'));
            }
          }, this._tickTimeoutMs);
          if (typeof timer.unref === 'function') timer.unref();
          this._pendingTick = { tick, child, resolve, reject, timer };
          try {
            child.stdin.write(JSON.stringify({ tick, jobs }) + '\n');
          } catch (e) {
            clearTimeout(timer);
            this._pendingTick = null;
            reject(e);
          }
        });
        if (response && response.roots && typeof response.roots === 'object') {
          for (const [id, reading] of Object.entries(response.roots)) {
            const entry = this._tracked.get(id);
            if (!entry || !reading || typeof reading !== 'object') continue;
            const wsBytes = Number(reading.wsBytes);
            const privateBytes = Number(reading.privateBytes);
            const procs = Number(reading.procs);
            if (!Number.isFinite(wsBytes) || !Number.isFinite(privateBytes) || wsBytes < 0 || privateBytes < 0) continue;
            entry.samples++;
            if (wsBytes > entry.peakWsBytes) entry.peakWsBytes = wsBytes;
            if (privateBytes > entry.peakPrivateBytes) entry.peakPrivateBytes = privateBytes;
            if (Number.isFinite(procs) && procs > entry.maxProcs) entry.maxProcs = procs;
            if (entry.onSample) {
              try { entry.onSample({ wsBytes, privateBytes, procs: entry.maxProcs, samples: entry.samples }); }
              catch { /* ignore observer errors */ }
            }
          }
        }
      } catch (e) {
        if (e && /timed out/i.test(e.message) && child && this._child === child) {
          this._child = null;
          this._childClose = null;
          try { child.kill(); } catch { /* ignore */ }
        }
      } finally {
        if (this._tickInFlight === op) this._tickInFlight = null;
        if (this._tracked.size > 0) this._scheduleNextTick();
      }
    })();
    this._tickInFlight = op;
  }

  async _stopChild() {
    if (this._scheduleTimer) {
      clearTimeout(this._scheduleTimer);
      this._scheduleTimer = null;
      this._scheduleDueAt = Infinity;
    }
    if (this._pendingTick) {
      const pending = this._pendingTick;
      this._pendingTick = null;
      clearTimeout(pending.timer);
      pending.resolve(null);
    }
    const child = this._child;
    const closePromise = this._childClose;
    if (!child) {
      if (this._stopping) await this._stopping;
      return;
    }
    this._child = null;
    this._childClose = null;
    const stopOp = (async () => {
      try {
        if (child.stdin && !child.stdin.destroyed && child.stdin.writable) {
          child.stdin.write('QUIT\n');
          child.stdin.end();
        }
      } catch { /* ignore */ }
      let killTimer = null;
      try {
        await Promise.race([
          closePromise,
          new Promise(resolve => {
            killTimer = setTimeout(() => {
              killTimer = null;
              try { child.kill(); } catch { /* ignore */ }
              resolve();
            }, this._stopTimeoutMs);
            if (typeof killTimer.unref === 'function') killTimer.unref();
          })
        ]);
        if (child.exitCode === null && child.signalCode === null) {
          let finalTimer = null;
          try {
            await Promise.race([
              closePromise,
              new Promise(resolve => {
                finalTimer = setTimeout(resolve, 1000);
                if (typeof finalTimer.unref === 'function') finalTimer.unref();
              })
            ]);
          } finally {
            if (finalTimer) clearTimeout(finalTimer);
          }
        }
      } finally {
        if (killTimer) clearTimeout(killTimer);
      }
    })();
    this._stopping = stopOp;
    try {
      await stopOp;
    } finally {
      if (this._stopping === stopOp) this._stopping = null;
    }
  }

  track(pid, { intervalMs, minSamples = MIN_PEAK_SAMPLES, onSample, timingGate } = {}) {
    if (!this._spawnSampler || !validPid(pid)) return { stop: async () => null };
    const id = String(this._nextJobId++);
    const entryInterval = intervalMs !== undefined
      ? sampleIntervalFor(intervalMs)
      : (this._defaultIntervalMs ?? sampleIntervalFor(undefined));
    const entry = {
      id,
      pid,
      intervalMs: entryInterval,
      samples: 0,
      skipped: 0,
      peakWsBytes: 0,
      peakPrivateBytes: 0,
      maxProcs: 0,
      timingGate: typeof timingGate === 'function' ? timingGate : null,
      onSample: typeof onSample === 'function' ? onSample : null
    };
    const wasEmpty = this._tracked.size === 0;
    this._tracked.set(id, entry);
    if (wasEmpty) this._triggerTick();
    else this._maybeRescheduleSooner(entryInterval);
    let stopped = false;
    return {
      stop: async () => {
        if (stopped) return this._snapshotEntry(entry, minSamples);
        stopped = true;
        this._tracked.delete(id);
        if (this._tracked.size === 0) await this._stopChild();
        return this._snapshotEntry(entry, minSamples);
      }
    };
  }
}

const sharedSampler = new PeakRamSampler();

function startPeakRamMonitor(child, { sampleTree, sampleIntervalMs, sampler, minSamples = MIN_PEAK_SAMPLES, timingGate } = {}) {
  if (!validPid(child?.pid)) return { stop: async () => null };
  if (sampleTree) {
    const interval = sampleIntervalFor(sampleIntervalMs);
    let stopped = false, timer = null, wake = null;
    let peakWsBytes = 0, peakPrivateBytes = 0, samples = 0, maxProcs = 0, skipped = 0;
    const seen = new Map();
    const gates = typeof timingGate === 'function' ? [timingGate] : [];
    const loop = (async () => {
      while (!stopped) {
        try {
          if (await gateReason(gates)) skipped++;
          else {
            const reading = await sampleTree(child.pid, seen);
            if (reading && Number.isFinite(reading.wsBytes) && Number.isFinite(reading.privateBytes)) {
              samples++;
              if (reading.wsBytes > peakWsBytes) peakWsBytes = reading.wsBytes;
              if (reading.privateBytes > peakPrivateBytes) peakPrivateBytes = reading.privateBytes;
              if (reading.procs > maxProcs) maxProcs = reading.procs;
            }
          }
        } catch {
          // Sampling is best-effort observability and must never interrupt or fail a job.
        }
        if (stopped) break;
        await new Promise(resolve => {
          wake = resolve;
          timer = setTimeout(() => { timer = null; wake = null; resolve(); }, interval);
        });
      }
    })();
    return {
      async stop() {
        stopped = true;
        if (timer) { clearTimeout(timer); timer = null; }
        if (wake) { const fn = wake; wake = null; fn(); }
        await loop;
        return finalizePeakSample({ samples, peakWsBytes, peakPrivateBytes, maxProcs, skipped }, minSamples);
      }
    };
  }
  const activeSampler = sampler || ((typeof child.kill === 'function' && process.platform === 'win32') ? sharedSampler : null);
  if (!activeSampler) return { stop: async () => null };
  return activeSampler.track(child.pid, { intervalMs: sampleIntervalMs, minSamples, timingGate });
}

function insideDir(parent, target) {
  const rel = path.relative(parent, target);
  return !!rel && !path.isAbsolute(rel) && rel !== '..' && !rel.startsWith('..' + path.sep);
}

function realInsideDir(realRoot, candidate) {
  if (!realRoot || !candidate) return null;
  try {
    const actual = fs.realpathSync(candidate);
    if (!insideDir(realRoot, actual)) return null;
    if (!fs.statSync(actual).isDirectory()) return null;
    const top = path.relative(realRoot, actual).split(path.sep)[0].toLowerCase();
    if (RESERVED_JOB_DIRS.has(top)) return null;
    return actual;
  } catch { return null; }
}

// Issue 3471 run 3 (Artoo on PR 3480): peak_ram.txt goes only to this exact attempt's folder, never to the newest
// out_* folder of the JOB, which can be another overlapping attempt's. Three exact records, in this order:
// 1. the warm slot the attempt holds: slots\<slot>\owner.txt names "attempt <folder>" and this run's "queue token <token>"
//    (opus_job_head.ps1 Start-SlotHolder; the token is new for every queue attempt);
// 2. the job's own output line in its queue log, written after this attempt started: "PC_GPU_QUEUE_OUT=<folder>",
//    "attempt lease held for <folder> (holder PID n)" (runner_common.ps1, PR 3434) or "slot <name> taken for <folder> (...)".
// A literal set OUT=<folder> line in the batch is NOT a record (Artoo on PR 3480 at c64338f9): it can name another run's
// existing folder the attempt never acquired, so without one of the two records the peak goes to the queue log only.
// A record that names two folders, or a folder outside the PC root, writes nothing (fail closed).
const ATTEMPT_OUTPUT_LINES = [
  /^\s*PC_GPU_QUEUE_OUT=(.+?)\s*$/,
  /^\s*(?:\[[^\]]*\]\s*)?attempt lease held for (.+?) \(holder PID \d+\)\s*$/,
  /^\s*slot \S+ taken for (.+?) \(holder [^)]*\)\s*$/
];

function readSlotAttempts(root, token) {
  if (typeof token !== 'string' || !/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(token)) return [];
  const found = [];
  for (const name of warmSlots) {
    const file = path.join(root, 'slots', name, 'owner.txt');
    let text;
    try {
      if (!fs.lstatSync(file).isFile()) continue;
      text = fs.readFileSync(file, 'utf8');
    } catch { continue; }
    const lines = text.split(/\r?\n/);
    if (!lines.some(line => line.trim() === `queue token ${token}`)) continue;
    const attempt = lines.map(line => /^attempt (.+?)\s*$/.exec(line)?.[1]).find(Boolean);
    if (attempt && !found.includes(attempt)) found.push(attempt);
  }
  return found;
}

function attemptPathsFromOutput(text) {
  const found = [];
  for (const rawLine of String(text || '').split(/\r?\n/)) {
    for (const re of ATTEMPT_OUTPUT_LINES) {
      const hit = re.exec(rawLine)?.[1]?.replace(/^"(.*)"$/, '$1');
      if (hit && !found.includes(hit)) found.push(hit);
    }
  }
  return found;
}

// Reads only what the batch wrote after this attempt's start offset. The log is per batch name, and one batch name
// runs once at a time (running\<name> holds it), so these bytes are this attempt's.
function readOutputSince(file, start, maxBytes = 64 * MiB) {
  let fd;
  try {
    fd = fs.openSync(file, 'r');
    const size = fs.fstatSync(fd).size;
    const from = Math.max(0, Math.min(start, size));
    const length = Math.min(size - from, maxBytes);
    if (length <= 0) return '';
    const buf = Buffer.alloc(length);
    const read = fs.readSync(fd, buf, 0, length, from);
    return buf.subarray(0, read).toString('utf8');
  } catch { return ''; }
  finally { if (fd !== undefined) try { fs.closeSync(fd); } catch { /* ignore */ } }
}

function findJobOutDir(root, source, { slotAttempts = [], outputPaths = [] } = {}) {
  let realRoot;
  try { realRoot = fs.realpathSync(root); } catch { return { dir: null, from: '', why: 'PC root unreadable' }; }
  const bases = [path.join(realRoot, 'build'), realRoot];
  const resolveCandidate = raw => {
    if (!raw || raw.includes('%') || raw.includes('!')) return null;
    const cleaned = raw.trim().replace(/\\/g, path.sep);
    for (const base of bases) {
      const hit = realInsideDir(realRoot, path.resolve(base, cleaned));
      if (hit) return hit;
    }
    return null;
  };
  const groups = [['slot owner record', slotAttempts], ['job output line', outputPaths]];
  for (const [from, raws] of groups) {
    const list = [...new Set((raws || []).filter(raw => typeof raw === 'string' && raw.trim()).map(raw => raw.trim()))];
    if (!list.length) continue;
    const dirs = [...new Set(list.map(resolveCandidate))];
    if (dirs.length !== 1) return { dir: null, from, why: `${from} names ${list.length} folders` };
    if (!dirs[0]) return { dir: null, from, why: `${from} is not a folder inside the PC root` };
    return { dir: dirs[0], from };
  }
  return { dir: null, from: '', why: 'no exact record of this attempt\'s folder' };
}

function formatPeakRamEvent(name, peak, durationSec) {
  const skipped = peak.skipped || 0;
  if (peak.notMeasuredReason || peak.measured === false) {
    const reason = peak.notMeasuredReason || 'too few samples';
    return `GPU peak_ram job=${name} peak not measured: ${reason} duration=${durationSec}s samples=${peak.samples} skipped=${skipped}`;
  }
  return `GPU peak_ram job=${name} peak_ws_mb=${peak.peakWsMb} peak_private_mb=${peak.peakPrivateMb} duration=${durationSec}s samples=${peak.samples} skipped=${skipped}`;
}

function formatPeakRamText({ job, peak, durationSec, askRamGb, mode, exitCode, recordedAt, outFrom = '' }) {
  const tail = [
    `duration_s=${durationSec}`,
    `samples=${peak.samples}`,
    `skipped_ticks=${peak.skipped || 0}`,
    `ask_ram_gb=${askRamGb}`,
    `mode=${mode}`,
    `exit_code=${exitCode}`,
    ...(outFrom ? [`out_folder_from=${outFrom}`] : []),
    `recorded_at=${recordedAt}`,
    ''
  ];
  if (peak.notMeasuredReason || peak.measured === false) {
    const reason = peak.notMeasuredReason || 'too few samples';
    return [
      `job=${job}`,
      `status=peak not measured: ${reason}`,
      `peak_ws_mb=not_measured`,
      `peak_private_mb=not_measured`,
      ...tail
    ].join('\r\n');
  }
  return [
    `job=${job}`,
    `peak_ws_mb=${peak.peakWsMb}`,
    `peak_private_mb=${peak.peakPrivateMb}`,
    ...tail
  ].join('\r\n');
}

function writePeakRamFile(outDir, content) {
  const target = path.join(outDir, 'peak_ram.txt');
  const temp = target + '.tmp-' + randomUUID();
  try {
    fs.writeFileSync(temp, content, { flag: 'wx' });
    fs.renameSync(temp, target);
  } catch (e) {
    try { fs.unlinkSync(temp); } catch { /* ignore */ }
    throw e;
  }
}

function queueSpec(source, label) {
  const lines = source.split(/\r?\n/);
  const marks = lines.filter(line => /^\s*rem\s+PC_GPU_QUEUE\b/i.test(line));
  if (!marks.length) return null;
  const m = /^\s*rem\s+PC_GPU_QUEUE=(shared|solo|staged)(?:\s+(\d+(?:\.\d+)?)(?:\s+(\d+(?:\.\d+)?))?)?\s*$/i.exec(marks[0]);
  if (!m || marks.length !== 1) throw new Error('expected one rem PC_GPU_QUEUE=shared|solo|staged [RAM_GiB [VRAM_GiB]] line');
  const mode = m[1].toLowerCase();
  // Split a mixed job at a real checkout boundary. The first wrapper finishes its shared work and releases its
  // checkout normally. The timing-only continuation names that run's unique batch filename, then takes its own lease.
  const timing = lines.filter(line => /^\s*rem\s+PC_GPU_TIMING_AFTER\b/i.test(line));
  const timingAfter = timing.length ? /^\s*rem\s+PC_GPU_TIMING_AFTER=(.*?)\s*$/i.exec(timing[0])?.[1] : undefined;
  if (timing.length && (timing.length !== 1 || mode !== 'staged' || !batchName.test(timingAfter || '') ||
      timingAfter.toLowerCase() === label.toLowerCase())) {
    throw new Error('expected one rem PC_GPU_TIMING_AFTER=<picture-batch.bat> line on a staged timing continuation');
  }
  const timingFlag = lines.some(line =>
    /^\s*rem\s+PC_GPU_TIMING(?:\s*=\s*(?!(?:0|false|no)\s*$)\S.*|\s*)$/i.test(line) ||
    /^\s*@?set\s+(?:"PC_GPU_TIMING=(?!(?:0|false|no)")[^"\r\n]+"|PC_GPU_TIMING=(?!(?:0|false|no)(?:\s|$|&|\|))[^\s&|<>]+)/i.test(line)
  );
  const shipMarks = lines.filter(line => /^\s*rem\s+PC_GPU_SHIP\b/i.test(line));
  const ship = /^\s*rem\s+PC_GPU_SHIP=(\S+)\s*$/i.exec(shipMarks[0])?.[1];
  if (shipMarks.length && (shipMarks.length !== 1 || !require('./ship_recipe_lock').hullId.test(ship || ''))) {
    throw new Error('expected one rem PC_GPU_SHIP=<recipe hull id> line');
  }
  return { mode, needs: needsFor(label, 1, m[2], m[3]), ...(timingAfter ? { timingAfter } : {}),
    ...(timingFlag ? { timing: true } : {}),
    ...(ship ? { ship: ship.toLowerCase() } : {}) };
}

function isTimingJob(spec) {
  return !!(spec && (spec.mode === 'solo' || spec.timingAfter || spec.timing));
}

function headShape(stem, body) {
  if (!/opus_job_head\.bat/i.test(body)) return '';
  const job = /^\s*@?set\s+"?(?:OJ_)?JOB=([\w.-]+)"?\s*$/im.exec(body)?.[1] ||
    /^(?:q_gpu|ui|opus)(\d+)(?:_|$)/.exec(stem)?.[1];
  if (!job) return '';
  const steps = [...body.matchAll(/call\s+"%HEAD%"\s+(checkout|ships|export)\b|--script\s+"?res:\/\/([\w./-]+\.gd)/gi)];
  return steps.some(m => m[2]) ? (job + ':' + steps.map(m => m[1] || m[2]).join(',')).toLowerCase() : '';
}

// Board queue entries often just call a pinned copy. Read only a single literal,
// local call. Never run a batch or expand shell expressions to discover its settings.
function queueWorkload(root, name, source) {
  const commands = source.split(/\r?\n/).map(s => s.trim()).filter(s =>
    s && !/^@?(?:echo off|rem(?:\s.*)?|exit \/b %errorlevel%)$/i.test(s));
  const call = commands.length === 1 && /^@?call\s+"([^"%!]+\.bat)"(?:\s+[0-9a-f]{40})?$/i.exec(commands[0]);
  let body = source, stem = batStem(name);
  if (call && path.isAbsolute(call[1]) && insideDir(root, call[1])) {
    const file = call[1];
    stem = batStem(file);
    try {
      const info = fs.lstatSync(file);
      if (info.isFile() && info.size <= MiB && fs.realpathSync(file) === path.resolve(file))
        body = fs.readFileSync(file, 'utf8');
    } catch { /* An archived wrapper can outlive its pinned copy. */ }
  }
  return { stem, shape: headShape(stem, body), body };
}

// Keep recent samples across rotation, with one shared byte budget for the two generations.
function* peakEvents(log) {
  const size = fs.lstatSync(log, { throwIfNoEntry: false })?.size || 0;
  const previous = log + '.1';
  if (size < admissionLogBytes && fs.lstatSync(previous, { throwIfNoEntry: false })?.isFile())
    yield* peakTail(previous, admissionLogBytes - size);
  if (size) yield* peakTail(log, Math.min(size, admissionLogBytes));
}

// Snapshot the end so retries cannot extend this scan. Ignore torn records at either edge.
function* peakTail(log, bytes) {
  const marker = Buffer.from('GPU peak_ram job=');
  const data = Buffer.allocUnsafe(256 * 1024);
  const fd = fs.openSync(log, 'r');
  try {
    const size = fs.fstatSync(fd).size;
    let offset = Math.max(0, size - bytes - 1);
    let partial = offset > 0;
    while (offset < size) {
      const count = fs.readSync(fd, data, 0, Math.min(data.length, size - offset), offset);
      if (!count) break;
      const chunk = data.subarray(0, count);
      const end = chunk.lastIndexOf(10) + 1;
      if (!end) { offset += count; partial = true; continue; }
      offset += end;
      const block = chunk.subarray(partial ? chunk.indexOf(10) + 1 : 0, end);
      partial = false;
      for (let at = block.indexOf(marker); at !== -1; at = block.indexOf(marker, at + marker.length)) {
        yield block.toString('utf8', at + marker.length, block.indexOf(10, at)).trim();
      }
    }
  } finally { fs.closeSync(fd); }
}

function familyPeak(q, log, work) {
  let peak = 0, runs = 0;
  for (const line of peakEvents(log)) {
    const m = /^(.+?\.bat) (?:peak_ws_mb=[\d.]+ )?peak_private_mb=(\d+(?:\.\d+)?)(?: |$)/i.exec(line);
    if (!m || !batchName.test(m[1]) || !(Number(m[2]) > 0)) continue;
    const samples = Number(/ samples=(\d+)(?: |$)/.exec(line)?.[1]);
    const skipped = Number(/ skipped=(\d+)(?: |$)/.exec(line)?.[1]);
    if (!Number.isSafeInteger(samples) || samples < MIN_PEAK_SAMPLES ||
        !Number.isSafeInteger(skipped) || skipped * 10 >= samples || / result=(?!ok(?: |$))/.test(line)) continue;
    let stem = batStem(m[1]), shape = '';
    const family = /\bfamily=(\S+)/.exec(line);
    if (family) [stem, shape] = decodeURIComponent(family[1]).split('|');
    else if (stem !== work.stem || work.shape) {
      // Old records predate the family field. Recover the called stem from
      // queue/done even if the pinned copy itself has since been cleaned up.
      const done = path.join(q, 'done', m[1]);
      const info = fs.lstatSync(done, { throwIfNoEntry: false });
      if (info?.isFile() && info.size <= MiB)
        ({ stem, shape } = queueWorkload(path.dirname(q), m[1], fs.readFileSync(done, 'utf8')));
    }
    if ((work.stem && stem === work.stem) || (shape && shape === work.shape)) {
      runs++;
      peak = Math.max(peak, Number(m[2]));
    }
  }
  return runs >= 3 ? peak : 0;
}

function append(file, line) {
  const record = `[${new Date().toISOString()}] ${line}\r\n`;
  if (path.basename(file) === 'gpu_admission.log') appendAdmission(file, record);
  else fs.appendFileSync(file, record);
}
function queueRecord(queue, name) {
  try { return JSON.parse(fs.readFileSync(path.join(queue, 'logs', `${name}.status.json`), 'utf8').replace(/^\uFEFF/, '')); }
  catch (e) { if (e.code !== 'ENOENT' && !(e instanceof SyntaxError)) throw e; return null; }
}

function isParked(record) {
  return record?.status === 'parked';
}

function requeued(record) {
  return record?.status === 'queued' &&
    (record?.reason === 'requeued on current tools' ||
      record?.reason === 'resumed from park' ||
      record?.resumed_from_park === true);
}

async function queueOp(action, queue, name, ...args) {
  const helper = process.env.RC_HELPER || path.join(__dirname, 'runner_common.ps1');
  await exec('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', helper,
    action, queue, name, ...args], { windowsHide: true });
}

async function soloQueueBusy(queue, slots, timingContinuation) {
  const running = path.join(queue, 'running');
  const jobs = new Set();
  const timing = [];
  for (const entry of fs.readdirSync(running, { withFileTypes: true })) {
    if (!entry.isFile() || !/\.bat$/i.test(entry.name)) continue;
    let source;
    try { source = fs.readFileSync(path.join(running, entry.name), 'utf8'); }
    catch (e) { if (e.code === 'ENOENT') continue; throw e; }
    // A timing-only batch holds the queue place during setup too, before it has a watchdog waiter.
    // Use the running entry so finish, defer and startup recovery clear the hold as usual.
    try {
      const spec = queueSpec(source, entry.name);
      if (isTimingJob(spec)) {
        if (!timingContinuation) return true;
        timing.push(entry.name.toLowerCase());
      }
    }
    catch { continue; } // A malformed mark is not a solo reservation.
    jobs.add(entry.name.toLowerCase());
  }
  if (!timingContinuation) return slots.hasSoloQueueStep(jobs);
  const steps = await slots.soloQueueSteps();
  if (!steps) return true;
  const active = new Set(steps.active.map(step => step.jobKey));
  // Only one batch may prepare ahead. A running timing wrapper without a GPU claim is still in prep, waiting,
  // between samples or finishing. Never give out a third warm reservation while the next batch is already in line.
  return timing.some(job => !active.has(job)) || steps.waiting.some(step => !step.jobKey || !active.has(step.jobKey));
}

async function shipQueueHolder(root, queue, ship) {
  const { liveOwner } = require('./ship_recipe_lock');
  const owner = await liveOwner(path.join(root, 'recipe', ship));
  if (owner) return `${owner.job} (PID ${owner.pid})`;
  // A declared wrapper may still be preparing to call ship_job.bat. Its running entry
  // covers this gap, before there is a recipe lock to inspect.
  const running = path.join(queue, 'running');
  for (const name of fs.readdirSync(running).filter(name => /\.bat$/i.test(name))) {
    let source;
    try { source = fs.readFileSync(path.join(running, name), 'utf8'); }
    catch (e) { if (e.code === 'ENOENT' || e.code === 'EISDIR') continue; throw e; }
    let spec;
    try { spec = queueSpec(source, name); } catch { continue; }
    if (spec?.ship === ship) return name;
  }
  return null;
}

async function runNext(root, name, { slots = new Slots(root), launch, operate = queueOp, started = () => {},
  sampleTree, sampleIntervalMs, sampler, minSamples, tx = transaction, warn = line => console.warn(line),
  timingGate = () => timingActive(root) } = {}) {
  if (!batchName.test(name)) throw new Error('unsafe GPU queue batch name');
  const q = path.join(root, 'queue');
  const pending = path.join(q, name);
  const running = path.join(q, 'running', name);
  const admissionLog = path.join(q, 'logs', 'gpu_admission.log');
  const log = path.join(q, 'logs', name + '.log');
  const source = fs.lstatSync(pending);
  const report = line => append(admissionLog, `GPU hold ${name}: ${line}`);
  if (!source.isFile() || source.isSymbolicLink()) { report('queue entry is not a plain file'); return 4; }
  const batchSource = fs.readFileSync(pending, 'utf8');
  let spec;
  try { spec = queueSpec(batchSource, name); }
  catch (e) { report(e.message); return 4; }
  if (!spec) { report('missing rem PC_GPU_QUEUE mode mark'); return 4; }
  if (fs.existsSync(running)) return 3;
  const priorRecord = queueRecord(q, name);
  if (isParked(priorRecord)) {
    report('parked by stop_run; waiting for explicit resume');
    return 3;
  }
  if (spec.timingAfter && !fs.lstatSync(path.join(q, 'done', spec.timingAfter), { throwIfNoEntry: false })?.isFile()) {
    report(`timing setup waits for ${spec.timingAfter} to finish`);
    return 3;
  }
  const current = toolStamp(root, 'tools_live/current.txt');
  const toolsVersion = process.env.PC_PREPARED_TOOLS_VERSION || current;
  if (current !== 'unknown' && current.toLowerCase() !== toolsVersion.toLowerCase()) {
    report('tools_live changed before dispatch'); return 3;
  }
  const holder = { ...spec, token: randomUUID(), toolsVersion, resume: requeued(priorRecord) };
  const work = queueWorkload(root, name, batchSource);
  let peakMb = 0;
  if (!isTimingJob(spec) && spec.needs.ram > 2) {
    try { peakMb = familyPeak(q, admissionLog, work); }
    catch { /* Missing or unreadable evidence leaves the declaration in force. */ }
  }
  holder.needs = { ...spec.needs, ram: measuredRamAsk(peakMb, spec.needs.ram) };
  let ramAskWarning = null;
  if (spec.mode === 'staged') {
    try { ramAskWarning = checkStagedRamAsk(root, name, spec.needs.ram, { mode: spec.mode }); }
    catch { ramAskWarning = null; }
    if (ramAskWarning) {
      append(admissionLog, ramAskWarning.warning);
      warn(ramAskWarning.warning);
    }
  }
  // All three labels describe steps, not a booking for the batch. Setup needs host resources, never VRAM.
  const { ram, disk, diskFloor, readVolumes } = await slots.measure(root, { gpu: false });
  const why = !slots.cleared() ? 'gpu_go.txt' : !(ram >= slots.ramFloorGiB + holder.needs.ram) ? 'RAM' : '';
  if (why) { report(`setup; ${why}`); return 3; }
  let fd, reserved;
  try {
    if (spec.ship) {
      const holdingShip = await shipQueueHolder(root, q, spec.ship);
      if (holdingShip) { report(`recipe ${spec.ship} is held by ${holdingShip}`); return 3; }
    }
    if (isTimingJob(spec) && await soloQueueBusy(q, slots, !!spec.timingAfter)) {
      report('another solo step is preparing, waiting or measuring');
      return 3;
    }
    if (!slots.cleared()) { report('gpu_go.txt changed before launch'); return 3; }
    const reserve = () => reserveSetupDisk(root, {
      token: holder.token, job: name, ownerPid: process.pid, phase: 'setup',
      plan: setupPlan(name, batchSource, process.env, { root, body: work.body, token: holder.token, resume: holder.resume }),
      attempt: priorRecord?.status === 'queued' ? Number(priorRecord.attempt || 0) + 1 : 1
    }, { identify: slots.identify, floor: diskFloor,
      // Injected single-volume resource probes in the queue fixtures report GiB.
      readVolumes: readVolumes || (() => new Map([['C:\\', disk * 2 ** 30]])) });
    reserved = await reserve();
    if (!reserved.ok) { report(diskEvidence(reserved)); return 3; }
    // Use the same claim, retry count and verdict as the serial watcher.
    try { await operate('queue-start', q, name, 'gpu-warm', String(process.pid), holder.token); }
    catch (e) { if (e.code === 3) return 3; throw e; }
    if (!slots.cleared()) {
      report('gpu_go.txt changed while claiming the batch');
      await operate('queue-defer', q, name);
      return 3;
    }
    const claimed = fs.readFileSync(running);
    // Warm-slot negotiation can take time. Recheck before the first writer, and
    // never launch a different wrapper on the previous wrapper's budget.
    const launchDisk = await reserve();
    if (!launchDisk.ok || claimed.toString('utf8') !== batchSource || queueWorkload(root, name, batchSource).body !== work.body) {
      report(!launchDisk.ok ? diskEvidence(launchDisk) : 'wrapper changed while claiming the batch');
      await operate('queue-defer', q, name);
      return 3;
    }
    holder.batchHash = createHash('sha256').update(claimed).digest('hex');
    // The worker identity covers claim and finish. The inherited log also
    // keeps startup recovery from moving a batch that outlives its worker.
    fd = fs.openSync(log, 'a');
    append(log, diskEvidence(launchDisk));
    if (holder.needs.ram < spec.needs.ram) {
      const note = 'GPU ' + name + ': admitted on measured peak ' + peakMb + ' MiB (declared ' +
        spec.needs.ram + ' GiB), RAM ask ' + holder.needs.ram.toFixed(3) + ' GiB';
      append(admissionLog, note);
      append(log, note);
    }
    append(log, `started, build tools=${toolStamp(root, 'build/tools_version.txt')} tools_live=${toolsVersion}`);
    if (process.env.PC_QUEUE_TOOLS_PREPARED === '1') {
      fs.appendFileSync(log, `prepare tools refresh: build and tools_live; verified version=${toolsVersion}\r\n`);
    }
    if (ramAskWarning) append(log, ramAskWarning.warning);
    append(log, `${holder.mode} job started without a GPU booking; the watchdog admits each GPU step`);
    let code = 1;
    let peak = null;
    const timingRun = isTimingJob(spec);
    const minPeakSamples = minSamplesFor(minSamples);
    const startedAtMs = Date.now();
    // Everything the batch writes from here on is this attempt's output (exact out folder, issue 3471 run 3).
    let outputStart = 0;
    try { outputStart = fs.fstatSync(fd).size; } catch { outputStart = Infinity; }
    let slotAttempts = [];
    const watchSlot = () => {
      if (slotAttempts.length) return;
      try { slotAttempts = readSlotAttempts(root, holder.token); } catch { slotAttempts = []; }
    };
    // owner.txt is rewritten by the next job that takes the slot, so read it while this attempt still holds it.
    const slotTimer = setInterval(watchSlot, Math.min(sampleIntervalFor(sampleIntervalMs), 5000));
    if (typeof slotTimer.unref === 'function') slotTimer.unref();
    try {
      const child = launch(running, holder, fd, root);
      const monitor = timingRun
        ? { stop: async () => notMeasuredPeak('timing run', 0) }
        : startPeakRamMonitor(child, { sampleTree, sampleIntervalMs, sampler, minSamples: minPeakSamples, timingGate });
      try {
        const completion = new Promise(resolve => {
          child.once('error', e => append(log, 'launch failed: ' + e.message));
          child.once('close', exitCode => resolve(exitCode ?? 1));
        });
        started(0);
        code = await completion;
      } finally {
        peak = await monitor.stop();
      }
    } catch (e) { append(log, 'launch failed: ' + e.message); }
    finally {
      clearInterval(slotTimer);
      watchSlot();
    }
    const durationSec = Math.max(0, Math.round((Date.now() - startedAtMs) / 100) / 10);
    const receipt = slots.requeueReceipt(holder.token);
    const willRequeue = receipt?.jobKey === name.toLowerCase();
    if (peak) {
      const recordedAt = new Date().toISOString();
      const eventLine = formatPeakRamEvent(name, peak, durationSec) + (peak.measured ?
        ' result=' + (!willRequeue && code === 0 ? 'ok' : 'failed') +
        ' family=' + encodeURIComponent(work.stem + '|' + work.shape) : '');
      append(admissionLog, eventLine);
      append(log, eventLine);
      try {
        const outputPaths = Number.isFinite(outputStart) ? attemptPathsFromOutput(readOutputSince(log, outputStart)) : [];
        const out = findJobOutDir(root, batchSource, { slotAttempts, outputPaths });
        if (out.dir) {
          writePeakRamFile(out.dir, formatPeakRamText({
            job: name, peak, durationSec, askRamGb: spec.needs.ram, mode: holder.mode, exitCode: code, recordedAt,
            outFrom: out.from
          }));
        } else {
          append(log, `peak_ram.txt not written: ${out.why}; the peak stays in the queue event log and history only`);
        }
      } catch (e) {
        append(log, `peak_ram.txt write skipped: ${e.message}`);
      }
      if (!willRequeue && code === 0 && peak.measured && peak.samples >= minPeakSamples && peak.peakWsMb > 0) {
        try {
          await recordPeakHistory(root, name, {
            at: recordedAt,
            peak_ws_mb: peak.peakWsMb,
            peak_private_mb: peak.peakPrivateMb,
            duration_s: durationSec,
            samples: peak.samples,
            skipped_ticks: peak.skipped || 0,
            ask_ram_gb: spec.needs.ram
          }, { tx, minSamples: minPeakSamples });
        } catch (e) {
          append(log, `peak RAM history write skipped: ${e.message}`);
        }
      }
    }
    fs.closeSync(fd);
    fd = undefined;
    if (willRequeue) {
      await operate('queue-requeue', q, name);
      if (!isParked(queueRecord(q, name))) {
        append(path.join(q, 'logs', 'watcher.log'), `${name}: requeued on current tools (${receipt.from} -> ${receipt.to})`);
      }
    } else await operate('queue-finish', q, name, String(code), holder.token);
    return 0;
  } finally {
    if (fd !== undefined) fs.closeSync(fd);
    if (reserved?.ok) {
      try { await releaseSetupDisk(root, holder.token); }
      catch (e) { report('disk lease retained for recovery: ' + e.message); }
    }
  }
}

function toolStamp(root, file) {
  try { return fs.readFileSync(path.join(root, file), 'utf8').trim() || 'unknown'; }
  catch { return 'unknown'; }
}

function launchBatch(batch, holder, log, root) {
  return spawn(process.env.ComSpec || 'cmd.exe', ['/d', '/s', '/c', '""%PC_GPU_QUEUE_BAT%""'], {
    windowsVerbatimArguments: true, windowsHide: true, cwd: path.join(root, 'build'), stdio: ['ignore', log, log],
    env: { ...process.env, JW_NO_REFRESH: '1', PC_GPU_QUEUE_BAT: batch,
      PC_GPU_QUEUE_TOKEN: holder.token, PC_GPU_QUEUE_MODE: holder.mode, PC_GPU_QUEUE_JOB: path.basename(batch).toLowerCase(),
      PC_GPU_QUEUE_RESUME: holder.resume ? '1' : '', PC_GPU_QUEUE_BATCH_SHA: holder.batchHash,
      PC_PREPARED_TOOLS_VERSION: holder.toolsVersion === 'unknown' ? '' : holder.toolsVersion,
      PC_GPU_RAM_GB: String(holder.needs.ram), PC_GPU_VRAM_GB: String(holder.needs.vram) }
  });
}

function queuedNames(root) {
  const q = path.join(root, 'queue');
  return fs.readdirSync(q).filter(name => /\.bat$/i.test(name)).map(name => {
    try {
      const time = fs.lstatSync(path.join(q, name)).mtimeMs;
      const record = queueRecord(q, name);
      if (isParked(record)) return null;
      const front = requeued(record);
      return { name, time, front };
    }
    catch (e) { if (e.code !== 'ENOENT') throw e; return null; }
  }).filter(Boolean).sort((a, b) => Number(b.front) - Number(a.front) || a.time - b.time ||
    a.name.localeCompare(b.name)).map(row => row.name);
}

async function repairWarmHolds(root) {
  const log = path.join(root, 'queue', 'logs', 'watcher.log');
  try {
    const { stdout, stderr } = await exec('powershell.exe', ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
      '-File', path.join(__dirname, 'jobs', 'opus_job_head.ps1'), 'slotqueueheal'], { windowsHide: true, timeout: 240000 });
    for (const line of `${stdout}\n${stderr}`.split(/\r?\n/).filter(line => line.trim())) append(log, line);
  } catch (e) { append(log, `GPU warm slot heal will retry: ${e.message}`); }
}

async function startWarmHoldRepair(root) {
  const worker = spawn(process.execPath, [__filename, 'heal-worker', root], {
    cwd: os.tmpdir(), detached: true, windowsHide: true, stdio: 'ignore'
  });
  await once(worker, 'spawn');
  worker.unref();
}

async function healWarmHolds(root, { start = process.platform === 'win32' ? startWarmHoldRepair : null, now = Date.now } = {}) {
  const queue = path.join(root, 'queue');
  const log = path.join(queue, 'logs', 'watcher.log');
  try {
    if (!start || !warmSlots.some(name => {
      const dir = path.join(root, 'slots', name);
      try { return fs.readdirSync(dir).some(file => file === 'hold.txt' || /^hold\.txt\..+\.clearing$/.test(file)); }
      catch (e) { if (e.code === 'ENOENT') return false; throw e; }
    })) return;
    const cooldown = path.join(queue, 'gpu_slot_heal.cooldown');
    const due = await transaction(() => {
      const time = now();
      const stamp = fs.lstatSync(cooldown, { throwIfNoEntry: false });
      if (stamp && !stamp.isFile()) throw new Error('warm slot heal cooldown is not a plain file');
      if (stamp && time - stamp.mtimeMs < 60000) return false;
      if (!stamp) fs.closeSync(fs.openSync(cooldown, 'wx'));
      fs.utimesSync(cooldown, time / 1000, time / 1000);
      return true;
    });
    if (due) await start(root);
  } catch (e) { append(log, `GPU warm slot heal will retry: ${e.message}`); }
}

async function scan(root, { slots = new Slots(root), dispatch = name => dispatchWorker(root, name), heal } = {}) {
  try {
    // Keep a waiting solo in place, but let a staged or shared batch use a free warm slot now.
    for (const name of queuedNames(root)) {
      if (await dispatch(name) === 0) return name;
    }
    if (slots.cleared()) await slots.pictureQueueIdle();
    return null;
  } finally {
    // The scanner waits for the repair worker to spawn, never for PowerShell to finish.
    await healWarmHolds(root, heal);
  }
}

function dispatchWorker(root, name) {
  // Wait for the decision, not the batch. The worker and its command keep their own lifetime and log.
  return new Promise(resolve => {
    const worker = spawn(process.execPath, [__filename, 'worker', root, name], {
      cwd: os.tmpdir(), detached: true, windowsHide: true, stdio: ['ignore', 'ignore', 'ignore', 'ipc']
    });
    worker.on('error', e => { console.error(e.message); resolve(1); });
    worker.on('message', ({ code, error }) => {
      if (error) console.error(error);
      if (worker.connected) worker.disconnect();
      worker.unref();
      resolve(code);
    });
    worker.on('exit', () => resolve(1));
  });
}

async function main([action, root, name]) {
  if (process.platform !== 'win32' || !root) throw new Error('GPU queue needs a Windows root');
  if (action === 'heal') {
    await healWarmHolds(root, { start: repairWarmHolds });
  } else if (action === 'heal-background') {
    await healWarmHolds(root);
  } else if (action === 'heal-worker') {
    await repairWarmHolds(root);
  } else if (action === 'scan') {
    try {
      const started = await scan(root);
      if (started) fs.writeFileSync(path.join(root, 'queue', 'dispatch-result.txt'), `queue: ${started} started\r\n`);
      // A disconnected worker is independent. The watcher must never wait for its batch's process tree.
      process.exit(started ? 0 : 3);
    } catch (e) {
      append(path.join(root, 'queue', 'logs', 'gpu_admission.log'), 'GPU scan failed: ' + e.message);
      throw e;
    }
  } else if (action === 'dispatch' && name) {
    process.exitCode = await dispatchWorker(root, name);
  } else if (action === 'worker' && process.send) {
    let sent = false;
    const reply = (code, error) => {
      if (!sent && process.connected) { sent = true; process.send({ code, error }, () => {}); }
    };
    try { reply(await runNext(root, name, { launch: launchBatch, started: reply })); }
    catch (e) {
      append(path.join(root, 'queue', 'logs', 'gpu_admission.log'), `GPU hold ${name}: ${e.message}`);
      reply(1, e.message);
    }
  } else throw new Error('expected GPU queue dispatch');
}

if (require.main === module) main(process.argv.slice(2)).catch(e => { console.error(e.message); process.exitCode = 1; });
module.exports = { queueSpec, isTimingJob, runNext, launchBatch, scan, parseProcessTable, measureProcessTree,
  sampleProcessTree, PeakRamSampler, sharedSampler, spawnPowerShellSampler, DEFAULT_SAMPLE_INTERVAL_MS, MIN_PEAK_SAMPLES,
  sampleIntervalFor, findJobOutDir, formatPeakRamEvent, formatPeakRamText, timingActive, readSlotAttempts,
  attemptPathsFromOutput };
