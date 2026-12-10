#!/usr/bin/env node
'use strict';
// Issue 3563 (Workstream 1): Anti-Stub VFX CI Lint.
// Prevents low-effort VFX stubs (cpu-smoke, placeholder manifests, CPU-only renderer bakes,
// tiny <= 256x256 / < 128px-tile sheets, < 16-sample bakes, and < 5.0% empty-tile flipbooks)
// from ever entering godot/fx/atlases/ again.
//
// Strict burn-down discipline:
//   - Only exact pre-existing legacy stubs pinned by SHA-256 in vfx_legacy_stub_allowlist.json
//     (tagged with #3562 or #3563) are waived.
//   - Any new stub, modified stub (SHA-256 mismatch), deleted allowlisted asset, or upgraded
//     passing asset still listed in the allowlist hard-fails with exit code 1.
//   - Per-event/per-record resolution (Artoo review on #3563): an event override such as
//     "mode": "optix-full" overrides root fallback "mode": "cpu-smoke"; simulation solver
//     (e.g. Mantaflow CPU) is kept separate from final Cycles renderer/backend.
//
// Usage:
//   node contrib/opus/tools/vfx_bake_quality_lint.js [--root <dir>] [--allowlist <file|none>] [--baseline <file>]

const { execFileSync } = require('node:child_process');
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const zlib = require('node:zlib');
const { pinIsHead } = require('./ci_diff_base');

const DEFAULT_ROOT = path.resolve(__dirname, '../../..');
const ALLOWLIST_REL = 'contrib/opus/tools/vfx_legacy_stub_allowlist.json';
const DEFAULT_ALLOWLIST = path.join(__dirname, 'vfx_legacy_stub_allowlist.json');
const ATLASES_REL = 'godot/fx/atlases';

const MIN_TILE_PX = 128;
const MIN_SHEET_PX = 512; // 4x4 grid * 128px tile = 512px (rejects <= 256x256 / 64px-tile stubs)
const MIN_RESOLUTION = 128;
const MIN_CYCLES_SAMPLES = 16;
const MIN_COVERAGE_PCT = 5.0;
const MIN_ACTIVE_TILE_PCT = 1.0;
const MIN_ACTIVE_TILE_RATIO = 0.5; // >= 8 of 16 tiles on a 4x4 sheet (allows lead-in/fade blanks)
const ALPHA_THRESHOLD = 16;
const RGB_THRESHOLD = 12;
const OPAQUE_ALPHA_FLOOR = 250;

const MANIFEST_NAME_RE = /^(?:bake\.json|bake_manifest(?:_[^/]+)?\.json|.*(?:[._])manifest\.json|registry\.json)$/i;
const AUX_PNG_RE = /(?:_flow|_normal|_thickness|_roughness|_mask|_depth|_height|_ao|_orm)\.png$/i;
const PREVIEW_PNG_RE = /^preview_.*\.png$/i;
const SURFACE_PNG_RE = /_surface\.png$/i;

const FORBIDDEN_MODE_RE = /^(?:cpu[-_]?smoke|placeholder|stub|dummy)$/i;
const FORBIDDEN_MODE_SUBSTR_RE = /cpu[-_]?smoke/i;
const FORBIDDEN_STATUS_RE = /(?:placeholder|stub|dummy|cpu[-_]?smoke|todo)/i;
const CPU_TOKEN_RE = /^cpu$/i;

const INHERITED_KEYS = ['mode', 'status', 'backend', 'render_backend', 'cycles_device', 'render_device', 'device'];
const RENDERER_KEYS = ['backend', 'render_backend', 'cycles_device', 'render_device', 'device'];
const TILE_KEYS = ['tile_px', 'tile', 'render_tile', 'packed_cell', 'cell'];
const SAMPLE_KEYS = ['cycles_samples', 'samples'];

function toPosix(p) {
  return String(p).replace(/\\/g, '/');
}

function isPlainObject(v) {
  return Boolean(v) && typeof v === 'object' && !Array.isArray(v);
}

function canonicalJson(value) {
  if (value === null || typeof value !== 'object') return JSON.stringify(value);
  if (Array.isArray(value)) return '[' + value.map(canonicalJson).join(',') + ']';
  const keys = Object.keys(value).sort();
  return '{' + keys.map(k => JSON.stringify(k) + ':' + canonicalJson(value[k])).join(',') + '}';
}

function sha256Buffer(buf) {
  return crypto.createHash('sha256').update(buf).digest('hex');
}

function sha256Canonical(obj) {
  return crypto.createHash('sha256').update(canonicalJson(obj), 'utf8').digest('hex');
}

function walkFiles(dir, out = []) {
  const entries = fs.readdirSync(dir, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name));
  for (const entry of entries) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) walkFiles(full, out);
    else if (entry.isFile()) out.push(full);
  }
  return out;
}

// ---------- Pure Node zlib PNG decoder (zero external npm deps) ----------

function paethPredictor(a, b, c) {
  const p = a + b - c;
  const pa = Math.abs(p - a);
  const pb = Math.abs(p - b);
  const pc = Math.abs(p - c);
  if (pa <= pb && pa <= pc) return a;
  if (pb <= pc) return b;
  return c;
}

function decodePng(buf) {
  const PNG_SIG = '89504e470d0a1a0a';
  if (!Buffer.isBuffer(buf) || buf.length < 33 || buf.subarray(0, 8).toString('hex') !== PNG_SIG) {
    throw new Error('not a valid PNG file (bad signature)');
  }
  let off = 8;
  let width = 0;
  let height = 0;
  let bitDepth = 0;
  let colorType = 0;
  let compression = 0;
  let filterMethod = 0;
  let interlace = 0;
  let sawIhdr = false;
  let sawIend = false;
  let palette = null;
  let trns = null;
  const idatChunks = [];

  while (off + 8 <= buf.length) {
    const len = buf.readUInt32BE(off);
    const type = buf.toString('ascii', off + 4, off + 8);
    const dataStart = off + 8;
    const dataEnd = dataStart + len;
    if (dataEnd + 4 > buf.length) {
      throw new Error(`truncated PNG chunk ${type} at offset ${off}`);
    }
    const data = buf.subarray(dataStart, dataEnd);
    off = dataEnd + 4; // skip 4-byte CRC

    if (type === 'IHDR') {
      if (len < 13) throw new Error('truncated IHDR chunk');
      width = data.readUInt32BE(0);
      height = data.readUInt32BE(4);
      bitDepth = data[8];
      colorType = data[9];
      compression = data[10];
      filterMethod = data[11];
      interlace = data[12];
      sawIhdr = true;
    } else if (type === 'PLTE') {
      palette = data;
    } else if (type === 'tRNS') {
      trns = data;
    } else if (type === 'IDAT') {
      idatChunks.push(data);
    } else if (type === 'IEND') {
      sawIend = true;
      break;
    }
  }

  if (!sawIhdr) throw new Error('PNG missing IHDR chunk');
  if (!sawIend) throw new Error('PNG missing IEND chunk');
  if (width <= 0 || height <= 0) throw new Error(`invalid PNG dimensions ${width}x${height}`);
  if (compression !== 0 || filterMethod !== 0) {
    throw new Error(`unsupported PNG compression=${compression} filter=${filterMethod}`);
  }
  if (interlace !== 0) throw new Error('interlaced PNG is not supported');

  const channelsMap = { 0: 1, 2: 3, 3: 1, 4: 2, 6: 4 };
  const channels = channelsMap[colorType];
  if (!channels) throw new Error(`unsupported PNG colorType=${colorType}`);
  if (bitDepth !== 8 && bitDepth !== 16) {
    throw new Error(`unsupported PNG bitDepth=${bitDepth} (expected 8 or 16)`);
  }
  if (colorType === 3 && !palette) {
    throw new Error('indexed PNG missing PLTE chunk');
  }
  if (trns && colorType === 0 && trns.length < 2) {
    throw new Error(`invalid PNG tRNS chunk length ${trns.length} for grayscale image (expected >= 2)`);
  }
  if (trns && colorType === 2 && trns.length < 6) {
    throw new Error(`invalid PNG tRNS chunk length ${trns.length} for RGB image (expected >= 6)`);
  }

  const bytesPerSample = bitDepth / 8;
  const bpp = channels * bytesPerSample;
  const stride = width * bpp;
  const raw = zlib.inflateSync(Buffer.concat(idatChunks));
  const expectedRawLen = height * (stride + 1);
  if (raw.length < expectedRawLen) {
    throw new Error(`decompressed PNG data too short (${raw.length} < ${expectedRawLen})`);
  }

  const recon = Buffer.allocUnsafe(height * stride);
  for (let y = 0; y < height; y++) {
    const filter = raw[y * (stride + 1)];
    const src = y * (stride + 1) + 1;
    const dst = y * stride;
    if (filter === 0) {
      raw.copy(recon, dst, src, src + stride);
    } else if (filter === 1) {
      for (let x = 0; x < stride; x++) {
        const a = x >= bpp ? recon[dst + x - bpp] : 0;
        recon[dst + x] = (raw[src + x] + a) & 255;
      }
    } else if (filter === 2) {
      for (let x = 0; x < stride; x++) {
        const b = y > 0 ? recon[dst - stride + x] : 0;
        recon[dst + x] = (raw[src + x] + b) & 255;
      }
    } else if (filter === 3) {
      for (let x = 0; x < stride; x++) {
        const a = x >= bpp ? recon[dst + x - bpp] : 0;
        const b = y > 0 ? recon[dst - stride + x] : 0;
        recon[dst + x] = (raw[src + x] + ((a + b) >> 1)) & 255;
      }
    } else if (filter === 4) {
      for (let x = 0; x < stride; x++) {
        const a = x >= bpp ? recon[dst + x - bpp] : 0;
        const b = y > 0 ? recon[dst - stride + x] : 0;
        const c = (x >= bpp && y > 0) ? recon[dst - stride + x - bpp] : 0;
        recon[dst + x] = (raw[src + x] + paethPredictor(a, b, c)) & 255;
      }
    } else {
      throw new Error(`invalid PNG scanline filter ${filter} on row ${y}`);
    }
  }

  return { width, height, bitDepth, colorType, channels, bytesPerSample, data: recon, palette, trns };
}

function classifyPng(relPath) {
  const base = path.posix.basename(toPosix(relPath));
  if (AUX_PNG_RE.test(base)) return 'aux';
  if (PREVIEW_PNG_RE.test(base)) return 'preview';
  if (SURFACE_PNG_RE.test(base)) return 'surface';
  return 'flipbook';
}

function measurePngCoverage(png, forceRgbMode = false) {
  const { width, height, colorType, channels, bytesPerSample, data, palette, trns } = png;
  const total = width * height;
  const step = channels * bytesPerSample;
  const hasAlphaChannel =
    colorType === 4 ||
    colorType === 6 ||
    ((colorType === 0 || colorType === 2 || colorType === 3) && Boolean(trns));
  const trnsGray = (trns && colorType === 0) ? trns.readUInt16BE(0) : -1;
  const trnsR = (trns && colorType === 2) ? trns.readUInt16BE(0) : -1;
  const trnsG = (trns && colorType === 2) ? trns.readUInt16BE(2) : -1;
  const trnsB = (trns && colorType === 2) ? trns.readUInt16BE(4) : -1;

  // Pass 1: find alpha range and accumulate both alpha and RGB counts in one pass
  // so opaque-alpha additive sheets (minAlpha >= 250) cleanly fall back to RGB without re-scanning.
  let minAlpha = 255;
  let maxAlpha = 0;
  let alphaActive = 0;
  let rgbActive = 0;

  const canGrid = !forceRgbMode && width % 4 === 0 && height % 4 === 0;
  const tileW = canGrid ? width / 4 : width;
  const tileH = canGrid ? height / 4 : height;
  const tilePixels = tileW * tileH;
  const alphaTileCounts = canGrid ? new Int32Array(16) : null;
  const rgbTileCounts = canGrid ? new Int32Array(16) : null;

  for (let y = 0; y < height; y++) {
    const ty = canGrid ? ((y / tileH) | 0) * 4 : 0;
    const rowOff = y * width * step;
    for (let x = 0; x < width; x++) {
      const i = rowOff + x * step;
      let r = 0;
      let g = 0;
      let b = 0;
      let a = 255;
      if (colorType === 6) {
        r = data[i];
        g = data[i + bytesPerSample];
        b = data[i + 2 * bytesPerSample];
        a = data[i + 3 * bytesPerSample];
      } else if (colorType === 2) {
        r = data[i];
        g = data[i + bytesPerSample];
        b = data[i + 2 * bytesPerSample];
        if (trns) {
          const rawR = bytesPerSample === 2 ? data.readUInt16BE(i) : r;
          const rawG = bytesPerSample === 2 ? data.readUInt16BE(i + 2) : g;
          const rawB = bytesPerSample === 2 ? data.readUInt16BE(i + 4) : b;
          if (rawR === trnsR && rawG === trnsG && rawB === trnsB) a = 0;
        }
      } else if (colorType === 4) {
        r = g = b = data[i];
        a = data[i + bytesPerSample];
      } else if (colorType === 0) {
        r = g = b = data[i];
        if (trns) {
          const rawGray = bytesPerSample === 2 ? data.readUInt16BE(i) : r;
          if (rawGray === trnsGray) a = 0;
        }
      } else if (colorType === 3) {
        const idx = data[i];
        const pOff = idx * 3;
        r = pOff + 2 < palette.length ? palette[pOff] : 0;
        g = pOff + 2 < palette.length ? palette[pOff + 1] : 0;
        b = pOff + 2 < palette.length ? palette[pOff + 2] : 0;
        a = (trns && idx < trns.length) ? trns[idx] : 255;
      }

      if (a < minAlpha) minAlpha = a;
      if (a > maxAlpha) maxAlpha = a;

      const tileIdx = canGrid ? ty + ((x / tileW) | 0) : 0;
      if (a > ALPHA_THRESHOLD) {
        alphaActive++;
        if (canGrid) alphaTileCounts[tileIdx]++;
      }
      if (r > RGB_THRESHOLD || g > RGB_THRESHOLD || b > RGB_THRESHOLD) {
        rgbActive++;
        if (canGrid) rgbTileCounts[tileIdx]++;
      }
    }
  }

  const useAlpha = !forceRgbMode && hasAlphaChannel && minAlpha < OPAQUE_ALPHA_FLOOR;
  const active = useAlpha ? alphaActive : rgbActive;
  const tileCounts = useAlpha ? alphaTileCounts : rgbTileCounts;
  const meanPct = (active / total) * 100;
  let peakTilePct = meanPct;
  let nonemptyTiles = meanPct >= 0.5 ? 1 : 0;
  let activeTiles = meanPct >= MIN_ACTIVE_TILE_PCT ? 1 : 0;
  const totalTiles = canGrid ? 16 : 1;
  if (canGrid && tileCounts) {
    peakTilePct = 0;
    nonemptyTiles = 0;
    activeTiles = 0;
    for (let t = 0; t < 16; t++) {
      const pct = (tileCounts[t] / tilePixels) * 100;
      if (pct > peakTilePct) peakTilePct = pct;
      if (pct >= 0.5) nonemptyTiles++;
      if (pct >= MIN_ACTIVE_TILE_PCT) activeTiles++;
    }
  }

  return {
    width,
    height,
    colorType,
    bitDepth: png.bitDepth,
    mode: useAlpha ? 'alpha' : 'rgb',
    canGrid,
    totalTiles,
    minAlpha,
    maxAlpha,
    meanPct,
    peakTilePct,
    nonemptyTiles,
    activeTiles,
  };
}

function analyzePngBuffer(relPath, buf) {
  const role = classifyPng(relPath);
  if (role === 'aux' || role === 'preview') {
    return { skipped: true, role, relPath };
  }
  const sha256 = sha256Buffer(buf);
  let png;
  try {
    png = decodePng(buf);
  } catch (err) {
    return {
      skipped: false,
      role,
      id: toPosix(relPath),
      relPath: toPosix(relPath),
      kind: 'png',
      sha256,
      violations: [`PNG decode error: ${err.message}`],
      metrics: null,
    };
  }

  const metrics = measurePngCoverage(png, role === 'surface');
  const violations = [];
  const minSide = Math.min(metrics.width, metrics.height);
  if (minSide < MIN_SHEET_PX) {
    if (role === 'flipbook') {
      const tilePx = Math.floor(minSide / 4);
      violations.push(`tiny sheet ${metrics.width}x${metrics.height} (${tilePx}px tiles on 4x4 < ${MIN_TILE_PX}px min)`);
    } else {
      violations.push(`tiny surface texture ${metrics.width}x${metrics.height} (< ${MIN_SHEET_PX}px min)`);
    }
  }
  if (metrics.meanPct < MIN_COVERAGE_PCT || metrics.peakTilePct < MIN_COVERAGE_PCT) {
    violations.push(
      `low coverage mean=${metrics.meanPct.toFixed(2)}% peak_tile=${metrics.peakTilePct.toFixed(2)}% ` +
      `(${metrics.mode}) < ${MIN_COVERAGE_PCT.toFixed(1)}% min`
    );
  }
  if (role === 'flipbook') {
    if (!metrics.canGrid) {
      violations.push(
        `unsupported flipbook grid dimensions ${metrics.width}x${metrics.height} (must be divisible by 4x4 grid)`
      );
    } else {
      const minActive = Math.max(2, Math.ceil(metrics.totalTiles * MIN_ACTIVE_TILE_RATIO));
      if (metrics.activeTiles < minActive) {
        violations.push(
          `sparse flipbook active_tiles=${metrics.activeTiles}/${metrics.totalTiles} ` +
          `(< ${minActive} min at >=${MIN_ACTIVE_TILE_PCT.toFixed(1)}% tile fill)`
        );
      }
    }
  }

  return {
    skipped: false,
    role,
    id: toPosix(relPath),
    relPath: toPosix(relPath),
    kind: 'png',
    sha256,
    violations,
    metrics,
  };
}

// ---------- Manifest analyzer (per-event / per-record resolution) ----------

function isForbiddenMode(val) {
  if (typeof val !== 'string') return false;
  const s = val.trim();
  return FORBIDDEN_MODE_RE.test(s) || FORBIDDEN_MODE_SUBSTR_RE.test(s);
}

function isForbiddenStatus(val) {
  if (typeof val !== 'string') return false;
  return FORBIDDEN_STATUS_RE.test(val.trim());
}

function isCpuRendererValue(val) {
  if (typeof val === 'string') return CPU_TOKEN_RE.test(val.trim());
  if (Array.isArray(val) && val.length > 0) {
    return val.every(item => typeof item === 'string' && CPU_TOKEN_RE.test(item.trim()));
  }
  return false;
}

function isGpuRendererValue(val) {
  if (typeof val === 'string') {
    const s = val.trim();
    return Boolean(s) && !CPU_TOKEN_RE.test(s);
  }
  if (Array.isArray(val) && val.length > 0) {
    return val.some(item => typeof item === 'string' && item.trim() && !CPU_TOKEN_RE.test(item.trim()));
  }
  return false;
}

function hasExplicitGpuOverride(obj) {
  if (!isPlainObject(obj)) return false;
  for (const k of RENDERER_KEYS) {
    if (k in obj && isGpuRendererValue(obj[k])) return true;
  }
  if (typeof obj.mode === 'string' && /\b(?:optix|cuda|gpu|hip)\b/i.test(obj.mode)) return true;
  return false;
}

function pickInherited(obj) {
  const out = {};
  if (!isPlainObject(obj)) return out;
  for (const k of INHERITED_KEYS) {
    if (obj[k] !== undefined) out[k] = obj[k];
  }
  return out;
}

function resolveWithFallback(entryObj, fallback) {
  const resolved = {};
  const inheritedFrom = {};
  const explicitGpu = hasExplicitGpuOverride(entryObj);

  for (const k of INHERITED_KEYS) {
    if (isPlainObject(entryObj) && entryObj[k] !== undefined) {
      resolved[k] = entryObj[k];
    } else if (fallback && fallback[k] !== undefined) {
      // Do not inherit a root CPU renderer if the entry explicitly specifies a GPU renderer/mode.
      if (RENDERER_KEYS.includes(k) && explicitGpu) continue;
      resolved[k] = fallback[k];
      inheritedFrom[k] = true;
    }
  }
  return { resolved, inheritedFrom };
}

function inspectObjectFields(obj, fallback, prefix = '') {
  const violations = [];
  const tag = prefix ? `${prefix}.` : '';
  const malformed = !isPlainObject(obj);
  if (malformed) {
    const got = obj === null ? 'null' : Array.isArray(obj) ? 'array' : typeof obj;
    violations.push(`${prefix ? `${prefix}: ` : ''}malformed entry (expected JSON object, got ${got})`);
  }
  const target = malformed ? {} : obj;
  const { resolved, inheritedFrom } = resolveWithFallback(target, fallback);

  if (resolved.mode !== undefined && isForbiddenMode(resolved.mode)) {
    const note = inheritedFrom.mode ? ' (inherited from root)' : '';
    violations.push(`${tag}mode="${resolved.mode}" forbidden${note}`);
  }
  if (resolved.status !== undefined && isForbiddenStatus(resolved.status)) {
    const note = inheritedFrom.status ? ' (inherited from root)' : '';
    violations.push(`${tag}status="${resolved.status}" forbidden${note}`);
  }

  // Only inspect explicit final-renderer fields; NEVER simulation.solver / simulation.method.
  const explicitGpu = hasExplicitGpuOverride(target);
  for (const key of RENDERER_KEYS) {
    if (resolved[key] === undefined) continue;
    if (explicitGpu && inheritedFrom[key]) continue;
    if (isCpuRendererValue(resolved[key])) {
      const note = inheritedFrom[key] ? ' (inherited from root)' : '';
      violations.push(`${tag}${key}=${JSON.stringify(resolved[key])} forbidden CPU renderer${note}`);
    }
  }

  for (const key of TILE_KEYS) {
    const val = target[key];
    if (typeof val === 'number' && Number.isFinite(val) && val < MIN_TILE_PX) {
      violations.push(`${tag}${key}=${val} < ${MIN_TILE_PX} min`);
    }
  }

  if (typeof target.resolution === 'number' && Number.isFinite(target.resolution) && target.resolution < MIN_RESOLUTION) {
    violations.push(`${tag}resolution=${target.resolution} < ${MIN_RESOLUTION} min`);
  }

  for (const key of SAMPLE_KEYS) {
    const val = target[key];
    if (typeof val === 'number' && Number.isFinite(val) && val < MIN_CYCLES_SAMPLES) {
      violations.push(`${tag}${key}=${val} < ${MIN_CYCLES_SAMPLES} min`);
    }
  }

  if (typeof target.pixels === 'number' && Number.isFinite(target.pixels) && target.pixels < MIN_SHEET_PX) {
    violations.push(`${tag}pixels=${target.pixels} < ${MIN_SHEET_PX} min`);
  }

  return violations;
}

function recordKeyFor(rec, index, baseCounts, usedKeys) {
  let base = '';
  if (isPlainObject(rec)) {
    base = String(rec.kind || rec.name || rec.variant || rec.id || '').trim();
    if (base && rec.seed !== undefined && (baseCounts.get(base) || 0) > 1) {
      base = `${base}_s${rec.seed}`;
    }
  }
  if (!base) base = `record_${index}`;
  let key = base;
  let suffix = 2;
  while (usedKeys.has(key)) {
    key = `${base}_${suffix++}`;
  }
  usedKeys.add(key);
  return key;
}

function findSiblingAssetMeta(doc, recKey) {
  const containers = [doc, doc.atlases, doc.flipbooks, doc.surfaces, doc.assets, doc.variants];
  for (const c of containers) {
    if (isPlainObject(c) && isPlainObject(c[recKey]) && c[recKey] !== doc.source && c[recKey] !== doc.bake) {
      return c[recKey];
    }
  }
  return null;
}

function analyzeManifestText(relPath, rawText) {
  const posixPath = toPosix(relPath);
  let doc;
  try {
    doc = JSON.parse(rawText);
  } catch (err) {
    return [{
      id: posixPath,
      relPath: posixPath,
      kind: 'manifest',
      sha256: sha256Buffer(Buffer.from(rawText, 'utf8')),
      violations: [`invalid JSON: ${err.message}`],
    }];
  }
  if (!isPlainObject(doc)) {
    return [{
      id: posixPath,
      relPath: posixPath,
      kind: 'manifest',
      sha256: sha256Canonical(doc),
      violations: ['manifest root must be a JSON object'],
    }];
  }

  const units = [];
  const rootFallback = pickInherited(doc);

  // Validate ALL declared collections before dispatch so a valid events or source.records
  // collection can never mask a malformed sibling collection or bad owner/root fields.
  const hasEventsKey = doc.events !== undefined;
  const validEvents = hasEventsKey && isPlainObject(doc.events) && Object.keys(doc.events).length > 0;
  const hasSourceRecordsKey = isPlainObject(doc.source) && doc.source.records !== undefined;
  const validSourceRecords = hasSourceRecordsKey && (
    (Array.isArray(doc.source.records) && doc.source.records.length > 0) ||
    (isPlainObject(doc.source.records) && Object.keys(doc.source.records).length > 0)
  );
  const hasBakeRecordsKey = isPlainObject(doc.bake) && doc.bake.records !== undefined;
  const validBakeRecords = hasBakeRecordsKey && (
    (Array.isArray(doc.bake.records) && doc.bake.records.length > 0) ||
    (isPlainObject(doc.bake.records) && Object.keys(doc.bake.records).length > 0)
  );

  const malformedCollections = [];
  if (hasEventsKey && !validEvents) {
    const got = doc.events === null ? 'null' : Array.isArray(doc.events) ? 'array' : (isPlainObject(doc.events) ? 'empty object' : typeof doc.events);
    malformedCollections.push(`events: malformed events collection (expected non-empty JSON object, got ${got})`);
  }
  if (hasSourceRecordsKey && !validSourceRecords) {
    const raw = doc.source.records;
    const got = raw === null ? 'null' : Array.isArray(raw) ? 'empty array' : (isPlainObject(raw) ? 'empty object' : typeof raw);
    malformedCollections.push(`source.records: malformed records collection (expected non-empty array or JSON object, got ${got})`);
  }
  if (hasBakeRecordsKey && !validBakeRecords) {
    const raw = doc.bake.records;
    const got = raw === null ? 'null' : Array.isArray(raw) ? 'empty array' : (isPlainObject(raw) ? 'empty object' : typeof raw);
    malformedCollections.push(`bake.records: malformed records collection (expected non-empty array or JSON object, got ${got})`);
  }

  if (malformedCollections.length > 0) {
    const violations = [
      ...malformedCollections,
      ...inspectObjectFields(doc, {}),
    ];
    if (isPlainObject(doc.source)) {
      for (const v of inspectObjectFields(doc.source, rootFallback, 'source')) violations.push(v);
    }
    if (isPlainObject(doc.bake)) {
      for (const v of inspectObjectFields(doc.bake, rootFallback, 'bake')) violations.push(v);
    }
    const nestedContainers = ['assets', 'atlases', 'flipbooks', 'surfaces', 'variants', 'sets'];
    for (const containerKey of nestedContainers) {
      const container = doc[containerKey];
      if (!isPlainObject(container)) continue;
      for (const childKey of Object.keys(container).sort()) {
        for (const v of inspectObjectFields(container[childKey], {}, `${containerKey}.${childKey}`)) {
          violations.push(v);
        }
      }
    }
    units.push({
      id: posixPath,
      relPath: posixPath,
      kind: 'manifest',
      sha256: sha256Canonical({ id: posixPath, doc }),
      violations,
    });
    return units;
  }

  // Case 1: Event registry (e.g. godot/fx/atlases/layer_pilots/registry.json)
  // Resolve mode/status/renderer per live event (event override wins over root fallback).
  if (validEvents) {
    for (const eventKey of Object.keys(doc.events).sort()) {
      const eventObj = doc.events[eventKey];
      const id = `${posixPath}#${eventKey}`;
      const violations = inspectObjectFields(eventObj, rootFallback);
      const { resolved, inheritedFrom } = resolveWithFallback(eventObj, rootFallback);
      const appliedInherited = {};
      for (const k of Object.keys(inheritedFrom)) appliedInherited[k] = resolved[k];

      if (isPlainObject(eventObj) && eventObj.maps !== undefined) {
        if (!isPlainObject(eventObj.maps)) {
          violations.push('maps: malformed maps container (expected JSON object)');
        } else {
          for (const mapKey of Object.keys(eventObj.maps).sort()) {
            const mapObj = eventObj.maps[mapKey];
            const mapViolations = inspectObjectFields(mapObj, {}, `maps.${mapKey}`);
            for (const v of mapViolations) violations.push(v);
          }
        }
      }

      units.push({
        id,
        relPath: posixPath,
        kind: 'manifest',
        sha256: sha256Canonical({ id, inherited: appliedInherited, entry: eventObj }),
        violations,
      });
    }
    if (!validSourceRecords && isPlainObject(doc.source)) {
      const srcViolations = inspectObjectFields(doc.source, rootFallback, 'source');
      if (srcViolations.length > 0) {
        units.push({
          id: `${posixPath}#source`,
          relPath: posixPath,
          kind: 'manifest',
          sha256: sha256Canonical({ id: `${posixPath}#source`, entry: doc.source }),
          violations: srcViolations,
        });
      }
    }
    if (!validBakeRecords && isPlainObject(doc.bake)) {
      const bakeViolations = inspectObjectFields(doc.bake, rootFallback, 'bake');
      if (bakeViolations.length > 0) {
        units.push({
          id: `${posixPath}#bake`,
          relPath: posixPath,
          kind: 'manifest',
          sha256: sha256Canonical({ id: `${posixPath}#bake`, entry: doc.bake }),
          violations: bakeViolations,
        });
      }
    }
    if (!validSourceRecords && !validBakeRecords) {
      return units;
    }
  }

  // Case 2: Manifest with source.records and/or bake.records (Array or Object)
  const recordOwners = [];
  if (validSourceRecords) recordOwners.push({ owner: doc.source, key: 'source' });
  if (validBakeRecords) recordOwners.push({ owner: doc.bake, key: 'bake' });

  if (recordOwners.length > 0) {
    const matchedSiblings = new Set();
    const emittedIds = new Set(units.map(u => u.id));
    const pushUniqueUnit = (preferredId, unitBase) => {
      let finalId = preferredId;
      let violations = unitBase.violations;
      if (emittedIds.has(finalId)) {
        let n = 2;
        while (emittedIds.has(`${preferredId}#collision_${n}`)) n++;
        finalId = `${preferredId}#collision_${n}`;
        violations = [`unit id collision with "${preferredId}"`, ...violations];
      }
      emittedIds.add(finalId);
      units.push({ ...unitBase, id: finalId, violations });
    };

    for (let ownerIdx = 0; ownerIdx < recordOwners.length; ownerIdx++) {
      const recordOwner = recordOwners[ownerIdx];
      const rawRecs = recordOwner.owner.records;
      const ownerFallback = { ...rootFallback, ...pickInherited(recordOwner.owner) };
      const entries = [];
      if (Array.isArray(rawRecs)) {
        const baseCounts = new Map();
        for (const rec of rawRecs) {
          const b = isPlainObject(rec) ? String(rec.kind || rec.name || rec.variant || rec.id || '').trim() : '';
          if (b) baseCounts.set(b, (baseCounts.get(b) || 0) + 1);
        }
        const usedKeys = new Set();
        rawRecs.forEach((rec, idx) => {
          entries.push([recordKeyFor(rec, idx, baseCounts, usedKeys), rec]);
        });
      } else {
        for (const recKey of Object.keys(rawRecs).sort()) {
          entries.push([recKey, rawRecs[recKey]]);
        }
      }

      for (const [recKey, rec] of entries) {
        const qualifiedKey = ownerIdx === 0 && !validEvents ? recKey : `${recordOwner.key}:${recKey}`;
        const id = `${posixPath}#${qualifiedKey}`;
        const violations = inspectObjectFields(rec, ownerFallback);
        const sibling = findSiblingAssetMeta(doc, recKey);
        if (sibling) {
          matchedSiblings.add(sibling);
          for (const v of inspectObjectFields(sibling, {}, 'atlas')) violations.push(v);
        }
        const { resolved, inheritedFrom } = resolveWithFallback(rec, ownerFallback);
        const appliedInherited = {};
        for (const k of Object.keys(inheritedFrom)) appliedInherited[k] = resolved[k];

        pushUniqueUnit(id, {
          relPath: posixPath,
          kind: 'manifest',
          sha256: sha256Canonical({ id, inherited: appliedInherited, record: rec, atlas: sibling }),
          violations,
        });
      }
    }

    if (!validSourceRecords && isPlainObject(doc.source)) {
      const srcViolations = inspectObjectFields(doc.source, rootFallback, 'source');
      if (srcViolations.length > 0) {
        pushUniqueUnit(`${posixPath}#source`, {
          relPath: posixPath,
          kind: 'manifest',
          sha256: sha256Canonical({ id: `${posixPath}#source`, entry: doc.source }),
          violations: srcViolations,
        });
      }
    }
    if (!validBakeRecords && isPlainObject(doc.bake)) {
      const bakeViolations = inspectObjectFields(doc.bake, rootFallback, 'bake');
      if (bakeViolations.length > 0) {
        pushUniqueUnit(`${posixPath}#bake`, {
          relPath: posixPath,
          kind: 'manifest',
          sha256: sha256Canonical({ id: `${posixPath}#bake`, entry: doc.bake }),
          violations: bakeViolations,
        });
      }
    }

    // Scan unmatched atlas/variant/surface/flipbook/asset/set entries even when record names do not match container keys
    // (e.g. storm/bake_manifest.json where source.records uses "Forked" while variants uses "a").
    // Use disjoint container: and top: ID namespaces and never drop a colliding distinct entry.
    const nestedContainers = ['assets', 'atlases', 'flipbooks', 'surfaces', 'variants', 'sets'];
    for (const containerKey of nestedContainers) {
      const container = doc[containerKey];
      if (!isPlainObject(container)) continue;
      for (const childKey of Object.keys(container).sort()) {
        const childObj = container[childKey];
        if (isPlainObject(childObj) && matchedSiblings.has(childObj)) continue;
        const unitId = `${posixPath}#container:${containerKey}.${childKey}`;
        const childViolations = inspectObjectFields(childObj, {}, `${containerKey}.${childKey}`);
        pushUniqueUnit(unitId, {
          relPath: posixPath,
          kind: 'manifest',
          sha256: sha256Canonical({ id: unitId, entry: childObj }),
          violations: childViolations,
        });
      }
    }

    // Also scan any unmatched top-level plain-object atlas entries (excluding shared metadata blocks).
    const reservedTopKeys = new Set([
      'source', 'bake', 'events', 'assets', 'atlases', 'flipbooks', 'surfaces', 'variants', 'sets',
      'size_class', 'size_classes', 'camera', 'layout', 'axes', 'channels',
    ]);
    for (const topKey of Object.keys(doc).sort()) {
      if (reservedTopKeys.has(topKey)) continue;
      const topVal = doc[topKey];
      if (!isPlainObject(topVal) || matchedSiblings.has(topVal)) continue;
      const unitId = `${posixPath}#top:${topKey}`;
      const topViolations = inspectObjectFields(topVal, {}, topKey);
      pushUniqueUnit(unitId, {
        relPath: posixPath,
        kind: 'manifest',
        sha256: sha256Canonical({ id: unitId, entry: topVal }),
        violations: topViolations,
      });
    }

    // Also guard root-level numeric thresholds (e.g. root tile_px < 128 or resolution < 128)
    // so a bad root scalar cannot hide beside passing records.
    const rootScalarViolations = [];
    for (const key of TILE_KEYS) {
      if (typeof doc[key] === 'number' && Number.isFinite(doc[key]) && doc[key] < MIN_TILE_PX) {
        rootScalarViolations.push(`${key}=${doc[key]} < ${MIN_TILE_PX} min`);
      }
    }
    if (typeof doc.resolution === 'number' && Number.isFinite(doc.resolution) && doc.resolution < MIN_RESOLUTION) {
      rootScalarViolations.push(`resolution=${doc.resolution} < ${MIN_RESOLUTION} min`);
    }
    for (const key of SAMPLE_KEYS) {
      if (typeof doc[key] === 'number' && Number.isFinite(doc[key]) && doc[key] < MIN_CYCLES_SAMPLES) {
        rootScalarViolations.push(`${key}=${doc[key]} < ${MIN_CYCLES_SAMPLES} min`);
      }
    }
    if (rootScalarViolations.length > 0) {
      pushUniqueUnit(posixPath, {
        relPath: posixPath,
        kind: 'manifest',
        sha256: sha256Canonical({ id: posixPath, root: doc }),
        violations: rootScalarViolations,
      });
    }
    return units;
  }

  // Case 3: Flat / root-only manifest (e.g. death/chorus/bake_manifest.json or simple bake.json)
  const violations = inspectObjectFields(doc, {});
  if (isPlainObject(doc.source)) {
    for (const v of inspectObjectFields(doc.source, rootFallback, 'source')) violations.push(v);
  }
  if (isPlainObject(doc.bake)) {
    for (const v of inspectObjectFields(doc.bake, rootFallback, 'bake')) violations.push(v);
  }
  const nestedContainers = ['assets', 'atlases', 'flipbooks', 'surfaces', 'variants', 'sets'];
  for (const containerKey of nestedContainers) {
    const container = doc[containerKey];
    if (!isPlainObject(container)) continue;
    for (const childKey of Object.keys(container).sort()) {
      const childObj = container[childKey];
      for (const v of inspectObjectFields(childObj, {}, `${containerKey}.${childKey}`)) {
        violations.push(v);
      }
    }
  }

  units.push({
    id: posixPath,
    relPath: posixPath,
    kind: 'manifest',
    sha256: sha256Canonical({ id: posixPath, doc }),
    violations,
  });
  return units;
}

// ---------- Allowlist loader & full tree scan ----------

function parseAllowlistDoc(doc, label) {
  if (!isPlainObject(doc) || !Array.isArray(doc.entries)) {
    throw new Error(`invalid allowlist format in ${label}: expected object with entries[]`);
  }
  const byId = new Map();
  for (let i = 0; i < doc.entries.length; i++) {
    const e = doc.entries[i];
    if (!isPlainObject(e)) throw new Error(`allowlist entry[${i}] in ${label} must be an object`);
    if (typeof e.id !== 'string' || !e.id.trim()) throw new Error(`allowlist entry[${i}] in ${label} missing id`);
    if (e.kind !== 'manifest' && e.kind !== 'png') {
      throw new Error(`allowlist entry ${e.id} in ${label} has invalid kind "${e.kind}"`);
    }
    if (!Number.isSafeInteger(e.issue) || e.issue <= 0) {
      throw new Error(`allowlist entry ${e.id} in ${label} has invalid issue "${e.issue}"`);
    }
    if (typeof e.sha256 !== 'string' || !/^[a-f0-9]{64}$/.test(e.sha256)) {
      throw new Error(`allowlist entry ${e.id} in ${label} missing valid 64-hex sha256 pin`);
    }
    if (typeof e.reason !== 'string' || !e.reason.trim()) {
      throw new Error(`allowlist entry ${e.id} in ${label} missing reason`);
    }
    if (byId.has(e.id)) throw new Error(`duplicate allowlist entry id in ${label}: ${e.id}`);
    byId.set(e.id, e);
  }
  return { entries: doc.entries, byId };
}

function loadAllowlist(allowlistPath) {
  if (!allowlistPath || allowlistPath === 'none') {
    return { entries: [], byId: new Map() };
  }
  const raw = fs.readFileSync(allowlistPath, 'utf8');
  const doc = JSON.parse(raw);
  return parseAllowlistDoc(doc, allowlistPath);
}

function tryGitText(cwd, args) {
  try {
    return execFileSync('git', args, {
      cwd,
      encoding: 'utf8',
      maxBuffer: 64 * 1024 * 1024,
      windowsHide: true,
      stdio: ['ignore', 'pipe', 'pipe'],
    }).trim();
  } catch {
    return null;
  }
}

function tryGitBuffer(cwd, args) {
  try {
    return execFileSync('git', args, {
      cwd,
      maxBuffer: 64 * 1024 * 1024,
      windowsHide: true,
      stdio: ['ignore', 'pipe', 'pipe'],
    });
  } catch {
    return null;
  }
}

function compareAllowlistToBaseline(proposed, baseline, label) {
  const errors = [];
  for (const entry of proposed.entries) {
    const base = baseline.byId.get(entry.id);
    if (!base) {
      errors.push(
        `[UNAUTHORIZED-WAIVER] ${entry.id}: not present in trusted legacy baseline (${label}); ` +
        `allowlist is burn-down only (new waivers are forbidden)`
      );
      continue;
    }
    if (base.kind !== entry.kind || base.sha256 !== entry.sha256 || base.issue !== entry.issue) {
      errors.push(
        `[REPINNED-WAIVER] ${entry.id}: modified from trusted legacy baseline (${label}; ` +
        `expected kind=${base.kind} issue=#${base.issue} sha256=${base.sha256.slice(0, 12)}, ` +
        `got kind=${entry.kind} issue=#${entry.issue} sha256=${entry.sha256.slice(0, 12)}); ` +
        `re-pinning waivers is forbidden`
      );
    }
  }
  return errors;
}

function verifyAllowlistBaseline({ root, allowlist, baselinePath = '', gitPin = '' }) {
  if (!allowlist || allowlist.entries.length === 0) {
    return { errors: [], mode: 'empty' };
  }

  if (baselinePath) {
    if (baselinePath === 'none') {
      return {
        errors: [
          `[UNAUTHORIZED-WAIVER] allowlist contains ${allowlist.entries.length} waiver(s) but --baseline none forbids waiving any stub`,
        ],
        mode: 'explicit-none',
      };
    }
    const base = loadAllowlist(baselinePath);
    return {
      errors: compareAllowlistToBaseline(allowlist, base, baselinePath),
      mode: 'explicit-file',
    };
  }

  // Auto-resolve trusted baseline from git outside the proposed changes.
  const absRoot = path.resolve(root);
  const gitRoot = tryGitText(absRoot, ['rev-parse', '--show-toplevel'])
    || tryGitText(DEFAULT_ROOT, ['rev-parse', '--show-toplevel']);
  if (!gitRoot) {
    return {
      errors: [
        `[UNAUTHORIZED-WAIVER] cannot verify ${allowlist.entries.length} allowlist waiver(s): no trusted git baseline or --baseline file available`,
      ],
      mode: 'missing-git',
    };
  }

  let resolvedBase = null;
  if (gitPin) {
    resolvedBase = tryGitText(gitRoot, ['rev-parse', '--verify', `${gitPin}^{commit}`]);
    if (!resolvedBase) {
      return {
        errors: [`[UNAUTHORIZED-WAIVER] CI_PLAN_MAIN commit "${gitPin}" could not be resolved in ${gitRoot}`],
        mode: 'bad-pin',
      };
    }
  } else {
    resolvedBase = tryGitText(gitRoot, ['rev-parse', '--verify', 'origin/main^{commit}'])
      || tryGitText(gitRoot, ['rev-parse', '--verify', 'main^{commit}']);
  }

  if (!resolvedBase) {
    return {
      errors: [
        `[UNAUTHORIZED-WAIVER] cannot verify ${allowlist.entries.length} allowlist waiver(s): no origin/main or main commit found in ${gitRoot}`,
      ],
      mode: 'missing-base-ref',
    };
  }

  let baseCommit = resolvedBase;
  let headAllowCommit = null;
  if (pinIsHead(gitRoot, resolvedBase)) {
    // Never count HEAD-to-HEAD as independent baseline proof (Artoo + Codex review on PR #3567).
    const parentCommit = tryGitText(gitRoot, ['rev-parse', '--verify', `${resolvedBase}~1^{commit}`]);
    if (!parentCommit) {
      return {
        errors: [
          `[BASELINE-UNPROVABLE] cannot verify ${allowlist.entries.length} allowlist waiver(s): ` +
          `checkout at ${resolvedBase.slice(0, 10)} has CI_PLAN_MAIN/main == HEAD and no independent prior commit (~1 missing); ` +
          `shallow main must fetch parent history during prepare`,
        ],
        mode: 'shallow-head-unprovable',
      };
    }
    baseCommit = parentCommit;
    const headTreeEntry = tryGitText(gitRoot, ['ls-tree', resolvedBase, '--', ALLOWLIST_REL]);
    if (headTreeEntry === null) {
      return {
        errors: [
          `[BASELINE-UNPROVABLE] cannot inspect ${ALLOWLIST_REL} in trusted commit ${resolvedBase.slice(0, 10)} tree`,
        ],
        mode: 'unreadable-baseline-tree',
      };
    }
    if (headTreeEntry.length > 0) {
      headAllowCommit = resolvedBase;
    }
  }

  const headErrors = [];
  if (headAllowCommit) {
    const headAllowBuf = tryGitBuffer(gitRoot, ['show', `${headAllowCommit}:${ALLOWLIST_REL}`]);
    if (!headAllowBuf) {
      return {
        errors: [
          `[BASELINE-UNPROVABLE] allowlist ${ALLOWLIST_REL} is listed in ${headAllowCommit.slice(0, 10)} tree ` +
          `but its blob could not be read`,
        ],
        mode: 'unreadable-baseline-blob',
      };
    }
    const headAllow = parseAllowlistDoc(JSON.parse(headAllowBuf.toString('utf8')), `${headAllowCommit.slice(0, 10)}:${ALLOWLIST_REL}`);
    for (const e of compareAllowlistToBaseline(allowlist, headAllow, `${headAllowCommit.slice(0, 10)}:${ALLOWLIST_REL}`)) {
      headErrors.push(e);
    }
  }

  const baseTreeEntry = tryGitText(gitRoot, ['ls-tree', baseCommit, '--', ALLOWLIST_REL]);
  if (baseTreeEntry === null) {
    return {
      errors: [
        `[BASELINE-UNPROVABLE] cannot inspect ${ALLOWLIST_REL} in trusted base ${baseCommit.slice(0, 10)} tree`,
      ],
      mode: 'unreadable-baseline-tree',
    };
  }
  if (baseTreeEntry.length > 0) {
    const baseAllowBuf = tryGitBuffer(gitRoot, ['show', `${baseCommit}:${ALLOWLIST_REL}`]);
    if (!baseAllowBuf) {
      return {
        errors: [
          `[BASELINE-UNPROVABLE] allowlist ${ALLOWLIST_REL} is listed in trusted base ${baseCommit.slice(0, 10)} tree ` +
          `but its blob could not be read`,
        ],
        mode: 'unreadable-baseline-blob',
      };
    }
    const baseAllow = parseAllowlistDoc(JSON.parse(baseAllowBuf.toString('utf8')), `${baseCommit.slice(0, 10)}:${ALLOWLIST_REL}`);
    const errors = [
      ...compareAllowlistToBaseline(allowlist, baseAllow, `${baseCommit.slice(0, 10)}:${ALLOWLIST_REL}`),
      ...headErrors,
    ];
    return { errors, mode: 'git-allowlist' };
  }

  // Bootstrap mode (only before ALLOWLIST_REL exists on baseCommit):
  // every proposed waiver must match an unchanged pre-existing failing stub in baseCommit's tree.
  const errors = [...headErrors];
  const baseUnitCache = new Map();
  for (const entry of allowlist.entries) {
    const relPath = entry.id.split('#')[0];
    if (!baseUnitCache.has(relPath)) {
      const buf = tryGitBuffer(gitRoot, ['show', `${baseCommit}:${relPath}`]);
      if (!buf) {
        baseUnitCache.set(relPath, null);
      } else if (entry.kind === 'png') {
        const res = analyzePngBuffer(relPath, buf);
        const m = new Map();
        if (!res.skipped) m.set(res.id, res);
        baseUnitCache.set(relPath, m);
      } else {
        const m = new Map();
        for (const u of analyzeManifestText(relPath, buf.toString('utf8'))) m.set(u.id, u);
        baseUnitCache.set(relPath, m);
      }
    }
    const unitMap = baseUnitCache.get(relPath);
    if (!unitMap) {
      errors.push(
        `[UNAUTHORIZED-WAIVER] ${entry.id}: ${relPath} does not exist in trusted base ${baseCommit.slice(0, 10)} ` +
        `(new stubs cannot be added to the legacy allowlist)`
      );
      continue;
    }
    const baseUnit = unitMap.get(entry.id);
    if (!baseUnit || baseUnit.kind !== entry.kind || baseUnit.violations.length === 0) {
      errors.push(
        `[UNAUTHORIZED-WAIVER] ${entry.id}: is not a pre-existing failing stub in trusted base ${baseCommit.slice(0, 10)}`
      );
      continue;
    }
    if (baseUnit.sha256 !== entry.sha256) {
      errors.push(
        `[REPINNED-WAIVER] ${entry.id}: sha256 does not match trusted base ${baseCommit.slice(0, 10)} ` +
        `(expected ${baseUnit.sha256.slice(0, 12)}, got ${entry.sha256.slice(0, 12)}); re-pinning is forbidden`
      );
    }
  }
  return { errors, mode: 'git-bootstrap-tree' };
}

function scanAtlases(rootDir) {
  const absRoot = path.resolve(rootDir);
  const atlasesDir = path.join(absRoot, ATLASES_REL);
  if (!fs.existsSync(atlasesDir) || !fs.statSync(atlasesDir).isDirectory()) {
    throw new Error(`atlases directory not found: ${toPosix(atlasesDir)}`);
  }

  const allFiles = walkFiles(atlasesDir);
  const unitsById = new Map();
  let manifestFileCount = 0;
  let manifestUnitCount = 0;
  let pngCheckedCount = 0;
  let pngSkippedCount = 0;

  for (const fullPath of allFiles) {
    const relPath = toPosix(path.relative(absRoot, fullPath));
    const base = path.posix.basename(relPath);

    if (MANIFEST_NAME_RE.test(base)) {
      manifestFileCount++;
      const rawText = fs.readFileSync(fullPath, 'utf8');
      const units = analyzeManifestText(relPath, rawText);
      for (const u of units) {
        if (unitsById.has(u.id)) {
          throw new Error(`duplicate lint unit id: ${u.id}`);
        }
        unitsById.set(u.id, u);
        manifestUnitCount++;
      }
      continue;
    }

    if (/\.png$/i.test(base)) {
      const buf = fs.readFileSync(fullPath);
      const res = analyzePngBuffer(relPath, buf);
      if (res.skipped) {
        pngSkippedCount++;
      } else {
        unitsById.set(res.id, res);
        pngCheckedCount++;
      }
    }
  }

  return {
    root: absRoot,
    manifestFileCount,
    manifestUnitCount,
    pngCheckedCount,
    pngSkippedCount,
    unitsById,
  };
}

function runLint({ root = DEFAULT_ROOT, allowlistPath = DEFAULT_ALLOWLIST, baselinePath = '', gitPin = '' } = {}) {
  const scan = scanAtlases(root);
  const allowlist = loadAllowlist(allowlistPath);
  const baselineCheck = verifyAllowlistBaseline({ root, allowlist, baselinePath, gitPin });

  const errors = [...baselineCheck.errors];
  const unauthorizedWaiverCount = baselineCheck.errors.length;
  let newStubCount = 0;
  let changedStubCount = 0;
  let staleCount = 0;
  const waived = [];
  const waivedByIssue = new Map();

  for (const unit of scan.unitsById.values()) {
    if (unit.violations.length === 0) continue;
    const allow = allowlist.byId.get(unit.id);
    if (!allow) {
      newStubCount++;
      errors.push(`[NEW-STUB] ${unit.id}: ${unit.violations.join('; ')}`);
      continue;
    }
    if (allow.kind !== unit.kind) {
      changedStubCount++;
      errors.push(`[CHANGED-STUB] ${unit.id}: allowlist kind "${allow.kind}" does not match "${unit.kind}"`);
      continue;
    }
    if (allow.sha256 !== unit.sha256) {
      changedStubCount++;
      errors.push(
        `[CHANGED-STUB] ${unit.id} (issue #${allow.issue}): bytes/content changed ` +
        `(expected sha256 ${allow.sha256.slice(0, 12)}, got ${unit.sha256.slice(0, 12)}) and still fails: ` +
        `${unit.violations.join('; ')} -- legacy allowlist covers frozen legacy bytes only`
      );
      continue;
    }
    waived.push({ unit, allow });
    waivedByIssue.set(allow.issue, (waivedByIssue.get(allow.issue) || 0) + 1);
  }

  for (const allow of allowlist.entries) {
    const unit = scan.unitsById.get(allow.id);
    if (!unit) {
      staleCount++;
      errors.push(
        `[STALE-ALLOWLIST] ${allow.id} (issue #${allow.issue}): file or entry no longer exists -- ` +
        `remove stale allowlist entry now that the legacy stub is gone`
      );
      continue;
    }
    if (unit.violations.length === 0) {
      staleCount++;
      errors.push(
        `[STALE-ALLOWLIST] ${allow.id} (issue #${allow.issue}): asset now passes quality bar -- ` +
        `remove stale allowlist entry now that the real bake landed`
      );
    }
  }

  return {
    ok: errors.length === 0,
    scan,
    errors,
    unauthorizedWaiverCount,
    newStubCount,
    changedStubCount,
    staleCount,
    waived,
    waivedByIssue,
    baselineMode: baselineCheck.mode,
  };
}

function formatIssueCounts(map) {
  const keys = [...map.keys()].sort((a, b) => a - b);
  if (!keys.length) return 'none';
  return keys.map(k => `#${k}=${map.get(k)}`).join(', ');
}

function parseCliArgs(argv) {
  let root = DEFAULT_ROOT;
  let allowlistPath = DEFAULT_ALLOWLIST;
  let baselinePath = '';
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--root' && i + 1 < argv.length) {
      root = path.resolve(argv[++i]);
    } else if (a === '--allowlist' && i + 1 < argv.length) {
      const next = argv[++i];
      allowlistPath = next === 'none' ? 'none' : path.resolve(next);
    } else if (a === '--baseline' && i + 1 < argv.length) {
      const next = argv[++i];
      baselinePath = next === 'none' ? 'none' : path.resolve(next);
    } else {
      throw new Error(`Usage: node vfx_bake_quality_lint.js [--root <dir>] [--allowlist <file|none>] [--baseline <file>] (unexpected arg: ${a})`);
    }
  }
  return { root, allowlistPath, baselinePath };
}

function main() {
  const { root, allowlistPath, baselinePath } = parseCliArgs(process.argv.slice(2));
  const result = runLint({ root, allowlistPath, baselinePath, gitPin: process.env.CI_PLAN_MAIN || '' });
  const { scan, errors, unauthorizedWaiverCount, newStubCount, changedStubCount, staleCount, waived, waivedByIssue } = result;

  if (!result.ok) {
    for (const err of errors) console.error('  ' + err);
    console.log(
      `FAIL: vfx_bake_quality_lint found ${errors.length} error(s) ` +
      `(${unauthorizedWaiverCount} unauthorized/repinned waiver(s), ${newStubCount} new stub(s), ` +
      `${changedStubCount} modified stub(s), ${staleCount} stale allowlist entry/entries; ` +
      `waived=${waived.length})`
    );
    process.exitCode = 1;
    return;
  }

  console.log(
    `PASS: vfx_bake_quality_lint checked ${scan.manifestFileCount} manifests (${scan.manifestUnitCount} entries) ` +
    `and ${scan.pngCheckedCount} live PNGs (${scan.pngSkippedCount} aux/preview skipped); ` +
    `0 new stubs, 0 stale entries; legacy burn-down allowlist=${waived.length} (${formatIssueCounts(waivedByIssue)})`
  );
}

if (require.main === module) {
  try {
    main();
  } catch (err) {
    console.error(`FAIL: vfx_bake_quality_lint: ${err.message}`);
    process.exitCode = 1;
  }
}

module.exports = {
  ALPHA_THRESHOLD,
  ATLASES_REL,
  DEFAULT_ALLOWLIST,
  DEFAULT_ROOT,
  MIN_COVERAGE_PCT,
  MIN_CYCLES_SAMPLES,
  MIN_RESOLUTION,
  MIN_SHEET_PX,
  MIN_TILE_PX,
  RGB_THRESHOLD,
  analyzeManifestText,
  analyzePngBuffer,
  canonicalJson,
  classifyPng,
  decodePng,
  loadAllowlist,
  measurePngCoverage,
  runLint,
  scanAtlases,
  sha256Buffer,
  sha256Canonical,
};
