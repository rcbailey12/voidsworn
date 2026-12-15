'use strict';
// Issue 3975 (Phase 1A, Ryan Dec 14 2026): the non-required Godot import cache shadow in checks.yml.
// Prepare Godot keeps its exact HEAD:godot key. This helper only serves the shadow job, which compares two cache
// strategies on the same merged tree and reports them; it never gates a merge and never touches ci-prepared-godot.
//   Winner: an import-inputs key (tracked asset blobs, tracked .import settings, project.godot, .gdignore files,
//           editor plugin.cfg files, the engine and the recipe) with a prefix restore-keys fallback.
//           It ignores .gd scripts, scenes, data files and untracked .uid sidecars: those never change an import.
//   Loser:  HEAD:godot as the primary key (as Prepare Godot does) plus one restore-keys prefix line. It keeps its own
//           key namespace, because Prepare Godot saves its exact key in the same run before the shadow starts, which
//           would fake an exact hit for every PR. The engine leads its key, so that one prefix line never restores a
//           cache made by another Godot build (Board on PR 3980).
// Godot keeps a source md5 for every import under .godot/imported and reimports what differs, so a key never decides
// correctness, only how much is reimported. The byte comparison against Prepare Godot's own import is the proof.
// Usage (repo root):
//   node tools/ci/import_shadow.js keys --engine <sha256> [--arm winner|loser]  key=value lines for GITHUB_OUTPUT; with
//                                                                                --arm also key= and prefix= for that arm
//   node tools/ci/import_shadow.js compare <baseline root> <arm root>            prints the parity JSON
//   node tools/ci/import_shadow.js summary [winner|loser]                        appends the table to GITHUB_STEP_SUMMARY;
//     BASELINE_CACHE_HIT (Prepare Godot's cache-hit output) labels the baseline row as a cold miss or an exact hit.
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');

// File types a Godot 4.7 importer reads. A type outside this list is never imported, so it never needs a new key.
const IMPORT_EXTS = new Set([
  'png', 'jpg', 'jpeg', 'webp', 'svg', 'bmp', 'tga', 'exr', 'hdr', 'ktx', 'dds',
  'ttf', 'otf', 'woff', 'woff2', 'ttc', 'otc', 'pfb', 'pfm', 'fnt', 'font',
  'glb', 'gltf', 'obj', 'fbx', 'dae', 'blend',
  'wav', 'ogg', 'mp3', 'csv', 'import',
]);
// The folders prepare_godot.sh hides with a temporary .gdignore before importing (keep the two lists in step).
const SKIP_DIRS = ['godot/fx/test/', 'godot/portraits/nemesis/', 'godot/portraits/alts/', 'godot/portraits/sheets/'];
// The scripts that decide how the import runs and how its cache is laid out.
const RECIPE_FILES = ['tools/ci/prepare_godot.sh', 'tools/ci/import_shadow.sh', 'tools/ci/import_shadow.js'];
const ARMS = ['winner', 'loser'];
const WINNER = 'godot-import-inputs-v1-';
const LOSER = 'godot-import-headtree-v1-';
// Never compared: Godot rewrites these with fresh ids or timestamps on every import, and only 9 of 756 scripts track a .uid.
const EXCLUDED = [/(^|\/)uid_cache\.bin$/, /(^|\/)filesystem_cache[^/]*$/, /\.uid$/];
const COMPARED_ROOT = 'godot/.godot/imported';

const sha256 = data => crypto.createHash('sha256').update(data).digest('hex');

// Parse `git ls-tree -r -z --full-tree HEAD -- godot` into { mode, type, blob, file } rows.
function parseLsTree(text) {
  return text.split('\0').filter(Boolean).map(entry => {
    const tab = entry.indexOf('\t');
    const [mode, type, blob] = entry.slice(0, tab).split(' ');
    return { mode, type, blob, file: entry.slice(tab + 1) };
  });
}

const extOf = file => {
  const base = file.slice(file.lastIndexOf('/') + 1);
  const dot = base.lastIndexOf('.');
  return dot > 0 ? base.slice(dot + 1).toLowerCase() : '';
};

// The rows that can change what `godot --headless --import` writes.
function selectImportInputs(rows) {
  const blobs = rows.filter(r => r.type === 'blob' && r.file.startsWith('godot/'));
  // A tracked .gdignore hides its folder from the importer: keep the marker itself, drop what it hides.
  const hidden = blobs.filter(r => r.file.endsWith('/.gdignore')).map(r => r.file.slice(0, -'.gdignore'.length));
  const skipped = file => SKIP_DIRS.some(dir => file.startsWith(dir));
  return blobs.filter(({ file }) => {
    if (skipped(file)) return false;
    if (file === 'godot/project.godot' || file.endsWith('/.gdignore')) return true;
    if (hidden.some(dir => file.startsWith(dir))) return false;
    if (file.startsWith('godot/addons/') && file.endsWith('/plugin.cfg')) return true;   // editor plugins run during import
    return IMPORT_EXTS.has(extOf(file));
  }).sort((a, b) => (a.file < b.file ? -1 : a.file > b.file ? 1 : 0));
}

function inputsHash(rows) {
  return sha256(selectImportInputs(rows).map(r => `${r.mode} ${r.blob}\t${r.file}\n`).join(''));
}

function recipeHash(recipeBlobs) {
  return sha256(RECIPE_FILES.map(file => `${recipeBlobs[file] || 'missing'}\t${file}\n`).join(''));
}

// Both arms' keys from the merged tree. engine is the sha256 of the exact Godot binary the import runs.
function cacheKeys({ rows, projectTree, engine, recipeBlobs }) {
  if (!/^[a-f0-9]{64}$/.test(engine || '')) throw new Error('engine must be the sha256 of the Godot binary');
  if (!/^[a-f0-9]{40}$/.test(projectTree || '')) throw new Error('projectTree must be the HEAD:godot tree id');
  const recipe = recipeHash(recipeBlobs);
  const winnerPrefix = `${WINNER}${engine.slice(0, 16)}-${recipe.slice(0, 16)}-`;
  const loserPrefix = `${LOSER}${engine.slice(0, 16)}-`;
  return {
    winner_key: winnerPrefix + inputsHash(rows),
    winner_prefix: winnerPrefix,
    loser_key: `${loserPrefix}${projectTree}-${recipe.slice(0, 16)}`,
    loser_prefix: loserPrefix,
    import_inputs: selectImportInputs(rows).length,
  };
}

function keysFromRepo(engine, cwd = process.cwd()) {
  const git = (...args) => execFileSync('git', args, { cwd, encoding: 'utf8', maxBuffer: 256 << 20, stdio: ['ignore', 'pipe', 'ignore'] });
  const rows = parseLsTree(git('ls-tree', '-r', '-z', '--full-tree', 'HEAD', '--', 'godot'));
  const recipeBlobs = {};
  for (const file of RECIPE_FILES) {
    try { recipeBlobs[file] = git('rev-parse', 'HEAD:' + file).trim(); } catch { /* a missing recipe file hashes as missing */ }
  }
  return cacheKeys({ rows, projectTree: git('rev-parse', 'HEAD:godot').trim(), engine, recipeBlobs });
}

const excluded = rel => EXCLUDED.some(re => re.test(rel));

// sha256 of every compared file under <root>/godot/.godot/imported, keyed by its path from the root.
function manifest(root) {
  const out = new Map();
  const walk = dir => {
    let entries;
    try { entries = fs.readdirSync(dir, { withFileTypes: true }); } catch { return; }
    for (const entry of entries) {
      const full = path.join(dir, entry.name);
      if (entry.isDirectory()) walk(full);
      else if (entry.isFile()) {
        const rel = path.relative(root, full).split(path.sep).join('/');
        if (!excluded(rel)) out.set(rel, sha256(fs.readFileSync(full)));
      }
    }
  };
  walk(path.join(root, COMPARED_ROOT));
  return out;
}

function compareManifests(baseline, arm) {
  const result = { match: 0, mismatch: 0, missing: 0, extra: 0, compared: baseline.size, diffs: [] };
  for (const [file, sum] of baseline) {
    if (!arm.has(file)) { result.missing++; result.diffs.push('missing ' + file); }
    else if (arm.get(file) !== sum) { result.mismatch++; result.diffs.push('differs ' + file); }
    else result.match++;
  }
  for (const file of arm.keys()) if (!baseline.has(file)) { result.extra++; result.diffs.push('extra ' + file); }
  result.diffs = result.diffs.sort().slice(0, 20);
  result.parity = result.compared > 0 && result.mismatch === 0 && result.missing === 0 && result.extra === 0;
  return result;
}

const cell = value => String(value ?? 'n/a').replace(/\|/g, '/');

// Prepare Godot's own cache state. Only a miss is a cold import; an exact hit is not a cold control.
function baselineHit(cacheHit) {
  return cacheHit === 'true' ? 'exact hit (not cold; exclude from cold-control count)' : 'miss (cold baseline)';
}

// The step summary: one row per arm, plus Prepare Godot as the baseline.
function summaryTable(arms, baselineCacheHit = '') {
  const lines = [
    '### Godot import cache shadow (issue 3975, not required)',
    '',
    '| Arm | Cache hit | Import s | Total prep s | load_all | Matches baseline | Imported bytes (match / mismatch / missing / extra) |',
    '| --- | --- | --- | --- | --- | --- | --- |',
    `| Prepare Godot (baseline, exact HEAD:godot key) | ${baselineHit(baselineCacheHit)} | see Prepare Godot | see Prepare Godot | pass | baseline | baseline |`,
  ];
  for (const arm of arms) {
    const p = arm.parity || {};
    const counts = p.compared ? `${p.match} / ${p.mismatch} / ${p.missing} / ${p.extra}` : 'not compared';
    lines.push(`| ${cell(arm.label)} | ${cell(arm.hit)} | ${cell(arm.import_seconds)} | ${cell(arm.total_seconds)} | ` +
      `${cell(arm.load)} | ${arm.load === 'pass' ? 'yes' : 'no'} | ${counts}${p.parity ? ' (identical)' : ''} |`);
  }
  lines.push('', 'Compared: every file under godot/.godot/imported. Excluded: uid_cache.bin, filesystem_cache*, .uid sidecars.');
  for (const arm of arms) {
    if (arm.matched_key) lines.push(`${arm.label} restored ${arm.matched_key}.`);
    if (arm.parity?.diffs?.length) lines.push(`${arm.label} first differences: ${arm.parity.diffs.join(', ')}`);
  }
  return lines.join('\n') + '\n';
}

function main(argv, env = process.env) {
  const [mode, ...rest] = argv;
  if (mode === 'keys') {
    const at = rest.indexOf('--engine');
    const keys = keysFromRepo(at >= 0 ? rest[at + 1] : '');
    const armAt = rest.indexOf('--arm');
    if (armAt >= 0) {
      const arm = rest[armAt + 1];
      if (!ARMS.includes(arm)) throw new Error('--arm must be winner or loser');
      Object.assign(keys, { arm, key: keys[arm + '_key'], prefix: keys[arm + '_prefix'] });
    }
    return Object.entries(keys).map(([k, v]) => `${k}=${v}`).join('\n') + '\n';
  }
  if (mode === 'compare') {
    const [baseline, arm] = rest;
    if (!baseline || !arm) throw new Error('Usage: import_shadow.js compare <baseline root> <arm root>');
    return JSON.stringify(compareManifests(manifest(baseline), manifest(arm))) + '\n';
  }
  if (mode === 'summary') {
    const temp = env.RUNNER_TEMP || '.';
    if (rest[0] && !ARMS.includes(rest[0])) throw new Error('summary takes winner or loser');
    // A matrix leg reports only its own arm; with no arm named, both rows are shown.
    const arms = (rest[0] ? [rest[0]] : ARMS).map(name => {
      try { return JSON.parse(fs.readFileSync(path.join(temp, `shadow-${name}.json`), 'utf8')); } catch {
        return { label: name === 'winner' ? 'Winner (import-inputs key + prefix)' : 'Cheap-Test Loser (HEAD:godot + prefix)',
          hit: 'did not run', load: 'did not run' };
      }
    });
    const table = summaryTable(arms, env.BASELINE_CACHE_HIT || '');
    if (env.GITHUB_STEP_SUMMARY) fs.appendFileSync(env.GITHUB_STEP_SUMMARY, table);
    return table;
  }
  throw new Error('Usage: node tools/ci/import_shadow.js keys --engine <sha256> | compare <baseline> <arm> | summary');
}

if (require.main === module) {
  try { process.stdout.write(main(process.argv.slice(2))); } catch (error) { console.error(error.message); process.exit(2); }
}

module.exports = { ARMS, baselineHit, IMPORT_EXTS, SKIP_DIRS, RECIPE_FILES, EXCLUDED, parseLsTree, selectImportInputs, inputsHash, recipeHash,
  cacheKeys, keysFromRepo, manifest, compareManifests, summaryTable, excluded, main };
