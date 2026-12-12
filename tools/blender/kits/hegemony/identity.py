# Meridian Directorate (hegemony) sculptural 3D trim & identity kit (issue 2916 R2).
# Upgrades the FS-hegemony supplement (windows + hairline seam inlay) to full sculpted 3D naval
# craftsmanship matching Sunward #2910's detail density while staying 100% Meridian-authentic:
#   - 100% rectilinear institutional naval engineering (zero sun disc, zero gold/warm light, zero rust,
#     strict port/starboard symmetry).
#   - Closed watertight manifold geometry (non_manifold == 0, zero_faces == 0) with outward normals,
#     seated solidly into the hull skin, grp='hull' so trim tears cleanly with its hull module.
#   - Cleanly broken at every module band and break seam with machined chamfered end-caps and bolted
#     transverse collar saddles.
#
# Modular builders exported for any Meridian sheet:
#   group_stations / window_groups / cut_window_pockets / seam_inlay  (retained backwards-compatible API)
#   chamfer_rail            multi-tier brushed-titanium + gunmetal bevel rails with end-caps & bolted saddles
#   recessed_louver_bank    3D recessed radiator/bridge louver banks with angled beveled slats over dark wells
#   stepped_collar_band     twin stepped titanium crown straps + anodized seam lips + bolted bridge clamps
#   shoulder_collar         machined prow/stern shoulder collar frames
#   armor_plate_frame       raised beveled hull registry & command deck perimeter armor-plate frames
#   meridian_insignia_crest rectilinear dorsal foredeck institutional tri-bar command crest
#   dress_window_cluster    deeper architectural viewport embrasure, cantilevered titanium brow, sill & lintels
#   recessed_slit_gallery   self-contained recessed cool-blue optical slit gallery with titanium brow & mullions
#   naval_approach_marker   restrained hooded cool blue-white hairline approach/corner markers
import math
import bmesh
from mathutils import Vector

# Sizes in world units at the Meridian capital scale (H10 is 21.0 long).
WINDOW = dict(w=0.30, h=0.07, fr=0.023, depth=0.010, back=0.040, pane=-0.034, recess=0.021)
POCKET_DEPTH = 0.029   # blind cut: the pane sits behind the alloy face while the hull shell stays closed
GROUP_GAP = 0.10       # between two clusters of one group
INLAY = dict(w=0.034, t=0.012)
BAND_CLEAR = 0.22      # no window or rail this close to a module band's centre (bands are 0.26 wide)


# ---------------------------------------------------------------------------------------------------- geometry primitives
def _loft(rings):
    """Closed watertight loft through matching station rings (ordered from start to end)."""
    n = len(rings[0])
    verts = [tuple(v) for ring in rings for v in ring]
    faces = [tuple(reversed(range(n)))]
    for i in range(0, len(verts) - n, n):
        for j in range(n):
            k = (j + 1) % n
            faces.append((i + j, i + k, i + n + k, i + n + j))
    faces.append(tuple(range(len(verts) - n, len(verts))))
    return verts, faces


def _torus_loft(profile_rings):
    """Closed watertight annular solid where profile_rings[i] is a P-point cross-section around a full loop."""
    n = len(profile_rings)
    p = len(profile_rings[0])
    verts = [tuple(v) for ring in profile_rings for v in ring]
    faces = []
    for i in range(n):
        inext = (i + 1) % n
        a, b = i * p, inext * p
        for q in range(p):
            qn = (q + 1) % p
            faces.append((a + q, b + q, b + qn, a + qn))
    return verts, faces


def _join_meshes(meshes):
    verts, faces = [], []
    for mv, mf in meshes:
        if not mf:
            continue
        off = len(verts)
        verts.extend(mv)
        faces.extend(tuple(off + i for i in f) for f in mf)
    return verts, faces


def _make_hull_obj(K, name, verts, faces, mat, *, smooth=False):
    """Emit a closed manifold hull mesh object (grp='hull') with outward-oriented flat-machined normals."""
    if not verts or not faces:
        return None
    ob = K._obj(name, verts, faces, mat, grp='hull', smooth=smooth)
    me = ob.data
    if len(me.polygons):
        bm = bmesh.new()
        bm.from_mesh(me)
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        # Ensure each closed connected island independently has positive signed volume
        # (prevents recalc_face_normals raycast ambiguity on small hex studs seated beside rails).
        bm.faces.ensure_lookup_table()
        visited = set()
        for f in bm.faces:
            if f.index in visited:
                continue
            stack = [f]
            comp = []
            visited.add(f.index)
            while stack:
                cur = stack.pop()
                comp.append(cur)
                for e in cur.edges:
                    for lf in e.link_faces:
                        if lf.index not in visited:
                            visited.add(lf.index)
                            stack.append(lf)
            vol = 0.0
            for cf in comp:
                vs = [v.co for v in cf.verts]
                v0 = vs[0]
                for k in range(1, len(vs) - 1):
                    vol += v0.dot(vs[k].cross(vs[k + 1])) / 6.0
            if vol < 0.0:
                bmesh.ops.reverse_faces(bm, faces=comp)
        bm.to_mesh(me)
        bm.free()
        for poly in me.polygons:
            poly.use_smooth = smooth
        me.update()
    return ob


def _ortho_frame(origin, fwd, normal):
    """Return right-handed (p, u, v, n) frame with n=unit(normal), u along fwd projected orthogonal to n, v=n x u."""
    p = Vector(origin)
    n = Vector(normal).normalized()
    f = Vector(fwd)
    u = f - n * f.dot(n)
    if u.length < 1e-6:
        u = n.orthogonal()
    u.normalize()
    v = n.cross(u).normalized()
    return p, u, v, n


def _frame_box(p, u, v, n, u0, u1, v0, v1, z0, z1, *, bev_u=0.0, bev_v=0.0, bev_frac=0.66):
    """Closed watertight bevelled box in local right-handed (p, u, v, n) coordinates."""
    bu = min(bev_u, (u1 - u0) * 0.36)
    bv = min(bev_v, (v1 - v0) * 0.36)

    def ring(ua, ub, va, vb, z):
        return [
            tuple(p + u * ua + v * va + n * z),
            tuple(p + u * ub + v * va + n * z),
            tuple(p + u * ub + v * vb + n * z),
            tuple(p + u * ua + v * vb + n * z),
        ]

    if bu > 1e-5 or bv > 1e-5:
        zm = z0 + (z1 - z0) * bev_frac
        return _loft([
            ring(u0, u1, v0, v1, z0),
            ring(u0, u1, v0, v1, zm),
            ring(u0 + bu, u1 - bu, v0 + bv, v1 - bv, z1),
        ])
    return _loft([ring(u0, u1, v0, v1, z0), ring(u0, u1, v0, v1, z1)])


def _sweep_profile_u(p, u, v, n, u0, u1, vz_profile, *, end_bevel=0.0, shrink_end=0.22):
    """Sweep a closed (dv, dz) cross-section along u from u0 to u1 with optional machined chamfered end-caps."""
    m = len(vz_profile)
    area2 = sum(
        vz_profile[i][0] * vz_profile[(i + 1) % m][1] - vz_profile[(i + 1) % m][0] * vz_profile[i][1]
        for i in range(m)
    )
    prof = list(vz_profile)
    if area2 < 0.0:
        prof.reverse()
    vc = sum(q[0] for q in prof) / m
    zc = sum(q[1] for q in prof) / m

    def ring_at(du, shrink=0.0):
        return [
            tuple(p + u * du + v * (dv + (vc - dv) * shrink) + n * (dz + (zc - dz) * shrink))
            for dv, dz in prof
        ]

    eb = min(end_bevel, (u1 - u0) * 0.22)
    if eb > 1e-5:
        return _loft([ring_at(u0, shrink_end), ring_at(u0 + eb, 0.0), ring_at(u1 - eb, 0.0), ring_at(u1, shrink_end)])
    return _loft([ring_at(u0, 0.0), ring_at(u1, 0.0)])


def _hex_stud(center, normal, radius, height, sink):
    """Closed 6-sided machined chamfered clamping stud seated cleanly into its host rail or frame."""
    c = Vector(center)
    n = Vector(normal).normalized()
    u = n.orthogonal().normalized()
    w = n.cross(u).normalized()
    ang = [i * math.tau / 6.0 for i in range(6)]
    r_base = [tuple(c + (u * math.cos(a) + w * math.sin(a)) * radius - n * sink) for a in ang]
    r_mid = [tuple(c + (u * math.cos(a) + w * math.sin(a)) * radius + n * (height * 0.62)) for a in ang]
    r_top = [tuple(c + (u * math.cos(a) + w * math.sin(a)) * (radius * 0.64) + n * height) for a in ang]
    return _loft([r_base, r_mid, r_top])


def _clean_loop(pts, tol=1e-3):
    """Remove near-duplicate adjacent 2D loop vertices so annular collars never create degenerate faces."""
    out = []
    for q in pts:
        if not out or math.hypot(q[0] - out[-1][0], q[1] - out[-1][1]) > tol:
            out.append(q)
    if len(out) > 2 and math.hypot(out[0][0] - out[-1][0], out[0][1] - out[-1][1]) <= tol:
        out.pop()
    return out


def _loop_signed_area(pts):
    """Signed area of a closed 2D (y, z) polygon."""
    return 0.5 * sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(pts, pts[1:] + pts[:1]))


def _offset_loop_2d(pts, d, limit_fn=None, winding_outward=False):
    """Offset a closed 2D (y, z) loop outward by d along each vertex bisector (optional per-vertex clamp).

    When winding_outward=True, outward edge normals come from polygon winding rather than centroid sign,
    which preserves outward direction on concave cross-sections such as IM5's central canyon.
    """
    pts = _clean_loop(pts)
    n = len(pts)
    cy = sum(p[0] for p in pts) / n
    cz = sum(p[1] for p in pts) / n
    s_wind = 1.0 if _loop_signed_area(pts) > 0.0 else -1.0
    out = []
    for i in range(n):
        p0, p1, p2 = pts[i - 1], pts[i], pts[(i + 1) % n]
        nrm = []
        for a, b in ((p0, p1), (p1, p2)):
            ey, ez = b[0] - a[0], b[1] - a[1]
            L = math.hypot(ey, ez)
            if L < 1e-9:
                continue
            if winding_outward:
                ny, nz = s_wind * ez / L, -s_wind * ey / L
            else:
                ny, nz = ez / L, -ey / L
                if (ny * (p1[0] - cy) + nz * (p1[1] - cz)) < 0.0:
                    ny, nz = -ny, -nz
            nrm.append((ny, nz))
        if not nrm:
            nrm = [(0.0, 1.0)]
        my = sum(q[0] for q in nrm)
        mz = sum(q[1] for q in nrm)
        L = math.hypot(my, mz) or 1.0
        my, mz = my / L, mz / L
        cosh = max(0.35, my * nrm[0][0] + mz * nrm[0][1])
        di = min(d, limit_fn(p1[0], p1[1])) if limit_fn is not None else d
        out.append((p1[0] + my * di / cosh, p1[1] + mz * di / cosh))
    return out


# ---------------------------------------------------------------------------------------------------- clearance & stations
def _clear(x, bands, stops, half, band_clear=BAND_CLEAR):
    """True when a detail `half` wide at station x keeps off every band and every stop (x, radius)."""
    if any(abs(x - b) < band_clear + half for b in bands):
        return False
    return not any(abs(x - s) < r + half for s, r in stops)


def group_stations(x0, x1, bands, stops, per_group=1, pitch=0.6, phase=0.0, per_band=False, report=None):
    """The x stations of each window cluster, [[x, ...], ...] one list per group."""
    span = per_group * WINDOW['w'] + (per_group - 1) * GROUP_GAP + 2 * WINDOW['fr']
    cands = []
    x = x1 - pitch / 2 - phase
    while x > x0 + pitch / 2 - 1e-6:
        if _clear(x, bands, stops, span / 2):
            cands.append(x)
        x -= pitch
    if per_band:
        edges = sorted({x0, x1} | {b for b in bands if x0 < b < x1})
        picked = []
        for lo, hi in zip(edges, edges[1:]):
            inside = [c for c in cands if lo < c < hi]
            best = min(inside, key=lambda c: abs(c - (lo + hi) / 2)) if inside else None
            if report is not None:
                report.append((round(lo, 3), round(hi, 3), None if best is None else round(best, 3)))
            if best is not None:
                picked.append(best)
        cands = sorted(picked, reverse=True)
    out = []
    for x in cands:
        first = x + (per_group - 1) * (WINDOW['w'] + GROUP_GAP) / 2
        out.append([first - i * (WINDOW['w'] + GROUP_GAP) for i in range(per_group)])
    return out


def window_groups(K, HP, tag, groups, surface, pockets, inv='fs_windows', note='', dress=False, dress_kw=None):
    """Set the recessed viewport frame on the skin, record its blind pocket, and optionally emit architectural trim."""
    up = Vector((0, 0, 1))
    placed = []
    for g, xs in enumerate(groups):
        for i, x in enumerate(xs):
            p, nrm = surface(x)
            if p is None:
                continue
            fid = '%s%d%s' % (tag, g, 'abcdefgh'[i])
            K._surface_part(fid, HP.pocket_slit(**WINDOW), p, nrm, up, inv,
                            'recessed window cluster, three blue-white panes', 'slit', 'designed', note, aperture=0.5)
            pockets.append(HP.frame(p, up - nrm * up.dot(nrm), nrm))
            placed.append((fid, p, nrm))
            if dress:
                kw = dict(dress_kw or {})
                kw.setdefault('frame_u', WINDOW['fr'])
                kw.setdefault('frame_v', WINDOW['fr'])
                kw.setdefault('mullions', False)
                dress_window_cluster(K, 'H10_fs_trim_win_%s' % fid, p, nrm, up,
                                     WINDOW['w'], WINDOW['h'], frame_proud=WINDOW['depth'], **kw)
    return placed


def cut_window_pockets(HP, hull, pockets):
    """Cut the viewport seats after plating. One cutter per host leaves a closed shell and no cutter in the build."""
    if not pockets:
        return
    import bpy
    w, h = WINDOW['w'] * .5 + .002, WINDOW['h'] * .5 + .002
    verts, faces = HP._clean_box(-h, h, -w, w, -POCKET_DEPTH, .045)
    cut_verts, cut_faces = [], []
    for transform in pockets:
        offset = len(cut_verts)
        cut_verts.extend(transform @ Vector(v) for v in verts)
        cut_faces.extend(tuple(offset + i for i in f) for f in faces)
    mesh = bpy.data.meshes.new('viewport pocket tools')
    mesh.from_pydata(cut_verts, [], cut_faces)
    cutter = bpy.data.objects.new('viewport pocket tools', mesh)
    bpy.context.scene.collection.objects.link(cutter)
    boolean = hull.modifiers.new('blind viewport pockets', 'BOOLEAN')
    boolean.operation = 'DIFFERENCE'
    boolean.solver = 'EXACT'
    boolean.object = cutter
    bpy.context.view_layer.update()
    bpy.context.view_layer.objects.active = hull
    # Solidify comes first. Applying both keeps downstream stages on the same closed skin.
    for modifier in list(hull.modifiers):
        bpy.ops.object.modifier_apply(modifier=modifier.name)
    bpy.data.objects.remove(cutter, do_unlink=True)
    bpy.data.meshes.remove(mesh)


def seam_inlay(K, name, x0, x1, bands, stops, at, step=0.25):
    """Backwards-compatible helper: delegates to sculpted chamfer_rail so any Meridian sheet gets real 3D rail trim."""
    return chamfer_rail(K, name, x0, x1, bands, stops, at, step=step, w=0.095, h=0.038, inlay=True, saddles=True)


# ---------------------------------------------------------------------------------------------------- Pillar 1: chamfer bevel rails
def _split_runs(x0, x1, bands, stops, step, band_clear, min_run):
    """Partition [x0, x1] (fore x1 down to aft x0) into clean continuous x runs clear of bands and stops."""
    xs = []
    x = x1
    while x >= x0 - 1e-6:
        xs.append(x)
        x -= step
    if not xs or xs[-1] > x0 + 1e-6:
        xs.append(x0)
    runs, cur = [], []
    for x in xs:
        if _clear(x, bands, stops, 0.0, band_clear=band_clear):
            cur.append(x)
        elif cur:
            runs.append(cur)
            cur = []
    if cur:
        runs.append(cur)
    return [r for r in runs if len(r) >= 2 and (r[0] - r[-1]) >= min_run]


def _sweep_profile_curve(pts, nrms, profile_sn, *, cap_len=0.10):
    """Sweep a 2D (s_across, h_out) closed profile along a 3D curve with sculpted chamfered end-caps.

    profile_sn: list of (s, h, is_root) where is_root=True stays seated at its root elevation and
    is_root=False tapers smoothly toward the root baseline while preserving strictly positive outward
    thickness (so tapered end-caps never invert or self-intersect).
    """
    pts = [Vector(q) for q in pts]
    nrms = [Vector(n).normalized() for n in nrms]
    arc = [0.0]
    for a, b in zip(pts, pts[1:]):
        arc.append(arc[-1] + (b - a).length)
    total = arc[-1]
    if total < 1e-4:
        return [], []

    # Normalize profile_sn to consistent CCW winding in (s, h) so both +s and -s inlays orient outward.
    prof = list(profile_sn)
    mp = len(prof)
    area2 = sum(
        prof[i][0] * prof[(i + 1) % mp][1] - prof[(i + 1) % mp][0] * prof[i][1]
        for i in range(mp)
    )
    if area2 < 0.0:
        prof.reverse()

    roots = [(s_off, h_off) for s_off, h_off, is_root in prof if is_root]
    if roots:
        s_ctr = sum(q[0] for q in roots) / len(roots)
        h_root = max(q[1] for q in roots)
    else:
        s_ctr = sum(q[0] for q in prof) / mp
        h_root = min(q[1] for q in prof)

    def sample(s_val):
        s_val = max(0.0, min(total, s_val))
        for i in range(len(arc) - 1):
            if arc[i] <= s_val <= arc[i + 1]:
                d = arc[i + 1] - arc[i]
                t = (s_val - arc[i]) / d if d > 1e-9 else 0.0
                p = pts[i].lerp(pts[i + 1], t)
                n = nrms[i].lerp(nrms[i + 1], t).normalized()
                return p, n
        return pts[-1].copy(), nrms[-1].copy()

    cl = min(cap_len, total * 0.22)
    stations = [0.0]
    if cl > 0.015:
        stations.append(cl)
    for sv in arc[1:-1]:
        if cl + 0.01 < sv < total - cl - 0.01:
            stations.append(sv)
    if cl > 0.015:
        stations.append(total - cl)
    stations.append(total)

    s_pts, s_nrms = [], []
    for sv in stations:
        p, n = sample(sv)
        s_pts.append(p)
        s_nrms.append(n)

    rings = []
    m = len(s_pts)
    for idx in range(m):
        if idx == 0:
            tang = (s_pts[1] - s_pts[0]).normalized()
        elif idx == m - 1:
            tang = (s_pts[-1] - s_pts[-2]).normalized()
        else:
            tang = (s_pts[idx + 1] - s_pts[idx - 1]).normalized()
        n = s_nrms[idx]
        side = tang.cross(n)
        if side.length < 1e-6:
            side = n.orthogonal()
        side.normalize()
        is_end = (idx == 0 or idx == m - 1) and cl > 0.015
        ring = []
        for s_off, h_off, is_root in prof:
            if is_end and not is_root:
                s_use = s_ctr + (s_off - s_ctr) * 0.72
                if h_root < 0.0:
                    h_use = h_off * 0.30
                else:
                    h_use = h_root + (h_off - h_root) * 0.30
            else:
                s_use = s_off
                h_use = h_off
            ring.append(tuple(s_pts[idx] + side * s_use + n * h_use))
        rings.append(ring)
    return _loft(rings), (s_pts, s_nrms, stations, total, sample)


def chamfer_rail(K, name, x0, x1, bands, stops, at, *, step=0.26, w=0.145, h=0.052, sink=0.032,
                 inlay=True, saddles=True, saddle_pitch=1.25, band_clear=BAND_CLEAR, min_run=0.42,
                 cap_max=0.11, saddle_len=None, stud_r=None, saddle_min_len=0.50):
    """Sculpted multi-tier Meridian titanium-alloy chamfer bevel rail with machined end-caps and bolted saddles.

    Emits up to three closed watertight grp='hull' meshes:
      - <name>_trim_base   (hgunmetal): stepped foundation plinth, terminal anchor shoes, transverse C-saddles
      - <name>_trim_crown  (hbevel):    3-facet brushed-titanium beveled crown ridge + machined hex clamp studs
      - <name>_trim_inlay  (hinlay):    twin crisp anodized naval steel-blue shoulder fillet strips
    """
    runs = _split_runs(x0, x1, bands, stops, step, band_clear, min_run)
    base_parts, crown_parts, inlay_parts = [], [], []
    hw = w * 0.5

    # Tier 1: heavy stepped gunmetal plinth sunk deeply into the armor skin.
    base_prof = [
        (-hw, -sink, True),
        (hw, -sink, True),
        (hw, h * 0.24, False),
        (hw * 0.84, h * 0.48, False),
        (-hw * 0.84, h * 0.48, False),
        (-hw, h * 0.24, False),
    ]
    # Tier 2: brushed-titanium 3-facet sculpted bevel crown riding on the gunmetal plinth.
    crown_prof = [
        (-hw * 0.64, h * 0.30, True),
        (hw * 0.64, h * 0.30, True),
        (hw * 0.60, h * 0.74, False),
        (hw * 0.34, h, False),
        (-hw * 0.34, h, False),
        (-hw * 0.60, h * 0.74, False),
    ]
    # Tier 3: twin crisp anodized naval steel-blue chamfer fillet strips flanking the crown step.
    inlay_profs = [
        [
            (sgn * hw * 0.56, h * 0.34, True),
            (sgn * hw * 0.84, h * 0.34, True),
            (sgn * hw * 0.82, h * 0.54, False),
            (sgn * hw * 0.62, h * 0.68, False),
        ]
        for sgn in (1.0, -1.0)
    ]

    made = 0
    for run in runs:
        pts, nrms = [], []
        for x in run:
            p, nrm = at(x)
            if p is not None and nrm is not None:
                pts.append(Vector(p))
                nrms.append(Vector(nrm).normalized())
        if len(pts) < 2:
            continue

        cap_len = min(cap_max, (pts[0] - pts[-1]).length * 0.20)
        b_mesh, info = _sweep_profile_curve(pts, nrms, base_prof, cap_len=cap_len)
        c_mesh, _ = _sweep_profile_curve(pts, nrms, crown_prof, cap_len=cap_len * 1.15)
        if not b_mesh[1] or not c_mesh[1]:
            continue
        base_parts.append(b_mesh)
        crown_parts.append(c_mesh)
        if inlay:
            for ip in inlay_profs:
                im, _ = _sweep_profile_curve(pts, nrms, ip, cap_len=cap_len * 1.25)
                if im[1]:
                    inlay_parts.append(im)

        # Machined terminal anchor shoes + intermediate bolted transverse collar saddles.
        _, _, _, total, sample = info
        shoe_s = []
        if total >= saddle_min_len:
            shoe_s.extend([min(cap_len * 1.15, total * 0.16), max(total - cap_len * 1.15, total * 0.84)])
        if saddles and total >= saddle_pitch * 0.95:
            margin = max(cap_len * 1.8, saddle_min_len * 0.52)
            usable = total - 2.0 * margin
            if usable >= saddle_min_len * 0.70:
                n_sad = max(1, int(round(usable / saddle_pitch)))
                for k in range(n_sad):
                    shoe_s.append(margin + usable * (k + 0.5) / n_sad)

        for sv in shoe_s:
            p_c, n_c = sample(sv)
            ds = min(0.04, total * 0.15)
            p_a, _ = sample(max(0.0, sv - ds))
            p_b, _ = sample(min(total, sv + ds))
            tang = (p_b - p_a)
            if tang.length < 1e-6:
                continue
            p_f, u_f, v_f, n_f = _ortho_frame(p_c, tang, n_c)
            sad_l = min(0.088, max(0.055, w * 0.62)) if saddle_len is None else saddle_len
            sad_hw = hw * 1.16
            sad_h = h * 1.16
            sad_prof = [
                (-sad_hw, -sink),
                (sad_hw, -sink),
                (sad_hw, sad_h * 0.66),
                (sad_hw * 0.72, sad_h),
                (-sad_hw * 0.72, sad_h),
                (-sad_hw, sad_h * 0.66),
            ]
            base_parts.append(_sweep_profile_u(p_f, u_f, v_f, n_f, -sad_l * 0.5, sad_l * 0.5,
                                               sad_prof, end_bevel=sad_l * 0.16, shrink_end=0.14))
            # Twin machined titanium hex clamping studs on the saddle shoulders.
            sr = max(0.008, min(0.015, w * 0.10)) if stud_r is None else stud_r
            stud_h = max(0.004, h * 0.20)
            for sgn in (-1.0, 1.0):
                bp = p_f + v_f * (sgn * sad_hw * 0.44) + n_f * sad_h
                crown_parts.append(_hex_stud(bp, n_f, sr, stud_h, stud_h * 0.85))
        made += 1

    if base_parts:
        _make_hull_obj(K, '%s_trim_base' % name, *_join_meshes(base_parts), 'hgunmetal')
    if crown_parts:
        _make_hull_obj(K, '%s_trim_crown' % name, *_join_meshes(crown_parts), 'hbevel')
    if inlay_parts:
        _make_hull_obj(K, '%s_trim_inlay' % name, *_join_meshes(inlay_parts), 'hinlay')
    return made


# ---------------------------------------------------------------------------------------------------- Pillar 2: recessed 3D louver banks
def recessed_louver_bank(K, name, origin, fwd, normal, length, width, *, slats=8, depth=0.068,
                         sink=0.032, slat_deg=32.0, spine=True, scale=1.0):
    """Sculpted recessed 3D naval louver / radiator grille bank with angled beveled slats inside a dark well.

    Emits four closed watertight grp='hull' meshes:
      - <name>_trim_frame   (hgunmetal): splayed 4-wall armored coaming frame, bolted corner lugs, center spine
      - <name>_trim_well    (dark):      deep recessed shadow backing floor inside the well
      - <name>_trim_slats   (hbevel):    angled 3D chamfered metallic louver slats + titanium outer brows + studs
      - <name>_trim_inlay   (hinlay):    crisp anodized steel-blue end-cheek header inlays
    """
    p, u, v, n = _ortho_frame(origin, fwd, normal)
    hu, hv = length * 0.5, width * 0.5
    fu = min(0.068 * scale, max(0.036 * scale, length * 0.085))
    fv = min(0.056 * scale, max(0.032 * scale, width * 0.15))

    frame_parts, well_parts, slat_parts, inlay_parts = [], [], [], []

    # 1. Outer armored gunmetal coaming walls enclosing the genuine recessed cavity.
    # Fore (+u) and aft (-u) header walls.
    for su in (-1.0, 1.0):
        ua, ub = sorted((su * (hu - fu), su * hu))
        frame_parts.append(_frame_box(p, u, v, n, ua, ub, -hv, hv, -sink, depth,
                                      bev_u=fu * 0.24, bev_v=fv * 0.22))
    # Port (+v) and starboard (-v) side coaming walls.
    for sv in (-1.0, 1.0):
        va, vb = sorted((sv * (hv - fv), sv * hv))
        frame_parts.append(_frame_box(p, u, v, n, -(hu - fu * 0.6), hu - fu * 0.6, va, vb, -sink, depth,
                                      bev_u=fu * 0.16, bev_v=fv * 0.24))
    # Four corner bolted mounting flange ears.
    ear_u = fu * 0.65
    ear_v = fv * 0.55
    for su in (-1.0, 1.0):
        for sv in (-1.0, 1.0):
            eu0, eu1 = sorted((su * (hu - fu * 0.4), su * (hu + ear_u)))
            ev0, ev1 = sorted((sv * (hv - fv * 0.85), sv * (hv + ear_v * 0.25)))
            frame_parts.append(_frame_box(p, u, v, n, eu0, eu1, ev0, ev1, -sink, depth * 0.56,
                                          bev_u=ear_u * 0.22, bev_v=ear_v * 0.22))
            bp = p + u * (su * (hu + ear_u * 0.46)) + v * (sv * (hv - fv * 0.30)) + n * (depth * 0.56)
            slat_parts.append(_hex_stud(bp, n, min(0.015 * scale, fv * 0.26), depth * 0.22, depth * 0.18))

    # Central longitudinal structural rib dividing the louver throat.
    if spine and width >= 0.26 * scale:
        shw = min(0.020 * scale, width * 0.055)
        frame_parts.append(_frame_box(p, u, v, n, -(hu - fu * 0.65), hu - fu * 0.65, -shw, shw,
                                      0.008 * scale, depth * 0.94, bev_u=0.004 * scale, bev_v=shw * 0.35))
        # Titanium spine cap strip + twin tie studs.
        slat_parts.append(_frame_box(p, u, v, n, -(hu - fu * 0.85), hu - fu * 0.85, -shw * 0.65, shw * 0.65,
                                     depth * 0.84, depth * 1.04, bev_u=0.005 * scale, bev_v=shw * 0.28))

    # 2. Deep dark shadow cavity floor (buried solidly inside the coaming walls so zero daylight leaks).
    well_parts.append(_frame_box(p, u, v, n, -(hu - fu * 0.65), hu - fu * 0.65,
                                 -(hv - fv * 0.65), hv - fv * 0.65, -sink * 0.55, 0.012 * scale))

    # 3. Angled 3D beveled louver slats spanning cleanly wall-to-wall across the recessed well.
    inner_len = max(0.06 * scale, length - 2.0 * fu * 1.05)
    pitch = inner_len / max(1, slats)
    slat_t = min(0.018 * scale, pitch * 0.22)
    slat_h = depth * 0.78
    tilt = math.radians(slat_deg)
    du_tilt = slat_h * math.tan(tilt) * 0.55
    va_slat = -(hv - fv * 0.68)
    vb_slat = hv - fv * 0.68
    for i in range(slats):
        uc = -(inner_len * 0.5) + pitch * (i + 0.5)
        # 6-point angled chamfered blade profile in (u, n), swept along v from va_slat to vb_slat.
        z_bot = 0.008 * scale
        z_top = z_bot + slat_h
        prof_un = [
            (uc - du_tilt - slat_t * 0.55, z_bot),
            (uc - du_tilt + slat_t * 0.55, z_bot),
            (uc + du_tilt + slat_t * 0.55, z_top - slat_t * 0.35),
            (uc + du_tilt + slat_t * 0.18, z_top),
            (uc + du_tilt - slat_t * 0.35, z_top),
            (uc + du_tilt - slat_t * 0.55, z_top - slat_t * 0.28),
        ]
        # Build 2-ring loft along v (va_slat -> vb_slat).
        r0 = [tuple(p + u * du + v * va_slat + n * dz) for du, dz in prof_un]
        r1 = [tuple(p + u * du + v * vb_slat + n * dz) for du, dz in prof_un]
        slat_parts.append(_loft([r0, r1]))

    # 4. Brushed-titanium beveled outer brow rails crowning the long coaming walls.
    for sv in (-1.0, 1.0):
        va, vb = sorted((sv * (hv - fv * 0.82), sv * (hv - fv * 0.14)))
        slat_parts.append(_frame_box(p, u, v, n, -(hu - fu * 0.25), hu - fu * 0.25, va, vb,
                                     depth * 0.78, depth * 1.14, bev_u=fu * 0.22, bev_v=fv * 0.18))

    # 5. Crisp anodized naval steel-blue end-cheek inlays on fore/aft headers.
    for su in (-1.0, 1.0):
        ua, ub = sorted((su * (hu - fu * 0.84), su * (hu - fu * 0.22)))
        inlay_parts.append(_frame_box(p, u, v, n, ua, ub, -(hv - fv * 0.80), hv - fv * 0.80,
                                      depth * 0.82, depth * 1.08, bev_u=fu * 0.14, bev_v=fv * 0.18))

    _make_hull_obj(K, '%s_trim_frame' % name, *_join_meshes(frame_parts), 'hgunmetal')
    _make_hull_obj(K, '%s_trim_well' % name, *_join_meshes(well_parts), 'dark')
    _make_hull_obj(K, '%s_trim_slats' % name, *_join_meshes(slat_parts), 'hbevel')
    _make_hull_obj(K, '%s_trim_inlay' % name, *_join_meshes(inlay_parts), 'hinlay')


def _split_loop_chains(keep):
    """Split a circular boolean keep mask into contiguous index chains."""
    n = len(keep)
    if all(keep):
        return [list(range(n))]
    if not any(keep):
        return []
    start = next(i for i in range(n) if not keep[i])
    chains, cur = [], []
    for step_i in range(n):
        idx = (start + step_i) % n
        if keep[idx]:
            cur.append(idx)
        elif cur:
            chains.append(cur)
            cur = []
    if cur:
        chains.append(cur)
    return chains


# ---------------------------------------------------------------------------------------------------- Pillar 3a: stepped collar bands
def stepped_collar_band(K, name, x, loop, *, clamp_indices=(), crown_out=0.106, base_in=0.052, limit_fn=None,
                        skip_fn=None, strap=(0.044, 0.118), lip=(0.030, 0.048), bevel_x=0.014,
                        clamp_x=0.144, clamp_w=0.115, clamp_out=0.024, clamp_in=0.010,
                        stud_r=0.018, stud_h=0.015, winding_outward=False):
    """Wrap an existing hull module band with twin stepped titanium crown straps, anodized seam lips, and split clamps.

    Corner locking clamps are split into paired fore and aft bolted clamp lugs cleanly parted at the nominal
    module break plane x so no clamp island ever spans across a transverse hull break seam.
    """
    clean = _clean_loop(loop)
    if len(clean) < 4:
        return
    lp_in = _offset_loop_2d(clean, base_in, limit_fn=limit_fn, winding_outward=winding_outward)
    lp_mid = _offset_loop_2d(clean, base_in + (crown_out - base_in) * 0.62,
                             limit_fn=limit_fn, winding_outward=winding_outward)
    lp_top = _offset_loop_2d(clean, crown_out, limit_fn=limit_fn, winding_outward=winding_outward)
    lp_lip_top = _offset_loop_2d(clean, base_in + (crown_out - base_in) * 0.76,
                                 limit_fn=limit_fn, winding_outward=winding_outward)

    crown_parts, inlay_parts, clamp_parts = [], [], []
    bx = min(bevel_x, (strap[1] - strap[0]) * 0.32)
    lip_bev = min(0.003, (lip[1] - lip[0]) * 0.28)
    n = len(clean)
    chains = None
    if skip_fn is not None:
        keep = [not skip_fn(clean[i][0], clean[i][1]) for i in range(n)]
        chains = _split_loop_chains(keep)

    # Twin stepped brushed-titanium beveled crown straps riding on the fore and aft halves of the band.
    for sgn in (1.0, -1.0):
        xa = x + sgn * strap[0]
        xb = x + sgn * strap[1]
        x_lo, x_hi = min(xa, xb), max(xa, xb)
        la = x + sgn * lip[0]
        lb = x + sgn * lip[1]
        xl0, xl1 = min(la, lb), max(la, lb)

        if chains is None:
            rings = []
            for (yi, zi), (ym, zm), (yt, zt) in zip(lp_in, lp_mid, lp_top):
                rings.append([
                    (x_lo, yi, zi),
                    (x_hi, yi, zi),
                    (x_hi, ym, zm),
                    (x_hi - bx, yt, zt),
                    (x_lo + bx, yt, zt),
                    (x_lo, ym, zm),
                ])
            crown_parts.append(_torus_loft(rings))
            lip_rings = []
            for (yi, zi), (yl, zl) in zip(lp_in, lp_lip_top):
                lip_rings.append([
                    (xl0, yi, zi),
                    (xl1, yi, zi),
                    (xl1 - lip_bev, yl, zl),
                    (xl0 + lip_bev, yl, zl),
                ])
            inlay_parts.append(_torus_loft(lip_rings))
        else:
            for ch in chains:
                if len(ch) < 2:
                    continue
                rings = [[
                    (x_lo, lp_in[i][0], lp_in[i][1]),
                    (x_hi, lp_in[i][0], lp_in[i][1]),
                    (x_hi, lp_mid[i][0], lp_mid[i][1]),
                    (x_hi - bx, lp_top[i][0], lp_top[i][1]),
                    (x_lo + bx, lp_top[i][0], lp_top[i][1]),
                    (x_lo, lp_mid[i][0], lp_mid[i][1]),
                ] for i in ch]
                crown_parts.append(_loft(rings))
                lip_rings = [[
                    (xl0, lp_in[i][0], lp_in[i][1]),
                    (xl1, lp_in[i][0], lp_in[i][1]),
                    (xl1 - lip_bev, lp_lip_top[i][0], lp_lip_top[i][1]),
                    (xl0 + lip_bev, lp_lip_top[i][0], lp_lip_top[i][1]),
                ] for i in ch]
                inlay_parts.append(_loft(lip_rings))

    # Paired fore/aft bolted gunmetal locking clamp lugs (cleanly parted at x so zero clamp crosses break seams).
    cy = sum(q[0] for q in clean) / n
    cz = sum(q[1] for q in clean) / n
    s_wind = 1.0 if _loop_signed_area(clean) > 0.0 else -1.0
    clamp_gap = max(lip[0] * 0.85, 0.016)
    clamp_hi = max(clamp_x, clamp_gap + 0.024)
    lug_len = clamp_hi - clamp_gap
    for idx in clamp_indices:
        i = idx % n
        p0 = clean[i]
        if skip_fn is not None and skip_fn(p0[0], p0[1]):
            continue
        p_prev = clean[(i - 1) % n]
        p_next = clean[(i + 1) % n]
        ey, ez = p_next[0] - p_prev[0], p_next[1] - p_prev[1]
        L = math.hypot(ey, ez) or 1.0
        if winding_outward:
            ny, nz = s_wind * ez / L, -s_wind * ey / L
        else:
            ny, nz = ez / L, -ey / L
            if ny * (p0[0] - cy) + nz * (p0[1] - cz) < 0.0:
                ny, nz = -ny, -nz
        origin = Vector((x, p0[0], p0[1]))
        n_vec = Vector((0.0, ny, nz)).normalized()
        p_f, u_f, v_f, n_f = _ortho_frame(origin, (1.0, 0.0, 0.0), n_vec)
        z_top = crown_out + clamp_out
        for sgn in (-1.0, 1.0):
            ua, ub = sorted((sgn * clamp_gap, sgn * clamp_hi))
            clamp_parts.append(_frame_box(p_f, u_f, v_f, n_f, ua, ub, -clamp_w, clamp_w,
                                          clamp_in, z_top, bev_u=lug_len * 0.20, bev_v=clamp_w * 0.191))
            su = 0.5 * (ua + ub)
            bp = p_f + u_f * su + n_f * z_top
            crown_parts.append(_hex_stud(bp, n_f, stud_r, stud_h, stud_h * 0.93))

    if crown_parts:
        _make_hull_obj(K, '%s_trim_crown' % name, *_join_meshes(crown_parts), 'hbevel')
    if inlay_parts:
        _make_hull_obj(K, '%s_trim_inlay' % name, *_join_meshes(inlay_parts), 'hinlay')
    if clamp_parts:
        _make_hull_obj(K, '%s_trim_clamps' % name, *_join_meshes(clamp_parts), 'hgunmetal')


def shoulder_collar(K, name, x0, x1, loop_a, loop_b, *, skip_fn=None, base_out=0.048, crown_out=0.072, sink=-0.028,
                    winding_outward=False):
    """Stepped machined structural shoulder collar between x0 and x1 (for prow and stern rail shoulders).

    When skip_fn(y, z) is provided, segments where skip_fn is True are omitted cleanly (e.g. around the open
    bow ion trench roof window) and each surviving arc becomes a closed watertight chamfered bar.
    """
    la = _clean_loop(loop_a)
    lb = _clean_loop(loop_b)
    if len(la) != len(lb) or len(la) < 4:
        return
    if x0 > x1:
        x0, x1, la, lb = x1, x0, lb, la
    x_lo, x_hi = x0, x1
    dx = x_hi - x_lo
    if dx < 1e-5:
        return

    base_parts, crown_parts, inlay_parts = [], [], []
    n = len(la)
    inlay_out = crown_out + max(0.004, (crown_out - base_out) * 0.34)
    oa_in = _offset_loop_2d(la, sink, winding_outward=winding_outward)
    oa_b = _offset_loop_2d(la, base_out, winding_outward=winding_outward)
    oa_c = _offset_loop_2d(la, crown_out, winding_outward=winding_outward)
    oa_i = _offset_loop_2d(la, inlay_out, winding_outward=winding_outward)
    ob_in = _offset_loop_2d(lb, sink, winding_outward=winding_outward)
    ob_b = _offset_loop_2d(lb, base_out, winding_outward=winding_outward)
    ob_c = _offset_loop_2d(lb, crown_out, winding_outward=winding_outward)
    ob_i = _offset_loop_2d(lb, inlay_out, winding_outward=winding_outward)

    def _lerp_lp(a, b, t):
        return [(p[0] + (q[0] - p[0]) * t, p[1] + (q[1] - p[1]) * t) for p, q in zip(a, b)]

    t_m0, t_m1 = 0.22, 0.78
    xm0 = x_lo + dx * t_m0
    xm1 = x_lo + dx * t_m1
    c_bev = min(0.012, (xm1 - xm0) * 0.24)
    p_bev = min(0.010, (xm1 - xm0) * 0.24)
    t_c0 = (xm0 + c_bev - x_lo) / dx
    t_c1 = (xm1 - c_bev - x_lo) / dx
    t_p0 = (xm0 + p_bev - x_lo) / dx
    t_p1 = (xm1 - p_bev - x_lo) / dx

    t_i0, t_i1 = 0.38, 0.62
    xi0 = x_lo + dx * t_i0
    xi1 = x_lo + dx * t_i1
    i_bev = min(0.004, (xi1 - xi0) * 0.22)
    t_ib0 = (xi0 + i_bev - x_lo) / dx
    t_ib1 = (xi1 - i_bev - x_lo) / dx

    # Interpolate each intermediate ring cleanly along the hull taper so narrow tapered rings stay untwisted.
    # Embed the hidden edges of each tier in its support. Coplanar faces alone
    # can lose contact after triangulation, especially on the open hoop arcs.
    seat_a, seat_b = _lerp_lp(oa_b, oa_in, 0.08), _lerp_lp(ob_b, ob_in, 0.08)
    lb_m0, lb_m1 = _lerp_lp(seat_a, seat_b, t_m0), _lerp_lp(seat_a, seat_b, t_m1)
    lc_c0, lc_c1 = _lerp_lp(oa_c, ob_c, t_c0), _lerp_lp(oa_c, ob_c, t_c1)
    lc_p0, lc_p1 = _lerp_lp(oa_c, ob_c, t_p0), _lerp_lp(oa_c, ob_c, t_p1)
    seat_a, seat_b = _lerp_lp(oa_c, oa_b, 0.12), _lerp_lp(ob_c, ob_b, 0.12)
    lc_i0, lc_i1 = _lerp_lp(seat_a, seat_b, t_i0), _lerp_lp(seat_a, seat_b, t_i1)
    li_0, li_1 = _lerp_lp(oa_i, ob_i, t_ib0), _lerp_lp(oa_i, ob_i, t_ib1)

    if skip_fn is None:
        # Full closed annular shoulder collar.
        b_rings, c_rings, i_rings = [], [], []
        for idx in range(n):
            b_rings.append([
                (x_lo, oa_in[idx][0], oa_in[idx][1]),
                (x_hi, ob_in[idx][0], ob_in[idx][1]),
                (x_hi, ob_b[idx][0], ob_b[idx][1]),
                (x_lo, oa_b[idx][0], oa_b[idx][1]),
            ])
            c_rings.append([
                (xm0, lb_m0[idx][0], lb_m0[idx][1]),
                (xm1, lb_m1[idx][0], lb_m1[idx][1]),
                (xm1 - c_bev, lc_c1[idx][0], lc_c1[idx][1]),
                (xm0 + c_bev, lc_c0[idx][0], lc_c0[idx][1]),
            ])
            i_rings.append([
                (xi0, lc_i0[idx][0], lc_i0[idx][1]),
                (xi1, lc_i1[idx][0], lc_i1[idx][1]),
                (xi1 - i_bev, li_1[idx][0], li_1[idx][1]),
                (xi0 + i_bev, li_0[idx][0], li_0[idx][1]),
            ])
        base_parts.append(_torus_loft(b_rings))
        crown_parts.append(_torus_loft(c_rings))
        inlay_parts.append(_torus_loft(i_rings))
    else:
        # Partial open-ended arcs with clean closed end-caps skipping e.g. bow roof window.
        keep = [not skip_fn(0.5 * (la[i][0] + lb[i][0]), 0.5 * (la[i][1] + lb[i][1])) for i in range(n)]
        chains = _split_loop_chains(keep)
        for ch in chains:
            if len(ch) < 2:
                continue
            b_rings = [[
                (x_lo, oa_in[i][0], oa_in[i][1]),
                (x_hi, ob_in[i][0], ob_in[i][1]),
                (x_hi, ob_b[i][0], ob_b[i][1]),
                (x_lo, oa_b[i][0], oa_b[i][1]),
            ] for i in ch]
            c_rings = [[
                (xm0, lb_m0[i][0], lb_m0[i][1]),
                (xm1, lb_m1[i][0], lb_m1[i][1]),
                (xm1 - p_bev, lc_p1[i][0], lc_p1[i][1]),
                (xm0 + p_bev, lc_p0[i][0], lc_p0[i][1]),
            ] for i in ch]
            base_parts.append(_loft(b_rings))
            crown_parts.append(_loft(c_rings))

    if base_parts:
        _make_hull_obj(K, '%s_trim_base' % name, *_join_meshes(base_parts), 'hgunmetal')
    if crown_parts:
        _make_hull_obj(K, '%s_trim_crown' % name, *_join_meshes(crown_parts), 'hbevel')
    if inlay_parts:
        _make_hull_obj(K, '%s_trim_inlay' % name, *_join_meshes(inlay_parts), 'hinlay')


# ---------------------------------------------------------------------------------------------------- Pillar 3b: armor-plate frames
def armor_plate_frame(K, name, origin, fwd, normal, length, width, *, border=0.075, height=0.044,
                      sink=0.028, registry_bars=False, scale=1.0):
    """Raised beveled rectilinear armor-plate frame (for command deck perimeter or hull registry plates).

    When registry_bars=False: hollow perimeter frame leaving interior deck/fittings clear.
    When registry_bars=True:  recessed dark bed with precision machined titanium naval hull-registry index bars.
    """
    p, u, v, n = _ortho_frame(origin, fwd, normal)
    hu, hv = length * 0.5, width * 0.5
    bu = min(border, length * 0.16)
    bv = min(border, width * 0.22)

    base_parts, crown_parts, inlay_parts, dark_parts = [], [], [], []
    # Four heavy chamfered gunmetal perimeter rails + brushed-titanium upper bevel caps.
    for su in (-1.0, 1.0):
        ua, ub = sorted((su * (hu - bu), su * hu))
        base_parts.append(_frame_box(p, u, v, n, ua, ub, -hv, hv, -sink, height * 0.72,
                                     bev_u=bu * 0.22, bev_v=bv * 0.20))
        crown_parts.append(_frame_box(p, u, v, n, ua + bu * 0.14, ub - bu * 0.14, -(hv - bv * 0.18), hv - bv * 0.18,
                                      height * 0.58, height, bev_u=bu * 0.20, bev_v=bv * 0.18))
    for sv in (-1.0, 1.0):
        va, vb = sorted((sv * (hv - bv), sv * hv))
        base_parts.append(_frame_box(p, u, v, n, -(hu - bu * 0.72), hu - bu * 0.72, va, vb, -sink, height * 0.72,
                                     bev_u=bu * 0.15, bev_v=bv * 0.22))
        crown_parts.append(_frame_box(p, u, v, n, -(hu - bu * 0.85), hu - bu * 0.85, va + bv * 0.14, vb - bv * 0.14,
                                      height * 0.58, height, bev_u=bu * 0.15, bev_v=bv * 0.20))
        # Crisp anodized steel-blue side index bar along the outer perimeter shoulder.
        ia, ib = sorted((sv * (hv - bv * 0.94), sv * (hv - bv * 0.62)))
        inlay_parts.append(_frame_box(p, u, v, n, -(hu - bu * 1.35), hu - bu * 1.35, ia, ib,
                                      height * 0.64, height * 0.92, bev_u=0.008 * scale, bev_v=bv * 0.08))

    # Four bolted corner locking blocks.
    for su in (-1.0, 1.0):
        for sv in (-1.0, 1.0):
            ca0, ca1 = sorted((su * (hu - bu * 1.15), su * (hu + bu * 0.18)))
            cb0, cb1 = sorted((sv * (hv - bv * 1.15), sv * (hv + bv * 0.18)))
            base_parts.append(_frame_box(p, u, v, n, ca0, ca1, cb0, cb1, -sink, height * 0.88,
                                         bev_u=bu * 0.22, bev_v=bv * 0.22))
            bp = p + u * (su * (hu - bu * 0.48)) + v * (sv * (hv - bv * 0.48)) + n * (height * 0.88)
            crown_parts.append(_hex_stud(bp, n, min(0.015 * scale, bu * 0.24), height * 0.30, height * 0.25))

    if registry_bars:
        # Recessed dark naval registry bed + crisp machined titanium institutional index bars.
        dark_parts.append(_frame_box(p, u, v, n, -(hu - bu * 0.80), hu - bu * 0.80,
                                     -(hv - bv * 0.80), hv - bv * 0.80, -sink * 0.4, height * 0.24))
        inner_u = hu - bu * 1.35
        inner_v = hv - bv * 1.35
        if inner_u > 0.04 * scale and inner_v > 0.025 * scale:
            # Two crisp longitudinal titanium registry bars + three transverse index ticks.
            bar_v = inner_v * 0.22
            for sv in (-0.42, 0.42):
                crown_parts.append(_frame_box(p, u, v, n, -inner_u * 0.85, inner_u * 0.30,
                                              sv * inner_v - bar_v, sv * inner_v + bar_v,
                                              height * 0.18, height * 0.78, bev_u=0.008 * scale, bev_v=bar_v * 0.30))
            tick_hu = min(0.018 * scale, inner_u * 0.07)
            for k in range(3):
                uk = inner_u * (0.45 + 0.20 * k)
                inlay_parts.append(_frame_box(p, u, v, n, uk - tick_hu, uk + tick_hu, -inner_v * 0.78, inner_v * 0.78,
                                              height * 0.18, height * 0.72, bev_u=tick_hu * 0.22, bev_v=0.008 * scale))

    _make_hull_obj(K, '%s_trim_base' % name, *_join_meshes(base_parts), 'hgunmetal')
    _make_hull_obj(K, '%s_trim_crown' % name, *_join_meshes(crown_parts), 'hbevel')
    if inlay_parts:
        _make_hull_obj(K, '%s_trim_inlay' % name, *_join_meshes(inlay_parts), 'hinlay')
    if dark_parts:
        _make_hull_obj(K, '%s_trim_bed' % name, *_join_meshes(dark_parts), 'dark')


# ---------------------------------------------------------------------------------------------------- Pillar 3c: Meridian insignia crest
def meridian_insignia_crest(K, name, cx, cy, deck_z_fn, *, half_x=0.42, half_y=0.84, scale=1.0):
    """Sculpted geometric Meridian Directorate naval insignia plate/bar crest on the dorsal foredeck.

    Strictly rectilinear institutional naval geometry (zero sun disc, zero organic curves, zero gold):
      - Octagonal chamfered dark-gunmetal armored foundation plinth + 4 bolted corner clamping lugs
      - Deep recessed dark shadow bed
      - Anodized naval steel-blue stepped perimeter bezel with fore/aft keystone alignment notches
      - Sculpted brushed-titanium central meridian spine bar + 3 symmetric graduated transverse rank bars
        + 4 rectilinear corner register [ ] brackets + precision machined hex clamping studs
      - Twin cool blue-white hairline alignment ticks set into the spine crown
    """
    hx = half_x * scale
    hy = half_y * scale
    ch = min(hx, hy) * 0.28

    def pt(dx, dy, z_rel):
        x, y = cx + dx, cy + dy
        return (x, y, deck_z_fn(x, y) + z_rel * scale)

    def deck_normal():
        dx_s = 0.20 * scale
        z_f = deck_z_fn(cx + dx_s, cy)
        z_a = deck_z_fn(cx - dx_s, cy)
        return Vector((-(z_f - z_a) / (2.0 * dx_s), 0.0, 1.0)).normalized()

    n_deck = deck_normal()

    def oct_ring(ax, ay, c, z_rel):
        c = min(c, ax * 0.7, ay * 0.7)
        return [
            pt(ax, ay - c, z_rel), pt(ax - c, ay, z_rel),
            pt(-ax + c, ay, z_rel), pt(-ax, ay - c, z_rel),
            pt(-ax, -ay + c, z_rel), pt(-ax + c, -ay, z_rel),
            pt(ax - c, -ay, z_rel), pt(ax, -ay + c, z_rel),
        ]

    def rect_slab(x0, x1, y0, y1, z0, z1, *, bev=0.0):
        bx = min(bev, (x1 - x0) * 0.34)
        by = min(bev, (y1 - y0) * 0.34)
        r0 = [pt(x0, y0, z0), pt(x1, y0, z0), pt(x1, y1, z0), pt(x0, y1, z0)]
        if bx > 1e-4 or by > 1e-4:
            zm = z0 + (z1 - z0) * 0.64
            r1 = [pt(x0, y0, zm), pt(x1, y0, zm), pt(x1, y1, zm), pt(x0, y1, zm)]
            r2 = [pt(x0 + bx, y0 + by, z1), pt(x1 - bx, y0 + by, z1),
                  pt(x1 - bx, y1 - by, z1), pt(x0 + bx, y1 - by, z1)]
            return _loft([r0, r1, r2])
        r1 = [pt(x0, y0, z1), pt(x1, y0, z1), pt(x1, y1, z1), pt(x0, y1, z1)]
        return _loft([r0, r1])

    gunmetal_parts, bed_parts, inlay_parts, bevel_parts, light_parts = [], [], [], [], []

    # 1. Stepped octagonal dark-gunmetal foundation plinth sunk cleanly into the foredeck + 4 corner clamping lugs.
    gunmetal_parts.append(_loft([
        oct_ring(hx * 1.04, hy * 1.03, ch * 1.06, -0.036),
        oct_ring(hx * 1.04, hy * 1.03, ch * 1.06, 0.018),
        oct_ring(hx * 0.96, hy * 0.97, ch * 0.96, 0.036),
    ]))
    # Four outboard rectilinear clamping lugs locking the crest plate to the foredeck armor.
    for sx in (-1.0, 1.0):
        for sy in (-1.0, 1.0):
            lx0, lx1 = sorted((sx * hx * 0.56, sx * hx * 0.92))
            ly0, ly1 = sorted((sy * hy * 0.72, sy * hy * 1.06))
            gunmetal_parts.append(rect_slab(lx0, lx1, ly0, ly1, -0.032, 0.044, bev=0.012 * scale))
            bp = Vector(pt(sx * hx * 0.74, sy * hy * 0.92, 0.044))
            bevel_parts.append(_hex_stud(bp, n_deck, 0.016 * scale, 0.014 * scale, 0.012 * scale))

    # 2. Deep recessed dark shadow bed inside the armor frame.
    bed_parts.append(_loft([
        oct_ring(hx * 0.84, hy * 0.88, ch * 0.76, 0.008),
        oct_ring(hx * 0.84, hy * 0.88, ch * 0.76, 0.022),
    ]))

    # 3. Crisp anodized naval steel-blue stepped inner perimeter bezel (4 framing rails + fore/aft keystones).
    bz_t = 0.046 * scale
    for sx in (-1.0, 1.0):
        xa, xb = sorted((sx * (hx * 0.86 - bz_t), sx * hx * 0.88))
        inlay_parts.append(rect_slab(xa, xb, -hy * 0.76, hy * 0.76, 0.016, 0.052, bev=0.009 * scale))
    for sy in (-1.0, 1.0):
        ya, yb = sorted((sy * (hy * 0.90 - bz_t), sy * hy * 0.92))
        inlay_parts.append(rect_slab(-hx * 0.68, hx * 0.68, ya, yb, 0.016, 0.052, bev=0.009 * scale))
    # Fore & aft interlocking trapezoidal keystone cleats along the centerline.
    for sx in (-1.0, 1.0):
        ka, kb = sorted((sx * hx * 0.76, sx * hx * 1.02))
        gunmetal_parts.append(rect_slab(ka, kb, -0.14 * scale, 0.14 * scale, -0.025, 0.058, bev=0.014 * scale))
        bevel_parts.append(rect_slab(ka + 0.014 * scale, kb - 0.014 * scale, -0.09 * scale, 0.09 * scale,
                                     0.046, 0.072, bev=0.010 * scale))

    # 4. Bold sculpted brushed-titanium Meridian Tri-Bar Institutional Crest inside the dark bed.
    # Central longitudinal meridian axis spine (crisp 3-facet beveled titanium crown).
    spine_hw = 0.062 * scale
    bevel_parts.append(rect_slab(-hx * 0.68, hx * 0.70, -spine_hw, spine_hw, 0.018, 0.092, bev=0.020 * scale))
    # Inner anodized steel-blue channel rib embedded along the spine centerline.
    inlay_parts.append(rect_slab(-hx * 0.46, hx * 0.48, -0.022 * scale, 0.022 * scale, 0.080, 0.100, bev=0.006 * scale))

    # Three symmetric pairs of graduated transverse institutional meridian bars (longest fore, stepped mid, aft).
    bar_spec = (
        (hx * 0.36, 0.056 * scale, 0.11 * scale, hy * 0.76, 0.084),
        (0.0,       0.062 * scale, 0.11 * scale, hy * 0.65, 0.088),
        (-hx * 0.36, 0.056 * scale, 0.11 * scale, hy * 0.52, 0.078),
    )
    for bx, b_hx, y_in, y_out, z_top in bar_spec:
        for sy in (-1.0, 1.0):
            ya, yb = sorted((sy * y_in, sy * y_out))
            # Dark gunmetal seat under each bar + crisp brushed-titanium beveled bar crown.
            gunmetal_parts.append(rect_slab(bx - b_hx * 1.18, bx + b_hx * 1.18, ya, yb,
                                            0.014, z_top * 0.52, bev=0.008 * scale))
            bevel_parts.append(rect_slab(bx - b_hx, bx + b_hx, ya + 0.010 * scale, yb - 0.010 * scale,
                                         0.024, z_top, bev=0.016 * scale))
            # Outer machined clamping stud at the tip of the middle bar.
            if abs(bx) < 1e-4:
                bp = Vector(pt(0.0, sy * (y_out + 0.055 * scale), 0.052))
                bevel_parts.append(_hex_stud(bp, n_deck, 0.015 * scale, 0.015 * scale, 0.024 * scale))

    # Four rectilinear outer [ ] corner register brackets inside the shadow bed.
    for sx in (-1.0, 1.0):
        for sy in (-1.0, 1.0):
            xa, xb = sorted((sx * hx * 0.52, sx * hx * 0.69))
            ya, yb = sorted((sy * hy * 0.64, sy * hy * 0.79))
            bevel_parts.append(rect_slab(xa, xb, ya, yb, 0.016, 0.072, bev=0.010 * scale))

    # 5. Seat both ticks across the 0.092 spine crown, just below the central rib's 0.100 top.
    for sx in (-1.0, 1.0):
        xa, xb = sorted((sx * hx * 0.56, sx * hx * 0.64))
        light_parts.append(rect_slab(xa, xb, -0.036 * scale, 0.036 * scale, 0.084, 0.098))

    _make_hull_obj(K, '%s_trim_plinth' % name, *_join_meshes(gunmetal_parts), 'hgunmetal')
    _make_hull_obj(K, '%s_trim_bed' % name, *_join_meshes(bed_parts), 'dark')
    _make_hull_obj(K, '%s_trim_inlay' % name, *_join_meshes(inlay_parts), 'hinlay')
    _make_hull_obj(K, '%s_trim_bars' % name, *_join_meshes(bevel_parts), 'hbevel')
    _make_hull_obj(K, '%s_trim_ticks' % name, *_join_meshes(light_parts), 'hwin')


# ---------------------------------------------------------------------------------------------------- Pillar 4: architectural window surrounds
def dress_window_cluster(K, name, origin, normal, up, w, h, *, frame_proud=0.010, sink=0.030,
                         lintel_ext=0.095, mullions=True, scale=1.0, frame_u=0.0, frame_v=0.0,
                         ru=None, rv=None, ears=True):
    """Wrap a recessed blue-white viewport in integrated naval architecture (zero aperture, mount, or EXIT overlap).

    Built strictly outside [-(w/2 + frame_v + pad), +(w/2 + frame_v + pad)] x
    [-(h/2 + frame_u + pad), +(h/2 + frame_u + pad)] so it never intersects the viewport's glass or mount frame
    and leaves the forward optical EXIT ray 100% open.
      - <name>_base    (hgunmetal): splayed armored embrasure collar, bolted corner ears, mullions, corbels
      - <name>_brow    (hbevel):    cantilevered machined titanium overhanging brow hood + corner hex studs
      - <name>_lintel  (hinlay):    stepped anodized steel-blue sill bolster + fore/aft bay-lintel bars
    """
    p, u, v, n = _ortho_frame(origin, up, normal)
    # Note: here u is UP along the flank, v is ALONG the hull (matching pocket_slit's local frame).
    pad = 0.005 * scale
    a = h * 0.5 + frame_u
    b = w * 0.5 + frame_v
    ru = max(0.030 * scale, h * 0.44) if ru is None else ru
    rv = max(0.036 * scale, h * 0.52) if rv is None else rv
    z_f = frame_proud + 0.026 * scale

    base_parts, brow_parts, lintel_parts = [], [], []

    # 1. Heavy splayed gunmetal embrasure collar walls surrounding the viewport aperture & mount frame.
    # Top (+u) and bottom (-u) embrasure walls.
    base_parts.append(_frame_box(p, u, v, n, a + pad, a + pad + ru, -(b + pad + rv), b + pad + rv, -sink, z_f,
                                 bev_u=ru * 0.20, bev_v=rv * 0.18))
    base_parts.append(_frame_box(p, u, v, n, -(a + pad + ru), -(a + pad), -(b + pad + rv), b + pad + rv, -sink, z_f * 0.94,
                                 bev_u=ru * 0.20, bev_v=rv * 0.18))
    # Fore (+v) and aft (-v) jamb cheeks.
    for sv in (-1.0, 1.0):
        va, vb = sorted((sv * (b + pad), sv * (b + pad + rv)))
        base_parts.append(_frame_box(p, u, v, n, -(a + pad + ru * 0.85), a + pad + ru * 0.85, va, vb, -sink, z_f * 0.96,
                                     bev_u=ru * 0.14, bev_v=rv * 0.20))

    # Four bolted corner mounting flange ears (optional on tightly spaced window banks).
    if ears:
        ear_v = rv * 0.62
        for su in (-1.0, 1.0):
            for sv in (-1.0, 1.0):
                eu0, eu1 = sorted((su * (a + pad + ru * 0.35), su * (a + pad + ru * 1.15)))
                ev0, ev1 = sorted((sv * (b + pad + rv * 0.70), sv * (b + pad + rv + ear_v)))
                base_parts.append(_frame_box(p, u, v, n, eu0, eu1, ev0, ev1, -sink, z_f * 0.58,
                                             bev_u=ru * 0.16, bev_v=ear_v * 0.22))
                bp = p + u * (su * (a + pad + ru * 0.78)) + v * (sv * (b + pad + rv + ear_v * 0.45)) + n * (z_f * 0.58)
                brow_parts.append(_hex_stud(bp, n, min(0.0085 * scale, ru * 0.24), 0.0075 * scale, 0.006 * scale))

    # 2. Cantilevered brushed-titanium beveled upper brow hood casting a crisp shadow shelf over the panes.
    brow_prof = [
        (a + pad + ru * 0.14, z_f * 0.45),
        (a + pad + ru * 1.14, z_f * 0.45),
        (a + pad + ru * 1.08, z_f + 0.016 * scale),
        (a + pad + ru * 0.62, z_f + 0.034 * scale),
        (a + pad + ru * 0.08, z_f + 0.028 * scale),
        (a + pad + ru * 0.08, z_f + 0.014 * scale),
    ]
    # Sweep along v (along hull) from -(b + pad + rv*1.12) to +(b + pad + rv*1.12): swap u/v roles via _sweep_profile_u.
    brow_ext = b + pad + rv * (1.12 if ears else 1.02)
    brow_parts.append(_sweep_profile_u(p, v, -u, n, -brow_ext, brow_ext,
                                       [(-du, dz) for du, dz in brow_prof], end_bevel=rv * 0.26, shrink_end=0.20))

    # 3. Stepped anodized naval steel-blue lower sill bolster + twin underside structural corbel ribs.
    sill_prof = [
        (-(a + pad + ru * 1.10), z_f * 0.42),
        (-(a + pad + ru * 0.10), z_f * 0.42),
        (-(a + pad + ru * 0.06), z_f + 0.012 * scale),
        (-(a + pad + ru * 0.46), z_f + 0.018 * scale),
        (-(a + pad + ru * 0.96), z_f + 0.012 * scale),
    ]
    sill_ext = b + pad + rv * (1.06 if ears else 1.00)
    lintel_parts.append(_sweep_profile_u(p, v, -u, n, -sill_ext, sill_ext,
                                         [(-du, dz) for du, dz in sill_prof], end_bevel=rv * 0.22, shrink_end=0.18))
    corb_w = min(0.018 * scale, w * 0.07)
    for cv in (-b * 0.56, b * 0.56):
        base_parts.append(_frame_box(p, u, v, n, -(a + pad + ru * 1.38), -(a + pad + ru * 0.65), cv - corb_w, cv + corb_w,
                                     -sink, z_f * 0.78, bev_u=ru * 0.14, bev_v=corb_w * 0.28))

    # 4. Subtle fore/aft architectural bay-lintel framing bars tying the cluster into the hull module courses.
    if lintel_ext > 0.015 * scale:
        bar_h = ru * 0.28
        for sv in (-1.0, 1.0):
            va, vb = sorted((sv * (b + pad + rv * 0.85), sv * (b + pad + rv + lintel_ext)))
            lintel_parts.append(_frame_box(p, u, v, n, a + pad + ru * 0.28, a + pad + ru * 0.28 + bar_h * 2.0, va, vb,
                                           -sink * 0.6, z_f * 0.72, bev_u=bar_h * 0.25, bev_v=0.010 * scale))
            brow_parts.append(_frame_box(p, u, v, n, -(a + pad + ru * 0.28 + bar_h * 1.8), -(a + pad + ru * 0.28), va, vb,
                                         -sink * 0.6, z_f * 0.66, bev_u=bar_h * 0.25, bev_v=0.010 * scale))

    # 5. Deepened proud chamfered mullion caps aligned strictly over the 2 pocket mullions (never blocking center EXIT ray).
    if mullions and w >= 0.24 * scale:
        mw = max(0.008 * scale, w * 0.024)
        for mv in (-w / 6.0, w / 6.0):
            base_parts.append(_frame_box(p, u, v, n, -(a + pad + ru * 0.30), a + pad + ru * 0.30, mv - mw * 0.5, mv + mw * 0.5,
                                         frame_proud - 0.008 * scale, z_f * 0.82,
                                         bev_u=0.002 * scale, bev_v=mw * 0.30))

    _make_hull_obj(K, '%s_base' % name, *_join_meshes(base_parts), 'hgunmetal')
    _make_hull_obj(K, '%s_brow' % name, *_join_meshes(brow_parts), 'hbevel')
    _make_hull_obj(K, '%s_lintel' % name, *_join_meshes(lintel_parts), 'hinlay')


def recessed_slit_gallery(K, name, origin, fwd, normal, length, height, *, panes=3, depth=0.036,
                          sink=0.024, lintel_ext=0.06, scale=1.0):
    """Self-contained recessed cool-blue naval optical slit gallery (grp='hull', zero boolean required).

    Built as a deep armored embrasure with a dark shadow pocket, recessed cool blue-white optical panes,
    vertical chamfered mullions, cantilevered brushed-titanium upper brow hood, and anodized steel-blue sill.
      - <name>_trim_frame   (hgunmetal): splayed armored surround, bolted flange ears, chamfered mullions, corbels
      - <name>_trim_well    (dark):      deep shadow backing floor behind the optical panes
      - <name>_trim_glass   (hwin):      recessed cool blue-white optical slit panes tucked deep behind the brow
      - <name>_trim_brow    (hbevel):    cantilevered brushed-titanium beveled upper brow hood + hex studs + lintels
      - <name>_trim_lintel  (hinlay):    stepped anodized steel-blue lower sill bolster + upper lintel bars
    """
    p, u, v, n = _ortho_frame(origin, fwd, normal)
    # Here u runs along the gallery length (fwd), v runs upward/transverse (n x u), n points outward.
    # For a flank gallery, pass fwd along the hull (+X or -X) so u is horizontal; to keep brow on +Z (top),
    # align v toward +Z (or caller's natural up).
    if v.z < -0.25:
        v = -v
        u = -u
    hu, hv = length * 0.5, height * 0.5
    fu = max(0.018 * scale, min(0.048 * scale, height * 0.55))
    fv = max(0.016 * scale, min(0.042 * scale, height * 0.48))

    frame_parts, well_parts, glass_parts, brow_parts, lintel_parts = [], [], [], [], []

    # 1. Outer splayed gunmetal embrasure collar surrounding the recessed optical bay.
    for sv in (-1.0, 1.0):
        va, vb = sorted((sv * hv, sv * (hv + fv)))
        frame_parts.append(_frame_box(p, u, v, n, -(hu + fu), hu + fu, va, vb, -sink, depth,
                                      bev_u=fu * 0.18, bev_v=fv * 0.22))
    for su in (-1.0, 1.0):
        ua, ub = sorted((su * hu, su * (hu + fu)))
        frame_parts.append(_frame_box(p, u, v, n, ua, ub, -(hv + fv * 0.85), hv + fv * 0.85, -sink, depth * 0.96,
                                      bev_u=fu * 0.22, bev_v=fv * 0.14))

    # Bolted corner flange ears.
    ear_u = fu * 0.62
    for su in (-1.0, 1.0):
        for sv in (-1.0, 1.0):
            eu0, eu1 = sorted((su * (hu + fu * 0.68), su * (hu + fu + ear_u)))
            ev0, ev1 = sorted((sv * (hv + fv * 0.30), sv * (hv + fv * 1.12)))
            frame_parts.append(_frame_box(p, u, v, n, eu0, eu1, ev0, ev1, -sink, depth * 0.56,
                                          bev_u=ear_u * 0.22, bev_v=fv * 0.16))
            bp = p + u * (su * (hu + fu + ear_u * 0.45)) + v * (sv * (hv + fv * 0.72)) + n * (depth * 0.56)
            brow_parts.append(_hex_stud(bp, n, min(0.0085 * scale, fv * 0.24), depth * 0.20, depth * 0.16))

    # 2. Deep recessed dark shadow backing behind the panes.
    well_parts.append(_frame_box(p, u, v, n, -(hu + fu * 0.25), hu + fu * 0.25,
                                 -(hv + fv * 0.25), hv + fv * 0.25, -sink * 0.55, depth * 0.26))

    # 3. Recessed cool blue-white optical panes separated by crisp vertical chamfered mullions.
    n_panes = max(1, int(panes))
    mull_w = max(0.010 * scale, min(0.026 * scale, length * 0.045))
    inner_u = max(0.04 * scale, length - mull_w * (n_panes - 1))
    pane_u = inner_u / n_panes
    for i in range(n_panes):
        ua = -hu + i * (pane_u + mull_w) + 0.002 * scale
        ub = ua + pane_u - 0.004 * scale
        if ub > ua + 0.004 * scale:
            glass_parts.append(_frame_box(p, u, v, n, ua, ub, -hv * 0.86, hv * 0.86,
                                          depth * 0.20, depth * 0.46))
        if i < n_panes - 1:
            mu = -hu + (i + 1) * pane_u + (i + 0.5) * mull_w
            frame_parts.append(_frame_box(p, u, v, n, mu - mull_w * 0.52, mu + mull_w * 0.52,
                                          -(hv + fv * 0.35), hv + fv * 0.35,
                                          depth * 0.16, depth * 0.88,
                                          bev_u=mull_w * 0.25, bev_v=fv * 0.12))

    # 4. Cantilevered brushed-titanium beveled upper brow hood (+v side).
    brow_prof = [
        (hv + fv * 0.12, depth * 0.44),
        (hv + fv * 1.14, depth * 0.44),
        (hv + fv * 1.06, depth + 0.014 * scale),
        (hv + fv * 0.58, depth + 0.028 * scale),
        (hv + fv * 0.06, depth + 0.022 * scale),
        (hv + fv * 0.06, depth + 0.010 * scale),
    ]
    brow_parts.append(_sweep_profile_u(p, u, v, n, -(hu + fu * 1.10), hu + fu * 1.10,
                                       brow_prof, end_bevel=fu * 0.25, shrink_end=0.20))

    # 5. Stepped anodized steel-blue lower sill bolster (-v side) + underside corbels.
    sill_prof = [
        (-(hv + fv * 1.08), depth * 0.40),
        (-(hv + fv * 0.08), depth * 0.40),
        (-(hv + fv * 0.05), depth + 0.010 * scale),
        (-(hv + fv * 0.45), depth + 0.016 * scale),
        (-(hv + fv * 0.94), depth + 0.010 * scale),
    ]
    lintel_parts.append(_sweep_profile_u(p, u, v, n, -(hu + fu * 1.05), hu + fu * 1.05,
                                         sill_prof, end_bevel=fu * 0.22, shrink_end=0.18))
    corb_u = min(0.016 * scale, length * 0.06)
    for cu in (-hu * 0.58, hu * 0.58):
        frame_parts.append(_frame_box(p, u, v, n, cu - corb_u, cu + corb_u,
                                      -(hv + fv * 1.36), -(hv + fv * 0.65),
                                      -sink, depth * 0.76, bev_u=corb_u * 0.28, bev_v=fv * 0.14))

    # 6. Flanking bay-lintel framing bars tying the gallery into the hull plating.
    if lintel_ext > 0.012 * scale:
        bar_v = fv * 0.28
        for su in (-1.0, 1.0):
            ua, ub = sorted((su * (hu + fu * 0.85), su * (hu + fu + lintel_ext)))
            lintel_parts.append(_frame_box(p, u, v, n, ua, ub, hv + fv * 0.26, hv + fv * 0.26 + bar_v * 2.0,
                                           -sink * 0.6, depth * 0.72, bev_u=0.008 * scale, bev_v=bar_v * 0.25))
            brow_parts.append(_frame_box(p, u, v, n, ua, ub, -(hv + fv * 0.26 + bar_v * 1.8), -(hv + fv * 0.26),
                                         -sink * 0.6, depth * 0.66, bev_u=0.008 * scale, bev_v=bar_v * 0.25))

    _make_hull_obj(K, '%s_trim_frame' % name, *_join_meshes(frame_parts), 'hgunmetal')
    _make_hull_obj(K, '%s_trim_well' % name, *_join_meshes(well_parts), 'dark')
    _make_hull_obj(K, '%s_trim_glass' % name, *_join_meshes(glass_parts), 'hwin')
    _make_hull_obj(K, '%s_trim_brow' % name, *_join_meshes(brow_parts), 'hbevel')
    _make_hull_obj(K, '%s_trim_lintel' % name, *_join_meshes(lintel_parts), 'hinlay')


# ---------------------------------------------------------------------------------------------------- Pillar 5: restrained naval approach markers
def naval_approach_marker(K, name, origin, fwd, normal, *, length=0.22, width=0.056, height=0.032, sink=0.024):
    """Restrained cool blue-white hooded hairline approach/corner marker (hwin peak 0.60, zero bloom overload)."""
    p, u, v, n = _ortho_frame(origin, fwd, normal)
    hu, hv = length * 0.5, width * 0.5
    base_parts = [
        _frame_box(p, u, v, n, -hu, hu, -hv, hv, -sink, height * 0.66, bev_u=0.014, bev_v=0.010),
    ]
    # Crisp cantilevered titanium micro-brow shielding the upper half of the cool hairline.
    brow_parts = [
        _frame_box(p, u, v, n, -(hu * 0.90), hu * 0.90, hv * 0.24, hv * 0.96, height * 0.45, height * 1.15,
                   bev_u=0.012, bev_v=0.006),
        _frame_box(p, u, v, n, -(hu * 0.90), hu * 0.90, -(hv * 0.96), -(hv * 0.24), height * 0.45, height * 0.92,
                   bev_u=0.012, bev_v=0.006),
    ]
    # Recessed cool blue-white hairline bar tucked neatly between the protective brow rails.
    light_parts = [
        _frame_box(p, u, v, n, -(hu * 0.72), hu * 0.72, -(hv * 0.20), hv * 0.20, height * 0.56, height * 0.80),
    ]
    _make_hull_obj(K, '%s_trim_hood' % name, *_join_meshes(base_parts), 'hgunmetal')
    _make_hull_obj(K, '%s_trim_brow' % name, *_join_meshes(brow_parts), 'hbevel')
    _make_hull_obj(K, '%s_trim_glow' % name, *_join_meshes(light_parts), 'hwin')
