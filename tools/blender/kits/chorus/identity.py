"""Issue 2916 R2 (v3): Chorus sculptural 3D organic trim (Sunward #2910 craftsmanship bar, 100% grown biology).

Zero metal (metallic = 0.0 everywhere), zero bolts, zero pasted-on vent frames or cut-in gill boxes,
strictly honoring R550 (every structure grows organically out of the continuous sculpted shell with
feathered buried roots and crimson-umber seam transitions) and R542 (dark smoked-ochre horn/cartilage,
never bleached white bone; restrained murky olive-amber recessed bioluminescence, never neon lime).

V3 Grown Carapace Architecture:
  - Family 1 (Dorsal Crown): 7 bilaterally symmetric pairs of layered overlapping chitinous dorsal crest
    shields, swept carapace ridge ribs, prow brow ridges, and fluted bone-cartilage shoulder keels.
  - Family 2 (Grown Flank Dermal Pleats & Flush Bio-Seams): Replaces all pasted-on lateral vents/gills
    with 7 bilaterally symmetric pairs of smoothly tapered, anatomically grown overlapping crab/nautilus
    dermal carapace pleats emerging continuously from beneath the dorsal-to-flank ridge contours, sweeping
    gracefully aft down the flanks and feathering seamlessly into the lower hide above the bile sacs. Each
    pleat carries an integrated swept bone-cartilage lip rib along its curved spine and a deeply tucked,
    flush recessed dark vascular suture housing a whisper-subtle tapering bio-luminous seam filament.
  - Family 3 (Anatomical Junction Collars & Sac Cradles): Prow-to-thorax crown collar tendon arch, stern
    tail-root collar arch, and curved lower-flank sac-cradling tendon buttresses with braided crimson sinews.
  - Family 4 (Living Vascular & Dorsal Spine Bio-Integration): Lower-flank and belly branching subcutaneous
    nerve veins plus delicate flush recessed bio-luminous seam grooves nestled along the dorsal crest roots.

Strict engineering invariants:
  - EVERY connected mesh island of EVERY trim object is a watertight closed manifold with strictly positive
    signed volume, zero non-manifold edges, zero zero-area faces, and BVH-verified hull root embedding.
  - EVERY connected mesh island stays strictly inside ONE breakable body segment (prow / mid / aft), so
    ZERO trim islands cross transverse break seams B-1 or B-2.
  - Strictly zero BVH overlap with #2958 moving flank_sac_region, #3140 RCS siphons and stern pulse vents,
    bow bioplasma throats/firing lanes (M1/M2), aft grappling crest (T1), and authored breach/board anchors.
"""

import math

import bmesh
import bpy
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree


# Schematic sheet materials registered dynamically without touching kit.py (all metallic = 0.0).
TRIM_MATERIALS = {
    'cartilage': ((0.148, 0.106, 0.048), 0.0),
    'sinew': ((0.042, 0.013, 0.009), 0.0),
    'bio_seam': ((0.220, 0.155, 0.020), 0.22),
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


def _finish_materials(K):
    """Apply the Chorus finish only to this build, including its interior (R550)."""
    slots = {}
    ours = set()
    for collection in (K.coll, K.cin):
        for ob in collection.objects:
            ours.add(ob)
            for slot in ob.material_slots:
                if slot.material:
                    slots.setdefault(slot.material, []).append(slot)
    # Issue 3779: the material name is the paint zone and the interior role (paint_stack falls back to 'flesh' for an
    # unknown name), so a copy ('carapace.001') repainted the whole C13 shell as plain hide. Copy only when a live object
    # outside this build shares the material (orphan meshes left by the armour pass are not other builds), and carry the
    # authored zone on the copy as paint_zone, which paint_stack and interior_kit read before the name.
    others = {s.material for ob in bpy.data.objects if ob not in ours and ob.users_scene
              for s in ob.material_slots if s.material}
    for mat, owned in slots.items():
        name = mat.get('paint_zone', mat.name)
        # kit.mat reuses named materials. Keep other builds' users on the original.
        if mat in others:
            mat = mat.copy()
            mat['paint_zone'] = name
            for slot in owned:
                slot.material = mat
        mat.metallic = 0.0
        if not mat.use_nodes or not mat.node_tree:
            continue
        bsdf = mat.node_tree.nodes.get('Principled BSDF')
        if not bsdf:
            continue
        if not bsdf.inputs['Metallic'].is_linked:
            bsdf.inputs['Metallic'].default_value = 0.0
        if name == 'cartilage':
            bsdf.inputs['Roughness'].default_value = 0.62
        elif name == 'sinew':
            bsdf.inputs['Roughness'].default_value = 0.44
        elif name == 'bio_seam':
            bsdf.inputs['Roughness'].default_value = 0.36
            bsdf.inputs['Base Color'].default_value = (0.036, 0.024, 0.009, 1.0)
            bsdf.inputs['Emission Color'].default_value = (0.44, 0.31, 0.040, 1.0)
            bsdf.inputs['Emission Strength'].default_value = TRIM_MATERIALS[name][1]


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


def _face_island_signed_volume(island_faces):
    """Compute exact signed volume of one closed bmesh face island (fan-triangulated per face)."""
    vol = 0.0
    for f in island_faces:
        vs = f.verts
        if len(vs) < 3:
            continue
        v0 = vs[0].co
        for k in range(1, len(vs) - 1):
            vol += v0.dot(vs[k].co.cross(vs[k + 1].co)) / 6.0
    return vol


def _bmesh_face_islands(bm):
    """Partition bmesh faces into vertex-connected closed islands."""
    seen = set()
    islands = []
    for f in bm.faces:
        if f in seen:
            continue
        comp = []
        stack = [f]
        seen.add(f)
        while stack:
            cur = stack.pop()
            comp.append(cur)
            for e in cur.edges:
                for nb in e.link_faces:
                    if nb not in seen:
                        seen.add(nb)
                        stack.append(nb)
        islands.append(comp)
    return islands


def _loft_closed(rings, attr_rings=None, cap_offset=0.006):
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


def _make_trim_obj(K, name, verts, faces, mat_name, attrs=None):
    """Emit a smooth, watertight, outward-oriented hull trim object with positive signed volume per island."""
    if not faces:
        return None
    ob = K._obj(name, verts, faces, mat_name, grp='hull', smooth=True)
    me = ob.data
    bm = bmesh.new()
    bm.from_mesh(me)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.faces.ensure_lookup_table()
    for isl in _bmesh_face_islands(bm):
        if _face_island_signed_volume(isl) < 0.0:
            bmesh.ops.reverse_faces(bm, faces=isl)
    bad_edges = sum(1 for e in bm.edges if not e.is_manifold)
    zero_faces = sum(1 for f in bm.faces if f.calc_area() <= 1e-9)
    neg_vols = sum(1 for isl in _bmesh_face_islands(bm) if _face_island_signed_volume(isl) <= 1e-12)
    for f in bm.faces:
        f.smooth = True
    bm.to_mesh(me)
    bm.free()
    me.update()
    if bad_edges > 0 or zero_faces > 0 or neg_vols > 0:
        raise ValueError(f'{K.code} trim {name}: non_manifold={bad_edges}, zero_faces={zero_faces}, neg_vols={neg_vols}')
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

    def __init__(self, K, kit_mod, scale=1.0):
        self.scale = scale
        pilot = K.code == 'chorus_C11'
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
                self.rcs_excl.append((seat, max(0.78, 3.3 * r0) if pilot else 1.5 * r0))
        for row in K.points:
            if row.get('kind') == 'rcs':
                self.rcs_excl.append((Vector(row['pos']), 0.74 if pilot else 0.30 * scale))

        self.anchor_excl = []
        for row in K.points:
            if row.get('kind') in ('breach', 'board'):
                self.anchor_excl.append((Vector(row['pos']), 0.44 if pilot else 0.20 * scale))

        self.throats = []
        for row in K.fitdata:
            if row.get('kind') == 'gun' and row.get('mount') == 'spinal':
                mz = Vector(row['muzzles'][0])
                cal = float(row.get('cal', 0.82))
                self.throats.append((mz, max(0.84, cal)))

        self.x_aft_limit = -4.50 if pilot else self.body_min_x + 0.02
        self.seam_bands = _seam_bands(K, pad=0.07)
        self.xs = [row[0] for row in K.hull_sections]
        self.x_min, self.x_max = min(self.xs), max(self.xs)

        # Derive exact non-crossing breakable body segments: aft, mid, fore (sorted low X to high X)
        raw_seams = _seam_bands(K, pad=0.08)
        edges = [self.x_aft_limit]
        for lo, hi in raw_seams:
            edges.extend((lo, hi))
        edges.append(self.body_max_x - 0.012)
        self.segments = [(edges[i], edges[i + 1]) for i in range(0, len(edges), 2) if edges[i + 1] > edges[i] + 0.2]
        # Convenience names for B21_11's 3-segment anatomy (aft < B-2 < mid < B-1 < fore)
        self.seg_aft = self.segments[0]
        self.seg_mid = self.segments[1] if len(self.segments) >= 3 else self.segments[0]
        self.seg_fore = self.segments[-1]

    def segment_for_x(self, x):
        """Return the safe non-crossing (x_lo, x_hi) body segment containing x, or None if in a seam."""
        for lo, hi in self.segments:
            if lo <= x <= hi:
                return (lo, hi)
        return None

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
        return loc, self.smooth_normal(loc, nrm, step=0.07 * self.scale)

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

    def clear_of_sac(self, pt, pad=0.18):
        if self.sac_bvh is None:
            return True
        _, _, _, dist = self.sac_bvh.find_nearest(pt)
        return dist is None or dist >= pad

    def clear_of_spine(self, pt, pad=0.07):
        if self.spine_bvh is None:
            return True
        _, _, _, dist = self.spine_bvh.find_nearest(pt)
        return dist is None or dist >= pad

    def clear_of_fittings(self, pt, pad=0.10):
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

    def clear_of_throats(self, pt, pad=0.36):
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

    def point_safe(self, pt, *, sac_pad=0.18, spine_pad=0.06, fit_pad=0.10,
                   anchor_pad=0.0, check_seams=True, x_bounds=None):
        if pt.x < self.x_aft_limit:
            return False
        if x_bounds is not None and not (x_bounds[0] <= pt.x <= x_bounds[1]):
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
                       mat_kind='cartilage', tone_val=0.45,
                       x_bounds=None, bio_peak=1.0):
    """Sweep a watertight organic ridge/tendon/vein/bio-seam ribbon along surface (pos, nrm) samples."""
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
    elif profile == 'pleat_rib':
        # Asymmetric swept bone-cartilage crest hugging a dermal carapace pleat lip
        prof = (
            (-1.24, -1.00, 1.00, 0.00),
            (-0.92, 0.14, 0.74, 0.12),
            (-0.46, 0.72, 0.22, 0.66),
            (-0.08, 1.00, 0.00, 1.00),
            (0.32, 0.82, 0.18, 0.76),
            (0.76, 0.28, 0.62, 0.22),
            (1.12, -1.00, 1.00, 0.00),
            (0.00, -1.22, 1.00, 0.00),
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
    elif profile == 'flush_seam':
        # Ultra-low, flush recessed under-lip bio-luminous seam filament (tapers cleanly to 0 at edges)
        prof = (
            (-1.15, -1.00, 1.00, 0.00),
            (-0.82, 0.24, 0.72, 0.18),
            (-0.38, 0.84, 0.18, 0.82),
            (0.00, 1.00, 0.00, 1.00),
            (0.38, 0.84, 0.18, 0.82),
            (0.82, 0.24, 0.72, 0.18),
            (1.15, -1.00, 1.00, 0.00),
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

    x_lo = x_bounds[0] if x_bounds is not None else -1e9
    x_hi = min(surf.body_max_x - 0.012, x_bounds[1]) if x_bounds is not None else (surf.body_max_x - 0.012)

    sink_base *= surf.scale
    rings = []
    attr_rings = []
    for i in range(m):
        u = i / (m - 1)
        end_env = _ease(u / 0.18) * _ease((1.0 - u) / 0.18)
        hw = max(0.008, half_w_fn(u) * surf.scale * (0.28 + 0.72 * end_env))
        rise = rise_fn(u) * surf.scale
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
        elif mat_kind == 'bio_seam':
            arow['bio_depth'] = []

        for lx, lz, root_w, crest_w in prof:
            if lz >= 0.0:
                h_off = -sink_base * (1.0 - end_env) + (rise * lz) * end_env
            else:
                h_off = sink_base * lz * (0.45 + 0.55 * end_env)
            q = p + b * (lx * hw + lat_shift) + n * h_off
            if q.x > x_hi or q.x < x_lo:
                q = Vector((_clamp(q.x, x_lo, x_hi), q.y, q.z))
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
            elif mat_kind == 'bio_seam':
                lon_glow = (math.sin(u * math.pi) ** 1.4) * end_env
                arow['bio_depth'].append(_clamp(bio_peak * crest_w * lon_glow, 0.0, 1.0))
        rings.append(ring)
        attr_rings.append(arow)

    return _loft_closed(rings, attr_rings if attr_rings and attr_rings[0] else None, cap_offset=0.005)


# =================================================================================================
# Family 1: Grown Chitinous Dorsal Crest Folds, Swept Carapace Ribs & Bone-Cartilage Dorsal Keels
# Cleanly segmented across prow / mid / aft breakable body sections (zero B-1 / B-2 seam crossings!)
# =================================================================================================
def _build_dorsal_crest_shield(surf, x_fore, length, th_hi, th_lo, rise_peak, side, tone, phase, x_bounds):
    """Build one thick closed-manifold overlapping sculpted chitin crest plate on the dorsal shoulder."""
    nu, nv = 14, 12
    sink_root = 0.088 * surf.scale
    sink_side = 0.068 * surf.scale
    thick_min = 0.052 * surf.scale
    x_lo, x_hi = x_bounds

    top_grid = []
    bot_grid = []
    top_attrs = {k: [] for k in CARAPACE_ATTRS}
    bot_attrs = {k: [] for k in CARAPACE_ATTRS}

    for i in range(nu + 1):
        u = i / nu
        for j in range(nv + 1):
            v = j / nv
            scallop = 0.10 * math.sin(math.tau * 1.5 * v + phase) * (u ** 2)
            x_raw = x_fore - u * length - 0.34 * v * length * (0.28 + 0.72 * u) + scallop * length
            x_here = _clamp(x_raw, x_lo, x_hi)
            taper = 0.09 * ((1.0 - u) ** 2) + 0.05 * (u ** 3)
            v_eff = taper + v * (1.0 - 2.0 * taper)
            th_p = max(0.84, th_hi + (th_lo - th_hi) * v_eff + 0.022 * math.sin(math.pi * u + phase))
            th = _side_th(th_p, side)
            p, n = surf.sample_xt(x_here, th)

            if not surf.clear_of_spine(p, pad=0.055):
                th_p_safe = max(0.84, th_p - 0.14)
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

            q_top = p + n * top_h
            q_bot = p + n * bot_h
            q_top = Vector((_clamp(q_top.x, x_lo, x_hi), q_top.y, q_top.z))
            q_bot = Vector((_clamp(q_bot.x, x_lo, x_hi), q_bot.y, q_bot.z))
            top_grid.append(q_top)
            bot_grid.append(q_bot)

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
    """Family 1: Layered overlapping dorsal chitin crest shields, swept carapace ribs, and bone keels."""
    crest_parts = []
    rib_chitin_parts = []
    rib_cart_parts = []

    # 1A. 7 matched pairs of layered dorsal crest shields segmented cleanly inside fore / mid / aft sections
    # Sized so every swept shield curves naturally without hitting a flat segment-boundary clamp!
    shield_specs = (
        # (x_fore, length, th_hi, th_lo, rise, tone, phase, seg)
        (5.16, 0.84, 1.38, 0.88, 0.185, 0.34, 0.4, surf.seg_fore),
        (4.36, 0.66, 1.36, 0.88, 0.175, 0.58, 1.3, surf.seg_fore),
        (2.58, 0.88, 1.36, 0.88, 0.210, 0.30, 2.1, surf.seg_mid),
        (1.68, 0.88, 1.36, 0.88, 0.205, 0.62, 3.0, surf.seg_mid),
        (0.78, 0.68, 1.36, 0.88, 0.185, 0.36, 4.1, surf.seg_mid),
        (-1.00, 0.86, 1.36, 0.88, 0.175, 0.56, 5.0, surf.seg_aft),
        (-1.94, 0.74, 1.34, 0.88, 0.155, 0.34, 5.8, surf.seg_aft),
    )
    for xf, ln, th_hi, th_lo, rise, tone, ph, seg in shield_specs:
        for side in (1, -1):
            sh = _build_dorsal_crest_shield(surf, xf, ln, th_hi, th_lo, rise, side, tone, ph, seg)
            crest_parts.append(sh)

            # Long sweeping fluted bone-cartilage dorsal crest keel riding each dorsal shield
            keel_pts = []
            for k in range(22):
                u = k / 21.0
                xk = xf - 0.05 * ln - u * (ln * 1.08) - 0.18 * ln * (u ** 1.3)
                if xk < seg[0] + 0.04 or xk > seg[1] - 0.04:
                    continue
                th_p = (th_hi - 0.16) - 0.44 * (u ** 1.05) + 0.035 * math.sin(u * math.pi)
                if th_p < 0.86:
                    break
                p, n = surf.sample_xt(xk, _side_th(th_p, side))
                if not surf.clear_of_spine(p, pad=0.055) or not surf.clear_of_fittings(p, pad=0.10):
                    continue
                shield_lift = 0.088 * _ease(u / 0.22) * _ease((0.88 - u) / 0.40)
                keel_pts.append((p + n * shield_lift, n))
            if len(keel_pts) >= 7:
                kr = _sweep_organic_rib(
                    surf, keel_pts,
                    lambda u: 0.064 * (0.62 + 0.45 * math.sin(u * math.pi)),
                    lambda u: 0.086 * (0.58 + 0.48 * math.sin(u * math.pi)),
                    sink_base=0.072, profile='fluted', mat_kind='cartilage',
                    x_bounds=seg,
                )
                if kr:
                    rib_cart_parts.append(kr)

    # 1B. Swept fluted carapace shoulder ribs cascading cleanly from dorsal crown into upper flank pleats
    shoulder_ribs = (
        # (x0, x1, th0, th1, rise, hw, tone, seg)
        (4.92, 3.68, 1.26, 0.82, 0.132, 0.100, 0.42, surf.seg_fore),
        (2.48, 1.48, 1.24, 0.82, 0.144, 0.106, 0.34, surf.seg_mid),
        (1.52, 0.52, 1.24, 0.82, 0.142, 0.104, 0.56, surf.seg_mid),
        (0.62, -0.14, 1.22, 0.82, 0.130, 0.096, 0.38, surf.seg_mid),
        (-1.10, -2.14, 1.22, 0.82, 0.128, 0.094, 0.52, surf.seg_aft),
        (-2.04, -3.02, 1.18, 0.84, 0.108, 0.086, 0.36, surf.seg_aft),
    )
    for x0, x1, th0, th1, rise, hw, tone, seg in shoulder_ribs:
        for side in (1, -1):
            samples = []
            for k in range(20):
                u = k / 19.0
                xk = _clamp(x0 + (x1 - x0) * u, seg[0] + 0.04, seg[1] - 0.04)
                thp = th0 + (th1 - th0) * (u ** 0.85) + 0.032 * math.sin(u * math.pi)
                p, n = surf.sample_xt(xk, _side_th(thp, side))
                if not surf.point_safe(p, sac_pad=0.18, spine_pad=0.06, fit_pad=0.10, check_seams=True, x_bounds=seg):
                    if not samples:
                        continue
                    break
                samples.append((p, n))
            if len(samples) >= 6:
                rr = _sweep_organic_rib(
                    surf, samples,
                    lambda u, hw_=hw: hw_ * (0.65 + 0.45 * math.sin(u * math.pi)),
                    lambda u, r_=rise: r_ * (0.55 + 0.55 * math.sin(u * math.pi)),
                    sink_base=0.072, profile='chitin_rib', mat_kind='carapace', tone_val=tone,
                    x_bounds=seg,
                )
                if rr:
                    rib_chitin_parts.append(rr)

    # 1C. Sleek integrated prow brow ridges & central forehead dorsal crest (100% fore of B-1)
    nasal_samples = []
    for k in range(22):
        u = k / 21.0
        z_k = 0.34 + 1.66 * u
        p, n = surf.sample_bow(0.0, z_k)
        if p is not None and surf.clear_of_throats(p, pad=0.28) and surf.clear_of_fittings(p, pad=0.10):
            nasal_samples.append((p, n))
    if len(nasal_samples) >= 6:
        nk_base = _sweep_organic_rib(
            surf, nasal_samples,
            lambda u: 0.145 * (0.58 + 0.48 * math.sin(u * math.pi)),
            lambda u: 0.088 * (0.55 + 0.52 * math.sin(u * math.pi)),
            sink_base=0.078, profile='chitin_rib', mat_kind='carapace', tone_val=0.32,
            x_bounds=surf.seg_fore,
        )
        if nk_base:
            rib_chitin_parts.append(nk_base)
        nk_top = _sweep_organic_rib(
            surf, nasal_samples[4:-2],
            lambda u: 0.056 * (0.55 + 0.52 * math.sin(u * math.pi)),
            lambda u: 0.094 * (0.52 + 0.54 * math.sin(u * math.pi)),
            sink_base=0.068, profile='fluted', mat_kind='cartilage',
            x_bounds=surf.seg_fore,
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
                if (p is not None and surf.clear_of_throats(p, pad=0.30)
                        and surf.clear_of_rcs(p) and surf.clear_of_fittings(p, pad=0.10)):
                    brow_samples.append((p, n))
            if len(brow_samples) >= 6:
                br = _sweep_organic_rib(
                    surf, brow_samples,
                    lambda u: 0.112 * (0.62 + 0.45 * math.sin(u * math.pi)),
                    lambda u, rb=rise_b: rb * (0.58 + 0.50 * math.sin(u * math.pi)),
                    sink_base=0.075, profile='chitin_rib', mat_kind='carapace',
                    tone_val=0.34 + 0.20 * tier,
                    x_bounds=surf.seg_fore,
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
# Family 2 (V3): Smoothly Tapered Grown Dermal Carapace Pleats, Lip-Ribs & Flush Bio-Luminous Seams
# Zero pasted-on vents, zero oval frames, zero louvered boxes: 100% continuous shell growth folds!
# =================================================================================================
def _build_flank_pleat(surf, x_fore, length, sweep_aft, th_hi, th_lo, rise_peak, side, tone, phase, x_bounds):
    """Build one sleek, sweeping, feather-tapered overlapping crab/nautilus dermal carapace pleat.

    Emerges invisibly from beneath the dorsal crest contour (long continuous feather ramp, zero step-up
    or puffy pillow edge), sweeps gracefully aft down the curved flank with fine longitudinal shell
    flutes and a sharp beveled trailing overhang lip, and tapers to a sleek curved wing-fold point
    blending seamlessly into the lower flank hide above the moving bile sacs.
    Returns (pleat_mesh, rib_curve, suture_curve, bio_seam_curve).
    """
    nu, nv = 16, 20
    sink_root = 0.088 * surf.scale
    sink_edge = 0.072 * surf.scale
    thick_min = 0.038 * surf.scale
    x_lo, x_hi = x_bounds

    # Pre-scan along v symmetrically across BOTH sides so Port and Starboard share identical elevation contours
    v_th_safe = []
    for j in range(nv + 1):
        v = j / nv
        th_target = th_hi + (th_lo - th_hi) * v
        x_mid = _clamp(x_fore - 0.50 * length - sweep_aft * (v ** 1.12), x_lo + 0.06, x_hi - 0.06)
        th_cur = th_target
        # The other sheets set the complete angular span per station,
        # including the narrower gaps between their asymmetrical organs.
        for _ in range(10 if surf.K.code == 'chorus_C11' else 0):
            ok_both = True
            for s_chk in (1, -1):
                p_chk, _ = surf.sample_xt(x_mid, _side_th(th_cur, s_chk))
                if not (surf.clear_of_sac(p_chk, pad=0.22) and surf.clear_of_fittings(p_chk, pad=0.12) and surf.clear_of_rcs(p_chk)):
                    ok_both = False
                    break
            if ok_both:
                break
            th_cur += 0.045
        v_th_safe.append(min(th_hi, th_cur))

    top_grid = []
    bot_grid = []
    top_attrs = {k: [] for k in CARAPACE_ATTRS}
    bot_attrs = {k: [] for k in CARAPACE_ATTRS}
    rib_curve = []
    suture_curve = []
    bio_curve = []

    for i in range(nu + 1):
        u = i / nu
        for j in range(nv + 1):
            v = j / nv
            th_p = v_th_safe[j]
            # Crab/nautilus swept wing-pleat taper: broad armored shoulder root tapering sleekly toward lower flank tip
            width_env = 1.06 * (1.0 - 0.56 * (v ** 1.25)) * (0.86 + 0.18 * math.sin(v * math.pi))
            len_here = length * width_env
            # Graceful swept-back crescent curve along the flank grain (wide sweep without clamping!)
            x_lead = x_fore - sweep_aft * (v ** 1.12)
            # Subtle organic double-wave along trailing overhang rim
            scallop = 0.040 * math.sin(math.tau * 1.25 * v + phase) * (u ** 2.2) * math.sin(v * math.pi)
            x_raw = x_lead - u * len_here + scallop * length
            x_here = _clamp(x_raw, x_lo + 0.03, x_hi - 0.03)

            p, n = surf.sample_xt(x_here, _side_th(th_p, side))
            if not surf.clear_of_sac(p, pad=0.18):
                p, n = surf.sample_xt(x_here, _side_th(min(th_hi, th_p + 0.14), side))

            # Long seamless taper at dorsal emergence (v=0) and extra-graceful melt into lower flank hide (v=1)
            lat_env = _ease(v / 0.16) * (_ease((1.0 - v) / 0.36) ** 1.15)
            # Sleek shingled wedge profile: long gentle invisible emergence u=0..0.55 -> crisp overhanging aft lip u=0.84 -> deep shadow tuck u=1.0
            if u < 0.84:
                lon_body = _ease(u / 0.58) ** 1.15
            else:
                lon_body = 1.0 - 0.68 * _ease((u - 0.84) / 0.16)
            # Crisp curved longitudinal growth flutes + delicate nautilus shell growth ripples
            flute_a = math.exp(-((v - 0.28) / 0.14) ** 2)
            flute_b = math.exp(-((v - 0.56) / 0.14) ** 2)
            flute_h = 0.30 * flute_a + 0.20 * flute_b
            growth_ring = 0.055 * math.sin(u * math.tau * 3.0 + phase) * _ease(u / 0.36) * _ease((0.90 - u) / 0.14)
            # Crisp beveled trailing armor lip catching sunlit highlights right over the shadowed suture crease
            lip_bevel = 0.30 * math.exp(-((u - 0.81) / 0.085) ** 2)

            top_h = (-sink_root * (1.0 - _ease(u / 0.34))
                     - sink_edge * (1.0 - lat_env)
                     + rise_peak * lat_env * (lon_body * (0.58 + flute_h) + lip_bevel + growth_ring))
            bot_h = min(top_h - thick_min, -sink_root * (1.0 - 0.26 * u * lat_env) - 0.022)

            q_top = p + n * top_h
            q_bot = p + n * bot_h
            q_top = Vector((_clamp(q_top.x, x_lo + 0.02, x_hi - 0.02), q_top.y, q_top.z))
            q_bot = Vector((_clamp(q_bot.x, x_lo + 0.02, x_hi - 0.02), q_bot.y, q_bot.z))
            top_grid.append(q_top)
            bot_grid.append(q_bot)

            root_m = max(1.0 - _ease(u / 0.36), (1.0 - lat_env) * 0.88)
            lip_m = _ease((u - 0.68) / 0.18) * _ease((1.0 - u) / 0.10) * lat_env
            ridge_m = _clamp(max(lip_m * 0.98, (flute_a * 0.84 + flute_b * 0.56) * lat_env * _ease(u / 0.38)), 0.0, 1.0)
            damp_m = _clamp(max(root_m * 0.90, (1.0 - lat_env) * 0.78, _ease((u - 0.90) / 0.10) * 0.92), 0.0, 1.0)
            plate_m = _clamp(0.24 + 0.76 * (1.0 - root_m * 0.82), 0.0, 1.0)
            seam_m = _clamp(max(root_m * 0.92, _ease((u - 0.90) / 0.10) * 0.95), 0.0, 1.0)

            for dst, is_bot in ((top_attrs, False), (bot_attrs, True)):
                dst['scute_tone'].append(tone)
                dst['scute_progress'].append(0.14 + 0.86 * u if not is_bot else 0.10)
                dst['scute_ridge'].append(0.0 if is_bot else ridge_m)
                dst['scute_damp'].append(0.92 if is_bot else damp_m)
                dst['scute_plate'].append(0.20 if is_bot else plate_m)
                dst['scute_seam'].append(0.94 if is_bot else seam_m)
                dst['scute_pore'].append(0.0)
                dst['scute_bio'].append(0.0)
                dst['scute_sac_skin'].append(0.0)
                dst['scute_sac_mouth'].append(0.0)

            # Capture exact outer beveled ridge crest (u = 0.78) so the smoked-ochre bone-cartilage lip rib
            # visibly rides along the sunlit carapace fold rather than hiding submerged inside the plate!
            if i == int(round(nu * 0.78)) and 1 <= j <= nv - 3:
                rib_curve.append((p + n * max(0.0, top_h * 0.92), n))

            # Capture exact shadowed under-lip suture crease (tucked flush just aft of the overhanging plate edge!)
            if i == nu and 2 <= j <= nv - 4:
                x_seam = _clamp(x_here - 0.048 * surf.scale, x_lo + 0.03, x_hi - 0.03)
                ps, ns = surf.sample_xt(x_seam, _side_th(th_p, side))
                if surf.point_safe(ps, sac_pad=0.20, spine_pad=0.06 * surf.scale, fit_pad=0.10 * surf.scale, x_bounds=x_bounds):
                    suture_curve.append((ps, ns))
                    if 3 <= j <= nv - 5:
                        bio_curve.append((ps, ns))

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

    return (verts, faces, attrs), rib_curve, suture_curve, bio_curve


def _build_family_2_dermal_pleats(K, surf, stations=None):
    """Family 2 (V3): Grown dermal carapace pleats, swept cartilage lip-ribs & flush bio-luminous seam grooves."""
    pleat_parts = []
    lip_rib_parts = []
    suture_parts = []
    bio_seam_parts = []

    # 7 bilaterally symmetric pairs of sleek swept overlapping crab/nautilus flank dermal carapace pleats.
    # Each pleat's swept trailing edge fits naturally inside its breakable body segment (zero flat clamps!).
    pleat_specs = stations or (
        # (x_fore, length, sweep_aft, th_hi, th_lo, rise_peak, tone, phase, has_bio, seg)
        (4.92, 0.68, 0.32, 0.96, 0.24, 0.106, 0.34, 0.5, True, surf.seg_fore),
        (4.32, 0.56, 0.30, 0.94, 0.24, 0.098, 0.56, 1.4, False, surf.seg_fore),
        (2.58, 0.78, 0.38, 0.96, 0.22, 0.116, 0.30, 2.2, True, surf.seg_mid),
        (1.74, 0.78, 0.38, 0.96, 0.22, 0.114, 0.58, 3.1, True, surf.seg_mid),
        (0.86, 0.66, 0.34, 0.94, 0.24, 0.104, 0.34, 4.0, True, surf.seg_mid),
        (-1.00, 0.76, 0.34, 0.94, 0.26, 0.104, 0.54, 4.9, True, surf.seg_aft),
        (-1.90, 0.68, 0.28, 0.92, 0.30, 0.092, 0.32, 5.7, False, surf.seg_aft),
    )

    for xf, ln, sw, th_hi, th_lo, rise, tone, ph, has_bio, seg in pleat_specs:
        for side in (1, -1):
            pleat, rib_pts, sut_pts, bio_pts = _build_flank_pleat(
                surf, xf, ln, sw, th_hi, th_lo, rise, side, tone, ph, seg
            )
            pleat_parts.append(pleat)

            # Integrated sleek swept smoked-ochre bone-cartilage lip rib riding visibly on the beveled pleat crest
            if len(rib_pts) >= 6:
                lr = _sweep_organic_rib(
                    surf, rib_pts,
                    lambda u: 0.044 * (0.42 + 0.64 * math.sin(u * math.pi)),
                    lambda u: 0.042 * (0.40 + 0.66 * math.sin(u * math.pi)),
                    sink_base=0.056, profile='pleat_rib', mat_kind='cartilage',
                    x_bounds=seg,
                )
                if lr:
                    lip_rib_parts.append(lr)

            # Low dark wet crimson-umber vascular suture trough recessed under the trailing overhang lip
            if len(sut_pts) >= 5:
                su = _sweep_organic_rib(
                    surf, sut_pts,
                    lambda u: 0.054 * (0.44 + 0.60 * math.sin(u * math.pi)),
                    lambda u: 0.014 * (0.45 + 0.58 * math.sin(u * math.pi)),
                    sink_base=0.042, profile='subcut', mat_kind='sinew',
                    x_bounds=seg,
                )
                if su:
                    suture_parts.append(su)

            # Whisper-subtle flush bio-luminous seam filament nestled slightly proud of the dark suture (+0.024 vs +0.014)
            # yet deeply shadowed below the overhanging chitin pleat lip (+0.110), tapering smoothly to 0 at both ends!
            if has_bio and len(bio_pts) >= 5:
                bs = _sweep_organic_rib(
                    surf, bio_pts,
                    lambda u: 0.022 * (0.34 + 0.72 * math.sin(u * math.pi)),
                    lambda u: 0.025 * (0.36 + 0.68 * math.sin(u * math.pi)),
                    sink_base=0.036, profile='flush_seam', mat_kind='bio_seam',
                    x_bounds=seg, bio_peak=1.00,
                )
                if bs:
                    bio_seam_parts.append(bs)

    # Subtle flush living bio-luminous dorsal spine-root seam grooves tucked cleanly in the open crease
    # between the dorsal spine sockets and our dorsal crest shields (strictly clear of spine_bvh & B-1/B-2!)
    dorsal_bio_runs = () if stations else (
        (4.86, 3.64, 1.40, surf.seg_fore),
        (2.44, 0.04, 1.40, surf.seg_mid),
        (-1.14, -2.54, 1.38, surf.seg_aft),
    )
    for x0, x1, th_d, seg in dorsal_bio_runs:
        for side in (1, -1):
            d_pts = []
            for k in range(20):
                u = k / 19.0
                xk = x0 + (x1 - x0) * u
                th_try = th_d
                p, n = surf.sample_xt(xk, _side_th(th_try, side))
                while not surf.clear_of_spine(p, pad=0.075) and th_try > 1.18:
                    th_try -= 0.03
                    p, n = surf.sample_xt(xk, _side_th(th_try, side))
                if surf.point_safe(p, sac_pad=0.20, spine_pad=0.065, fit_pad=0.10, check_seams=True, x_bounds=seg):
                    d_pts.append((p + n * 0.010, n))
            if len(d_pts) >= 6:
                db = _sweep_organic_rib(
                    surf, d_pts,
                    lambda u: 0.024 * (0.38 + 0.66 * math.sin(u * math.pi)),
                    lambda u: 0.026 * (0.38 + 0.66 * math.sin(u * math.pi)),
                    sink_base=0.038, profile='flush_seam', mat_kind='bio_seam',
                    x_bounds=seg, bio_peak=0.92,
                )
                if db:
                    bio_seam_parts.append(db)

    objs = []
    for nm, parts, mat_nm, keys in (
        ('chorus_trim_flank_pleats', pleat_parts, 'carapace', CARAPACE_ATTRS),
        ('chorus_trim_pleat_ribs', lip_rib_parts, 'cartilage', CARTILAGE_ATTRS),
        ('chorus_trim_pleat_sutures', suture_parts, 'sinew', ()),
        ('chorus_trim_bio_seams', bio_seam_parts, 'bio_seam', BIO_ATTRS),
    ):
        v, f, a = _join_parts(parts, keys)
        ob = _make_trim_obj(K, nm, v, f, mat_nm, a)
        if ob:
            objs.append(ob)
    return objs


# =================================================================================================
# Family 3: Prow & Stern Anatomical Collar Tendons + Curved Lower-Flank Sac-Cradling Arches
# =================================================================================================
def _build_family_3_collar_tendons(K, surf):
    """Family 3: Tapered bone-cartilage junction collar tendons & braided sinews (zero break-seam crossings)."""
    cart_parts = []
    sinew_parts = []

    # 3A. Bold prow-to-body crown collar tendon arch + twin braided sinews (100% fore of B-1)
    for side in (1, -1):
        collar_pts, sinew_a_pts, sinew_b_pts = [], [], []
        for k in range(30):
            u = k / 29.0
            th_p = 1.44 - 1.56 * u
            x_k = 5.14 - 0.34 * (u ** 1.20) + 0.06 * math.sin(u * math.pi)
            p, n = surf.sample_xt(x_k, _side_th(th_p, side))
            if not surf.point_safe(p, sac_pad=0.20, spine_pad=0.07, fit_pad=0.10, check_seams=True, x_bounds=surf.seg_fore):
                continue
            collar_pts.append((p, n))
            pa, na = surf.sample_xt(x_k + 0.135, _side_th(th_p, side))
            pb, nb = surf.sample_xt(x_k - 0.135, _side_th(th_p, side))
            if surf.point_safe(pa, sac_pad=0.20, spine_pad=0.07, fit_pad=0.10, check_seams=True, x_bounds=surf.seg_fore):
                sinew_a_pts.append((pa, na))
            if surf.point_safe(pb, sac_pad=0.20, spine_pad=0.07, fit_pad=0.10, check_seams=True, x_bounds=surf.seg_fore):
                sinew_b_pts.append((pb, nb))

        if len(collar_pts) >= 8:
            c_rib = _sweep_organic_rib(
                surf, collar_pts,
                lambda u: 0.092 * (0.68 + 0.38 * math.sin(u * math.pi)) * (1.0 + 0.08 * math.sin(u * math.tau * 5.0)),
                lambda u: 0.090 * (0.60 + 0.44 * math.sin(u * math.pi)) * (1.0 + 0.12 * math.sin(u * math.tau * 5.0)),
                sink_base=0.074, profile='fluted', mat_kind='cartilage',
                x_bounds=surf.seg_fore,
            )
            if c_rib:
                cart_parts.append(c_rib)
        for s_pts, phase_s in ((sinew_a_pts, 0.0), (sinew_b_pts, 0.5)):
            if len(s_pts) >= 8:
                sr = _sweep_organic_rib(
                    surf, s_pts,
                    lambda u: 0.040 * (0.66 + 0.38 * math.sin(u * math.pi)),
                    lambda u: 0.032 * (0.60 + 0.44 * math.sin(u * math.pi)),
                    sink_base=0.050, profile='cord', twist_freq=4.5, twist_amp=0.014 * (1.0 if phase_s == 0.0 else -1.0),
                    mat_kind='sinew', x_bounds=surf.seg_fore,
                )
                if sr:
                    sinew_parts.append(sr)

    # 3B. Stern narrowing tendon collar ahead of Q2 siphons and stern pulse vents (100% aft of B-2)
    for side in (1, -1):
        stern_pts, stern_sin = [], []
        for k in range(24):
            u = k / 23.0
            th_p = 0.94 - 2.12 * u
            x_k = -3.18 - 0.24 * math.sin(u * math.pi)
            p, n = surf.sample_xt(x_k, _side_th(th_p, side))
            if not surf.point_safe(p, sac_pad=0.20, spine_pad=0.07, fit_pad=0.10, check_seams=True, x_bounds=surf.seg_aft):
                continue
            stern_pts.append((p, n))
            ps, ns = surf.sample_xt(x_k + 0.10, _side_th(th_p, side))
            if surf.point_safe(ps, sac_pad=0.20, spine_pad=0.07, fit_pad=0.10, check_seams=True, x_bounds=surf.seg_aft):
                stern_sin.append((ps, ns))
        if len(stern_pts) >= 8:
            sr = _sweep_organic_rib(
                surf, stern_pts,
                lambda u: 0.072 * (0.68 + 0.38 * math.sin(u * math.pi)),
                lambda u: 0.072 * (0.62 + 0.44 * math.sin(u * math.pi)),
                sink_base=0.062, profile='fluted', mat_kind='cartilage',
                x_bounds=surf.seg_aft,
            )
            if sr:
                cart_parts.append(sr)
        if len(stern_sin) >= 8:
            ss = _sweep_organic_rib(
                surf, stern_sin,
                lambda u: 0.036 * (0.65 + 0.40 * math.sin(u * math.pi)),
                lambda u: 0.028 * (0.60 + 0.44 * math.sin(u * math.pi)),
                sink_base=0.046, profile='cord', twist_freq=4.0, twist_amp=0.012,
                mat_kind='sinew', x_bounds=surf.seg_aft,
            )
            if ss:
                sinew_parts.append(ss)

    # 3C. Curved skeletal sac-arch brow buttresses cradling each bile sac cleanly OUTSIDE flank_sac_region & break seams
    sac_markers = sorted(
        [o for o in bpy.data.objects if o.get('flank_sac')],
        key=lambda o: int(o['flank_sac']),
    )
    for mk in sac_markers:
        cen = mk.matrix_world.translation.copy()
        seg = surf.segment_for_x(cen.x)
        if seg is None:
            continue
        nrm_s = Vector(mk['flank_normal']).normalized()
        u_s = (Vector((1.0, 0.0, 0.0)) - nrm_s * nrm_s.x).normalized()
        v_s = nrm_s.cross(u_s)
        if v_s.z < 0.0:
            v_s = -v_s
        v_s.normalize()
        arch_pts, arch_sin = [], []
        for k in range(20):
            ang = math.radians(24.0 + 132.0 * (k / 19.0))
            rad = 1.66 * 0.98
            probe = cen + u_s * (rad * math.cos(ang) - 0.10) + v_s * (rad * math.sin(ang) - 0.04)
            hp, hn = surf.project(probe, nrm_s)
            if hp is None:
                continue
            if not surf.point_safe(hp, sac_pad=0.20, spine_pad=0.08, fit_pad=0.10, check_seams=True, x_bounds=seg):
                continue
            arch_pts.append((hp, hn))
            probe_in = cen + u_s * ((rad + 0.11) * math.cos(ang) - 0.10) + v_s * ((rad + 0.11) * math.sin(ang) - 0.04)
            hi, hni = surf.project(probe_in, nrm_s)
            if hi is not None and surf.point_safe(hi, sac_pad=0.20, spine_pad=0.08, fit_pad=0.10, check_seams=True, x_bounds=seg):
                arch_sin.append((hi, hni))
        if len(arch_pts) >= 7:
            ar = _sweep_organic_rib(
                surf, arch_pts,
                lambda u: 0.068 * (0.60 + 0.45 * math.sin(u * math.pi)),
                lambda u: 0.066 * (0.56 + 0.50 * math.sin(u * math.pi)),
                sink_base=0.058, profile='fluted', mat_kind='cartilage',
                x_bounds=seg,
            )
            if ar:
                cart_parts.append(ar)
        if len(arch_sin) >= 7:
            as_ = _sweep_organic_rib(
                surf, arch_sin,
                lambda u: 0.034 * (0.62 + 0.42 * math.sin(u * math.pi)),
                lambda u: 0.026 * (0.58 + 0.44 * math.sin(u * math.pi)),
                sink_base=0.044, profile='cord', twist_freq=3.0, twist_amp=0.010,
                mat_kind='sinew', x_bounds=seg,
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
# Family 4: Lower-Flank & Belly Subcutaneous Branching Nerve Veins (Strictly Segmented by Break Line)
# =================================================================================================
def _build_family_4_nerve_veins(K, surf):
    """Family 4: Subcutaneous branching vascular nerve veins in lower flank inter-sac valleys & belly hide."""
    vein_parts = []

    def trace_vein(xt_curve, base_r, rise_r, seg):
        runs = []
        cur = []
        for xk, thk in xt_curve:
            p, n = surf.sample_xt(xk, thk)
            if surf.point_safe(p, sac_pad=0.20, spine_pad=0.08, fit_pad=0.10, check_seams=True, x_bounds=seg):
                cur.append((p, n))
            else:
                if len(cur) >= 5:
                    runs.append(cur)
                cur = []
        if len(cur) >= 5:
            runs.append(cur)
        for seg_pts in runs:
            vmesh = _sweep_organic_rib(
                surf, seg_pts,
                lambda u, br=base_r: br * (0.50 + 0.56 * math.sin(u * math.pi)),
                lambda u, rr=rise_r: rr * (0.48 + 0.60 * math.sin(u * math.pi)),
                sink_base=0.036, profile='subcut', mat_kind='sinew',
                x_bounds=seg,
            )
            if vmesh:
                vein_parts.append(vmesh)

    for side in (1, -1):
        # Segmented belly vascular trunks (separate clean runs in fore, mid, and aft sections)
        for x0, x1, seg in ((4.30, 3.46, surf.seg_fore), (2.52, -0.14, surf.seg_mid), (-1.06, -3.20, surf.seg_aft)):
            trunk = []
            steps = max(12, int(round(abs(x0 - x1) * 7)))
            for k in range(steps + 1):
                u = k / steps
                xk = x0 + (x1 - x0) * u
                th_p = -1.06 + 0.08 * math.sin(u * math.tau * 1.5 - 0.3)
                trunk.append((xk, _side_th(th_p, side)))
            trace_vein(trunk, base_r=0.038, rise_r=0.022, seg=seg)

        # Branching lower-flank & inter-sac veins strictly clipped to their own body section
        branch_specs = (
            # Fore section
            (((3.68, -0.92), (3.62, -0.44), (3.74, -0.04), (3.88, 0.16)), surf.seg_fore),
            (((3.62, -0.44), (4.02, -0.26), (4.28, -0.14)), surf.seg_fore),
            # Mid section (inter-sac valley between Sac 1 and Sac 2)
            (((1.22, -1.05), (1.14, -0.58), (1.16, -0.12), (1.24, 0.16)), surf.seg_mid),
            (((1.14, -0.58), (1.48, -0.44), (1.68, -0.26)), surf.seg_mid),
            (((1.14, -0.58), (0.86, -0.42), (0.72, -0.18)), surf.seg_mid),
            (((1.16, -0.12), (1.44, 0.04), (1.56, 0.14)), surf.seg_mid),
            (((1.16, -0.12), (0.94, 0.08), (0.84, 0.16)), surf.seg_mid),
            (((2.40, -1.06), (2.02, -1.28), (1.62, -1.42)), surf.seg_mid),
            (((0.52, -1.06), (0.24, -1.26), (-0.06, -1.38)), surf.seg_mid),
            # Aft section (inter-sac valley between Sac 2 and Sac 3 + aft belly)
            (((-1.32, -1.04), (-1.42, -0.56), (-1.40, -0.08), (-1.28, 0.16)), surf.seg_aft),
            (((-1.42, -0.56), (-1.12, -0.42), (-1.04, -0.22)), surf.seg_aft),
            (((-1.42, -0.56), (-1.78, -0.38), (-1.92, -0.18)), surf.seg_aft),
            (((-3.26, -0.96), (-3.42, -0.48), (-3.48, -0.08)), surf.seg_aft),
            (((-2.10, -1.04), (-2.48, -1.24), (-2.82, -1.36)), surf.seg_aft),
        )
        for bi, (ctrl, seg) in enumerate(branch_specs):
            dense_pts = []
            for seg_i in range(len(ctrl) - 1):
                x0, t0 = ctrl[seg_i]
                x1, t1 = ctrl[seg_i + 1]
                steps = 9
                for s_i in range(steps + (1 if seg_i == len(ctrl) - 2 else 0)):
                    f = s_i / steps
                    wiggle = 0.018 * math.sin(f * math.pi + seg_i * 1.9 + bi * 0.7)
                    dense_pts.append((x0 + (x1 - x0) * f, _side_th(t0 + (t1 - t0) * f + wiggle, side)))
            is_primary = len(ctrl) >= 4
            trace_vein(
                dense_pts,
                base_r=0.032 if is_primary else 0.022,
                rise_r=0.020 if is_primary else 0.015,
                seg=seg,
            )

    v, f, a = _join_parts(vein_parts, ())
    ob = _make_trim_obj(K, 'chorus_trim_nerve_veins', v, f, 'sinew', a)
    return [ob] if ob else []


def dress(K, kit_mod):
    """Apply the complete Chorus V3 3D sculptural organic trim pass onto the finalized C1+A3b grown hull."""
    kit_mod.MATS.update(TRIM_MATERIALS)
    surf = HullSurface(K, kit_mod)

    objs = []
    objs.extend(_build_family_1_dorsal_crests(K, surf))
    objs.extend(_build_family_2_dermal_pleats(K, surf))
    objs.extend(_build_family_3_collar_tendons(K, surf))
    objs.extend(_build_family_4_nerve_veins(K, surf))

    _finish_materials(K)
    tri_total = sum(len(o.data.polygons) * 2 for o in objs if o and o.type == 'MESH')
    print(f'[2916] {K.code} Chorus organic 3D trim v3: {len(objs)} objects, ~{tri_total} tris (metal=0.0, zero pasted vents)', flush=True)
    return objs


def after_armour(K, kit, scale, stations, crowns):
    """Grow on the final skin, after the armadillo pass replaces the stock shell.

    Stations are (leading X, length, upper angle, lower angle) in sheet
    coordinates. Crowns occupy the clear dorsal gaps between organs.
    """
    finish = K.finish

    def finish_trim():
        finish()
        bpy.context.view_layer.update()
        kit.MATS.update(TRIM_MATERIALS)
        surf = HullSurface(K, kit, scale)
        pleats = []
        for i, (x, length, top, bottom) in enumerate(stations):
            seg = surf.segment_for_x(x)
            if not seg or x - length * 1.28 < seg[0]:
                raise ValueError(f'{K.code}: insufficient room for pleat at {x}')
            pleats.append((x, length, length * .46, top, bottom, .112 * scale,
                           .32 if i % 2 else .56, .5 + i * .91, True, seg))
        _build_family_2_dermal_pleats(K, surf, pleats)
        _grow_crowns(K, surf, crowns)
        _finish_materials(K)

    K.finish = finish_trim
    K.change('Paired swept chitin pleats, cartilage lips, recessed living seams and fluted shoulder folds',
             'Chorus V3 (#2916), rooted into the grown hide between the organs and tear paths.')


def _grow_crowns(K, surf, crowns):
    """Layer the folded crest, a ridged horn keel and its recessed tendon."""
    crests, keels, tendons = [], [], []
    for i, (x, length, top, bottom) in enumerate(crowns):
        seg = surf.segment_for_x(x)
        if not seg or x - 1.45 * length < seg[0]:
            raise ValueError(f'{K.code}: crest too close to tear at {x}')
        for side in (1, -1):
            crest = _build_dorsal_crest_shield(surf, x, length, top, bottom, .174 * surf.scale,
                                               side, .34 + .2 * (i % 2), .4 + .9 * i, seg)
            crests.append(crest)
            for tendon in (False, True):
                path = []
                for j in range(23):
                    u = j / 22
                    v = .12 + .75 * u
                    angle = top + (bottom - top) * v
                    offset = 1.07 + .35 * v if tendon else .06 + .94 * u
                    p, n = surf.sample_xt(x - length * offset, _side_th(angle, side))
                    lift = 0 if tendon else .105 * math.sin(math.pi * u) * surf.scale
                    path.append((p + n * lift, n))
                width, rise = (.044, .022) if tendon else (.064, .083)
                mesh = _sweep_organic_rib(
                    surf, path, lambda u: width * (.54 + .5 * math.sin(math.pi * u)),
                    lambda u: rise * (.55 + .5 * math.sin(math.pi * u)),
                    .058 if tendon else .085, profile='subcut' if tendon else 'fluted',
                    mat_kind='sinew' if tendon else 'cartilage', x_bounds=seg)
                (tendons if tendon else keels).append(mesh)

    for name, parts, mat, keys in (
            ('dorsal_crests', crests, 'carapace', CARAPACE_ATTRS),
            ('dorsal_keels', keels, 'cartilage', CARTILAGE_ATTRS),
            ('collar_sinews', tendons, 'sinew', ())):
        verts, faces, attrs = _join_parts(parts, keys)
        _make_trim_obj(K, 'chorus_trim_' + name, verts, faces, mat, attrs)
