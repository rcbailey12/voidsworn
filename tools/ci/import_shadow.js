'use strict';
// Issue 3975 & Issue 4360: Godot import-inputs cache key, importer-aware prefix invalidation, partial-restore pruning,
// and byte-comparison tooling.
//   Production / Winner key:
//     godot-import-inputs-v2-<engine16>-<recipe16>-<importer16>-<inputs64>
//     Prefix (restore-keys):
//       godot-import-inputs-v2-<engine16>-<recipe16>-<importer16>-
//     - Importer/prefix inputs: Godot binary sha256, CI recipe scripts, the settings in godot/project.godot that are not
//       known to be runtime only (issue 4735, RUNTIME_SETTINGS), tracked .gdignore files,
//       non-hidden files under godot/addons/ (plugin.cfg, *.gd, helpers; excluding .uid), and any .gd scripts
//       referenced by tracked .import files or godot/addons/**/*.gd (followed transitively). Any change here invalidates
//       both the primary key and the prefix so Godot runs a clean cold import.
//     - Asset inputs (primary key only, keeping prefix): tracked asset blobs (IMPORT_EXTS) and tracked .import files.
//       Ordinary .gd scripts, scenes, data files and untracked .uid sidecars are ignored: those never change an import.
//     - On a prefix (partial) restore, prune-partial removes imported outputs for changed tracked .import files and for
//       removed/renamed assets plus orphan untracked sidecars and filesystem_cache* before Godot --import runs.
//   Loser (shadow baseline): HEAD:godot primary key plus engine-scoped prefix.
// Issue 4086: comparison reports explicit fields (load_ok, comparison_complete, missing_files, extra_files,
// byte_diff_count by type, byte_exact, within_clean_envelope) and baseline_agreement is "yes" only for a complete,
// byte-exact comparison of an arm whose load_all passed.
// Usage (repo root):
//   node tools/ci/import_shadow.js keys --engine <sha256> [--arm winner|loser]  key=value lines for GITHUB_OUTPUT; with
//                                                                                --arm also key= and prefix= for that arm
//   node tools/ci/import_shadow.js write-meta <json path>                       records tracked .import sha256 metadata
//   node tools/ci/import_shadow.js prune-partial <json path>                    prunes stale/orphan state after partial restore
//   node tools/ci/import_shadow.js compare <baseline root> <arm root>           prints the comparison JSON
//   node tools/ci/import_shadow.js finalize <arm json>                          adds the verdict fields to an arm result
//   node tools/ci/import_shadow.js summary [winner|loser]                       appends the table to GITHUB_STEP_SUMMARY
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
const WINNER = 'godot-import-inputs-v2-';
const LOSER = 'godot-import-headtree-v1-';
const TRACKED_META = 'godot/.godot/ci_import_tracked_meta.json';
// Never compared: Godot rewrites these with fresh ids or timestamps on every import, and only 9 of 756 scripts track a .uid.
// Issue 4086 round 1: anchored to their own paths, all outside godot/.godot/imported, so an asset that happens to share a
// name (filesystem_cache_patch.png imports as imported/filesystem_cache_patch.png-<md5>.ctex) is compared like any other.
const EXCLUDED = [/^godot\/\.godot\/uid_cache\.bin$/, /^godot\/\.godot\/editor\/filesystem_cache[0-9]*$/,
  /^godot\/(?!\.godot\/).+\.uid$/];
const COMPARED_ROOT = 'godot/.godot/imported';

const PROJECT = 'godot/project.godot';
// Issue 4735: the project settings that are known to be read only when the game runs. A change to one keeps the import cache.
// Every other setting counts as an import input, and so does a new or unknown one in any section: it moves the full name and
// the prefix until someone adds its exact name here. No section and no group of settings is let through whole.
// Left out on purpose: [autoload], [editor_plugins], [importer_defaults], config/features, renderer/, textures/ and
// rendering_device/driver, which the import reads. debug/gdscript/warnings/ too: a warning raised to an error can stop an
// import script. And config/project_settings_override, which names a file with more settings.
const RUNTIME_SETTINGS = new Set([
  'application/config/name', 'application/config/version', 'application/config/icon', 'application/config/windows_native_icon',
  'application/config/use_custom_user_dir', 'application/config/custom_user_dir_name',
  'application/run/main_scene', 'application/run/max_fps',
  'application/boot_splash/bg_color', 'application/boot_splash/image', 'application/boot_splash/stretch_mode',
  'debug/file_logging/max_log_files',
  'display/window/size/viewport_width', 'display/window/size/viewport_height', 'display/window/size/mode', 'display/window/vsync/vsync_mode',
  'physics/3d/physics_engine',
  'rendering/effects/idle_motion', 'rendering/anti_aliasing/quality/msaa_3d', 'rendering/anti_aliasing/quality/use_debanding',
  'rendering/lights_and_shadows/directional_shadow/size', 'rendering/lights_and_shadows/directional_shadow/soft_shadow_filter_quality',
  'rendering/limits/cluster_builder/max_clustered_elements', 'rendering/rendering_device/pipeline_cache/save_chunk_size_mb',
  ...['cam_near', 'cam_eye', 'cam_fwd', 'scene_t', 'fx_gain', 'fx_calm', 'fx_px'].map(name => 'shader_globals/' + name),
]);
// Godot reads what follows a dot as the systems a value is for (config/name.windows), so the name ends at the first dot.
const isRuntimeSetting = (section, key) => RUNTIME_SETTINGS.has(section + '/' + key.split('.')[0]);

const sha256 = data => crypto.createHash('sha256').update(data).digest('hex');

// Every [section] key and value of a project.godot, or null when the text is not plain enough to be sure where each one
// starts and ends. Godot reads the file as a stream of tokens, not lines: a second key or section may follow a value on the
// same line, ';' starts a comment inside a value and a repeated key wins over the first. All of those give null, and so do
// control characters, which Godot drops from a key, and bytes that are not UTF-8.
function projectSettings(text) {
  if (/[^\t\n\r -\ufffc\ufffe\uffff]/.test(text)) return null;
  let at = 0;
  const take = pattern => { pattern.lastIndex = at; const m = pattern.exec(text); if (m) at = pattern.lastIndex; return m; };
  const block = () => {   // a dictionary, an array or a call such as Color(0, 0, 0, 1), up to its last bracket
    const open = [];
    do {
      const [token] = take(/"(?:[^"\\]|\\[^])*"|[()[\]{}]|[^"()[\]{};=]+/y) ?? [];
      if (!token) return false;
      if ('([{'.includes(token)) open.push({ '(': ')', '[': ']', '{': '}' }[token]);
      else if (')]}'.includes(token) && open.pop() !== token) return false;
    } while (open.length);
    return true;
  };
  const settings = new Map();
  let section = '';
  while (at < text.length) {
    if (take(/[ \t\r\n]+|;[^\n]*/y)) continue;
    const tag = take(/\[(\w+)\]/y);
    if (tag) section = tag[1];
    else {
      const key = take(/([^\s"=;()[\]{}]+)[ \t]*=[ \t]*/y);
      if (!key || settings.has(section + '\n' + key[1])) return null;
      const value = at;
      if (!take(/(?:true|false|null|-?\d+(?:\.\d+)?(?:e[+-]?\d+)?|[&^]?"(?:[^"\\]|\\[^])*")(?![^ \t\r\n])/y)) {
        take(/[A-Za-z]\w*(?=\()/y);
        if (!/[([{]/.test(text[at] ?? '') || !block()) return null;
      }
      settings.set(section + '\n' + key[1], { section, key: key[1], value: text.slice(value, at) });
    }
    if (!take(/[ \t]*(?:\r?\n|$)/y)) return null;
  }
  return [...settings.values()];
}

// What stands for project.godot in the key: its import settings, or its own blob when they cannot be told apart.
function projectBlob(row, text) {
  const settings = text ? projectSettings(text) : null;
  if (!settings) return row.blob;
  return 'settings-' + sha256(JSON.stringify(settings.filter(({ section, key }) => !isRuntimeSetting(section, key))));
}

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

const textFrom = (fileTexts, file) => {
  if (!fileTexts) return null;
  if (fileTexts instanceof Map) return fileTexts.has(file) ? fileTexts.get(file) : null;
  return Object.hasOwn(fileTexts, file) ? fileTexts[file] : null;
};

// Extract referenced GDScript paths from a tracked .import file or a .gd importer/helper script.
// Returns normalized repo-relative paths under godot/ (e.g. "godot/tools/post_import.gd").
function extractScriptRefs(text, fromFile = '') {
  const refs = new Set();
  const body = String(text || '');
  const addRes = raw => {
    const clean = path.posix.normalize(raw.replace(/^res:\/\//, ''));
    if (!clean.startsWith('..') && clean !== '.' && !path.posix.isAbsolute(clean)) refs.add('godot/' + clean);
  };
  for (const m of body.matchAll(/"res:\/\/([^"\r\n]+\.gd)"|'res:\/\/([^'\r\n]+\.gd)'/g)) {
    addRes(m[1] || m[2]);
  }
  if (fromFile.endsWith('.import')) {
    const imp = /^import_script\/path=(?:"([^"\r\n]+)"|'([^'\r\n]+)')/m.exec(body);
    const impPath = imp ? (imp[1] || imp[2]) : '';
    if (impPath) {
      if (impPath.startsWith('res://')) addRes(impPath);
      else refs.add('unmapped:' + impPath);
    }
  } else if (fromFile.endsWith('.gd')) {
    const dir = path.posix.dirname(fromFile);
    const relRe = /\b(?:preload|load)\s*\(\s*(?:"([^"\r\n]+\.gd)"|'([^'\r\n]+\.gd)')\s*\)|\bextends\s+(?:"([^"\r\n]+\.gd)"|'([^'\r\n]+\.gd)')/g;
    for (const m of body.matchAll(relRe)) {
      const target = m[1] || m[2] || m[3] || m[4];
      if (!target || target.startsWith('res://') || target.startsWith('user://')) continue;
      const joined = path.posix.normalize(path.posix.join(dir, target));
      if (joined.startsWith('godot/')) refs.add(joined);
    }
  }
  return [...refs].sort();
}

function visibleContext(rows) {
  const blobs = rows.filter(r => r.type === 'blob' && r.file.startsWith('godot/'));
  const hidden = blobs.filter(r => r.file.endsWith('/.gdignore')).map(r => r.file.slice(0, -'.gdignore'.length));
  const skipped = file => SKIP_DIRS.some(dir => file.startsWith(dir));
  const hiddenByIgnore = file => hidden.some(dir => file.startsWith(dir));
  const visible = file => !skipped(file) && !hiddenByIgnore(file);
  const byFile = new Map(blobs.map(r => [r.file, r]));
  return { blobs, skipped, visible, byFile };
}

// Importer-defining and global-config inputs that MUST invalidate the restore-keys prefix as well as the primary key:
//   - godot/project.godot (global importer_defaults, enabled editor plugins, VRAM compression flags; not its runtime settings)
//   - tracked .gdignore markers (changes which directories are imported)
//   - all non-hidden tracked files under godot/addons/ (plugin.cfg, *.gd, helpers; excluding .uid)
//   - any .gd script referenced by a tracked .import file or addon script, followed transitively through preload/load/extends.
function selectImporterInputs(rows, fileTexts = new Map()) {
  const { blobs, skipped, visible, byFile } = visibleContext(rows);
  const picked = new Map();
  const missingRefs = [];
  const queue = [];
  const seenScripts = new Set();
  const enqueueScript = file => {
    if (seenScripts.has(file)) return;
    seenScripts.add(file);
    queue.push(file);
  };
  for (const row of blobs) {
    const { file } = row;
    if (skipped(file)) continue;
    if (file === PROJECT) {
      picked.set(file, { ...row, blob: projectBlob(row, textFrom(fileTexts, file)) });
      continue;
    }
    if (file.endsWith('/.gdignore')) {
      picked.set(file, row);
      continue;
    }
    if (!visible(file)) continue;
    if (file.startsWith('godot/addons/') && !file.endsWith('.uid')) {
      picked.set(file, row);
      if (file.endsWith('.gd')) enqueueScript(file);
    }
    if (file.endsWith('.import')) {
      const text = textFrom(fileTexts, file);
      if (text) {
        for (const ref of extractScriptRefs(text, file)) {
          if (byFile.has(ref)) {
            picked.set(ref, byFile.get(ref));
            enqueueScript(ref);
          } else {
            missingRefs.push({ mode: '000000', type: 'ref', blob: sha256(ref), file: `${file}->${ref}` });
          }
        }
      }
    }
  }
  while (queue.length) {
    const cur = queue.shift();
    const text = textFrom(fileTexts, cur);
    if (!text) continue;
    for (const ref of extractScriptRefs(text, cur)) {
      if (byFile.has(ref)) {
        picked.set(ref, byFile.get(ref));
        enqueueScript(ref);
      }
    }
  }
  return [...picked.values(), ...missingRefs].sort((a, b) => (a.file < b.file ? -1 : a.file > b.file ? 1 : 0));
}

// The rows that can change what `godot --headless --import` writes.
function selectImportInputs(rows, fileTexts = new Map()) {
  const { blobs, visible } = visibleContext(rows);
  const picked = new Map();
  for (const row of selectImporterInputs(rows, fileTexts)) {
    if (row.type === 'blob') picked.set(row.file, row);
  }
  for (const row of blobs) {
    const { file } = row;
    if (!visible(file)) continue;
    if (IMPORT_EXTS.has(extOf(file))) picked.set(file, row);
  }
  return [...picked.values()].sort((a, b) => (a.file < b.file ? -1 : a.file > b.file ? 1 : 0));
}

function importerHash(rows, fileTexts = new Map()) {
  return sha256(selectImporterInputs(rows, fileTexts).map(r => `${r.mode} ${r.blob}\t${r.file}\n`).join(''));
}

function trackedUidPaths(rows) {
  return rows
    .filter(r => r.type === 'blob' && r.file.startsWith('godot/') && r.file.endsWith('.uid'))
    .map(r => r.file)
    .sort();
}

function inputsHash(rows, fileTexts = new Map()) {
  const inputLines = selectImportInputs(rows, fileTexts).map(r => `${r.mode} ${r.blob}\t${r.file}\n`);
  // Include the set of tracked .uid paths (never their blob hashes) so newly tracking a .uid that an earlier archive
  // carried as an untracked sidecar moves the primary key instead of repeatedly hitting a refused archive.
  const uidLines = trackedUidPaths(rows).map(file => `tracked-uid\t${file}\n`);
  return sha256(inputLines.concat(uidLines).join(''));
}

function recipeHash(recipeBlobs) {
  return sha256(RECIPE_FILES.map(file => `${recipeBlobs[file] || 'missing'}\t${file}\n`).join(''));
}

// Both arms' keys from the merged tree. engine is the sha256 of the exact Godot binary the import runs.
function cacheKeys({ rows, projectTree, engine, recipeBlobs, fileTexts = new Map() }) {
  if (!/^[a-f0-9]{64}$/.test(engine || '')) throw new Error('engine must be the sha256 of the Godot binary');
  if (!/^[a-f0-9]{40}$/.test(projectTree || '')) throw new Error('projectTree must be the HEAD:godot tree id');
  const recipe = recipeHash(recipeBlobs);
  const importer = importerHash(rows, fileTexts);
  const winnerPrefix = `${WINNER}${engine.slice(0, 16)}-${recipe.slice(0, 16)}-${importer.slice(0, 16)}-`;
  const loserPrefix = `${LOSER}${engine.slice(0, 16)}-`;
  return {
    winner_key: winnerPrefix + inputsHash(rows, fileTexts),
    winner_prefix: winnerPrefix,
    loser_key: `${loserPrefix}${projectTree}-${recipe.slice(0, 16)}`,
    loser_prefix: loserPrefix,
    import_inputs: selectImportInputs(rows, fileTexts).length,
    importer_inputs: selectImporterInputs(rows, fileTexts).length,
  };
}

function collectHeadTexts(rows, cwd) {
  const { blobs, visible, byFile } = visibleContext(rows);
  const fileTexts = new Map();
  const initial = blobs.filter(r => visible(r.file) &&
    (r.file.endsWith('.import') || (r.file.startsWith('godot/addons/') && r.file.endsWith('.gd')))).map(r => r.file);
  if (byFile.has(PROJECT)) for (const [file, text] of headBlobs(cwd, [PROJECT])) fileTexts.set(file, text);
  const loaded = new Set();
  let wave = initial;
  while (wave.length) {
    const batch = headBlobs(cwd, wave);
    const next = [];
    for (const file of wave) {
      loaded.add(file);
      const text = batch.get(file);
      if (text === undefined) continue;
      fileTexts.set(file, text);
      for (const ref of extractScriptRefs(text, file)) {
        if (byFile.has(ref) && !loaded.has(ref)) next.push(ref);
      }
    }
    wave = [...new Set(next)];
  }
  return fileTexts;
}

function keysFromRepo(engine, cwd = process.cwd()) {
  const git = (...args) => execFileSync('git', args, { cwd, encoding: 'utf8', maxBuffer: 256 << 20, stdio: ['ignore', 'pipe', 'ignore'] });
  const rows = parseLsTree(git('ls-tree', '-r', '-z', '--full-tree', 'HEAD', '--', 'godot'));
  const fileTexts = collectHeadTexts(rows, cwd);
  const recipeBlobs = {};
  for (const file of RECIPE_FILES) {
    try { recipeBlobs[file] = git('rev-parse', 'HEAD:' + file).trim(); } catch { /* a missing recipe file hashes as missing */ }
  }
  return cacheKeys({ rows, projectTree: git('rev-parse', 'HEAD:godot').trim(), engine, recipeBlobs, fileTexts });
}

// Compute sha256 for every live tracked non-hidden .import file under godot/.
function trackedImportHashes(cwd = process.cwd()) {
  const raw = execFileSync('git', ['-C', cwd, 'ls-files', '-z', '--', 'godot'],
    { encoding: 'utf8', maxBuffer: 64 << 20, stdio: ['ignore', 'pipe', 'ignore'] });
  const files = raw.split('\0').filter(Boolean);
  const hidden = files.filter(f => f.endsWith('/.gdignore') && !SKIP_DIRS.some(d => f.startsWith(d)))
    .map(f => f.slice(0, -'.gdignore'.length));
  const out = {};
  for (const rel of files.sort()) {
    if (!rel.endsWith('.import')) continue;
    if (SKIP_DIRS.some(d => rel.startsWith(d)) || hidden.some(d => rel.startsWith(d))) continue;
    const full = path.join(cwd, rel);
    if (!fs.existsSync(full)) continue;
    out[rel] = sha256(fs.readFileSync(full));
  }
  return out;
}

function writeTrackedMeta(outPath, cwd = process.cwd()) {
  const full = path.isAbsolute(outPath) ? outPath : path.join(cwd, outPath);
  fs.mkdirSync(path.dirname(full), { recursive: true });
  const payload = { version: 1, tracked_imports: trackedImportHashes(cwd) };
  fs.writeFileSync(full, JSON.stringify(payload, null, 2) + '\n');
  return payload;
}

// Stem Godot writes under godot/.godot/imported/ for a repo-relative file under godot/ (e.g. "godot/ui/a.png").
function importStemOf(repoRel) {
  const res = repoRel.startsWith('godot/') ? repoRel.slice('godot/'.length) : repoRel;
  const base = res.slice(res.lastIndexOf('/') + 1);
  return `${base}-${md5('res://' + res)}`;
}

// After a prefix (partial) restore, remove imported outputs whose tracked .import changed/disappeared, remove orphan
// imported outputs and orphan untracked sidecars for removed/renamed assets, and clear editor filesystem_cache*.
function prunePartial(metaPath, cwd = process.cwd()) {
  const fullMeta = path.isAbsolute(metaPath) ? metaPath : path.join(cwd, metaPath);
  if (!fs.existsSync(fullMeta)) throw new Error('missing tracked import metadata in partial cache');
  let meta;
  try { meta = JSON.parse(fs.readFileSync(fullMeta, 'utf8')); }
  catch (e) { throw new Error('unreadable tracked import metadata: ' + e.message); }
  if (!meta || meta.version !== 1 || !meta.tracked_imports || typeof meta.tracked_imports !== 'object' || Array.isArray(meta.tracked_imports)) {
    throw new Error('invalid tracked import metadata schema');
  }
  const oldTracked = meta.tracked_imports;
  const curTracked = trackedImportHashes(cwd);
  const staleStems = new Set();
  for (const rel of new Set([...Object.keys(oldTracked), ...Object.keys(curTracked)])) {
    if (oldTracked[rel] !== curTracked[rel]) {
      staleStems.add(importStemOf(rel.slice(0, -'.import'.length)));
    }
  }
  // Collect all live non-ignored source files in godot/ so orphan .godot/imported/* outputs from removed/renamed assets go away.
  const liveStems = new Set();
  const godotDir = path.join(cwd, 'godot');
  const walk = dir => {
    let entries;
    try { entries = fs.readdirSync(dir, { withFileTypes: true }); } catch { return; }
    const relDir = path.relative(cwd, dir).split(path.sep).join('/') + '/';
    if (SKIP_DIRS.some(d => relDir === d || relDir.startsWith(d))) return;
    if (dir !== godotDir && entries.some(e => e.isFile() && e.name === '.gdignore')) return;
    for (const entry of entries) {
      const full = path.join(dir, entry.name);
      if (entry.isDirectory()) {
        if (entry.name !== '.godot' && entry.name !== '.git') walk(full);
      } else if (entry.isFile() && !entry.name.endsWith('.import') && !entry.name.endsWith('.uid') && entry.name !== '.gdignore') {
        liveStems.add(importStemOf(path.relative(cwd, full).split(path.sep).join('/')));
      }
    }
  };
  walk(godotDir);
  let removedImports = 0;
  const importedDir = path.join(godotDir, '.godot', 'imported');
  if (fs.existsSync(importedDir)) {
    for (const entry of fs.readdirSync(importedDir)) {
      const m = /^(.+-[0-9a-f]{32})\.[^/]+$/.exec(entry);
      if (m && (staleStems.has(m[1]) || !liveStems.has(m[1]))) {
        fs.rmSync(path.join(importedDir, entry), { force: true });
        removedImports++;
      }
    }
  }
  let removedSidecars = 0;
  const untrackedRaw = execFileSync('git', ['-C', cwd, 'ls-files', '--others', '-z', '--',
    ':(glob)godot/**/*.import', ':(glob)godot/**/*.uid', ':(glob)godot/*.import', ':(glob)godot/*.uid'],
    { encoding: 'utf8', maxBuffer: 64 << 20, stdio: ['ignore', 'pipe', 'ignore'] });
  for (const rel of untrackedRaw.split('\0').filter(Boolean)) {
    const src = rel.replace(/\.(import|uid)$/, '');
    if (!fs.existsSync(path.join(cwd, src))) {
      fs.rmSync(path.join(cwd, rel), { force: true });
      removedSidecars++;
    }
  }
  const editorDir = path.join(godotDir, '.godot', 'editor');
  if (fs.existsSync(editorDir)) {
    for (const entry of fs.readdirSync(editorDir)) {
      if (/^filesystem_cache[0-9]*$/.test(entry)) fs.rmSync(path.join(editorDir, entry), { force: true });
    }
  }
  return { removedImports, removedSidecars, staleTrackedCount: staleStems.size };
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
//   glb -> .scn         136 of 136: the RSCC zstd blocks decompress to identical bytes except the PackedScene's
//                       _bundled node_ids values, random per import (armor_plate.glb: 8 bytes in 2.96 MB).
//   jpg/png -> .bptc.ctex  66 of 69 jpg, 3 of 256 png: same size, header and mips, scattered 16-byte BC7 blocks. A cold
//                       Linux pair on PR 4089 (job 155432332639) differed in 264 textures, up to 514 of 17629 blocks
//                       (2.9 percent, B16_23_damage.jpg): no block threshold tells that from a wrong import.
//   their .md5 sidecars: dest_md5 only; source_md5 identical.
// Each differing file gets one class:
//   proven: a glb .scn whose PackedScene differs only inside its _bundled.node_ids values, found by walking the binary
//     resource (never a byte search), or its .md5 sidecar differing only in dest_md5. Only proven differences are within
//     the clean envelope.
//   bptc_unverified_diff: a jpg or png .bptc.ctex (or its .md5) that passes every check below and has the same GST2
//     header and size, but differs in BC7 blocks nothing can prove equivalent. Counted with block percentages for issue
//     3978, never within the envelope.
//   unexplained: every other difference, with its reason.
// Proven and bptc_unverified_diff both need: exactly one output per import; a .md5 sidecar in both trees with exactly one
// source_md5 and one dest_md5 line, the same source_md5, and each dest_md5 the md5 of that tree's own output; and, in the
// .import file that lists the output on each side, the same importer and the same [params].
const ENVELOPE_CLASSES = { '.scn': ['glb'], '.bptc.ctex': ['jpg', 'jpeg', 'png'] };
const md5 = data => crypto.createHash('md5').update(data).digest('hex');
const pct = (part, whole) => (whole ? Math.round((part / whole) * 100000) / 1000 : 0);

// source and dest are null unless the sidecar has exactly one well-formed line for each.
function parseMd5Sidecar(buf) {
  const lines = buf.toString('utf8').split('\n').filter(Boolean);
  const value = name => {
    const hits = lines.filter(line => line.startsWith(name + '='));
    const m = hits.length === 1 ? new RegExp(`^${name}="([0-9a-f]{32})"$`).exec(hits[0]) : null;
    return m ? m[1] : null;
  };
  return { source: value('source_md5'), dest: value('dest_md5'), rest: lines.filter(l => !l.startsWith('dest_md5=')).join('\n') };
}

// Godot's compressed resource container (FileAccessCompressed): "RSCC", mode (2 = zstd), block size, total size, one u32
// compressed size per block, the zstd blocks, then "RSCC" again. Every block must inflate to its exact size, and nothing
// may follow the end magic.
function rsccPayload(buf) {
  if (buf.length < 16 || buf.toString('latin1', 0, 4) !== 'RSCC') throw new Error('not an RSCC resource');
  if (buf.readUInt32LE(4) !== 2) throw new Error('RSCC mode is not zstd');
  if (typeof zlib.zstdDecompressSync !== 'function') throw new Error('zstd unavailable in this Node');
  const blockSize = buf.readUInt32LE(8);
  const total = buf.readUInt32LE(12);
  if (!blockSize) throw new Error('RSCC block size is 0');
  const count = Math.ceil(total / blockSize);
  let at = 16 + 4 * count;
  if (at + 4 > buf.length) throw new Error('RSCC block table runs past the file');
  const parts = [];
  for (let i = 0; i < count; i++) {
    const size = buf.readUInt32LE(16 + 4 * i);
    if (at + size + 4 > buf.length) throw new Error('RSCC block runs past the file');
    const part = zlib.zstdDecompressSync(buf.subarray(at, at + size));
    if (part.length !== (i < count - 1 ? blockSize : total - blockSize * (count - 1))) throw new Error('RSCC block sizes do not add up');
    parts.push(part);
    at += size;
  }
  if (at + 4 !== buf.length || buf.toString('latin1', at) !== 'RSCC') throw new Error('RSCC has trailing bytes or no end magic');
  return Buffer.concat(parts);
}

// Issue 4086 round 1: where a scene keeps its PackedScene _bundled.node_ids values. RSCC wraps a Godot 4 binary resource
// (ResourceFormatSaverBinary, format 6) without its leading "RSRC": the header, the string table, the external and
// internal resource tables, every resource's properties value by value, then the "RSRC" end magic. Each internal resource
// must start at its listed offset; the last must be the PackedScene, with exactly one _bundled Dictionary that holds
// exactly one node_ids PackedInt32Array or PackedInt64Array as long as its node_count; the payload must end right after
// the magic. Any other layout throws, so it stays outside the envelope. Checked against two independent Godot 4.7.2
// imports of all 136 glb files: every pair differs only inside the slot this returns.
const VARIANT_FIXED = { 1: 0, 2: 4, 3: 4, 20: 16, 23: 4, 40: 8, 41: 8, 42: 0, 43: 0, 45: 8, 46: 16, 47: 12, 51: 16 };
const VARIANT_REALS = { 4: 1, 10: 2, 11: 4, 12: 3, 13: 4, 14: 4, 15: 6, 16: 9, 17: 12, 18: 6, 50: 4, 52: 16 };
const PACKED_WIDTH = { 32: 4, 33: 4, 36: 16, 48: 8, 49: 8 };
const PACKED_REALS = { 35: 3, 37: 2, 53: 4 };
function sceneNodeIds(buf) {
  let at = 0;
  const need = n => {
    if (!Number.isSafeInteger(n) || n < 0 || at + n > buf.length) throw new Error('scene resource ends early');
  };
  const u32 = () => { need(4); at += 4; return buf.readUInt32LE(at - 4); };
  const u64 = () => { need(8); at += 8; return buf.readBigUInt64LE(at - 8); };
  const skip = n => { need(n); at += n; };
  const bytes = n => { need(n); at += n; return buf.toString('latin1', at - n, at); };
  const str = () => bytes(u32());          // u32 length (with the NUL), then the bytes
  if (u32() !== 0 || u32() !== 0) throw new Error('scene resource is not little-endian with 32-bit reals');
  const major = u32();
  u32();                                    // minor version
  if (major !== 4 || u32() !== 6) throw new Error('scene resource is not Godot 4 binary format 6');
  if (str() !== 'PackedScene\0') throw new Error('scene resource is not a PackedScene');
  if (u64() !== 0n) throw new Error('scene resource has an import metadata offset');
  const flags = u32();
  if (flags & ~15) throw new Error('scene resource has unknown flags');
  skip(8);                                  // uid
  if (flags & 8) str();                     // script class
  skip(11 * 4);                             // reserved
  const real = flags & 4 ? 8 : 4;
  const strings = [];
  for (let n = u32(); n > 0; n--) strings.push(str());
  for (let n = u32(); n > 0; n--) { str(); str(); skip(8); }        // external resources: type, path, uid
  const offsets = [];
  for (let n = u32(); n > 0; n--) { str(); offsets.push(u64()); }   // internal resources: path, offset
  const name = () => {
    const id = u32();
    if (id & 0x80000000) return bytes(id & 0x7fffffff);
    if (id >= strings.length) throw new Error('scene resource names a missing string');
    return strings[id];
  };
  const value = (depth, collect) => {
    if (depth > 64) throw new Error('scene resource nests too deep');
    const start = at;
    const type = u32();
    const entries = collect ? [] : null;
    if (type in VARIANT_FIXED) skip(VARIANT_FIXED[type]);
    else if (type in VARIANT_REALS) skip(VARIANT_REALS[type] * real);
    else if (type === 5 || type === 44) str();                        // String, StringName
    else if (type === 22) {                                           // NodePath: name and subname counts, then names
      need(4);
      const count = buf.readUInt16LE(at) + (buf.readUInt16LE(at + 2) & 0x7fff);
      at += 4;
      for (let i = 0; i < count; i++) name();
    } else if (type === 24) {                                         // Object: empty, external, internal, external index
      const kind = u32();
      if (kind === 1) { str(); str(); } else if (kind === 2 || kind === 3) u32();
      else if (kind !== 0) throw new Error('scene resource has an unknown object kind');
    } else if (type === 26) {                                         // Dictionary
      for (let n = u32() & 0x7fffffff; n > 0; n--) {
        const key = value(depth + 1, false);
        const val = value(depth + 1, false);
        if (entries) entries.push([key, val]);
      }
    } else if (type === 30) {                                         // Array
      for (let n = u32() & 0x7fffffff; n > 0; n--) value(depth + 1, false);
    } else if (type === 31) {                                         // PackedByteArray, padded to 4 bytes
      const n = u32();
      skip(n + ((4 - (n % 4)) % 4));
    } else if (type in PACKED_WIDTH) skip(u32() * PACKED_WIDTH[type]);
    else if (type in PACKED_REALS) skip(u32() * PACKED_REALS[type] * real);
    else if (type === 34) { for (let n = u32(); n > 0; n--) str(); } // PackedStringArray
    else throw new Error(`scene resource has unknown value type ${type}`);
    return { type, start, end: at, entries };
  };
  let ids = null;
  let nodeCount = null;
  let bundled = 0;
  for (let i = 0; i < offsets.length; i++) {
    if (offsets[i] !== BigInt(at)) throw new Error('scene resource offsets do not match its layout');
    const main = i === offsets.length - 1;
    if (str() !== 'PackedScene\0' && main) throw new Error('scene resource does not end with its PackedScene');
    for (let n = u32(); n > 0; n--) {
      const prop = name();                  // always read: it is part of the layout
      const isBundled = main && prop === '_bundled\0';
      const v = value(0, isBundled);
      if (!isBundled) continue;
      bundled++;
      if (v.type !== 26) throw new Error('_bundled is not a Dictionary');
      for (const [key, val] of v.entries) {
        if (key.type !== 5 && key.type !== 44) throw new Error('_bundled has a key that is not a string');
        const text = buf.toString('latin1', key.start + 8, key.end);
        if (text === 'node_ids\0') {
          if (ids || (val.type !== 32 && val.type !== 48)) throw new Error('_bundled node_ids is repeated or not a packed int array');
          ids = { start: val.start + 8, end: val.end, count: buf.readUInt32LE(val.start + 4) };
        } else if (text === 'node_count\0') {
          if (nodeCount !== null || val.type !== 3) throw new Error('_bundled node_count is repeated or not an int');
          nodeCount = buf.readInt32LE(val.start + 4);
        }
      }
    }
  }
  if (bytes(4) !== 'RSRC' || at !== buf.length) throw new Error('scene resource does not end with RSRC exactly');
  if (bundled !== 1 || !ids || ids.count !== nodeCount) throw new Error('scene resource has no single node_ids as long as node_count');
  return { start: ids.start, end: ids.end };
}

// '' when two scenes differ only inside their structurally located node_ids values, else why not.
const sceneCheck = (a, b) => scenePayloadCheck(rsccPayload(a), rsccPayload(b));
function scenePayloadCheck(pa, pb) {
  const [ia, ib] = [sceneNodeIds(pa), sceneNodeIds(pb)];
  if (pa.length !== pb.length || ia.start !== ib.start || ia.end !== ib.end) return 'scene node_ids layout differs';
  const same = (from, to) => pa.compare(pb, from, to, from, to) === 0;
  return same(0, ia.start) && same(ia.end, pa.length) ? '' : 'scene differs outside node_ids';
}

// GST2 .ctex (CompressedTexture2D, VRAM compressed): "GST2", version, size, flags, mip limit and 3 reserved u32, then data
// format (0 = image), u16 width, u16 height, mip count and image format (22 = BPTC_RGBA), then the BC7 mip chain: 16 bytes
// per 4x4 block, ceil(w/4) * ceil(h/4) blocks per mip. Returns the block count, or 0 for any other layout. All 849 real
// jpg and png .bptc.ctex imports match it exactly.
const BPTC_RGBA = 22;
function bptcBlocks(buf) {
  if (buf.length <= 52 || buf.toString('latin1', 0, 4) !== 'GST2' || buf.readUInt32LE(36) !== 0 ||
    buf.readUInt32LE(48) !== BPTC_RGBA) return 0;
  let [w, h] = [buf.readUInt16LE(40), buf.readUInt16LE(42)];
  const mips = buf.readUInt32LE(44);
  if (!w || !h || mips > 16) return 0;
  let size = 0;
  for (let m = 0; m <= mips; m++, w = Math.max(1, w >> 1), h = Math.max(1, h >> 1)) size += Math.ceil(w / 4) * Math.ceil(h / 4) * 16;
  return size === buf.length - 52 ? size / 16 : 0;
}

// A jpg or png BC7 texture pair: { reason } for a wrong or damaged import, else how many BC7 blocks differ. A BC7 block's
// mode is its lowest set bit, so a block whose first byte is 0 has none (reserved; no encoder writes one): zeroed or
// damaged data, never encoder noise.
function bptcCheck(a, b) {
  const blocks = bptcBlocks(a);
  if (!blocks || a.length !== b.length || !bptcBlocks(b)) return { reason: 'texture is not a whole BPTC_RGBA GST2 mip chain' };
  if (!a.subarray(0, 52).equals(b.subarray(0, 52))) return { reason: 'texture header differs' };
  let differ = 0;
  let invalid = 0;
  for (let at = 52; at < a.length; at += 16) {
    if (a.compare(b, at, at + 16, at, at + 16) === 0) continue;
    differ++;
    if (a[at] === 0 || b[at] === 0) invalid++;
  }
  if (invalid) return { reason: `${invalid} of ${differ} differing BC7 blocks have no valid mode (zeroed or damaged data)` };
  return { differ, total: blocks };
}

// The parts of a .import file that decide an import: the importer lines in [remap], [deps] (dest_files) and [params]. The
// uid line is left out: Godot writes a fresh random uid into every .import it generates.
function importSettings(text) {
  const sections = new Map();
  let current = null;
  let repeated = false;
  for (const line of String(text).replace(/\r\n/g, '\n').split('\n')) {
    const header = /^\[([A-Za-z_][\w./-]*)\]$/.exec(line);
    if (header) {
      current = header[1];
      if (sections.has(current)) repeated = true;
      sections.set(current, []);
    } else if (current !== null) sections.get(current).push(line);
  }
  const body = name => (sections.has(name) ? sections.get(name).join('\n').trim() : null);
  return {
    importer: (sections.get('remap') || []).filter(line => /^importer(_version)?=/.test(line)).join('\n') || null,
    deps: body('deps'),
    params: body('params'),
    repeated,
  };
}

// '' when both sides imported this output with the same importer and [params], else why not. settings(side, key) returns
// the text of the .import file whose import name (<file>-<md5 of res://path>) is key, or null.
function settingsReason(settings, output) {
  const { base } = importParts(output);
  const key = base.slice(base.lastIndexOf('/') + 1);
  const texts = ['baseline', 'arm'].map(side => settings(side, key));
  if (texts.includes(null)) return `.import settings not found on the ${texts[0] === null ? 'baseline' : 'arm'} side`;
  const [sb, sa] = texts.map(importSettings);
  if (sb.repeated || sa.repeated) return '.import repeats a section';
  const listed = `"res://.godot/imported/${output.slice(output.lastIndexOf('/') + 1)}"`;
  if (!(sb.deps || '').includes(listed) || !(sa.deps || '').includes(listed)) return '.import does not list this output';
  if (!sb.importer || sb.importer !== sa.importer) return 'importer differs';
  if (sb.params === null || sa.params === null) return 'import params missing';
  return sb.params === sa.params ? '' : 'import params differ';
}

// Every .import under <root>/godot (outside godot/.godot), keyed by the import name Godot gives its outputs:
// godot/assets/x/B16_23.jpg.import is "B16_23.jpg-" + md5("res://assets/x/B16_23.jpg").
function importFiles(root) {
  const found = new Map();
  const top = path.join(root, 'godot');
  const walk = dir => {
    let entries;
    try { entries = fs.readdirSync(dir, { withFileTypes: true }); } catch { return; }
    for (const entry of entries) {
      const full = path.join(dir, entry.name);
      if (entry.isDirectory()) {
        if (entry.name !== '.godot' && entry.name !== '.git') walk(full);
      } else if (entry.isFile() && entry.name.endsWith('.import')) {
        const res = path.relative(top, full).split(path.sep).join('/').slice(0, -'.import'.length);
        found.set(`${res.slice(res.lastIndexOf('/') + 1)}-${md5('res://' + res)}`, `godot/${res}.import`);
      }
    }
  };
  walk(top);
  return found;
}

// The merged tree's own copies of tracked files (one git cat-file --batch on HEAD), keyed by path.
function headBlobs(root, files) {
  const blobs = new Map();
  if (!files.length) return blobs;
  let out;
  try {
    out = execFileSync('git', ['-C', root, 'cat-file', '--batch'], { input: files.map(f => `HEAD:${f}\n`).join(''),
      maxBuffer: 256 << 20, stdio: ['pipe', 'pipe', 'ignore'] });
  } catch { return blobs; }
  let at = 0;
  for (const file of files) {
    const nl = out.indexOf(10, at);
    if (nl < 0) break;
    const m = /^[0-9a-f]+ (\w+) (\d+)$/.exec(out.toString('latin1', at, nl));
    at = nl + 1;
    if (!m) continue;                                       // "<name> missing": not tracked
    if (m[1] === 'blob') blobs.set(file, out.toString('utf8', at, at + Number(m[2])));
    at += Number(m[2]) + 1;
  }
  return blobs;
}

// settings(side, key) for two roots. Prepare Godot's archive holds only untracked sidecars, so a tracked .import missing
// from the baseline root is read from the arm root's HEAD: the job checks both imported the same merged tree.
function settingsLookup(roots) {
  let index = null;
  let head = null;
  const text = (root, rel) => { try { return fs.readFileSync(path.join(root, rel), 'utf8'); } catch { return null; } };
  return (side, key) => {
    if (!index) index = { baseline: importFiles(roots.baseline), arm: importFiles(roots.arm) };
    if (index[side].has(key)) return text(roots[side], index[side].get(key));
    if (side !== 'baseline' || !index.arm.has(key)) return null;
    if (!head) head = headBlobs(roots.arm, [...index.arm].filter(([k]) => !index.baseline.has(k)).map(([, rel]) => rel));
    return head.get(index.arm.get(key)) ?? null;
  };
}

// The class of one differing file: { kind: 'proven' }, { kind: 'bptc', differ, total } (a texture's blocks, counted
// once; its .md5 gets { kind: 'bptc' }) or { kind: 'outside', reason }. read(side, rel) returns a Buffer or null;
// listed(side) is that tree's manifest; differing is the set of differing files; settings is a settingsLookup; memo (a
// Map) keeps each result, so an output and its .md5 sidecar are checked once.
function classifyDiff(rel, ctx) {
  if (ctx.memo && ctx.memo.has(rel)) return ctx.memo.get(rel);
  const result = classifyOnce(rel, ctx);
  if (ctx.memo) ctx.memo.set(rel, result);
  return result;
}

function classifyOnce(rel, ctx) {
  const { read, listed, differing, settings } = ctx;
  const outside = reason => ({ kind: 'outside', reason });
  const { base, source, type } = importParts(rel);
  if (!base) return outside('not a Godot import name');
  const outputs = side => [...listed(side).keys()].filter(f => f.startsWith(base + '.') && f !== base + '.md5');
  const [outB, outA] = [outputs('baseline'), outputs('arm')];
  if (outB.length !== 1 || outA.length !== 1 || outB[0] !== outA[0]) return outside('not exactly one output for this import');
  const output = outB[0];
  const { type: outputType } = importParts(output);
  if (!(ENVELOPE_CLASSES[outputType] || []).includes(source)) return outside(`${source} ${outputType} is not a proven clean-control class`);
  const sidecars = ['baseline', 'arm'].map(side => read(side, base + '.md5'));
  const outs = ['baseline', 'arm'].map(side => read(side, output));
  if (sidecars.includes(null) || outs.includes(null)) return outside('output or .md5 sidecar unreadable');
  const [sb, sa] = sidecars.map(parseMd5Sidecar);
  if (!sb.source || !sb.dest || !sa.source || !sa.dest) return outside('.md5 sidecar needs exactly one source_md5 and one dest_md5 line');
  if (sb.source !== sa.source) return outside('source_md5 differs (different source bytes)');
  if (sb.dest !== md5(outs[0]) || sa.dest !== md5(outs[1])) return outside('dest_md5 does not describe the output on disk');
  const settingsWhy = settings ? settingsReason(settings, output) : '.import settings were not compared';
  if (settingsWhy) return outside(settingsWhy);
  if (type === '.md5') {
    if (sb.rest !== sa.rest) return outside('.md5 sidecar differs beyond dest_md5');
    if (!differing.has(output)) return outside('output identical but dest_md5 differs');
    const ofOutput = classifyDiff(output, ctx);
    return ofOutput.kind === 'bptc' ? { kind: 'bptc' } : ofOutput;
  }
  try {
    if (outputType === '.scn') {
      const why = sceneCheck(outs[0], outs[1]);
      return why ? outside(why) : { kind: 'proven' };
    }
    const texture = bptcCheck(outs[0], outs[1]);
    return texture.reason ? outside(texture.reason) : { kind: 'bptc', differ: texture.differ, total: texture.total };
  } catch (error) {
    return outside('class check failed: ' + error.message);
  }
}

// Compare two manifests. status names whether each import folder was there and any read errors; classify(rel, differing)
// returns a classifyDiff result for a differing file. No classify means every byte difference is unexplained.
function compareManifests(baseline, arm, { baselinePresent = true, armPresent = true, errors = [], classify = null } = {}) {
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
  const unexplained = [];
  const unverified = [];
  const textures = [];
  let proven = 0;
  for (const file of differs) {
    let c = { kind: 'outside', reason: 'no clean-control envelope' };
    if (classify) {
      try { c = classify(file, differing); } catch (error) { c = { kind: 'outside', reason: 'envelope check failed: ' + error.message }; }
    }
    if (c.kind === 'proven') proven++;
    else if (c.kind === 'bptc') {
      unverified.push(file);
      if (c.total) textures.push({ file, differ: c.differ, total: c.total });
    } else unexplained.push(`${file} (${c.reason})`);
  }
  textures.sort((x, y) => y.differ / y.total - x.differ / x.total || (x.file < y.file ? -1 : 1));
  const blocksDiffer = textures.reduce((n, t) => n + t.differ, 0);
  const blocksTotal = textures.reduce((n, t) => n + t.total, 0);
  const textureLine = t => `${t.file} (bptc_unverified_diff: ${t.differ} of ${t.total} BC7 blocks, ${pct(t.differ, t.total)}%)`;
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
    within_clean_envelope: complete && structural && unexplained.length === 0 && unverified.length === 0,
    proven_equivalent_count: proven,
    bptc_unverified_count: unverified.length,
    bptc_unverified_textures: textures.length,
    bptc_blocks_differing: blocksDiffer,
    bptc_blocks_total: blocksTotal,
    bptc_block_pct: pct(blocksDiffer, blocksTotal),
    bptc_max_block_pct: textures.length ? pct(textures[0].differ, textures[0].total) : 0,
    bptc_unverified_sample: textures.slice(0, SAMPLE).map(textureLine),
    unexplained_count: unexplained.length,
    unexplained_sample: unexplained.slice(0, SAMPLE),
    outside_envelope_count: unexplained.length + unverified.length,
    outside_envelope_sample: [...unexplained, ...textures.map(textureLine)].slice(0, SAMPLE),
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
  const settings = settingsLookup(roots);
  const memo = new Map();
  return compareManifests(sides.baseline.files, sides.arm.files, {
    baselinePresent: sides.baseline.present,
    armPresent: sides.arm.present,
    errors: [...sides.baseline.errors.map(e => 'baseline ' + e), ...sides.arm.errors.map(e => 'arm ' + e)],
    classify: (rel, differing) => classifyDiff(rel, { read, listed, differing, settings, memo }),
  });
}

const count = value => (Number.isInteger(value) && value >= 0 ? value : null);

// The arm's explicit verdict fields, recomputed from its raw result so an older or partial result reads the same way.
// baseline_agreement: "yes" only for load_ok and a complete byte-exact comparison; "within clean envelope" when every
// difference is proven equivalent (never "yes", and never with an unverified BC7 or unexplained difference left);
// "incomplete" when the comparison could not finish; otherwise "no".
function armVerdict(arm) {
  const c = arm.comparison && typeof arm.comparison === 'object' ? arm.comparison : {};
  const complete = c.comparison_complete === true;
  const [missing, extra, diffs] = [count(c.missing_files), count(c.extra_files), count(c.byte_diff_count)];
  const structural = missing === 0 && extra === 0;
  const byteExact = complete && structural && diffs === 0;
  const within = byteExact ||
    (complete && structural && diffs !== null && c.within_clean_envelope === true && c.outside_envelope_count === 0);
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
    bptc_unverified_count: count(c.bptc_unverified_count),
    unexplained_count: count(c.unexplained_count),
    baseline_agreement: agreement,
  };
}

// The arm step's log line and any warning, from its verdict.
function verdictLines(name, v) {
  const types = Object.entries(v.byte_diff_by_ext).map(([k, n]) => `${k} ${n}`).join(', ') || 'none';
  const lines = [`Shadow ${name} verdict: load_ok ${v.load_ok}, comparison_complete ${v.comparison_complete}, ` +
    `byte_exact ${v.byte_exact}, within_clean_envelope ${v.within_clean_envelope}, baseline_agreement ${v.baseline_agreement}; ` +
    `byte diffs ${v.byte_diff_count ?? 'n/a'} (${types}), missing ${v.missing_files ?? 'n/a'}, extra ${v.extra_files ?? 'n/a'}; ` +
    `unverified BC7 ${v.bptc_unverified_count ?? 'n/a'}, unexplained ${v.unexplained_count ?? 'n/a'}`];
  if (!v.comparison_complete) {
    lines.push(`::warning::Shadow ${name}: the imported-bytes comparison is incomplete (see the shadow summary table).`);
  } else if (!v.byte_exact) {
    lines.push(`::warning::Shadow ${name}: imported bytes differ from Prepare Godot's import: ${v.byte_diff_count} byte diffs, ` +
      `${v.missing_files} missing, ${v.extra_files} extra; within clean envelope: ${v.within_clean_envelope}; ` +
      `unverified BC7 ${v.bptc_unverified_count ?? 'n/a'}, unexplained ${v.unexplained_count ?? 'n/a'} (see the shadow summary table).`);
  }
  return lines.join('\n') + '\n';
}

const cell = value => String(value ?? 'n/a').replace(/\|/g, '/');

// Prepare Godot's own cache state. Only a miss is a cold import; an exact hit is not a cold control. An exact archive
// that Prepare Godot refused (truncated, damaged, foreign or pre-manifest) and replaced with a cold import is cold too.
function baselineHit(cacheHit, restore = '') {
  if (restore === 'damaged') return 'exact archive refused, imported cold (cold baseline)';
  return cacheHit === 'true' ? 'exact hit (not cold; exclude from cold-control count)' : 'miss (cold baseline)';
}

// The step summary: one row per arm, plus Prepare Godot as the baseline.
function summaryTable(arms, baselineCacheHit = '', baselineRestore = '') {
  const lines = [
    '### Godot import cache shadow (issue 3975, not required)',
    '',
    '| Arm | Cache hit | Import s | Total prep s | load_ok | Comparison complete | Byte exact | Within clean envelope | ' +
      'Unverified BC7 / unexplained | Baseline agreement | Files (match / byte diff / missing / extra) | Byte diffs by type |',
    '| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |',
    `| Prepare Godot (baseline, exact HEAD:godot key) | ${baselineHit(baselineCacheHit, baselineRestore)} | see Prepare Godot | ` +
      'see Prepare Godot | true | baseline | baseline | baseline | baseline | baseline | baseline | baseline |',
  ];
  for (const arm of arms) {
    const v = armVerdict(arm);
    const c = arm.comparison || {};
    const counted = Number.isInteger(c.compared) && v.byte_diff_count !== null;
    const counts = counted ? `${c.match} / ${v.byte_diff_count} / ${v.missing_files} / ${v.extra_files}` : 'not compared';
    const types = counted ? Object.entries(v.byte_diff_by_ext).map(([k, n]) => `${k} ${n}`).join(', ') || 'none' : 'n/a';
    const residual = counted ? `${cell(v.bptc_unverified_count)} / ${cell(v.unexplained_count)}` : 'n/a';
    const load = v.load_ok ? 'true' : `false (${cell(arm.load)})`;
    const refused = arm.damaged_archive === true ? ` (archive refused: ${cell(arm.archive_refused || 'damaged')})` : '';
    lines.push(`| ${cell(arm.label)} | ${cell(arm.hit)}${refused} | ` +
      `${cell(arm.import_seconds)} | ${cell(arm.total_seconds)} | ${load} | ${v.comparison_complete} | ${v.byte_exact} | ` +
      `${v.within_clean_envelope} | ${residual} | ${v.baseline_agreement} | ${counts} | ${cell(types)} |`);
  }
  lines.push('', 'Compared: every file under godot/.godot/imported, none excluded. Never compared (outside imported/): ' +
    'godot/.godot/uid_cache.bin, godot/.godot/editor/filesystem_cache*, .uid sidecars.',
    'Baseline agreement is yes only when load_ok is true and the comparison is complete and byte exact (no missing, extra or ' +
    'differing file). Within clean envelope covers only proven differences (issue 4086): glb .scn files whose PackedScene ' +
    'differs only in its _bundled.node_ids values, found by walking the resource, with the same source_md5, current ' +
    'dest_md5 lines and the same .import importer and [params] on both sides, and their .md5 dest_md5 lines. Unverified BC7 ' +
    'counts jpg and png .bptc.ctex files and their .md5 that pass all of that plus the GST2 header and size but differ in ' +
    'BC7 blocks: never proven, measured for issue 3978. Unexplained is every other difference.');
  for (const arm of arms) {
    const c = arm.comparison || {};
    if (arm.matched_key) lines.push(`${arm.label} restored ${arm.matched_key}.`);
    if (count(c.bptc_unverified_textures)) {
      lines.push(`${arm.label} unverified BC7: ${c.bptc_unverified_textures} textures, ${c.bptc_blocks_differing} of ` +
        `${c.bptc_blocks_total} BC7 blocks differ (${c.bptc_block_pct}%), worst ${c.bptc_max_block_pct}%.`);
    }
    for (const [key, what] of [['incomplete_reasons', 'incomplete because'], ['missing_sample', 'missing'],
      ['extra_sample', 'extra'], ['unexplained_sample', 'unexplained differences'],
      ['bptc_unverified_sample', 'unverified BC7 textures, worst first'], ['byte_diff_sample', 'first byte diffs']]) {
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
  if (mode === 'write-meta') {
    const [outPath] = rest;
    if (!outPath) throw new Error('Usage: import_shadow.js write-meta <json path>');
    const payload = writeTrackedMeta(outPath);
    return `wrote tracked import metadata (${Object.keys(payload.tracked_imports).length} files)\n`;
  }
  if (mode === 'prune-partial') {
    const [metaPath] = rest;
    if (!metaPath) throw new Error('Usage: import_shadow.js prune-partial <json path>');
    const res = prunePartial(metaPath);
    return `partial prune: removed ${res.removedImports} stale/orphan import(s), ${res.removedSidecars} orphan sidecar(s), ${res.staleTrackedCount} changed tracked .import(s)\n`;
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
  throw new Error('Usage: node tools/ci/import_shadow.js keys --engine <sha256> | write-meta <json> | prune-partial <json> | compare <baseline> <arm> | finalize <json> | summary');
}

if (require.main === module) {
  try { process.stdout.write(main(process.argv.slice(2))); } catch (error) { console.error(error.message); process.exit(2); }
}

module.exports = { ARMS, WINNER, LOSER, TRACKED_META, baselineHit, IMPORT_EXTS, SKIP_DIRS, RECIPE_FILES, EXCLUDED, ENVELOPE_CLASSES,
  parseLsTree, projectSettings, isRuntimeSetting, extractScriptRefs, selectImporterInputs, selectImportInputs, importerHash, inputsHash, recipeHash, cacheKeys, keysFromRepo,
  trackedImportHashes, writeTrackedMeta, importStemOf, prunePartial, scan, manifest, importParts, parseMd5Sidecar, rsccPayload,
  sceneNodeIds, sceneCheck, scenePayloadCheck, bptcBlocks, bptcCheck, importSettings, settingsReason, importFiles, headBlobs,
  settingsLookup, classifyDiff, compareManifests, compareTrees, armVerdict, verdictLines, summaryTable, excluded, main };
