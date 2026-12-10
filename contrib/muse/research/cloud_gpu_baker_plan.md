# Cloud GPU ship-baker plan (issue 3607, chaired synthesis)

Panel: Rey blind leg first, then DeepSeek, Grok and Hydrogen legs (all filed under legs/). The Qwen seat is recorded empty: no Qwen leg ran for this job. Ryan's Flash seat is filled by Hydrogen under the standing substitution. Refs #3245.

## Verdict

Build the cloud baker, but in the panel's corrected shape, not the blind draft's. The blind draft had the compliance line right and the resilience design half right. Three corrections from the panel are load-bearing and are adopted throughout this plan:

1. **The stage timeouts are PC-calibrated and will kill cloud bakes.** The bake step runs under a 3600 second cap (env.bat RECIPE_BAKE_CAP, enforced by the tmo.bat watchdog in 5_paint_bake.bat line 55; verified in the repo). Stage 5 takes 1800 to 2400 seconds on the RTX 5080, so on any cloud GPU it exceeds the cap. The caps live in the Windows driver layer (env.bat values consumed by the stage bats), not in the Blender scripts, so the cloud driver sets its own scaled caps. This is driver configuration for the new lane, not a recipe code change. Per-GPU multipliers are specified in the driver spec below.
2. **Deliverable collection must be cumulative and atomic.** ship_job.bat collects only files the current run wrote. A cloud run that resumes in a fresh runtime did not write the earlier stages, so a per-run collection can silently miss them, and a sync interrupted mid-write can leave a partial checkpoint that resume logic would trust. The cloud lane therefore uses a cumulative manifest with per-stage hashes and atomic checkpoint writes (spec below). This was DeepSeek's named plan blocker and Hydrogen's checkpoint finding; the chair adopts both.
3. **Colab is the short-work lane, GCP is the full-ship lane.** All three legs converged here: Colab Pro has no background execution (that is Pro Plus), sessions depend on a live browser tab, and a multi-hour unattended bake is the fragile case. Colab burns its expiring units on the pilot, the benchmark grid, and short or bursty stage work. GCP Spot L4 VMs run full ships unattended. The blind draft's Colab-first ordering survives as a credit-expiry ordering, not as the primary production lane.

## The two lanes

### Lane A: Colab (expiring units, human-started, short work)

Ryan opens the baker notebook, picks the GPU in the standard runtime menu, runs the cells. The notebook mounts Drive, clones the pinned commit to local VM storage (/content, never the Drive mount; Drive FUSE throttles small-file I/O), unpacks the pinned Blender 4.5.14 Linux build locally, pulls the job spec and the job folder's completed stage checkpoints from Drive, runs the requested stages, and syncs each finished stage back as an atomic tar checkpoint (below). Work suited to this lane: the pilot ship, per-stage benchmarks, stages 2 to 4 and 6 to 7 of a ship whose stage 5 runs on GCP, single-pass test bakes. Nothing about this lane automates Colab itself: no auto-clickers, no keep-alive tricks, no CAPTCHA workarounds, no allocation polling or auto-retry. If no GPU allocates, Ryan retries later or the job moves to Lane B. That boundary protects the Google account and is not negotiable in later revisions of this plan.

### Lane B: GCP Spot L4 (credits, unattended, full ships)

A double-click on the PC writes the job spec to a GCS bucket and starts a Spot g2-standard-4 VM (1x L4) in project embers-517219, us-central1. The startup script installs the pinned Blender and Godot Linux builds plus the CI workflow's library set, pulls the job spec and any completed checkpoints from GCS, runs stages 2 to 7 under the scaled caps, syncs atomic checkpoints after every stage, writes result.txt in the ship_job contract format (done PASS, or done FAILED: step), and shuts itself down. Hard guards, because a budget alert is a notification and not a stop: a maximum runtime set at VM creation, a self-shutdown at job end or on preemption notice, and a project budget alert as the third layer. Request the L4 GPU quota increase for us-central1 (including the preemptible/Spot L4 quota) before the pilot, since upgraded accounts often default to 0 or 1. Verify in Billing that the $300 Welcome credit (expires March 10, 2027) is consumed before the $100 Developer Program credit (expires December 9, 2027).

### What does not move

Stage 1 (concept generation) stays on the PC: it depends on the local Trellis venv (env.bat TPY) and does not port in this pass. Cloud jobs start from a stage 1 output produced on the PC and run stages 2 to 7. Final install into the game stays on the PC through the existing publish_ship flow, with Ryan's visual check; cloud Godot verification is a filter, not the source of truth.

## Cloud driver spec (the contract both lanes implement)

1. **Pin discipline.** The job spec names the commit. The driver checks out exactly that commit and verifies it the way ship_job.bat does before running anything. Blender 4.5.14 and Godot 4.7.2, the repo's pinned builds, Linux variants.
2. **Scaled timeouts.** The driver sets per-stage caps as the env.bat values times a GPU multiplier: L4 x4 (bake 14400 s, trace/parts/export 7200 s), A100 x3, T4 x6. The pilot verifies these against measured stage times and the plan's numbers get updated from the pilot log, not from estimates.
3. **Atomic checkpoints.** After each stage: tar the stage outputs to a temp name in the sync target, fsync, rename to the final name, then write stage_N.ok containing the tar's sha256. Resume trusts a stage only when its .ok exists and the hash verifies. Partial syncs are therefore invisible to resume.
4. **Clean stage reruns.** Before rerunning a stage, delete that stage's output directory (or write to a fresh staging directory and swap on success), so a resumed run never mixes old and new outputs.
5. **Cumulative manifest.** Every stage appends its output file list and hashes to manifest.json in the job folder. The fetch step on the PC assembles the deliverable from the manifest, never from file timestamps and never from a single run's writes. result.txt is written only after the manifest verifies complete for the requested stage set.
6. **Stage 5 splitting (fleet requirement, pilot optional).** Stage 5 is the long pole (30 to 40 minutes on the 5080; an estimated 105 to 180 minutes on L4). A disconnect or preemption inside it loses the whole bake under stage-level checkpointing alone; all three legs flagged this. For fleet runs, stage 5 is split by texture map or pass into separate Blender invocations, each with its own checkpoint, so a failure loses one pass, not the bake. The pilot may run stage 5 whole to get the baseline measurement; no fleet run starts until the split exists or Ryan accepts the loss bound in writing in the job spec.
7. **Fail-fast environment checks.** At startup: assert the GPU is visible (nvidia-smi), assert Blender reports the expected Cycles device (OptiX on L4 and T4, CUDA on A100, which has no RT cores), warm the Godot import cache (.godot) before running checks, and abort loudly rather than falling back to CPU rendering.
8. **result.txt contract.** Identical semantics to the PC lane: done PASS only when every requested stage completed and the manifest verifies; done FAILED: step names the first failed step; a failed stage skips later stages.

## Parity checklist (pilot gate)

The pilot bakes one ship on the cloud lane and the same ship on the PC from the same pin, then compares:

- Every automated export, interiors and death-seam check produces the same verdict on both lanes (the CI precedent: the repo's CI already bakes the A16 fixture with pinned Blender 4.5.14 Linux under Godot 4.7.2 headless Linux and matches the committed numbers).
- **Matching is defined for baked images, because byte equality is not available.** OptiX vs CUDA devices and OptiX vs OIDN denoisers produce non-identical pixels, so final PNG sha256 lists will differ across a 5080 and an L4 even on a good bake (all three legs raised this). The pilot picks one definition and records it in the job spec: either compare hashes of pre-denoise intermediates, or a stated perceptual tolerance on final PNGs, or force CPU OIDN on both lanes for byte-identical output at a speed cost. Until the pilot records the choice, hash mismatch is reported, not treated as failure or success.
- Case and path audit: Linux is case-sensitive where Windows is not; the pilot's first failure class to check is resource paths with mismatched casing and any hardcoded backslash paths.
- Environment pins recorded from the pilot VM: driver and CUDA versions, the apt library list (taken from the CI workflow), font handling (font-dependent checks are excluded from cross-lane comparison unless the fonts are pinned), locale and timezone.
- Per-stage wall clock on both lanes, peak stage 5 VRAM, and the Colab compute-unit balance before and after a timed session. These measurements replace every estimate in the cost model.

## Cost model (estimates, to be replaced by pilot measurements)

Vendor-stated prices: Colab Pro $9.99 per month including 100 compute units; pay-as-you-go $9.99 per 100 units; units expire 90 days after grant; Google publishes no per-GPU unit rate. GCP us-central1 g2-standard-4 (1x L4): about $0.71 per hour on demand, about $0.42 per hour Spot (third-party trackers vary, some lower). Credits on embers-517219: $300 Welcome through March 10, 2027 and $100 Developer Program through December 9, 2027, $0 spent as of this plan.

Unit burn rates are user-measured reports, not Google figures: T4 roughly 1.1 to 1.2 units per hour, L4 roughly 1.5 to 1.9, A100 roughly 5.3 to 7. Treat them as moving targets; the pilot's balance delta is the first trusted number.

Speed factors versus the RTX 5080 in Cycles are the softest numbers in this plan. The blind draft used L4 2.5 to 3.5x slower, A100 1.5 to 2x, T4 4 to 6x. Hydrogen's architecture argument (Blackwell's newer RT cores and shader execution reordering do not exist on Ada or Ampere) supports a more pessimistic planning set, adopted here for budgeting: **L4 3.5 to 4.5x, A100 2.5 to 3.5x, T4 6 to 8x**, with the draft's set kept as the optimistic bound. Only the GPU-bound stages scale by these factors; CPU and I/O stages do not, and setup plus sync adds an estimated 15 to 30 minutes per ship (Hydrogen's figure, unverified).

Resulting per-ship envelopes (stages 2 to 7, PC baseline 1.5 to 2.5 hours wall):

| Lane | Wall time | Cost |
| --- | --- | --- |
| Colab L4 | about 5 to 11 hours | about 8 to 21 units |
| Colab A100 | about 4 to 8 hours | about 21 to 56 units (poor value; see below) |
| GCP Spot L4 | about 5 to 11 hours | about $2.20 to $4.70 |
| GCP on-demand L4 | about 5 to 11 hours | about $3.75 to $8.00 |

A100 on Colab is not recommended: at its burn rate it consumes units that buy far more L4 time, and it buys its speed with CUDA rather than OptiX, which widens the parity gap. It stays in the plan only as the fallback if a scene cannot fit the L4's 24 GB. On GCP, $400 of credits at the Spot envelope is on the order of 85 to 180 full ships; the binding constraint is turnaround time, not credit.

## Windows flow (Ryan's side)

Two double-click .bat files, PowerShell 5.1, no local Python, consistent with the standing rule that Ryan does not use a terminal:

- **send_bake_cloud.bat**: takes a ship name and stage subset the way ship_job.bat does, writes the job spec (ship, stages, pin commit) to the sync target (Drive folder for Lane A, GCS for Lane B), and for Lane B starts the VM. For Lane A it prints one line: open the notebook and press run.
- **fetch_bake_cloud.bat**: pulls the job folder, verifies the manifest hashes, assembles the deliverable, and hands it to the existing publish_ship step for the in-game install and Ryan's visual check.

## Pilot plan and go / no-go

1. Request GCP L4 quota and verify credit consumption order (no bake needed).
2. Lane A pilot: one ship, stages 2 to 7, on Colab L4 if it allocates (T4 acceptable for the benchmark, not the parity gate). Record every pilot measurement listed above.
3. Lane B pilot: the same ship on a Spot L4 VM, unattended, including one deliberate mid-run VM stop to prove checkpoint resume and manifest assembly.
4. Parity gate: run the checklist comparison against the PC bake of the same ship at the same pin. Record the matching definition chosen.
5. Go for fleet use requires: parity gate passed, stage 5 split in place (or Ryan's written acceptance of the loss bound), measured costs within the envelopes above, and zero ToS-adjacent automation in either lane. DeepSeek's conditional no-go stands until items 2 and 5 of the driver spec (scaled caps, cumulative manifest) exist; both are in this spec, so the pilot is the next step, not more design.

## Credit schedule

Burn in expiry order: Colab units first (90-day expiry, pilot and short work), then the GCP $300 Welcome credit (expires March 10, 2027) on Spot L4 production runs, then the $100 Developer Program credit (expires December 9, 2027). Do not let the Welcome credit starve while Colab units remain unburned past the pilot; if the pilot slips, run benchmark bakes on Colab and one production ship on GCP in parallel rather than serially.
