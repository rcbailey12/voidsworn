# Voidsworn: start page (the only required startup read)

## 0. Start here (main 1517edd3f4, Dec 14 2026 03:33 UTC)

**Board (R577, R583, R587): T3 Neon**
Neon in one T3 Board thread (Gemini; Claude Opus if Gemini runs out) runs the board. Read `contrib/neon/BOARD_BRIEF.md` next: who does what, how to reach the PC helper and workers, and Ryan's merge and publish rules. On the PC, read `PC_HANDOFF_1214.md` (section "Board after the restart: T3 Neon") in the PC board folder; the PC helper reports in `PC_REPORTS_1214.md` and takes briefs from `BOARD_TO_PC_1214.md`.
**Every hour clear issue 3222** (the waiting-work list). If it is over an hour old, dispatch `stale_work.yml`. Facts live in issue bodies, not chat.
**Colab desk (R582, issue 3865)**: a separate PC session that runs Colab only, using 2 parallel lanes whenever >= 2 queue items are ready (Lane 1 = L4; Lane 2 = G4 RTX PRO 6000, or T4 fallback). Its queue is the `#3865` body (main pins only). Item 12 (`diag_1214_meridian_o3` @ `d8ee6b7c`) is DONE and relayed (`19a8da1f`). Both lanes are baking in parallel on OPTIX right now: Lane 1 (L4) is baking Item 11 (`fixed_1213_corsair5`, `[3/5]` `corsair_A18`), and Lane 2 (Tesla T4) is baking Item 13 (`fixed_1214_ithar7` @ `0ee8cba4`, `[1/7]` `ithar_CD5`). Item 14 (`fixed_1214_voidsworn8` @ `0ee8cba4`) follows on Lane 1.

**Ryan's standing permissions (Dec 14 01:58Z, 02:22Z, 02:44Z)**
- **True cross-family review**: review must come from a different model family than the PR author. Neon Board reviews Opus and Codex PRs directly; only Neon-authored PRs need an Opus or Codex reviewer.
- **Model routing**: Neon = Board/orchestrator/reviewer + Nano Banana 3 image gen; Opus 5.5 and Codex = primary workers depending on task.
- **Typed `@PC` rule removed**: standing approval is active for connecting/running Colab lanes (L4 + G4/T4), repinning/cancelling stale capture jobs, and normal rebuildable cleanup (RULEBOOK 3.3). Only ask Ryan plainly in chat if a browser Google OAuth consent popup or platform guard blocks clicking Allow.
- **Trivial `main`-merge Tier 3 UI deltas**: already-OK'd UI PRs may merge after a clean `main` merge without repeating a full GPU capture.
- Keep the 8 GiB RAM floor, 42 GiB disk floor, and Ryan's visual approvals (R547) before ship publish. Reuse 4096 x64 bakes only where `tools/colab/stale_bakes.py` says inputs are unchanged (R584).

**Landed on `main` since the Dec 14 restart (`1eb2ed13` -> `1517edd3`)**
- PR `#3916` (Settings Drawer ST-4, `#3892` closed), PR `#3845` (Glasswright satin pearl r4, `#3836` closed), PR `#3846` (Sunward review-bake fixes r4, `#3829` closed), PR `#3936` (Opus `#3935` `stale_bakes.py` false cross-faction REBAKE fix, `#3935` closed), PR `#3925` (`colab_review_bench.ps1` exit 126 admission hold, real PC queue proof PASS), PR `#3909` (Admiral Desk AD-4, `#3891` closed), PR `#3937` (`#3934` `battle.gd` off-board click drop fixing flaky `h5_h6b_hud_check`, `#3934` closed). Closed `#3910` (Meridian HB2-B already merged and Ryan OK'd).

**Ships (R547, R584, `#3245`)**
- **Eclipse (`deathless`, 8 ships)**: `fixed_1213_eclipse` @ `9727a02f` is `CURRENT` at `main`, Neon PASS (`7684076640`), Ryan R547 OK recorded in `#3245` (`#3245#issuecomment-7686207180`). Ready for `#3804` publish.
- **Chorus (`chorus`, 6 ships)**: `fixed_1213_chorus6` @ `a9b6d05c` is `CURRENT`. Under Ryan's Option A (02:44Z), `chorus_C11`, `chorus_C12`, and `chorus_CS1BA2` have Ryan's R547 OK (`#3245#issuecomment-7685873818`). Opus 5.5 is running `#3938` (cohesion pass on `chorus_C13.py` and `chorus_C14.py` + `C14` `G1` yellow veins + `C10` ventral lime-green orb, editing only those 3 ship sheets so `C11`/`C12`/`CS1BA2` stay `CURRENT`). After merge, rebake only `chorus_C10, chorus_C13, chorus_C14`.
- **Hullbreakers (`corsair`, 7 ships)**: `KB1CC` and `KF1` (`craft4` @ `0490f5c8`) have Ryan's R547 OK. `fixed_1213_corsair5` (`A16` to `A20` @ `86c761ac`) is running on Colab L4 (`A16`/`A17` saved; `A18` to `A20` finishing).
- **Glasswrights (`ithar`, 7 ships)**: PR `#3845` merged (`ebc77dc5`). `fixed_1214_ithar7` @ `0ee8cba4` is queued for Colab Lane 2 (G4/T4). Watch `ithar_GL1` x64 albedo margin (`0.027` cloud vs `0.020` floor). Specks tracked in `#3926`.
- **Sunward (`voidsworn`, 8 active ships)**: PR `#3846` merged (`0ee8cba4`). `fixed_1214_voidsworn8` @ `0ee8cba4` is queued next on Colab. Watch `voidsworn_SF3` and `voidsworn_SB4` detail margins.
- **Meridian (`hegemony`, 9 ships)**: `HF1D` (`craft4` @ `0490f5c8`, `PICTURES`) and `HB1` (`review_1213_hb1` @ `252e5c97`, `CURRENT` after PR `#3936`) both have Ryan's R547 OK and need no rebake. `#3865` Item 12 (`diag_1214_meridian_o3` @ `d8ee6b7c`) finished and relayed all 12 diagnostic files (`19a8da1f`) to `#3864` / PR `#3933` (albedo `0.118` vs `0.130`). Once the O3 fix lands strictly inside `hegemony_O3.py`, run the single 7-ship Meridian rebake (`H10, H7, H8, IM5, O2, H9E, O3`, plus `#3122` Vanguard `H9_23` hash check at publish).
- **Station (`station`)**: `station_review_1213b` @ `e36d2db9` reads `REBAKE` (`hegemony/stack.py` + `shared/paint_stack.py`); needs a fresh production rebake/install before `#3804` closeout.
- **PR `#3092` (trim pilot)**: HOLD until after `#3804` publish (adds `kits/shared/trim_mask.py`, which turns every saved bake `REBAKE`). `#3065` stays blocked.

**Tier 3 UI & Battle FX (Ryan Dec 14 03:19Z: unified cool gunmetal Tier 3 palette across all screens)**
- **PR `#3909` (AD-4)** merged (`4c674a0b`, `#3891` closed) on Neon r2 PASS (`7686218654`) and Ryan's unified gunmetal UI order.
- **PR `#3873` (Shipyard `#3352`)**: Opus 5.5 is unifying Shipyard onto the shared cool gunmetal Tier 3 kit and buttons (stripping out the separate `IRON` material fork, recessed wells, and flat orange `LEAVE SHIPYARD` CTA).
- **PR `#3816` (D2 Map @ `c12a8cb9`)**: `MAP3809D2` captures PASS (relay `ee682fd1`), Neon r1 look posted `FIX FIRST` (`7686165012`, 5 concrete fixes + `JumpAction` to `T3.go` + `Hide fleet` to `T3.button`). Forwarded to `#3809` worker.
- **PR `#3931` (`#3894` Career/Debrief/Rules @ `6a2fed0d`)**: `UI3894R2` 13 PC Forward+ captures PASS (installed flagship hull + populated Career + Rules, relay `b8595914`), Neon r2 look running.
- **PR `#3913` (`#3904` Plumes @ `a2de9fa1`)**: `LOOK3904R1B` complete (`40/40` row-cams + 36-cell late-throttle strip, relay `8653856c`), Neon r1b look running.
- **PR `#3928` (`#3097` wound clamps)**: waits on `#3913` merge (shared `fx_shaders.gd`), then PC wounds capture.
- **Logos**: 6 cohesive `faction_*.svg` emblems matching Vex, Kassar, and Aelith portrait badges + 3 new cohesive crests drafted for Ryan's OK (will also retire old code-drawn `godot/ui/career/crest.gd`).
- When `#3873` lands, run the five-screen side-by-side check with logos removed from `#3370`.

**Playtest path**: per-faction R547 OKs -> publish + readback (`#3804`) -> `#3540` run 2 (6-faction Battles 1 to 3 readability) -> fresh Windows playtest export (exact commit, EXE/PCK hashes, launch check) -> `#3549` audio listen and `#3878` comprehension review on that same build. Tier 3 UI never holds the playtest.

**Holds**
- Never install ships into `build\godot` before `#3245` and Ryan's per-faction OK. Keep `C.playtest_default = true`.
- Holds live in issue bodies (`blocked` label). `#3221` (general-wound LOD) is deferred.
- Post-playtest: difficulty dial, faction economy, `#1941`, `#3077`, `#1508`, `#1940`, PR `#3381`, `#3517`, PR `#2934`, `#3525`, `#3765`, Eclipse `D22_23` polish, `#3820`.
- PC: 42 GB C: floor, 8 GB RAM after each start. Normal rebuildable cleanup per RULEBOOK 3.3 stands.
