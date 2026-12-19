'use strict';
// Issue 3525: Mastering and loop-seam validator for Voidsworn music stems (.ogg).
// Checks:
//   - Integrated loudness: -21.0 LUFS (+/- 0.5 LU) for full/single tracks
//   - Calm stem relative loudness: -2.5 LU (+/- 0.5 LU) below its paired full stem
//   - True peak: <= -1.0 dBTP
//   - Exact paired sample-length and sample-rate parity between calm and full stems
//   - Loop-seam discontinuity: boundary sample jump and head/tail RMS loudness step
//
// Usage:
//   node contrib/opus/tools/music_loudness.js --selftest
//   node contrib/opus/tools/music_loudness.js <single.ogg> [--gain-db N] [--json]
//   node contrib/opus/tools/music_loudness.js --pair <calm.ogg> <full.ogg> [--json]
//   node contrib/opus/tools/music_loudness.js --manifest [godot/music/stem_pairs.json] [--apply-gain] [--json]

const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const DEFAULTS = Object.freeze({
  targetLufs: -21.0,
  lufsTolerance: 0.5,
  calmDeltaLu: -2.5,
  calmDeltaTolerance: 0.5,
  maxTruePeakDbtp: -1.0,
  maxSampleLengthDiff: 0,
  maxSeamSampleStep: 0.05,
  maxSeamRmsStepDb: 3.0,
  seamWindowSec: 0.25,
});

// Parse ffmpeg `-af ebur128=peak=true` summary stderr output.
function parseEbur128Output(stderr) {
  const text = String(stderr || '');
  const summaryIdx = text.lastIndexOf('Summary:');
  const slice = summaryIdx >= 0 ? text.slice(summaryIdx) : text;
  const iMatch = slice.match(/Integrated loudness:[\s\S]*?I:\s+(-?\d+(?:\.\d+)?)\s+LUFS/)
    || [...text.matchAll(/\bI:\s+(-?\d+(?:\.\d+)?)\s+LUFS/g)].pop();
  const lraMatch = slice.match(/Loudness range:[\s\S]*?LRA:\s+(\d+(?:\.\d+)?)\s+LU/)
    || [...text.matchAll(/\bLRA:\s+(\d+(?:\.\d+)?)\s+LU/g)].pop();
  const peakMatch = slice.match(/True peak:[\s\S]*?Peak:\s+(-?(?:\d+(?:\.\d+)?|inf))\s+dBFS/i)
    || [...text.matchAll(/\bPeak:\s+(-?(?:\d+(?:\.\d+)?|inf))\s+dBFS/ig)].pop();
  if (!iMatch || !peakMatch) {
    return null;
  }
  const integratedLufs = Number.parseFloat(iMatch[1]);
  const lraLu = lraMatch ? Number.parseFloat(lraMatch[1]) : null;
  const rawPeak = peakMatch[1].toLowerCase();
  const truePeakDbtp = rawPeak === '-inf' ? -Infinity : (rawPeak === 'inf' ? Infinity : Number.parseFloat(rawPeak));
  if (!Number.isFinite(integratedLufs) || Number.isNaN(truePeakDbtp)) {
    return null;
  }
  return { integratedLufs, lraLu, truePeakDbtp };
}

function rmsDbFromSlice(samples, startFrame, frameCount, channels) {
  if (frameCount <= 0) return -Infinity;
  let sumSq = 0;
  const startIdx = startFrame * channels;
  const count = frameCount * channels;
  for (let i = 0; i < count; i++) {
    const v = samples[startIdx + i];
    sumSq += v * v;
  }
  const rms = Math.sqrt(sumSq / count);
  return 20 * Math.log10(Math.max(rms, 1e-9));
}

// Compute loop-wrap discontinuity metrics on interleaved Float32 PCM samples.
function computeSeamMetrics(samples, sampleRate, channels = 1, seamWindowSec = DEFAULTS.seamWindowSec) {
  const ch = Math.max(1, Math.floor(channels));
  const sr = Math.max(1, Math.floor(sampleRate));
  const frameCount = Math.floor((samples ? samples.length : 0) / ch);
  if (frameCount < 2) {
    return { frameCount, sampleRate: sr, channels: ch, sampleStep: Infinity, rmsStepDb: Infinity };
  }
  let sampleStep = 0;
  const lastBase = (frameCount - 1) * ch;
  for (let c = 0; c < ch; c++) {
    const diff = Math.abs(samples[lastBase + c] - samples[c]);
    if (diff > sampleStep) sampleStep = diff;
  }
  const winFrames = Math.max(1, Math.min(Math.floor(sr * seamWindowSec), Math.floor(frameCount / 2)));
  const headDb = rmsDbFromSlice(samples, 0, winFrames, ch);
  const tailDb = rmsDbFromSlice(samples, frameCount - winFrames, winFrames, ch);
  const rmsStepDb = Math.abs(headDb - tailDb);
  return {
    frameCount,
    sampleRate: sr,
    channels: ch,
    sampleStep: Number(sampleStep.toFixed(6)),
    rmsStepDb: Number(rmsStepDb.toFixed(3)),
  };
}

function validateTrack(metrics, opts = {}) {
  const cfg = { ...DEFAULTS, ...opts };
  const role = cfg.role || 'single';
  const gainDb = Number.isFinite(cfg.gainDb) ? cfg.gainDb : 0;
  const errors = [];

  if (!metrics || !Number.isFinite(metrics.frameCount) || metrics.frameCount <= 0) {
    errors.push('track has zero decoded samples');
  }
  if (!metrics || !Number.isFinite(metrics.integratedLufs)) {
    errors.push('missing integrated LUFS measurement');
  }
  if (!metrics || typeof metrics.truePeakDbtp !== 'number' || Number.isNaN(metrics.truePeakDbtp)) {
    errors.push('missing true peak dBTP measurement');
  }

  const effectiveLufs = metrics && Number.isFinite(metrics.integratedLufs)
    ? metrics.integratedLufs + gainDb
    : NaN;
  const effectivePeak = metrics && typeof metrics.truePeakDbtp === 'number'
    ? metrics.truePeakDbtp + gainDb
    : NaN;

  if (!cfg.skipLufsCheck && Number.isFinite(effectiveLufs)) {
    const expectedLufs = role === 'calm' ? cfg.targetLufs + cfg.calmDeltaLu : cfg.targetLufs;
    const diff = Math.abs(effectiveLufs - expectedLufs);
    if (diff > cfg.lufsTolerance + 1e-9) {
      errors.push(
        `${role} loudness ${effectiveLufs.toFixed(2)} LUFS outside ${expectedLufs.toFixed(1)} +/- ${cfg.lufsTolerance.toFixed(1)} LUFS`
      );
    }
  }

  if (!Number.isNaN(effectivePeak) && effectivePeak > cfg.maxTruePeakDbtp + 1e-9) {
    errors.push(`true peak ${effectivePeak.toFixed(2)} dBTP exceeds ${cfg.maxTruePeakDbtp.toFixed(1)} dBTP ceiling`);
  }

  if (!cfg.skipSeamCheck && metrics) {
    if (!Number.isFinite(metrics.sampleStep) || metrics.sampleStep > cfg.maxSeamSampleStep + 1e-9) {
      errors.push(
        `loop seam sample step ${Number.isFinite(metrics.sampleStep) ? metrics.sampleStep.toFixed(4) : 'invalid'} exceeds ${cfg.maxSeamSampleStep}`
      );
    }
    if (!Number.isFinite(metrics.rmsStepDb) || metrics.rmsStepDb > cfg.maxSeamRmsStepDb + 1e-9) {
      errors.push(
        `loop seam RMS step ${Number.isFinite(metrics.rmsStepDb) ? metrics.rmsStepDb.toFixed(2) : 'invalid'} dB exceeds ${cfg.maxSeamRmsStepDb.toFixed(1)} dB`
      );
    }
  }

  return {
    ok: errors.length === 0,
    errors,
    effectiveLufs: Number.isFinite(effectiveLufs) ? Number(effectiveLufs.toFixed(2)) : null,
    effectivePeakDbtp: Number.isFinite(effectivePeak) ? Number(effectivePeak.toFixed(2)) : effectivePeak,
  };
}

function validatePair(calmMetrics, fullMetrics, opts = {}) {
  const cfg = { ...DEFAULTS, ...opts };
  const calmGainDb = Number.isFinite(cfg.calmGainDb) ? cfg.calmGainDb : 0;
  const fullGainDb = Number.isFinite(cfg.fullGainDb) ? cfg.fullGainDb : 0;
  const errors = [];

  const fullRes = validateTrack(fullMetrics, { ...cfg, role: 'full', gainDb: fullGainDb });
  for (const e of fullRes.errors) errors.push(`full: ${e}`);

  const calmRes = validateTrack(calmMetrics, { ...cfg, role: 'calm', gainDb: calmGainDb, skipLufsCheck: true });
  for (const e of calmRes.errors) errors.push(`calm: ${e}`);

  let deltaLu = null;
  if (fullRes.effectiveLufs !== null && calmRes.effectiveLufs !== null) {
    deltaLu = Number((calmRes.effectiveLufs - fullRes.effectiveLufs).toFixed(2));
    if (Math.abs(deltaLu - cfg.calmDeltaLu) > cfg.calmDeltaTolerance + 1e-9) {
      errors.push(
        `calm-to-full delta ${deltaLu.toFixed(2)} LU outside ${cfg.calmDeltaLu.toFixed(1)} +/- ${cfg.calmDeltaTolerance.toFixed(1)} LU`
      );
    }
  }

  let sampleDiff = null;
  if (calmMetrics && fullMetrics) {
    if (calmMetrics.sampleRate !== fullMetrics.sampleRate) {
      errors.push(`sample rate mismatch: calm ${calmMetrics.sampleRate} Hz vs full ${fullMetrics.sampleRate} Hz`);
    }
    if (Number.isFinite(calmMetrics.frameCount) && Number.isFinite(fullMetrics.frameCount)) {
      sampleDiff = Math.abs(calmMetrics.frameCount - fullMetrics.frameCount);
      if (sampleDiff > cfg.maxSampleLengthDiff) {
        errors.push(
          `paired sample length mismatch: calm ${calmMetrics.frameCount} vs full ${fullMetrics.frameCount} (diff ${sampleDiff}, max ${cfg.maxSampleLengthDiff})`
        );
      }
    }
  }

  return {
    ok: errors.length === 0,
    errors,
    deltaLu,
    sampleDiff,
    calm: calmRes,
    full: fullRes,
  };
}

// ---------- ffmpeg / ffprobe discovery & audio probing ----------

function canRun(bin) {
  if (!bin) return false;
  const r = spawnSync(bin, ['-version'], { encoding: 'utf8', windowsHide: true });
  return !r.error && r.status === 0;
}

function findWinGetBin(exeName) {
  if (process.platform !== 'win32' || !process.env.LOCALAPPDATA) return null;
  const pkgRoot = path.join(process.env.LOCALAPPDATA, 'Microsoft', 'WinGet', 'Packages');
  if (!fs.existsSync(pkgRoot)) return null;
  for (const entry of fs.readdirSync(pkgRoot, { withFileTypes: true })) {
    if (!entry.isDirectory() || !entry.name.startsWith('Gyan.FFmpeg_')) continue;
    const base = path.join(pkgRoot, entry.name);
    for (const sub of fs.readdirSync(base, { withFileTypes: true })) {
      if (!sub.isDirectory()) continue;
      const cand = path.join(base, sub.name, 'bin', exeName);
      if (fs.existsSync(cand)) return cand;
    }
  }
  return null;
}

function findFfmpegBins() {
  const userPc = path.join(os.homedir(), 'Downloads', 'voidsworn_test', 'ffmpeg', 'bin');
  const ffmpegCands = [
    process.env.FFMPEG,
    process.env.FFMPEG_EXE,
    'ffmpeg',
    path.join(userPc, 'ffmpeg.exe'),
    findWinGetBin('ffmpeg.exe'),
  ].filter(Boolean);
  const ffprobeCands = [
    process.env.FFPROBE,
    process.env.FFPROBE_EXE,
    'ffprobe',
    path.join(userPc, 'ffprobe.exe'),
    findWinGetBin('ffprobe.exe'),
  ].filter(Boolean);
  const ffmpeg = ffmpegCands.find(canRun) || null;
  const ffprobe = ffprobeCands.find(canRun) || null;
  return { ffmpeg, ffprobe };
}

function probeTrack(filePath, bins) {
  if (!fs.existsSync(filePath)) {
    throw new Error(`file not found: ${filePath}`);
  }
  if (!bins.ffmpeg || !bins.ffprobe) {
    throw new Error('ffmpeg and ffprobe are required to probe real audio files (use --selftest for offline unit checks)');
  }
  const infoRes = spawnSync(
    bins.ffprobe,
    ['-v', 'error', '-select_streams', 'a:0', '-show_entries', 'stream=sample_rate,channels', '-of', 'json', filePath],
    { encoding: 'utf8', windowsHide: true }
  );
  if (infoRes.error || infoRes.status !== 0) {
    throw new Error(`ffprobe failed for ${filePath}: ${infoRes.stderr || infoRes.error}`);
  }
  const parsed = JSON.parse(infoRes.stdout);
  const stream = (parsed.streams || [])[0];
  if (!stream) {
    throw new Error(`no audio stream in ${filePath}`);
  }
  const sampleRate = Number.parseInt(stream.sample_rate, 10);
  const channels = Number.parseInt(stream.channels, 10);

  const lufsRes = spawnSync(
    bins.ffmpeg,
    ['-hide_banner', '-nostats', '-i', filePath, '-af', 'ebur128=peak=true', '-f', 'null', '-'],
    { encoding: 'utf8', windowsHide: true, maxBuffer: 32 * 1024 * 1024 }
  );
  if (lufsRes.error || lufsRes.status !== 0) {
    throw new Error(`ffmpeg ebur128 failed for ${filePath}: ${lufsRes.stderr || lufsRes.error}`);
  }
  const loud = parseEbur128Output(lufsRes.stderr);
  if (!loud) {
    throw new Error(`could not parse ebur128 summary for ${filePath}`);
  }

  const pcmRes = spawnSync(
    bins.ffmpeg,
    ['-v', 'error', '-i', filePath, '-f', 'f32le', '-'],
    { windowsHide: true, maxBuffer: 256 * 1024 * 1024 }
  );
  if (pcmRes.error || pcmRes.status !== 0) {
    throw new Error(`ffmpeg pcm decode failed for ${filePath}: ${(pcmRes.stderr || '').toString() || pcmRes.error}`);
  }
  const buf = pcmRes.stdout;
  const alignedByteLen = buf.byteLength - (buf.byteLength % 4);
  const samples = new Float32Array(buf.buffer, buf.byteOffset, alignedByteLen / 4);
  const seam = computeSeamMetrics(samples, sampleRate, channels);
  return {
    file: filePath,
    sampleRate,
    channels,
    integratedLufs: loud.integratedLufs,
    lraLu: loud.lraLu,
    truePeakDbtp: loud.truePeakDbtp,
    frameCount: seam.frameCount,
    sampleStep: seam.sampleStep,
    rmsStepDb: seam.rmsStepDb,
  };
}

// Normalize stem_pairs.json pair entries (legacy [calm, full], flat {calm, full}, or array of pairs).
function normalizeManifestPairs(entry) {
  if (!entry) return [];
  if (Array.isArray(entry)) {
    if (entry.length === 0) return [];
    if (entry.every(x => typeof x === 'string')) {
      return entry.length === 2 ? [{ calm: entry[0], full: entry[1] }] : [];
    }
    const out = [];
    for (const item of entry) {
      out.push(...normalizeManifestPairs(item));
    }
    return out;
  }
  if (typeof entry === 'object' && entry.calm && (entry.full || entry.intense)) {
    return [{ calm: String(entry.calm), full: String(entry.full || entry.intense) }];
  }
  return [];
}

// ---------- selftest (runs cleanly in CI with zero ffmpeg dependency) ----------

function runSelfTest() {
  let count = 0;
  const check = (fn) => { fn(); count++; };

  // 1. parseEbur128Output on realistic ffmpeg summary
  check(() => {
    const sampleStderr = [
      '[Parsed_ebur128_0 @ 000001] t: 39.9 TARGET:-23 LUFS M: -20.8 S: -21.0',
      '  Summary:',
      '',
      '  Integrated loudness:',
      '    I:         -21.0 LUFS',
      '    Threshold: -31.2 LUFS',
      '',
      '  Loudness range:',
      '    LRA:         6.4 LU',
      '    Threshold: -41.2 LUFS',
      '',
      '  True peak:',
      '    Peak:       -1.4 dBFS',
    ].join('\n');
    const parsed = parseEbur128Output(sampleStderr);
    assert.deepEqual(parsed, { integratedLufs: -21.0, lraLu: 6.4, truePeakDbtp: -1.4 });
  });

  // 2. parseEbur128Output handles -inf peak and rejects malformed stderr
  check(() => {
    const silent = 'Summary:\n  Integrated loudness:\n    I: -70.0 LUFS\n  True peak:\n    Peak: -inf dBFS\n';
    const parsed = parseEbur128Output(silent);
    assert.equal(parsed.integratedLufs, -70.0);
    assert.equal(parsed.truePeakDbtp, -Infinity);
    assert.equal(parseEbur128Output('unrelated stderr'), null);
  });

  // 3. computeSeamMetrics on seamless integer-cycle stereo sine wave (zero click, 0 dB RMS step)
  check(() => {
    const sr = 48000;
    const frames = sr; // 1.0 s, 200 Hz => exact 200 cycles
    const ch = 2;
    const buf = new Float32Array(frames * ch);
    for (let i = 0; i < frames; i++) {
      const v = 0.25 * Math.sin((2 * Math.PI * 200 * i) / sr);
      buf[i * 2] = v;
      buf[i * 2 + 1] = v;
    }
    const seam = computeSeamMetrics(buf, sr, ch);
    assert.equal(seam.frameCount, frames);
    assert.ok(seam.sampleStep < 0.01, `expected smooth wrap, got ${seam.sampleStep}`);
    assert.ok(seam.rmsStepDb < 0.05, `expected flat RMS across wrap, got ${seam.rmsStepDb}`);
  });

  // 4. computeSeamMetrics catches hard waveform click discontinuity at loop wrap
  check(() => {
    const sr = 48000;
    const frames = sr;
    const buf = new Float32Array(frames);
    for (let i = 0; i < frames; i++) {
      buf[i] = 0.2 * Math.sin((2 * Math.PI * 100 * i) / sr);
    }
    buf[0] = -0.35;
    buf[frames - 1] = 0.35;
    const seam = computeSeamMetrics(buf, sr, 1);
    assert.ok(seam.sampleStep >= 0.69, `expected click step >= 0.69, got ${seam.sampleStep}`);
    const res = validateTrack({
      integratedLufs: -21.0,
      truePeakDbtp: -1.5,
      ...seam,
    });
    assert.equal(res.ok, false);
    assert.ok(res.errors.some(e => e.includes('loop seam sample step')));
  });

  // 5. computeSeamMetrics catches abrupt RMS loudness step across loop wrap
  check(() => {
    const sr = 48000;
    const frames = sr;
    const buf = new Float32Array(frames);
    for (let i = 0; i < frames; i++) {
      const amp = i < frames / 2 ? 0.4 : 0.05; // ~18 dB drop from head to tail
      buf[i] = amp * Math.sin((2 * Math.PI * 100 * i) / sr);
    }
    const seam = computeSeamMetrics(buf, sr, 1);
    assert.ok(seam.rmsStepDb > 10.0, `expected large RMS jump, got ${seam.rmsStepDb}`);
    const res = validateTrack({
      integratedLufs: -21.0,
      truePeakDbtp: -1.5,
      ...seam,
    });
    assert.equal(res.ok, false);
    assert.ok(res.errors.some(e => e.includes('loop seam RMS step')));
  });

  // 6. validateTrack boundaries: -21.0 +/- 0.5 LUFS and <= -1.0 dBTP
  check(() => {
    const base = { sampleRate: 48000, frameCount: 480000, sampleStep: 0.002, rmsStepDb: 0.2 };
    assert.equal(validateTrack({ ...base, integratedLufs: -21.0, truePeakDbtp: -1.0 }).ok, true);
    assert.equal(validateTrack({ ...base, integratedLufs: -20.5, truePeakDbtp: -1.1 }).ok, true);
    assert.equal(validateTrack({ ...base, integratedLufs: -21.5, truePeakDbtp: -2.0 }).ok, true);

    const tooLoud = validateTrack({ ...base, integratedLufs: -20.4, truePeakDbtp: -1.2 });
    assert.equal(tooLoud.ok, false);
    assert.ok(tooLoud.errors.some(e => e.includes('loudness')));

    const tooQuiet = validateTrack({ ...base, integratedLufs: -21.6, truePeakDbtp: -1.2 });
    assert.equal(tooQuiet.ok, false);
    assert.ok(tooQuiet.errors.some(e => e.includes('loudness')));

    const hotPeak = validateTrack({ ...base, integratedLufs: -21.0, truePeakDbtp: -0.9 });
    assert.equal(hotPeak.ok, false);
    assert.ok(hotPeak.errors.some(e => e.includes('true peak')));
  });

  // 7. validatePair passing case (-21.0 LUFS full, -23.5 LUFS calm => -2.5 LU delta, exact sample parity)
  check(() => {
    const calm = { integratedLufs: -23.5, truePeakDbtp: -2.2, sampleRate: 48000, frameCount: 1920000, sampleStep: 0.003, rmsStepDb: 0.4 };
    const full = { integratedLufs: -21.0, truePeakDbtp: -1.1, sampleRate: 48000, frameCount: 1920000, sampleStep: 0.004, rmsStepDb: 0.5 };
    const res = validatePair(calm, full);
    assert.equal(res.ok, true, res.errors.join('; '));
    assert.equal(res.deltaLu, -2.5);
    assert.equal(res.sampleDiff, 0);
  });

  // 8. validatePair rejects wrong calm delta (-1.5 LU and -3.5 LU)
  check(() => {
    const full = { integratedLufs: -21.0, truePeakDbtp: -1.2, sampleRate: 48000, frameCount: 960000, sampleStep: 0.002, rmsStepDb: 0.3 };
    const tooClose = validatePair({ ...full, integratedLufs: -22.5 }, full);
    assert.equal(tooClose.ok, false);
    assert.ok(tooClose.errors.some(e => e.includes('calm-to-full delta')));

    const tooFar = validatePair({ ...full, integratedLufs: -24.5 }, full);
    assert.equal(tooFar.ok, false);
    assert.ok(tooFar.errors.some(e => e.includes('calm-to-full delta')));
  });

  // 9. validatePair rejects even a 1-sample length mismatch or sample-rate mismatch
  check(() => {
    const calm = { integratedLufs: -23.5, truePeakDbtp: -2.0, sampleRate: 48000, frameCount: 960000, sampleStep: 0.002, rmsStepDb: 0.2 };
    const full = { integratedLufs: -21.0, truePeakDbtp: -1.2, sampleRate: 48000, frameCount: 960001, sampleStep: 0.002, rmsStepDb: 0.2 };
    const lenMismatch = validatePair(calm, full);
    assert.equal(lenMismatch.ok, false);
    assert.equal(lenMismatch.sampleDiff, 1);
    assert.ok(lenMismatch.errors.some(e => e.includes('paired sample length mismatch')));

    const rateMismatch = validatePair({ ...calm, sampleRate: 44100 }, { ...full, frameCount: 960000 });
    assert.equal(rateMismatch.ok, false);
    assert.ok(rateMismatch.errors.some(e => e.includes('sample rate mismatch')));
  });

  // 10. normalizeManifestPairs handles legacy arrays, flat {calm, full} dicts, and arrays of pairs
  check(() => {
    assert.deepEqual(normalizeManifestPairs(['a_calm', 'a_full']), [{ calm: 'a_calm', full: 'a_full' }]);
    assert.deepEqual(normalizeManifestPairs({ calm: 'b_calm', full: 'b_full' }), [{ calm: 'b_calm', full: 'b_full' }]);
    assert.deepEqual(
      normalizeManifestPairs([
        { calm: 'a_calm', full: 'a_full' },
        { calm: 'b_calm', full: 'b_full' },
      ]),
      [
        { calm: 'a_calm', full: 'a_full' },
        { calm: 'b_calm', full: 'b_full' },
      ]
    );
  });

  console.log(`PASS music_loudness selftest (${count} checks)`);
}

// ---------- CLI ----------

function printUsage() {
  console.log([
    'Usage:',
    '  node contrib/opus/tools/music_loudness.js --selftest',
    '  node contrib/opus/tools/music_loudness.js <single.ogg> [--gain-db N] [--json]',
    '  node contrib/opus/tools/music_loudness.js --pair <calm.ogg> <full.ogg> [--json]',
    '  node contrib/opus/tools/music_loudness.js --manifest [godot/music/stem_pairs.json] [--apply-gain] [--json]',
  ].join('\n'));
}

function main(argv) {
  const args = argv.slice(2);
  if (args.length === 0 || args.includes('--help') || args.includes('-h')) {
    printUsage();
    return;
  }
  if (args.includes('--selftest')) {
    runSelfTest();
    return;
  }

  const asJson = args.includes('--json');
  const applyGain = args.includes('--apply-gain');
  const gainIdx = args.indexOf('--gain-db');
  const gainDb = gainIdx >= 0 && args[gainIdx + 1] !== undefined ? Number.parseFloat(args[gainIdx + 1]) : 0;

  const bins = findFfmpegBins();

  if (args.includes('--pair')) {
    const idx = args.indexOf('--pair');
    const calmPath = args[idx + 1];
    const fullPath = args[idx + 2];
    if (!calmPath || !fullPath) {
      console.error('FAIL: --pair requires <calm.ogg> <full.ogg>');
      process.exitCode = 1;
      return;
    }
    const calmMetrics = probeTrack(calmPath, bins);
    const fullMetrics = probeTrack(fullPath, bins);
    const res = validatePair(calmMetrics, fullMetrics);
    if (asJson) {
      console.log(JSON.stringify({ mode: 'pair', calm: calmMetrics, full: fullMetrics, result: res }, null, 2));
    } else {
      console.log(
        `${res.ok ? 'PASS' : 'FAIL'} pair ${path.basename(calmPath)} + ${path.basename(fullPath)} ` +
        `(full ${fullMetrics.integratedLufs.toFixed(2)} LUFS, calm ${calmMetrics.integratedLufs.toFixed(2)} LUFS, ` +
        `delta ${res.deltaLu} LU, peak ${calmMetrics.truePeakDbtp.toFixed(2)}/${fullMetrics.truePeakDbtp.toFixed(2)} dBTP, ` +
        `frames ${calmMetrics.frameCount}/${fullMetrics.frameCount})`
      );
      for (const e of res.errors) console.error('  - ' + e);
    }
    if (!res.ok) process.exitCode = 1;
    return;
  }

  if (args.includes('--manifest')) {
    const idx = args.indexOf('--manifest');
    const nextArg = args[idx + 1];
    const manifestPath = nextArg && !nextArg.startsWith('--')
      ? nextArg
      : path.resolve(__dirname, '..', '..', '..', 'godot', 'music', 'stem_pairs.json');
    const data = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));
    const tracksDir = path.join(path.dirname(manifestPath), 'tracks');
    const tracks = data.tracks || {};
    const report = [];
    let failed = 0;

    for (const [key, entry] of Object.entries(data.pairs || {})) {
      const pairs = normalizeManifestPairs(entry);
      for (let i = 0; i < pairs.length; i++) {
        const p = pairs[i];
        const cMeta = tracks[p.calm];
        const fMeta = tracks[p.full];
        if (!cMeta || !fMeta) {
          failed++;
          report.push({ key, index: i, ok: false, errors: [`missing track metadata for ${p.calm}/${p.full}`] });
          continue;
        }
        const calmMetrics = probeTrack(path.join(tracksDir, cMeta.file), bins);
        const fullMetrics = probeTrack(path.join(tracksDir, fMeta.file), bins);
        const res = validatePair(calmMetrics, fullMetrics, {
          calmGainDb: applyGain ? Number(cMeta.gain_db || 0) : 0,
          fullGainDb: applyGain ? Number(fMeta.gain_db || 0) : 0,
        });
        if (!res.ok) failed++;
        report.push({ key, index: i, calm: p.calm, full: p.full, ...res });
      }
    }

    if (asJson) {
      console.log(JSON.stringify({ mode: 'manifest', manifest: manifestPath, failed, report }, null, 2));
    } else {
      for (const r of report) {
        console.log(`${r.ok ? 'PASS' : 'FAIL'} ${r.key}[${r.index}] (${r.calm} + ${r.full}) delta=${r.deltaLu} LU sampleDiff=${r.sampleDiff}`);
        for (const e of r.errors) console.error('  - ' + e);
      }
      console.log(`Manifest check: ${report.length - failed}/${report.length} pairs passed`);
    }
    if (failed > 0) process.exitCode = 1;
    return;
  }

  const fileArg = args.find(a => !a.startsWith('--'));
  if (!fileArg) {
    printUsage();
    process.exitCode = 1;
    return;
  }
  const metrics = probeTrack(fileArg, bins);
  const res = validateTrack(metrics, { role: 'single', gainDb });
  if (asJson) {
    console.log(JSON.stringify({ mode: 'single', track: metrics, result: res }, null, 2));
  } else {
    console.log(
      `${res.ok ? 'PASS' : 'FAIL'} ${path.basename(fileArg)} ` +
      `(${res.effectiveLufs} LUFS, peak ${res.effectivePeakDbtp} dBTP, ` +
      `seam step ${metrics.sampleStep}, rms ${metrics.rmsStepDb} dB, frames ${metrics.frameCount})`
    );
    for (const e of res.errors) console.error('  - ' + e);
  }
  if (!res.ok) process.exitCode = 1;
}

if (require.main === module) {
  main(process.argv);
}

module.exports = {
  DEFAULTS,
  parseEbur128Output,
  computeSeamMetrics,
  validateTrack,
  validatePair,
  normalizeManifestPairs,
  findFfmpegBins,
  probeTrack,
};
