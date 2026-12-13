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

The bake pin must be the publish pin or an earlier commit in its history. Each selected ship must be **CURRENT**, **CHECKS** or **PICTURES** at the publish pin. A missing OK, an unreadable comment or a single unproved **REBAKE** stops the whole selection before any backup. The publish plan keeps both pins and the approval link.

## Which saved bakes a later fix makes stale

The runner's resume fingerprint covers only a ship's recipe, build sheet and inventory, so a bake saved before a shared kit or pipeline fix still looks current. Before publishing or rebaking, run `python tools/colab/stale_bakes.py --pin <main sha> <run folders...>` (folders with `run_manifest.json`; without one, `label@<sha>=ship,ship`). It traces what feeds each saved ship from the runner's own steps at both pins (the step scripts and their imports, the ship's own files, its faction kit and the shared kit; selftests and docs never count) and prints **CURRENT**, **REBAKE** with the changed files, or **CHECKS** when only a check script changed. The summary lists ships to rebake. `--why SHIP FILE` shows how a file reaches a ship. Self-test: `python tools/colab/stale_bakes_selftest.py`.

For a **REBAKE**, add `--prove <ships> --prove-res <pixels> --prove-samples <samples> --json proof.json` to the check above (requires `BLENDER`), then pass `--proof proof.json` with `--approval-ref` to the batch or Python publisher. Only a **CURRENT** export match at the ship's production settings for both pins counts. The default 512 px x4 proxy cannot clear a ship.
The reviewed list in `stale_bakes.py` exempts only exact before and after source hashes for changes that preserve default bakes (PR #3883, `build` and `ship_steps`). The step lists are still compared.

## What runs

- [FLEET.md](../../docs/ship_pipeline/FLEET.md) identifies the current hulls. The [recipe JSON files](../recipe/ships/) supply wings and variants too. Each recipe must have its actual Python design sheet, concept and paint stack. The retired S9 and traced C15s_23 are superseded by S9O and A17. The old shared strike craft have no sheet recipes.
- The runner follows the [seven recipe stages](../../docs/ship_pipeline/RECIPE.md). It uses the saved stage 2 reference or dumps the build sheet's triangles in stage 3, fits and checks the outline, builds and audits the sheet, bakes the faction stack on OptiX or CUDA, renders the views, exports the stage 6 LOD model and runs the stage 7 checks including `check_export.py` and its failure tests. It uses the recipe's skip-benchmark route. Godot timing, installed readback, interiors, seam checks, approval and publication stay on the PC.
- Each ship folder includes the GLB, all external maps, `manifest_entry.json`, the export and check reports, a labelled contact sheet, a concept comparison, logs and timings. The run manifest records the pin, Blender version, GPU for each target and SHA-256 fingerprints. Review bundles are separate from the PC installer.
- **station** requires main with [PR #3684](https://github.com/rcbailey12/voidsworn/pull/3684). Older pins can preview the plan but cannot certify neutral materials. T2 starts in empty scratch with five fresh 2048px GPU coupons. Only the outpost takes `--t2-glb` from that new T2. The pair gets one receipt after `production_check.py --outpost` and its self-tests pass, all 18 decoded albedos match pixel for pixel, both reported GLB hashes match the files and the T2 source hash matches.
- For maintainers, `python tools/colab/colab_bake_selftest.py` (and `stale_bakes_selftest.py` for the stale-bake list) exercises the notebook, command plans, input selection and download checks without a GPU or Blender. `python tools/colab/colab_bake_runner.py --dry-run --faction all` lists every ship. Use `--faction station` for the pair. A real run also needs `--pin`, a clean checkout and a mounted Colab Drive. The notebook sets `BLENDER` and passes `--out-dir` automatically.
