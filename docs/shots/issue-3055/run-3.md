# Issue 3055 run 3

The repeat-battle code is in place. The packaged speed gate and the camera 170 and 26 verdict are still open.

## Load Clock

Both runs used Quick Battle seed 1001, the storm board with 33 terrain hexes, and the same seven ships. Columns list battles 2 through 5 in order, in milliseconds. R7B is the packaged receipt at `e514548c`. The local run used the five distinct hull assets from that receipt and ran headless in lane C while other CPU checks were active. These runs are not a like-for-like speed test.

| Stage | Before, R7B packaged | After, lane C headless |
| --- | --- | --- |
| Click to first order | 3757 / 3900 / 3793 / 4486 | 2461 / 3044 / 4645 / 8898 |
| Cover drop to first order | 1568 / 1558 / 1468 / 1591 | 689 / 737 / 827 / 1310 |
| Round banner | Not marked separately | 511 / 569 / 584 / 1085 |
| Hull prep | 590 / 663 / 655 / 749 | 197 / 315 / 294 / 1026 |
| Wreck hulk warm | 366 / 372 / 356 / 351 | Not drawn headless |
| Cut finish | 254 / 240 / 294 / 357 | No separate stage on these repeats |
| Board and world | 463 / 504 / 472 / 716 | 736 / 1128 / 1864 / 5084 |
| World build alone | 341 / 394 / 343 / 519 | 585 / 795 / 1584 / 4008 |
| Ship import | 234 / 247 / 248 / 389 | 148 / 183 / 527 / 102 |
| Fleet build | 188 / 212 / 202 / 202 | 599 / 610 / 1025 / 1012 |

The first headless trace isolated the unmarked delay after the round banner to the threat worker. The repeat now takes the previous overlay only if the starting rules state matches exactly. On a miss, the worker starts under the existing cover. Neither path removes the banner or relaxes the first-order check.

The last headless run recorded seven finished-cut hits and a matching opening threat and world layout on each repeat. Cached cuts leave stock before any ship can damage or use them. Missing cuts still finish under the cover. Shield contacts share hull-space geometry, but the drawn skin, hit state, ship materials and poses are fresh. The world shares only unchanged rock buffers, never the nodes, decals, lights or animation. Wreck hulk scenes share warmed paint and use fresh nodes.

An earlier real-hull 12-battle headless soak stayed at 160 nodes after every battle, with one parked WorldEnvironment outside the tree. The last four Windows working-set samples were 1419.9 MB. This is CPU evidence only, not a new VRAM result. There is no cold packaged comparison for this revision.

The focused reset check passed on the same seven-ship storm workload with 87 nodes and 50 warm-draw keys after each of four resets. The Load Clock, threat input, battle reads, shield cache and session cut checks also passed.

All 380 saved rules battles matched. The parity wrapper still failed because its threaded test passed after the timeout and the campaign runs produced no records. The standing check wrapper was blocked by subprocess launch errors (`EPERM`).

## Board checks still open

Run `OPUS3010_LOAD_CLOCK.bat`, `OPUS3055_EXE.bat`, and `OPUS3055_COMBAT.bat` on the reviewed head in the GPU lane. Gate on each packaged battle 2 through 5 under 2000 ms, the RAM and VRAM plateau, and Neon's match at cameras 170 and 26. No pictures were taken from headless.

PR 3085 and PR 3386 both touch effect reset. Keep both reset blocks whichever lands second and run the combined two-battle check. Keep the H6-B card reset from 3350/3370.
