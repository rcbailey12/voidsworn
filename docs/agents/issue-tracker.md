# Issue tracker: GitHub (rcbailey12/voidsworn)

What the skills in `.agents/skills/` (to-spec, to-tickets, pocock-code-review and others) need to know about where work
lives (issue 1658). The job board rules win: AGENTS.md "Job board" and RULEBOOK 2.4.

- Every job is an open issue on rcbailey12/voidsworn that opens with the fixed block (Owner, Brief, Deliver to, Branch,
  optional Base, Effort or Models, Tier, Done when). A skill that "publishes to the tracker" writes that block first.
  Use `Tier: light`, `Tier: normal` or `Tier: heavy`. The diff sets the floor, the line can only raise it, and older
  issues without the line default to normal. Follow the block with `## THIS IS THE JOB NOW` and put the current
  instructions under it. Use level-three headings inside that section.
- The label says which seat owns it: `opus`, `codex`, `muse`, `neon`, `ryan`, plus `running` while a seat
  works it. There is no `ready-for-agent`, `needs-triage` or other triage label here; never create one.
- Use `gh api` REST for issue operations (RULEBOOK 2.5).
  - create: `gh api repos/rcbailey12/voidsworn/issues -f title=... -F body=@body.md -f "labels[]=opus"`
  - read: `gh api repos/rcbailey12/voidsworn/issues/<n>` and `.../issues/<n>/comments`
  - comment: `gh api repos/rcbailey12/voidsworn/issues/<n>/comments -F body=@c.md`
  - blocking: a `Base:` line in the fixed block for a branch the job needs, or a `Blocked by: #<n>` line under it.
- Only the Board changes ownership, closes or merges. The assigned seat or watcher may maintain its own `running`
  claim and single status comment under 2.4. Verify both before work and release the claim on completion.
- Commits say `Refs #N`, never a closing word before an issue number.
- Open the PR from the assigned branch. Put `<!-- kept on refresh: notes and evidence below -->` alone on line 1.
  When saved results change, add a `Rules change:` line below it. The `pr` skill's Summary, Evidence and Merge Danger
  sections follow. Include the review tier from RULEBOOK 2.10 in Evidence and follow 5.14 for ship builds.
