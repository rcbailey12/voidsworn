# Eclipse (`deathless`) part shapes (issue 532, the E11 and E12 build sheets; RULEBOOK 4.5: every faction its own kit, only
# invisible plumbing shared, from tools/blender/kits/shared/geom.py).
# The faction sheet (docs/playbooks/factions.md, Eclipse): "a black shade with a thin ring of violet-white fire at its edge"
# (all violet since issue 1419; no green on the hulls); sunshades and heat shields, broad machined plates (R540, Gatehouse
# r20 finish); the corona is a thin cold violet-white line along the rim of every shade plate and weapon aperture, and the
# trapped light core is seen through gaps; engines are no flaming bells but an eclipse ring of pale light; never bone, ribs,
# skulls, glow pooled in hollows, or flame. Ryan's part rules (R217, R218) hold for every type: an engine reads as an
# engine, a gun has a base, a mount and a muzzle that say how it fires (R221), every part carries the ship's detail level.
#   engine_bell  the eclipse engine: a faceted ribbed drum on a mount collar, radial vanes, a short bell with a thick lip,
#                a thin corona ring of pale violet-white light just inside the lip around a black shade disc (no flame)
#   gun          (EW-1 Faired Teardrop Hood, issue 3495, Ryan's Dec 9 pick from issue 3373): low sculpted carapace hoods and
#                wide dome-blisters molded from the hull's machined bands (no upright crescent sail, no flagpole mast, no thin
#                wire rails or needles):
#                nullcannon (gauss): low faired teardrop hood with a razor violet-white brow line, recessed dark embrasure,
#                flush cheek capacitor ribs and short thick shrouded twin magnetic rail blocks;
#                shredder (flak): wide low teardrop dome-blister with a curved 5-slit recessed mouth, razor brow line and five
#                short thick collared flak emitters;
#                spire (gsentry): wide low teardrop dome-blister with a recessed dark optical visor slit, thin recessed violet
#                hairline and short thick twin PD emitters
#   spinal       the corona arc (doom): stepped machined breech collars, tapered body with flush capacitor ribs, and a thick
#                beveled circular cowling holding a recessed matte-black shade disc ringed by a segmented cold violet-white
#                corona and central lens (no protruding wire electrode horns);
#                spinal(kind='lance'): the null lance (nlance, issue 784; E14 flare): heavy machined circular barrel housing
#                with flush shrouded capacitor ribs, stepped accelerator collars, deep recessed dark bore, matte-black shade
#                disc ringed by a segmented cold violet-white corona and central lens
#   core_cage    the trapped light core: a bright sphere in gimbal rings and meridian bars between two hub collars
#   strut        a built truss: two rails, a zigzag web and end lugs (R207: real structural connections)
#   corewin      a hexagonal armoured port onto the core's light: a rim, set-back glass that glows, grille bars
#   hatch, hatchbox, vent, lamp, thruster, plate_slab: the Eclipse versions (octagonal hatches, shade-generator housings,
#                heat slot panels, corona strip lights, slot thrusters, chamfered machine-cut plates with flush fasteners)
# Local frame of every part: +X forward (the aim, or the engine's thrust direction), +Y left, +Z up (the mount normal).
# Roles: 'mount' parts may sit into the hull; every other role must stay clear of it; 'turn' (turret guns, R219) turns.
# Materials (mapped by tools/blender/build_sheets/kit.py MATS): shade, shade2, mauve, violet, gunv, dark, corona, ecore,
# lens, steel.
import math
import os
import sys
from mathutils import Vector, Matrix

_KITS = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path[:0] = [os.path.join(_KITS, 'shared'), _KITS]
from geom import Part, P, D, frame, revolve, prism, octa, block, moved, ring_band, rod  # noqa: E402,F401
import geom  # noqa: E402

# R226 (Board, Nov 12, from R186 'blown apart, never sliced'): the part kinds that are machines. A machine never
# crosses a seam (a cut gun reads as sliced): it rides whole with one piece. Every other kind is structure (plates,
# ribs, rails, hatches, vents, lamps, pipes, openings such as the launch bay) and may tear across a seam. The sheet kit
# stamps each part's objects with part_kind and machine from here; the stage 4 audit reads them (tools/recipe/audit.py).
MACHINES = ('gun', 'spinal', 'engine', 'thruster')

SUBPARTS = {
    'engine': ['housing', 'collar', 'rib', 'vane', 'bell', 'corona', 'shade'],
    # the weapons (EW-1 Faired Teardrop Hood, issue 3495; WEAPONS below)
    'nullcannon': ['ring|plate', 'hood|housing', 'capacitor', 'corona', 'shroud|rail', 'collar', 'muzzle'],
    'shredder': ['ring|plate', 'blister|housing', 'mouth|visor', 'corona', 'emitter', 'collar', 'muzzle'],
    'spire': ['ring|plate', 'blister|housing', 'visor', 'corona', 'emitter', 'collar', 'muzzle'],
    'corona_arc': ['breech|plate', 'hood|housing', 'capacitor', 'emitter', 'shade', 'corona', 'lens'],
    'core': ['hub', 'sphere', 'gimbal', 'bar'],
    'reactor_core': ['hub', 'facet', 'gimbal', 'bar', 'armour', 'vent', 'seam'],
    'strut': ['rail', 'web', 'lug'],
    'corewin': ['rim', 'glass', 'bar'],
    'hatch': ['rim', 'door', 'seam', 'hinge'],
    'hatchbox': ['frame', 'lid', 'rib'],
    'vent': ['frame', 'slat'],
    'lamp': ['housing', 'lens'],
    'thruster': ['block', 'nozzle'],
    'plate': ['slab', 'step', 'bevel', 'fastener'],
    'shade': ['band', 'layer', 'corona', 'plate'],
    'arc': ['channel', 'corona', 'frame', 'machinery', 'plate'],
    'hull': ['bevel', 'step', 'overhang'],
    'tier': ['face', 'roof', 'opening'],
    'belt': ['band', 'plate'],
    'feather': ['blade', 'step'],
    'rib': ['rib'],
    'pylon': ['web', 'plate'],
}


def detail_ok(kind, names):
    return geom.detail_ok(SUBPARTS, kind, names)


def _zrev(profile, n, phase=0.0, **kw):
    """a revolve about the local Z axis (a vertical solid of revolution): profile [(z, r)]"""
    return revolve(profile, n, axis='Z', phase=phase, **kw)


# ---------------------------------------------------------------------------------------------------- plate courses
PANEL = (0.18, 0.36)   # world units across and along: the small end of the hull's plate sizes (the sheets' PL run 0.2 to 0.32 by 0.45 to 0.75)


def panels(p, tag, role, mats, x0, x1, r, n, phase, skip=(), th=0.022, size=PANEL, seed=0, solid=0.0):
    """R540: smooth inlaid bands wrap a fitting. Etching is in its normal map.
    solid (issue 1423 run 16): the plates' standing height as a share of r. 0 keeps the single-sided skins a hair over the
    fitting (every other Eclipse ship). Above 0 each plate is a closed slab, its back sunk into the fitting and its face that
    share of r proud of it, with real side walls: Neon on pc-out-1423r15 traced the pitch-black facet strips on E15's 24-sided
    nacelles to skins 0.0004 over the housing (the housing under them baked black and z-fought through them in the game)."""
    if x1 - x0 < 0.05:
        return   # issue 2460 (sol round 3): a span too short for a course; its plates came out inside out and crossing
    ap = r * math.cos(math.pi / n); fw = 2 * r * math.sin(math.pi / n)
    across = 1; along = max(1, int(round((x1 - x0) / (size[1] * 3.5))))
    g = min(.001, fw * .02, (x1 - x0) / along * .02)
    acc = {m: ([], []) for m in mats}

    for k in range(n):
        if k in skip: continue
        a = 2 * math.pi * (k + 0.5) / n + phase
        nv = Vector((0, math.cos(a), math.sin(a))); tv = Vector((0, -math.sin(a), math.cos(a)))
        for i in range(along):
            xa = x0 + (x1 - x0) * i / along + g; xb = x0 + (x1 - x0) * (i + 1) / along - g
            for j in range(across):
                ta = -fw / 2 + fw * j / across + g; tb = -fw / 2 + fw * (j + 1) / across - g
                # Colour breaks wrap the fitting as rings, with no proud fasteners or bevel lips.
                if solid > 0:
                    rise, sink = r * solid, r * solid * .5
                    V = [Vector((x, 0, 0)) + nv * h + tv * t for h in (ap + rise, ap - sink)
                         for x, t in ((xa, ta), (xb, ta), (xb, tb), (xa, tb))]
                    F = [(3, 2, 1, 0), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]
                else:
                    V = [Vector((x, 0, 0)) + nv * (ap + .0004) + tv * t
                         for x, t in ((xa, ta), (xb, ta), (xb, tb), (xa, tb))]
                    F = [(3, 2, 1, 0)]
                m = mats[(i + seed) % len(mats)]
                VV, FF = acc[m]; o = len(VV); VV.extend(tuple(v) for v in V); FF.extend(tuple(q + o for q in f) for f in F)
    for m, (VV, FF) in acc.items():
        if FF: p.add('%s_plate_%s' % (tag, m), role, m, (VV, FF))


# ---------------------------------------------------------------------------------------------------- engine
def engine_bell(r_exit, body_len, bell_len=None, body_r=None, throat=0.6, rings=3, struts=6, nose='flat', seg=24,
                halo=0.0, machined=False):
    """the eclipse engine; exhaust leaves along -X; origin at the centre of the bell's exit plane.
    housing: a faceted (octagonal) drum forward of the bell with raised ribs; a heavier mount collar at its front;
    bell: short and wide, a thick rolled lip; inside the lip a thin corona ring of pale light around a black shade disc set a
    little back, so the mouth reads as an eclipse (a dark disc with a ring of light), never a flame; radial vanes tie the
    housing to the bell. halo (issue 782, the E14 flare): the radius of a free ring of pale light standing round the bell just
    forward of its exit, on four thin arms from the lip (the concept's big glowing ring at the end of the spar); 0 for none."""
    p = Part('engine')
    bl = bell_len or r_exit * 0.8
    br = body_r or r_exit * 0.95
    t = max(0.03, r_exit * 0.08)
    rt = r_exit * throat
    xt = bl
    k = 6
    outer = [(xt - xt * i / k, rt + (r_exit - rt) * (i / k) ** 1.3) for i in range(k + 1)]
    lip = [(-t * 0.5, r_exit + t * 1.1), (-t * 0.5, r_exit - t * 0.6)]
    inner = [(x, max(rt * 0.8, r - t * 1.4)) for (x, r) in reversed(outer)]
    if machined:
        # Cut ring seats into the flare itself. Keep the original lip, throat and inner wall.
        profile = []
        for (x0, r0), (x1, r1) in zip(outer, outer[1:]):
            profile.append((x0, r0))
            for u, depth in ((.23, 0), (.29, .019), (.36, .019), (.42, 0)):
                profile.append((x0 + (x1 - x0) * u, r0 + (r1 - r0) * u - depth))
        outer = profile + outer[-1:]
    p.add('bell', 'body', 'gunv', revolve(outer + lip + inner[1:], seg, closed=True, phase=math.pi / seg))
    # the corona: a thin bright ring just inside the lip, and the black shade disc set back inside it
    # issue 618 (R224): stiffener rings round the bell's back, as many as its size carries (the bell itself is a smooth surface)
    for i in range(max(1, int(round(bl / 0.22)))):
        u = (i + 0.6) / (max(1, int(round(bl / 0.22))) + 0.4); x = xt * (1 - u); rr = rt + (r_exit - rt) * (1 - x / xt) ** 1.3
        p.add('bellring%d' % i, 'body', 'gunv', revolve([(x + 0.03, rr - 0.005), (x + 0.03, rr + t * 0.7), (x - 0.03, rr + t * 0.7), (x - 0.03, rr - 0.005)],
                                                        seg, closed=True, phase=math.pi / seg))
    p.add('corona', 'body', 'corona', revolve([(-t * 0.2, r_exit - t * 0.65), (t * 0.4, r_exit - t * 0.65), (t * 0.4, r_exit - t * 1.25),
                                               (-t * 0.2, r_exit - t * 1.25)], seg, closed=True))
    p.add('shade', 'body', 'dark', revolve([(xt * 0.35, 0.001), (xt * 0.35, r_exit * 0.86), (xt * 0.55, r_exit * 0.8), (xt * 0.9, rt * 0.7)],
                                           seg, cap1=False))
    # housing: an octagonal drum (phase so a flat sits on top), stepped down into the throat
    xf = xt + body_len
    house = [(xt - t, rt * 1.05), (xt + r_exit * 0.15, br * 0.82), (xt + r_exit * 0.25, br), (xf - br * 0.2, br), (xf - br * 0.05, br * 0.88)]
    house += [(xf, br * 0.7), (xf, 0.001)] if nose == 'flat' else [(xf + br * 0.15, br * 0.45), (xf + br * 0.2, 0.001)]
    # issue 1423 run 13: a machined engine (E15) turns its housing, ribs, collar and panels round 24 sides, not an octagon (Neon:
    # faceted, low-poly mounts beside the smooth bell); every other Eclipse engine keeps the octagonal drum
    hn = 24 if machined else 8
    p.add('housing', 'mount', 'shade', revolve(house, hn, cap0=True, phase=math.pi / hn))
    nb = max(2, int(body_len / (br * 0.55)))
    for i in range(nb):
        x = xt + r_exit * 0.3 + (body_len - r_exit * 0.3 - br * 0.35) * (i + 0.5) / nb
        p.add('rib%d' % i, 'mount', 'gunv', revolve([(x - br * 0.05, br * 0.99), (x - br * 0.05, br * 1.05), (x + br * 0.05, br * 1.05), (x + br * 0.05, br * 0.99)],
                                                    hn, closed=True, phase=math.pi / hn))
    # issue 1423 run 15: a machined engine (E15) wraps its housing in one panel tone (Neon on pc-out-1423r14: the alternating
    # violet and shade rings read as black pinstripes on the 24-sided drum); every other Eclipse engine keeps its three tones
    # issue 1423 run 16: on a machined engine the plates are real slabs standing proud of the drum (solid), not coplanar skins
    # (they start just forward of the vane roots at xt + r_exit * 0.3, so no vane passes through a slab: the fit check's CROSS)
    panels(p, 'housing', 'mount', ('shade2',) if machined else ('shade2', 'violet', 'shade'), xt + r_exit * (0.33 if machined else 0.28),
           xf - br * 0.47, br, hn, math.pi / hn, solid=.018 if machined else 0.0)   # issue 618, R224
    p.add('collar', 'mount', 'mauve', revolve([(xf - br * 0.45, br * 0.98), (xf - br * 0.45, br * 1.12), (xf - br * 0.22, br * 1.12),
                                               (xf - br * 0.22, br * 0.98)], hn, closed=True, phase=math.pi / hn))
    for i in range(struts):
        a = 2 * math.pi * (i + 0.5) / struts
        c, s = math.cos(a), math.sin(a)
        # a vane: a thin plate from the housing's aft edge out onto the bell's back
        x0, x1 = xt + r_exit * 0.3, xt * 0.35
        r0, r1 = br * (0.995 if machined else 0.97), rt + (r_exit - rt) * 0.65 ** 1.3 + t
        V = [(x0, r0 * c - 0.02 * s, r0 * s + 0.02 * c), (x0, r0 * c + 0.02 * s, r0 * s - 0.02 * c),
             (x1, r1 * c + 0.02 * s, r1 * s - 0.02 * c), (x1, r1 * c - 0.02 * s, r1 * s + 0.02 * c)]
        V += [(x0, (r0 + t * 1.6) * c - 0.02 * s, (r0 + t * 1.6) * s + 0.02 * c), (x0, (r0 + t * 1.6) * c + 0.02 * s, (r0 + t * 1.6) * s - 0.02 * c),
              (x1, (r1 + t) * c + 0.02 * s, (r1 + t) * s - 0.02 * c), (x1, (r1 + t) * c - 0.02 * s, (r1 + t) * s + 0.02 * c)]
        F = [(0, 1, 2, 3), (7, 6, 5, 4), (0, 4, 5, 1), (1, 5, 6, 2), (2, 6, 7, 3), (3, 7, 4, 0)]
        p.add('vane%d' % i, 'mount', 'gunv', (V, F))
    if halo:
        # the halo: a bright ring of pale light on a dark carrier band, held off the bell's back by four arms, standing forward
        # of the exit plane (so the exhaust leaves through its middle, and the export's open-bell check, which probes the exit
        # plane, never meets it)
        xh = xt * 0.55; th = max(0.035, halo * 0.05)
        rb_ = rt + (r_exit - rt) * (1 - (xh + th * 2.2) / xt) ** 1.3
        p.add('corona_halo', 'body', 'corona', revolve([(xh - th * 0.5, halo - th * 2.4), (xh + th * 0.5, halo - th * 2.4), (xh + th * 0.5, halo + th * 0.6),
                                                        (xh - th * 0.5, halo + th * 0.6)], 48, closed=True))
        p.add('ring_halo', 'body', 'gunv', revolve([(xh - th * 0.9, halo + th * 0.6), (xh + th * 3.2, halo + th * 0.6), (xh + th * 3.2, halo + th * 2.2),
                                                    (xh - th * 0.9, halo + th * 2.2)], 48, closed=True))
        for i in range(4):
            a = 2 * math.pi * (i + 0.5) / 4
            c, s_ = math.cos(a), math.sin(a)
            p.add('vane_halo%d' % i, 'body', 'gunv', rod((xh + th * 2.2, (rb_ + t * 0.5) * c, (rb_ + t * 0.5) * s_),
                                                         (xh + th * 2.2, (halo + th * 1.2) * c, (halo + th * 1.2) * s_), th * 0.7, 6))
            # sol round 3: a paired exception only: the arm is rooted through its own vane (the one at its angle), tied to it
            p.comps[-1]['tie'] = 'vane%d' % (int(round((i + 0.5) * struts / 4 - 0.5)) % struts)
    p.fit = dict(exit=P((0, 0, 0)), axis=D((-1, 0, 0)), radius=r_exit + t * 1.1, front=P((xf, 0, 0)), body_r=br)
    return p


# ---------------------------------------------------------------------------------------------------- guns
# EW-1 Faired Teardrop Hood weapon family (issue 3495, Ryan's Dec 9 2026 pick from issue 3373 concept sheet).
# Every Eclipse weapon is molded in the hull's own R540 smooth machined band language (Gatehouse r20 finish, all violet,
# zero green, flush joins, no tall upright sails, no flagpole masts, no thin wire rails or needles). Each turret turns
# cleanly 360 degrees on a hidden circular bearing ring with zero skin twist.
WEAPONS = {
    'gauss': dict(
        name='Null cannon', rules='data.js gauss: 3 shots, 6 damage, range 5; ignores half of armour (WTRAITS gauss)',
        lore='Lore 7.5: "Null weapons ignore half of armour". Battle effect: capacitor coils light breech to muzzle in steps, a near '
             'invisible slug, a hard white flash and a pale shock ring, a punch-through with an exit spray.',
        design=('EW-1 low faired teardrop carapace hood molded out of the hull band, roughly half the old height, with a crisp '
                'razor violet-white brow line framing a dark recessed front embrasure, flush side capacitor ribs, and short '
                'thick shrouded twin magnetic rail blocks banded by chamfered accelerator collars and steel muzzle frames.')),
    'flak': dict(
        name='Null shredder', rules='data.js flak: 3 shots, 3 damage, range 2; point defence (vs squadrons x3)',
        lore='The Eclipse flak (FAC_WNAMES deathless flak). Battle effect (gflak): instant thin streaks to a spread of airbursts.',
        design=('EW-1 wide low teardrop dome-blister molded into the hull band, carrying a broad curved 5-slit recessed mouth '
                'divided by machined septa under a razor violet-white brow line, with five short thick collared flak emitters '
                'splayed in a tight defensive fan (no upright sail, no wire needles).')),
    'gsentry': dict(
        name='Null spire', rules='data.js gsentry: 2 shots, 4 damage, range 3; point defence (vs squadrons x3)',
        lore='Null sentries / Null spire (FAC_WNAMES deathless gsentry, lore 7.10): the zenith\'s picket against craft. Battle '
             'effect (gflak): instant thin streaks.',
        design=('EW-1 wide low teardrop dome-blister hugging the spine or stern roof (no flagpole mast), carrying a dark '
                'recessed optical visor slit with a thin cold violet-white hairline across the lower brow and short thick '
                'shrouded twin PD emitters in the upper forward bay.')),
    'doom': dict(
        name='Corona arc', rules='data.js doom: lance, 1 shot, 40 damage, range 5, every other turn (cd 2)',
        lore='Lore 7.5: "the Corona arc lands one heavy blow every other turn". Battle effect: little crawling arcs gather on the '
             'emitter, then a re-striking arc of lightning. Crest (7.8): an eclipsed sun, a black disc with a thin ring.',
        design=('EW-1 recessed eclipsed-sun aperture inside a smooth beveled circular cowling and tapered housing with flush '
                'capacitor ribs (no protruding wire horns): a deep dark throat holding a matte-black shade disc ringed by a '
                'segmented cold violet-white corona and central emitter lens. Turreted Zenith mounts the same recessed disc '
                'and segmented corona inside a low faired teardrop hood instead of a post.')),
    'nlance': dict(
        name='Null lance', rules='data.js nlance (issue 784, R256): the flare\'s one forward gun, a gauss kind (half of armour '
                                  'ignored), heavier and longer reaching than a null cannon, F arc only; its numbers are issue 784\'s',
        lore='Lore 7.5: "Null weapons ignore half of armour". The glass cannon (Ryan, Nov 15: "built around one larger gun and that\'s '
             'the center of the ring"). Battle effect: the null cannon\'s, from one big muzzle.',
        design=('EW-1 fixed spinal rail-aperture seated at the flare ring heart: a heavy smooth machined circular housing with '
                'flush shrouded capacitor ribs and stepped accelerator bands, ending in a deep recessed dark bore holding a '
                'matte-black shade disc ringed by a segmented cold violet-white corona and central glowing lens.')),
}


def _ringloft(rings, cap=True):
    """a closed loft through 3D cross-section rings (lists of points, all the same count), capped at both ends"""
    V, F = [], []
    n = len(rings[0])
    for r in rings:
        V += [tuple(q) for q in r]
    for j in range(len(rings) - 1):
        for i in range(n):
            a, b = j * n + i, j * n + (i + 1) % n
            F.append((a, b, b + n, a + n))
    if cap:
        F.append(tuple(range(n))[::-1]); o = (len(rings) - 1) * n; F.append(tuple(range(o, o + n)))
    return V, F


def _teardrop_hood(rx_fore, rx_aft, ry, z_base, height, z_tail=None, nose_flat=0.14, tail_taper=0.42,
                   n=32, k=10, crown_exp=0.46, aft_drop=0.26, x_off=0.0):
    """EW-1 sculpted C1-faired teardrop carapace hood (closed manifold solid).
    Full muscular shoulders over the bearing ring, smooth rounded nose for the embrasure mouth, sleek tapering aft tail
    with a chamfered underside sweep (z_tail) so 360-degree traverse clears curved decks and canted hoops."""
    zt = z_base if z_tail is None else z_tail
    rings = []
    # First ring tucks inward above the bearing plate (clean chamfered undercut clearing curved deck camber like E11 F1
    # and canted hoops like E15 TS while solidly overlapping the inner bearing ring).
    us = [0.0, 0.13] + [0.13 + 0.80 * j / (k - 2) for j in range(1, k - 1)] + [1.0]
    for idx_u, u in enumerate(us):
        if idx_u == 0:
            sc = 0.78
            z_curve = 0.0
        elif idx_u == len(us) - 1:
            sc = 0.02
            z_curve = 1.0
        else:
            t_u = max(0.0, (u - 0.10) / 0.90)
            sc = max(0.08, (1.0 - t_u ** 1.85) ** crown_exp)
            z_curve = math.sin(u * math.pi * 0.5) ** 0.84
        ring = []
        for i in range(n):
            a = 2.0 * math.pi * i / n
            c, sn = math.cos(a), math.sin(a)
            if c >= 0.0:
                rx = rx_fore * (1.0 - nose_flat * (c ** 3))
                y_mul = 1.0
                zb = z_base
                h_loc = height
            else:
                ac = -c
                rx = rx_aft
                y_mul = 1.0 - tail_taper * (ac ** 1.45)
                zb = z_base + (zt - z_base) * (ac ** 1.40)
                h_loc = height * (1.0 - aft_drop * (ac ** 1.25))
            x = x_off + rx * sc * c
            y = ry * y_mul * sc * sn
            z = zb + (h_loc - (zb - z_base)) * z_curve
            ring.append((x, y, z))
        rings.append(ring)
    return _ringloft(rings, cap=True)


def _cheek_rib(rx_fore, rx_aft, ry, z_lo, z_hi, side, x_off=0.0, tail_taper=0.42, proud=0.018, depth=0.04, n=12):
    """A flush curved capacitor rib hugging one flank of a teardrop hood (follows the hood's taper instead of sticking out)."""
    rings = []
    a0 = math.radians(62.0 if side > 0 else -148.0)
    a1 = math.radians(148.0 if side > 0 else -62.0)
    for i in range(n + 1):
        a = a0 + (a1 - a0) * i / n
        c, sn = math.cos(a), math.sin(a)
        if c >= 0.0:
            x0, y0 = x_off + rx_fore * c, ry * sn
        else:
            ac = -c
            x0, y0 = x_off + rx_aft * c, ry * (1.0 - tail_taper * (ac ** 1.45)) * sn
        # Taper thickness smoothly to zero at rib ends
        end_fade = math.sin(math.pi * i / n) ** 0.55
        nx, ny = c, sn
        nl = math.hypot(nx, ny) or 1.0
        nx, ny = nx / nl, ny / nl
        po = proud * (0.35 + 0.65 * end_fade)
        rings.append([
            (x0 - nx * depth, y0 - ny * depth, z_lo),
            (x0 + nx * po, y0 + ny * po, z_lo + (z_hi - z_lo) * 0.14),
            (x0 + nx * po, y0 + ny * po, z_hi - (z_hi - z_lo) * 0.14),
            (x0 - nx * depth, y0 - ny * depth, z_hi),
        ])
    return _ringloft(rings, cap=True)


def _curved_strip(rx, ry, z_lo, z_hi, x_off=0.0, half_deg=60.0, thick=0.015, tilt=0.0, n=24):
    """A closed curved 3D ribbon spanning -half_deg..+half_deg around +X (for recessed visor channels, corona hairlines,
    and curved 5-slit embrasure lips), bedded cleanly into its host surface with real thickness."""
    rings = []
    for i in range(n + 1):
        a = math.radians(-half_deg + 2.0 * half_deg * i / n)
        c, sn = math.cos(a), math.sin(a)
        nx, ny = c / max(rx, 1e-6), sn / max(ry, 1e-6)
        nl = math.hypot(nx, ny) or 1.0
        nx, ny = nx / nl, ny / nl
        bx, by = x_off + rx * c, ry * sn
        tx, ty = bx - nx * (tilt * (z_hi - z_lo)), by - ny * (tilt * (z_hi - z_lo))
        rings.append([
            (bx - nx * thick * 1.4, by - ny * thick * 1.4, z_lo),
            (bx + nx * thick, by + ny * thick, z_lo),
            (tx + nx * thick, ty + ny * thick, z_hi),
            (tx - nx * thick * 1.4, ty - ny * thick * 1.4, z_hi),
        ])
    return _ringloft(rings, cap=True)


def _brow_arch(x_base, y_rad, z_center, z_rad, thick=0.009, depth=0.04, sweep_back=0.14,
               a_lo=-114.0, a_hi=114.0, n=28):
    """EW-1 razor arched brow line framing the front embrasure of a teardrop hood.
    Sweeps across Y-Z in a crisp horseshoe arch (angle 0 = top crown, +-90 = cheeks), curving aft along -X toward the cheeks
    so it hugs the curved nose of the teardrop carapace with back faces bedded inside the hood."""
    rings = []
    for i in range(n + 1):
        a = math.radians(a_lo + (a_hi - a_lo) * i / n)
        ca, sa = math.cos(a), math.sin(a)   # ca = up (+Z), sa = side (+Y)
        y0 = y_rad * sa
        z0 = z_center + z_rad * ca
        x0 = x_base - sweep_back * (sa * sa)
        ny, nz = sa, ca
        ri = -thick * 0.45
        ro = thick * 0.70
        rings.append([
            (x0 - depth, y0 + ny * ri, z0 + nz * ri),
            (x0 + thick * 0.55, y0 + ny * ri, z0 + nz * ri),
            (x0 + thick * 0.55, y0 + ny * ro, z0 + nz * ro),
            (x0 - depth, y0 + ny * ro, z0 + nz * ro),
        ])
    return _ringloft(rings, cap=True)


def _collar(x, r_in, r_out, w, n=20):
    """a banded collar round the X axis at station x: a smooth machined band with chamfered lips"""
    return revolve([(x - w / 2, r_in), (x - w / 2, r_out * 0.92), (x - w * 0.22, r_out), (x + w * 0.22, r_out),
                    (x + w / 2, r_out * 0.92), (x + w / 2, r_in)], n, closed=True)


def _turntable(p, s, rr, z_top=0.06, sides=32):
    """Fixed hidden bearing ring every Eclipse EW-1 turret rotates on: a flush chamfered base collar sunk into the hull band
    plus a slightly recessed inner bearing drum so the turning hood wraps cleanly over it with zero skin twist or fringe."""
    p.add('plate', 'mount', 'shade2', _zrev([(-0.10 * s, rr * 1.04), (0.0, rr * 1.04), (0.026 * s, rr * 0.95),
                                             (0.026 * s, 0.001)], sides, cap0=True))
    p.add('ring', 'mount', 'gunv', _zrev([(0.012 * s, rr * 0.74), (z_top * s, rr * 0.70), (z_top * s, 0.001)], sides))


def _shrouded_rail_unit(p, idx, T, x_breech, x_end, hw, hh, dual=False):
    """EW-1 short thick shrouded twin magnetic rail block (replaces spindly thin rail rods).
    Builds a heavy chamfered armor shroud, thick upper and lower magnetic rails around a dark recessed accelerator slot,
    two stepped machined collars, and distinct chamfered steel twin-rail muzzle tips with open dark magnetic gaps."""
    L = x_end - x_breech
    x_sh = x_breech + L * 0.62
    ch = min(hw, hh) * 0.28
    # Heavy outer armor shroud enclosing breech and mid-section
    p.add('shroud%d' % idx, 'body', 'shade2', moved(block(x_breech, x_sh, hw, hh, ch, taper=0.93, ztaper=0.93), T))
    # Flush dorsal spine rib along the shroud top
    p.add('shroud_rib%d' % idx, 'body', 'violet', moved(block(x_breech + L * 0.06, x_sh - L * 0.04, hw * 0.36, hh * 0.16,
                                                              ch * 0.35, zo=hh * 0.92, taper=0.88, ztaper=0.85), T))
    # Recessed dark magnetic core recessed well behind the muzzle tips so the open rail-pair gap reads crisply
    p.add('bore%d' % idx, 'body', 'dark', moved(block(x_sh - L * 0.10, x_end - L * 0.08, hw * 0.56, hh * 0.36,
                                                      ch * 0.2), T))
    # Thick upper and lower magnetic rail bars extending all the way to the muzzle with distinct steel muzzle tips
    y_offs = (-hw * 0.48, hw * 0.48) if dual else (0.0,)
    r_hw = hw * (0.40 if dual else 0.76)
    r_hh = hh * 0.36
    mw = max(L * 0.13, hh * 0.65)
    for yi, yo in enumerate(y_offs):
        for sz in (1, -1):
            zo = sz * hh * 0.56
            p.add('rail%d_%d%d' % (idx, yi, sz > 0), 'body', 'gunv',
                  moved(block(x_breech + L * 0.14, x_end - mw * 0.85, r_hw, r_hh, r_hh * 0.34,
                              yo=yo, zo=zo, taper=0.95, ztaper=0.95), T))
            # Chamfered steel muzzle tip per rail bar (matches EW-1 panel 1 paired square-chamfered twin muzzles)
            p.add('muzzle%d_%d%d' % (idx, yi, sz > 0), 'body', 'steel',
                  moved(block(x_end - mw, x_end, r_hw * 1.06, r_hh * 1.06, r_hh * 0.38,
                              yo=yo, zo=zo, taper=0.90, ztaper=0.90), T))
            # Recessed dark rail-end aperture inside each muzzle tip
            p.add('muzzle_gap%d_%d%d' % (idx, yi, sz > 0), 'body', 'dark',
                  moved(block(x_end - mw * 0.35, x_end + 0.0025 * L, r_hw * 0.52, r_hh * 0.46, 0.0,
                              yo=yo, zo=zo), T))
    # Two stepped machined accelerator collars wrapping the shrouded block
    for j, (frac, k_rad) in enumerate(((0.32, 1.11), (0.60, 1.06))):
        xc = x_breech + L * frac
        cw = max(L * 0.095, hh * 0.52)
        p.add('collar%d_%d' % (idx, j), 'body', 'violet' if j == 0 else 'gunv',
              moved(block(xc - cw * 0.5, xc + cw * 0.5, hw * k_rad, hh * k_rad, ch * 1.1), T))


def _eclipse_aperture(p, x_face, r_outer, r_disc, depth, role='body', prefix='', mat_outer='shade2',
                      mat_lip='mauve', seg_corona=8, n=32, M=None):
    """EW-1 recessed eclipsed-sun aperture: smooth beveled circular cowling, deep matte-black throat, prominent matte-black
    shade disc ringed by a razor-crisp 8-segment cold violet-white corona separated by dark machined septa, and a subtle
    recessed central lens (where the muzzle sits). Returns the local X of the central lens tip."""
    x_back = x_face - depth
    x_disc = x_face - depth * 0.58
    x_lens = x_disc + depth * 0.08
    # Keep the matte-black shade disc wide and dark, with a razor-thin segmented corona ring around its rim (EW-1 panel 3)
    r_c0 = r_disc * 1.02
    r_c1 = r_disc * 1.105
    r_throat = r_disc * 1.16

    def put(name, mat, vf):
        p.add(prefix + name, role, mat, moved(vf, M) if M is not None else vf)

    # Outer beveled circular cowling with deep dark inner wall
    put('emitter', mat_outer, revolve([
        (x_back - depth * 0.14, r_outer * 0.96),
        (x_face - depth * 0.22, r_outer * 1.03),
        (x_face - depth * 0.06, r_outer * 0.99),
        (x_face, r_outer * 0.90),
        (x_face, r_throat * 1.03),
        (x_face - depth * 0.14, r_throat),
        (x_back, r_throat * 0.96),
        (x_back - depth * 0.14, r_throat * 0.60),
    ], n, closed=True))
    # Chamfered inner bezel lip ring (gives clean two-tone violet/mauve separation at the aperture mouth)
    put('emitter_lip', mat_lip, revolve([
        (x_face - depth * 0.14, r_outer * 0.93),
        (x_face - depth * 0.02, r_outer * 0.96),
        (x_face + depth * 0.02, r_outer * 0.88),
        (x_face + depth * 0.02, r_throat * 1.01),
        (x_face - depth * 0.10, r_throat * 1.01),
    ], n, closed=True))
    # Deep matte-black throat floor
    put('throat', 'dark', revolve([
        (x_back - depth * 0.04, 0.001),
        (x_back - depth * 0.04, r_throat * 0.99),
        (x_face - depth * 0.16, r_throat * 0.99),
        (x_face - depth * 0.16, r_throat * 0.94),
        (x_disc - depth * 0.06, r_throat * 0.94),
        (x_disc - depth * 0.06, 0.001),
    ], n, closed=True))
    # Prominent matte-black eclipsed sun shade disc seated inside the corona ring
    put('shade', 'dark', revolve([
        (x_disc - depth * 0.10, r_disc * 0.99),
        (x_disc + depth * 0.04, r_disc * 0.99),
        (x_disc + depth * 0.11, r_disc * 0.92),
        (x_disc + depth * 0.12, 0.001),
    ], n, cap0=True))
    # Thin razor-crisp segmented cold violet-white corona ring (8 clean arc segments around the matte-black shade disc)
    xc0, xc1 = x_disc - depth * 0.05, x_face - depth * 0.24
    gap_deg = 8.5
    step_deg = 360.0 / seg_corona
    for k in range(seg_corona):
        a0 = k * step_deg + gap_deg * 0.5
        a1 = (k + 1) * step_deg - gap_deg * 0.5
        seg_rings = []
        for j in range(7):
            ang = math.radians(a0 + (a1 - a0) * j / 6)
            ca, sa = math.cos(ang), math.sin(ang)
            seg_rings.append([
                (xc0, r_c0 * ca, r_c0 * sa),
                (xc0, r_c1 * ca, r_c1 * sa),
                (xc1, r_c1 * ca, r_c1 * sa),
                (xc1, r_c0 * ca, r_c0 * sa),
            ])
        put('corona%d' % k, 'corona', _ringloft(seg_rings, cap=True))
        # Machined dark septum divider nestled cleanly between corona segments
        am = math.radians(k * step_deg)
        cm, sm = math.cos(am), math.sin(am)
        sep_w = r_disc * 0.045
        sep_r0, sep_r1 = r_disc * 0.96, r_throat * 1.005
        sep_rings = []
        for ds in (-sep_w, sep_w):
            tx, ty = -sm * ds, cm * ds
            sep_rings.append([
                (xc0 - depth * 0.04, sep_r0 * cm + tx, sep_r0 * sm + ty),
                (xc0 - depth * 0.04, sep_r1 * cm + tx, sep_r1 * sm + ty),
                (xc1 + depth * 0.03, sep_r1 * cm + tx, sep_r1 * sm + ty),
                (xc1 + depth * 0.03, sep_r0 * cm + tx, sep_r0 * sm + ty),
            ])
        put('septum%d' % k, 'gunv', _ringloft(sep_rings, cap=True))
    # Subtle recessed central emitter lens (hardpoint origin on the mesh, keeps shade disc dominant)
    put('lens', 'lens', revolve([
        (x_disc + depth * 0.05, r_disc * 0.13),
        (x_lens + depth * 0.04, r_disc * 0.10),
        (x_lens + depth * 0.07, 0.001),
    ], 18, cap0=True))
    return x_lens + depth * 0.07


def _fit_radius(p, exclude=('shroud', 'rail', 'bore', 'emitter', 'collar', 'muzzle')):
    """Actual max horizontal (XY) radius of a turret's housing/hood/blister/plate from the bearing axis."""
    # Note: exclude uses startswith name-prefix matches, so housing pieces must not start with barrel prefixes.
    r = 0.0
    for c in p.comps:
        if any(c['name'].startswith(pre) for pre in exclude):
            continue
        for v in c['verts']:
            d = math.hypot(v.x, v.y)
            if d > r:
                r = d
    return r


def _null_cannon(p, barrels, cal, blen, s, pitch, variant):
    """EW-1 Null cannon (data.js gauss): low C1-faired teardrop carapace hood (~half the old height) on a hidden circular
    bearing ring, razor cold violet-white arched brow line over a recessed dark embrasure mouth, flush curved cheek
    capacitor ribs, and short thick shrouded twin magnetic rail blocks. Zero upright sail, zero thin rods."""
    rr = 0.36 * s
    _turntable(p, s, rr, z_top=0.062)
    zc = 0.20 * s
    p_rad = math.radians(max(0.0, pitch))
    sp, cp = math.sin(p_rad), math.cos(p_rad)
    if barrels == 1:
        hw = max(cal * 1.15, 0.098 * s)
        hh = max(cal * 0.86, 0.074 * s)
        gap = 0.0
    else:
        hw = max(cal * 0.74, 0.058 * s)
        hh = max(cal * 0.74, 0.058 * s)
        gap = max(cal * 2.55, hw * 2.65)
    # Size recessed embrasure and brow height to rest pitch so elevated rail blocks + dorsal ribs stay cleanly inside
    x_em_front = 0.30 * s
    x_tr = 0.12 * s
    dx_em = x_em_front - x_tr
    em_hw = max(0.18 * s, cal * (1.85 if barrels == 1 else 2.55), (0.5 * (barrels - 1) * gap + hw * 1.15) if barrels > 1 else hw * 1.35)
    em_z_hi = max(zc + 0.105 * s, zc + cal * 1.08, zc + dx_em * sp + (1.12 * hh) / cp + 0.014 * s)
    em_z_lo = min(zc - 0.105 * s, zc - cal * 1.08, zc - (1.05 * hh) / cp - 0.010 * s)
    em_zc = 0.5 * (em_z_lo + em_z_hi)
    em_hh = 0.5 * (em_z_hi - em_z_lo)
    # Main sculpted teardrop carapace hood: sleek sweeping aft tail, total crown height ~0.42 * s (less than half of old 0.97 * s)
    z_base = 0.036 * s
    hood_h = max(0.38 * s, (em_z_hi + 0.060 * s) - z_base)
    p.add('hood', 'body', 'shade2', _teardrop_hood(
        rx_fore=0.36 * s, rx_aft=0.58 * s, ry=0.37 * s,
        z_base=z_base, height=hood_h, z_tail=0.11 * s,
        nose_flat=0.18, tail_taper=0.46, n=32, k=10, crown_exp=0.46, aft_drop=0.28, x_off=-0.02 * s))
    # Low integrated dusk-violet dorsal carapace ridge blended tightly along the teardrop crown (no muffin-top cap)
    p.add('housing_crown', 'body', 'violet', _teardrop_hood(
        rx_fore=0.30 * s, rx_aft=0.50 * s, ry=0.24 * s,
        z_base=z_base + 0.15 * s, height=max(0.245 * s, hood_h - 0.135 * s), z_tail=z_base + 0.16 * s,
        nose_flat=0.20, tail_taper=0.55, n=28, k=8, crown_exp=0.54, aft_drop=0.32, x_off=-0.04 * s))
    # Flush curved capacitor cheek ribs hugging both teardrop flanks (zero protruding square boxes)
    for sgn in (1, -1):
        p.add('capacitor%d' % (sgn > 0), 'body', 'gunv', _cheek_rib(
            rx_fore=0.35 * s, rx_aft=0.56 * s, ry=0.36 * s,
            z_lo=0.11 * s, z_hi=0.195 * s, side=sgn, x_off=-0.02 * s,
            tail_taper=0.46, proud=0.016 * s, depth=0.045 * s, n=12))
    # Recessed dark front embrasure cavity (the twin rail blocks emerge cleanly from inside this dark throat)
    p.add('embrasure', 'body', 'dark', block(0.06 * s, x_em_front, em_hw, em_hh, em_hh * 0.36, zo=em_zc, taper=0.92, ztaper=0.92))
    # Crisp razor cold violet-white horseshoe brow line framing the teardrop hood mouth (signature EW-1 read)
    p.add('corona', 'body', 'corona', _brow_arch(
        x_base=0.295 * s, y_rad=min(0.305 * s, em_hw + 0.032 * s), z_center=em_zc + 0.012 * s,
        z_rad=min(0.185 * s, em_hh + 0.034 * s), thick=0.009 * s, depth=0.055 * s, sweep_back=0.125 * s,
        a_lo=-114.0, a_hi=114.0, n=28))
    # Elevating shrouded twin-rail weapon blocks (short, thick, muscular; never long thin rods)
    trunnion = Vector((x_tr, 0.0, zc))
    E = Matrix.Translation(trunnion) @ Matrix.Rotation(-math.radians(pitch), 4, 'Y')
    L_out = min(blen * 0.48, 0.80 * s)
    x_breech = -0.06 * s
    x_end = 0.16 * s + L_out
    muzzles = []
    if barrels == 1:
        # Single-mount heavy twin-channel shrouded rail block (E15 TP/TS: matches EW-1 panel 1 2x2 twin-rail assembly)
        _shrouded_rail_unit(p, 0, E, x_breech, x_end, hw, hh, dual=True)
        muzzles.append(P(E @ Vector((x_end, 0.0, 0.0))))
    else:
        for i in range(barrels):
            off = (i - (barrels - 1) / 2.0) * gap
            T = E @ Matrix.Translation((0.0, off, 0.0))
            _shrouded_rail_unit(p, i, T, x_breech, x_end, hw, hh, dual=False)
            muzzles.append(P(E @ Vector((x_end, off, 0.0))))
    return trunnion, muzzles, x_end, _fit_radius(p)


def _shredder(p, barrels, cal, blen, s, pitch, variant):
    """EW-1 Null shredder (data.js flak): wide low teardrop dome-blister molded into the hull band with a curved 5-slit
    recessed mouth, razor violet-white brow line, and five short thick collared flak emitters (no upright sail, no needles)."""
    rr = 0.34 * s
    _turntable(p, s, rr, z_top=0.058)
    z_base = 0.034 * s
    n_em = max(barrels, 5)
    L_em = min(blen * 0.27, 0.34 * s)
    r_bar = max(cal * 0.50, 0.035 * s)
    p_rad = math.radians(max(0.0, pitch))
    sp, cp = math.sin(p_rad), math.cos(p_rad)
    # Curved 5-slit mouth sized vertically to emitter radius, rest pitch, and curved-shell slant
    zc = 0.172 * s
    tilt = 0.20
    mouth_hh = max(0.054 * s, r_bar / cp + 0.062 * s * sp + 0.014 * s)
    z_lo = zc - mouth_hh
    z_hi = zc + mouth_hh
    blister_h = max(0.31 * s, (z_hi + 0.095 * s) - z_base)
    # Wide low teardrop dome-blister: crown height ~0.34-0.37 * s (less than half of old 0.75 * s)
    p.add('blister', 'body', 'shade2', _teardrop_hood(
        rx_fore=0.39 * s, rx_aft=0.52 * s, ry=0.44 * s,
        z_base=z_base, height=blister_h, z_tail=0.095 * s,
        nose_flat=0.10, tail_taper=0.38, n=32, k=10, crown_exp=0.50, aft_drop=0.24, x_off=-0.02 * s))
    # Subtle flush-blended crown seam band (dusk violet value step without a bulbous cap)
    p.add('housing_cap', 'body', 'violet', _teardrop_hood(
        rx_fore=0.33 * s, rx_aft=0.45 * s, ry=0.36 * s,
        z_base=z_base + 0.13 * s, height=max(0.19 * s, blister_h - 0.12 * s), z_tail=z_base + 0.14 * s,
        nose_flat=0.12, tail_taper=0.44, n=28, k=8, crown_exp=0.54, aft_drop=0.26, x_off=-0.04 * s))
    # Space 5 parallel forward-aimed emitters evenly in Y across the curved mouth ellipse, with 4 parallel septa at their Y midpoints
    x_off = -0.02 * s
    rx_m = 0.352 * s
    ry_m = 0.392 * s
    rx_mid = rx_m - tilt * mouth_hh
    ry_mid = ry_m - tilt * mouth_hh
    y_step = max(0.140 * s, 2.0 * (r_bar * 1.18 + 0.009 * s + 0.008 * s))
    y_max = 0.5 * (n_em - 1) * y_step
    ang_edge = math.degrees(math.asin(min(0.95, (y_max + r_bar + 0.008 * s) / max(ry_mid, 1e-6))))
    half_deg = max(58.0, ang_edge + 3.0)
    p.add('mouth', 'body', 'dark', _curved_strip(
        rx=rx_m, ry=ry_m, z_lo=z_lo, z_hi=z_hi,
        x_off=x_off, half_deg=half_deg, thick=0.022 * s, tilt=tilt, n=32))
    # Razor thin cold violet-white brow line aligned cleanly along the upper lip of the 5-slit mouth
    brow_in = tilt * (z_hi - z_lo)
    p.add('corona', 'body', 'corona', _curved_strip(
        rx=rx_m - brow_in, ry=ry_m - brow_in, z_lo=z_hi, z_hi=z_hi + 0.010 * s,
        x_off=x_off, half_deg=half_deg - 2.0, thick=0.011 * s, tilt=tilt, n=32))
    # Four machined vertical septa aligned along +X at the Y midpoints between adjacent parallel emitters
    sep_hw = 0.009 * s
    for k in range(n_em - 1):
        sy = (k - (n_em - 2) / 2.0) * y_step
        ang = math.asin(max(-0.98, min(0.98, sy / max(ry_mid, 1e-6))))
        sx = x_off + rx_mid * math.cos(ang)
        M_sep = Matrix.Translation((sx, sy, zc))
        p.add('mouth_septum%d' % k, 'body', 'gunv',
              moved(block(-0.036 * s, 0.016 * s, sep_hw, mouth_hh + 0.002 * s, 0.003 * s), M_sep))
    # Five short thick collared flak emitters aimed along the pitched mount aim R_pitch @ (1, 0, 0),
    # each passing cleanly through its own slit centre p_mouth (matches kit.py/contract.py single mount aim)
    trunnion = Vector((0.08 * s, 0.0, zc))
    R_pitch = Matrix.Rotation(-p_rad, 3, 'Y')
    d_fwd = (R_pitch @ Vector((1.0, 0.0, 0.0))).normalized()
    L_in = 0.14 * s
    L_out = max(0.18 * s, L_em - 0.10 * s)
    muzzles = []
    for i in range(n_em):
        ey = (i - (n_em - 1) / 2.0) * y_step
        ang = math.asin(max(-0.98, min(0.98, ey / max(ry_mid, 1e-6))))
        p_mouth = Vector((x_off + rx_mid * math.cos(ang), ey, zc))
        root = p_mouth - d_fwd * L_in
        tip = p_mouth + d_fwd * L_out
        p.add('emitter%d' % i, 'body', 'gunv', rod(root, tip - d_fwd * (L_out * 0.18), r_bar, 12, r_bar * 0.90))
        c_pos = p_mouth + d_fwd * (L_out * 0.48)
        p.add('collar%d' % i, 'body', 'violet',
              moved(_collar(0.0, r_bar * 0.80, r_bar * 1.18, r_bar * 0.85, 12), frame(c_pos, d_fwd, Vector((0, 0, 1)))))
        m_pos = tip - d_fwd * (r_bar * 0.55)
        p.add('muzzle%d' % i, 'body', 'steel',
              moved(_collar(0.0, r_bar * 0.60, r_bar * 1.12, r_bar * 1.05, 12), frame(m_pos, d_fwd, Vector((0, 0, 1)))))
        muzzles.append(P(tip))
    reach = max(m[1].x for m in muzzles) - trunnion.x
    return trunnion, muzzles, reach, _fit_radius(p)


def _spire(p, barrels, cal, blen, s, pitch, variant):
    """EW-1 Null spire (data.js gsentry): wide low teardrop dome-blister hugging the deck (no flagpole mast, no thin wire
    needles), with a dark recessed optical visor slit and razor violet-white hairline across the lower brow, plus short thick
    shrouded twin PD emitters in the upper forward embrasure."""
    rr = 0.34 * s
    _turntable(p, s, rr, z_top=0.056)
    z_base = 0.032 * s
    zc = 0.212 * s
    n_em = max(barrels, 2)
    r_bar = max(cal * 0.54, 0.032 * s)
    gap = max(cal * 2.4, r_bar * 3.0)
    p_rad = math.radians(max(0.0, pitch))
    sp, cp = math.sin(p_rad), math.cos(p_rad)
    # Keep trunnion close to the embrasure exit and size the embrasure vertically to rest pitch so emitters never clip the hood
    x_tr = 0.20 * s
    x_em_front = 0.30 * s
    dx_em = x_em_front - x_tr
    em_z_hi = zc + max(r_bar * 1.38, dx_em * sp + r_bar / cp + 0.014 * s)
    em_z_lo = zc - max(r_bar * 1.38, 0.06 * s * sp + r_bar / cp + 0.010 * s)
    em_zc = 0.5 * (em_z_lo + em_z_hi)
    em_hh = 0.5 * (em_z_hi - em_z_lo)
    blister_h = max(0.305 * s, (em_z_hi + 0.065 * s) - z_base)
    # Wide low teardrop dome-blister: crown height ~0.34-0.36 * s (down from 1.32 * s flagpole mast!)
    p.add('blister', 'body', 'shade2', _teardrop_hood(
        rx_fore=0.39 * s, rx_aft=0.52 * s, ry=0.42 * s,
        z_base=z_base, height=blister_h, z_tail=0.09 * s,
        nose_flat=0.10, tail_taper=0.40, n=32, k=10, crown_exp=0.50, aft_drop=0.22, x_off=-0.02 * s))
    # Subtle flush-blended upper carapace panel (matches EW-1 panel 4 smooth dome seam)
    p.add('housing_cap', 'body', 'violet', _teardrop_hood(
        rx_fore=0.33 * s, rx_aft=0.44 * s, ry=0.34 * s,
        z_base=z_base + 0.13 * s, height=max(0.185 * s, blister_h - 0.12 * s), z_tail=z_base + 0.14 * s,
        nose_flat=0.12, tail_taper=0.46, n=28, k=8, crown_exp=0.54, aft_drop=0.24, x_off=-0.04 * s))
    # Dark recessed optical visor slit curving across the lower forward brow (kept cleanly below the upper embrasure)
    vis_hi = min(0.138 * s, em_z_lo - 0.008 * s)
    vis_lo = vis_hi - 0.046 * s
    vis_mid = 0.5 * (vis_lo + vis_hi)
    p.add('visor', 'body', 'dark', _curved_strip(
        rx=0.365 * s, ry=0.392 * s, z_lo=vis_lo, z_hi=vis_hi,
        x_off=-0.02 * s, half_deg=56.0, thick=0.016 * s, tilt=0.26, n=26))
    # Razor-thin cold violet-white optical hairline nestled inside the dark visor slit
    p.add('corona', 'body', 'corona', _curved_strip(
        rx=0.367 * s, ry=0.394 * s, z_lo=vis_mid - 0.004 * s, z_hi=vis_mid + 0.004 * s,
        x_off=-0.02 * s, half_deg=48.0, thick=0.010 * s, tilt=0.26, n=26))
    # Recessed dark upper embrasure bay for the short stout twin PD emitters
    p.add('embrasure', 'body', 'dark', block(0.06 * s, x_em_front, gap * 0.68 + r_bar, em_hh, min(em_hh * 0.35, r_bar * 0.45), zo=em_zc))
    trunnion = Vector((x_tr, 0.0, zc))
    E = Matrix.Translation(trunnion) @ Matrix.Rotation(-math.radians(pitch), 4, 'Y')
    L_em = min(blen * 0.44, 0.48 * s)
    x_root = -0.14 * s
    x_tip = 0.04 * s + L_em
    muzzles = []
    for i in range(n_em):
        off = (i - (n_em - 1) / 2.0) * gap
        T = E @ Matrix.Translation((0.0, off, 0.0))
        # Short stout collared PD emitter (precision stepped collar, honed steel muzzle lip; never wire needles)
        p.add('emitter%d' % i, 'body', 'gunv', moved(rod((x_root, 0.0, 0.0), (x_tip - r_bar * 0.8, 0.0, 0.0), r_bar, 14, r_bar * 0.90), T))
        p.add('collar%d_0' % i, 'body', 'shade2', moved(_collar(0.11 * s + L_em * 0.16, r_bar * 0.80, r_bar * 1.28, r_bar * 1.45, 14), T))
        p.add('collar%d_1' % i, 'body', 'violet', moved(_collar(0.11 * s + L_em * 0.56, r_bar * 0.80, r_bar * 1.20, r_bar * 0.95, 14), T))
        p.add('muzzle%d' % i, 'body', 'steel', moved(_collar(x_tip - r_bar * 0.55, r_bar * 0.60, r_bar * 1.12, r_bar * 1.15, 14), T))
        muzzles.append(P(E @ Vector((x_tip, off, 0.0))))
    return trunnion, muzzles, x_tip, _fit_radius(p)


GUN_BUILDERS = {'gauss': ('nullcannon', _null_cannon), 'flak': ('shredder', _shredder), 'gsentry': ('spire', _spire)}


def gun(barrels=2, cal=0.12, blen=2.0, size=1.0, mount='turret', pitch=0.0, variant=0, seg=6, weapon='gauss'):
    """an Eclipse weapon mount, built from the weapon it carries (data.js id: gauss, flak, gsentry; WEAPONS says how each
    works). Origin on the hull surface at the mount centre, local +Z the mount normal, +X the rest aim; gauss and gsentry
    firing groups elevate by pitch about the trunnion, while flak (_shredder) elevates each emitter by pitch about its own
    slit centre along the shared mount aim (fit.trunnion stays the turret pivot/reach reference). Fixed pieces (the bearing
    foot) are 'mount'; everything that turns is 'turn' (R219)."""
    assert mount == 'turret', 'Eclipse guns are turrets (the corona arc is the spinal mount)'
    typ, fn = GUN_BUILDERS[weapon]
    p = Part('gun')
    p.type = typ
    trunnion, muzzles, reach, radius = fn(p, barrels, cal, blen, size, pitch, variant)
    for c in p.comps:
        if c['role'] == 'body':
            c['role'] = 'turn'
    E = Matrix.Rotation(-math.radians(pitch), 3, 'Y')
    p.fit = dict(pivot=P((0, 0, trunnion.z)), trunnion=P(trunnion), muzzles=muzzles, reach=reach + trunnion.x,
                 aim=D(E @ Vector((1, 0, 0))), up=D((0, 0, 1)), mount=mount, radius=radius)
    return p


# ---------------------------------------------------------------------------------------------------- the null lance
def _null_lance(length, r=0.36, seg=24, depth=None, sink=0.32):
    """EW-1 Null lance (data.js nlance, issue 784; E14 flare): heavy machined circular spinal housing seated at the upright
    ring heart, with flush shrouded capacitor ribs, stepped accelerator bands, and a deep recessed matte-black shade disc
    ringed by a segmented cold violet-white corona and central glowing lens (no thin external wire rails)."""
    p = Part('spinal')
    p.type = 'nullcannon'   # weapon_match FITS 'nlance': a null cannon on a fixed mount
    L = float(length)
    dp = depth or min(L * 0.42, r * 1.15)
    sn = max(24, seg)
    ph = math.pi / sn
    rb = r * 0.68
    # Stepped circular seat rings sunk cleanly into the gun heart (outer radius stays inside the octagonal heart's
    # flats so E14's W1..W4 flank core ports clear L1 cleanly)
    p.add('ring0', 'mount', 'shade2', revolve([(-sink, r * 0.96), (-sink, r * 1.16), (0.04, r * 1.16), (0.10, r * 1.12),
                                               (0.10, r * 0.96)], sn, closed=True, phase=ph))
    p.add('ring1', 'mount', 'violet', revolve([(0.08, r * 0.96), (0.08, r * 1.14), (0.20, r * 1.14), (0.26, r * 1.10),
                                               (0.26, r * 0.96)], sn, closed=True, phase=ph))
    # Smooth machined main barrel housing tapering cleanly into the recessed EW-1 aperture
    p.add('housing', 'body', 'shade2', revolve([
        (0.06, r * 1.08), (0.28, r * 1.08), (0.42, r * 1.00), (L - dp * 0.85, r * 0.98),
        (L - dp * 0.85, r * 0.55), (0.06, r * 0.55),
    ], sn, closed=True, phase=ph))
    # Stepped dusk-violet mid sleeve
    xl0, xl1 = 0.36, max(0.48, L - dp * 0.92)
    if xl1 > xl0 + 0.08:
        p.add('shroud_sleeve', 'body', 'violet', revolve([
            (xl0, r * 0.97), (xl0 + 0.04, r * 1.05), (xl1 - 0.04, r * 1.05), (xl1, r * 0.97),
        ], sn, closed=True, phase=ph))
    # Four heavy flush shrouded capacitor ribs bedded along the diagonal axes (replaces skinny hovering rails + yokes)
    rib_hw = max(r * 0.17, 0.06)
    rib_hh = max(r * 0.14, 0.05)
    for k in range(4):
        ang = math.pi / 4.0 + k * math.pi / 2.0
        M_rib = Matrix.Rotation(ang, 4, 'X') @ Matrix.Translation((0.0, r * 0.96, 0.0))
        p.add('capacitor%d' % k, 'body', 'gunv',
              moved(block(0.22, L - dp * 0.25, rib_hh, rib_hw, rib_hh * 0.32, taper=0.88, ztaper=0.90), M_rib))
    # Two flush stepped accelerator collars around the lance barrel
    for j, frac in enumerate((0.40, 0.68)):
        xc = 0.22 + (L - dp * 0.35 - 0.22) * frac
        p.add('collar%d' % j, 'body', 'gunv' if j == 0 else 'steel',
              _collar(xc, r * 0.95, r * (1.12 - 0.04 * j), max(r * 0.18, 0.08), sn))
    # Recessed matte-black shade disc ringed by razor segmented cold violet-white corona + central lens
    xlens = _eclipse_aperture(p, x_face=L, r_outer=r * 1.06, r_disc=rb * 0.88, depth=dp,
                              role='body', mat_outer='shade2', mat_lip='steel', seg_corona=8, n=32)
    # Steel muzzle ring lip for SUBPARTS['nullcannon'] ('muzzle')
    p.add('muzzle', 'body', 'steel', revolve([
        (L - 0.10, r * 0.98), (L - 0.10, r * 1.09), (L - 0.02, r * 1.11), (L, r * 1.04), (L, r * 0.96),
    ], sn, closed=True, phase=ph))
    p.fit = dict(muzzles=[P((xlens, 0, 0))], pivot=P((L - 0.05, 0, 0)), trunnion=P((L - 0.05, 0, 0)), reach=0.04,
                 lane_from=P((L + 0.02, 0, 0)), aim=D((1, 0, 0)), up=D((0, 0, 1)), mount='spinal', radius=r * 1.12, bore=rb)
    return p


# ---------------------------------------------------------------------------------------------------- the corona arc projector
def spinal(length, r=0.55, collar_r=None, collar_len=None, block_len=None, block_r=None, seg=24, kind='arc'):
    """EW-1 Corona arc (data.js doom, slot F) and Null lance (kind='lance').
    Origin at the root on the hull's front face, +X forward. Smooth machined breech collars sunk into the hull (preserving
    E11/E12/E15 object and K.seat contracts), a sleek tapered body with six flush chamfered capacitor ribs, and a thick
    beveled circular cowling holding a recessed matte-black shade disc ringed by an 8-segment cold violet-white corona and
    central glowing lens (zero protruding wire electrode horns)."""
    if kind == 'lance':
        return _null_lance(length, r, max(24, seg))
    p = Part('spinal')
    p.type = 'corona_arc'
    cr = collar_r or r * 1.6
    cl = collar_len or length * 0.4
    bl = block_len or length * 0.22
    brr = block_r or r * 1.3
    sn = max(24, seg)
    ph = math.pi / sn
    # Sunken stepped breech collars (mount role): keep mauve/violet/shade2 & flush breech0/1 panels for E11/E12/E15 contracts
    xs = [-0.6, cl * 0.3, cl * 0.62, cl]
    rs = [cr, cr * 0.92, cr * 0.84]
    for i in range(3):
        a, b = xs[i], xs[i + 1]
        p.add('breech%d' % i, 'mount', 'mauve' if i == 0 else ('shade2' if i == 1 else 'violet'),
              revolve([(a, rs[i] * 0.68), (a, rs[i]), (b - 0.06, rs[i]), (b - 0.01, rs[i] * 0.93),
                       (b - 0.01, rs[i] * 0.68)], sn, closed=True, phase=ph))
        p.add('breechgap%d' % i, 'mount', 'dark',
              revolve([(b - 0.03, rs[i] * 0.72), (b + 0.03, rs[i] * 0.72)], sn, cap0=True, cap1=True, phase=ph))
        if i < 2:
            # Sunken mount panel tags preserve E11/E15 K.seat declarations; solid thickness prevents coplanar fringe
            panels(p, 'breech%d' % i, 'mount', ('mauve', 'violet', 'shade2'), a + 0.06, b - 0.10, rs[i],
                   8, math.pi / 8, seed=3 + i, solid=0.014)
    # Sleek smooth machined body cowling from breech collar to aperture head (no boxy octagon segments)
    x0, x1 = cl - 0.02, length - bl * 0.85
    p.add('housing', 'body', 'violet', revolve([
        (x0, r * 1.02), (x0 + (x1 - x0) * 0.35, r * 1.00), (x1, r * 0.96),
        (x1, r * 0.56), (x0, r * 0.56),
    ], sn, closed=True, phase=ph))
    # Flush outer sleeve band (shade2) + subtle mauve rear collar (keeps A1_body_mauve & A1_body_violet for E11/E12)
    xm0 = x0 + (x1 - x0) * 0.18
    xm1 = x0 + (x1 - x0) * 0.82
    if xm1 > xm0 + 0.04:
        p.add('housing_band', 'body', 'shade2', revolve([
            (xm0, r * 0.98), (xm0 + 0.03, r * 1.04), (xm1 - 0.03, r * 1.04), (xm1, r * 0.98),
        ], sn, closed=True, phase=ph))
    # Six flush chamfered dark-gunmetal capacitor ribs bedded solidly into the body profile (zero loose conduits or discs)
    rib_h = max(r * 0.14, 0.024)
    rib_w = max(r * 0.16, 0.028)
    for k in range(6):
        ang = k * math.pi / 3.0 + math.pi / 6.0
        M_rib = Matrix.Rotation(ang, 4, 'X') @ Matrix.Translation((0.0, r * 0.96, 0.0))
        p.add('capacitor%d' % k, 'body', 'gunv',
              moved(block(x0 + 0.04, x1 + bl * 0.12, rib_h, rib_w, rib_h * 0.35, taper=0.88, ztaper=0.90), M_rib))
    # EW-1 recessed eclipsed-sun aperture head: prominent matte-black shade disc ringed by a razor 8-segment corona
    depth = max(bl * 0.85, brr * 0.65)
    xlens = _eclipse_aperture(p, x_face=length, r_outer=brr * 1.04, r_disc=brr * 0.72, depth=depth,
                              role='body', mat_outer='shade2', mat_lip='mauve', seg_corona=8, n=32)
    p.fit = dict(muzzles=[P((xlens, 0, 0))], pivot=P((length - 0.05, 0, 0)), trunnion=P((length - 0.05, 0, 0)),
                 reach=0.08, lane_from=P((length + 0.02, 0, 0)),
                 aim=D((1, 0, 0)), up=D((0, 0, 1)), mount='spinal', radius=brr * 1.08, bore=brr * 0.82)
    return p


# ---------------------------------------------------------------------------------------------------- the core
def _uv_sphere(r, nu=16, nv=10):
    V = [(0, 0, -r)]
    for j in range(1, nv):
        ph = -math.pi / 2 + math.pi * j / nv
        for i in range(nu):
            th = 2 * math.pi * i / nu
            V.append((r * math.cos(ph) * math.cos(th), r * math.cos(ph) * math.sin(th), r * math.sin(ph)))
    V.append((0, 0, r))
    F = []
    for i in range(nu):
        F.append((0, 1 + (i + 1) % nu, 1 + i))
    for j in range(nv - 2):
        for i in range(nu):
            a = 1 + j * nu + i; b = 1 + j * nu + (i + 1) % nu
            F.append((a, b, b + nu, a + nu))
    top = len(V) - 1; o = 1 + (nv - 2) * nu
    for i in range(nu):
        F.append((top, o + i, o + (i + 1) % nu))
    return V, F


def _torus(R, rs, axis, n=32, m=6):
    """a ring of square-ish section (m sides) radius R about the given local axis ('X' or 'Z')"""
    V, F = [], []
    for i in range(n):
        a = 2 * math.pi * i / n
        for j in range(m):
            b = 2 * math.pi * j / m + math.pi / m
            rr = R + rs * math.cos(b); h = rs * math.sin(b)
            if axis == 'X':
                V.append((h, rr * math.cos(a), rr * math.sin(a)))
            else:
                V.append((rr * math.cos(a), rr * math.sin(a), h))
    for i in range(n):
        for j in range(m):
            a = i * m + j; b = i * m + (j + 1) % m; c = ((i + 1) % n) * m + (j + 1) % m; d = ((i + 1) % n) * m + j
            F.append((a, b, c, d))
    return V, F


def reactor_core(r):
    """E12's R289 core: a faceted reactor behind ordered shade petals, with narrow viewing slots.
    The existing hubs and gimbals keep the spine connection. Three plate courses close over the
    reactor; recessed cooling bands and bright seam rings show through the slots. Other cores
    keep core_cage(). Colours and emission come from the unchanged Eclipse paint stack.
    """
    p = Part('core'); p.type = 'reactor_core'
    hr = r * 0.42
    profile = [(-.62 * r, .32 * r), (-.38 * r, .65 * r), (0, .74 * r),
               (.38 * r, .65 * r), (.62 * r, .32 * r)]
    vertices, faces = revolve(profile, 16, cap0=True, cap1=True, phase=math.pi / 16)
    thermal_faces = []
    for face in faces:
        if len(face) != 4:
            thermal_faces.append(face)
            continue
        centre = sum((Vector(vertices[i]) for i in face), Vector()) / 4
        ci = len(vertices); vertices.append(tuple(centre))
        thermal_faces.extend((face[i], face[(i + 1) % 4], ci) for i in range(4))
    # Each flat facet has its own centre vertex. The stack reads this topology to bake cool
    # facet centres and hot seams, without adding a colour or changing any other ship's glow.
    p.add('reactor_facet', 'reactor', 'ecore', (vertices, thermal_faces))
    for sign in (-1, 1):
        # Keep the inner collar seated on the narrow spine without relying on
        # the old raised hull plates to bridge the gap to the hub.
        seat = r * .16
        prof = [(sign * r * .55, hr * 1.25), (sign * r * 1.12, hr * 1.25),
                (sign * r * 1.12, seat), (sign * r * .55, hr * .8)]
        p.add('hub%d' % (sign > 0), 'mount', 'mauve', revolve(prof if sign > 0 else prof[::-1], 8, closed=True, phase=math.pi / 8))
    p.add('gimbal0', 'body', 'gunv', _torus(r * .96, r * .07, 'X', 36, 6))
    p.add('gimbal1', 'body', 'gunv', _torus(r * .9, r * .06, 'Z', 36, 6))

    # Concentric cooling bands interrupt the light; their narrow outer seams catch the hot glow.
    for j, (x, radius) in enumerate(((-.29, .671), (0, .747), (.29, .671))):
        p.add('cooling%d_vent' % j, 'body', 'gunv', moved(_torus(r * radius, r * .025, 'X', 32, 6), Matrix.Translation((r * x, 0, 0))))
        p.add('cooling%d_seam' % j, 'body', 'corona', moved(_torus(r * (radius + .012), r * .009, 'X', 32, 6), Matrix.Translation((r * (x + .027), 0, 0))))

    def shell(phi, angle):
        return Vector((r * .88 * math.sin(phi), r * .88 * math.cos(phi) * math.cos(angle),
                       r * .88 * math.cos(phi) * math.sin(angle)))

    # Eight identical petals, three aligned bevelled panels each, with a real gap between petals.
    # Opening width is a visual tuning value; the report measures the visible reactor at both cameras.
    half_width = math.radians(15)
    for k in range(8):
        a = k * math.pi / 4
        for j, (lo, hi) in enumerate(((-60, -21), (-19, 19), (21, 60))):
            ph0, ph1 = math.radians(lo), math.radians(hi)
            base = [shell(ph0, a - half_width), shell(ph0, a + half_width),
                    shell(ph1, a + half_width), shell(ph1, a - half_width)]
            normal = Vector((math.sin((ph0 + ph1) / 2), math.cos((ph0 + ph1) / 2) * math.cos(a),
                             math.cos((ph0 + ph1) / 2) * math.sin(a)))
            slab, _ = plate_slab(base, normal, r * .035, rivets=False)
            p.add('petal%d_%d_armour' % (k, j), 'body', ('shade2', 'violet', 'shade2')[j], slab)
        # The outer load rail joins the plates to the hub and leaves the viewing slot clear.
        pts = [shell(math.radians(t), a) + Vector((0, math.cos(a), math.sin(a))) * r * .055
               for t in (-65, -40, 0, 40, 65)]
        for j, (u, v) in enumerate(zip(pts, pts[1:])):
            p.add('petal%d_%d_bar' % (k, j), 'body', 'gunv', rod(u, v, r * .025, 6))
    p.fit = dict(centre=P((0, 0, 0)), radius=r)
    return p


def core_cage(r, hub_r=None, seg=24):
    """the trapped light core: a bright sphere (the Eclipse's last light) caged by two gimbal rings (one about the spine,
    one round the equator), four meridian bars and two hub collars where the spine enters. Origin at the centre, +X along
    the spine. The hubs are the mount (they seat on the spine ends)."""
    p = Part('core')
    hr = hub_r or r * 0.42
    p.add('sphere', 'body', 'ecore', _uv_sphere(r * 0.74, 20, 12))
    for sgn in (1, -1):
        prof = [(sgn * r * 0.55, hr * 1.25), (sgn * r * 1.12, hr * 1.25), (sgn * r * 1.12, hr * 0.8), (sgn * r * 0.55, hr * 0.8)]
        p.add('hub%d' % (sgn > 0), 'mount', 'mauve', revolve(prof if sgn > 0 else prof[::-1], 8, closed=True, phase=math.pi / 8))
    p.add('gimbal0', 'body', 'gunv', _torus(r * 0.96, r * 0.07, 'X', 36, 6))
    p.add('gimbal1', 'body', 'gunv', _torus(r * 0.9, r * 0.06, 'Z', 36, 6))
    for k in range(4):
        a = k * math.pi / 2
        pts = []
        for i in range(9):
            t = -math.pi / 2 + math.pi * i / 8
            x = r * 0.86 * math.sin(t); rr = r * 0.86 * math.cos(t)
            rr = max(rr, hr * 1.1)
            pts.append(Vector((x * 1.08, rr * math.cos(a), rr * math.sin(a))))
        for j, (u, v) in enumerate(zip(pts, pts[1:])):
            p.add('bar%d_%d' % (k, j), 'body', 'steel', rod(u, v, r * 0.045, 6))
    p.fit = dict(centre=P((0, 0, 0)), radius=r)
    return p


# ---------------------------------------------------------------------------------------------------- struts
def strut(a, b, w=0.22, r=0.035, up=(0, 0, 1), machined=False):
    """a built truss between two points (world or local): two rails a width w apart, a zigzag web, end lugs. All mount
    (it is structure joining two hull masses)."""
    p = Part('strut')
    a, b = Vector(a), Vector(b)
    d = (b - a); L = d.length; d.normalize()
    u = Vector(up); u = (u - d * u.dot(d)); u = u.normalized() if u.length > 1e-6 else d.orthogonal().normalized()

    def rail(q0, q1):
        if not machined:
            return rod(q0, q1, r, 6)
        axis = q1 - q0
        length = axis.length
        # The swaged ends stay within the old rail radius and seat under its lugs.
        neck = min(.10, length * .22)
        profile = [(0, r), (neck * .55, r), (neck, r * .78),
                   (length - neck, r * .78), (length - neck * .55, r), (length, r)]
        return moved(revolve(profile, 8, cap0=True, cap1=True), frame(q0, axis, axis.orthogonal()))

    rails = [(a + u * w / 2, b + u * w / 2), (a - u * w / 2, b - u * w / 2)]
    for i, (q0, q1) in enumerate(rails):
        p.add('rail%d' % i, 'mount', 'gunv', rail(q0 + d * 0.05, q1 - d * 0.05))
    n = max(2, int(L / (w * 1.2)))
    for i in range(n):
        t0 = 0.06 + 0.88 * i / n; t1 = 0.06 + 0.88 * (i + 1) / n
        s0 = 1 if i % 2 == 0 else -1
        q0 = a + d * (L * t0) + u * (s0 * w / 2); q1 = a + d * (L * t1) - u * (s0 * w / 2)
        p.add('web%d' % i, 'mount', 'steel', rod(q0, q1, r * 0.6, 5))
    side = d.cross(u).normalized()
    for j, q in enumerate((a, b)):
        M = frame(q, d, u)
        p.add('lug%d' % j, 'mount', 'mauve', moved(block(-0.12 if j else -0.05, 0.05 if j else 0.12, w * 0.9, w * 0.5, w * 0.12), M))
    p.fit = dict(a=P(a), b=P(b))
    return p


# ---------------------------------------------------------------------------------------------------- surface parts
def corewin(r, depth=0.12, bars=3):
    """a hexagonal armoured port onto the core's light: a raised hex rim, glowing glass set back, bars across it.
    Origin on the surface, local +Z out."""
    p = Part('corewin')
    p.add('rim', 'mount', 'gunv', _zrev([(-0.04, r * 1.25), (depth, r * 1.25), (depth, r * 1.0), (-0.04, r * 1.0)], 6, closed=True))
    p.add('glass', 'body', 'ecore', _zrev([(depth * 0.3, r * 1.0), (depth * 0.3, 0.001)], 6))
    for i in range(bars):
        y = (i - (bars - 1) / 2) * r * 0.55
        p.add('bar%d' % i, 'body', 'steel', block(-r * 0.95, r * 0.95, 0.025, 0.025, 0, yo=y, zo=depth * 0.75))
    return p


def hatch(w, h, round_=False, wheel=False):
    """an octagonal hatch (local +Z out): a raised rim, a door set proud with a seam, two hinge knuckles"""
    p = Part('hatch')
    r = w / 2
    p.add('rim', 'mount', 'gunv', _zrev([(-0.03, r * 1.2), (0.06, r * 1.2), (0.06, r * 1.02), (-0.03, r * 1.02)], 8, closed=True, phase=math.pi / 8))
    p.add('seam', 'body', 'dark', _zrev([(0.0, r * 1.02), (0.0, r * 0.97)], 8, phase=math.pi / 8))
    p.add('door', 'body', 'violet', _zrev([(0.01, r * 0.96), (0.05, r * 0.96), (0.07, r * 0.8), (0.07, 0.001)], 8, phase=math.pi / 8))
    p.add('doorplate', 'body', 'mauve', block(-r * 0.5, r * 0.5, r * 0.12, r * 0.6, 0.0, zo=0.0))
    p.comps[-1]['verts'] = [Vector((v.x, v.y, 0.075 + 0.02 * (v.z > 0))) for v in p.comps[-1]['verts']]
    for s in (1, -1):
        p.add('hinge%d' % (s > 0), 'body', 'gunv', rod((-r * 0.9, s * r * 0.45, 0.06), (-r * 0.9, s * r * 0.15, 0.06), 0.04, 6))
    return p


def hatchbox(w, l, h, fins=0):
    """a shade-generator housing on the deck: a chamfered frame block, an inset lid under a smaller stacked plate, side
    ribs. Origin on the deck, +X forward."""
    p = Part('hatchbox')
    p.add('frame', 'mount', 'mauve', block(-l / 2, l / 2, w / 2, h / 2, h * 0.35, zo=h / 2 - 0.05, taper=0.88, ztaper=0.85))
    p.add('lid', 'body', 'violet', block(-l * 0.36, l * 0.3, w * 0.36, 0.035, 0.03, zo=h * 0.93))
    p.add('lid2', 'body', 'mauve', block(-l * 0.26, l * 0.18, w * 0.24, 0.03, 0.02, zo=h * 0.99))
    p.add('lidseam', 'body', 'dark', block(-l * 0.38, l * 0.32, w * 0.38, 0.015, 0.02, zo=h * 0.9))
    for i in range(3):
        x = -l * 0.32 + l * 0.32 * i
        for s in (1, -1):
            p.add('rib%d%d' % (i, s > 0), 'body', 'gunv', block(x - 0.035, x + 0.035, 0.03, h * 0.32, 0.0, yo=s * (w / 2 + 0.0), zo=h * 0.48))
    return p


def vent(w, h, slats=5, depth=0.1):
    """a heat slot panel (local +Z out): a frame and slanted slats over a dark recess"""
    p = Part('vent')
    fr = 0.05
    p.add('back', 'mount', 'dark', block(-0.03, 0.01, w / 2, h / 2, 0))
    for (yo, zo, hw, hh) in ((0, h / 2 - fr / 2, w / 2, fr / 2), (0, -h / 2 + fr / 2, w / 2, fr / 2), (w / 2 - fr / 2, 0, fr / 2, h / 2), (-w / 2 + fr / 2, 0, fr / 2, h / 2)):
        p.add('frame', 'mount', 'gunv', block(-0.02, depth, hw, hh, 0, yo=yo, zo=zo))
    for i in range(slats):
        z = -h / 2 + fr + (h - 2 * fr) * (i + 0.5) / slats
        dz = (h - 2 * fr) / slats * 0.3
        p.add('slat%d' % i, 'body', 'violet', prism([(depth * 0.2, [(w / 2 - fr, z - 0.015), (-w / 2 + fr, z - 0.015), (-w / 2 + fr, z + 0.015), (w / 2 - fr, z + 0.015)]),
                                                     (depth * 0.8, [(w / 2 - fr, z + dz - 0.015), (-w / 2 + fr, z + dz - 0.015), (-w / 2 + fr, z + dz + 0.015), (w / 2 - fr, z + dz + 0.015)])]))
    for c in p.comps:
        c['verts'] = [Vector((-v.z, v.y, v.x)) for v in c['verts']]
    return p


def lamp(r=0.08, hood=True):
    """a corona strip light (local +Z out): a low housing with a thin bar lens of violet-white light"""
    p = Part('lamp')
    p.add('housing', 'mount', 'gunv', block(-r * 2.2, r * 2.2, r * 0.9, r * 0.35, r * 0.15, zo=r * 0.2))
    p.comps[-1]['verts'] = [Vector((v.x, v.y, v.z)) for v in p.comps[-1]['verts']]
    p.add('lens', 'body', 'corona', block(-r * 1.8, r * 1.8, r * 0.3, r * 0.12, 0.0, zo=r * 0.62))
    return p


def thruster(r=0.3, nozzles=3):
    """an attitude thruster (local +Z out): a chamfered block with a row of slot nozzles"""
    p = Part('thruster')
    p.add('block', 'mount', 'gunv', block(-r, r, r * 0.6, r * 0.35, r * 0.15, zo=r * 0.2))
    for i in range(nozzles):
        y = (i - (nozzles - 1) / 2) * r * 0.55
        p.add('nozzle%d' % i, 'body', 'dark', block(-r * 0.18, r * 0.18, r * 0.2, r * 0.08, 0.0, yo=y, zo=r * 0.58))
    for c in p.comps:
        c['verts'] = [Vector((v.y, v.x, v.z)) for v in c['verts']]
    p.fit = dict(out=D((0, 0, 1)))
    return p


def plate_slab(bot, nrm, t, bevel=0.35, rivets=True, lift=0.0, rr=0.03):
    """one Eclipse armour plate on a hull face: bot = four corners on the surface (world), nrm = outward normal. A
    machine-cut slab of thickness t with a deep chamfer on its top edges (bevel, a fraction of t) and two flush square
    fasteners on its long axis (not rivets: the Starwrights' plate is cut and clamped). lift tilts one corner up (a plate
    lifting away, used sparingly). Returns (verts, faces) for the slab and the fasteners."""
    bot = [Vector(q) for q in bot]; nrm = Vector(nrm)
    mid = sum(bot, Vector()) / 4
    top = []
    for i, q in enumerate(bot):
        sh = (mid - q).normalized() * min(t * (1 + bevel * 2), (mid - q).length * 0.35)
        top.append(q + nrm * (t + (lift if i == 2 else 0.0)) + sh)
    base = [q - nrm * 0.02 for q in bot]
    V = [tuple(q) for q in base + top]
    F = [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]
    RV, RF = [], []
    if rivets:
        # the plate's long axis from both pairs of opposite edges, so it does not depend on which corner comes first: a mirrored
        # twin lists its corners in the other order, and on a tapered plate one edge alone put its fasteners elsewhere (issue
        # 783); a near tie goes to the axis that runs more along the ship, the same choice on both sides
        e0 = ((top[1] - top[0]) + (top[2] - top[3])) / 2; e1 = ((top[3] - top[0]) + (top[2] - top[1])) / 2
        if abs(e0.length - e1.length) > 0.02 * max(e0.length, e1.length):
            ax = e0 if e0.length > e1.length else e1
        else:
            ax = e0 if abs(e0.x) >= abs(e1.x) else e1
        c0 = mid + nrm * t
        for sgn in (1, -1):
            c = c0 + ax * 0.3 * sgn
            u = ax.normalized() * rr; w = nrm.cross(u).normalized() * rr
            q = [c - u - w, c + u - w, c + u + w, c - u + w]
            o = len(RV)
            RV += [tuple(x) for x in q] + [tuple(x + nrm * rr * 0.5) for x in q]
            RF += [tuple(o + i for i in f) for f in F]
    return (V, F), (RV, RF)


# ---------------------------------------------------------------------------------------------------- machined bands
def lay_panels(K, name, rings, faces, inv, **_legacy):
    """Register the bands on their skin. Do not lay flush cards over the cuts."""
    from eclipse.machining import Band
    from geom import loft_surface

    faces = tuple(faces)
    n = len(rings[0])
    # Some sheets passed every second or third ring to the old inlay
    # builder. Cut the actual loft faces, not those coarser overlay spans.
    skin = K.coll.objects.get(name)
    if skin is None:
        # Older sheets gave the inlay a different name from the loft.
        skin = K.coll.objects[K.code + '_hull']
        points = skin.data.vertices
        if len(points) != len(rings) * n or (points[0].co - Vector(rings[0][0])).length > 1e-5:
            raise ValueError(f'{name}: no matching skin for the band register')
    vertices = skin.data.vertices
    if len(vertices) > len(rings) * n and len(vertices) % n == 0:
        rings = [[vertices[i + j].co for j in range(n)] for i in range(0, len(vertices), n)]
    centres = [sum(map(Vector, ring), Vector()) / n for ring in rings]
    stations = [0.]
    for a, b in zip(centres, centres[1:]):
        stations.append(stations[-1] + (b - a).length)
    bands = getattr(K, '_eclipse_bands', {})
    K._eclipse_bands = bands
    entries = bands[skin.name] = {}
    profile = skin.get('eclipse_band_bezel')
    sweep = bool(skin.get('eclipse_band_sweep', False))
    rows = [(i, j, (a, b, c, d), span, width)
            for i, j, (a, b, c, d), _, span, width in loft_surface(rings, faces)
            if min(span, width) >= .05]
    strip_w = {}
    for _, j, _, _, width in rows:
        strip_w[j] = max(strip_w.get(j, 0.), width)
    for i, j, (a, b, c, d), _, _ in rows:
        direction = ((d + c) - (a + b)).normalized()
        # Every registered band takes continuous Gatehouse courses across its real loft quad.
        face = i * n + j
        entries[face] = Band(direction, (a + b) / 2, stations[i], (a, b, c, d),
                             profile[1] if profile is not None and face == profile[0] else None,
                             strip_w[j], sweep=sweep)
    if inv:
        for iid in ([inv] if isinstance(inv, str) else inv):
            K.built.append(dict(id=name + '_panels', kind='plate', inv=[iid], shaped=True, detailed=bool(entries),
                                subs=['band', 'etching']))
    return len(entries)


def finish_surfaces(K, *, audit=None):
    """Cut the machined register before unwrap, paint, LOD and damage export."""
    from eclipse.machining import machine

    if getattr(K, 'own_surface_finish', False):
        # E15 already cuts its own courses, etches and port recesses into the skin.
        return

    bands = getattr(K, '_eclipse_bands', {})
    for ob in K.coll.objects:
        if ob.type != 'MESH' or not ob.data.materials or ob.get('inside'):
            continue
        if ob.get('part_kind') == 'engine':
            continue
        service = ob.get('part_kind') == 'core' or '_frame_' in ob.name
        machine(ob, K.length, bands.get(ob.name, {}), service=service, audit=audit)
