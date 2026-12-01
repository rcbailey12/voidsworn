# Overnight GPU proof jobs, Nov 30 2026

Copy the three bats to `Downloads\voidsworn_test` and start `q_overnight_1130.bat` from the GPU sequencer after the
current solo queue, with every Codex lane paused (R293). It runs the 2357 bench, then the BC7 pair.

| Bat | Issue | Pins | Out |
| --- | --- | --- | --- |
| `OPUS2357_BENCH5080B.bat` | 2336 / PR 2357 | NEW 9bdcc95f (PR 2357 after run 11); OLD 140eaec5 (main it merged) | `opus2357bench5080b` |
| `OPUS2302_BC7PAIR.bat` | 2302 (PR 2452) | NEW: main 140eaec5 plus the probe `godot/bench/bc7_pair_2302.gd` and `bc7pair_summary.ps1` | `opus2302bc7pair` |

The 2357 pins: NEW 9bdcc95f (PR 2357 head after run 11), OLD 140eaec5 (the main commit run 11 merged in).

**The encoder.** Stock Windows templates leave the BC7 encoder out, so `Voidsworn.exe` cannot run the BC7 arm. The pair
exports the game's pack from the pinned checkout (`--export-pack "Windows Desktop"`, the exe's own filters) and runs it on
the pinned Godot 4.7.2 editor runtime (`--main-pack`), which carries the encoder. If the pack or its probe fails, the rows
run from the checkout and `summary.txt` says FALLBACK. Shipping BC7 in the exe itself needs a custom export template
with the cvtt module, which is a separate decision.

**What the pair records** per map (planet, storm), arm (off, on) and cache (cold, then warm on the same folder):
`result.json` (VRAM monitors steady and peak, the RenderingDevice texture total, world bake images by format, bake ready
time, 4K frame and GPU times), nvidia-smi before and after, native 4K stills at camera 170 and 26, then side by side
sheets with `diff.json` (mean and largest channel difference, PSNR), and `summary.txt` with the VRAM drop.

Not checked in the cloud: none of this ran on the RTX 5080 here. The probe script passed a headless Godot 4.7.2 parse
and its `--probe` and `--compare` paths only.
