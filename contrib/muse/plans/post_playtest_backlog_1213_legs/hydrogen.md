# Hydrogen leg, issue 3806 (Hydrogen picker verified before and after; signed in as Ryan, Ultra; pack.md read as document upload; chat https://gemini.google.com/app/22c6db1b0f7c2a07)

TOP THREE
1. A. #3124 Meridian and Eclipse surfaces rollout: Leads because it is already built and needs only a trivial CI skip-list fix on PR 3587 and Ryan's R547 visual sign-off to install before today's Dec 13 Colab bake pin locks.
2. C. #2916 Faction identity: trim, lights and insignia for the other five factions (the Sunward treatment for the remaining factions): Leads because PR 3595 has already passed checks and needs only a test-scope extension and Ryan's R547 visual sign-off to land before the bake pin locks.
3. B. #3765 Balance follow-ups (report first, then any change): Leads because it resolves a clear simulation concern (final boss at ~20% win rate vs. 60-80% target) as soon as Ryan's imminent playtest notes arrive, with zero rebake risk.

RANKED BACKLOG (DO NEXT ORDER)
1. A. #3124 Meridian and Eclipse surfaces rollout
Player sees: Meridian and Eclipse ships display their full updated surface finishes across every hull in game.
Why now or why later: Do immediately today before the Dec 13 Colab bake's input pin locks, because PR 3587 is already built and waiting.
Size: 1 agent run, 1 review round (Ryan's R547 visual sign-off before install).
Depends on: Fixing the Linux CI skip-list convention on PR 3587 and R547 visual sign-off.
Rebake risk: High if delayed past today's bake pin (changes surfaces on all Meridian and Eclipse hulls).

1. C. #2916 Faction identity: trim, lights and insignia for the other five factions (the Sunward treatment for the remaining factions)
Player sees: Meridian, Eclipse, and Hullbreaker ships gain faction-distinct trim, lights, and insignia matching the Sunward standard.
Why now or why later: Do right after item A because PR 3595 already passed checks and only needs a test extension before the bake pin locks.
Size: 1 agent run, 1 review round (outside check on the test plus Ryan's R547 sign-off).
Depends on: Extending preview verification on PR 3595 to cover textures and R547 visual sign-off.
Rebake risk: High (modifies ship surfaces/models for Meridian, Eclipse, and Hullbreaker hulls, forcing a fleet rebake if delayed).

1. B. #3765 Balance follow-ups (report first, then any change)
Player sees: Final boss encounters and Chorus Veteran runs feel properly tuned and mathematically consistent with intended win rates.
Why now or why later: Run the investigation report as soon as Ryan's playtest notes arrive so the simulation discrepancy (~20% boss win rate vs. 60-80% target) can be triaged.
Size: 1-2 agent runs (1 for the diagnostic report, 1 if follow-up tuning is warranted), 1 review round.
Depends on: Ryan's notes from the imminent full playtest.
Rebake risk: None (light tier; simulation, reporting, and balance data only, no ship model or surface changes).

1. F. #1454 Accessibility and reference
Player sees: Players can open a live-data rules reference page in game, rebind mouse/keyboard battle controls, and see the current build version on the title screen.
Why now or why later: Do early for playtest usability and onboarding without risking the fleet bake, as it is completely unblocked.
Size: 2-3 agent runs (one per sub-part in issue order), 1-2 review rounds.
Depends on: Live data tables for part 1 and Ryan's mouse-and-keyboard-only scope ruling (already settled).
Rebake risk: None (UI and input-mapping work only; no ship model or surface changes).

1. D. #3140 Thrusters and engine insides from real nozzle shapes
Player sees: Engines display shaped nozzle openings with layered hot interiors that shift across cruise, boost, and reverse thrust states.
Why now or why later: Unblocked since Dec 10 and addresses Ryan's direct visual complaint on a high-visibility ship element.
Size: 2-3 agent runs (1-2 for Sunward two-hull pilot, 1-2 for remaining five factions after approval), 2 review rounds.
Depends on: Ryan watching and approving the Sunward two-hull pilot clip before full rollout.
Rebake risk: None during the initial pilot (look-only, nothing installs); low-to-moderate at rollout when nozzle geometry installs.

1. G. #3156 Wreck insides rollout
Player sees: Destroyed and split hulls reveal faction-specific interiors - wiring and electrical guts for Meridian, organic innards for Chorus, and armoured cores for Hullbreakers.
Why now or why later: Start the Glasswrights pilot immediately while Meridian, Eclipse, and Hullbreaker installs wait for item C to land.
Size: 2-3 agent runs (pilots across four factions plus install pass), 2 review rounds (outside visual review plus Ryan's R547 sign-off).
Depends on: Item C (#2916) landing first for Meridian, Eclipse, and Hullbreakers; outside visual review of pilots.
Rebake risk: None during pilots (look-only); moderate-to-high at install if wreck interior geometry is baked into hull meshes.

1. J. #3525 Lyria music stems
Player sees: Players hear a dedicated Shipyard/Dry Dock theme and a fuller Sunward battle loop B alongside the existing campaign map theme.
Why now or why later: Completely parallel with art and engineering work and zero bake risk, though gated by Ryan's ear pick.
Size: 1-2 agent runs (audio generation and music check verification), 1 review round (Ryan's A/B listening pick).
Depends on: Audio seat generating 2-3 candidate stems per slot and Ryan's A/B ear pick.
Rebake risk: None (audio assets and music check tests only; no ship changes).

1. H. Tier 3 UI beyond the in-flight builds
Player sees: The campaign map and admiral desk (dossier) screens drop card-heavy layouts in favor of shared world motifs, full Reduce Motion compliance, and cohesive styling across all five UI screens.
Why now or why later: Wait until the in-flight battle HUD and shipyard screen redesigns finish so all five screens (battle HUD, campaign map, shipyard, admiral desk, Settings) can undergo Ryan's required side-by-side sign-off together.
Size: 3-4 agent runs, 2 review rounds (up-front utility-vs-identity decision plus five-screen side-by-side sign-off with Ryan).
Depends on: Completion of the in-flight battle HUD and shipyard redesigns, plus Ryan's up-front utility-versus-identity split decision.
Rebake risk: None (UI screens only; no ship model or surface changes).

1. I. #3751 Cross-faction weapon mount consistency (remainder only)
Player sees: Faction feature tables and hull weapon sheets match live data, and three Eclipse ships have flush hull-grown turrets matching their newer battleship rather than raised twin-rail turrets.
Why now or why later: Lower urgency than full-faction rollouts and thruster/wreck gaps, and the three Eclipse hull edits must coordinate with a related parked PR and trigger a targeted rebake.
Size: 2 agent runs (1 for the two parity checks, 1 for Eclipse turret geometry), 1-2 review rounds (including Ryan's R547 visual sign-off on the three Eclipse hulls).
Depends on: Coordination with the related parked PR for Eclipse turret work and R547 visual sign-off.
Rebake risk: Moderate (remodels turret mounts on three Eclipse hulls, requiring a rebake of those three hulls).

1. E. #3065 Trim sheet plus mask pipeline pilot
Player sees: Nothing directly in game during this pilot (under-the-hood lower per-ship texture memory if successful, with zero intended visual change).
Why now or why later: Heavy-tier R&D pilot that does not install anything and first requires debugging an open CI failure on PR 3092.
Size: 2-3 agent runs (CI Nil fix on PR 3092 plus PC pilot execution), 1 review round.
Depends on: Fixing the Nil value reaching PackedVector3Array in the death-effects file on PR 3092 and Ryan's approval to continue the heavy-tier pilot.
Rebake risk: None (explicitly a look/benchmark-only pilot; nothing installs).

1. L. #3077 Armour plate pop-off
Player sees: Heavy hits physically detach a pre-authored armour plate wearing the ship's actual finish, revealing internal structure underneath.
Why now or why later: Heavy-tier feature blocked behind three unlanded prerequisites (item E's pilot and destruct-system jobs #3064 and #3080).
Size: 3-5 agent runs, 2 review rounds (including Ryan's R547 sign-off on pre-authored plate cuts).
Depends on: Item E (#3065) pilot landing (stage B), plus destruct-system jobs #3064 and #3080.
Rebake risk: High (alters hull meshes and surface mappings for pre-authored breakaway plates, requiring a fleet rebake at install).

1. K. #2924 Battle shipyard
Player sees: Battle scenes feature a damaged or intact shipyard gantry prop with real metallic wear and rust textures.
Why now or why later: Hold until visual parity lessons from the active ship surface rollouts settle, as it is a background prop with lower player impact.
Size: 2-3 agent runs (run 7+ intact and wrecked prop variants plus prop bake), 1-2 review rounds (Ryan's visual sign-off on the prop).
Depends on: Dedicated prop bake and Ryan's visual approval.
Rebake risk: Low/isolated (a battle-scene prop rather than a fleet ship, so it requires its own prop bake rather than a fleet rebake).

1. M. #1940 Five-notch difficulty dial
Player sees: Players choose from five difficulty notches instead of the current two.
Why now or why later: Park until after the full playtest and item B's balance follow-up, because the current two-difficulty system replaced the October design in practice and needs Ryan's explicit build-or-drop decision.
Size: 3-4 agent runs (auditing old design against current game plus running sim reports across five notches), 1 review round (Ryan's build-or-drop decision).
Depends on: Ryan's explicit build-or-drop decision and item B's balance baseline.
Rebake risk: None (difficulty parameters and balance simulations only; no ship changes).

1. N. #1941 Per-faction economy engine spike
Player sees: Nothing yet (a short design note exploring distinct per-faction earning and spending rules).
Why now or why later: Park near the bottom because even though the spike itself is a short note, its downstream build is a 5+-run system and needs Ryan's explicit spike-or-drop decision.
Size: 1 agent run for the design spike (followed by 5+ agent runs if built), 1 review round (Ryan's spike-or-drop decision).
Depends on: Ryan's explicit spike-or-drop decision.
Rebake risk: None for the spike (design doc only; no ship changes).

1. O. #1508 Release prep checklist
Player sees: Nothing in game (an internal markdown checklist mapping owners to playtest-default flips and save-compatibility).
Why now or why later: Explicitly held at the very bottom until Ryan asks for a release, since writing it now would be premature.
Size: 1 agent run (write-only doc), 1 review round (Ryan's sign-off when release is requested).
Depends on: Ryan explicitly requesting release prep.
Rebake risk: None (write-only documentation; nothing gets flipped or changed in game).

STATUS ASSESSMENT FOR M, N, AND O
M. #1940 Five-notch difficulty dial: Effectively replaced in practice by the current two-difficulty system that shipped later, though the issue itself was never formally closed.
N. #1941 Per-faction economy engine spike: Partially already done in game (factions already have separate earning/spending quirks in live tables), with the full engine spike still unbuilt.
O. #1508 Release prep checklist: Still live as an unstarted, explicitly held item (not done and not replaced), waiting until Ryan requests a release.
