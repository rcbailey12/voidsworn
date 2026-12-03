'use strict';
const fs = require('node:fs');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

// Only inputs marked skip-worktree can fall back to the index. A working-tree
// edit or an ordinary missing file must still be visible to the checks.
module.exports = function checkInputs(root, tip) {
  function git(...args) {
    return spawnSync('git', args, { cwd: root, encoding: 'utf8', windowsHide: true, maxBuffer: 8 * 1024 * 1024 });
  }
  const relative = file => path.relative(root, file).split(path.sep).join('/');
  let committed;
  if (tip) {
    if (!/^[a-f0-9]{40,64}$/.test(tip)) throw new Error('Invalid Board log tip');
    const tree = git('ls-tree', '-r', '-t', '--name-only', '-z', tip);
    if (tree.status !== 0) throw new Error(tree.stderr || tree.error || 'Cannot read Board log tip');
    committed = new Set(tree.stdout.split('\0'));
  }
  const sparse = git('config', '--bool', 'core.sparseCheckout').stdout?.trim() === 'true';
  function skipped(file) {
    if (!sparse) return [];
    // A path outside the checkout (doc_check probes godot/<token>, and a token can start with ..)
    // has no index entry; git would refuse it with 'outside repository'.
    const rel = relative(file);
    if (rel === '..' || rel.startsWith('../') || path.isAbsolute(rel)) return [];
    const result = git('--literal-pathspecs', 'ls-files', '-t', '-z', '--', relative(file) || '.');
    if (result.status !== 0) throw new Error(result.stderr || result.error);
    return result.stdout.split('\0').filter(line => line.startsWith('S ')).map(line => line.slice(2));
  }
  function exists(file) {
    if (committed) return committed.has(relative(file));
    return fs.existsSync(file) || skipped(file).length > 0;
  }
  function read(file) {
    if (fs.existsSync(file) || !skipped(file).includes(relative(file))) return fs.readFileSync(file, 'utf8');
    const result = git('show', ':' + relative(file));
    if (result.status !== 0) throw new Error(result.stderr || result.error);
    return result.stdout;
  }

  // A sparse checkout can omit many READMEs. Read the missing blobs in one Git call so the push hook stays fast.
  function readMany(files, skippedNames) {
    const texts = new Map();
    const missing = [];
    const skippedSet = new Set(skippedNames);
    for (const file of files) {
      if (!fs.existsSync(file) && skippedSet.has(relative(file))) missing.push(file);
      else texts.set(file, fs.readFileSync(file, 'utf8'));
    }
    if (!missing.length) return texts;
    const result = spawnSync('git', ['cat-file', '--batch'], {
      cwd: root, input: missing.map(file => ':' + relative(file) + '\n').join(''),
      windowsHide: true, maxBuffer: 16 * 1024 * 1024,
    });
    if (result.status !== 0) throw new Error(result.error || result.stderr.toString());
    let offset = 0;
    for (const file of missing) {
      const newline = result.stdout.indexOf(10, offset);
      const header = newline < 0 ? '' : result.stdout.toString('ascii', offset, newline);
      const match = /^[a-f0-9]{40,64} blob (\d+)$/.exec(header);
      const end = match ? newline + 1 + Number(match[1]) : -1;
      if (result.stdout[end] !== 10) throw new Error('Git could not read the sparse input ' + relative(file));
      texts.set(file, result.stdout.toString('utf8', newline + 1, end));
      offset = end + 1;
    }
    return texts;
  }
  return { skipped, exists, read, readMany };
};
