'use strict';
// Issue 3139 run 6 (Board 03:35 UTC Dec 9 addendum): registry gate for DEATH3139R6.
// Fails unless godot/fx/atlases/layer_pilots/registry.json has events.meridian_death in mode "optix-full"
// with all five 1536 px Option B maps (flash, arc, pop, sparks, smoke), lossless .import files, and every PNG
// matching its SHA-256 receipt (and optional external meridian_event.json receipt when --receipt is passed).
const crypto = require('crypto');
const fs = require('fs');
const path = require('path');

const LAYERS = ['flash', 'arc', 'pop', 'sparks', 'smoke'];
const CHANNELS = ['color', 'flow', 'thickness'];
const FULL_PIXELS = 1536;
const IMPORT_FLAGS = [
  'compress/mode=0',
  'mipmaps/generate=false',
  'process/fix_alpha_border=false',
  'process/premult_alpha=false',
];

function sha256(filePath) {
  return crypto.createHash('sha256').update(fs.readFileSync(filePath)).digest('hex');
}

function main() {
  const args = process.argv.slice(2);
  let repoRoot = process.cwd();
  let receiptPath = null;
  for (let i = 0; i < args.length; i++) {
    if (args[i] === '--receipt' && i + 1 < args.length) {
      receiptPath = path.resolve(args[++i]);
    } else if (!args[i].startsWith('-')) {
      repoRoot = path.resolve(args[i]);
    }
  }
  const pilotDir = path.join(repoRoot, 'godot', 'fx', 'atlases', 'layer_pilots');
  const regPath = path.join(pilotDir, 'registry.json');
  const errors = [];
  if (!fs.existsSync(regPath)) {
    console.error(`FAIL: missing ${regPath}`);
    process.exit(1);
  }
  const reg = JSON.parse(fs.readFileSync(regPath, 'utf8'));
  const ev = reg && reg.events && reg.events.meridian_death;
  if (!ev || typeof ev !== 'object') {
    console.error('FAIL: registry.json has no events.meridian_death');
    process.exit(1);
  }
  if (ev.mode !== 'optix-full') {
    errors.push(`events.meridian_death.mode must be "optix-full", got ${JSON.stringify(ev.mode)}`);
  }
  let extReceipt = null;
  if (receiptPath) {
    if (!fs.existsSync(receiptPath)) {
      errors.push(`external bake receipt not found: ${receiptPath}`);
    } else {
      extReceipt = JSON.parse(fs.readFileSync(receiptPath, 'utf8'));
    }
  }
  const maps = ev.maps || {};
  let verifiedFiles = 0;
  for (const layer of LAYERS) {
    const row = maps[layer];
    if (!row || typeof row !== 'object') {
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
    const files = row.files;
    if (!files || typeof files !== 'object') {
      errors.push(`map "${layer}" missing files sha256 receipt in registry.json`);
      continue;
    }
    const extFiles = extReceipt && extReceipt.maps && extReceipt.maps[layer] && extReceipt.maps[layer].files;
    for (const ch of CHANNELS) {
      const rec = files[ch];
      if (!rec || typeof rec.name !== 'string' || typeof rec.sha256 !== 'string' || !/^[0-9a-f]{64}$/.test(rec.sha256)) {
        errors.push(`map "${layer}/${ch}" missing valid sha256 receipt entry`);
        continue;
      }
      const pngPath = path.join(pilotDir, wantKind, rec.name);
      if (!fs.existsSync(pngPath)) {
        errors.push(`missing atlas file: ${pngPath}`);
        continue;
      }
      const actual = sha256(pngPath);
      if (actual !== rec.sha256) {
        errors.push(`sha256 mismatch on ${rec.name}: registry ${rec.sha256}, disk ${actual}`);
        continue;
      }
      if (extFiles && extFiles[ch] && extFiles[ch].sha256 !== actual) {
        errors.push(`external receipt mismatch on ${rec.name}: receipt ${extFiles[ch].sha256}, disk ${actual}`);
        continue;
      }
      const impPath = pngPath + '.import';
      if (!fs.existsSync(impPath)) {
        errors.push(`missing import sidecar: ${impPath}`);
        continue;
      }
      const impText = fs.readFileSync(impPath, 'utf8');
      for (const flag of IMPORT_FLAGS) {
        if (!impText.includes(flag)) {
          errors.push(`unsafe import settings in ${path.basename(impPath)}: missing ${flag}`);
        }
      }
      verifiedFiles++;
    }
  }
  if (errors.length) {
    for (const e of errors) console.error('FAIL: ' + e);
    process.exit(1);
  }
  console.log(`PASS: meridian_death registry gate (optix-full, ${LAYERS.length} layers, ${verifiedFiles} files verified)`);
}

main();
