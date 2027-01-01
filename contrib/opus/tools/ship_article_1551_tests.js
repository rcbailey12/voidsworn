// Issue 1551 (OpenAI review of the Board fixes, issue 1575): ship names in prose use one article rule in Godot.
// Run from the repo root: node contrib/opus/tools/ship_article_1551_tests.js
// Runtime cases live in godot/campaign/test/shipyard_repair_text_test.gd (ARTICLE_CASES).
'use strict';
const fs = require('fs'), path = require('path'), assert = require('assert');
const ROOT = path.resolve(__dirname, '..', '..', '..');
const gd = fs.readFileSync(path.join(ROOT, 'godot/campaign/campaign.gd'), 'utf8');
const testGd = fs.readFileSync(path.join(ROOT, 'godot/campaign/test/shipyard_repair_text_test.gd'), 'utf8');
let pass = 0;
const ok = (cond, msg) => { assert.ok(cond, msg); pass++; console.log('ok ' + msg); };

ok(/static func ship_with_article\(/.test(gd) && /static func ship_bare\(/.test(gd), 'campaign.gd defines ship_with_article and ship_bare');
const gleft = gd.split('\n').map((l, i) => [i + 1, l]).filter(([, l]) => /"The " \+ str\(\w+\["(name|ship)"\]\)/.test(l));
ok(gleft.length === 0, `campaign.gd: no ship name gets a hand-written "The" (${gleft.map(x => x[0]).join(', ') || 'none'})`);
ok(testGd.includes('ARTICLE_CASES') && testGd.includes('ship_with_article') && testGd.includes('ship_bare'), 'shipyard_repair_text_test.gd covers ship_with_article and ship_bare');
console.log(`\nship_article_1551 tests: ${pass} ok`);
