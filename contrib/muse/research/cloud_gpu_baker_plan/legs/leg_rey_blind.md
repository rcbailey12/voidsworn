# Blind Rey leg, issue 3607: Cloud GPU ship-baker plan (Colab first, GCP L4 second)

Written blind, from the repo sources on main (tools/recipe/, docs/ship_pipeline/ship_job/README.md) and vendor pricing pages checked Dec 10, 2026, before any panel leg.

## The recommendation in one paragraph

Run the baker as a stage-checkpointed Linux job that treats every cloud GPU as disposable. Priority 1 burns Ryan's expiring Colab credits through ordinary, hand-started Colab Pro sessions (no automation of the Colab UI at all): the notebook mounts Drive, pulls the pinned repo commit, runs stages with the pinned Blender 4.5.14 Linux build, and syncs each finished stage's outputs back to Drive before starting the next, so a disconnect or a failed GPU allocation loses at most the stage in flight. Priority 2 is a GCP Compute Engine L4 Spot VM in project embers-517219 with the same job script, a startup script that self-installs and self-runs, and results pushed to a GCS bucket; Spot preemption is handled by the same stage checkpointing. The Windows side stays exactly as simple as the current PC flow: one double-click .bat that stages the ship job (ship id, code, branch, pin) to Drive or GCS, and one that downloads the finished deliverables into Downloads\voidsworn_test for the normal publish flow. Godot 4.7.2 headless verification runs on the cloud box (Linux build, same pinned version, already proven in this repo's CI), with the final installed-in-game readback still on Ryan's PC through the existing publish path.

## Why this shape

The pipeline is already stage-shaped, which is what makes cloud checkpointing cheap. ship_job.bat runs stages 1 to 7 as separate steps with per-step logs and exit codes in result.txt, a failed stage skips every later stage, and the STAGES input already runs a subset. Stage outputs land in a per-ship job folder (recipe\<SHIP>) that persists between runs on the PC. The cloud job copies that contract exactly: one stage per checkpoint, outputs synced after each stage, resume means rerun from the first incomplete stage. Nothing about the recipe code needs to change for this; the cloud driver is a shell script that calls the same Python entry points the stage .bat files call (blender -b ... -P script -- args), in the same order, with the same caps (env.bat: bake 3600 s, trace and parts 1800 s, export 1800 s, and so on).

Parity is unusually provable here because this repo's CI already does the hard part. The A16 fixture job in GitHub Actions fetches pinned Blender 4.5.14 for Linux (cached by version), bakes A16 with it, and runs the death seam check under Godot 4.7.2.stable.official on Linux; the README records the same numbers as the committed fixture. So "does Blender 4.5.14 Linux produce the same bake as the PC's blender-4.5.14-windows-x64" is not a hope, it is a CI-tested fact for the fixture path, and the plan's parity checklist extends that same test to one full ship before the fleet run.

## Colab leg (priority 1, expiring credits)

Facts, vendor-stated or user-measured and labelled as such (checked Dec 10, 2026): Colab Pro is $9.99 a month for 100 compute units; pay-as-you-go units are $9.99 per 100; units expire 90 days after they are granted. Google publishes no per-GPU unit rate. User measurements from 2026 put the burn at roughly 1.1 units an hour for a T4, 1.5 to 1.7 for an L4, and 5.3 to 5.4 for an A100 40 GB, with user reports since late October 2026 of rates running higher (L4 toward 1.9, A100 toward 7). Paid sessions can run up to 24 hours; no specific GPU is ever guaranteed, and allocation can fail at busy times. Pro Plus adds background execution; plain Pro does not promise it.

The compliant workflow, and the line the plan must hold: a human opens Colab, picks the GPU runtime type in the normal runtime menu, and runs the notebook cells. Everything inside the notebook is ordinary code (mount Drive, clone the repo at the pin, run stages, sync outputs), which is supported use. The plan explicitly rejects the scripts Ryan heard about: no auto-clickers or browser automation to grab or hold GPUs, no keep-alive hacks that fake activity, no CAPTCHA workarounds. Those risk the Google account that also holds Ryan's Drive, Gmail and the GCP project, which is worth far more than the credits. If a GPU does not allocate, the supported moves are: retry later, pick a smaller GPU (an L4 or T4 still finishes stages, just slower), or fail over to the GCP VM, which is the designed pressure valve.

Disconnect resilience is the checkpoint design, not a Colab feature: the notebook syncs the job folder to Drive after every stage (and the stage 5 bake writes its maps progressively where the bake script already does), keeps the repo clone and Blender install on Drive so a fresh runtime skips setup, and writes the same result.txt contract (done PASS / done FAILED: step) so Ryan reads the outcome the same way he does on the PC.

Scope limit the plan must state: stage 1 (concept in) depends on the Trellis venv on the PC (env.bat TPY points at Downloads\trellis2), which is a Windows-local ML setup that does not port to a rented Linux box in this pass. Cloud bakes therefore start from stage 2 with the concept inputs supplied from the PC (they are files in the job folder), or run stages 3 to 7 for ships whose early stages are already done. That covers the actual #3245 need, which is the heavy final bakes (stage 5 paint bake is 30 to 40 minutes on the RTX 5080 and dominates the wall clock), not concept generation.

## GCP leg (priority 2, $400 credits)

Project embers-517219 holds $300 of Welcome credit through March 10, 2027 plus $100 of Developer Program credit through Dec 9, 2027, $0 spent. The workhorse is a g2-standard-4 (one L4, 24 GB) in us-central1: $0.71 an hour on demand, about $0.42 an hour as a Spot VM (Google pricing page figures, checked Dec 10, 2026; Spot prices are dynamic). A T4 on an n1 host is cheaper per hour (about $0.54 on demand all-in) but much slower in Cycles; an A100 machine is roughly $3.50 to $3.70 an hour on demand and is the pick only if a single ship's bake must finish fast. The VM runs the identical job script under a startup script: create the Spot VM, it pulls the job spec from GCS, installs pinned Blender 4.5.14 Linux and Godot 4.7.2 Linux, clones the pin, runs stages with checkpoint sync to GCS after each stage, writes result.txt, and shuts itself down. Preemption costs at most the stage in flight; relaunching the same .bat resumes from the last completed stage. Billing hygiene: the job deletes or stops the VM on completion, and the plan includes a budget alert on the project, because the $400 is also the safety margin and a forgotten VM is the classic way credits evaporate.

## Per-ship cost model (estimates, assumptions stated)

Anchor: stage 5 is 30 to 40 minutes on the RTX 5080; the full seven stages with checks are roughly 1.5 to 2.5 hours of wall clock on the PC for a mid-size ship, with stage 5 the dominant GPU step. Cycles on an L4 runs this class of bake roughly 2.5 to 3.5 times slower than the 5080; an A100 roughly 1.5 to 2 times slower; a T4 roughly 4 to 6 times slower. These are planning factors, not measurements; the parity pilot ship produces the real factors before the fleet run.

Per ship, cloud wall clock and cost at those factors:
- Colab or GCP L4: about 4 to 8 hours a ship. On Colab at 1.5 to 1.9 units an hour that is roughly 6 to 15 units a ship, so 100 units is on the order of 7 to 16 ships if L4s allocate. On GCP Spot at $0.42 an hour, roughly $1.70 to $3.40 a ship; on demand at $0.71, roughly $2.85 to $5.70.
- Colab A100 (when it allocates): about 2.5 to 5 hours a ship at 5.3 to 7 units an hour, roughly 13 to 35 units a ship; the A100 is the fast lane for burning expiring units before the 90-day cliff, not the economical one.
- GCP A100 on demand at about $3.60 an hour: roughly $9 to $18 a ship; only for deadline pressure.

Against the fleet scale in #3245 (one final bake per faction set, dozens of ships), the ordering writes itself: burn Colab units first while they exist (they are free and expiring), prefer L4 sessions for economy and A100 sessions when the expiry clock is close; GCP Spot L4 is the steady backstop at a few dollars a ship, and the $400 covers the whole fleet several times over at Spot prices even if Colab yields nothing.

## Parity checklist (gate before any fleet bake)

1. Same Blender: 4.5.14 exactly (PC runs blender-4.5.14-windows-x64; cloud uses the pinned Linux build of the same version, the one CI already fetches), same Cycles settings from the ship json and kit paint stack, OptiX on the PC versus CUDA or OptiX on the cloud card recorded in the bake log (denoise and device choices can change pixels; the pilot compares, it does not assume).
2. Same repo: the job builds the exact PIN commit, verified right after checkout the way ship_job.bat already does; a mismatch ends the run with nothing built.
3. Pilot proof: one mid-size ship baked on the cloud and on the PC from the same pin; export7 outputs compared by the export json's own sha256 list, check_export and the death seam check run on both, and the hero shots compared side by side. Any map that differs beyond noise gets its cause found before the fleet run, not after.
4. Path and font risks: recipe scripts are Python and use os.path joins, but the stage .bat layer is Windows-only, so the cloud driver is a separate shell driver calling the same Python entries (no code changes to the recipe itself in this pass). Fonts and text rendering in sheets are the known Linux risk; the pilot's sheet outputs are part of the comparison for exactly this reason.
5. Determinism: seeds come from the ship json and hashed ids, not from machine state; the fixture record in CI (Linux bake matching the committed fixture's seam numbers) is the standing evidence this holds.
6. Godot verification: 4.7.2 headless Linux on the cloud box for import, readback, interiors and death seam checks (the same checks ship_job.bat gates the shots on); the final install into Ryan's game and the in-game readback stay on the PC through publish_ship, unchanged.

## Windows sync flow (Ryan's side)

Two double-click .bat files, no Python on the PC, PowerShell 5.1 only, matching how Ryan already works. CloudBake_Send.bat: asks for the ship id and code the way env.bat does, writes the job spec (ship, code, branch, pin, stages) to the sync folder (Drive for Colab runs, a GCS upload via a signed URL for GCP runs), and for GCP also creates the Spot VM with gcloud if Ryan has it installed, or prints the one console link if he does not (the plan should not silently require a gcloud install; the pilot decides). CloudBake_Get.bat: downloads the finished job folder (result.txt, logs, export folder, shots) into Downloads\voidsworn_test\cloud\<SHIP>, prints the done line from result.txt, and leaves publishing to the existing flow. The relay discipline mirrors the PC runner's: only files this run wrote are collected, and an older run's output is never presented as this run's.

## Risks and failure modes

- Colab allocation drought (Ryan's flagged worry): mitigated by GPU flexibility, off-peak starts, and the GCP failover; never by automation tricks.
- Colab rate drift: unit burn rates are unpublished and reportedly rose in late October 2026; the plan budgets at the high end and reads the actual rate from the first pilot session.
- Spot preemption mid-bake: stage checkpointing bounds the loss; stage 5 is the long pole, so the bake stage syncs its map outputs as they complete where the script allows, and worst case one stage reruns.
- Silent wrong-pin or stale-output delivery: the pin check and the only-this-run's-files collect rule are copied from ship_job.bat because the Board already paid for those lessons (issues 1516, 1520).
- Credit expiry ordering: Colab units die 90 days after grant, the GCP $300 dies March 10, 2027; the schedule burns in that order.
- Account risk: everything in this plan is ordinary console and notebook use; nothing in it touches Colab's UI automation prohibitions, and that is deliberate, because the Google account is the asset.

## What this leg asks the panel

Attack the GPU speed factors and the per-ship arithmetic; check the ToS line (is hand-started notebook execution with Drive sync plainly supported use, and is there any part of the failover design that drifts toward automation of Colab itself); stress the checkpoint design against a mid-stage-5 disconnect; and judge whether Godot verification belongs on the cloud box or back on the PC.
