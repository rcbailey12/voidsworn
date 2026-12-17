# Voidsworn: start page (the only required startup read)

## 0. Start here (main 0955a447fa, Dec 17 2026 20:52 UTC)

**Board (R577, R583, R587): T3 Neon (`gemini-4-neon`, `t3_neon` checkout)**
Read `docs/RULEBOOK.md` by heading only, and `docs/RYANS_BAR.md` (R569) for look/listen reviews. Clear `#3222` hourly (`stale_work.yml` if >1h old). Facts live in issue bodies, not chat.

**Phase 2 files (`C:\Users\rcbai\Downloads\voidsworn_test\board\`):**
- `gameplay_audit_4049_decision_deck_2026-12-16.md` (all 5 packages **1A, 2A, 3A, 4A, 5A** landed and baked into defaults; `#4049` closed)
- `roadmap_master_2026-12-16.md` (conflict-free lane plan, Waves 1B to 4)
- `multiseed_post_bake3a_0955a447` (final Playtest 4 multi-seed verification: 120 runs across 10 seeds, 6 factions, all 24 admirals, `tactician`: Overall 43.3%, Std 57%, Vet 30%, 1 timeout; Sunward 45%, Hullbreakers 45%, Glasswrights 45%, Eclipse 30%, Meridian 30%, Chorus 65%)
- **PC Helper:** `mcp:launch:25a94041064607d2ca9d363ce19590e9a7220c1109877b7bc4a229035718c701` (`C:` ~106.9 GiB free; 42 GiB disk / 8 GiB RAM floors; RULEBOOK 3.3 cleanup stands).

**3-Model Hybrid Policy (Ryan approved Dec 16)**
Every major package runs **Opus 5.5** (`claudeAgent/claude-opus-5-5`, `xhigh`) + **Astra 6.3** (`codex/gpt-6.3-astra`, `xhigh`) + **Neon** (`antigravity/gemini-4-neon`, `xhigh`): 3 blind arms (`work/issue-<N>-*-partial`, no PR/merge/GPU) -> Board synthesis PR (`neon/issue-<N>`) -> fresh cross-model `CODE PASS` + 20/20 CI green -> GPU proof where visual/A/B -> Ryan sign-off on visual/balance/rename gates (R556 boards <= 720 px + 1:1 crops, zero em dashes, zero human-hour estimates).

**Landed in Phase 2 (Dec 17 -> `0955a447fa`, Playtest 4 candidate)**
- **PR #4058** (`9d380e51a`): Fixed shard-4 `nebula_storm_3129_check.gd` warmup shimmer flake.
- **PR #4059** (`e4181aef1`): Raised CI cold-import timeout `300s -> 600s` + `cache_warm.yml` `15 -> 20 min`.
- **PR #4060** (`c3c6a94dc`) + **Order 22B** + **Order 23A** + **PR #4064** (`dde24f714`, `#4043` closed): `tools/recipe/decimate_hull_glb.py`, Ryan-approved `I15_11` swap (`116.3 -> 37.1 MB`, `2.43M -> 240k` hull tris, original backed up to `build\godot\_replaced\I15_11_4043_20261217`, `H4_11` kept untouched), Pass 3B live `build\godot\gen\` rebuild (`8,135.4 -> 4,977.7 MiB`, saving `3,157.7 MiB`, 51/51 shipcheck).
- **PR #4061** (`a8974cb7e`): `#4049` Pkg 2A 3-way hybrid (click fatigue & layer merges, single mastery bar, unified repair dock, behavior-only perks).
- **PR #4062** (`89f706039`) + **PR #4065** (`a8a307c4d`): `#4049` Pkg 3A encounter/objective/attrition overhaul, dialed back with zero boss temp-hull (0/180 boss trial timeouts).
- **PR #4063** (`2841dd609`): `#4049` Pkg 4A 3-way hybrid (2-card speaker floor, Aspect-to-Core pairing, 6 Chorus Core mutations, tactical relics & doctrines, Hunter weakness payoff).
- **PR #4066** (`0955a447f`, `#4049` closed): Baked Tuned 3A into defaults (removed redundant toggle) + 8-admiral balance pass (`razormaw`, `mending`, `grax`, `vorn`, `maren`, `mott`, `mirelle`, `khepra`; R93 `thale` and R95 `ashgrove` untouched).

**Open PRs (1):** **PR #3092** (trim pilot) **HOLD** until after `#3804`/playtest (`#3065` blocked).

**Next Queue (After Playtest 4 `.exe` Export, Order 23B)**
1. **Wave 4 Playtest 4 Desktop `.exe` (Order 23B, active):** `tools\pc\jobs\playtest_export.bat` on final `main` pin -> `build\export\Voidsworn.exe` + leaner pooled `.pck`.
2. **Post-Playtest 4 (Ryan deferred Dec 17):** Wave 3 Option B internal rename cleanup (`nemesis -> hunter` + faction IDs with save-migration shim), `#3878` first-10-min comprehension, `#3549` audio listen, `#3804` Colab ship publish.

**Guardrails:** Never `taskkill /IM`; isolate scratch `APPDATA`/`LOCALAPPDATA` (Godot 4.7.2 stable); never touch `.import`/live `build\godot\`; single-line `Rules change:` below `<!-- kept on refresh: notes and evidence below -->`; `has_meta(k)` before `get_meta(k)`; `gh api` REST only; commits `Refs #N`.
