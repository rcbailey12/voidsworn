# Duet audit verification for issue 2673

**25 confirmed, 7 wrong, 2 already fixed.** The two runner findings have different consequences. An issue requesting low effort is refused before a model starts. Normal Codex lanes already fetch selected branches. The saved-results CI check that Duet called missing also runs on main.

I compared Duet’s report at `f2577921` (audit base `3a4ed12f`) with the runner’s main commit `bff5adb53bfb247402fa0e74bda58aa13d17fa71`. The audit commit and the assigned main commit carry the same audit file. Evidence links below point to the original main lines, before this patch. Each verdict addresses the actionable claim. File contents, issue text, branch counts and the two queue log samples were observed directly. Where a verdict depends on an inference, its limit is stated. Issue evidence comes from Board-authored bodies. [Duet report](https://github.com/rcbailey12/voidsworn/blob/f257792183b02e2acc0361aa24daec17709c43e4/contrib/opus/reviews/rules_audit_1202/duet_rules_tools_audit_1202.md) · [Job brief](https://github.com/rcbailey12/voidsworn/issues/2673)

## Rules and seats

| Finding | Verdict | Evidence on main | Fix size and disposition |
| --- | --- | --- | --- |
| P1-01 | confirmed | The lane table still says “G to J pending setup” while the handoff reports all twelve live. The handoff also calls R516 newest and names a different Board thread from the table. Both documents are dated. The claimed third thread name comes from private memory. [contrib/opus/LOOP.md:38, 40, 43](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/LOOP.md#L38) · [HANDOFF.md:3, 6, 45](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/HANDOFF.md#L3) · [contrib/opus/FINDINGS.md:512](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/FINDINGS.md#L512) | Small seat edits here. A generated handoff or seat registry is a separate Board design. |
| P1-02 | confirmed | The review order and portrait handoff are missing in 2.6. The claim that all four facts exist only in memory is too broad. Main already assigns “Codex image generation” to portraits, records the T3 Antigravity provider and the Opus fallback, and records R515 to R518. The Board’s issue bodies and PC dispatcher supply the missing detail below. [docs/RULEBOOK.md:201, 202, 254](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/RULEBOOK.md#L201) · [contrib/opus/FINDINGS.md:418, 505, 506, 507, 508](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/FINDINGS.md#L418) · [contrib/opus/LOOP.md:90](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/LOOP.md#L90) | Small rulebook, playbook and seat edits. Board confirmation for a permanent outage exception or account-switch instructions. |
| P1-03 | confirmed | Claude is told “The plan is” the Nov 10 program. That program itself points to the current work order. The handoff links an external roadmap and a checked-in phase and owner list. Access for other seats was untested. [CLAUDE.md:12](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/CLAUDE.md#L12) · [docs/playbooks/PROGRAM.md:3, 96](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/playbooks/PROGRAM.md#L3) · [HANDOFF.md:7, 13](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/HANDOFF.md#L7) · [contrib/opus/plans/backlog_path.md:19, 67](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/plans/backlog_path.md#L19) · [docs/agents/domain.md:10](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/agents/domain.md#L10) | Small pointer follow-up. A roadmap copy, format split or archive move belongs to the Board. |
| P1-04 | confirmed | “Astra and Muse review each such fix” conflicts with the code-review model in the very next line. Dropping Neon also conflicts with R508 and R516. [docs/RULEBOOK.md:278, 280, 281, 201](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/RULEBOOK.md#L278) · [contrib/opus/FINDINGS.md:491, 492, 498, 506](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/FINDINGS.md#L491) | Small. Section 2.10 now routes the source-and-reach trace by build family and type of work. |
| P1-05 | confirmed | The row says “GPT 6.2 Astra reviews” while the launch notes below already give Sol the code reviews and exclude same-family review. [contrib/opus/LOOP.md:43, 55](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/LOOP.md#L43) · [docs/RULEBOOK.md:226, 228](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/RULEBOOK.md#L226) · [HANDOFF.md:45](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/HANDOFF.md#L45) | Small. Corrected the live table and lane assignments. |
| P1-06 | confirmed | R483 and R501 still send code reviews to Astra, R495 keeps phase 4 as a gate, and R487 still reads as a faction exception. Section 0.10 requires the old row to be “marked SUPERSEDED”. The lint flags references to rows already marked. It does not discover missing reverse links. Duet did not enumerate 18 further pairs. [docs/RULEBOOK.md:75, 77, 78](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/RULEBOOK.md#L75) · [contrib/opus/FINDINGS.md:473, 477, 485, 491, 492, 505, 508](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/FINDINGS.md#L473) · [contrib/opus/tools/memory_lint_tests.js:73, 86, 117](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/tools/memory_lint_tests.js#L73) | Small text annotations on demonstrated clauses. A lint change or new record format needs a separate job. |
| P1-07 | confirmed | The Nov 30 “about 12 hours” cutoff still reads as current. R513 and R514 date their burn-window exceptions. R520 already answers the Fast question for blocking work while resets are confirmed. [docs/RULEBOOK.md:131, 254](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/RULEBOOK.md#L131) · [contrib/opus/FINDINGS.md:503, 504, 505, 510](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/FINDINGS.md#L503) | Small. Dated the old window beside the R515 gate and marked the post-reset change in R514. No new Fast decision is needed. |
| P1-08 | wrong | The merge permission and review duty are separate. Section 2.2 explicitly covers a “tools-only pull request that other jobs wait on” and still requests the outside check. R452 does not limit the Board’s merge permission to docs. R501 supplies cross-family review. [docs/RULEBOOK.md:133, 135, 136, 137, 281](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/RULEBOOK.md#L133) · [contrib/opus/FINDINGS.md:491](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/FINDINGS.md#L491) | None. A narrower merge exception would need a ruling. |
| P1-09 | already fixed | R519 answers the open seat question with “while its API credit lasts”. Sonnet still gets mid-size work. The four playbooks do name DeepSeek. An older branch number cannot establish that either seat is disabled. [docs/RULEBOOK.md:197, 207](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/RULEBOOK.md#L197) · [contrib/opus/FINDINGS.md:509](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/FINDINGS.md#L509) · [docs/playbooks/effects.md:156](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/playbooks/effects.md#L156) · [docs/playbooks/sound.md:77](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/playbooks/sound.md#L77) · [docs/playbooks/ships.md:748](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/playbooks/ships.md#L748) · [docs/playbooks/deaths_and_hits.md:582](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/playbooks/deaths_and_hits.md#L582) | Small. Reflected the credit condition in the live table. |
| P1-10 | confirmed | “Argon stays off” is still a rule with an end condition. Kimi is explicitly retired in 2.6, and its key installer still exists. These agree about seat status. Removing their history is an editorial choice. [docs/RULEBOOK.md:212, 314](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/RULEBOOK.md#L212) · [tools/pc/kimi_code_key.bat:4](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/kimi_code_key.bat#L4) | Small if the Board retires the text and script separately. |
| P1-11 | confirmed | The job block stops at “muse \| opus” while the issue template includes Neon and the same agent guide already lists its label. [AGENTS.md:28, 47](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/AGENTS.md#L28) · [.github/ISSUE_TEMPLATE/job.md:9](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/.github/ISSUE_TEMPLATE/job.md#L9) · [docs/agents/issue-tracker.md:8](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/agents/issue-tracker.md#L8) | One owner name added to the block. |
| P1-12 | confirmed | The operating note assigns “low for well-specified code” and both runner patterns omit it. The audit’s claim that a normal low job runs at high is wrong. Running the production fixed-block validator on two otherwise identical briefs refused low before prep and accepted medium. [docs/RULEBOOK.md:307, 308](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/RULEBOOK.md#L307) · [tools/pc/runner_common.ps1:1853, 1854, 1902](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/runner_common.ps1#L1853) · [tools/pc/codex_issue.ps1:140, 150, 151](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/codex_issue.ps1#L140) · [tools/pc/codex_issue.bat:163, 185](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/codex_issue.bat#L163) | Small runner and template follow-up after 2458 and 2645. Patch below. |
| P1-13 | confirmed | The pause rule says “B to F”. The script enumerates A to L and work217 in both the scan and the pause pass. [docs/RULEBOOK.md:571](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/RULEBOOK.md#L571) · [tools/pc/pause_all.ps1:28, 222](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/pause_all.ps1#L28) | One lane pointer corrected in 3.11. |
| P1-14 | confirmed | Section 3 occupies 43,165 of the 93,300 bytes in the Git blob (46%). It includes janitor implementation details and “One global look and sound standard”. The suggested 50 KB limit is a design target. [docs/RULEBOOK.md:345, 369, 501, 603, 645](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/RULEBOOK.md#L345) | Large. Board would need to move sections and repair their references. |
| P1-15 | confirmed | The sky rule specifies “About 400 star” pinpoints. R512 and R517 set the stage-dependent Sun, P1 galaxy and ST-B stars. The design already requires two reviews and Ryan’s sign-off before wiring. [docs/RULEBOOK.md:709, 712](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/RULEBOOK.md#L709) · [contrib/opus/FINDINGS.md:502, 507](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/FINDINGS.md#L502) · [contrib/codex/plans/sky_r512_design_1201.md:53, 57](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/codex/plans/sky_r512_design_1201.md#L53) | Small. Added the existing picks and acceptance sheet to 10.11. |
| P1-16 | wrong | The prose still says “Once the Board applies” the patch, but the workflow invokes pr_checks.js on the merged changed paths. The helper already rejects changed saved results without a nonempty Rules change line. A fixture using that helper rejected an empty reason and accepted a nonempty one. [docs/RULEBOOK.md:781, 795](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/RULEBOOK.md#L781) · [.github/workflows/checks.yml:114, 124](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/.github/workflows/checks.yml#L114) · [tools/ci/pr_checks.js:18, 32](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/ci/pr_checks.js#L18) | Small future docs correction to 12.3 and 12.4. Marking the check planned would give the wrong answer. |
| P1-17 | confirmed | LOOP still says “the JS and Godot twins”, gives Nov 8 device-bridge instructions, describes the legacy poller as live, and keeps answered items under Waiting on Ryan. The installer retires the poller Startup entry. [contrib/opus/LOOP.md:75, 99, 100, 101, 104, 128, 133](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/LOOP.md#L75) · [README.md:5](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/README.md#L5) · [tools/pc/autostart_on.bat:23, 24](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/autostart_on.bat#L23) | Small. Corrected the Codex launch and poller lines. Board housekeeping remains for the twins, old bridge limit and answered list. |
| P1-18 | confirmed | The guard sets `BOARD_LOG_TIP_LINTS_ENABLED = false`. The originating Nov 25 list defines F6 as the LOOP roll and 25-line limit. Main has the roll, the hard-limit failure and an actual rolled log. The Board-log workflow is already present. [.claude/hooks/guard.cjs:13, 14](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/.claude/hooks/guard.cjs#L13) · [.claude/hooks/README.md:30](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/.claude/hooks/README.md#L30) · [contrib/opus/tools/loop_roll.js:23, 31](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/tools/loop_roll.js#L23) · [contrib/opus/tools/memory_lint_tests.js:38, 343](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/tools/memory_lint_tests.js#L38) · [contrib/opus/LOOP.md:84](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/LOOP.md#L84) · [.github/workflows/board_logs.yml:4](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/.github/workflows/board_logs.yml#L4) | Small Board rollout. Verify a direct Board-log push with both lints in a worktree before enabling the hook. |
| P1-19 | wrong | Both binding sources say “3 to 5”. The only cited support for 3 to 10 is a private preference. It cannot establish a replacement under 0.10. The private setting remains unverified. [AGENTS.md:104](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/AGENTS.md#L104) · [docs/RULEBOOK.md:75, 106](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/RULEBOOK.md#L75) | None until the Board has Ryan’s words for a change. |
| P1-20 | already fixed | “Cards in chat are better.” R521 retires the Pick Sheet part of R408 and preserves its overnight export clause. The agent guide also directs non-urgent picks to decision cards. [docs/RULEBOOK.md:117, 119, 120](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/RULEBOOK.md#L117) · [contrib/opus/FINDINGS.md:398, 511](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/FINDINGS.md#L398) · [AGENTS.md:106](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/AGENTS.md#L106) | None. |
| P1-21 | wrong | Rule 3.6 says the Board “may double-click” under stated limits. R338 documents Remote Control, and the handoff requires Ryan’s typed words for stopping a process. Neither withdraws the limited click permission. Which channel was active is operational state. [.claude/rules/pc-harness.md:45, 46](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/.claude/rules/pc-harness.md#L45) · [contrib/opus/LOOP.md:116, 131, 132](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/LOOP.md#L116) · [HANDOFF.md:47](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/HANDOFF.md#L47) | None. The Board can record a retirement if Ryan has made one. |
| P1-22 | confirmed | 6.9 requires “baked sims (flipbooks)” for weapon fire and hits. 6.9a accepts authored meshes, textures and baked sims across effects. The scopes overlap. The narrower weapon rule and its video test still matter. [.claude/rules/godot-battle.md:48, 49, 94, 95](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/.claude/rules/godot-battle.md#L48) | Small editorial follow-up if the Board can preserve both requirements. |
| P1-23 | confirmed | The root has 51 tracked JS, Python or HTML files, plus NEXT.md and the two named reports. The README calls browser rules “retired, frozen history”. The count is by extension. It does not establish that all 51 can go. R1 and naming checks still read root files. [README.md:5](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/README.md#L5) · [NEXT.md:3](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/NEXT.md#L3) · [AUDIT_v53H.md:3](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/AUDIT_v53H.md#L3) · [PROGRESS.md:1](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/PROGRESS.md#L1) · [tools/ci/select_checks.js:37, 39, 49, 53](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/ci/select_checks.js#L37) | Large retirement. Trace dependencies before considering moves or removal. |

## Skills, tools and the PC

| Finding | Verdict | Evidence on main | Fix size and disposition |
| --- | --- | --- | --- |
| P2-01 | confirmed | The seven legacy skills say “translate to Babylon.js”. The two active skill trees match. There are 22 SKILL.md files per tree, including one disabled wizard, which accounts for 21 usable skills. [docs/skills/README.md:4](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/skills/README.md#L4) · [.agents/skills/README.md:3, 5, 21](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/.agents/skills/README.md#L3) | Small removal candidate after checking references. Listed only. |
| P2-02 | confirmed | Both source skills say to apply the “ready-for-agent” label. The tracker forbids it, and AGENTS.md already requires reading the house notes first. The conflict is real. The claim that the notes cannot be loaded is too broad. [.agents/skills/to-spec/SKILL.md:19](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/.agents/skills/to-spec/SKILL.md#L19) · [.agents/skills/to-tickets/SKILL.md:63](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/.agents/skills/to-tickets/SKILL.md#L63) · [docs/agents/issue-tracker.md:9](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/agents/issue-tracker.md#L9) · [AGENTS.md:85](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/AGENTS.md#L85) · [.agents/skills/README.md:5](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/.agents/skills/README.md#L5) | Small skill or sync follow-up. Preserve the source and mirror contract. |
| P2-03 | confirmed | The two SOURCE.md URLs pin `abeeaf95` and `f3199da6`. The sync copies local files. The house notes describe vetting. I found no scheduled upstream comparison in the checked-in workflows. Manual refresh remains possible. [.agents/skills/grilling/SOURCE.md:1](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/.agents/skills/grilling/SOURCE.md#L1) · [.agents/skills/godot-verify/SOURCE.md:1](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/.agents/skills/godot-verify/SOURCE.md#L1) · [.agents/skills/README.md:45](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/.agents/skills/README.md#L45) · [contrib/opus/tools/sync_skills.js:28](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/tools/sync_skills.js#L28) | Small process proposal. A recurring upstream job needs a Board decision. |
| P2-04 | confirmed | A mirror and “One skills folder” declaration prove the install layout. This Codex run received the repository skill list and opened its skills. That establishes visibility on this lane. The files and launcher flags alone do not establish Neon discovery. [.agents/skills/README.md:3](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/.agents/skills/README.md#L3) · [tools/pc/codex_issue.bat:185](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/codex_issue.bat#L185) · [.agents/skills/godot-verify/SKILL.md:35](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/.agents/skills/godot-verify/SKILL.md#L35) | Small. Use a Neon session to quote a skill it discovered and identify the path. |
| P2-05 | confirmed | The guard is registered in Claude settings. Even Claude loads it only “in a trusted folder”. The rulebook distinguishes the main ruleset from ordinary push protection. The local Claude hook cannot enforce another seat’s actions. Shared CI already runs across seats. [.claude/settings.json:29, 38](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/.claude/settings.json#L29) · [.claude/hooks/README.md:3, 4](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/.claude/hooks/README.md#L3) · [docs/RULEBOOK.md:84, 87](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/RULEBOOK.md#L84) · [AGENTS.md:31](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/AGENTS.md#L31) | None for the hook. A new required-check ruleset needs Ryan and must account for Board log pushes. |
| P2-06 | confirmed | The poller, dated bridge drop, chain launcher and daemon describe different paths. The daemon is explicitly “not live until the Board's PC proof”. A dated lane queue was already mentioned in LOOP. The current file and format were missing from the playbook. The installed dispatcher and its launch log confirm both. [tools/pc/codex_board.ps1:2, 4](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/codex_board.ps1#L2) · [contrib/opus/LOOP.md:55, 90, 128, 133](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/LOOP.md#L55) · [docs/playbooks/pc.md:240](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/playbooks/pc.md#L240) · [tools/pc/autostart_on.bat:23](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/autostart_on.bat#L23) | Small. Added the dated queue instructions. Board owns poller retirement and the daemon proof. |
| P2-07 | wrong | A normal lane passes `-Branches $jobBranches`. It asks for main, its optional Base, delivery branch and partial. Only the fallback without a branch list fetches all heads and tags. It has real helper callers. A read-only remote listing found 875 heads, 519 under board/, including 348 pc-out and 158 pin. Byte cost per lane was unmeasured. [tools/pc/runner_common.ps1:1491, 1505, 1513, 2319, 2328, 2349](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/runner_common.ps1#L1491) · [tools/pc/helper_clone.ps1:144, 192, 206](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/helper_clone.ps1#L144) · [contrib/opus/FINDINGS.md:512](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/FINDINGS.md#L512) | Small targeted helper proposal below after 2458 and 2645. R522 covers a separate proof-gated prune. |
| P2-08 | wrong | The claimed missing switch exists. Opus explicitly sets “JW_NO_REFRESH=1”. job_wrap refreshes on init and dispatches run steps separately. The watcher does refresh tools_live and build between jobs, each capable of fetching main. There is no per-step or 21-download proof for every job. [tools/pc/jobs/opus_job_head.bat:69, 72](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/jobs/opus_job_head.bat#L69) · [tools/pc/job_wrap.bat:29, 30, 80](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/job_wrap.bat#L29) · [tools/pc/watcher.bat:58, 71, 77](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/watcher.bat#L58) · [tools/pc/lane_tools_refresh.ps1:428](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/lane_tools_refresh.ps1#L428) | Small runner follow-up only if a measured watcher and wrapper chain repeats a fetch. |
| P2-09 | confirmed | The Kimi installer survives its seat. The Neon janitor says “T3 is open” and protects a thread database as well as worktree paths. The alleged 66 GB and its cause are unverified. An open-file check on folders alone would lose the database guard. [tools/pc/kimi_code_key.bat:4](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/kimi_code_key.bat#L4) · [docs/RULEBOOK.md:212](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/RULEBOOK.md#L212) · [tools/pc/janitor_neon.ps1:3, 7, 78, 87, 137](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/janitor_neon.ps1#L3) | Small Kimi retirement decision. Separate cleanup design and safety proof before changing the Neon guard. |
| P2-10 | wrong | “Disk about 187 GB free” is explicitly a post-K/L measurement. The installed dispatcher also logs free RAM at launch. Those samples do not establish sustained CPU, RAM or GPU contention, time spent waiting, or bytes reclaimable on the PC. [HANDOFF.md:45](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/HANDOFF.md#L45) · [docs/playbooks/pc.md:213, 214, 215](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/playbooks/pc.md#L213) | Small measurement follow-up if the Board needs capacity evidence. A new full-machine benchmark was outside this job. |
| P2-11 | confirmed | The production exec line includes “--ignore-user-config”, an unelevated Windows sandbox, approve-for-me and ephemeral mode. Sol and the six-hour cap are conditional defaults. The reach of individual tools and credentials is a separate question. [tools/pc/codex_issue.bat:25, 133, 185](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/codex_issue.bat#L25) | None. |

## Which decisions the sources support

- **Full playtest.** R515 gates the build on phases 0 to 3 and finite content. Sound includes the engine loops and wired Wave H redo. The other 20 portraits have landed and the Glasswrights continue under 2621. Standing work and the phase 0 bug-only smoke build have their own paths. [R515](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/FINDINGS.md#L505) · [HANDOFF.md:15](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/HANDOFF.md#L15) · [2366](https://github.com/rcbailey12/voidsworn/issues/2366) · [2484](https://github.com/rcbailey12/voidsworn/issues/2484) · [2621](https://github.com/rcbailey12/voidsworn/issues/2621)
- **Reviews and portraits.** R516 assigns Neon review and support across visuals, audio and effects, with Muse also reviewing. The Board’s jobs put Neon’s eyes and ears before Ryan’s portrait sheet, weapon clips and sound picks. The sound assignment includes a whole-game cohesion pass. The sky jobs explicitly judge the sky beside ships and effects. The portrait jobs require the approved Codex style and name Neon as reviewer. I found no Board ruling or issue body making the reported “even when Codex is out” wording permanent. Keep the documented Codex assignment. The Board can record a wider outage rule if Ryan confirms it. [contrib/opus/FINDINGS.md:506](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/FINDINGS.md#L506) · [2652](https://github.com/rcbailey12/voidsworn/issues/2652) · [2653](https://github.com/rcbailey12/voidsworn/issues/2653) · [2654](https://github.com/rcbailey12/voidsworn/issues/2654) · [2366](https://github.com/rcbailey12/voidsworn/issues/2366) · [2621](https://github.com/rcbailey12/voidsworn/issues/2621) · [2647](https://github.com/rcbailey12/voidsworn/issues/2647) · [2648](https://github.com/rcbailey12/voidsworn/issues/2648)
- **Sky and deaths.** R517 sets the quality and review gate for the Sun and galaxy. R518 already landed at the death effect author’s point of use, including the faction and acid treatments. Issue 2669 owns the game change. [contrib/codex/plans/sky_r512_design_1201.md:57](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/codex/plans/sky_r512_design_1201.md#L57) · [docs/playbooks/deaths_and_hits.md:124](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/playbooks/deaths_and_hits.md#L124) · [2662](https://github.com/rcbailey12/voidsworn/issues/2662) · [2669](https://github.com/rcbailey12/voidsworn/issues/2669)
- **Neon and queue setup.** R428 and issue 1847 establish T3 Code’s Antigravity provider. Issues 2652 and 2653 name the `t3_neon` clone, Gemini and the Claude Opus fallback. The account-switch menu sequence still needs the Board or Neon to verify it. On the PC, `board\queue_1202.ps1:35` parses the dated text queue and its optional literal `fast` token. Lines 47, 58 and 64 set the tier, set the model and call the lane runner. The dispatch log recorded launches on J and K at 05:08 UTC, with 9.6 and 9.1 GB free RAM. That directly supports the operating note and the limited capacity observation. [R428](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/FINDINGS.md#L418) · [1847](https://github.com/rcbailey12/voidsworn/issues/1847) · [docs/RULEBOOK.md:201](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/RULEBOOK.md#L201) · [docs/RULEBOOK.md:254](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/RULEBOOK.md#L254) · [contrib/opus/LOOP.md:90](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/LOOP.md#L90) · [2652](https://github.com/rcbailey12/voidsworn/issues/2652) · [2653](https://github.com/rcbailey12/voidsworn/issues/2653)
- **FINDINGS marks.** The 23 annotated rows name the clause and its successor. R487 keeps its paint and scale decisions, R501 keeps the different-family rule, and R495 keeps the option of a phase 0 smoke build. R449, R465 and R486 each have a narrower, dated successor. The audit snapshot has 17 of 476 numbered rows containing uppercase SUPERSEDED. On the assigned base, 18 of 480 do. A literal count includes partial changes. The register also contains false search hits. R472 restores R411’s order, R231 does not remove R89’s blind leg, and R370 cites an R365 row missing between R364 and R366. The Board would need the original record to restore R365. [contrib/opus/FINDINGS.md:119](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/FINDINGS.md#L119) · [contrib/opus/FINDINGS.md:257](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/FINDINGS.md#L257) · [contrib/opus/FINDINGS.md:363](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/FINDINGS.md#L363) · [contrib/opus/FINDINGS.md:368](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/FINDINGS.md#L368) · [contrib/opus/FINDINGS.md:453](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/FINDINGS.md#L453) · [contrib/opus/FINDINGS.md:462](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/FINDINGS.md#L462) · [contrib/opus/FINDINGS.md:474](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/FINDINGS.md#L474) · [contrib/opus/FINDINGS.md:499](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/FINDINGS.md#L499)
- **F9 switch.** The Nov 25 list defines F6 as adding the roll script and the `LOOP_HARD=25` lint. Issue 2179 explicitly keeps F9 off for rollout. The presence of both prerequisites gives the Board a concrete switch to test. [F6 and F9 in the original list](https://github.com/rcbailey12/voidsworn/blob/board/duet-wow-1125/contrib/duet/wow_1125/LIST.md) · [2179](https://github.com/rcbailey12/voidsworn/issues/2179) · [.claude/hooks/guard.cjs:14](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/.claude/hooks/guard.cjs#L14)

## Runner patches for after issues 2458 and 2645 merge

1. **P1-12, accept low through the whole job.** Change the allowed set from `(xhigh|high|medium)` to `(xhigh|high|medium|low)` in both the fixed-block validator and the prep parser. Make the validation error, job template and AGENTS fixed block list the same four values. Read the value from the validated fixed block and fail a missing or unknown value. A fixture should follow a low job through validation to `effort.txt` and the exec argument, and prove that an invalid value stops before launch. The existing model probe already requests low. [tools/pc/runner_common.ps1:1853](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/runner_common.ps1#L1853) · [tools/pc/runner_common.ps1:2672](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/runner_common.ps1#L2672) · [tools/pc/codex_issue.ps1:151](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/codex_issue.ps1#L151) · [tools/pc/codex_issue.bat:163](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/codex_issue.bat#L163) · [tools/pc/codex_issue.bat:185](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/codex_issue.bat#L185) · [.github/ISSUE_TEMPLATE/job.md:14](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/.github/ISSUE_TEMPLATE/job.md#L14) · [AGENTS.md:52](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/AGENTS.md#L52)
2. **P2-07, narrow the remaining build caller.** Leave the normal lane on its existing selected-ref path. In the helper build call at line 206 pass `-Branches @('main', $Branch) -Required @('main', $Branch)` to `Update-SharedMirror` and discard the returned names there. This covers a requested pin, preserves main for the local clone and fails a missing requested branch. The unrestricted call at line 192 is for release. Its verifier looks for every output blob in the legacy or private relay mirror. Preserve that proof. Test a fresh and reused helper, an explicit pin, a missing branch and a legacy-only receipt before narrowing any other caller. A blanket exclusion of `board/*` would also exclude wanted pins. [tools/pc/helper_clone.ps1:144](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/helper_clone.ps1#L144) · [tools/pc/helper_clone.ps1:147](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/helper_clone.ps1#L147) · [tools/pc/helper_clone.ps1:192](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/helper_clone.ps1#L192) · [tools/pc/helper_clone.ps1:206](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/helper_clone.ps1#L206) · [tools/pc/helper_clone.ps1:217](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/helper_clone.ps1#L217) · [tools/pc/runner_common.ps1:1491](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/runner_common.ps1#L1491) · [tools/pc/runner_common.ps1:1513](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/runner_common.ps1#L1513) · [tools/pc/runner_common.ps1:2349](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/runner_common.ps1#L2349)

Runner ownership and merge order are recorded in the two job bodies. [2458](https://github.com/rcbailey12/voidsworn/issues/2458) · [2645](https://github.com/rcbailey12/voidsworn/issues/2645)

## Decisions and cleanup left to the Board

- **Already answered.** R519 keeps DeepSeek on cheap, exact fixes until its credit runs out. R520 limits Fast to blockers during confirmed resets. R521 selects batched chat cards. R522 authorizes a separate dry list, then live pruning only for individual tips whose results are saved on the relay or merged. [contrib/opus/FINDINGS.md:509](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/FINDINGS.md#L509) · [contrib/opus/FINDINGS.md:510](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/FINDINGS.md#L510) · [contrib/opus/FINDINGS.md:511](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/FINDINGS.md#L511) · [contrib/opus/FINDINGS.md:512](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/FINDINGS.md#L512)
- **Needs Ryan or Board evidence.** A permanent portrait-outage exception, a change from 3 to 5 scope questions, retirement of the limited computer-use permission, or a new required-check policy on main would change standing instructions. Private settings and other seats’ sign-ins were outside this review. The suggested cloud model-pin trial and Claude prompt audit need the account holder. The Board can request a Neon skill-discovery receipt, PC contention measurements and confirmation of the T3 provider procedure separately.
- **Tool and process proposals.** A generated status file, new decision-record format, periodic upstream skill jobs, Vercel or another board, expiring claims, and Code Mode trials are proposals for separate decisions. The current decision format is a rulebook or playbook edit with a FINDINGS row. The Godot runtime-error investigation has its own job. [docs/agents/domain.md:7](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/agents/domain.md#L7) · [2676](https://github.com/rcbailey12/voidsworn/issues/2676)
- **Removal candidates.** The legacy poller is two files, `tools/pc/codex_board.bat` and `tools/pc/codex_board.ps1`. The old tree is `docs/skills/` with its README and seven skills. The audit also proposes retiring `tools/pc/kimi_code_key.bat`, the root browser files and three historical reports. Confirm callers and CI inputs before any retirement. [tools/pc/codex_board.bat:8](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/codex_board.bat#L8) · [docs/skills/README.md:4](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/docs/skills/README.md#L4) · [tools/ci/select_checks.js:49](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/ci/select_checks.js#L49)
- **Relay branch scope.** The 348 names below match `board/pc-out-*` in this read-only listing. The 158 `board/pin-*` refs are outside R522. This inventory records names only. Proof for the exact current tip of each candidate is still outstanding. [tools/pc/prune_relay_branches.ps1:46](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/tools/pc/prune_relay_branches.ps1#L46) · [contrib/opus/FINDINGS.md:512](https://github.com/rcbailey12/voidsworn/blob/bff5adb53bfb247402fa0e74bda58aa13d17fa71/contrib/opus/FINDINGS.md#L512)

<details>
<summary>348 relay branch names returned by git ls-remote</summary>

```text
board/pc-out-1119a
board/pc-out-1119b
board/pc-out-1119c
board/pc-out-1119d
board/pc-out-1119e
board/pc-out-1119f
board/pc-out-1119g
board/pc-out-1119h
board/pc-out-1119i
board/pc-out-1119j
board/pc-out-1119k
board/pc-out-1119l
board/pc-out-1119m
board/pc-out-1119n
board/pc-out-1119o
board/pc-out-1119p
board/pc-out-1119q
board/pc-out-1119r
board/pc-out-1119s
board/pc-out-1119t
board/pc-out-1119u
board/pc-out-1119v
board/pc-out-1119w
board/pc-out-1119x
board/pc-out-1119y
board/pc-out-1119za
board/pc-out-1119zb
board/pc-out-1119zc
board/pc-out-1119zd
board/pc-out-1119ze
board/pc-out-1119zf
board/pc-out-1119zg
board/pc-out-1119zh
board/pc-out-1119zi
board/pc-out-1119zj
board/pc-out-1119zk
board/pc-out-1119zl
board/pc-out-1119zm
board/pc-out-1119zo
board/pc-out-1119zp
board/pc-out-1119zq
board/pc-out-1119zr
board/pc-out-1119zs
board/pc-out-1119zt
board/pc-out-1119zu
board/pc-out-1119zw
board/pc-out-1119zy
board/pc-out-1119zz
board/pc-out-1119zza
board/pc-out-1119zzb
board/pc-out-1119zzc
board/pc-out-1119zzc12
board/pc-out-1119zzc13
board/pc-out-1119zzc14
board/pc-out-1119zzc15
board/pc-out-1119zzd
board/pc-out-1119zze
board/pc-out-1119zzf
board/pc-out-1119zzg
board/pc-out-1119zzh
board/pc-out-1119zzi
board/pc-out-1119zzj
board/pc-out-1119zzk
board/pc-out-1119zzl
board/pc-out-1119zzm
board/pc-out-1119zzn
board/pc-out-1119zzo
board/pc-out-1119zzq
board/pc-out-1119zzr
board/pc-out-1119zzs
board/pc-out-1119zzs19
board/pc-out-1119zzs23
board/pc-out-1119zzs3n
board/pc-out-1119zzs3o
board/pc-out-1119zzs3p
board/pc-out-1119zzs3q
board/pc-out-1119zzs3r
board/pc-out-1119zzt
board/pc-out-1119zzu
board/pc-out-1119zzw
board/pc-out-1119zzx
board/pc-out-1119zzx10
board/pc-out-1119zzx11
board/pc-out-1119zzx11b
board/pc-out-1119zzx12
board/pc-out-1119zzx13
board/pc-out-1119zzx14
board/pc-out-1119zzx15
board/pc-out-1119zzx16
board/pc-out-1119zzx17
board/pc-out-1119zzx18
board/pc-out-1119zzx2
board/pc-out-1119zzx20
board/pc-out-1119zzx21
board/pc-out-1119zzx3
board/pc-out-1119zzx4
board/pc-out-1119zzx5
board/pc-out-1119zzx6
board/pc-out-1119zzx7
board/pc-out-1119zzx8
board/pc-out-1119zzx9
board/pc-out-1119zzy
board/pc-out-1119zzz
board/pc-out-1119zzzb
board/pc-out-1119zzzc
board/pc-out-1119zzzd
board/pc-out-1119zzze
board/pc-out-1119zzzf
board/pc-out-1119zzzg
board/pc-out-1119zzzh
board/pc-out-1119zzzi
board/pc-out-1119zzzj
board/pc-out-1119zzzk
board/pc-out-1119zzzl
board/pc-out-1119zzzm
board/pc-out-1119zzzn
board/pc-out-1119zzzo
board/pc-out-1119zzzo2
board/pc-out-1119zzzp
board/pc-out-1119zzzp2
board/pc-out-1119zzzq
board/pc-out-1119zzzr
board/pc-out-1119zzzr2
board/pc-out-1119zzzr3
board/pc-out-1119zzzs
board/pc-out-1119zzzs10
board/pc-out-1119zzzs11
board/pc-out-1119zzzs12
board/pc-out-1119zzzs13
board/pc-out-1119zzzs1373g
board/pc-out-1119zzzs14
board/pc-out-1119zzzs15
board/pc-out-1119zzzs16
board/pc-out-1119zzzs2
board/pc-out-1119zzzs3
board/pc-out-1119zzzs4
board/pc-out-1119zzzs5
board/pc-out-1119zzzs6
board/pc-out-1119zzzs7
board/pc-out-1119zzzs8
board/pc-out-1119zzzs9
board/pc-out-1119zzzu
board/pc-out-1119zzzu2
board/pc-out-1119zzzv
board/pc-out-1119zzzw
board/pc-out-1119zzzx
board/pc-out-1119zzzy
board/pc-out-1119zzzz
board/pc-out-1119zzzz2
board/pc-out-1119zzzz3
board/pc-out-1120c10c
board/pc-out-1120c11c
board/pc-out-1120c12c
board/pc-out-1120c13h
board/pc-out-1120d1399a
board/pc-out-1120d1399b
board/pc-out-1120d1399c
board/pc-out-1121motn
board/pc-out-1121moto
board/pc-out-1121motp
board/pc-out-1121motq
board/pc-out-1121motr
board/pc-out-1155c14h
board/pc-out-1235b
board/pc-out-1291c10e
board/pc-out-1291c10g
board/pc-out-1291c10h
board/pc-out-1291c11d
board/pc-out-1291c11g
board/pc-out-1291c12d
board/pc-out-1291c12g
board/pc-out-1291c13i
board/pc-out-1291c13j
board/pc-out-1291c13k
board/pc-out-1291c13l
board/pc-out-1291c14h
board/pc-out-1291c14i
board/pc-out-1291c14k
board/pc-out-1291c14k-door
board/pc-out-1291c14k-door2
board/pc-out-1373g
board/pc-out-1373gv2i
board/pc-out-1373gw4i
board/pc-out-1373kf1l
board/pc-out-1373m-gv2
board/pc-out-1373m-gw4
board/pc-out-1373n-gv2
board/pc-out-1373n-gw4
board/pc-out-1373probe
board/pc-out-1373probe17
board/pc-out-1373probe18
board/pc-out-1373probe19
board/pc-out-1379c
board/pc-out-1379d
board/pc-out-1379f
board/pc-out-1379g
board/pc-out-1379h
board/pc-out-1379i
board/pc-out-1399burst
board/pc-out-1399burst2
board/pc-out-1399r2
board/pc-out-1399small
board/pc-out-1413-O2b
board/pc-out-1413-O2c
board/pc-out-1413-O3b
board/pc-out-1413-O3c
board/pc-out-1413e-h10
board/pc-out-1413e-hb1
board/pc-out-1413e-o2
board/pc-out-1413e-o3
board/pc-out-1413f-h10
board/pc-out-1413f-hb1
board/pc-out-1413f-o2
board/pc-out-1413f-o3
board/pc-out-1414b
board/pc-out-1414c
board/pc-out-1414d
board/pc-out-1415-GA1
board/pc-out-1415-GL1
board/pc-out-1415-GS1
board/pc-out-1415d-GA1
board/pc-out-1415d-GL1
board/pc-out-1415d-GP1
board/pc-out-1415d-GS1
board/pc-out-1415e-GL1
board/pc-out-1415e-GP1
board/pc-out-1415e-GS1
board/pc-out-1415f-GL1
board/pc-out-1415f-GP1
board/pc-out-1415f-GS1
board/pc-out-1415g-GA1
board/pc-out-1415g-GL1
board/pc-out-1415g-GP1
board/pc-out-1415g-GS1
board/pc-out-1415g-GS1b
board/pc-out-1415h-ga1
board/pc-out-1415h-gl1
board/pc-out-1415h-gp1
board/pc-out-1415h-gs1
board/pc-out-1415i-ga1
board/pc-out-1415i-gl1
board/pc-out-1415i-gp1
board/pc-out-1415i-gs1
board/pc-out-1415i-publish
board/pc-out-1421
board/pc-out-1433
board/pc-out-1433pp
board/pc-out-1433pp2
board/pc-out-1434b
board/pc-out-1434e
board/pc-out-1434f
board/pc-out-1434i
board/pc-out-1434k
board/pc-out-1434l
board/pc-out-1434m
board/pc-out-1434n
board/pc-out-1434o
board/pc-out-1434r
board/pc-out-1435d
board/pc-out-1435e
board/pc-out-1435g
board/pc-out-1439
board/pc-out-1439b
board/pc-out-1439c
board/pc-out-1448
board/pc-out-1448c
board/pc-out-1448g
board/pc-out-1457main1
board/pc-out-1457pp2
board/pc-out-1460
board/pc-out-1460b
board/pc-out-1466
board/pc-out-1468
board/pc-out-1497st2
board/pc-out-1497st3
board/pc-out-1497st4
board/pc-out-1516
board/pc-out-1516b
board/pc-out-1524
board/pc-out-1524b
board/pc-out-1524c
board/pc-out-1529
board/pc-out-1529c
board/pc-out-1531b
board/pc-out-1531d
board/pc-out-1535
board/pc-out-1536a
board/pc-out-1539
board/pc-out-1547c
board/pc-out-cleanup4-1121
board/pc-out-diag1739
board/pc-out-diag1739b
board/pc-out-diag1739c
board/pc-out-disksurvey1121
board/pc-out-exit1739
board/pc-out-fable1752
board/pc-out-ghaudit
board/pc-out-opus1119check
board/pc-out-opus1119check2
board/pc-out-opus1119check3
board/pc-out-opus1119check4
board/pc-out-opus1235gx
board/pc-out-opus1235rc
board/pc-out-opus1235w
board/pc-out-opus1235wd
board/pc-out-opus1394melt
board/pc-out-opus1394meltb
board/pc-out-opus1394meltd
board/pc-out-opus1394meltg
board/pc-out-opus1395b
board/pc-out-opus1396dry2
board/pc-out-opus1396dry3
board/pc-out-opus1396dry4
board/pc-out-opus1396dry5
board/pc-out-opus1434t
board/pc-out-opus1434u
board/pc-out-opus1437a
board/pc-out-opus1446
board/pc-out-opus1446b
board/pc-out-opus1480
board/pc-out-opus1536b
board/pc-out-opus1536d
board/pc-out-opus1558a
board/pc-out-opus1581a
board/pc-out-opus1581b
board/pc-out-opus1585key
board/pc-out-opus1587d
board/pc-out-opus1589c
board/pc-out-opus1589d
board/pc-out-opus1633b
board/pc-out-pilot1585
board/pc-out-props1767e
board/pc-out-publish1291-1121
board/pc-out-publish1291-c11c12-1121
board/pc-out-publish1291-c14k-1121
board/pc-out-publish1291-c14k-1121b
board/pc-out-publish1373kf1-1121
board/pc-out-publish1373n-1122
board/pc-out-publish1413f-1121
board/pc-out-publish1415h-1121
board/pc-out-saved-runs-1122
board/pc-out-survey400-1122
board/pc-out-tempclean-1122
board/pc-out-wavea1752
board/pc-out-wavea2-1752
board/pc-out-wounds1741v2
board/pc-out-wreck1236
board/pc-out-wreck1236x
```

</details>

<details>
<summary>Source check at bff5adb53</summary>

The Git blobs give the line counts and up to 40 characters from the final line. Quotes delimit the excerpts so trailing spaces are visible. An empty final line is marked `(empty)`. The listed ranges identify the relevant portions of large files.

~~~~text
File | Lines | Start of final line
.agents/skills/godot-verify/SKILL.md | 89 | "When you report back, include the comman"
.agents/skills/godot-verify/SOURCE.md | 2 | "Copied unchanged on Nov 22 2026 for issu"
.agents/skills/grilling/SOURCE.md | 2 | "Copied unchanged on Nov 22 2026 for issu"
.agents/skills/README.md | 53 | "files are Codex display metadata."
.agents/skills/to-spec/SKILL.md | 75 | "</spec-template>"
.agents/skills/to-tickets/SKILL.md | 105 | "In either form, avoid specific file path"
.claude/hooks/guard.cjs | 639 | "}"
.claude/hooks/README.md | 46 | "runs the real Godot loader on a small te"
.claude/rules/godot-battle.md | 228 | "visuals and sounds. it's so distinct com"
.claude/rules/pc-harness.md | 50 | "3.7 **Clone on the PC with `git -c core."
.claude/settings.json | 124 | "}"
.github/ISSUE_TEMPLATE/job.md | 15 | "Done when: <the check that proves it, an"
.github/workflows/board_logs.yml | 28 | "          node contrib/opus/tools/doc_ch"
.github/workflows/checks.yml | 523 | "          NODE"
AGENTS.md | 116 | "(seat table, ship sections, PC notes) is"
AUDIT_v53H.md | 313 | "Suggested release slicing: v54 is factio"
CLAUDE.md | 19 | "  their own PRs. The Board starts Codex "
contrib/codex/plans/sky_r512_design_1201.md | 118 | "```"
contrib/opus/FINDINGS.md | 561 | "Table moved word for word to `docs/archi"
contrib/opus/LOOP.md | 155 | "Check ship files are unchanged first (gi"
contrib/opus/plans/backlog_path.md | 289 | "picked by Ryan; the sky banding check ri"
contrib/opus/reviews/rules_audit_1202/duet_rules_tools_audit_1202.md | 682 | "19. (Ryan, at the PC) Run `/doctor promp"
contrib/opus/tools/loop_roll.js | 35 | "fs.writeFileSync(loopPath + '.tmp', loop"
contrib/opus/tools/memory_lint_tests.js | 376 | "module.exports = { lint, applyBaseline, "
contrib/opus/tools/picture_provenance_selftest.py | 706 | "    run()"
contrib/opus/tools/runner_stall_tests.js | 483 | "console.log(`PASS runner stall checks ($"
contrib/opus/tools/sync_skills.js | 30 | "}"
docs/agents/domain.md | 10 | "- Area playbooks are in `docs/playbooks/"
docs/agents/issue-tracker.md | 18 | "  (RULEBOOK 5.14 for ship builds). The `"
docs/playbooks/deaths_and_hits.md | 585 | "Each is one or two Codex runs and one lo"
docs/playbooks/effects.md | 176 | "and checks from outside. The Board makes"
docs/playbooks/pc.md | 316 | "Node and retire its wrapper. The selftes"
docs/playbooks/PROGRAM.md | 237 | "   flares. 8. The sound listening page. "
docs/playbooks/ships.md | 844 | (empty)
docs/playbooks/sound.md | 78 | "ladder and judges with Ryan's picks. Rya"
docs/RULEBOOK.md | 807 | "draws meshes at full detail. Set: Ryan, "
docs/skills/README.md | 4 | "Engine-neutral checklists used by workst"
HANDOFF.md | 47 | "needs Ryan's own typed words in the Boar"
NEXT.md | 3 | "**Retired Nov 8, 2026 (issue #265, NR3)."
PROGRESS.md | 535 | "- Owner verdict (Oct 21, Pixel and deskt"
README.md | 9 | "How work runs here: read `AGENTS.md` fir"
tools/ci/pr_checks.js | 51 | "module.exports = { assess, savedResultsC"
tools/ci/select_checks.js | 132 | "module.exports = { select, skipReason, c"
tools/pc/autostart_on.bat | 44 | "exit /b 1"
tools/pc/codex_board.bat | 10 | "goto loop"
tools/pc/codex_board.ps1 | 40 | "if ($found -eq 0) { Write-Host \"[$stamp]"
tools/pc/codex_issue.bat | 426 | "endlocal & set \"NODE_EXIT=%NODE_EXIT%\" &"
tools/pc/codex_issue.ps1 | 220 | "} else { Write-Host 'usage: codex_issue."
tools/pc/helper_clone.ps1 | 248 | "}"
tools/pc/janitor_neon.ps1 | 153 | "}"
tools/pc/job_wrap.bat | 254 | "exit /b 0"
tools/pc/jobs/opus_job_head.bat | 216 | "exit /b %OJ_RC%"
tools/pc/kimi_code_key.bat | 15 | "exit /b 0"
tools/pc/lane_tools_refresh.ps1 | 557 | "}"
tools/pc/pause_all.ps1 | 257 | "}"
tools/pc/prune_relay_branches.ps1 | 206 | "Say \"log: $log\""
tools/pc/runner_common.ps1 | 3224 | "exit 0"
tools/pc/runner_selftest.js | 2316 | "} })();"
tools/pc/watcher.bat | 155 | "exit /b %ERRORLEVEL%"
~~~~

- `contrib/opus/FINDINGS.md` lines 34, 46-49, 62, 64, 112, 119, 130, 143, 151, 164, 167, 185, 192-193, 219, 231-232, 257, 260, 275, 277, 294, 298-300, 311, 314, 316-319, 326-327, 331-332, 340, 342, 357, 362-368, 398, 401, 417-418, 422, 439, 453-455, 457, 459, 462, 473-474, 476-477, 480, 485, 491-492, 498-499, 502-512.
- `docs/RULEBOOK.md` lines 75-88, 106-108, 117-142, 166-188, 190-260, 269-310, 314-315, 345-350, 369, 441-442, 499-501, 567-574, 595-609, 645, 705-721, 776-796.
- `contrib/opus/reviews/rules_audit_1202/duet_rules_tools_audit_1202.md` lines 1-325 (all finding IDs), 326-434, 619-682 (earlier audit and proposed actions).
- `docs/playbooks/ships.md` lines 238, 422, 550, 748.
- `tools/pc/runner_common.ps1` lines 1466-1515, 1538-1569, 1582-1612, 1814-1880, 1902, 2315-2376, 2672.
- `PROGRESS.md` lines 1.
- `tools/pc/runner_selftest.js` lines 496-557, 1584-1610 and 2250-2316.

</details>

## Local verification

The 34 IDs match the audit in order. All 216 table citations resolve on the pinned main tree, and the quoted phrases match their cited lines. The 348 branch names match the read-only remote listing. The docs-only classifier, memory lint, seat-facts check, punctuation and whitespace checks passed.

The Windows standing suite had intermittent failures across runs on the same text changes. The usage-limit case at `tools/pc/runner_selftest.js:1607` failed once, passed in isolation, then passed the full runner self-test. The watchdog fixture reported a ceiling instead of a stall at `contrib/opus/tools/runner_stall_tests.js:252` and later found a surviving fake process at line 386. It passed on the first run. The picture fixture read an empty title capture report at `contrib/opus/tools/picture_provenance_selftest.py:181` after passing on both parallel runs. These fixtures use temporary jobs and stub processes. The runner owners can reproduce them without changing the audit documents.

The final serial run recorded 129 passes, 2 failures, 11 skips and 1 known baseline result across 143 checks. Each of the three intermittent checks passed in another run. All three suite runs finished with failures. Hosted `All checks` is pending the runner's push.

## Not checked

This job did not use private project memory, sign in to another seat, run a model or GPU benchmark, or establish per-branch backup receipts. The proposed runner patches and folder retirements have no execution result from this branch.

Refs #2673.
