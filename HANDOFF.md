# Voidsworn: start page (the only required startup read)

## 0. Start here (main 06c22f057, Dec 19 2026 13:28 UTC)

**Board (R577, R583, R587): T3 Neon (`gemini-4-neon`, `t3_neon` checkout)**
Read `docs/RULEBOOK.md` by heading only, and `docs/RYANS_BAR.md` (R569) for look/listen reviews. Clear `#3222` hourly (`stale_work.yml` if >1h old). Facts live in issue bodies, not chat.

**Key PC assets and receipts (`C:\Users\rcbai\Downloads\voidsworn_test\`):**
- **Promoted `Voidsworn.exe` (`c24b868f`, Order 31A PASS, 0 errors):** `build\export\Voidsworn.exe` (SHA-256 `d34d36f3...b0562`), `Voidsworn.pck` (`8,229,767,195` bytes, SHA-256 `985e5005...a1dee`). Includes all Waves 4 to 6 perf/keybind work + `#4118` packaged HUD icon fix (pre-`06c22f05` `H7_23` Frigate tweak). Ryan's real `battle_opts.json` and `board_look.cfg` unchanged.
- **RTX 5080 perf & smoke receipts:** `first10min_3878\out_20261219_041529_31269` (`PASS`, 0 errors/warnings); `perf1542r3\out_20261219_054608_16262` (cold `s25` `51.82s -> 8.83s`, hitch `7,404ms -> 433ms` `COVER PASS`; `title` `9.09s -> 4.69s`; warm `b1` `10.53s -> 3.95s`); `perf20ship\out_20261219_055000_17020` (24-unit intact `7.45ms` p50, 0 `>33ms`; 6-hero breach settle `17.77s -> 5.84s`; wounded steady `15.42ms -> 10.43ms`; heavy volleys+4 deaths `80.11ms -> 48.58ms` p99; `77/78` shader bank hits, 0 late shaders).
- **Visual proof sheets:** `look_bench\sheets\fdb5801e_1b881a95_cf92114f_vs_r3540_post5d6c_1b881a95_cf92114f` (6-faction post-Wave-5D/6C parity, mean diff `0.487`, max `0.601`, `#3540` closed); `look_bench\sheets\c24b868f_06c22f05_238aac54_vs_m4103_h7fix_06c22f05_238aac54` (`#4103` `H7_23` Frigate before/after, `0.000` diff on `H8..H10`/`V15`, waiting on Ryan).
- **PC Helper:** `mcp:launch:25a94041064607d2ca9d363ce19590e9a7220c1109877b7bc4a229035718c701` (switched to **Neon `medium`** per Ryan Dec 19 to preserve Astra quota; `C:` `409.6 GiB` free; `tools_live` at `d2337ff0a5ac`; 42 GiB disk / 8 GiB RAM floors; RULEBOOK 3.3 stands).

**Model Quota & Mandatory 2-Model Cross-Review Policy (Ryan Dec 18-19 2026)**
- **Neon (`gemini-4-neon`, `xhigh`)** does all coding; **Neon (`medium`)** runs PC Helper. **Astra 6.3 (`gpt-6.3-astra`, `medium`)** is strictly for focused QA code reviews (plain QA phrasing). **Opus 5.5 (`claude-opus-5-5`, `high`)** does blind code reviews.
- **Mandatory 2-model blind cross-review:** every PR must get independent `CODE PASS` from **BOTH** other models on verified live head plus green `All checks` before squash-merge. Put `<!-- kept on refresh: notes and evidence below -->` on line 1 of PR bodies. Never run `git sparse-checkout` inside `t3_neon`.

**Landed Overnight + Dec 19 Morning (`4f7ec8a48 -> 06c22f057`, 12 PRs merged, 16 issues closed)**
- **Wave 4 (3/3):** PR #4102 (`#3504` paired lazy ship snapshot), PR #4104 (`#4101`, `#3398` Vulkan `.gdshader`/`.tres` pre-bake, warm `g2_export`, `-212 MiB` trim), PR #4105 (`#1454` KEY-1 mouse+keyboard rebinding, 33 actions). Also `#3517` waiter daemon cutover closed.
- **Wave 5 (4/4):** PR #4114 (`#4103` Meridian `H8_23`/`H9_23`/`H10_23` deaths), PR #4111 (`#4107` async off-thread planet bakes + `.bake` cache, `3ms` vs `12.4s`), PR #4113 (`#4106` bounded session FX atlas stock), PR #4112 (`#4108` offline V4 ship pipeline).
- **Wave 6 (3/3):** PR #4115 (`#4110`, `#3221` breach LOD preservation + dirty HUD plates), PR #4116 (`#4109` GPU-instanced combat VFX + off-thread pilot scrap), PR #4117 (`#1542` 184-shader Vulkan bank + zero-readback hulks + retired `lw_*` + scrap deadlock fix).
- **Morning fixes & visual sign-offs:** PR #4119 (`#4118` packaged `.pck` H5 SVG `ResourceLoader` hotfix), PR #4120 (`#4103` `H7_23` Meridian Frigate jagged open-bay tear + clean lance recut). Ryan visually approved and closed `#3221`, `#1988`, `#3540`, and retired `#2425`. `#1542` closed with full RTX 5080 proof.

**Open PRs (1 held, 0 active):**
- **PR #3092 (`#3065` trim pilot):** **HOLD** until after Playtest (`#3065` blocked).

**Remaining Open Backlog (14 issues, zero autonomous engineering work pending)**
1. **Awaiting Ryan's visual sign-off now:** `#4103` (`H7_23` Meridian Frigate Order 32 sheet ready; once approved, close `#4103` and optionally run one warm `Voidsworn.exe` export to include `06c22f05`).
2. **Waiting on Ryan's playtest / listen / design call:** `#3549` (live battle audio + 6-faction engine mix listen), `#3525` (Lyria vs ElevenLabs music stems), `#1941` (per-faction economy spike), `#3820` (post-playtest Eclipse E11/E12 aprons).
3. **Held R554 ship-surface / rebake track (blocked until after playtest):** `#3065`, `#3068`, `#3077`, `#3245`.
4. **Permanent standing trackers:** `#256`, `#906`, `#3222`, `#3865`, `#3978`.

**Guardrails:** Never `taskkill /IM`; isolate scratch `APPDATA`/`LOCALAPPDATA` (Godot 4.7.2 stable); never touch `.import`/live `build\godot\`; inside `Voidsworn.pck` use `ResourceLoader.exists(..., "Texture2D")` instead of `FileAccess.file_exists()` for imported textures; single-line `Rules change:` below `<!-- kept on refresh: notes and evidence below -->`; `has_meta(k)` before `get_meta(k)`; `gh api` REST only; commits `Refs #N`; zero em/en dashes; zero human-hour estimates.
