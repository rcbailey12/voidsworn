# Skills for every seat

One skills folder for Claude Code, Codex and Antigravity, in the open Agent Skills layout (issue 1658, Ryan Nov 22 2026).
`.agents/skills/` is the source. `.claude/skills/` is a copy for Claude Code, made by
`node contrib/opus/tools/sync_skills.js` (plain copies, not links, because links break on a Windows checkout); the
standing check `skills_mirror_tests.js` fails when the two differ. Edit here, then run the sync.

## What is here

| Skill | From | Use |
| --- | --- | --- |
| playtest-and-balance, screenshot-verdict, ship-kit | this repo | rules and balance checks, picture checks, ship builds |
| independent-audit | this repo (Neon, Nov 22 2026) | pre-merge audit for any Godot FX, rendering, ship import, audio or battle-feel PR (RULEBOOK 3.13) |
| voidsworn-ui-craft | this repo (Neon, Dec 17 2026, issue 4075; ideas from pbakaus/impeccable, emilkowalski/skills, Leonxlnx/taste-skill and no404.tr, no upstream text) | craft and anti-slop pass for any Godot screen, HUD, modal, button label or UI tween, with the P0 to P3 audit before a UI PR |
| grill-with-docs, grilling, domain-modeling | mattpocock/skills (MIT) | interview a plan; keep GLOSSARY.md current |
| wait-what | mattpocock/skills | "say that again, simpler" |
| improve-codebase-architecture, codebase-design | mattpocock/skills | find deepening refactors (run now and then on godot/ and tools/pc/) |
| to-spec, to-tickets | mattpocock/skills | turn a talk into a spec or issues on the job board |
| pocock-code-review | mattpocock/skills (renamed from code-review) | two-axis review: standards and spec |
| pr | mattpocock/skills | PR body: summary, evidence, merge danger |
| retro, writing-for-agents | mattpocock/skills | improve the agents' setup after a session |
| wizard | mattpocock/skills (disabled stub) | plan steps only Ryan can do as a .bat; keys only through the masked *_api_key.bat installers |
| godot-4-api-pitfalls, godot-control-layout, godot-signals, godot-scene-organization, godot-verify | ziva-sh/godot-skills (MIT) | Godot 4 code, UI layout, signals, scenes, and checking from the command line |

Ryan named the first nine Pocock skills and the five Godot skills. grilling, domain-modeling, codebase-design and
writing-for-agents were pulled in as dependencies, because the named ones call them and do nothing without them. Not installed, by
Ryan's word: Claude-Code-Game-Studios, gd-agentic-skills --all, the full obra/superpowers, godot-tilemaplayer.

## House notes (these win over the skill text)

- **to-spec and to-tickets** use `docs/agents/issue-tracker.md`. Before publishing, put the fixed job block first,
  including one Tier and a branch matching the owner. Use the owner label and skip upstream triage labels.
- **domain-modeling** uses `GLOSSARY.md` and `docs/agents/domain.md`. Propose decisions in RULEBOOK or the relevant
  playbook with a FINDINGS row (R214). These guides replace `/setup-matt-pocock-skills`. Skip glossary maps and ADRs.
- **Only Ryan rules.** A skill that says "decide", "record a decision" or "apply" means: propose it. The Board merges.
- **Ryan is not a coder.** Anything he runs is a double-click .bat (RULEBOOK 1.4). The wizard skill is a disabled stub:
  its upstream bash template (reads .env, sets GitHub secrets) is not installed; a wizard for Ryan is a .bat. Questions to him follow RULEBOOK 1.5 and 1.8.
- **Reports**: improve-codebase-architecture writes its HTML report outside the repo; in a project thread publish it as
  an artifact instead of opening a browser.
- **pocock-code-review** checks standards and spec within the assigned review. Follow RULEBOOK 2.10 for reviewer
  eligibility and exceptions, and HANDOFF.md section 0 for dispatch. Keep R406's ban on duplicate paid OpenAI review
  where Artoo or Claude code review covers the PR.
- **independent-audit** is mandatory at review for Godot FX, rendering, ship import, audio and battle-feel PRs
  (RULEBOOK 3.13). Quick look_bench captures may run on green at that head. Heavy captures also require a passed
  review at that head. Repeat after a push (3.12).
- **godot-verify** is the habit behind the CI rule that a Godot check greps for `SCRIPT ERROR` instead of trusting exit
  code 0. Run Godot as `godot --headless --path godot ...` from the repo root.
- No em dashes in anything written for this repo (the vendored skill files are copied unchanged).

## Vetting (Nov 22 2026)

Every file was read before it was added. Licences: MIT (Matt Pocock 2026; Zivash, Inc. 2026); each folder carries its
LICENSE and a SOURCE.md with the exact commit. Contents are instructions only: no install steps, no network calls, no
hooks. One touches the outside world when used: improve-codebase-architecture's report loads Tailwind and Mermaid from public
CDNs. The wizard's upstream template.sh (opens URLs, reads and writes .env, sets GitHub secrets with gh secret on the
current repo) was removed and its SKILL.md replaced with a disabled stub that points at the masked key installers
(Artoo on PR 1675, Board, Nov 22). The agents/openai.yaml
files are Codex display metadata.
