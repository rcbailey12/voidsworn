# Voidsworn: working notes for Claude

Start with HANDOFF.md section 0 (the start page), then the live issues and pull requests (the job board, R75) and your
job's current issue brief. For live chats with Ryan, follow the scope-question rule in AGENTS.md.
Read only the `docs/RULEBOOK.md` section and playbook your job needs, by heading; the rulebook wins
over every other document. `AGENTS.md` below holds the safety lines every agent keeps. This file only keeps what is specific
to Claude.

@AGENTS.md


Ryan's bar (`docs/RYANS_BAR.md`, R569) is the quality card every visual, sound and feel job is checked against.

**Claude-specific notes:**
- The plan is `docs/playbooks/PROGRAM.md`; the order of open work is `contrib/opus/plans/backlog_path.md`. contrib/opus/LOOP.md
  "The seats" holds the live seat state when you dispatch.
- Look up rulings by R number in `contrib/opus/findings/`. A new ruling lands with its rulebook or
  playbook edit in the same PR (R214). Nothing under `docs/archive/` is followed.
- Skills: edit `.agents/skills/`, then run `node contrib/opus/tools/sync_skills.js`; never edit `.claude/skills/` by hand.
- Rules changes go into Godot only (R405, RULEBOOK 3.1). The root JS rules files are frozen history.
- The Board thread in the Claude Code Project owns the board and its merges (R119, RULEBOOK 2.1); worker threads never merge
  their own PRs. To start a Codex job, use the Board's lane queue described in `docs/playbooks/pc.md` under "Codex lanes".
