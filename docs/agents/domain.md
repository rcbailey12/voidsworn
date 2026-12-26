# Domain docs

How the skills in `.agents/skills/` read this repo's domain documents (issue 1658).

- **`GLOSSARY.md`** at the repo root: the project's words. One context only (no GLOSSARY-MAP.md). Use its terms in issue
  titles, specs, reviews and code names; add a term when a new one is settled.
- **Standing rulings.** Only Ryan rules. Propose the change in the relevant RULEBOOK section or playbook.
  Include `contrib/opus/findings/R<n>.md` in the same PR with Ryan's words and a "landed in" path (R214).
  Keep one-off decisions in the issue body. Skip ADRs (RULEBOOK 2.15).
- Area playbooks are in `docs/playbooks/` (PROGRAM.md first). Nothing under `docs/archive/` is followed.
