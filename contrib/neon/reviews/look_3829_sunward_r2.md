# Look review: Issue 3829 Sunward review-bake fixes (r2 delta)

Commit reviewed: `ef39f34a5e3242a0de721455ac94955d74a4ea8c` (PR 3846, branch `claude/project-thread-salc9h`, model `cf68ec494f1b2806843efebffdfa4e192d1aa14a`)

Evidence: cloud 512 px x4 proxy bakes under studio light (`s10_bow_cf68ec49.jpg`, `insignia_all9_1_cf68ec49.jpg`, `insignia_all9_2_cf68ec49.jpg`, `insignia_all9_3_cf68ec49.jpg` at `ef39f34a`, read at native size outside the worktree), compared against r1 (`look_3829_sunward_r1.md` and its crops at `e72279c0` / `58f62511`). Stage: sheet built, cloud proxy proof, not installed.

RULEBOOK 6.9a check: static rest-pose hull proxy renders only; no weapon fire, trail, hit, death, shield, engine, or explosion effect layers appear. All inspected hull additions (S10 maw socket, bow blades, and all nine half-sun plaques) are authored Blender geometry, not code-drawn shapes.

Verdict: FIX FIRST on `ef39f34a` (PR 3846, model `cf68ec49`; S10 maw socket and blades FIXED, black frame corner caps FIXED across all 9 hulls, half-sun plaque seating PARTLY FIXED with `V17`, `S9`, `S10`, and `SF3` failing clear single-panel seating).

## Delta against r1

| item | sheet | what to check | value read | verdict |
| --- | --- | --- | --- | --- |
| 1. S10 (`V16_37`) maw socket and blades | `s10_bow_cf68ec49.jpg` | Flush plated maw socket closing r1 top/bottom gaps; long forged upper and lower blades past the muzzle matching concept and partly shrouding the cannon | Plated chamfered riveted socket closes both r1 gaps flush around the dark bronze ringed throat with ember bore intact; upper chevron-clad blade and lower triangular mandible sweep well past the socket to crisp points, matching the Vigil concept silhouette while keeping the firing bore clear | FIXED (PASS) |
| 2. Half-sun plaque seated on all 9 hulls with butted corners (summary) | `insignia_all9_1_cf68ec49.jpg`, `insignia_all9_2_cf68ec49.jpg`, `insignia_all9_3_cf68ec49.jpg` | All 9 Sunward hulls pictured; every plaque seated on one clear deck panel (clear of raised rails, ribs, deep tile gaps, fittings, and overhanging superstructure) with butted corners | All 9 hulls pictured and all 9 have clean butted corners; 5 of 9 (`SB4`, `S8`, `S11`, `S9O`, `V18`) sit clear of standing rails and overhangs, while 4 of 9 (`V17`, `S9`, `S10`, `SF3`) fail clear single-panel seating | PARTLY FIXED (FIX FIRST) |
| 2a. `S8` plaque seat | `insignia_all9_1_cf68ec49.jpg` (row 1) | Off r1 twin spine rails and riveted collar crash; clear seat, butted corners | Moved off both r1 collisions onto flat riveted hull plating clear of adjacent housings (one flush coplanar plate joint runs under center, no raised rail or step); corners cleanly butted | FIXED (PASS) |
| 2b. `S9` plaque seat | `insignia_all9_1_cf68ec49.jpg` (row 2) | Newly pictured hull; clear unobstructed deck seat, butted corners | Overhanging grey superstructure flange and vertical struts block roughly 60% of the plaque in three-quarter view (hiding half the sun disc, the horizon bar, and the right seat); top-down shot is cropped to the rim with heavy shadow over top-right, leaving clear seating unproven and unreadable. Crop: [voidsworn_S9_insignia_occluded.png](look_3829_sunward_r2/voidsworn_S9_insignia_occluded.png) | NOT FIXED (FIX FIRST) |
| 2c. `S9O` plaque seat | `insignia_all9_1_cf68ec49.jpg` (row 3) | Clear of sloped ridge/fittings, solid seat, butted corners | Unobstructed in both views with clean butted corners and no colliding rails or ribs; iron backing extrudes solidly down onto the stepped deck (sits proud as a thick plinth on the stepped edge) | FIXED (PASS) |
| 2d. `S10` plaque seat | `insignia_all9_2_cf68ec49.jpg` (row 1) | Off r1 left-edge deck rib; clear unobstructed panel, butted corners | Raised bevelled grey deck rib still runs straight into the upper-left bronze frame bar beside the brass crest, and three stacked grey louvered fins crowd and block the right third of the plaque in three-quarter view. Crop: [voidsworn_S10_insignia_rib_fins.png](look_3829_sunward_r2/voidsworn_S10_insignia_rib_fins.png) | NOT FIXED (FIX FIRST) |
| 2e. `S11` plaque seat | `insignia_all9_2_cf68ec49.jpg` (row 2) | Off r1 raised spine bar and bevelled seam overhang; clear seat, butted corners | Moved off r1 raised spine bar onto flat deck plating clear of standing bars and fittings (minor flush plate seam/edge step beside rim, no collision); corners cleanly butted | FIXED (PASS) |
| 2f. `SF3` plaque seat | `insignia_all9_2_cf68ec49.jpg` (row 3) | Newly pictured hull; one clear deck panel, butted corners | Plaque bridges across four separate raised bevelled rectangular armour tiles and deep intersecting deck channels visible directly beneath top-left, bottom-left, and lower-right edges instead of seating on one clear panel. Crop: [voidsworn_SF3_insignia_tiles.png](look_3829_sunward_r2/voidsworn_SF3_insignia_tiles.png) | NOT FIXED (FIX FIRST) |
| 2g. `SB4` plaque seat | `insignia_all9_3_cf68ec49.jpg` (row 1) | Newly pictured hull; one clear deck panel, butted corners | Sits completely flat on one broad unobstructed grey deck plate, clear of seams, rails, and fittings, with clean butted corners | FIXED (PASS) |
| 2h. `V17` plaque seat | `insignia_all9_3_cf68ec49.jpg` (row 2) | Newly pictured hull; clear of rails/strakes, butted corners | Raised bevelled grey deck spine rail runs directly into the upper-left edge of the plaque, passes underneath/through its base, and exits straight out the bottom-center edge (same straddled-rail failure flagged in r1). Crop: [voidsworn_V17_insignia_rail.png](look_3829_sunward_r2/voidsworn_V17_insignia_rail.png) | NOT FIXED (FIX FIRST) |
| 2i. `V18` plaque seat | `insignia_all9_3_cf68ec49.jpg` (row 3) | Newly pictured hull; clear of raised rails/fittings, butted corners | Seated flat on coplanar hull plating clear of the raised rib on the left, unobstructed in both views, with clean butted corners (two flush dark deck-plate grooves converge under the bottom-left corner, no raised rail or collision) | FIXED (PASS) |
| 3. No black frame corner caps | `insignia_all9_1_cf68ec49.jpg`, `insignia_all9_2_cf68ec49.jpg`, `insignia_all9_3_cf68ec49.jpg` | Zero coplanar z-fighting black corner caps on any of the 9 plaques | End bars butt cleanly between the continuous side bars on all 9 hulls with hex bolts seated on top; zero coplanar overlap or black corner-cap artifacts remain (shaded end faces on V18 match normal shadow-side lighting, not overlapping faces) | FIXED (PASS) |
| 4. Other r1 defects check | r1 record `look_3829_sunward_r1.md` and `ef39f34a` sheets | Confirm no other r1 visual defect remains open | S11 twin bow tubes and S8 Sear barbettes already passed in r1, and the flat white half-sun decal stays removed across the shared stack. No other r1 visual defect remains. Scope note: `cf68ec49` also adjusted S11's torpedo rim lip and V18's skin/belly courses and rivet density without r2 close-up sheets in `ef39f34a`, and production 4096 / installed Godot checks still wait on full bakes | PASS (r1 scope closed except item 2 above) |

Note for fix: `warm_shell._sun_plaque` already supports leaving a hull on its sculpted crest alone when no clear deck panel exists, or moving the plaque onto a genuinely unobstructed single panel clear of rails (`V17`), deck ribs and louvers (`S10`), overhanging superstructure (`S9`), and multi-tile channels (`SF3`).

## Ryan's bar

### All visuals

- 1. FAIL: S10's prow now matches the hooded maw and long forward blades concept cleanly and black corner caps are gone, but the modelled half-sun plaque still straddles a raised deck rail on V17, runs into a deck rib beside stacked louvered fins on S10, sits hidden behind overhanging superstructure on S9, and bridges four separate raised bevelled tiles and deep channels on SF3 (R523).
- 4. PASS: S10's recessed maw sits inside a solid chamfered riveted socket with glowing focus rings inside the bore, and all nine plaques sit on solid backing plates with no empty husks or holes (R209).
- 5. PASS: Static rest-pose 512 px cloud proxy stills only; no damage or explosion frames appear in this proof set (R186).
- 7. FAIL: S10's bow socket and blades read as one forged hull and all nine plaques have clean butted frame corners, but V17's plaque straddles a raised deck rail, S10's meets a raised rib beside overhanging louvers, S9's is wedged behind an overhanging superstructure flange, and SF3's bridges four raised bevelled tiles and recessed channels (R558).
- 12. PASS: S10's plated maw socket and extended bow blades fit the Vigil hull proportions cleanly; hex-scale verification waits on the installed Godot bench (R247).
- 14. FAIL: Close zoom exposes V17's straddled rail, S9's ~60% occluded seat behind overhanging superstructure, S10's upper-left rib contact and louvered fin occlusion, and SF3's multi-tile channel bridging (R509).

### Ships

- 8. PASS: S10's plated maw socket and extended blades wear cut-in chevron lames, rivets, and bronze rails, and all nine hulls show modelled bronze half-sun plaques with clean butted frame joints in place of the painted white stencil (R549).
- 9. PASS: Forged dark iron plating, chevron lames, riveted sockets, and raised bronze half-sun plaques stay unmistakably Sunward (R151).
- 10. PASS: S10's hooded jaw prow and all nine Sunward hulls read as space-going void warships rather than wet-navy hulls (R185).
- 11. PASS: S10's recessed bow maw now sits flush inside its plated socket with long upper and lower blades framing and partly shielding the lance while leaving the firing bore clear; S11 hooded bow tubes and S8 seated turrets already passed in r1 (R241).

### Effects

n/a

### Sound and screens

n/a
