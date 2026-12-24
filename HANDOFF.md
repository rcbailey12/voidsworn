# Voidsworn: start page (the only required startup read)

## 0. Start here (main 775e0ce971, Dec 24 2026 17:30 UTC)

**Board (R577, R583, R587): T3 Neon (`gemini-4-neon`, `xhigh`, `t3_neon` checkout)**
Read `docs/RULEBOOK.md` by heading only, and `docs/RYANS_BAR.md` (R569) for look and listen reviews. Clear `#3222` hourly (`stale_work.yml` if >1h old). Facts live in issue bodies, not chat.
Master board: issue `#4366` (Playtest 8 to Export 7, then Track M2). It carries on from `#4255`.

**Builds on Ryan's PC (`C:\Users\rcbai\Downloads\voidsworn_test\`):**
- **Export 7: staged, not promoted.** `build\export-7-staged\Voidsworn.exe` (`.pck` 7,272,126,830 B). Export smoke Dec 24: 2 runs, 0 errors, 0 softlocks.
- **Visual Gate: PASS, 8 of 8 groups** on the tree merged as `230fb3e273`. Packet: `where_ryan_plays\out_20261224_090004_23196\desk\`.
- **Export 6 (`cd439bfe2b`)** is still the promoted build in `build\export\`.
- **Playtest 9 is under way on Export 7.** Notes: `playtest_notes\20261224_102847\notes.md`. Ryan asked for one blind audit each from Neon and Opus on global consistency, joined into one decision card before anything is built.
- Live PC state (disk, RAM, GPU queue): `pc_status.json`. Ryan's locked picks: `desk\decisions.json`.

**Landed Dec 23 and 24 (`#4366`)**
- **Playtest 8 fixes:** kill-cam and small-ship deaths, wounds and stopped wakes, Shipyard pages, Debrief, early pacing, hit sounds, the Eclipse Totality battleship, and the Standard difficulty retune.
- **Track M1 ship materials:** M1-6b and its Gold Hero bakes. The V2 key light is locked at 14 degrees (R596).
- **Faster pipeline:** machine preflight and rebase proof (R594), Godot check auto-discovery (R595), the warm export pool and the staged Visual Gate.
- **Governance (R597):** smaller PRs, a round 4 Chair gate, tiered reviews and the single-owner threat model.
- **DESK-5 slimming so far:** four CI flakes fixed (`#4421`), brittle pins removed (`#4425`), main checks routed by diff with a nightly full sweep (`#4429`).

**In flight (live list: `gh api repos/rcbailey12/voidsworn/pulls`)**
- **PR `#4412` (Phase 3C battle HUD):** round 8 came back FIX FIRST on queued input, so the R597 round 4 Chair gate applies.
- **PR `#4428` (`#4426`):** round 4 gate and verdict tag code. Do not post `vs-verdict` comments until both readers named in R597 support them.
- **`#4430`:** skip Windows harness suites on Linux CI. **`#4431`:** ruling archive and this refresh.

**Next**
- **Track M2 full-fleet rollout:** approved for the remaining 41 ships, to start now that Export 7 is staged (R596).
- **M2 trap:** the stale-bake check wrongly flags 8 Hullbreaker ships REBAKE after the key-light change. Do not rebake when `godot/render/look.gd` is the only reason (PR `#4419`).
- **Waiting on Ryan's look:** `#4103` (Meridian deaths), `#4122` (escort deaths). `#1941` (faction economy twist) also needs his pick.
- **Other open trackers:** `#4211`, `#4240`, `#3525`, `#3978`, `#3245`, `#3865`. Blocked: `#3065`, `#3068`, `#3077`, `#3820`. Standing: `#256`, `#906`, `#3222`.

**Seats and reviews**
- **Builds:** Opus 5.6 (`high`). Codex Astra is out of quota since Dec 24, so send it no builds or reviews until Ryan says it is back. **PC Helper:** Neon (`medium`, thread `mcp:launch:25a94041064607d2ca9d363ce19590e9a7220c1109877b7bc4a229035718c701`).
- **Reviews (R597, RULEBOOK 2.10):** tier 0 gets one blind reviewer who is not the author, tiers 1 and 2 get two. While Astra is out, reviews go to Neon and to Opus seats that did not write the work (Ryan, Dec 24). Pin each verdict to the live head. Start once `pr_preflight.js` passes, even while hosted checks run, and rerun it before posting: a red check the PR caused goes back without a round (R599). The merge still waits for green `All checks`.
- **Local gates:** `node tools/ci/pre_push_lint.js --base origin/main`, `node contrib/opus/tools/prepush_check.js` (`--smart`), `tools/ci/run_local_godot_check.ps1` (never `--import`), then `node tools/ci/pr_preflight.js --pr N` before sending reviewers.
- Put `<!-- kept on refresh: notes and evidence below -->` on line 1 of PR bodies, with a one-line `Rules change:` below it. Never run `git sparse-checkout` inside `t3_neon`.

**Guardrails:** Never `taskkill /IM`; isolate scratch `APPDATA` and `LOCALAPPDATA` (Godot 4.7.2 stable); never touch `.import` or live `build\godot\`; inside `Voidsworn.pck` use `ResourceLoader.exists(..., "Texture2D")` instead of `FileAccess.file_exists()`; single-line `Rules change:` below `<!-- kept on refresh: notes and evidence below -->`; `has_meta(k)` before `get_meta(k)`; `gh api` REST only; commits `Refs #N`; zero em or en dashes; zero human-hour estimates.
