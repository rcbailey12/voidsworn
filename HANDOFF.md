# Voidsworn: start page (the only required startup read)

## 0. Start here (main 6eda86131, Dec 19 2026 15:48 UTC)

**Board (R577, R583, R587): T3 Neon (`gemini-4-neon`, `t3_neon` checkout)**
Read `docs/RULEBOOK.md` by heading only, and `docs/RYANS_BAR.md` (R569) for look/listen reviews. Clear `#3222` hourly (`stale_work.yml` if >1h old). Facts live in issue bodies, not chat.

**Key PC assets and receipts (`C:\Users\rcbai\Downloads\voidsworn_test\`):**
- **Promoted `Voidsworn.exe` (`6eda86131`, Order 33 PASS, 0 errors):** `build\export\Voidsworn.exe` (SHA-256 `d34d36f3...b0562`), `Voidsworn.pck` (`8,229,813,601` bytes, SHA-256 `1d92668f...a51fbd`, `build_info.json` + `picture_font.json` packed). Includes **F9 Playtest Note Box (`#4121`) + `H7_23` Frigate (`#4103`) + `H8_23` Destroyer (`#4103`) + all Waves 4 to 6 perf/keybind work + `#4118` HUD icon fix**. Ryan's real `battle_opts.json` and `board_look.cfg` unchanged.
- **Playtest notes folder (`#4121`):** `C:\Users\rcbai\Downloads\voidsworn_test\playtest_notes\` (`LATEST_SESSION.txt`, `notes.md`, `note_NNN.json`, `note_NNN.png`). Press `F9` on any screen to capture clean screenshot + live context + tags (`Ctrl+Enter` save, `Esc` cancel).
- **RTX 5080 perf & visual receipts:** `first10min_3878\out_20261219_041529_31269` (`PASS`, 0 errors); `perf1542r3\out_20261219_054608_16262` (cold `s25` `51.82s -> 8.83s`, hitch `7,404ms -> 433ms` `COVER PASS`; `title` `9.09s -> 4.69s`; warm `b1` `10.53s -> 3.95s`); `perf20ship\out_20261219_055000_17020` (24-unit intact `7.45ms` p50, 6-hero breach `5.84s`, wounded `10.43ms`, volleys+4 deaths `48.58ms` p99, `77/78` shader bank hits, 0 late shaders); `look_bench\sheets\c24b868f_06c22f05_238aac54_vs_m4103_h7fix_06c22f05_238aac54` (`H7_23` Frigate approved).
- **PC Helper:** `mcp:launch:25a94041064607d2ca9d363ce19590e9a7220c1109877b7bc4a229035718c701` (switched to **Neon `medium`** per Ryan Dec 19; `C:` `385.6 GiB` free; `tools_live` at `d2337ff0a5ac`; 42 GiB disk / 8 GiB RAM floors; RULEBOOK 3.3 stands).

**Model Quota & Mandatory 2-Model Cross-Review Policy (Ryan Dec 18-19 2026)**
- **Neon (`gemini-4-neon`, `xhigh`)** does all coding; **Neon (`medium`)** runs PC Helper. **Astra 6.3 (`gpt-6.3-astra`, `medium`)** is strictly for focused QA code reviews (plain QA phrasing). **Opus 5.5 (`claude-opus-5-5`, `high`)** does blind code reviews.
- **Mandatory 2-model blind cross-review:** every PR must get independent `CODE PASS` from **BOTH** other models on verified live head plus green `All checks` before squash-merge. Put `<!-- kept on refresh: notes and evidence below -->` on line 1 of PR bodies. Never run `git sparse-checkout` inside `t3_neon`.

**Landed Overnight + Dec 19 Morning (`4f7ec8a48 -> 6eda86131`, 14 PRs merged, 17 issues closed)**
- **Waves 4 to 6 (10 PRs):** PR #4102 (`#3504`), PR #4104 (`#4101`, `#3398`), PR #4105 (`#1454` key rebinding), PR #4114 (`#4103` `H8..H10`), PR #4111 (`#4107` planet bakes), PR #4113 (`#4106` FX atlas stock), PR #4112 (`#4108` offline V4 ships), PR #4115 (`#4110`, `#3221` breach LOD + plates), PR #4116 (`#4109` VFX batching + off-thread pilot scrap), PR #4117 (`#1542` 184-shader Vulkan bank + scrap deadlock fix). Also `#3517` closed.
- **Morning PRs (4 PRs):** PR #4119 (`#4118` packaged `.pck` H5 SVG fix), PR #4120 (`#4103` `H7_23` Frigate jagged open-bay tear), PR #4123 (`#4121` F9 Playtest Note Box with non-fatal Provenance PNG + pause-safe battle timers + `KEY_F9` reserved), PR #4124 (`#4103` `H8_23` Destroyer jagged open-bay tear + stepped-waist shoulder preservation). Ryan approved & closed `#3221`, `#1988`, `#3540`, `#2425`; `#1542` & `#4121` closed.

**Open PRs (1 held, 0 active):**
- **PR #3092 (`#3065` trim pilot):** **HOLD** until after Playtest (`#3065` blocked).

**Next Queue (Ready After Ryan's T3 Code Update & Playtest)**
1. **`#4122` (Approved 1A):** Extend ragged torn rim petals, blast bite, flung chunks, and straight-seam jagged breakout (`<0.025 L`) to remaining 4 metal factions' Frigates & Destroyers (`V14_23`/`V15_37`, `C13s_23`/`C14s_23`, `I14_23`/`I15_11`, `D9_23`/`D20_23`), then capture a 6-faction escort death sheet (+ `H8_23` visual sign-off to close `#4103`).
2. **`#4125` (Approved Unified 3-Model Godot 4.7.2 Cinema Visual Plan):** Start with Wave A 1-ship Meridian Cinema Pilot (`H9_23`/`H10_23`: Blender Cycles beauty reference vs Wave A lighting/specular/darker nebula/R554 post-FX/SSIL/hot fractures in Godot 4.7.2, ~3 to 4 ms steady GPU cap), followed by Waves B (`#3065` + scale lights) and C (beam lights + 6-way lit smoke + refractive shields + `#3077`).
3. **Waiting on Ryan's playtest / listen / design call:** `#4103` (`H8_23` visual check), `#3549` (battle audio mix), `#3525` (Lyria vs ElevenLabs music), `#1941` (economy spike), `#3820` (Eclipse E11/E12), held R554 track (`#3065`, `#3068`, `#3077`, `#3245`). Standing trackers: `#256`, `#906`, `#3222`, `#3865`, `#3978`.

**Guardrails:** Never `taskkill /IM`; isolate scratch `APPDATA`/`LOCALAPPDATA` (Godot 4.7.2 stable); never touch `.import`/live `build\godot\`; inside `Voidsworn.pck` use `ResourceLoader.exists(..., "Texture2D")` instead of `FileAccess.file_exists()` for imported textures; single-line `Rules change:` below `<!-- kept on refresh: notes and evidence below -->`; `has_meta(k)` before `get_meta(k)`; `gh api` REST only; commits `Refs #N`; zero em/en dashes; zero human-hour estimates.
