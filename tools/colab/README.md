# Bake ships in Google Colab

Start with one review ship. The notebook opens on Vigil (`voidsworn_S10`) with baking switched off. The Windows helpers use Python 3.12 and never run Blender, use the GPU or install anything in the game.

**Keep [issue #3245](https://github.com/rcbailey12/voidsworn/issues/3245) on hold until the Board clears each faction.** A successful file check does not approve a final bake or publish. For a final batch, use the Board's exact list and approved main commit. Run one session per output folder.

Leave **PURPOSE** in cell 3 at **review** for pictures. Review bakes need no approval. Choose **final** only for a final batch. The runner saves `--purpose review` or `--purpose final` in `run_manifest.json` before the first ship. Older runs with no `purpose` count as review. Keep the same purpose on resume. To change it, use a new **RUN_ID**.

## Once on the PC

1. Double-click **PREPARE_DRIVE_INPUTS.bat** in this folder. It makes a new `Downloads\voidsworn_inputs` folder. If it exists already, keep it or rename it before preparing another copy.
2. In Google Drive, open **My Drive** and upload the whole `voidsworn_inputs` folder. Keep that name. Wait for the upload to finish.
3. Check the helper's messages. For ships like `voidsworn_SF3` and `voidsworn_SB4` without a saved reference, Colab makes `b0.npz` from the ship's own build sheet. No TRELLIS run is needed. The receipt pins the recipe, sheet and optional inventory by SHA-256. Use the same checkout for offline verification.

The helper prefers each saved `SHIP_trellis.glb` from `Downloads\voidsworn_test\bakeoff`, then the aligned triangles from `recipe\SHIP\b0.npz` as `SHIP_b0.npz`. The Meridian fighter can use the bomber reference when their source picture, crop and alignment match. The helper also copies the installed comparison cruiser and the maps it names into `C15s_23` for the station density test.

## In Colab Pro

1. Open [Google Colab](https://colab.research.google.com/), choose **File > Upload notebook** and select **voidsworn_a100_bulk_bake.ipynb**. Under **Runtime > Change runtime type**, choose A100. L4 and T4 also work if they have enough memory for the selected ship.
2. Optional: the repository is public, so cell 3 clones it without a token. A secret named `GITHUB_TOKEN` (key icon, read access to this repository, notebook access on) is still used when present, which lifts GitHub's anonymous API rate limit. Keep its value out of cells and chat.
3. Run cells **1 and 2**. Allow Drive access. Confirm the card and free disk space. The first session saves Blender 4.5.14 on Drive. Every session checks the archive against the Linux SHA-256 in the [repository setup](../../.github/actions/setup-blender/action.yml) before unpacking it on the temporary Colab disk.
4. In **cell 3**, give the run a short unique name. Choose a faction and enter comma-separated recipe names or game codes in **SHIPS**. Clear **SHIPS** for a whole faction. **all** includes the six fleets with wings, variants and objectives. Choose **station** separately with **SHIPS** empty. Leave **PIN** blank to use today's main on a new review run, or paste the full approved 40-character commit. Run the cell. If that commit predates this toolkit, upload the matching trusted `colab_bake_runner.py` when prompted.
5. Run **cell 4**. Read the exact list. **DONE** means the saved files and current input fingerprints match. **TODO** is still needed. **BLOCKED** gives the reason a target will be skipped. Changing the batch or commit requires a new run name.
6. When ready, tick **START_BAKE** and run **cell 5**. Each finished target gets its own folder and a `.done.json` receipt. If any targets are blocked, the cell ends with **FAIL Incomplete bake** after saving the ready targets. The run manifest lists the reasons. Restore the missing inputs and repeat cells 4 and 5. After a disconnect, repeat cells 1 through 5 with the same run name and selection.
   - Before baking, the runner saves filenames and SHA-256 hashes for every ready target, including unfinished ones. A changed or missing pinned file stops the run. Restore the original or choose a new run name. Only blocked targets can add their first references on resume. Damaged output can still be rebuilt. The runner verifies the replacement in a separate folder before swapping it in.
   - If a receipt disagrees with an existing manifest entry, the runner stops. Keep the files for the Board to check. A verified receipt can fill a missing entry after a disconnect.
7. Run **cell 6**. Look for the final **PASS** and check the count and commit. Download the whole run folder from `My Drive/voidsworn_bakes/<run name>`. Keep all files, including the dot files. If Drive splits the download into several ZIPs, extract them into the same folder.

For a one-off map size comparison, turn off **STRICT** in cell 3, name the ships in **SHIPS** and set **BAKE_RES** (`--bake-res`) to 1024, 2048, 4096, 8192 or 16384. Leave it blank for the recipe size. To compare Dominion, choose **hegemony** and `hegemony_H10`, use the same main **PIN** for both runs and give 4096 and 8192 separate **RUN_ID** values. Set **BAKE_RES** explicitly for both so both runs are marked in `run_manifest.json` as resolution tests. They are for pictures only. Verification still checks the files, and the publisher refuses them.

## Drive Queue Loop for 1-3 parallel Colab L4 tabs (Issue #5107)

Single-batch mode (`voidsworn_a100_bulk_bake.ipynb`) stays unchanged in Part 1. `tools/colab/colab_queue.py` provides the multi-tab Drive queue worker so 1 to 3 parallel Colab L4 tabs can drain queued ship jobs without double-baking across Drive FUSE sync lag:

1. **Queue layout on My Drive (`My Drive/voidsworn_queue/`):**
   - `pending/<job_id>.json`: validated job spec (`job_id`, `faction`, `ships`, `purpose`, `strict`, `pin`, optional `bake_res`, `created_utc`). Names must match `[A-Za-z0-9_-]{1,64}` and symlinks or path traversal are refused. Each pending file stays intact until the job reaches a terminal `done/` or `failed/` receipt; transient Drive `OSError` reads skip and retry cleanly without failing or erasing the pending spec.
   - `active/<job_id>.claim.json`: exclusive claim/lease (`worker_id`, `nonce`, `pin`, `attempt_dir`, `claimed_utc`, `heartbeat_utc`, `lease_sec`, `gpu`, `job_id`) created atomically with `O_CREAT | O_EXCL` + `fsync`. A background heartbeat survives transient Drive `OSError`s across lock and claim I/O and terminates the bake subprocess only when lease ownership is genuinely lost.
   - **Isolated per-attempt staging and per-ship retention:** Each attempt writes into its own `voidsworn_bakes/<job_id>.attempt-<nonce>.tmp` folder. On resume or partial failure, every ship folder is verified independently via `bake.checkpoint()` (without reading reference files) so a damaged ship, half-uploaded disconnect, or changed reference never deletes or rebakes good ships. No `.tmp` folder is deleted until every passing ship inside it has a verified copy in `voidsworn_bakes/<job_id>/` (a tab that loses its lease leaves its attempt folder in place for the winning tab to copy and clean up). Re-queuing a failed job under the same ID with an explicit new `pin` overrides older saved folder pins and bakes fresh at the new commit. Remove `failed/<job_id>.json` before re-queuing the same `job_id`, and use a new `job_id` (or include all ships) when changing the ship subset at the same pin so already-verified ships in `voidsworn_bakes/<job_id>/` are never overwritten.
   - **Transient Drive error survival:** Retries transient Drive `OSError`s (including reference-file errors wrapped in `ValueError.__cause__` and transient `FileNotFoundError` blips on active claims) across heartbeat, verify, and finalize, preserving finished attempts without routing good jobs to `failed/`. Only a claim naming another worker or a terminal receipt counts as lease loss.
   - `done/<job_id>.json`: receipt written after `colab_bake_runner.py` finishes and `verify()` confirms every SHA-256 hash in `My Drive/voidsworn_bakes/<job_id>/`.
   - `failed/<job_id>.json` and `failed/<job_id>.log`: error record written on genuine bake/spec failure while cleaning up the active claim so the tab moves immediately to the next eligible job.
2. **CLI usage (1 to 3 tabs with deterministic sharding):** Run `python tools/colab/colab_queue.py --run --drive-root /content/drive/MyDrive --pin <sha> --max-ships 5 --lease-minutes 90 --tab-index 1 --tab-count 3` (add `--dry-run` to preview, or `--status` to inspect counts). Jobs pinned to another commit or larger than the remaining `--max-ships` budget are skipped cleanly and left untouched.
3. **Part 2 follow-up PR:** The `voidsworn_a100_bulk_bake.ipynb` `QUEUE_MODE` / `TAB_INDEX` / `TAB_COUNT` cell wiring plus Windows 10 `DRIVE_QUEUE_HELPER.bat` and local `--enqueue` / `--pull` commands with dynamic `D:`..`Z:` Drive auto-detection land in Part 2 right after this Part 1 queue-engine PR merges.
4. **Offline self-test:** `python tools/colab/colab_queue_selftest.py` (CPU-only, zero Blender or Godot launches).

## Check the download on Windows

For R547 game views of a checked download, use [the PC Colab review bench](../../docs/playbooks/pc.md#colab-review-bench-issue-3797).

Double-click **SYNC_FROM_DRIVE_CHECK.bat**. Paste the path to the extracted folder containing `run_manifest.json` and press Enter. The helper only reads files. It checks each receipt against the complete batch and rechecks the SHA-256 fingerprints, exported map list and reports. The offline check compares input fingerprints with receipts. Cell 6 also checks the live Drive files. Compare the printed commit and count with cell 6. On **FAIL**, stop and redownload the full folder or rerun the Drive check. On **PASS**, give the Board the folder, commit and count for the separate game checks.

A batch that stopped early (a strict **FAIL** or a stopped session) keeps its saved ships. Check them with `SYNC_FROM_DRIVE_CHECK.bat --partial` (or `--verify --partial` in Colab). Every saved ship is still checked in full, and the check ends with **PARTIAL k of N** and a **NOT BAKED** list. A ship whose run row was lost in a disconnect still passes if its receipt, files and pinned inputs match, and is marked **receipt only**. Bake the listed ships in a new run folder; the stopped folder only resumes at its own pin and selection.

## Publishing an approved selection

`tools/pc/publish_colab.py` takes the full main commit for the **publish** pin. A final run must match it exactly. Resolution tests are always refused, even with approval.

Under R584 the Board can reuse a verified review bake after Ryan approves the views at cameras 26 and 170. Pass `--approval-ref https://github.com/rcbailey12/voidsworn/issues/3245#issuecomment-<id>` after `publish_ship.bat ... --colab-run` or directly to the Python publisher. The publisher reads the comment with `gh api` and checks that the repo owner recorded the OK for the **bake** pin and the selected ships. Put the following on its own line in that comment, replacing the placeholders.

```text
Ryan R547 OK <full bake SHA> <faction ID or comma-separated recipe IDs>
```

The bake pin must be the publish pin or an earlier commit in its history. Each selected ship must be **CURRENT**, **CHECKS** or **PICTURES** at the publish pin. A missing OK, an unreadable comment or a single **REBAKE** stops the whole selection before any backup. The publish plan keeps both pins and the approval link.

## Which saved bakes a later fix makes stale

The runner's resume fingerprint covers only a ship's recipe, build sheet and inventory, so a bake saved before a shared kit or pipeline fix still looks current. Before publishing or rebaking, run `python tools/colab/stale_bakes.py --pin <main sha> <run folders...>` (folders with `run_manifest.json`; without one, `label@<sha>=ship,ship`). It traces what feeds each saved ship from the runner's own steps at both pins (the step scripts and their imports, the ship's own files, its faction kit and the shared kit; selftests and docs never count) and prints **CURRENT**, **REBAKE** with the changed files, or **CHECKS** when only a check script changed. The summary lists ships to rebake. `--why SHIP FILE` shows how a file reaches a ship. Self-test: `python tools/colab/stale_bakes_selftest.py`.

The reviewed list in `stale_bakes.py` exempts only exact before and after source hashes for changes that preserve default bakes (PR #3883, `build` and `ship_steps`; PR #3911, `reference`). Each entry names the ships the edit does change and how: PR #3911 gives `hegemony_HB1` and `hegemony_HF1D` new pictures only, because the reference feeds checks and the concept-camera fit, never the bake. The step lists are still compared.

## Bulk bakes on rented Google GPUs (R604)

**Deprecated (`COLAB-5080-DROP-GCP`):** GCP Spot L4 bulk baking is retired.
Direct bulk bakes to `voidsworn_a100_bulk_bake.ipynb` on Colab A100 instead.

For 20 or more stale ships. The PC is quicker for one or two. Google Compute Engine Spot VMs with one L4 GPU each run the same runner with no notebook and no clicks, under a hard cap of **$25 a month**. A ship takes about 20 minutes, and the whole fleet about 2 hours and $9 on 8 VMs.

**Ryan, once, in normal Chrome:** upgrade Google Cloud Billing from the free trial if it asks, because trial accounts cannot rent GPUs. Use a Google Cloud project that is **only for these bakes**, because the launcher account can see and create VMs anywhere in it. If `embers-517219` runs anything else, make a new project and type its ID when the file asks. Then double-click **GCP_SETUP.bat**, answer its two questions and sign in. It stops if it finds any other VM in the project. It installs Google Cloud CLI, makes a private bucket that deletes its files after 7 days and two small accounts, saves the launcher's key in `%USERPROFILE%\.config\voidsworn` and signs out the account he used. The launcher works only after a run that ends in **PASS**, with nobody but the launcher account signed in. It creates no VM. It keeps its own Google Cloud settings in the `gcloud` folder there, so any other Google Cloud sign-in on the PC stays as it is. Two last steps, on the pages it prints. Set a **billing alert at $25**, because the launcher's cap is an estimate. Then ask Google for **8 preemptible (Spot) L4 GPUs in us-central1**, **8 GPUs (all regions)** and **64 CPUs in us-central1**. Running the file again is safe and never resets the spending record.

**Agents, after Ryan says the setup is done:**

1. Prove it with the pilot, one ship (`voidsworn_S10`) on one VM: `python tools/colab/gcp_bake_launch.py --pilot`. Add `--dry-run` to any launch to see the ships, VMs, cost and exact commands with no cloud call. A dry run always names the default project.
2. For a batch, run `stale_bakes.py` (above) and pass its **REBAKE** list, with the same saved runs: `gcp_bake_launch.py --ships <list> --saved <run folders or label@sha=ship,ship> --pin <merged sha>`. The launcher judges each ship again (about 2 seconds each) and refuses one that is not REBAKE in every saved run that holds it, or that no run holds. No option turns that off. A ship that was never baked gets its first bake on the PC. The launcher then uploads the references in `Downloads\voidsworn_inputs` (see **Once on the PC**). The station pair stays on the PC. Each VM gets about 6 ships. `--max-vms` lowers the limit of 8, but a VM cannot finish more than about 8 ships in its 3 hours. `--zone` picks `us-central1-a`, `-b` or `-c`.
3. When the VMs are gone, run `--pull <run id>` from a checkout of the run's commit. It downloads to `Downloads\voidsworn_test\gcp_bakes` and runs `colab_bake_runner.py --verify --strict` on the folder of each VM whose `DONE` file says exactly PASS. It fails and names every other VM. `surface.json` lists surface misses and `vs-bake.log` has the rest. The Godot proofs, Ryan's OK and the publish steps are the same as for a Colab run.
4. Always finish with `--sweep`. It must end with **PASS 0 vs-bake VMs left**. It deletes `job=vs-bake` VMs that are past their 3 hours or that no launch booked. It fails and names any other, because that one may still be baking. `--sweep --force` deletes those too.

What keeps it safe:

- **One at a time.** A launch and a sweep share a lock, and the second one stops with `database is locked`. Windows drops the lock if a launch crashes.
- **The launcher refuses** a launch with neither `--pilot` nor a ship in `--ships`, a checkout with changes (unless `--pin` names a merged commit), a commit that is not on main, more than 8 VMs, a launch while bake VMs still run, a ship that is not REBAKE, and any launch whose worst case would pass $25 in the calendar month. The worst case is 3 hours for every VM at $0.55 an hour, so 15 VMs a month. It is booked before the launch uploads or creates anything.
- **The cap is an estimate of VM cost, not Google's bill.** The bucket's 7-day clean-up and Ryan's billing alert cover the small storage and download costs. The $0.55 is from Dec 28 2026. Check Google's Spot price for `g2-standard-8` before a big batch and raise `RATE` if it went up.
- **Each VM** uploads its log and deletes itself however it ends, stops unless Blender starts on OptiX, and copies its ships to the bucket every minute. Each minute it also reads the logs of the finished ships. The bake and the three renders must have run on OptiX from start to end, because the runner itself also accepts CUDA. The first ship that did not ends the run with `DONE` as FAIL. Google deletes it at 3 hours in any case.
- **Launching the same ships at the same commit again is the same run.** VMs that ended with `DONE` as PASS are skipped. The others continue from the bucket and bake again any ship that left OptiX or missed the surface gate. If it misses the surface gate again, the fault is in the ship, so fix that and launch at the new commit. Use it also when Google takes a Spot VM back, has none free, or a VM ran out of its 3 hours. The one with `ithar_GP1` may, because that ship alone took 111 minutes on a T4.
- **If Google refuses a VM, the launch stops there.** That VM stays booked at $1.65, because a lost answer does not prove that it never ran. The VMs after it were never asked for, so they are not charged. A killed launch keeps all its bookings.
- **What the bake accounts can reach.** They can delete, read and change only VMs named `vs-bake-`, and open only the bake bucket. Google grants list and create on a whole project, so the name rule cannot limit those two. That is why the project must be only for the bakes.
- **Agents must use only the launcher.** If Ryan signs in to Google Cloud outside the setup file, that sign-in is still on the PC, and signing it out is up to him.
- `python tools/colab/gcp_bake_selftest.py` checks all of this offline.

## What runs

- [FLEET.md](../../docs/ship_pipeline/FLEET.md) identifies the current hulls. The [recipe JSON files](../recipe/ships/) supply wings and variants too. Each recipe must have its actual Python design sheet, concept and paint stack. The retired S9 and traced C15s_23 are superseded by S9O and A17. The old shared strike craft have no sheet recipes.
- The runner follows the [seven recipe stages](../../docs/ship_pipeline/RECIPE.md). It uses the saved stage 2 reference or dumps the build sheet's triangles in stage 3, fits and checks the outline, builds and audits the sheet, bakes the faction stack on OptiX or CUDA, renders the views, exports the stage 6 LOD model and runs the stage 7 checks including `check_export.py` and its failure tests. It uses the recipe's skip-benchmark route. Godot timing, installed readback, interiors, seam checks, approval and publication stay on the PC.
- Each ship folder includes the GLB, all external maps, `manifest_entry.json`, the export and check reports, a labelled contact sheet, a concept comparison, logs and timings. The run manifest records the pin, Blender version, GPU for each target and SHA-256 fingerprints. Review bundles are separate from the PC installer.
- **station** requires main with [PR #3684](https://github.com/rcbailey12/voidsworn/pull/3684). Older pins can preview the plan but cannot certify neutral materials. T2 starts in empty scratch with five fresh 2048px GPU coupons. Only the outpost takes `--t2-glb` from that new T2. The pair gets one receipt after `production_check.py --outpost` and its self-tests pass, all 18 decoded albedos match pixel for pixel, both reported GLB hashes match the files and the T2 source hash matches.
- For maintainers, `python tools/colab/colab_bake_selftest.py` (and `stale_bakes_selftest.py` for the stale-bake list) exercises the notebook, command plans, input selection and download checks without a GPU or Blender. `python tools/colab/colab_bake_runner.py --dry-run --faction all` lists every ship. Use `--faction station` for the pair. A real run also needs `--pin`, a clean checkout and a mounted Colab Drive. The notebook sets `BLENDER` and passes `--out-dir` automatically.
