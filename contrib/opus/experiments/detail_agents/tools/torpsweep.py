# Issue 2437 round 5 (Codex on PR 2446: "the accented S11 torpedo clips both new rims"; the Board: a real test, so it cannot come
# back): the torpedo sweep. The round the game draws for a faction's torpedo (godot/fx/munition_bodies/<faction>_torp.glb) is put
# at each torp launcher's launch points at battle scale and swept along its push-out slide; any touch of the launcher or the hull
# fails. dbuild.py runs it on every build and writes the failures into the model json as fit_counts TORP_SWEEP, which fitgate.py
# fails when nonzero. torpclear.py prints the same sweep piece by piece; torpsweep_selftest.py plants a too-small bore.
#
# The battle scale, read from the game files so the test follows them:
#   the hull is drawn at hull_table.gd drawn_length() (the SIZE_CURVE size law, PR 2481; two-hex classes) long, so one model unit of the
#     sheet is S = that / the model's length in the world;
#   the firing ship's ka = max(L / SCALE_K_DIV clamped, VIS_K_FIRE) (fx_ship.gd scale_k, fx_weapons.gd volley);
#   each round pk = ka x the volley pulse size (plain 0.82 to 1.12, the accent 1.6: _volley_pattern), drawn at rk = pk x
#     ROUND_SIZE.torp; the body node is scaled rk x unit (fx_weapons.gd _projectile_body; unit 1.0 in battle.gd);
#   the drawn scale is the volley size x the pulse size (both up to 1.6), so the sweep runs 1.0, 1.12 x 1.12 and 1.6 x 1.6
#     until the game declares and uses `const TORP_PULSE_CAP` on the drawn scale (issue 2465, PR 2489, R504), then at most that
#     cap; the slide always runs the full raw travel. Until the cap lands the Harrow's R504 bore fails here on purpose and the
#     Harrow is not rebaked;
#   it starts with its origin on the hard point (the tube's exit) and slides LAUNCH_PUSH.torp x pk out along the launch direction
#     (_launch, _launch_step), which for a tube pointing up past LAUNCH_MAX_RISE is tipped down to it (_launch_dir).
# A touch is either the round's surface crossing a face (BVH overlap) or a point of a face inside the round's envelope (its
# solid of revolution, the four stern fins swept all round: conservative), so a piece wholly inside the round counts too.
# Needs bpy's mathutils (cloud V/bin/python or Blender); reads the glb itself, so it never adds anything to the open scene.
import json
import math
import os
import re
import struct
import bpy  # noqa: F401  (the bpy wheel provides mathutils)
from mathutils import Vector, Matrix, Quaternion
from mathutils.bvhtree import BVHTree

REPO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..', '..', '..'))
FXW = 'godot/fx/fx_weapons.gd'


def _gd(path, pat, cast=float):
    txt = open(os.path.join(REPO, path)).read()
    m = re.search(pat, txt)
    if not m:
        raise SystemExit('torpsweep: cannot read %s from %s' % (pat, path))
    return cast(m.group(1))


def game():
    """the game's numbers this test depends on, read from the Godot files"""
    g = dict(
        ROUND=_gd(FXW, r'const ROUND_SIZE := \{"torp": ([\d.]+)'),
        PUSH=_gd(FXW, r'const LAUNCH_PUSH := \{"torp": ([\d.]+)'),
        RISE=_gd(FXW, r'const LAUNCH_MAX_RISE := ([\d.]+)'),
        VIS_K=_gd(FXW, r'const VIS_K_FIRE := ([\d.]+)'),
        ACCENT=_gd(FXW, r'if j != accent else ([\d.]+),\s*\n'),
        PULSE_MAX=_gd(FXW, r'"size": rng\.randf_range\([\d.]+, ([\d.]+)\)'),
        DIV=_gd('godot/fx/fx_ship.gd', r'const SCALE_K_DIV := ([\d.]+)'),
        KMIN=_gd('godot/fx/fx_ship.gd', r'const SCALE_K_MIN := ([\d.]+)'),
        KMAX=_gd('godot/fx/fx_ship.gd', r'const SCALE_K_MAX := ([\d.]+)'),
        SHIP_K=_gd('godot/render/hull_table.gd', r'const SHIP_K := ([\d.]+)'))
    # What the pinned game draws (Artoo and Codex sol on PR 2446): a torpedo's size is applied twice, the volley's variation size
    # (_shot: ka *= size) and then the launch pulse's (_launch: pk = k * pulse size), each up to the accent (1.6) or the plain
    # maximum (1.12). So the drawn scale is the PRODUCT, up to 1.6 x 1.6 uncapped (1.12 x 1.12 even with no accent). The game caps
    # it only when it declares `const TORP_PULSE_CAP := <x>` (issue 2465, PR 2489, R504) and the game's own runtime check
    # (CAP_CHECK, run in CI) asserts the drawn round against it at both size factors; then the drawn round is at most the cap. The slide (LAUNCH_PUSH x pk) is not capped, so the sweep always
    # slides the full raw travel. A declaration alone is not proof: the Board reruns this on the combined pin before the merge.
    cap = None
    cp = os.path.join(REPO, CAP_CHECK)
    check_txt = open(cp).read() if os.path.exists(cp) else None
    for f in (FXW, 'godot/fx/weapon_weight.gd'):
        fp = os.path.join(REPO, f)
        if os.path.exists(fp):
            c = cap_from_text(open(fp).read(), check_txt)
            if c is not None:
                cap = c
    g['CAP'] = cap
    raw = (1.0, g['PULSE_MAX'] * g['PULSE_MAX'], g['ACCENT'] * g['ACCENT'])
    g['TRAVEL'] = max(raw)                                  # the slide is never capped
    g['SIZES'] = tuple(sorted({min(r, cap) for r in raw})) if cap is not None else raw
    return g


CAP_CHECK = 'godot/fx/test/torpedo_flat_flight_check.gd'


def _active(txt):
    return '\n'.join(re.sub(r'#.*$', '', ln) for ln in txt.splitlines())


def cap_from_text(txt, check_txt):
    """the torpedo's drawn-size cap the sweep may use, or None (then the sweep stays uncapped).

    The game's own runtime check is the authority, not a reading of the draw code (four rounds of Codex sol on PR 2446 showed a
    source parser can always be fooled). The cap counts only when (1) the game source declares an active
    `const TORP_PULSE_CAP := <x>` and (2) the Godot check godot/fx/test/torpedo_flat_flight_check.gd (PR 2489, run by CI's Godot
    game checks) actively asserts, for torpedoes, the drawn size against minf(<size product>, FXW.TORP_PULSE_CAP) while it launches
    with the volley size at the accent (1.6). That check measures the drawn round node at both size factors, so a cap that
    misses the product, sits in another branch or is wrapped away fails the game's CI, not this parser. Weakening that check is
    a reviewed change in the game's own PR."""
    code = _active(txt)
    m = re.search(r'^\s*const TORP_PULSE_CAP\s*:?=\s*([\d.]+)', code, re.M)
    if not m or not check_txt:
        return None
    chk = _active(check_txt)
    asserts = re.search(r'minf\(\s*\w+\s*,\s*FXW\.TORP_PULSE_CAP\s*\)[^\n]*"torp"', chk) or \
        re.search(r'"torp"[^\n]*minf\(\s*\w+\s*,\s*FXW\.TORP_PULSE_CAP\s*\)', chk)
    accent = re.search(r'1\.6', chk) and re.search(r'FXW\._launch\(', chk) and re.search(r'scale', chk)
    return float(m.group(1)) if asserts and accent else None


def class_length(cls):
    txt = open(os.path.join(REPO, 'godot', 'render', 'hull_table.gd')).read()
    m = re.search(r'"%s": ([\d.]+)' % re.escape(cls), txt[txt.index('const CLS_LEN'):])
    return float(m.group(1)) if m else 10.0


def drawn_length(cls, G=None):
    """the length the game draws a class at, in world units: hull_table.gd drawn_length() (PR 2481 the size law SIZE_CURVE,
    issue 2501 two-hex classes at HEX_ACROSS x 2); the old linear CLS_LEN x SHIP_K only where the curve is absent (Neon on PR 2446)"""
    txt = open(os.path.join(REPO, 'godot', 'render', 'hull_table.gd')).read()
    rp = os.path.join(REPO, 'godot', 'rules', 'rules.gd')
    rules = open(rp).read() if os.path.exists(rp) else ''
    m2 = re.search(r'const TWO_HEX_CLS := \{([^}]*)\}', rules)
    if m2 and '"%s"' % cls in m2.group(1) and 'TWO_HEX_LEN' in txt:
        return float(re.search(r'const HEX_ACROSS := ([\d.]+)', txt).group(1)) * 2.0
    length = class_length(cls)
    mc = re.search(r'const SIZE_CURVE := (\[\[.*?\]\])', txt)
    if not mc:
        return length * float(re.search(r'const SHIP_K := ([\d.]+)', txt).group(1))
    pts = json.loads(mc.group(1))
    for i in range(1, len(pts)):
        a, b = pts[i - 1], pts[i]
        if length <= b[0] or i == len(pts) - 1:
            return a[1] + (b[1] - a[1]) * (length - a[0]) / (b[0] - a[0])
    return length * float(re.search(r'const SHIP_K := ([\d.]+)', txt).group(1))


# ------------------------------------------------------------------------------------------------- the round (read from its glb)
def load_round(faction):
    """(verts, faces) of the drawn round in Blender's frame (+X the nose, +Y left, +Z up), or None when the faction has none"""
    path = os.path.join(REPO, 'godot', 'fx', 'munition_bodies', '%s_torp.glb' % faction)
    if not os.path.exists(path):
        return None
    data = open(path, 'rb').read()
    js, binc, off = None, b'', 12
    while off < len(data):
        n, kind = struct.unpack_from('<II', data, off)
        chunk = data[off + 8:off + 8 + n]
        if kind == 0x4E4F534A:
            js = json.loads(chunk)
        elif kind == 0x004E4942:
            binc = chunk
        off += 8 + n

    def acc(i):
        a = js['accessors'][i]
        bv = js['bufferViews'][a['bufferView']]
        fmt = {5120: 'b', 5121: 'B', 5122: 'h', 5123: 'H', 5125: 'I', 5126: 'f'}[a['componentType']]
        nc = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4}[a['type']]
        size = struct.calcsize('<' + fmt)
        stride = bv.get('byteStride', size * nc)
        base = bv.get('byteOffset', 0) + a.get('byteOffset', 0)
        return [struct.unpack_from('<' + fmt * nc, binc, base + k * stride) for k in range(a['count'])]

    def local(nd):
        if 'matrix' in nd:
            return Matrix([nd['matrix'][c::4] for c in range(4)])
        t = Matrix.Translation(nd.get('translation', (0, 0, 0)))
        q = nd.get('rotation', (0, 0, 0, 1))
        r = Quaternion((q[3], q[0], q[1], q[2])).to_matrix().to_4x4()
        s = nd.get('scale', (1, 1, 1))
        return t @ r @ Matrix.Diagonal((s[0], s[1], s[2], 1.0))
    V, F = [], []
    y_up = Matrix(((1, 0, 0, 0), (0, 0, -1, 0), (0, 1, 0, 0), (0, 0, 0, 1)))   # glTF +Y up to Blender +Z up

    def walk(i, M):
        nd = js['nodes'][i]
        W = M @ local(nd)
        if 'mesh' in nd:
            for prim in js['meshes'][nd['mesh']]['primitives']:
                if prim.get('mode', 4) != 4:
                    continue
                b = len(V)
                V.extend(y_up @ W @ Vector(p) for p in acc(prim['attributes']['POSITION']))
                idx = [k[0] for k in acc(prim['indices'])] if 'indices' in prim else list(range(len(V) - b))
                F.extend((b + idx[k], b + idx[k + 1], b + idx[k + 2]) for k in range(0, len(idx) - 2, 3))
        for c in nd.get('children', []):
            walk(c, W)
    for sc in js.get('scenes', [{'nodes': list(range(len(js['nodes'])))}]):
        for i in sc['nodes']:
            walk(i, Matrix.Identity(4))
    return V, F


class Round:
    """the drawn round and its envelope (glb units)"""
    BIN = 0.01

    def __init__(self, V, F):
        self.V, self.F = V, F
        self.R = max(math.hypot(v.y, v.z) for v in V)
        self.tail = -min(v.x for v in V)
        self.nose = max(v.x for v in V)
        nb = int((self.nose + self.tail) / self.BIN) + 1
        env = [0.0] * nb
        for v in V:
            i = min(int((v.x + self.tail) / self.BIN), nb - 1)
            env[i] = max(env[i], math.hypot(v.y, v.z))
        self.env = [max(env[max(i - 1, 0):i + 2]) for i in range(nb)]

    def gap(self, q):
        """clearance (glb units) from q, in the round's own frame, to its envelope; negative inside"""
        r = math.hypot(q.y, q.z)
        if q.x < -self.tail or q.x > self.nose:
            dx = (-self.tail - q.x) if q.x < -self.tail else (q.x - self.nose)
            return math.hypot(dx, max(0.0, r - (self.env[0] if q.x < 0 else self.env[-1])))
        return r - self.env[min(int((q.x + self.tail) / self.BIN), len(self.env) - 1)]


def samples(V, F, step=0.008, box=None):
    """points over every face (a fan of triangles), about `step` apart, so a long face is tested along its length"""
    out = []
    for f in F:
        P_ = [V[i] for i in f]
        if box is not None and not any(box[0].x <= c.x <= box[1].x and box[0].y <= c.y <= box[1].y and box[0].z <= c.z <= box[1].z for c in P_):
            continue
        for k in range(1, len(P_) - 1):
            a_, b_, c_ = P_[0], P_[k], P_[k + 1]
            m = max(1, int(max((b_ - a_).length, (c_ - a_).length, (c_ - b_).length) / step) + 1)
            for i in range(m + 1):
                for j in range(m + 1 - i):
                    out.append(a_ + (b_ - a_) * (i / m) + (c_ - a_) * (j / m))
    return out


def launch_dir(mn, G, tilt=False):
    """fx_weapons.gd _launch_dir for a target dead ahead along the tube's own heading (model frame, +Z up); tilt: the worst case,
    the slide tipped up to LAUNCH_MAX_RISE (which the game reaches only from a tube that points up further)"""
    flat = Vector((mn.x, mn.y, 0.0))
    flat = flat.normalized() if flat.length > 1e-4 else Vector((1, 0, 0))
    d = mn.normalized()
    if d.z > 0.55:
        d = (d + flat * 1.1).normalized()
    if d.z > G['RISE'] or tilt:
        d = (flat * math.sqrt(1.0 - G['RISE'] ** 2) + Vector((0, 0, G['RISE']))).normalized()
    return d


def pose_basis(d):
    """the game's pose (fx_weapons.gd _launch_step): the round's +X along d, its up as near world up as d allows"""
    y = Vector((0, 0, 1)).cross(d).normalized() if abs(d.z) < 0.95 else Vector((0, 1, 0))
    return Matrix((d, y, d.cross(y).normalized())).transposed()


class Sweep:
    """one launcher's sweep: pieces {name: (V, F)} in the model frame, launch points [(pos, axis)]"""

    def __init__(self, rnd, pieces, points, cls, model_length, G=None, box_hull='hull'):
        self.G = G or game()
        self.rnd = rnd
        self.points = [(Vector(p), Vector(a).normalized()) for p, a in points]
        L = drawn_length(cls)
        self.S = L / float(model_length)                                   # world units per model unit
        self.ka = max(min(max(L / self.G['DIV'], self.G['KMIN']), self.G['KMAX']), self.G['VIS_K'])
        big = max(self.G['SIZES'])
        rr = rnd.R * self.ka * big * self.G['ROUND'] / self.S + 0.05
        far = self.G['PUSH'] * self.ka * self.G['TRAVEL'] / self.S + 0.05
        tail = rnd.tail * self.ka * big * self.G['ROUND'] / self.S + 0.05
        lo = Vector((min(p.x for p, _ in self.points) - tail, min(p.y for p, _ in self.points) - rr - far, min(p.z for p, _ in self.points) - rr))
        hi = Vector((max(p.x for p, _ in self.points) + far, max(p.y for p, _ in self.points) + rr + far, max(p.z for p, _ in self.points) + rr + far))
        self.bvh = {g: BVHTree.FromPolygons(V, F) for g, (V, F) in pieces.items() if V}
        self.pts = {g: samples(V, F, box=(lo, hi) if g == box_hull else None) for g, (V, F) in pieces.items() if V}

    def scale(self, size):
        """the drawn round's scale at this drawn size, and the slide: the full raw travel, which the game never caps"""
        return self.ka * size * self.G['ROUND'] / self.S, self.G['PUSH'] * self.ka * max(size, self.G['TRAVEL']) / self.S

    def run(self, size, tilt=False, steps=32):
        """per piece: the poses that touch [(launch point index, slide in world units, envelope gap in model units)] and the closest
        clear approach (gap, slide)"""
        rk, push = self.scale(size)
        hit = {g: [] for g in self.bvh}
        best = {g: (1e9, None) for g in self.bvh}
        for pi, (mz, ax) in enumerate(self.points):
            d = launch_dir(ax, self.G, tilt)
            R = pose_basis(d)
            Ri = R.transposed()
            for i in range(steps + 1):
                at = mz + d * push * i / steps
                tb = BVHTree.FromPolygons([at + R @ (v * rk) for v in self.rnd.V], self.rnd.F)
                for g, gb in self.bvh.items():
                    gmin = min((self.rnd.gap(Ri @ (q - at) / rk) for q in self.pts[g]), default=1e9) * rk
                    if tb.overlap(gb) or gmin < 0:
                        hit[g].append((pi, round(push * i / steps * self.S, 3), round(gmin, 4)))
                    elif gmin < best[g][0]:
                        best[g] = (gmin, round(push * i / steps * self.S, 3))
        return hit, best


# ------------------------------------------------------------------------------------------------- dbuild's gate
def scene_pieces(bpy, code, fid):
    """the launcher fid's own objects and everything else outside (the hull and the other parts), in the model frame"""
    dg = bpy.context.evaluated_depsgraph_get()
    out = {'launcher': ([], []), 'hull': ([], [])}
    coll = bpy.data.collections.get(code)
    for o in (coll.all_objects if coll else []):
        if o.type != 'MESH':
            continue
        V, F = out['launcher' if o.get('grp') == fid else 'hull']
        e = o.evaluated_get(dg)
        me = e.to_mesh()
        b = len(V)
        V.extend(o.matrix_world @ v.co for v in me.vertices)
        F.extend(tuple(i + b for i in p.vertices) for p in me.polygons)
        e.to_mesh_clear()
    return out


def gate(bpy, model, code, steps=32, log=print):
    """dbuild.py: the number of (torp launcher launch point, pulse size) pairs whose slide touches anything; 0 when there is no
    torp launcher. Pulses: 1.0 and the plain maximum (the game's torpedo cap, issue 2465)."""
    launchers = [f for f in model.get('features', []) if f.get('weapon') == 'torp' and f.get('muzzle')]
    if not launchers:
        return 0
    faction = code.split('_')[0]
    rv = load_round(faction)
    if rv is None:
        log('TORP_SWEEP: %s fires torpedoes but godot/fx/munition_bodies/%s_torp.glb is missing' % (code, faction))
        return len(launchers)
    rnd = Round(*rv)
    G = game()
    bad = 0
    for f in launchers:
        normal = f.get('normal') or (1, 0, 0)
        sw = Sweep(rnd, scene_pieces(bpy, code, f['id']), [(m, normal) for m in f['muzzle']], model['cls'], model['model_length'], G)
        for size in G['SIZES']:
            hit, best = sw.run(size, steps=steps)
            for pi in range(len(sw.points)):
                touched = {g: [h for h in hs if h[0] == pi] for g, hs in hit.items()}
                touched = {g: hs for g, hs in touched.items() if hs}
                if touched:
                    bad += 1
                    log('TORP_SWEEP %s launch point %d pulse %.2f touches %s' % (f['id'], pi, size,
                        '; '.join('%s at slide %s (gap %s)' % (g, hs[0][1], hs[0][2]) for g, hs in touched.items())))
            if not any(hit.values()):
                log('TORP_SWEEP %s pulse %.2f clear (closest: %s)' % (f['id'], size,
                    ', '.join('%s %.4f' % (g, b[0]) for g, b in best.items())))
    return bad
