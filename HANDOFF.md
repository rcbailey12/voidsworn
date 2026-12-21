# Voidsworn: start page (the only required startup read)

## 0. Start here (main 2c6c78903, Dec 21 2026 09:16 UTC)

**Board (R577, R583, R587): T3 Neon (`gemini-4-neon`, `t3_neon` checkout)**
Read `docs/RULEBOOK.md` by heading only, and `docs/RYANS_BAR.md` (R569) for look and listen reviews. Clear `#3222` hourly (`stale_work.yml` if >1h old). Facts live in issue bodies, not chat.

**Key PC assets and receipts (`C:\Users\rcbai\Downloads\voidsworn_test\`):**
- **LIVE Export 4 / Playtest 7 `Voidsworn.exe` (`edcb72c56`, Order 40 PASS & promoted):** `build\export\Voidsworn.exe` (`109,268,480` B, SHA-256 `d34d36f3...`), `build\export\Voidsworn.pck` (`8.28 GB`, SHA-256 `68689e57...`), `51` built A4 ships (`0` placeholder hulls), `202`-shader bank (`build\godot\gen\shaders`), 2-battle bot smoke PASS (`0` errors, `0` softlocks). Ready for Ryan's Playtest 7!
- **Order 38A/38B/39-R2 RTX 5080 Visual Receipts (Ryan approved):** `captures\order38a_vfx_wave_8f38771b\` (all 6 moving drives, popped plates, abilities and Nova, 4 of 6 RCS), `captures\order38b_final_look_8ba6c99c\` (Chorus `B21_11` RCS redo, Meridian `H9_23` popped-plate rim fix, authored Blink and Phase rifts, LD-15 lit smoke), `captures\order39r2_eclipse_edcb72c5\` (Eclipse `D21_23` rich-violet RCS redo). Earlier Phase 2A and 2D receipts in `captures\phase2a_4147_pilot\` and `captures\phase2d_4152_shields\`.
- **Order 39-R2 Solo RTX 5080 Perf Receipt (`edcb72c56`):** `perf24_order39r2_edcb72c5\{1440p,1080p}\summary.json`. GPU worst `8.49 ms` (`1440p`) / `7.10 ms` (`1080p`, `< 11.0 ms` PASS), steady `1440p` intact `8.03 ms` (~125 FPS), wounded `10.57 ms` (~95 FPS), 6-ship breach `15.18 ms` (`6/6` settled), mid-combat 1.99 s Vulkan freeze gone (`draw=0` pipeline compiles), `82/82` shader bank (`0` misses, `0` late), `0` quit crash (`375 ms` teardown).
- **Phase 4C-B / AI-5 Paired R576 Balance Receipt:** `49.17%` Standard / `25.00%` Veteran win rate verified on `main` (preserved intact through Playtest 7).
- **Playtest notes folder (`#4121`):** `C:\Users\rcbai\Downloads\voidsworn_test\playtest_notes\` (`F9` captures screenshot + context).
- **PC Helper:** `mcp:launch:25a94041064607d2ca9d363ce19590e9a7220c1109877b7bc4a229035718c701` (Neon `medium`; `C:` `516.82 GiB` free; queues idle; RULEBOOK 3.3 stands; Ryan's `battle_opts.json` `4F475E34...` and `board_look.cfg` `E9E03D93...` unchanged).

**Steady-State Model Cadence & Mandatory 2-Model Cross-Review Policy (Ryan Dec 19-21 2026)**
- **Board Chair:** T3 Neon (`gemini-4-neon`). **PC Helper:** Neon (`medium`).
- **Builders:** Hybrid builds across **Opus 5.5 (`high`)**, **Astra 6.3 (`high`)**, and **Neon (`high`)**. Full 3-model blind audits cover ALL buckets with ALL 3 models (Ryan Dec 20).
- **Mandatory 2-model blind cross-review (RULEBOOK 2.10):** every PR gets independent `CODE PASS` from two distinct non-author models pinned to verified live head (`gh api` + `git ls-remote`) plus green 8-shard `All checks` before squash-merge. Local gates: `node tools/ci/pre_push_lint.js --base origin/main` (`< 1 s`), `node contrib/opus/tools/prepush_check.js` (`--smart`, `< 60 s`), and `tools/ci/run_local_godot_check.ps1` with warm donor `C:\Users\rcbai\.t3\worktrees\t3_neon\t3-9c87dd52-cf05944f0ce1747e\godot\.godot` (never `--import`; always delete temp dirs).
- Put `<!-- kept on refresh: notes and evidence below -->` on line 1 of PR bodies (and `Rules change:` below it when saved results move). Never run `git sparse-checkout` inside `t3_neon`.

**Landed Dec 20-21 (Export 4 / Playtest 7 + `#4206` Shift-Left Complete + Hotfixes -> `2c6c78903`)**
- **Export 4 / Playtest 7 (`6eda86131 -> edcb72c56`, 32 PRs):** Phases 1-5, Audio PR A & B, Cinema Wave A, 4-faction SDF shields, 6-faction organic wounds and multi-seam deaths, VFX Integrity PR A & B, LD-13 Travelling Lights, LD-15 Lit Smoke, Eclipse RCS redo, AI-1..5, Legibility Batches 1-3, 8-shard CI, Pre-Export Council Hardening PRs 1-2, and Order 39 Gate Fixes.
- **Issue `#4206` Shift-Left & Workflow Cleanup (CLOSED, 7 of 7 waves merged):** SL-1 GPU warm slot survival & shared import pool (`PR #4224`, `940c5d8e1`), SL-2 `< 1 s` `pre_push_lint.js` & `run_local_godot_check.ps1` (`PR #4223`, `5f4abb559`), SL-3 smart `< 60 s` neighbor Godot selector (`PR #4222`, `31884193d`), SL-4 hardened lints & classifiers (`PR #4229`, `7d9853d53`), SL-5 123x faster `naming_lint_game.js` & slimmer GitHub Actions (`PR #4228`, `18262cca8`), SL-6 reconciled 2-model governance & trimmed 5 unused skills (`PR #4230`, `2894a9ece`), SL-7 archived sprawl, retired 44.4 MB / 302 dead `issue*` files + 32 dead job `.bat`s with `0` `memory_lint` baseline items & trimmed `RULEBOOK.md` (`PR #4235`, `db9d59437`).
- **CI & Export Reliability Hotfixes:** `#4231` (`PR #4232`, `e3c4e1efe`) fixed random-showcase `SquadronWing` flake in `shadow_prune_check.gd`; `#4234` (`PR #4236`, `2c6c78903`) fixed cold-checkout overnight export `preload()` crash in `fx_death.gd`, `fx_death_beats.gd`, and `build_assets.gd`.

**Open PRs (1 held, 0 active):**
- **PR #3092 (`#3065` trim pilot):** **HOLD** until after Playtest (`#3065` blocked).

**Post-Playtest-7 Queue (waiting on Ryan's Playtest 7 notes & green light):**
1. **Issue `#4211`:** Post-Playtest-7 Council & Order 39 follow-ups (4 `rules.gd` edge cases kept out to preserve verified `49.17%`/`25.00%` balance, `weapon_layers_check.gd:234` hoop-position assertion tightening, moving-ship engine `TRAIL` texture, 1-take audio additions, `SMOKE_LIGHT` vertex hoisting, `x022` opening-cut priority, `_lit_scores` float64 exact-tie precision).
2. **Open Visual, Listen, & Long-Term Trackers:** `#4103` (`H8_23` look check), `#4122` (escort look check), `#3549` (battle audio listen), `#3525` Part 3 (Lyria 4 vs. ElevenLabs side by side listen gate), `#1941` (Hullbreaker optional scrap twist), `#3820`, held R554 (`#3065`, `#3068`, `#3077`, `#3245`), standing (`#256`, `#906`, `#3222`, `#3865`, `#3978`).

**Guardrails:** Never `taskkill /IM`; isolate scratch `APPDATA` and `LOCALAPPDATA` (Godot 4.7.2 stable); never touch `.import` or live `build\godot\`; inside `Voidsworn.pck` use `ResourceLoader.exists(..., "Texture2D")` instead of `FileAccess.file_exists()`; single-line `Rules change:` below `<!-- kept on refresh: notes and evidence below -->`; `has_meta(k)` before `get_meta(k)`; `gh api` REST only; commits `Refs #N`; zero em or en dashes; zero human-hour estimates.
