# Eclipse part kit (`deathless`)

`parts.py` holds every Eclipse part shape the build sheets and the build use (RULEBOOK 4.5: every faction its own kit; only
the invisible geometry plumbing in `tools/blender/kits/shared/geom.py` is shared). The faction sheet is
docs/playbooks/factions.md (Eclipse); the lore is contrib/opus/compute/lore_bible_r8.md section 7.

## Weapons (EW-1 Faired Teardrop Hood, issue 3495; Ryan's Dec 9 2026 pick from issue 3373)

Every Eclipse weapon is molded in the hull's own R540 smooth machined band language (Gatehouse r20 finish, all violet, zero green, flush joins, no upright crescent sail, no flagpole mast, no thin wire rails or needles). Each turret turns cleanly 360 degrees on a hidden circular bearing ring with zero skin twist. One design line per weapon (the same text is `WEAPONS` in `parts.py`, which the sheet's weapon row prints):

| data.js id | Name | What it fires and how | EW-1 mount, housing and muzzle |
|---|---|---|---|
| `gauss` | Null cannon | 3 shots, 6 damage, range 5, ignores half of armour; capacitor coils light breech to muzzle in steps, hard white flash and pale shock ring | Hull-fused C1-faired teardrop carapace seated flush on a stationary concave-flared hull apron (zero neck or pedestal), continuous glowing cold violet-white horseshoe cowl rim over a deeply recessed dark throat, flush conformal cheek ribs, and compact heavy shrouded 2x2 magnetic rail blocks. Flank casemates (P/S) sit as flush teardrop cheek blisters with a glowing oval rim. |
| `flak` | Null shredder | 3 shots, 3 damage, range 2, point defence; instant thin streaks to a spread of airbursts | Wide low hull-fused teardrop dome-blister flaring smoothly into the hull seam on a concave apron, broad curved 5-slit recessed mouth divided by machined septa under a glowing violet-white brow arch, housing five compact parallel collared flak emitters. |
| `gsentry` | Null spire | 2 shots, 4 damage, range 3, point defence; instant thin streaks | Broad flat hull-fused teardrop dome-blister flaring smoothly straight into the spine or stern roof (zero stalk), conformal sunken dark horizontal optical visor trough with a crisp cold violet-white hairline, and stubby recessed twin PD emitters under a flush curved brow. |
| `doom` | Corona arc | a lance: 1 shot, 40 damage, range 5, every other turn; crawling arcs gather on the emitter, then a re-striking arc | Smooth beveled circular cowling and tapered housing with flush capacitor ribs (no wire horns), holding a recessed matte-black shade disc ringed by an 8-segment cold violet-white corona and central lens. Turreted Zenith (`eclipse_arc_turret` in `variant_parts.py`) carries the same recessed disc and 8-segment corona inside a hull-fused C1-faired teardrop carapace on a concave-flared saddle cradle. |
| `nlance` | Null lance | 3 shots, 15 damage, range 6, F arc only (E14 Flare) | Heavy smooth machined circular housing at the Flare ring heart with four flush shrouded capacitor ribs, stepped accelerator collars, and a recessed matte-black shade disc ringed by an 8-segment cold violet-white corona and central lens. |

Sub-parts the inventory checks per weapon type (`SUBPARTS`): `nullcannon`, `shredder`, `spire`, `corona_arc`. Every turret is turret-ready (R219): an empty `<id>_turret` at the ring centre with turret, slot, weapon, arc_lo, arc_hi, arc_deg, rest_yaw and rest_pitch, the turning meshes its children; the circular bearing foot stays on the hull. At rest every gun points forward (R222). `weapon_selftest.py` enforces the EW-1 max turret height, no-thin-post, barrel radius floor, and recessed segmented-corona invariants across every Eclipse builder and ship scale.

## Other parts

E12's `reactor_core(r)` (issue 877, Ryan R289) replaces its plain glowing bulb with a faceted reactor, cooling bands and
bright seam rings. Eight matched shade petals in three aligned armour courses leave narrow openings, tuned to show about
a quarter of the reactor at the beauty and battle cameras. The stack reads each reactor facet's centre and boundary
vertices to bake dimmer green centres and hot green-white seams with the existing core colours. Both the base zenith and turreted zenith use it. The hubs,
gimbals, core point, insides and Eclipse paint colours stay as before. Other ships retain `core_cage(r)`.

Eclipse engines (faceted ribbed drums, vanes, a short bell, a pale corona ring round a black shade disc, no flame), the caged
core, truss struts, the hex core port, octagonal hatches, shade-generator housings, heat slot panels, corona strip lights, slot
thrusters, machine-cut plates with flush fasteners. Each part's docstring in parts.py says what it is.

**Detail by size (issue 618, R224).** `panels()` lays plate courses on a part's flat faces at the hull's own plate size in world
units (`PANEL`), so a part built large keeps the hull's detail density: the engine housings, the corona arc's breech collars,
column and head carry them, and every engine bell gets stiffener rings by its length. The corona arc's hard point is its lens
(the horns' meeting point ahead of it is open space, off the mesh).

**The null lance (issue 782).** `spinal(kind='lance')` builds the flare's one fixed forward gun (data.js nlance, issue 784): a seat
ring, an armoured eight-sided housing with a layer sleeve and panels, capacitor discs, four accelerator rails on yokes, and a
recessed bore with a black shade disc and a glowing lens behind a thin green focus ring (designs.md). Its type is `nullcannon` on
a fixed mount (weapon_match FITS `nlance`); its hard point is the lens, its firing lane starts at the mouth.
Its bore (R266) steps in three stages with coil bands and two green focusing bands to a lit throat. `engine_bell(halo=R)`
adds a free halo ring of pale light of radius R on four arms, forward of the exit plane (the E14 flare's ring at the end of the body).

**Even panels (R243, issue 739).** `even_panels()` and `lay_panels()` lay a sheet ship's hull panels dead even and aligned
(Ryan, Nov 13 2026: "make the eclipse panels actually panels and dead even and ordered to align"): each loft face split into equal
panels at a world size, every panel the same thickness with a narrow even gap, the tone changing in ordered bands along each
face, mounts' keep-outs honoured, two flush fasteners per panel. What the code does not promise (outside check opus_check_750
condition 3): each face is split from its own size, so panel rows meet across sections only where neighbouring faces are the
same size; panels run about half to one and a half times the nominal size by rounding; a face under half the size either way
gets no panels. E13 and E14 use it; E11 and
E12 keep their accepted plating (`kit._plates`).

## Paint stack (issue 642)

`stack.py` is the Eclipse paint stack for sheet ships (`"bake": "stack"`), on the shared machinery in
`tools/blender/kits/shared/paint_stack.py`: the colours as tones to show under the game's battle lift (2.2, read from
`godot/render/look.gd`), the layers, the patchwork families, the flush-fastener and machining-scratch trim sheet, the decals
(eclipse sigil, archive glyphs, band ticks), the green-white corona and core, the engine ring (`ENGINE_GLOW`,
`engine_glow_nodes`), the dark violet-black liner, and no added running lamps. The design lines and their reasons are in the
file and in docs/playbooks/ships.md section 0 item 2 ("The Eclipse paint"). `glow_vertex` adds `ps_glow` and `ps_kind` before it
writes either: a handle taken before another attribute is added points at freed memory, which crashed stage 5 on Blender 4.5
(issue 642, runs 642 and 642b).
