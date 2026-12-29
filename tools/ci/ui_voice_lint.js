'use strict';
// Issue 4581 (UI-BIBLE-LOCK-1, Wave 1 PR A, Refs 4366): the one Voidsworn voice gate.
//
// Scans every player-facing string in the live game (godot/ui/**, godot/campaign/**, godot/scenes/battle/**,
// godot/main, godot/rules/rules.gd and the two game tables) for AI-slop patterns and non-canonical terms.
// Test folders and comment-only lines are skipped (the rules apply to what the player reads, not to notes).
//
// Each rule has a ceiling in ui_voice_lint_baseline.json. A rule fires when the count exceeds its ceiling. ZERO-ceiling
// rules fire on the first match. The ceiling may only go down: when Wave 1 PR B / PR C drive the Vault, Reward Cards and
// Sector Briefing buckets to clean copy, drop the ceiling to the new count in the same PR.
//
// Rules are run in two tiers (Neon R1 Blocker 3):
//   - "any-playerish" rules fire on every string that is not obviously code (paths, shader bodies, snake_case
//     identifiers). This covers the zero-tolerance V01 em / en dash and the exact-term V10 / V11_noncanon / V11_bear
//     checks so short strings like "A \u2014 B" and single-word labels like "Accuracy" or "Squadron" never slip through.
//   - "prose" rules fire only on multi-word strings that look like player sentences. This is the gate for V02..V08 and
//     V11_decimal / V12, where the signal depends on English prose structure.
//
// Both tiers read a string the way the player does (issue 4611): visibleText() drops Godot's own BBCode tags and turns a
// named {key} slot into %s first, so "[b]Accuracy[/b]" and "Press {confirm} for Accuracy" are checked like plain labels.
// Real serialized data (JSON.parse accepts it) and console lines ("[load] ...") stay out.
//
// Burn 6 words Ryan locked (Dec 25 2026, issue 4611). No rule may flag these, and ui_voice_lint_tests.js holds them:
//   1A  "Blood frenzy" is the Chorus ability. "Thermal rush" is Red Wake's Command.
//   2A  An event choice with no effect has a blank line. "Nothing happens." still counts under V07_hype_phrase.
//   3A  Chorus sentences say "carapace" and the battle card says HULL. Sentences may say "the Eclipse" and labels say
//       Eclipse. The scan reads one literal at a time and cannot tell a label from a piece of a sentence, so the label
//       half of 1A and 3A is for the reviewer.
//
// Rules, in order (ids match the Opus bible section 3.10):
//   V01 Em or en dash (\u2014, \u2013) ............. 0 (error)   [any]
//   V02 Semicolon in player text ................... ceiling    [prose]
//   V03 Contrast frame "X, not Y" .................. ceiling    [prose]
//   V04 "When X, the rest Y" / "All others, once X" . ceiling    [prose]
//   V05 Fields joined by " \u00b7 " or " | " ....... ceiling    [any]
//   V06 Exclamation in system text ................. ceiling    [prose, Hunter speech left out]
//   V07 Hype or essay word ......................... ceiling    [any]
//   V08 Every X, every Y, and every Z .............. ceiling    [prose]
//   V09 Unicode minus U+2212 ....................... ceiling    [any]
//   V10 Retired or sea word ........................ ceiling    [any]
//   V11 Non-canonical term (accuracy, squadron, armour, "4 bear", raw decimal multiplier) . ceiling [any/prose mix]
//   V12 Ship called "she" or "her" ................. ceiling    [prose]
//   V13 Curly quote or apostrophe .................. ceiling    [any]
//   V14 Number words before game units ............. ceiling    [any]
//   V15 Vague amount ............................... ceiling    [any]
//   V16 Hunt timer ................................. ceiling    [any]
//   V17 Development status in the catalog .......... 0          [any]
//   V18 Explanatory filler ......................... 0          [any]
//   V19 Unfinished reward trigger .................. 0          [any]
//
// Usage: node tools/ci/ui_voice_lint.js [repo root]  (prints each finding and a summary)
//        node tools/ci/ui_voice_lint.js --json       (JSON output for callers)
//        node tools/ci/ui_voice_lint.js --calibrate  (prints the current counts: baseline writer)
const fs = require('node:fs');
const path = require('node:path');

const ROOTS = ['godot/ui', 'godot/campaign', 'godot/scenes/battle'];
const BATTLE_LOG = 'godot/rules/rules.gd';
const JSON_FILES = ['godot/campaign/data/campaign_tables.json', 'godot/rules/data/tables.json'];

// V01 em dash, V09 unicode minus, V13 curly quotes: character-level, in any player-facing string.
// V01 fires on any em / en dash in a string that carries at least one alphanumeric character. A lone
// dash used as a sanitizer REPLACEMENT TARGET (e.g. s.replace("\u2014", " - ")) has zero alphanumerics
// and is skipped by the per-rule stringTest below (Neon R2 Blocker 4). Punctuation-wrapped dashes like
// "(+25%) \u2014 (+40%)" now fire because "25" and "40" hold the alphanumeric gate open.
const RE_EM_DASH = /[\u2013\u2014]/g;
const RE_UNICODE_MINUS = /\u2212/g;
const RE_CURLY = /[\u2018\u2019\u201c\u201d]/g;

// V02 semicolons sit inside player prose, never lines of code.
const RE_SEMICOLON_IN_PROSE = /;/g;

// V03 contrast frame catches "X, not Y", "not merely", "sooner, never later", and "rather than" in system prose.
const RE_CONTRAST = /,\s+not\s+\w|\bsooner,\s+never\s+later\b|\bnot\s+merely\b|\brather\s+than\b|\bnot\s+just\b[^,]{0,30},\s+but\b/gi;

// V04 robot conditional: "When X, the rest Y", "All others, once X"; also "Each X, the rest Y".
const RE_ROBOT_COND = /\bWhen\s+[^,.]{3,30},\s+the\s+rest\s+\w|\bAll\s+others,\s+once\b/gi;

// V05 fields joined by middle dot or bar. Fires on two or more fields so even compact "Shops +20% \u00b7 Repairs -25%"
// is caught (Neon R1 polish), not just three or more. Each joiner must sit between words to avoid matching code pipes.
const RE_FIELD_DOTS = /\S\s[\u00b7|]\s\S[^\n]*/g;

// V06 exclamation in system prose. Characters may shout, so V06 alone skips the Hunter's own lines in tables.json: his
// voice (HUNTER_VOICE) and the older fallback lines (HUNTER_LINES). Every other rule still reads them. The "lessons" in
// HUNTER_VOICE are tips the game gives the player, so V06 reads those.
const RE_EXCLAIM = /!/g;
const RE_HUNTER_SPEECH = /^tables\.(?:HUNTER_LINES|HUNTER_VOICE\.[^.]+\.(?!lessons\.)[^.]+)\./;

// Short runs can be intentional character speech. Report them for review only.
const RE_CLIPPED = /(?:^|[.!?]\s+)(?:[\w']+(?:\s+[\w']+){0,2}[.!?]\s+)[\w']+(?:\s+[\w']+){0,2}[.!?](?:\s|$)/;

// V07 hype and essay words the bible bans. Case-insensitive, word-bound. Neon R1 adds "quietly", "whispers" and
// includes multi-word "nothing happens" / "echoes of" patterns as a separate regex.
const HYPE_WORDS = [
  'unleash', 'seamless', 'devastating', 'ultimate', 'elevate', 'leverage', 'robust', 'harness', 'empower',
  'delve', 'tapestry', 'testament', 'crucial', 'vital', 'pivotal', 'realm', 'landscape', 'journey', 'dance', 'symphony',
  'simply', 'truly', 'merely', 'ultimately', 'effortlessly',
  'shimmering', 'molten', 'ancient',
  'quietly', 'whispers',
];
const RE_HYPE_WORD = new RegExp('\\b(' + HYPE_WORDS.join('|') + ')\\b', 'gi');
const RE_HYPE_PHRASE = /\bnothing\s+happens\b|\bechoes\s+of\b/gi;

// V08 "Every X, every Y, and every Z" (list of three where two would do).
const RE_EVERY_THREE = /\bevery\s+\w+[^.,\n]*?,\s+every\s+\w+[^.,\n]*?,\s+and\s+every\s+\w+/gi;

// V10 retired or lore-banned words (the lore bible's section 70-91) plus sea words. Case-insensitive.
// Note: "relic" is NOT banned here - RELIC_CARDS is a working system id; the bible only flags it in prose, so we don't.
// "Nemesis" is retired (R575), code uses hunter now.
const RETIRED_WORDS = [
  'Nemesis', 'auspex', 'cogitator',
  'broadsides?', 'helmsman', 'lifeboat', 'keel\\s+over',
];
const RE_RETIRED = new RegExp('\\b(' + RETIRED_WORDS.join('|') + ')\\b', 'gi');

// V11 non-canonical terms. Each is a word the player should see spelled the canonical way.
// - "accuracy" -> "Aim"            (the stat)
// - "squadron(s)" -> "Wing(s)"     (fighter group)
// - "armour(s)" -> "Armor"         (U.S. spelling, project convention)
// - "4 bear" / "N bear" / "%d bear" / "guns bear" -> "In arc" (RULEBOOK 9.5 arc language)
// - raw decimal multiplier like "+0.4" or "-0.25" inside player prose (write it as "+40%" or "-25%")
const RE_NONCANON_WORD = /\b(accuracy|squadrons?|armours?)\b/gi;
// Catches digit counts (4 / 24 / %d / %s) or literal nouns (gun / guns / more guns) before "bear" as a verb/noun.
// Also catches "bear" as a verb in "guns bear ..." (battle.gd:12324 "...guns bear.") via the "guns bear" branch.
// "bears" counts too so "more gun bears" / "guns bears" are caught.
// Neon R2 Blocker 4: the lead token now accepts both `\b\d+` and `(?<!\w)%[ds]`. The old `\b%d` never fired because
// `%` is a non-word character, so `"%d bear"` and `"%s bear"` slipped the lint. The lookbehind requires only a
// non-word boundary before the `%`. The gun/bear word slots also accept `%s` plural so `gun%s bear%s` is caught.
const V11_LEAD = String.raw`(?:\b\d+|(?<!\w)%[ds])`;
const V11_GUN = String.raw`gun(?:s|%s)?`;
const V11_BEAR = String.raw`bear(?:s|%s)?`;
const RE_BEAR_PHRASE = new RegExp(
  `${V11_LEAD}\\s+(?:more\\s+)?${V11_GUN}\\s+${V11_BEAR}\\b|${V11_LEAD}\\s+${V11_BEAR}\\b|\\b${V11_GUN}\\s+${V11_BEAR}\\b`,
  'gi'
);
// End-of-string anchor $ included so "Damage +0.4" at the end of a line is caught (Neon R1).
const RE_RAW_DECIMAL = /(?:^|\s)[+\-]0\.\d+(?=\s|[.,\]"'\n]|$)/g;

// V12 ship called "she" or "her". Catches both orderings: pronoun-before-noun and noun-before-pronoun inside one line.
// Previously only the pronoun-before-noun case was caught (Neon R1).
const RE_SHIP_NEAR = /\b(?:ship|hull|fleet|flagship|sister)\b[^\n"']{0,60}\b(?:she|her)\b|\b(?:she|her)\b[^\n"']{0,60}\b(?:ship|hull|fleet|flagship|sister)\b/gi;

// Match the yard's faction names and format slots. In "released the captured hull", released is a verb.
const YARD_FACTION = String.raw`(?:%s|Sunward(?:\s+Crusade)?|(?:Ashfall\s+)?Hullbreakers|Glasswrights|Eclipse|Chorus|Meridian(?:\s+Directorate)?)`;
const RE_RELEASE_STATUS = new RegExp([
  String.raw`\bunreleased\b`,
  String.raw`\breleased\s+(?:%s\s+%s|(?:${YARD_FACTION}\s+)?(?:hulls?|bio-ships?))\b`,
  String.raw`\b(?:hulls?|bio-ships?)\s+(?:has|have) not (?:yet )?been released\b`,
  String.raw`\ball\s+(?:%[ds]|\d+)\s+(?:(?:[\w-]+|%s)\s+){0,3}(?:hulls|bio-ships|%s) are in stock\b`,
].join('|'), 'gi');
const RE_FILLER = /\b(?:a promotion (?:lets|allows|enables) (?:a |the )?captains?|it(?: is|'s) (?:worth noting|important to note) that|in order to|gives? you the ability to)\b/gi;
// Only reject the bare clause. "Ships you destroy explode." has an effect and is a complete sentence.
const RE_FRAGMENT = /^\s*(?:shields?|targets?|ships?|wings?|enemies) you (?:break|hit|destroy|kill|launch)\.?\s*$/gi;

// A rule's skipPath leaves out JSON fields by their path (V06 and Hunter speech, issue 4611).
// A rule's stringTest filters out whole strings before the regex runs. Used by V01 to skip sanitizer literals
// (`"\u2014"`, `" \u2014 "`) which contain zero alphanumerics (Neon R2 Blocker 4).
const RULES = {
  V01_em_dash: { re: RE_EM_DASH, zero: true, tier: 'any', stringTest: s => /[A-Za-z0-9]/.test(s), label: 'em or en dash' },
  V02_semicolon: { re: RE_SEMICOLON_IN_PROSE, zero: false, tier: 'prose', label: 'semicolon in player prose' },
  V03_contrast: { re: RE_CONTRAST, zero: false, tier: 'prose', label: 'contrast frame (X, not Y)' },
  V04_robot_cond: { re: RE_ROBOT_COND, zero: false, tier: 'prose', label: 'robot conditional (When X, the rest Y)' },
  V05_field_dots: { re: RE_FIELD_DOTS, zero: false, tier: 'any', label: 'fields joined by \u00b7 or |' },
  V06_exclaim: { re: RE_EXCLAIM, zero: false, tier: 'prose', skipPath: RE_HUNTER_SPEECH, label: 'exclamation in system text' },
  V07_hype: { re: RE_HYPE_WORD, zero: false, tier: 'any', label: 'hype or essay word' },
  V07_hype_phrase: { re: RE_HYPE_PHRASE, zero: false, tier: 'any', label: 'hype phrase (nothing happens / echoes of)' },
  V08_every_three: { re: RE_EVERY_THREE, zero: false, tier: 'prose', label: 'every X, every Y, and every Z' },
  V09_unicode_minus: { re: RE_UNICODE_MINUS, zero: false, tier: 'any', label: 'Unicode minus (U+2212)' },
  V10_retired: { re: RE_RETIRED, zero: false, tier: 'any', label: 'retired or sea word' },
  V11_noncanon: { re: RE_NONCANON_WORD, zero: false, tier: 'any', label: 'non-canonical term (accuracy, squadron, armour)' },
  V11_bear: { re: RE_BEAR_PHRASE, zero: false, tier: 'any', label: 'non-canonical arc phrase (N bear / guns bear)' },
  V11_decimal: { re: RE_RAW_DECIMAL, zero: false, tier: 'prose', label: 'raw decimal multiplier (write as percent)' },
  V12_ship_pronoun: { re: RE_SHIP_NEAR, zero: false, tier: 'prose', label: 'ship called she or her' },
  V13_curly: { re: RE_CURLY, zero: false, tier: 'any', label: 'curly quote or apostrophe' },
  V14_number_word: { re: /\b(?:two|three|four|five|six|seven|eight|nine|ten)\s+(?:hex(?:es)?|rounds?|guns?|ships?|wings?|perks?|slots?)\b/gi,
    tier: 'any', label: 'write game quantities in digits' },
  V15_vague_amount: { re: /\b(?:a\s+further|some\s+(?:hull|shields?|armor|aim|damage|speed|movement|heat|power|energy|credits?|renown))\b/gi,
    tier: 'any', label: 'give the amount' },
  // Strike craft awaits a separate ruling on class names.
  V16_hunt_timer: { re: /\bhunt\s+timers?\b/gi, tier: 'any', label: 'hunt timer' },
  V17_release_status: { re: RE_RELEASE_STATUS, zero: true, tier: 'any', label: 'describe availability instead of release status' },
  V18_filler: { re: RE_FILLER, zero: true, tier: 'any', label: 'state the action directly' },
  V19_fragment: { re: RE_FRAGMENT, zero: true, tier: 'any', label: 'name the trigger or finish the sentence' },
};

// Refs #4685. Keep separate budgets so a UI cleanup cannot mask a new battle-log violation.
const BUCKETS = Object.fromEntries(['', 'main.', 'rules.'].flatMap(prefix =>
  Object.entries(RULES).map(([id, rule]) => [prefix + id, rule])));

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

// Decode the escapes a GDScript string literal can carry so the scanner sees characters, not literal "\u2014".
// Supports \n, \t, \r, \\, \', \", \0, and \uXXXX (4-hex Unicode). Unknown escapes keep the following char.
function decodeGdEscapes(raw) {
  let out = '';
  for (let i = 0; i < raw.length; i++) {
    const ch = raw[i];
    if (ch !== '\\' || i + 1 >= raw.length) { out += ch; continue; }
    const next = raw[i + 1];
    if (next === 'n') { out += '\n'; i++; continue; }
    if (next === 't') { out += '\t'; i++; continue; }
    if (next === 'r') { out += '\r'; i++; continue; }
    if (next === '\\') { out += '\\'; i++; continue; }
    if (next === "'") { out += "'"; i++; continue; }
    if (next === '"') { out += '"'; i++; continue; }
    if (next === '0') { out += '\0'; i++; continue; }
    if (next === 'u' && i + 5 < raw.length && /^[0-9a-fA-F]{4}$/.test(raw.slice(i + 2, i + 6))) {
      out += String.fromCodePoint(parseInt(raw.slice(i + 2, i + 6), 16));
      i += 5;
      continue;
    }
    out += next;
    i++;
  }
  return out;
}

// True when the literal at text[open..close] (its two quote characters) is an operand of `==` or `!=` on the same line,
// as in `cls == "Squadron"`. Such a literal is an internal id the code compares, never text the player reads (issue 4599).
// Only the full two-character operators count, so `label.text = "Squadron"` is still scanned.
function isEqualityOperand(text, open, close) {
  let before = open - 1;
  while (text[before] === ' ' || text[before] === '\t') before--;
  if (text[before] === '=' && (text[before - 1] === '=' || text[before - 1] === '!')) return true;
  let after = close + 1;
  while (text[after] === ' ' || text[after] === '\t') after++;
  return text[after + 1] === '=' && (text[after] === '=' || text[after] === '!');
}

// Pick the player-text windows from a GDScript source: every string literal, with its line number.
// Comments, identifiers and numeric literals are left out: comments (#...) and non-string tokens never carry player prose.
// Single-line literals compared with == or != are left out too: they are internal ids (see isEqualityOperand).
// Escapes are decoded so "\u2014" in a GD literal is seen as the em dash character (Neon R1).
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
      out.push({ text: decodeGdEscapes(text.slice(start, j)), line: startLine });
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
      // A lookup key or search needle is internal. Keep the fallback or replacement text.
      const before = text.slice(Math.max(0, i - 80), i);
      const lookup = /\.(?:get|has|begins_with|contains|replace)\s*\(\s*$/.test(before);
      // A release flag used as a dictionary key is distinct from a visible status label.
      const flag = s === 'unreleased' && (/[\w)\]]\[\s*$/.test(before) || /^\s*:/.test(text.slice(j + 1, j + 8)));
      if (!lookup && !flag && !isEqualityOperand(text, i, j)) out.push({ text: decodeGdEscapes(s), line: startLine });
      i = j + 1;
      continue;
    }
    i++;
  }
  return out;
}

// Walk a parsed JSON value and collect every string leaf with its field path, such as "tables.HUNTER_VOICE.chorus.cruel.again".
function stringsFromJson(text) {
  const out = [];
  let parsed;
  try { parsed = JSON.parse(text); } catch { return out; }
  function visit(v, at) {
    if (typeof v === 'string') out.push({ text: v, line: 0, path: at });
    else if (v && typeof v === 'object') for (const k of Object.keys(v)) visit(v[k], at ? at + '.' + k : k);
  }
  visit(parsed, '');
  return out;
}

function countMatches(haystack, re) {
  re.lastIndex = 0;
  let count = 0;
  while (re.exec(haystack) !== null) count++;
  return count;
}

// GLSL / Godot shader builtins that identify a shader-body string. Keep this list conservative.
const GLSL_BUILTINS = /\b(?:VERTEX|NORMAL|ALBEDO|UV|UV2|LIGHT|ROUGHNESS|METALLIC|COLOR|SPECULAR|TIME|FRAGCOORD|POSITION|PROJECTION|MODEL_MATRIX|VIEW_MATRIX|TEXTURE|NORMAL_MAP|ANISOTROPY|TANGENT|BINORMAL|VIEW|SCREEN_UV|SCREEN_PIXEL_SIZE)\b/;
const GLSL_FUNCS = /[a-zA-Z_]\s*=\s*(?:min|max|mix|clamp|smoothstep|dot|cross|normalize|length|texture|textureLod|reflect|refract|fract|floor|ceil|abs|sign|step)\s*\(/;

// Godot's own RichTextLabel tags. A block tag starts a new line or cell on screen, so it becomes a line break. An inline
// tag only styles the words around it, so it goes away.
const BB_BLOCK = 'p|br|hr|center|left|right|fill|indent|table|cell|ul|ol';
const BB_INLINE = 'b|i|u|s|code|url|hint|font|font_size|opentype_features|otf|lang|color|bgcolor|fgcolor|outline_size|' +
  'outline_color|dropcap|pulse|wave|tornado|shake|fade|rainbow';
const RE_BB_TAG = new RegExp(String.raw`\[img\b[^\[\]]*\][^\[\]]*\[/img\]|\[(lb|rb)\]|\[/?(?:(${BB_BLOCK})|(${BB_INLINE}))(?:[= ]([^\[\]]*))?\]`, 'g');
const RE_KEY_SLOT = /\{[A-Za-z_]\w*\}/g;

// The words the player reads: no BBCode tags, and each named {key} slot as %s, which every rule already understands.
// The words inside [hint=...] stay, because the player reads them on hover.
function visibleText(raw) {
  return raw.replace(RE_BB_TAG, (tag, bracket, block, inline, value) => {
    if (bracket) return bracket === 'lb' ? '[' : ']';
    if (block) return '\n';
    return inline === 'hint' && value ? ` ${value} ` : '';
  }).replace(RE_KEY_SLOT, '%s');
}

// True for a whole JSON object or array held in a string. "[b]Aim[/b]" and "[Space] Fire" are not JSON, so they are text.
function isSerializedData(s) {
  if (!/^\s*[{\[]/.test(s)) return false;
  try { JSON.parse(s); return true; } catch { return false; }
}

// True for strings that are clearly not player text. Used by both tiers; "prose" layers stricter rules on top.
function isObviousCode(raw) {
  if (!raw || isSerializedData(raw)) return true;
  const s = visibleText(raw);
  if (!s) return true;                                      // nothing but tags
  if (s.length > 400) return true;                          // long strings are usually shader bodies or packed blobs
  if (/^res:\/\/|^user:\/\/|^\//.test(s)) return true;      // resource or absolute paths
  if (/^\s*\[[a-z][a-z0-9_-]*\]/.test(s)) return true;      // console line: "[load] ...", "[f1-trace] ..."
  if (GLSL_BUILTINS.test(s)) return true;                   // shader body
  if (GLSL_FUNCS.test(s)) return true;                      // shader math: C = min(metal, 0.08);
  if (/==|!=|&&|\|\||>=|<=|::|\/\*|\*\//.test(s)) return true;
  if (/[{}]/.test(s)) return true;                          // braces left after the {key} slots: shaders, JSON pieces
  // snake_case or ALL_CAPS single identifier: not a player label. One wrapped in tags is drawn on screen, so it is a label.
  if (s === raw && !/^unreleased$/i.test(s)) {
    if (/^[a-z_][a-z0-9_]*$/.test(s)) return true;
    if (/^[A-Z][A-Z0-9_]+$/.test(s) && s.length > 1) return true;  // SHADER_CONST / ENUM_VAL
  }
  if (/\b(?:float|int|vec[234]|void|return|uniform|const|var|func|preload|shader_type|render_mode)\s/.test(s)) return true;
  // Reject only strings that are ENTIRELY format directives (no real words). A player string that starts
  // with "%s" or "%d" followed by text (e.g. "%d of %d guns bear", "%s \u2014 %s") still counts as player text.
  if (/^(?:\s*%[\d.]*[sdfxg]\s*)+$/.test(s)) return true;
  // Debug trace pipes: " | size=..." or " | hull=..."
  if (/\|\s*(?:size|shot|arc|facing|hull|shield)=/.test(s)) return true;
  return false;
}

// A string looks like player prose when it has spaces, a reasonable length, and no dense code punctuation.
function isProse(raw) {
  if (isObviousCode(raw)) return false;
  const s = visibleText(raw);
  if (s.length < 8) return false;
  if (!/\s/.test(s)) return false;
  if (/^[\w]+\.[\w]+/.test(s) && !/\s[a-z]/i.test(s)) return false;  // Namespace.ident with no words
  // At least half letters-and-spaces.
  const alpha = (s.match(/[A-Za-z ]/g) || []).length;
  if (alpha < s.length * 0.5) return false;
  return true;
}

function scanOne(root) {
  const files = [];
  for (const dir of ROOTS) for (const rel of listGd(root, dir)) files.push({ path: rel, kind: 'gd' });
  for (const rel of listGd(root, 'godot/main')) files.push({ path: rel, kind: 'gd', prefix: 'main.' });
  if (fs.existsSync(path.join(root, BATTLE_LOG))) files.push({ path: BATTLE_LOG, kind: 'gd', prefix: 'rules.' });
  for (const rel of JSON_FILES) if (fs.existsSync(path.join(root, rel))) files.push({ path: rel, kind: 'json' });
  const counts = Object.fromEntries(Object.keys(BUCKETS).map(k => [k, 0]));
  const samples = Object.fromEntries(Object.keys(BUCKETS).map(k => [k, []]));
  const warnings = [];
  for (const { path: rel, kind, prefix = '' } of files) {
    const text = fs.readFileSync(path.join(root, rel), 'utf8');
    const strings = kind === 'gd' ? stringsFromGd(text) : stringsFromJson(text);
    for (const { text: raw, line, path: field = '' } of strings) {
      const anyGate = !isObviousCode(raw);
      const proseGate = isProse(raw);
      const s = visibleText(raw);
      if (kind === 'json' && proseGate && !RE_HUNTER_SPEECH.test(field) && RE_CLIPPED.test(s)) {
        warnings.push(rel + ' ' + field + ': check short sentences ' + JSON.stringify(s.slice(0, 80)));
      }
      for (const [name, rule] of Object.entries(RULES)) {
        if (name === 'V16_hunt_timer' && rel.endsWith('/f1_trace.gd')) continue;
        const id = prefix + name;
        const gate = rule.tier === 'any' ? anyGate : proseGate;
        if (!gate || rule.skipPath?.test(field)) continue;
        if (rule.stringTest && !rule.stringTest(raw)) continue;  // raw: a lone dash inside tags is drawn on screen
        rule.re.lastIndex = 0;
        let m;
        while ((m = rule.re.exec(s)) !== null) {
          counts[id]++;
          if (samples[id].length < 4) samples[id].push({ file: rel, line, snippet: snippet(s, m.index) });
        }
      }
    }
  }
  return { counts, samples, warnings };
}

function snippet(s, index) {
  const start = Math.max(0, index - 20);
  const end = Math.min(s.length, index + 30);
  return s.slice(start, end).replace(/\s+/g, ' ').trim();
}

// Resolve the baseline next to the scanned root first so pre_push_lint's snapshot mode reads the committed ratchet,
// not the live repo's one. Fall back to the lint's own folder for direct CLI runs with no root arg (Neon R1 Blocker 2).
function loadBaseline(root) {
  if (root) {
    const bpath = path.join(root, 'tools/ci/ui_voice_lint_baseline.json');
    if (fs.existsSync(bpath)) return JSON.parse(fs.readFileSync(bpath, 'utf8'));
  }
  const fallback = path.join(__dirname, 'ui_voice_lint_baseline.json');
  if (!fs.existsSync(fallback)) return { ceilings: {} };
  return JSON.parse(fs.readFileSync(fallback, 'utf8'));
}

function run(root) {
  const { counts, samples, warnings } = scanOne(root);
  const baseline = loadBaseline(root);
  const problems = [];
  for (const [id, rule] of Object.entries(BUCKETS)) {
    const ceiling = rule.zero ? 0 : (baseline.ceilings?.[id] ?? 0);
    const count = counts[id];
    if (count > ceiling) {
      const examples = samples[id].map(s => `${s.file}${s.line ? ':' + s.line : ''}  ${JSON.stringify(s.snippet)}`).join('\n    ');
      problems.push(`${id} ${rule.label}: ${count} found, ceiling ${ceiling}\n    ${examples}`);
    }
  }
  return { ok: problems.length === 0, problems, counts, warnings };
}

module.exports = { RULES, scanOne, run, stringsFromGd, stringsFromJson, decodeGdEscapes, countMatches, loadBaseline, isProse, isObviousCode, visibleText };

if (require.main === module) {
  const args = process.argv.slice(2);
  const jsonOut = args.includes('--json');
  const calibrate = args.includes('--calibrate');
  const root = path.resolve(args.find(a => !a.startsWith('--')) || path.join(__dirname, '../..'));
  if (calibrate) {
    const { counts } = scanOne(root);
    const ceilings = {};
    for (const id of Object.keys(BUCKETS)) if (!BUCKETS[id].zero) ceilings[id] = counts[id];
    console.log(JSON.stringify({ ceilings }, null, 2));
    process.exit(0);
  }
  const { ok, problems, counts, warnings } = run(root);
  if (jsonOut) {
    console.log(JSON.stringify({ ok, problems, counts, warnings }, null, 2));
  } else {
    for (const p of problems) console.log('  ' + p);
    for (const warning of warnings) console.log('NOTE ' + warning);
    const summary = Object.entries(counts).map(([id, c]) => `${id}=${c}`).join(' ');
    console.log(`${ok ? 'PASS' : 'FAIL'}: ui_voice_lint, ${summary}`);
  }
  process.exit(ok ? 0 : 1);
}
