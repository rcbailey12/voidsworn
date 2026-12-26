'use strict';
// Refs #4685. Compare the checkout with a single trusted commit. Never execute either tree's lint code.
// Usage: node tools/ci/ceilings_guard.js [--base <ref>]
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { parseArgs } = require('node:util');
const { Script } = require('node:vm');

const VOICE = 'tools/ci/ui_voice_lint_baseline.json';
const FONT = 'tools/ci/ui_font_lint.js';
const STATIC = 'tools/ci/ui_static_laws_lint.js';
const BIG = 'tools/ci/big_files_allowlist.json';
const FX = 'contrib/opus/tools/authored_fx_allow.json';
const CHECKS = 'contrib/opus/tools/checks_baseline.json';
const files = [VOICE, FONT, STATIC, BIG, FX, CHECKS];

// Only the pre-4685 voice blob can seed these newly measured buckets. After landing, even
// removing a key and adding it again cannot restore an old allowance. All other new budgets start at 0.
const initialVoice = {
  V14_number_word: 15, V15_vague_amount: 9,
  'main.V02_semicolon': 2,
  'rules.V02_semicolon': 1, 'rules.V06_exclaim': 1, 'rules.V09_unicode_minus': 18,
  'rules.V11_noncanon': 2, 'rules.V14_number_word': 3,
};

function readBase(root, ref, env = process.env) {
  const git = (...args) => execFileSync('git', args, { cwd: root, env, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
  const commit = git('rev-parse', '--verify', '--end-of-options', ref + '^{commit}').trim();
  const voiceBlob = git('rev-parse', commit + ':' + VOICE).trim();
  const seed = voiceBlob === 'c05b45d10de61b39a4f0d1266252a96994e6742b' ? initialVoice : {};
  const base = new Map();
  for (const file of files) {
    try {
      base.set(file, budgets(file, git('show', commit + ':' + file)));
    } catch (err) {
      throw new Error(ref + ':' + file + ': ' + err.message);
    }
  }
  return { base, seed };
}

// These constants use plain string or integer literals. Reject expressions, duplicates,
// unparsed tails and missing declarations instead of treating them as an empty allowance.
function declaration(source, name, pattern) {
  const matches = [...source.matchAll(new RegExp('^const\\s+' + name + '\\s*=\\s*' + pattern + '\\s*;', 'gm'))];
  if (matches.length !== 1) throw new Error('missing or invalid ' + name);
  return matches[0][1];
}

function entries(source, name, set = false) {
  const body = declaration(source, name, set ? 'new Set\\(\\[([^\\]]*)\\]\\)' : '\\{([^}]*)\\}');
  const token = set ? /'([^'\\]+)'/y : /(?:'([^'\\]+)'|(\w+))\s*:\s*(?:'([^'\\]+)'|(\d+))/y;
  const result = Object.create(null);
  let rest = body.replace(/^[ \t]*\/\/.*$|[ \t]+\/\/.*$/gm, '').trim();
  while (rest) {
    token.lastIndex = 0;
    const match = token.exec(rest);
    if (!match) throw new Error('invalid entry in ' + name);
    const key = match[1] ?? match[2];
    if (Object.hasOwn(result, key)) throw new Error('duplicate ' + name + ' entry ' + key);
    result[key] = set ? 1 : match[3] ?? Number(match[4]);
    rest = rest.slice(token.lastIndex).trim();
    if (rest && !rest.startsWith(',')) throw new Error('invalid separator in ' + name);
    rest = rest.slice(1).trim();
  }
  return result;
}

function budgets(file, text) {
  const result = new Map();
  function put(key, count) {
    if (!key || result.has(key) || !Number.isSafeInteger(count) || count < 0) throw new Error('invalid ceiling ' + key);
    result.set(key, count);
  }
  function numbers(prefix, values) {
    if (!values || typeof values !== 'object' || Array.isArray(values)) throw new Error('expected ceiling map ' + prefix);
    for (const [key, n] of Object.entries(values)) put(prefix + key, n);
  }
  function allow(prefix, values) {
    if (!Array.isArray(values)) throw new Error('expected list ' + prefix);
    for (const value of values) {
      if (typeof value !== 'string' || !value) throw new Error('invalid ' + prefix);
      put(prefix + value, 1);
    }
  }
  if (file === FONT || file === STATIC) {
    new Script(text, { filename: file }); // Syntax check only.
    if (file === FONT) {
      numbers('LOADERS.', entries(text, 'LOADERS'));
      numbers('OVERRIDES.', entries(text, 'OVERRIDES'));
      for (const [, name] of text.matchAll(/^const\s+(MAX_\w+)\b/gm)) {
        put(name, Number(declaration(text, name, '(\\d+)')));
      }
    } else {
      numbers('RAW_SCREENS.', entries(text, 'RAW_SCREENS', true));
      for (const [key, value] of Object.entries(entries(text, 'SIGNALS'))) {
        if (typeof value !== 'string') throw new Error('invalid SIGNALS.' + key);
        put('SIGNALS.' + JSON.stringify([key, value]), 1);
      }
    }
    return result;
  }
  const data = JSON.parse(text);
  if (file === VOICE) numbers('', data.ceilings);
  if (file === BIG) {
    put('limitBytes', data.limitBytes);
    numbers('files.', data.files);
    allow('exemptPrefixes.', data.exemptPrefixes);
  }
  if (file === CHECKS) {
    put('namingHardHits', data.namingHardHits);
    put('checksCeiling', data.checksCeiling);
    allow('knownFindingsFailures.', data.knownFindingsFailures);
  }
  if (file === FX) {
    if (!Array.isArray(data)) throw new Error('expected FX list');
    const scopes = new Set();
    for (const row of data) {
      const scope = JSON.stringify([row.file, row.function ?? '<top-level>', row.shader ?? null]);
      if (!row.file || scopes.has(scope) || !Object.keys(row.shapes).length) throw new Error('invalid FX scope ' + scope);
      scopes.add(scope);
      numbers(scope + '.', row.shapes);
    }
  }
  return result;
}

function check(root, { base, seed }) {
  const problems = [];
  for (const [file, old] of base) {
    try {
      const current = budgets(file, fs.readFileSync(path.join(root, file), 'utf8'));
      // Removing a loader or allowlist entry revokes permission. Losing a required
      // rule or override instead drops part of the check.
      for (const key of old.keys()) {
        if ((file === VOICE || (file === FONT && !key.startsWith('LOADERS.'))) && !current.has(key)) {
          problems.push(file + ': missing ceiling ' + key);
        }
      }
      for (const [key, value] of current) {
        const limit = old.get(key) ?? (file === VOICE && Object.hasOwn(seed, key) ? seed[key] : 0);
        if (value > limit || (!old.has(key) && (file === FX || file === BIG || key.startsWith('LOADERS.')))) {
          problems.push(file + ': ' + key + ' raised from ' + (old.has(key) ? limit : 'absent') + ' to ' + value);
        }
      }
    } catch (err) {
      problems.push(file + ': ' + err.message);
    }
  }
  return problems;
}

module.exports = { files, readBase, check };

if (require.main === module) {
  try {
    const { values } = parseArgs({ options: { base: { type: 'string', default: 'origin/main' } } });
    const root = path.resolve(__dirname, '../..');
    const problems = check(root, readBase(root, values.base));
    if (problems.length) throw new Error(problems.join('\n'));
    console.log('PASS ceilings_guard against ' + values.base + ' (' + files.length + ' files)');
  } catch (err) {
    console.error('FAIL ceilings_guard: ' + err.message);
    process.exitCode = 1;
  }
}
