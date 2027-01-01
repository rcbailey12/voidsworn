"""Cut the 18 cold wrecks from the evaluated V3 sheets. No ship export.

Blender 4.5 background mode, with Pillow, scipy and manifold3d 4.0.0 in its
Python environment (or set SCRAP_DEPS to a private pip --target directory).
blender -b --factory-startup -t 4 --python-exit-code 1 -P tools/blender/vfx/build_debris_scraps_1362.py
"""

import collections
import hashlib
import importlib
import json
import math
import os
import struct
import sys
import tempfile
from functools import lru_cache
from pathlib import Path

import bmesh
import bpy
import numpy as np
from mathutils.bvhtree import BVHTree
from PIL import Image
from scipy.spatial import cKDTree

sys.dont_write_bytecode = True
if os.getenv("SCRAP_DEPS"):
    sys.path.insert(0, os.environ["SCRAP_DEPS"])
import manifold3d as md

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[2]
KITS = REPO / "tools" / "blender" / "kits"
R209 = REPO / "tools" / "blender" / "r209"
OUT_ROOT = REPO / "godot" / "world" / "wreckage"

for _p in (str(KITS), str(KITS / "shared"), str(R209)):
    if _p not in sys.path:
        sys.path.insert(0, _p)

TEX_RES = 512
TARGET_RADIUS = 0.976
MIN_TRIS = 1200
SHEETS = KITS.parent / "build_sheets" / "ships"
sys.path.insert(0, str(SHEETS))
sys.path.insert(0, str(SHEETS.parent))
import interior_trim
import paint_stack as ps
import variants

SHIP = {
    "voidsworn": "voidsworn_S11",
    "hegemony": "hegemony_H10",
    "corsair": "corsair_A20",
    "ithar": "ithar_GL1",
    "chorus": "chorus_C14",
    "deathless": "deathless_E15",
}

FACTIONS = ("voidsworn", "hegemony", "corsair", "ithar", "deathless", "chorus")
PIECES = ("armor_plate", "rib_frame", "conduit_module")

KIT_DIR_NAME = {
    "voidsworn": "voidsworn",
    "hegemony": "hegemony",
    "corsair": "hullbreakers",
    "ithar": "ithar",
    "deathless": "eclipse",
    "chorus": "chorus",
}


def force_cpu_only():
    """Lock Blender Cycles to CPU only so the RTX 5080 is never touched."""
    os.environ["PC_GPU_MODE"] = "none"
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    addon = bpy.context.preferences.addons.get("cycles")
    if addon is not None:
        prefs = addon.preferences
        prefs.compute_device_type = "NONE"
        for dev in prefs.devices:
            dev.use = dev.type == "CPU"


def extract(ship):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    force_cpu_only()
    K = variants.build(importlib.import_module(ship))
    bpy.context.view_layer.update()
    dg = bpy.context.evaluated_depsgraph_get()
    rows = []
    for o in K.coll.all_objects:
        if o.type != "MESH" or o.get("inside") or o.get("role") == "interior":
            continue
        ev = o.evaluated_get(dg)
        m = ev.to_mesh()
        m.calc_loop_triangles()

        def get(xs, key, n, dtype=np.float32):
            a = np.empty(len(xs) * n, dtype=dtype)
            xs.foreach_get(key, a)
            return a.reshape(len(xs), n)

        vs = get(m.vertices, "co", 3)
        mat = np.array(o.matrix_world)
        vs = (vs @ mat[:3, :3].T + mat[:3, 3]).astype("f")
        ts = get(m.loop_triangles, "vertices", 3, np.int32)
        ids = get(m.loop_triangles, "material_index", 1, np.int32).ravel()
        zones = [a.name for a in m.materials]
        attrs = {}
        for a in m.color_attributes:
            vals = get(a.data, "color", 4)
            if a.domain == "CORNER":
                vals = vals[np.unique(get(m.loops, "vertex_index", 1, np.int32).ravel(), return_index=True)[1]]
            attrs[a.name] = vals
        for a in m.attributes:
            if a.name.startswith("gw_") and a.domain == "POINT" and a.data_type == "FLOAT":
                attrs[a.name] = get(a.data, "value", 1)
        rows.append((o.name, o.get("role"), zones, vs, ts, ids, attrs))
        ev.to_mesh_clear()
    return rows


# Local bounds in the sheet's own frame (+X bow, +Z dorsal). Each spans
# several overlapping exterior assemblies, including the ship's signature trim.
CUTS = {
    "ithar": [
        (0.99, 0.54, -0.26, 2.65, 1.45, 0.65),
        (1.3, -1.28, -0.36, 2.68, -0.5, 0.47),
        (-4.83, -0.54, -0.44, -3.46, 0.33, 0.52),
    ],
    "voidsworn": [
        (-0.63, -0.09, 0.105, 0.43, 0.86, 0.51),
        (-2.46, 0.56, -0.34, -0.37, 1.22, 0.46),
        (-4.96, 0.19, -0.56, -3.65, 1.15, 0.5),
    ],
    "corsair": [
        (1.92, 2.52, -0.71, 5.43, 4.05, 1.24),
        (-3.82, -3.89, -1.33, -0.08, -2.38, 0.65),
        (-8.52, -2.74, -0.32, -6.38, -1.29, 1.32),
    ],
    "hegemony": [
        (3.2, 2.24, -0.86, 7.79, 4.2, 1.42),
        (-7.4, 2.16, -0.58, -3.01, 3.65, 1.32),
        (-10.8, 0.45, -1.48, -7.33, 3.7, 1.14),
    ],
    "deathless": [
        (5.3, 0.76, -0.08, 10.6, 2.59, 1.3),
        (-1.37, 1.61, -0.88, 3.77, 2.95, 1.86),
        (-10.93, -2.37, -0.98, -7.16, -0.21, 0.92),
    ],
    "chorus": [
        (3.9, 0.85, -0.41, 6.73, 4.02, 2.74),
        (-2.7, 3.57, -1.35, 1.91, 5.96, 1.43),
        (0.53, -1.86, 2.27, 4.82, 1.59, 4.51),
    ],
}


def cutter(bounds, index):
    # Serrated prism, then rake the break through the thickness too.
    lo, hi = np.array(bounds).reshape(2, 3)
    outline = [
        (0, 0.11),
        (0.23, -0.03),
        (0.31, 0.06),
        (0.4, 0.015),
        (0.56, 0.12),
        (0.63, 0.045),
        (0.69, 0.065),
        (0.92, -0.035),
        (1.04, 0.21),
        (0.92, 0.36),
        (0.97, 0.44),
        (0.86, 0.51),
        (1.03, 0.68),
        (0.91, 0.74),
        (0.94, 1.06),
        (0.67, 0.92),
        (0.58, 0.99),
        (0.54, 0.87),
        (0.36, 1.01),
        (0.18, 0.95),
        (-0.07, 1.02),
        (0.08, 0.7),
        (0.035, 0.63),
        (0.17, 0.53),
        (0.04, 0.48),
        (0.11, 0.36),
        (-0.035, 0.29),
    ]
    if index == 1:
        outline = [(1 - x, 1 - y) for x, y in outline]
    prism = md.CrossSection([np.array(outline)]).extrude(1)
    skew = np.array([[1, 0, 0.22, -0.11], [0, 1, -0.18, 0.09], [0.13, -0.16, 1, 0.02]])
    return prism.transform(skew).scale(hi - lo).translate(lo).as_original(2)


def closed_source(v, t, ids):
    # The sheet omits hidden backs on some plate/rivet batches. Seal those
    # boundary loops before the boolean. Never replace an exterior with a hull.
    def solid(v, t, ids):
        return md.Manifold(
            md.Mesh(
                v,
                t.astype("I"),
                face_id=ids.astype("I"),
                run_index=np.array([0, t.size], "I"),
                run_original_id=np.array([1], "I"),
            )
        )

    try:
        return solid(v, t, ids)
    except md.ManifoldError:
        me = bpy.data.meshes.new("Backs")
        me.from_pydata(v.tolist(), [], t.tolist())
        me.polygons.foreach_set("material_index", ids)
        bm = bmesh.new()
        bm.from_mesh(me)
        boundary = [e for e in bm.edges if e.is_boundary]
        bmesh.ops.holes_fill(bm, edges=boundary)
        bmesh.ops.triangulate(bm, faces=list(bm.faces))
        bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))
        bm.verts.index_update()
        tt = np.array([[a.index for a in f.verts] for f in bm.faces])
        ii = np.array([f.material_index for f in bm.faces])
        bm.free()
        bpy.data.meshes.remove(me)
        return solid(v, tt, ii)


def slice_sources(rows, tool):
    lo, hi = np.array(tool.bounding_box()).reshape(2, 3)
    size = max(hi - lo)
    parts = []
    for row in rows:
        name, _role, _zones, v, t, ids, _attrs = row
        if not len(t) or (v.min(0) > hi).any() or (v.max(0) < lo).any():
            continue
        try:
            solid = closed_source(v, t, ids)
            clipped = solid ^ tool
            for shell in clipped.decompose():
                if shell.volume() > size**3 * 1e-9 and shell.surface_area() > size**2 * 0.000018:
                    parts.append((shell, row))
        except md.ManifoldError:
            print("Omitting open decoration", name)
    return sorted(parts, key=lambda p: -p[0].surface_area())


def connected(parts, tolerance, limit):
    # Decimate before unwrapping. Preserve the boolean's face provenance,
    # reject collapsed slivers and keep only parts intersecting the assembly.
    shells = []
    reduced = (
        (q, row) for solid, row in parts for q in solid.simplify(tolerance).remove_degenerates().decompose()
    )
    for q, row in reduced:
        if q.is_empty() or q.volume() <= 0:
            continue
        mesh = q.to_mesh()
        v = mesh.vert_properties[:, :3].copy()
        t = mesh.tri_verts.copy()
        if len(v) < 4 or len(t) < 4:
            continue

        caps = np.repeat(np.array(mesh.run_original_id) == 2, np.diff(mesh.run_index) // 3)
        ids = np.array(mesh.face_id, dtype=int) if len(mesh.face_id) else np.zeros(len(t), int)
        ids[caps] = -1
        tree = BVHTree.FromPolygons(v.tolist(), t.tolist(), all_triangles=True)
        shells.append((v, t, ids, row, tree))
    if not shells:
        return []
    # The GL1's pearl ribbons stand proud of the slab. Seat the cut ends
    # against the glass where the rest of each long ribbon was sheared away.
    core = shells[0][-1]
    if shells[0][3][0].endswith("_mosaic_core"):
        for i, (v, t, ids, row, tree) in enumerate(shells):
            if not row[0].startswith("gl1_") or core.overlap(tree):
                continue
            d, vec = min(
                (
                    (hit[3], np.array(hit[0]) - p)
                    for p in v
                    if (hit := core.find_nearest(p, limit * 0.045))[0] is not None
                ),
                key=lambda pair: pair[0],
                default=(0, None),
            )
            if vec is not None:
                v += vec * (1 + limit * 0.003 / max(d, 1e-7))
                shells[i] = v, t, ids, row, BVHTree.FromPolygons(v.tolist(), t.tolist(), all_triangles=True)
    joined = [shells.pop(0)]
    for item in joined:
        pending = []
        for other in shells:
            if item[-1].overlap(other[-1]):
                joined.append(other)
            else:
                pending.append(other)
        shells = pending
    return joined


def build_chunk(rows, faction, index):
    bounds = CUTS[faction][index]
    tool = cutter(bounds, index)
    parts = slice_sources(rows, tool)
    span = max(np.subtract(bounds[3:], bounds[:3]))
    print("RAW", faction, index, len(parts), sum(p[0].num_tri() for p in parts), flush=True)
    for factor in (
        0.00022,
        0.00055,
        0.001,
        0.0016,
        0.0024,
        0.0036,
        0.005,
        0.006,
        0.007,
        0.008,
        0.009,
        0.01,
        0.014,
        0.02,
    ):
        pieces = connected(parts, span * factor, span)
        count = sum(len(p[1]) for p in pieces)
        print("LOD", factor, count, len(pieces), [p[3][0] for p in pieces[:4]], flush=True)
        # R553: keep lower detail floor only, no artificial upper triangle cap.
        if count >= MIN_TRIS:
            return pieces
    raise ValueError(f"No usable cut for {faction}/{PIECES[index]}")


def ribs(pieces, span, index):
    # Pick well-separated triangles on the actual boolean caps. A broken,
    # tapering strut starts below each face and kinks away from the tear.
    candidates = []
    for v, t, ids, row, _ in pieces[:6]:
        for a, b, c in v[t[ids < 0]]:
            normal = np.cross(b - a, c - a)
            area = np.linalg.norm(normal)
            if area > span**2 * 0.00008:
                candidates.append((area, (a + b + c) / 3, normal / area))
    anchors = []
    for _, point, n in sorted(candidates, key=lambda item: -item[0]):
        if any(np.linalg.norm(point - p) < span * 0.095 for p in anchors):
            continue
        anchors.append(point)
        x = np.cross(n, [0.31, 0.63, 0.49])
        x /= np.linalg.norm(x)
        y = np.cross(n, x)
        width = (0.012 + 0.003 * (len(anchors) % 3)) * span
        length = span * (0.055 + 0.016 * ((index + len(anchors)) % 4))
        verts = []
        for z, shift, scale in ((-0.2, 0, 1), (0.48, 0.12, 1), (1, -0.53, 0.75)):
            for i, (sx, sy) in enumerate(((-1, -1), (1, -1), (1, 1), (-1, 1))):
                torn = 0.26 if i in (1, 2) and z == 1 else 0
                verts.append(point + n * length * (z - torn) + width * (x * (sx * scale + shift) + y * sy * 0.45))
        faces = [(0, 2, 1), (0, 3, 2), (8, 9, 10), (8, 10, 11)]
        for i in range(8):
            j = i + 1 if i % 4 < 3 else i - 3
            faces.extend([(i, j, j + 4), (i, j + 4, i + 4)])
        yield np.array(verts), np.array(faces), np.full(len(faces), -2), None, None
        if len(anchors) == 5:
            break


def separate(v, gap):
    # Avoid sharing a welded game vertex across tiny boolean edges or
    # neighbouring parts at any of the three audited float precisions.
    for _ in range(30):
        pairs = sorted(cKDTree(v).query_pairs(gap))
        if not pairs:
            return
        for a, b in pairs:
            d = v[b] - v[a]
            length = np.linalg.norm(d)
            axis = d / length if length else np.eye(3)[a % 3]
            delta = axis * max(0, gap * 1.03 - length) * 0.5
            v[b] += delta
            v[a] -= delta
    raise ValueError("Unresolved seam collision")


# The engine sheets include filled light cones. Strip only those inserts,
# retaining the ship's rolled bell, straps, mounts and torn outer cladding.
# Distances are in the same ship coordinates as CUTS, before normalisation.
LINING = {-1: "edge", -2: "frame", -3: "liner", -4: "throat", -5: "chip"}


def bore(part, tool):
    v, t, ids, row, _ = part
    # Keep the zone on each surviving face, including earlier fracture cuts.
    shell = closed_source(v, t, ids + 1) - tool
    for piece in shell.decompose():
        if piece.volume() <= 1e-8:
            continue
        mesh = piece.to_mesh()
        zones = np.array(mesh.face_id, dtype=int) - 1
        zones[np.repeat(np.array(mesh.run_original_id) != 1, np.diff(mesh.run_index) // 3)] = -3
        yield mesh.vert_properties[:, :3].copy(), mesh.tri_verts.copy(), zones, row, None


def socket(row, center, loops):
    # Follow a single wall from the buried outer back up to the broken
    # lip, then down the lining and over the step into the blind socket.
    # The two end fans close the back and the sunken floor independently.
    n = len(loops[0][0])
    points, faces, ids = [], [], []
    for k, (ring, zone) in enumerate(loops):
        points.extend(ring)
        if k:
            for i in range(n):
                a = (k - 1) * n + i
                b = (k - 1) * n + (i + 1) % n
                faces.extend([(a, a + n, b), (b, a + n, b + n)])
                ids.extend([int(zone[i]) if np.ndim(zone) else zone] * 2)
    for k in (0, len(loops) - 1):
        mid = len(points)
        points.append(loops[k][0].mean(0))
        for i in range(n):
            a, b = k * n + i, k * n + (i + 1) % n
            faces.append((mid, b, a) if k else (mid, a, b))
            ids.append(-4)
    return np.array(points) + center, np.array(faces), np.array(ids), row, None


def round_liner(row, faction):
    glass = faction == "ithar"
    ash = faction == "corsair"
    n = 20 if glass else 36 if ash else 28
    i = np.arange(n)
    a = i * math.tau / n
    rng = np.random.default_rng(n)
    chip = rng.uniform(-1, 1, n)
    vane = (i % 4 == 0) * rng.uniform(0.4, 1, n)

    def ring(x, r, zone):
        return np.column_stack((x + 0 * a, r * np.cos(a), r * np.sin(a))), zone

    if glass:
        # A shattered pearl collar with uneven prism teeth and a snapped
        # fluted optical seat. The open end reaches past the old lens seat.
        tip = -4.485 + 0.085 * chip - 0.054 * vane
        radius = 0.30 + rng.uniform(-0.036, 0.031, n)
        loops = [
            ring(-4.097, 0.146, -3),
            ring(-4.353, 0.314, -3),
            ring(tip, radius + 0.024, -5),
            ring(tip + 0.012 * chip, radius - 0.025, np.where(i % 3, -5, -1)),
            ring(-4.339, 0.229 - 0.057 * vane, np.where(i % 4 == 0, -1, -3)),
            ring(-4.235, 0.155 - 0.034 * vane, -3),
            ring(-4.244 - 0.078 * vane + 0.026 * chip, 0.119 + 0.015 * chip, -1),
            ring(-4.24 - 0.074 * vane + 0.027 * chip, 0.086 + 0.01 * chip, np.where(chip > 0.45, -3, -5)),
            ring(-4.142, 0.059, -4),
        ]
        return socket(row, (0, 0, 0), loops)

    # Burned flutes converge on a stepped injector. Folded sectors on the
    # salvaged bell are deeper and less regular than on the Sunward bell.
    center = (-8.24, -2.1, 0.46) if ash else (-4.738, 0.55, -0.05)
    r = 0.394 if ash else 0.374
    fold = (0.026 if ash else 0.021) * chip
    tip = 0.035 + fold * 1.7 + 0.039 * vane
    ridge = np.where(i % 4 == 0, -1, -3)
    loops = [
        ring(0.433 if ash else 0.421, 0.221 if ash else 0.193, -3),
        ring(0.17, r - 0.066, -3),
        ring(tip, r + fold + 0.012, -3),
        ring(tip + 0.009, r + fold - 0.026, np.where(chip > 0.3, -5, -1)),
        ring(0.144, r - 0.103 - 0.022 * vane, ridge),
        ring(0.282, r - 0.177 - 0.019 * vane, ridge),
        ring(0.354, 0.173 if ash else 0.151, -3),
        ring(0.326, 0.144 if ash else 0.128, -4),
        ring(0.318, 0.112 if ash else 0.097, np.where(i % 4 == 0, -3, -5)),
        ring(0.344, 0.094 if ash else 0.081, -3),
        ring(0.402, 0.067, -4),
    ]
    return socket(row, center, loops)


def square_liner(row, y):
    # The twin Meridian ducts have chamfered corners and a much smaller
    # tear than the round bells. Keep both outer housings and trim rings.
    a = np.arange(24) * math.tau / 24
    yz = np.column_stack((np.cos(a), np.sin(a)))
    yz /= np.sum(yz**8, axis=1, keepdims=True) ** (1 / 8)
    chip = np.random.default_rng(int(y * 100)).uniform(-0.027, 0.045, len(a))

    def ring(x, scale, zone):
        return np.column_stack((x + 0 * a, yz * (0.55, 0.723) * scale)), zone

    return socket(
        row,
        (0, y, -0.36),
        [
            ring(-9.776, 0.81, -3),
            ring(-10.332, 1.04, -3),
            ring(-10.453 + chip, 1.02, -3),
            ring(-10.437 + chip, 0.89, -1),
            ring(-10.203, 0.75, -3),
            ring(-10.037, 0.61, -3),
            ring(-10.065, 0.52, -1),
            ring(-9.848, 0.41, -4),
        ],
    )


def hollow_drives(pieces, faction):
    for part in pieces:
        v, t, ids, row, _ = part
        name = row[0]
        if faction == "ithar":
            if name in ("E1_white_bloom", "E1_cut_face"):
                continue
            if name == "E1_deep_lens":
                yield round_liner(row, faction)
                continue
            if name in ("E1_grown_stern", "ithar_GL1_mosaic_core"):
                tool = md.Manifold.cylinder(0.54, 0.42, 0.105, 16).rotate((0, 90, 0)).translate((-4.6, 0, 0))
                yield from bore(part, tool)
                continue
        elif faction == "hegemony" and name.startswith(("E1_", "E2_")):
            if name.endswith("_body_hlining"):
                yield square_liner(row, 2.66 if name.startswith("E1_") else 1.24)
                continue
            if name.endswith("_body_htrim") and np.ptp(v[:, 1]) > 1:
                y = 2.66 if name.startswith("E1_") else 1.24
                # Shave the sealed back at the duct joint. This reopens
                # the trim along its own rounded inner contour.
                tool = md.Manifold.cube((2, 3, 3), center=True).translate((-9.365, y, -0.36))
                yield from bore(part, tool)
                continue
        elif faction in ("voidsworn", "corsair") and name.startswith("E1_body_"):
            if name == "E1_body_ember":
                yield round_liner(row, faction)
                continue
            if name in ("E1_body_glow", "E1_body_dark") or (name == "E1_body_siron2" and v[:, 0].min() < -4.7):
                continue
            ash = faction == "corsair"
            x, y, z = (-8.243, -2.1, 0.46) if ash else (-4.738, 0.55, -0.05)
            a = np.arctan2(v[:, 2] - z, v[:, 1] - y)
            weight = np.clip(1 - (v[:, 0] - x) / 0.126, 0, 1)
            # Buckle adjacent bands together so the torn lip stays seated.
            tear = (0.034 if ash else 0.021) * weight * (np.sin(5 * a) + 0.73 * np.cos(13 * a))
            v[:, 0] += tear
            flare = -0.4 if ash else 0.52
            v[:, 1] += tear * np.cos(a) * flare
            v[:, 2] += tear * np.sin(a) * flare
        yield part


def assemble(pieces, faction, index, length):
    if index == 2 and faction in ("ithar", "voidsworn", "corsair", "hegemony"):
        pieces[:] = list(hollow_drives(pieces, faction))
    points = np.vstack([p[0] for p in pieces])
    span = np.ptp(points, axis=0).max()
    parts = pieces + list(ribs(pieces, span, index))
    attrs = {
        key: np.zeros((sum(len(p[0]) for p in parts), data.shape[1]), "f")
        for _, _, _, row, _ in pieces
        for key, data in row[6].items()
    }
    offset = 0
    faces, labels = [], []
    for v, t, ids, row, _ in parts:
        faces.extend(t + offset)
        if row:
            _name, role, zones, source, _, _, data = row
            group = "H" if role == "hull" else "P"
            if data:
                nearest = cKDTree(source).query(v)[1]
                for key, values in data.items():
                    attrs[key][offset : offset + len(v)] = values[nearest]
        labels.extend(("I", LINING[i]) if i < 0 else (group, zones[i].split(".")[0]) for i in ids)
        offset += len(v)
    coords = np.vstack([p[0] for p in parts]).astype(float)
    separate(coords, span * 0.00019)
    # Recheck each connected solid after seam separation. A paper-thin
    # splinter may lose its last point of contact as the seam moves.
    faces = np.array(faces)
    trees = []
    ranges = []
    first = 0
    for _, triangles, _, _, _ in parts:
        last = first + len(triangles)
        a, b, c = np.transpose(coords[faces[first:last]], (1, 0, 2))
        if np.sum(a * np.cross(b, c)) <= 0:
            faces[first:last] = faces[first:last, ::-1]
        verts = coords[faces[first:last]].reshape(-1, 3)
        trees.append(
            BVHTree.FromPolygons(verts.tolist(), np.arange(len(verts)).reshape(-1, 3).tolist(), all_triangles=True)
        )
        ranges.append(slice(first, last))
        first = last
    joined = [0]
    pending = set(range(1, len(parts)))
    for i in joined:
        for j in sorted(pending):
            if trees[i].overlap(trees[j]):
                joined.append(j)
                pending.remove(j)
    keep = np.ones(len(faces), bool)
    for j in pending:
        keep[ranges[j]] = False
    labels = [label for label, ok in zip(labels, keep) if ok]
    used, remap = np.unique(faces[keep], return_inverse=True)
    me = bpy.data.meshes.new(faction + "_" + PIECES[index])
    me.from_pydata((coords[used] / length).tolist(), [], remap.reshape(-1, 3).tolist())
    me.update()
    for key, data in attrs.items():
        color = data.shape[1] == 4
        layer = me.attributes.new(key, "FLOAT_COLOR" if color else "FLOAT", "POINT")
        layer.data.foreach_set("color" if color else "value", data[used].ravel())
    obj = bpy.data.objects.new(me.name, me)
    bpy.context.collection.objects.link(obj)
    bm = bmesh.new()
    bm.from_mesh(me)
    for f in bm.faces:
        f.smooth = True
    for e in bm.edges:
        e.smooth = e.calc_face_angle(math.pi) < 0.65
    bm.to_mesh(me)
    bm.free()
    pieces[:] = [piece for j, piece in enumerate(pieces) if j not in pending]
    return obj, labels, labels.count(("I", "frame")) // 20


def cold_maps(faction, maps, tag):
    base, orm, normal = (np.clip(a, 0, 1).copy() for a in maps)
    if faction in ("ithar", "chorus"):
        orm[..., 2] = 0
    if tag != "outer" or faction == "deathless":
        orm[..., 1] = np.maximum(0.65, orm[..., 1])
    if faction == "deathless":
        value = base.max(axis=2)
        base = np.stack([0.78 * value + 0.014, 0.64 * value + 0.006, 0.94 * value + 0.029], axis=2)
    else:
        r, g, b = base.transpose(2, 0, 1)
        hot = (r > 0.75) & (g < 0.77 * r) & (b < 0.43 * r)
        if faction == "corsair":
            hot |= (r > 0.30) & (g < 0.71 * r) & (b < 0.71 * r)
        r[hot] = 0.62 * r[hot]
        g[hot] = np.maximum(g[hot], 0.76 * r[hot])
    if tag == "edge":
        base = np.minimum(base, 0.48)
    images = []
    with tempfile.TemporaryDirectory() as folder:
        for key, rgb in zip(("albedo", "orm", "normal"), (base, orm, normal)):
            path = Path(folder) / f"{faction}_{tag}_{key}.png"
            Image.fromarray(np.rint(rgb * 255).astype("uint8")).save(path)
            image = bpy.data.images.load(str(path), check_existing=False)
            image.colorspace_settings.name = "sRGB" if key == "albedo" else "Non-Color"
            image.pack()
            images.append(image)
    return images


def fracture_material(stack, faction, label):
    # Shared interior trim and role colours, without the powered strips.
    trims = stack.inside_trims() if hasattr(stack, "inside_trims") else stack.INSIDE_TRIMS
    role = "frame" if label == "frame" else "deck"
    if faction == "chorus":
        role = "bone" if label == "frame" else "organ"
    cfg = interior_trim.roles_for(faction, getattr(stack, "INSIDE_TRIM_OF", {}))[role]
    size = 64 if label in ("liner", "throat", "chip") else 128
    layers = interior_trim.maps(trims[cfg["trim"]], size)
    gain = 1.6 if label == "frame" else 0.7
    if faction == "ithar":
        gain *= 0.42
    base = layers["base"] * (np.array(cfg["rgb"]) * gain * 2) ** (1 / 2.2)
    if label in ("liner", "throat", "chip"):
        tint = {
            "ithar": (0.19, 0.26, 0.33),
            "corsair": (0.225, 0.194, 0.175),
            "voidsworn": (0.208, 0.222, 0.243),
            "hegemony": (0.185, 0.221, 0.267),
        }[faction]
        if label == "chip":
            tint = (0.77, 0.82, 0.89) if faction == "ithar" else (0.54, 0.51, 0.46)
        gain = 0.43 if label == "throat" else 1.0
        grain = layers["base"].mean(axis=2, keepdims=True)
        base = np.array(tint) * gain * np.clip(grain / grain.mean(), 0.6, 1.4)
    images = cold_maps(faction, (base, layers["orm"], layers["normal"]), label)
    return ps.textured(faction + "_" + label, *images)


def paint(obj, labels, faction):
    # Stage 5 at ship scale, before centring or normalising. The emit switch
    # reads individual graph outputs, never a lit render or the glow atlas.
    recipe = REPO / "tools/recipe/ships" / (SHIP[faction] + ".json")
    os.environ["R209_SHIP"] = str(recipe)
    code = json.loads(recipe.read_text(encoding="utf-8"))["game_code"]
    stack = importlib.import_module(KIT_DIR_NAME[faction] + ".stack")
    S = (stack.for_ship(code) if faction != "corsair" and hasattr(stack, "for_ship") else None) or stack
    sc = bpy.context.scene
    sc["r209_length_world"] = importlib.import_module(SHIP[faction]).LENGTH
    sc.cycles.samples = 2
    sc.cycles.use_denoising = False
    sc.render.bake.use_clear = True
    ps.unwrap([obj], 0.001, 2, TEX_RES)
    mesh = obj.data
    mask_mat = ps.mask_material("Geometry", S)
    mesh.materials.append(mask_mat)
    masks = ps.new_image("Masks", TEX_RES, colour=False)
    ps._target([mask_mat], masks)
    ps.bake(obj, "EMIT", 3, True)
    tiles = {k: ps.np_image("trim_" + k, v) for k, v in S.trim_sheet().items()}
    atlas = ps.np_image("decals", S.decal_atlas())
    slots = []
    mapped = {}
    for group, zone in sorted(set(labels)):
        if group == "I":
            continue
        if zone in S.GLOW:
            # Dead lamps, optics and thrusters use the faction's dark lining.
            z = next(
                (k for k in ("gw_smoke", "dark", "siron2", "hgunmetal", "flesh2", "shade") if k in S.ZONES),
                S.FALLBACK,
            )
        else:
            z = zone if zone in S.ZONES else S.FALLBACK
        mapped[group, zone] = group, z
        if (group, z) not in slots:
            slots.append((group, z))
    materials = [ps.zone_material(S, z, group, masks, tiles, (), atlas, []) for group, z in slots]
    mesh.materials.clear()
    for m in materials:
        mesh.materials.append(m)
    for p, label in zip(mesh.polygons, labels):
        p.material_index = slots.index(mapped[label]) if label in mapped else 0
    baked = []
    for key in ("ALBEDO", "ORM", "NORMAL"):
        im = ps.new_image(key, TEX_RES, colour=key == "ALBEDO")
        ps._target(materials, im)
        for m in materials:
            ps._emit_switch(m, None if key == "NORMAL" else key)
        if key == "NORMAL" and faction == "corsair":
            # The full A20 patchwork BSDF exceeds the Cycles shader stack.
            # Bake its labelled panel relief first, then evaluate the actual
            # bump graph with that scalar atlas in place of the large input.
            height = ps.new_image("Relief", TEX_RES, colour=False, float_buffer=True)
            ps._target(materials, height)
            for m in materials:
                nt = m.node_tree
                output = next(n for n in nt.nodes if n.type == "OUTPUT_MATERIAL")
                patch = next((n for n in nt.nodes if n.label == "NORMAL_PATCHWORK_HEIGHT"), None)
                em = nt.nodes.new("ShaderNodeEmission")
                if patch:
                    nt.links.new(patch.outputs[0], em.inputs[0])
                nt.links.new(em.outputs[0], output.inputs[0])
            ps.bake(obj, "EMIT", 3, True)
            ps._target(materials, im)
            for m in materials:
                nt = m.node_tree
                output = next(n for n in nt.nodes if n.type == "OUTPUT_MATERIAL")
                patch = next((n for n in nt.nodes if n.label == "NORMAL_PATCHWORK_HEIGHT"), None)
                if patch:
                    tex = nt.nodes.new("ShaderNodeTexImage")
                    tex.image = height
                    for link in list(patch.outputs[0].links):
                        nt.links.new(tex.outputs[0], link.to_socket)
                bs = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
                diffuse = nt.nodes.new("ShaderNodeBsdfDiffuse")
                for link in bs.inputs["Normal"].links:
                    nt.links.new(link.from_socket, diffuse.inputs["Normal"])
                nt.links.new(diffuse.outputs[0], output.inputs[0])
                nt.nodes.active = next(n for n in nt.nodes if n.label == "BAKE_TARGET")
            bpy.ops.object.bake(type="NORMAL", normal_space="TANGENT")
        else:
            ps.bake(obj, "NORMAL" if key == "NORMAL" else "EMIT", 3, True)
        if key != "NORMAL":
            ps.fill_unbaked(im, (0, 0, 0, 1))
        px = np.empty(TEX_RES * TEX_RES * 4, "f")
        im.pixels.foreach_get(px)
        rgb = px.reshape(TEX_RES, TEX_RES, 4)[::-1, :, :3]
        if key == "ALBEDO":
            rgb = np.where(rgb <= 0.0031308, rgb * 12.92, 1.055 * np.maximum(0, rgb) ** (1 / 2.4) - 0.055)
        baked.append(rgb)
    images = cold_maps(faction, baked, "outer")
    mesh.materials.clear()
    # All exterior zones already share a single atlas. Keep hull and trim
    # together in two draws even when the ship has dozens of paint zones.
    for tag in ("armor", "trim"):
        mesh.materials.append(ps.textured(faction + "_" + tag, *images))
    interior = [tag for tag in LINING.values() if ("I", tag) in labels]
    for tag in interior:
        mesh.materials.append(fracture_material(stack, faction, tag))
    primary = collections.Counter(k for k in labels if k in mapped).most_common(1)[0][0]
    span = np.ptp(np.array([v.co[:] for v in mesh.vertices]), axis=0).max()
    uv = mesh.uv_layers.active.data
    for p, label in zip(mesh.polygons, labels):
        if label in mapped:
            p.material_index = int(label != primary)
        else:
            p.material_index = 2 + interior.index(label[1])
            # The exposed cross section uses continuous ship-space trim
            # coordinates independent of the exterior island packing.
            axis = int(np.argmax(np.abs(p.normal)))
            for li in p.loop_indices:
                v = mesh.vertices[mesh.loops[li].vertex_index].co
                uv[li].uv = (v[(axis + 1) % 3] * 1.8 / span, v[(axis + 2) % 3] * 1.8 / span)
    return {g + "." + z: mapped[g, z][1] for g, z in mapped}


def finish(obj, labels, n, pieces, faction, index):
    if n < 3 or ("I", "edge") not in labels:
        raise ValueError("Missing fracture geometry")
    zones = paint(obj, labels, faction)
    me = obj.data
    xyz = np.array([v.co[:] for v in me.vertices])
    xyz -= (xyz.min(0) + xyz.max(0)) * 0.5
    xyz *= TARGET_RADIUS / np.linalg.norm(xyz, axis=1).max()
    me.vertices.foreach_set("co", xyz.astype("f").ravel())
    me.update()
    ship = SHIP[faction]
    out = OUT_ROOT / faction / (PIECES[index] + ".glb")
    record = export_piece(
        obj, ["variants.build", ship + ".build", "paint_stack.zone_material"], zones, out, faction
    )
    record.update(
        source_objects=sorted({p[3][0] for p in pieces}),
        cut_bounds=CUTS[faction][index],
        cut_faces=labels.count(("I", "edge")),
        projecting_ribs=n,
    )
    if ("I", "liner") in labels:
        record["sha256"] = hashlib.sha256(out.read_bytes()).hexdigest()
    return record


def _signed_shells(points, triangles, edge_faces):
    """Traverse shared edges, never joining separate shells at a touching vertex."""
    neighbours = [[] for _ in triangles]
    for faces in edge_faces:
        if len(faces) != 2:
            raise RuntimeError("Expected a closed two-manifold scrap shell")
        a, b = faces
        neighbours[a].append(b)
        neighbours[b].append(a)
    seen = set()
    for start in range(len(triangles)):
        if start in seen:
            continue
        shell = [start]
        seen.add(start)
        for face in shell:
            for other in neighbours[face]:
                if other not in seen:
                    seen.add(other)
                    shell.append(other)
        # Use a local origin to keep small off-centre fragments accurate.
        xyz = points[triangles[shell]]
        a, b, c = (xyz - xyz[0, 0]).transpose(1, 0, 2)
        yield shell, np.sum(a * np.cross(b, c)) / 6.0


def _patch_zero_metallic_factor(glb_path: Path):
    """Explicitly set metallicFactor = 0.0 in GLB JSON while keeping BIN chunk bit-for-bit identical."""
    data = glb_path.read_bytes()
    magic, version, _ = struct.unpack_from("<4sII", data, 0)
    if magic != b"glTF" or version != 2:
        raise RuntimeError(f"{glb_path}: invalid GLB v2 header")
    json_len, json_type = struct.unpack_from("<II", data, 12)
    if json_type != 0x4E4F534A:
        raise RuntimeError(f"{glb_path}: missing JSON chunk")
    gltf = json.loads(data[20 : 20 + json_len].decode("utf-8"))
    bin_rest = data[20 + json_len :]

    for mat in gltf.get("materials", []):
        pbr = mat.setdefault("pbrMetallicRoughness", {})
        pbr["metallicFactor"] = 0.0

    jb = json.dumps(gltf, separators=(",", ":"), ensure_ascii=True).encode("utf-8")
    pad = (-len(jb)) % 4
    if pad:
        jb += b" " * pad
    total_len = 12 + 8 + len(jb) + len(bin_rest)
    out = struct.pack("<4sII", b"glTF", 2, total_len) + struct.pack("<II", len(jb), 0x4E4F534A) + jb + bin_rest
    glb_path.write_bytes(out)


@lru_cache(maxsize=12)
def _decode_png_rgb_bytes(raw):
    from io import BytesIO

    with Image.open(BytesIO(raw)) as image:
        return image.width, image.height, np.array(image.convert("RGB"))


def _audit_glb_binary_topology(gltf: dict, bin_data: bytes, glb_path: Path):
    """Reconstruct all indexed triangles across all meshes & primitives and verify 2-manifold watertightness."""
    accessors = gltf.get("accessors", [])
    bviews = gltf.get("bufferViews", [])
    comp_fmt = {5120: "b", 5121: "B", 5122: "h", 5123: "H", 5125: "I", 5126: "f"}
    type_n = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}

    def read_acc(ai: int):
        a = accessors[ai]
        bv = bviews[a["bufferView"]]
        off = bv.get("byteOffset", 0) + a.get("byteOffset", 0)
        cnt = a["count"]
        k = type_n[a["type"]]
        f = comp_fmt[a["componentType"]]
        sz = struct.calcsize("<" + f)
        stride = bv.get("byteStride", sz * k)
        out = np.empty((cnt, k), dtype=np.float64 if f == "f" else np.int64)
        for i in range(cnt):
            out[i] = struct.unpack_from("<" + f * k, bin_data, off + i * stride)
        return out

    all_pts = []
    all_tris = []
    voff = 0
    for mesh in gltf.get("meshes", []):
        for prim in mesh.get("primitives", []):
            pos = read_acc(prim["attributes"]["POSITION"])
            idx = read_acc(prim["indices"]).ravel()
            all_pts.append(pos)
            for t in range(0, len(idx), 3):
                all_tris.append((int(idx[t]) + voff, int(idx[t + 1]) + voff, int(idx[t + 2]) + voff))
            voff += len(pos)
    if not all_pts or not all_tris:
        raise RuntimeError(f"{glb_path}: empty binary mesh geometry")

    pts = np.vstack(all_pts)
    triangles = np.asarray(all_tris)
    worst_open = 0
    worst_nm = 0
    worst_degen = 0
    for label, scale in (("1e-6", 1e6), ("1e-5", 1e5), ("1e-4", 1e4)):
        keys = [tuple(round(c * scale) for c in p) for p in pts]
        edge_faces = collections.defaultdict(list)
        winding = collections.Counter()
        degen = 0
        for face, (a, b, c) in enumerate(all_tris):
            ka, kb, kc = keys[a], keys[b], keys[c]
            if ka == kb or kb == kc or kc == ka:
                degen += 1
                continue
            for u, v in ((ka, kb), (kb, kc), (kc, ka)):
                e = (u, v) if u < v else (v, u)
                edge_faces[e].append(face)
                winding[e] += 1 if u < v else -1
        op = sum(1 for faces in edge_faces.values() if len(faces) == 1)
        nm = sum(1 for faces in edge_faces.values() if len(faces) > 2)
        if op or nm or degen or any(winding.values()):
            raise RuntimeError(
                f"{glb_path}: failed binary welded topology at tol={label} "
                f"(open_edges={op}, non_manifold_edges={nm}, degenerate_tris={degen}, "
                f"unbalanced_edges={sum(bool(v) for v in winding.values())})"
            )
        shells = 0
        contacts = []
        for shell, volume in _signed_shells(pts, triangles, edge_faces.values()):
            if not volume > 0:
                raise RuntimeError(
                    f"{glb_path}: {len(shell)}-triangle shell at tol={label} has invalid signed volume {volume}"
                )
            shells += 1
            if scale == 1e6:
                # A sealed bolt floating above the plate still passes volume and winding.
                coords = pts[triangles[shell]].reshape(-1, 3).tolist()
                faces = [(i, i + 1, i + 2) for i in range(0, len(coords), 3)]
                contacts.append(BVHTree.FromPolygons(coords, faces, all_triangles=True))
        if contacts:
            joined = [contacts.pop()]
            for tree in joined:
                for other in contacts[:]:
                    if tree.overlap(other):
                        joined.append(other)
                        contacts.remove(other)
            if contacts:
                raise RuntimeError(f"{glb_path}: {len(contacts)} disconnected shells")
        worst_open = max(worst_open, op)
        worst_nm = max(worst_nm, nm)
        worst_degen = max(worst_degen, degen)
    return len(all_tris), worst_open, worst_nm, shells


def audit_glb(glb_path: Path, faction: str):
    data = glb_path.read_bytes()
    magic, version, total_len = struct.unpack_from("<4sII", data, 0)
    if magic != b"glTF" or version != 2 or total_len != len(data):
        raise RuntimeError(
            f"{glb_path}: invalid GLB v2 header ({magic!r}, v{version}, len={total_len}/{len(data)})"
        )
    json_len, json_type = struct.unpack_from("<II", data, 12)
    if json_type != 0x4E4F534A:
        raise RuntimeError(f"{glb_path}: missing JSON chunk")
    gltf = json.loads(data[20 : 20 + json_len].decode("utf-8"))
    bin_off = 20 + json_len
    bin_len, bin_type = struct.unpack_from("<II", data, bin_off)
    if bin_type != 0x004E4942:
        raise RuntimeError(f"{glb_path}: missing BIN chunk")
    bin_data = data[bin_off + 8 : bin_off + 8 + bin_len]

    images = gltf.get("images", [])
    textures = gltf.get("textures", [])
    bviews = gltf.get("bufferViews", [])
    materials = gltf.get("materials", [])
    meshes = gltf.get("meshes", [])

    if not meshes or not materials:
        raise RuntimeError(f"{glb_path}: empty meshes or materials")

    for mesh in meshes:
        for pi, prim in enumerate(mesh.get("primitives", [])):
            mi = prim.get("material", -1)
            if mi < 0 or mi >= len(materials):
                raise RuntimeError(f"{glb_path}: primitive {pi} missing authored material")

    bin_tris, bin_open, bin_nm, shells = _audit_glb_binary_topology(gltf, bin_data, glb_path)
    # R553: log triangles and byte size as telemetry only (keep MIN_TRIS floor against empty cuts).
    print(f"[debris_scraps] {glb_path.name} telemetry: triangles={bin_tris} bytes={len(data)}", flush=True)
    if bin_tris < MIN_TRIS:
        raise RuntimeError(f"{glb_path}: binary triangle count {bin_tris} below {MIN_TRIS}")

    def img_bytes(img_idx):
        im = images[img_idx]
        bv = bviews[im["bufferView"]]
        off = bv.get("byteOffset", 0)
        return im, bin_data[off : off + bv["byteLength"]]

    png_count = 0
    for idx in range(len(images)):
        im, raw = img_bytes(idx)
        if im.get("mimeType") != "image/png" or not raw.startswith(b"\x89PNG\r\n\x1a\n"):
            raise RuntimeError(
                f"{glb_path}: image[{idx}] {im.get('name')} is not lossless PNG (mime={im.get('mimeType')})"
            )
        png_count += 1

    max_metal_factor = 0.0
    max_raw_orm_blue = 0
    for mat in materials:
        mname = mat.get("name", "")
        pbr = mat.get("pbrMetallicRoughness", {})
        if (
            "emissiveTexture" in mat
            or any(mat.get("emissiveFactor", []))
            or "KHR_materials_emissive_strength" in mat.get("extensions", {})
        ):
            raise RuntimeError(f"{glb_path}: powered scrap material {mname}")
        mf = float(pbr.get("metallicFactor", 1.0))
        max_metal_factor = max(max_metal_factor, mf)

        orm_ref = pbr.get("metallicRoughnessTexture")
        if orm_ref is None:
            raise RuntimeError(f"{glb_path}: material {mname} missing ORM metallicRoughnessTexture")
        _, raw_orm = img_bytes(textures[orm_ref["index"]]["source"])
        _, _, rgb_orm = _decode_png_rgb_bytes(raw_orm)
        raw_blue_max = int(rgb_orm[..., 2].max())
        max_raw_orm_blue = max(max_raw_orm_blue, raw_blue_max)

        # Independent strict checks (NO masking product!) for Chorus & Glasswrights
        if faction in ("chorus", "ithar"):
            if mf > 1e-6:
                raise RuntimeError(f"{glb_path}: {faction} material {mname} has non-zero metallicFactor={mf:.6f}")
            if raw_blue_max != 0:
                raise RuntimeError(
                    f"{glb_path}: {faction} material {mname} has non-zero raw ORM blue channel (max={raw_blue_max})"
                )

        bc_ref = pbr.get("baseColorTexture")
        if bc_ref is None:
            raise RuntimeError(f"{glb_path}: material {mname} missing baseColorTexture")
        _, raw_bc = img_bytes(textures[bc_ref["index"]]["source"])
        _, _, rgb_bc = _decode_png_rgb_bytes(raw_bc)
        r, g, b = rgb_bc.transpose(2, 0, 1)
        orange = (r >= 200) & (g < r * 0.75) & (b < r * 0.40)
        if faction == "corsair":
            orange |= (r >= 80) & (g < r * 0.68) & (b < r * 0.68)
        if (
            faction not in ("chorus", "ithar")
            and mname.endswith("_edge")
            and (rgb_orm[..., 1].min() * pbr.get("roughnessFactor", 1.0) < 0.62 * 255 or rgb_bc.max() > 128)
        ):
            raise RuntimeError(f"{glb_path}: {mname} glossy or pale torn metal")
        if np.any(orange):
            py, px = np.argwhere(orange)[0]
            raise RuntimeError(f"{glb_path}: {mname} bright-orange albedo at ({px},{py})")
        if faction == "deathless":
            bad_albedo = (b <= r) | (g >= r)
            if np.any(bad_albedo):
                py, px = np.argwhere(bad_albedo)[0]
                raise RuntimeError(
                    f"{glb_path}: Eclipse {mname} baseColor per-texel violet violation at ({px},{py}) "
                    f"RGB=({int(r[py, px])},{int(g[py, px])},{int(b[py, px])})"
                )

    return {
        "bytes": len(data),
        "png_images": png_count,
        "materials": len(materials),
        "triangles": bin_tris,
        "positive_shells": shells,
        "open_edges": bin_open,
        "non_manifold_edges": bin_nm,
        "watertight": (bin_open == 0 and bin_nm == 0),
        "max_metallic_factor": round(max_metal_factor, 4),
        "raw_orm_blue_max": max_raw_orm_blue,
    }


def export_piece(ob, builders_used: list, stack_refs: dict, out_path: Path, faction: str):
    out_path.parent.mkdir(parents=True, exist_ok=True)
    me = ob.data
    me.calc_loop_triangles()
    tris = len(me.loop_triangles)
    verts = len(me.vertices)
    radius = max((v.co.length for v in me.vertices), default=0.0)
    # R553: log triangle count as telemetry only (keep MIN_TRIS floor against empty cuts).
    print(f"[debris_scraps] {out_path.name} pre-export telemetry: triangles={tris} verts={verts}", flush=True)
    if tris < MIN_TRIS:
        raise RuntimeError(f"{out_path}: triangle count {tris} below {MIN_TRIS}")
    if radius > 0.98 or radius < 0.78:
        raise RuntimeError(f"{out_path}: radius {radius:.4f} outside normalized [0.78, 0.98]")

    bpy.ops.object.select_all(action="DESELECT")
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob
    bpy.ops.export_scene.gltf(
        filepath=str(out_path),
        export_format="GLB",
        use_selection=True,
        export_yup=True,
        export_apply=True,
        export_extras=True,
        export_animations=False,
        export_materials="EXPORT",
        export_vertex_color="NONE",
        export_all_vertex_colors=False,
        export_image_format="AUTO",
        export_image_add_webp=False,
        export_image_webp_fallback=False,
    )
    if faction in ("chorus", "ithar"):
        _patch_zero_metallic_factor(out_path)
    audit = audit_glb(out_path, faction)
    kdir = KIT_DIR_NAME[faction]
    kit_files = [f"tools/blender/kits/{kdir}/parts.py"]
    if faction == "corsair":
        kit_files.append(f"tools/blender/kits/{kdir}/plating.py")
    return {
        "name": out_path.stem,
        "path": out_path.relative_to(OUT_ROOT).as_posix(),
        "ship_sheet": f"tools/blender/build_sheets/ships/{SHIP[faction]}.py",
        "kit_files": kit_files,
        "stack_file": f"tools/blender/kits/{kdir}/stack.py",
        "kit_builders": builders_used,
        "stack_zones": stack_refs,
        "triangles": audit["triangles"],
        "positive_shells": audit["positive_shells"],
        "vertices": verts,
        "watertight": audit["watertight"],
        "open_edges": audit["open_edges"],
        "non_manifold_edges": audit["non_manifold_edges"],
        "radius": round(float(radius), 4),
        "bytes": audit["bytes"],
        "png_images": audit["png_images"],
        "materials": audit["materials"],
        "max_metallic_factor": audit["max_metallic_factor"],
        "raw_orm_blue_max": audit["raw_orm_blue_max"],
    }


def main():
    manifest = {
        "issue": 1362,
        "source": Path(__file__).relative_to(REPO).as_posix(),
        "kits_root": "tools/blender/kits",
        "pieces_per_faction": PIECES,
        "factions": {},
    }
    for faction in FACTIONS:
        ship = SHIP[faction]
        rows = extract(ship)
        records = []
        for index in range(len(PIECES)):
            bpy.ops.wm.read_factory_settings(use_empty=True)
            force_cpu_only()
            pieces = build_chunk(rows, faction, index)
            obj, labels, n = assemble(pieces, faction, index, importlib.import_module(ship).LENGTH)
            records.append(finish(obj, labels, n, pieces, faction, index))
        manifest["factions"][faction] = records
    (OUT_ROOT / "faction_scraps.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
