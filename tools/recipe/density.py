# R224, measured: every part type carries the hull's detail density, in the mesh and in the paint (issue 601; ships.md 2c;
# RULEBOOK 4.11). Ryan, Nov 12 2026, on the Eclipse weapons: "They also just look smoother and less detailed, maybe slightly less
# poly than the rest of the ship". Runs inside Blender on a painted stage 5 scene (tools/blender/r209/bake_sheet.py calls it).
# Per part type (the kit's part_kind; the hull is its own row), per square ship unit of surface:
#   mesh   triangles, and edge features (edges whose faces meet at more than 30 degrees: seams, steps, bevels, greebles)
#   paint  texels (the atlas resolution on that surface), and paint detail: the share of the surface whose baked albedo is as
#          busy as the busiest PAINT_TOP share of the hull's (the contrast of the albedo per ship unit along the surface: scuffs,
#          rivets, plate tones, rust, wear), sampled at random points; so the hull reads PAINT_TOP by definition and a part type
#          painted smoother, or at a lower resolution, reads less
# A part type more than 25 percent under the hull on any of the four is flagged (R224: flagged on the sheet, fixed in the build).
# Only the lower side counts (R555, Ryan Dec 6 2026, ships.md 4.11): a part may be MORE detailed than its hull, never less, so
# a part over the hull is never flagged (part_flags). Reported, never a pass bar of its own: the sheet carries the table.
import argparse, json, math, sys
import numpy as np
try:
    import bpy
except ImportError:
    bpy = None

PAINT_TOP = .30        # the hull's busiest 30 percent sets the bar for paint detail
SHARP = math.radians(30)
UNDER = .75            # a part type under 0.75 of the hull is flagged
SAMPLES = 4000         # random surface points per part type (area weighted)
PAINT_KEYS = ('texels_per_unit2', 'paint_detail_share')
MESH_KEYS = ('tris_per_unit2', 'edges_per_unit2')


def _lum(path):
    im = bpy.data.images.load(path, check_existing=True); w, h = im.size
    a = np.empty(w * h * 4, np.float32); im.pixels.foreach_get(a); a = a.reshape(h, w, 4)
    L = np.log(a[..., 0] * .2126 + a[..., 1] * .7152 + a[..., 2] * .0722 + .02)      # contrast, so a dark ship's detail counts
    gy, gx = np.gradient(L)
    return np.hypot(gx, gy), w


def _tris(o):
    me = o.data; me.calc_loop_triangles(); M = o.matrix_world
    V = np.array([M @ v.co for v in me.vertices], np.float64) if len(me.vertices) else np.zeros((0, 3))
    T = np.array([t.vertices[:] for t in me.loop_triangles], np.int64).reshape(-1, 3)
    uvl = me.uv_layers.active.data if me.uv_layers.active else None
    UV = np.array([[uvl[l].uv[:] for l in t.loops] for t in me.loop_triangles], np.float64).reshape(-1, 3, 2) if uvl else None
    return V, T, UV


def _sharp_edges(o):
    me = o.data; n = 0
    import bmesh
    bm = bmesh.new(); bm.from_mesh(me)
    for e in bm.edges:
        if len(e.link_faces) == 2 and e.calc_face_angle(0) > SHARP: n += 1
        elif len(e.link_faces) == 1: n += 1      # an open rim is an edge feature too
    bm.free(); return n


def classify_flags(out):
    """R224 with R555: compute '<key>_vs_hull' ratios for all four metrics and split strict paint_flags vs info-only mesh_flags."""
    hull = out.get('hull')
    paint_flags, mesh_flags = [], []
    if not hull:
        return paint_flags, mesh_flags
    for kind, d in out.items():
        if kind == 'hull':
            continue
        for k in MESH_KEYS + PAINT_KEYS:
            if k not in d or k not in hull:
                continue
            ratio = d[k] / max(hull[k], 1e-9)
            d[k + '_vs_hull'] = round(ratio, 2)
            if ratio < UNDER:
                msg = f"{kind}: {k} {d[k]} is {ratio:.2f} of the hull's {hull[k]}"
                if k in PAINT_KEYS:
                    paint_flags.append(msg)
                else:
                    mesh_flags.append(msg)
    return paint_flags, mesh_flags


def part_flags(out, include_mesh=False):
    """Active density flags: strict paint_flags only by default; mesh_flags stay info-only telemetry unless include_mesh=True."""
    paint_flags, mesh_flags = classify_flags(out)
    return paint_flags + mesh_flags if include_mesh else paint_flags


def summarize(out, bar=0.0):
    """Build the density.json summary: paint_flags are strict, mesh_flags/mesh_warnings are info-only telemetry."""
    paint_flags, mesh_flags = classify_flags(out)
    return dict(paint_flags=paint_flags, mesh_flags=mesh_flags, mesh_warnings=list(mesh_flags),
                mesh_flags_info_only=True, strict_failures=list(paint_flags), ok=not paint_flags, hull=out.get('hull'),
                rule='R224/R555: paint_flags under 0.75 of the hull are enforced; mesh_flags are info-only telemetry; over the hull is fine',
                paint_bar_per_unit=round(bar, 2), paint_top=PAINT_TOP)


def exit_code(report, strict=True):
    """Return 1 only when strict=True and paint_flags is non-empty. mesh_flags never cause a non-zero exit."""
    summary = report.get('summary', report) if isinstance(report, dict) else {}
    return 1 if (strict and bool(summary.get('paint_flags'))) else 0


def measure(scene, hull_albedo, parts_albedo):
    gH, RH = _lum(hull_albedo); gP, RP = _lum(parts_albedo)
    rng = np.random.default_rng(224)
    rows = {}
    for o in scene.objects:
        if o.type != 'MESH': continue
        role = o.get('role')
        if role == 'interior' or not o.data.uv_layers: continue
        mat = o.data.materials[0].name if o.data.materials else ''
        if mat.startswith('p3_glow') or (o.data.materials and o.data.materials[0] is not None and o.data.materials[0].get('ps_glow')): continue     # glow surfaces carry light, not paint
        kind = 'hull' if role == 'hull' else (o.get('part_kind') or 'part')
        V, T, UV = _tris(o)
        if not len(T): continue
        a = np.linalg.norm(np.cross(V[T[:, 1]] - V[T[:, 0]], V[T[:, 2]] - V[T[:, 0]]), axis=1) / 2
        r = rows.setdefault(kind, dict(area=0.0, tris=0, sharp=0, tri_area=[], tri_uv=[], g=None, R=None))
        r['area'] += float(a.sum()); r['tris'] += len(T); r['sharp'] += _sharp_edges(o)
        if UV is not None:
            ua = np.abs((UV[:, 1, 0] - UV[:, 0, 0]) * (UV[:, 2, 1] - UV[:, 0, 1]) - (UV[:, 2, 0] - UV[:, 0, 0]) * (UV[:, 1, 1] - UV[:, 0, 1])) / 2
            r['tri_area'].append(a); r['tri_uv'].append((ua, UV, 'H' if role == 'hull' else 'P'))
    out = {}; vals = {}
    for kind, r in rows.items():
        if r['area'] <= 0: continue
        A = np.concatenate(r['tri_area']); ua = np.concatenate([x[0] for x in r['tri_uv']]); UV = np.concatenate([x[1] for x in r['tri_uv']])
        grp = r['tri_uv'][0][2]; g, R = (gH, RH) if grp == 'H' else (gP, RP)
        tex = float((ua * R * R).sum() / A.sum())
        p = A / A.sum(); idx = rng.choice(len(A), SAMPLES, p=p)
        u = rng.random((SAMPLES, 2)); s = u.sum(1) > 1; u[s] = 1 - u[s]
        uv = UV[idx, 0] * (1 - u[:, :1] - u[:, 1:]) + UV[idx, 1] * u[:, :1] + UV[idx, 2] * u[:, 1:]
        px = np.clip((uv[:, 0] * R).astype(int), 0, R - 1); py = np.clip((uv[:, 1] * R).astype(int), 0, R - 1)
        tpu = np.sqrt(np.maximum(ua[idx] * R * R / np.maximum(A[idx], 1e-12), 1e-9))     # texels per ship unit, along the surface
        vals[kind] = g[py, px] * tpu
        out[kind] = dict(area=round(r['area'], 5), triangles=r['tris'], tris_per_unit2=round(r['tris'] / r['area'], 1),
                         edges_per_unit2=round(r['sharp'] / r['area'], 1), texels_per_unit2=round(tex, 1), atlas='hull' if grp == 'H' else 'parts')
    bar = float(np.quantile(vals['hull'], 1 - PAINT_TOP)) if 'hull' in vals else 0.0
    for kind, v in vals.items(): out[kind]['paint_detail_share'] = round(float((v > bar).mean()), 3)
    return dict(summary=summarize(out, bar), types=out)


def main(argv=None):
    parser = argparse.ArgumentParser(description='Audit a density.json report (paint_flags strict, mesh_flags info-only).')
    parser.add_argument('report', help='Path to density.json')
    parser.add_argument('--report-only', action='store_true', help='Always exit 0 after printing summary')
    args = parser.parse_args(argv)
    with open(args.report, encoding='utf-8') as f:
        doc = json.load(f)
    summary = doc.get('summary', doc)
    paint, mesh = summary.get('paint_flags') or [], summary.get('mesh_flags') or []
    print(f'density: paint_flags={len(paint)} (strict), mesh_flags={len(mesh)} (info-only)')
    for tag, rows in (('FAIL', paint), ('INFO', mesh)):
        for line in rows:
            print(f'  {tag} {line}')
    return exit_code(doc, strict=not args.report_only)


if __name__ == '__main__':
    sys.exit(main())
