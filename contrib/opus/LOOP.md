# Board loop state (LOOP.md)

## Cold start: read these three files first (R602)

A new Board, Engine Room or Desk thread knows nothing. Read these in order before anything else:

1. [ ] **`HANDOFF.md` section 0**: who chairs, main's commit, what is open and what waits on Ryan.
2. [ ] **The end of `C:\Users\rcbai\Downloads\voidsworn_test\desk\decisions.json`**: Ryan's newest picks are last in `locked`. Read at
   least the last ten. Copy a pick that its issue body does not have yet into that body (RULEBOOK 2.4).
3. [ ] **`C:\Users\rcbai\Downloads\voidsworn_test\desk\board_state.json`**: live tracks, lanes and `needs_ryan`. If
   `last_updated_at` is over an hour old, ask GitHub instead.

Then check the open PRs and issues live with `gh api`. GitHub wins on what is open. `docs/RULEBOOK.md` wins on rules, so use
its section 2.10 when an older page gives other review counts. Issues 4735 to 4738 have landed, and one agent with no context
has tested this checklist (Dec 26 2026, issue 4769). `HANDOFF.md` section 0 says where to find the live Desk and Engine Room threads.

**The Board owns merge decisions (RULEBOOK 2.1).** See HANDOFF.md section 0 for the current occupant. Workers never merge their own PRs.

## Standing Desk rules (R602)

These hold in every thread until Ryan changes them.

- **Never chain sleep timers inside an active Chair turn.** No `sleep`, wait loop or repeated timer to pass the time. End the
  turn cleanly, so a queued message from Ryan's Desk wakes you at once. One check-in may be booked as the turn ends (duty 10).
- **HUMAN-EYE-FIRST-1.** Every UI mockup and screen passes the Zero-Sentence Test at the top of the
  [UI craft skill](../../.agents/skills/voidsworn-ui-craft/SKILL.md) before Ryan sees it.
- **VISUAL-STREAM-1.** Show Ryan's Desk the RTX 1:1 proof pictures of a visual or UI track as soon as that track lands on main.
  Never save them up for one big batch. One exception: while an overnight quiet-Desk directive in `decisions.json` is active
  (such as `PLAYTEST10-OPTION-B-OVERNIGHT`), the proofs wait for the morning check-in.
- **NO-EARLY-EXPORT-8.** Make no in-between Export 8. Keep landing the backlog on main. Then make one clean, final staged export
  and run the 8 of 8 Visual Gate on it. The same holds for Playtest 10: no in-between exports, one clean final staged export.
  The warm preview in `build\latest-playable\` is no milestone and does not count (R603, "Playtest builds" below).
- **Disk (R603).** Free space on C: has four floors, and RULEBOOK 3.3 has the table: 160 GB for an overnight burn, 120 GB to
  launch a lane, 75 GB is the emergency stop, and 30 GB is the runners' own job floor. Below 120 GB clean up under RULEBOOK 3.3
  before adding worktrees or builds.
- **Process freeze until Jan 3 2027 (R603).** No PR for a new workflow, pipeline or governance rule, except an emergency fix of
  a broken gate. At least 90% of agent runs go to game work.
- **Review debt (R603, issue 5347).** Read `review_debt` in the probe's digest as a per-family queue warning (not a global
  launch freeze). Clear backed-up reviewer family queues first while unaffected tracks keep moving (RULEBOOK 2.10).
- **Lanes.** Run at most 8 to 10 builder lanes at once, on files that do not overlap. Only one lane at a time may write each of
  `tables.json`, `rules.gd`, `battle.gd`, `campaign_ui.gd` and `shipyard.gd`.
- **Local Godot.** A 4-slot semaphore: at most four headless Godot check runs at once on the PC, over all seats together.
- **Imports.** Never copy `.godot/imported` and never run `godot --import`. Use `tools/ci/run_local_godot_check.ps1`, which
  brings its own imports.
- **Blind reviews.** Start each one with `isolation: "shared"`, so it reads the pinned commit with `git show` in the
  checkout that is already there and makes no new worktree. It stays read-only.
- **Friction.** When a task lost two minutes or more to the pipeline, log one line in `desk/telemetry/friction.jsonl` (tool and
  probe: issue 4738). `pr_preflight.js`, `run_local_godot_check.ps1` and `review_verdict.js` log their own stops, so do not repeat
  those (R603). The probe wakes an Accelerator only when a limit is really broken, and the Accelerator is strictly
  read-only (RULEBOOK 2.10).

## The Board's standing duties (Ryan, Nov 11 2026, R194)

Ryan: "there's a ton still open so I don't want to lose that context and track as we go through. Can we ensure the new board has the required instruction and responsibilities to look through everything and merge, clean, audit, review as needed? The station is a good example of something we already aligned on but is still sitting there. I don't want to lose prior work because of everything else going on."

What went wrong before: each new push of work (an audit, a new look, a concept round) took the whole Board, and things already agreed with Ryan were left open behind it. The station (issue 373) has a full brief, Ryan's rulings behind it and a "blocked" label whose reason (wait for the ship recipe to be proven) lapsed when the recipe was proven. Nobody looked.

The Board owns the WHOLE board. These duties hold for every Board thread, whatever model runs it.

0. **Act, then report (R202).** Ryan: "you own the codebase and github. you are my orchestrator and control the building... act autonomously and engage me as needed for design, key decisions and reviews... when decisions or context conflict or are unclear, come to me with questions." Start agreed work without asking; pick the seat; ask him only for design, key decisions, reviews of what he will see, and conflicts or unclear context.

1. **Keep the open work ledger.** The ledger is GitHub itself: every open issue and every parked pull request (issue 788). The Board's judgment per item lives in the issue body, rewritten, never appended (the old generated ledger file and its nightly workflow were retired Nov 24, issue 1506). Each issue body carries: the track; what Ryan has already decided about it, with the ruling ids and his words; what is already built; what it waits on, AND WHETHER THAT IS STILL TRUE; the next step; and a verdict: START NOW, WAITING ON (the named thing), FOLD INTO (another issue), or CLOSE (done, or superseded by what). Read each issue and the rulings it cites before writing its verdict: never judge from the title. Send Ryan the summary, "agreed and waiting" first.
2. **Look through everything, every board check.** Merge what is green and reviewed. Review every pull request by its diff and, for anything visual, by its pictures. **Cohesion check (Ryan, Nov 19, R333):** a fix or look change lands in the shared place every ship or system of that kind reads (the faction kit or paint stack, the shared parts library, the shared pipeline helper, the Godot rule files and their tables), never in one sheet or one script alone; the PR says which other ships or systems pick it up and how they get it (rebake, rebuild, next build). A PR that fixes one ship only is returned unless the PR body says why it is ship specific. Then read the ledger: an agreed item whose blocker has lapsed is started, or a reason is written in its row. Nothing sits silently. When new work arrives, it gets a row in the ledger and takes its place in the order; it does not push agreed work out of sight.
3. **Merge.** Only on green checks. Record merges in the batch's LATEST file. A ruling says "landed" only after its PR has merged; until then it says "waits on PR N" and the Board edits its file in the merge step (Nov 18: R309 said PRs 943 and 864 had landed while both still waited on their outside check). When two branches touch the same file, merge one; bring main into the other only if git reports a real conflict (CI already tests the merged tree), then wait for green (R532).
4. **Clean.** When a ruling changes something, carry it back, in the same job, into the playbook or document it corrects (Muse's finding of Nov 11: corrections were filed in the log and never reached the document builders read). Close or fold issues a ruling has overtaken, with one line saying by what. Archive, never delete. Run `node contrib/opus/tools/doc_check_tests.js` before pushing an entry document.
5. **Audit.** Check every outside finding against the repo before acting on it, and name the root cause, not only the symptom. Check the Board's own rule books for the same fault. Check the arithmetic.
6. **Review.** Assign independent review under RULEBOOK 2.2, 2.10 and 3.13. Read the review tier with `tools/ci/review_tier.js`, return a PR that bundles features, and use round 3+ telemetry to decide when to split (all in 2.10, R597, R602, issue 5347). Only real blockers hold a green PR. Log nits and theoretical edge cases as a follow-up note or issue, and at round 3 or later split first when helpful: what passed lands and the rest becomes its own issue (R600, R602). The Board looks at every picture itself before Ryan sees it, with the code name written on it.
7. **Record.** Follow RULEBOOK 2.15 for rulings and Board notes. HANDOFF.md is rewritten when the thread gets long.
8. **Ryan.** Plain words, the answer first, your pick and why, pictures one per item with names on them, no taller than 720 px, plus full-size close crops of the detail that matters (R556), no human-hour estimates. Only message him when something lands or needs him. He should never have to ask what happened to something he already agreed.
9. **Pace.** Opus helpers are not capped while Ryan's ultra plan clears the backlog (Ryan, Nov 19); the sandbox disk is the other limit. One Codex job per lane (up to twelve lanes, RULEBOOK 2.7); GPU work is sized to the job and the 5080 by RULEBOOK 3.4 (R293), not a fixed count, with frame-time measurements solo and gpu_go.txt winning; these are separate limits. Deleting on Ryan's PC follows RULEBOOK 3.3.
10. **Pick up finished jobs (R313; rewritten Nov 30 2026, R488).** No backstop task (off since Nov 26). The Board books a check-in only while a PC result is actually due, set from when that kind of job usually ends, and spaces each repeat check-in further apart; otherwise a PR event, the PC stall watcher or Ryan wakes it. It subscribes to every worker PR as soon as it opens. A finished job's PR is reviewed and the lane given its next job in the same turn. Chain and lane bats that wait on another write their first log line as "waiting for <exact log file>.txt" (for example "waiting for codex_chain_16f.txt"), so mission control can link the successor; a stopped chain logs "cancelled by the Board" or "paused by the Board". Big logs, large diffs and picture batches go to a short-lived helper that returns a summary, so the bulk never sits in the Board's long context. Why: on Nov 17 two GPU jobs sat about 45 minutes unseen (R313); by Nov 30 the stall watcher and PR events caught finished jobs, and 20-minute no-news turns on a long Board context cost more than they found (workflow round 2, items 3 and 4).

## The seats: who does what and how each is started (rewritten Nov 15 2026 from the Nov 14 update, R250; older seat text is in docs/archive/LOOP_history_2026-11-14.md)

**Live routing (dated; the newest dated line wins, R569):** The live Board Chair and the live seat ownership for every
seat (Board, worker builds, visual and technical review) live in [HANDOFF.md](../../HANDOFF.md) section 0, so staffing never
drifts in four places. Standing seat rules and model pins live in RULEBOOK 2.6 and 2.7; the model families that run worker
builds and reviews are governed by R577 (Dec 12 2026, superseding R563 and R574). Full cross-family PR review is active
(R501, R532, R577): nobody reviews their own work, and Codex Astra builds are reviewed by Claude/Opus or Neon.

**Hybrid seat routing (R597, Dec 24 2026; R603, Dec 27 2026):** Opus is the primary coder. The one Tier 1 review of code, math or
tooling goes to Opus or Astra, never to the author's family, so Astra reads what Opus built. Neon reviews visuals, UI look and
docs, and chairs the Board while HANDOFF.md section 0 names it.

**Review tiers and rounds (R602, Dec 26 2026).** `docs/RULEBOOK.md` section 2.10 has the full rule. In short:
- **Tier.** From a checkout of main run `node tools/ci/review_tier.js --base origin/main --head <SHA> --issue <N>`. 0A needs no
  seat, 0B one light pass, Tier 1 the pre-audit and one focused blind review, Tier 2 the pre-audit, a differential or property
  test and two blind families.
- **Size (R603, issue 5347).** More than 1000 added source lines fails `pr_preflight.js` (non-blocking warning above 500;
  ship build sheets, kit scripts, and audio/data manifests are exempt). Split the PR. If it cannot be split, the Chair allows
  the PR with a PR comment: the reason, then `<!-- vs-chair action=allow_size -->` as the last line (legacy `at=<full SHA>`
  is also accepted and stays valid across follow-up fix pushes on the PR).
- **Coverage.** One of the two Tier 2 seats is always Opus or Astra, whichever did not build it. There is no arbitrary
  `issue % 10 === 0` random 10% Tier-2 escalation, and non-high-risk file deletions stay at their path tier.
- **Rounds** (R1, R2 and R3 are review rounds here, not rulings). R1 Reach Sweep: every reviewer lists the other callers and
  users of what changed. R2 Scope Freeze: from round 3 on nothing new holds a PR except a proved blocker. From round 3 on,
  `pr_preflight.js` reports round count as informational telemetry without hard auto-blocking so the Chair decides when to
  split; explicit `action=hold` tags remain enforced. Call back only the seat that blocked.
- **Chair ruling.** A PR comment whose line 1 is `Chair Gate: cleared` or `Chair Gate: hold` and nothing else. The reason goes
  below. The last line is `<!-- vs-chair action=clear round=<n> at=<full SHA> -->`, or `action=hold`.
- **Batches.** Up to 6 ready PRs when all are Tier 0A, 0B or 1, and up to 3 when any is Tier 2.

**Pre-audit before the push (R600, Dec 26 2026):** On every non-trivial PR the builder, whatever its seat, runs a fresh read-only
adversarial pre-audit on its local `git diff origin/main...HEAD` and settles the findings before pushing. RULEBOOK 2.10 lists the
files and tiers that need it. Tiny tier 0, pure-docs and single-file lint PRs skip it. Put it in the brief when you
dispatch such a job. It never replaces the blind review.

**Live shift and caps:** read [HANDOFF.md](../../HANDOFF.md) section 0 for who runs the board now, current usage/reset status, review lanes, active caps, and what waits on Ryan. Do not duplicate a live seat state table here.

**Durable seat rules and launch pointers** (live sources, not duplicated here):
- Seat roles and standing rules: `docs/RULEBOOK.md` sections 2.6, 2.7 and 2.7a (`docs/RULEBOOK.md` wins on rules).
- Codex PC lanes (up to twelve local lanes A to L, C to L code only, `gpt-6.3-astra` by default unless `CODEX_MODEL` is set in the environment, see `tools/pc/codex_issue.bat`, results under `board\issue-N\`): [PC playbook](../../docs/playbooks/pc.md#codex-lanes).
- Shared PC harness and Board operating notes for all seats: `.claude/rules/pc-harness.md` and `docs/playbooks/pc.md`.
- Dispatch (issue 880, RULEBOOK 2.4). Check for merged work first (R288). Stop and tell the Board about a duplicate claim or a branch already present on first dispatch. Only assigned same-prefix resumes go through the runner's 2.4 checks for foreign branches, Base and merged work. Set and verify `running` and one owned status comment before starting. Keep the brief in the body (R281). Artoo's general technical sweeps go on issue 906 (R295).
- Muse's watcher checks the `muse` label every two minutes. No concept pictures (R581, superseding R451) or PR reviews (R541). Check `branches.autoPr` and `branches.checks` in `tools/pc/facts.json` separately. See `tools/ci/plan.js` for routing and RULEBOOK 2.4 for Claude dispatch and duplicate matching.
- PC chores are the Board's own (no heavy job while Ryan is playing; deletes follow RULEBOOK 3.3 and `HANDOFF.md` section 0).

Seat history: Nov 13 to Nov 28 in `docs/archive/LOOP_history_2026-11-30.md`; Dec 6 to Dec 9 seat table, older seat bullets, older Nov traps, and appended handoff lines in `docs/archive/LOOP_history_2026-12-09.md`.

## How a run works

1. Read HANDOFF.md section 0, then only the part of this file the run needs (The seats when dispatching).
2. Board check: open PRs, open issues and labels (gh api REST, never GraphQL). PC queue folders only when a PC job is running.
3. Check each new PR's size and review tier against RULEBOOK 2.10 (R597, R602). Review it yourself, by diff, never by title, then sweep its impact (R129): every caller of each changed function, save and old-profile behaviour, the Godot rules and their saved results, every UI path that shows it, which tests actually ran in CI. Check claims against the done-when, look at the shots. Read the PR's Artoo comments on its current head commit and settle each (verify against live main; evidence, not rulings; R295). Merge if good; hold what Holds lists; file a follow-up for anything the sweep finds. Record outstanding checks in the issue body or a follow-up issue (Muse audit 706 finding 10).
4. Release the next job only to a live seat, one at a time. Before releasing, check it is not already queued or running.
5. Mark open questions under RULEBOOK 2.4. Batch non-urgent decisions in chat with a pick and picture (1.8).
6. Tell Ryan only when something lands or needs him: two lines and one image.
7. Add the batch's LATEST file and commit it to main under RULEBOOK 2.4. Push with timeout 90. Stop.
8. One send_later check only when a job or a limit reset lands well before the next look. Never chain them.

## Current state

Open [loop/](loop/) for LATEST files or run `node contrib/opus/tools/board_logs.js LOOP.md` for this page with the newest 15 entries. Name each file with its UTC timestamp, like `2026-12-02T2140Z.md`, with an optional `-name` before `.md` if two notes share a minute. Put one LATEST line in each file.

Pre-split history is in `docs/archive/loop/` and `contrib/opus/LOOP_LOG.md`.

<!-- latest -->

## Waiting on Ryan

Live items waiting on Ryan live in `HANDOFF.md` section 0. Older answered items are in `docs/archive/LOOP_history_2026-11-14.md` and `docs/archive/LOOP_history_2026-12-09.md`.

## Known traps
- Shared PC Board operating notes (publish overlap rule, never pull a queued `.bat`, CRLF labels, 40-hex relay SHA check via `git ls-remote`, WMI launch outside the session, `staged` vs `shared` vs `solo`, `JW_STEP` no parens, `6.9a` first in effects briefs, read back PC writes, never change effort or model mid-thread) live in `.claude/rules/pc-harness.md`. Retired Nov 7 to Nov 19 bridge and one-off traps were archived to `docs/archive/LOOP_history_2026-12-09.md`.
- Copy `.bat` files from the working tree, never from `git show` (it prints LF; `.gitattributes` makes CRLF on checkout).
- A two-ship PC job runs one cmd per ship (stage 3 kept the first ship's CAMJ). A `q_` file that waits blocks the serial queue: wait inside the started window instead. Never merge on a wait loop that timed out.
- Fresh checkouts include tracked files under `godot/assets/ships` (manifest, props and detail assets) but can lack generated hull GLBs and maps. Use the staged slot or private fleet procedure in `docs/playbooks/pc.md`. Name the fleet source in the brief and preserve tracked inputs. If the probe shows placeholder blocks, stop and report.
- Ryan may want the GPU while a job is queued: write the job to wait for a go file (`opus207\go.txt` in the #207 job) and commit the file when he says go.
- Start the PR body with this exact line and keep the evidence below it (R281):
  `<!-- kept on refresh: notes and evidence below -->`
  Check the refreshed body. Use only `Refs #N`.
- Plain `*_check.gd` and `*_test.gd` files under Godot test folders are discovered by name. List exceptions in
  `godot/tools/ci/godot_checks.txt` under RULEBOOK 12.3 (R595).
- Helper PC jobs and ship build runs: see `docs/playbooks/pc.md` (proof jobs, GPU queue, relay-2 in `voidsworn-relay-2`) and `docs/ship_pipeline/ship_job/README.md` (`ship_job.bat`).
- The docs README is not rewritten by later runs: read the newest run's own last.md before judging what a run did.
- Braking thruster puffs (fx_ship.gd _rcs) sit at bounding box corners, so on thin or towered hulls they float in empty space (R153). Any capture of a hit shows them about a quarter second after impact. Do not mistake them for weapon gas.
- Cite issues as `Refs #N` even in Board bookkeeping commits (RULEBOOK 2.5).
- Standing issue #256 (Muse outside check) gets closed by any PR that says 'Closes #256'; reopen it and ask for 'Refs #256'.
- Never list queue\logs, queue_b\logs, queue\done or big shots folders recursively; they are huge. Stage the one file you need.
- Computer use (R126): File Explorer at click tier; double-click a .bat in Downloads\voidsworn_test, then computer_release_lock straight away (it hides Ryan's other windows while held). Never while he is gaming. Take a screenshot before EVERY click (never chain clicks blind; a vanished window put a double-click on the desktop). Access lapses after 30 idle minutes (re-request). Explorer opens on the 27GL850 monitor.
- A duplicate run of an already merged job force-pushes the branch and auto_pr opens a new PR: close it with a note, do not merge.
- Usage limit: result.txt says "usage limit hit, left on the board to retry"; grep log.txt for "try again at" (Central time). Do not requeue by hand.
- Codex's cap per run is CODEX_CAP (default 21600 s, six hours, in codex_issue.bat; RULEBOOK 3.5). Heavy GPU bake-offs can need two runs: back up the branch (git push origin origin/codex/issue-N:refs/heads/opus/issue-N-run1), add a resume note to the issue body, close the PR, drop N from queued.txt.
- GitHub's PR list can lag a few minutes after a close, and the board then re-adds the number to queued.txt. Check on the next run.
- Never put |, &, < or > in job arguments. Job .bat files are CRLF (`.claude/rules/pc-harness.md`).
- git push from the sandbox can hang: wrap in timeout 90 and retry once.
- Use `gh api` REST (RULEBOOK 2.5). The PC auto-merge command in 2.2 is the only GraphQL exception. The proxy refuses branch deletion and repo settings.
- auto_pr duplicate guard (issue 3512): while an open non-look build PR already tracks issue N, auto_pr skips opening a second build PR and posts a notice comment on the existing PR, so a deliberate second build arm (for example work/issue-N-deepseek) needs a PR opened by hand; the -look and -clips workflow exemptions do not authorize review-record PRs. A skipped arm fails the exact PR head check.
- Questions for Ryan go in chat or this file, never as GitHub tags. Plain words, no em dashes, no human-hour estimates (R99).
- New ships only (R323, Ryan Nov 18): replace every old A4 hull with its newer recipe build as fast as the lanes allow, and brief no paint, finish, effect or fix work on an old A4 hull that has a replacement. Old hulls without one stay as they are until their build exists. Each brief names which hull it touches.

## Playtest builds (R603)

RULEBOOK 3.12 has the table of the three build folders. In short:

- **`build\export`** is the official milestone: 8 of 8 on the Visual Gate and Ryan's pick.
- **`build\export-<N>-staged`** is the candidate for milestone N. Make one only when the backlog for it is on main (NO-EARLY-EXPORT-8).
- **`build\latest-playable\`** is the warm preview of work in progress. `tools\pc\jobs\refresh_latest_playable.ps1` builds it from
  green main and the newest built ships and swaps it in. It changes nothing unless `gpu_go.txt` is cleared, the game is closed and
  120 GB is free on C:.
  Ryan starts it with `Play_Latest_WIP.bat`, and it keeps its own saves in `wip_profile`. Never judge a milestone by it.

Tell Ryan to start a milestone with Play_Voidsworn.bat or Voidsworn.exe (full graphics). Play_Voidsworn_Safe.bat is the low graphics fallback (gl_compatibility: no sky, glow or planet bakes); on Nov 30 he played it by mistake because it was the only .bat in the folder, and judged the look from it.
