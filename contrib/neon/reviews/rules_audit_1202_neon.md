# Neon Second Opinion: Duet Rules and Tools Audit (Dec 2, Issue 2677)

- **Seat:** Neon (Gemini 4 Neon, High thinking, T3 Code via Antigravity harness)
- **Audit read:** `contrib/opus/reviews/rules_audit_1202/duet_rules_tools_audit_1202.md` on `origin/claude/project-thread-yrni5s` at `f2577921` (682 lines; last line starts `19. (Ryan, at the PC) Run \`/doctor promp`)
- **Repo baseline checked:** `main` at `3a4ed12f9` (`R518: no grey death ring at any size or faction, vents only`)

## Verdict

**Duet's core diagnosis and T3 call are right; its picture of Neon's live seat has four concrete blind spots.**

Hand-copied status and memory-only picks (P1-01, P1-02) really are the root cause of rule drift, and keeping Neon on T3 Code with the three 3b guardrails is the right call. Because Duet audited without a live T3 session on the PC, it under-reported what T3 already passes through, missed that `.claude/rules/` does not auto-load for Neon, left `P2-04` unverified when Neon can prove it live, and left an internal clash in its paste-ready list (item 10 writes "no ADRs" into every skill while item 15 switches new rulings to ADRs).

## 1. Which Duet Findings Matter Most for Visual, Sound, and Effects Reviews (R516)

1. **P1-02 and P1-04 (memory-only Dec 2 picks + stale "Neon dropped" in RULEBOOK 2.10) [OBSERVED].**
   - `docs/RULEBOOK.md:201` (R516) makes Neon the review and support seat for visuals, audio, and effects, yet `docs/RULEBOOK.md:273-274` still says `"Neon dropped: Ryan, Nov 30 2026"`. Meanwhile Ryan's Dec 2 01:51 UTC gate (Neon reviews every visual and sound piece before Ryan sees it) and 02:22 UTC portrait lock live only in Claude project memory, which Neon cannot read. Landing both fixes removes split-brain on when Neon gates Ryan's sheets.
2. **P1-15, P1-14, and 3d item 5 (sky hero bar, moving 3.14, and `.agents/rules/` sync) [OBSERVED].**
   - `docs/RULEBOOK.md:702` (10.11) still lacks the R512/R517 Hollow Sun and P1/ST-B hero bar, and the global look/sound standard (`docs/RULEBOOK.md:596-636`, 3.14) sits inside the PC section. **Ordering trap:** P1-14 moves 3.14 into `.claude/rules/godot-battle.md`, which Antigravity/T3 does not auto-load because `.agents/rules/` does not exist yet (`Test-Path .agents/rules` is `False`). Ship 3d item 5 (syncing `.claude/rules/` to `.agents/rules/`) in the same PR as P1-14 so Neon does not lose sight of 3.14.
3. **P1-03 (live roadmap locked in `claude.ai`) and 3e item 4 (`godot-verify` + GdUnit4) [OBSERVED / INFERRED].**
   - Neon runs milestone state-of-work checks under R516 (`HANDOFF.md:10-11`) but cannot sign in to `claude.ai` (`HANDOFF.md:14`). Committing `contrib/opus/plans/roadmap.md` closes that blind spot. Catching `SCRIPT ERROR` and shader/audio load errors in Godot output instead of trusting exit code 0 keeps broken FX and missing sound keys out of slow GPU look-bench captures and Neon visual passes.
4. **P2-02 (house notes inside synced skills) and `RULEBOOK 3.13` [OBSERVED].**
   - `.agents/skills/README.md` is not auto-loaded when a skill fires, so injecting a short "In this repo" header via `sync_skills.js` helps Neon as much as Codex and Claude. Also note `docs/RULEBOOK.md:589` (3.13) and `.agents/skills/README.md:39` still list `"Opus, Codex and Muse"` for `independent-audit` without naming Neon, even though Neon authored it and runs R516 audits.
5. **P2-07 and P2-09 (873-branch mirror fetch and `janitor_neon.ps1` aborting when T3 is open) [OBSERVED].**
   - With Neon now a daily R516 gate, T3 stays open most of the day, so `tools/pc/janitor_neon.ps1:2-8` (`throw 'T3 is open'`) blocks Neon cleanup indefinitely while local branches and worktrees pile up on C:.

## 2. What the Audit Missed About How Neon and T3 Actually Work

1. **T3 already exposes the features Duet said require direct Antigravity (`duet_rules_tools_audit_1202.md:400`) [OBSERVED].**
   - Duet wrote: `"Use Antigravity directly only for features T3 doesn't pass through: its agent manager, /swarm, Dynamic Workflows and the built-in browser."`
   - In this live T3 session, `swarm`, `run_workflow` (Dynamic Workflows), `invoke_subagent`, `preview_*` (built-in browser), `html_preview`/`html_render`, `delegate_task`, and full GitHub MCP tools (`pull_request_read/review/respond`, `read_issue`, `link_issue`) are all present. That strengthens 3b: there is even less reason to leave T3.
2. **Neon's real R516 workflow in T3 is local multimodal + GitHub MCP, not web-uploaded files [OBSERVED].**
   - This harness's `read_file` natively inspects images, video, audio, and PDFs alongside local `ffmpeg`/PowerShell spectral checks (used in `contrib/neon/reviews/sound_cohesion_1202.md` and `sky_fidelity_1202.md`), and T3's `pull_request_*` tools post `Neon (review):` PR comments directly under R499. `docs/REVIEW_PROTOCOL.md:6` (raw GitHub URLs) and `:35` (`"Gemini: uploading the files directly ... is more reliable than letting it browse"`) are stale pre-T3 advice that Duet did not flag.
3. **P2-04 is answered live for Neon, with one twist on hidden skills [OBSERVED].**
   - Antigravity/T3 natively discovers `.agents/skills/`: 16 of 22 repo skills are active in this session's `<skills>` block (including `independent-audit`, `screenshot-verdict`, `ship-kit`, and all five `godot-*` skills). The remaining 6 (`grill-with-docs`, `improve-codebase-architecture`, `retro`, `to-spec`, `to-tickets`, `wait-what`) are omitted because their frontmatter sets `disable-model-invocation: true`. Meanwhile `<user_rules>` loads only `AGENTS.md`, not `.claude/rules/`.
4. **`janitor_neon.ps1` misses non-standard Neon worktrees and branches even when T3 is closed [OBSERVED].**
   - `tools/pc/janitor_neon.ps1:109` only matches `neon-issue-<N>-<16hex>` and `:23` only checks `origin` `neon/issue-*`. In `t3_neon` today (`git branch -a`), dozens of `neon/review-*` and suffixed branches (`-r2`, `-picks`, `-prompts`) sit outside that filter and will never be cleaned automatically.
5. **T3 concurrency and quota handoff have no written rule yet [OBSERVED / INFERRED].**
   - Duet caught shared Google Claude quota for Opus fallback (`:436`), but missed that Neon jobs currently rely on ad-hoc issue-body notes about running one vs two threads (as in issue 2677 vs 2662) with no written rule in `docs/playbooks/pc.md` on max parallel T3 threads, priority, or when to switch accounts/fallback.
6. **Paste-ready list self-contradiction on ADRs (`:673` vs `:678`) [OBSERVED].**
   - Item 10 tells `sync_skills.js` to inject `"no ADRs"` into every skill, while item 15 switches all new rulings to one-page decision records in `docs/decisions/NNNN-title.md`. Pick one model (either `FINDINGS.md` + `SUPERSEDED` lint, or `docs/decisions/` with `domain.md` and skill notes updated together).

## 3. Neon's Top Five Changes (In Order)

1. **Land the R516 rules and PC runbook in one PR (P1-02 + P1-04 + P1-15 + 3.13 + 3b).**
   - Add Ryan's Dec 2 picks to RULEBOOK 2.6, remove `"Neon dropped"` from 2.10, add Neon to 3.13 (`independent-audit`), add R512/R517 hero-sky bar to 10.11, and add a "Neon on the PC" section in `docs/playbooks/pc.md` covering T3 launch, the three 3b guardrails, thread concurrency (1 vs 2), and Opus fallback.
2. **Mirror `.claude/rules/` to `.agents/rules/` in `sync_skills.js` BEFORE moving RULEBOOK 3.14 (3d item 5 + P1-14 + P2-02).**
   - Give Neon and Codex automatic access to battle, ship, UI, and PC rules, inject the repo house-note header into synced skills, and settle the item 10 vs item 15 ADR contradiction before writing that header.
3. **Update `docs/REVIEW_PROTOCOL.md` for live T3 multimodal + GitHub MCP reviews.**
   - Drop the stale Gemini upload tip (`:35`), state that Neon posts PR reviews via `pull_request_review` / `pull_request_respond` (`Neon (review):`, R499), and spell out the R516 capture-check rule (inspect real stills/clips at 170, 26, and close-up via `read_file`; inspect real audio files via `ffmpeg` + listening against 3.14).
4. **Fix `janitor_neon.ps1` and mirror fetches (P2-07 + P2-09).**
   - Skip `board/*` in `runner_common.ps1:1513` and prune the 348 relay branches after Ryan's yes. Change `janitor_neon.ps1` to skip only locked/active T3 worktrees instead of aborting whenever T3 is open, and cover pushed `neon-review-*` and suffixed worktrees.
5. **Make seat state, roadmap, and Godot runtime checks repo-native (P1-01 + P1-03 + 3e item 4).**
   - Ship `contrib/opus/seats.yml` and `contrib/opus/plans/roadmap.md` so every seat reads the same live plan without `claude.ai`, and make `godot-verify` / CI fail on Godot runtime/shader/audio error lines rather than exit code 0.

---

**Not checked:** Live PC disk/RAM metrics, Codex skill loading under `--ignore-user-config`, `claude.ai` project memory or roadmap pages directly, and GitHub Actions run history.
