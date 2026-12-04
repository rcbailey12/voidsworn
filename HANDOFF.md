# Voidsworn: start page (the only required startup read)

## 0. Start here (true at main 16b10f73, Dec 4 2026 21:40 UTC; Board thread "Run the board Dec 3", handing off)

**Read next, only what your job needs.** docs/RULEBOOK.md wins on rules (.claude/rules/ holds 3.5 to 9). LOOP.md "The
seats". Rulings: open the R-numbered file in contrib/opus/findings/. Nothing under docs/archive/ is followed. **Order of
all open work and who owns what: contrib/opus/plans/backlog_path.md sections 0 and 0a (R498).**
**Board:** one Opus thread merges (2.1), swaps at milestones or about 12 h (R480). One reviewer per PR, two rounds at most
(R532). Ruleset 28588337 needs All checks and one approval; the Board merges with `gh api -X PUT .../pulls/N/merge -f
merge_method=squash -f sha=<head>` (admin bypass). Small fixes go on the branch, not a new run (R534). A Board PR must not
say "Refs #N" for an issue with a queued Codex job (it blocks the run, exit 14).

**Ryan's standing test (Dec 4 20:12 UTC): everything is one model.** Damage, material, exterior, fine detail and weapons
come from the ship's own geometry, kit and hull finish, never a separate shader or paint standing in for shape. Weapons
use the hull finish and track without breaking skin or opening gaps (20:58 UTC). Review every visual PR against this.
R547: Ryan sees final cam 26/170 views of every ship before its final rebake.

**This page does not copy the queue.** Live state is the open PRs, each PR's newest Board comment, the issue bodies (the
runner reads only the "THIS IS THE JOB NOW" heading) and the roadmap.

**PC (Remote Control session in the Board thread; a new Board starts its own).** Queue board\queue_1202.txt. GPU slots
1 to 3 all free (slot 3 hold cleared on Ryan's typed @PC words, 21:18 UTC). The write ledger (2953, PR 2955) is live;
2953 stays open for its proof: a day with 15+ GPU jobs and no hold a person had to clear. PC deletes need Ryan's own
line starting "@PC". Waiter gw2961_1204 rebakes Glasswright G3s at the 2961 merge and fills the I15_11 row of the
cohesion sheet (relay pc-out-cohesion1204); the Board reviews that sheet before Ryan sees it.

**Running or waiting on the Board, Dec 4 evening:**
- 2851 hull surfaces r12 (PR 2881): real metal plates for Sunward, Eclipse, Meridian after Ryan said r10 looked like clay
  carvings, odd Eclipse colour, blank Meridian plates. Review pilots (pc-out-2851r12), then a merge card for Ryan. 2924
  r7 (shipyard, PR 2934) is queued only after 2851 merges.
- 2866 interiors r8 (PR 2928): keep the authored interior faces (r7 cut 29 percent); check authored_interiors_check and
  the close-ups (pc-out-2866r8close).
- 2958 Chorus sacs track with a flexing root (Ryan's pick; PR 2962, d1e41157): review the clip (pc-out-2958r1).
- 2959 Glasswright weapons (PR 2960): Ryan picked the Iris aperture as the fixed forward lance and rib emitters for every
  tracking gun (21:20 UTC), and asked for variations (21:24 UTC). Ryan 21:37 UTC: the Iris must open in the ship's own
  bow (not a bridge in front) and the ribs read as a purple blob. Run 3b (Iris in the bow, five rib variants shown on the
  whole ship at camera 26) is running. Show Ryan its sheet, then file the build into the ithar kit.
- 2937 warm import r3 (PR 2943): reapplied on top of the write ledger; queued.
- Older open PRs 2931, 2923, 2922, 2920, 2913: read each newest Board comment for its state.

**Anchor overlay (Ryan Dec 3 17:56 UTC liked it as the shared tracker):** contrib/opus/pc/2861/anchor_overlay.bat (scene godot/bench/anchor_overlay.gd) shows
every fitted hit, gun, engine, RCS and light anchor on a ship at cameras 26, 60 and 170 with off-hull marks ringed. Effects, damage,
interior and exterior jobs that move anchors show it for their ships; rebuilt ships show 0 off the hull. It checks fitted anchors, not every live effect spawn: live
placement is 2863's play-time check.
**Waiting on Ryan now:** nothing beyond the pictures above. Report the nightly janitor result after 09:30 UTC Dec 5.
