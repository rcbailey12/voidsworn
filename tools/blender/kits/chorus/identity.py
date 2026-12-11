"""Issue 2916 R2: Chorus sculptural 3D organic trim (Sunward #2910 craftsmanship bar, 100% grown biology).

Zero metal (metallic = 0.0 everywhere), zero bolts, zero mechanical frames, strictly honoring R550
(every structure grows organically out of the continuous sculpted shell with buried tapered roots and
crimson-umber seam transitions) and R542 (dark smoked-ochre horn/cartilage, never bleached white bone;
restrained pale/olive-amber recessed bioluminescence, never bright neon lime).

All trim meshes are built after the C1+A3b grown shell finishes so every vertex projects directly onto
the real sculpted BVH surface, staying strictly clear of:
  - #2958 moving flank sac regions (flank_sac_region > 0)
  - #3140 organic RCS siphon pores (Q1/Q2) and stern pulse vents/filaments (E1..E6)
  - Bow bioplasma throats (M1/M2) and their forward firing lanes
  - Welded dorsal carapace blades (dorsal_spine_id > 0) and aft grappling crest (T1)
  - Authored breach/boarding anchors and transverse break seams (for discrete organs)
"""

import math
import random

import bmesh
import bpy
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree


# Schematic sheet materials registered dynamically without touching kit.py (all metallic = 0.0).
TRIM_MATERIALS = {
    'cartilage': ((0.148, 0.106, 0.048), 0.0),
    'sinew': ((0.042, 0.013, 0.009), 0.0),
    'spiracle_bio': ((0.220, 0.160, 0.022), 0.25),
}

CARAPACE_ATTRS = (
    'scute_tone', 'scute_progress', 'scute_ridge', 'scute_damp',
    'scute_plate', 'scute_seam', 'scute_pore', 'scute_bio',
    'scute_sac_skin', 'scute_sac_mouth',
)
CARTILAGE_ATTRS = ('trim_root', 'trim_crest')
BIO_ATTRS = ('bio_depth',)


def _ease(value):
    t = min(1.0, max(0.0, float(value)))
    return t * t * (3.0 - 2.0 * t)


def _clamp(value, lo, hi):
    return max(lo, min(hi, float(value)))


def _ensure_materials(kit_mod):
    """Register organic trim materials in kit.MATS and guarantee metallic = 0.0 across all Chorus materials."""
    kit_mod.MATS.update(TRIM_MATERIALS)
    for name, (_rgb, emit) in TRIM_MATERIALS.items():
        mat = kit_mod.mat(name)
        if mat and mat.use_nodes:
            bsdf = mat.node_tree.nodes.get('Principled BSDF')
            if bsdf:
                bsdf.inputs['Metallic'].default_value = 0.0
                if name == 'cartilage':
                    bsdf.inputs['Roughness'].default_value = 0.62
                elif name == 'sinew':
                    bsdf.inputs['Roughness'].default_value = 0.44
                elif name == 'spiracle_bio':
                    bsdf.inputs['Roughness'].default_value = 0.36
                    bsdf.inputs['Base Color'].default_value = (0.036, 0.024, 0.009, 1.0)
                    bsdf.inputs['Emission Color'].default_value = (0.48, 0.35, 0.048, 1.0)
                    bsdf.inputs['Emission Strength'].default_value = float(emit)


def _enforce_zero_metal():
    """Guarantee metallic == 0.0 across every material currently in the Blender scene (R550)."""
    for mat in bpy.data.materials:
        if not mat or not mat.use_nodes or not mat.node_tree:
            continue
        bsdf = mat.node_tree.nodes.get('Principled BSDF')
        if bsdf and 'Metallic' in bsdf.inputs:
            if not bsdf.inputs['Metallic'].is_linked:
                bsdf.inputs['Metallic'].default_value = 0.0


def _write_point_attrs(mesh, attrs):
    """Write float POINT attributes cleanly following Blender 4.5 create-all-before-write rule."""
    if not attrs or not len(mesh.vertices):
        return
    n = len(mesh.vertices)
    for key in attrs:
        if mesh.attributes.get(key) is None:
            mesh.attributes.new(key, 'FLOAT', 'POINT')
    for key, vals in attrs.items():
        arr = np.asarray(vals, dtype=np.float32)
        if len(arr) != n:
            raise ValueError(f'{mesh.name}: attribute {key} len {len(arr)} != verts {n}')
        mesh.attributes[key].data.foreach_set('value', arr)


def _join_parts(parts, attr_keys=()):
    """Join a list of (verts, faces, attrs_dict) tuples into one merged mesh and aligned attr dict."""
    verts, faces = [], []
    attrs = {k: [] for k in attr_keys}
    for v_list, f_list, a_dict in parts:
        if not f_list:
            continue
        off = len(verts)
        verts.extend(v_list)
        faces.extend(tuple(off + i for i in f) for f in f_list)
        nv = len(v_list)
        for k in attr_keys:
            if a_dict and k in a_dict:
                attrs[k].extend(a_dict[k])
            else:
                attrs[k].extend([0.0] * nv)
    return verts, faces, attrs


def _loft_closed(rings, attr_rings=None, cap_offset=0.008):
    """Build a guaranteed watertight closed manifold solid from M >= 2 rings of N >= 3 points."""
    m = len(rings)
    n = len(rings[0])
    if m < 2 or n < 3:
        return [], [], {}
    verts = [tuple(p) for ring in rings for p in ring]
    keys = list(attr_rings[0].keys()) if attr_rings else []
    attrs = {k: [float(v) for row in attr_rings for v in row[k]] for k in keys}

    faces = []
    for i in range(m - 1):
        a0 = i * n
        b0 = (i + 1) * n
        for j in range(n):
            jn = (j + 1) % n
            faces.append((a0 + j, a0 + jn, b0 + jn, b0 + j))

    r0 = [Vector(p) for p in rings[0]]
    r1 = [Vector(p) for p in rings[1]]
    c0 = sum(r0, Vector()) / n
    c1 = sum(r1, Vector()) / n
    t0 = c0 - c1
    if t0.length > 1e-6:
        c0 = c0 + t0.normalized() * cap_offset
    idx0 = len(verts)
    verts.append(tuple(c0))
    for k in keys:
        attrs[k].append(sum(attr_rings[0][k]) / n)
    for j in range(n):
        jn = (j + 1) % n
        faces.append((idx0, jn, j))

    rm = [Vector(p) for p in rings[-1]]
    rm1 = [Vector(p) for p in rings[-2]]
    cm = sum(rm, Vector()) / n
    cm1 = sum(rm1, Vector()) / n
    tm = cm - cm1
    if tm.length > 1e-6:
        cm = cm + tm.normalized() * cap_offset
    idx1 = len(verts)
    verts.append(tuple(cm))
    for k in keys:
        attrs[k].append(sum(attr_rings[-1][k]) / n)
    last_off = (m - 1) * n
    for j in range(n):
        jn = (j + 1) % n
        faces.append((idx1, last_off + j, last_off + jn))

    return verts, faces, attrs


def _torus_closed(rings, attr_rings=None):
    """Build a watertight closed annular ring from M >= 3 cross-section rings of N >= 3 points."""
    m = len(rings)
    n = len(rings[0])
    if m < 3 or n < 3:
        return [], [], {}
    verts = [tuple(p) for ring in rings for p in ring]
    keys = list(attr_rings[0].keys()) if attr_rings else []
    attrs = {k: [float(v) for row in attr_rings for v in row[k]] for k in keys}
    faces = []
    for i in range(m):
        inext = (i + 1) % m
        a0, b0 = i * n, inext * n
        for j in range(n):
            jn = (j + 1) % n
            faces.append((a0 + j, a0 + jn, b0 + jn, b0 + j))
    return verts, faces, attrs


def _make_trim_obj(K, name, verts, faces, mat_name, attrs=None):
    """Emit a smooth, watertight, outward-oriented hull trim object with authored point attributes."""
    if not faces:
        return None
    ob = K._obj(name, verts, faces, mat_name, grp='hull', smooth=True)
    me = ob.data
    bm = bmesh.new()
    bm.from_mesh(me)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bad_edges = sum(1 for e in bm.edges if not e.is_manifold)
    zero_faces = sum(1 for f in bm.faces if f.calc_area() <= 1e-9)
    for f in bm.faces:
        f.smooth = True
    bm.to_mesh(me)
    bm.free()
    me.update()
    if bad_edges > 0 or zero_faces > 0:
        raise ValueError(f'{K.code} trim {name}: non_manifold={bad_edges}, zero_faces={zero_faces}')
    if attrs:
        _write_point_attrs(me, attrs)
    ob['chorus_trim'] = 1
    return ob


def _seam_bands(K, pad=0.14):
    """Return sorted forbidden (lo, hi) X bands spanning each transverse break seam and its plan path."""
    bands = []
    for row in K.inside:
        if row.get('kind') != 'break' or row.get('orient', 'trans') != 'trans':
            continue
        xs = [float(row['x'])]
        for pt in row.get('path') or ():
            xs.append(float(pt[0]))
        bands.append((min(xs) - pad, max(xs) + pad))
    bands.sort()
    return bands


class HullSurface:
    """BVH surface sampler and strict keep-out oracle on the finalized C1+A3b grown hull."""

    def __init__(self, K, kit_mod):
        self.K = K
        self.kit = kit_mod
        self.body = K.coll.objects[f'{K.code}_hull']
        mw = self.body.matrix_world
        me = self.body.data
        verts = [mw @ v.co for v in me.vertices]
        polys = [tuple(p.vertices) for p in me.polygons]
        self.body_min_x = min(v.x for v in verts)
        self.body_max_x = max(v.x for v in verts)
        self.hull_bvh = BVHTree.FromPolygons(verts, polys)

        spine_attr = me.attributes.get('dorsal_spine_id')
        sac_attr = me.attributes.get('flank_sac_region')
        spine_ids = [int(spine_attr.data[i].value) for i in range(len(me.vertices))] if spine_attr else [0] * len(me.vertices)
        sac_ids = [int(sac_attr.data[i].value) for i in range(len(me.vertices))] if sac_attr else [0] * len(me.vertices)

        non_spine_polys = [f for f in polys if all(spine_ids[i] == 0 for i in f)]
        spine_polys = [f for f in polys if any(spine_ids[i] > 0 for i in f)]
        sac_polys = [f for f in polys if any(sac_ids[i] > 0 for i in f)]

        self.non_spine_bvh = BVHTree.FromPolygons(verts, non_spine_polys) if non_spine_polys else self.hull_bvh
        self.spine_bvh = BVHTree.FromPolygons(verts, spine_polys) if spine_polys else None
        self.sac_bvh = BVHTree.FromPolygons(verts, sac_polys) if sac_polys else None

        fv, ff = [], []
        for ob in K.coll.objects:
            if ob is self.body or ob.type != 'MESH' or ob.get('inside') or not len(ob.data.polygons):
                continue
            off = len(fv)
            omw = ob.matrix_world
            fv.extend(omw @ v.co for v in ob.data.vertices)
            ff.extend(tuple(off + i for i in p.vertices) for p in ob.data.polygons)
        self.fitting_bvh = BVHTree.FromPolygons(fv, ff) if ff else None

        self.rcs_excl = []
        for row in K.fitdata:
            if row.get('kind') == 'thruster':
                seat = Vector(K.seats[row['id']])
                r0 = float(row['cones'][0]['r0']) if row.get('cones') else 0.24
                self.rcs_excl.append((seat, max(0.76, 3.2 * r0)))
        for row in K.points:
            if row.get('kind') == 'rcs':
                self.rcs_excl.append((Vector(row['pos']), 0.72))

        self.anchor_excl = []
        for row in K.points:
            if row.get('kind') in ('breach', 'board'):
                self.anchor_excl.append((Vector(row['pos']), 0.44))

        self.throats = []
        for row in K.fitdata:
            if row.get('kind') == 'gun' and row.get('mount') == 'spinal':
                mz = Vector(row['muzzles'][0])
                cal = float(row.get('cal', 0.82))
                self.throats.append((mz, max(0.82, cal)))

        self.x_aft_limit = -4.55
        self.seam_bands = _seam_bands(K, pad=0.14)
        self.xs = [row[0] for row in K.hull_sections]
        self.x_min, self.x_max = min(self.xs), max(self.xs)

    def section_center(self, x):
        xc = _clamp(x, self.x_min, self.x_max)
        sec = self.kit.sec_at(self.K.hull_sections, xc)
        return Vector((x, 0.0, 0.5 * (sec[3] + sec[4]))), float(sec[1]), 0.5 * (sec[4] - sec[3])

    def smooth_normal(self, pt, approx_nrm, step=0.08):
        n0 = Vector(approx_nrm).normalized()
        u = n0.orthogonal().normalized()
        v = n0.cross(u).normalized()
        acc = n0 * 2.0
        for du, dv in ((step, 0.0), (-step, 0.0), (0.0, step), (0.0, -step)):
            hit, nrm, _, _ = self.non_spine_bvh.find_nearest(pt + u * du + v * dv)
            if hit is not None and nrm.length > 1e-6:
                if nrm.dot(n0) < 0.0:
                    nrm = -nrm
                acc += nrm.normalized()
        return acc.normalized() if acc.length > 1e-6 else n0

    def sample_xt(self, x, th):
        cen, _, _ = self.section_center(x)
        rad = Vector((0.0, math.cos(th), math.sin(th))).normalized()
        origin = cen + rad * 7.5
        loc, nrm, _, _ = self.non_spine_bvh.ray_cast(origin, -rad, 9.0)
        if loc is None:
            loc, nrm, _, _ = self.hull_bvh.ray_cast(origin, -rad, 9.0)
        if loc is None:
            p_nom, n_nom = self.K.hpt(_clamp(x, self.x_min, self.x_max), th)
            loc, nrm, _, _ = self.non_spine_bvh.find_nearest(p_nom)
            if loc is None:
                return Vector(p_nom), Vector(n_nom).normalized()
        if nrm.dot(rad) < 0.0:
            nrm = -nrm
        return loc, self.smooth_normal(loc, nrm, step=0.07)

    def sample_bow(self, y, z):
        loc, nrm, _, _ = self.non_spine_bvh.ray_cast(Vector((9.5, y, z)), Vector((-1.0, 0.0, 0.0)), 6.0)
        if loc is None:
            return None, None
        if nrm.x < -0.15:
            nrm = -nrm
        return loc, self.smooth_normal(loc, nrm, step=0.06)

    def project(self, pt, hint_nrm=None):
        loc, nrm, _, _ = self.non_spine_bvh.find_nearest(pt)
        if loc is None:
            return None, None
        if hint_nrm is not None and nrm.dot(hint_nrm) < 0.0:
            nrm = -nrm
        return loc, self.smooth_normal(loc, nrm, step=0.06)

    def clear_of_sac(self, pt, pad=0.16):
        if self.sac_bvh is None:
            return True
        _, _, _, dist = self.sac_bvh.find_nearest(pt)
        return dist is None or dist >= pad

    def clear_of_spine(self, pt, pad=0.07):
        if self.spine_bvh is None:
            return True
        _, _, _, dist = self.spine_bvh.find_nearest(pt)
        return dist is None or dist >= pad

    def clear_of_fittings(self, pt, pad=0.07):
        if self.fitting_bvh is None:
            return True
        _, _, _, dist = self.fitting_bvh.find_nearest(pt)
        return dist is None or dist >= pad

    def clear_of_rcs(self, pt, extra=0.0):
        for cen, rad in self.rcs_excl:
            if (pt - cen).length < rad + extra:
                return False
        return True

    def clear_of_anchors(self, pt, extra=0.0):
        for cen, rad in self.anchor_excl:
            if (pt - cen).length < rad + extra:
                return False
        return True

    def clear_of_throats(self, pt, pad=0.34):
        if pt.x < 4.7:
            return True
        for mz, cal in self.throats:
            if math.hypot(pt.y - mz.y, pt.z - mz.z) < cal + pad:
                return False
        return True

    def clear_of_seams(self, x, pad=0.0):
        for lo, hi in self.seam_bands:
            if (lo - pad) <= x <= (hi + pad):
                return False
        return True

    def point_safe(self, pt, *, sac_pad=0.16, spine_pad=0.06, fit_pad=0.07,
                   anchor_pad=0.0, check_seams=False):
        if pt.x < self.x_aft_limit:
            return False
        if check_seams and not self.clear_of_seams(pt.x):
            return False
        if not self.clear_of_sac(pt, sac_pad):
            return False
        if not self.clear_of_spine(pt, spine_pad):
            return False
        if not self.clear_of_fittings(pt, fit_pad):
            return False
        if not self.clear_of_rcs(pt):
            return False
        if not self.clear_of_anchors(pt, anchor_pad):
            return False
        if not self.clear_of_throats(pt):
            return False
        return True


def _side_th(th_port, side):
    return th_port if side > 0 else math.pi - th_port


def _sweep_organic_rib(surf, samples, half_w_fn, rise_fn, sink_base, *,
                       profile='fluted', twist_freq=0.0, twist_amp=0.0,
                       mat_kind='cartilage', tone_val=0.45):
    """Sweep a watertight organic ridge/tendon/vein ribbon along surface (pos, nrm) samples.

    Base vertices plunge `-sink_base` deep into the hull skin; both ends ease smoothly below the hull
    so the rib grows seamlessly out of the shell and dives back beneath it with zero hard edges (R550).
    """
    m = len(samples)
    if m < 4:
        return None
    pts = [p for p, _ in samples]
    nrms = [n for _, n in samples]
    tangents = []
    for i in range(m):
        d = pts[min(m - 1, i + 1)] - pts[max(0, i - 1)]
        if d.length < 1e-7:
            d = Vector((1.0, 0.0, 0.0))
        t = d - nrms[i] * d.dot(nrms[i])
        tangents.append(t.normalized() if t.length > 1e-7 else nrms[i].orthogonal().normalized())

    if profile == 'fluted':
        prof = (
            (-1.12, -1.00, 1.00, 0.00),
            (-0.96, 0.16, 0.72, 0.12),
            (-0.60, 0.62, 0.28, 0.56),
            (-0.22, 0.92, 0.06, 0.88),
            (0.00, 1.00, 0.00, 1.00),
            (0.22, 0.92, 0.06, 0.88),
            (0.60, 0.62, 0.28, 0.56),
            (0.96, 0.16, 0.72, 0.12),
            (1.12, -1.00, 1.00, 0.00),
            (0.00, -1.25, 1.00, 0.00),
        )
    elif profile == 'lamella':
        # Slanted overlapping louver-like gill rib (sharp trailing edge, curved anterior belly)
        prof = (
            (-1.00, -1.00, 1.00, 0.00),
            (-0.85, 0.30, 0.60, 0.25),
            (-0.25, 0.94, 0.10, 0.90),
            (0.32, 1.00, 0.00, 1.00),
            (0.76, 0.52, 0.42, 0.35),
            (1.00, -1.00, 1.00, 0.00),
            (0.00, -1.20, 1.00, 0.00),
        )
    elif profile == 'chitin_rib':
        prof = (
            (-1.12, -1.00, 1.00, 0.00),
            (-0.96, 0.24, 0.65, 0.22),
            (-0.55, 0.84, 0.14, 0.82),
            (-0.16, 1.00, 0.00, 1.00),
            (0.34, 0.78, 0.18, 0.72),
            (0.78, 0.34, 0.55, 0.28),
            (1.08, -1.00, 1.00, 0.00),
            (0.00, -1.20, 1.00, 0.00),
        )
    elif profile == 'subcut':
        # Wide-skirted low subcutaneous vein swelling gently out of the hide (never a round worm on top)
        prof = (
            (-1.55, -0.95, 1.00, 0.00),
            (-1.12, 0.12, 0.78, 0.10),
            (-0.62, 0.68, 0.30, 0.62),
            (0.00, 1.00, 0.00, 1.00),
            (0.62, 0.68, 0.30, 0.62),
            (1.12, 0.12, 0.78, 0.10),
            (1.55, -0.95, 1.00, 0.00),
            (0.00, -1.15, 1.00, 0.00),
        )
    else:
        # 'cord': braided sinew tendon nestled in a segment crease
        prof = (
            (-1.10, -0.95, 1.00, 0.00),
            (-0.88, 0.32, 0.55, 0.25),
            (-0.46, 0.86, 0.12, 0.78),
            (0.00, 1.00, 0.00, 1.00),
            (0.46, 0.86, 0.12, 0.78),
            (0.88, 0.32, 0.55, 0.25),
            (1.10, -0.95, 1.00, 0.00),
            (0.00, -1.15, 1.00, 0.00),
        )

    rings = []
    attr_rings = []
    for i in range(m):
        u = i / (m - 1)
        end_env = _ease(u / 0.15) * _ease((1.0 - u) / 0.15)
        hw = max(0.010, half_w_fn(u) * (0.34 + 0.66 * end_env))
        rise = rise_fn(u)
        lat_shift = twist_amp * math.sin(twist_freq * u * math.tau) * end_env if twist_freq else 0.0

        p = pts[i]
        n = nrms[i]
        t = tangents[i]
        b = t.cross(n).normalized()

        ring = []
        arow = {}
        if mat_kind == 'carapace':
            for k in CARAPACE_ATTRS:
                arow[k] = []
        elif mat_kind == 'cartilage':
            for k in CARTILAGE_ATTRS:
                arow[k] = []

        for lx, lz, root_w, crest_w in prof:
            if lz >= 0.0:
                h_off = -sink_base * (1.0 - end_env) + (rise * lz) * end_env
            else:
                h_off = sink_base * lz * (0.45 + 0.55 * end_env)
            q = p + b * (lx * hw + lat_shift) + n * h_off
            if q.x > surf.body_max_x - 0.010:
                q = Vector((surf.body_max_x - 0.010, q.y, q.z))
            ring.append(q)
            if mat_kind == 'carapace':
                r_eff = max(root_w, 1.0 - end_env)
                c_eff = crest_w * end_env
                arow['scute_tone'].append(tone_val)
                arow['scute_progress'].append(0.30 + 0.68 * c_eff)
                arow['scute_ridge'].append(c_eff)
                arow['scute_damp'].append(0.86 * r_eff)
                arow['scute_plate'].append(0.24 + 0.76 * (1.0 - r_eff))
                arow['scute_seam'].append(0.90 * r_eff)
                arow['scute_pore'].append(0.0)
                arow['scute_bio'].append(0.0)
                arow['scute_sac_skin'].append(0.0)
                arow['scute_sac_mouth'].append(0.0)
            elif mat_kind == 'cartilage':
                arow['trim_root'].append(max(root_w, 1.0 - end_env))
                arow['trim_crest'].append(crest_w * end_env)
        rings.append(ring)
        attr_rings.append(arow)

    return _loft_closed(rings, attr_rings if attr_rings and attr_rings[0] else None, cap_offset=0.006)


# =================================================================================================
# Family 1: Grown Chitinous Dorsal Crest Folds & Layered Carapace Ridge Ribs
# =================================================================================================
def _build_dorsal_crest_shield(surf, x_fore, length, th_hi, th_lo, rise_peak, side, tone, phase):
    """Build one thick closed-manifold overlapping sculpted chitin crest plate on the real hull."""
    nu, nv = 14, 12
    sink_root = 0.088
    sink_side = 0.068
    thick_min = 0.052

    top_grid = []
    bot_grid = []
    top_attrs = {k: [] for k in CARAPACE_ATTRS}
    bot_attrs = {k: [] for k in CARAPACE_ATTRS}

    for i in range(nu + 1):
        u = i / nu
        for j in range(nv + 1):
            v = j / nv
            scallop = 0.11 * math.sin(math.tau * 1.5 * v + phase) * (u ** 2)
            x_here = x_fore - u * length - 0.38 * v * length * (0.28 + 0.72 * u) + scallop * length
            taper = 0.09 * ((1.0 - u) ** 2) + 0.05 * (u ** 3)
            v_eff = taper + v * (1.0 - 2.0 * taper)
            th_p = th_hi + (th_lo - th_hi) * v_eff + 0.028 * math.sin(math.pi * u + phase)
            th = _side_th(th_p, side)
            p, n = surf.sample_xt(x_here, th)

            if not surf.clear_of_spine(p, pad=0.055):
                th_p_safe = max(th_lo, th_p - 0.14)
                p, n = surf.sample_xt(x_here, _side_th(th_p_safe, side))

            lat_env = _ease(v / 0.17) * _ease((1.0 - v) / 0.17)
            if u < 0.87:
                lon_rise = _ease(u / 0.38) ** 0.84
            else:
                lon_rise = 1.0 - 0.38 * _ease((u - 0.87) / 0.13)
            flute_main = math.exp(-((v - 0.34) / 0.14) ** 2)
            flute_sec = math.exp(-((v - 0.68) / 0.13) ** 2)
            flute_h = 0.50 * flute_main + 0.30 * flute_sec
            growth_wave = 0.075 * math.sin(u * math.tau * 3.0 + phase) * _ease(u / 0.25)

            top_h = (-sink_root * (1.0 - _ease(u / 0.16))
                     - sink_side * (1.0 - lat_env)
                     + rise_peak * lat_env * (lon_rise * (0.64 + flute_h) + growth_wave))
            bot_h = min(top_h - thick_min, -sink_root * (1.0 - 0.35 * u * lat_env) - 0.025)

            top_grid.append(p + n * top_h)
            bot_grid.append(p + n * bot_h)

            root_m = max(1.0 - _ease(u / 0.24), (1.0 - lat_env) * 0.85)
            lip_m = _ease((u - 0.70) / 0.24) * lat_env
            ridge_m = _clamp(max(lip_m * 0.96, (flute_main * 0.92 + flute_sec * 0.62) * lat_env * _ease(u / 0.28)), 0.0, 1.0)
            damp_m = _clamp(max(root_m * 0.90, (1.0 - lat_env) * 0.72), 0.0, 1.0)
            plate_m = _clamp(0.24 + 0.76 * (1.0 - root_m * 0.82), 0.0, 1.0)
            seam_m = _clamp(root_m * 0.94, 0.0, 1.0)

            for dst, is_bot in ((top_attrs, False), (bot_attrs, True)):
                dst['scute_tone'].append(tone)
                dst['scute_progress'].append(0.15 + 0.85 * u if not is_bot else 0.10)
                dst['scute_ridge'].append(0.0 if is_bot else ridge_m)
                dst['scute_damp'].append(0.90 if is_bot else damp_m)
                dst['scute_plate'].append(0.20 if is_bot else plate_m)
                dst['scute_seam'].append(0.92 if is_bot else seam_m)
                dst['scute_pore'].append(0.0)
                dst['scute_bio'].append(0.0)
                dst['scute_sac_skin'].append(0.0)
                dst['scute_sac_mouth'].append(0.0)

    row = nv + 1
    half = (nu + 1) * row
    verts = [tuple(q) for q in top_grid] + [tuple(q) for q in bot_grid]
    attrs = {k: top_attrs[k] + bot_attrs[k] for k in CARAPACE_ATTRS}
    faces = []
    for i in range(nu):
        for j in range(nv):
            v0 = i * row + j
            quad = (v0, v0 + 1, v0 + row + 1, v0 + row)
            faces.append(quad)
            faces.append(tuple(q + half for q in reversed(quad)))

    rim = (list(range(row))
           + list(range(2 * row - 1, half, row))
           + list(range(half - 2, half - row - 1, -1))
           + list(range(half - 2 * row, 0, -row)))
    for a, b in zip(rim, rim[1:] + rim[:1]):
        faces.append((b, a, a + half, b + half))
    if side < 0:
        faces = [f[::-1] for f in faces]
    return verts, faces, attrs


def _build_family_1_dorsal_crests(K, surf):
    """Family 1: Layered overlapping dorsal chitin crest shields, swept carapace ribs, and brow plates."""
    crest_parts = []
    rib_chitin_parts = []
    rib_cart_parts = []

    # 1A. 6 matched pairs of bold layered sculpted dorsal crest shields flanking the blade row
    shield_specs = (
        # (x_fore, length, th_hi, th_lo, rise_peak, tone, phase)
        (5.08, 1.05, 1.38, 0.70, 0.185, 0.34, 0.4),
        (4.14, 0.78, 1.36, 0.72, 0.175, 0.58, 1.3),
        (2.48, 0.98, 1.36, 0.68, 0.210, 0.30, 2.1),
        (1.42, 0.94, 1.36, 0.68, 0.205, 0.62, 3.0),
        (0.46, 0.78, 1.36, 0.70, 0.185, 0.36, 4.1),
        (-1.12, 0.98, 1.36, 0.74, 0.175, 0.56, 5.0),
    )
    for xf, ln, th_hi, th_lo, rise, tone, ph in shield_specs:
        for side in (1, -1):
            sh = _build_dorsal_crest_shield(surf, xf, ln, th_hi, th_lo, rise, side, tone, ph)
            crest_parts.append(sh)

            # Long sweeping fluted bone-cartilage crest rib curving from dorsal shield crown down onto the shoulder
            keel_pts = []
            for k in range(24):
                u = k / 23.0
                xk = xf - 0.06 * ln - u * (ln * 1.18) - 0.22 * ln * (u ** 1.3)
                th_p = (th_hi - 0.18) - 0.54 * (u ** 1.05) + 0.04 * math.sin(u * math.pi)
                p, n = surf.sample_xt(xk, _side_th(th_p, side))
                if not surf.clear_of_spine(p, pad=0.055):
                    continue
                if not surf.clear_of_sac(p, pad=0.20):
                    break
                # Follow shield crown height gently on the upper half, then merge smoothly into hull shoulder
                shield_lift = 0.088 * _ease(u / 0.22) * _ease((0.88 - u) / 0.40)
                keel_pts.append((p + n * shield_lift, n))
            if len(keel_pts) >= 8:
                kr = _sweep_organic_rib(
                    surf, keel_pts,
                    lambda u: 0.064 * (0.62 + 0.45 * math.sin(u * math.pi)),
                    lambda u: 0.086 * (0.58 + 0.48 * math.sin(u * math.pi)),
                    sink_base=0.072, profile='fluted', mat_kind='cartilage',
                )
                if kr:
                    rib_cart_parts.append(kr)

    # 1B. Swept fluted carapace shoulder-to-flank ridge ribs cascading aft across the upper flanks
    shoulder_ribs = (
        # (x_start, x_end, th_start, th_end, rise, half_w, tone)
        (4.92, 3.52, 1.24, 0.56, 0.135, 0.105, 0.42),
        (2.46, 1.02, 1.20, 0.54, 0.148, 0.112, 0.32),
        (1.48, 0.08, 1.22, 0.56, 0.144, 0.110, 0.58),
        (0.50, -0.22, 1.24, 0.64, 0.128, 0.098, 0.38),
        (-1.08, -2.42, 1.22, 0.56, 0.132, 0.102, 0.52),
        (-2.04, -3.28, 1.18, 0.54, 0.110, 0.090, 0.36),
    )
    for x0, x1, th0, th1, rise, hw, tone in shoulder_ribs:
        for side in (1, -1):
            samples = []
            for k in range(22):
                u = k / 21.0
                xk = x0 + (x1 - x0) * u
                thp = th0 + (th1 - th0) * (u ** 0.85) + 0.045 * math.sin(u * math.pi)
                p, n = surf.sample_xt(xk, _side_th(thp, side))
                if not surf.clear_of_sac(p, pad=0.18):
                    break
                samples.append((p, n))
            if len(samples) >= 6:
                rr = _sweep_organic_rib(
                    surf, samples,
                    lambda u, hw_=hw: hw_ * (0.65 + 0.45 * math.sin(u * math.pi)),
                    lambda u, r_=rise: r_ * (0.55 + 0.55 * math.sin(u * math.pi)),
                    sink_base=0.072, profile='chitin_rib', mat_kind='carapace', tone_val=tone,
                )
                if rr:
                    rib_chitin_parts.append(rr)

    # 1C. Sleek integrated prow brow ridge & central forehead dorsal crest (hugging dome cleanly, no sticking horn)
    nasal_samples = []
    for k in range(22):
        u = k / 21.0
        z_k = 0.34 + 1.66 * u
        p, n = surf.sample_bow(0.0, z_k)
        if p is not None and surf.clear_of_throats(p, pad=0.26):
            nasal_samples.append((p, n))
    if len(nasal_samples) >= 6:
        # Dark calcified chitin base crest hugging the forehead tightly
        nk_base = _sweep_organic_rib(
            surf, nasal_samples,
            lambda u: 0.145 * (0.58 + 0.48 * math.sin(u * math.pi)),
            lambda u: 0.088 * (0.55 + 0.52 * math.sin(u * math.pi)),
            sink_base=0.078, profile='chitin_rib', mat_kind='carapace', tone_val=0.32,
        )
        if nk_base:
            rib_chitin_parts.append(nk_base)
        # Subtle recessed smoked-ochre cartilage ridge crowning only the upper forehead crest
        nk_top = _sweep_organic_rib(
            surf, nasal_samples[4:-2],
            lambda u: 0.056 * (0.55 + 0.52 * math.sin(u * math.pi)),
            lambda u: 0.094 * (0.52 + 0.54 * math.sin(u * math.pi)),
            sink_base=0.068, profile='fluted', mat_kind='cartilage',
        )
        if nk_top:
            rib_cart_parts.append(nk_top)

    # Paired sculpted prow brow crest arches curving over the upper forehead above the two throats
    for side in (1, -1):
        for tier, (z_off, y_span, rise_b) in enumerate(((1.24, 1.88, 0.125), (0.74, 2.06, 0.110))):
            brow_samples = []
            for k in range(22):
                u = k / 21.0
                yk = side * (0.22 + y_span * u)
                zk = z_off - 0.50 * (u ** 1.40) + 0.12 * math.sin(u * math.pi)
                p, n = surf.sample_bow(yk, zk)
                if p is not None and surf.clear_of_throats(p, pad=0.28) and surf.clear_of_rcs(p):
                    brow_samples.append((p, n))
            if len(brow_samples) >= 6:
                br = _sweep_organic_rib(
                    surf, brow_samples,
                    lambda u: 0.112 * (0.62 + 0.45 * math.sin(u * math.pi)),
                    lambda u, rb=rise_b: rb * (0.58 + 0.50 * math.sin(u * math.pi)),
                    sink_base=0.075, profile='chitin_rib', mat_kind='carapace',
                    tone_val=0.34 + 0.20 * tier,
                )
                if br:
                    rib_chitin_parts.append(br)

    objs = []
    for nm, parts, mat_nm, keys in (
        ('chorus_trim_dorsal_crests', crest_parts, 'carapace', CARAPACE_ATTRS),
        ('chorus_trim_carapace_ribs', rib_chitin_parts, 'carapace', CARAPACE_ATTRS),
        ('chorus_trim_dorsal_keels', rib_cart_parts, 'cartilage', CARTILAGE_ATTRS),
    ):
        v, f, a = _join_parts(parts, keys)
        ob = _make_trim_obj(K, nm, v, f, mat_nm, a)
        if ob:
            objs.append(ob)
    return objs


# =================================================================================================
# Family 2: Sleek Ribbed Bio-Luminescent Spiracle Vents (4 matched pairs = 8 living gill organs)
# =================================================================================================
def _find_spiracle_frame(surf, x_c, th_port, half_len, half_h, side):
    """Find a clean BVH frame on the hull for one sleek gill spiracle at (x_c, th_port) on `side`."""
    th_try = _side_th(th_port, side)
    p0, n0 = surf.sample_xt(x_c, th_try)
    t_fwd = Vector((1.0, 0.0, 0.0)) - n0 * n0.x
    t_fwd = t_fwd.normalized() if t_fwd.length > 1e-6 else Vector((1.0, 0.0, 0.0))
    t_up = n0.cross(t_fwd)
    if t_up.z < 0.0:
        t_up = -t_up
    t_up.normalize()
    # Slight aft-downward sweep matching carapace shingle flow
    tilt = math.radians(-16.0)
    u_ax = (t_fwd * math.cos(tilt) + t_up * math.sin(tilt)).normalized()
    v_ax = (t_up * math.cos(tilt) - t_fwd * math.sin(tilt)).normalized()

    for ang in (0.0, 0.78, 1.57, 2.35, 3.14, 3.92, 4.71, 5.50):
        probe = p0 + u_ax * (half_len * 1.32 * math.cos(ang)) + v_ax * (half_h * 1.55 * math.sin(ang))
        hp, _ = surf.project(probe, n0)
        if hp is None or not surf.point_safe(hp, sac_pad=0.18, spine_pad=0.08, fit_pad=0.08, check_seams=True):
            return None
    return p0, n0, u_ax, v_ax


def _build_one_spiracle(surf, frame_data, half_len, half_h, phase):
    """Build one sleek, swept-aft living gill spiracle seated via BVH.

    Features an asymmetric flared chitin operculum hood growing seamlessly out of the carapace
    fore-brow, low tucked lower lip, dark wet recessed respiratory throat, 7 sharply raked
    louver-like bone-cartilage gill lamellae (zero teeth look), and soft recessed pale-amber
    inner breath-glow visible between the angled gill slits.
    """
    p0, n0, u_ax, v_ax = frame_data

    def surf_uv(su, sv):
        q = p0 + u_ax * su + v_ax * sv
        loc, nrm = surf.project(q, n0)
        if loc is None:
            return q, n0
        return loc, nrm

    # 2A. Asymmetric swept chitin operculum hood + tucked lower lip roll (_torus_closed)
    m_ring = 40
    cowl_rings = []
    cowl_attrs = []
    for i in range(m_ring):
        a = math.tau * i / m_ring
        ca, sa = math.cos(a), math.sin(a)
        # Sleek teardrop-almond gill slit: fuller forward (ca > 0), tapered sleekly aft (ca < 0)
        taper_aft = 0.80 + 0.20 * _ease((ca + 0.85) / 1.70)
        pinch = (1.0 - 0.16 * (ca * ca)) * taper_aft
        ru = half_len * ca
        rv = half_h * sa * pinch

        rad_u = ca / max(0.25, half_len)
        rad_v = sa / max(0.18, half_h)
        rmag = math.hypot(rad_u, rad_v)
        ou, ov = rad_u / rmag, rad_v / rmag

        # Upper-forward operculum hood flares broad & proud out of the carapace; lower/aft lip stays sleek & low
        upper_m = _ease((sa + 0.15) / 0.70)
        fore_m = _ease((ca + 0.45) / 1.15)
        hood_k = 0.35 + 0.65 * max(upper_m * (0.65 + 0.35 * fore_m), 0.35 * fore_m)
        ripple = 1.0 + 0.08 * math.sin(4.0 * a + phase)
        lip_w = (0.075 + 0.105 * hood_k) * ripple * (0.76 + 0.24 * (1.0 - 0.35 * ca * ca))
        lip_h = (0.042 + 0.092 * hood_k) * ripple * (0.78 + 0.22 * (1.0 - 0.30 * ca * ca))
        sink = 0.084

        # Flared smooth operculum skirt blending into hull skin with zero hard ring edge (R550)
        lip_prof = (
            (-0.14, -0.45, 0.90, 0.00),
            (-0.08, 0.38, 0.42, 0.38),
            (0.08, 0.94, 0.08, 0.92),
            (0.36, 1.00, 0.00, 1.00),
            (0.76, 0.54, 0.38, 0.44),
            (1.18, 0.14, 0.74, 0.10),
            (1.52, -0.82, 1.00, 0.00),
            (0.52, -1.05, 1.00, 0.00),
        )
        ring = []
        arow = {k: [] for k in CARAPACE_ATTRS}
        for sr, sh, root_w, crest_w in lip_prof:
            loc, nrm = surf_uv(ru + ou * (sr * lip_w), rv + ov * (sr * lip_w))
            off_n = (sh * lip_h) if sh >= 0.0 else (sh * sink)
            ring.append(loc + nrm * off_n)
            arow['scute_tone'].append(0.32 + 0.16 * hood_k)
            arow['scute_progress'].append(0.20 + 0.78 * crest_w)
            arow['scute_ridge'].append(crest_w * (0.68 + 0.32 * hood_k))
            arow['scute_damp'].append(0.88 * root_w)
            arow['scute_plate'].append(0.24 + 0.76 * (1.0 - root_w * 0.85))
            arow['scute_seam'].append(0.92 * root_w)
            arow['scute_pore'].append(0.0)
            arow['scute_bio'].append(0.0)
            arow['scute_sac_skin'].append(0.0)
            arow['scute_sac_mouth'].append(0.0)
        cowl_rings.append(ring)
        cowl_attrs.append(arow)
    cowl_part = _torus_closed(cowl_rings, cowl_attrs)

    # 2B. Dark wet fleshy recessed basin liner (`maw`)
    basin_rings = []
    n_rad = 26
    for r_k, h_off in ((1.04, -0.072), (0.94, 0.006), (0.72, 0.010), (0.34, 0.004)):
        ring = []
        for j in range(n_rad):
            a = math.tau * j / n_rad
            ca, sa = math.cos(a), math.sin(a)
            taper_aft = 0.80 + 0.20 * _ease((ca + 0.85) / 1.70)
            pinch = (1.0 - 0.16 * (ca * ca)) * taper_aft
            loc, nrm = surf_uv(half_len * ca * r_k, half_h * sa * pinch * r_k)
            ring.append(loc + nrm * h_off)
        basin_rings.append(ring)
    basin_part = _loft_closed(basin_rings, None, cap_offset=0.003)

    # 2C. Deeply recessed warm amber-olive bioluminescent gill membrane (`spiracle_bio`)
    # Sits strictly recessed BEHIND the slanted gill lamellae (+0.018 vs +0.048 ribs vs +0.130 cowl!)
    bio_rings = []
    bio_attrs = []
    for r_k, h_off, bd in (
        (0.86, -0.052, 0.00),
        (0.78, 0.010, 0.18),
        (0.56, 0.017, 0.76),
        (0.24, 0.019, 1.00),
    ):
        ring = []
        arow = {'bio_depth': []}
        for j in range(n_rad):
            a = math.tau * j / n_rad
            ca, sa = math.cos(a), math.sin(a)
            taper_aft = 0.80 + 0.20 * _ease((ca + 0.85) / 1.70)
            pinch = (1.0 - 0.16 * (ca * ca)) * taper_aft
            loc, nrm = surf_uv(half_len * ca * r_k, half_h * sa * pinch * r_k)
            ring.append(loc + nrm * h_off)
            arow['bio_depth'].append(bd * (0.86 + 0.14 * math.cos(2.0 * a + phase)))
        bio_rings.append(ring)
        bio_attrs.append(arow)
    bio_part = _loft_closed(bio_rings, bio_attrs, cap_offset=0.003)

    # 2D. 7 Sharply raked louver-like bone-cartilage gill lamellae (38 deg aft slant, recessed inside cowl!)
    gill_parts = []
    n_gills = 7
    for gi in range(n_gills):
        f_g = -0.72 + 1.44 * (gi / (n_gills - 1))
        taper_aft = 0.80 + 0.20 * _ease((f_g + 0.85) / 1.70)
        h_local = half_h * math.sqrt(max(0.18, 1.0 - f_g * f_g)) * (1.0 - 0.16 * f_g * f_g) * taper_aft
        rib_samples = []
        for k in range(13):
            s_t = -1.0 + 2.0 * (k / 12.0)  # -1 = lower lip, +1 = upper operculum hood
            # Sharp 38-deg aft louver slant + gentle curved gill bow (reads unmistakably as gills, zero teeth!)
            su = f_g * half_len + 0.18 * half_len * s_t - 0.05 * half_len * (1.0 - s_t * s_t)
            sv = s_t * (h_local + 0.048)
            loc, nrm = surf_uv(su, sv)
            rib_samples.append((loc, nrm))
        rib_h = 0.044 + 0.012 * (1.0 - abs(f_g))
        rib_w = 0.022 + 0.005 * (1.0 - abs(f_g))
        gp = _sweep_organic_rib(
            surf, rib_samples,
            lambda u, w_=rib_w: w_ * (0.68 + 0.38 * math.sin(u * math.pi)),
            lambda u, h_=rib_h: h_ * (0.52 + 0.56 * math.sin(u * math.pi)),
            sink_base=0.048, profile='lamella', mat_kind='cartilage',
        )
        if gp:
            gill_parts.append(gp)

    return cowl_part, gill_parts, basin_part, bio_part, p0, n0


def _build_family_2_spiracles(K, surf):
    """Family 2: 4 matched pairs of sleek, swept-aft ribbed bio-luminescent spiracle vents."""
    spiracle_specs = (
        # (x_c, th_port, half_len, half_h, phase)
        (4.32, 0.44, 0.44, 0.125, 0.5),
        (1.80, 0.36, 0.50, 0.135, 1.4),
        (0.50, 0.44, 0.44, 0.125, 2.3),
        (-1.92, 0.46, 0.40, 0.115, 3.2),
    )
    cowls, gills, basins, bios = [], [], [], []
    anchors = []
    for x_c, th_p, hl, hh, ph in spiracle_specs:
        pair_frames = None
        for dth in (0.0, 0.05, 0.10, 0.16, 0.22):
            fp = _find_spiracle_frame(surf, x_c, th_p + dth, hl, hh, 1)
            fs = _find_spiracle_frame(surf, x_c, th_p + dth, hl, hh, -1)
            if fp is not None and fs is not None:
                pair_frames = ((1, fp), (-1, fs))
                break
        if pair_frames is None:
            continue
        for side, fr in pair_frames:
            cw, gl, bs, bo, p0, n0 = _build_one_spiracle(surf, fr, hl, hh, ph + (0.0 if side > 0 else 0.7))
            cowls.append(cw)
            gills.extend(gl)
            basins.append(bs)
            bios.append(bo)
            anchors.append((p0, n0, side, x_c))

    if len(anchors) < 8:
        raise ValueError(f'{K.code}: placed only {len(anchors)} spiracle vents (expected 8 matched pairs)')

    objs = []
    for nm, parts, mat_nm, keys in (
        ('chorus_trim_spiracle_cowls', cowls, 'carapace', CARAPACE_ATTRS),
        ('chorus_trim_spiracle_gills', gills, 'cartilage', CARTILAGE_ATTRS),
        ('chorus_trim_spiracle_basins', basins, 'maw', ()),
        ('chorus_trim_spiracle_bio', bios, 'spiracle_bio', BIO_ATTRS),
    ):
        v, f, a = _join_parts(parts, keys)
        ob = _make_trim_obj(K, nm, v, f, mat_nm, a)
        if ob:
            objs.append(ob)
    return objs, anchors


# =================================================================================================
# Family 3: Raised Bone-Cartilage Collar Tendons & Braided Segment Folds
# =================================================================================================
def _build_family_3_collar_tendons(K, surf, spiracle_anchors):
    """Family 3: Tapered bone-cartilage collar arches, braided sinew folds, and sac-arch brow buttresses."""
    cart_parts = []
    sinew_parts = []

    def clear_of_spiracles(pt, pad=0.36):
        return all((pt - ap).length >= pad for ap, _, _, _ in spiracle_anchors)

    # 3A. Bold prow-to-body crown collar tendon arch + twin braided sinews (fore of B-1, behind bow dome)
    for side in (1, -1):
        collar_pts, sinew_a_pts, sinew_b_pts = [], [], []
        for k in range(30):
            u = k / 29.0
            th_p = 1.46 - 1.62 * u
            x_k = 5.18 - 0.44 * (u ** 1.25) + 0.08 * math.sin(u * math.pi)
            p, n = surf.sample_xt(x_k, _side_th(th_p, side))
            if not surf.point_safe(p, sac_pad=0.18, spine_pad=0.07, fit_pad=0.07, check_seams=True):
                continue
            if not clear_of_spiracles(p, pad=0.36):
                continue
            collar_pts.append((p, n))
            pa, na = surf.sample_xt(x_k + 0.135, _side_th(th_p, side))
            pb, nb = surf.sample_xt(x_k - 0.135, _side_th(th_p, side))
            sinew_a_pts.append((pa, na))
            sinew_b_pts.append((pb, nb))

        if len(collar_pts) >= 8:
            c_rib = _sweep_organic_rib(
                surf, collar_pts,
                lambda u: 0.098 * (0.70 + 0.36 * math.sin(u * math.pi)) * (1.0 + 0.12 * math.sin(u * math.tau * 5.0)),
                lambda u: 0.098 * (0.62 + 0.44 * math.sin(u * math.pi)) * (1.0 + 0.15 * math.sin(u * math.tau * 5.0)),
                sink_base=0.074, profile='fluted', mat_kind='cartilage',
            )
            if c_rib:
                cart_parts.append(c_rib)
        for s_pts, phase_s in ((sinew_a_pts, 0.0), (sinew_b_pts, 0.5)):
            if len(s_pts) >= 8:
                sr = _sweep_organic_rib(
                    surf, s_pts,
                    lambda u: 0.044 * (0.68 + 0.38 * math.sin(u * math.pi)),
                    lambda u: 0.036 * (0.62 + 0.44 * math.sin(u * math.pi)),
                    sink_base=0.050, profile='cord', twist_freq=4.5, twist_amp=0.016 * (1.0 if phase_s == 0.0 else -1.0),
                    mat_kind='sinew',
                )
                if sr:
                    sinew_parts.append(sr)

    # 3B. 5 Full sweeping inter-segment carapace junction tendon arches threading cleanly BETWEEN spiracles
    segment_arches = (
        # (x_top, sweep_aft, th_start, th_end, width, height)
        (3.86, 0.38, 1.38, 0.16, 0.082, 0.082),
        (2.38, 0.40, 1.38, 0.16, 0.088, 0.090),
        (1.24, 0.38, 1.38, 0.16, 0.086, 0.088),
        (-1.14, 0.36, 1.38, 0.16, 0.080, 0.082),
        (-2.36, 0.34, 1.36, 0.16, 0.076, 0.076),
    )
    for x_top, sw, th0, th1, rw, rh in segment_arches:
        for side in (1, -1):
            main_pts, braid_pts = [], []
            for k in range(28):
                u = k / 27.0
                th_p = th0 + (th1 - th0) * u
                x_k = x_top - sw * (u ** 1.15)
                p, n = surf.sample_xt(x_k, _side_th(th_p, side))
                if not surf.point_safe(p, sac_pad=0.18, spine_pad=0.065, fit_pad=0.07, check_seams=True):
                    break
                if not clear_of_spiracles(p, pad=0.38):
                    break
                main_pts.append((p, n))
                pb, nb = surf.sample_xt(x_k - 0.105, _side_th(th_p, side))
                braid_pts.append((pb, nb))
            if len(main_pts) >= 7:
                rib = _sweep_organic_rib(
                    surf, main_pts,
                    lambda u, w_=rw: w_ * (0.68 + 0.40 * math.sin(u * math.pi)) * (1.0 + 0.12 * math.sin(u * math.tau * 4.0)),
                    lambda u, h_=rh: h_ * (0.60 + 0.48 * math.sin(u * math.pi)) * (1.0 + 0.15 * math.sin(u * math.tau * 4.0)),
                    sink_base=0.066, profile='fluted', mat_kind='cartilage',
                )
                if rib:
                    cart_parts.append(rib)
            if len(braid_pts) >= 7:
                br = _sweep_organic_rib(
                    surf, braid_pts,
                    lambda u: 0.040 * (0.65 + 0.40 * math.sin(u * math.pi)),
                    lambda u: 0.032 * (0.60 + 0.45 * math.sin(u * math.pi)),
                    sink_base=0.046, profile='cord', twist_freq=3.5, twist_amp=0.014,
                    mat_kind='sinew',
                )
                if br:
                    sinew_parts.append(br)

    # 3C. Stern narrowing tendon collar ahead of Q2 siphons and stern pulse vents (framing T1 root cleanly)
    for side in (1, -1):
        stern_pts, stern_sin = [], []
        for k in range(24):
            u = k / 23.0
            th_p = 0.94 - 2.12 * u
            x_k = -3.18 - 0.24 * math.sin(u * math.pi)
            p, n = surf.sample_xt(x_k, _side_th(th_p, side))
            if not surf.point_safe(p, sac_pad=0.18, spine_pad=0.07, fit_pad=0.08, check_seams=True):
                continue
            stern_pts.append((p, n))
            ps, ns = surf.sample_xt(x_k + 0.10, _side_th(th_p, side))
            stern_sin.append((ps, ns))
        if len(stern_pts) >= 8:
            sr = _sweep_organic_rib(
                surf, stern_pts,
                lambda u: 0.074 * (0.68 + 0.38 * math.sin(u * math.pi)),
                lambda u: 0.074 * (0.62 + 0.44 * math.sin(u * math.pi)),
                sink_base=0.062, profile='fluted', mat_kind='cartilage',
            )
            if sr:
                cart_parts.append(sr)
        if len(stern_sin) >= 8:
            ss = _sweep_organic_rib(
                surf, stern_sin,
                lambda u: 0.038 * (0.65 + 0.40 * math.sin(u * math.pi)),
                lambda u: 0.030 * (0.60 + 0.45 * math.sin(u * math.pi)),
                sink_base=0.046, profile='cord', twist_freq=4.0, twist_amp=0.013,
                mat_kind='sinew',
            )
            if ss:
                sinew_parts.append(ss)

    # 3D. Curved skeletal sac-arch brow buttresses cradling each bile sac cleanly OUTSIDE flank_sac_region
    sac_markers = sorted(
        [o for o in bpy.data.objects if o.get('flank_sac')],
        key=lambda o: int(o['flank_sac']),
    )
    for mk in sac_markers:
        cen = mk.matrix_world.translation.copy()
        nrm_s = Vector(mk['flank_normal']).normalized()
        u_s = (Vector((1.0, 0.0, 0.0)) - nrm_s * nrm_s.x).normalized()
        v_s = nrm_s.cross(u_s)
        if v_s.z < 0.0:
            v_s = -v_s
        v_s.normalize()
        arch_pts, arch_sin = [], []
        for k in range(20):
            ang = math.radians(22.0 + 136.0 * (k / 19.0))
            rad = 1.66 * 0.98
            probe = cen + u_s * (rad * math.cos(ang) - 0.10) + v_s * (rad * math.sin(ang) - 0.04)
            hp, hn = surf.project(probe, nrm_s)
            if hp is None:
                continue
            if not surf.point_safe(hp, sac_pad=0.18, spine_pad=0.08, fit_pad=0.08, check_seams=False):
                continue
            if not clear_of_spiracles(hp, pad=0.34):
                continue
            arch_pts.append((hp, hn))
            probe_in = cen + u_s * ((rad + 0.11) * math.cos(ang) - 0.10) + v_s * ((rad + 0.11) * math.sin(ang) - 0.04)
            hi, hni = surf.project(probe_in, nrm_s)
            if hi is not None and surf.clear_of_sac(hi, pad=0.18) and clear_of_spiracles(hi, pad=0.34):
                arch_sin.append((hi, hni))
        if len(arch_pts) >= 7:
            ar = _sweep_organic_rib(
                surf, arch_pts,
                lambda u: 0.072 * (0.62 + 0.45 * math.sin(u * math.pi)),
                lambda u: 0.070 * (0.58 + 0.50 * math.sin(u * math.pi)),
                sink_base=0.058, profile='fluted', mat_kind='cartilage',
            )
            if ar:
                cart_parts.append(ar)
        if len(arch_sin) >= 7:
            as_ = _sweep_organic_rib(
                surf, arch_sin,
                lambda u: 0.036 * (0.65 + 0.40 * math.sin(u * math.pi)),
                lambda u: 0.028 * (0.60 + 0.44 * math.sin(u * math.pi)),
                sink_base=0.044, profile='cord', twist_freq=3.0, twist_amp=0.011,
                mat_kind='sinew',
            )
            if as_:
                sinew_parts.append(as_)

    objs = []
    for nm, parts, mat_nm, keys in (
        ('chorus_trim_collar_tendons', cart_parts, 'cartilage', CARTILAGE_ATTRS),
        ('chorus_trim_collar_sinews', sinew_parts, 'sinew', ()),
    ):
        v, f, a = _join_parts(parts, keys)
        ob = _make_trim_obj(K, nm, v, f, mat_nm, a)
        if ob:
            objs.append(ob)
    return objs


# =================================================================================================
# Family 4: Subcutaneous Branching Nerve Veins & Dark Chitin Bio-Sensory Nodes / Follicles
# =================================================================================================
def _build_follicle(surf, p, n, radius, rise, seed_phase, with_core=False):
    """Build one smooth elongated dark-chitin sensory follicle calyx + optional recessed bio-sensory pit."""
    u = n.orthogonal().normalized()
    v = n.cross(u).normalized()
    # Slight random in-plane rotation so organic sensory nodules vary naturally
    ca0, sa0 = math.cos(seed_phase), math.sin(seed_phase)
    u, v = (u * ca0 + v * sa0).normalized(), (v * ca0 - u * sa0).normalized()

    m_ring = 18
    sink = 0.038
    rings = []
    attrs = []
    # Flared dark-chitin caldera rim blending organically into carapace groove (zero pale triangles!)
    prof = (
        (0.46, -0.35, 0.90, 0.00),
        (0.56, 0.58, 0.30, 0.65),
        (0.84, 1.00, 0.00, 1.00),
        (1.22, 0.46, 0.45, 0.40),
        (1.62, -0.88, 1.00, 0.00),
        (0.85, -1.05, 1.00, 0.00),
    )
    for i in range(m_ring):
        a = math.tau * i / m_ring
        ca, sa = math.cos(a), math.sin(a)
        # Smooth organic oval (1.28:1 aspect + gentle 2/4-fold modulation, never triangular)
        wob = 1.0 + 0.05 * math.cos(2.0 * a + seed_phase) + 0.03 * math.sin(4.0 * a)
        ring = []
        arow = {k: [] for k in CARAPACE_ATTRS}
        for sr, sh, rw, cw in prof:
            rx = radius * 1.18 * sr * wob
            ry = radius * 0.92 * sr * wob
            off_n = (sh * rise) if sh >= 0.0 else (sh * sink)
            ring.append(p + u * (ca * rx) + v * (sa * ry) + n * off_n)
            arow['scute_tone'].append(0.36 + 0.14 * math.sin(seed_phase))
            arow['scute_progress'].append(0.25 + 0.72 * cw)
            arow['scute_ridge'].append(cw * 0.85)
            arow['scute_damp'].append(0.88 * rw)
            arow['scute_plate'].append(0.22 + 0.78 * (1.0 - rw * 0.85))
            arow['scute_seam'].append(0.92 * rw)
            arow['scute_pore'].append(0.0)
            arow['scute_bio'].append(0.0)
            arow['scute_sac_skin'].append(0.0)
            arow['scute_sac_mouth'].append(0.0)
        rings.append(ring)
        attrs.append(arow)
    cup = _torus_closed(rings, attrs)

    core = None
    if with_core:
        # Tiny recessed dim warm-amber bio-sensory pit sitting strictly BELOW the outer chitin lip
        c_rings = []
        c_attrs = []
        r_c = radius * 0.50
        for rk, hk, bd in ((0.95, -0.024, 0.0), (0.84, 0.002, 0.20), (0.56, rise * 0.36, 0.72), (0.26, rise * 0.44, 0.92)):
            cr = []
            ca_row = {'bio_depth': []}
            for j in range(12):
                a = math.tau * j / 12.0
                cr.append(p + u * (math.cos(a) * r_c * 1.15 * rk) + v * (math.sin(a) * r_c * 0.90 * rk) + n * hk)
                ca_row['bio_depth'].append(bd)
            c_rings.append(cr)
            c_attrs.append(ca_row)
        core = _loft_closed(c_rings, c_attrs, cap_offset=0.002)
    return cup, core


def _build_family_4_veins_and_nodes(K, surf, spiracle_anchors):
    """Family 4: Subcutaneous branching nerve veins in flank valleys & creases + dark chitin sensory follicles."""
    vein_parts = []
    follicle_parts = []
    core_parts = []
    rng = random.Random(2916)

    def clear_of_spiracles(pt, pad=0.46):
        return all((pt - ap).length >= pad for ap, _, _, _ in spiracle_anchors)

    def trace_vein(xt_curve, base_r, rise_r, *, allow_sac_margin=0.18, spir_pad=0.44):
        runs = []
        cur = []
        for xk, thk in xt_curve:
            p, n = surf.sample_xt(xk, thk)
            if surf.point_safe(p, sac_pad=allow_sac_margin, spine_pad=0.08, fit_pad=0.07, check_seams=False) and clear_of_spiracles(p, pad=spir_pad):
                cur.append((p, n))
            else:
                if len(cur) >= 5:
                    runs.append(cur)
                cur = []
        if len(cur) >= 5:
            runs.append(cur)
        for seg in runs:
            vmesh = _sweep_organic_rib(
                surf, seg,
                lambda u, br=base_r: br * (0.52 + 0.56 * math.sin(u * math.pi)),
                lambda u, rr=rise_r: rr * (0.48 + 0.60 * math.sin(u * math.pi)),
                sink_base=0.036, profile='subcut', mat_kind='sinew',
            )
            if vmesh:
                vein_parts.append(vmesh)
        return runs

    # 4A. Subcutaneous branching vascular/nerve trees strictly routed through softer flank valleys,
    # ventral belly hide, and deep carapace segment creases (NEVER crossing straight across dorsal plates!)
    for side in (1, -1):
        # Lower-belly subcutaneous nerve cord threading beneath the 3 flank sacs along the ventral hide
        trunk_belly = []
        for k in range(44):
            u = k / 43.0
            xk = 4.15 - 7.35 * u
            th_p = -1.06 + 0.08 * math.sin(u * math.tau * 2.5 - 0.3)
            trunk_belly.append((xk, _side_th(th_p, side)))
        trace_vein(trunk_belly, base_r=0.038, rise_r=0.022)

        # Organic bifurcating nerve trees ascending inter-sac flank valleys and fanning into ventral/crease hide
        branch_specs = (
            # Inter-sac valley 1 (between Sac 1 at 2.54 and Sac 2 at -0.14): main ascending nerve trunk + forks
            ((1.22, -1.05), (1.14, -0.58), (1.16, -0.12), (1.30, 0.22), (1.42, 0.42)),
            ((1.14, -0.58), (1.48, -0.44), (1.68, -0.26)),
            ((1.14, -0.58), (0.86, -0.42), (0.72, -0.18)),
            ((1.16, -0.12), (1.44, 0.08), (1.58, 0.24)),
            ((1.16, -0.12), (0.94, 0.14), (0.82, 0.32)),
            # Inter-sac valley 2 (between Sac 2 at -0.14 and Sac 3 at -2.66): ascending nerve tree + forks
            ((-1.32, -1.04), (-1.42, -0.56), (-1.40, -0.08), (-1.28, 0.28), (-1.18, 0.46)),
            ((-1.42, -0.56), (-1.06, -0.40), (-0.92, -0.16)),
            ((-1.42, -0.56), (-1.78, -0.38), (-1.92, -0.18)),
            ((-1.40, -0.08), (-1.68, 0.12), (-1.82, 0.28)),
            # Fore-flank sensory nerve tree curving down bow cheek ahead of Sac 1
            ((3.68, -0.92), (3.62, -0.44), (3.76, -0.04), (3.94, 0.24)),
            ((3.62, -0.44), (4.02, -0.26), (4.28, -0.14)),
            ((3.76, -0.04), (3.52, 0.18), (3.44, 0.40)),
            # Aft-tail subcutaneous nerve veins behind Sac 3
            ((-3.28, -0.96), (-3.45, -0.48), (-3.52, -0.06)),
            # Ventral-flank subcutaneous branching vessels toward the keel
            ((2.40, -1.06), (2.02, -1.28), (1.62, -1.42)),
            ((0.05, -1.06), (-0.32, -1.28), (-0.68, -1.42)),
            ((-2.10, -1.04), (-2.48, -1.24), (-2.82, -1.36)),
        )
        for bi, ctrl in enumerate(branch_specs):
            dense_pts = []
            for seg_i in range(len(ctrl) - 1):
                x0, t0 = ctrl[seg_i]
                x1, t1 = ctrl[seg_i + 1]
                steps = 9
                for s_i in range(steps + (1 if seg_i == len(ctrl) - 2 else 0)):
                    f = s_i / steps
                    wiggle = 0.022 * math.sin(f * math.pi + seg_i * 1.9 + bi * 0.7)
                    dense_pts.append((x0 + (x1 - x0) * f, _side_th(t0 + (t1 - t0) * f + wiggle, side)))
            is_primary = len(ctrl) >= 4
            trace_vein(
                dense_pts,
                base_r=0.032 if is_primary else 0.022,
                rise_r=0.020 if is_primary else 0.015,
            )

    # 4B. Clustered dark-chitin bio-sensory follicles tucked into carapace seam grooves & vein forks
    cluster_centers = (
        # (x_c, th_port, count, spread_x, spread_th, core_ratio)
        (4.62, 0.72, 4, 0.22, 0.06, 0.50),
        (3.82, 0.64, 3, 0.20, 0.06, 0.40),
        (2.38, 0.68, 4, 0.24, 0.06, 0.50),
        (1.26, 0.64, 4, 0.22, 0.06, 0.50),
        (1.18, 0.04, 4, 0.18, 0.08, 0.60),
        (0.46, 0.72, 4, 0.20, 0.06, 0.50),
        (-1.26, 0.66, 4, 0.22, 0.06, 0.50),
        (-1.42, 0.04, 4, 0.18, 0.08, 0.60),
        (-2.30, 0.64, 3, 0.20, 0.06, 0.40),
        (3.56, -0.94, 3, 0.22, 0.07, 0.35),
        (1.18, -0.94, 3, 0.22, 0.07, 0.40),
        (-1.38, -0.94, 3, 0.22, 0.07, 0.40),
    )
    for x_c, th_p, count, sx, sth, c_ratio in cluster_centers:
        offsets = []
        for idx in range(count):
            dx = rng.uniform(-sx, sx)
            dt = rng.uniform(-sth, sth)
            rad = rng.uniform(0.028, 0.046)
            rise = rng.uniform(0.018, 0.028)
            ph = rng.uniform(0.0, math.tau)
            lit = (idx / max(1, count)) < c_ratio
            offsets.append((dx, dt, rad, rise, ph, lit))
        for side in (1, -1):
            placed_pts = []
            for dx, dt, rad, rise, ph, lit in offsets:
                p, n = surf.sample_xt(x_c + dx, _side_th(th_p + dt, side))
                if not surf.point_safe(p, sac_pad=0.20, spine_pad=0.10, fit_pad=0.09, check_seams=True):
                    continue
                if not clear_of_spiracles(p, pad=0.42):
                    continue
                if any((p - q).length < (rad + qr) * 1.65 for q, qr in placed_pts):
                    continue
                placed_pts.append((p, rad))
                cup, core = _build_follicle(surf, p, n, rad, rise, ph, with_core=lit)
                follicle_parts.append(cup)
                if core:
                    core_parts.append(core)

    objs = []
    for nm, parts, mat_nm, keys in (
        ('chorus_trim_nerve_veins', vein_parts, 'sinew', ()),
        ('chorus_trim_sensory_follicles', follicle_parts, 'carapace', CARAPACE_ATTRS),
        ('chorus_trim_sensory_cores', core_parts, 'spiracle_bio', BIO_ATTRS),
    ):
        v, f, a = _join_parts(parts, keys)
        ob = _make_trim_obj(K, nm, v, f, mat_nm, a)
        if ob:
            objs.append(ob)
    return objs


def dress(K, kit_mod):
    """Apply the complete Chorus 3D sculptural organic trim pass onto the finalized C1+A3b grown hull."""
    _ensure_materials(kit_mod)
    surf = HullSurface(K, kit_mod)

    objs = []
    objs.extend(_build_family_1_dorsal_crests(K, surf))
    spiracle_objs, spiracle_anchors = _build_family_2_spiracles(K, surf)
    objs.extend(spiracle_objs)
    objs.extend(_build_family_3_collar_tendons(K, surf, spiracle_anchors))
    objs.extend(_build_family_4_veins_and_nodes(K, surf, spiracle_anchors))

    _enforce_zero_metal()
    tri_total = sum(len(o.data.polygons) * 2 for o in objs if o and o.type == 'MESH')
    print(f'[2916] {K.code} Chorus organic 3D trim: {len(objs)} objects, {len(spiracle_anchors)} spiracles, ~{tri_total} tris (metal=0.0)', flush=True)
    return objs
