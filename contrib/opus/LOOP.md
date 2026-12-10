# Board loop state (LOOP.md)

**Board owner (Nov 8 2026, R119): the Board thread in the Claude Code Project "Embers of the Hollow Sun"; Ryan, Nov 8 06:39 CST: "you're the owner now" (merge calls are the Board thread's; worker threads never merge their own PRs).** Earlier: (Nov 7 2026, 19:20 CST, R114) Opus in the project (pilot). The Nov 7 lead chat has handed over and only reads.** If the pilot fails, the board goes back to a lead chat. Any other Claude chat on this repo works one named area or only reads.



## Timers (every scheduled reminder; a fired reminder re-reads this file and the newest rulings before acting)

- None open. None recurring. Earlier one-off reminders of Nov 14 and 15 have all fired; the 07:30 CST one (end the GPU window) was void because Ryan extended the GPU go at 06:51 (the F2 case in contrib/opus/reviews/repo_memory_788.md).

## The Board's standing duties (Ryan, Nov 11 2026, FINDINGS R194)

Ryan: "there's a ton still open so I don't want to lose that context and track as we go through. Can we ensure the new board has the required instruction and responsibilities to look through everything and merge, clean, audit, review as needed? The station is a good example of something we already aligned on but is still sitting there. I don't want to lose prior work because of everything else going on."

What went wrong before: each new push of work (an audit, a new look, a concept round) took the whole Board, and things already agreed with Ryan were left open behind it. The station (issue 373) has a full brief, Ryan's rulings behind it and a "blocked" label whose reason (wait for the ship recipe to be proven) lapsed when the recipe was proven. Nobody looked.

The Board owns the WHOLE board. These duties hold for every Board thread, whatever model runs it.

0. **Act, then report (R202).** Ryan: "you own the codebase and github. you are my orchestrator and control the building... act autonomously and engage me as needed for design, key decisions and reviews... when decisions or context conflict or are unclear, come to me with questions." Start agreed work without asking; pick the seat; ask him only for design, key decisions, reviews of what he will see, and conflicts or unclear context.

1. **Keep the open work ledger.** The ledger is GitHub itself: every open issue and every parked pull request (issue 788). The Board's judgment per item lives in the issue body, rewritten, never appended (the old generated ledger file and its nightly workflow were retired Nov 24, issue 1506). Each issue body carries: the track; what Ryan has already decided about it, with the ruling ids and his words; what is already built; what it waits on, AND WHETHER THAT IS STILL TRUE; the next step; and a verdict: START NOW, WAITING ON (the named thing), FOLD INTO (another issue), or CLOSE (done, or superseded by what). Read each issue and the rulings it cites before writing its verdict: never judge from the title. Send Ryan the summary, "agreed and waiting" first.
2. **Look through everything, every board check.** Merge what is green and reviewed. Review every pull request by its diff and, for anything visual, by its pictures. **Cohesion check (Ryan, Nov 19, R333):** a fix or look change lands in the shared place every ship or system of that kind reads (the faction kit or paint stack, the shared parts library, the shared pipeline helper, the Godot rule files and their tables), never in one sheet or one script alone; the PR says which other ships or systems pick it up and how they get it (rebake, rebuild, next build). A PR that fixes one ship only is returned unless the PR body says why it is ship specific. Then read the ledger: an agreed item whose blocker has lapsed is started, or a reason is written in its row. Nothing sits silently. When new work arrives, it gets a row in the ledger and takes its place in the order; it does not push agreed work out of sight.
3. **Merge.** Only on green checks. Record merges in the batch's LATEST file. A ruling says "landed" only after its PR has merged; until then it says "waits on PR N" and the Board edits its file in the merge step (Nov 18: R309 said PRs 943 and 864 had landed while both still waited on their outside check). When two branches touch the same file, merge one; bring main into the other only if git reports a real conflict (CI already tests the merged tree), then wait for green (R532).
4. **Clean.** When a ruling changes something, carry it back, in the same job, into the playbook or document it corrects (Muse's finding of Nov 11: corrections were filed in the log and never reached the document builders read). Close or fold issues a ruling has overtaken, with one line saying by what. Archive, never delete. Run `node contrib/opus/tools/doc_check_tests.js` before pushing an entry document.
5. **Audit.** Check every outside finding against the repo before acting on it, and name the root cause, not only the symptom. Check the Board's own rule books for the same fault. Check the arithmetic.
6. **Review.** Nobody grades their own work: an Opus-built change gets an independent outside check (RULEBOOK 2.2; for effects and exteriors PRs the rotation in RULEBOOK 3.13, R477), and the Board looks at every picture itself before Ryan sees it, with the code name written on it.
7. **Record.** Follow RULEBOOK 2.15 for rulings and Board notes. HANDOFF.md is rewritten when the thread gets long.
8. **Ryan.** Plain words, the answer first, your pick and why, pictures one per item with names on them, no taller than 720 px, plus full-size close crops of the detail that matters (R556), no human-hour estimates. Only message him when something lands or needs him. He should never have to ask what happened to something he already agreed.
9. **Pace.** Opus helpers are not capped while Ryan's ultra plan clears the backlog (Ryan, Nov 19); the sandbox disk is the other limit. One Codex job per lane (up to twelve lanes, RULEBOOK 2.7); GPU work is sized to the job and the 5080 by RULEBOOK 3.4 (R293), not a fixed count, with frame-time measurements solo and gpu_go.txt winning; these are separate limits. Deleting on Ryan's PC follows RULEBOOK 3.3.
10. **Pick up finished jobs (R313; rewritten Nov 30 2026, R488).** No backstop task (off since Nov 26). The Board books a check-in only while a PC result is actually due, set from when that kind of job usually ends, and spaces each repeat check-in further apart; otherwise a PR event, the PC stall watcher or Ryan wakes it. It subscribes to every worker PR as soon as it opens. A finished job's PR is reviewed and the lane given its next job in the same turn. Chain and lane bats that wait on another write their first log line as "waiting for <exact log file>.txt" (for example "waiting for codex_chain_16f.txt"), so mission control can link the successor; a stopped chain logs "cancelled by the Board" or "paused by the Board". Big logs, large diffs and picture batches go to a short-lived helper that returns a summary, so the bulk never sits in the Board's long context. Why: on Nov 17 two GPU jobs sat about 45 minutes unseen (R313); by Nov 30 the stall watcher and PR events caught finished jobs, and 20-minute no-news turns on a long Board context cost more than they found (workflow round 2, items 3 and 4).

## The seats: who does what and how each is started (rewritten Nov 15 2026 from the Nov 14 update, R250; older seat text is in docs/archive/LOOP_history_2026-11-14.md)

**Live routing (dated; the newest dated line wins, R569):** Dec 7 2026 23:21 UTC to Dec 13 (R563's end): new visual, audio and effects work goes to Neon, which builds as well as reviews; small or pure code fixes go to Codex only where needed; no new Opus workers unless Neon cannot do the job (Ryan: "be smart about usage, offload what we can to Neon for awhile"). After Dec 13 the Board writes a new dated line.

**Live shift and caps:** read [HANDOFF.md](../../HANDOFF.md) section 0 for who runs the board now, current usage/reset status, review lanes, active caps, and what waits on Ryan. Do not duplicate a live seat state table here.

**Durable seat rules and launch pointers** (live sources, not duplicated here):
- Seat roles and standing rules: `docs/RULEBOOK.md` sections 2.6 and 2.7 (`docs/RULEBOOK.md` wins on rules).
- Codex PC lanes (up to twelve local lanes A to L, C to L code only, `gpt-6.2-sol` pinned in `tools/pc/codex_issue.bat`, results under `board\issue-N\`): [PC playbook](../../docs/playbooks/pc.md#codex-lanes).
- Shared PC harness and Board operating notes for all seats: `.claude/rules/pc-harness.md` and `docs/playbooks/pc.md`.
- Dispatch claim contract (issue 880, RULEBOOK 2.4): set the `running` label and status comment before work starts; if a job is already claimed or its delivery branch already exists on GitHub, do not run it and tell the Board. Same-step close (R288), body brief (R281), Artoo technical reviews (R295, general sweeps on issue 906).
- Muse starts its own runs via its GitHub watcher (every 2 minutes, `muse` label, `auto_pr` on every branch except `muse/wip-*`); no concept pictures (R451).
- PC chores are the Board's own (no heavy job while Ryan is playing; deletes follow RULEBOOK 3.3 and `HANDOFF.md` section 0).

Seat history: Nov 13 to Nov 28 in `docs/archive/LOOP_history_2026-11-30.md`; Dec 6 to Dec 9 seat table, older seat bullets, older Nov traps, and appended handoff lines in `docs/archive/LOOP_history_2026-12-09.md`.

## How a run works

1. Read HANDOFF.md section 0, then only the part of this file the run needs (The seats when dispatching).
2. Board check: open PRs, open issues and labels (gh api REST, never GraphQL). PC queue folders only when a PC job is running.
3. Review each new PR yourself, by diff, never by title, then sweep its impact (R129): every caller of each changed function, save and old-profile behaviour, the JS and Godot twins, every UI path that shows it, which tests actually ran in CI. Check claims against the done-when, look at the shots. Read the PR's Artoo comments on its current head commit and settle each (verify against live main; evidence, not rulings; R295). Merge if good; hold what Holds lists; file a follow-up for anything the sweep finds. Outside-check conditions still open at merge become issues (the PR 680 form) or a line in the PR's FINDINGS row, so none rides on memory (Muse audit 706 finding 10).
4. Release the next job only to a live seat, one at a time. Before releasing, check it is not already queued or running.
5. Anything for Ryan goes under "Waiting on Ryan" with a pick and plain trade-offs. In an unattended run use one PushNotification, never AskUserQuestion.
6. Tell Ryan only when something lands or needs him: two lines and one image.
7. Add the batch's LATEST file and commit it to main under RULEBOOK 2.4. Push with timeout 90. Stop.
8. One send_later check only when a job or a limit reset lands well before the next look. Never chain them.

## Current state

Open [loop/](loop/) for LATEST files or run `node contrib/opus/tools/board_logs.js LOOP.md` for this page with the newest 15 entries. Name each file with its UTC timestamp, like `2026-12-02T2140Z.md`, with an optional `-name` before `.md` if two notes share a minute. Put one LATEST line in each file.

Pre-split history is in `docs/archive/loop/` and `contrib/opus/LOOP_LOG.md`.

<!-- latest -->

## Waiting on Ryan

Live items waiting on Ryan live in `HANDOFF.md` section 0. Older answered items are in `docs/archive/LOOP_history_2026-11-14.md` (R254 to R268) and `docs/archive/LOOP_history_2026-12-09.md`.

## Known traps
- Shared PC Board operating notes (publish overlap rule, never pull a queued `.bat`, CRLF labels, 40-hex relay SHA check via `git ls-remote`, WMI launch outside the session, `staged` vs `shared` vs `solo`, `JW_STEP` no parens, `6.9a` first in effects briefs, read back PC writes, never change effort or model mid-thread) live in `.claude/rules/pc-harness.md`. Retired Nov 7 to Nov 19 bridge and one-off traps were archived to `docs/archive/LOOP_history_2026-12-09.md`.
- Copy `.bat` files from the working tree, never from `git show` (it prints LF; `.gitattributes` makes CRLF on checkout).
- A two-ship PC job runs one cmd per ship (stage 3 kept the first ship's CAMJ). A `q_` file that waits blocks the serial queue: wait inside the started window instead. Never merge on a wait loop that timed out.
- A fresh workhorse checkout has no `godot\gen` hulls and no `godot\assets\ships` (both PC-built and ignored by git), so capture probes draw placeholder blocks (run 6 of #281 pushed with no new captures for this reason). Any capture job's brief must name a checkout to copy them from (for example `work217\issue-281-deepseekpro\20261109_113656\repo\godot`) and must say: if the probe shows blocks, stop and report.
- A4 ship files (glb and maps) live only in `build\godot\assets\ships\<code>\` on the PC, out of git by design. A fresh clone builds textureless or old hulls unless they are copied in before its Godot import (`tools/pc/jobs/bench207_scene_gate.bat` shows the copy, import and rebuild order).
- Ryan may want the GPU while a job is queued: write the job to wait for a go file (`opus207\go.txt` in the #207 job) and commit the file when he says go.
- A Board push to a codex/, muse/ or work/ branch makes auto_pr rewrite that PR's text from the new commit message, dropping the worker's evidence and its closing line (Nov 15, PRs 702 and 714). Save the body first (gh api .../pulls/N --jq .body) and restore it with the Board's note added.
- Since PR #400 (Nov 10): every GDScript file under godot/**/test/ must have a line in godot/tools/ci/godot_checks.txt, or the 'Godot game checks' job fails at its list step and names the file. A PR that adds a test script adds its line (class headless or gpu). A branch cut before PR #400 still carries the old workflows until main is merged into it: its bot-opened pull request still makes one held phantom run (list actions/runs?status=action_required and delete the zero-job run before merging to spare Ryan the email). Open ruling: godot/fx/test/damage_surface_check.gd is pinned to the shipped fire caps (4, 8, 12 per ship by weight) where the R80 research asked for 1, 2, 3; decide it with the damage look in the effects track (issue 405).
- Helper PC jobs and ship build runs: see `docs/playbooks/pc.md` (proof jobs, GPU queue, relay-2 in `voidsworn-relay-2`) and `docs/ship_pipeline/ship_job/README.md` (`ship_job.bat`).
- A later push on codex/, muse/ or work/ now refreshes the PR text (PR 594). The docs README is still not rewritten by later runs: read the newest run's own last.md before judging what a run did.
- Braking thruster puffs (fx_ship.gd _rcs) sit at bounding box corners, so on thin or towered hulls they float in empty space (R153). Any capture of a hit shows them about a quarter second after impact. Do not mistake them for weapon gas.
- GitHub closing words in any commit that lands on main (fix, fixes, close, closes, resolve, resolves followed by #N) close that issue or PR, even inside a LOOP or FINDINGS message: the board's own commit 1429ca3 ('runner model id fix #320') closed PR #320 on Nov 9. Write 'PR #N' or 'see #N' instead.
- Standing issue #256 (Muse outside check) gets closed by any PR that says 'Closes #256'; reopen it and ask for 'Refs #256'.
- Never list queue\logs, queue_b\logs, queue\done or big shots folders recursively; they are huge. Stage the one file you need.
- Computer use (R126): File Explorer at click tier; double-click a .bat in Downloads\voidsworn_test, then computer_release_lock straight away (it hides Ryan's other windows while held). Never while he is gaming. Take a screenshot before EVERY click (never chain clicks blind; a vanished window put a double-click on the desktop). Access lapses after 30 idle minutes (re-request). Explorer opens on the 27GL850 monitor.
- A duplicate run of an already merged job force-pushes the branch and auto_pr opens a new PR: close it with a note, do not merge.
- Usage limit: result.txt says "usage limit hit, left on the board to retry"; grep log.txt for "try again at" (Central time). Do not requeue by hand.
- Codex's cap per run is CODEX_CAP (default 21600 s, six hours, in codex_issue.bat; RULEBOOK 3.5). Heavy GPU bake-offs can need two runs: back up the branch (git push origin origin/codex/issue-N:refs/heads/opus/issue-N-run1), add a resume note to the issue body, close the PR, drop N from queued.txt.
- GitHub's PR list can lag a few minutes after a close, and the board then re-adds the number to queued.txt. Check on the next run.
- Never put |, &, < or > in job arguments. Job .bat files are CRLF (`.claude/rules/pc-harness.md`).
- git push from the sandbox can hang: wrap in timeout 90 and retry once.
- gh GraphQL is blocked: use gh api REST (pulls, issues, merges). Branch deletion and repo settings are refused by the proxy.
- auto_pr duplicate guard (issue 3512): while an open non-look build PR already tracks issue N, auto_pr skips opening a second build PR and posts a notice comment on the existing PR, so a deliberate second build arm (for example work/issue-N-deepseek) needs a PR opened by hand; explicit -look and -clips review-record arms still auto-open.
- Questions for Ryan go in chat or this file, never as GitHub tags. Plain words, no em dashes, no human-hour estimates (R99).
- New ships only (R323, Ryan Nov 18): replace every old A4 hull with its newer recipe build as fast as the lanes allow, and brief no paint, finish, effect or fix work on an old A4 hull that has a replacement. Old hulls without one stay as they are until their build exists. Each brief names which hull it touches.

## Playtest exe recipe (lane A)

Build one only when Ryan asks for it (R319); a merge is not a reason to build.

Tell Ryan to start the game with Play_Voidsworn.bat or Voidsworn.exe (full graphics). Play_Voidsworn_Safe.bat is the low graphics fallback (gl_compatibility: no sky, glow or planet bakes); on Nov 30 he played it by mistake because it was the only .bat in the folder, and judged the look from it.

Captures (PR 1042, issue 1037): pin origin/main once and use that full SHA for every archive; the tools zip includes tools/picture_font.json. After the sync, run tools\pc\jobs\g2_playtest_capture.bat prepare <full SHA> <git %cI date> and go on to g2_export.bat only on exit 0. After the export passes, run g2_playtest_capture.bat capture "%S%" in a fresh shots folder and pass on its exit code. The stamps then read "built from <commit>" with no git or Python in the build.

Check ship files are unchanged first (git diff --stat <last build hash> origin/main -- godot/assets/ships). Zips from origin/main with `git -c core.autocrlf=false archive` (RULEBOOK 3.7; a CRLF zip broke the Nov 26 build: the fx_shaders.gd tear_strain patch target ends in "\n" and never matched): src1 = godot portraits; src2 = godot audio world; src3 = godot campaign fx main render rules scenes story ui; tools = tools/pc (prefix kept). Copy manifest and mcheck from the last build (build\g2_pt_<hash>_*). Copy the last bat (queue\done\g2_pt_<hash>.bat), replace the hash, rewrite line 2, CRLF. Zips to Downloads\voidsworn_test\build\, bat to Downloads\voidsworn_test\queue\. Results in shots\g2_pt_<hash>\result.txt (expect MANIFEST OK, export exit 0, title and battle exits 0). About 20 minutes.
