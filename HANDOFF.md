# Voidsworn: start page (the only required startup read)

## 0. Start here (main 01439c08d3, Dec 26 2026)

This page holds only what GitHub cannot tell you. For open PRs and issues use `gh api`, for live lanes `desk\board_state.json`.
PC paths here start at `C:\Users\rcbai\Downloads\voidsworn_test`. The cold start checklist is at the top of contrib/opus/LOOP.md.

**Board** T3 Neon in the t3_neon checkout (R577, R583, R587). Clear #3222 hourly. Master board: #4366.
- Ryan's Desk thread (stays): `mcp:launch:958305c6288dffe46cabe25cdede930784620fde4f2905a9e5ddadf7ccb855d5`
- Engine Room thread: `active_engine_thread_id` in `desk\board_state.json`. It moves to a fresh thread after #4769.
- Landed: PIPELINE-ACCEL-LOCK-1 (1A to 5A) and COLD-START-LOCK-1.

**Current directive: `PLAYTEST10-OPTION-B-OVERNIGHT`** (Dec 26 17:27 CST, last in `desk\decisions.json`)
- Land the rest of Option B in parallel lanes that share no file, across Astra, Opus 5.6 and Neon. Check merged PRs first.
  - UI: target card `TC-A`, then Pack 2: `EDA-3`, `FR-A`, `BDB-2` hybrid, `ME-A` flush right, `VC-A`, `NRA-2` with 3 fixes.
  - Weapon tooltips `TT-B` and `TT-C` on the hex strip: Q6 bars with no extra text, Q7B crossed-missile icon and `FLAK`.
  - Feel B2, Burn-7 Q1 to Q5 and the pure bug fixes.
- Keep Ryan's Desk quiet overnight unless a true blocker hits. Prune merged worktrees to keep C: above 160 GB free.
- Then one morning check-in: Visual Stream 5/6 RTX 1:1 proofs, the 8 of 8 Visual Gate and one clean Playtest 10 staged export.

**Blueprints (untracked, on the PC only)** in `t3_neon\contrib\opus\`: `audits\burn7_dec26\` (01 to 08) and
`blueprints\dec26\02_ui_feel_b.md`. Paste the slice's section word for word into the issue body before a worktree builder
starts. Use the picks that match Ryan's locked mockups. Do not wake him for them.

**Builds** Export 7 is staged for Playtest 9 in `build\export-7-staged` (Visual Gate 8 of 8). Keep it apart from the promoted
`build\export`. Waiting on Ryan: #4103 (Meridian deaths), #4122 (escort deaths), #1941 (faction economy).

**Seats and gates** Neon chairs and reviews visuals, UI and docs. Opus is the primary coder. Astra takes jobs and code reviews.
- RULEBOOK 2.10 and `tools/ci/review_tier.js` set the review: 0A no seat, 0B one light pass, Tier 1 one blind seat (two when
  the issue number divides by 10), Tier 2 two blind families with Opus or Astra in them. Never the author's family.
- A PR that fails round 3 stops at the Split-First Chair Gate. Batches: 6 PRs at Tier 0 or 1, 3 if any is Tier 2.
- Start reviews once `node tools/ci/pr_preflight.js --pr N` passes. Merge on green All checks at the exact head.

**Guardrails** Use `gh api` REST and `Refs #N`. Never run sparse-checkout in t3_neon or kill processes by image name.
Isolate scratch APPDATA and LOCALAPPDATA. Leave live `build\godot` and import files alone. Respect `gpu_go.txt`.
Never run `--import`. Run Godot checks through `tools/ci/run_local_godot_check.ps1`. PR body line 1 is the R281 marker.
