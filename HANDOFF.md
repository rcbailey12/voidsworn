# Voidsworn: start page (the only required startup read)

## 0. Start here (main edcb72c56, Dec 21 2026 04:25 UTC)

**Board (R577, R583, R587): T3 Neon (`gemini-4-neon`, `t3_neon` checkout)**
Read `docs/RULEBOOK.md` by heading only, and `docs/RYANS_BAR.md` (R569) for look/listen reviews. Clear `#3222` hourly (`stale_work.yml` if >1h old). Facts live in issue bodies, not chat.

**Key PC assets and receipts (`C:\Users\rcbai\Downloads\voidsworn_test\`):**
- **LIVE Export 4 / Playtest 7 `Voidsworn.exe` (`edcb72c56`, Order 40 PASS & promoted):** `build\export\Voidsworn.exe` (`109,268,480` B, SHA-256 `d34d36f3...`), `build\export\Voidsworn.pck` (`8.28 GB`, SHA-256 `68689e57...`), `51` built A4 ships (`0` placeholder hulls), `202`-shader bank (`build\godot\gen\shaders`), 2-battle bot smoke PASS (`0` errors, `0` softlocks). Ready for Ryan's Playtest 7!
- **Order 38A/38B/39-R2 RTX 5080 Visual Receipts (Ryan approved):** `captures\order38a_vfx_wave_8f38771b\` (all 6 moving drives, popped plates, abilities/Nova, 4/6 RCS), `captures\order38b_final_look_8ba6c99c\` (Chorus `B21_11` RCS redo, Meridian `H9_23` popped-plate rim fix, authored Blink/Phase rifts, LD-15 lit smoke), `captures\order39r2_eclipse_edcb72c5\` (Eclipse `D21_23` rich-violet RCS redo). Earlier Phase 2A/2D receipts in `captures\phase2a_4147_pilot\` and `captures\phase2d_4152_shields\`.
- **Order 39-R2 Solo RTX 5080 Perf Receipt (`edcb72c56`):** `perf24_order39r2_edcb72c5\{1440p,1080p}\summary.json`. GPU worst `8.49 ms` (`1440p`) / `7.10 ms` (`1080p`, `< 11.0 ms` PASS), steady `1440p` intact `8.03 ms` (~125 FPS) / wounded `10.57 ms` (~95 FPS) / 6-ship breach `15.18 ms` (`6/6` settled), mid-combat 1.99 s Vulkan freeze gone (`draw=0` pipeline compiles), `82/82` shader bank (`0` misses, `0` late), `0` quit crash (`375 ms` teardown).
- **Phase 4C-B / AI-5 Paired R576 Balance Receipt:** `49.17%` Standard / `25.00%` Veteran win rate verified on `main` (preserved intact through Playtest 7).
- **Playtest notes folder (`#4121`):** `C:\Users\rcbai\Downloads\voidsworn_test\playtest_notes\` (`F9` captures screenshot + context).
- **PC Helper:** `mcp:launch:25a94041064607d2ca9d363ce19590e9a7220c1109877b7bc4a229035718c701` (Neon `medium`; `C:` `540.57 GiB` free; `tools_live` at `7ccad4b845f5`; queues idle; RULEBOOK 3.3 stands; Ryan's `battle_opts.json` `4F475E34...` and `board_look.cfg` `E9E03D93...` unchanged).

**Steady-State Model Cadence & Mandatory 2-Model Cross-Review Policy (Ryan Dec 19-20 2026)**
- **Board Chair:** T3 Neon (`gemini-4-neon`). **PC Helper:** Neon (`medium`).
- **Builders:** Hybrid builds across **Opus 5.5 (`high`)**, **Astra 6.3 (`high`)**, and **Neon (`high`)**. Full 3-model blind audits cover ALL buckets with ALL 3 models (Ryan Dec 20).
- **Mandatory 2-model blind cross-review:** every PR gets independent `CODE PASS` from non-author models pinned to verified live head (`gh api` + `git ls-remote`) plus green 8-shard `All checks` before squash-merge. Reviewers use `git -c core.autocrlf=false archive`, warm cache `C:\Users\rcbai\.t3\worktrees\t3_neon\t3-9c87dd52-cf05944f0ce1747e\godot\.godot` (never `--import`), isolated `%TEMP%` profiles, and delete temp folders after.
- Put `<!-- kept on refresh: notes and evidence below -->` on line 1 of PR bodies (and `Rules change:` below it when saved results move). Never run `git sparse-checkout` inside `t3_neon`.

**Landed Dec 19-20 for Export 4 / Playtest 7 (`6eda86131 -> edcb72c56`, 32 PRs merged after Dec 19 baseline)**
- **Phases 1-5 & Polish complete:** Audio PR A & B (`#3549`, `#3525` Part 2), Phase 2A-2D + 4A-4C (Cinema Wave A, 4-faction SDF shields, 6-faction organic wounds/multi-seam deaths, VFX Integrity PR A `#4196` & PR B `#4197`, LD-13 Travelling Lights `#4194`, LD-15 Lit Smoke `#4205`, Eclipse RCS redo `#4215`, Campaign/Shipyard/Map3D polish, Battle AI-1..5, Legibility Batches 1-3 + Onboarding).
- **Perf & CI complete:** 8-shard CI speedup (`#4204`), Phase 5E-A/B/C perf (`#4201`), full 9/9 3-model Pre-Export Council Audit (`08c92bc4b`) -> Pre-Export Hardening PR 1 (`#4209`, PR #4213) & PR 2 (`#4212`, PR #4214) -> Order 39 Gate Fixes (`#4217`, PR #4218).

**Open PRs (1 held, 0 active):**
- **PR #3092 (`#3065` trim pilot):** **HOLD** until after Playtest (`#3065` blocked).

**Post-Playtest-7 Queue (waiting on Ryan's Playtest 7 notes & green light):**
1. **Issue `#4206`:** Full 3-model "Shift-Left", Governance & CI/PC Workflow Deep Audit (move prose rulings into local deterministic lints/checks, prune stale docs, skills, and CI, plus seed `slot_gpu_1` `.godot/imported` from `build/godot/.godot/imported` to eliminate 50-min cold slot imports).
2. **Issue `#4211`:** Post-Playtest-7 Council & Order 39 follow-ups (4 `rules.gd` edge cases kept out to preserve verified `49.17%`/`25.00%` balance, `weapon_layers_check.gd:234` hoop-position assertion tightening, moving-ship engine `TRAIL` texture, 1-take audio additions, `SMOKE_LIGHT` vertex hoisting, `x022` opening-cut priority, `_lit_scores` float64 exact-tie precision).
3. **Open Visual / Listen / Long-Term Trackers:** `#4103` (`H8_23` look check), `#4122` (escort look check), `#3549` (battle audio listen), `#3525` Part 3 (Lyria 4 vs. ElevenLabs side by side listen gate), `#1941` (Hullbreaker optional scrap twist), `#3820`, held R554 (`#3065`, `#3068`, `#3077`, `#3245`), standing (`#256`, `#906`, `#3222`, `#3865`, `#3978`).

**Guardrails:** Never `taskkill /IM`; isolate scratch `APPDATA`/`LOCALAPPDATA` (Godot 4.7.2 stable); never touch `.import`/live `build\godot\`; inside `Voidsworn.pck` use `ResourceLoader.exists(..., "Texture2D")` instead of `FileAccess.file_exists()`; single-line `Rules change:` below `<!-- kept on refresh: notes and evidence below -->`; `has_meta(k)` before `get_meta(k)`; `gh api` REST only; commits `Refs #N`; zero em/en dashes; zero human-hour estimates.
