'use strict';
// Issue 1491 (audit GH-01) & Issue 4085 (Wave 1C): enforce the 2 MB ceiling for tracked files
// outside godot/ and assets/ against an explicit reviewed baseline allowlist
// (tools/ci/big_files_allowlist.json). Newly introduced files over 2 MB or growth beyond a
// baseline file's recorded ceiling fail with exit code 1.
// Usage: node tools/ci/big_files.js [--root <dir>] [--allowlist <file>] [--include-worktree]
//        node tools/ci/big_files.js --self-test
// Node 22+, no dependencies. Run from anywhere: git runs in the repository root.
const fs = require('fs');
const path = require('path');
const { spawnSync } = require('child_process');

const ROOT = path.resolve(__dirname, '../..');
const DEFAULT_ALLOWLIST_PATH = path.join(__dirname, 'big_files_allowlist.json');
const LIMIT_BYTES = 2 * 1024 * 1024;
const EXEMPT_PREFIXES = ['godot/', 'assets/'];

function normalizePath(p) {
  return String(p || '').replace(/\\/g, '/').replace(/^\.\//, '');
}

function isExempt(p) {
  const norm = normalizePath(p);
  return EXEMPT_PREFIXES.some(prefix => norm.startsWith(prefix));
}

// entries: [{ path, bytes }]. Returns entries over LIMIT_BYTES outside exempt prefixes.
function findBig(entries) {
  return entries.filter(e => !isExempt(e.path) && e.bytes > LIMIT_BYTES);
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
    if (isExempt(norm) || e.bytes <= limitBytes) continue;
    if (allowlistFiles && Object.prototype.hasOwnProperty.call(allowlistFiles, norm)) {
      const ceiling = allowlistFiles[norm];
      if (e.bytes <= ceiling) continue;
      violations.push({ path: norm, bytes: e.bytes, reason: 'grew', ceiling });
    } else {
      violations.push({ path: norm, bytes: e.bytes, reason: 'unallowlisted', ceiling: limitBytes });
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
  const detail = v.reason === 'grew'
    ? 'grew past allowlist ceiling ' + formatMb(v.ceiling) + ' MB'
    : 'unallowlisted; limit ' + formatMb(v.ceiling) + ' MB';
  return 'FAIL big file: ' + safePath(v.path) + ' ' + formatMb(v.bytes) + ' MB (' + detail + ')';
}

function gitIn(cwd, args, opts = {}) {
  const env = { ...process.env, ...(opts.env || {}), GIT_NO_LAZY_FETCH: '1' };
  return spawnSync('git', args, {
    cwd,
    encoding: 'utf8',
    maxBuffer: 64 * 1024 * 1024,
    windowsHide: true,
    ...opts,
    env,
  });
}

function resolveLocalBlobSizes(root, oids) {
  const sizes = new Map();
  if (!oids.length) return sizes;
  // GIT_NO_LAZY_FETCH=1 guarantees zero promisor fetches on blobless (filter: blob:none) clones:
  // locally present blobs return "<oid> blob <size>", unmaterialized remote blobs return "<oid> missing".
  const r = gitIn(root, ['cat-file', '--batch-check=%(objectname) %(objecttype) %(objectsize)'], {
    input: oids.join('\n') + '\n',
  });
  if (r.status !== 0) {
    throw new Error('git cat-file --batch-check failed: ' + String(r.stderr || r.error || '').trim().split(/\r?\n/)[0]);
  }
  for (const line of String(r.stdout || '').split(/\r?\n/)) {
    if (!line) continue;
    const m = /^([0-9a-f]{40})\s+blob\s+(\d+)$/.exec(line);
    if (m) sizes.set(m[1], Number(m[2]));
  }
  return sizes;
}

function listHeadBlobs(root) {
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
    const norm = normalizePath(m[2]);
    if (isExempt(norm)) continue;
    nonExempt.push({ path: norm, oid: m[1] });
    uniqueOids.add(m[1]);
  }
  const oidSizes = resolveLocalBlobSizes(root, Array.from(uniqueOids));
  const byPath = new Map();
  let skippedUnmaterialized = 0;
  for (const item of nonExempt) {
    if (oidSizes.has(item.oid)) {
      byPath.set(item.path, oidSizes.get(item.oid));
      continue;
    }
    const abs = path.join(root, item.path);
    try {
      const st = fs.lstatSync(abs);
      if (st.isFile()) {
        byPath.set(item.path, st.size);
        continue;
      }
    } catch { /* sparse / unmaterialized on disk */ }
    skippedUnmaterialized++;
  }
  return { byPath, totalTracked, skippedUnmaterialized };
}

function mergeWorkingTreeSizes(root, byPath) {
  for (const diffArgs of [
    ['diff', '--cached', '--name-only', '-z', '--diff-filter=AM', 'HEAD'],
    ['diff', '--name-only', '-z', '--diff-filter=AM', 'HEAD'],
  ]) {
    const r = gitIn(root, diffArgs);
    if (r.status !== 0) continue;
    for (const rel of r.stdout.split('\0').filter(Boolean)) {
      const norm = normalizePath(rel);
      if (isExempt(norm)) continue;
      const abs = path.join(root, norm);
      try {
        const st = fs.lstatSync(abs);
        if (st.isFile()) byPath.set(norm, st.size);
      } catch { /* sparse or absent */ }
    }
  }
}

function scanTree(root = ROOT, allowlistPath = DEFAULT_ALLOWLIST_PATH, { includeWorktree = false } = {}) {
  const allow = loadAllowlist(allowlistPath);
  const { byPath, totalTracked, skippedUnmaterialized } = listHeadBlobs(root);
  if (includeWorktree) mergeWorkingTreeSizes(root, byPath);
  const entries = [];
  for (const [p, bytes] of byPath.entries()) entries.push({ path: p, bytes });
  const big = findBig(entries);
  const violations = findViolations(entries, allow.files, allow.limitBytes);
  return {
    totalTracked,
    trackedBig: big.length,
    allowlistCount: allow.count,
    skippedUnmaterialized,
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
  const opts = { selfTest: false, root: ROOT, allowlist: DEFAULT_ALLOWLIST_PATH, includeWorktree: false };
  for (let i = 0; i < argv.length; i++) {
    if (argv[i] === '--self-test') opts.selfTest = true;
    else if (argv[i] === '--include-worktree') opts.includeWorktree = true;
    else if (argv[i] === '--root' && argv[i + 1]) opts.root = path.resolve(argv[++i]);
    else if (argv[i] === '--allowlist' && argv[i + 1]) opts.allowlist = path.resolve(argv[++i]);
    else throw new Error('Unknown argument: ' + argv[i]);
  }
  return opts;
}

function main(argv = process.argv.slice(2)) {
  const opts = parseCli(argv);
  if (opts.selfTest) return selfTest();
  const res = scanTree(opts.root, opts.allowlist, { includeWorktree: opts.includeWorktree });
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
  findBig,
  findViolations,
  loadAllowlist,
  scanTree,
  warnLine,
  failLine,
  LIMIT_BYTES,
  DEFAULT_ALLOWLIST_PATH,
};
