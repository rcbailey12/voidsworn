# Faction identity options for the five non-Sunward fleets

Refs #2916. Concept paint-over, not in game. No ship, kit, paint stack, or light setup changed.

Look at cam 170 first. Sunward can keep the warm bronze disc and amber rows. These fleets should read as ordered cold lamps, a violet eclipse, red hazard signals, refracted glints, and light under living hide, respectively. Use cam 26 to judge what the accent is made of and where it belongs.

| Faction and sheet | A | B | C | Suggested pick |
| --- | --- | --- | --- | --- |
| [Meridian Directorate H10_23](../../../docs/shots/issue-2916-codex/FI-hegemony-sheet.jpg) | **Registry Node.** Blue-steel inlay, evenly spaced blue-white windows, and a raised five-node Registry badge. | **Emergency Pair.** Pale titanium edging, paired cold emergency lamps, and a twin-bar command transponder. | **Sync Lock.** Cobalt-gray ceramic inlay, three close-set cold lights, and a low wedge-and-ring synchronizer. | **A.** The row reads as ordered and repeatable at cam 170. Keep the straight engraved seams and flush panels. |
| [Eclipse D21_23](../../../docs/shots/issue-2916-codex/FI-deathless-sheet.jpg) | **Dead Sun.** Black-glass inlay, a dark cap on the existing core, and a narrow violet corona. | **Archive Collar.** Blackened rhodium insets, short paired violet slots, and a broken collar around the existing core. | **Fold Apertures.** Smoked-violet quartz, three stern crescents, and a shared dark fold-drive bezel. | **A.** One dark disc with a violet edge makes the lost sun the landmark. Keep the etched bands smooth and the accents violet only. |
| [Ashfall Hullbreakers C14s_23](../../../docs/shots/issue-2916-codex/FI-corsair-sheet.jpg) | **Pack Teeth.** Scraped nickel-steel edges, a broken row of red warning studs, and welded scrap teeth around claw marks. | **Wake Sniffer.** Worn manganese-steel edging, three red slots near the bow, and a salvage-built heat scoop. | **Trophy Brace.** Reclaimed blue-gray alloy brackets, red warning pairs, and a chained, gouged midship brace. | **B.** The forward scoop ties the red lights to a job the pack actually does. Leave the old patchwork visible. |
| [Glasswrights I15_11](../../../docs/shots/issue-2916-codex/FI-ithar-sheet.jpg) | **Cracked Lens.** Silvered silica around the existing bridge lens with one short beam crossing a hairline crack. | **Twin Fibres.** Clear dichroic inlays and two mirrored fibre glints inside the existing hull lips. | **Collector Arch.** Smoked mirror facets and a cluster of three glints on the existing bridge arch. | **A.** The mark uses one existing lens. All three are accent and light studies only, with no added part and no proposed change to G3s satin pearl or any leaf colour. |
| [Chorus B21_11](../../../docs/shots/issue-2916-codex/FI-chorus-sheet.jpg) | **Nine Mouths.** Wine-dark cartilage, a grown nine-mouth gland, and muted carmine pores. | **Brood Signal.** A dark translucent belly sac with clustered plum-red light under the skin. | **Mended Spine.** A branched umber scar at the foot of the existing spine, with muted violet pores in two rib valleys. | **B.** The belly reads as a living organ without making a second spine or adding hardware. Keep the ridged wet shell. |

Pick A, B or C separately for each faction. The Board reviews the pictures before any option becomes a build brief.

## Full-size panels

| Faction | A | B | C |
| --- | --- | --- | --- |
| Meridian Directorate | [FI-hegemony-A](../../../docs/shots/issue-2916-codex/FI-hegemony-A.jpg) | [FI-hegemony-B](../../../docs/shots/issue-2916-codex/FI-hegemony-B.jpg) | [FI-hegemony-C](../../../docs/shots/issue-2916-codex/FI-hegemony-C.jpg) |
| Eclipse | [FI-deathless-A](../../../docs/shots/issue-2916-codex/FI-deathless-A.jpg) | [FI-deathless-B](../../../docs/shots/issue-2916-codex/FI-deathless-B.jpg) | [FI-deathless-C](../../../docs/shots/issue-2916-codex/FI-deathless-C.jpg) |
| Ashfall Hullbreakers | [FI-corsair-A](../../../docs/shots/issue-2916-codex/FI-corsair-A.jpg) | [FI-corsair-B](../../../docs/shots/issue-2916-codex/FI-corsair-B.jpg) | [FI-corsair-C](../../../docs/shots/issue-2916-codex/FI-corsair-C.jpg) |
| Glasswrights | [FI-ithar-A](../../../docs/shots/issue-2916-codex/FI-ithar-A.jpg) | [FI-ithar-B](../../../docs/shots/issue-2916-codex/FI-ithar-B.jpg) | [FI-ithar-C](../../../docs/shots/issue-2916-codex/FI-ithar-C.jpg) |
| Chorus | [FI-chorus-A](../../../docs/shots/issue-2916-codex/FI-chorus-A.jpg) | [FI-chorus-B](../../../docs/shots/issue-2916-codex/FI-chorus-B.jpg) | [FI-chorus-C](../../../docs/shots/issue-2916-codex/FI-chorus-C.jpg) |

## Sources and limits

- H10_23 and D21_23 use the `pc-out-2851r4` after-pilot fleet frames. Those show the proper R540 flush and smooth surfaces. Render commit `7e948c783fb54e90813fb3ca068efef598d039e9`, with the working-tree digest recorded in the sidecars.
- C14s_23 uses the Frontier installed-hull baseline from `pc-out-2569r4`. Render commit `9e9fcb38bad89cae849ec4439584b959af2a8a7b`, with the working-tree digest recorded in the sidecars.
- I15_11 uses only the G3s satin-pearl crops from `pc-out-2878r3`. B21_11 uses its C1+A3b crops with the #2894 shell preview as a supporting reference. Both were rendered at `9563f51030e6aacb3842b73e0f47bdeb07417503`. The finalists export was `2d0c41e2bdeb78fddc8877b67567023758cd4396`, and the #2894 preview export was `07364693`.
- The concepts use built-in image generation with the real close and battle frames as edit targets. Cam 170 thumbnails are concept comparisons, not new engine captures or a measured gameplay result. The rendered baseline shown for comparison is unpainted. The runner records `cloud direction check` in the sidecars, and the visible stage is `concept paint-over, not in game`.
