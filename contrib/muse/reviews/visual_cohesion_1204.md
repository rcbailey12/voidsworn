# Outside view: visual cohesion, model depth and weapon effects (issue 2896)

Muse outside review, chaired by Rey. Pictures: the 2896 folder copied by the Board to branch claude/project-thread-u5dtdg, folder contrib/opus/pictures/2896/ (bakes at 2d0c41e2). Sets covered: 2878r3 finalists, armour sheet and Ryan's two join crops; 2483 installed Hammer and Hearth at cam 26 and cam 170; 2533 runs 26 and 27 death sheets and the Glasswright cut faces still; 2822r3 impact sheets and 2822r4b before and after sheets; 2861r3 anchor sheets for six pilots; sky r15 in game frames. Not yet in the folder when the legs ran: sky run 18, the rest of 2533 run 27, 2822 run 4 finals. No code changes; this file is the review only.

Seats: blind Rey leg first, written before any other leg was seen. DeepSeek (DeepThink on, search off, verified both ends). Grok (free tier, Fast mode, verified both ends; ran on the cloud browser because the device browser was unavailable for this pickup, a recorded deviation). Hydrogen in the Flash seat (Gemini, Hydrogen selected and verified both ends). Qwen seat: blocked, not empty on a limit. Qwen4 Max was verified in the selector, 20 of 29 pictures were staged and acknowledged, then an access verification slider puzzle stopped the upload; the automated solver could not clear it and no answer was obtained. Ryan ruled on Dec 4 to ship on the four legs in hand, so Qwen is recorded as blocked on verification with the chat preserved for a possible later completion.

## Chaired top ten

### 1. Weapon impacts are one white bloom that hides the ship

All four legs, independently. The star torpedo on a hull and the star torpedo on a shield are the same soft white ball; shield hits and hull hits differ only by the ship underneath, because the shield itself is nearly invisible. The flash carries no faction colour, no direction, no scorch and no debris character.
Evidence: 2822r3 weapons on hull and weapons on shield sheets; 2822r4b star torpedo before and after sheet.
Fix: clamp the bloom peak and tighten the flash to the impact point so hull structure stays visible through it. Shield hits ripple and shed light along the bubble; hull hits throw sparks and leave a scorch. Tint and secondary behaviour come from the weapon and the target, not from one shared white.

### 2. Glasswright fracture faces are flat grey hollow caps

All four legs; Hydrogen would cut this first. When the twin hull breaks, the severed faces are flat, untextured, light grey polygons with zero wall thickness, so the ship reads as an empty shell at the exact moment the game asks for weight. Deaths are the game's punctuation and this is the single most game asset moment in the folder.
Evidence: 2533r26 I15_11 cut faces still at t2.5; the Glasswright pilot death sheet.
Fix: give the fracture a real thickness treatment: layered interior bulkheads or a dedicated cut face material with subsurface colour, a bright rim and irregular edges, so breaking reads as material failing, not as a hollow tube opening.

### 3. The Glasswright pearl lattice sits on the glass instead of being built into it

Blind leg, DeepSeek, Grok and Hydrogen all land here with different words (icing, laid over, applied, flat texture painting). The overlapping ribs cast no contact shadows, the seam lines read as pencil marks, the inner shell edge looks like a serrated cutout, and the panel palette is candy saturated where the faction wants mineral. The bridge crossbar is plain grey and shares nothing with either material, and its purple disc reads as a UI marker.
Evidence: 2878r3 I15_11 g3s and g at cam 26; Ryan's G3s seam crop.
Fix: model the ribs as raised geometry with bevels that cast real contact shadow, sink the panels into recesses with ambient occlusion at the joins, desaturate the panels one step toward opal and abalone, and rebuild the crossbar in the pearl material with the disc given depth or removed.

### 4. Chorus sac joins and shadow banding break the organic read

Blind leg, Grok and Hydrogen. The flank sacs sit in dark pockets with no hull tissue grown over their roots, so they read as tucked in rather than grown. On the finalist the shadow terminator down the carapace breaks into sawtooth stair steps, and the armour sheet shows the same banding on every variant. The contact fix itself is issue 2894's commissioned work and is not duplicated here; the art side requirement is that it ends with socket tissue over each root and no visible pocket from any angle, and that the banding is fixed at the source (shadow resolution or bias on the Chorus shader), because no texture work survives a shadow artefact crossing it.
Evidence: Ryan's C1A3b sac gap crop; 2878r3 B21_11 c1a3b at cam 26; the armour variants sheet.

### 5. The Chorus installed ship and the C1+A3b finalist do not match, and the legs disagree on which one is the reference

Blind leg flagged the mismatch from the armour sheet (the bake's grey taupe paint against the installed ship's red brown tones on the same sheet). Grok reads the installed ship as drier and greyer and wants it re-baked to the finalist's wet gloss. DeepSeek reads the finalist itself as glossy plastic. Hydrogen goes furthest: it would reject the C1+A3b material pass, because the finalist drops the installed build's segmented collar band, turns the bone white spines into translucent amber cones, and evens the coat into a uniform peanut brown. What all four agree on: installed and finalist diverge enough that variant judging is unreliable until one reference is picked. The Chorus pick is Ryan's (2878: Chorus waits), so this is carried as a decision, not a ruling. Recommendation: judge the collar and spine structure question separately from the gloss question; the legs only truly conflict on gloss direction.
Evidence: 2878r3 B21_11 today and c1a3b at cam 26; the armour variants sheet.

### 6. At cam 170 the dark factions collapse, and lighting is per ship rather than per world

Blind leg, DeepSeek, Grok and Hydrogen. Sunward becomes a dark slab, Hegemony a grey brick, the Deathless ring a dark oval; Hammer's fins and Hearth's hangar disappear. Underneath the distance problem is a lighting problem: Chorus is lit warm and glossy, Sunward flat and even, Hegemony cool and matte, Glasswright bright. Any two factions in one battle frame will look pasted from different games. The folder contains no mixed faction battle frame, which is how the drift survived this long.
Evidence: 2483 cam 170 pair; cam 170 panels on the 2861r3 anchor sheets.
Fix: one battle lighting rig and one colour grade that every faction is tuned under, judged on mixed faction frames. Each faction gets one distance proof identity carrier (a colour block, a light pattern, or a silhouette feature big enough to survive 170), checked side by side on one sheet the way the anchor sheets already check markers.

### 7. Sunward has no faction identity, and Hammer and Hearth are the same ship at a glance

Blind leg; the other legs credit the cam 26 modelling (DeepSeek and Hydrogen both praise the greebling and panel relief) and still fail the ships at distance and on identity. A faction named for the sun reads as generic dark naval hardware: near monochrome charcoal, flat deck, broadside cannon row, and the only warm note is a pair of small orange rectangles.
Evidence: 2483 installed Hammer and Hearth at cam 26 and cam 170.
Fix: give Sunward a warm material signature that survives distance (bronze or gold toned trim metal, warm running lights, a sun disc insignia with real relief), break the flat top down slab read with raised structure amidships, and differentiate Hammer from Hearth by silhouette first (mass distribution, stern treatment, one signature structure each), colour second, fittings last.

### 8. Deaths lack faction material and mass

Blind leg, DeepSeek, Grok and Hydrogen. The Glasswright death uses a generic smoky white and green puff with paper confetti shards; nothing flashes or refracts like glass or pearl. The Sunward run 27 fire is a real improvement at the start (directional orange amber flame hugging the hull, credited by Hydrogen) and still ends in three clean, unburned grey blocks drifting apart with no scorch, no molten edges and no lingering debris.
Evidence: 2533r26 Glasswright pilot death sheet; 2533r26 and r27 Sunward pilot death sheets.
Fix: debris and secondary behaviour inherit the faction's material (glass shards that catch the light, organic tearing for Chorus, metal sections for Sunward and Hegemony), fracture edges carry scorch or molten glow, and embers and micro debris persist to the end of the sequence instead of a clean separation.

### 9. Effect scale has no grammar, and the reworked layered path still speaks in white and grey

Blind leg and Hydrogen. The star torpedo whites out half a ring ship while a rocket hit reads as a steam leak; a player cannot learn what matters from effect size. The r4b layered path (approach, compact flash, crystalline burst, lingering hub damage) is the right shape of solution and every leg credits it, but it renders in white and lavender, so it reads as frost, and its secondary grey smoke sits at nearly the same value as the nebula behind it, so the blast reads weak once the flash passes.
Evidence: 2822r4b star torpedo and rocket hit before and after sheets.
Fix: set an explicit scale ladder (rocket small and sharp, torpedo medium with debris, star torpedo large but structured, never a frame filling white out) and grade every weapon to it. Give the secondary smoke value contrast against the sky: a hot ember core, dark soot on the unlit side, directional sparks.

### 10. Effect anchors: one narrow real problem, not a broad one

Hydrogen's version is the precise one and the chair adopts it: on the H10_23 anchor sheet, four engine markers sit 0.399 units behind the stern, outside the sheet's own sweep tolerance (the sheet header itself counts 4 of 55 markers off the hull), and the same leg reports a 0.212 unit engine marker behind C14s_23. Deathless and Glasswright sheets report glow regions with no exported fixture coordinates. Grok and DeepSeek both widened this into markers floating off hulls across several ships; the sheets in the folder do not support that (I15_11 shows 0 of 30 off hull, B20_11 shows 0 of 34), so the broad version is not adopted.
Evidence: 2861r3 H10_23 anchors sheet; C14s_23 as reported by the Hydrogen leg.
Fix: snap the H10_23 engine anchors flush into the nozzle cones, check the C14s_23 engine marker against its sheet, and export explicit fixture coordinates for the texture only glow regions. The 2861 anchor discipline itself is credited: it caught this.

## Cut or change first (chaired)

1. The white bloom impact, everywhere, replaced by the graded ladder in findings 1 and 9, because effects are what the player watches most.
2. The Glasswright cut faces (finding 2), because the hollow shell read cheapens every kill.
3. The Sunward colour identity (finding 7), because a whole faction is currently anonymous.
The Chorus joins work is already commissioned as 2894 and is not duplicated here.

## One claim not adopted

DeepSeek reported a bright cyan hex grid overlaying the sky frames and fighting the backdrop. No such grid appears in the sky frames the chair viewed directly, so the claim is recorded as unverified and carries no finding. The blind leg's sky finding also stands apart from the other legs: it reads the r15 framing as a composition problem (the Hollow Sun small in an empty black frame, the galaxy dimmed behind muddy nebula, a long tan disc plane band cutting the screen), while Grok and Hydrogen praise the sky as already cinematic. The chaired position is the narrow one: whatever the heroes' quality in postcard framing, their weight in the actual play framing is unproven, and run 18 was not yet in the folder. Folded into finding 6's mixed frame check rather than ranked on its own.

## Each leg's view

Blind Rey (written first): the one sentence view is that individually several ships are handsome and as one game they do not yet share a world: no shared light, no shared colour discipline, no shared effects grammar. Its ten: Sunward identity absent; Hammer and Hearth indistinguishable; every weapon effect the same white ball; effect scale without grammar; Glasswright hollow fracture faces; Glasswright surface language fighting itself; Chorus joins and shadow banding (plus the maw's hazard chevron read and the installed versus bake paint mismatch); cam 170 identity collapse; sky heroes not sharing the frame with the game (r15 only); lighting per ship, not per world. Cut first: the white bloom, Sunward colour identity, Glasswright fracture faces. Credits: Chorus silhouette and wet chitin, the Ithar ring ship as the strongest faction read, the r4b layered path, the 2861 anchor discipline.

DeepSeek (chat: chat.deepseek.com, session e234f96f): ranked weapon impacts first (blinding, weightless lens flares), then Glasswright material integration, Chorus reading as glossy plastic, floating armour plates on the variants, cam 170 failure for Sunward, anchors disconnected (its broad version, narrowed at chair to finding 10), deaths lacking mass and timing, the Glasswright nozzle clashing as a toy peg, the hex grid claim (not adopted, above), and repetitive noise texture on C14s_23 in place of panel lines. Cut first: weapon impacts, then stop production and fix anchors (the stop production framing is not adopted). Credits: the sky and lighting environment, Sunward V17_37 at cam 26, the Glasswright iridescent glass on its own, the Chorus silhouette concept.

Grok (chat: grok.com, session abb8e6f8): ranked Chorus sacs not grown or joined first, then the installed Chorus material diverging from the finalist, Glasswright cut faces, anchors off hull (broad version, narrowed at chair), Glasswright panels applied not integrated, material identity collapsing at cam 170, generic weapon effects, armour variants plated on, death fragments too clean, and the Glasswright bridge reading thin and separate. Cut first: physical integration of grown and joined parts, then anchors and death debris materials. Credits: distinct faction silhouettes, Sunward panel depth, close up specular response on the finalists, the layered weapon path, and the sky as already delivering the cinematic backdrop (weighed against the blind leg's r15 framing finding, above).

Hydrogen (chat: gemini.google.com, session 3cf2e615): the most precisely cited leg. Ranked Glasswright seams and ribs reading as flat texture painting first, then Chorus sacs wedged in slots with sawtooth shadow acne, the C1+A3b finalist trading away structure and grit (it would reject that material pass and keep the installed collar and pale spines), hollow cut caps, the Glasswright death puff ignoring its material, the star torpedo white smudge, the reworked smoke's low contrast against the nebula, dark hulls losing silhouette at cam 170, the H10_23 engine anchors at 0.399 units (plus C14s_23 at 0.212 and the missing fixture coordinates), and run 27's clean chunk ending. Cut first: the flat grey cross section caps. Credits: faction silhouette identity across all six pilots, Sunward cam 26 modelling, the run 27 fire progression, and the sky sitting cleanly behind the grid and UI.

Qwen: no view. Blocked on an access verification slider after 20 of 29 pictures were staged; see the seats note at the top.

## Scope note

This review judges the pictures in the 2896 folder as copied on Dec 4. Sky run 18, the rest of 2533 run 27 and the 2822 run 4 finals were still rendering and are not covered; the Chorus joins contact work belongs to issue 2894; the Chorus reference pick in finding 5 is Ryan's.
