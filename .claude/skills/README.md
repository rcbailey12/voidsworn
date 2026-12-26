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
| grilling, domain-modeling | mattpocock/skills (MIT) | interview a plan; keep GLOSSARY.md current |
| codebase-design | mattpocock/skills | shared vocabulary for designing deep modules |
| to-spec, to-tickets | mattpocock/skills | turn a talk into a spec or issues on the job board |
| pocock-code-review | mattpocock/skills (renamed from code-review) | two-axis review: standards and spec |
| pr | mattpocock/skills | PR body: summary, evidence, merge danger |
| writing-for-agents | mattpocock/skills | write skills, agent guides and the docs they point to |
| godot-4-api-pitfalls, godot-control-layout, godot-signals, godot-scene-organization, godot-verify | ziva-sh/godot-skills (MIT) | Godot 4 code, UI layout, signals, scenes, and checking from the command line |

Ryan named the Pocock skills kept here and the five Godot skills. grilling, domain-modeling, codebase-design and
writing-for-agents were pulled in as dependencies, because the named ones call them and do nothing without them. Not installed, by
Ryan's word: Claude-Code-Game-Studios, gd-agentic-skills --all, the full obra/superpowers, godot-tilemaplayer. Removed by
Ryan's Dec 20 2026 approval (option 2A, issue 4227, Shift-Left SL-6): the `wizard` disabled stub (replaced by the masked
`*_api_key.bat` installers; a wizard for Ryan is a .bat under RULEBOOK 1.4), plus `wait-what`, `grill-with-docs`, `retro`
and `improve-codebase-architecture` as unused for this repo's loop.

## House notes (these win over the skill text)

- **to-spec and to-tickets** use `docs/agents/issue-tracker.md`. Before publishing, put the fixed job block first,
  including one Tier and a branch matching the owner. Use the owner label and skip upstream triage labels.
- **domain-modeling** uses `GLOSSARY.md` and `docs/agents/domain.md`. Skip glossary maps and ADRs.
  For all skills, including **playtest-and-balance**, keep one-off decisions in the issue body. Propose standing
  rulings with the live rule or playbook edit and `contrib/opus/findings/R<n>.md` in the same PR (R214, 2.15).
  For tracker setup in **pocock-code-review**, go straight to `docs/agents/issue-tracker.md`.
- **Only Ryan rules.** A skill that says "decide", "record a decision" or "apply" means: propose it. The Board merges.
- **Ryan is not a coder.** Anything he runs is a double-click .bat (RULEBOOK 1.4). The wizard skill was removed Dec 20 2026
  (issue 4227 option 2A): its upstream bash template (reads .env, sets GitHub secrets) was never installed, and a wizard for
  Ryan is a .bat through the masked `*_api_key.bat` installers. Questions to him follow RULEBOOK 1.5 and 1.8.
- **pocock-code-review** checks standards and spec within the assigned review. Follow RULEBOOK 2.10 for reviewer
  eligibility and exceptions, and HANDOFF.md section 0 for dispatch. Keep R406's ban on duplicate paid OpenAI review
  where Artoo or Claude code review covers the PR.
- **independent-audit** is mandatory at review for Godot FX, rendering, ship import, audio and battle-feel PRs
  (RULEBOOK 3.13). Quick look_bench captures may run on green at that head. Heavy captures also require a passed
  review at that head. Repeat after a push (3.12).
- **godot-verify** is the habit behind the CI rule that a Godot check greps for `SCRIPT ERROR` instead of trusting exit
  code 0. On the PC run `tools/ci/run_local_godot_check.ps1 -Worktree . -Checks res://<path>`, which keeps Ryan's own
  profile out of it. Elsewhere run `godot --headless --path godot ...` from the repo root.
- **godot-scene-organization** yields to `godot/.gitignore`. Godot regenerates `*.uid` files. Leave new ones ignored.
- **godot-control-layout** yields to RULEBOOK 9.7. Only `godot/ui/ui_scale.gd` scales the UI. Leave window stretch
  disabled. Route fonts and sizes through the theme helpers. Check `tools/ci/ui_font_lint.js` before adding overrides.
- **godot-control-layout** suggests `OVERRUN_TRIM_ELLIPSIS` and `clip_text` for tight labels. Words a player reads wrap
  across the container or step down a size instead (voidsworn-ui-craft, "Edges line up at every scale").
- Use no em or en dashes. Each imported skill's `SOURCE.md` records its original revision. Local edits include
  the PR template, tracker instructions and domain rules. Sync from here after editing.

## Vetting (Nov 22 2026)

Every file was read before it was added. Licences: MIT (Matt Pocock 2026; Zivash, Inc. 2026); each folder carries its
LICENSE and a SOURCE.md with the exact commit. Contents are instructions only: no install steps, no network calls, no
hooks. Dec 20 2026 (issue 4227, Shift-Left SL-6, Ryan option 2A): the `wizard` disabled stub was removed outright along
with `wait-what`, `grill-with-docs`, `retro` and `improve-codebase-architecture`; the wizard's upstream template.sh
(opens URLs, reads and writes .env, sets GitHub secrets with gh secret on the current repo) had already been stripped
and the stub pointed at the masked key installers (Artoo on PR 1675, Board, Nov 22). The agents/openai.yaml files are
Codex display metadata.
