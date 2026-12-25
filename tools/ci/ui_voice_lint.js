'use strict';
// Issue 4581 (UI-BIBLE-LOCK-1, Wave 1 PR A, Refs 4366): the one Voidsworn voice gate.
//
// Scans every player-facing string in the live game (godot/ui/**, godot/campaign/**, godot/scenes/battle/**,
// godot/rules/data/tables.json, godot/campaign/data/campaign_tables.json) for AI-slop patterns and non-canonical terms.
// Test folders and comment-only lines are skipped (the rules apply to what the player reads, not to notes).
//
// Each rule has a ceiling in ui_voice_lint_baseline.json. A rule fires when the count exceeds its ceiling. ZERO-ceiling
// rules fire on the first match. The ceiling may only go down: when Wave 1 PR B / PR C drive the Vault, Reward Cards and
// Sector Briefing buckets to clean copy, drop the ceiling to the new count in the same PR.
//
// Rules, in order (ids match the Opus bible section 3.10):
//   V01 Em or en dash (\u2014, \u2013) ............. 0 (error)
//   V02 Semicolon in player text ................... ceiling
//   V03 Contrast frame "X, not Y" .................. ceiling
//   V04 "When X, the rest Y" / "All others, once X" . ceiling
//   V05 Fields joined by " \u00b7 " or " | " ....... ceiling
//   V06 Exclamation in system text ................. ceiling
//   V07 Hype or essay word ......................... ceiling
//   V08 Every X, every Y, and every Z .............. ceiling
//   V09 Unicode minus U+2212 ....................... ceiling
//   V10 Retired or sea word ........................ ceiling
//   V11 Non-canonical term (accuracy, squadron, armour, "4 bear", raw decimal multiplier) . ceiling
//   V12 Ship called "she" or "her" ................. ceiling
//   V13 Curly quote or apostrophe .................. ceiling
//
// Usage: node tools/ci/ui_voice_lint.js [repo root]  (prints each finding and a summary)
//        node tools/ci/ui_voice_lint.js --json       (JSON output for callers)
//        node tools/ci/ui_voice_lint.js --calibrate  (prints the current counts: baseline writer)
const fs = require('node:fs');
const path = require('node:path');

const ROOTS = ['godot/ui', 'godot/campaign', 'godot/scenes/battle'];
const JSON_FILES = ['godot/campaign/data/campaign_tables.json', 'godot/rules/data/tables.json'];

// V01 em dash, V09 unicode minus, V13 curly quotes: character-level, in any string.
const RE_EM_DASH = /[\u2013\u2014]/g;
const RE_UNICODE_MINUS = /\u2212/g;
const RE_CURLY = /[\u2018\u2019\u201c\u201d]/g;

// V02 semicolons sit inside player prose, never lines of code. Only checked inside string literals and JSON string values.
const RE_SEMICOLON_IN_PROSE = /;/g;

// V03 contrast frame catches "X, not Y", "not merely", "sooner, never later", and "rather than" in system prose.
// It never fires on a "not" that starts a sentence (the "not" at word boundary after a comma + space is the tell).
const RE_CONTRAST = /,\s+not\s+\w|\bsooner,\s+never\s+later\b|\bnot\s+merely\b|\brather\s+than\b|\bnot\s+just\b[^,]{0,30},\s+but\b/gi;

// V04 robot conditional: "When X, the rest Y", "All others, once X"; also "Each X, the rest Y".
const RE_ROBOT_COND = /\bWhen\s+[^,.]{3,30},\s+the\s+rest\s+\w|\bAll\s+others,\s+once\b/gi;

// V05 fields joined by middle dot or bar in the same prose line (three or more fields). Catches "A \u00b7 B \u00b7 C" or "A | B | C".
const RE_FIELD_DOTS = /[^\n]*\s[\u00b7|]\s[^\n]+?\s[\u00b7|]\s[^\n]+/g;

// V06 exclamation in system prose. Characters may shout (speech is in JSON lore blocks the bible leaves alone).
const RE_EXCLAIM = /!/g;

// V07 hype and essay words the bible bans. Case-insensitive, word-bound.
const HYPE_WORDS = [
  'unleash', 'seamless', 'devastating', 'ultimate', 'elevate', 'leverage', 'robust', 'harness', 'empower',
  'delve', 'tapestry', 'testament', 'crucial', 'vital', 'pivotal', 'realm', 'landscape', 'journey', 'dance', 'symphony',
  'simply', 'truly', 'merely', 'ultimately', 'effortlessly',
  'shimmering', 'molten', 'ancient',
];
const RE_HYPE = new RegExp('\\b(' + HYPE_WORDS.join('|') + ')\\b', 'gi');

// V08 "Every X, every Y, and every Z" (list of three where two would do).
const RE_EVERY_THREE = /\bevery\s+\w+[^.,\n]*?,\s+every\s+\w+[^.,\n]*?,\s+and\s+every\s+\w+/gi;

// V10 retired or lore-banned words (the lore bible's section 70-91) plus sea words. Case-insensitive.
// Note: "relic" is NOT banned here - RELIC_CARDS is a working system id; the bible only flags it in prose, so we don't.
// "Nemesis" is retired (R575), code uses hunter now.
const RETIRED_WORDS = [
  'Nemesis', 'auspex', 'cogitator',
  'broadside', 'helmsman', 'lifeboat', 'keel\\s+over',
];
const RE_RETIRED = new RegExp('\\b(' + RETIRED_WORDS.join('|') + ')\\b', 'gi');

// V11 non-canonical terms. Each is a word the player should see spelled the canonical way.
// - "accuracy" -> "Aim"            (the stat)
// - "squadron" -> "Wing"           (fighter group)
// - "armour" -> "Armor"            (U.S. spelling, project convention)
// - "4 bear" / "N bear" -> "In arc" (RULEBOOK 9.5 arc language)
// - raw decimal multiplier like "+0.4" or "-0.25" inside player prose (write it as "+40%" or "-25%")
const RE_NONCANON_WORD = /\b(accuracy|squadron|armour)\b/gi;
const RE_BEAR_PHRASE = /\b\d+\s+bear\b/gi;
const RE_RAW_DECIMAL = /(?:^|\s)[+\-]0\.\d+(?=\s|[.,\]"'\n])/g;

// V12 ship as "she" or "her". Only in code strings, where a system sentence calls a ship by a pronoun.
const RE_SHIP_PRONOUN = /\b(?:she|her)\b(?=[^"']*(?:ship|hull|fleet|flagship|sister))/gi;

const RULES = {
  V01_em_dash: { re: RE_EM_DASH, zero: true, label: 'em or en dash' },
  V02_semicolon: { re: RE_SEMICOLON_IN_PROSE, zero: false, label: 'semicolon in player prose' },
  V03_contrast: { re: RE_CONTRAST, zero: false, label: 'contrast frame (X, not Y)' },
  V04_robot_cond: { re: RE_ROBOT_COND, zero: false, label: 'robot conditional (When X, the rest Y)' },
  V05_field_dots: { re: RE_FIELD_DOTS, zero: false, label: 'fields joined by \u00b7 or |' },
  V06_exclaim: { re: RE_EXCLAIM, zero: false, label: 'exclamation in system text' },
  V07_hype: { re: RE_HYPE, zero: false, label: 'hype or essay word' },
  V08_every_three: { re: RE_EVERY_THREE, zero: false, label: 'every X, every Y, and every Z' },
  V09_unicode_minus: { re: RE_UNICODE_MINUS, zero: false, label: 'Unicode minus (U+2212)' },
  V10_retired: { re: RE_RETIRED, zero: false, label: 'retired or sea word' },
  V11_noncanon: { re: RE_NONCANON_WORD, zero: false, label: 'non-canonical term (accuracy, squadron, armour)' },
  V11_bear: { re: RE_BEAR_PHRASE, zero: false, label: 'non-canonical arc phrase (N bear)' },
  V11_decimal: { re: RE_RAW_DECIMAL, zero: false, label: 'raw decimal multiplier (write as percent)' },
  V12_ship_pronoun: { re: RE_SHIP_PRONOUN, zero: false, label: 'ship called she or her' },
  V13_curly: { re: RE_CURLY, zero: false, label: 'curly quote or apostrophe' },
};

// Walk a directory, return every .gd file outside a 'test' folder.
function listGd(root, dir) {
  const out = [];
  const full = path.join(root, dir);
  if (!fs.existsSync(full)) return out;
  for (const entry of fs.readdirSync(full, { recursive: true, withFileTypes: true })) {
    if (!entry.isFile() || !entry.name.endsWith('.gd')) continue;
    const rel = path.relative(root, path.join(entry.parentPath, entry.name)).replace(/\\/g, '/');
    if (rel.split('/').includes('test')) continue;
    out.push(rel);
  }
  return out;
}

// Pick the player-text windows from a GDScript source: every string literal, with its line number.
// Comments, identifiers and numeric literals are left out: comments (#...) and non-string tokens never carry player prose.
function stringsFromGd(text) {
  const out = [];
  let line = 1;
  for (let i = 0; i < text.length;) {
    const ch = text[i];
    if (ch === '\n') { line++; i++; continue; }
    if (ch === '#') { while (i < text.length && text[i] !== '\n') i++; continue; }
    // Triple-quoted strings
    if (text.startsWith('"""', i) || text.startsWith("'''", i)) {
      const q = text.substr(i, 3);
      const start = i + 3; const startLine = line;
      let j = start;
      while (j < text.length && !text.startsWith(q, j)) {
        if (text[j] === '\n') line++;
        j++;
      }
      out.push({ text: text.slice(start, j), line: startLine });
      i = j + 3;
      continue;
    }
    if (ch === '"' || ch === "'") {
      const quote = ch;
      const startLine = line;
      let j = i + 1; let s = '';
      while (j < text.length && text[j] !== quote) {
        if (text[j] === '\\') { s += text[j] + (text[j + 1] || ''); j += 2; continue; }
        if (text[j] === '\n') line++;
        s += text[j]; j++;
      }
      out.push({ text: s, line: startLine });
      i = j + 1;
      continue;
    }
    i++;
  }
  return out;
}

// Walk a parsed JSON value and collect every string leaf. Lines are unknown inside JSON, so the line number is the
// line of the string in the source text when possible (best-effort regex lookup).
function stringsFromJson(text) {
  const out = [];
  let parsed;
  try { parsed = JSON.parse(text); } catch { return out; }
  function visit(v) {
    if (typeof v === 'string') out.push({ text: v, line: 0 });
    else if (Array.isArray(v)) for (const x of v) visit(x);
    else if (v && typeof v === 'object') for (const k of Object.keys(v)) visit(v[k]);
  }
  visit(parsed);
  return out;
}

function countMatches(haystack, re) {
  // Reset lastIndex (global regexes keep it across calls).
  re.lastIndex = 0;
  let count = 0;
  while (re.exec(haystack) !== null) count++;
  return count;
}

// A string looks like player prose when it has spaces, a reasonable length and no dense code punctuation. Scanning every
// literal would flood the lint with shader code, debug strings, resource paths, format directives and class names. The
// rules are about what the player reads: a prose string has multiple words, ends in letters or sentence punctuation and
// does not look like a format directive.
//
// Rejection criteria, in order from cheapest to tightest:
//   - under 8 chars, no space, resource path, dict key or JSON blob: never prose
//   - code tokens (braces, GLSL keywords, assignment with no equality) rule out shader bodies
//   - operator pairs (==, !=, &&, ||, >=, <=, ::) only appear in code, never in prose
//   - debug stems like "arg=%s" or "WARN:" are status prints, not player text
function isProse(s) {
  if (!s || s.length < 8) return false;
  if (!/\s/.test(s)) return false;
  if (/^res:\/\/|^user:\/\/|^\//.test(s)) return false;
  if (/^\s*[{\[]/.test(s)) return false;
  if (/^[a-z_][a-z0-9_]*(?:\s*\([^)]*\))?$/i.test(s)) return false;
  if (/^[\w]+\.[\w]+/.test(s) && !/\s[a-z]/i.test(s)) return false;
  // Code-only strings: shader bodies, GDScript snippets, status lines
  if (/[{}]/.test(s)) return false;                         // braces: shaders and format maps
  if (/==|!=|&&|\|\||>=|<=|::|\/\//.test(s)) return false;  // operator pairs or comment markers
  if (/\b(?:float|int|vec[234]|void|return|uniform|const|var|func|preload|shader_type|render_mode)\s/.test(s)) return false;  // code keywords
  if (/\b[A-Z][A-Z_]{2,}\s*=\s*[-+]?[\d.]/.test(s)) return false;  // SHADER_CONST = 0.08
  if (/[a-z_]\s*=\s*(?:min|max|mix|clamp|smoothstep|dot|cross|normalize)\s*\(/.test(s)) return false;  // shader math
  if (/\|\s*(?:size|shot|arc|facing|hull|shield)=/.test(s)) return false;  // debug trace lines: "shot foo | size=%dx%d"
  // Debug format directives alone
  if (/^%[sdfx]|^%\d*\.\d*[sdfx]/.test(s.trim())) return false;
  // At least half letters-and-spaces: anything with more than half punctuation or digits is not prose.
  const alpha = (s.match(/[A-Za-z ]/g) || []).length;
  if (alpha < s.length * 0.5) return false;
  return true;
}

function scanOne(root) {
  // Build the scan corpus: every string from every .gd file under ROOTS, plus every string value from the JSON tables.
  const files = [];
  for (const dir of ROOTS) for (const rel of listGd(root, dir)) files.push({ path: rel, kind: 'gd' });
  for (const rel of JSON_FILES) if (fs.existsSync(path.join(root, rel))) files.push({ path: rel, kind: 'json' });
  const counts = Object.fromEntries(Object.keys(RULES).map(k => [k, 0]));
  const samples = Object.fromEntries(Object.keys(RULES).map(k => [k, []]));
  for (const { path: rel, kind } of files) {
    const text = fs.readFileSync(path.join(root, rel), 'utf8');
    const strings = kind === 'gd' ? stringsFromGd(text) : stringsFromJson(text);
    for (const { text: s, line } of strings) {
      if (!isProse(s)) continue;
      for (const [id, rule] of Object.entries(RULES)) {
        rule.re.lastIndex = 0;
        let m;
        while ((m = rule.re.exec(s)) !== null) {
          counts[id]++;
          if (samples[id].length < 4) samples[id].push({ file: rel, line, snippet: snippet(s, m.index) });
        }
      }
    }
  }
  return { counts, samples };
}

function snippet(s, index) {
  const start = Math.max(0, index - 20);
  const end = Math.min(s.length, index + 30);
  return s.slice(start, end).replace(/\s+/g, ' ').trim();
}

function loadBaseline() {
  const bpath = path.join(__dirname, 'ui_voice_lint_baseline.json');
  if (!fs.existsSync(bpath)) return { ceilings: {} };
  return JSON.parse(fs.readFileSync(bpath, 'utf8'));
}

function run(root) {
  const { counts, samples } = scanOne(root);
  const baseline = loadBaseline();
  const problems = [];
  for (const [id, rule] of Object.entries(RULES)) {
    const ceiling = rule.zero ? 0 : (baseline.ceilings?.[id] ?? 0);
    const count = counts[id];
    if (count > ceiling) {
      const examples = samples[id].map(s => `${s.file}${s.line ? ':' + s.line : ''}  ${JSON.stringify(s.snippet)}`).join('\n    ');
      problems.push(`${id} ${rule.label}: ${count} found, ceiling ${ceiling}\n    ${examples}`);
    }
  }
  return { ok: problems.length === 0, problems, counts };
}

// Export every piece for the test file.
module.exports = { RULES, scanOne, run, stringsFromGd, stringsFromJson, countMatches, loadBaseline, isProse };

if (require.main === module) {
  const args = process.argv.slice(2);
  const jsonOut = args.includes('--json');
  const calibrate = args.includes('--calibrate');
  const root = path.resolve(args.find(a => !a.startsWith('--')) || path.join(__dirname, '../..'));
  if (calibrate) {
    const { counts } = scanOne(root);
    const ceilings = {};
    for (const id of Object.keys(RULES)) if (!RULES[id].zero) ceilings[id] = counts[id];
    console.log(JSON.stringify({ ceilings }, null, 2));
    process.exit(0);
  }
  const { ok, problems, counts } = run(root);
  if (jsonOut) {
    console.log(JSON.stringify({ ok, problems, counts }, null, 2));
  } else {
    for (const p of problems) console.log('  ' + p);
    const summary = Object.entries(counts).map(([id, c]) => `${id}=${c}`).join(' ');
    console.log(`${ok ? 'PASS' : 'FAIL'}: ui_voice_lint, ${summary}`);
  }
  process.exit(ok ? 0 : 1);
}
