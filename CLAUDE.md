# Voidsworn for Claude

@AGENTS.md

- For planning, see `docs/playbooks/PROGRAM.md` and `contrib/opus/plans/backlog_path.md`.
- For Board dispatch, use "Codex lanes" in `docs/playbooks/pc.md`.
- On a cloud thread, open a single-commit PR as draft then mark it ready for review (or dispatch `.github/workflows/claude_pr_checks.yml` with `branch`) so checks start; later pushes auto-start checks (RULEBOOK 2.4).
- Edit skills in `.agents/skills/` and run `node contrib/opus/tools/sync_skills.js` to refresh the Claude copies.
- For seat restrictions, safety checks and Godot turn checks, see `.claude/hooks/README.md`.
