# Voidsworn: start page (the only required startup read)

## 0. Start here (main 1eb2ed13ab, Dec 13 2026 01:30 UTC)

**Board and lanes (R577)**
Claude Board "Run the board Dec 13" (Opus 5.5, xhigh on Ryan's word) took over from Neon at Dec 13 01:11 UTC, with its own PC Remote Control session and PR subscriptions.
Opus and Codex Astra (`gpt-6.3-astra`, R573) run worker builds, and Neon reviews and supports on top for visuals, audio, feel and second-opinion audits.
Full cross-family review is restored (R501, R532): nobody reviews their own work, and Codex Astra builds are audited by Claude/Opus or Neon, never by Astra alone.
Read only the relevant sections of `docs/RULEBOOK.md`, `.claude/rules/pc-harness.md` and `docs/playbooks/pc.md`. See `contrib/opus/LOOP.md` for seats and `docs/RYANS_BAR.md` for visual, sound and feel checks.

**Active right now (verify live status first)**
- Balance Option 1 (`#3748`, R576): Codex Astra building on the PC on `neon/issue-3748-balance-modern-roguelite-curve` from `51117ca774` (started Dec 12 22:07 UTC). Claude audits the PR (different family), checks the before/after `balance_sim.gd` deltas against the issue's bands and Artoo's notes on the issue, then merges on green.
- Chorus C13 `B20_11` stage 7 (`#3752`, Opus cloud worker): the open seed-pocket torpedo point fails the 0.012 off-mesh check by 0.0006. The fix proves the open bore (rim, throat, face-swept clear path) instead of loosening the limit. Then a PC rerun of stage 7 plus look shots for Ryan.
- PC (C: ~117 GB free, `tools_live` `3122afb54287`): GPU queue idle; only `q_gpu3055_main_150ec728_1212.bat` (solo `OPUS3055_EXE`) is parked on `DISK_HOLD` (needs 154 GB). Never pull a queued `.bat`.
- Keep at least 42 GB free on C: (30 GiB floor + 12 GiB warm-slot) and 8 GB RAM after each start; outside janitor auto-rules (RULEBOOK 3.3), deletion needs Ryan's yes.

**Ryan's sign-offs (Dec 12; nothing installed to `build\godot` yet)**
- H9E Spineguard Vanguard (`H9_23`, `#3122`/`#3219`): `3ea08265` 4096 renders + 1:1 hardpoints. Bow ion trench alignment is post-playtest (`#3751`).
- Orbital Station V2 (`#3684`): T2 806,172 tris and neutral Outpost 197,988 tris, 0 faults (PC `spot_station_v2\out_20261212_154624_26629\`).
- H4_11 The Iron Mandate 4096 rebake (`#1681`): 545,067 tris, 96,776 interior tris, 0 problems (PC `spot_H4_11\out\`).
- Tier 1/2 UI and `#3747` space-first names: front-end sheets F2 to F5 at `51117ca7` verified clean (PC `ui_tier12_shots\out_20261212_172517_13239\front_end\sheets\`). The R1 campaign step exited on a real map bug (captured hulls drawn with the run faction's model, `#3755`), so R1, Salvage and Battle HUD are unverified until rerun. This is not an integrated UI pass and does not pull Tier 3 forward.

**Remaining pre-playtest path**
1. Land `#3748`. 2. Land `#3752` (PR `#3754`), rerun `B20_11` stage 7 and shots, get Ryan's `B20_11` look. Land `#3755`, rerun R1, Salvage and Battle HUD shots.
3. `#3245` final bake, in this order: (a) one Vigil (`voidsworn_S10`) Colab bake on included compute plus a Windows reference bake at the same pin and a parity comparison (`#3526`; Ryan's go for the plan, Dec 13 01:27 UTC); (b) the fleet, on Colab if parity holds, otherwise on the local PC route; (c) Ryan's R547 OK per faction on the bake's cam 26/170 views before anything is published. A strict dry run proves neither (a) nor (b). Colab route: regular Windows Chrome, inputs already in Drive `voidsworn_inputs`, verify with `tools/colab/SYNC_FROM_DRIVE_CHECK.bat --strict`.
4. Publish signed-off fleet + Station V2 into `build\godot` and the `#3219` H9E swap (only after `#3245` passes and Ryan signs off).
5. `#3540` six-faction Battles 1 to 3 readability pass, fresh Windows export (`tools/pc/jobs/g2_export.bat`), then Ryan's `#3549` audio/feel playtest.
Also owed: the combined-build quiet-PC frame-time receipt (1080p and 4K) for W2 layered weapons, on by default since PR `#3663`; Ryan's W2 look and the FT5 comparison (5.00 ms 4K GPU) are recorded on that PR (Artoo on `#3123`).

**Hard holds (do not build, merge, install or delete before playtest)**
- Never install/publish ships into `build\godot` until `#3245` finishes and Ryan signs off. Keep `C.playtest_default = true`.
- Post-playtest holds: `#1941`, `#3065`, `#3077`, `#1454`, `#1508`, `#1940`, `#3350`, `#3352`, `#3370` (Tier 3 checks in `docs/playbooks/screens.md`, R578), PR `#3381`, `tools_live` `#3517`, PR `#2934` (`#2924` battle shipyard), `#3525` Lyria music, Tier 3 UI redesign, Eclipse `D22_23` bow polish, cross-faction mount backlog `#3751`. Keep `#1988`, `#3156`, `#3122`, `#3219`, `#3124`, `#3245`, `#1681`, `#2486`, `#2916`, `#3540`, `#3549` open until final publish and playtest.
