# Voidsworn: start page (the only required startup read)

## 0. Start here (main 3973ae864d, Dec 18 2026 16:59 UTC)

**Board (R577, R583, R587): T3 Neon (`gemini-4-neon`, `t3_neon` checkout)**
Read `docs/RULEBOOK.md` by heading only, and `docs/RYANS_BAR.md` (R569) for look/listen reviews. Clear `#3222` hourly (`stale_work.yml` if >1h old). Facts live in issue bodies, not chat.

**Key board files (`C:\Users\rcbai\Downloads\voidsworn_test\board\`):**
- `multiseed_post_4076_3e2bf3930` (Playtest 5 120-campaign 6-faction verification on `3e2bf3930`, seeds 2-11, `PERSONA=tactician`, 0 timeouts, 0 errors: Overall 45.8%, Std 52%, Vet 40%; Sunward 50%, Hullbreakers 50%, Glasswrights 40%, Meridian 40%, Eclipse 50%, Chorus 45%)
- `wave3_rename_blueprint.md` (both Wave 3.1 `#4069` and Wave 3.2 `#4070` landed with zero ship-cache rebuild)
- `gameplay_audit_4049_decision_deck_2026-12-16.md` and `roadmap_master_2026-12-16.md` (`#4049` closed)
- **PC Helper:** `mcp:launch:25a94041064607d2ca9d363ce19590e9a7220c1109877b7bc4a229035718c701` (`C:` ~115.4 GiB free; 42 GiB disk / 8 GiB RAM floors; RULEBOOK 3.3 cleanup stands).

**3-Model Hybrid Policy (Ryan approved Dec 16 and Dec 18)**
Major gameplay, UX, and balance jobs run blind competing arms (**Opus 5.5** `claudeAgent/claude-opus-5-5` `xhigh` + **Astra 6.3** `codex/gpt-6.3-astra` `xhigh`, plus independent **Neon** `antigravity/gemini-4-neon` `xhigh` for major UI/UX passes) on `work/issue-<N>-*-partial` -> Board hybrid PR (`neon/issue-<N>`) -> fresh cross-model `CODE PASS` + 20/20 CI green -> GPU proof where visual/A/B -> Ryan sign-off on visual/balance/rename gates (R556 boards <= 720 px + 1:1 crops, zero em dashes, zero human-hour estimates).

**Landed in Phase 3 (Dec 17-18 -> `3973ae864d`, Playtest 5 candidate)**
- **PR #4067** (`77107ef82`, Refs `#3549`): Wave H/I audio wiring & mix audit + 3 `sfx.gd` fixes + 120-file disk gate (`#3549` open for Ryan live mix listen).
- **PR #4068** (`47c78b0e8`, `#3765` closed): Remaining 5-admiral balance polish + Mastery I.
- **PR #4071** (`75e39e6d6`, `#3926` closed): Glasswright 4096 mosaic leading specks fix strictly in `tools/blender/kits/ithar/` + Order 25B RTX 5080 proof + Ryan visual sign-off.
- **PR #4074** (`b8609db20`, Refs `#3525`): Wired Ryan's ElevenLabs Take A title theme (`title_hollow_sun_3525.ogg`, -21.0 LUFS) + all 6 Faction Desk ElevenLabs previews (`#3525` open for Part 2 Lyria stems).
- **PR #4072** (`4ab8d160c`, `#4069` closed) + **PR #4080** (`77a6ae859`, `#4070` closed): Wave 3.1 (`nemesis -> hunter`, atomic per-path `SaveRename`, R589) and Wave 3.2 (five internal faction IDs `sunward/hullbreakers/glasswrights/eclipse/meridian` + `FactionIds` bridge + R590, 0 non-rename diffs across all saved results, `GEN_VERSION := 3` warm).
- **PR #4078** (`1f42172b4`, `#4075` closed): Godot-native `.agents/skills/voidsworn-ui-craft/SKILL.md` synced to `.claude/skills/`.
- **PR #4079** (`5726a4e1c`, `#4073` closed): 2-way hybrid battle planning fire UX overhaul (Target Card ember Fire button, optional called-shot cue, 2nd-click fire, exact verbs, armed-weapon prompt).
- **PR #4081** (`3e2bf3930`, `#4076` closed): 2-way hybrid Chorus and Eclipse economy and admiral balance pass + `sim_personas.gd` `hullRegen` fix (all 6 factions verified `40%-50%` across 120 campaigns, 0 timeouts).
- **PR #4082** (`3973ae864`, `#4077` closed): 3-way hybrid (Opus + Astra + Neon) Pre-Playtest-5 UI craft cleanup pass across all 6 screens (`T3.recess` debrief bench cards, `t3_kit.gd` sizing/tween/value fixes, `Kit.drawer` detents, Reduce Motion/Flashing on Campaign Map, Shipyard keyboard inspection/wrapping, exact salvage & modal verbs, ship-scoped Fire guard, Cancel-with-overlay separation) + `#3878` Seed 578 strict acceptance route and parameterized `first10min_3878.ps1`.

**Open PRs (1):** **PR #3092** (trim pilot) **HOLD** until after `#3804`/playtest (`#3065` blocked).

**Active Queue**
1. **Playtest 5 Desktop `.exe` Export (Order 26, active):** `tools\pc\jobs\playtest_export.bat` on final Playtest 5 `main` pin -> `build\export\Voidsworn.exe`.
2. **Principal-Engineer Technical Debt Audit (HELD until Order 26 PASSES):** Report-only 3-model blind audit (Neon, Opus 5.5, Astra 6.3) on the exact pinned Playtest 5 `main` SHA.
3. **Human / External Follow-Ups:** Ryan live playtest & mix listen (`#3549`), `#3525` Part 2 Lyria stems, `#3804` Colab ship publish.

**Guardrails:** Never `taskkill /IM`; isolate scratch `APPDATA`/`LOCALAPPDATA` (Godot 4.7.2 stable); never touch `.import`/live `build\godot\`; single-line `Rules change:` below `<!-- kept on refresh: notes and evidence below -->`; `has_meta(k)` before `get_meta(k)`; `gh api` REST only; commits `Refs #N`.
