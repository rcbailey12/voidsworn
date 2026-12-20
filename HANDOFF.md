# Voidsworn: start page (the only required startup read)

## 0. Start here (main 0b83c5548, Dec 20 2026 02:54 UTC)

**Board (R577, R583, R587): T3 Neon (`gemini-4-neon`, `t3_neon` checkout)**
Read `docs/RULEBOOK.md` by heading only, and `docs/RYANS_BAR.md` (R569) for look/listen reviews. Clear `#3222` hourly (`stale_work.yml` if >1h old). Facts live in issue bodies, not chat.

**Key PC assets and receipts (`C:\Users\rcbai\Downloads\voidsworn_test\`):**
- **Previous promoted `Voidsworn.exe` (`6eda86131`, Order 33 PASS):** `build\export\Voidsworn.exe` (Ryan skipped standalone Exports 1, 2, and 3 on Dec 19 to power straight through Phases 2 to 5 while keeping EVERY visual picture gate and audio listen gate!).
- **Phase 2A RTX 5080 Visual Gate (`#4125` / PR `#4147`, Ryan approved Arm D):** `captures\phase2a_4147_pilot\` (`sheet_pilot_H9_23_c60_c26.png`, `sheet_pilot_H10_23_c60_c26.png`, `sheet_pilot_c170_battle.png`, `sheet_factions_before_vs_waveA.png`, plus 12 native `c26` close crops). Note: run a 1-time V4 in-place upgrade on the 5 Meridian hulls (`H7_23`, `H8_23`, `H9_23`, `H10_23`, `H4_11`) in `build\godot\gen` during the next PC ship-sync step so installed Meridian `.scn` files carry the BC7-pooled Arm D textures live (`2.2 ms` load).
- **Phase 2D RTX 5080 Visual Gate (`#4149` / PR `#4152`, Ryan approved):** `captures\phase2d_4152_shields\` (`sheet_4factions_hit_c170.png`, `sheet_4factions_break_c170.png`, `sheet_4factions_hit_c26.png`, `sheet_4factions_break_c26.png`, `sheet_H9_23_ion_beam_refract.png`, plus 9 native `c26` close crops). Real-GPU Forward+ `shield_phase2d_check.gd`: PASS (`0.00-0.01%` off-cell pixels, `0.0 ms` release spread).
- **Batch 2 Paired R576 Balance Receipt (`#4148` / PR `#4151`, 480 full campaigns):** `board\bal4148_20261219\compare_trials.txt` (`240` matched pairs, `0` crashes, Std `29.2% -> 25.0%`, Vet `12.5% -> 11.7%`, Hullbreakers `10%->10%` Std / `5%->5%` Vet, faction spread narrowed `40pp->25pp` Std & `25pp->20pp` Vet, concessions `14->6`).
- **Playtest notes folder (`#4121`):** `C:\Users\rcbai\Downloads\voidsworn_test\playtest_notes\` (`F9` captures screenshot + context).
- **PC Helper:** `mcp:launch:25a94041064607d2ca9d363ce19590e9a7220c1109877b7bc4a229035718c701` (Neon `medium`; `C:` `261.4 GiB` free; `tools_live` at `2d69965ad213`; 42 GiB disk / 8 GiB RAM floors; RULEBOOK 3.3 stands; Ryan's `battle_opts.json` and `board_look.cfg` unchanged).

**Steady-State Model Cadence & Mandatory 2-Model Cross-Review Policy (Ryan Dec 19 2026)**
- Both Claude (`claude-opus-5-5`) and Codex (`gpt-6.3-astra`) reset cleanly; Neon (`gemini-4-neon`) stays on pace.
- **Board Chair:** T3 Neon (`gemini-4-neon`). **PC Helper:** Neon (`medium`).
- **Builders:** **Opus 5.5 (`high`)** as primary builder; **hybrid builds across Opus + Astra + Neon** on key user-facing systems (graphics, FX, UI, audio).
- **Mandatory 2-model blind cross-review:** every PR must get independent `CODE PASS` from **BOTH** non-author models pinned to verified live head (`gh api` + `git ls-remote`) plus green `All checks` before squash-merge. Reviewers use `git -c core.autocrlf=false archive`, warm cache `C:\Users\rcbai\.t3\worktrees\t3_neon\t3-9c87dd52-cf05944f0ce1747e\godot` (never `--import`), isolated `%TEMP%` profiles, and delete temp folders after.
- Put `<!-- kept on refresh: notes and evidence below -->` on line 1 of PR bodies (and `Rules change:` below it when saved results move). Never run `git sparse-checkout` inside `t3_neon`.

**Landed Dec 19 Afternoon/Evening (`6eda86131 -> 0b83c5548`, 15 PRs merged, all Phase 1 + Phase 2A/2B-A/2B-B/2C/2D + Phase 5A + Batch 1 & 2 + Audio PR B complete)**
- **Phase 1 (5/5 complete):** PR #4131 (`#3549` Audio Mix, open for live listen), PR #4130 (`#4127` FX Misses/AoE/Regen), PR #4132 (`#4128` Input FSM / Single Fire CTA / Merged HUD), PR #4133 (`#4126` Rules/Bosses/Flagship/7 Structured Events), PR #4140 (`#4129` CameraDirector / `t.y=0` Pivot Lock / 7 Events / 3 P0 Esc Fixes).
- **Phase 2A & 2D (both RTX 5080 visually approved by Ryan):** PR #4147 (`#4125` Cinema Wave A darker space, Eclipse `#362` floor, half-res SSIL, Cinema preset, Ryan-approved Arm D zero-stall BC7-pooled bake), PR #4152 (`#4149` + `#4125` 4-faction Blender-baked SDF shields, Artoo unfiltered mip-0 cell-ID fix, zero-rest-cost `blend_add` shield refraction). Both `#4125` and `#4149` closed.
- **Phase 2B-A/2B-B & Phase 2C (3/3 complete):** PR #4138 (`#4137` `Y=0` floor / Filament Storm / Board Truth), PR #4139 (`#4136` Unified `DeadWreck` Matte PBR / Broken `HoleHulk` / Map3D Rim Fix), PR #4142 (`#4135` 6-Faction Multi-Seam Deaths + `seam_heat` + `#4122` escorts + dissolve), PR #4141 (`#4134` 6-Faction Organic Hull Wounds + rim winding + `-24.6%` Meridian worker perf).
- **Phase 5A, Legibility Batches 1-2 & Audio PR B:** PR #4144 (`#4143` Tracked 24-Ship Perf Harness), PR #4146 (`#4145` Batch 1: 9 False UI/Tooltip Readouts + Onboarding PR 1), PR #4150 (`#3525` Part 2 Audio PR B Music State Machine + `music_loudness.js`), PR #4151 (`#4148` Batch 2: Full Boarding & Crew Removal, C1-C6 cuts, Brace PD, `+1` Speed Bake, P0 Sunward Resale Cap).

**Open PRs (1 held, 0 active):**
- **PR #3092 (`#3065` trim pilot):** **HOLD** until after Playtest (`#3065` blocked).

**Next Unified Roadmap Queue (`#3978`, Master Roadmap & Hybrid Specs in prior Board artifact dir)**
1. **Wave 3A (Immediate Next Parallel Batch):**
   - **Audio PR A:** Procedural weapon-shot synth upgrade, low-hull alarms, UI foley, dynamic combat mix layers (paired with `#3549` live listen gate).
   - **Phase 2B-C / 2B-D:** Remaining FX polish (2B-C weapon beam/ordnance/hit-weight sync + 6-way lit smoke/debris; 2B-D `#4122` + `#4103` `H8_23` 6-faction escort/death RTX 5080 visual gate).
   - **Phase 5B (Baseline 24-Ship RTX 5080 Perf Run):** Run `tools\pc\jobs\perf_24ship_5a.bat` on PC Helper (`0b83c5548`) to capture real 24-ship baseline numbers before Phase 5C-D optimization!
   - **Legibility Batch 3 + Onboarding PR 2-3:** Remaining combat log / forecast / HUD clarity + guided first-battle teaching polish.
2. **Wave 3B-4:** **Phase 3A-A/B/C** (Campaign UI / Shipyard / Map3D polish), **Phase 4A** (cam 26 hero look / scale lights + visual gate), **Phase 4B** (campaign pacing/events), **Phase 4C** (`LD-16`: Boss hardest fight in every sector + S3 elite budget ease + Glasswright S2 cullet sim trial, proven in paired R576 sims), **Battle AI-1..5**, **Phase 5C-F** (perf optimizations + final RTX 5080 gate), **Audio `#3525` Part 3** (Lyria 3.5 takes + live listen gate).
3. **Open Visual / Listen / Long-Term Trackers:** `#4103` (`H8_23` look check), `#4122` (escort look check), `#3549` (battle audio listen), `#3525` (Lyria music takes), `#1941` (Hullbreaker optional scrap twist), `#3820`, held R554 (`#3065`, `#3068`, `#3077`, `#3245`), standing (`#256`, `#906`, `#3222`, `#3865`, `#3978`).

**Guardrails:** Never `taskkill /IM`; isolate scratch `APPDATA`/`LOCALAPPDATA` (Godot 4.7.2 stable); never touch `.import`/live `build\godot\`; inside `Voidsworn.pck` use `ResourceLoader.exists(..., "Texture2D")` instead of `FileAccess.file_exists()`; single-line `Rules change:` below `<!-- kept on refresh: notes and evidence below -->`; `has_meta(k)` before `get_meta(k)`; `gh api` REST only; commits `Refs #N`; zero em/en dashes; zero human-hour estimates.
