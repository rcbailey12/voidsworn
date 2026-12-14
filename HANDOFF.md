# Voidsworn: start page (the only required startup read)

## 0. Start here (main 44d3228a1e, Dec 14 2026 01:10 UTC)

**Board (R577, R583, R587): T3 Neon from the Dec 14 restart**
Claude Board "Run the board Dec 13 evening" ran from 18:49 Dec 13 to about 01:25 Dec 14 UTC on Opus 5.5 1M at xhigh. Ryan, Dec 14 01:12 UTC: "I'm going to have t3 neon act as board after reset". The next Board is **Neon in one T3 Board thread** (Gemini; Claude Opus if Gemini runs out). Read `contrib/neon/BOARD_BRIEF.md` next: who does what, how to reach the PC helper and the Claude workers, and Ryan's merge and publish rule (card 01:14 UTC: "Dec 9 rules plus safe publish": merge on a non-Neon code review MERGE of the exact head + green All checks + no open Artoo change request, visual work also needs his OK; publish only through the publish tool with stale_bakes passing and his recorded OK). On the PC, read `PC_HANDOFF_1214.md` (section "Board after the restart: T3 Neon") and `RESTART_1214.md` in the PC board folder; the PC helper reports in `PC_REPORTS_1214.md` and takes briefs from `BOARD_TO_PC_1214.md`. Notes: project memory `board-cards-1213l`.
**Every hour clear issue 3222** (the waiting-work list). If it is over an hour old, dispatch `stale_work.yml`. Facts live in issue bodies, not chat.
**Colab desk (R582, issue 3865)**: a separate Claude session on the PC that runs Colab only; the coordinator restarts it after the PC restart. Its queue is the 3865 body, which the Board edits (main pins only). Order: item 12 (O3 diagnostic @d8ee6b7c) first, then item 11 (corsair A18 to A20 with the same RUN_ID; A16 and A17 are saved on Drive), then download, verify and relay. It reports through the coordinator and in `PC_REPORTS_1214.md`.
**First steps after the restart**: (1) confirm the PC helper ran `RESTART_1214.md` (Codex runner, helpers, waiters re-armed one by one, trim 3065r6b re-armed, nothing double-queued); (2) Colab item 12 then 11; (3) the ST-4 Settings re-check at 7e5e8f36 (PC job `ST4_SETTINGS_3916d` gates on green); (4) Chorus6 bench result, then its Neon look and Ryan's OK into `#3245`; (5) clear `#3222`.

**Ryan's plan of Dec 13 23:32 UTC (project chat), the current work order**: get the PC moving, get the right ships in, fix the waiting list, clear stale holds, then the playtest path. Keep the 8 GiB RAM and 42 GiB disk floors and his visual approvals. Reuse 4096 x64 bakes only where `tools/colab/stale_bakes.py` says the inputs are unchanged. The plan's "don't delete anything" line was not his (23:53: "I have never said no deletes"). Normal cleanup per RULEBOOK 3.3 stands.

**PC right now**
- **Restart**: on Ryan's cards (00:00 and 00:34 UTC), at a checkpoint. The Colab desk pauses corsair5 once corsair_A17 is saved (A16 is already saved), and the PC finishes the Eclipse and H9E benches and saves their pictures. Then the HUD r5k, AD-4 desk, Chorus6 and HB1 jobs finish, about 01:25 UTC, and Ryan restarts. After the restart, Colab runs the O3 diagnostic first (`#3865` item 12), then resumes item 11, keeping the saved ships. The leak it clears is a 5.4 GB kernel paged pool. RAM was the gate for every GPU job (11.4 of 12 GiB). After login, Ryan reopens the PC session and says "@PC restarted". The PC then relaunches the Codex runner and helpers and re-arms its 10 waiters one by one (`board\RESTART_1214.md`; four waiters already queued their bench, so never relaunch blindly).
- **Disk**: C: has 227 GB free after Ryan's @PC delete (3 failed bench copies, 4 rebuildable slots).
- **#3921 disk fix**: done. `#3921` and `#3759` are closed with live proof: a bench lease went from 52 to 12 GiB after import, and its render was admitted and passed.
- **Other queued GPU jobs**: W2 frame time (`#3832`) at 68fb7ac9 is a baseline only. Trim pilot r6b installs nothing. 3055 is parked on Ryan's word.
- **PR 3925** (Board; the review bench forwards exit 126): merge only after the queue proof. A controlled hold must end as gpu_wait_timeout, then parked; a real render failure must end as job_error.

**Ships (R547, R584, `#3245`)**
- **stale_bakes at b9d2ee6c** (after PRs 3922 and 3930; `--proof` gone):
  - CURRENT: Eclipse fixed @9727a02f (8), Chorus fixed @a9b6d05c (6).
  - PICTURES: craft4 KB1CC, KF1, HF1D @0490f5c8.
  - REBAKE: everything else. That covers Meridian heg6 and H9E (hegemony stack + shared paint_stack), a17, Sunward, Glasswright gw2 and HB1.
- **PC R547 benches**: Eclipse is done (8/8 at 9727a02f, relay-2 `pc-out-r547-deathless-1213` @8a099b66) with Neon PASS on `#3245` (7684076640): variant parts are small at cam 26, E13 (D9, d_scythe_s) reads about half as bright, and D20's framing is a look_bench bug (`u["tpl"]` skipped for non-squadron rows). Ryan OK'd all 8 (01:08 UTC, recorded in `#3245`); stale_bakes reads them CURRENT, so they publish via `#3804`. HB1 bench is done (PASS at 252e5c97, relay-2 `pc-out-r547-hegemony-1213` @5043b74b); Neon PASS at game cameras (the craft is about 118 px at cam 26, so it is a no-defect check, not a close-up). Ryan OK'd HB1 (01:17 UTC, recorded in `#3245`); its bake is REBAKE at main, so it joins the one Meridian rebake. Chorus6: see the PC report; if it did not save before the restart, re-arm it. The heg6tail2, a17, H9E (@e36d2db9, relay 702998f2) and resh10 benches are done; their bakes are REBAKE, so they are look references and disk proof only. resh10 (8192 H10, relay a698d400, peak 8.5 GB) vs the 4096 bake shows almost no difference at cam 26; the Board's pick is to stay at 4096 (sheets in project files `board/1214/h10_4096_vs_8192_*`).
- **Colab**: corsair5 (A16 to A20 @86c761ac, 3865 item 11) is baking. Then Neon R547, then Ryan's per-faction cam 26/170 OK into `#3245`.
- **Meridian**: `#3864` run 2 worker is on O3. Colab reads albedo 0.118 vs cloud 0.140; the cause has narrowed to the OptiX vs CPU mask bake. The O3 diagnostic rerun @d8ee6b7c is `#3865` item 12 and runs first after the restart; it saves the mask, albedo and ORM PNGs plus logs for the worker (findings on `#3864`, 7684042633). After the fix merges: ONE Meridian rebake (H10, H7, H8, IM5, O2, H9E, O3).
- **`#3122`**: the Vanguard tracker. H9E exports as H9_23 and the lookup stays (`#3219` closed). After the rebake and Ryan's OK: publish (`#3804`), check the H9_23 hash, check it in game.
- **Glasswright PR 3845**: Neon r3 FIX FIRST (RIBBON_STREAK axes inverted); the worker is on it. Specks: `#3926`.
- **Sunward PR 3846** at 1878ddb5: waiting on the worker's report, then a Neon re-look.
- **PR 3092** (trim pilot): HOLD until `#3804`. It adds a shared-kit file, which turns every saved bake REBAKE. `#3065` is blocked.

**Tier 3 UI (R580, R585)**
- **HUD r5 merged** (PR 3379, 44d3228a, Dec 14 01:09 UTC) on Ryan's OK of the af6e9502 stills (Neon PASS 7684222142; `#3370` closed). Remaining merge order: 3916 (ST-4) -> 3909 (AD-4) -> 3873 (Shipyard, iron keys mapped). Each needs main merged before it merges (checks.yml "Take main first").
- 3916 (ST-4) is at 7e5e8f36: the Board merged main, and HUD r5 adds a "Battle deck" row to the drawer's Battle section (kept with ST-4's Key bindings row and hairline spacing). Ryan's OK (00:35 UTC, `#3892`) was on e2267b5e, so the PC captures F2 Settings at 7e5e8f36 once it is green; compare the one new row, then merge.
- 3909 (AD-4): Neon FIX FIRST at 697fa080 (7684262803: Mastery bar flat at 1.03:1, Larger top margin). `#3891` run 2 worker started 01:17 UTC and pushes to the same PR branch; then PC F3 desk stills, Neon r2, Ryan. 3873 (Shipyard): r5 shots and Neon PASS (7684092570) were at 165aa74f, one head behind 39ff09f9 (iron kit depth layers); fresh shots at 39ff09f9 plus a Neon delta look (iron frame and wells only) resume after the restart, then Ryan.
- When 3916, 3909 and 3873 have landed, run the five-screen side-by-side check with logos removed (Battle HUD, campaign map, Shipyard, Admiral Desk, Settings) from the Design Principles section of `#3370`.
- 3816 (D2 map) is green at c12a8cb9. Its queued PC capture job is still pinned at c2d01204, before the kit depth pass changed the frame and well textures and slice margins (Artoo 7684072511). The PC repins it only on Ryan's own "@PC repin map 3809d2 to c12a8cb9"; otherwise that capture counts as a reference, not the review stills.
- Workers running: `#3894` run 1 (career, debrief and help), `#3097` (wound clamp). The waiting-list fix `#3927` merged (PR 3929). The 3222 list now inspects held jobs, and its PC RAM and disk wait counts appear after the PC refreshes tools_live.
- Plumes PR 3913 (a2de9fa1): merge on Neon PASS.

**Playtest path**: per-faction OKs -> publish + readback (`#3804`) -> `#3540` run 2 (readability: HUD selected, six factions, near and far vs the sky) -> Windows build (exact commit, EXE and PCK hashes, launch) -> `#3549` audio listen and `#3878` comprehension review on that same build. Tier 3 never holds the playtest. CI timing measured Dec 13: runner wait 1 to 2 min, shards 7 to 10 min, so the split stays as it is.

**Holds**
- Never install ships into `build\godot` before `#3245` and Ryan's per-faction OK. Keep `C.playtest_default = true`.
- Holds live in issue bodies (blocked label); follow the body. `#3221` (general-wound LOD) is deferred with a reason.
- Post-playtest: the difficulty dial, faction economy, `#1941`, `#3077`, `#1508`, `#1940`, PR 3381, `#3517`, PR 2934, `#3525`, `#3765`, Eclipse D22_23 polish, `#3820`.
- PC: 42 GB C: floor, 8 GB RAM after each start. Deletes per RULEBOOK 3.3 (R569). The PC's own safety check acts on Ryan's typed "@PC ..." for big deletes a relay asks for.
