# Voidsworn: start page (the only required startup read)

## 0. Start here (main 399af5cd76, Dec 13 2026 18:30 UTC)

**Board (R577, R583)**
Claude Board "Run the board Dec 13 afternoon" ran 13:08 to about 18:45 UTC and hands over to a fresh Board on **Opus 5.5 1M** (R583: Ryan prefers a higher cache cost to dropped details; about 6-hour shifts). Start your own PC Remote Control session (folder `C:\Users\rcbai\Downloads\voidsworn_test`; the PC reads `board\PC_HANDOFF_1213b.md`) and PR subscriptions. Notes: project memory `board-cards-1213g`.
**Every hour clear issue 3222** (waiting-work list). GitHub's hourly schedule skips runs: if it is over an hour old, dispatch `stale_work.yml` or run `node contrib/opus/tools/stale_work.js --github --repo rcbailey12/voidsworn`. Facts live in issue bodies, not chat. Send the PC a "Ryan today:" line with each new pick.
**Colab desk (R582, issue 3865)**: its own PC session (thread "Run the Colab desk") runs Colab only. Its queue is the 3865 body (the Board edits it); it reaches the Board through the coordinator. Ryan's standing OK for Colab bakes is typed in its thread (18:19 UTC). The notebook takes **main pins only**.

**Landed Dec 13 afternoon**: Spineguard H9E spine + bow trench (PR 3817, Ryan "Yes, lock it in"), Shipyard R6 (PR 3357, Ryan's yes 18:20), rules page + colorblind (PR 3824, Ryan's yes), Tier 3 kit (3815), Sunward SB4/SF3 (3800), publish_ship Colab mode (3813, `#3804` open for first live publish), bench fixes (3822, 3840), stale_bakes (3842), W2 bat (3835), privacy scrub (3834), CI timings (3803), R580 (3819), boarding log line (3843).

**Colab review bakes (`#3245`), saved and verified**: Chorus 6 @48a0f3db; B 12 @f185d7ff (8 Eclipse, S8, S9O, S10, S11); a17 A16 to A20; Sunward SB4, SF3, V17 @aedcd41b; Glasswright CD5, GA1 @51aa0265; Meridian H10, H7, H8, IM5, O2 @abf85c18; H9E and Station @e36d2db9. Benches PASS: Eclipse (relay-2 7defe907), Chorus (818f6f64).
**Failed or changed, each with a fix PR** (Neon r1 FIX FIRST unless noted; worker pushes, Neon delta look, merge, then ONE fixed-ships folder in 3865, after `tools/colab/stale_bakes.py`):
- PR 3845 `#3836` Glasswright satin pearl: all 7 Glasswright rebake (GL1 albedo fail). Neon: isotropic blotches, frost pits, ripple ignores gw_smooth.
- PR 3841 `#3828` Chorus: C13 crater floors, CS1BA2 keel (+ albedo >= 0.050).
- PR 3846 `#3829` Sunward: S10 bow blades, half-sun plaque on all 9 (+ V18 relief >= 1.55).
- PR 3838 `#3830` Eclipse: E15 root tips, E11 barbettes.
- PR 3850 `#3825` Hullbreaker/Navy craft (KB1CC, KF1, HB1, HF1D): Board OK at a6bb4627; Neon look running; owes rockets munition check + KF1/HB1/HF1D crops. On merge: put its sha in 3865 queue item 2 (craft4).
- `#3864` Meridian O3 albedo 0.093 (worker started, Base = PR 3850 branch).

**Tier 3 UI (R580)**: HUD PR 3379 Neon r3 FIX FIRST, run 4 brief in `#3370` (worker asked). Map D2 PR 3816: PC shots on RAM hold (needs 17 GB, PC about 11.5 with apps open). `#3857` Neon Nano Banana 3 Desk/Settings options running. `#3860` Astra UI review vs Audit #4 queued (Audit #4 = `#3737`, `#3738`, `#3739` + the Tier 3 section of `#3370`). Shipyard run 4 (adopt kit) and KEY-1 (`#1454` run 2, after 3379) still to brief.

**PC queue**: map D2 (RAM hold) -> W2 frame time `#3832` -> trim pilot `#3065` r6. q_gpu3055 DISK_HOLD (wants 120 GB, C: about 101). Codex: `#3854` (janitor closed-job pass + measured RAM admission), `#3860`. PR 3859 (G4/H100 notebook check with R581, R582 and R583): merge on green.

**Pre-playtest path**: fixes merged and rebaked -> Ryan's R547 OK per faction (cam 26/170) -> publish (`#3804`) -> `#3540` run 2 -> Windows export -> playtest `#3549`.

**Holds**: never install ships into `build\godot` before `#3245` + Ryan's per-faction OK; keep `C.playtest_default = true`. Holds live in issue bodies (blocked label); follow the body. Post-playtest: `#1941`, `#3077`, `#1508`, `#1940`, PR 3381, `#3517`, PR 2934, `#3525`, `#3765`, Eclipse D22_23 polish, `#3820`. PC: 42 GB C: floor, 8 GB RAM after each start; deletes per RULEBOOK 3.3 (his files, unproven work, paid runs wait for his own "@PC" words).
