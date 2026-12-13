# Voidsworn: start page (the only required startup read)

## 0. Start here (main 6bda92755e, Dec 13 2026 13:30 UTC)

**Board and lanes (R577)**
Claude Board "Run the board Dec 13" (Opus 5.5, xhigh on Ryan's word) ran from 01:11 to about 13:30 UTC and hands over to a fresh Claude Board. The new Board starts its own PC Remote Control session (RC) and PR subscriptions. Board notes: project memory `board-cards-1213d`.
Opus and Codex Astra (`gpt-6.3-astra`, R573) run worker builds; Neon reviews and supports visuals, audio, feel and second-opinion audits.
Cross-family review (R501, R532): nobody reviews their own work; Codex Astra builds are audited by Claude/Opus or Neon.
Read only the relevant sections of `docs/RULEBOOK.md`, `.claude/rules/pc-harness.md` and `docs/playbooks/pc.md`. See `contrib/opus/LOOP.md` for seats and `docs/RYANS_BAR.md` for visual, sound and feel checks.

**Landed Dec 13 (from 05:40 UTC)**
- Chorus material fix `#3779` (PR `#3781`): kit material copies lost their paint zone, so B20_11 baked pale clay; copies now carry `mat['paint_zone']`. Ryan kept the olive-brown hue (12:15 UTC).
- Colab blockers fixed: export7 anchor search (PR `#3785`: A16/A18/GP1 hp_breach clearance, KB1CC `iron` zone), station font on Linux (PR `#3787`), interior selftest rooms (PR `#3793`), runner `--verify --partial` (PR `#3795`: saved ships of a stopped batch are usable).
- Boss kill wins (PR `#3798`, R579, `.claude/rules/godot-battle.md` E.1): a boss kill wins even when the same blow kills your last capital (Ryan, 12:16 UTC).
- Colab review bench (PR `#3799`, `tools/pc/jobs/colab_review_bench.bat`): cam 26/170 crops of a downloaded Colab run in a private pinned copy, with build\godot's manifests proved unchanged. `#3797` stays open for its first live run.
- Janitor backup rotation with proof and saved lane stamps (PR `#3776`); `#3773` stays open for the first automatic `janitor --low-space`.
- Also: UI fixes `#3763` (closed after Neon R1c PASS), Muse pre-playtest bug fixes `#3786` (PR `#3791`; finding 6 kept as written, not yet told to Ryan), status fix `#3768`, debrief ring `#3005`, gpu_queue fixture `#3766`, Neon `#3540` run 1 (PR `#3771`), splash fix `#3775`, ithar selftest drift `#3788`.
- tools_live `8e011297919e` = main `6bda9275` (refreshed with -NoRotate).

**Active right now (verify live status first)**
- `#3245` fleet **review** bake on Colab (Ryan's paid OK, 04:33 UTC; Ultra plan, at most 2 sessions: L4 about 22 min/ship, T4 about 47 min/ship). The runner is strict (stops at the first failed ship); a folder resumes only at the same pin and selection; SHIPS takes recipe names (`ithar_CD5`), not bare codes. 45 ships + Station:
  - `fleet_review_1213_chorus` @ `48a0f3db`: done, PASS 6 verified (C10 to C14, CS1BA2).
  - `fleet_review_1213_b` @ `f185d7ff`: stopped at SB4, 12 saved (8 Eclipse + S8, S9O, S10, S11), usable via `--partial`.
  - `fleet_review_1213_a17` @ `48a0f3db` (Hullbreakers + Meridian, 16): 4 saved (A16 to A19); L4 resumes it after station.
  - `station_review_1213` @ `6ae8d52f`: baking on L4 since about 13:20Z.
  - `fleet_review_1213_ithar6b` @ `51aa0265` (CD5, GA1, GL1, GS1, GV2, GW4): baking on T4 since about 13:22Z; then `fleet_review_1213_gp1` (GP1 alone, same pin).
  - Sunward remainder (SB4, SF3, V17, V18): new folder at PR `#3800`'s merge sha in whichever session frees first. 4096 cloud confirms pass (SF3 albedo 0.235 vs 0.230 floor: thin).
- R547 pictures need Ryan's own typed "@PC download the Dec 13 fleet review folders from my Drive (voidsworn_bakes) to board\colab_1213 as they finish" (asked 12:48 and 13:00 UTC). The PC then verifies each folder and runs colab_review_bench per faction (deathless from B and chorus first), then Neon look, then Ryan's per-faction OK recorded in `#3245`.
- PR `#3800` (`#3794`, Opus worker): SB4 forged scale at craft size, SF3 strakes + hammered tone. Board: MERGE on green.

**Ryan's sign-offs (Dec 12; nothing installed to `build\godot` yet)**
- H9E Spineguard Vanguard (`H9_23`, `#3122`/`#3219`): `3ea08265` 4096 renders + 1:1 hardpoints. Bow ion trench now goes in before the playtest with one more H9E bake (`#3807`, R580).
- Orbital Station V2 (`#3684`): T2 806,172 tris and neutral Outpost 197,988 tris, 0 faults.
- H4_11 The Iron Mandate 4096 rebake (`#1681`): 545,067 tris, 0 problems.

**Remaining pre-playtest path**
1. `#3245`: finish the Colab review bake, Ryan's R547 OK per faction on cam 26/170.
2. Publish the approved fleet + Station V2 into `build\godot` (this is the `#3219` swap too).
3. `#3540` readability run 2 (ship-vs-sky on the new ships), fresh Windows export (`tools/pc/jobs/g2_export.bat`), then Ryan's playtest (his packaged listen closes `#3549`).
Also owed: the combined-build quiet-PC frame-time receipt for W2 layered weapons (Artoo on `#3123`); `#3759` live lease proof; `#3790` (production_check vs cruiser finest triangle) to dispatch.

**Hard holds (do not build, merge, install or delete before playtest)**
- Never install/publish ships into `build\godot` until `#3245` finishes and Ryan signs off. Keep `C.playtest_default = true`.
- Running now, not a playtest gate (R580, Dec 13): all Tier 3 UI (`#3350`/`#3370` battle HUD, `#3352` shipyard R6, `#3808` shared kit, `#3809` campaign map D2; checks in `docs/playbooks/screens.md`, R578). A screen joins the playtest build only after Ryan OKs its pictures.
- Post-playtest holds: `#1941`, `#3065`, `#3077`, `#1454`, `#1508`, `#1940`, PR `#3381`, `tools_live` `#3517`, PR `#2934` (`#2924` battle shipyard), `#3525` Lyria music, Eclipse `D22_23` bow polish, cross-faction mount backlog `#3751` (its H9E bow item moved to `#3807`), balance follow-ups `#3765`. Keep `#1988`, `#3156`, `#3122`, `#3219`, `#3124`, `#3245`, `#1681`, `#2486`, `#2916`, `#3540`, `#3549` open until final publish and playtest.
- These held issues carry the `blocked` label so the hourly sweep (`#3222`) lists only movable work: `#3065`, `#3077`, `#1454`, `#3517`, `#2924`, `#3525`, `#3427`, `#3224`, `#3275`, `#3278`, `#3122`, `#3124`, `#3156`, `#2916`, `#1681`, `#2486`, `#3549`. Remove the label when a hold lifts.
- PC: keep at least 42 GB free on C: and 8 GB RAM after each start. Downloading his Colab bake folders is a standing OK (Ryan, Dec 13 13:27 UTC: stop asking on simple tasks). Deletes follow RULEBOOK 3.3 (R569 housekeeping; his own files, unproven work and paid runs wait for his yes in his own words, R400). The PC session's own safety check still refuses Board relays, so for a delete it blocks, Ryan types "@PC ..." once (or runs an allow bat such as `board\ALLOW_JANITOR.bat`).
