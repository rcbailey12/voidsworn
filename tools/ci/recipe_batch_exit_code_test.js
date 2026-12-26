'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

// Blender processes options in order. Arguments after -- belong to the script.
function checkCommand(line, location) {
  const args = line.match(/"[^"]*"|\S+/g) || [];
  const blender = args.findIndex(arg => /^(?:%B%|%BLENDER%|(?:.*[\\/])?blender(?:\.exe)?)$/i.test(arg.replaceAll('"', '')));
  if (blender < 0) return 0;
  let count = 0;
  let exitCode;
  for (let i = blender + 1; i < args.length && args[i] !== '--'; i++) {
    if (args[i] === '--python-exit-code') exitCode = args[i + 1];
    if (args[i] === '-P' || args[i] === '--python') {
      assert.equal(exitCode, '1', location + ': expected --python-exit-code 1 before ' + args[i]);
      count++;
    }
  }
  return count;
}

for (const flag of ['-P', '--python']) {
  const script = flag + ' proof.py';
  assert.equal(checkCommand('call tmo.bat 60 "%B%" -b "a b.blend" --python-exit-code 1 ' + script), 1);
  for (const options of [script, script + ' --python-exit-code 1', '--python-exit-code 0 ' + script]) {
    assert.throws(() => checkCommand('blender.exe -b ' + options, 'fixture'), /expected --python-exit-code/);
  }
}

const recipe = path.join(__dirname, '../recipe');
const files = fs.readdirSync(recipe).filter(name => /\.bat$/i.test(name));
const errors = [];
let calls = 0;
for (const file of files) {
  const lines = fs.readFileSync(path.join(recipe, file), 'utf8').replace(/\^\r?\n/g, '').split(/\r?\n/);
  lines.forEach((line, index) => {
    if (/^\s*@?(?:rem\b|::|echo\b)/i.test(line)) return;
    try {
      calls += checkCommand(line, file + ':' + (index + 1));
    } catch (error) {
      errors.push(error.message);
    }
  });
  if (file === '4_parts_kit.bat') {
    const audit = lines.findIndex(line => /\\audit\.py"/i.test(line));
    const report = '"%JOB%\\audit.json"';
    if (audit < 2 || lines[audit - 2] !== 'if exist ' + report + ' del /q ' + report ||
        !lines[audit - 1].startsWith('if exist ' + report + ' (echo ') || !lines[audit - 1].endsWith('& goto bad)')) {
      errors.push(file + ': remove stale audit.json and stop if it remains before audit.py');
    }
  }
}
assert.ok(files.includes('4_parts_kit.bat'));
assert.equal(errors.length, 0, errors.join('\n'));
assert.ok(calls > 0);
console.log('PASS: ' + calls + ' Blender Python calls in ' + files.length + ' recipe files, stale audit guarded');
