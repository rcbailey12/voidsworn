# Embers of the Hollow Sun: Canon Bible (Round 9, Dec 10 2026)

**Status:** Approved Canon Bible (Round 9, Dec 10 2026, Issue #3616). Supersedes `contrib/opus/compute/lore_bible_r8.md` (which remains in the repo as dated history). Internal code ids (`voidsworn`, `hegemony`, `corsair`, `chorus`, `ithar`, `deathless`, hull ids, admiral ids, core ids, and story flags) never change. Only player-facing canon and copy follow this document.

## Locked Canon Changes in Round 9 (Dec 10 2026)

1. **Four-millennia collapse timescale (`4,000 years` / `four millennia` / `forty centuries`):** Replaces the old 1,000-year timescale everywhere. Overdriving the Lattice 4,000 years ago flung the four unheld cores out at sub-relativistic drift (about 0.5% to 1.5% of light speed), carrying them **20 to 60 light-years** across the three neighboring star sectors.
2. **Sunward Crusade and Meridian Directorate history (`S1`):**
   - Humanity expanded into this region **~600 to 800 years ago**. The Meridian Directorate and its optimizing Registry consolidated the core worlds **~350 to 450 years ago**.
   - The **Vesper Reach** grew as a rugged outer-frontier industrial province for **300 to 500 years** before the Siphoning: heavy forged black-iron hulls with raw slatted radiators, a self-reliant low-implant frontier culture, independent belt yards, and miners who recovered **fractured casing shards** of `S-6 Seren` (dismissed by Meridian as frontier salvage).
   - The Eclipse flipped the **Siphoning ON ~150 years ago** (~120 to 150 years ago).
   - Meridian wrote off the dimming frontier and the Reach seceded as the **Sunward Crusade ~120 years ago** (~100 to 120 years ago, 4 to 5 human generations), cutting out its remaining implants and launching strike expeditions every few years plus major crusade waves every decade or two.
   - Meridian captured its first **intact, live core (`V-2 Vyre`) ~25 years ago** after the Siphoning woke the cores' relay signals, turning the Registry's full focus onto Registry Order 41.
3. **Strict species canon (2 human, 4 non-human):** Only the **Sunward Crusade** and **Meridian Directorate** are human. The **Ashfall Hullbreakers** are strictly **non-human** void hunters (huge, hunched, plate-faced and furred heavy-gravity predators, fast-maturing in ~8 to 10 years, ~45 to 60 year natural lifespan, jump drives brute-forced from early belt wrecks). The **Glasswrights**, **the Eclipse**, and **the Chorus** all descend from the ancient non-human **Starwrights** and their three pre-collapse guilds: **Optics**, **Archive-Frames**, and **Bio-Vats**. Never use `"alien"` or `"aliens"` in player-facing faction descriptions or non-human self-descriptions (avoid human-centric framing).
4. **The Chorus (`B1` + `4A`):** Grown immediately after Ardent's collapse 4,000 years ago (fixing r8's "centuries after" contradiction). **Stellar-resonance cold dormancy** around `H-3 Calyx` kept the main swarm sleeping in deep space until the Eclipse ignited the Siphoning ~150 years ago. **Acid-vat alloy and biomass digestion** breaks down both enemy crews and metal hulls into `bio`. Full Chorus purity: zero credits, zero human diplomacy, never fields steel warships (companion engine ticket `#3627`), sentences strictly 12 words or fewer.
5. **Eclipse (`C1` + R2 article rule):** Short badge and table display name stays **`Eclipse`** (`FACTIONS.deathless.n = "Eclipse"` keeps `faction_name_check.gd` green), while running prose uses **`"the Eclipse"`** (`stop the Eclipse`, `shatter the Eclipse's siphon`, `the Eclipse's archival frames`). Visual canon is locked to live built ships (`docs/playbooks/factions.md` R571, `tools/blender/kits/eclipse/stack.py`, `godot/fx/faction_looks.json`): **satin violet-obsidian plates, thin cold violet-white corona, violet-white core, and warm white-gold drive and portrait-ring accents (no bronze, no green, no silver)**. Long cold-cycle dormancy explains low frame counts across 4,000 years. Shipyards lawfully wake unassigned minds from cold Archive storage, while Beat 2 takes place at an isolated yard with none staged locally.
6. **The Glasswrights (`2A` + `6A`):** Live 300 to 400 years (~10 to 13 generations across 4,000 years). Hulls are **opaque warm-white pearl ribbons and glowing stained-glass mosaic seams** (never clear, smoked, or faceted crystal). Reserve "three centuries" for individual veteran ships and captains. Ardent, the Lattice, and `The Unfinished` trace back to **our ancestors ten generations ago**, preserved in optical light-archives. Mobile kiln-flocks still blow warships from reclaimed `cullet`, while pre-collapse Ardent primary hardware is irreplaceable.
7. **Multi-sector continuity, prose discipline, and Hunter naming (`2A`, `3A`, `5A`, `6A`, R2, R575):** Command Desk blurbs read like player-facing narrative game copy (never art-brief checklists, never `"alien"`, and zero semicolons) and state the shared Starwright origin plainly in one line on Glasswrights, Eclipse, and Chorus. Sector Hunters (internal code key `nem_` / `NEM_FAC`) rotate across sectors (`H2 != H1`, `H3 != H2`), so Sector II and III callbacks track fleet reputation, intercepted feeds, and Sector I actions using Chorus-safe phrasing without blaming a new sector's commander for Sector I's raid. All six `NEM_FAC` name, title, and scar pools align cleanly to `ADMIRALS`. Zero semicolons (`;`) and zero em or en dashes appear in player-facing prose. All retired names, old ship descriptions, and oceanic/maritime holdouts are purged (R575, PR #3747).

---

## Quick Reference

### The Six Factions

| Faction (id) | Species & Origin | Who They Are | Ship Look | Motive at the Hollow Sun |
| --- | --- | --- | --- | --- |
| **Sunward Crusade** (`voidsworn`) | Human (frontier province 300 to 500 yrs, seceded ~120 yrs ago) | Forty freezing systems of the Vesper Reach written off by Meridian. Unaugmented, no AI, fallen names chalked on hulls by hand. | Black-iron blades, frost-white markings, slatted ember-orange radiator spires. | Destroy the Eclipse's siphon arrays before Vesper's worlds freeze. |
| **Meridian Directorate** (`hegemony`) | Human (central authority consolidated ~350 to 450 yrs ago) | Humanity's dominant central authority, steered by the Registry, a vast optimizing network linked to every citizen and warship. | Pale grey and steel-blue wedges, implant-blue sync strips, recessed bow ion trench, drone escorts. | Secure the perimeter and claim all six Lattice cores under Registry Order 41. |
| **Ashfall Hullbreakers** (`corsair`) | Non-human void hunters | Huge, hunched, plate-faced and furred heavy-gravity predators from the Ashfall belt. Hunt in packs by ion wake, heat spike, and comms leaks. | Lopsided soot-black and rust bricks patched with bolted enemy plate, top-deck rocket racks, dim red lights. | Claim R-5 Rook and strip the richest wreck field in known space. |
| **The Chorus** (`chorus`) | Non-human bio-weapon (Starwright Bio-Vats splinter) | Grown by the Fleshwrights right after Ardent fell to destroy the Eclipse. It ate its makers, slept cold around Calyx, and woke when the Siphoning began ~150 years ago. | Grown eyeless hulls of muddy olive-brown hide, ridged ochre-bone chitin bands, dark open pores, bile yellow-green internal glow. | Devour the other five cores and finish the war against the Eclipse. |
| **The Glasswrights** (`ithar`) | Non-human (Starwright Optics guild) | Starwrights who stayed flesh. Tall, slender four-armed optical engineers living 300 to 400 years (~10 to 13 generations since Ardent died). | Opaque warm-white pearl ribbons, silver edges, combed-glass canes, glowing stained-glass mosaic seams, blown-in lenses. | Recover the last primary lens and shut down all six cores forever. |
| **Eclipse** (`deathless`, prose: "the Eclipse") | Non-human minds in machines (Starwright Archive-Frames guild) | Starwrights who overdrove Ardent 4,000 years ago to upload into machine bodies. Built a stellar frame across millennia in cold cycles, then lit the Siphoning ~150 years ago. | Satin violet-obsidian sunshade plates, smoked violet ports, thin cold violet-white corona, white-gold drive accents. | Lock all six cores into the stellar frame and ignite a new sun. |

### The Six Lattice Cores ("The Embers")

| Core (id) | Protocols | Shaped Faction | History & Awakening |
| --- | --- | --- | --- |
| **K-1 Kovar, the Unbent** (`iron`) | Armor, flank fire, outlasting | Eclipse | Never left the dead Ardent system. Held by the Eclipse. |
| **V-2 Vyre, the Storm Queen** (`storm`) | Shields, ion overload, arc discharge | Meridian Directorate | Drifted outward for millennia. Its relay signal woke under the Siphoning and a Meridian survey fleet captured it intact ~25 years ago. |
| **H-3 Calyx, "the Hunger Below"** (`hunger`) | Squadrons, boarding, battlefield feeding | The Chorus | Seized by the Fleshwrights in the collapse to power their bio-vats. The Chorus grew around it and slept cold beside it until ~150 years ago. |
| **A-4 Astra, the Silent Star** (`star`) | Lances, long-range precision, critical hits | The Glasswrights | Recovered and caged by the Glasswrights. Flown throttled only to hunt the other five, slated to be shut down last. |
| **R-5 Rook, the Breaker** (`rook`) | High-G burns, ramming prows, momentum | Ashfall Hullbreakers | Drifted into the outer wreck fields. Awakened relay pings drew the Ashfall packs into the rim. |
| **S-6 Seren, the Last Flame** (`ember`) | Torpedoes, thermal fire, chain detonations | Sunward Crusade | Drifted toward Vesper's outer belt. Belt miners studied fractured outer casing shards centuries before secession to forge Vesper's sear and cinder weapons. |

---

## 1. The Shared World and Setting Rules

### 1.1 The Setting in One Paragraph

Three contested star sectors spanning roughly 20 to 60 light-years surround the **Hollow Sun**, a black hole ringed by the glowing plasma disc of a dead star and an ancient battlefield circling its rim. Four thousand years ago it was **Ardent**, the home star of the **Starwrights**, a non-human civilization of makers organized into three great guilds: Optics, Archive-Frames, and Bio-Vats. Together they built the **Lattice** to harvest Ardent's power. The Archive-Frames movement seized the Lattice and overdrove the star to power the **Upload** of billions of minds into machine frames, collapsing Ardent into a black hole. The Starwrights shattered three ways: the uploaded machines (**the Eclipse**), the optical craftspeople who stayed flesh (**the Glasswrights**), and the Bio-Vats splinter (the **Fleshwrights**), who immediately grew a living weapon (**the Chorus**) that consumed them and fell into cold dormancy around its stolen core. Six ship-sized master control cores of the Lattice survived: the **embers**. Across forty centuries in cold cycles, the Eclipse assembled a colossal stellar frame around the Hollow Sun. About 150 years ago they turned the **Siphoning** on, draining stellar energy from neighboring stars through jump relays and waking the dormant Chorus. When the human **Meridian Directorate** wrote off the freezing frontier worlds of the **Vesper Reach** about 120 years ago, that rugged industrial province seceded as the **Sunward Crusade** to destroy the Eclipse's siphons. Twenty-five years ago, Meridian captured an intact core (`V-2 Vyre`) and committed its navy to seize all six. Now all six factions, including the non-human **Ashfall Hullbreakers** hunting `R-5 Rook` and the richest wrecks in known space, converge on the Hollow Sun's rim.

### 1.2 Canonical Timeline

- **~4,000 years ago (Four Millennia / Forty Centuries Ago): The Collapse of Ardent.** The Archive-Frames guild seizes the Lattice and overdrives Ardent to finish the Upload. Ardent collapses into the black hole now called the Hollow Sun. `K-1 Kovar` stays trapped in the dead system, while the Fleshwrights seize `H-3 Calyx` as they flee. The four unheld cores (`Vyre`, `Astra`, `Rook`, `Seren`) are flung outward at sub-relativistic drift (roughly 0.5% to 1.5% of light speed), carrying them **20 to 60 light-years** across the three neighboring star sectors over the next four millennia. Fleets cross those sectors by jump drive in days or weeks, while the driveless cores drifted for forty centuries.
- **Immediately after the collapse (~4,000 years ago): Birth and Dormancy of the Chorus.** The Fleshwrights use `H-3 Calyx` to power their war vats and grow the Chorus as a living weapon built to tear the Eclipse apart. The organism merges, multiplies, and consumes its makers. Engineered to hunt dense stellar energy and Lattice resonance, with Ardent dead and the Eclipse running dark in cold cycles, the main swarm settles into **stellar-resonance cold dormancy** around Calyx in the deep void between stars, leaving only scattered dormant seed-pockets on warm moons.
- **Across the four millennia since:**
  - **The Glasswrights** wander the nearby sectors across **10 to 13 generations** (each living 300 to 400 years), keeping Ardent's fall alive through optical light-archives and unbroken family craft lines. Mobile kiln-flocks blow fleet warships from reclaimed `cullet`. They recover and cage `A-4 Astra`.
  - **The Eclipse** spends forty centuries in long **cold-cycle dormancy**, waking in work epochs to harvest dead matter and build the colossal stellar frame around the Hollow Sun. Billions of uploaded minds wait unassigned in cold Archive storage. Active commanders accumulate only single-digit frame restorations over four millennia.
  - **~600 to 800 years ago:** Humanity expands into this stellar region across multiple early frontier administrations (watched from afar by Glasswright scouts).
  - **~350 to 450 years ago:** The **Meridian Directorate** and its optimizing **Registry** consolidate the human core worlds.
  - **300 to 500 years before the Siphoning:** The **Vesper Reach** develops as a rugged outer-frontier mining and industrial province: heavy forged black-iron hulls with raw slatted radiator spires, low-implant frontier self-reliance, and independent yards along the Cinder Line. Belt miners recover **fractured casing shards** from `S-6 Seren` to build hotter plasma and sear coils. Meridian dismisses those shards as crude frontier salvage.
  - **Centuries ago (independently):** The non-human **Ashfall Hullbreakers** rise out of the cold, heavy-gravity Ashfall belt. Clever, brutal apex tool-users, they crack early orbital derelicts and survey wrecks, brute-force jump drives, and weld a scavenger-pack fleet culture out of every species' stripped plate.
- **~150 years ago (~120 to 150 years ago): The Siphoning Begins.** The Eclipse finishes the stellar frame and flips the Siphoning ON. Collector arrays around neighboring stars draw stellar energy home through jump relays. Every star in the Vesper Reach begins to dim. The sudden blaze of stolen starlight and core-relay traffic **wakes the dormant Chorus** around Calyx and lights up the scattered Lattice cores' dormant relay beacons.
- **~120 years ago (~100 to 120 years ago, 4 to 5 human generations): Secession of the Sunward Crusade.** Meridian's Registry calculates that evacuating forty dimming frontier systems exceeds acceptable loss limits and archives the Reach. Vesper seceded as the **Sunward Crusade**, cut out its remaining cortical implants, chalked fallen names on iron hulls by hand, and began launching strike expeditions every few years plus major crusade waves every decade or two.
- **~25 years ago: Capture of V-2 Vyre.** Drawn by the Siphoning-awakened core relay signal, a Meridian survey fleet captures its first **intact, live Lattice core (`V-2 Vyre`)**. Dissecting Vyre in Meridian's core labs proves intact cores are star-forging engines, not frontier scrap. The Registry elevates all six cores to its top priority under **Registry Order 41**.
- **Present Day (The Run):** All six factions converge across the three sectors (20 to 60 light-years out) toward the Hollow Sun. In **Sector III**, rival fleets carrying or hunting their cores, combined with the Eclipse's active ignition beacon and gravity-well relays, pull the scattered Lattice cores into Ardent's rim for the decisive clash.

### 1.3 Shared Vocabulary and Banned Words

| Concept | Use This | Never Use This |
| --- | --- | --- |
| Faster-than-light travel | jump, jump lane, jump route, rift | warp, the Warp, immaterium, hyperdrive, drop out of warp |
| Sensors | scanners, scans, sensors, optics | auspex |
| Ship computers | targeting computer, reckoner | cogitator, machine spirit |
| Shields | shields, screens (Crusade), deflectors (Directorate) | void shields |
| Comms officers | relay officer, signals officer | astropath, psyker |
| Ancient hardware | founders' tech, Starwright hardware | archeotech |
| Non-human factions | specific faction or lineage names (Starwrights, void-clans, outsiders) | xenos, xeno, and never "alien" or "aliens" in faction blurbs or non-human self-descriptions |
| Faction groupings | factions, powers, fleets, clans, lineages | House (capitalized `House` fails automated lore lint) |
| Combat arrivals | jumps in | drops out of warp |
| Run-wide items | salvage (uncountable: "salvage", "a piece of salvage") | relic (retired in player text, code key stays `relic`) |
| Post-battle wreck work | Strip the wrecks, Spoils (credits), Scrap rig | Salvage the field, Salvage rig |
| Core mechanics | core, signal, protocol, sync (a core is "it") | patron, sigil, boon, favour (code keys stay) |
| Crusade honor terms | the Oath, the dawn watch, chalked roll | saint, relic, rite, prayer, Imperium, Emperor, Throne, heresy, inquisitor, confessor, litany, purity seal |
| Space ships and fleets | hulls, bulkheads, escape pods, wrecked, falling, Port flank / Starboard flank, picket corvettes, fleets, pilot, killing hit | sea words: Sinking, lifeboats, keels, anchors, crow's nests, cloth sails, broadside, picket boats, tugs, twitchy navies, helmsman |
| Sector rival | Hunter (code keys stay `nem_` / `NEM` / `NEM_FAC`) | Nemesis (retired in player text, R575) |
| Chorus voice & economy | biomass, brood, swarm, Caustic filaments, Thermal rush, Regrowth surge, Sealed Vents, taste, heat, vacuum/void imagery | credits (in Chorus copy), hive, hive mind, Leviathan, synapse, song, choir, hymn, chant, any oceanic/sea/mold words (tide, undertow, swell, deep, gills, kelp, reef, krill, drowned, abyssal, mold) |
| Eclipse naming | Short badge/header `Eclipse` (`FACTIONS.deathless.n`), running prose `the Eclipse` (`stop the Eclipse`, `the Eclipse's siphon`) | Bare `Eclipse` as a direct object or subject in prose where `"the Eclipse"` reads more naturally |
| Punctuation | commas, colons, periods, parentheses | em dashes, en dashes, or semicolons in player-facing prose (strictly zero) |

### 1.4 Motifs Belong to One Faction Each

| Motif | Owner | Rule for Others |
| --- | --- | --- |
| Singing, song, choir, hymn, psalm, chant | **Retired: no faction sings** | Glasswrights use clear optical tones. Crusade uses a low dawn-watch horn and spoken oaths. Chorus speaks as "we" with a wet swallowing thrum. |
| Light, opaque pearl, stained glass, optics, quiet grief | The Glasswrights | Do not give crystal or mirror motifs to others. |
| Short hungry lines (<= 12 words), heat, taste, scent, biomass | The Chorus | Only Chorus speaks in sensory hunger beats. |
| The Archive, cold cycles, remembered noon, frame counts, regret | Eclipse | Meridian keeps data and projections, never Archive memory. |
| Data, projections, the Registry, compliance, "acceptable limits" | Meridian Directorate | The Eclipse does not use bureaucratic ledgers or compliance bonuses. |
| Spoken oaths, chalked names, burning heat against freezing worlds, debts owed | Sunward Crusade | Secular frontier grit, never church religion. |
| Ion wakes, thermal plumes, bolted trophies, scrap, pack challenges | Ashfall Hullbreakers | Cold, disciplined non-human predators. Never comic brutes, tavern slang, or misspellings. |

Two deliberate shared threads: the Chorus's second throat is called **Memory** because it holds echoes of the Fleshwrights the swarm consumed (story and dialogue only). **Grief** is shared by the three Starwright branches in distinct forms: Glasswrights mourn what their ancestors broke, the Eclipse's minds regret what they gave up for permanence, and the Chorus's Memory echoes a dead home star.

### 1.5 Naming Rules

1. **Original only:** Zero names lifted from Warhammer 40k, Battlefleet Gothic, Age of Sigmar, Star Wars, StarCraft, Halo, or other franchises.
2. **Space, not sea:** No nautical hardware or sea-ship idioms. Glasswright `crystal vanes` are the one exception (light-catching optical vanes, not cloth sails).
3. **One name, one owner:** No captain pool repeats an admiral's name, and no Hunter (`NEM_FAC`) pool repeats a boss or admiral title/name (`Maren` belongs only to Line Admiral Oskar Maren; `First Claw` belongs only to First Claw Dorrin Nine-Weld, never the Hullbreaker Hunter title pool).
4. **Plain to read:** No apostrophes inside proper names.
5. **Ids never change:** Internal ids (`voidsworn`, `hegemony`, `corsair`, `chorus`, `ithar`, `deathless`, `malek`, `PATRONS`, `BOONS`, `RELICS`) stay fixed.

### 1.6 The Six Lattice Cores ("The Embers") and Sector III Convergence

**In gameplay:** Four of the six Lattice cores are in relay range each run. Battles marked with a core's signal offer three run-long **protocols** from that core. Taking protocols raises your **sync** across runs, unlocking rarer offers and eventually a starting gift. A core is always **"it"**, never "he" or "she".

**In lore:** Each core is a ship-sized stellar control engine still holding a vast charge of starlight plus a damaged fragment of the Lattice's control intelligence with its own fighting temperament. Since the Eclipse ignited the Siphoning ~150 years ago, every core's relay beacons have woken back up: any fleet near a relay node can draw protocols from a core in range, while physically holding a core grants first call and direct hardware access.

- **K-1 Kovar, the Unbent (`iron`):** Armor, flank batteries, holding formation. Never left the dead Ardent system. The Eclipse learned endurance from it.
- **V-2 Vyre, the Storm Queen (`storm`):** Shields, ion overload, arc discharge. Captured intact by Meridian ~25 years ago after its woken relay beacon exposed its drift track. The Registry reverse-engineered its shield and ion tech.
- **H-3 Calyx, "the Hunger Below" (`hunger`):** Squadrons, boarding, battlefield feeding. Seized by the Fleshwrights in the collapse to power their bio-vats. The Chorus grew around it and slept cold beside it until ~150 years ago.
- **A-4 Astra, the Silent Star (`star`):** Lances, long-range precision, critical hits. Recovered and caged by the Glasswrights, flown throttled only to hunt the other five, and slated to be shut down last.
- **R-5 Rook, the Breaker (`rook`):** High-G burns, ramming prows, momentum. Adrift in the outer wreck fields. Its woken thermal-relay ticks drew the Ashfall Hullbreakers to hunt it.
- **S-6 Seren, the Last Flame (`ember`):** Torpedoes, thermal fire, chain detonations. Drifted toward Vesper's outer belt. Vesper's miners recovered broken outer casing shards centuries before secession to build hotter sear and cinder weapons.

**Sector III convergence:** After four millennia of drifting 20 to 60 light-years out, the remaining cores converge in Sector III because rival expeditions carry or hunt their cores inward while the Eclipse's active ignition beacon and gravity-well relays pull unheld cores toward Ardent's rim.

### 1.7 Multi-Sector Campaign Structure and Rotating Hunters (`3A`, R575)

A run spans three contested sectors pushing inward toward the Hollow Sun. Gameplay rotates the active **sector Hunter** (code key `nem_`) faction between sectors (`H2 != H1`, `H3 != H2`), so Sector II's hunter is a fresh commander from a different faction than Sector I. Every Sector II and III story callback must therefore:
- Never accuse Sector II's new `{rival}` of committing Sector I's raid or crime.
- Carry Sector I choices forward through **fleet reputation**, **intercepted comms feeds**, **held artifacts or data** (such as Seren's casing shard or M-14's black box), and **memory of the Sector I incident**.
- Use strictly **Chorus-safe phrasing** whenever `{rival}` appears (`{He}/{he}/{him}/{his}` renders as `It/it/its`, with zero foundry receipts, red ink, legal summons, or human bureaucracy attributed to `{rival}`).

---

## 2. Sunward Crusade (id: `voidsworn`)

### 2.1 Who They Are

**Species:** Human. For **300 to 500 years** before the Siphoning, the **Vesper Reach** grew as Meridian's rugged outer-frontier industrial and mining province: forty systems of iron-rich belts, farm moons, and stations around the star Vesper. Far from core-world shipyards, Vesper built its own heavy forged black-iron hulls with raw slatted thermal radiators, kept cortical implants sparse, and wound hotter sear and cinder weapons from fractured casing shards of `S-6 Seren` pulled out of Vesper's outer belt (which Meridian dismissed as crude frontier scrap).

About **150 years ago**, the Eclipse turned the Siphoning on and every star in the Reach began to dim. About **120 years ago** (4 to 5 human generations back), Meridian's Registry calculated that evacuating billions was uneconomical ("losses within acceptable limits") and archived the province. The Reach seceded as the **Sunward Crusade**, cut out its remaining cortical implants, pooled its frontier yards along the Cinder Line, and swore one secular oath: push sunward, shatter the Eclipse's siphon relays, and remember every crew who paid for the jump. Strike expeditions launch every few years and major crusade waves every decade or two (explaining both veteran High Admiral Thale surviving three failed expeditions and the belt of older wrecks orbiting Ardent's rim).

### 2.2 What Sets Them Apart from the Meridian Directorate

- **No implants, no AI:** The cortical link is how the Registry watches and writes people off, so Crusade crews cut it out. Ships run on human crews, manual optical sights, and simple unlinked computers.
- **Records by hand:** Meridian deleted Vesper's dead from its projections, so Crusade crews chalk every fallen name onto the flagship's iron hull before jump. It is defiance against the Registry, not church ritual.
- **Duty over math:** Meridian asks what is optimal. The Crusade asks what is owed.
- **Deep frontier roots plus bitter split:** Centuries of rough frontier shipcraft preceded secession, and 120 years of freezing skies hardened it into an unyielding war culture.

### 2.3 Recruitment and Resupply

- **The debt of days:** Every Reach world sends one in ten of its young to the fleet plus a share of its shrinking harvest.
- **Deckborn:** Four to five generations of children born aboard swear the oath and chalk their first name on the hull when they come of age.
- **Defectors:** Meridian crews who cut out their own implants are accepted, though watched.
- **Captives:** Offered the oath. Those who refuse are ransomed.
- **Prizes and yards:** Captured hulls have their Registry links ripped out and are rebuilt along the Cinder Line.

### 2.4 Voice and Motifs

- Plainspoken, iron-hard frontier grit, built on short spoken oaths and call-and-response ("Who carries the dawn? We do. Who pays for it? We do.").
- Motifs: dawn and dusk, burning radiators against freezing worlds, chalked names, ember and ash, debts owed.
- Never use: saints, relics, prayers, cathedrals, lanterns, an emperor's light, singing.

### 2.5 Look

- **People:** Weathered, unaugmented humans with frost-scarred skin, surgical temple scars where implants were cut out, oath brands, grey stubble, and tired eyes. High-collared dark void-coats with heavy shoulder plates and chalk dust on gloves.
- **Ships:** Long black-iron dagger blades, widest at the stern third, with frost-white markings and ember-orange engine bells and windows. A spine of tall heat-radiator spires glows bright ember through horizontal dark-iron fin slats (shedding reactor heat in vacuum, never cathedral steeples). Recessed lateral weapon galleries, armored flank casemates, manual optical fire-control blisters. Symmetric. Never rusty (rust belongs to Hullbreakers).
- **Colours:** Black iron, frost white, bright ember.

### 2.6 Origin, Wants, and Combat Doctrine

- **Origin:** The Vesper Reach (forty frontier systems around Vesper), where belt miners studied fractured outer casing shards of `S-6 Seren` centuries before secession.
- **Want:** Shatter the Eclipse's siphon arrays at the Hollow Sun, keep Vesper's worlds from freezing, and prove Meridian's math wrong.
- **How they fight:** Line of battle. Port and starboard flank batteries hit 45% harder after moving 2 or more hexes, Brace covers one adjacent ally facing the same way, lances reach deep, and Cinder torpedoes ignite hulls. Carrier hulls carry a 10% base price premium. Their Hunter charges in, never flees before flagship loss, and challenges your flagship to single combat.

### 2.7 What They Think of the Others

- Meridian Directorate: "They did the arithmetic. We are what was left over."
- Ashfall Hullbreakers: "Scavengers at a funeral."
- The Chorus: "The dark that eats. Burn it."
- The Glasswrights: "Their kin run the siphons. Sorry does not warm a freezing world."
- Eclipse: "They are stealing our sun to light a corpse."

### 2.8 Crest, Rituals, Names, Ranks, Ships, Weapons, Places

- **Crest:** A half sun, its lower half black, over a broken link.
- **Sound & Ritual:** A low horn for the dawn watch, and chalking fallen names onto the hull before jump.
- **Saying:** "Who carries the dawn? We do."
- **Live Admirals:** Admiral Roderic Vex, Oath-Captain Torben Hark (`malek`), Commodore Sera Ashgrove, High Admiral Oryn Thale.
- **Naming rules:** Old European given names (Anselm, Casimir, Odile, Margit, Brannoc, Thessaly) plus hard English surnames (Varrow, Harrowgate, Ashdown, Holloway, Blackwood). Ship names: oath, fire, and cold (Unyielding Oath, Ashen Vigil, Banked Fire, Long Watch, Debt of Vesper).
- **Ranks:** Lieutenant, Commander, Captain, Commodore, Fleet captain. Hunter titles: High Warden, Warden of the Roll, Dawnwarden, Oath-warden. Hunter scars: the Branded, Iron-Armed, the Frost-Scarred, Scorch-Marked, the Debt-Bound, Cinder-Scar.
- **Ship classes:** Warden-class frigate, Harrow-class destroyer, Vigil-class cruiser, Hearth-class carrier, Bastion-class battleship, Daybreak-class dreadnought.
- **Weapons:** Sear repeater, Sear battery, Heavy sear flank battery, Sear turret, Oath lance, Cinder torpedo, Spark flak.
- **Places:** The Vesper Reach, Vesper, the Cinder Line, the Ashen Reaches, the Roll of Vesper.

---

## 3. Meridian Directorate (id: `hegemony`)

### 3.1 Who They Are

**Species:** Human. Humanity expanded into this region **~600 to 800 years ago** across several early frontier administrations. **~350 to 450 years ago**, the **Meridian Directorate** and its optimizing intelligence, **the Registry**, consolidated the core worlds. The Registry does not rule through cruelty. It optimizes. Linked to every citizen, ship, and officer, it assigns careers, coordinates fleets, models attrition, and holds casualties "within acceptable limits". Its citizens live safely and comfortably, proudly cybernetic and precisely counted. The quiet horror is being reduced to a row in a projection, and Vesper is the proof: **~120 years ago**, the Registry wrote off forty freezing worlds as uneconomical. Then **~25 years ago**, after the Siphoning woke the scattered cores' relay signals, a Directorate survey fleet captured its first **intact, live Lattice core (`V-2 Vyre`)**. Dissecting Vyre rewrote the Registry's math overnight: all six cores are worth far more than the frontier ever was.

### 3.2 Voice and Motifs

- Clipped, courteous, data-driven: probabilities, projections, timestamps, numbered Registry Orders (`Registry Order 41`), numbered posts (`Listening Post M-14`), and calm telemetry ("Projection: favorable. Attrition: acceptable.").
- Dry humor comes from the Registry taking human bravery literally. Keep officer ranks grounded (junior lieutenant, acting surgeon, never teenagers commanding warships).

### 3.3 Look

- **People:** Composed humans with clean cybernetic implants: a faint blue cortical-link port at the temple, ocular displays scrolling across the iris, thin subdermal lines along jaw and hands. Pale grey high-collared uniforms and gloves.
- **Ships:** Thick, heavy machined wedges on twin rails (roughly 3:1), symmetric and modular, with one low sensor fin (never a tall tower or sea mast). Pale grey hulls, steel-blue trim, implant-blue light strips pulsing in unison across the column, flat rows of rectangular blue-white engine nozzles. Low armored shoulder turrets with short thick barrels. The bow ion weapon is a **recessed emitter trench** in a blunt bow face (never prongs). Small drone bays in the flanks. Ship prefix: `MDV`.
- **Colours:** Pale grey, steel blue, implant blue (cool blue-white damage glow).

### 3.4 Origin, Wants, and Combat Doctrine

- **Origin:** Meridian and the human core worlds.
- **Want:** Secure the Hollow Sun orbital perimeter and catalog all six Lattice cores under Registry Order 41. Holds `V-2 Vyre`.
- **How they fight:** Synchronized fire within 3 hexes of the command ship boosts aim and damage against shared targets. Retro thrusters cut reverse movement cost to 1, ion cannons strip shields fast, and carriers field fighter screens. Lose the command ship and sync drops for the battle. Their Hunter jumps in round-3 reinforcements and tightens formation after every clash.

### 3.5 Captives and the Dead

- **Captives:** Registered, assessed, assigned useful roles. Unaugmented captives are offered implants.
- **Their dead:** Logged in the loss ledger and closed out of projections. Before a decisive battle, Directorate commanders observe one custom Meridian never logs: switching off every cortical link for **sixty unlogged seconds** to speak to their crews unrecorded.

### 3.6 What They Think of the Others

- Sunward Crusade: "Secessionists. Unlinked. Statistically doomed."
- Ashfall Hullbreakers: "Category: belt predation, ongoing."
- The Chorus: "Biological incident, category one."
- The Glasswrights: "Insufficient data. Possibly grieving."
- Eclipse: "A machine civilization with no oversight. The Registry finds this instructive."

### 3.7 Crest, Rituals, Names, Ranks, Ships, Weapons, Places

- **Crest:** A wedge inside a ring of five linked nodes.
- **Sound & Ritual:** A two-note chime before the Registry speaks, and the sixty unlogged seconds before decisive battle.
- **Saying:** "Losses within acceptable limits."
- **Live Admirals:** First Admiral Ilsa Kassar, Commodore Dace Vorn, Fleet Marshal Corin Reyes, Line Admiral Oskar Maren.
- **Naming rules:** Germanic, Nordic, and Dutch names (Konrad Reiter, Sanne Achterberg, Gerold Haldane, Katrin Falk). Keep `Maren` reserved solely for Oskar Maren. Ships: `MDV Steadfast`, `MDV Arbiter`, `MDV Consensus`, `MDV Projection`.
- **Ranks:** Lieutenant, Commander, Captain, Commodore, Rear admiral. Hunter titles: First Admiral, Fleet Marshal, Line Admiral, High Commodore. Hunter scars: the Scorched, Ironside, the Relinked, the Unbroken, of the Second Column, the Survivor.
- **Ship classes:** Directorate picket (frigate), Cordon destroyer, Vector cruiser, Dominion dreadnought (battleship), and the super-dreadnought **The Iron Mandate**.
- **Weapons:** Plasma cannon, Plasma battery, Heavy plasma battery, Ion cannon, Picket lasers (plus generic Pulse laser, Heavy pulse laser).
- **Places:** Meridian, the core worlds, Listening Post M-14, Meridian Yards.

---

## 4. Ashfall Hullbreakers (id: `corsair`)

### 4.1 Who They Are

**Species: Strictly non-human void hunters.** Never write or imply that Hullbreakers are human, and never frame their own blurbs or voice through the word `"alien"`. They hail from the **Ashfall belt**: a cold, heavy-gravity homeworld and the burned-out rock rings around it, far from any warm star, where only the strongest packs ate. Huge, hot-blooded, pack-minded heavy-gravity predators who reach fighting bulk in **8 to 10 years** and live naturally **45 to 60 years**, though brutal pack challenges mean few grow old (making ~50-year-old Old Mott, who killed forty challengers, genuinely legendary across the dens).

**How they reached space:** Clever, ruthless apex tool-users, early Ashfall packs cracked orbital derelicts and stray survey wrecks in their belt centuries ago, brute-forced working jump drives from stripped coils, and forged an entire scavenger warship culture by welding stripped hull plates from every passing fleet together. In space they hunt the way they hunted on Ashfall, by **ion wake, thermal plume, and comms leaks**, running cold and dark until boarding clamps bite. They poured into the Hollow Sun sectors for two prizes: the fiercest fight in known space and **`R-5 Rook`**, whose newly woken relay pings convinced every warlord in the belt that its bearer will never lose a brawl.

They are the Glasswrights' opposite in every way: hulking, short-lived, fast-breeding, and brutal where the Glasswrights are slender, centuries-old, scarce, and grieving.

### 4.2 Voice and Motifs

- Short, flat, sharp, and disciplined. They count kills and talk in ion wakes, thermal spikes, weld seams, and comms chatter ("Your drive plume lit up our scopes two jumps out. Your reactor is running scared.").
- Motifs: strength, bolted trophies, scrap, heat trails, the pack, the challenge. A growl under comms and a pack howl when boarding clamps bite.
- **Avoid human-pirate leaks:** Never comic "ork-speak", no deliberate misspellings, no tavern or cantina slang (`booze`, `rock-bar`, `dock bars`), no calling Ashfall space `"the Reach"` (that is human Vesper territory), and no human aging idioms.

### 4.3 Look

- **Beings (always say "plate-faced and furred"):** Huge, hunched void hunters with heavy predator bulk: a broad shoulder hump, thick forearms, and heavy claws. Coarse fur grows only as a thick mane over the hump, neck, and shoulders (grey, black, or rust-brown). Everywhere else is tough dark hide. Their bare, short, blunt living face is armored in overlapping plates of dull horn like pangolin scales, with dark leathery skin in the creases, no fur, no snout, and no nose (never a bare skull, mask, or metal helmet). The lower jaw splits down the center of the chin into two tooth-lined halves that open sideways. Four small red-shining eyes cross the brow with heat-sensing pits beside them. Ridged plates run down the back and shoulders. Stripped enemy hull scraps are strapped over them as armor harnesses (Meridian panels, Glasswright glass, Eclipse plates). Trophies are machines and hull plates, never skulls or bodies. Never Predator-style dreadlocks, tusks, mesh netting, or human bodybuilder torsos.
- **Ships:** Blunt, heavy-bowed, lopsided bricks that run dark. Matte soot black, rust, dried-blood red, and bolted-flat trophy plates (dark grey salvaged metal and violet Eclipse plate, never chalky white and never crystal shards), dim red running lights, mismatched red-orange engine bells (leaving black soot trails). Listening dishes and wake-sniffer scoops at the bow, boarding claws underneath, oversized mismatched rocket racks bolted across the top deck. Welded lap joints and mixed-size overlapping slabs. Nothing dangles loose (no loose chains, hanging cages, or sea-ship rigging).
- **Colours:** Soot black, rust, dried-blood red, dark-grey and violet trophy patches, dim red running lights.

### 4.4 Origin, Wants, and Combat Doctrine

- **Origin:** The Ashfall belt and Rattlehold, their largest rock-den and chain yard.
- **Want:** `R-5 Rook`, the biggest war in known space, and every intact plate worth bolting on.
- **How they fight:** Fast, thin shields, bolted burners (sideslips cost 1 movement), stronger boarding crews, scrap scatter guns with wild extra shots, heavy rocket salvos, and vicious rams. Hullbreakers **never field lance weapons**: they win up close. Their Hunter raids your credits at full clock (or steals a crippled ship if you are broke), flees losing fights, and returns with an extra hull. Killing the commander returns everything stolen.

### 4.5 Captives and the Dead

- **Captives:** Chained to the engine gangs. The strong are offered a pit fight for a place in the pack.
- **Their dead:** Stripped where they fall. Their harness, scrap, and trophies go to whoever brought them down.

### 4.6 What They Think of the Others

- Sunward Crusade: "They fight hard and do not run. Good trophies."
- Meridian Directorate: "Their ships hum. You can hear them a system away."
- The Chorus: "Wet, and hungry. The only thing out here that fights like we do."
- The Glasswrights: "Pretty little ships. They shatter well."
- Eclipse: "No smell, no blood. Dead metal that gets back up. Kill it twice."

### 4.7 Crest, Rituals, Names, Ranks, Ships, Weapons, Places

- **Crest:** A ring of welded scrap teeth around three claw slashes.
- **Sound & Ritual:** Boarding clamps firing and the pack's howl over open comms, plus the challenge for captaincy.
- **Saying:** "Strongest keeps it."
- **Live Admirals:** First Claw Dorrin Nine-Weld (`grax`), Sable the Smiling Knife, Old Mott, Vesh the Collector.
- **Naming rules:** Harsh one- or two-syllable names plus a sharp fight-earned epithet (`Tark Claim-Hook`, `Skarn Coldwake`, `Varn Hullrend`, `Brak Rattlebone`). Zero human surnames, zero cartoon gross-out names (`Snag`, `Murg`, `Gut`, `Rot`), and zero human two-eyed scars (`One-Eye`, `Half-Face`). Ranks are outsiders' translations of Hullbreaker growls and howls.
- **Ranks:** Claw, Fang, Howler, Ripper, Warlord. Hunter titles: Apex, Wreck-Boss, Den-alpha, Warlord (`First Claw` is reserved for Dorrin Nine-Weld). Hunter scars: the Burned, Broken-Jaw, Split-Plate, the Uncaught, Patchwork, Scar-Brow.
- **Ship classes:** Hullbreaker raider (frigate), Hullbreaker gutship (destroyer), Hullbreaker wrecker (cruiser), Hullbreaker recovery tender (carrier), and **The First Claim** (Claimship class, internal cls `Battle-barge`).
- **Weapons:** Autocannon, Scrap scatter gun, Yard turret, Breaker rocket pod, Heavy rocket pod, Chaff guns.
- **Places:** The Ashfall belt, Rattlehold, the chain yards, the wreck fields around the Hollow Sun.

---

## 5. The Chorus (id: `chorus`)

### 5.1 Who They Are

**Species: Non-human engineered bio-weapon (Starwright Bio-Vats splinter).** Not a nation, not a people: a living war-organism grown immediately after Ardent's collapse **4,000 years ago**. When the Eclipse overdrove the Lattice and killed Ardent, the surviving Starwrights split. Most worked in optics and became the Glasswrights. A bitter splinter from the Bio-Vats guild, the **Fleshwrights**, seized **`H-3 Calyx`** during the collapse and grew a living weapon to destroy the Eclipse: engineered flesh able to drink starlight, digest refined metals and living tissue alike, endure hard vacuum, and breed without limit. The weapon worked too well. Within generations it merged, multiplied, and devoured its makers.

**Why it did not overrun the galaxy over 4,000 years (`B1`):** Engineered to track dense stellar energy and Lattice core resonance (to hunt the Eclipse), with Ardent dead and the Eclipse running cold and dark for millennia, the main swarm curled into **stellar-resonance cold dormancy** around `H-3 Calyx` in the deep void between stars, metabolizing at near-zero while leaving only isolated dormant seed-pockets (such as Sector II's ocean moon). **~150 years ago**, when the Eclipse switched the Siphoning ON, the blaze of stolen starlight and woken core relays roused the swarm and pulled it homeward toward Ardent.

Inside one swarm, two throats argue: **Hunger** (raw appetite) and **Memory** (what remains of the consumed Fleshwrights: their voices, their dead star, and their hatred of the Eclipse). Memory recognizes only Glasswrights and the Eclipse from before the fall, never humans or Hullbreakers.

### 5.2 Voice, Purity, and Biology Rules (Binding: Issue 2250, `B1`, `4A`)

- **Hard cap: 12 words or fewer per sentence.** Terse, rhythmic, predatory, always speaking as **"we"**.
- **Pure sensory vocabulary:** Heat, taste, scent, pressure, teeth, hide, chitin, scars, spores, sacs, cold vs warm. `The Mending Throng` uses organic scar-growth language (`knits`, `thickens`, `heals warm`, `harder hide`).
- **Acid-vat alloy and biomass digestion (`B1`):** Chorus acid-vats dissolve both organic crews and refined hull metals or reactor isotopes into growth **`bio`** (explaining why stripping wrecks feeds the swarm, while blocking Chorus from ever fielding intact steel warships under companion engine ticket `#3627`).
- **Full Chorus purity (`4A`):** ZERO `"credits"`, ZERO human diplomacy, ZERO trade etiquette, ZERO patching human engines or ransoming escape pods.
- **Never sings:** Zero song, choir, hymn, or music words. Avoid Tyranid/Zerg words (`hive`, `hive mind`, `Leviathan`, `synapse`, `overmind`, `creep`).

### 5.3 Look

- **Beings:** Grown eyeless, faceless organisms with no limbs or human form: glistening folded tissue, chitin ridges, tasting pores, bile glands. Nothing on the surface resembles a person.
- **Ships:** Grown, never built, with zero metal, zero panels, and zero pipes. Lumpy fused swellings of muddy olive-brown hide wrapped almost everywhere in ridged ochre-bone armadillo chitin bands running down to the belly. Sacs and gland vents have real dark open pores and puckered lips (never glowing round dots), and launch mouths carry plain-flesh six-lobed doors. Bile yellow-green internal glow appears only at veil roots and vents. When torn open: wet crimson-umber tissue and dry weathered ochre-ivory bone. Subtle curves occasionally echo Glasswright geometry in flesh, a fossil memory of their shared Starwright kin.
- **Colours:** Muddy olive-brown hide, ochre-bone chitin, bile yellow-green internal glow (wet crimson-umber insides).

### 5.4 Origin, Wants, and Combat Doctrine

- **Origin:** The Fleshwrights' war vats immediately after Ardent's collapse 4,000 years ago, then cold-dormant around `H-3 Calyx` until the Eclipse lit the Siphoning ~150 years ago.
- **Want:** Devour the other five Lattice cores, reach the star Memory recalls, and grind the Eclipse to dust.
- **How they fight:** Zero shields. Living hulls regrow every round and feed on kills to heal nearby allies. First turn each round costs no movement. Spore swarms replace fighters, **Caustic filaments** fire heavy barbed bone-and-bile darts at close range, Spine volleys strip armor, and Bile spray and acid eat straight through shields and armor. Their Hunter grows tougher from every ship you lose anywhere in the run and adapts after every clash.

### 5.5 Captives and the Dead

- **Captives:** Digested into biomass and neural traces inside the brood.
- **Their dead:** Reabsorbed by the swarm. What remains lingers as a scent or an echo in Memory.

### 5.6 What They Think of the Others

- Sunward Crusade: "Hot. Bitter. Loud."
- Meridian Directorate: "Many. Neat. All taste the same."
- Ashfall Hullbreakers: "Fur. Rust. Hard to chew."
- The Glasswrights: "Our makers' kin. Memory knows them. Hunger does not care."
- Eclipse: "Memory knows them. Cold. Wrong. We were grown to eat them."

### 5.7 Crest, Rituals, Names, Ranks, Ships, Weapons, Places

- **Crest:** A ring of nine open mouths.
- **Sound & Ritual:** A low wet swallowing thrum with faint echoes underneath, tasting heat trails before the hunt.
- **Saying:** "More. Always more."
- **Live Admirals:** The Matriarch of Nine Throats, Red Wake (`razormaw`, command Thermal rush), Mending Throng (command Regrowth surge), Voice of the Dark (`voice`, doctrine Acid cloud).
- **Naming rules (R575, strictly space-first):** Eerie, terse vacuum-biology and collective predator pairs matching the admirals (`Red Wake`, `Pale Spore`, `Silent Husk`, `Cold Coil`, `Hollow Flare`, `Star-Gorged`). Strictly ZERO oceanic, marine, nautical, or mold words (`tide`, `undertow`, `swell`, `deep`, `drowned`, `abyssal`, `gills`, `kelp`, `reef`, `krill`, `mold`). Zero cartoon gross-out or metal/mechanical words (`Bitter Gullet`, `Swollen Cyst`, `Rusted Siphon`, `Rotflesh`, `Scabhide`). Ships: Shrieking Coil, Cold Hunger, Silent Spore, Pale Husk.
- **Ranks:** Spawn-mind, Node, Throat, Elder throat, Great throat. Hunter titles: Bio-Mind, Elder Node, Prime Throat, Spawn-Matriarch (all read cleanly both before the name and after a comma in debrief). Hunter scars: the Twice-Grown, the Scorched, the Severed, the Thick-Shelled, the Cold-Woken, the Reborn. Pronoun: `it/its` (`g: "n"`).
- **Ship classes:** Chorus bud-drone (frigate), Chorus spitter (destroyer), Chorus bladeback (cruiser), Chorus carrier pod (carrier), and **The Ninefold Maw** (Colossus class).
- **Weapons:** Spine volley, **Caustic filaments** (barbed bone-and-bile dart), Spore cloud, Acid sacs, Bile spray, Spore drifts.
- **Places:** The dark between stars, the cold war vats of the Fleshwrights, dormant spawning belts.

---

## 6. The Glasswrights (id: `ithar`)

### 6.1 Who They Are

**Species: Non-human descendants of the Starwrights (pre-collapse Optics guild).** The Starwrights who stayed flesh. Their ancestors were the finest optical and photonic engineers who ever lived, building the Lattice's mirrors, collectors, and beam lines that carried Ardent's light across their home system. Four thousand years ago, when the Archive-Frames guild seized the Lattice and overdrove Ardent to power the Upload, the Optics guild tried to stop them, failed, and watched their own masterwork kill their sun. They fled in their light-storing ships.

**Lifespan, generations, and craft (`6A`):** Glasswrights live **300 to 400 years**, placing living fleets roughly **10 to 13 generations** after the collapse. Nobody alive (and nobody's grandmother) lived at Ardent's fall. Instead, **optical light-archives** and unbroken family craft lines preserve ancestral voices and blueprints as vivid living guilt across forty centuries. Mobile kiln-flocks still slowly raise new generations and blow fresh warships from reclaimed **`cullet`** (matching shipyard gameplay). What is truly irreplaceable is **pre-collapse Ardent primary hardware** (like the Last Primary Lens and `The Unfinished`'s Lattice span) plus the centuries of hand-tuned optical memory annealed into veteran hulls. They carry a second grief too: the Fleshwrights who grew the Chorus were their own splinter. Holding **`A-4 Astra`** caged and throttled, they fly it only to hunt the other five cores and shut all six down forever, Astra last.

### 6.2 Voice and Motifs

- Quiet, exact, mournful, courteous without arrogance. Light and craft words: aperture, focus, reflection, refraction, annealing, cane, mosaic, optical archive, what our ancestors built. They apologize sincerely before opening fire.
- Sound motif: a single clear optical tone, fading. Never sings.
- Never Aeldari tropes: no fallen gods, soul stones, craftworlds, seers, or condescending "younger races" talk.
- Reserve `"three centuries"` strictly for veteran ships and captains. Ardent, the Lattice, and `The Unfinished` belong to `"our ancestors"` and `"forty centuries"`.

### 6.3 Look

- **People (living flesh woven with optical glass, never made of glass):** Tall, slender four-armed non-human craftspeople living three to four centuries. Pale, luminous organic skin threaded with fine fibre-optic glass inlays that pulse with prismatic colour when they communicate, a long neck, two large expressive dark eyes under faceted brows, no nose, a fine woven-glass mouth-grille framed by spun-glass shoulder fans, long tapering fingers built for shaping glass, and layered mirror-thread vestments.
- **Ships (locked R337/R431/R572 canon, NEVER clear, smoked, or faceted crystal):** Long, rigid, symmetric leaves of flowing, twisted **opaque warm-white pearl ribbons** (warm white with a rose-lilac sheen and silver edges) and **smooth combed-glass canes**, framing recessed leaf-shaped **stained-glass mosaic seams** glowing in rich single colours (golden amber, sapphire blue, emerald green, and violet). Nothing is see-through, and intact hulls conceal their interior. Optical lenses are seamlessly blown and grown into the hull's continuous skin, never bolted on in brackets. Prism lances unleash stored starlight as a white core beam with a rainbow fringe, while stern optics emit a soft violet-white bloom with no flame or smoke. Never insect-like wings, petals, cloth sails, or faceted-crystal blocks.
- **Colours:** Opaque warm-white pearl, silver edges, glowing amber/blue/green/violet stained-glass mosaic seams, white-prism beam light.

### 6.4 Origin, Wants, and Combat Doctrine

- **Origin:** The Ardent system, now the Hollow Sun, and wandering kiln-flocks ever since.
- **Want:** Recover Ardent's last intact primary lens before the Eclipse mounts it on a stolen star, shut down all six Lattice cores (Astra last), and destroy the Eclipse's siphon arrays.
- **How they fight:** Small elite fleet, never a swarm. Blindingly fast with crystal vanes (-18 to enemy aim after moving 2+ hexes) and massive shields that refill fully if untouched since their last turn. Ships can move after firing, **cannot Brace**, and shatter quickly once shields fall. Needle beams score high-precision crits, Prism lances carve deep, and starling wings screen the flanks. Their Hunter runs a small elite duelist group that withdraws when shields drop and hull falls below 60% and returns sharper.

### 6.5 Captives and the Dead

- **Captives:** Released after a calm, patient briefing on what the six Lattice cores can do to a star.
- **Their dead:** Returned to light. The fleet focuses its mirrors onto the casket and lets stored starlight burn it cleanly away.

### 6.6 What They Think of the Others

- Sunward Crusade: "Their star is dying because our siblings run the siphons. We would explain, if they had time to listen."
- Meridian Directorate: "They hold Vyre and mistake it for a battery."
- Ashfall Hullbreakers: "They break things because breaking is easier than grief."
- The Chorus: "What our Fleshwright kin built to fight the Eclipse, and what ate them. Sometimes it echoes voices from our optical archives."
- Eclipse: "Our siblings. They spent our sun to live forever, and now they drain everyone else's."

### 6.7 Crest, Rituals, Names, Ranks, Ships, Weapons, Places

- **Crest:** A cracked lens with one clean beam of light passing through.
- **Sound & Ritual:** One clear optical tone fading, and turning every ship's mirrors toward the Hollow Sun before battle.
- **Saying:** "We built the light. We will not let it be stolen again."
- **Live Admirals:** Tamsa of the Clear Aperture (`aelith`), Saro of Long Focus (`vaelen`), Vell of the Third Mirror (`thorne`), Brin of the Fourth Lens (`mirelle`).
- **Naming rules:** Short, crisp given names (Saro, Tamsa, Vell, Oskel, Brin, Nyra) plus a family craft line named after an ancestral optical work (`of the Third Mirror`, `of Long Focus`, `of the Clear Aperture`). Keeper titles belong solely to Glasswrights. Ships: Held Spectrum, Last Reflection, Quiet Prism, What We Built.
- **Ranks:** Glimmer, Glint, Facet, Mirror, Lens-keeper. Hunter titles: Lens-keeper, First Mirror, Keeper of Astra, Prime Lens. Hunter scars: the Cracked Prism, the Dimmed, the Scarred Vane, the Annealed, the Unbowed, Ashwake.
- **Ship classes:** Glasswright sliver (frigate), Glasswright lancet (destroyer), Glasswright prism (cruiser), Glasswright aperture (carrier), and **The Unfinished** (Lattice-ship class, begun by ancestors around the largest surviving Lattice span and continually annealed across forty centuries).
- **Weapons:** Prism shards, Prism lance, Star torpedo, Needle beam, Mirror veil, Shard cannon. Refits: Waveguide spine, Interferometer lens, Stored-light reservoir, Shard hoppers, Annealing kilns, Clear aperture.
- **Places:** The dark Ardent system, the Ringing Field (shattered hulls that still chime when light strikes them), the Lattice wreckage.

---

## 7. Eclipse (id: `deathless`, badge `Eclipse`, prose `the Eclipse`)

### 7.1 Who They Are

**Species: Non-human Starwright minds uploaded into machine bodies (pre-collapse Archive-Frames guild).** Four thousand years ago, this Starwright movement concluded that flesh was fragile and temporary. They designed durable machine bodies and a shared backup vault, **the Archive**, where every mind remained an individual person (never a merged hivemind) under one unbroken law: **never run two copies of a living mind at once**. Billions uploaded, far outnumbering active warships. Most minds sleep **unassigned in cold Archive storage** awaiting their rotation cycle, which shipyards and reserve berths lawfully wake to crew new hulls. (Sector II Beat 2's crisis takes place at an isolated pre-collapse yard with zero unassigned mind-cores staged locally, forcing a choice between leaving hulls dark or illegally forking active minds.)

Overdriving the Lattice completed the Upload and collapsed Ardent into the Hollow Sun. The Eclipse endured **forty centuries** in that dark by running in **long cold-cycle dormancy**, waking in work epochs to harvest dead matter and assemble the colossal **stellar frame** around the black hole (explaining why ancient admirals like Aurex, Vessane, and Seveth have worn only 9, 3, or 2 bodies across four millennia). **~150 years ago**, the stellar frame stood ready for fuel. The Eclipse flipped the **Siphoning** ON across neighboring stars, pumping stolen stellar energy home through jump relays, fully aware that human frontier worlds like Vesper will freeze. Having surrendered flesh, warmth, and children for eternity (every permanent "going dark" loss shrinks their population forever), a quiet doubt sits beneath their precision: four thousand years is a very long night.

### 7.2 Voice and Motifs

- Still, exact, formal, and quietly haunted by warmth they remember and can no longer feel. Counts of millennia, cold cycles, and frames worn ("This is my ninth frame"). Sentences that nearly question whether the Upload was worth the cost, then stop.
- Never Necron tropes: zero `tomb`, `dynasty`, `overlord`, `cryptek`, `necropolis`, `living metal`, `gauss`, `doom`, `scarab`, `monolith`, `phylactery`, `reanimation`, `crowns`, `thrones`, Egyptian names, skulls, or green glow.
- Never describe Eclipse hulls as `silver` (fails `story_test.gd`), `bronze` (forbidden by `eclipse/stack.py`), or `green` (retired by issue 1419). Avoid faction-blind age boasts against Glasswrights or fellow Eclipse commanders, and never claim hulls are "older than your entire species" (say "older than your oldest star-den" or "older than your language").

### 7.3 Look (`C1`, locked to live built ships & `docs/playbooks/factions.md` R571)

- **Beings:** Tall machine bodies built of layered dark **satin violet-obsidian** plates, smoked violet optical visors glowing cold **violet-white**, and a small core of trapped **violet-white** starlight inside each chest (all that remains of Ardent's noon). Their greatest minds (such as Nadir Aurex) take the form of a monumental broken ring of floating violet-obsidian plates around a glowing violet-white core, continually refitted by tiny repair drones. Portrait mastery overlays mark restorations with warm **white-gold** ring segments and visor-frame accents.
- **Ships:** Broad, layered sunshades and heat shields sheltering the ship's body and weapons behind them (forward-facing fans, crescents, or upright rings). **Satin violet-obsidian (dark violet-black) plates**, smoked violet ports, thin pale-violet trim, fine machined band etchings, a **thin cold violet-white eclipse corona** along every shade rim, a bright violet-white trapped starlight core, and warm **white-gold** accents strictly on the hottest arcs and eclipse-ring drive accents (no flame). **No bronze, no green, no silver.**
- **Colours:** Satin violet-obsidian plates, thin cold violet-white eclipse corona, violet-white core and weapons, warm white-gold drive and restoration-ring accents.

### 7.4 Origin, Wants, and Combat Doctrine

- **Origin:** The dark Ardent system and the Archive. Holds **`K-1 Kovar`**.
- **Want:** Gather all six cores (which they call "our keys"), lock them into the stellar frame, and ignite Ardent's successor. Keep every rival away from the siphon arrays.
- **How they fight:** Zero shields, heavy armor, and **Archive restore**: spare frame links rebuild the first eligible fallen ship next round at 35% hull while its crew's minds re-stream from backup (never the flagship). **Fold drives** skip cleanly through rocks, wrecks, and enemy ships at no extra cost. **Null cannons** ignore half of armor, and **Corona arcs** strike hard every second round. Their Hunter advances its clock at half speed, never retreats, rises once more in Sector III, and drains 6% hull across your fleet when the hunt triggers. (Shipyard ship-recovery tokens are called **mind-stamps** or **backup frames**, never "cores", and are **rebuilt**, never "regrown".)

### 7.5 Captives and the Dead

- **Captives:** Scanned into cold Archive storage so their memories survive, then released. The Eclipse considers this a kindness.
- **Their dead:** Restored into a fresh frame from their last clean Archive backup (losing any time since the last sync, such as an eight-year gap on an outer relay keeper). A mind cut off from backup too long goes "dark", the only permanent death they recognize.

### 7.6 What They Think of the Others

- Sunward Crusade: "Their star is small. Ours was Ardent."
- Meridian Directorate: "Their Registry thinks. It does not yet regret."
- Ashfall Hullbreakers: "Scavengers in our ruins."
- The Chorus: "The Fleshwrights' weapon. It wears their voices, and it still hunts us."
- The Glasswrights: "Our siblings. They chose to stay small and warm. We chose forever. Neither of us kept the sun."

### 7.7 Crest, Rituals, Names, Ranks, Ships, Weapons, Places

- **Crest:** An eclipsed sun: a black disc with a thin glowing corona ring.
- **Sound & Ritual:** A long low hum before the first volley, and displaying the last recorded image of Ardent's noon across bridge glass before battle.
- **Saying:** "We remember noon."
- **Run word:** **the Homecoming**.
- **Live Admirals:** Nadir Aurex, Ninth Frame (`nekhet`), Umbra Vessane, Third-Housed (`sekhmar`), Ostrel of the Long Copy (`anuket`), Seveth, Twice-Restored (`khepra`).
- **Naming rules:** Old Starwright given name (Aurex, Vessane, Ostrel, Seveth, Marun, Kaelo, Halvane) plus an iteration epithet (`Ninth Frame`, `Third-Housed`, `of the Long Copy`, `Twice-Restored`). Ships: Remembered Noon, Long Night, Last Light Kept, Copy of Ardent.
- **Ranks:** Shade, Gloam, Umbra, Midnight, Nadir. Hunter titles: High Nadir, Eclipse-prime, Archivist. Hunter scars: the Thrice-Housed, the Rebuilt, Cracked-Visor, Half-Restored, of the Cracked Ring, of the Late Copy.
- **Ship classes:** Eclipse mote (frigate), Eclipse flare (destroyer), Eclipse zenith (cruiser), Eclipse totality (battleship), and **The Unsetting** (Archive-ship class).
- **Weapons:** Null cannon, Null lance, Null sentries, Null spire, Null shredder, Corona arc. Refits: Sunshade plating, Long-memory sight, Fold engine, Corona-ward node, Repair drones, Drone bay, Second Ignition, the Archive.
- **Places:** The dark Ardent system, the stellar frame, the siphon arrays, the Archive, the Lattice wreckage.
