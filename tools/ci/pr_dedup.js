'use strict';
// Issue 3512: shared open-PR deduplication rules for .github/workflows/auto_pr.yml
// and contrib/opus/tools/stale_work.js.
const fs = require('node:fs');

const ISSUE_BRANCH_RE = /^[^/]+\/issue-([0-9]+)(?:-([A-Za-z][^/]*))?$/;
const REVIEW_ARM_RE = /(^|[-_])clips($|[-_0-9])/i;
const LOOK_ARM_RE = /(^|[-_])look($|[-_0-9])/i;
const TITLE_ARM_RE = /\[([^\]]+)\s+arm\]\s*$/i;

function parseIssueBranch(branch) {
  const m = ISSUE_BRANCH_RE.exec(String(branch || ''));
  if (!m) return null;
  return { issue: Number(m[1]), arm: m[2] || '' };
}

function isReviewRecordArm(arm) {
  return Boolean(arm) && REVIEW_ARM_RE.test(arm) && !LOOK_ARM_RE.test(arm);
}

function isLookBranch(branch) {
  return LOOK_ARM_RE.test(parseIssueBranch(branch)?.arm || '');
}

// Until the Board closes old look PRs, they must never stand in for a work PR.
function isExistingRecord(arm) {
  return LOOK_ARM_RE.test(arm) || REVIEW_ARM_RE.test(arm);
}

function shouldCheckBranch(branch) {
  const parsed = parseIssueBranch(branch);
  return Boolean(parsed && !isReviewRecordArm(parsed.arm));
}

function prHeadRef(pr) {
  if (!pr) return '';
  if (typeof pr.head === 'string') return pr.head;
  return (pr.head && typeof pr.head.ref === 'string') ? pr.head.ref : '';
}

function isSameRepoPr(pr, repo) {
  if (!pr) return false;
  if (repo) {
    const fullName = pr.head && pr.head.repo && pr.head.repo.full_name;
    return typeof fullName === 'string' && fullName.toLowerCase() === String(repo).toLowerCase();
  }
  return pr.local_head !== false;
}

function issueTitleRegex(issue) {
  const n = Number(issue);
  if (!Number.isInteger(n) || n <= 0) throw new Error('Invalid issue number: ' + issue);
  return new RegExp(
    '^issue\\s+#?' + n + '(?:\\s*:|\\s+(?:run\\s+[0-9]+|follow-?up|part\\s+[0-9]+)\\s*:|\\s*\\([^)]*\\)\\s*:)',
    'i'
  );
}

function openBuildPrMatchesIssue(pr, issue, repo) {
  if (!pr || pr.state !== 'open') return false;
  if (!isSameRepoPr(pr, repo)) return false;
  const issueNum = Number(issue);
  if (!Number.isInteger(issueNum) || issueNum <= 0) return false;
  const head = prHeadRef(pr);
  const title = String(pr.title || '').trim();
  const parsedHead = parseIssueBranch(head);
  if (parsedHead) {
    return parsedHead.issue === issueNum && !isExistingRecord(parsedHead.arm);
  }
  const tm = TITLE_ARM_RE.exec(title);
  if (tm && isExistingRecord(tm[1])) return false;
  return issueTitleRegex(issueNum).test(title);
}

function findOpenBuildPrForIssue(prs, issue, repo) {
  if (!Array.isArray(prs)) throw new Error('Expected pull requests array');
  const matches = prs
    .filter(pr => openBuildPrMatchesIssue(pr, issue, repo))
    .sort((a, b) => (Number(a.number) || 0) - (Number(b.number) || 0));
  return matches[0] || null;
}

function findOpenBuildPrForBranch(branch, prs, repo) {
  const parsed = parseIssueBranch(branch);
  if (!parsed || isReviewRecordArm(parsed.arm)) return null;
  return findOpenBuildPrForIssue(prs, parsed.issue, repo);
}

function flattenPages(pages, label = 'paginated API response') {
  if (!Array.isArray(pages) || pages.some(page => !Array.isArray(page))) {
    throw new Error('Unexpected ' + label);
  }
  return pages.flat();
}

function skipNoticeMarker(branch, sha) {
  if (!branch || !sha) throw new Error('Branch and SHA are required for skip notice');
  return `<!-- auto-pr-skip: branch=${branch} sha=${sha} -->`;
}

function formatSkipNotice({ branch, sha, issue }) {
  const marker = skipNoticeMarker(branch, sha);
  const n = Number(issue);
  if (!Number.isInteger(n) || n <= 0) throw new Error('Invalid issue number: ' + issue);
  return [
    marker,
    `Auto-PR skipped opening a duplicate PR for branch \`${branch}\` at head \`${sha}\`: this PR already tracks issue #${n}.`,
    `Push or fast-forward this PR's head if the Board wants to review and run exact-head checks on \`${sha}\`.`,
  ].join('\n');
}

function hasSkipNotice(comments, branch, sha) {
  if (!Array.isArray(comments)) throw new Error('Expected comments array');
  const marker = skipNoticeMarker(branch, sha);
  return comments.some(c => c && typeof c.body === 'string' && c.body.includes(marker));
}

function readStdinJson() {
  return JSON.parse(fs.readFileSync(0, 'utf8'));
}

function cli(argv) {
  const [mode, ...rest] = argv;
  if (mode === '--should-check') {
    const [branch] = rest;
    if (!branch) throw new Error('Usage: pr_dedup.js --should-check <branch>');
    console.log(shouldCheckBranch(branch) ? 'yes' : 'no');
    return;
  }
  if (mode === '--find-open') {
    const [repo, branch] = rest;
    if (!repo || !branch) throw new Error('Usage: pr_dedup.js --find-open <repo> <branch>');
    const prs = flattenPages(readStdinJson(), 'paginated open PR response');
    const match = findOpenBuildPrForBranch(branch, prs, repo);
    if (match) {
      const url = match.html_url || ('https://github.com/' + repo + '/pull/' + match.number);
      console.log([match.number, url, prHeadRef(match) || '-'].join('\t'));
    }
    return;
  }
  if (mode === '--has-notice') {
    const [branch, sha] = rest;
    if (!branch || !sha) throw new Error('Usage: pr_dedup.js --has-notice <branch> <sha>');
    const comments = flattenPages(readStdinJson(), 'paginated PR comments response');
    console.log(hasSkipNotice(comments, branch, sha) ? 'yes' : 'no');
    return;
  }
  if (mode === '--format-notice') {
    const [branch, sha, issue] = rest;
    if (!branch || !sha || !issue) throw new Error('Usage: pr_dedup.js --format-notice <branch> <sha> <issue>');
    console.log(formatSkipNotice({ branch, sha, issue }));
    return;
  }
  throw new Error('Unknown pr_dedup.js mode: ' + String(mode || ''));
}

if (require.main === module) {
  cli(process.argv.slice(2));
}

module.exports = {
  ISSUE_BRANCH_RE,
  REVIEW_ARM_RE,
  TITLE_ARM_RE,
  parseIssueBranch,
  isLookBranch,
  isReviewRecordArm,
  shouldCheckBranch,
  prHeadRef,
  isSameRepoPr,
  issueTitleRegex,
  openBuildPrMatchesIssue,
  findOpenBuildPrForIssue,
  findOpenBuildPrForBranch,
  flattenPages,
  skipNoticeMarker,
  formatSkipNotice,
  hasSkipNotice,
};
