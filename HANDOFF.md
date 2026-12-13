# Voidsworn: start page (the only required startup read)

## 0. Start here (main 399af5cd76, Dec 13 2026 18:30 UTC)

**Board (R577, R583)**
Claude Board "Run the board Dec 13 afternoon" ran 13:08 to about 18:45 UTC and hands over to a fresh Board on **Opus 5.5 1M** (R583: Ryan prefers a higher cache cost to dropped details; about 6-hour shifts). Start your own PC Remote Control session (folder `C:\Users\rcbai\Downloads\voidsworn_test`; the PC reads `board\PC_HANDOFF_1213b.md`) and PR subscriptions. Notes: project memory `board-cards-1213g`.
**Every hour clear issue 3222** (waiting-work list). GitHub's hourly schedule skips runs: if it is over an hour old, dispatch `stale_work.yml` or run `node contrib/opus/tools/stale_work.js --github --repo rcbailey12/voidsworn`. Facts live in issue bodies, not chat. Send the PC a "Ryan today:" line with each new pick.
**Colab desk (R582, issue 3865)**: its own PC session (thread "Run the Colab desk") runs Colab only. Its queue is the 3865 body (the Board edits it); it reaches the Board through the coordinator. Ryan's standing OK for Colab bakes is typed in its thread (18:19 UTC). The notebook takes **main pins only**.

**Landed Dec 13 afternoon** (full list: LOOP `2026-12-13T1830Z`): Spineguard H9E (PR 3817), Shipyard R6 (3357), rules page + colorblind (3824), all on Ryan's yes; Tier 3 kit (3815); publish_ship Colab mode (3813, `#3804` open); stale_bakes (3842).

**Colab review bakes (`#3245`), saved and verified**: Chorus 6 @48a0f3db; B 12 @f185d7ff (8 Eclipse, S8, S9O, S10, S11); a17 A16 to A20; Sunward SB4, SF3, V17 @aedcd41b; Glasswright CD5, GA1 @51aa0265; Meridian H10, H7, H8, IM5, O2 @abf85c18; H9E and Station @e36d2db9. Benches PASS: Eclipse (relay-2 7defe907), Chorus (818f6f64).
**Failed or changed, each with a fix PR** (Neon r1 FIX FIRST unless noted; worker pushes, Neon delta look, merge, then ONE fixed-ships folder in 3865, after `tools/colab/stale_bakes.py`):
- PR 3845 `#3836` Glasswright satin pearl: all 7 Glasswright rebake (GL1 albedo fail). Neon: isotropic blotches, frost pits, ripple ignores gw_smooth.
- PR 3841 `#3828` Chorus: C13 crater floors, CS1BA2 keel (+ albedo >= 0.050).
- PR 3846 `#3829` Sunward: S10 bow blades, half-sun plaque on all 9 (+ V18 relief >= 1.55).
- PR 3838 `#3830` Eclipse: E15 root tips, E11 barbettes.
- PR 3850 `#3825` Hullbreaker/Navy craft (KB1CC, KF1, HB1, HF1D): Board OK at a6bb4627; Neon look running; owes rockets munition check + KF1/HB1/HF1D crops. On merge: put its sha in 3865 queue item 2 (craft4).
- `#3864` Meridian O3 albedo 0.093 (worker started, Base = PR 3850 branch).

**Tier 3 UI (R580)**: Shipyard R6 merged (Ryan's yes); run 4 brief in `#3352` (Astra's rules-text errors now on main + adopt kit; worker not yet asked). HUD PR 3379 Neon r3 FIX FIRST, run 4 (`#3370`, + Astra items) worker running. Map D2 PR 3816: PC shots on RAM hold. `#3857` Neon Desk/Settings options running. Astra UI review PR 3866 (Audit #4 = `#3737` to `#3739` + `#3370` Tier 3 section): findings 1, 2, 5 routed to `#3370`/`#3352`; route 3 (rules page wording, to KEY-1 `#1454` run 2) and 4 (move forecast keeps old dmgMult) still. Codex PR 3863 (`#3854` janitor + measured RAM) needs review.

**PC queue**: map D2 (RAM hold) -> W2 frame time `#3832` -> trim pilot `#3065` r6. q_gpu3055 DISK_HOLD (wants 120 GB, C: about 101). PR 3859 (G4/H100 notebook check with R581, R582 and R583): merge on green.

**Pre-playtest path (R547, R565, R584, `#3245`)**: fixes merged -> ONE fixed-ships **review** bake -> Ryan's exact cam 26/170 OK per faction (recorded in `#3245`) -> each OK'd ship keeps its verified review bake unless `tools/colab/stale_bakes.py` calls it REBAKE at the publish pin; only those changed ships are rebaked and shown to him again (R584) -> publish + readback (`#3804`) -> `#3540` run 2 -> Windows export -> playtest `#3549`. Never publish a ship he has not OK'd or one that stale_bakes calls REBAKE; never run a rebake before his OK.

**Holds**: never install ships into `build\godot` before `#3245` + Ryan's per-faction OK; keep `C.playtest_default = true`. Holds live in issue bodies (blocked label); follow the body. Post-playtest: `#1941`, `#3077`, `#1508`, `#1940`, PR 3381, `#3517`, PR 2934, `#3525`, `#3765`, Eclipse D22_23 polish, `#3820`. PC: 42 GB C: floor, 8 GB RAM after each start; deletes per RULEBOOK 3.3 (R569, R400: his files, unproven work and paid runs wait for his verified yes; the PC session acts only on words he types to it, so ask for "@PC ..." when its check blocks).
