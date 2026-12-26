'use strict';
// Issue 1487 (audit GH-03): decides whether a push changed only writing and pictures, so checks.yml can skip the four Godot
// jobs for it. The standing checks (em dashes, rules text, picture provenance) always run, whatever this says.
// Usage: node tools/ci/docs_only.js <file with one changed path per line>   prints docs_only=true|false and the reason.
// Self-test: node tools/ci/docs_only.js --self-test
// Kept narrow on purpose: when in doubt a path counts as code and every check runs.
//   Docs: a .md file or a picture, video or PDF, at the repo root or under docs/ or contrib/.
//   Only Markdown qualifies in the two skills trees and directly in .claude/rules/ (issue 4735). The mirror, seat and
//   retired-name checks that read them still run.
//   Code: everything else, including every file under godot/ (godot/story/outlines.md is read by a test), any .json
//   (docs/ship_pipeline/build_sheets/*/checks.json is read by formation_check.gd), .js under contrib/ (the Godot checks run
//   contrib/opus/tools and contrib/codex scripts) and anything in .github/.
const fs = require('fs');
const { execFileSync } = require('node:child_process');

const DOC_EXT = /\.(?:md|png|jpe?g|webp|gif|mp4|webm|pdf)$/i;

function isDoc(path) {
  if (!DOC_EXT.test(path)) return false;
  if (/^\.(?:agents|claude)\/skills\/|^\.claude\/rules\/[^/]*$/.test(path)) {
    if (!path.endsWith('.md') || path.includes('\\') || path.split('/').some(p => !p || p === '.' || p === '..')) return false;
    // The candidate index sees executable bits and symlinks even on Windows and in the sparse planner.
    // A deleted document (or a sample path) has no entry. Unreadable metadata cannot waive checks.
    try {
      // Paths are repo-relative. CI runs trusted-main code in the candidate checkout.
      const git = { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true };
      const topLevel = execFileSync('git', ['rev-parse', '--show-toplevel'], { ...git, cwd: process.cwd() }).trimEnd();
      const entry = execFileSync('git', ['--literal-pathspecs', 'ls-files', '--stage', '-z', '--', path],
        { ...git, cwd: topLevel });
      return !entry || /^100644 [a-f0-9]+ 0\t[^\0]+\0$/.test(entry);
    } catch { return false; }
  }
  return !path.includes('/') || path.startsWith('docs/') || path.startsWith('contrib/');
}

function classify(paths) {
  const list = paths.map(p => p.trim()).filter(Boolean);
  // An empty list means the comparison saw nothing (a ref compared with itself, such as main with main): run everything.
  if (!list.length) return { docsOnly: false, reason: 'no changed files found, so every check runs' };
  const code = list.filter(p => !isDoc(p));
  if (code.length) return { docsOnly: false, reason: `${code.length} of ${list.length} changed file(s) are not docs, first: ${code[0]}` };
  return { docsOnly: true, reason: `all ${list.length} changed file(s) are docs or pictures` };
}

function selfTest() {
  const skills4078 = ['.agents', '.claude'].flatMap(root =>
    [root + '/skills/README.md', root + '/skills/voidsworn-ui-craft/SKILL.md']);
  const cases = [
    [skills4078, true],
    [['.agents/skills/ship-kit/references/plan.md'], true],
    [['.claude/skills/ship-kit/SKILL.md'], true],
    [['.claude/rules/ships.md'], true],
    [['.claude/rules/x.md', '.claude/skills/ship-kit/SKILL.md', 'docs/a.md'], true],
    ...['.agents/skills/ship-kit/tool.ps1', '.claude/skills/ship-kit/SKILL.md.js',
      '.agents/skills/ship-kit/a.png', '.claude/skills/agents/openai.yaml', '.claude/rules/x.js', '.claude/rules/x.md.js',
      '.claude/rules/a.png', '.claude/rules/../settings.md', '.claude/rules/deep/x.md', '.claude/rulesx/x.md', '.claude/x.md',
      '.claude/settings.json', '.claude/hooks/README.md',
      '.claude/hooks/guard.test.cjs', '.agents/other.md', '.claude/skills/../hooks/readme.md',
      'godot/ui/test/front_end_test.gd'].map(file => [[...skills4078, file], false]),
    [['contrib/muse/reviews/x/PACK.md', 'docs/shots/a.jpg', 'HANDOFF.md'], true],
    [[], false],
    [['godot/story/outlines.md'], false],
    [['docs/ship_pipeline/build_sheets/voidsworn_SF3/checks.json'], false],
    [['contrib/opus/tools/check_em_dashes.js'], false],
    [['docs/a.md', 'godot/rules/rules.gd'], false],
    [['.github/workflows/checks.yml'], false],
    [['hulls/C19_51.png'], false],
    [['tools/shots/x.png'], false],
    [['battle.js'], false],
  ];
  let bad = 0;
  for (const [paths, want] of cases) {
    const got = classify(paths).docsOnly;
    if (got !== want) { bad++; console.log(`FAIL: ${JSON.stringify(paths)} gave ${got}, want ${want}`); }
  }
  console.log(bad ? `FAIL: ${bad} of ${cases.length} cases` : `PASS: ${cases.length} docs-only cases`);
  return bad ? 1 : 0;
}

if (require.main === module) {
  if (process.argv[2] === '--self-test') process.exit(selfTest());
  const r = classify(fs.readFileSync(process.argv[2], 'utf8').split('\n'));
  console.log(`docs_only=${r.docsOnly}`);
  console.log(r.reason);
}

module.exports = { classify, isDoc };
