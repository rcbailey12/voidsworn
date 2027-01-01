'use strict';
// Issue 1491 (audit GH-01) & Issue 4085 (Wave 1C): enforce the 2 MB ceiling for tracked files
// outside godot/ and assets/ against an explicit reviewed baseline allowlist
// (tools/ci/big_files_allowlist.json). Newly introduced files over 2 MB or growth beyond a
// baseline file's recorded ceiling fail with exit code 1.
// Usage: node tools/ci/big_files.js [--root <dir>] [--allowlist <file>] [--base <ref>] [--include-worktree]
//        node tools/ci/big_files.js --self-test
// Node 22+, no dependencies. Run from anywhere: git runs in the repository root.
const fs = require('fs');
const path = require('path');
const { spawnSync } = require('child_process');

const ROOT = path.resolve(__dirname, '../..');
const DEFAULT_ALLOWLIST_PATH = path.join(__dirname, 'big_files_allowlist.json');
const LIMIT_BYTES = 2 * 1024 * 1024;
const BLENDER_NPZ_LIMIT_BYTES = 8 * 1024 * 1024;
const BLENDER_NPZ_RE = /^tools\/blender\/[^\\]+\.npz$/;
const EXEMPT_PREFIXES = ['godot/', 'assets/'];

function normalizePath(p) {
  return String(p || '').replace(/\\/g, '/').replace(/^\.\//, '');
}

function isExempt(p) {
  const norm = normalizePath(p);
  return EXEMPT_PREFIXES.some(prefix => norm.startsWith(prefix));
}

function limitForPath(p, defaultLimitBytes = LIMIT_BYTES) {
  const raw = String(p || '');
  if (raw.includes('\\') || !BLENDER_NPZ_RE.test(raw)) return defaultLimitBytes;
  const parts = raw.split('/');
  if (parts.some(seg => !seg || seg === '.' || seg === '..')) return defaultLimitBytes;
  return Math.max(defaultLimitBytes, BLENDER_NPZ_LIMIT_BYTES);
}

// entries: [{ path, bytes }]. Returns entries over their path limit outside exempt prefixes.
function findBig(entries, limitBytes = LIMIT_BYTES) {
  return entries.filter(e => !isExempt(e.path) && e.bytes > limitForPath(e.path, limitBytes));
}

function loadAllowlist(filePath = DEFAULT_ALLOWLIST_PATH) {
  const raw = fs.readFileSync(filePath, 'utf8');
  const doc = JSON.parse(raw);
  if (!doc || typeof doc !== 'object' || Array.isArray(doc) || !doc.files || typeof doc.files !== 'object' || Array.isArray(doc.files)) {
    throw new Error('Invalid big_files allowlist schema: expected object with files map');
  }
  const files = Object.create(null);
  for (const [k, v] of Object.entries(doc.files)) {
    const norm = normalizePath(k);
    if (!norm || typeof v !== 'number' || !Number.isSafeInteger(v) || v <= 0) {
      throw new Error('Invalid big_files allowlist entry: ' + JSON.stringify(k));
    }
    files[norm] = v;
  }
  return {
    limitBytes: Number.isSafeInteger(doc.limitBytes) && doc.limitBytes > 0 ? doc.limitBytes : LIMIT_BYTES,
    files,
    count: Object.keys(files).length,
  };
}

function findViolations(entries, allowlistFiles, limitBytes = LIMIT_BYTES) {
  const violations = [];
  for (const e of entries) {
    const norm = normalizePath(e.path);
    const pathLimit = limitForPath(e.path, limitBytes);
    if (isExempt(norm) || e.bytes <= pathLimit) continue;
    if (allowlistFiles && Object.prototype.hasOwnProperty.call(allowlistFiles, norm)) {
      const ceiling = allowlistFiles[norm];
      if (e.bytes <= ceiling) continue;
      violations.push({ path: norm, bytes: e.bytes, reason: 'grew', ceiling });
    } else {
      violations.push({ path: norm, bytes: e.bytes, reason: 'unallowlisted', ceiling: pathLimit });
    }
  }
  violations.sort((a, b) => b.bytes - a.bytes || (a.path < b.path ? -1 : a.path > b.path ? 1 : 0));
  return violations;
}

function formatMb(bytes) {
  return (bytes / (1024 * 1024)).toFixed(2);
}

function safePath(p) {
  return String(p).replace(/[^\x20-\x7e]/g, '?');
}

function warnLine(e) {
  return 'WARN big file: ' + safePath(e.path) + ' ' + formatMb(e.bytes) + ' MB';
}

function failLine(v) {
  let detail;
  if (v.reason === 'grew') {
    detail = 'grew past allowlist ceiling ' + formatMb(v.ceiling) + ' MB';
  } else if (v.reason === 'unverified') {
    detail = 'could not verify size of changed blob';
  } else {
    detail = 'unallowlisted; limit ' + formatMb(v.ceiling) + ' MB';
  }
  const sizePart = v.reason === 'unverified' ? 'unknown size' : formatMb(v.bytes) + ' MB';
  return 'FAIL big file: ' + safePath(v.path) + ' ' + sizePart + ' (' + detail + ')';
}

function gitIn(cwd, args, opts = {}) {
  const noLazy = opts.allowLazyFetch ? {} : { GIT_NO_LAZY_FETCH: '1' };
  const env = { ...process.env, ...(opts.env || {}), ...noLazy };
  if (opts.allowLazyFetch) delete env.GIT_NO_LAZY_FETCH;
  const spawnOpts = {
    cwd,
    encoding: 'utf8',
    maxBuffer: 64 * 1024 * 1024,
    windowsHide: true,
    ...opts,
    env,
  };
  delete spawnOpts.allowLazyFetch;
  return spawnSync('git', args, spawnOpts);
}

function findPromisorRemote(root) {
  const r = gitIn(root, ['config', '--get-regexp', '^remote\\..*\\.promisor$']);
  if (r.status === 0 && r.stdout) {
    for (const line of r.stdout.split(/\r?\n/)) {
      const m = /^remote\.(.+)\.promisor\s+true$/i.exec(line.trim());
      if (m) return m[1];
    }
  }
  const legacy = gitIn(root, ['config', '--get', 'extensions.partialclone']);
  if (legacy.status === 0 && legacy.stdout.trim()) return legacy.stdout.trim();
  return '';
}

function prefetchPromisorBlobs(root, oids) {
  if (oids.length <= 1) return;
  const remote = findPromisorRemote(root);
  if (!remote) return;
  for (let i = 0; i < oids.length; i += 200) {
    const chunk = oids.slice(i, i + 200);
    gitIn(root, [
      '-c', 'fetch.negotiationAlgorithm=noop',
      'fetch', '--quiet', '--no-tags', '--no-write-fetch-head', '--no-auto-maintenance',
      remote, ...chunk,
    ], { allowLazyFetch: true });
  }
}

function resolveBlobSizes(root, oids, { allowLazyFetch = false } = {}) {
  const sizes = new Map();
  if (!oids.length) return sizes;
  // Without allowLazyFetch, GIT_NO_LAZY_FETCH=1 guarantees zero promisor fetches on untouched
  // baseline blobs in blobless clones. With allowLazyFetch=true (used ONLY for the small set of
  // added/modified non-exempt PR paths), batch-fetch >1 missing OIDs in one round-trip first.
  if (allowLazyFetch && oids.length > 1) {
    prefetchPromisorBlobs(root, oids);
  }
  const r = gitIn(root, ['cat-file', '--batch-check=%(objectname) %(objecttype) %(objectsize)'], {
    input: oids.join('\n') + '\n',
    allowLazyFetch,
  });
  if (r.status !== 0) {
    if (allowLazyFetch) {
      return sizes;
    }
    throw new Error('git cat-file --batch-check failed: ' + String(r.stderr || r.error || '').trim().split(/\r?\n/)[0]);
  }
  for (const line of String(r.stdout || '').split(/\r?\n/)) {
    if (!line) continue;
    const m = /^([0-9a-f]{40})\s+blob\s+(\d+)$/.exec(line);
    if (m) sizes.set(m[1], Number(m[2]));
  }
  return sizes;
}

function resolveDiffBase(root, explicitBase = '') {
  const headRes = gitIn(root, ['rev-parse', '--verify', 'HEAD']);
  if (headRes.status !== 0) return { baseSha: '', isRootAtMain: false };
  const headSha = headRes.stdout.trim();
  const tryRef = ref => {
    if (!ref) return '';
    const v = gitIn(root, ['rev-parse', '--verify', '--quiet', ref + '^{commit}']);
    if (v.status !== 0) return '';
    const sha = v.stdout.trim();
    if (!sha) return '';
    const mb = gitIn(root, ['merge-base', sha, headSha]);
    if (mb.status === 0 && mb.stdout.trim()) return mb.stdout.trim();
    return sha;
  };
  if (explicitBase) {
    const resolved = tryRef(explicitBase);
    if (!resolved) throw new Error('Invalid --base ref: ' + explicitBase);
    return { baseSha: resolved, isRootAtMain: false };
  }
  const candidates = [];
  if (process.env.BIG_FILES_BASE) candidates.push(process.env.BIG_FILES_BASE);
  if (process.env.BASE_SHA) candidates.push(process.env.BASE_SHA);
  if (process.env.GITHUB_BASE_REF) {
    candidates.push('origin/' + process.env.GITHUB_BASE_REF, process.env.GITHUB_BASE_REF);
  }
  candidates.push('refs/remotes/origin/main', 'refs/heads/main');
  let sawHeadAtMain = false;
  for (const cand of candidates) {
    const resolved = tryRef(cand);
    if (resolved && resolved !== headSha) return { baseSha: resolved, isRootAtMain: false };
    if (resolved && resolved === headSha) sawHeadAtMain = true;
  }
  const p1 = gitIn(root, ['rev-parse', '--verify', '--quiet', 'HEAD^1^{commit}']);
  if (p1.status === 0 && p1.stdout.trim() && p1.stdout.trim() !== headSha) {
    return { baseSha: p1.stdout.trim(), isRootAtMain: false };
  }
  return { baseSha: '', isRootAtMain: sawHeadAtMain };
}

function listChangedNonExempt(root, baseSha) {
  const changed = new Set();
  if (!baseSha) return changed;
  // --no-renames prevents Git rename detection (-M) from fetching deleted blobs under GIT_NO_LAZY_FETCH=1;
  // --diff-filter=AMT catches adds (including renames-as-add), modifies, and symlink-to-regular type changes.
  const r = gitIn(root, ['diff', '--no-renames', '--name-only', '-z', '--diff-filter=AMT', baseSha, 'HEAD']);
  if (r.status !== 0) {
    throw new Error('git diff failed while checking changed files against ' + baseSha + ': ' +
      String(r.stderr || r.error || '').trim().split(/\r?\n/)[0]);
  }
  for (const rel of r.stdout.split('\0').filter(Boolean)) {
    if (!isExempt(rel)) changed.add(rel);
  }
  return changed;
}

function listHeadBlobs(root, { base = '' } = {}) {
  // Never pass -l to ls-tree: on blobless clones (filter: blob:none), ls-tree -l triggers
  // promisor fetches for every unmaterialized blob across the whole repository.
  const r = gitIn(root, ['ls-tree', '-r', '-z', 'HEAD']);
  if (r.status !== 0) {
    throw new Error('git ls-tree HEAD failed: ' + String(r.stderr || r.error || '').trim().split(/\r?\n/)[0]);
  }
  let totalTracked = 0;
  const nonExempt = [];
  const uniqueOids = new Set();
  for (const rec of r.stdout.split('\0')) {
    if (!rec) continue;
    const m = /^100\d+\s+blob\s+([0-9a-f]{40})\t(.+)$/.exec(rec);
    if (!m) continue;
    totalTracked++;
    const rawPath = m[2];
    if (isExempt(rawPath)) continue;
    nonExempt.push({ path: rawPath, oid: m[1] });
    uniqueOids.add(m[1]);
  }
  const oidSizes = resolveBlobSizes(root, Array.from(uniqueOids), { allowLazyFetch: false });
  const { baseSha, isRootAtMain } = resolveDiffBase(root, base);
  const changedNonExempt = listChangedNonExempt(root, baseSha);

  const byPath = new Map();
  const unmaterializedChanged = [];
  let skippedUnmaterialized = 0;
  for (const item of nonExempt) {
    if (oidSizes.has(item.oid)) {
      byPath.set(item.path, oidSizes.get(item.oid));
      continue;
    }
    const abs = path.join(root, normalizePath(item.path));
    try {
      const st = fs.lstatSync(abs);
      if (st.isFile()) {
        byPath.set(item.path, st.size);
        continue;
      }
    } catch { /* sparse / unmaterialized on disk */ }
    if (changedNonExempt.has(item.path)) {
      unmaterializedChanged.push(item);
    } else {
      skippedUnmaterialized++;
    }
  }

  // Fail closed if unmaterialized promisor blobs exist and no diff base could be resolved (unless HEAD is literally the root main commit).
  if (skippedUnmaterialized > 0 && !baseSha && !isRootAtMain) {
    throw new Error('cannot verify ' + skippedUnmaterialized + ' unmaterialized promisor blob(s): no diff base (origin/main, main, or HEAD^1) could be resolved; pass --base <ref>');
  }

  // Stage B: fetch sizes ONLY for added/modified/type-changed non-exempt PR blobs missing locally, failing closed if unverified.
  const unverifiedChanged = [];
  if (unmaterializedChanged.length) {
    const changedOids = Array.from(new Set(unmaterializedChanged.map(i => i.oid)));
    const fetchedSizes = resolveBlobSizes(root, changedOids, { allowLazyFetch: true });
    for (const item of unmaterializedChanged) {
      if (fetchedSizes.has(item.oid)) {
        byPath.set(item.path, fetchedSizes.get(item.oid));
      } else {
        unverifiedChanged.push(item.path);
      }
    }
  }
  return { byPath, totalTracked, skippedUnmaterialized, unverifiedChanged };
}

function mergeWorkingTreeSizes(root, byPath) {
  for (const diffArgs of [
    ['diff', '--no-renames', '--cached', '--name-only', '-z', '--diff-filter=AMT', 'HEAD'],
    ['diff', '--no-renames', '--name-only', '-z', '--diff-filter=AMT', 'HEAD'],
  ]) {
    const r = gitIn(root, diffArgs);
    if (r.status !== 0) {
      throw new Error('git ' + diffArgs.slice(0, 3).join(' ') + ' failed: ' +
        String(r.stderr || r.error || '').trim().split(/\r?\n/)[0]);
    }
    for (const rel of r.stdout.split('\0').filter(Boolean)) {
      if (isExempt(rel)) continue;
      const abs = path.join(root, normalizePath(rel));
      try {
        const st = fs.lstatSync(abs);
        if (st.isFile()) byPath.set(rel, st.size);
      } catch { /* sparse or absent */ }
    }
  }
}

function scanTree(root = ROOT, allowlistPath = DEFAULT_ALLOWLIST_PATH, { includeWorktree = false, base = '' } = {}) {
  const allow = loadAllowlist(allowlistPath);
  const { byPath, totalTracked, skippedUnmaterialized, unverifiedChanged } = listHeadBlobs(root, { base });
  if (includeWorktree) mergeWorkingTreeSizes(root, byPath);
  const entries = [];
  for (const [p, bytes] of byPath.entries()) entries.push({ path: p, bytes });
  const big = findBig(entries, allow.limitBytes);
  const violations = findViolations(entries, allow.files, allow.limitBytes);
  for (const p of unverifiedChanged) {
    violations.push({ path: p, bytes: 0, reason: 'unverified', ceiling: limitForPath(p, allow.limitBytes) });
  }
  violations.sort((a, b) => b.bytes - a.bytes || (a.path < b.path ? -1 : a.path > b.path ? 1 : 0));
  return {
    totalTracked,
    trackedBig: big.length,
    allowlistCount: allow.count,
    skippedUnmaterialized,
    unverifiedChangedCount: unverifiedChanged.length,
    violations,
  };
}

function selfTest() {
  const MB = 1024 * 1024;
  const cases = [
    ['3 MB docs/shots/x.png is flagged', [{ path: 'docs/shots/x.png', bytes: 3 * MB }], ['docs/shots/x.png']],
    ['3 MB godot/ships/x.glb is not flagged', [{ path: 'godot/ships/x.glb', bytes: 3 * MB }], []],
    ['3 MB assets/x.png is not flagged', [{ path: 'assets/x.png', bytes: 3 * MB }], []],
    ['1 MB docs/shots/y.png is not flagged', [{ path: 'docs/shots/y.png', bytes: 1 * MB }], []],
    ['exactly 2 MB is not flagged', [{ path: 'docs/z.bin', bytes: 2 * MB }], []],
    ['a path that only starts like godot is flagged', [{ path: 'godotx/a.bin', bytes: 3 * MB }], ['godotx/a.bin']],
    ['mixed list keeps only the right one', [
      { path: 'docs/shots/x.png', bytes: 3 * MB }, { path: 'godot/ships/x.glb', bytes: 3 * MB }, { path: 'docs/small.md', bytes: 1 * MB },
    ], ['docs/shots/x.png']],
    ['5 MB tools/blender .npz is allowed under 8 MB limit', [{ path: 'tools/blender/kits/sunward/hull.npz', bytes: 5 * MB }], []],
    ['exact 8 MB tools/blender .npz is allowed', [{ path: 'tools/blender/hull.npz', bytes: 8 * MB }], []],
    ['9 MB tools/blender .npz is flagged', [{ path: 'tools/blender/kits/sunward/hull.npz', bytes: 9 * MB }], ['tools/blender/kits/sunward/hull.npz']],
    ['3 MB tools/other .npz stays at 2 MB limit', [{ path: 'tools/other/foo.npz', bytes: 3 * MB }], ['tools/other/foo.npz']],
    ['3 MB tools/blender .png stays at 2 MB limit', [{ path: 'tools/blender/foo.png', bytes: 3 * MB }], ['tools/blender/foo.png']],
    ['3 MB traversal path under tools/blender stays at 2 MB limit', [{ path: 'tools/blender/../other/foo.npz', bytes: 3 * MB }], ['tools/blender/../other/foo.npz']],
    ['3 MB mixed-case TOOLS/BLENDER .npz stays at 2 MB limit', [{ path: 'TOOLS/BLENDER/test.npz', bytes: 3 * MB }], ['TOOLS/BLENDER/test.npz']],
    ['3 MB uppercase tools/blender .NPZ stays at 2 MB limit', [{ path: 'tools/blender/x.NPZ', bytes: 3 * MB }], ['tools/blender/x.NPZ']],
    ['3 MB backslash tools\\blender .npz stays at 2 MB limit', [{ path: 'tools\\blender\\x.npz', bytes: 3 * MB }], ['tools\\blender\\x.npz']],
    ['3 MB dot or empty segment under tools/blender stays at 2 MB limit', [
      { path: 'tools/blender/./x.npz', bytes: 3 * MB }, { path: 'tools/blender//x.npz', bytes: 3 * MB },
    ], ['tools/blender/./x.npz', 'tools/blender//x.npz']],
  ];
  let bad = 0;
  for (const [name, entries, want] of cases) {
    const got = findBig(entries).map(e => e.path);
    if (JSON.stringify(got) !== JSON.stringify(want)) { bad++; console.log('FAIL ' + name + ': got ' + JSON.stringify(got) + ', want ' + JSON.stringify(want)); }
  }
  const line = warnLine({ path: 'docs/shots/x.png', bytes: 3 * MB });
  if (line !== 'WARN big file: docs/shots/x.png 3.00 MB') { bad++; console.log('FAIL warn line: ' + line); }

  const allow = { 'docs/shots/baseline.png': 4 * MB };
  const allowCases = [
    ['allowlisted file at ceiling passes', [{ path: 'docs/shots/baseline.png', bytes: 4 * MB }], []],
    ['allowlisted file shrunk below ceiling passes', [{ path: 'docs/shots/baseline.png', bytes: 3 * MB }], []],
    ['allowlisted file grown past ceiling fails', [{ path: 'docs/shots/baseline.png', bytes: 4 * MB + 1 }], ['docs/shots/baseline.png:grew']],
    ['unallowlisted new big file fails', [{ path: 'docs/shots/new.png', bytes: 3 * MB }], ['docs/shots/new.png:unallowlisted']],
    ['exempt godot big file passes without allowlist', [{ path: 'godot/big.glb', bytes: 9 * MB }], []],
    ['5 MB tools/blender .npz passes without allowlist', [{ path: 'tools/blender/kits/hull.npz', bytes: 5 * MB }], []],
    ['9 MB tools/blender .npz fails unallowlisted', [{ path: 'tools/blender/kits/hull.npz', bytes: 9 * MB }], ['tools/blender/kits/hull.npz:unallowlisted']],
    ['3 MB tools/blender .png fails unallowlisted', [{ path: 'tools/blender/foo.png', bytes: 3 * MB }], ['tools/blender/foo.png:unallowlisted']],
    ['3 MB tools/other .npz fails unallowlisted', [{ path: 'tools/other/foo.npz', bytes: 3 * MB }], ['tools/other/foo.npz:unallowlisted']],
    ['3 MB TOOLS/BLENDER .npz fails unallowlisted', [{ path: 'TOOLS/BLENDER/test.npz', bytes: 3 * MB }], ['TOOLS/BLENDER/test.npz:unallowlisted']],
    ['3 MB tools/blender .NPZ fails unallowlisted', [{ path: 'tools/blender/x.NPZ', bytes: 3 * MB }], ['tools/blender/x.NPZ:unallowlisted']],
    ['3 MB backslash tools\\blender .npz fails unallowlisted', [{ path: 'tools\\blender\\x.npz', bytes: 3 * MB }], ['tools/blender/x.npz:unallowlisted']],
  ];
  for (const [name, entries, want] of allowCases) {
    const got = findViolations(entries, allow).map(v => v.path + ':' + v.reason);
    if (JSON.stringify(got) !== JSON.stringify(want)) { bad++; console.log('FAIL ' + name + ': got ' + JSON.stringify(got) + ', want ' + JSON.stringify(want)); }
  }
  const fl = failLine({ path: 'docs/shots/new.png', bytes: 3 * MB, reason: 'unallowlisted', ceiling: 2 * MB });
  if (fl !== 'FAIL big file: docs/shots/new.png 3.00 MB (unallowlisted; limit 2.00 MB)') { bad++; console.log('FAIL failLine: ' + fl); }

  let repoChecked = 0;
  let repoSkipped = 0;
  if (fs.existsSync(DEFAULT_ALLOWLIST_PATH) && gitIn(ROOT, ['rev-parse', '--verify', 'HEAD']).status === 0) {
    const res = scanTree(ROOT, DEFAULT_ALLOWLIST_PATH);
    repoChecked = res.trackedBig;
    repoSkipped = res.skippedUnmaterialized;
    for (const v of res.violations) { bad++; console.log(failLine(v)); }
  }

  const total = cases.length + allowCases.length + 2;
  if (bad) { console.log('FAIL big_files self-test: ' + bad + ' problem(s)'); return 1; }
  const skipNote = repoSkipped ? ', ' + repoSkipped + ' unmaterialized promisor blobs skipped' : '';
  console.log('PASS big_files self-test: ' + total + ' unit cases, HEAD clean (' + repoChecked + ' allowlisted baseline files' + skipNote + ')');
  return 0;
}

function parseCli(argv) {
  const opts = { selfTest: false, root: ROOT, allowlist: DEFAULT_ALLOWLIST_PATH, includeWorktree: false, base: '' };
  for (let i = 0; i < argv.length; i++) {
    if (argv[i] === '--self-test') opts.selfTest = true;
    else if (argv[i] === '--include-worktree') opts.includeWorktree = true;
    else if (argv[i] === '--root' && argv[i + 1]) opts.root = path.resolve(argv[++i]);
    else if (argv[i] === '--allowlist' && argv[i + 1]) opts.allowlist = path.resolve(argv[++i]);
    else if (argv[i] === '--base' && argv[i + 1]) opts.base = argv[++i];
    else throw new Error('Unknown argument: ' + argv[i]);
  }
  return opts;
}

function main(argv = process.argv.slice(2)) {
  const opts = parseCli(argv);
  if (opts.selfTest) return selfTest();
  const res = scanTree(opts.root, opts.allowlist, { includeWorktree: opts.includeWorktree, base: opts.base });
  for (const v of res.violations) console.log(failLine(v));
  if (res.violations.length) {
    console.log('FAIL big_files: ' + res.violations.length + ' violation(s) over ' + formatMb(LIMIT_BYTES) + ' MB outside godot/ and assets/');
    return 1;
  }
  const skipNote = res.skippedUnmaterialized ? ', ' + res.skippedUnmaterialized + ' unmaterialized promisor blobs skipped' : '';
  console.log('PASS big_files: 0 unallowlisted or grown files over ' + formatMb(LIMIT_BYTES) + ' MB (' + res.trackedBig + ' baseline allowlisted' + skipNote + ')');
  return 0;
}

if (require.main === module) {
  try {
    process.exitCode = main();
  } catch (e) {
    console.error('FAIL big_files: ' + String(e && e.message || e).replace(/[\r\n]+/g, ' '));
    process.exitCode = 1;
  }
}

module.exports = {
  isExempt,
  limitForPath,
  findBig,
  findViolations,
  loadAllowlist,
  scanTree,
  warnLine,
  failLine,
  LIMIT_BYTES,
  BLENDER_NPZ_LIMIT_BYTES,
  DEFAULT_ALLOWLIST_PATH,
};
