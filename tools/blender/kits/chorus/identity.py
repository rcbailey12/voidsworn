"""Issue 2916 R2 (v2): Chorus sculptural 3D organic trim (Sunward #2910 craftsmanship bar, 100% grown biology).

Zero metal (metallic = 0.0 everywhere), zero bolts, zero mechanical frames, strictly honoring R550
(every structure grows organically out of the continuous sculpted shell with buried tapered roots and
crimson-umber seam transitions) and R542 (dark smoked-ochre horn/cartilage, never bleached white bone;
restrained pale/olive-amber recessed bioluminescence, never bright neon lime).

V2 Lateral Gill-Line Architecture:
  - Four bilaterally symmetric pairs (8 total) of ribbed bio-luminescent spiracle gill vents aligned
    along ONE smooth continuous anatomical lateral line (th = 0.50 rad mean radial hull contour,
    exact Port = Starboard symmetry in X, Z, and hull-surface stand-off) at exact uniform
    longitudinal pitch (dx = 1.800u: x = +3.92, +2.12, +0.32, -1.48), oriented cleanly by the
    smooth symmetric body-contour macro frame (zero random tilt, zero lopsided ridges).
  - Each spiracle features a sculpted overhanging dorsal-chitin oval lip fold blended flush into
    the flank curve, 5 clean evenly spaced parallel bone-cartilage gill lamellae recessed inside
    the rim, a crisp dark wet maw throat cavity, and subtle recessed bile-amber inner respiratory
    glow deep behind the slits.
  - Framed fore and aft in rhythmic anatomical bays by 4 symmetric half-step inter-bay bone-cartilage
    collar tendon arches (+3.02, +1.22, -0.58, -2.38) with zero collisions between spiracles and
    any ribs, tendons, crests, veins, follicles, or moving sacs.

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

# Exact bilateral rhythmic lateral gill-line specification on B21_11 (14.5u cruiser):
# 4 matched Port/Starboard pairs at uniform longitudinal pitch dx = 1.800 along the symmetric
# mean real-hull flank contour (th = 0.50 rad), smoothly graduated to match hull taper.
SPIRACLE_LINE_TH = 0.50
SPIRACLE_STATIONS = (
    # (x_c, scale)
    (3.92, 1.00),
    (2.12, 1.04),
    (0.32, 0.96),
    (-1.48, 0.86),
)
SPIRACLE_BASE_HL = 0.365
SPIRACLE_BASE_HH = 0.140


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


def _bvh_from_objs(objs):
    """Build one combined world-space BVHTree from a sequence of Blender mesh objects."""
    verts, faces = [], []
    for ob in objs:
        if ob is None or ob.type != 'MESH' or not len(ob.data.polygons):
            continue
        off = len(verts)
        mw = ob.matrix_world
        verts.extend(mw @ v.co for v in ob.data.vertices)
        faces.extend(tuple(off + i for i in p.vertices) for p in ob.data.polygons)
    return BVHTree.FromPolygons(verts, faces) if faces else None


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


def _seam_bands(K, pad=0.06):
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
        self.seam_bands = _seam_bands(K, pad=0.06)
        self.xs = [row[0] for row in K.hull_sections]
        self.x_min, self.x_max = min(self.xs), max(self.xs)
        self.spiracle_bvh = None

    def section_center(self, x):
        xc = _clamp(x, self.x_min, self.x_max)
        sec = self.kit.sec_at(self.K.hull_sections, xc)
        return Vector((x, 0.0, 0.5 * (sec[3] + sec[4]))), float(sec[1]), 0.5 * (sec[4] - sec[3])

    def smooth_loft_point(self, x, th):
        """Exact smooth symmetric analytical loft point (no wobble, no shingle step) on K.hull_sections."""
        xc = _clamp(x, self.x_min, self.x_max)
        sec = self.kit.sec_at(self.K.hull_sections, xc)
        hw = float(sec[1])
        z_lo, z_hi = float(sec[3]), float(sec[4])
        zc = 0.5 * (z_lo + z_hi)
        hz = 0.5 * (z_hi - z_lo)
        c, s = math.cos(th), math.sin(th)
        pexp = 2.0 if s >= 0.0 else 1.9
        y = hw * math.copysign(abs(c) ** (2.0 / pexp), c)
        z = zc + hz * math.copysign(abs(s) ** (2.0 / pexp), s)
        return Vector((xc, y, z))

    def symmetric_flank_contour(self, x, th_port):
        """Return exact bilaterally symmetric mean real-hull contour (y_abs_mean, z_sym) at (x, th_port).

        Averages Port and Starboard radial raycasts onto the sculpted hull so the lateral gill line
        follows the creature's true swollen thorax/waist silhouette smoothly (no dip on wide bulges
        and no upward jump on recessed waists) while keeping exact Port == Starboard Z symmetry.
        """
        xc = _clamp(x, self.x_min, self.x_max)
        cen, _, _ = self.section_center(xc)
        hits_y, hits_z = [], []
        for s_side in (1, -1):
            th = _side_th(th_port, s_side)
            rad = Vector((0.0, math.cos(th), math.sin(th))).normalized()
            loc, _, _, _ = self.non_spine_bvh.ray_cast(cen + rad * 7.5, -rad, 9.0)
            if loc is not None:
                hits_y.append(abs(loc.y))
                hits_z.append(loc.z)
        if hits_z:
            return sum(hits_y) / len(hits_y), sum(hits_z) / len(hits_z)
        p_nom = self.smooth_loft_point(xc, th_port)
        return abs(p_nom.y), p_nom.z

    def smooth_body_frame(self, x, th_port, side):
        """Exact bilaterally mirrored macro frame (origin_on_hull, n_body, u_body, v_body) at (x, th_port).

        Uses the symmetric mean real-hull contour curve so every spiracle lies along ONE smooth,
        unbroken lateral arch identically on Port (+1) and Starboard (-1) with zero bump tilt.
        """
        dx = 0.45
        dth = 0.09
        y_c, z_c = self.symmetric_flank_contour(x, th_port)
        y_f, z_f = self.symmetric_flank_contour(min(self.x_max, x + dx), th_port)
        y_a, z_a = self.symmetric_flank_contour(max(self.x_min, x - dx), th_port)
        y_up, z_up = self.symmetric_flank_contour(x, th_port + dth)
        y_dn, z_dn = self.symmetric_flank_contour(x, th_port - dth)

        p_c = Vector((x, side * y_c, z_c))
        p_f = Vector((min(self.x_max, x + dx), side * y_f, z_f))
        p_a = Vector((max(self.x_min, x - dx), side * y_a, z_a))
        p_up = Vector((x, side * y_up, z_up))
        p_dn = Vector((x, side * y_dn, z_dn))

        u_raw = (p_f - p_a).normalized()
        v_raw = (p_up - p_dn).normalized()
        n_body = (v_raw.cross(u_raw) if side > 0 else u_raw.cross(v_raw)).normalized()
        if n_body.y * side < 0.0:
            n_body = -n_body
        u_body = (u_raw - n_body * u_raw.dot(n_body)).normalized()
        v_body = (v_raw - n_body * v_raw.dot(n_body) - u_body * v_raw.dot(u_body)).normalized()
        if v_body.z < 0.0:
            v_body = -v_body

        # Cast purely horizontally along (0, -side, 0) at exact (x, z_sym) so BOTH x and z stay
        # 100% bilaterally symmetric (Port == Starboard) and follow the smooth real-hull lateral arch!
        ray_dir = Vector((0.0, -float(side), 0.0))
        ray_orig = Vector((p_c.x, float(side) * 6.5, p_c.z))
        loc, _, _, _ = self.non_spine_bvh.ray_cast(ray_orig, ray_dir, 9.0)
        if loc is None:
            loc, _, _, _ = self.non_spine_bvh.ray_cast(p_c + n_body * 1.5, -n_body, 3.0)
        if loc is None:
            loc = p_c
        return loc, n_body, u_body, v_body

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

    def clear_of_spiracle_bvh(self, pt, pad=0.12):
        if self.spiracle_bvh is None:
            return True
        _, _, _, dist = self.spiracle_bvh.find_nearest(pt)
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
                   anchor_pad=0.0, spir_pad=0.0, check_seams=False):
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
        if spir_pad > 0.0 and not self.clear_of_spiracle_bvh(pt, spir_pad):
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
    """Sweep a watertight organic ridge/tendon/vein ribbon along surface (pos, nrm) samples."""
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
        # Crisp slender bone-cartilage gill bar (aerodynamic slanted ridge, zero bulky tooth shape)
        prof = (
            (-1.00, -1.00, 1.00, 0.00),
            (-0.82, 0.32, 0.58, 0.24),
            (-0.22, 0.94, 0.08, 0.92),
            (0.22, 1.00, 0.00, 1.00),
            (0.74, 0.48, 0.44, 0.34),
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
        hw = max(0.009, half_w_fn(u) * (0.34 + 0.66 * end_env))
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
# Family 2 (BUILT FIRST): Bilaterally Symmetric Rhythmic Lateral Spiracle Gill Line
# Built first so its real BVH acts as a hard zero-collision keep-out for every rib, tendon & vein!
# =================================================================================================
def _build_one_spiracle(surf, x_c, th_port, half_len, half_h, side):
    """Build one smooth, anatomically aligned, bilaterally symmetric ribbed gill spiracle.

    Uses the smooth macro body-contour frame (`smooth_body_frame`) so Port and Starboard are exact
    mirror images along ONE clean lateral line with zero local bump tilt or lopsided angles, while
    embedding the buried root skirt deeply into the real sculpted C1+A3b hull mesh.
    """
    p_seat, n_body, u_body, v_body = surf.smooth_body_frame(x_c, th_port, side)

    # Verify perimeter safety on the real sculpted hull (break seams, moving sacs, RCS, anchors)
    for ang in (0.0, 0.78, 1.57, 2.35, 3.14, 3.92, 4.71, 5.50):
        probe = p_seat + u_body * (half_len * 1.24 * math.cos(ang)) + v_body * (half_h * 1.38 * math.sin(ang))
        hp, _ = surf.project(probe, n_body)
        if hp is None or not surf.point_safe(hp, sac_pad=0.16, spine_pad=0.08, fit_pad=0.08, check_seams=True):
            raise ValueError(f'{surf.K.code}: spiracle at x={x_c:.2f} th={th_port:.2f} side={side} hit keepout')

    def eval_surf_height(su, sv):
        """Return (surface_pt, height_along_n_body) on the real sculpted carapace at local (su, sv)."""
        q_plane = p_seat + u_body * su + v_body * sv
        loc, _, _, _ = surf.non_spine_bvh.ray_cast(q_plane + n_body * 0.90, -n_body, 1.80)
        if loc is None:
            loc, _, _, _ = surf.non_spine_bvh.find_nearest(q_plane)
        if loc is None:
            return q_plane, 0.0
        return loc, (loc - q_plane).dot(n_body)

    # Sample the actual hull curvature across the oval aperture to build a smooth curved baseline h0(su, sv)
    # so the oval opening conforms smoothly to the flank curve without inheriting jagged shingle kinks!
    h_vals = []
    for su in (-half_len, -0.5 * half_len, 0.0, 0.5 * half_len, half_len):
        for sv in (-half_h, 0.0, half_h):
            _, h = eval_surf_height(su, sv)
            h_vals.append((su, sv, h))
    # Smooth quadratic fit h_fit(su, sv) = c0 + c1*su + c2*sv + c3*su^2 + c4*sv^2
    A = np.array([[1.0, su, sv, su * su, sv * sv] for su, sv, _ in h_vals], dtype=np.float64)
    b = np.array([h for _, _, h in h_vals], dtype=np.float64)
    coef, *_ = np.linalg.lstsq(A, b, rcond=None)
    # Raise macro crown floor slightly above max local bump inside the opening so gills & basin stay razor-clean
    residuals = [h - float(coef[0] + coef[1] * su + coef[2] * sv + coef[3] * su * su + coef[4] * sv * sv)
                 for su, sv, h in h_vals]
    bump_clear = max(0.0, max(residuals)) * 0.65

    def smooth_pt(su, sv, offset_n, *, follow_skin=False):
        """Point at local (su, sv) displaced by offset_n along exact macro normal n_body."""
        q_plane = p_seat + u_body * su + v_body * sv
        h_macro = float(coef[0] + coef[1] * su + coef[2] * sv + coef[3] * su * su + coef[4] * sv * sv) + bump_clear
        if follow_skin:
            _, h_real = eval_surf_height(su, sv)
            # Buried root vertices plunge strictly below the real local hull skin (guaranteed 0 floating gaps!)
            h_base = min(h_macro, h_real)
        else:
            h_base = h_macro
        return q_plane + n_body * (h_base + offset_n)

    def oval_uv(a, r_scale=1.0):
        """Clean continuous streamlined oval aperture (exact Port = Starboard symmetry, zero lump wobble)."""
        ca, sa = math.cos(a), math.sin(a)
        # Subtle aerodynamic taper aft (ca < 0), smooth rounded oval fore (ca > 0)
        taper = 0.88 + 0.12 * _ease((ca + 1.0) / 2.0)
        return half_len * ca * r_scale, half_h * sa * taper * r_scale

    # 2A. Smooth continuous sculpted oval anatomical lip fold (_torus_closed, exact mirror symmetry!)
    m_ring = 44
    cowl_rings = []
    cowl_attrs = []
    for i in range(m_ring):
        a = math.tau * i / m_ring
        ca, sa = math.cos(a), math.sin(a)
        ru, rv = oval_uv(a, 1.0)

        rad_u = ca / max(0.20, half_len)
        rad_v = sa / max(0.12, half_h)
        rmag = math.hypot(rad_u, rad_v)
        ou, ov = rad_u / rmag, rad_v / rmag

        # Smooth sculpted overhanging dorsal-eyelid brow hood along upper lip, sleek roll along lower lip
        upper_m = _ease((sa + 0.12) / 0.72)
        fore_m = _ease((ca + 0.35) / 1.15)
        hood_k = 0.42 + 0.58 * (upper_m * (0.74 + 0.26 * fore_m))
        lip_w = (0.072 + 0.054 * hood_k) * (0.86 + 0.14 * (1.0 - 0.28 * ca * ca))
        lip_h = (0.062 + 0.064 * hood_k) * (0.88 + 0.12 * (1.0 - 0.24 * ca * ca))
        sink = 0.112

        # Crisp smooth continuous oval lip fold with wide organic root skirt blended flush into flank
        lip_prof = (
            (-0.12, -0.58, 0.94, 0.00, True),   # deep inner cavity wall anchor
            (-0.04, 0.38, 0.48, 0.32, False),   # clean dark inner bevel wall
            (0.10, 0.94, 0.08, 0.92, False),    # inner oval rim
            (0.36, 1.00, 0.00, 1.00, False),    # smooth continuous overhanging oval crest
            (0.76, 0.56, 0.38, 0.42, False),    # smooth outer shoulder slope
            (1.22, 0.10, 0.80, 0.06, False),    # gentle organic flare into carapace skin
            (1.60, -0.84, 1.00, 0.00, True),    # buried outer root skirt (follows real skin)
            (0.58, -1.08, 1.00, 0.00, True),    # buried base anchor
        )
        ring = []
        arow = {k: [] for k in CARAPACE_ATTRS}
        for sr, sh, root_w, crest_w, is_buried in lip_prof:
            su = ru + ou * (sr * lip_w)
            sv = rv + ov * (sr * lip_w)
            off_n = (sh * lip_h) if sh >= 0.0 else (sh * sink)
            pt = smooth_pt(su, sv, off_n, follow_skin=is_buried)
            ring.append(pt)
            arow['scute_tone'].append(0.32 + 0.14 * hood_k)
            arow['scute_progress'].append(0.22 + 0.76 * crest_w)
            arow['scute_ridge'].append(crest_w * (0.72 + 0.28 * hood_k))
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

    # 2B. Crisp dark wet recessed throat basin (`maw`) cleanly visible around perimeter & between gill slits
    n_rad = 32
    basin_rings = []
    for r_k, h_off, follow in ((1.04, -0.095, True), (0.98, 0.010, False), (0.76, 0.004, False), (0.34, 0.001, False)):
        ring = []
        for j in range(n_rad):
            a = math.tau * j / n_rad
            su, sv = oval_uv(a, r_k)
            ring.append(smooth_pt(su, sv, h_off, follow_skin=follow))
        basin_rings.append(ring)
    basin_part = _loft_closed(basin_rings, None, cap_offset=0.003)

    # 2C. Subtle deeply recessed warm bile-amber inner respiratory cleft behind the parallel gill slits (`spiracle_bio`)
    # Narrower in height (0.46 vs oval) so a crisp dark wet `maw` cavity border frames the inner glow cleanly!
    bio_rings = []
    bio_attrs = []
    for r_u, r_v, h_off, bd, follow in (
        (0.76, 0.56, -0.078, 0.00, True),
        (0.68, 0.44, 0.004, 0.14, False),
        (0.48, 0.28, 0.009, 0.70, False),
        (0.22, 0.12, 0.011, 1.00, False),
    ):
        ring = []
        arow = {'bio_depth': []}
        for j in range(n_rad):
            a = math.tau * j / n_rad
            ca, sa = math.cos(a), math.sin(a)
            taper = 0.88 + 0.12 * _ease((ca + 1.0) / 2.0)
            su = half_len * ca * r_u
            sv = half_h * sa * taper * r_v
            ring.append(smooth_pt(su, sv, h_off, follow_skin=follow))
            arow['bio_depth'].append(bd * (0.86 + 0.14 * math.cos(2.0 * a)))
        bio_rings.append(ring)
        bio_attrs.append(arow)
    bio_part = _loft_closed(bio_rings, bio_attrs, cap_offset=0.002)

    # 2D. 5 Clean, bold, evenly spaced parallel bone-cartilage gill lamellae (recessed cleanly inside oval lip!)
    # Uniform parallel 24-deg aft rake, rooted into upper & lower inner lip walls over dark cavity + amber slit glow.
    gill_parts = []
    n_gills = 5
    for gi in range(n_gills):
        f_g = -0.58 + 1.16 * (gi / (n_gills - 1))
        taper = 0.88 + 0.12 * _ease((f_g + 1.0) / 2.0)
        h_local = half_h * math.sqrt(max(0.28, 1.0 - f_g * f_g)) * taper
        rib_samples = []
        for k in range(13):
            s_t = -1.0 + 2.0 * (k / 12.0)  # -1 = lower lip root, +1 = upper lip root
            # Strictly parallel 24-deg aft gill slant across the clean oval throat
            su = f_g * half_len + 0.105 * half_len * s_t
            sv = s_t * (h_local + 0.044)
            # Seat along smooth curved oval baseline, tucked cleanly inside overhanging upper hood
            pt = smooth_pt(su, sv, 0.004, follow_skin=False)
            rib_samples.append((pt, n_body))
        rib_h = 0.048 + 0.009 * (1.0 - abs(f_g))
        rib_w = 0.0245 + 0.0035 * (1.0 - abs(f_g))
        gp = _sweep_organic_rib(
            surf, rib_samples,
            lambda u, w_=rib_w: w_ * (0.82 + 0.24 * math.sin(u * math.pi)),
            lambda u, h_=rib_h: h_ * (0.62 + 0.44 * math.sin(u * math.pi)),
            sink_base=0.068, profile='lamella', mat_kind='cartilage',
        )
        if gp:
            gill_parts.append(gp)

    return cowl_part, gill_parts, basin_part, bio_part, p_seat, n_body


def _build_family_2_spiracles(K, surf):
    """Family 2: 4 exact bilaterally mirrored pairs of rhythmic lateral gill spiracles along ONE smooth contour."""
    cowls, gills, basins, bios = [], [], [], []
    anchors = []

    for x_c, sc in SPIRACLE_STATIONS:
        hl = SPIRACLE_BASE_HL * sc
        hh = SPIRACLE_BASE_HH * sc
        for side in (1, -1):
            cw, gl, bs, bo, p0, n0 = _build_one_spiracle(surf, x_c, SPIRACLE_LINE_TH, hl, hh, side)
            cowls.append(cw)
            gills.extend(gl)
            basins.append(bs)
            bios.append(bo)
            anchors.append((p0, n0, side, x_c))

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

    # Register exact built spiracle BVH on `surf` so EVERY other family stays 100% collision-free!
    surf.spiracle_bvh = _bvh_from_objs(objs)

    return objs, anchors


# =================================================================================================
# Family 1: Grown Chitinous Dorsal Crest Folds & Layered Carapace Ridge Ribs (Strictly Above Gill Line)
# =================================================================================================
def _build_dorsal_crest_shield(surf, x_fore, length, th_hi, th_lo, rise_peak, side, tone, phase):
    """Build one thick closed-manifold overlapping sculpted chitin crest plate on the dorsal shoulder."""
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
            x_here = x_fore - u * length - 0.36 * v * length * (0.28 + 0.72 * u) + scallop * length
            taper = 0.09 * ((1.0 - u) ** 2) + 0.05 * (u ** 3)
            v_eff = taper + v * (1.0 - 2.0 * taper)
            th_p = max(0.86, th_hi + (th_lo - th_hi) * v_eff + 0.024 * math.sin(math.pi * u + phase))
            th = _side_th(th_p, side)
            p, n = surf.sample_xt(x_here, th)

            if not surf.clear_of_spine(p, pad=0.055):
                th_p_safe = max(0.86, th_p - 0.14)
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

    # 1A. 6 matched pairs of layered dorsal crest shields cleanly crowning the upper back (th >= 0.86)
    shield_specs = (
        (5.08, 1.05, 1.38, 0.88, 0.185, 0.34, 0.4),
        (4.14, 0.78, 1.36, 0.88, 0.175, 0.58, 1.3),
        (2.48, 0.98, 1.36, 0.86, 0.210, 0.30, 2.1),
        (1.42, 0.94, 1.36, 0.86, 0.205, 0.62, 3.0),
        (0.46, 0.78, 1.36, 0.88, 0.185, 0.36, 4.1),
        (-1.12, 0.98, 1.36, 0.88, 0.175, 0.56, 5.0),
    )
    for xf, ln, th_hi, th_lo, rise, tone, ph in shield_specs:
        for side in (1, -1):
            sh = _build_dorsal_crest_shield(surf, xf, ln, th_hi, th_lo, rise, side, tone, ph)
            crest_parts.append(sh)

            # Long sweeping fluted bone-cartilage dorsal crest rib stopping cleanly ABOVE the gill-brow shelf
            keel_pts = []
            for k in range(22):
                u = k / 21.0
                xk = xf - 0.06 * ln - u * (ln * 1.12) - 0.20 * ln * (u ** 1.3)
                th_p = (th_hi - 0.18) - 0.44 * (u ** 1.05) + 0.035 * math.sin(u * math.pi)
                if th_p < 0.88:
                    break
                p, n = surf.sample_xt(xk, _side_th(th_p, side))
                if not surf.clear_of_spine(p, pad=0.055):
                    continue
                if not surf.clear_of_spiracle_bvh(p, pad=0.14):
                    break
                shield_lift = 0.088 * _ease(u / 0.22) * _ease((0.88 - u) / 0.40)
                keel_pts.append((p + n * shield_lift, n))
            if len(keel_pts) >= 7:
                kr = _sweep_organic_rib(
                    surf, keel_pts,
                    lambda u: 0.064 * (0.62 + 0.45 * math.sin(u * math.pi)),
                    lambda u: 0.086 * (0.58 + 0.48 * math.sin(u * math.pi)),
                    sink_base=0.072, profile='fluted', mat_kind='cartilage',
                )
                if kr:
                    rib_cart_parts.append(kr)

    # 1B. Swept fluted carapace shoulder ribs cascading cleanly from dorsal crown down TO the lateral gill-brow shelf
    shoulder_ribs = (
        (4.86, 3.66, 1.26, 0.88, 0.132, 0.102, 0.42),
        (3.14, 1.98, 1.24, 0.88, 0.144, 0.108, 0.34),
        (1.62, 0.44, 1.24, 0.88, 0.142, 0.106, 0.56),
        (0.18, -0.96, 1.24, 0.88, 0.134, 0.100, 0.38),
        (-1.24, -2.42, 1.22, 0.88, 0.128, 0.096, 0.52),
        (-2.12, -3.26, 1.18, 0.88, 0.108, 0.088, 0.36),
    )
    for x0, x1, th0, th1, rise, hw, tone in shoulder_ribs:
        for side in (1, -1):
            samples = []
            for k in range(20):
                u = k / 19.0
                xk = x0 + (x1 - x0) * u
                thp = th0 + (th1 - th0) * (u ** 0.85) + 0.035 * math.sin(u * math.pi)
                p, n = surf.sample_xt(xk, _side_th(thp, side))
                if not surf.clear_of_spiracle_bvh(p, pad=0.14) or not surf.clear_of_sac(p, pad=0.18):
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

    # 1C. Sleek integrated prow brow ridge & central forehead dorsal crest
    nasal_samples = []
    for k in range(22):
        u = k / 21.0
        z_k = 0.34 + 1.66 * u
        p, n = surf.sample_bow(0.0, z_k)
        if p is not None and surf.clear_of_throats(p, pad=0.26):
            nasal_samples.append((p, n))
    if len(nasal_samples) >= 6:
        nk_base = _sweep_organic_rib(
            surf, nasal_samples,
            lambda u: 0.145 * (0.58 + 0.48 * math.sin(u * math.pi)),
            lambda u: 0.088 * (0.55 + 0.52 * math.sin(u * math.pi)),
            sink_base=0.078, profile='chitin_rib', mat_kind='carapace', tone_val=0.32,
        )
        if nk_base:
            rib_chitin_parts.append(nk_base)
        nk_top = _sweep_organic_rib(
            surf, nasal_samples[4:-2],
            lambda u: 0.056 * (0.55 + 0.52 * math.sin(u * math.pi)),
            lambda u: 0.094 * (0.52 + 0.54 * math.sin(u * math.pi)),
            sink_base=0.068, profile='fluted', mat_kind='cartilage',
        )
        if nk_top:
            rib_cart_parts.append(nk_top)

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
# Family 3: Raised Bone-Cartilage Collar Tendons & Braided Segment Folds (Rhythm-Locked to Gill Bays)
# =================================================================================================
def _build_family_3_collar_tendons(K, surf):
    """Family 3: Bone-cartilage collar tendon arches framing every spiracle bay fore & aft with zero overlap."""
    cart_parts = []
    sinew_parts = []

    # 3A. Bold prow-to-body crown collar tendon arch + twin braided sinews (fore of Vent 1 at +3.96)
    for side in (1, -1):
        collar_pts, sinew_a_pts, sinew_b_pts = [], [], []
        for k in range(30):
            u = k / 29.0
            th_p = 1.44 - 1.56 * u
            x_k = 5.14 - 0.34 * (u ** 1.20) + 0.06 * math.sin(u * math.pi)
            p, n = surf.sample_xt(x_k, _side_th(th_p, side))
            if not surf.point_safe(p, sac_pad=0.18, spine_pad=0.07, fit_pad=0.07, spir_pad=0.18, check_seams=False):
                continue
            collar_pts.append((p, n))
            pa, na = surf.sample_xt(x_k + 0.135, _side_th(th_p, side))
            pb, nb = surf.sample_xt(x_k - 0.135, _side_th(th_p, side))
            if surf.clear_of_spiracle_bvh(pa, pad=0.14) and surf.clear_of_sac(pa, pad=0.18):
                sinew_a_pts.append((pa, na))
            if surf.clear_of_spiracle_bvh(pb, pad=0.14) and surf.clear_of_sac(pb, pad=0.18):
                sinew_b_pts.append((pb, nb))

        if len(collar_pts) >= 8:
            c_rib = _sweep_organic_rib(
                surf, collar_pts,
                lambda u: 0.096 * (0.70 + 0.36 * math.sin(u * math.pi)) * (1.0 + 0.10 * math.sin(u * math.tau * 5.0)),
                lambda u: 0.096 * (0.62 + 0.44 * math.sin(u * math.pi)) * (1.0 + 0.14 * math.sin(u * math.tau * 5.0)),
                sink_base=0.074, profile='fluted', mat_kind='cartilage',
            )
            if c_rib:
                cart_parts.append(c_rib)
        for s_pts, phase_s in ((sinew_a_pts, 0.0), (sinew_b_pts, 0.5)):
            if len(s_pts) >= 8:
                sr = _sweep_organic_rib(
                    surf, s_pts,
                    lambda u: 0.042 * (0.68 + 0.38 * math.sin(u * math.pi)),
                    lambda u: 0.034 * (0.62 + 0.44 * math.sin(u * math.pi)),
                    sink_base=0.050, profile='cord', twist_freq=4.5, twist_amp=0.015 * (1.0 if phase_s == 0.0 else -1.0),
                    mat_kind='sinew',
                )
                if sr:
                    sinew_parts.append(sr)

    # 3B. 4 Inter-bay bone-cartilage segment tendon arches placed at EXACT half-step midpoints between the 4 spiracles!
    # Spiracles sit at (+3.92, +2.12, +0.32, -1.48); inter-bay collar arches sweep cleanly between them
    # at x_mid = (+3.02, +1.22, -0.58, -2.38) so EVERY gill sits inside a matching armored flank bay!
    bay_arches = (
        # (x_top, sweep_aft, th_start, th_end, width, height)
        (3.16, 0.28, 1.24, 0.18, 0.078, 0.078),
        (1.36, 0.28, 1.24, 0.18, 0.080, 0.080),
        (-0.44, 0.28, 1.24, 0.18, 0.076, 0.076),
        (-2.24, 0.24, 1.22, 0.24, 0.070, 0.070),
    )
    for x_top, sw, th0, th1, rw, rh in bay_arches:
        for side in (1, -1):
            main_pts, braid_pts = [], []
            for k in range(28):
                u = k / 27.0
                th_p = th0 + (th1 - th0) * u
                x_k = x_top - sw * (u ** 1.12)
                p, n = surf.sample_xt(x_k, _side_th(th_p, side))
                if not surf.point_safe(p, sac_pad=0.18, spine_pad=0.065, fit_pad=0.07, spir_pad=0.18, check_seams=False):
                    if not main_pts:
                        continue
                    break
                main_pts.append((p, n))
                pb, nb = surf.sample_xt(x_k - 0.105, _side_th(th_p, side))
                if surf.point_safe(pb, sac_pad=0.18, spine_pad=0.065, fit_pad=0.07, spir_pad=0.16, check_seams=False):
                    braid_pts.append((pb, nb))
            if len(main_pts) >= 7:
                rib = _sweep_organic_rib(
                    surf, main_pts,
                    lambda u, w_=rw: w_ * (0.68 + 0.40 * math.sin(u * math.pi)) * (1.0 + 0.10 * math.sin(u * math.tau * 4.0)),
                    lambda u, h_=rh: h_ * (0.60 + 0.48 * math.sin(u * math.pi)) * (1.0 + 0.14 * math.sin(u * math.tau * 4.0)),
                    sink_base=0.066, profile='fluted', mat_kind='cartilage',
                )
                if rib:
                    cart_parts.append(rib)
            if len(braid_pts) >= 7:
                br = _sweep_organic_rib(
                    surf, braid_pts,
                    lambda u: 0.038 * (0.65 + 0.40 * math.sin(u * math.pi)),
                    lambda u: 0.030 * (0.60 + 0.45 * math.sin(u * math.pi)),
                    sink_base=0.046, profile='cord', twist_freq=3.5, twist_amp=0.013,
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
            if not surf.point_safe(p, sac_pad=0.18, spine_pad=0.07, fit_pad=0.08, spir_pad=0.18, check_seams=True):
                continue
            stern_pts.append((p, n))
            ps, ns = surf.sample_xt(x_k + 0.10, _side_th(th_p, side))
            if surf.clear_of_spiracle_bvh(ps, pad=0.16) and surf.clear_of_sac(ps, pad=0.18):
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

    # 3D. Curved skeletal sac-arch brow buttresses cradling each bile sac cleanly OUTSIDE flank_sac_region & spiracles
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
            if not surf.point_safe(hp, sac_pad=0.18, spine_pad=0.08, fit_pad=0.08, spir_pad=0.20, check_seams=False):
                continue
            arch_pts.append((hp, hn))
            probe_in = cen + u_s * ((rad + 0.11) * math.cos(ang) - 0.10) + v_s * ((rad + 0.11) * math.sin(ang) - 0.04)
            hi, hni = surf.project(probe_in, nrm_s)
            if hi is not None and surf.clear_of_sac(hi, pad=0.18) and surf.clear_of_spiracle_bvh(hi, pad=0.20):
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
    ca0, sa0 = math.cos(seed_phase), math.sin(seed_phase)
    u, v = (u * ca0 + v * sa0).normalized(), (v * ca0 - u * sa0).normalized()

    m_ring = 18
    sink = 0.038
    rings = []
    attrs = []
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


def _build_family_4_veins_and_nodes(K, surf):
    """Family 4: Subcutaneous branching nerve veins in flank valleys & belly + dark chitin sensory follicles."""
    vein_parts = []
    follicle_parts = []
    core_parts = []
    rng = random.Random(2916)

    def trace_vein(xt_curve, base_r, rise_r, *, allow_sac_margin=0.18, spir_pad=0.22):
        runs = []
        cur = []
        for xk, thk in xt_curve:
            p, n = surf.sample_xt(xk, thk)
            if surf.point_safe(p, sac_pad=allow_sac_margin, spine_pad=0.08, fit_pad=0.07, spir_pad=spir_pad, check_seams=False):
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

    for side in (1, -1):
        trunk_belly = []
        for k in range(44):
            u = k / 43.0
            xk = 4.15 - 7.35 * u
            th_p = -1.06 + 0.08 * math.sin(u * math.tau * 2.5 - 0.3)
            trunk_belly.append((xk, _side_th(th_p, side)))
        trace_vein(trunk_belly, base_r=0.038, rise_r=0.022)

        branch_specs = (
            ((1.22, -1.05), (1.14, -0.58), (1.16, -0.12), (1.26, 0.22)),
            ((1.14, -0.58), (1.48, -0.44), (1.68, -0.26)),
            ((1.14, -0.58), (0.86, -0.42), (0.72, -0.18)),
            ((1.16, -0.12), (1.44, 0.06), (1.56, 0.18)),
            ((1.16, -0.12), (0.94, 0.10), (0.84, 0.22)),
            ((-1.32, -1.04), (-1.42, -0.56), (-1.40, -0.08), (-1.28, 0.22)),
            ((-1.42, -0.56), (-1.06, -0.40), (-0.92, -0.16)),
            ((-1.42, -0.56), (-1.78, -0.38), (-1.92, -0.18)),
            ((3.68, -0.92), (3.62, -0.44), (3.74, -0.04), (3.88, 0.20)),
            ((3.62, -0.44), (4.02, -0.26), (4.28, -0.14)),
            ((-3.28, -0.96), (-3.45, -0.48), (-3.52, -0.06)),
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
                    wiggle = 0.020 * math.sin(f * math.pi + seg_i * 1.9 + bi * 0.7)
                    dense_pts.append((x0 + (x1 - x0) * f, _side_th(t0 + (t1 - t0) * f + wiggle, side)))
            is_primary = len(ctrl) >= 4
            trace_vein(
                dense_pts,
                base_r=0.032 if is_primary else 0.022,
                rise_r=0.020 if is_primary else 0.015,
            )

    # Deliberate bilaterally paired dark-chitin bio-sensory ganglia tucked strictly into lower flank
    # inter-sac nerve valleys & belly grooves (zero scattered upper-shoulder clutter near the gill line).
    cluster_centers = (
        (1.18, 0.02, 3, 0.14, 0.05, 0.40),
        (-1.42, 0.02, 3, 0.14, 0.05, 0.40),
        (3.56, -0.96, 3, 0.16, 0.06, 0.35),
        (1.18, -0.96, 3, 0.16, 0.06, 0.35),
        (-1.38, -0.96, 3, 0.16, 0.06, 0.35),
    )
    for x_c, th_p, count, sx, sth, c_ratio in cluster_centers:
        offsets = []
        for idx in range(count):
            dx = rng.uniform(-sx, sx)
            dt = rng.uniform(-sth, sth)
            rad = rng.uniform(0.028, 0.044)
            rise = rng.uniform(0.018, 0.026)
            ph = rng.uniform(0.0, math.tau)
            lit = (idx / max(1, count)) < c_ratio
            offsets.append((dx, dt, rad, rise, ph, lit))
        for side in (1, -1):
            placed_pts = []
            for dx, dt, rad, rise, ph, lit in offsets:
                p, n = surf.sample_xt(x_c + dx, _side_th(th_p + dt, side))
                if not surf.point_safe(p, sac_pad=0.20, spine_pad=0.10, fit_pad=0.09, spir_pad=0.22, check_seams=True):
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

    # Build Family 2 (spiracles + lateral gill-brow) FIRST so its exact BVH gates all ribs, tendons, and veins.
    objs = []
    spiracle_objs, spiracle_anchors = _build_family_2_spiracles(K, surf)
    objs.extend(spiracle_objs)
    objs.extend(_build_family_1_dorsal_crests(K, surf))
    objs.extend(_build_family_3_collar_tendons(K, surf))
    objs.extend(_build_family_4_veins_and_nodes(K, surf))

    _enforce_zero_metal()
    tri_total = sum(len(o.data.polygons) * 2 for o in objs if o and o.type == 'MESH')
    print(f'[2916] {K.code} Chorus organic 3D trim v2: {len(objs)} objects, {len(spiracle_anchors)} spiracles along lateral line, ~{tri_total} tris (metal=0.0)', flush=True)
    return objs
