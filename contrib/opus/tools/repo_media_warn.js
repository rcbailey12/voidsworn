'use strict';

// Issue 3396 (Storage item 2 of 5): warning-only CI row that lists media files added or grown
// outside the allowed media roots and reports the total MB added without failing "All checks".
// Base resolution follows PR 3391 (ci_diff_base.js): pinned main (CI_PLAN_MAIN) on a PR, and a
// fixed recorded baseline verified with ensureCommit on a main push; an unprovable base FAILS.
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { pinIsHead, ensureCommit } = require('./ci_diff_base');

const ROOT = path.resolve(__dirname, '../../..');
const MB = 1024 * 1024;
const ZERO_SHA = /^0+$/;
const MEDIA_EXT = /\.(?:png|jpe?g|webp|exr|mp4|webm|wav|ogg|glb|blend|zip)$/i;
const EXEMPT_PREFIXES = ['godot/', 'assets/', 'hulls_hi/', 'rocks_hi/', 'docs/ship_pipeline/'];

// Fixed recorded baseline on main (PR 4429, refreshed by issue 4430). An old baseline makes every main push fetch
// thousands of omitted blobs to size them.
// On a main push CI pins main to HEAD, so we compare against this baseline to cover skipped pushes.
const MEDIA_BASELINE = '775e0ce971ddfdd280b83c68bdcf0348f3bbd078';
const SUMMARY_MAX_ITEMS = 50;

function normalizePath(p) {
  return String(p || '').replace(/\\/g, '/').replace(/^\.\//, '');
}

function isMedia(p) {
  return MEDIA_EXT.test(normalizePath(p));
}

function isExempt(p) {
  const norm = normalizePath(p);
  return EXEMPT_PREFIXES.some(prefix => norm.startsWith(prefix));
}

function isWarnTarget(p) {
  return isMedia(p) && !isExempt(p);
}

function formatMb(bytes) {
  return (bytes / MB).toFixed(2);
}

function safePath(p) {
  return normalizePath(p).replace(/[^\x20-\x7e]/g, '?');
}

function gitRun(root, args, input) {
  const opts = {
    cwd: root,
    encoding: 'utf8',
    maxBuffer: 64 * 1024 * 1024,
    windowsHide: true,
    stdio: [input === undefined ? 'ignore' : 'pipe', 'pipe', 'pipe'],
  };
  if (input !== undefined) opts.input = input;
  return execFileSync('git', args, opts);
}

function resolveBase(root, pin, baseline = MEDIA_BASELINE) {
  if (pinIsHead(root, pin)) return ensureCommit(root, baseline);
  if (pin) return gitRun(root, ['merge-base', pin, 'HEAD']).trim();
  return gitRun(root, ['merge-base', 'origin/main', 'HEAD']).trim();
}

function blobSizes(root, shas) {
  const sizes = new Map();
  if (!shas.length) return sizes;
  const out = gitRun(root, ['cat-file', '--batch-check=%(objectname) %(objectsize)'], shas.join('\n') + '\n');
  const lines = out.split(/\r?\n/).filter(Boolean);
  if (lines.length !== shas.length) {
    throw new Error(`git cat-file returned ${lines.length} line(s) for ${shas.length} blob(s)`);
  }
  for (let i = 0; i < shas.length; i++) {
    const parts = lines[i].split(' ');
    const size = Number(parts[1]);
    if (parts.length !== 2 || parts[0] !== shas[i] || !Number.isSafeInteger(size) || size < 0) {
      throw new Error(`could not read size of git blob ${shas[i]}: ${lines[i]}`);
    }
    sizes.set(shas[i], size);
  }
  return sizes;
}

function fileSizeOnDisk(root, rel) {
  try {
    const st = fs.lstatSync(path.join(root, rel));
    return st.isFile() ? st.size : null;
  } catch (error) {
    if (error.code === 'ENOENT') return null;
    throw error;
  }
}

function scanMediaGrowth(root, pin, baseline = MEDIA_BASELINE) {
  const base = resolveBase(root, pin, baseline);
  const raw = gitRun(root, ['diff', '--raw', '-z', '--no-abbrev', '--no-renames', '--diff-filter=ACMT', base, '--']);
  const tokens = raw ? raw.split('\0') : [];
  const candidates = [];
  const seen = new Set();
  const shas = new Set();

  for (let i = 0; i + 1 < tokens.length; i += 2) {
    const meta = tokens[i];
    const file = tokens[i + 1];
    if (!meta || !file) continue;
    const [oldMode, newMode, oldBlob, newBlob, status] = meta.split(' ');
    if (!/^100/.test(newMode || '')) continue;
    const norm = normalizePath(file);
    if (!isWarnTarget(norm)) continue;
    seen.add(norm);
    const oldSha = /^:100/.test(oldMode || '') && !ZERO_SHA.test(oldBlob || '') ? oldBlob : null;
    const newSha = !ZERO_SHA.test(newBlob || '') ? newBlob : null;
    if (oldSha) shas.add(oldSha);
    if (newSha) shas.add(newSha);
    candidates.push({ path: norm, status: status || 'M', oldSha, newSha });
  }

  // Artoo on PR 3408: a same-content move between warning-scope folders is not growth. Pair each added blob with a
  // deleted blob of the same content inside the warning scope; a move out of an exempt root still warns (its delete
  // is not in scope).
  const delRaw = gitRun(root, ['diff', '--raw', '-z', '--no-abbrev', '--no-renames', '--diff-filter=D', base, '--']);
  const delTokens = delRaw ? delRaw.split('\0') : [];
  const deletedBlobs = new Map();
  for (let i = 0; i + 1 < delTokens.length; i += 2) {
    const [oldMode, , oldBlob] = (delTokens[i] || '').split(' ');
    if (!/^:100/.test(oldMode || '') || !isWarnTarget(normalizePath(delTokens[i + 1]))) continue;
    deletedBlobs.set(oldBlob, (deletedBlobs.get(oldBlob) || 0) + 1);
  }
  for (let i = candidates.length - 1; i >= 0; i--) {
    const entry = candidates[i];
    if (entry.oldSha || !entry.newSha || !deletedBlobs.get(entry.newSha)) continue;
    deletedBlobs.set(entry.newSha, deletedBlobs.get(entry.newSha) - 1);
    candidates.splice(i, 1);
  }

  const untrackedRaw = gitRun(root, ['ls-files', '--others', '--exclude-standard', '-z']);
  for (const file of untrackedRaw ? untrackedRaw.split('\0').filter(Boolean) : []) {
    const norm = normalizePath(file);
    if (seen.has(norm) || !isWarnTarget(norm)) continue;
    seen.add(norm);
    candidates.push({ path: norm, status: 'A', oldSha: null, newSha: null });
  }

  const sizes = blobSizes(root, [...shas]);
  const findings = [];
  for (const entry of candidates) {
    const oldBytes = entry.oldSha ? sizes.get(entry.oldSha) : 0;
    const newBytes = entry.newSha ? sizes.get(entry.newSha) : fileSizeOnDisk(root, entry.path);
    if (newBytes === null || newBytes === undefined) continue;
    const deltaBytes = newBytes - oldBytes;
    if (deltaBytes <= 0) continue;
    findings.push({
      path: entry.path,
      kind: oldBytes === 0 ? 'added' : 'grown',
      oldBytes,
      newBytes,
      deltaBytes,
    });
  }

  findings.sort((a, b) => b.deltaBytes - a.deltaBytes || a.path.localeCompare(b.path));
  const totalBytes = findings.reduce((sum, item) => sum + item.deltaBytes, 0);
  return { base, findings, totalBytes };
}

function warnLine(item) {
  const detail = item.kind === 'added'
    ? `added, ${formatMb(item.newBytes)} MB`
    : `grown, ${formatMb(item.oldBytes)} MB -> ${formatMb(item.newBytes)} MB`;
  return `WARN media: ${safePath(item.path)} +${formatMb(item.deltaBytes)} MB (${detail})`;
}

function formatReport(result) {
  const { findings, totalBytes } = result;
  if (!findings.length) {
    return {
      lines: ['PASS: repo_media_warn (0 media files added or grown outside allowed roots)'],
      summary: '',
    };
  }
  const totalMb = formatMb(totalBytes);
  const exemptList = EXEMPT_PREFIXES.join(', ');
  const warnLines = findings.map(warnLine);
  const totalLine = `WARN media total: ${totalMb} MB added in ${findings.length} file(s) outside ${exemptList}`;
  const passLine = `PASS: WARN ${totalMb} MB media added in ${findings.length} file(s) outside allowed roots (warning only)`;
  const shown = findings.slice(0, SUMMARY_MAX_ITEMS);
  const md = [
    '### Repo media warning (not blocking)',
    ...shown.map(item => `- ${warnLine(item)}`),
    ...(findings.length > shown.length ? [`- ... and ${findings.length - shown.length} more file(s)`] : []),
    `- **Total media added:** ${totalMb} MB in ${findings.length} file(s) outside ${exemptList}`,
    '',
  ].join('\n');
  return { lines: [...warnLines, totalLine, passLine], summary: md };
}

function main() {
  const result = scanMediaGrowth(ROOT, process.env.CI_PLAN_MAIN);
  const { lines, summary } = formatReport(result);
  for (const line of lines) console.log(line);
  if (summary && process.env.GITHUB_STEP_SUMMARY) {
    fs.appendFileSync(process.env.GITHUB_STEP_SUMMARY, summary);
  }
}

if (require.main === module) {
  try {
    main();
  } catch (error) {
    console.error(`FAIL: ${error.message}`);
    process.exitCode = 1;
  }
}

module.exports = {
  MEDIA_BASELINE,
  MEDIA_EXT,
  EXEMPT_PREFIXES,
  MB,
  isMedia,
  isExempt,
  isWarnTarget,
  formatMb,
  resolveBase,
  scanMediaGrowth,
  warnLine,
  formatReport,
};
