# DeepSeek leg, issue 3806 (DeepThink ON and Search OFF verified before and after; signed in via persisted session; pack.md read as document upload; chat https://chat.deepseek.com/a/chat/s/6fc52302-d2d3-4ce9-a034-d30a01e1391b)

1. A - #3124 Meridian and Eclipse surfaces rollout.
Lead: It is the only item that can ride today’s Colab bake for free, and it is blocked by one tiny CI convention fix.
Player sees: Meridian and Eclipse ships show the new surface treatment.
Why now: Fix the SKIP convention and merge before the bake input pin; otherwise the bake misses it.
Size: 1 agent run; 1 CI review round now, plus R547 before install.
Depends: CI skip-list convention fix only.
Rebake: Yes - changes ship surfaces. Before bake input pin the bake carries it free; after bake it forces rebake of touched Meridian/Eclipse hulls plus R547 before install.

2. D - #3140 Thrusters and engine insides from real nozzle shapes.
Lead: It fixes Ryan’s own visible engine complaint in mostly runtime code and is unblocked, with a look-only pilot so no install/rebake risk yet.
Player sees/hears: Engines get real nozzle-shaped layered hot interiors and cruise/turn/parked states instead of one round dot, flat ribbon, and grey inside.
Why now: Unblocked since Dec 10 and directly addresses a Ryan screenshot complaint; run the two-hull Sunward pilot and show Ryan the clip before rollout.
Size: 2 agent runs; 2 review rounds (outside visual pilot review + Ryan pilot clip).
Depends: Model-kit nozzle shape metadata; no install approval yet.
Rebake: No for pilot - look-only runtime effects, no ship-model/surface install; no fleet rebake/R547 from the pilot.

3. C - #2916 Faction identity trim, lights and insignia for the other five factions.
Lead: One small reviewer check unblocks G’s pilots for three factions, but it carries ship-surface rebake risk if it misses the bake.
Player sees: Meridian, Eclipse, and Hullbreaker ships show final trim, lights, and insignia; texture preview verification fails correctly when textures drift.
Why now: The kits are built and passed checks; extend the preview check to textures with a failing fixture, then merge/install with bake and R547 timing in mind.
Size: 1-2 agent runs; 1 reviewer round for the fixture, plus R547 before install.
Depends: PR 3595 kits; gates G’s pilots for three factions.
Rebake: Yes - trim/lights/insignia change ship surfaces/models on those three factions; after bake forces rebake of touched hulls plus R547 before install. If merged before the bake input pin, the bake can carry them, but install still needs R547.

4. F - #1454 Accessibility and reference.
Player sees: An in-game rules reference built from live data tables, rebindable InputMap keys with a Controls tab, and a colorblind mode with shape-coded targeting rings.
Why now: No ship changes and no rebake risk; useful playtest hygiene, but it is three parts and not bake-critical.
Size: 4-6 agent runs; 2-3 review rounds.
Depends: None; mouse/keyboard only per Ryan’s ruling; no controller work.
Rebake: No - no ship changes.

5. G - #3156 Wreck insides rollout.
Player sees: Cut-open wrecks show faction-correct insides - Eclipse wiring/electrical, Glasswright alien geometry, etc.; one pilot hull per faction first.
Why now: Glasswright can pilot immediately; the other three factions wait on C’s trim, so start G only after C’s sequencing is clear.
Size: 4-6 agent runs; 4 review rounds (outside visual + Ryan look per pilot, plus install sign-offs as needed).
Depends: C for Meridian/Eclipse/Hullbreaker pilots; Glasswright immediate; Chorus excluded by design.
Rebake: Pilots no rebake risk; any install after bake on touched hulls forces rebake plus R547.

6. J - #3525 Lyria music stems.
Player hears: 2-3 Shipyard/Dry Dock theme candidates and a Sunward battle loop B; approved tracks pass music checks.
Why now: Fully parallel with everything else and can generate candidates now; Ryan’s ears are the gate, so schedule his A/B listening deliberately.
Size: 3-4 agent runs; 2 review rounds (Ryan A/B listening + music checks).
Depends: Audio seat; Ryan’s listening.
Rebake: No - no ship changes.

7. B - #3765 Balance follow-ups.
Player sees: A corrected balance report first; if changed, the final boss pressures winning fleets through cost mechanics rather than raw damage.
Why later: It needs Ryan’s playtest notes first; report before any change, and keep the sim’s “winning hull” definition and Chorus contradiction straight.
Size: 2-3 agent runs for the report; 1 review round; later changes separate.
Depends: Ryan’s playtest notes; light tier; no ship changes.
Rebake: No.

8. H - Tier 3 UI beyond the in-flight builds.
Player sees: Campaign map and admiral desk screens meeting the Tier 3 motion, motif, layout, and utility-versus-identity checks, with the five-screen side-by-side sign-off.
Why later: Battle HUD and shipyard redesigns are already building elsewhere; this remainder is substantial and gated on Ryan’s five checks.
Size: 5-8 agent runs; 2-3 review rounds including Ryan’s five-screen sign-off.
Depends: In-flight battle HUD and shipyard builds.
Rebake: No - no ship changes.

9. I - #3751 Cross-faction weapon mount consistency, remainder only.
Player sees: Two parity checks pass, and three Eclipse ships’ raised twin-rail turrets are brought in line with the newer battleship’s hull-grown turrets.
Why later: The parity checks are cheap, but the real geometry job touches three Eclipse hulls and must coordinate with a parked PR.
Size: 3-4 agent runs; 2 review rounds; geometry needs R547.
Depends: Related parked PR; Spineguard bow item excluded.
Rebake: Yes for the three Eclipse hull geometry - after bake forces rebake of those hulls plus R547 before install.

10. E - #3065 Trim sheet plus mask pipeline pilot.
Player sees: A two-hull pilot with lower texture memory per ship, giving headroom for detail; nothing installs yet.
Why later: Heavy tier and pilot-only; first fix the CI Nil-to-PackedVector3Array issue, then run the PC pilot. It gates L.
Size: 3-5 agent runs; 2 review rounds.
Depends: CI fix on PR 3092; PC pilot; gates L.
Rebake: No for pilot - look-only, nothing installs; any later texture-pipeline install would need its own R547 check if surfaces change.

11. K - #2924 Battle shipyard.
Player sees: A battle-scene shipyard prop matching the campaign gantry in layout, metal, wear, and damage system, plus a wrecked variant.
Why later: Run 7 with six prior parity failures; it needs its own prop bake and Ryan’s look, but no fleet rebake.
Size: 4-6 agent runs; 2 review rounds (parity bar + Ryan look).
Depends: Own prop bake; no fleet ship dependency.
Rebake: No fleet rebake - prop only; own bake and Ryan look required.

12. L - #3077 Armour plate pop-off.
Player sees: On a heavy hit, a pre-authored armour plate detaches as a real fragment wearing the ship’s finish and exposes the rooms behind it.
Why later: Heavy tier and hard-blocked by E’s pilot plus two other destruct-system jobs.
Size: 5-8 agent runs; 3 review rounds.
Depends: E pilot stage B; #3064; #3080.
Rebake: Yes - changes ship models/surfaces; after bake forces rebake of touched hulls plus R547 before install.

13. M - #1940 Five-notch difficulty dial.
Status: Still live, not done, not replaced - but gated on Ryan’s build/drop pick; B’s recent balance pass raises the bar for any build.
Player sees: A five-notch difficulty dial if built.
Why later: Ryan must pick first; each notch needs balance simulation reports and the old design must be checked against the current game.
Size: 4-6 agent runs plus sim reports; 2 review rounds.
Depends: Ryan’s pick; current-game design check.
Rebake: No - no ship changes.

14. N - #1941 Per-faction economy engine spike.
Status: Still live, not done, not replaced - gated on Ryan’s spike/drop pick; the faction-purse idea partly exists already, and any build would be the largest item here.
Player sees: Faction-specific earning/spending differences if spiked and later built.
Why later: Ryan must pick first; the spike itself is one short design note, but any build is huge.
Size: 1 agent run for the spike note; 1 review round; any build much larger.
Depends: Ryan’s pick.
Rebake: No.

15. O - #1508 Release prep checklist.
Status: Still live but intentionally held, not done, not replaced - write-only and parked until Ryan asks for a release; long lead time risks staleness.
Player sees: Nothing player-visible; a checklist doc covering the playtest-default flip and Steam release steps with owners.
Why later: Explicitly held until Ryan asks for release; writing it long before release tends to go stale.
Size: 1 agent run; 1 review round.
Depends: Ryan asks for release.
Rebake: No.
