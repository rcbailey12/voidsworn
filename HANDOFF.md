# Voidsworn: start page (the only required startup read)

## 0. Start here (main b46a99bbdd, Dec 17 2026 06:40 UTC)

**Board (R577, R583, R587): T3 Neon (`gemini-4-neon`, `t3_neon` checkout)**
Read `docs/RULEBOOK.md` by heading only, and `docs/RYANS_BAR.md` (R569) for look/listen reviews. Clear `#3222` hourly (`stale_work.yml` if >1h old). Facts live in issue bodies, not chat.

**Phase 2 files (`C:\Users\rcbai\Downloads\voidsworn_test\board\`):**
- `gameplay_audit_4049_decision_deck_2026-12-16.md` (Ryan approved **1A, 2A, 3A, 4A, 5A**)
- `roadmap_master_2026-12-16.md` (conflict-free lane plan, Waves 1B to 4)
- `bot_matrix_6fac_baseline_2026-12-16.txt` (120-run 6-faction baseline, seed 1: Overall 33.3%, Std 43.3%, Vet 23.3%)
- **PC Helper:** `mcp:launch:25a94041064607d2ca9d363ce19590e9a7220c1109877b7bc4a229035718c701` (`C:` ~158 GiB free; 42 GiB disk / 8 GiB RAM floors; RULEBOOK 3.3 cleanup stands).

**3-Model Hybrid Policy (Ryan approved Dec 16)**
Every major package runs **Opus 5.5** (`claudeAgent/claude-opus-5-5`, `xhigh`) + **Astra 6.3** (`codex/gpt-6.3-astra`, `xhigh`) + **Neon** (`antigravity/gemini-4-neon`, `xhigh`): 3 blind arms (`work/issue-<N>-*-partial`, no PR/merge/GPU) -> Board synthesis PR (`neon/issue-<N>`) -> fresh cross-model `CODE PASS` + 20/20 CI green -> GPU proof where visual/A/B -> Ryan sign-off on visual/balance/rename gates (R556 boards <= 720 px + 1:1 crops, zero em dashes, zero human-hour estimates).

**Landed in Phase 1 (Dec 16-17 -> `b46a99bbdd`)**
- **PR #4052** (`2bdcc906a`): `#4049` Pkg 5A bot matrix + text playtest harness.
- **PR #4053** (`47be28806`, `#4051` closed): Cold-Load Pass 4 (Order 20: -9.71 s / -28.4% Battle 1, -20.2% Battle 2, 19.1x faster 2nd-launch `world finish`, -324 MB RAM).
- **PR #4055** (`6d28bac69`, `#4030`/`#3973` + 5 stacked PRs closed): Wave 2 UI Clarity R3.
- **PR #4056** (`c3a8cb653`): `#4049` Pkg 1A 3-way hybrid (6 bugs, dead offers, Option A name guard, `medals.json`, 1-click `buyFitMod`, Chorus `Credits 0` hide, combat clarity).
- **PR #4050** (`e48c7f488`, `#4048` closed): Glasswrights blown-glass wounds R3 (double-wall fix + hull value match; Order 18C PASS).
- **PR #4057** (`b46a99bbd`, `#4054` closed): Wave 2 UI Craft Polish 3-way hybrid (all 11 Bucket A bugs + 7 Bucket B polish groups + Glasswrights side-profile silhouettes; Order 21 PASS, 47/47 PNGs).

**Open PRs (1):** **PR #3092** (trim pilot) **HOLD** until after `#3804`/playtest (`#3065` blocked).

**Phase 2 Queue (Conflict-Free Order)**
1. **CI Flake Fix:** Deterministic clock freeze in `godot/world/test/nebula_storm_3129_check.gd` (shard-4 shimmer flake).
2. **`#4049` Pkg 2A (3-Way Hybrid, serial):** Click fatigue & layer merges (`Class tracks -> Mk`, behavior-only perks + 1-screen promotions, cut `boon decline`, auto-collect cash/biomass salvage, merge repair stops + replace Jump-0 heals, single mastery bar, trim Legacy).
3. **`#4043` Decimate Tool PR (parallel, zero overlap):** Synthesize `work/issue-4043-*` (`4f525e0ff` 240k `I15_11` + inside-texture dedup tool); never touch live `build\godot\`.
4. **`#4049` Pkg 3A (Options Pack first, R377, serial after 2A):** Difficulty & objective fixes + 6-faction A/B vs baseline -> **Ryan sign-off**.
5. **`#4049` Pkg 4A (serial after 3A):** Core offer pools, Aspect-to-Core pairing, Chorus `Eat a Core` mutations, relic/doctrine rewrites, Hunter payoffs.
6. **Wave 3 Option B Internal Rename (quiet tree):** `nemesis -> hunter` AND faction IDs with save-migration shim (confirm `build\godot\assets\ships` prefix plan with Ryan first).
7. **Wave 4 Playtest Build (Order 22):** Rebuild `build\godot\gen\` + export one fresh Desktop `.exe`.

**Guardrails:** Never `taskkill /IM`; isolate scratch `APPDATA`/`LOCALAPPDATA` (Godot 4.7.2 stable); never touch `.import`/live `build\godot\`; single-line `Rules change:` below `<!-- kept on refresh: notes and evidence below -->`; `has_meta(k)` before `get_meta(k)`; `gh api` REST only; commits `Refs #N`.
