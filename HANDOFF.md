# Voidsworn: start page (the only required startup read)

## 0. Start here (main 023af6d70c, Dec 29 2026)

This page holds only what GitHub cannot tell you. For open PRs and issues use `gh api`, for live lanes `desk\board_state.json`.
PC paths here start at `C:\Users\rcbai\Downloads\voidsworn_test`. The cold start checklist is at the top of contrib/opus/LOOP.md.

**Board** T3 Neon in the t3_neon checkout (R577, R583, R587). Clear #3222 hourly. Master board: #4366.
- Ryan's Desk thread (stays): `mcp:launch:958305c6288dffe46cabe25cdede930784620fde4f2905a9e5ddadf7ccb855d5`
- Engine Room thread: `active_engine_thread_id` in `desk\board_state.json` (live handoff snapshot in `desk\engine_room_handoff.md`).

**Active directives (Dec 29 2026, latest in `desk\decisions.json`)**
- **Playtest 11 & Persistent Astra Pods (1 to 6):** Keep Pods 1 to 6 (`graphics_vfx`, `ui_ux`, `gameplay_ai_perf`,
  `ship_craft_fleet`, `audio_combat_juice`, `boss_encounters_campaign`) on `gpt-6.3-astra` with `reasoningEffort: "persistent"`.
  Enforce Pitch-Before-GPU and record pitches in `t3_neon\contrib\astra\pods\PITCH_LEDGER.md`.
- **Colab L4 Drive Queue Loop:** Multi-ship 4K OptiX bakes via `tools/colab/voidsworn_a100_bulk_bake.ipynb` claiming manifests from
  `My Drive\voidsworn_queue\` and writing bakes and receipts to `My Drive\voidsworn_bakes\`.
- **4A-NOW Workflow Cleanup (`BLOCK1B-CARDS-2A-3A-4ANOW-LOCK`):** Narrow lift of the R603 freeze for this handoff refresh, bare
  PR merge guard, read-only `merge_bypass` probe alert, and opt-in fuzz `--seed-offset`.

**Builds** `build\export` is the promoted milestone build (Visual Gate 8 of 8 and Ryan's pick); leave it intact.
`build\latest-playable` (`Play_Latest_WIP.bat`, built by `tools/pc/jobs/refresh_latest_playable.ps1` with its own `wip_profile`
saves) is the warm WIP preview. Prune merged worktrees to keep C: above 120 GB free (160 GB overnight).

**Seats and gates** Neon chairs and reviews visuals, UI and docs. Opus and Astra take builds and blind code reviews.
- RULEBOOK 2.10, R603 and `tools/ci/review_tier.js` set the review: 0A no seat, 0B one light pass, Tier 1 one blind seat (Opus
  or Astra for code; two when the issue number divides by 10), Tier 2 two blind families with Opus or Astra in them. Never the
  author's family.
- Merging is **squash-only** on GitHub (`allow_squash_merge=true`, merge commits and rebase merges off) via
  `tools/pc/review_verdict.js` on green All checks at the exact head once `node tools/ci/pr_preflight.js --pr N` passes.
- A PR that fails round 3 stops at the Split-First Chair Gate. Batches: 6 PRs at Tier 0 or 1, 3 if any is Tier 2.

**Guardrails** Use `gh api` REST and `Refs #N`. Never run sparse-checkout in t3_neon or kill processes by image name.
Isolate scratch APPDATA and LOCALAPPDATA. Leave live `build\godot`, `build\export` and import files alone. Respect `gpu_go.txt`.
Never run `--import`. Run Godot checks through `tools/ci/run_local_godot_check.ps1`. PR body line 1 is the R281 marker.
