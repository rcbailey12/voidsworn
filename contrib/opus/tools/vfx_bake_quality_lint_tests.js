#!/usr/bin/env node
'use strict';
// Issue 3563 (Workstream 1): Isolated TEMP fixture tests for contrib/opus/tools/vfx_bake_quality_lint.js.
// Pure Node built-ins only (zero external npm deps, zero GPU usage).
const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const zlib = require('node:zlib');

const lint = require('./vfx_bake_quality_lint.js');
const LINT_CLI = path.join(__dirname, 'vfx_bake_quality_lint.js');

// ---------- Minimal pure-Node PNG encoder for synthetic TEMP fixtures ----------

const CRC_TABLE = (() => {
  const table = new Uint32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++) c = (c & 1) ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
    table[n] = c >>> 0;
  }
  return table;
})();

function crc32(buf) {
  let c = 0xffffffff;
  for (let i = 0; i < buf.length; i++) c = CRC_TABLE[(c ^ buf[i]) & 0xff] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

function pngChunk(type, data) {
  const len = Buffer.alloc(4);
  len.writeUInt32BE(data.length, 0);
  const typeBuf = Buffer.from(type, 'ascii');
  const crc = Buffer.alloc(4);
  crc.writeUInt32BE(crc32(Buffer.concat([typeBuf, data])), 0);
  return Buffer.concat([len, typeBuf, data, crc]);
}

// Encodes an 8-bit grayscale (0), RGB (2), or RGBA (6) PNG using a generator callback and optional tRNS chunk.
function makePng(width, height, colorType, pixelFn, filterType = 0, trnsBuf = null) {
  const channels = colorType === 6 ? 4 : (colorType === 2 ? 3 : 1);
  const stride = width * channels;
  const raw = Buffer.alloc(height * (stride + 1));
  const recon = Buffer.alloc(height * stride);
  for (let y = 0; y < height; y++) {
    const rOff = y * stride;
    for (let x = 0; x < width; x++) {
      const px = pixelFn(x, y, width, height);
      const i = rOff + x * channels;
      if (channels === 1) {
        recon[i] = (Array.isArray(px) ? px[0] : px) & 255;
      } else {
        recon[i] = px[0] & 255;
        recon[i + 1] = px[1] & 255;
        recon[i + 2] = px[2] & 255;
        if (channels === 4) recon[i + 3] = px[3] & 255;
      }
    }
    const rowStart = y * (stride + 1);
    raw[rowStart] = filterType;
    if (filterType === 0) {
      recon.copy(raw, rowStart + 1, rOff, rOff + stride);
    } else if (filterType === 1) {
      for (let x = 0; x < stride; x++) {
        const a = x >= channels ? recon[rOff + x - channels] : 0;
        raw[rowStart + 1 + x] = (recon[rOff + x] - a) & 255;
      }
    } else {
      throw new Error('unsupported fixture filterType: ' + filterType);
    }
  }
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(width, 0);
  ihdr.writeUInt32BE(height, 4);
  ihdr[8] = 8; // bitDepth
  ihdr[9] = colorType;
  ihdr[10] = 0; // compression
  ihdr[11] = 0; // filter
  ihdr[12] = 0; // interlace
  const idat = zlib.deflateSync(raw, { level: 1 });
  const chunks = [
    Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    pngChunk('IHDR', ihdr),
  ];
  if (trnsBuf) chunks.push(pngChunk('tRNS', trnsBuf));
  chunks.push(pngChunk('IDAT', idat), pngChunk('IEND', Buffer.alloc(0)));
  return Buffer.concat(chunks);
}

// Fills a centered square of side frac*tileSide inside every cell of a 4x4 grid (area ratio = frac^2).
function makeFlipbookPng({ size = 1024, colorType = 6, fillFrac = 0.5, opaqueBgAlpha = 0, fg = [255, 190, 90, 240], filterType = 0 }) {
  const tile = size / 4;
  const half = (tile * fillFrac) / 2;
  const c = tile / 2;
  return makePng(size, size, colorType, (x, y) => {
    const lx = x % tile;
    const ly = y % tile;
    const inside = Math.abs(lx - c) < half && Math.abs(ly - c) < half;
    if (inside) return fg;
    return [0, 0, 0, opaqueBgAlpha];
  }, filterType);
}

// ---------- Fixture harness ----------

function withFixture(fn) {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'vfx-lint-test-'));
  const atlasesDir = path.join(tmpDir, 'godot', 'fx', 'atlases');
  fs.mkdirSync(atlasesDir, { recursive: true });
  try {
    fn(tmpDir, atlasesDir);
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

function writeFixtureFile(rootDir, relPosix, content) {
  const abs = path.join(rootDir, ...relPosix.split('/'));
  fs.mkdirSync(path.dirname(abs), { recursive: true });
  fs.writeFileSync(abs, content);
  return abs;
}

function runCli(rootDir, allowlistPath = 'none', baselinePath = '') {
  const cliArgs = [LINT_CLI, '--root', rootDir, '--allowlist', allowlistPath];
  if (baselinePath) cliArgs.push('--baseline', baselinePath);
  const r = spawnSync(process.execPath, cliArgs, {
    encoding: 'utf8',
    windowsHide: true,
    timeout: 60000,
  });
  assert.ifError(r.error);
  return {
    status: r.status,
    stdout: r.stdout || '',
    stderr: r.stderr || '',
    output: (r.stdout || '') + (r.stderr || ''),
  };
}

let passed = 0;
let failed = 0;
function test(name, fn) {
  try {
    fn();
    passed++;
    console.log('ok   ' + name);
  } catch (err) {
    failed++;
    console.log('BAD  ' + name + ': ' + (err && err.message ? err.message : String(err)));
  }
}

// Pre-build reusable synthetic PNG buffers so the whole test suite runs in under 2 seconds.
const GOOD_RGBA_1024 = makeFlipbookPng({ size: 1024, colorType: 6, fillFrac: 0.45, opaqueBgAlpha: 0, filterType: 1 }); // ~20.25%
const GOOD_RGB_1024 = makeFlipbookPng({ size: 1024, colorType: 2, fillFrac: 0.45, fg: [240, 140, 60, 255] }); // ~20.25%
const TINY_RGBA_256 = makeFlipbookPng({ size: 256, colorType: 6, fillFrac: 0.7, opaqueBgAlpha: 0 }); // 64px tiles, ~49%
const EMPTY_DOT_RGBA_1024 = makeFlipbookPng({ size: 1024, colorType: 6, fillFrac: 0.1, opaqueBgAlpha: 0 }); // ~1.0%
const EMPTY_DOT_RGBA_1024_ALT = makeFlipbookPng({ size: 1024, colorType: 6, fillFrac: 0.12, opaqueBgAlpha: 0 }); // ~1.44%
const EMPTY_DOT_RGB_1024 = makeFlipbookPng({ size: 1024, colorType: 2, fillFrac: 0.1, fg: [255, 220, 180, 255] }); // ~1.0%
const EMPTY_OPAQUE_RGBA_1024 = makeFlipbookPng({ size: 1024, colorType: 6, fillFrac: 0.1, opaqueBgAlpha: 255, fg: [255, 200, 100, 255] }); // a=255 everywhere, rgb=1%
const TINY_EMPTY_AUX_64 = makeFlipbookPng({ size: 64, colorType: 6, fillFrac: 0.0, opaqueBgAlpha: 0 });
const PREVIEW_STRIP = makePng(1536, 192, 2, () => [20, 20, 20, 255]);
const SURFACE_SPARSE_ALPHA_512 = makePng(512, 512, 6, (x, y) => [180, 120, 220, (x < 32 && y < 32) ? 255 : 0]);

// ---------- Test 1: Valid high-res flipbooks + GPU Cycles manifest PASS ----------

test('1. Valid 1024px RGBA & RGB flipbooks + RTX 5080 Cycles manifest PASS exit 0', () => {
  withFixture(root => {
    writeFixtureFile(root, 'godot/fx/atlases/weapons/blast/blast_color.png', GOOD_RGBA_1024);
    writeFixtureFile(root, 'godot/fx/atlases/weapons/additive/additive_color.png', GOOD_RGB_1024);
    writeFixtureFile(root, 'godot/fx/atlases/weapons/bake_manifest.json', JSON.stringify({
      blast: { frames: 16, grid: 4, tile_px: 256 },
      source: {
        records: [
          {
            kind: 'blast',
            mode: 'optix-full',
            backend: 'OPTIX',
            device: ['NVIDIA GeForce RTX 5080'],
            resolution: 192,
            tile_px: 256,
            cycles_samples: 64,
            simulation: { solver: 'Mantaflow CPU', grid: 192 },
          },
        ],
      },
    }, null, 2));
    const res = runCli(root, 'none');
    assert.equal(res.status, 0, res.output);
    assert.match(res.stdout, /^PASS: vfx_bake_quality_lint /m, res.output);
  });
});

// ---------- Test 2: Forbidden manifest markers FAIL ----------

test('2a. Manifest with "mode": "cpu-smoke" FAILS exit 1', () => {
  withFixture(root => {
    writeFixtureFile(root, 'godot/fx/atlases/weapons/blast_color.png', GOOD_RGBA_1024);
    writeFixtureFile(root, 'godot/fx/atlases/weapons/bake.json', JSON.stringify({
      mode: 'cpu-smoke',
      tile_px: 256,
      resolution: 160,
      cycles_samples: 32,
    }));
    const res = runCli(root, 'none');
    assert.equal(res.status, 1, res.output);
    assert.match(res.output, /\[NEW-STUB\] godot\/fx\/atlases\/weapons\/bake\.json:.*cpu-smoke/i, res.output);
  });
});

test('2b. Manifest with "status": "placeholder" FAILS exit 1', () => {
  withFixture(root => {
    writeFixtureFile(root, 'godot/fx/atlases/death/chorus/tear_color.png', GOOD_RGBA_1024);
    writeFixtureFile(root, 'godot/fx/atlases/death/chorus/bake_manifest.json', JSON.stringify({
      status: 'placeholder',
      tile: 256,
    }));
    const res = runCli(root, 'none');
    assert.equal(res.status, 1, res.output);
    assert.match(res.output, /\[NEW-STUB\] godot\/fx\/atlases\/death\/chorus\/bake_manifest\.json:.*placeholder/i, res.output);
  });
});

test('2c. Manifest with "backend": "CPU", "tile_px" < 128, "resolution" < 128, or "cycles_samples" < 16 FAILS exit 1', () => {
  withFixture(root => {
    writeFixtureFile(root, 'godot/fx/atlases/weapons/bad.manifest.json', JSON.stringify({
      backend: 'CPU',
      tile_px: 64,
      resolution: 64,
      cycles_samples: 8,
    }));
    const res = runCli(root, 'none');
    assert.equal(res.status, 1, res.output);
    assert.match(res.output, /backend="CPU"/, res.output);
    assert.match(res.output, /tile_px=64 < 128/, res.output);
    assert.match(res.output, /resolution=64 < 128/, res.output);
    assert.match(res.output, /cycles_samples=8 < 16/, res.output);
  });
});

// ---------- Test 3: Per-event registry.json override + solver separation (Artoo review) ----------

test('3a. registry.json resolves mode per event: meridian optix-full PASSES while sunward fallback FAILS', () => {
  withFixture(root => {
    writeFixtureFile(root, 'godot/fx/atlases/layer_pilots/registry.json', JSON.stringify({
      revision: 'r2',
      mode: 'cpu-smoke',
      events: {
        meridian_death: {
          faction: 'hegemony',
          mode: 'optix-full',
          simulation: { solver: 'Mantaflow CPU', grid: 96 },
          maps: { flash: { kind: 'lw_flash_meridian_death', pixels: 1536 } },
        },
        sunward_heavy_hit: {
          faction: 'voidsworn',
          maps: { flash: { kind: 'lw_flash_sunward_heavy_hit', pixels: 1024 } },
        },
      },
    }));
    const res = lint.runLint({ root, allowlistPath: 'none' });
    assert.equal(res.ok, false);
    assert.equal(res.errors.length, 1, res.errors.join('\n'));
    assert.match(res.errors[0], /registry\.json#sunward_heavy_hit:.*mode="cpu-smoke" forbidden \(inherited from root\)/);
    const meridianUnit = res.scan.unitsById.get('godot/fx/atlases/layer_pilots/registry.json#meridian_death');
    assert.ok(meridianUnit, 'meridian_death unit must be scanned');
    assert.equal(meridianUnit.violations.length, 0, 'meridian_death optix-full + Mantaflow CPU solver must pass');
  });
});

test('3b. Event with optix-full mode AND explicit CPU device still FAILS', () => {
  withFixture(root => {
    writeFixtureFile(root, 'godot/fx/atlases/layer_pilots/registry.json', JSON.stringify({
      mode: 'optix-full',
      events: {
        bogus_gpu_claim: {
          mode: 'optix-full',
          device: ['CPU'],
        },
      },
    }));
    const res = runCli(root, 'none');
    assert.equal(res.status, 1, res.output);
    assert.match(res.output, /registry\.json#bogus_gpu_claim:.*device=\["CPU"\]/, res.output);
  });
});

for (const [label, fields, expected] of [
  ['samples', { samples: 1 }, /samples=1 </],
  ['tile', { tile: 32 }, /tile=32 </],
  ['pixels', { mode: undefined, pixels: 256 }, /pixels=256 </],
  ['sibling', { assets: { plume: { mode: 'cpu-smoke' } } }, /assets\.plume.*cpu-smoke/],
]) {
  test('3c. Event renderer override cannot hide invalid ' + label, () => {
    withFixture(root => {
      writeFixtureFile(root, 'godot/fx/atlases/layer_pilots/registry.json', JSON.stringify({
        mode: 'cpu-smoke',
        events: { impact: { mode: 'optix-full' } },
        ...fields,
      }));
      const res = lint.runLint({ root, allowlistPath: 'none' });
      assert.equal(res.ok, false);
      assert.equal(res.errors.length, 1, res.errors.join('\n'));
      assert.match(res.errors[0], expected);
    });
  });
}

// ---------- Test 4: Tiny 256x256 sheet & < 5% empty-dot PNGs FAIL ----------

test('4a. Tiny 256x256 sheet (64px tiles) FAILS exit 1 even with 49% fill', () => {
  withFixture(root => {
    writeFixtureFile(root, 'godot/fx/atlases/death/tiny_color.png', TINY_RGBA_256);
    const res = runCli(root, 'none');
    assert.equal(res.status, 1, res.output);
    assert.match(res.output, /tiny sheet 256x256 \(64px tiles on 4x4 < 128px min\)/, res.output);
  });
});

test('4b. < 5% empty-dot RGBA, RGB additive, and opaque-alpha RGBA PNGs all FAIL exit 1', () => {
  withFixture(root => {
    writeFixtureFile(root, 'godot/fx/atlases/weapons/dot_rgba_color.png', EMPTY_DOT_RGBA_1024);
    writeFixtureFile(root, 'godot/fx/atlases/weapons/dot_rgb_color.png', EMPTY_DOT_RGB_1024);
    writeFixtureFile(root, 'godot/fx/atlases/weapons/dot_opaque_rgba_color.png', EMPTY_OPAQUE_RGBA_1024);
    const res = runCli(root, 'none');
    assert.equal(res.status, 1, res.output);
    assert.match(res.output, /dot_rgba_color\.png: low coverage .* \(alpha\) < 5\.0% min/, res.output);
    assert.match(res.output, /dot_rgb_color\.png: low coverage .* \(rgb\) < 5\.0% min/, res.output);
    assert.match(res.output, /dot_opaque_rgba_color\.png: low coverage .* \(rgb\) < 5\.0% min/, res.output);
  });
});

// ---------- Test 5: Auxiliary maps, previews, and packed surface maps do NOT false-positive ----------

test('5. Auxiliary _flow/_normal/_thickness/_roughness, preview_*, and packed *_surface.png do NOT false-positive', () => {
  withFixture(root => {
    writeFixtureFile(root, 'godot/fx/atlases/weapons/shot_color.png', GOOD_RGBA_1024);
    writeFixtureFile(root, 'godot/fx/atlases/weapons/shot_flow.png', TINY_EMPTY_AUX_64);
    writeFixtureFile(root, 'godot/fx/atlases/weapons/shot_normal.png', TINY_EMPTY_AUX_64);
    writeFixtureFile(root, 'godot/fx/atlases/weapons/shot_thickness.png', TINY_EMPTY_AUX_64);
    writeFixtureFile(root, 'godot/fx/atlases/weapons/shot_roughness.png', TINY_EMPTY_AUX_64);
    writeFixtureFile(root, 'godot/fx/atlases/rebake/preview_flash_s0.png', PREVIEW_STRIP);
    writeFixtureFile(root, 'godot/fx/atlases/shields/shield_glasswright_surface.png', SURFACE_SPARSE_ALPHA_512);
    const res = runCli(root, 'none');
    assert.equal(res.status, 0, res.output);
    assert.match(res.stdout, /2 live PNGs \(5 aux\/preview skipped\)/, res.output);
  });
});

// ---------- Test 6: Strict burn-down allowlist (frozen PASS, deleted STALE, upgraded STALE, modified CHANGED) ----------

test('6a. Frozen SHA-256 allowlisted legacy stub PASSES with burn-down count', () => {
  withFixture(root => {
    writeFixtureFile(root, 'godot/fx/atlases/weapons/old_dot_color.png', EMPTY_DOT_RGBA_1024);
    const allowPath = writeFixtureFile(root, 'allow.json', JSON.stringify({
      schema_version: 1,
      entries: [
        {
          id: 'godot/fx/atlases/weapons/old_dot_color.png',
          kind: 'png',
          issue: 3563,
          sha256: lint.sha256Buffer(EMPTY_DOT_RGBA_1024),
          reason: 'legacy empty-dot stub',
        },
      ],
    }));
    const res = runCli(root, allowPath, allowPath);
    assert.equal(res.status, 0, res.output);
    assert.match(res.stdout, /legacy burn-down allowlist=1 \(#3563=1\)/, res.output);
  });
});

test('6b. Stale allowlist entry for DELETED file FAILS exit 1', () => {
  withFixture(root => {
    writeFixtureFile(root, 'godot/fx/atlases/weapons/good_color.png', GOOD_RGBA_1024);
    const allowPath = writeFixtureFile(root, 'allow.json', JSON.stringify({
      schema_version: 1,
      entries: [
        {
          id: 'godot/fx/atlases/weapons/deleted_stub_color.png',
          kind: 'png',
          issue: 3562,
          sha256: lint.sha256Buffer(EMPTY_DOT_RGBA_1024),
          reason: 'deleted legacy stub',
        },
      ],
    }));
    const res = runCli(root, allowPath, allowPath);
    assert.equal(res.status, 1, res.output);
    assert.match(res.output, /\[STALE-ALLOWLIST\].*deleted_stub_color\.png.*no longer exists/i, res.output);
  });
});

test('6c. Stale allowlist entry for UPGRADED passing asset FAILS exit 1', () => {
  withFixture(root => {
    // Asset at the legacy path has now been upgraded to a real high-res 20% coverage flipbook!
    writeFixtureFile(root, 'godot/fx/atlases/weapons/upgraded_color.png', GOOD_RGBA_1024);
    const allowPath = writeFixtureFile(root, 'allow.json', JSON.stringify({
      schema_version: 1,
      entries: [
        {
          id: 'godot/fx/atlases/weapons/upgraded_color.png',
          kind: 'png',
          issue: 3563,
          sha256: lint.sha256Buffer(EMPTY_DOT_RGBA_1024),
          reason: 'previously low coverage',
        },
      ],
    }));
    const res = runCli(root, allowPath, allowPath);
    assert.equal(res.status, 1, res.output);
    assert.match(res.output, /\[STALE-ALLOWLIST\].*upgraded_color\.png.*now passes quality bar/i, res.output);
  });
});

test('6d. Replacing allowlisted stub with a DIFFERENT bad stub (SHA-256 mismatch) FAILS exit 1', () => {
  withFixture(root => {
    // Different bad PNG bytes written to the same allowlisted path.
    writeFixtureFile(root, 'godot/fx/atlases/weapons/replaced_stub_color.png', EMPTY_DOT_RGBA_1024_ALT);
    const allowPath = writeFixtureFile(root, 'allow.json', JSON.stringify({
      schema_version: 1,
      entries: [
        {
          id: 'godot/fx/atlases/weapons/replaced_stub_color.png',
          kind: 'png',
          issue: 3563,
          sha256: lint.sha256Buffer(EMPTY_DOT_RGBA_1024),
          reason: 'original frozen legacy stub',
        },
      ],
    }));
    const res = runCli(root, allowPath, allowPath);
    assert.equal(res.status, 1, res.output);
    assert.match(res.output, /\[CHANGED-STUB\].*replaced_stub_color\.png.*bytes\/content changed/i, res.output);
  });
});

test('6e. Upgrading one event in registry.json does NOT invalidate unrelated frozen legacy events', () => {
  withFixture(root => {
    const legacyEvent = { faction: 'voidsworn', maps: { flash: { pixels: 1024 } } };
    const origReg = {
      revision: 'r2',
      mode: 'cpu-smoke',
      events: {
        sunward_death: legacyEvent,
        sunward_heavy_hit: { faction: 'voidsworn', maps: { core: { pixels: 1024 } } },
      },
    };
    writeFixtureFile(root, 'godot/fx/atlases/layer_pilots/registry.json', JSON.stringify(origReg));
    const origScan = lint.scanAtlases(root);
    const deathUnit = origScan.unitsById.get('godot/fx/atlases/layer_pilots/registry.json#sunward_death');
    assert.ok(deathUnit && deathUnit.violations.length > 0);

    // Upgrade sunward_heavy_hit to optix-full and remove its allowlist entry, keeping only sunward_death allowlisted.
    const nextReg = {
      revision: 'r2',
      mode: 'cpu-smoke',
      events: {
        sunward_death: legacyEvent,
        sunward_heavy_hit: { faction: 'voidsworn', mode: 'optix-full', maps: { core: { pixels: 1536 } } },
      },
    };
    writeFixtureFile(root, 'godot/fx/atlases/layer_pilots/registry.json', JSON.stringify(nextReg));
    const allowPath = writeFixtureFile(root, 'allow.json', JSON.stringify({
      schema_version: 1,
      entries: [
        {
          id: deathUnit.id,
          kind: 'manifest',
          issue: 3562,
          sha256: deathUnit.sha256,
          reason: deathUnit.violations.join('; '),
        },
      ],
    }));
    const res = runCli(root, allowPath, allowPath);
    assert.equal(res.status, 0, res.output);
    assert.match(res.stdout, /legacy burn-down allowlist=1 \(#3562=1\)/, res.output);
  });
});

test('7a. Artoo regression: 512x512 RGBA flipbook with only 1 of 16 tiles opaque (mean 6.25%, peak 100%) FAILS exit 1', () => {
  const oneTilePng = makePng(512, 512, 6, (x, y) => {
    if (x < 128 && y < 128) return [255, 220, 120, 255];
    return [0, 0, 0, 0];
  });
  withFixture(root => {
    writeFixtureFile(root, 'godot/fx/atlases/weapons/one_tile_only_color.png', oneTilePng);
    const res = runCli(root, 'none');
    assert.equal(res.status, 1, res.output);
    assert.match(res.output, /sparse flipbook active_tiles=1\/16/i, res.output);
  });
});

test('7b. Flipbook with intentional blank lead-in and fade frames (12 of 16 active tiles) PASSES exit 0', () => {
  const leadFadePng = makePng(512, 512, 6, (x, y) => {
    const col = Math.floor(x / 128);
    const row = Math.floor(y / 128);
    const tileIdx = row * 4 + col;
    if (tileIdx < 2 || tileIdx >= 14) return [0, 0, 0, 0];
    const lx = x % 128;
    const ly = y % 128;
    if (lx >= 32 && lx < 96 && ly >= 32 && ly < 96) return [255, 190, 90, 240];
    return [0, 0, 0, 0];
  });
  withFixture(root => {
    writeFixtureFile(root, 'godot/fx/atlases/weapons/lead_fade_color.png', leadFadePng);
    const res = runCli(root, 'none');
    assert.equal(res.status, 0, res.output);
  });
});

test('7c. Non-animated *_surface.png with localized pattern (only 2 of 16 cells bright, mean 12.5%) PASSES exit 0', () => {
  const surfPng = makePng(512, 512, 2, (x, y) => {
    if (x < 256 && y < 128) return [200, 160, 110];
    return [0, 0, 0];
  });
  withFixture(root => {
    writeFixtureFile(root, 'godot/fx/atlases/shields/custom_surface.png', surfPng);
    const res = runCli(root, 'none');
    assert.equal(res.status, 0, res.output);
  });
});

test('7d. Artoo rectangular regression: 512x516 RGBA flipbook with 1 of 16 tiles (128x129) opaque FAILS exit 1', () => {
  const rectOneTilePng = makePng(512, 516, 6, (x, y) => {
    if (x < 128 && y < 129) return [255, 220, 120, 255];
    return [0, 0, 0, 0];
  });
  withFixture(root => {
    writeFixtureFile(root, 'godot/fx/atlases/weapons/rect_one_tile_color.png', rectOneTilePng);
    const res = runCli(root, 'none');
    assert.equal(res.status, 1, res.output);
    assert.match(res.output, /sparse flipbook active_tiles=1\/16/i, res.output);
  });
});

test('7e. Non-4x4-divisible flipbook dimensions (513x513) FAIL exit 1 while non-4x4 surface passes', () => {
  const nonGridFlip = makePng(513, 513, 6, () => [255, 190, 90, 240]);
  const nonGridSurf = makePng(513, 513, 2, () => [200, 160, 110]);
  withFixture(root => {
    writeFixtureFile(root, 'godot/fx/atlases/weapons/bad_grid_color.png', nonGridFlip);
    const res1 = runCli(root, 'none');
    assert.equal(res1.status, 1, res1.output);
    assert.match(res1.output, /unsupported flipbook grid dimensions 513x513/i, res1.output);
  });
  withFixture(root => {
    writeFixtureFile(root, 'godot/fx/atlases/shields/odd_surface.png', nonGridSurf);
    const res2 = runCli(root, 'none');
    assert.equal(res2.status, 0, res2.output);
  });
});

// ---------- Test 8: Codex review regressions (mixed manifests, baseline lock, PNG tRNS, malformed entries) ----------

test('8a. Codex regression: mixed manifest scans unmatched variants/atlas entries (storm variants.a.status=placeholder FAILS)', () => {
  withFixture(root => {
    const mixedStorm = {
      issue: 1360,
      frames: 16,
      grid: 4,
      cell: 256,
      variants: {
        a: { code: 'STB-A', name: 'Forked', status: 'placeholder', file: 'bolt_a.png' },
      },
      source: {
        records: [
          { name: 'Forked', tile: 256, cycles_samples: 32, device: ['NVIDIA GeForce RTX 5080'] },
        ],
      },
    };
    writeFixtureFile(root, 'godot/fx/atlases/storm/bake_manifest.json', JSON.stringify(mixedStorm));
    const res = runCli(root, 'none');
    assert.equal(res.status, 1, res.output);
    assert.match(res.output, /storm\/bake_manifest\.json#container:variants\.a.*variants\.a\.status="placeholder" forbidden/i, res.output);
  });
});

test('8b. Codex regression: new waivers and re-pins against trusted baseline FAIL exit 1 while burn-down PASSES', () => {
  withFixture(root => {
    const legacyManifest = JSON.stringify({ mode: 'cpu-smoke', tile_px: 128 });
    const newBadManifest = JSON.stringify({ mode: 'cpu-smoke', tile_px: 256 });
    const repinnedBadManifest = JSON.stringify({ mode: 'cpu-smoke', tile_px: 128, note: 'changed' });
    writeFixtureFile(root, 'godot/fx/atlases/death/old_stub/bake.json', legacyManifest);
    const oldUnit = lint.scanAtlases(root).unitsById.get('godot/fx/atlases/death/old_stub/bake.json');
    assert.ok(oldUnit && oldUnit.violations.length > 0);

    const baseAllowPath = writeFixtureFile(root, 'baseline_allow.json', JSON.stringify({
      schema_version: 1,
      entries: [
        {
          id: oldUnit.id,
          kind: 'manifest',
          issue: 3562,
          sha256: oldUnit.sha256,
          reason: 'legacy stub',
        },
      ],
    }));

    // Case 1: Add a brand-new cpu-smoke manifest AND try to add its waiver to the proposed allowlist.
    writeFixtureFile(root, 'godot/fx/atlases/weapons/sneaky/bake.json', newBadManifest);
    const sneakyUnit = lint.scanAtlases(root).unitsById.get('godot/fx/atlases/weapons/sneaky/bake.json');
    const addedAllowPath = writeFixtureFile(root, 'allow_added.json', JSON.stringify({
      schema_version: 1,
      entries: [
        { id: oldUnit.id, kind: 'manifest', issue: 3562, sha256: oldUnit.sha256, reason: 'legacy stub' },
        { id: sneakyUnit.id, kind: 'manifest', issue: 3563, sha256: sneakyUnit.sha256, reason: 'sneaky new waiver' },
      ],
    }));
    const rAddedExplicit = runCli(root, addedAllowPath, baseAllowPath);
    assert.equal(rAddedExplicit.status, 1, rAddedExplicit.output);
    assert.match(rAddedExplicit.output, /\[UNAUTHORIZED-WAIVER\].*weapons\/sneaky\/bake\.json/i, rAddedExplicit.output);

    // Also fails WITHOUT --baseline (auto-checks against repo's trusted git baseline).
    const rAddedAuto = runCli(root, addedAllowPath);
    assert.equal(rAddedAuto.status, 1, rAddedAuto.output);
    assert.match(rAddedAuto.output, /\[UNAUTHORIZED-WAIVER\].*weapons\/sneaky\/bake\.json/i, rAddedAuto.output);

    // Case 2: Modify existing legacy stub and try to re-pin its sha256 in the proposed allowlist.
    fs.unlinkSync(path.join(root, 'godot', 'fx', 'atlases', 'weapons', 'sneaky', 'bake.json'));
    writeFixtureFile(root, 'godot/fx/atlases/death/old_stub/bake.json', repinnedBadManifest);
    const repinnedUnit = lint.scanAtlases(root).unitsById.get('godot/fx/atlases/death/old_stub/bake.json');
    const repinnedAllowPath = writeFixtureFile(root, 'allow_repinned.json', JSON.stringify({
      schema_version: 1,
      entries: [
        { id: repinnedUnit.id, kind: 'manifest', issue: 3562, sha256: repinnedUnit.sha256, reason: 'repinned' },
      ],
    }));
    const rRepinned = runCli(root, repinnedAllowPath, baseAllowPath);
    assert.equal(rRepinned.status, 1, rRepinned.output);
    assert.match(rRepinned.output, /\[REPINNED-WAIVER\].*death\/old_stub\/bake\.json/i, rRepinned.output);

    // Case 3: Pure burn-down (fix legacy stub and remove its entry from proposed allowlist) PASSES.
    writeFixtureFile(root, 'godot/fx/atlases/death/old_stub/bake.json', JSON.stringify({ mode: 'optix-full', tile_px: 512, samples: 32 }));
    const burnedAllowPath = writeFixtureFile(root, 'allow_burned.json', JSON.stringify({ schema_version: 1, entries: [] }));
    const rBurned = runCli(root, burnedAllowPath, baseAllowPath);
    assert.equal(rBurned.status, 0, rBurned.output);
  });
});

test('8c. Codex regression: RGB and grayscale PNG tRNS transparency keys are honored', () => {
  const trnsWhiteRgb = Buffer.from([0, 255, 0, 255, 0, 255]);
  const transparentRgb = makePng(512, 512, 2, () => [255, 255, 255], 0, trnsWhiteRgb);
  const trnsGray200 = Buffer.from([0, 200]);
  const transparentGray = makePng(512, 512, 0, () => 200, 0, trnsGray200);
  const trnsBlackRgb = Buffer.from([0, 0, 0, 0, 0, 0]);
  const validTrnsRgb = makePng(512, 512, 2, (x, y) => {
    const lx = x % 128;
    const ly = y % 128;
    if (lx >= 32 && lx < 96 && ly >= 32 && ly < 96) return [255, 190, 90];
    return [0, 0, 0];
  }, 0, trnsBlackRgb);

  withFixture(root => {
    writeFixtureFile(root, 'godot/fx/atlases/weapons/trns_empty_rgb_color.png', transparentRgb);
    const r1 = runCli(root, 'none');
    assert.equal(r1.status, 1, r1.output);
    assert.match(r1.output, /low coverage mean=0\.00%.*\(alpha\)/i, r1.output);
    assert.match(r1.output, /sparse flipbook active_tiles=0\/16/i, r1.output);
  });
  withFixture(root => {
    writeFixtureFile(root, 'godot/fx/atlases/weapons/trns_empty_gray_color.png', transparentGray);
    const r2 = runCli(root, 'none');
    assert.equal(r2.status, 1, r2.output);
    assert.match(r2.output, /low coverage mean=0\.00%.*\(alpha\)/i, r2.output);
  });
  withFixture(root => {
    writeFixtureFile(root, 'godot/fx/atlases/weapons/trns_valid_rgb_color.png', validTrnsRgb);
    const r3 = runCli(root, 'none');
    assert.equal(r3.status, 0, r3.output);
  });
});

test('8d. Codex regression: malformed null event and record entries fail and keep inherited root checks', () => {
  withFixture(root => {
    const badReg = {
      mode: 'cpu-smoke',
      events: {
        broken_event: null,
      },
    };
    writeFixtureFile(root, 'godot/fx/atlases/layer_pilots/registry.json', JSON.stringify(badReg));
    const r1 = runCli(root, 'none');
    assert.equal(r1.status, 1, r1.output);
    assert.match(r1.output, /broken_event.*malformed entry/i, r1.output);
    assert.match(r1.output, /mode="cpu-smoke" forbidden \(inherited from root\)/i, r1.output);
  });
  withFixture(root => {
    const badRecs = {
      mode: 'cpu-smoke',
      source: {
        records: [null],
      },
    };
    writeFixtureFile(root, 'godot/fx/atlases/weapons/bad_records_manifest.json', JSON.stringify(badRecs));
    const r2 = runCli(root, 'none');
    assert.equal(r2.status, 1, r2.output);
    assert.match(r2.output, /record_0.*malformed entry/i, r2.output);
    assert.match(r2.output, /mode="cpu-smoke" forbidden \(inherited from root\)/i, r2.output);
  });
});

test('8e. Artoo & Codex regression: shallow main with CI_PLAN_MAIN=HEAD fails closed [BASELINE-UNPROVABLE]; 2-commit main verifies against HEAD~1 (bootstrap + burn-down + prepare_tree.sh)', () => {
  const { execFileSync } = require('node:child_process');
  const { pathToFileURL } = require('node:url');
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'vfx-lint-shallow-'));
  try {
    const originDir = path.join(tmpDir, 'origin');
    fs.mkdirSync(originDir, { recursive: true });
    const git = (cwd, ...args) => execFileSync('git', [
      '-c', 'user.name=CI Fixture',
      '-c', 'user.email=ci@example.invalid',
      '-c', 'commit.gpgsign=false',
      ...args,
    ], { cwd, encoding: 'utf8', windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] }).trim();

    git(originDir, 'init', '-q', '-b', 'main');
    writeFixtureFile(originDir, 'godot/fx/atlases/death/old_stub/bake.json', JSON.stringify({ mode: 'cpu-smoke', tile_px: 128 }));
    git(originDir, 'add', '.');
    git(originDir, 'commit', '-qm', 'base with legacy stub');
    const c1 = git(originDir, 'rev-parse', 'HEAD');

    const oldUnit = lint.scanAtlases(originDir).unitsById.get('godot/fx/atlases/death/old_stub/bake.json');
    assert.ok(oldUnit && oldUnit.violations.length > 0);
    const baseAllowDoc = {
      schema_version: 1,
      entries: [
        { id: oldUnit.id, kind: 'manifest', issue: 3562, sha256: oldUnit.sha256, reason: 'legacy stub' },
      ],
    };
    const allowRel = 'contrib/opus/tools/vfx_legacy_stub_allowlist.json';
    writeFixtureFile(originDir, allowRel, JSON.stringify(baseAllowDoc, null, 2));
    git(originDir, 'add', '.');
    git(originDir, 'commit', '-qm', 'install allowlist');
    const c2 = git(originDir, 'rev-parse', 'HEAD');

    // Commit 3 sneaks a brand-new stub + unauthorized waiver onto main.
    writeFixtureFile(originDir, 'godot/fx/atlases/weapons/sneaky/bake.json', JSON.stringify({ mode: 'cpu-smoke', tile_px: 256 }));
    const sneakyUnit = lint.scanAtlases(originDir).unitsById.get('godot/fx/atlases/weapons/sneaky/bake.json');
    const sneakyAllowDoc = {
      schema_version: 1,
      entries: [
        ...baseAllowDoc.entries,
        { id: sneakyUnit.id, kind: 'manifest', issue: 3563, sha256: sneakyUnit.sha256, reason: 'sneaky waiver' },
      ],
    };
    writeFixtureFile(originDir, allowRel, JSON.stringify(sneakyAllowDoc, null, 2));
    git(originDir, 'add', '.');
    git(originDir, 'commit', '-qm', 'rogue waiver on main');
    const c3 = git(originDir, 'rev-parse', 'HEAD');

    // 1. Depth-1 shallow checkout at c3 with CI_PLAN_MAIN=HEAD MUST FAIL CLOSED ([BASELINE-UNPROVABLE]), never HEAD-to-HEAD!
    const shallowBad = path.join(tmpDir, 'shallow_bad');
    git(tmpDir, 'clone', '-q', '--no-local', '--depth=1', pathToFileURL(originDir).href, shallowBad);
    const resShallowBad = lint.runLint({
      root: shallowBad,
      allowlistPath: path.join(shallowBad, ...allowRel.split('/')),
      gitPin: c3,
    });
    assert.equal(resShallowBad.ok, false, 'depth-1 shallow main must fail closed when ~1 is missing');
    assert.equal(resShallowBad.baselineMode, 'shallow-head-unprovable');
    assert.match(resShallowBad.errors.join('\n'), /\[BASELINE-UNPROVABLE\]/i);

    // 2. Depth-2 checkout at c3 with CI_PLAN_MAIN=HEAD compares against c2 and rejects the rogue waiver!
    const depth2Bad = path.join(tmpDir, 'depth2_bad');
    git(tmpDir, 'clone', '-q', '--no-local', '--depth=2', pathToFileURL(originDir).href, depth2Bad);
    const resDepth2Bad = lint.runLint({
      root: depth2Bad,
      allowlistPath: path.join(depth2Bad, ...allowRel.split('/')),
      gitPin: c3,
    });
    assert.equal(resDepth2Bad.ok, false, '2-commit main with rogue waiver must fail against HEAD~1');
    assert.match(resDepth2Bad.errors.join('\n'), /\[UNAUTHORIZED-WAIVER\].*weapons\/sneaky\/bake\.json/i);

    // 3. First-install commit c2 (parent c1 has no allowlist yet) bootstrap-verifies against c1 and PASSES!
    git(originDir, 'checkout', '-q', '--detach', c2);
    const resBootstrapMain = lint.runLint({
      root: originDir,
      allowlistPath: path.join(originDir, ...allowRel.split('/')),
      gitPin: c2,
    });
    assert.equal(resBootstrapMain.ok, true, 'first-install commit on main must bootstrap-verify against HEAD~1: ' + resBootstrapMain.errors.join('\n'));
    assert.equal(resBootstrapMain.baselineMode, 'git-bootstrap-tree');

    // 4. prepare_tree.sh on a depth-1 shallow refs/heads/main checkout fetches depth=2 and hydrates a DISTINCT
    //    parent allowlist blob (burn-down commit), proving offline lint PASSES even with lazy fetch broken!
    git(originDir, 'checkout', '-q', 'main');
    git(originDir, 'reset', '--hard', c1);
    writeFixtureFile(originDir, 'godot/fx/atlases/death/second_stub/bake.json', JSON.stringify({ mode: 'cpu-smoke', tile_px: 128 }));
    const secondUnit = lint.scanAtlases(originDir).unitsById.get('godot/fx/atlases/death/second_stub/bake.json');
    assert.ok(secondUnit && secondUnit.violations.length > 0);
    const twoStubAllow = {
      schema_version: 1,
      entries: [
        { id: oldUnit.id, kind: 'manifest', issue: 3562, sha256: oldUnit.sha256, reason: 'legacy stub 1' },
        { id: secondUnit.id, kind: 'manifest', issue: 3562, sha256: secondUnit.sha256, reason: 'legacy stub 2' },
      ],
    };
    writeFixtureFile(originDir, allowRel, JSON.stringify(twoStubAllow, null, 2));
    git(originDir, 'add', '.');
    git(originDir, 'commit', '-qm', 'parent with 2 allowlist entries');
    const cTwoAllow = git(originDir, 'rev-parse', 'HEAD');

    // Follow-up burn-down commit replaces second_stub and shrinks the allowlist (distinct blob from HEAD~1!).
    writeFixtureFile(originDir, 'godot/fx/atlases/death/second_stub/bake.json', JSON.stringify({ mode: 'optix-full', tile_px: 512, samples: 32 }));
    writeFixtureFile(originDir, allowRel, JSON.stringify(baseAllowDoc, null, 2));
    git(originDir, 'add', '.');
    git(originDir, 'commit', '-qm', 'burn down second stub on main');
    const cClean = git(originDir, 'rev-parse', 'HEAD');
    const cCleanTree = git(originDir, 'rev-parse', 'HEAD^{tree}');
    assert.notEqual(
      git(originDir, 'rev-parse', `${cTwoAllow}:${allowRel}`),
      git(originDir, 'rev-parse', `${cClean}:${allowRel}`),
      'parent and child allowlist blobs must be distinct for partial-clone hydration proof'
    );
    git(originDir, 'config', 'uploadpack.allowFilter', 'true');
    git(originDir, 'config', 'uploadpack.allowAnySHA1InWant', 'true');

    const shallowPrep = path.join(tmpDir, 'shallow_prep');
    git(tmpDir, 'clone', '-q', '--no-local', '--depth=1', '--filter=blob:none', pathToFileURL(originDir).href, shallowPrep);
    const bashExe = process.platform === 'win32'
      ? path.join(process.env.ProgramFiles, 'Git', 'bin', 'bash.exe')
      : 'sh';
    const prepScript = path.resolve(__dirname, '../../../tools/ci/prepare_tree.sh').replace(/\\/g, '/');
    const prepRes = spawnSync(bashExe, [prepScript], {
      cwd: shallowPrep,
      encoding: 'utf8',
      windowsHide: true,
      // Git Bash starts several subprocesses to hydrate the parent on a busy Windows host.
      timeout: process.platform === 'win32' ? 180000 : 30000,
      env: {
        ...process.env,
        GITHUB_REF: 'refs/heads/main',
        GITHUB_SHA: cClean,
        PINNED_MAIN: cClean,
        MERGED_TREE: cCleanTree,
      },
    });
    assert.ifError(prepRes.error);
    assert.equal(prepRes.status, 0, 'prepare_tree.sh failed on shallow main:\n' + prepRes.stdout + prepRes.stderr);
    // Break origin URL so any unhydrated lazy fetch MUST fail instead of masking missing hydration!
    git(shallowPrep, 'remote', 'set-url', 'origin', pathToFileURL(path.join(tmpDir, 'missing_origin')).href);
    const resAfterPrep = lint.runLint({
      root: shallowPrep,
      allowlistPath: path.join(shallowPrep, ...allowRel.split('/')),
      gitPin: cClean,
    });
    assert.equal(resAfterPrep.ok, true, 'after prepare_tree.sh, offline main burn-down must pass from hydrated HEAD~1 blob: ' + resAfterPrep.errors.join('\n'));
    assert.equal(resAfterPrep.baselineMode, 'git-allowlist');

    // 5. Partial clone WITHOUT parent blob hydration and broken origin MUST fail closed [BASELINE-UNPROVABLE],
    //    NEVER falling back to git-bootstrap-tree when ALLOWLIST_REL is listed in HEAD~1's tree!
    const unhydratedClone = path.join(tmpDir, 'unhydrated_clone');
    git(tmpDir, 'clone', '-q', '--no-local', '--depth=2', '--filter=blob:none', pathToFileURL(originDir).href, unhydratedClone);
    git(unhydratedClone, 'remote', 'set-url', 'origin', pathToFileURL(path.join(tmpDir, 'missing_origin')).href);
    const resUnhydrated = lint.runLint({
      root: unhydratedClone,
      allowlistPath: path.join(unhydratedClone, ...allowRel.split('/')),
      gitPin: cClean,
    });
    assert.equal(resUnhydrated.ok, false, 'unreadable listed baseline allowlist blob must fail closed');
    assert.equal(resUnhydrated.baselineMode, 'unreadable-baseline-blob');
    assert.match(resUnhydrated.errors.join('\n'), /\[BASELINE-UNPROVABLE\]/i);
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
  }
});

test('8f. Codex regression: record named variants.a or container:variants.a NEVER hides distinct variants.a placeholder', () => {
  withFixture(root => {
    const colliding = {
      variants: {
        a: { status: 'placeholder', file: 'bolt_a.png' },
      },
      source: {
        records: [
          { name: 'variants.a', tile: 256, cycles_samples: 32, device: ['NVIDIA GeForce RTX 5080'] },
        ],
      },
    };
    writeFixtureFile(root, 'godot/fx/atlases/storm/collide_manifest.json', JSON.stringify(colliding));
    const r1 = runCli(root, 'none');
    assert.equal(r1.status, 1, r1.output);
    assert.match(r1.output, /collide_manifest\.json#container:variants\.a.*variants\.a\.status="placeholder" forbidden/i, r1.output);
  });
  withFixture(root => {
    const adversarial = {
      variants: {
        a: { status: 'placeholder', file: 'bolt_a.png' },
      },
      source: {
        records: [
          { name: 'container:variants.a', tile: 256, cycles_samples: 32, device: ['NVIDIA GeForce RTX 5080'] },
        ],
      },
    };
    writeFixtureFile(root, 'godot/fx/atlases/storm/adv_manifest.json', JSON.stringify(adversarial));
    const r2 = runCli(root, 'none');
    assert.equal(r2.status, 1, r2.output);
    assert.match(r2.output, /unit id collision/i, r2.output);
    assert.match(r2.output, /variants\.a\.status="placeholder" forbidden/i, r2.output);
  });
});

test('8g. Codex regression: malformed null/empty events or records collections fail and keep owner/root diagnostics', () => {
  withFixture(root => {
    writeFixtureFile(root, 'godot/fx/atlases/weapons/null_records_manifest.json', JSON.stringify({
      source: { mode: 'cpu-smoke', records: null },
    }));
    const r1 = runCli(root, 'none');
    assert.equal(r1.status, 1, r1.output);
    assert.match(r1.output, /source\.records: malformed records collection/i, r1.output);
    assert.match(r1.output, /source\.mode="cpu-smoke" forbidden/i, r1.output);
  });
  withFixture(root => {
    writeFixtureFile(root, 'godot/fx/atlases/weapons/empty_bake_records_manifest.json', JSON.stringify({
      bake: { mode: 'cpu-smoke', records: [] },
    }));
    const r2 = runCli(root, 'none');
    assert.equal(r2.status, 1, r2.output);
    assert.match(r2.output, /bake\.records: malformed records collection/i, r2.output);
    assert.match(r2.output, /bake\.mode="cpu-smoke" forbidden/i, r2.output);
  });
  withFixture(root => {
    writeFixtureFile(root, 'godot/fx/atlases/layer_pilots/registry.json', JSON.stringify({
      mode: 'cpu-smoke',
      events: null,
    }));
    const r3 = runCli(root, 'none');
    assert.equal(r3.status, 1, r3.output);
    assert.match(r3.output, /events: malformed events collection/i, r3.output);
    assert.match(r3.output, /mode="cpu-smoke" forbidden/i, r3.output);
  });
  withFixture(root => {
    writeFixtureFile(root, 'godot/fx/atlases/layer_pilots/registry.json', JSON.stringify({
      events: {},
    }));
    const r4 = runCli(root, 'none');
    assert.equal(r4.status, 1, r4.output);
    assert.match(r4.output, /events: malformed events collection \(expected non-empty JSON object, got empty object\)/i, r4.output);
  });
  // Codex r3 regression: valid events must NOT mask malformed source.records (with bad source.mode),
  // and valid source.records must NOT mask malformed bake.records (with bad bake.mode).
  withFixture(root => {
    writeFixtureFile(root, 'godot/fx/atlases/layer_pilots/registry.json', JSON.stringify({
      events: {
        valid_ev: { mode: 'optix-full', tile_px: 512, samples: 32 },
      },
      source: { mode: 'cpu-smoke', records: null },
    }));
    const r5 = runCli(root, 'none');
    assert.equal(r5.status, 1, r5.output);
    assert.match(r5.output, /source\.records: malformed records collection/i, r5.output);
    assert.match(r5.output, /source\.mode="cpu-smoke" forbidden/i, r5.output);
  });
  withFixture(root => {
    writeFixtureFile(root, 'godot/fx/atlases/weapons/mixed_records_manifest.json', JSON.stringify({
      source: {
        records: [{ name: 'ok_rec', mode: 'optix-full', tile: 512, samples: 32 }],
      },
      bake: { mode: 'cpu-smoke', records: [] },
    }));
    const r6 = runCli(root, 'none');
    assert.equal(r6.status, 1, r6.output);
    assert.match(r6.output, /bake\.records: malformed records collection/i, r6.output);
    assert.match(r6.output, /bake\.mode="cpu-smoke" forbidden/i, r6.output);
  });
});

console.log('---');
if (failed > 0) {
  console.log(`FAIL: vfx_bake_quality_lint_tests had ${failed} failure(s) of ${passed + failed}`);
  process.exit(1);
}
console.log(`PASS: vfx_bake_quality_lint_tests passed all ${passed} isolated TEMP fixture test(s)`);
