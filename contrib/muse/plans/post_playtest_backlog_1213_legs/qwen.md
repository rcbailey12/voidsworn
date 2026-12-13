# Qwen leg, issue 3806 (Qwen4-Max verified in the selector before sending and in the header after; signed in via persisted session, no takeover needed; pack.md read as document upload; chat https://chat.qwen.ai/c/76104f5d-713b-4bd9-b713-4c442d24e482)

Ranked "do next" order. Bake pin (today, Dec 13) is the only hard clock in the pack; everything else sorts by playtest value, then dependency chains, then Ryan-gated decisions.

1. A - #3124 Meridian/Eclipse surfaces rollout
Leads because one CI convention fix is all that stands between the Meridian and Eclipse surfaces and the buildable shipyard they already depend on. Two days after the pin, bake those surfaces, and the shipyard stops waiting on art.
Player sees: Meridian and Eclipse ships in the same surface language as the existing fleets - clean, legible hulls instead of placeholder-looking exteriors.
Why now: with the bake pin set, the remaining blocker is a single convention fix that unlocks a concrete downstream build (shipyard), so it leads the post-bake queue.
Size: 1 agent run; 1 review round.
Depends on: CI convention fix; bake merge (#1 pin).
Rebake risk: low - the surfaces merge after the bake, so the bake doesn't touch them.

2. C - #2916 Trim, lights, insignia for the other five factions
Leads because it is one reviewer catch away from shipping - five factions' trims, lights, and insignia finished in a single pass, with the Meridian/Eclipse fix already in flight from the item above.
Player sees: every faction's ships carrying their own trim, lights, and insignia instead of a half-finished set.
Why second: it is a near-finished polish pass that lands right after the blocking surface work and needs no further decisions.
Size: 1 agent run; 1 review round.
Depends on: none - the reviewer catch is already written; the Meridian/Eclipse surface fix is covered by the item above.
Rebake risk: low.

3. B - #3765 Balance follow-ups, report first
Leads because it is light, touches no ships, and without it the playtest debrief has nothing to measure the build against.
Player sees: nothing directly in game; the playtesters get a short report shape that makes their feedback evidence instead of anecdote.
Why third: it is report-first groundwork that has to exist before the playtest debrief, so it goes ahead of heavier art and system work.
Size: 1 agent run; 1 review round.
Depends on: none.
Rebake risk: none.

4. D - #3140 Thrusters and engine insides from real nozzle shapes
Player sees: engines with real nozzle shapes, and cut-open ships showing engine insides that match the outside - no more black-box engine rooms.
Why fourth: once the bake is pinned and the surface language is rolling, the next most visible ship-side payoff is engines; it feeds the wreck insides later, so it sits ahead of them.
Size: 1 agent run; 1 review round.
Depends on: Meridian/Eclipse surface language from the item above - the nozzle shapes should land in the same language.
Rebake risk: low.

5. J - #3525 Lyria music stems
Player hears: a dedicated Shipyard/Dry Dock theme and a Sunward battle loop that replaces the current placeholder music in two named moments.
Why fifth: audio work is parallelisable and the two named moments are the most obvious sound gaps in the playtest build.
Size: 1 agent run (two stems); 1 review round (Ryan's ear).
Depends on: none.
Rebake risk: none.

6. F - #1454 Accessibility and reference, in the issue's own order
Player sees: a rules page that always matches the current build, keybindings that explain themselves, colourblind-safe palettes, and text that scales cleanly.
Why sixth: the pack's own issue order is the build order - rules first, then controls, then palette, then text - so this item goes here as a single run in the issue's sequence.
Size: 1 agent run; 1 review round.
Depends on: none.
Rebake risk: none - a reference and accessibility pass doesn't change art or systems.

7. E - #3065 Trim sheet plus mask pipeline pilot
Player sees: nothing directly; the payoff is lower texture memory and a reusable mask pipeline the later trim and wreck work can build on.
Why seventh: it is a technical pilot that should be proven before the dependent trim-mask and wreck work scales it - cheap to prove now, expensive to redo if it lands late.
Size: 1 agent run (pilot); 1 review round.
Depends on: none, but the trim-mask rollout waits on this pilot's outcome.
Rebake risk: none - the pilot is tooling, not baked art.

8. I - #3751 Cross-faction weapon mount consistency, remainder
Player sees: the three Eclipse ships carrying the same mount rules as the other factions - consistent hardpoints instead of one faction's odd mounts.
Why eighth: the balance follow-ups above should settle before the last mount rules are locked in, so this remainder waits for that report.
Size: 1 agent run; 1 review round.
Depends on: balance follow-ups (item 3); the Eclipse surface work (item 1).
Rebake risk: low.

9. G - #3156 Wreck insides rollout
Player sees: cut-open wrecks show faction-correct insides for Meridian, Eclipse, and the five factions above - no more generic wreck interiors.
Why ninth: it builds on the thruster/engine-inside language and the surface rollout, so it follows both.
Size: 1 agent run; 1 review round.
Depends on: thrusters and engine insides (item 4); the surface rollout (items 1 and 2).
Rebake risk: low.

10. H - Tier 3 UI beyond the in-flight builds
Player sees: a campaign map and admiral desk sharing the HUD language from the in-flight build - the next layer of the game outside combat.
Why tenth: it is the largest single-art lift on the list, so it goes after the quick wins and after the surface language it has to match.
Size: 1 agent run; 2 review rounds (one for the map, one for the desk).
Depends on: Meridian/Eclipse surface language (item 1).
Rebake risk: low.

11. K - #2924 Battle shipyard prop
Player sees: a battle-scene shipyard gantry matching the campaign shipyard art - the same structure in both places.
Why eleventh: it needs the shipyard art from the item above to match against, so it waits for the surfaces to land.
Size: 1 agent run; 1 review round.
Depends on: Meridian/Eclipse surfaces (item 1).
Rebake risk: low.

12. L - #3077 Armour plate pop-off
Player sees: a heavy hit tears one armour plate loose as a real fragment, and the damaged ship keeps fighting with the gap visible.
Why twelfth: it is a satisfying moment, but it needs the surface language settled so the fragment reads as part of the ship.
Size: 1 agent run; 1 review round.
Depends on: Meridian/Eclipse surfaces (item 1).
Rebake risk: none.

13. M - #1940 Five-notch difficulty dial
Status: still live, but only as a decision - nothing built, and nothing on the list depends on it.
Player sees: nothing yet; a five-notch dial would let players pick their difficulty instead of the current single setting.
Why here: it is Ryan-gated, and the pack's own instruction puts Ryan-gated items after the agent-runnable work - the other twelve are all agent-runnable, this and the next two are not.
Size: 1 agent run (the decision itself); 1 review round (Ryan's pick).
Depends on: Ryan's pick.
Rebake risk: none.

14. N - #1941 Per-faction economy engine spike
Status: still live as a decision; the spike note is unwritten, and the idea is partly already in game (per-faction purses, one faction paying in biomass), which shrinks the spike but not the build.
Player sees: nothing from the spike itself, a one-page note on how each faction would earn and spend differently; a later build would change how every faction pays for its fleet.
Why later: gated on Ryan's spike-or-drop pick, and any build after it is the largest item on this list - wrong side of a first playtest. Existing purses mean there is no pressure to decide now.
Size: 1 agent run (spike note); 1 review round (Ryan's pick). Build deliberately unsized here.
Depends on: Ryan's pick; the existing per-faction purse system as starting point.
Rebake risk: none.

15. O - #1508 Release prep checklist
Status: still live but deliberately held - not done, not replaced; explicitly parked until Ryan asks for a release.
Player sees: nothing in game; a doc listing the playtest-default flip and Steam release steps, each with an owner, and nothing gets flipped.
Why last: write-only work that goes stale if written long before release, so writing it now buys nothing and spends a review round. If the imminent playtest needs the default flip, that is a separate one-line ask, not this doc.
Size: 1 agent run; 1 review round (Ryan's release ask plus owner sign-off).
Depends on: Ryan asking for a release.
Rebake risk: none.
