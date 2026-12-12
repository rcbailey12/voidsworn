# Voidsworn: start page (the only required startup read)

## 0. Start here (main 51117ca774, Dec 12 2026)

**Board and lanes (R577, effective Dec 12 6:00 PM CT reset)**
Claude (Fable or Opus) resumes Board ownership from Neon (Gemini 4). Opus and Codex Astra (`gpt-6.3-astra`, R573) run worker builds, and Neon reviews and supports on top for visuals, audio, feel and second-opinion audits.
Full cross-family review is restored (R501, R532; R563 and R574 superseded by R577): nobody reviews their own work, and Codex Astra builds are audited by Claude/Opus or Neon, never by Astra alone.
Use medium effort by default, high for complex builds and audits. Check latest head, approval and green All checks before merging. Read only the relevant sections of `docs/RULEBOOK.md`, `.claude/rules/pc-harness.md` and `docs/playbooks/pc.md`. See `contrib/opus/LOOP.md` for seats and `docs/RYANS_BAR.md` for visual, sound and feel checks.

**Completed since Dec 11 (`bee3db9bca..51117ca774`, 51 PRs merged)**
All Dec 11 audit and look blockers landed: W2 weapons (`#3663`), destruction proxy (`#3670`), warm battle stage (`#3506`), 6-faction interiors (`#3682`), V3 cold debris (`#3676`), sculpted Nebula/Ion Storm (`#3675`/`#3716`/`#3718`), 6 authored map shipyards (`#3693`/`#3720`), Colab bulk-bake toolkit (`#3688`/`#3709`/`#3721`), parallel Standing CI (`#3695`), pre-setup disk reservation (`#3696`), export freshness and `rem PC_GPU_QUEUE=staged` overnight gate (`#3734`/`#3741`), Tier 1/2 gameplay, campaign, audio, core loop and UI polish (`#3729`/`#3731`/`#3732`/`#3735`/`#3736`/`#3742`/`#3743`/`#3744`/`#3745`), and full IP originality plus space-first naming (`#3747`, R575).

**Active right now (verify live status first)**
- Balance Option 1 (`#3748`, R576): Codex Astra building modern roguelite curve, outlier fixes and torpedo `evMult` sync. Audit with Claude/Opus or Neon (different model), verify before/after `balance_sim.gd` deltas, then merge.
- PC GPU queue (`Downloads\voidsworn_test\queue`, C: ~110 GB free, `tools_live` `3122afb54287`): running `q_spot_H4_11_150ec728_1212.bat` (Iron Mandate 4096) and `q_spot_station_v2_shots_150ec728_1212.bat` (Orbital Station V2 captures, T2 + Outpost bakes passed 0 faults); queued `q_spot_B20_11_150ec728_1212.bat` (Chorus C13 V3 trim + `#1988` torpedo bore), `q_ui_tier12_shots_51117ca7_1212.bat` (1080p Tier 1/2 UI shots), and `q_gpu3055_main_150ec728_1212.bat` (solo `OPUS3055_EXE`, waits on `DISK_HOLD` 154 GB gate until staged slots finish).
- Keep at least 42 GB free on C: (30 GiB floor + 12 GiB warm-slot) and 8 GB RAM after each start; outside janitor auto-rules (RULEBOOK 3.3), deletion needs Ryan's yes. Never pull a queued `.bat`.

**Ryan's sign-offs and remaining pre-playtest path**
- **H9E Spineguard Vanguard (`H9_23`, `#3122`/`#3219`):** Ryan signed off Dec 12 (`3ea08265` 4096 renders + 1:1 hardpoints verified).
- Show Ryan the finished spot-check sheets (`H4_11`, Orbital Station V2, `B20_11`) and `ui_tier12_shots` after inspecting every PNG first (R556, <= 720 px + 1:1 close crops).
- After spot-check sign-offs: run `#3245` Colab Pro A100 bulk-bake in regular Windows Chrome (not T3 preview; inputs staged at `Downloads\voidsworn_inputs`), verify via `tools/colab/SYNC_FROM_DRIVE_CHECK.bat` `--strict`, publish fleet + Station V2 into `build\godot` + `#3219` H9E swap, run `#3540` 6-faction Battles 1 to 3 readability pass, export fresh Windows playtest (`tools/pc/jobs/g2_export.bat`), and hand to Ryan for `#3549` audio/feel playtest.

**Hard holds (do not build, merge, install or delete before playtest)**
- Never install/publish ships into `build\godot` until `#3245` finishes and Ryan signs off. Keep `C.playtest_default = true`.
- Post-playtest holds: `#1941`, `#3065`, `#3077`, `#1454`, `#1508`, `#1940`, `#3350`, `#3352`, `#3370`, PR `#3381`, `tools_live` `#3517`, PR `#2934` (`#2924` battle shipyard), `#3525` Lyria music, Tier 3 UI redesign, Eclipse `D22_23` bow polish. Keep `#1988`, `#3156`, `#3122`, `#3219`, `#3124`, `#3245`, `#1681`, `#2486`, `#2916`, `#3540`, `#3549` open until final publish and playtest.
