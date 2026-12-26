"""Meridian Directorate (hegemony) Pick A death flipbook builder: death_meridian_arc_blast.

Issue 4631 redesign. Ryan rejected the issue 4580 bake: six even spokes read as a snowflake, AgX bleached it
white, and the middle was hollow. This one is staged as a capacitor bank failing:
- STRIKES is an uneven list of long whips. Each beat leaves through different sides of the ship and leaves most
  of the circle dark. No two frames share a path: the fine jag is redrawn every frame, the forks every second one.
- An arc flash sits on the breach for f00 to f04 and is gone by f06. It is a small torn knot of plasma throwing
  thick tongues of the same jagged lightning, never a round glow.
- Sparks fly out of the breach and off the whips along the strike directions, as curved tapering streaks.
- Colour is spectral. See SPECTRAL below for why the red channel is negative.
"""
from __future__ import annotations

import math
import pathlib
import random
import time

import bpy

import common
from specs import ASSETS

ASSET_KEY = "death_meridian_arc_blast"
SEED = 463123
FRAMES = 16
# Nothing is drawn past this radius, so the widest glow still clears the tile edge at 2.0.
REACH_LIM = 1.62

# Scene-linear Rec.709 emission. AgX pulls every colour inside Rec.709 towards white as it gets brighter, so no
# ordinary blue comes out as electric cyan: it is dull teal when dim and white when bright. A real discharge is a line
# spectrum outside Rec.709, which here means red below zero. The comments give the 8-bit colour AgX Punchy returned.
SPECTRAL = {
    "core": (-0.60, 9.00, 15.50),  # 210, 239, 251: the icy filament
    "hot": (-3.00, 2.90, 9.40),  # 100, 212, 251
    "body": (-1.81, 1.59, 7.22),  # 62, 194, 248
    "rim": (-2.64, -0.30, 6.40),  # 11, 142, 241
    "halo": (-1.39, -0.46, 4.16),  # 8, 103, 222
}

# Stack from the camera down. The glow draws only where it is the first surface a ray meets, so nothing but the flash's
# small solid heart may sit above it.
Z_FLASH, Z_GLOW, Z_CORE, Z_SHEATH, Z_SPARK = 1.50, 1.10, 0.52, 0.36, 0.20

# Tube radii in tile units (4.0 across) by level: whip, fork, twig or crackle.
CORE_R = (0.0155, 0.0080, 0.0048)
CORE_THIN = 0.56  # share of that radius a bolt really draws, so the white stays a hairline inside the blue
SHEATH_R = (0.040, 0.021, 0.0125)
HALO_R = (0.170, 0.108, 0.068)

# angle: degrees, 0 is right and 90 is up. bend: sideways bow of the whip as a share of its reach.
# width: tube width per frame from `first`. broken: share of the whip missing, for the late snapped filaments.
STRIKES = (
    # f00 to f03: the breach. One long whip and a shorter split beside it, with one answer low on the other side.
    dict(name="a_long", first=0, angle=34, reach=1.50, bend=0.20, width=(1.20, 1.25, 1.00, 0.72, 0.42), forks=6),
    dict(name="a_split", first=0, angle=67, reach=0.86, bend=-0.24, width=(0.80, 0.88, 0.62), forks=3),
    dict(name="a_low", first=1, angle=204, reach=1.24, bend=-0.22, width=(1.05, 0.92, 0.66, 0.38), forks=4),
    dict(name="a_snap", first=2, angle=292, reach=0.60, bend=0.30, width=(0.70, 0.55), forks=2),
    # f04 to f07: it re-strikes up and to the right through paths the first beat never used.
    dict(name="b_long", first=4, angle=117, reach=1.48, bend=-0.24, width=(1.85, 1.25, 0.90, 0.58), forks=7),
    dict(name="b_right", first=4, angle=341, reach=1.28, bend=0.26, width=(1.70, 1.10, 0.74), forks=5),
    dict(name="b_split", first=5, angle=313, reach=0.74, bend=-0.20, width=(0.74, 0.66, 0.42), forks=3),
    # f07 to f10: a last heavy whip straight down and a short one up.
    dict(name="c_long", first=7, angle=249, reach=1.46, bend=0.24, width=(1.05, 1.12, 0.86, 0.60), forks=6),
    dict(name="c_up", first=8, angle=20, reach=1.02, bend=-0.28, width=(0.82, 0.70, 0.50), forks=4),
    # f10 to f15: filaments that have already snapped, dying in pieces.
    dict(name="d_left", first=10, angle=163, reach=1.32, bend=0.26, width=(0.78, 0.74, 0.66, 0.50), forks=7, broken=0.12),
    dict(name="d_low", first=11, angle=302, reach=1.12, bend=-0.24, width=(0.74, 0.70, 0.60, 0.46), forks=6, broken=0.16),
    dict(name="d_last", first=13, angle=78, reach=0.98, bend=0.30, width=(0.68, 0.60, 0.48), forks=5, broken=0.20),
)

# Size of the breach flash per frame. It shrinks and never fades, because a see-through flash turns grey. It is over by
# f06, so the whips own the rest of the clip.
FLASH_CURVE = (0.88, 1.00, 0.84, 0.66, 0.54, 0.14) + (0.0,) * 10
# Thick plasma tongues thrown from the breach per frame.
TONGUE_COUNT = (13, 14, 12, 10, 10, 3) + (0,) * 10
# Short bolts jumping around the breach per frame.
CRACKLE_COUNT = (15, 17, 14, 10, 8, 6, 5, 4, 4, 3, 2, 2, 1, 1, 0, 0)

# Spark bursts: (count, birth frame, where they start, spray half-angle in degrees, reach range, life range in frames).
SPARK_BURSTS = (
    (44, 0, "breach", 26.0, (0.55, 1.45), (4.0, 9.5)),
    (4, 1, "front", 5.0, (1.56, 1.61), (10.0, 10.0)),
    (22, 4, "b_long", 46.0, (0.24, 0.62), (4.0, 7.5)),
    (18, 4, "b_right", 40.0, (0.30, 0.76), (3.5, 6.0)),
    (18, 8, "c_long", 50.0, (0.22, 0.58), (3.5, 7.0)),
)
# The breach sprays through the holes the first strikes tore, not evenly round the circle.
BREACH_VECTORS = (34.0, 34.0, 60.0, 204.0, 204.0, 292.0)


def _math(nt, op: str, a, b=None, clamp: bool = False):
    node = nt.nodes.new("ShaderNodeMath")
    node.operation = op
    node.use_clamp = clamp
    for sock, val in zip(node.inputs, (a, b)):
        if val is None:
            continue
        if isinstance(val, (int, float)):
            sock.default_value = float(val)
        else:
            nt.links.new(val, sock)
    return node.outputs[0]


def _smooth(nt, value, lo: float, hi: float):
    node = nt.nodes.new("ShaderNodeMapRange")
    node.interpolation_type = "SMOOTHSTEP"
    node.inputs["From Min"].default_value = float(lo)
    node.inputs["From Max"].default_value = float(hi)
    nt.links.new(value, node.inputs["Value"])
    return node.outputs["Result"]


def _spectral(nt, rgb):
    """A colour with negative red. Colour sockets clamp at zero, so it travels as a vector."""
    node = nt.nodes.new("ShaderNodeCombineXYZ")
    for sock, val in zip(node.inputs, rgb):
        sock.default_value = float(val)
    return node.outputs[0]


def _mix_rgb(nt, fac, a, b):
    node = nt.nodes.new("ShaderNodeMix")
    node.data_type = "VECTOR"
    node.clamp_factor = True
    sockets = {s.identifier: s for s in node.inputs}
    nt.links.new(fac, sockets["Factor_Float"])
    nt.links.new(a, sockets["A_Vector"])
    nt.links.new(b, sockets["B_Vector"])
    return next(s for s in node.outputs if s.identifier == "Result_Vector")


def _new_material(name: str):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    mat.node_tree.nodes.clear()
    return mat, mat.node_tree


def _finish_material(nt, colour, alpha):
    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(colour, em.inputs["Color"])
    em.inputs["Strength"].default_value = 1.0
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix = nt.nodes.new("ShaderNodeMixShader")
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    nt.links.new(alpha, mix.inputs["Fac"])
    nt.links.new(tr.outputs[0], mix.inputs[1])
    nt.links.new(em.outputs[0], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs["Surface"])


def _facing(nt):
    """1 on a tube's centre line, 0 on its edge, 0 on its far side. The camera looks straight down Z."""
    geo = nt.nodes.new("ShaderNodeNewGeometry")
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(geo.outputs["Normal"], sep.inputs[0])
    front = _math(nt, "SUBTRACT", 1.0, geo.outputs["Backfacing"])
    return _math(nt, "MULTIPLY", _math(nt, "ABSOLUTE", sep.outputs["Z"]), front)


def _object_opacity(nt):
    return nt.nodes.new("ShaderNodeObjectInfo").outputs["Alpha"]


def _make_materials() -> dict:
    mats = {}

    mat, nt = _new_material("meridian_core")
    face = _facing(nt)
    colour = _mix_rgb(nt, _smooth(nt, face, 0.15, 0.70), _spectral(nt, SPECTRAL["hot"]), _spectral(nt, SPECTRAL["core"]))
    _finish_material(nt, colour, _math(nt, "MULTIPLY", _smooth(nt, face, 0.0, 0.12), _object_opacity(nt)))
    mats["core"] = mat

    # Opaque out to 80 percent of its width, so the packed optical depth stays hot, then a quick soft edge.
    mat, nt = _new_material("meridian_sheath")
    face = _facing(nt)
    inner = _mix_rgb(nt, _smooth(nt, face, 0.35, 0.92), _spectral(nt, SPECTRAL["rim"]), _spectral(nt, SPECTRAL["body"]))
    colour = _mix_rgb(nt, _smooth(nt, face, 0.88, 1.0), inner, _spectral(nt, SPECTRAL["hot"]))
    _finish_material(nt, colour, _math(nt, "MULTIPLY", _smooth(nt, face, 0.02, 0.58), _object_opacity(nt)))
    mats["sheath"] = mat

    # The glow is a relief map (see _ArcRig.glow): the closer to an arc, the higher the surface. The first surface under a
    # pixel is therefore the brightest glow there, and only that one draws. Summing them all would build the fog Ryan has
    # already turned down.
    mat, nt = _new_material("meridian_halo")
    attrs = {}
    for name in ("arc_near", "arc_power"):
        node = nt.nodes.new("ShaderNodeAttribute")
        node.attribute_name = name
        attrs[name] = node.outputs["Fac"]
    near = attrs["arc_near"]
    depth = nt.nodes.new("ShaderNodeLightPath").outputs["Transparent Depth"]
    first = _math(nt, "LESS_THAN", depth, 0.5)
    alpha = _math(nt, "MULTIPLY", _math(nt, "POWER", near, 1.8), 0.66)
    # Open along the arc itself, where the sheath is already solid, so the glow never tints the icy filament blue.
    alpha = _math(nt, "MULTIPLY", alpha, _math(nt, "SUBTRACT", 1.0, _smooth(nt, near, 0.84, 0.94)))
    alpha = _math(nt, "MULTIPLY", _math(nt, "MULTIPLY", alpha, first), attrs["arc_power"])
    colour = _mix_rgb(nt, _smooth(nt, near, 0.20, 0.80), _spectral(nt, SPECTRAL["halo"]), _spectral(nt, SPECTRAL["rim"]))
    _finish_material(nt, colour, alpha)
    mats["halo"] = mat

    # The breach flash. "breach_heat" runs from 1 at the breach to 0 on the torn outline, broken up by 4D noise.
    # (Not "heat": Cycles keeps that name for smoke simulations and reads zero from a mesh.)
    mat, nt = _new_material("meridian_flash")
    attr = nt.nodes.new("ShaderNodeAttribute")
    attr.attribute_name = "breach_heat"
    pos = nt.nodes.new("ShaderNodeNewGeometry").outputs["Position"]
    noise = nt.nodes.new("ShaderNodeTexNoise")
    noise.noise_dimensions = "4D"
    noise.inputs["Scale"].default_value = 26.0
    noise.inputs["Detail"].default_value = 5.0
    noise.inputs["Roughness"].default_value = 0.62
    noise.inputs["Distortion"].default_value = 1.6
    nt.links.new(pos, noise.inputs["Vector"])
    nt.links.new(nt.nodes.new("ShaderNodeObjectInfo").outputs["Random"], noise.inputs["W"])
    tear = _math(nt, "MULTIPLY", _math(nt, "SUBTRACT", noise.outputs[0], 0.5), 0.85)
    heat = _math(nt, "ADD", attr.outputs["Fac"], _math(nt, "MULTIPLY", tear, _smooth(nt, attr.outputs["Fac"], 0.0, 0.30)))
    colour = _mix_rgb(nt, _smooth(nt, heat, 0.04, 0.20), _spectral(nt, SPECTRAL["rim"]), _spectral(nt, SPECTRAL["body"]))
    colour = _mix_rgb(nt, _smooth(nt, heat, 0.12, 0.28), colour, _spectral(nt, SPECTRAL["hot"]))
    colour = _mix_rgb(nt, _smooth(nt, heat, 0.22, 0.44), colour, _spectral(nt, SPECTRAL["core"]))
    _finish_material(nt, colour, _math(nt, "MULTIPLY", _smooth(nt, heat, 0.02, 0.12), _object_opacity(nt)))
    mats["flash"] = mat
    return mats


def _inside(x: float, y: float) -> tuple[float, float]:
    r = math.hypot(x, y)
    if r <= REACH_LIM:
        return x, y
    return x * REACH_LIM / r, y * REACH_LIM / r


def _jag(pts, roughs, rng: random.Random):
    """Midpoint displacement, one roughness per split. Finer splits are calmer, so a bolt snaps instead of crumpling."""
    for rough in roughs:
        out = [pts[0]]
        for a, b in zip(pts, pts[1:]):
            dx, dy = b[0] - a[0], b[1] - a[1]
            k = max(-2.0 * rough, min(2.0 * rough, rng.gauss(0.0, rough)))
            out.append(((a[0] + b[0]) * 0.5 - dy * k, (a[1] + b[1]) * 0.5 + dx * k))
            out.append(b)
        pts = out
    return [_inside(x, y) for x, y in pts]


def _eased(pts, radius):
    """The path a tube of `radius(u)` follows round a bolt: every second point, plus each corner that would carry the
    white filament out of the tube. A wide tube folds on tight jags, and a thin one must follow them."""
    out = [pts[0]]
    last = len(pts) - 1
    for k in range(1, last):
        (ax, ay), (x, y), (bx, by) = pts[k - 1], pts[k], pts[k + 1]
        off = abs((bx - ax) * (y - ay) - (by - ay) * (x - ax)) / max(1e-9, math.hypot(bx - ax, by - ay))
        if k % 2 == 0 or off > 0.35 * radius(k / last):
            out.append(pts[k])
    return out + [pts[-1]]


def _rounded(pts, radius: float):
    """The same path with extra points near both ends and a width factor that closes each end as a half sphere."""
    s = [0.0]
    for a, b in zip(pts, pts[1:]):
        s.append(s[-1] + math.hypot(b[0] - a[0], b[1] - a[1]))
    total = s[-1]
    radius = min(radius, total * 0.5)
    ends = [radius * f for f in (0.0, 0.04, 0.14, 0.32, 0.60, 1.0)]
    stops = sorted(set(ends + [total - e for e in ends] + [d for d in s if radius < d < total - radius]))
    out, close = [], []
    k = 0
    for d in stops:
        while k < len(s) - 2 and s[k + 1] < d:
            k += 1
        f = (d - s[k]) / max(1e-9, s[k + 1] - s[k])
        out.append((pts[k][0] + (pts[k + 1][0] - pts[k][0]) * f, pts[k][1] + (pts[k + 1][1] - pts[k][1]) * f))
        edge = min(1.0, min(d, total - d) / max(1e-9, radius))
        close.append((d / max(1e-9, total), math.sqrt(max(0.0, 1.0 - (1.0 - edge) ** 2))))
    return out, close


def _tube(name: str, pts, z: float, bevel: float, widths, mat, opacity: float, res: int = 3, round_ends: bool = False):
    cu = bpy.data.curves.new(name, "CURVE")
    cu.dimensions = "3D"
    cu.bevel_depth = float(bevel)
    cu.bevel_resolution = res
    cu.use_fill_caps = True
    if round_ends:
        pts, close = _rounded(pts, bevel * 0.5 * (widths(0.0) + widths(1.0)))
    else:
        close = [(k / max(1, len(pts) - 1), 1.0) for k in range(len(pts))]
    sp = cu.splines.new("POLY")
    sp.points.add(len(pts) - 1)
    for k, ((x, y), (u, shut)) in enumerate(zip(pts, close)):
        sp.points[k].co = (x, y, z, 1.0)
        sp.points[k].radius = max(0.02, float(widths(u)) * shut)
    cu.materials.append(mat)
    ob = bpy.data.objects.new(name, cu)
    ob.color = (1.0, 1.0, 1.0, float(opacity))
    ob.hide_render = True
    bpy.context.scene.collection.objects.link(ob)
    return ob


class _ArcRig:
    """Every bolt of every frame, built once: a core tube, a sheath tube and a share of the frame's glow relief."""

    def __init__(self, mats: dict):
        self.mats = mats
        self.by_frame = [[] for _ in range(FRAMES)]
        self.relief = [([], [], [], []) for _ in range(FRAMES)]  # verts, faces, arc_near, arc_power
        self.specs = []
        self.paths = {}

    def bolt(self, frame: int, level: int, pts, width: float, tip: float, opacity: float = 1.0, halo: float = 1.0,
             torn: bool = False):
        n = len(self.specs)
        rng = random.Random(SEED * 7 + n)
        beads = [rng.uniform(0.84, 1.16) for _ in range(9)]

        def widths(u: float) -> float:
            at = u * (len(beads) - 1)
            k = min(len(beads) - 2, int(at))
            bead = beads[k] + (beads[k + 1] - beads[k]) * (at - k)
            fall = 0.10 + 0.90 * min(1.0, u / 0.30, (1.0 - u) / 0.30) if torn else 1.0 - (1.0 - tip) * u**0.85
            return width * bead * fall

        tag = f"meridian_f{frame:02d}_l{level}_{n:04d}"
        core = _tube(tag + "_core", pts, Z_CORE, CORE_R[level], lambda u: CORE_THIN * widths(u), self.mats["core"], opacity)
        course = _eased(pts, lambda u: SHEATH_R[level] * widths(u))
        sheath = _tube(tag + "_sheath", course, Z_SHEATH, SHEATH_R[level], widths, self.mats["sheath"], opacity, round_ends=True)
        self.by_frame[frame] += [core, sheath]
        self.glow(frame, course, lambda u: HALO_R[level] * halo * (0.30 + 0.70 * widths(u)), opacity)
        self.specs.append(dict(level=level, frame=frame, base_pts=pts, core=core, corona=sheath))

    def glow(self, frame: int, pts, radius, power: float):
        """Add one bolt to the frame's glow relief: a cone on every point and a ridge along every segment."""
        verts, faces, nears, powers = self.relief[frame]

        def add(x, y, near):
            verts.append((x, y, Z_GLOW + 0.20 * near * power))
            nears.append(near)
            powers.append(power)
            return len(verts) - 1

        last = len(pts) - 1
        radii = [radius(k / max(1, last)) for k in range(len(pts))]
        # The two ends stay under the level where the glow opens for the filament. The filament is a point there, so an
        # open glow would leave a black pinhole at every tip.
        crest = [0.80 if k in (0, last) else 1.0 for k in range(len(pts))]
        for (x, y), r, near in zip(pts, radii, crest):
            tip = add(x, y, near)
            ring = [add(x + r * math.cos(math.tau * a / 14), y + r * math.sin(math.tau * a / 14), 0.0) for a in range(14)]
            faces.extend((tip, ring[a], ring[(a + 1) % 14]) for a in range(14))
        for a, b, ra, rb, na, nb in zip(pts, pts[1:], radii, radii[1:], crest, crest[1:]):
            dx, dy = b[0] - a[0], b[1] - a[1]
            length = math.hypot(dx, dy)
            if length < 1e-6:
                continue
            nx, ny = -dy / length, dx / length
            a0, b0 = add(a[0], a[1], na), add(b[0], b[1], nb)
            for side in (1.0, -1.0):
                a1 = add(a[0] + nx * ra * side, a[1] + ny * ra * side, 0.0)
                b1 = add(b[0] + nx * rb * side, b[1] + ny * rb * side, 0.0)
                faces.extend(((a0, b0, b1), (a0, b1, a1)))

    def finish(self):
        """Turn each frame's glow relief into one mesh, once every bolt is in."""
        for frame, (verts, faces, nears, powers) in enumerate(self.relief):
            if not verts:
                continue
            me = bpy.data.meshes.new(f"meridian_glow_{frame:02d}")
            me.from_pydata(verts, [], faces)
            for name, values in (("arc_near", nears), ("arc_power", powers)):
                me.attributes.new(name, "FLOAT", "POINT").data.foreach_set("value", values)
            me.materials.append(self.mats["halo"])
            ob = bpy.data.objects.new(me.name, me)
            ob.hide_render = True
            bpy.context.scene.collection.objects.link(ob)
            self.by_frame[frame].append(ob)

    def pose(self, i: int):
        for frame, objs in enumerate(self.by_frame):
            for ob in objs:
                ob.hide_render = frame != i


def _whip_path(strike: dict, frame: int):
    """The whip's own bowed course holds for its beat and sways a little. The fine jag is new every frame."""
    rng = random.Random(f"{SEED}:{strike['name']}")
    age = frame - strike["first"]
    ang = math.radians(strike["angle"] + rng.uniform(-3.0, 3.0))
    reach = strike["reach"]
    ux, uy = math.cos(ang), math.sin(ang)
    bow = strike["bend"] * reach * (1.0 + 0.16 * age)
    root = (rng.uniform(-0.04, 0.04), rng.uniform(-0.04, 0.04))
    course = []
    for u, side in ((0.0, 0.0), (0.24, 0.62), (0.52, 0.94), (0.78, 0.40), (1.0, -0.12)):
        side += rng.uniform(-0.16, 0.16) if 0.0 < u < 1.0 else 0.0
        course.append((root[0] * (1.0 - u) + ux * reach * u - uy * bow * side, root[1] * (1.0 - u) + uy * reach * u + ux * bow * side))
    coarse = _jag(course, (0.20, 0.19), rng)
    return _jag(coarse, (0.19, 0.15), random.Random(f"{SEED}:{strike['name']}:{frame}"))


def _pieces(pts, broken: float, rng: random.Random):
    """Cut a snapped filament into runs with gaps between them."""
    if broken <= 0.0:
        return [pts]
    out = []
    k = int(len(pts) * rng.uniform(0.16, 0.30))
    while k < len(pts) - 5:
        run = rng.randint(len(pts) // 6, len(pts) // 3)
        out.append(pts[k : k + run])
        k += run + max(3, int(run * broken * rng.uniform(1.0, 2.2)))
    return [p for p in out if len(p) >= 9]


def _branch(pts, k: int, turn: float, length: float, roughs, rng: random.Random):
    """A branch leaves point k in the bolt's own direction of travel, turned by `turn` radians."""
    a, b = pts[max(0, k - 5)], pts[min(len(pts) - 1, k + 5)]
    ang = math.atan2(b[1] - a[1], b[0] - a[0]) + turn
    x, y = pts[k]
    curl = turn * rng.uniform(-0.35, 0.15)
    mid = (x + math.cos(ang) * length * 0.5, y + math.sin(ang) * length * 0.5)
    end = (mid[0] + math.cos(ang + curl) * length * 0.5, mid[1] + math.sin(ang + curl) * length * 0.5)
    return _jag([(x, y), mid, end], roughs, rng), ang


def _build_arcs(mats: dict) -> _ArcRig:
    rig = _ArcRig(mats)
    for strike in STRIKES:
        broken = strike.get("broken", 0.0)
        for age, width in enumerate(strike["width"]):
            frame = strike["first"] + age
            pts = _whip_path(strike, frame)
            rig.paths[(strike["name"], frame)] = pts
            rng = random.Random(f"{SEED}:{strike['name']}:cut:{frame}")
            opacity = 1.0 if width >= 0.45 else 0.55 + width
            for run in _pieces(pts, broken, rng):
                rig.bolt(frame, 0, run, width, 0.30, opacity, torn=broken > 0.0)

            # New forks every second frame. A dying whip sheds them before it goes.
            deal = random.Random(f"{SEED}:{strike['name']}:forks:{age // 2}")
            fine = random.Random(f"{SEED}:{strike['name']}:fine:{frame}")
            live = max(1, round(strike["forks"] * min(1.0, 0.35 + 0.65 * width)))
            lean = deal.choice((-1.0, 1.0))
            for f in range(strike["forks"]):
                at = deal.uniform(0.22, 0.90)
                side = lean if deal.random() < 0.66 else -lean
                turn = side * math.radians(deal.uniform(22.0, 58.0))
                length = strike["reach"] * deal.uniform(0.18, 0.46) * (1.15 - 0.45 * at)
                twigs = [(deal.uniform(0.30, 0.86), deal.choice((-1.0, 1.0)) * deal.uniform(0.42, 0.95), deal.uniform(0.26, 0.52))
                         for _ in range(2 if length > 0.26 else 1)]
                if f >= live:
                    continue
                f_width = (0.62 + 0.46 * width) * deal.uniform(0.80, 1.20)
                f_pts, _ = _branch(pts, int(at * (len(pts) - 1)), turn, length, (0.17, 0.16, 0.13, 0.10), fine)
                rig.bolt(frame, 1, f_pts, f_width, 0.32, opacity)
                for t_at, t_turn, share in twigs:
                    t_pts, _ = _branch(f_pts, int(t_at * (len(f_pts) - 1)), t_turn, length * share, (0.18, 0.15, 0.12), fine)
                    rig.bolt(frame, 2, t_pts, f_width, 0.40, opacity)

    # Tongues of plasma: the same jagged bolt, three times as thick at the breach and drawn out to a point.
    for frame, count in enumerate(TONGUE_COUNT):
        rng = random.Random(f"{SEED}:tongue:{frame}")
        live = [s["angle"] for s in STRIKES if 0 <= frame - s["first"] < len(s["width"])]
        power = FLASH_CURVE[frame]
        for c in range(count):
            ang = math.radians(rng.choice(live) + rng.gauss(0.0, 26.0) if c < count * 0.6 else rng.uniform(0.0, 360.0))
            reach = (0.22 + 0.42 * power * rng.random() ** 1.3) * (1.25 if c < count * 0.6 else 0.80)
            r0 = rng.uniform(0.0, 0.05)
            start = (math.cos(ang + 1.3) * r0, math.sin(ang + 1.3) * r0)
            end = (math.cos(ang) * reach, math.sin(ang) * reach)
            path = _jag([start, end], (0.16, 0.19, 0.18, 0.13), rng)
            rig.bolt(frame, 0, path, (0.9 + 1.4 * power) * rng.uniform(0.70, 1.15), 0.06, halo=0.70)

    # Short bolts that hop from one torn edge of the breach to another. They lean towards the live whips.
    for frame, count in enumerate(CRACKLE_COUNT):
        rng = random.Random(f"{SEED}:crackle:{frame}")
        live = [s["angle"] for s in STRIKES if 0 <= frame - s["first"] < len(s["width"])]
        flash = FLASH_CURVE[frame]
        for c in range(count):
            ang = math.radians(rng.choice(live) + rng.gauss(0.0, 52.0)) if live else rng.uniform(0.0, math.tau)
            r0 = rng.uniform(0.02, 0.16)
            hop = rng.uniform(0.16, 0.34) + 0.20 * flash * rng.random()
            start = (math.cos(ang) * r0, math.sin(ang) * r0)
            heading = ang + rng.gauss(0.0, 0.75)
            end = (start[0] + math.cos(heading) * hop, start[1] + math.sin(heading) * hop)
            big = c < count * 0.4
            rig.bolt(frame, 1 if big else 2, _jag([start, end], (0.24, 0.20, 0.17, 0.13), rng), rng.uniform(0.75, 1.25), 0.35, halo=0.8)
    rig.finish()
    return rig


def _build_flash(mats: dict):
    """The hot knot the tongues grow from: two small torn stars per frame with many short uneven points."""
    by_frame = [[] for _ in range(FRAMES)]
    for frame, power in enumerate(FLASH_CURVE):
        if power <= 0.0:
            continue
        live = [s["angle"] for s in STRIKES if 0 <= frame - s["first"] < len(s["width"])]
        for layer in range(2):
            rng = random.Random(f"{SEED}:flash:{frame}:{layer}")
            size = (0.08 + 0.20 * power) * (1.0 if layer == 0 else 0.70)
            points = []
            ang = rng.uniform(0.0, 360.0)
            swept = 0.0
            while swept < 338.0:
                near = min((abs((ang - a + 180.0) % 360.0 - 180.0) for a in live), default=180.0)
                long = rng.uniform(1.15, 1.75) if near < 24.0 else rng.uniform(0.55, 1.10)
                points.append((ang, size * long))
                step = rng.uniform(7.0, 24.0)
                points.append((ang + step * rng.uniform(0.35, 0.65), size * rng.uniform(0.38, 0.62)))
                ang += step
                swept += step
            ring = [(math.cos(math.radians(a)) * r, math.sin(math.radians(a)) * r) for a, r in points]
            ring = _jag(ring + [ring[0]], (0.13, 0.12), rng)[:-1]
            off = (rng.uniform(-0.035, 0.035), rng.uniform(-0.035, 0.035))
            z = Z_FLASH + 0.05 * layer
            verts = [(off[0], off[1], z)] + [(x + off[0], y + off[1], z) for x, y in ring]
            count = len(ring)
            me = bpy.data.meshes.new(f"meridian_flash_{frame:02d}_{layer}")
            me.from_pydata(verts, [], [(0, 1 + k, 1 + (k + 1) % count) for k in range(count)])
            heat = me.attributes.new("breach_heat", "FLOAT", "POINT")
            heat.data[0].value = 1.0
            me.materials.append(mats["flash"])
            ob = bpy.data.objects.new(me.name, me)
            ob.color = (1.0, 1.0, 1.0, 1.0)
            ob.hide_render = True
            bpy.context.scene.collection.objects.link(ob)
            by_frame[frame].append(ob)

    def pose(i: int):
        for frame, objs in enumerate(by_frame):
            for ob in objs:
                ob.hide_render = frame != i

    return [ob for objs in by_frame for ob in objs], pose


STREAK_POINTS = 7
SPARK_R = (0.0036, 0.0105)  # filament and sheath


def _streak(u: float) -> float:
    """Spark width from tail to head: a needle, widest a little ahead of the middle."""
    return 0.08 + 0.92 * math.sin(math.pi * u**1.35) ** 0.8


def _build_sparks(mats: dict, paths: dict):
    """Weld sparks as tapering streaks along their own curved flight, thrown where the arcs strike."""
    sparks = []
    for count, birth, source, spray, reach, life in SPARK_BURSTS:
        for _ in range(count):
            n = len(sparks)
            rng = random.Random(f"{SEED}:spark:{n}")
            if source == "breach":
                origin = (rng.uniform(-0.05, 0.05), rng.uniform(-0.05, 0.05))
                ang = math.radians(rng.choice(BREACH_VECTORS) + rng.gauss(0.0, spray))
            elif source == "front":
                origin = (0.0, 0.0)
                ang = math.radians((-4.0, 186.0)[n % 2] + rng.uniform(-spray, spray))
            else:
                pts = paths[(source, birth)]
                k = rng.randint(len(pts) // 3, len(pts) - 6)
                origin = pts[k]
                ang = math.atan2(pts[k + 5][1] - pts[k][1], pts[k + 5][0] - pts[k][0]) + math.radians(rng.gauss(0.0, spray))
            start = birth + (0.0 if source == "front" else rng.uniform(0.0, 1.4))
            size = 1.0 if source == "front" else rng.choice((0.62, 0.75, 0.9, 1.0, 1.35))
            flat = [(0.0, 0.01 * k) for k in range(STREAK_POINTS)]
            core = _tube(f"meridian_spark_{n:03d}_core", flat, Z_SPARK + 0.04, SPARK_R[0] * size, _streak, mats["core"], 1.0, res=2)
            sheath = _tube(f"meridian_spark_{n:03d}_sheath", flat, Z_SPARK, SPARK_R[1] * size, _streak, mats["sheath"], 1.0, res=2)
            sparks.append(dict(
                core=core, sheath=sheath, origin=origin, ang=ang, start=start, life=rng.uniform(*life),
                reach=rng.uniform(*reach), bend=rng.choice((-1.0, 1.0)) * rng.uniform(0.04, 0.30),
            ))

    def at(s: dict, age: float):
        go = (1.0 - math.exp(-2.2 * age)) / (1.0 - math.exp(-2.2))
        x, y = s["reach"] * go, s["reach"] * s["bend"] * go * go
        ca, sa = math.cos(s["ang"]), math.sin(s["ang"])
        return _inside(s["origin"][0] + x * ca - y * sa, s["origin"][1] + x * sa + y * ca)

    def pose(i: int):
        for s in sparks:
            head = (i + 0.5 - s["start"]) / s["life"]
            hide = head <= 0.0 or head > 1.0
            s["core"].hide_render = s["sheath"].hide_render = hide
            if hide:
                continue
            tail = max(0.0, head - 1.35 / s["life"])
            ends = [at(s, tail), at(s, head)]
            length = math.hypot(ends[1][0] - ends[0][0], ends[1][1] - ends[0][1])
            slim = min(1.0, length / (12.0 * SPARK_R[1]))
            fade = 1.0 - max(0.0, head - 0.62) / 0.38 * 0.75
            for ob in (s["core"], s["sheath"]):
                ob.color[3] = fade
                pts = ob.data.splines[0].points
                for k in range(STREAK_POINTS):
                    u = k / (STREAK_POINTS - 1)
                    x, y = at(s, tail + (head - tail) * u)
                    pts[k].co = (x, y, pts[k].co[2], 1.0)
                    pts[k].radius = _streak(u) * slim

    return [s["core"] for s in sparks], pose


def _build_scene(sc) -> dict:
    """Everything is self-lit, so the scene needs no lamps."""
    common.setup_ortho_camera(sc)
    common.setup_world(sc, color=(0.0, 0.0, 0.0), strength=0.0)
    mats = _make_materials()
    rig = _build_arcs(mats)
    flash_objs, pose_flash = _build_flash(mats)
    spark_objs, pose_sparks = _build_sparks(mats, rig.paths)

    def pose(i: int):
        rig.pose(i)
        pose_flash(i)
        pose_sparks(i)

    return dict(
        scene=sc,
        domain=None,
        domain_settings=None,
        arc_specs=rig.specs,
        flash=flash_objs,
        sparks=spark_objs,
        pose=pose,
    )


def build_scene_for_inspection() -> dict:
    return _build_scene(common.reset_scene(frame_end=ASSETS[ASSET_KEY]["sim_frames"]))


def run(
    out_dir: pathlib.Path,
    *,
    phase: str = "all",
    tile: int = 512,
    samples: int = 64,
    resolution: int = 0,
    cpu: bool = False,
    frame_indices: list[int] | None = None,
) -> dict:
    # No simulation here, so `resolution` is ignored and the "sim" phase only answers the staged jobs that ask for it.
    spec = ASSETS[ASSET_KEY]
    folder = out_dir / ASSET_KEY
    folder.mkdir(parents=True, exist_ok=True)
    if phase == "sim":
        return dict(asset=ASSET_KEY, faction_id=spec["faction_id"], phase="sim", resolution=0, noise_scale=0, sim_seconds=0.0)

    t0 = time.monotonic()
    sc = common.reset_scene(frame_end=spec["sim_frames"])
    backend, devices = common.setup_cycles(
        sc,
        tile,
        cpu=cpu,
        samples=samples,
        denoise=spec["use_denoising"],
        # A ray through the knot at the breach crosses hundreds of clear surfaces. The default 16 would leave holes.
        transparent_max_bounces=1024,
        seed=SEED,
    )
    # Never end a clear ray at random. That is the only noise this scene could have, and it shows as grain in the blue.
    sc.cycles.min_transparent_bounces = 1024
    pose = _build_scene(sc)["pose"]

    indices = frame_indices if frame_indices is not None else list(range(len(spec["sample_frames"])))
    rt0 = time.monotonic()
    for i in indices:
        sc.frame_set(spec["sample_frames"][i])
        pose(i)
        sc.render.filepath = str(folder / f"lit_{i:02d}.png")
        bpy.ops.render.render(write_still=True)
    render_seconds = time.monotonic() - rt0

    mode = "cpu-selftest" if cpu else f"{backend.lower()}-full"
    print(f"BAKE_DONE {ASSET_KEY} mode={mode} backend={backend} tile={tile} render={render_seconds:.1f}s", flush=True)
    return dict(
        asset=ASSET_KEY,
        faction_id=spec["faction_id"],
        faction_name=spec["faction_name"],
        mode=mode,
        status="selftest_cpu" if cpu else "baked_gpu",
        backend=backend,
        device=devices,
        resolution=0,
        noise_scale=0,
        tile=tile,
        samples=samples,
        frames=len(indices),
        sim_seconds=0.0,
        render_seconds=round(render_seconds, 2),
        total_seconds=round(time.monotonic() - t0, 2),
        channels=list(spec["channels"]),
    )
