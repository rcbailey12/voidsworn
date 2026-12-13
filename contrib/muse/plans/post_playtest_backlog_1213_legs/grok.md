# Grok leg, issue 3806 (Fast verified before and after; signed in via persisted session; pack.md read as document upload; chat https://grok.com/c/ccc66412-82e7-49d9-894e-4b506d81033c)

Top three (why they lead)
1. A - The only item that can still ride today’s bake for free; one CI convention fix unlocks new surfaces on every Meridian and Eclipse hull with zero extra bake cost.
2. C - Tiny remaining CI/texture-check fix lands the already-built trim kits that three of G’s wreck-inside pilots require; doing it now keeps the pilot queue from stalling.
3. D - Unblocked runtime work that directly answers Ryan’s own visual complaint; a short pilot clip gives him something concrete to react to before playtest without touching the bake.

Ranked “do next” list
1. A. #3124 Meridian and Eclipse surfaces rollout
(1) Every Meridian and Eclipse ship in the fleet shows the new surface treatment instead of the old one.
(2) Bake is running today; merging before the input pin is the only free ride available. Delay and the surfaces stay out until a later bake + R547.
(3) 1 agent run + 1 review round.
(4) None (surfaces already built on PR 3587).
(5) Rebake risk: yes if it lands after the bake pin (surfaces change); none if it makes the pin.

2. C. #2916 Faction identity: trim, lights and insignia (other five factions)
(1) The five non-Sunward factions gain their finished trim, lights and insignia treatment on the final hulls.
(2) One small reviewer catch blocks three of G’s pilots; landing the kits now unblocks the wreck-inside queue without waiting for playtest notes.
(3) 1 agent run + 1 review round.
(4) None (kits already on PR 3595).
(5) Rebake risk: yes (trim/surfaces change); pilots remain look-only until install + R547.

3. D. #3140 Thrusters and engine insides from real nozzle shapes
(1) Engines show real nozzle geometry, layered hot interiors, and distinct cruise/turn/parked states instead of a single grey dot and ribbon.
(2) Unblocked since Dec 10, pure runtime, and Ryan already complained about the current look; pilot clip first gives him a decision point before any rollout.
(3) 2-3 agent runs (Sunward pilot + remaining factions) + 2 review rounds (pilot look + final).
(4) None.
(5) Rebake risk: none for the pilot (look-only); yes on any later install that changes engine surfaces/models (R547 required).

4. B. #3765 Balance follow-ups (report first)
(1) No immediate visual change; later balance tweaks would alter how much hull a winning fleet keeps against the final boss and resolve Chorus win-rate contradictions.
(2) Explicitly needs Ryan’s playtest notes first; doing the investigation work now would be wasted without those notes. Light tier, no ship changes.
(3) 1-2 agent runs (reports + inspection) + 1 review round (Ryan).
(4) Ryan’s playtest notes.
(5) Rebake risk: none.

5. G. #3156 Wreck insides rollout
(1) Destroyed Meridian, Eclipse, Hullbreaker and Glasswright ships open to faction-correct interiors (electrical for Eclipse, alien geometry for Glasswright, etc.).
(2) Glasswright pilot can start immediately; the other three wait only on C’s trim. Pilots give Ryan visual decisions before any install, and playtest will produce wrecks.
(3) 4 agent runs (one pilot hull each) + 4 review rounds (outside look + Ryan per faction).
(4) C for three factions; Glasswright independent.
(5) Rebake risk: none while pilot-only; yes on later install (hull interiors/surfaces) + R547.

6. J. #3525 Lyria music stems
(1) Shipyard/Dry Dock gets a dedicated theme; Sunward battle pair gains a longer loop B that Ryan can hear in-game.
(2) Fully parallel, zero ship risk, and the thinnest audio spots are already known; only Ryan’s listening gates the winners.
(3) 1-2 agent runs (stem generation) + 1-2 review rounds (Ryan A/B + music checks).
(4) Ryan’s ears / listening time.
(5) Rebake risk: none.

7. F. #1454 Accessibility and reference (three parts in issue order)
(1) Players get a live rules-reference page, rebinding for battle keys, a Controls tab, and shape-coded targeting rings for colorblind mode.
(2) Directly improves the imminent playtest experience for Ryan and any external testers; no ship work, so it can run in parallel with bake and visual pilots.
(3) 3-4 agent runs + 2 review rounds.
(4) None.
(5) Rebake risk: none.

8. I. #3751 Cross-faction weapon mount consistency (remainder)
(1) Three Eclipse ships lose their raised twin-rail turrets and match the newer battleship’s integrated mounts; parity checks confirm the rest.
(2) Model work is real but limited to three hulls and coordinated with an existing parked PR; better done before playtest than after if the mounts are noticeable.
(3) 2 agent runs + 2 review rounds (geometry + Ryan look).
(4) Related parked PR for coordination.
(5) Rebake risk: yes (hull geometry change) + R547.

9. E. #3065 Trim sheet plus mask pipeline pilot
(1) Nothing visible in a normal play session yet; the pilot proves lower texture memory on two hulls.
(2) Gates the heavy L item and needs a CI fix first; better to clear the pilot before playtest so the memory headroom is known.
(3) 2 agent runs (CI + pilot) + 1 review round.
(4) CI fix on the death-effects Nil.
(5) Rebake risk: none (pilot only).

10. K. #2924 Battle shipyard
(1) The battle scene gains a shipyard prop (and wrecked variant) that matches the campaign gantry’s metal, wear and layout.
(2) Already at run 7 with repeated parity failures; useful for playtest atmosphere but not blocking any other work and needs its own bake + Ryan look.
(3) 2-3 agent runs + 2 review rounds.
(4) None (prop, not fleet ship).
(5) Rebake risk: none for fleet; prop needs its own bake + Ryan look.

11. H. Tier 3 UI (campaign map + admiral desk)
(1) Campaign map and admiral desk screens meet the five Tier 3 checks (motion rules, shared motifs, five-screen sign-off, card-free layout, utility/identity split).
(2) Battle HUD and shipyard are already building elsewhere; these two screens matter for the full playtest loop but are lower urgency than anything that changes ships or balance data Ryan will see first.
(3) 4-6 agent runs + 2-3 review rounds (including the five-screen sign-off).
(4) Ryan’s five Tier 3 checks / attention.
(5) Rebake risk: none.

12. L. #3077 Armour plate pop-off
(1) On a heavy hit a pre-authored armour plate detaches as a real fragment, exposing rooms behind it.
(2) Hard-blocked on E’s pilot plus two other destruct jobs; heavy tier, so it waits until the pilot path is proven.
(3) 3-4 agent runs + 2 review rounds.
(4) E (stage B) + #3064 + #3080.
(5) Rebake risk: yes on install (surfaces/fragments) + R547; none while still blocked.

13. M. #1940 Five-notch difficulty dial
(1) (If built) a five-position difficulty control instead of the current two.
(2) Ryan must first decide build-or-drop; the current game just shipped a major balance pass and two difficulties.
(3) 1 agent run (design check) then, if approved, multiple balance sims + review rounds.
(4) Ryan’s explicit pick.
(5) Rebake risk: none.
Status: still live (awaiting Ryan’s build-or-drop decision).

14. N. #1941 Per-faction economy engine spike
(1) (If built) each faction would earn and spend by its own rules (biomass already exists for one).
(2) Ryan must first decide spike-or-drop; any real build would be the largest item on the list and is not needed for the imminent playtest.
(3) 1 agent run for the design note; full build would be many runs.
(4) Ryan’s explicit pick.
(5) Rebake risk: none.
Status: still live (awaiting Ryan’s spike-or-drop decision).

15. O. #1508 Release prep checklist
(1) Nothing in-game; a written checklist only.
(2) Explicitly held until Ryan asks for a release; writing it early makes it go stale.
(3) 1 agent run + 1 review round.
(4) Ryan asking for release work.
(5) Rebake risk: none.
Status: still live but deliberately deferred (not done, not replaced).
