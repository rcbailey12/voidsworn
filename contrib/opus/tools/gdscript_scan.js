'use strict';
// Issue 4084 (review round 3): one GDScript scanner for the source lints has_method_4084_tests.js and
// source_text_4084_tests.js, so both read strings and comments the same way. It walks the whole file once and knows
// "...", '...', """...""" and '''...''' (a quote of the other kind, or a lone one of the same kind, stays inside a
// triple-quoted string), backslash escapes (a raw r"..." string cannot end on \" either, so the r, & and ^ prefixes need
// nothing more), and # comments outside strings. A plain string that reaches the end of its line ends there, as Godot
// reports it, so one bad line cannot throw the rest of the file out of step.
// scan(text) gives two views of the text (CRLF read as LF), the same length so positions and line numbers agree:
//   code    comments blanked, strings kept: read a literal argument from it
//   masked  comments and string contents blanked, quote marks kept: find calls, definitions and parentheses in it
// Its fixtures live in both lints.

function scan(text) {
  const src = text.replace(/\r\n/g, '\n');
  const code = [];
  const masked = [];
  const blank = ch => (ch === '\n' ? '\n' : ' ');
  let i = 0;
  while (i < src.length) {
    const ch = src[i];
    if (ch === '#') {
      for (; i < src.length && src[i] !== '\n'; i++) { code.push(' '); masked.push(' '); }
      continue;
    }
    if (ch !== '"' && ch !== "'") { code.push(ch); masked.push(ch); i++; continue; }
    const quote = src.startsWith(ch.repeat(3), i) ? ch.repeat(3) : ch;
    for (const q of quote) { code.push(q); masked.push(q); }
    i += quote.length;
    while (i < src.length) {
      if (src[i] === '\\' && i + 1 < src.length) {
        code.push(src[i], src[i + 1]); masked.push(' ', blank(src[i + 1])); i += 2;
      } else if (src.startsWith(quote, i)) {
        for (const q of quote) { code.push(q); masked.push(q); }
        i += quote.length;
        break;
      } else if (quote.length === 1 && src[i] === '\n') {
        break;
      } else {
        code.push(src[i]); masked.push(blank(src[i])); i++;
      }
    }
  }
  return { code: code.join(''), masked: masked.join('') };
}

// The index of the ")" matching the "(" at masked[open], or -1 when it never closes.
function closeParen(masked, open) {
  let depth = 0;
  for (let i = open; i < masked.length; i++) {
    if (masked[i] === '(') depth++;
    else if (masked[i] === ')' && --depth === 0) return i;
  }
  return -1;
}

// The argument text of the call whose "(" sits at open, from both views, or null when it never closes.
function callArgs(views, open) {
  const end = closeParen(views.masked, open);
  return end < 0 ? null : { code: views.code.slice(open + 1, end), masked: views.masked.slice(open + 1, end) };
}

const lineAt = (view, index) => view.slice(0, index).split('\n').length;

module.exports = { scan, closeParen, callArgs, lineAt };
