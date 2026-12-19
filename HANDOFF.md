# Voidsworn: start page (the only required startup read)

## 0. Start here (main 4f7ec8a48, Dec 19 2026 03:02 UTC)

**Board (R577, R583, R587): T3 Neon (`gemini-4-neon`, `t3_neon` checkout)**
Read `docs/RULEBOOK.md` by heading only, and `docs/RYANS_BAR.md` (R569) for look/listen reviews. Clear `#3222` hourly (`stale_work.yml` if >1h old). Facts live in issue bodies, not chat.

**Key board files (`C:\Users\rcbai\Downloads\voidsworn_test\board\`):**
- `order28_54cb278e7` (Stage 1 PC reclamation receipts: +488.67 GiB net recovered; `C:` **584.41 GiB free**; `42.45 GiB` staged in `C:\Users\rcbai\Downloads\voidsworn_test\to_gdrive\` for Ryan's Google Drive upload; 100% ship files and saves intact)
- `multiseed_post_4076_3e2bf3930` (Playtest 5 120-campaign 6-faction verification: 45.8% overall, 0 timeouts)
- **PC Helper:** `mcp:launch:25a94041064607d2ca9d363ce19590e9a7220c1109877b7bc4a229035718c701` (`C:` ~584.4 GiB free; `tools_live` at `b7c5bbce3b0e`; 42 GiB disk / 8 GiB RAM floors; RULEBOOK 3.3 stands).

**Model Quota & Mandatory 2-Model Cross-Review Policy (Ryan Dec 18 2026)**
- **Neon (`gemini-4-neon`)** does all heavy implementation/coding work. **Astra 6.3 (`gpt-6.3-astra`)** is reserved strictly for focused, quota-efficient code reviews (use plain QA phrasing to avoid false safety triggers). **Opus 5.5 (`claude-opus-5-5`)** does blind code reviews (resets Dec 19 6 PM CT).
- **Mandatory 2-model blind cross-review:** every PR must get independent `CODE PASS` from **BOTH** other models plus green `All checks` before merge. Put `<!-- kept on refresh: notes and evidence below -->` on line 1 of PR bodies. Never run `git sparse-checkout` inside `t3_neon`.

**Landed in Tech-Debt Modernization Waves 1 to 3 (Dec 18-19 -> `4f7ec8a48`, 9/9 PRs merged)**
- **Wave 1 (4/4):** PR #4087 (`#4083` CI selection/diagnostics/ANSI/UI-5/disk lint), PR #4088 (`#4085` 2.01 GiB/day janitor leak fix, bounded retention, `sparse_worktree`, `big_files`, `userdata_guard`), PR #4089 (`#4086` Godot 4.7.2 import nondeterminism solved + SHA-256 staged manifest restore), PR #4090 (`#4084` table parity, 75k `derive` sweep, `gdscript_scan`, retired dead synth/UI).
- **Wave 2 (2/2):** PR #4094 (`#4091` CI timings 1s spread, area dedup, blobless promisor fixes, `saved/check` 2x faster), PR #4095 (`#4092` permanent `saved-leftovers` quarantine fix, negative-refspec helper, `parity_campaign.bat`).
- **Wave 3 (3/3):** PR #4097 (`#4093` `battle.gd` -744 LOC, pure `hud_model.gd`, `words.gd`, `BattleAPI` forecast, `battle_capture.gd`, `_R()` race fix), PR #4098 (`#4096` battle cold load -25.3% / -5.28s, `#3081` shader unlock recipe proven, `Voidsworn.pck` -66.4 MiB + 1,215-file reachability closure), PR #4100 (`#4099` disjoint 16-table `campaign_tables.json` overlay 34.9 KB, unified `godot/rules/derive.gd` with 0 int-float exceptions, 380/380 battles + 30/30 campaigns + 223/223 Hunter 0 diffs, Wave 1-3 follow-ups).
- **Backlog Audit (Dec 18):** 28 finished/superseded/closed issues retired (`52 -> 25` live open issues); Playtest 5 Meridian death-cut bug filed as `#4103`.

**Open PRs (4, all `mergeable: true` on `4f7ec8a48`):**
- **PR #4102 (`#3504`, `work/issue-3504-r2`, `5b7ea67a9`):** Wave 4C paired lazy ship snapshot. Opus 5.5 R1 `CODE PASS`; Astra 6.3 R1 `FIX FIRST` (2 items: hash `.glb.import` sidecars at `opus_job_head.ps1:4826,4922`, add `$sourceFile` to pre-existing/exclusive guard at `:4802`). Needs Neon R2 fix + R2 sign-off.
- **PR #4104 (`#4101` + `#3398` + `#3081`, `neon/issue-4101`, `199c937c3`):** Wave 4A Vulkan `.gdshader`/`.tres` pre-bake (122 `.vulkan.cache` blobs / 11.30 MiB baked), warm `g2_export` imports, `-212 MiB` `gen/hulls/*` trim. All 5 Godot CI shards green. Opus R1 + Astra R1 `FIX FIRST` (3 items: drop stale `render/board.gd` row at `source_text_4084_tests.js:49`, make `playtest_export.bat:68` read-only so donor timestamp is untouched, harden corrupt-seed fallback/validation at `shared_godot_import.ps1:322,362`). Needs Neon R2 fix + R2 sign-off.
- **PR #4105 (`#1454` KEY-1, `neon/issue-1454`, `623e49127`):** Wave 4B real mouse-and-keyboard key rebinding (33 actions, Tier 3 drawer, colorblind dropped per Ryan). Live CI already green (`15` passed, `0` failed). Needs Opus 5.5 + focused Astra 6.3 blind R1 reviews.
- **PR #3092 (`#3065` trim pilot):** **HOLD** until after Playtest (`#3065` blocked).

**Active Queue (Next Actions for New Board Thread)**
1. **Finish & merge Wave 4 PRs (`#4102`, `#4104`, `#4105`):** Dispatch Neon R2 fixes on `#4102` and `#4104`, dispatch Opus 5.5 + focused Astra 6.3 blind R1 reviews on `#4105`, iterate to dual-model `CODE PASS` + green `All checks`, merge all 3, and close `#3504`, `#4101`, `#3398`, `#1454`.
2. **PC Helper Order 29 (right after Wave 4 merges):** Refresh `tools_live` to final `main` (closing `#3517` waiter daemon cutover), run safe Stage 2 local `t3_neon` negative-refspec (`^refs/heads/board/*`) + compaction (leaving mirrors/remote untouched), warm `t3_neon`'s local Godot import cache if needed, then run a clean **Playtest desktop export (`Voidsworn.exe`)** (`51/51` shipcheck, `--check-export OK`, `2/2` bot smoke runs, verifying warm import speed + Vulkan `.vulkan.cache` blobs + slimmer PCK) followed by `FIRST10MIN_3878.bat`.
3. **Next Backlog Priorities (Ryan Dec 18 calls):** Diagnose & fix **`#4103`** (Meridian death splits too clean with solid flat insides vs Sunward); `#1988` (3-faction destroyer torpedo fire proof); `#3525` Part 2 side-by-side **Lyria 4 vs ElevenLabs** music comparison; `#3549` Ryan live mix listen; `#3540` Run 2 6-faction readability; `#3820` post-playtest Eclipse E11/E12 aprons; `#1941` optional Hullbreakers salvage/scrap only; perf/destruction (`#2425`, `#3065`, `#3068`, `#3077`, `#3221`, `#1542` check after `#4101`).

**Guardrails:** Never `taskkill /IM`; isolate scratch `APPDATA`/`LOCALAPPDATA` (Godot 4.7.2 stable); never touch `.import`/live `build\godot\`; single-line `Rules change:` below `<!-- kept on refresh: notes and evidence below -->`; `has_meta(k)` before `get_meta(k)`; `gh api` REST only; commits `Refs #N`; zero em/en dashes; zero human-hour estimates.
