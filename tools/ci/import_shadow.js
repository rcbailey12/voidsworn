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
// Issue 4086: the comparison reports explicit fields (load_ok, comparison_complete, missing_files, extra_files,
// byte_diff_count by type, byte_exact, within_clean_envelope) and baseline_agreement is "yes" only for a complete,
// byte-exact comparison of an arm whose load_all passed. A passing load never stands in for matching bytes.
// Usage (repo root):
//   node tools/ci/import_shadow.js keys --engine <sha256> [--arm winner|loser]  key=value lines for GITHUB_OUTPUT; with
//                                                                                --arm also key= and prefix= for that arm
//   node tools/ci/import_shadow.js compare <baseline root> <arm root>            prints the comparison JSON
//   node tools/ci/import_shadow.js finalize <arm json>                           adds the verdict fields to an arm result
//   node tools/ci/import_shadow.js summary [winner|loser]                        appends the table to GITHUB_STEP_SUMMARY;
//     BASELINE_CACHE_HIT (Prepare Godot's cache-hit output) labels the baseline row as a cold miss or an exact hit, and
//     BASELINE_RESTORE=damaged marks a damaged exact archive that Prepare Godot replaced with a cold import.
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const zlib = require('node:zlib');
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
const SAMPLE = 20;

// Every compared file under <root>/godot/.godot/imported with its sha256, keyed by its path from the root, plus whether
// the folder exists and every entry was read. A missing folder, an unreadable entry or anything but a plain file makes
// the comparison incomplete, never a match.
function scan(root) {
  const files = new Map();
  const errors = [];
  const top = path.join(root, COMPARED_ROOT);
  const relOf = full => path.relative(root, full).split(path.sep).join('/');
  let present = false;
  try { present = fs.statSync(top).isDirectory(); } catch { /* no import folder */ }
  const walk = dir => {
    let entries;
    try { entries = fs.readdirSync(dir, { withFileTypes: true }); } catch { errors.push('unreadable ' + relOf(dir)); return; }
    for (const entry of entries) {
      const full = path.join(dir, entry.name);
      const rel = relOf(full);
      if (entry.isDirectory()) walk(full);
      else if (!entry.isFile()) errors.push('not a plain file ' + rel);
      else if (!excluded(rel)) {
        try { files.set(rel, sha256(fs.readFileSync(full))); } catch { errors.push('unreadable ' + rel); }
      }
    }
  };
  if (present) walk(top);
  return { files, present, errors };
}

const manifest = root => scan(root).files;

// Godot names each import <source file>-<md5 of its path>.<type>: B16_23.jpg-<md5>.bptc.ctex has source jpg and type
// .bptc.ctex, and its sidecar B16_23.jpg-<md5>.md5 has type .md5. Byte differences are counted under both.
function importParts(rel) {
  const base = rel.slice(rel.lastIndexOf('/') + 1);
  const m = /^(.+)\.([A-Za-z0-9]+)-[0-9a-f]{32}(\.[^/]+)$/.exec(base);
  if (m) return { base: rel.slice(0, rel.length - m[3].length), source: m[2].toLowerCase(), type: m[3] };
  const dot = base.lastIndexOf('.');
  return { base: null, source: 'other', type: dot > 0 ? base.slice(dot) : 'other' };
}

const countBy = (list, key) => {
  const out = {};
  for (const item of list) out[key(item)] = (out[key(item)] || 0) + 1;
  return Object.fromEntries(Object.entries(out).sort((a, b) => b[1] - a[1] || (a[0] < b[0] ? -1 : 1)));
};

// ---- Issue 4086: the clean-control envelope ----
// Two clean cold imports of tracked godot/ at 0e1414b25 (Godot 4.7.2 win64 console, --headless --import, fresh copies,
// throwaway profiles, the same temporary .gdignore folders as prepare_godot.sh) differed in 410 of 3040 compared files,
// all in three classes; every ogg, svg, webp, ttf and other png import was byte-identical:
//   glb -> .scn         136 of 136: the RSCC zstd chunks decompress to identical bytes except the PackedScene's
//                       _bundled node_ids values, random per import (armor_plate.glb: 8 bytes in 2.96 MB).
//   jpg/png -> .bptc.ctex  66 of 69 jpg, 3 of 256 png: same size, header and mips, a few scattered 16-byte BC7 blocks
//                       (B16_23.jpg: 5 of 25300 blocks in mip 0, 12 of 6348 in mip 1, 6 of 1587 in mip 2).
//   their .md5 sidecars: dest_md5 only; source_md5 identical.
// A byte difference is within the envelope only when all of these hold, so a stale or wrong import never hides in it:
//   1. its import has exactly one output file and a .md5 sidecar in both trees with the same source_md5 (both imported
//      the same source bytes), and each tree's dest_md5 is the md5 of that tree's own output (the sidecar is current);
//   2. the output passes its class check: glb .scn differs only inside node_ids values; jpg or png .bptc.ctex has the
//      same size and header and at most BPTC_BLOCK_LIMIT of its BC7 blocks differ;
//   3. a .md5 sidecar differs only in its dest_md5 line, and its output is within the envelope.
// Every other byte difference, and every missing or extra file, stays outside the envelope.
const BPTC_BLOCK_LIMIT = 0.01;
const ENVELOPE_CLASSES = { '.scn': ['glb'], '.bptc.ctex': ['jpg', 'jpeg', 'png'] };
const md5 = data => crypto.createHash('md5').update(data).digest('hex');

function parseMd5Sidecar(buf) {
  const lines = buf.toString('utf8').split('\n').filter(Boolean);
  const value = name => (lines.map(l => new RegExp(`^${name}="([0-9a-f]{32})"$`).exec(l)).find(Boolean) || [])[1] || null;
  return { source: value('source_md5'), dest: value('dest_md5'), rest: lines.filter(l => !l.startsWith('dest_md5=')).join('\n') };
}

// Godot's compressed resource container: "RSCC", mode (2 = zstd), block size, total size, one u32 size per block.
function rsccPayload(buf) {
  if (buf.length < 16 || buf.toString('latin1', 0, 4) !== 'RSCC') throw new Error('not an RSCC resource');
  if (buf.readUInt32LE(4) !== 2) throw new Error('RSCC mode is not zstd');
  if (typeof zlib.zstdDecompressSync !== 'function') throw new Error('zstd unavailable in this Node');
  const blockSize = buf.readUInt32LE(8);
  const total = buf.readUInt32LE(12);
  const count = blockSize > 0 ? Math.ceil(total / blockSize) : 0;
  let at = 16 + 4 * count;
  const parts = [];
  for (let i = 0; i < count; i++) {
    const size = buf.readUInt32LE(16 + 4 * i);
    parts.push(zlib.zstdDecompressSync(buf.subarray(at, at + size)));
    at += size;
  }
  const payload = Buffer.concat(parts);
  if (payload.length !== total || at > buf.length) throw new Error('RSCC sizes do not add up');
  return payload;
}

// Zero the values of every node_ids PackedInt32Array or PackedInt64Array in a binary resource payload.
const NODE_IDS = Buffer.concat([Buffer.from([9, 0, 0, 0]), Buffer.from('node_ids\0', 'latin1')]);
function maskNodeIds(payload) {
  const out = Buffer.from(payload);
  const spans = [];
  for (let at = out.indexOf(NODE_IDS); at >= 0; at = out.indexOf(NODE_IDS, at + 1)) {
    const value = at + NODE_IDS.length;
    if (value + 8 > out.length) break;
    const width = { 32: 4, 48: 8 }[out.readUInt32LE(value)];
    if (!width) continue;
    const start = value + 8;
    const end = start + out.readUInt32LE(value + 4) * width;
    if (end > out.length) continue;
    out.fill(0, start, end);
    spans.push(`${at}:${end}`);
  }
  return { out, spans: spans.join(',') };
}

function sceneCheck(a, b) {
  const pa = maskNodeIds(rsccPayload(a));
  const pb = maskNodeIds(rsccPayload(b));
  if (!pa.spans || pa.spans !== pb.spans) return 'scene node_ids layout differs';
  return pa.out.equals(pb.out) ? '' : 'scene differs outside node_ids';
}

// .ctex: "GST2", then a 48-byte header (size, flags, image format and mip count). BC7 data follows in 16-byte blocks.
function bptcCheck(a, b) {
  const HEADER = 52;
  if (a.length !== b.length || a.length <= HEADER || (a.length - HEADER) % 16 || a.toString('latin1', 0, 4) !== 'GST2') {
    return 'texture size or layout differs';
  }
  if (!a.subarray(0, HEADER).equals(b.subarray(0, HEADER))) return 'texture header differs';
  const blocks = (a.length - HEADER) / 16;
  let differ = 0;
  for (let at = HEADER; at < a.length; at += 16) if (a.compare(b, at, at + 16, at, at + 16) !== 0) differ++;
  return differ <= blocks * BPTC_BLOCK_LIMIT ? '' : `${differ} of ${blocks} BC7 blocks differ (limit ${BPTC_BLOCK_LIMIT * 100}%)`;
}

// Why one differing file is outside the envelope, or '' when it is inside. read(side, rel) returns a Buffer or null;
// listed(side) is that tree's manifest; differing is the set of files whose bytes differ.
function envelopeReason(rel, { read, listed, differing }) {
  const { base, source, type } = importParts(rel);
  if (!base) return 'not a Godot import name';
  const outputs = side => [...listed(side).keys()].filter(f => f.startsWith(base + '.') && f !== base + '.md5');
  const [outB, outA] = [outputs('baseline'), outputs('arm')];
  if (outB.length !== 1 || outA.length !== 1 || outB[0] !== outA[0]) return 'not exactly one output for this import';
  const output = outB[0];
  const { type: outputType } = importParts(output);
  if (!(ENVELOPE_CLASSES[outputType] || []).includes(source)) return `${source} ${outputType} is not a proven clean-control class`;
  const sidecars = ['baseline', 'arm'].map(side => read(side, base + '.md5'));
  const outs = ['baseline', 'arm'].map(side => read(side, output));
  if (sidecars.includes(null) || outs.includes(null)) return 'output or .md5 sidecar unreadable';
  const [sb, sa] = sidecars.map(parseMd5Sidecar);
  if (!sb.source || sb.source !== sa.source) return 'source_md5 differs (different source bytes)';
  if (sb.dest !== md5(outs[0]) || sa.dest !== md5(outs[1])) return 'dest_md5 does not describe the output on disk';
  if (type === '.md5') {
    if (sb.rest !== sa.rest) return '.md5 sidecar differs beyond dest_md5';
    if (!differing.has(output)) return 'output identical but dest_md5 differs';
    return envelopeReason(output, { read, listed, differing });
  }
  try {
    return outputType === '.scn' ? sceneCheck(outs[0], outs[1]) : bptcCheck(outs[0], outs[1]);
  } catch (error) {
    return 'class check failed: ' + error.message;
  }
}

// Compare two manifests. status names whether each import folder was there and any read errors; envelope(rel, differing)
// returns why a differing file is outside the clean-control envelope ('' when inside). No envelope means every byte
// difference is outside it.
function compareManifests(baseline, arm, { baselinePresent = true, armPresent = true, errors = [], envelope = null } = {}) {
  const missing = [];
  const extra = [];
  const differs = [];
  let match = 0;
  for (const [file, sum] of baseline) {
    if (!arm.has(file)) missing.push(file);
    else if (arm.get(file) !== sum) differs.push(file);
    else match++;
  }
  for (const file of arm.keys()) if (!baseline.has(file)) extra.push(file);
  for (const list of [missing, extra, differs]) list.sort();
  const incomplete = [];
  if (!baselinePresent) incomplete.push('baseline has no ' + COMPARED_ROOT);
  else if (baseline.size === 0) incomplete.push('baseline import is empty');
  if (!armPresent) incomplete.push('arm has no ' + COMPARED_ROOT);
  incomplete.push(...errors);
  const complete = incomplete.length === 0;
  const differing = new Set(differs);
  const outside = [];
  for (const file of differs) {
    let reason = 'no clean-control envelope';
    if (envelope) {
      try { reason = envelope(file, differing); } catch (error) { reason = 'envelope check failed: ' + error.message; }
    }
    if (reason) outside.push(`${file} (${reason})`);
  }
  const structural = missing.length === 0 && extra.length === 0;
  return {
    comparison_complete: complete,
    incomplete_reasons: incomplete.slice(0, SAMPLE),
    compared: baseline.size,
    match,
    byte_diff_count: differs.length,
    byte_diff_by_ext: countBy(differs, f => importParts(f).type),
    byte_diff_by_source: countBy(differs, f => importParts(f).source),
    byte_diff_sample: differs.slice(0, SAMPLE),
    missing_files: missing.length,
    missing_sample: missing.slice(0, SAMPLE),
    extra_files: extra.length,
    extra_sample: extra.slice(0, SAMPLE),
    byte_exact: complete && structural && differs.length === 0,
    within_clean_envelope: complete && structural && outside.length === 0,
    outside_envelope_count: outside.length,
    outside_envelope_sample: outside.slice(0, SAMPLE),
  };
}

// The full comparison of two roots: Prepare Godot's import (baseline) and an arm's.
function compareTrees(baselineRoot, armRoot) {
  const sides = { baseline: scan(baselineRoot), arm: scan(armRoot) };
  const roots = { baseline: baselineRoot, arm: armRoot };
  const read = (side, rel) => {
    if (!sides[side].files.has(rel)) return null;
    try { return fs.readFileSync(path.join(roots[side], rel)); } catch { return null; }
  };
  const listed = side => sides[side].files;
  return compareManifests(sides.baseline.files, sides.arm.files, {
    baselinePresent: sides.baseline.present,
    armPresent: sides.arm.present,
    errors: [...sides.baseline.errors.map(e => 'baseline ' + e), ...sides.arm.errors.map(e => 'arm ' + e)],
    envelope: (rel, differing) => envelopeReason(rel, { read, listed, differing }),
  });
}

const count = value => (Number.isInteger(value) && value >= 0 ? value : null);

// The arm's explicit verdict fields, recomputed from its raw result so an older or partial result reads the same way.
// baseline_agreement: "yes" only for load_ok and a complete byte-exact comparison; "within clean envelope" when every
// difference is a proven clean-control variation (never "yes"); "incomplete" when the comparison could not finish;
// otherwise "no".
function armVerdict(arm) {
  const c = arm.comparison && typeof arm.comparison === 'object' ? arm.comparison : {};
  const complete = c.comparison_complete === true;
  const [missing, extra, diffs] = [count(c.missing_files), count(c.extra_files), count(c.byte_diff_count)];
  const structural = missing === 0 && extra === 0;
  const byteExact = complete && structural && diffs === 0;
  const within = byteExact || (complete && structural && diffs !== null && c.within_clean_envelope === true);
  const loadOk = arm.load === 'pass';
  let agreement = 'no';
  if (loadOk && !complete) agreement = 'incomplete';
  else if (loadOk && byteExact) agreement = 'yes';
  else if (loadOk && within) agreement = 'within clean envelope';
  return {
    load_ok: loadOk,
    comparison_complete: complete,
    missing_files: missing,
    extra_files: extra,
    byte_diff_count: diffs,
    byte_diff_by_ext: c.byte_diff_by_ext && typeof c.byte_diff_by_ext === 'object' ? c.byte_diff_by_ext : {},
    byte_exact: byteExact,
    within_clean_envelope: within,
    baseline_agreement: agreement,
  };
}

// The arm step's log line and any warning, from its verdict.
function verdictLines(name, v) {
  const types = Object.entries(v.byte_diff_by_ext).map(([k, n]) => `${k} ${n}`).join(', ') || 'none';
  const lines = [`Shadow ${name} verdict: load_ok ${v.load_ok}, comparison_complete ${v.comparison_complete}, ` +
    `byte_exact ${v.byte_exact}, within_clean_envelope ${v.within_clean_envelope}, baseline_agreement ${v.baseline_agreement}; ` +
    `byte diffs ${v.byte_diff_count ?? 'n/a'} (${types}), missing ${v.missing_files ?? 'n/a'}, extra ${v.extra_files ?? 'n/a'}`];
  if (!v.comparison_complete) {
    lines.push(`::warning::Shadow ${name}: the imported-bytes comparison is incomplete (see the shadow summary table).`);
  } else if (!v.byte_exact) {
    lines.push(`::warning::Shadow ${name}: imported bytes differ from Prepare Godot's import: ${v.byte_diff_count} byte diffs, ` +
      `${v.missing_files} missing, ${v.extra_files} extra; within clean envelope: ${v.within_clean_envelope} (see the shadow summary table).`);
  }
  return lines.join('\n') + '\n';
}

const cell = value => String(value ?? 'n/a').replace(/\|/g, '/');

// Prepare Godot's own cache state. Only a miss is a cold import; an exact hit is not a cold control. A damaged exact
// archive that Prepare Godot wiped and replaced with a cold import is a cold baseline too.
function baselineHit(cacheHit, restore = '') {
  if (restore === 'damaged') return 'damaged exact archive, imported cold (cold baseline)';
  return cacheHit === 'true' ? 'exact hit (not cold; exclude from cold-control count)' : 'miss (cold baseline)';
}

// The step summary: one row per arm, plus Prepare Godot as the baseline.
function summaryTable(arms, baselineCacheHit = '', baselineRestore = '') {
  const lines = [
    '### Godot import cache shadow (issue 3975, not required)',
    '',
    '| Arm | Cache hit | Import s | Total prep s | load_ok | Comparison complete | Byte exact | Within clean envelope | ' +
      'Baseline agreement | Files (match / byte diff / missing / extra) | Byte diffs by type |',
    '| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |',
    `| Prepare Godot (baseline, exact HEAD:godot key) | ${baselineHit(baselineCacheHit, baselineRestore)} | see Prepare Godot | ` +
      'see Prepare Godot | true | baseline | baseline | baseline | baseline | baseline | baseline |',
  ];
  for (const arm of arms) {
    const v = armVerdict(arm);
    const c = arm.comparison || {};
    const counted = Number.isInteger(c.compared) && v.byte_diff_count !== null;
    const counts = counted ? `${c.match} / ${v.byte_diff_count} / ${v.missing_files} / ${v.extra_files}` : 'not compared';
    const types = counted ? Object.entries(v.byte_diff_by_ext).map(([k, n]) => `${k} ${n}`).join(', ') || 'none' : 'n/a';
    const load = v.load_ok ? 'true' : `false (${cell(arm.load)})`;
    lines.push(`| ${cell(arm.label)} | ${cell(arm.hit)}${arm.damaged_archive === true ? ' (damaged archive)' : ''} | ` +
      `${cell(arm.import_seconds)} | ${cell(arm.total_seconds)} | ${load} | ${v.comparison_complete} | ${v.byte_exact} | ` +
      `${v.within_clean_envelope} | ${v.baseline_agreement} | ${counts} | ${cell(types)} |`);
  }
  lines.push('', 'Compared: every file under godot/.godot/imported. Excluded: uid_cache.bin, filesystem_cache*, .uid sidecars.',
    'Baseline agreement is yes only when load_ok is true and the comparison is complete and byte exact (no missing, extra or ' +
    'differing file). within clean envelope is never yes: every difference is a proven clean-control variation of issue 4086 ' +
    '(glb .scn node_ids, a few jpg or png BC7 blocks, their .md5 dest_md5) with the same source_md5 on both sides.');
  for (const arm of arms) {
    const c = arm.comparison || {};
    if (arm.matched_key) lines.push(`${arm.label} restored ${arm.matched_key}.`);
    for (const [key, what] of [['incomplete_reasons', 'incomplete because'], ['missing_sample', 'missing'],
      ['extra_sample', 'extra'], ['outside_envelope_sample', 'outside the clean envelope'], ['byte_diff_sample', 'first byte diffs']]) {
      if (Array.isArray(c[key]) && c[key].length) lines.push(`${arm.label} ${what}: ${c[key].map(cell).join(', ')}`);
    }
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
    return JSON.stringify(compareTrees(baseline, arm)) + '\n';
  }
  if (mode === 'finalize') {
    // import_shadow.sh writes the raw arm result; this adds the explicit verdict fields beside it and logs them.
    const [file] = rest;
    if (!file) throw new Error('Usage: import_shadow.js finalize <arm json>');
    const raw = JSON.parse(fs.readFileSync(file, 'utf8'));
    const verdict = armVerdict(raw);
    fs.writeFileSync(file, JSON.stringify({ ...raw, ...verdict }) + '\n');
    return verdictLines(raw.arm || path.basename(file, '.json'), verdict);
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
    const table = summaryTable(arms, env.BASELINE_CACHE_HIT || '', env.BASELINE_RESTORE || '');
    if (env.GITHUB_STEP_SUMMARY) fs.appendFileSync(env.GITHUB_STEP_SUMMARY, table);
    return table;
  }
  throw new Error('Usage: node tools/ci/import_shadow.js keys --engine <sha256> | compare <baseline> <arm> | finalize <json> | summary');
}

if (require.main === module) {
  try { process.stdout.write(main(process.argv.slice(2))); } catch (error) { console.error(error.message); process.exit(2); }
}

module.exports = { ARMS, baselineHit, IMPORT_EXTS, SKIP_DIRS, RECIPE_FILES, EXCLUDED, BPTC_BLOCK_LIMIT, ENVELOPE_CLASSES, parseLsTree,
  selectImportInputs, inputsHash, recipeHash, cacheKeys, keysFromRepo, scan, manifest, importParts, parseMd5Sidecar, rsccPayload,
  maskNodeIds, sceneCheck, bptcCheck, envelopeReason, compareManifests, compareTrees, armVerdict, verdictLines, summaryTable,
  excluded, main };
