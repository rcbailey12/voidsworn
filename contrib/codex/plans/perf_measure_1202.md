# Performance measurement fixtures for items 5 to 7

Refs #2691. These fixtures collect evidence for [the performance report](perf_research_1202.md). They do not change game code or set a new performance gate.

## Run on the Board PC

After green checks and Board review, queue `tools/pc/jobs/perf_measure_1202.bat` from the reviewed checkout with the generated hulls and station installed. Set `PIN_NEW` in the job environment to the full lowercase SHA approved by the Board. The launcher checks that HEAD matches the pin and rejects staged or unstaged tracked changes before import, before every GPU step, and before writing a pass. Do not edit the checkout during the run. The receipt folder defaults to a new directory under `%TEMP%`, or pass a new output folder as the first argument. The launcher reads `godot_path.txt`, checks `gpu_go.txt`, imports headlessly, then uses `tmo.bat` to claim the GPU solo for each measurement. Keep the same installed asset manifest for any comparison. The window is 1280 by 720, but the measured 3D viewports are 3840 by 2160 without 3D scaling.

The GPU receipt folder contains the verified source commit, per-arm logs and JSON, and a final `DONE.txt`. A pass needs a completion marker and JSON from each step. Each GPU receipt records the installed ship manifest hash separately from the source commit and names the engine, GPU, driver and renderer. For an offline CI check, run the same bat with `--dry-run` after the project is imported. It runs all three scripts headless without a pin and never claims the GPU. Each script can also run directly.

```text
godot --headless --path godot --script res://bench/perf_measure_storm.gd -- --dry-run
```

### Review regression check

Use a disposable test checkout with the launcher and `godot/bench/perf_measure_storm.gd` tracked. Commit a fake `tools/pc/tmo.bat` that logs each call and returns without running Godot. Use a test profile with a fake Godot executable, `GPU cleared` in `gpu_go.txt`, and an ignored `godot/gen/manifest.json`. Set `PIN_NEW` to the test commit, then append `# planted review edit` to the tracked storm script and invoke the launcher in GPU mode.

The launcher at `0dd5b9b9` reached the watchdog with the planted edit and, when the stub returned valid arm receipts, wrote `PASS gpu` under the clean commit SHA. The fixed launcher exits 2, lists the edited file, and makes no watchdog calls. Repeat with the change staged for the same result. A clean checkout with a matching pin still reaches the stub.

## Read the receipts

| Report item | Receipts | What to compare |
| --- | --- | --- |
| 5. Storm transparency | `storm_high.json`, `storm_max.json` | The same seeded #207 storm and camera serve every arm. Only the matching storm cards or storm volumes are hidden. There are 60 settle frames and 180 GPU samples per arm, plus a repeat baseline to show drift. High has no storm volumes, so that arm reports not applicable. Max keeps the fog pass on when its storm volumes are masked. The result is a marginal draw cost, not the full fog pass cost. |
| 6. Texture memory | `memory_planet.json`, `memory_storm.json`, `memory_belt.json` | Each terrain gets its own process. Compare the live sector map, first battle, return, second battle, and second return. The two battles have the same seed. The campaign map stays resident and is hidden during battle, as in the game. Each leave row is sampled after the battle is freed and the map has drawn 60 frames. Compare retained image IDs, linked texture RIDs, and renderer texture/video/buffer bytes. High totals do not establish paging. |
| 7. Ship and station draws | `draws.json` | The same three installed ships are scanned intact and after damage, with open wounds checked and counted. The installed T2 ring station is measured separately. Compare visible and shadow draws and primitives at look-bench radii 170 and 26. Mesh RIDs are counted once per inventory and the bytes come from each packed LOD index buffer. This reports stored LOD bytes, not the bytes drawn at a particular camera distance. |

Image bytes are exact held world-bake payloads, including mips. Texture payload bytes are estimates from device format, dimensions, layers and mips for recognized formats, and do not include allocator overhead. A null estimate is unknown, not zero. Material and world-bake RIDs are a scoped inventory, so their total will not match the renderer counter, which also covers other textures and render targets. Compare IDs only within the same process.

Dry checks exercise the independent storm masks and median, image deduplication and mip bytes, and packed index byte totals with six LODs per test surface. They do not provide rendered evidence or validate the installed asset set. No pictures or GPU run are part of this delivery.
