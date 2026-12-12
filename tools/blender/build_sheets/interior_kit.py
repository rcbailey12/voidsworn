# Interior Kit V2 (issue 1743, R416 Layer 3; RULEBOOK 5.4). Runs inside Blender, from Kit.finish(), after the hull, the parts and
# every inside the sheet placed are built.
#
# V2 keeps the sheet's room envelopes. Kit 3 replaces them with open chambers and structural members.
# This pass adds the modeled interior around the sheet's spaces,
# read from what the sheet built, so every sheet upgrades on its next build without a line changed:
#   rooms by kind     core/ecore reactor vessel with containment rings, cooling headers and core slits; engroom turbine drums,
#                     flanges, manifolds and stern feeds; magazine tube racks in retaining frames; hrack/machinery equipment rack
#                     rows and conduit risers; hangar gantry rails, roof truss ribs and wall ribs; every other kind (bridge, hcorr,
#                     crew, darkdeck, archive, hold, gallery) ribbed bays with consoles, archive stacks or crates along the walls;
#   decks             longitudinal and transverse under-deck girders and edge flanges, following the deck's own footprint;
#   bulkheads         a hull-hugging collar, two stanchions, a cross beam and a framed pass-through arch on both faces;
#   the Chorus        vascular ridges and sac lobes on organs, glands, guts and vats; knobbed bone cross-struts between hoops;
#                     fibrous ridges along each septum (no metal anywhere: factions.md, the Chorus Never list);
#   the Eclipse       trusses, never ribs (factions.md, the Eclipse Never list): its bays take truss braces and archive stacks.
# The Glasswrights' insides are modeled in their own kit (tools/blender/kits/ithar/hull.py insides(): prism nodes on the frames,
# collared lens rings on the light cores). Kit 3 adds vaulted optical galleries inside the fitted rooms.
#
# A piece furnishing a room is dropped whole unless it lies inside the room's own box (the sheet placed the room; what is inside
# it is hidden wherever the room is). Every other piece (girders under a deck, a bulkhead's frame, Chorus ridges, lobes and
# struts) is dropped whole when any of its points sits outside the hull or closer to the hull's skin than MARGIN (R99,
# surface_check.py: no room pixel seen from outside; issue 1291: a room reaching the skin shows through it). Long pieces are cut into short segments, so the game's death cut
# tears them with the plating (R226, fx/test/death_seam_check.gd; a long sliver face sends a liner to the wrong piece).
# Last, every inside object gets box-projected UVs at one texel density (TILE of the ship's length per tile), which the faction's
# shared interior trim maps (tools/blender/kits/shared/interior_trim.py) tile over at paint (stage 5), and each is marked
# interior_kit = 2 (the export records it; check_export.py holds a V2 export to its trim maps).
import math, os, random
import bpy
import bmesh
from mathutils import Vector
from mathutils.bvhtree import BVHTree

VERSION = 2
TILE = 0.055          # one trim tile spans this fraction of the ship's length (21-unit H10: 1.16 units)
MARGIN = 0.006        # of the ship's length: the closest a point added outside a room may sit to the hull's skin
SEG = 0.03            # of the ship's length: the longest segment of a long piece (death seam tearing)
CHORUS_ORGANS = ('organ', 'gut', 'gland', 'brood', 'vat', 'ganglion')
THIN_KINDS = ('hemerg',)   # light strips the sheet builds as rooms: nothing to furnish
# Open bays are opt-in by ship. Future machine or optical kits supply their
# own layout; an unlisted faction never inherits Sunward crew spaces.
OPEN_BAYS = {('voidsworn', 'voidsworn_S10'): 'VIGIL'}

# Issue 3156. Kit names differ from the game ids for Eclipse and Ashfall.
# Use the existing trim zones so paint and export see the same roles as V2.
BAY_PROFILES = {
    'hegemony': dict(panel='deck', frame='frame', hardware='machinery', lamp='hemerg', core_lens='core',
                     plate=0.032, rib=0.047, hatch_width=0.57, hatch_height=0.76,
                     risers=(-0.35, 0.35), cable_count=2),
    'hullbreakers': dict(panel='deck', frame='frame', hardware='machinery', lamp='core', core_lens='core',
                         plate=0.048, rib=0.072, hatch_width=0.50, hatch_height=0.69,
                         risers=(-0.29, 0.29), cable_count=3),
    'eclipse': dict(panel='darkdeck', frame='frame', hardware='machinery', lamp='ecore', core_lens='ecore'),
    'ithar': dict(panel='gw_in_frame', frame='gw_in_frame', hardware='gw_in_amber',
                  lamp='gw_in_violet', core_lens='gw_in_amber'),
}


class Mesh:
    """verts and faces of one added object, with a smooth flag per face"""
    def __init__(self):
        self.V = []; self.F = []; self.S = []

    def add(self, V, F, smooth=False):
        o = len(self.V); self.V += [tuple(v) for v in V]; self.F += [tuple(i + o for i in f) for f in F]; self.S += [smooth] * len(F)

    def extend(self, other):
        o = len(self.V); self.V += other.V; self.F += [tuple(i + o for i in f) for f in other.F]; self.S += other.S


# ------------------------------------------------------------------------------------------------------------ primitives
def box(c, h, seg=None):
    """an axis box at centre c with half extents h, cut into segments along its longest axis (no face longer than seg)"""
    ax = max(range(3), key=lambda i: h[i]); n = 1 if not seg else max(1, int(math.ceil(2 * h[ax] / seg)))
    o1, o2 = [i for i in range(3) if i != ax]
    corners = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
    V = []
    for k in range(n + 1):
        t = -1 + 2 * k / n
        for a, b in corners:
            p = [0, 0, 0]; p[ax] = c[ax] + t * h[ax]; p[o1] = c[o1] + a * h[o1]; p[o2] = c[o2] + b * h[o2]; V.append(p)
    F = []
    for k in range(n):
        for j in range(4):
            a, b = k * 4 + j, k * 4 + (j + 1) % 4
            F.append((a, b, b + 4, a + 4))
    F.append((3, 2, 1, 0)); F.append(tuple(n * 4 + j for j in range(4)))
    return V, F


def tube(p0, p1, r, n=8, seg=None, cap=True, r1=None):
    """a capped cylinder from p0 to p1 (r at p0, r1 at p1), cut into rings no farther apart than seg"""
    p0, p1 = Vector(p0), Vector(p1); d = p1 - p0; L = d.length
    if L < 1e-6:
        return [], []
    ax = d / L; u = ax.orthogonal().normalized(); w = ax.cross(u); r1 = r if r1 is None else r1
    m = 1 if not seg else max(1, int(math.ceil(L / seg)))
    V = []
    for k in range(m + 1):
        t = k / m; p = p0 + d * t; rr = r + (r1 - r) * t
        V += [p + (u * math.cos(2 * math.pi * i / n) + w * math.sin(2 * math.pi * i / n)) * rr for i in range(n)]
    F = [(k * n + i, k * n + (i + 1) % n, (k + 1) * n + (i + 1) % n, (k + 1) * n + i) for k in range(m) for i in range(n)]
    if cap:
        F.append(tuple(range(n))[::-1]); F.append(tuple(range(m * n, (m + 1) * n)))
    return V, F


def ring(c, axis, r, w, t, n=16):
    """a square-section ring (a containment ring, a flange, a lens collar): radius r to r + t, width w along axis"""
    c = Vector(c); ax = Vector(axis).normalized(); u = ax.orthogonal().normalized(); v = ax.cross(u)
    V = []
    for s in (-w / 2, w / 2):
        for rr in (r, r + t):
            V += [c + ax * s + (u * math.cos(2 * math.pi * i / n) + v * math.sin(2 * math.pi * i / n)) * rr for i in range(n)]
    F = []
    for i in range(n):
        j = (i + 1) % n
        F += [(n + i, n + j, 3 * n + j, 3 * n + i), (j, i, 2 * n + i, 2 * n + j), (i, j, n + j, n + i), (3 * n + i, 3 * n + j, 2 * n + j, 2 * n + i)]
    return V, F


def lump(c, radii, seed=0, nu=10, nv=6, amp=0.12):
    """a small lumpy ellipsoid (a sac lobe, a bone knob)"""
    rnd = random.Random(seed); ph = [rnd.uniform(0, 6.3) for _ in range(3)]
    V = [(c[0], c[1], c[2] - radii[2])]
    for j in range(1, nv):
        th = math.pi * j / nv - math.pi / 2
        for i in range(nu):
            a = 2 * math.pi * i / nu
            k = 1 + amp * math.sin(3 * a + ph[0]) * math.cos(2 * th + ph[1]) + amp * 0.5 * math.sin(5 * a + 2 * th + ph[2])
            V.append((c[0] + radii[0] * math.cos(th) * math.cos(a) * k, c[1] + radii[1] * math.cos(th) * math.sin(a) * k, c[2] + radii[2] * math.sin(th) * k))
    V.append((c[0], c[1], c[2] + radii[2]))
    F = [(0, 1 + (i + 1) % nu, 1 + i) for i in range(nu)]
    for j in range(nv - 2):
        for i in range(nu):
            a = 1 + j * nu + i; b = 1 + j * nu + (i + 1) % nu; F.append((a, b, b + nu, a + nu))
    top = len(V) - 1; o = 1 + (nv - 2) * nu
    F += [(o + i, o + (i + 1) % nu, top) for i in range(nu)]
    return V, F


def path_tube(pts, r, n=6):
    """a tube along a polyline (veins, ridges, fibres), capped"""
    pts = [Vector(p) for p in pts]
    V = []
    for i, p in enumerate(pts):
        d = (pts[min(i + 1, len(pts) - 1)] - pts[max(0, i - 1)]).normalized()
        q = d.cross(Vector((0, 0, 1)))
        if q.length < 0.1:
            q = d.cross(Vector((0, 1, 0)))
        q.normalize(); w = d.cross(q).normalized()
        rr = r[i] if isinstance(r, (list, tuple)) else r
        V += [p + (q * math.cos(2 * math.pi * j / n) + w * math.sin(2 * math.pi * j / n)) * rr for j in range(n)]
    F = [(i * n + j, i * n + (j + 1) % n, (i + 1) * n + (j + 1) % n, (i + 1) * n + j) for i in range(len(pts) - 1) for j in range(n)]
    F += [tuple(range(n))[::-1], tuple(range((len(pts) - 1) * n, len(pts) * n))]
    return V, F


# ------------------------------------------------------------------------------------------------------------ the pass
class Dresser:
    def __init__(self, K, faction, profile=None):
        self.K = K; self.fac = faction; self.L = K.length
        self.seg = SEG * K.length; self.margin = MARGIN * K.length
        self.kept = 0; self.dropped = 0; self.added = {}; self.why = {}; self.room_box = None
        # the Glasswrights (Ryan, Nov 23): crystal machinery, hexagonal where the others are round, and lit crystals in the
        # leaf colours (their gw_in_ glass zones) where the others have plain caps; rooms placed by kits/ithar/rooms.py
        self.glass = faction == 'ithar'
        self.nr = 6 if self.glass else 16
        self.crys = None
        self.profile = profile
        if self.glass:
            _gw_zones()
            self.optical_gallery = _glass_module('rooms').optical_gallery
        self.tree = self._outer_tree()

    def _outer_tree(self):
        """one BVH over everything that is not an inside (the hull with its shell, the plates, the parts), world space"""
        dg = bpy.context.evaluated_depsgraph_get(); V = []; F = []
        for ob in self.K.coll.all_objects:
            if ob.type != 'MESH' or ob.get('inside'):
                continue
            ev = ob.evaluated_get(dg); me = ev.to_mesh(); mw = ob.matrix_world; o = len(V)
            V += [mw @ v.co for v in me.vertices]; F += [tuple(i + o for i in p.vertices) for p in me.polygons]
            ev.to_mesh_clear()
        return BVHTree.FromPolygons(V, F) if F else None

    def inside_hull(self, p):
        """p sits inside the outer surfaces (a hit straight up, down, port and starboard) and at least MARGIN from them"""
        if self.tree is None:
            return True
        p = Vector(p)
        loc, _n, _i, d = self.tree.find_nearest(p)
        if loc is not None and d < self.margin:
            self.why['skin'] = self.why.get('skin', 0) + 1
            return False
        for dv in ((0, 0, 1), (0, 0, -1), (0, 1, 0), (0, -1, 0)):
            if self.tree.ray_cast(p, Vector(dv))[0] is None:
                self.why['open'] = self.why.get('open', 0) + 1
                return False
        return True

    def piece(self, out, VF, smooth=False):
        """add one piece to out when every point of it (and its middle) is inside the hull and off its skin; a piece built
        inside a room's own box (self.room_box) is held to that box instead: the sheet placed the room, so a piece within it is
        hidden wherever the room is (R99), and a room close under the skin keeps its furniture"""
        V, F = VF
        if not V:
            return False
        if self.room_box is not None:
            lo, hi = self.room_box; e = 1e-5
            if all(lo[i] - e <= v[i] <= hi[i] + e for v in V for i in range(3)):
                out.add(V, F, smooth); self.kept += 1; return True
            self.dropped += 1; self.why['room'] = self.why.get('room', 0) + 1
            return False
        test = list(V)
        if len(V) <= 64:
            c = Vector((sum(v[0] for v in V) / len(V), sum(v[1] for v in V) / len(V), sum(v[2] for v in V) / len(V)))
            test.append(c)
        if all(self.inside_hull(v) for v in test):
            out.add(V, F, smooth); self.kept += 1; return True
        self.dropped += 1
        return False

    def emit(self, src, out, mat):
        if not out.F:
            return None
        name = 'in_v2_%s_%s' % (src.name[3:] if src.name.startswith('in_') else src.name, mat)
        ob = self.K._obj(name, out.V, out.F, mat, inside=True)
        for p, s in zip(ob.data.polygons, out.S):
            p.use_smooth = s
        ob['grp'] = src.get('grp', 'hull'); ob['interior_kit'] = VERSION; ob['dress_of'] = src.name
        self.added[mat] = self.added.get(mat, 0) + len(out.F)
        return ob

    # ---------------------------------------------------------------------------------------------------- rooms
    def room(self, ob, kind):
        try:
            self._room(ob, kind)
        finally:
            self.room_box = None

    def open_room(self, ob, profile, habitable, kind=None):
        """Turn the sheet's solid room envelope into framed, open geometry."""
        lo, hi = bounds(ob)
        self.room_box = (lo, hi)
        d = hi - lo
        c = (hi + lo) / 2
        frames, panels, cables, lamps = Mesh(), Mesh(), Mesh(), Mesh()
        t = min(d.y, d.z) * profile['plate']
        r = min(d.y, d.z) * profile['rib']
        def member(out, at, half, seg=None):
            v, f = box(at, half, seg)
            if max(range(3), key=half.__getitem__) == 1:
                f = [face[::-1] for face in f]
            self.piece(out, (v, f))

        # Each shell member sits inside the original envelope. Stagger the
        # plate joins against the frames, and leave the room mouths open.
        bays = max(1, math.ceil(d.x / (self.seg * 1.6)))
        dx = d.x / bays
        for i in range(bays):
            x = lo.x + (i + 0.5) * dx
            reach = dx * 0.5 - min(t * 0.2, dx * 0.05)
            has_frame = i in (0, bays - 1) or i % 3 == 1
            head = lo.z + d.z * profile['hatch_height']
            if habitable:
                for z in (lo.z + t, hi.z - t):
                    member(panels, (x, c.y, z), (reach, d.y * 0.5 - t, t), self.seg)
                for side in (-1, 1):
                    y = c.y + side * (d.y * 0.5 - 2 * t)
                    # Keep the sill and lintel at inspection bays. A wound
                    # through the flank can see between them into the room.
                    if i % 3 == 1:
                        member(panels, (x, y, c.z), (reach * 0.97, t * 0.92, d.z * 0.5 - 1.8 * t), self.seg)
                    else:
                        for z in (lo.z + 3 * t, hi.z - 3 * t):
                            member(panels, (x, y, z), (reach * 0.97, t * 0.92, 1.2 * t), self.seg)
                if i % 2 == 0:
                    z = head + 0.3 * t if has_frame else hi.z - 1.72 * t
                    self.fixture(frames, lamps, (x, c.y, z), (1, 0, 0), (0, 0, -1),
                                 min(dx * 0.37, 4.5 * t), 1.65 * t, 1.05 * t)
                # Issue 2966 r10 (Neon look r9: still no lamp in any pilot frame). A replay of the pilot rows traced
                # it: 640 of the 650 lens faces survive the cut and sit inside the frame, but only one lamp's faces are
                # not hidden behind decks and walls, because the break shows the side walls, their sills and lintels
                # and the bulkhead faces, and the lamps hung under the ceilings and high on odd lintels. Every bay
                # now carries a lamp on each side wall where the cameras look in: a big sconce at mid wall on an
                # inspection bay (tilted up into the room), else one on the lintel or the sill, alternating.
                for side in (-1, 1):
                    y = c.y + side * (d.y * 0.5 - 2.92 * t)
                    if i % 3 == 1:
                        self.fixture(frames, lamps, (x, y, c.z + 0.08 * d.z), (1, 0, 0),
                                     Vector((0, -side, 0.42)).normalized(), min(dx * 0.36, 5.5 * t), 2.2 * t, 1.2 * t)
                    elif (i + (side > 0)) % 2:
                        self.fixture(frames, lamps, (x, y, hi.z - 3 * t), (1, 0, 0), (0, -side, 0),
                                     min(dx * 0.36, 5.0 * t), 1.15 * t, 1.0 * t)
                    else:
                        self.fixture(frames, lamps, (x, y, lo.z + 3 * t), (1, 0, 0),
                                     Vector((0, -side, 0.3)).normalized(), min(dx * 0.36, 5.0 * t), 1.15 * t, 1.0 * t)
            if has_frame:
                # A bulkhead has an actual hatch throat. The crosspiece and
                # two cheeks are thick enough to cast distinct shadows.
                throat = d.y * profile['hatch_width'] * 0.5
                for side in (-1, 1):
                    width = (d.y * 0.5 - throat - t) * (1.0 if habitable else 0.42)
                    y = c.y + side * (throat + width * 0.5)
                    member(frames, (x, y, (head + lo.z) * 0.5 + 1.3 * t),
                           (r, width * 0.45, (head - lo.z) * 0.5 - 0.7 * t))
                    if habitable:
                        # Issue 2966 r10: a bulkhead faces along the ship, so a break across the hull looks straight
                        # at it. A lamp on each face of each cheek, upright, at shoulder height.
                        for f in (-1, 1):
                            self.fixture(frames, lamps, (x + f * r, y, lo.z + (head - lo.z) * 0.58), (0, 0, 1), (f, 0, 0),
                                         min((head - lo.z) * 0.16, 3.4 * t), min(width * 0.16, 1.3 * t), 1.0 * t)
                member(frames, (x, c.y, (head + hi.z) * 0.5 - t),
                       (r * 0.85, d.y * 0.5 - 1.35 * t, (hi.z - head) * 0.5 - 1.2 * t))
        # Services run down the upper corners, not across the walkway. The
        # doglegs carry the loom down to its junction box at each end.
        for side in profile['risers']:
            for k in range(profile['cable_count']):
                y = c.y + side * d.y + (k - 1) * t * 1.6
                z = hi.z - (2.8 + k * 0.55) * t
                pts = [(lo.x + (i + 0.5) * dx, y, z) for i in range(bays)]
                pts = [(lo.x + dx * 0.16, y, z - 4 * t), *pts,
                       (hi.x - dx * 0.16, y, z - 4 * t)]
                self.piece(cables, path_tube(pts, t * 0.43), True)
        self.room_box = None
        # Keep Meridian's authored trim on the panels and reactor lenses.
        meridian = self.fac == 'hegemony'
        panel_zone = kind if meridian and kind != 'core' else profile['panel']
        self.emit(ob, panels, panel_zone)
        self.emit(ob, frames, profile['frame'])
        self.emit(ob, cables, profile['hardware'])
        self.emit(ob, lamps, 'core' if meridian and kind == 'core' else profile['lamp'])

    def gallery(self, ob):
        """Kit 3 service runs. Use the same envelope and segmented members as Vigil.
        The optical and electrical bays have no crew passage or human fixtures.
        """
        lo, hi = bounds(ob)
        d = hi - lo
        c = (lo + hi) / 2
        self.room_box = (lo, hi)
        frame, conduit, light = Mesh(), Mesh(), Mesh()
        bays = max(1, math.ceil(d.x / (1.6 * self.seg)))
        if self.glass:
            parts = {'frame': frame, 'hardware': conduit, 'lamp': light}
            for zone, geometry in self.optical_gallery(c, d, bays, tube):
                self.piece(parts[zone], geometry)
            self.emit_gallery(ob, frame, conduit, light)
            return
        dx = d.x / bays
        t = min(dx, d.y, d.z) * 0.045
        eclipse = self.fac == 'eclipse'
        ash = self.fac == 'hullbreakers'

        def bar(a, b, r):
            self.piece(frame, tube(a, b, r, 4, self.seg))

        for i in range(bays):
            x = lo.x + (i + 0.5) * dx
            for side in (-1, 1):
                y = c.y + side * d.y * 0.40
                if eclipse:
                    # Scissor trusses over recessed capacitor banks. Violet bus
                    # links sit between the black fins, away from the skin.
                    for sign in (-1, 1):
                        z = c.z + sign * d.z * 0.39
                        bar((x, y, c.z), (x, c.y + side * d.y * 0.25, z), 1.2*t)
                        self.piece(frame, box((x, c.y, z), (1.15*t, 0.29*d.y, t), self.seg))
                        # The bank bolts to a stepped shelf, with a return
                        # into the transverse truss behind the three cells.
                        self.piece(frame, box((x, y, z), (0.26*dx, 1.7*t, 0.76*t), self.seg))
                        bar((x, y, z), (x, c.y + side * d.y * 0.25, z), 1.15*t)
                        for j in range(3):
                            xx = x + (j - 1) * dx * 0.16
                            a = (xx, y, z)
                            b = (xx, y, c.z + sign * 0.16 * d.z)
                            self.piece(conduit, tube(a, b, 1.48*t, 8))
                            self.piece(frame, ring(Vector(a).lerp(Vector(b), 0.66), (0, 0, 1),
                                                   1.44*t, 0.7*t, 0.28*t, 8))
                            self.piece(light, tube(b, (xx, y, b[2] - sign * 0.033*d.z), 1.18*t, 8))
                elif ash:
                    # Welded X braces on alternate bays, headed fasteners at the four corners.
                    if i % 2 == 0:
                        for sign in (-1, 1):
                            bar((x - dx*0.39, y, c.z - sign*d.z*0.35),
                                (x + dx*0.39, y, c.z + sign*d.z*0.35), t)
                            for end in (-1, 1):
                                p = Vector((x + end*dx*0.39, y, c.z + sign*d.z*0.35))
                                self.piece(conduit, tube(p, p + Vector((0, -side*t, 0)), 1.32*t, 8, r1=t))
                else:
                    # Meridian's paired flush channels and web stiffeners.
                    for sign in (-1, 1):
                        z = c.z + sign * d.z * 0.34
                        self.piece(frame, box((x, y, z), (dx*0.45, t, 0.6*t), self.seg))
                    self.piece(conduit, box((x, y, c.z), (0.7*t, 0.9*t, 0.34*d.z), self.seg))

        for side in (-1, 1):
            y = c.y + side * d.y * 0.40
            if eclipse:
                for j in range(-2, 3):
                    pts = [(lo.x + (0.04 + 0.92*u)*d.x, y - side*0.06*d.y*math.sin(math.pi*u),
                            c.z + j*t*0.94 + d.z*0.044*math.sin(math.tau*u))
                           for u in (i / (6*bays) for i in range(6*bays+1))]
                    self.piece(light if j == 0 else conduit, path_tube(pts, t*0.41), True)
            else:
                z = c.z - 0.30*d.z
                a, b = (lo.x + 0.04*dx, y, z), (hi.x - 0.04*dx, y, z)
                self.piece(conduit, tube(a, b, t*(1.45 if ash else 0.8), 10, self.seg), ash)
                if ash:
                    for i in range(bays):
                        p = (lo.x + (i+0.5)*dx, y, z)
                        self.piece(frame, ring(p, (1, 0, 0), 1.42*t, t, t*0.55, 10))
        self.emit_gallery(ob, frame, conduit, light)

    def emit_gallery(self, ob, frame, conduit, light):
        self.room_box = None
        for mesh, zone in ((frame, 'frame'), (conduit, 'hardware'), (light, 'lamp')):
            made = self.emit(ob, mesh, self.profile[zone])
            if made:
                made['bay_member'] = zone

    def joint_web(self, seam):
        """Scan across the joint for a solid section. A guard or crescent
        can peel above the pressure hull, with open space on both sides.
        Fit the ties inside that section's inscribed sphere, never the gap.
        """
        along = seam['orient'] == 'long'
        if along:
            xs, zs = zip(*seam['path'])
            z = sum(zs) / len(zs)
            probes = [(min(xs) + (max(xs)-min(xs))*i/16, z) for i in range(1, 16)]
        else:
            path = sorted((y, x) for x, y in seam['path']) if seam['path'] else [(0, seam['x'])]
        best = 0
        direction = Vector((0, 1, 0))
        for ob in self.K.coll.objects:
            if ob.type != 'MESH' or ob.get('machine'):
                continue
            if not (ob.get('mass') or ob.get('rib_support') or any(m.type == 'SOLIDIFY' for m in ob.modifiers)):
                continue
            lo, hi = bounds(ob)
            if not along:
                # Paths are in plan. An outboard arc may be well past the
                # last knot, where the cut continues at the endpoint's x.
                y = (lo.y + hi.y)/2
                x = path[0][1] if y <= path[0][0] else path[-1][1]
                for (y0, x0), (y1, x1) in zip(path, path[1:]):
                    if y0 <= y < y1:
                        x = x0 + (x1-x0)*(y-y0)/(y1-y0)
                        break
                probes = [(x, lo.z + (hi.z-lo.z)*i/12) for i in range(1, 12)]
            hits = [(x, z) for x, z in probes if lo.x < x < hi.x and lo.z < z < hi.z]
            if not hits:
                continue
            tree = BVHTree.FromPolygons([ob.matrix_world @ v.co for v in ob.data.vertices],
                                        [tuple(p.vertices) for p in ob.data.polygons])
            for x, z in hits:
                p = Vector((x, lo.y - self.L, z))
                cuts = []
                while p.y < hi.y:
                    hit = tree.ray_cast(p, direction)[0]
                    if hit is None:
                        break
                    cuts.append(hit)
                    p = hit + direction * (self.L * 1e-6)
                if len(cuts) % 2:
                    continue
                for a, b in zip(cuts[::2], cuts[1::2]):
                    mid = (a+b)/2
                    radius = tree.find_nearest(mid)[3]
                    if radius > best:
                        centre, best = mid, radius
        if best < self.L*0.001:
            return
        depth = min(best*0.68, self.L*0.043)
        frame = Mesh()
        span = Vector((0, 0, depth)) if along else Vector((depth, 0, 0))
        across = direction * depth * 0.85
        for sign in (-1, 1):
            root = centre + sign*across
            frame.add(*tube(root-span, root+span, depth*0.11, 4, self.seg))
            frame.add(*tube(root-span, centre-sign*across+span, depth*0.075, 4, self.seg))
        ob = self.K._obj('in_v2_joint_web', frame.V, frame.F, self.profile['frame'], inside=True)
        ob['bay_member'] = 'truss'

    def seam_frames(self, skins):
        """Pair deep longitudinal stringers with cross ties on the break
        stations. Probe each body separately, including the Prism's twin hulls.
        A transverse gap between modules must stay open to space.
        """
        bodies = [(s.bvh, s.y0, s.z0) for s in skins]
        if not bodies:
            for ob in self.K.coll.objects:
                if ob.type != 'MESH' or not any(m.type == 'SOLIDIFY' for m in ob.modifiers):
                    continue
                lo, hi = bounds(ob)
                bodies.append((obj_tree(ob), (lo.y+hi.y)/2, (lo.z+hi.z)/2))
        for seam in self.K.inside:
            if seam.get('kind') != 'break':
                continue
            if not self.glass:
                self.joint_web(seam)
            longitudinal = seam['orient'] == 'long'
            path = seam['path'] or []
            x = sum(p[0] for p in path)/len(path) if longitudinal else seam['x']
            for tree, y, z in bodies:
                if longitudinal:
                    z = sum(p[1] for p in path)/len(path)
                centre = Vector((x, y, z))
                dirs = (Vector((0, 1, 0)), Vector((0, -1, 0)), Vector((0, 0, 1)), Vector((0, 0, -1)))
                spans = [tree.ray_cast(centre, v)[3] for v in dirs]
                if None in spans or min(spans) < 0.004*self.L:
                    continue
                frame = Mesh()
                width, height = min(spans[:2]), min(spans[2:])
                t = min(width, height)*0.054
                run = min(self.L*0.043, 1.6*height)
                if skins:
                    # Optical cores have a measured inner wall. Fit the
                    # continuous arches against that pod, including the
                    # narrow crown, instead of dropping a whole arch near
                    # the opaque outer shell. The skin gate checks it below.
                    from room_skin_check import tuck_structure
                    for side in (-1, 1):
                        for level in (-1, 1):
                            points = [(x + run*u, y + side*width*(0.46 + 0.14*u*u),
                                       z + level*height*(0.47 - 0.31*u*u))
                                      for u in (-1, -0.66, -0.33, 0, 0.33, 0.66, 1)]
                            frame.add(*path_tube(points, t, 6), True)
                    ob = self.K._obj('in_v2_vault', frame.V, frame.F, self.profile['frame'], inside=True)
                    ob['bay_member'] = 'truss'
                    tuck_structure(ob, skins, self.L)
                    continue
                for side in (-1, 1):
                    for level in (-1, 1):
                        p = centre + Vector((0, side*width*0.63, level*height*0.57))
                        a, b = p - Vector((run, 0, 0)), p + Vector((run, 0, 0))
                        self.piece(frame, tube(a, b, t, 6 if self.glass else 4, self.seg))
                        a, b = p.copy(), p.copy()
                        a.x -= run*0.72
                        b.x += run*0.72
                        b.z = z - level*height*0.57
                        self.piece(frame, tube(a, b, t*0.78, 6 if self.glass else 4, self.seg))
                if frame.F:
                    ob = self.K._obj('in_v2_seam_trusses', frame.V, frame.F, self.profile['frame'], inside=True)
                    ob['bay_member'] = 'truss'

    def fixture(self, housing, glass, centre, length_axis, facing, hx, hy, depth):
        """One iron bezel with a recessed lens. The only emissive face sits inside the opening."""
        c, u, n = map(Vector, (centre, length_axis, facing))
        v = n.cross(u)
        corners = ((-1, -1), (1, -1), (1, 1), (-1, 1))

        def loop(x, y, z):
            return [c + u * (a * x) + v * (b * y) + n * z for a, b in corners]

        verts = loop(hx, hy, 0) + loop(hx * 0.91, hy * 0.9, depth)
        verts += loop(hx * 0.76, hy * 0.62, depth) + loop(hx * 0.73, hy * 0.56, depth * 0.47)
        faces = [(3, 2, 1, 0)]
        for k in (0, 4, 8):
            for i in range(4):
                j = (i + 1) % 4
                faces.append((k + i, k + j, k + 4 + j, k + 4 + i))
        if self.fac in BAY_PROFILES:
            faces.append((12, 13, 14, 15))
        if self.piece(housing, (verts, faces)):
            # Issue 2966 r8 (Neon look r7, FIX FIRST 3): a lens set flat at the top of the recess faced only straight
            # down out of its bezel, so the battle cameras (26 and 60, looking in from above and the side) never saw it.
            # The lens is now a shallow block that stands proud of the bezel's lip: its sides show from any angle into
            # the bay, its face still points out of the fixture.
            # Issue 2966 r10: the lens fills its recess (was 0.62 by 0.46 of the bezel), so more of each lamp is light.
            lens = loop(hx * 0.71, hy * 0.53, depth * 0.47) + loop(hx * 0.71, hy * 0.53, depth * 1.22)
            sides = [(i, (i + 1) % 4, 4 + (i + 1) % 4, 4 + i) for i in range(4)]
            if self.fac in BAY_PROFILES:
                sides.append((3, 2, 1, 0))
            self.piece(glass, (lens, sides + [(4, 5, 6, 7)]))

    def _room(self, ob, kind):
        lo, hi = bounds(ob)
        self.room_box = (lo.copy(), hi.copy())
        dims = hi - lo
        if min(dims) < 0.012 * self.L or kind in THIN_KINDS:
            return
        m = 0.03 * min(dims)        # stay off the room's own walls
        lo = lo + Vector((m, m, m)); hi = hi - Vector((m, m, m))
        frame_mat = 'frame' if self.fac != 'chorus' else 'bonefr'
        mach = Mesh(); furn = Mesh(); glow = Mesh()
        self.crys = {c: Mesh() for c in ('amber', 'violet', 'green')} if self.glass else None
        try:
            self._furnish(ob, kind, lo, hi, frame_mat, mach, furn, glow)
        finally:
            if self.crys:
                for c, m in self.crys.items():
                    self.emit(ob, m, 'gw_in_' + c)
            self.crys = None

    def crystal(self, p, axis, r, h, k):
        """a lit Glasswright crystal (a hexagonal prism with a pointed tip) in the k-th leaf colour; nothing for the others"""
        if not self.crys:
            return
        p = Vector(p); e = Vector(axis).normalized()
        col = ('amber', 'violet', 'green')[k % 3]
        self.piece(self.crys[col], tube(p, p + e * (0.75 * h), r, 6, None, True), False)
        self.piece(self.crys[col], tube(p + e * (0.75 * h), p + e * h, r, 6, None, True, 0.15 * r), False)

    def _furnish(self, ob, kind, lo, hi, frame_mat, mach, furn, glow):
        if kind in ('core', 'ecore'):
            self.reactor(lo, hi, mach, glow)
            made = self.emit(ob, mach, 'machinery')
            self.emit(ob, glow, self.profile['core_lens'] if self.profile else kind)
            if made is not None and glow.F:
                # the core's light now shows through the vessel's slits (and the vessel when it breaks open); the room around it
                # stops glowing all over, which washed the whole compartment out to white in the cutaway
                ob.data.materials[0] = made.data.materials[0]
            return
        if kind == 'engroom':
            self.turbines(lo, hi, mach, furn)
        elif kind == 'magazine':
            self.racks_tubes(lo, hi, furn, mach)
        elif kind in ('hrack', 'machinery'):
            self.equipment(lo, hi, furn, mach)
        elif kind == 'hangar':
            self.hangar(lo, hi, mach)
        else:
            self.bay(lo, hi, kind, furn, mach)
        self.emit(ob, mach, frame_mat); self.emit(ob, furn, kind if kind != 'engroom' else 'machinery')

    def reactor(self, lo, hi, mach, glow):
        dims = hi - lo; c = (lo + hi) / 2
        ax = 0 if dims.x >= dims.z else 2
        o = [i for i in range(3) if i != ax]
        half = min(dims[o[0]], dims[o[1]]) / 2; r = 0.62 * half; Lh = dims[ax] / 2 * 0.9
        a = c.copy(); a[ax] -= Lh; b = c.copy(); b[ax] += Lh
        e = Vector((0, 0, 0)); e[ax] = 1
        ia = a + e * (0.12 * Lh); ib = b - e * (0.12 * Lh)
        if self.profile:
            # Join the domed ends to the barrel without buried, coincident caps.
            m = max(1, math.ceil((ib - ia).length / self.seg))
            stations = [(a, 0.6 * r), *((ia.lerp(ib, k / m), r) for k in range(m + 1)), (b, 0.6 * r)]
            side = e.orthogonal().normalized()
            up = e.cross(side)
            n = self.nr
            verts = [p + rr * (side * math.cos(math.tau * j / n) + up * math.sin(math.tau * j / n))
                     for p, rr in stations for j in range(n)]
            faces = [(k * n + j, k * n + (j + 1) % n, (k + 1) * n + (j + 1) % n, (k + 1) * n + j)
                     for k in range(len(stations) - 1) for j in range(n)]
            faces.extend((tuple(range(n - 1, -1, -1)), tuple(range(len(verts) - n, len(verts)))))
            self.piece(mach, (verts, faces), True)
        else:
            self.piece(mach, tube(ia, ib, r, self.nr, self.seg), not self.glass)
            self.piece(mach, tube(a, ia, 0.6 * r, self.nr, None, True, r), not self.glass)
            self.piece(mach, tube(ib, b, r, self.nr, None, True, 0.6 * r), not self.glass)
        nr = 4
        for k in range(nr):
            p = ia + (ib - ia) * ((k + 0.5) / nr)
            self.piece(mach, ring(p, e, r, 0.07 * Lh, 0.12 * r, 6 if self.glass else 20))
        u = Vector((0, 0, 0)); u[o[0]] = 1; v = Vector((0, 0, 0)); v[o[1]] = 1
        for k in range(4):                                                              # cooling headers
            ang = math.pi / 4 + k * math.pi / 2; off = (u * math.cos(ang) + v * math.sin(ang)) * (1.28 * r)
            self.piece(mach, tube(ia + off, ib + off, 0.08 * r, 8, self.seg), True)
        for k in range(nr - 1):                                                         # recessed core slits between the rings
            p0 = ia + (ib - ia) * ((k + 0.5) / nr) + e * (0.05 * Lh); p1 = ia + (ib - ia) * ((k + 1.5) / nr) - e * (0.05 * Lh)
            for j in range(4):
                ang = j * math.pi / 2; nrm = u * math.cos(ang) + v * math.sin(ang); tg = nrm.cross(e)
                if self.profile:
                    self.fixture(mach, glow, (p0 + p1) / 2 + nrm * (0.99 * r), e, nrm,
                                 (p1 - p0).length * 0.43, 0.13 * r, 0.09 * r)
                    continue
                cc = (p0 + p1) / 2 + nrm * (0.985 * r)
                V = [cc + e * s1 * ((p1 - p0).length / 2) + tg * s2 * 0.07 * r + nrm * s3 * 0.03 * r
                     for s1 in (-1, 1) for s2 in (-1, 1) for s3 in (-1, 1)]
                F = [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)]
                self.piece(glow, (V, F))

    def turbines(self, lo, hi, mach, furn):
        dims = hi - lo; c = (lo + hi) / 2
        two = dims.y > 1.6 * dims.z
        ys = (c.y - dims.y / 4, c.y + dims.y / 4) if two else (c.y,)
        r = 0.42 * min(dims.z, dims.y / len(ys)) * 0.95
        x0 = lo.x + 0.08 * dims.x; x1 = hi.x - 0.18 * dims.x
        for y in ys:
            zc = lo.z + r * 1.05
            self.piece(mach, tube((x0, y, zc), (x1, y, zc), r, self.nr, self.seg), not self.glass)
            for k in range(5):
                x = x0 + (x1 - x0) * (k + 0.5) / 5
                self.piece(mach, ring((x, y, zc), (1, 0, 0), r, 0.04 * dims.x, 0.1 * r, 6 if self.glass else 18))
                if k % 2 == 0:      # Glasswright drive resonators: a lit crystal standing on every other collar
                    self.crystal((x, y, zc + 1.08 * r), (0, 0, 1), 0.18 * r, 0.5 * r, k // 2)
            for s in (-1, 1):                                                           # stern feed conduits to the aft wall
                self.piece(furn, tube((x0, y + s * 0.45 * r, zc), (lo.x, y + s * 0.45 * r, zc), 0.12 * r, 8), True)
        zt = hi.z - 0.08 * dims.z                                                       # the overhead manifold
        for s in (-1, 1):
            self.piece(furn, tube((lo.x, c.y + s * 0.3 * dims.y, zt), (hi.x, c.y + s * 0.3 * dims.y, zt), 0.04 * dims.z, 8, self.seg), True)
        for y in ys:
            for k in range(3):
                x = x0 + (x1 - x0) * (k + 0.5) / 3
                self.piece(furn, tube((x, y, lo.z + 2.05 * r), (x, y, zt), 0.035 * dims.z, 8), True)

    def racks_tubes(self, lo, hi, furn, mach):
        dims = hi - lo; c = (lo + hi) / 2
        r = max(0.01 * self.L, 0.1 * min(dims.y, dims.z))
        ny = max(1, min(8, int(dims.y / (2.6 * r)))); nz = max(1, min(4, int(dims.z / (2.6 * r))))
        r = min(r, dims.y / ny / 2.6, dims.z / nz / 2.6)
        x0 = lo.x + 0.06 * dims.x; x1 = hi.x - 0.06 * dims.x
        for i in range(ny):
            for j in range(nz):
                y = lo.y + dims.y * (i + 0.5) / ny; z = lo.z + dims.z * (j + 0.5) / nz
                self.piece(furn, tube((x0, y, z), (x1, y, z), r, 6 if self.glass else 10, self.seg), not self.glass)
                self.crystal((x1, y, z), (1, 0, 0), 0.6 * r, 0.06 * dims.x, i + j)    # the lens at each rack's fore end
        bar = 0.25 * r
        for k in range(3):                                                              # retaining frames
            x = x0 + (x1 - x0) * k / 2
            for (yc, zc, hy, hz) in ((c.y, lo.z + bar, dims.y / 2, bar), (c.y, hi.z - bar, dims.y / 2, bar),
                                     (lo.y + bar, c.z, bar, dims.z / 2), (hi.y - bar, c.z, bar, dims.z / 2)):
                self.piece(mach, box((x, yc, zc), (bar, hy, hz)))

    def equipment(self, lo, hi, furn, mach):
        dims = hi - lo; c = (lo + hi) / 2
        rnd = random.Random(int(abs(c.x * 1000 + c.y * 37)))
        junky = self.fac == 'hullbreakers'
        aisle = 0.3 * dims.y
        rows = [(lo.y, c.y - aisle / 2), (c.y + aisle / 2, hi.y)] if dims.y > 0.8 * dims.z else [(lo.y, hi.y)]
        n = max(2, min(10, int(dims.x / (0.5 * dims.z + 1e-6))))
        for (ya, yb) in rows:
            for k in range(n):
                xa = lo.x + dims.x * k / n; xb = lo.x + dims.x * (k + 1) / n; gap = 0.06 * (xb - xa)
                h = dims.z * (0.82 if not junky else rnd.uniform(0.45, 0.85))
                d = (yb - ya) * (0.92 if not junky else rnd.uniform(0.6, 0.92))
                yc = ya + d / 2 if ya > c.y - 1e-6 or len(rows) == 1 else yb - d / 2
                self.piece(furn, box(((xa + xb) / 2, yc, lo.z + h / 2), ((xb - xa) / 2 - gap, d / 2, h / 2)))
                # the rack's face: a recessed panel band and a vent block on top
                self.piece(furn, box(((xa + xb) / 2, yc, lo.z + h * 0.55), ((xb - xa) / 2 - 2 * gap, d / 2 + 0.02 * dims.y, 0.08 * h)))
                # Glasswright stored-light racks: a lit crystal cap on each rack
                self.crystal(((xa + xb) / 2, yc, lo.z + h), (0, 0, 1), min(0.2 * (xb - xa), 0.12 * d), 0.14 * dims.z, k)
            for k in range(n + 1):                                                      # conduit risers between racks
                x = lo.x + dims.x * k / n
                y = (ya + yb) / 2
                if lo.x + 0.03 * dims.x < x < hi.x - 0.03 * dims.x:
                    self.piece(mach, tube((x, y, lo.z), (x, y, hi.z), 0.025 * dims.z + 0.002 * self.L, 6), True)

    def hangar(self, lo, hi, mach):
        dims = hi - lo; c = (lo + hi) / 2
        b = 0.05 * min(dims.y, dims.z)
        for s in (-1, 1):                                                               # gantry rails
            self.piece(mach, box((c.x, c.y + s * 0.32 * dims.y, hi.z - b), (dims.x / 2, b, b), self.seg))
        n = max(3, int(dims.x / (0.6 * dims.z)))
        for k in range(n + 1):                                                          # roof truss ribs and wall ribs
            x = lo.x + b + (dims.x - 2 * b) * k / n
            self.piece(mach, box((x, c.y, hi.z - 2.6 * b), (b * 0.7, dims.y / 2, b * 0.7)))
            for s in (-1, 1):
                self.piece(mach, box((x, c.y + s * (dims.y / 2 - b * 0.7), c.z), (b * 0.7, b * 0.7, dims.z / 2)))
        self.piece(mach, box((c.x, c.y, hi.z - 1.6 * b), (b * 1.2, 0.36 * dims.y, b * 0.6)))   # the trolley across the rails

    def bay(self, lo, hi, kind, furn, mach):
        """ribbed bays (bridge, corridors, crew, dark decks, archives, holds, galleries): wall pilasters and an overhead rib every
        bay, then what the room holds along its walls. The Eclipse take truss braces, never ribs."""
        dims = hi - lo; c = (lo + hi) / 2
        rnd = random.Random(int(abs(c.x * 997 + c.y * 31 + c.z * 7)))
        p = 0.06 * min(dims.y, dims.z)
        n = max(2, int(dims.x / max(0.55 * dims.z, 0.6 * dims.y if dims.y < dims.z else 0.0, 1e-6)))
        n = min(n, 14)
        eclipse = self.fac == 'eclipse'
        for k in range(n + 1):
            x = lo.x + p + (dims.x - 2 * p) * k / n
            for s in (-1, 1):
                self.piece(mach, box((x, c.y + s * (dims.y / 2 - p / 2), c.z), (p / 2, p / 2, dims.z / 2)))
            if eclipse:
                # a truss: a flat chord overhead and two diagonals down to the walls
                self.piece(mach, box((x, c.y, hi.z - p / 2), (p / 2, dims.y / 2, p / 2)))
                for s in (-1, 1):
                    a = Vector((x, c.y, hi.z - p)); b2 = Vector((x, c.y + s * (dims.y / 2 - p), hi.z - 0.45 * dims.z))
                    self.piece(mach, tube(a, b2, p * 0.35, 4), False)
            else:
                self.piece(mach, box((x, c.y, hi.z - p / 2), (p / 2, dims.y / 2, p / 2)))
        if kind in ('bridge', 'crew', 'hcorr', 'darkdeck', 'gallery'):
            # consoles along both walls between the pilasters: a low desk and a sloped face
            for k in range(n):
                xa = lo.x + p + (dims.x - 2 * p) * k / n; xb = lo.x + p + (dims.x - 2 * p) * (k + 1) / n
                for s in (-1, 1):
                    if dims.y < 0.45 * dims.z and s > 0:
                        continue
                    dd = 0.18 * dims.y if dims.y > 0.45 * dims.z else 0.3 * dims.y
                    yc = c.y + s * (dims.y / 2 - p - dd / 2)
                    h = 0.32 * dims.z
                    self.piece(furn, box(((xa + xb) / 2, yc, lo.z + h / 2), ((xb - xa) / 2 - p, dd / 2, h / 2)))
                    self.piece(furn, box(((xa + xb) / 2, yc + s * dd * 0.2, lo.z + h + 0.08 * dims.z), ((xb - xa) / 2 - 1.5 * p, dd * 0.18, 0.08 * dims.z)))
                    # Glasswright consoles: a lit crystal set in each desk
                    self.crystal(((xa + xb) / 2, yc - s * dd * 0.15, lo.z + h), (0, 0, 1), 0.08 * dd + 0.2 * p, 0.12 * dims.z, k + (s > 0))
        elif kind == 'archive':
            # tall archive stacks in rows down the room, shelves across them
            rows = max(1, min(4, int(dims.y / (0.35 * dims.z))))
            for r_ in range(rows):
                y = lo.y + p + (dims.y - 2 * p) * (r_ + 0.5) / rows
                w = 0.32 * (dims.y - 2 * p) / rows
                self.piece(furn, box((c.x, y, lo.z + 0.42 * dims.z), (dims.x / 2 - 2 * p, w, 0.42 * dims.z), self.seg))
                for j in range(1, 4):
                    self.piece(mach, box((c.x, y, lo.z + 0.84 * dims.z * j / 4), (dims.x / 2 - 2 * p, w * 1.15, p * 0.35), self.seg))
        else:
            # holds and anything else: crates stacked against the walls (seeded, so a rebuild places the same)
            for k in range(n):
                xa = lo.x + p + (dims.x - 2 * p) * k / n; xb = lo.x + p + (dims.x - 2 * p) * (k + 1) / n
                for s in (-1, 1):
                    h = dims.z * rnd.uniform(0.25, 0.6); d = dims.y * rnd.uniform(0.15, 0.3)
                    yc = c.y + s * (dims.y / 2 - p - d / 2)
                    self.piece(furn, box(((xa + xb) / 2, yc, lo.z + h / 2), ((xb - xa) / 2 * rnd.uniform(0.6, 0.9), d / 2, h / 2)))

    # ---------------------------------------------------------------------------------------------------- decks
    def deck(self, ob):
        """girders under the deck along its own footprint (rays onto the deck object), and flanges along its edges"""
        lo, hi = bounds(ob)
        dims = hi - lo
        if dims.x < 0.03 * self.L or dims.y < 0.02 * self.L:
            return
        tree = obj_tree(ob)
        above = hi.z + 1.0; below = lo.z - 1.0
        def at(x, y):
            t = tree.ray_cast(Vector((x, y, above)), Vector((0, 0, -1)))
            if t[0] is None:
                return None
            b = tree.ray_cast(Vector((x, y, below)), Vector((0, 0, 1)))
            return (t[0].z, b[0].z if b[0] is not None else t[0].z)
        nx = max(6, int(dims.x / (0.012 * self.L)))
        xs = [lo.x + dims.x * (i + 0.5) / nx for i in range(nx)]
        thick = 0.0; nt = 0
        for x in xs[:: max(1, nx // 6)]:
            h = at(x, (lo.y + hi.y) / 2)
            if h:
                thick += h[0] - h[1]; nt += 1
        thick = max(thick / max(nt, 1), 0.004 * self.L)
        depth = 2.4 * thick; w = 0.9 * thick
        out = Mesh()
        # the edges at each station: scan across
        edges = []
        for x in xs:
            ys = [lo.y + dims.y * j / 40 for j in range(41)]
            hit = [y for y in ys if at(x, y)]
            edges.append((x, min(hit), max(hit)) if hit else (x, None, None))
        def run(yfun):
            seg = []
            for (x, ya, yb) in edges:
                y = yfun(ya, yb) if ya is not None else None
                h = at(x, y) if y is not None else None
                if h and at(x, y - w) and at(x, y + w):
                    seg.append((x, y, h[1]))
                else:
                    beam(out, seg, w, depth); seg = []
            beam(out, seg, w, depth)
        cy = (lo.y + hi.y) / 2
        beam = self._deck_stringer if self.profile else self._beam
        if self.profile:
            # Load paths are spaced across the tapered deck. A narrow station
            # gets only the middle runner, so the flanges never sit in each other.
            for fraction in (0.15, 0.33, 0.5, 0.67, 0.85):
                run(lambda a, b: a + fraction * (b - a) if b - a > 13 * w or fraction == 0.5 else None)
        else:
            run(lambda a, b: cy)
            run(lambda a, b: a + 0.33 * (b - a))
            run(lambda a, b: a + 0.67 * (b - a))
            run(lambda a, b: a + 3.5 * w)
            run(lambda a, b: b - 3.5 * w)
        step = max(1, int(round(nx / max(2, dims.x / (0.05 * self.L)))))
        for i in range(step // 2, nx, step):                    # transverse beams
            x, ya, yb = edges[i]
            if ya is None or yb - ya < 6 * w:
                continue
            h = at(x, (ya + yb) / 2)
            if not h:
                continue
            seat = depth * 0.035 if self.profile else 0.0
            half = (w * 0.8, (yb - ya) / 2 - 2.2 * w, 0.7 * depth / 2)
            verts, faces = box((x, (ya + yb) / 2, h[1] + seat - half[2]), half, self.seg)
            if self.profile and max(range(3), key=half.__getitem__) == 1:
                faces = [f[::-1] for f in faces]
            self.piece(out, (verts, faces))
        self.emit(ob, out, 'frame')

    def _deck_stringer(self, out, stations, w, depth):
        """Extrude one web and flange with no shared end caps or flush web/flange faces."""
        if len(stations) < 2:
            return
        top, fillet, bottom = depth * 0.075, -depth + w * 0.4, -depth
        section = ((-w, bottom), (w, bottom), (w, fillet), (0.3 * w, fillet),
                   (0.3 * w, top), (-0.3 * w, top), (-0.3 * w, fillet), (-w, fillet))
        n = len(section)
        verts = [(x, y + sy, z + sz) for x, y, z in stations for sy, sz in section]
        faces = [(k * n + i, k * n + (i + 1) % n, (k + 1) * n + (i + 1) % n, (k + 1) * n + i)
                 for k in range(len(stations) - 1) for i in range(n)]
        faces.extend((tuple(range(n - 1, -1, -1)), tuple(range(len(verts) - n, len(verts)))))
        self.piece(out, (verts, faces))

    def _beam(self, out, seg, w, depth):
        """a girder under the deck through the stations of seg ((x, y, deck bottom z)), its top on the deck's bottom; an I section
        (a web and a bottom flange) in straight runs no longer than SEG, each following the deck between its ends"""
        if len(seg) < 2:
            return
        runs = [[seg[0]]]
        for st in seg[1:]:
            runs[-1].append(st)
            if abs(st[0] - runs[-1][0][0]) >= self.seg:
                runs.append([st])
        for r in runs:
            if len(r) < 2:
                continue
            (x0, y0, _), (x1, y1, _) = r[0], r[-1]
            xm = (x0 + x1) / 2; ym = sum(p[1] for p in r) / len(r); zt = min(p[2] for p in r); hx = abs(x1 - x0) / 2 + 1e-4
            self.piece(out, box((xm, ym, zt - depth / 2), (hx, w * 0.3, depth / 2)))
            self.piece(out, box((xm, ym, zt - depth + w * 0.2), (hx, w, w * 0.2)))

    # ---------------------------------------------------------------------------------------------------- bulkheads
    def bulkhead(self, ob):
        lo, hi = bounds(ob); dims = hi - lo
        if dims.x > 0.5 * min(dims.y, dims.z) or min(dims.y, dims.z) < 0.03 * self.L:
            return
        xc = (lo.x + hi.x) / 2; t = dims.x
        pts = [Vector((v.co.y, v.co.z)) for v in ob.data.vertices if (ob.matrix_world @ v.co).x >= xc - 1e-6]
        if len(pts) < 6:
            return
        cen = sum(pts, Vector((0, 0))) / len(pts)
        pts = sorted(pts, key=lambda p: math.atan2(p.y - cen.y, p.x - cen.x))
        if len(pts) > 20:      # the collar follows the plate's outline at 20 points (its triangle cost stays small)
            pts = [pts[int(i * len(pts) / 20)] for i in range(20)]
        hy = dims.y / 2; hz = dims.z / 2
        cw = 0.1 * min(dims.y, dims.z); tc = max(0.5 * t, 0.002 * self.L)
        inner = [cen + (p - cen) * max(0.0, 1 - cw / max((p - cen).length, 1e-6)) for p in pts]
        out = Mesh()
        n = len(pts)
        for side in (-1, 1):
            x0 = xc + side * t / 2; x1 = xc + side * (t / 2 + tc)
            V = [(x0, p.x, p.y) for p in pts] + [(x0, p.x, p.y) for p in inner] + [(x1, p.x, p.y) for p in pts] + [(x1, p.x, p.y) for p in inner]
            F = []
            for i in range(n):
                j = (i + 1) % n
                F += [(2 * n + i, 2 * n + j, 3 * n + j, 3 * n + i), (i, j, 2 * n + j, 2 * n + i), (n + i, 3 * n + i, 3 * n + j, n + j)]
            if self.fac in BAY_PROFILES:
                # Replace the solid web with a closed collar. Existing annular
                # frames are already open and stay in their authored shape.
                if side == 1:
                    v = V[:2*n] + [(xc - t/2, p.x, p.y) for p in pts + inner]
                    f = F + [((i+1) % n, i, n+i, n+(i+1) % n) for i in range(n)]
                    self.piece(out, (v, f))
                if self.fac == 'eclipse':
                    continue
            elif not self.profile:
                self.piece(out, (V, F))
            # The Vigil's sheet already builds a closed outer collar. Only
            # its inset hatch bracing is added here, not a second ring over it.
            # two stanchions, a cross beam and the framed pass-through arch, proud of the plate
            xm = xc + side * (t / 2 + tc / 2)
            def zspan(y):
                zs = []
                for a, b in zip(inner, inner[1:] + inner[:1]):
                    if (a.x - y) * (b.x - y) <= 0 and abs(b.x - a.x) > 1e-9:
                        zs.append(a.y + (b.y - a.y) * (y - a.x) / (b.x - a.x))
                return (min(zs), max(zs)) if len(zs) >= 2 else None
            if min(dims.y, dims.z) < 0.06 * self.L:
                continue      # a small ring (a rail's bulkhead): the collar alone
            for s in (-1, 1):
                y = cen.x + s * 0.42 * hy; zz = zspan(y)
                if zz:
                    self.piece(out, box((xm, y, (zz[0] + zz[1]) / 2), (tc * (0.44 if self.profile else 0.5), 0.35 * cw, (zz[1] - zz[0]) / 2 - 0.2 * cw)))
            zz = zspan(cen.x)
            if zz:
                zb = zz[0]; ah = 0.5 * (zz[1] - zz[0]); aw = 0.24 * hy
                self.piece(out, box((xm, cen.x, zb + 0.62 * (zz[1] - zz[0])), (tc * (0.37 if self.profile else 0.5), 0.42 * hy, 0.3 * cw)))      # cross beam
                for s in (-1, 1):
                    self.piece(out, box((xm, cen.x + s * aw, zb + ah / 2), (tc / 2 * 1.3, 0.25 * cw, ah / 2)))    # arch posts
                self.piece(out, box((xm, cen.x, zb + ah), (tc * (0.53 if self.profile else 0.65), aw + 0.25 * cw, 0.25 * cw)))              # lintel
        self.emit(ob, out, 'frame')

    # ---------------------------------------------------------------------------------------------------- the Chorus
    def organ(self, ob, kind):
        """vascular ridges over the organ's own surface (rays from its middle) and sac lobes swelling from it"""
        lo, hi = bounds(ob); c = (lo + hi) / 2; rad = (hi - lo) / 2
        if min(rad) < 0.01 * self.L:
            return
        tree = obj_tree(ob)
        def surf(d):
            h = tree.ray_cast(c, d.normalized())
            return h[0]
        rnd = random.Random(int(abs(c.x * 733 + c.y * 17 + c.z * 3)))
        veins = Mesh(); lobes = Mesh()
        rv = 0.05 * min(rad)
        for k in range(7):
            a0 = rnd.uniform(0, 2 * math.pi); tw = rnd.uniform(-1.2, 1.2)
            pts = []
            for j in range(13):
                th = -1.25 + 2.5 * j / 12; a = a0 + tw * th
                d = Vector((math.cos(th) * math.cos(a), math.cos(th) * math.sin(a), math.sin(th)))
                p = surf(d)
                if p is not None:
                    pts.append(p + d.normalized() * rv * 0.3)
            if len(pts) >= 4:
                rr = [rv * (0.6 + 0.4 * math.sin(math.pi * i / (len(pts) - 1))) for i in range(len(pts))]
                self.piece(veins, path_tube(pts, rr, 6), True)
        for k in range(5):
            d = Vector((rnd.uniform(-1, 1), rnd.uniform(-1, 1), rnd.uniform(-0.6, 0.6)))
            if d.length < 1e-3:
                continue
            p = surf(d)
            if p is None:
                continue
            rl = rnd.uniform(0.18, 0.3) * min(rad)
            self.piece(lobes, lump(p - d.normalized() * rl * 0.45, (rl, rl, rl * 0.85), seed=rnd.randint(0, 999)), True)
        self.emit(ob, veins, 'vein'); self.emit(ob, lobes, kind)

    def hoops(self, obs):
        """knobs on every bone hoop and knobbed cross-struts between neighbouring hoops (tendons of bone)"""
        rings = []
        for ob in obs:
            lo, hi = bounds(ob); x = (lo.x + hi.x) / 2
            P = [ob.matrix_world @ v.co for v in ob.data.vertices]
            cen = sum(P, Vector()) / len(P)
            rings.append((x, ob, P, cen))
        rings.sort(key=lambda r: r[0])
        for (x, ob, P, cen) in rings:
            knobs = Mesh()
            inner = sorted(P, key=lambda p: (p - Vector((p.x, cen.y, cen.z))).length)[: len(P) // 2]
            r0 = 0.6 * (max(P, key=lambda p: p.x).x - min(P, key=lambda p: p.x).x) + 0.002 * self.L
            for k in range(8):
                a = 2 * math.pi * k / 8
                d = Vector((0, math.cos(a), math.sin(a)))
                p = max(inner, key=lambda q: (q - cen).normalized().dot(d))
                self.piece(knobs, lump(p, (r0, r0 * 1.1, r0 * 1.1), seed=k + int(x * 10)), True)
            self.emit(ob, knobs, 'bonefr')
        for (xa, oa, Pa, ca), (xb, ob_, Pb, cb) in zip(rings, rings[1:]):
            if xb - xa > 0.2 * self.L:
                continue
            struts = Mesh()
            for a in (0.75, 2.4, 3.9, 5.5):
                d = Vector((0, math.cos(a), math.sin(a)))
                pa = max(Pa, key=lambda q: (q - ca).normalized().dot(d) - 0.2 * (q - ca).length / max((q - ca).length, 1e-6))
                pb = max(Pb, key=lambda q: (q - cb).normalized().dot(d) - 0.2 * (q - cb).length / max((q - cb).length, 1e-6))
                pa = ca + (pa - ca) * 0.9; pb = cb + (pb - cb) * 0.9
                r = 0.006 * self.L
                mid = (pa + pb) / 2
                pts = [pa + (pb - pa) * t for t in (0, 0.25, 0.5, 0.75, 1)]
                self.piece(struts, path_tube(pts, [r * 1.3, r, r * 0.85, r, r * 1.3], 6), True)
                self.piece(struts, lump(mid, (r * 1.8, r * 1.6, r * 1.6), seed=int(a * 10)), True)
            self.emit(oa, struts, 'bonefr')

    def septum(self, ob):
        """fibrous ridges along the membrane shelf's top and bottom"""
        lo, hi = bounds(ob); dims = hi - lo
        if dims.x < 0.03 * self.L:
            return
        tree = obj_tree(ob); out = Mesh(); r = 0.0035 * self.L
        nx = max(6, int(dims.x / (0.02 * self.L)))
        for j in range(1, 6):
            y = lo.y + dims.y * j / 6
            for sgn, z0 in ((-1, hi.z + 1), (1, lo.z - 1)):
                pts = []
                for i in range(nx + 1):
                    x = lo.x + dims.x * i / nx
                    h = tree.ray_cast(Vector((x, y + 0.03 * dims.y * math.sin(i * 1.3 + j), z0)), Vector((0, 0, sgn)))
                    if h[0] is None:
                        if len(pts) >= 3:
                            self.piece(out, path_tube(pts, r, 5), True)
                        pts = []
                        continue
                    pts.append(h[0] - Vector((0, 0, sgn)) * r * 0.4)
                if len(pts) >= 3:
                    self.piece(out, path_tube(pts, r, 5), True)
        self.emit(ob, out, 'tissue')


# ------------------------------------------------------------------------------------------------------------ helpers
def bounds(ob):
    P = [ob.matrix_world @ Vector(c) for c in ob.bound_box]
    return Vector((min(p.x for p in P), min(p.y for p in P), min(p.z for p in P))), Vector((max(p.x for p in P), max(p.y for p in P), max(p.z for p in P)))


def obj_tree(ob):
    dg = bpy.context.evaluated_depsgraph_get(); ev = ob.evaluated_get(dg); me = ev.to_mesh(); mw = ob.matrix_world
    t = BVHTree.FromPolygons([mw @ v.co for v in me.vertices], [tuple(p.vertices) for p in me.polygons])
    ev.to_mesh_clear()
    return t


def box_uv(ob, tile):
    """box projection at one texel density: each face takes the two world axes across its normal, tile units per repeat"""
    me = ob.data; mw = ob.matrix_world; n3 = mw.to_3x3()
    bm = bmesh.new(); bm.from_mesh(me)
    uv = bm.loops.layers.uv.get('UVMap') or bm.loops.layers.uv.new('UVMap')
    for f in bm.faces:
        nrm = (n3 @ f.normal); ax = max(range(3), key=lambda i: abs(nrm[i]))
        a, b = [(1, 2), (0, 2), (0, 1)][ax]
        for lp in f.loops:
            p = mw @ lp.vert.co
            lp[uv].uv = (p[a] / tile, p[b] / tile)
    bm.to_mesh(me); bm.free()
    if me.uv_layers.get('UVMap'):
        me.uv_layers.active = me.uv_layers['UVMap']


def _glass_module(name):
    import importlib.util
    path = os.path.join(os.path.dirname(__file__), '..', 'kits', 'ithar', name + '.py')
    spec = importlib.util.spec_from_file_location('ithar_' + name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def _gw_zones():
    """the Glasswright leaf glass zones the crystals take (gw_in_amber, _violet, _green), registered from kits/ithar/hull.py
    when the sheet has not (a strike craft sets up only the paint stack)"""
    import sys
    km = sys.modules.get('kit')
    zones = ('amber', 'violet', 'green', 'frame')
    if km is None or all(('gw_in_' + c) in km.MATS for c in zones):
        return
    hm = _glass_module('hull')
    for c in zones:
        rgb, em = hm.ZONES['gw_in_' + c][:2]
        km.MATS.setdefault('gw_in_' + c, (rgb, em))


def faction_of(K, kit_name):
    # this hull's own outside and inside collections, not only its insides: a Glasswright strike craft builds its insides from
    # the base kit's zones (GV2, GW4) and was dressed as Hullbreaker machinery when only the insides were read; never the whole
    # scene, where another hull or a comparison prop could carry gw_ materials (Artoo on PR 1763)
    obs = [ob for c in (K.coll, K.cin) for ob in c.all_objects]
    mats = {s.material.name for ob in obs for s in getattr(ob, 'material_slots', ()) if s.material}
    if any(m.startswith('gw_') for m in mats):
        return 'ithar'
    return kit_name


def bay_finish(K, fac, profile):
    """Give unbaked meshes their actual faction roles. Keep the zone names
    intact for the shared stage 5 trim pass. Never recolour exterior slots.
    """
    import importlib.util
    path = os.path.join(os.path.dirname(__file__), '..', 'kits', 'shared', 'interior_trim.py')
    spec = importlib.util.spec_from_file_location('interior_trim', path)
    trim = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(trim)
    look = trim.faction_interior(fac)
    outside = {m for ob in K.coll.objects if ob.type == 'MESH' for m in ob.data.materials}
    done = set()
    for ob in K.cin.objects:
        if ob.type != 'MESH':
            continue
        # A zero-chamfer loft has two coincident corners at each turn.
        # Collapse only zero-length edges, without welding adjoining parts.
        if any(tri.area == 0 for tri in ob.data.loop_triangles):
            bm = bmesh.new()
            bm.from_mesh(ob.data)
            bmesh.ops.dissolve_degenerate(bm, dist=K.length*1e-8, edges=list(bm.edges))
            bm.to_mesh(ob.data)
            bm.free()
        for mat in ob.data.materials:
            if mat in done or mat in outside:
                continue
            done.add(mat)
            role = trim.role_of(mat.name)
            rgb = look['roles'][role]
            tint = look.get('zone_tint', {}).get(mat.name, (1, 1, 1))
            colour = tuple(a*b for a, b in zip(rgb, tint)) + (1,)
            mat.diffuse_color = colour
            mat.use_nodes = True
            bs = mat.node_tree.nodes['Principled BSDF'].inputs
            bs['Base Color'].default_value = colour
            bs['Metallic'].default_value = 0.0 if fac == 'ithar' else 0.52
            bs['Roughness'].default_value = look['skin']['roughness']
            mat['interior_role'] = role
            crystals = look.get('crystal_glow', {})
            if mat.name in (profile['lamp'], profile['core_lens']) or mat.name in crystals:
                light = crystals.get(mat.name, look['cut']['light'])
                bs['Emission Color'].default_value = (*light, 1)
                bs['Emission Strength'].default_value = look['glow']['strength'] if fac == 'ithar' else look['strip']


def wall_thickness(K):
    # The mosaic cores are two real surfaces. Their sheet records the same
    # thickness passed to thick_shell, while strike craft use Solidify.
    glass = next((row['t'] for row in K.inside if row.get('kind') == 'armour'
                  and row['name'] == 'annealed outer glass'), None)
    if glass:
        return glass
    return next(m.thickness for ob in K.coll.all_objects for m in ob.modifiers
                if m.type == 'SOLIDIFY' and m.name in ('shell', 'skin'))


def dress(K, kit_name):
    """the pass: add the modeled interior, then UVs and the V2 mark on every inside. Returns a summary for the sheet's INSIDE."""
    fac = faction_of(K, kit_name)
    src = [ob for ob in list(K.cin.objects) if ob.type == 'MESH']
    profile = BAY_PROFILES.get(fac)
    layout = OPEN_BAYS.get((fac, K.code))
    if layout:
        K.open_room_boxes = []
        import importlib.util
        path = os.path.join(os.path.dirname(__file__), '..', 'kits', fac, 'rooms.py')
        spec = importlib.util.spec_from_file_location('faction_rooms', path)
        rooms = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(rooms)
        profile = getattr(rooms, layout)
    D = Dresser(K, fac, profile)
    skins = getattr(K, 'gw_skins', ())
    fleet = fac in BAY_PROFILES
    if fleet:
        K.open_room_boxes = []
    rooms_by_name = {'in_' + row['name'] for row in K.inside if row.get('kind') == 'space'}
    hoops = []
    for ob in src:
        m = ob.data.materials[0].name if ob.data.materials else ''
        if m.startswith(('gw_', 'cd5_')):
            if skins:
                from room_skin_check import BRIDGE_KEY, tuck_structure
                if BRIDGE_KEY not in ob:
                    tuck_structure(ob, skins, K.length)
            continue
        if ob.name.startswith('in_deck_'):
            if m == 'septum':
                D.septum(ob)
            else:
                D.deck(ob)
        elif ob.name.startswith('in_bh_'):
            if m == 'bonefr':
                hoops.append(ob)
            else:
                if fleet:
                    lo, hi = bounds(ob)
                    start = (lo + hi) / 2
                    start.x = lo.x - 0.01 * K.length
                    if obj_tree(ob).ray_cast(start, Vector((1, 0, 0)))[0] is None:
                        continue
                before = D.kept
                D.bulkhead(ob)
                if fleet and D.kept > before:
                    bpy.data.objects.remove(ob, do_unlink=True)
        elif m in CHORUS_ORGANS:
            D.organ(ob, m)
        elif fleet:
            if ob.name not in rooms_by_name:
                continue
            # Save the envelope before replacing even the thin strip markers.
            # Paint can rename the trim materials on the replacement meshes.
            lo, hi = bounds(ob)
            K.open_room_boxes.append(dict(name=ob.name[3:], kind=m, lo=list(lo), hi=list(hi)))
            if m in THIN_KINDS:
                # The room marker's chamfer collapses on thin emergency strips.
                strip = Mesh()
                strip.add(*box((hi + lo)/2, (hi - lo)/2, D.seg))
                D.emit(ob, strip, m)
                bpy.data.objects.remove(ob, do_unlink=True)
                continue
            if fac in ('hegemony', 'hullbreakers'):
                if m != 'hcorr':
                    D.room(ob, m)
                D.open_room(ob, profile, True, m)
            D.gallery(ob)
            bpy.data.objects.remove(ob, do_unlink=True)
        elif m:
            if not profile or ob.name not in profile['clear_passages']:
                D.room(ob, m)
            if profile and m not in THIN_KINDS:
                D.open_room(ob, profile, m in profile['open_kinds'])
                # Destruct v2 still needs the authored volume in sheet space.
                lo, hi = bounds(ob)
                K.open_room_boxes.append(dict(name=ob.name[3:], kind=m, lo=list(lo), hi=list(hi)))
                # The box was a volume marker. Keeping it would hide all
                # the equipment and turn the breach back into a flat wall.
                bpy.data.objects.remove(ob, do_unlink=True)
    if hoops:
        D.hoops(hoops)
    if fleet:
        D.seam_frames(skins)
        bay_finish(K, fac, profile)
    if skins:
        from room_skin_check import check
        bpy.context.view_layer.update()
        bad, count, _ = check(K.cin.objects, skins, bridges=getattr(K, 'gw_bridges', None))
        if bad or not count:
            raise ValueError(f'{K.code} rooms: {bad} of {count} inside parts past the inner skin')
    tile = TILE * K.length
    version = VERSION + int(profile is not None)
    skin_ratio = 0.0
    if fleet:
        skin_ratio = wall_thickness(K) / K.length
    elif profile:
        skin_ratio = next(m.thickness / K.length for o in K.coll.all_objects
                          for m in o.modifiers if m.name == 'shell' and m.type == 'SOLIDIFY')
    for ob in K.cin.objects:
        if ob.type == 'MESH':
            if layout and ob.data.materials and ob.data.materials[0].name in (profile['lamp'], profile['core_lens']):
                uv = ob.data.uv_layers.new(name='UVMap').data
                for face in ob.data.polygons:
                    for i, j in enumerate(face.loop_indices):
                        uv[j].uv = ((0, 0), (1, 0), (1, 1), (0, 1))[i]
            else:
                box_uv(ob, tile)
            ob['interior_kit'] = version
            if skin_ratio:
                ob['wreck_skin_ratio'] = skin_ratio
    summary = dict(version=version, faction=fac, pieces=D.kept, dropped_outside=D.dropped, dropped_points=D.why, faces_by_material=D.added,
                   tile=round(tile, 3))
    print('[interior_kit] %s' % summary)
    return summary
