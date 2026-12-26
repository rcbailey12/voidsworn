# Voidsworn: start page (the only required startup read)

## 0. Start here (main 3c684663ec, Dec 26 2026)

**Board** T3 Neon in the t3_neon checkout (R577, R583, R587). Read docs/RULEBOOK.md by heading and
docs/RYANS_BAR.md for look and listen reviews. Clear #3222 hourly. Check the current issue body before dispatch.

**Builds and decisions**
- Export 7 staged for Playtest 9 in `build\export-7-staged`. The Dec 24 smoke passed twice and the Visual Gate
  passed all 8 groups. Keep the staged build separate from the promoted build in `build\export`.
- Master board #4366 covers Playtest 8 through Track M2. Read the child issues for current work toward Export 8.
- Waiting on Ryan at this pin: #4103 (Meridian deaths), #4122 (escort deaths), #1941 (faction economy).
- Check `pc_status.json` for resources and the GPU queue, `desk\decisions.json` for locked picks.

**Landed**
- The battle HUD uses the H8-1 deck and H6-B target card. Fire controls follow B12B (rule 9.17a).
- #4627 covers the review checklist through item 19. #4687 protects lint ceilings and expands copy checks.

**In flight at this pin** (refresh with `gh api repos/rcbailey12/voidsworn/pulls`)
- Codex PRs #4689 (critical fire) and #4683 (battle input, camera and music).
- Opus PRs #4676 (UI kit), #4655 (target card), #4656 and #4634 (campaign loading), #4629 (review tools)
  and #4608 (effects). Check the owner and running labels before assigning another lane.

**Seats and gates**
- Neon chairs and reviews visuals, UI and docs. Opus is the primary coder. Codex Astra handles assigned jobs and technical reviews.
  Check live availability before dispatch. PC Helper is Neon. See contrib/opus/LOOP.md, "The seats".
- Use the issue check tier for tests and RULEBOOK 2.10 for review. Tier 0 needs one blind reviewer. Tiers 1 and 2
  need two blind reviewers from distinct families. Exclude the author's family. Stop after a failed round 4 (R597).
- Run `node tools/ci/pre_push_lint.js --base origin/main` and the affected checks. Use the PC wrapper
  `tools/ci/run_local_godot_check.ps1` for Godot checks. Never run `--import` in the shared checkout.
- Start reviews once `node tools/ci/pr_preflight.js --pr N` passes. Repeat before posting. Return a PR-caused red
  check without a round (R599). Merge waits for green All checks at the exact head.
- Verdict comments need the plain verdict on line 1. Prefer a matching `vs-verdict` tag last (docs/REVIEW_PROTOCOL.md).
- PR body line 1 is `<!-- kept on refresh: notes and evidence below -->`. Put evidence and any
  required `Rules change:` line below it (R281).

**Guardrails** Use `gh api` REST and `Refs #N`. Never run sparse-checkout in t3_neon or kill processes by image name.
Isolate scratch APPDATA and LOCALAPPDATA. Leave live `build\godot` and import files alone. Respect `gpu_go.txt`.
