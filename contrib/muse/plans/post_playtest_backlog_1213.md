# Post-playtest backlog, in do-next order (issue 3806)

Panel: blind Rey first, then DeepSeek, Qwen (Qwen4-Max), Grok and Hydrogen, chaired by Rey. Every issue body was read Dec 13, 2026. Sizes are agent runs and review rounds, never hours. Rebake means: the item changes ship models or surfaces, so landing it after the Dec 13 Colab bake pin forces a rebake of the touched hulls and a fresh R547 OK from Ryan before install. The Spineguard bow is Ryan's separate pick and is not ranked here.

## Do these three first

1. **#3124, Meridian and Eclipse surfaces.** One CI skip-list fix is all that stands between the finished rollout on PR 3587 and the fleet; merging before the bake pin puts the new surfaces in the bake for free.
2. **#2916, faction trim, lights and insignia.** PR 3595 is one texture-hash check from done, and finishing it unblocks the wreck-insides pilots for three factions.
3. **#3765, balance follow-ups.** A light report that runs on your playtest notes while the feel is fresh, and it sets up the one agreed balance pass instead of piecemeal changes.

## The full order

**1. #3124 Meridian and Eclipse surfaces rollout**
Sees: every Meridian and Eclipse ship wearing the new surface treatment.
Size: 1 run, 1 review round. Depends on: nothing. Rebake: yes for both fleets if it misses the bake pin; free if it makes it.

**2. #2916 Faction identity: trim, lights, insignia**
Sees: Meridian, Eclipse and Hullbreaker ships carrying their finished trim, lights and insignia, the Sunward treatment.
Size: 1 run, 1 review round (the texture-hash fixture fix on PR 3595). Depends on: nothing. Rebake: yes for the three fleets if installed after the pin, plus R547.

**3. #3765 Balance follow-ups (boss cost, hull measure, Chorus carry)**
Sees: nothing directly; the report answers whether winning hull percent counts destroyed ships, re-runs the Chorus boss carry on true snapshots, and prices the boss on cost mechanics rather than raw damage. No boss number changes before it reports.
Size: 2-3 runs, 1 review round. Depends on: your playtest notes. Rebake: none.

**4. #3140 Thrusters and engine insides, Sunward pilot**
Sees: engines with real nozzle shapes and layered, lit insides (cruise, turn, parked) instead of one grey dot on every engine.
Size: 3-4 runs, 2 review rounds (pilot clip to you before any rollout). Depends on: nothing. Rebake: pilot is runtime-side; at most the two pilot hulls if nozzle metadata ships in the model files.

**5. #1454 Rules reference, then key rebinding, then colorblind mode**
Sees: an in-game rules page built from the live tables, then rebindable keys with a Controls tab, then shape-coded rings for colorblind play. Split it and do the reference first: it is the cheapest part and the one a new player touches most.
Size: reference 1-2 runs; rebinding 3-4 runs; colorblind 2-3 runs; 1-2 review rounds each. Depends on: nothing. Rebake: none.

**6. #3156 Wreck insides rollout**
Sees: cut-open Meridian, Eclipse, Hullbreaker and Glasswright wrecks with faction-correct insides (Eclipse wiring, Glasswright alien geometry, never human-scale rooms; Chorus excluded by design).
Size: 2-3 runs per faction pilot, 2 review rounds each. Depends on: #2916 for three factions; Glasswrights can pilot now. Rebake: pilots none; an install after the pin is a rebake plus R547.

**7. #3525 Lyria music stems**
Hears: a dedicated Shipyard theme and a Sunward battle loop B, the two thinnest spots in the 40-track inventory.
Size: 1-2 runs, plus your A/B listen as the only gate. Depends on: your ears; fully parallel with everything above. Rebake: none.

**8. Tier 3 UI beyond the in-flight builds: campaign map and admiral desk**
Sees: the map and the admiral dossier desk brought up to the new HUD and shipyard grammar, judged by your five R578 checks, ending in the five-screen side-by-side.
Size: 1 scoping run, then 4-6 runs and 2-3 review rounds per screen. Depends on: the HUD and shipyard builds landing first, so these inherit their lessons. Rebake: none.

**9. #3751 remainder (weapon mount consistency, after the Spineguard bow)**
Sees: two parity checks closed (E14's table against the live tables, A19's sheet against its slots), then three Eclipse ships regrown into hull-mounted turrets like their newer battleship.
Size: checks 1 run; Eclipse mounts 3-5 runs, 2 review rounds. Depends on: coordination with the parked Eclipse PR. Rebake: yes for E11-E13 if after the pin, plus R547. Do the cheap checks alongside items 1-2; batch the mount rework with the other rebake work so you sign off once.

**10. #3065 Trim sheet and mask pipeline pilot**
Sees: nothing; it buys texture memory headroom per ship, proven on two pilot hulls, nothing installed.
Size: 2-3 runs (the PR 3092 CI fix first: a Nil reaching a PackedVector3Array in the death effects), then the PC pilot; 2 review rounds. Depends on: nothing, but it gates #3077. Rebake: none (pilot only).

**11. #2924 Battle shipyard**
Sees: the station you fight around matching the campaign gantry's metal and layout, plus a wrecked variant.
Size: 3-5 runs, 2-3 review rounds; it is at run 7 after six parity misses, so budget for the bar, not the hope. Depends on: nothing. Rebake: none for the fleet; the prop needs its own bake and your R547 look.

**12. #3077 Armour plate pop-off**
Sees: a heavy hit tearing a real armour plate off to show the rooms behind it.
Size: 4-6 runs, 2 review rounds, once unblocked. Depends on: #3065 stage B, #3064 and #3080, all unlanded. Rebake: yes at install, plus R547.

**13. #1940 Five-notch difficulty dial: your pick first**
Status: still live, not done, not replaced. The two current difficulties cover part of it in practice, but the dial itself was never built.
Size after a build pick: 3-4 runs plus a sim report per notch, 1-2 review rounds. Sequence it after #3765 and the agreed balance pass. Rebake: none.

**14. #1941 Per-faction economy spike: your pick first**
Status: still live, not done, not replaced. Faction purses already exist (Chorus pays in biomass); the per-faction earn-and-spend engine does not.
Size: the spike note is 1-2 runs; anything it leads to is the largest build on this list. Rebake: none.

**15. #1508 Release prep checklist**
Status: still live and accurate as a held item; write-only, nothing flipped, held until you ask for a release (R319).
Size: 1 run, no review rounds. Written early it would be stale when needed. Rebake: none.

## Where the panel disagreed

The top three and the bottom three were near-unanimous. The middle split on #3065: the blind leg ranked it fifth for gating #3077; the other four legs put it tenth because it is heavy, invisible and pilot-only. The chair follows the panel: the gate matters only once #3077 is schedulable, and #3077's other two dependencies are also unlanded. Two leg errors were corrected at the chair and do not appear above: the boss figure is winners keeping 71.9% hull against a 40-60% hope (not a win-rate gap), and Chorus is excluded from the wreck-insides rollout by design.

Legs filed beside this plan in legs/: blind Rey, DeepSeek, Qwen, Grok, Hydrogen.
