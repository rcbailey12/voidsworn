'use strict';
// Issue 3139 / Issue 3503: registry gate for OPUS3139_DEATH.bat.
// Fails unless:
// 1. An external bake receipt (--receipt <path/to/meridian_event.json>) is provided and names at least one layer.
// 2. godot/fx/atlases/layer_pilots/registry.json has events.meridian_death in mode "optix-full"
//    with all five 1536 px Option B maps (flash, arc, pop, sparks, smoke), lossless .import files,
//    and every PNG on disk matching its registry SHA-256.
// 3. For every layer named in the external receipt, all three channels (color, flow, thickness) are
//    present in the receipt and on disk with matching SHA-256, and if the receipt specifies `variants`
//    for a layer, the registry row matches it. Layers not in the receipt keep their current registry hashes.
const crypto = require('crypto');
const fs = require('fs');
const path = require('path');

const LAYERS = ['flash', 'arc', 'pop', 'sparks', 'smoke'];
const LAYER_SET = new Set(LAYERS);
const CHANNELS = ['color', 'flow', 'thickness'];
const FULL_PIXELS = 1536;
const SHA256_RE = /^[0-9a-f]{64}$/;
const IMPORT_FLAGS = [
  'compress/mode=0',
  'mipmaps/generate=false',
  'process/fix_alpha_border=false',
  'process/premult_alpha=false',
];

function sha256(filePath) {
  return crypto.createHash('sha256').update(fs.readFileSync(filePath)).digest('hex');
}

function isPlainObject(v) {
  return Boolean(v) && typeof v === 'object' && !Array.isArray(v);
}

function parseArgs(argv) {
  let repoRoot = process.cwd();
  let receiptPath = null;
  let positionalCount = 0;
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (arg === '--receipt') {
      if (i + 1 >= argv.length || !argv[i + 1] || argv[i + 1].startsWith('-')) {
        return { error: '--receipt requires a path to meridian_event.json' };
      }
      receiptPath = path.resolve(argv[++i]);
    } else if (arg.startsWith('--receipt=')) {
      const val = arg.slice('--receipt='.length);
      if (!val) {
        return { error: '--receipt requires a path to meridian_event.json' };
      }
      receiptPath = path.resolve(val);
    } else if (arg.startsWith('-')) {
      return { error: `unknown option: ${arg}` };
    } else {
      if (positionalCount > 0) {
        return { error: `unexpected extra argument: ${arg}` };
      }
      repoRoot = path.resolve(arg);
      positionalCount++;
    }
  }
  return { repoRoot, receiptPath };
}

function main() {
  const parsed = parseArgs(process.argv.slice(2));
  if (parsed.error) {
    console.error(`FAIL: ${parsed.error}`);
    process.exit(1);
  }
  const { repoRoot, receiptPath } = parsed;
  const pilotDir = path.join(repoRoot, 'godot', 'fx', 'atlases', 'layer_pilots');
  const regPath = path.join(pilotDir, 'registry.json');
  const errors = [];

  if (!receiptPath) {
    console.error('FAIL: missing required external bake receipt (pass --receipt <path/to/meridian_event.json>)');
    process.exit(1);
  }
  if (!fs.existsSync(receiptPath) || !fs.statSync(receiptPath).isFile()) {
    console.error(`FAIL: external bake receipt file not found: ${receiptPath}`);
    process.exit(1);
  }
  if (path.resolve(receiptPath) === path.resolve(regPath)) {
    console.error(`FAIL: external bake receipt must not be registry.json itself: ${receiptPath}`);
    process.exit(1);
  }
  let extReceipt;
  try {
    extReceipt = JSON.parse(fs.readFileSync(receiptPath, 'utf8'));
  } catch (err) {
    console.error(`FAIL: external bake receipt is not valid JSON (${receiptPath}): ${err.message}`);
    process.exit(1);
  }
  if (!isPlainObject(extReceipt)) {
    console.error(`FAIL: external bake receipt must be a JSON object: ${receiptPath}`);
    process.exit(1);
  }

  if (!fs.existsSync(regPath) || !fs.statSync(regPath).isFile()) {
    console.error(`FAIL: missing ${regPath}`);
    process.exit(1);
  }
  let reg;
  try {
    reg = JSON.parse(fs.readFileSync(regPath, 'utf8'));
  } catch (err) {
    console.error(`FAIL: registry.json is not valid JSON (${regPath}): ${err.message}`);
    process.exit(1);
  }
  const ev = reg && reg.events && reg.events.meridian_death;
  if (!isPlainObject(ev)) {
    console.error('FAIL: registry.json has no events.meridian_death');
    process.exit(1);
  }
  if (ev.mode !== 'optix-full') {
    errors.push(`events.meridian_death.mode must be "optix-full", got ${JSON.stringify(ev.mode)}`);
  }

  if (extReceipt.mode !== undefined && extReceipt.mode !== 'optix-full') {
    errors.push(`external receipt mode must be "optix-full", got ${JSON.stringify(extReceipt.mode)}`);
  }
  const extMaps = isPlainObject(extReceipt.maps) ? extReceipt.maps : null;
  if (!extMaps) {
    errors.push('external receipt has no maps object');
  }
  const receiptLayers = extMaps ? Object.keys(extMaps) : [];
  if (receiptLayers.length === 0) {
    errors.push('external receipt names no layers in maps');
  }
  for (const layer of receiptLayers) {
    if (!LAYER_SET.has(layer)) {
      errors.push(`external receipt names unknown layer "${layer}"`);
    }
  }
  if (extReceipt.partial_layers !== undefined) {
    if (!Array.isArray(extReceipt.partial_layers) || extReceipt.partial_layers.length === 0) {
      errors.push('external receipt partial_layers must be a non-empty array when present');
    } else {
      const partialSet = new Set();
      for (const layer of extReceipt.partial_layers) {
        if (typeof layer !== 'string' || !LAYER_SET.has(layer)) {
          errors.push(`external receipt partial_layers contains unknown layer ${JSON.stringify(layer)}`);
          continue;
        }
        partialSet.add(layer);
        if (!extMaps || !Object.prototype.hasOwnProperty.call(extMaps, layer)) {
          errors.push(`external receipt partial_layers names "${layer}" but maps.${layer} is missing`);
        }
      }
      for (const layer of receiptLayers) {
        if (LAYER_SET.has(layer) && !partialSet.has(layer)) {
          errors.push(`external receipt maps.${layer} is not listed in partial_layers`);
        }
      }
    }
  }

  const maps = isPlainObject(ev.maps) ? ev.maps : {};
  let verifiedFiles = 0;
  let verifiedReceiptFiles = 0;

  for (const layer of LAYERS) {
    const row = maps[layer];
    const inReceipt = Boolean(extMaps && Object.prototype.hasOwnProperty.call(extMaps, layer));
    const extRow = inReceipt ? extMaps[layer] : null;
    if (!isPlainObject(row)) {
      errors.push(`missing map "${layer}" in events.meridian_death.maps`);
      continue;
    }
    const wantKind = `lw_${layer}_meridian_death`;
    if (row.kind !== wantKind) {
      errors.push(`map "${layer}" kind must be "${wantKind}", got ${JSON.stringify(row.kind)}`);
    }
    if (row.pixels !== FULL_PIXELS) {
      errors.push(`map "${layer}" pixels must be ${FULL_PIXELS}, got ${JSON.stringify(row.pixels)}`);
    }
    const files = isPlainObject(row.files) ? row.files : null;
    if (!files) {
      errors.push(`map "${layer}" missing files sha256 receipt in registry.json`);
    }

    let extFiles = null;
    if (inReceipt) {
      if (!isPlainObject(extRow)) {
        errors.push(`external receipt map "${layer}" must be an object`);
      } else {
        if (extRow.kind !== undefined && extRow.kind !== wantKind) {
          errors.push(`external receipt map "${layer}" kind must be "${wantKind}", got ${JSON.stringify(extRow.kind)}`);
        }
        if (extRow.pixels !== undefined && extRow.pixels !== FULL_PIXELS) {
          errors.push(`external receipt map "${layer}" pixels must be ${FULL_PIXELS}, got ${JSON.stringify(extRow.pixels)}`);
        }
        if (Object.prototype.hasOwnProperty.call(extRow, 'variants') && extRow.variants !== undefined) {
          if (typeof extRow.variants !== 'number' || !Number.isInteger(extRow.variants) || extRow.variants < 1) {
            errors.push(`external receipt map "${layer}" has invalid variants ${JSON.stringify(extRow.variants)}`);
          } else if (row.variants !== extRow.variants) {
            const got = row.variants === undefined ? 'unset' : JSON.stringify(row.variants);
            errors.push(`variants mismatch on map "${layer}": receipt ${extRow.variants}, registry ${got}`);
          }
        } else if (row.variants !== undefined && row.variants !== 1) {
          errors.push(`variants mismatch on map "${layer}": receipt unset (1), registry ${JSON.stringify(row.variants)}`);
        }
        if (!isPlainObject(extRow.files)) {
          errors.push(`external receipt map "${layer}" missing files object`);
        } else {
          extFiles = extRow.files;
        }
      }
    }

    if (!files) {
      if (extFiles) {
        for (const ch of CHANNELS) {
          const extRec = extFiles[ch];
          if (!isPlainObject(extRec) || typeof extRec.sha256 !== 'string' || !SHA256_RE.test(extRec.sha256)) {
            errors.push(`external receipt map "${layer}/${ch}" missing valid sha256`);
          }
        }
      }
      continue;
    }

    for (const ch of CHANNELS) {
      const wantName = `${wantKind}_${ch}.png`;
      const rec = files[ch];
      const extRec = extFiles ? extFiles[ch] : null;
      let extShaOk = !inReceipt;
      if (inReceipt && extFiles) {
        if (!isPlainObject(extRec) || typeof extRec.sha256 !== 'string' || !SHA256_RE.test(extRec.sha256)) {
          errors.push(`external receipt map "${layer}/${ch}" missing valid sha256`);
        } else {
          extShaOk = true;
        }
      }
      if (!isPlainObject(rec) || typeof rec.name !== 'string' || !rec.name || typeof rec.sha256 !== 'string' || !SHA256_RE.test(rec.sha256)) {
        errors.push(`map "${layer}/${ch}" missing valid sha256 receipt entry`);
        continue;
      }
      if (rec.name !== wantName) {
        errors.push(`map "${layer}/${ch}" filename must be "${wantName}", got ${JSON.stringify(rec.name)}`);
      }
      if (extShaOk && extRec && extRec.name !== undefined && extRec.name !== rec.name) {
        errors.push(`external receipt filename mismatch on "${layer}/${ch}": receipt ${JSON.stringify(extRec.name)}, registry ${JSON.stringify(rec.name)}`);
      }
      const pngPath = path.join(pilotDir, wantKind, rec.name);
      if (!fs.existsSync(pngPath) || !fs.statSync(pngPath).isFile()) {
        errors.push(`missing atlas file: ${pngPath}`);
        continue;
      }
      const actual = sha256(pngPath);
      let fileOk = true;
      if (actual !== rec.sha256) {
        errors.push(`sha256 mismatch on ${rec.name}: registry ${rec.sha256}, disk ${actual}`);
        fileOk = false;
      }
      if (inReceipt && extShaOk && extRec) {
        if (extRec.sha256 !== actual) {
          errors.push(`external receipt mismatch on ${rec.name}: receipt ${extRec.sha256}, disk ${actual}`);
          fileOk = false;
        } else {
          verifiedReceiptFiles++;
        }
      }
      const impPath = pngPath + '.import';
      if (!fs.existsSync(impPath) || !fs.statSync(impPath).isFile()) {
        errors.push(`missing import sidecar: ${impPath}`);
        continue;
      }
      const impText = fs.readFileSync(impPath, 'utf8');
      for (const flag of IMPORT_FLAGS) {
        if (!impText.includes(flag)) {
          errors.push(`unsafe import settings in ${path.basename(impPath)}: missing ${flag}`);
          fileOk = false;
        }
      }
      if (fileOk) verifiedFiles++;
    }
  }

  if (errors.length) {
    for (const e of errors) console.error('FAIL: ' + e);
    process.exit(1);
  }
  console.log(
    `PASS: meridian_death registry gate (optix-full, ${LAYERS.length} layers, ${verifiedFiles} files verified, receipt ${verifiedReceiptFiles} files for [${receiptLayers.join(', ')}])`
  );
}

main();
