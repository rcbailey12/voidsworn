'use strict';
// R466: classify the PR for this exact head, and require a note for any changed saved record bytes.
// Usage: node tools/ci/pr_checks.js <repo> <head-branch> <head-sha> <pulls.json> <changed-files-nul>
const fs = require('node:fs');

function savedResultsChanged(paths) {
  return paths.some(p => /^godot\/(?:rules|campaign)\/test\/saved\/results\.json$/.test(p) ||
    /^godot\/(?:rules|campaign)\/test\/saved\/.*\.(?:json|jsonl|txt)\.br$/.test(p));
}

// Body lines outside HTML comments and fenced code: only these can carry a note the checks read.
function proseLines(body) {
  const lines = [];
  let fence = '';
  for (const line of (body || '').replace(/<!--[\s\S]*?(?:-->|$)/g, '').split(/\r?\n/)) {
    const match = /^ {0,3}(`{3,}|~{3,})(.*)$/.exec(line);
    if (match) {
      if (!fence) fence = match[1];
      else if (fence[0] === match[1][0] && match[1].length >= fence.length && !match[2].trim()) fence = '';
    } else if (!fence) lines.push(line);
  }
  return lines;
}

function rulesChangeLine(body) {
  return proseLines(body).find(line => /^ {0,3}Rules change:[ \t]*\S/.test(line))?.trim() || '';
}

// Issue 3050: the Board's note that a PR carries another job's runner base on purpose.
function carriesOnPurpose(body, branch, issue = '') {
  const names = [branch, 'origin/' + branch, ...(issue ? ['#' + issue] : [])];
  return proseLines(body).some(line => {
    const match = /^ {0,3}Carries[ \t]+(\S+)[ \t]+on purpose\b/i.exec(line);
    return Boolean(match && names.includes(match[1]));
  });
}

const hasRulesChange = body => Boolean(rulesChangeLine(body));
function keepRulesChange(generated, previous) {
  const line = rulesChangeLine(previous);
  return line && !hasRulesChange(generated) ? line + '\n\n' + generated : generated;
}

function assess(pulls, repo, branch, sha, paths) {
  if (!Array.isArray(pulls)) throw new Error('GitHub did not return a pull request list');
  const heads = pulls.filter(p => p.state === 'open' && p.base?.ref === 'main' && p.base?.repo?.full_name === repo &&
    p.head?.ref === branch && p.head?.repo?.full_name === repo && p.head?.sha === sha);
  if (heads.length > 1) throw new Error('More than one open PR matches this exact head');
  const pr = heads[0];
  const error = !savedResultsChanged(paths) ? '' : !pr ?
    'Saved results changed, but this commit is not yet the head of an open PR. Open the PR and rerun checks.' :
    !hasRulesChange(pr.body) ?
      `Saved results changed in PR #${pr.number}. Add a nonempty "Rules change:" line to its body and rerun checks.` : '';
  return { prHeadSha: pr?.head.sha || '', error };
}

if (require.main === module) {
  const [repo, branch, sha, pullsFile, pathsFile] = process.argv.slice(2);
  try {
    if (repo === '--keep-rules-change' && branch && sha && !pullsFile) {
      const generated = fs.readFileSync(branch, 'utf8');
      fs.writeFileSync(branch, keepRulesChange(generated, fs.readFileSync(sha, 'utf8')));
      process.exit(0);
    }
    if (!repo || !branch || !/^[0-9a-f]{40}$/.test(sha) || !pullsFile || !pathsFile) throw new Error('Expected repo, branch, full head SHA, PR JSON and NUL-delimited changed paths');
    const pulls = JSON.parse(fs.readFileSync(pullsFile, 'utf8'));
    const paths = fs.readFileSync(pathsFile, 'utf8').split('\0').filter(Boolean);
    const { prHeadSha, error } = assess(pulls, repo, branch, sha, paths);
    console.log('pr_head_sha=' + prHeadSha);
    if (error) throw new Error(error);
  } catch (error) {
    console.error('FAIL: ' + error.message);
    process.exitCode = 1;
  }
}

module.exports = { assess, carriesOnPurpose, savedResultsChanged, hasRulesChange, keepRulesChange };
