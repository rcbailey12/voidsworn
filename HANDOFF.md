# Voidsworn: start page (the only required startup read)

## 0. Start here (main 52db0375e9, Dec 13 2026 05:40 UTC)

**Board and lanes (R577)**
Claude Board "Run the board Dec 13" (Opus 5.5, xhigh on Ryan's word) took over from Neon at Dec 13 01:11 UTC, with its own PC Remote Control session and PR subscriptions.
Opus and Codex Astra (`gpt-6.3-astra`, R573) run worker builds, and Neon reviews and supports on top for visuals, audio, feel and second-opinion audits.
Full cross-family review is restored (R501, R532): nobody reviews their own work, and Codex Astra builds are audited by Claude/Opus or Neon, never by Astra alone.
Read only the relevant sections of `docs/RULEBOOK.md`, `.claude/rules/pc-harness.md` and `docs/playbooks/pc.md`. See `contrib/opus/LOOP.md` for seats and `docs/RYANS_BAR.md` for visual, sound and feel checks.

**Landed Dec 13**
- Balance Option 1 (`#3748`, R576): PR `#3758` merged `59d1c5f7` (Board review + Muse `#3760` SHIP TO PLAYTEST). Bands and results in `docs/playbooks/balance.md`; the boss-hull gap and measurement fixes wait in `#3765` (after the playtest).
- Open-bore check `#3752` (PR `#3754`), map hull faction fix `#3755` (PR `#3756`), GPU disk double count `#3759` (PR `#3761`), HUD hover tip and R1 shot fixes `#3763` (PR `#3764`). Issues stay open for their PC live proofs.
- Vigil Colab vs Windows parity: identical geometry, checks and in-game look (pixel diff under 2/255); only UV packing differs (relay-2 `pc-out-vigil-parity-1213`). Ryan saw it and picked Colab for the fleet.

**Active right now (verify live status first)**
- `#3245` fleet **review** bake on Colab (Ryan's card, Dec 13 04:33 UTC; his Google AI Ultra plan, ~4 units/h per session, max 2 sessions). Pin `f185d7ff`, 45 ships + Station: batch B (Eclipse + Sunward, 16) baking; batch A (Meridian + Hullbreakers, 16) after Ryan's Drive Allow; batch C (Glasswrights + Chorus, 13) then Station in the first free session. Each batch: strict download check, review install in a pinned clone, cam 26/170 shots, Neon look, then Ryan's per-faction R547 OK. Publish exactly the approved files; nothing is installed into `build\godot` before his OK. H9E bakes to game code `H9_23`, so `#3219` needs no hull table change.
- Colab gotcha: each session's Google Drive consent popup needs Ryan's own click; the PC cannot reach that popup even with his "@PC" OK.
- Neon `#3540` run 1 (readability on today's build, non-ship items; today's KEEL HUD is the baseline). Opus worker `#3766` (gpu_queue timing fixture).
- PC: tools_live refresh to `52db0375`, UI reshoot (`pc-out-ui-r1-1213b`), `B20_11` capture-only job reusing the checked export `d4636f5b`, E14/A19 slot spots. Ryan OK'd deleting the nested `repo` checkouts inside six old d2r1/d2r8 ship-job folders on Dec 13 ("@PC" line, 05:40 UTC); the job roots and their `out`, `out_before_*` and saved diffs stay. Read the freed space from C: free bytes in the PC report, not the ~183 GB folder total.
- Keep at least 42 GB free on C: (30 GiB floor + 12 GiB warm-slot) and 8 GB RAM after each start; outside janitor auto-rules (RULEBOOK 3.3), deletion needs Ryan's yes.

**Ryan's sign-offs (Dec 12; nothing installed to `build\godot` yet)**
- H9E Spineguard Vanguard (`H9_23`, `#3122`/`#3219`): `3ea08265` 4096 renders + 1:1 hardpoints. Bow ion trench alignment is post-playtest (`#3751`).
- Orbital Station V2 (`#3684`): T2 806,172 tris and neutral Outpost 197,988 tris, 0 faults (PC `spot_station_v2\out_20261212_154624_26629\`).
- H4_11 The Iron Mandate 4096 rebake (`#1681`): 545,067 tris, 96,776 interior tris, 0 problems (PC `spot_H4_11\out\`).

**Remaining pre-playtest path**
1. Ryan's `B20_11` look (capture job) and the UI after shots (R1 shipyard, HUD tip).
2. `#3245`: finish the Colab review bake, Ryan's R547 OK per faction on cam 26/170.
3. Publish the approved fleet + Station V2 into `build\godot` (this is the `#3219` swap too).
4. `#3540` readability pass (run 2 re-checks ship-vs-sky on the new ships), fresh Windows export (`tools/pc/jobs/g2_export.bat`), then Ryan's playtest (his packaged listen closes `#3549`).
Also owed: the combined-build quiet-PC frame-time receipt (1080p and 4K) for W2 layered weapons, on by default since PR `#3663` (Artoo on `#3123`).

**Hard holds (do not build, merge, install or delete before playtest)**
- Never install/publish ships into `build\godot` until `#3245` finishes and Ryan signs off. Keep `C.playtest_default = true`.
- Post-playtest holds: `#1941`, `#3065`, `#3077`, `#1454`, `#1508`, `#1940`, `#3350`, `#3352`, `#3370` (Tier 3 checks in `docs/playbooks/screens.md`, R578), PR `#3381`, `tools_live` `#3517`, PR `#2934` (`#2924` battle shipyard), `#3525` Lyria music, Tier 3 UI redesign, Eclipse `D22_23` bow polish, cross-faction mount backlog `#3751`. Keep `#1988`, `#3156`, `#3122`, `#3219`, `#3124`, `#3245`, `#1681`, `#2486`, `#2916`, `#3540`, `#3549` open until final publish and playtest.
- Since Dec 13 05:50 UTC these held issues carry the `blocked` label so the hourly waiting-work sweep (`#3222`) lists only movable work: `#3065`, `#3077`, `#1454`, `#3350`, `#3352`, `#3370`, `#3517`, `#2924`, `#3525`, `#3427`, `#3224`, `#3275`, `#3278`, `#3122`, `#3124`, `#3156`, `#2916`, `#1681`, `#2486`, `#3549`. Take the label off each one when its hold lifts (publish or playtest).
