'use strict';
// Compare live statements only. Earlier prices, Before columns and simulation
// results are history. RULEBOOK 11.9 defines the purse, with no numeric rate.
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');
const read = file => fs.readFileSync(path.resolve(__dirname, '../../..', file), 'utf8');
const source = 'godot/rules/data/tables.json';
const tables = JSON.parse(read(source), (_, v) =>
  typeof v === 'string' && /^#d:[0-9a-f]{16}$/i.test(v) ? Buffer.from(v.slice(3), 'hex').readDoubleBE() : v
).tables;

function check(balance, screens, data) {
  const errors = [];
  let count = 0;
  function match(file, text, pattern, label) {
    const hits = [...text.matchAll(pattern)];
    if (hits.length !== 1) {
      errors.push(file + ': expected one ' + label + ', found ' + hits.length);
      return [];
    }
    return hits[0].slice(1);
  }
  function compare(file, key, token) {
    const expected = key.split('.').reduce((value, k) => value?.[k], data);
    const value = token?.endsWith('%') ? Number(token.slice(0, -1)) / 100 : Number(token);
    count++;
    if (!Number.isFinite(expected) || value !== expected) {
      errors.push(file + ': ' + key + ' says ' + token + ', ' + source + ' has ' + expected);
    }
  }
  function fact(pattern, ...keys) {
    const values = match('balance.md', balance, pattern, keys.join(', '));
    values.forEach((v, i) => compare('balance.md', keys[i], v));
  }
  fact(/^\| Chorus kill biomass [^|\n]*\|[^|\n]*\|\s*(\d+) a kill, cap (\d+)\s*\|/gm,
    'BIO_KILL.per', 'BIO_KILL.cap');
  fact(/^\| Eclipse core restore [^|\n]*\|[^|\n]*\|\s*([\d.]+%) of value\s*\|/gm, 'LATE_SHOP.core');
  fact(/Eclipse core recovery [^\n]*?drops from [\d.]+% to ([\d.]+%) of/g, 'LATE_SHOP.core');
  fact(/^\| Chorus shop multiplier \|[^|\n]*\|\s*([\d.]+):/gm, 'SHOP_DISCOUNT.chorus');
  fact(/^\| Eclipse shop multiplier \|[^|\n]*\|\s*([\d.]+):/gm, 'SHOP_DISCOUNT.eclipse');
  fact(/later set Chorus to ([\d.]+) and Eclipse to (\d+\.\d+)\./g, 'SHOP_DISCOUNT.chorus', 'SHOP_DISCOUNT.eclipse');
  fact(/Hullbreakers to ([\d.]+), Glasswrights to ([\d.]+) and Meridian to (\d+\.\d+)\./g,
    'SHOP_DISCOUNT.hullbreakers', 'SHOP_DISCOUNT.glasswrights', 'SHOP_DISCOUNT.meridian');
  fact(/Totality [^\n]*?is in play:\*\* (\d+) CP, (\d+) hull, (\d+) credits/g,
    'HULLS.d_totality.cp', 'HULLS.d_totality.hp', 'HULLS.d_totality.cost');

  const screen = (pattern, label) => match('screens.md', screens, pattern, label);
  const [per, cap, file] = screen(/plus (\d+) per kill, at\s+most (\d+) a battle \(BIO_KILL in `([^`]+)`\)/g, 'BIO_KILL');
  const [core] = screen(/regrows it at Mk I for ([\d.]+%) of its value/g, 'LATE_SHOP.core');
  if (file && file !== source) errors.push('screens.md: BIO_KILL cites ' + file + ', expected ' + source);
  compare('screens.md', 'BIO_KILL.per', per);
  compare('screens.md', 'BIO_KILL.cap', cap);
  compare('screens.md', 'LATE_SHOP.core', core);
  const cullet = screen(/cullet credits [^(]*\((\d+), (\d+), (\d+), (\d+), (\d+),[^)]*\), at most (\d+) a battle/g, 'CULLET');
  const classes = ['Frigate', 'Destroyer', 'Cruiser', 'Carrier', 'Battleship', 'cap'];
  cullet.forEach((v, i) => compare('screens.md', 'CULLET.' + classes[i], v));
  return { errors, count };
}

function selftest(balance, screens) {
  function reject(result, expected) {
    assert.match(result.errors.join('\n'), expected);
    console.log('Caught planted drift: ' + result.errors[0]);
  }
  const wrongCap = balance.replace(/(\| Chorus kill biomass [^|]+\|[^|]+\|[^|]+cap )\d+/, (_, prefix) => prefix + '999');
  reject(check(wrongCap, screens, tables), /balance.md: BIO_KILL.cap says 999,/);
  const wrongCore = balance.replace(/(\| Eclipse core restore [^|]+\|[^|]+\| )[\d.]+%/, (_, prefix) => prefix + '99%');
  reject(check(wrongCore, screens, tables),
    /balance.md: LATE_SHOP.core says 99%,/);
  reject(check(balance.replace('| Chorus shop multiplier |', ''), screens, tables), /expected one SHOP_DISCOUNT.chorus/);
  reject(check(balance, screens.replace(source, 'godot/campaign/data/campaign_tables.json'), tables), /BIO_KILL cites/);
  reject(check(balance, screens.replace(/regrows it at Mk I for [\d.]+%/, 'regrows it at Mk I for 99%'), tables),
    /screens.md: LATE_SHOP.core says 99%,/);
  const changed = structuredClone(tables);
  changed.BIO_KILL.cap++;
  reject(check(balance, screens, changed), /balance.md: BIO_KILL.cap says/);
  console.log('PASS doc_values_tests --selftest');
}

if (require.main === module) {
  const balance = read('docs/playbooks/balance.md'), screens = read('docs/playbooks/screens.md');
  const result = check(balance, screens, tables);
  if (result.errors.length) {
    console.error('FAIL doc_values_tests\n' + result.errors.join('\n'));
    process.exitCode = 1;
  } else {
    console.log('PASS doc_values_tests: ' + result.count + ' comparisons');
    if (process.argv.includes('--selftest')) selftest(balance, screens);
  }
}
