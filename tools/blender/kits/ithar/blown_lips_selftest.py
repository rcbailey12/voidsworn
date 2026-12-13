"""Self-test for the drawn-cane blown-glass cove lips and flush tapering (issue 2964 run 14).

Verifies the three fixes from Neon look r13e without needing a GPU bake:
1. Overhanging cane walls and rolled meniscus lips stay pearl (zero mosaic vertices with Canes.gap depth == 0,
   and every mosaic vertex sits flat on the recessed cove floor).
2. The pearl/core contour cut_contour(..., layer='gw_cove') leaves zero faces straddling the zero contour and
   matches the smooth unit-gradient Pod.lip_signed level set.
3. Narrowing cove tips taper flush to a glass point through Pod.fuse instead of stopping at a straight x = const
   wall, and the 11-cane meridian wrap at +-pi stays continuous.

Run with Python (pure numpy geometry checks) or under Blender (`blender -b --python-exit-code 1 -P ...`,
which also verifies cut_contour on a real surface-nets BMesh slice).
"""
import math
from pathlib import Path
import sys

import numpy as np

HERE = Path(__file__).resolve().parent
SHIPS = HERE.parents[1] / 'build_sheets' / 'ships'
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(SHIPS))

import blown_body as bb  # noqa: E402
import ithar_GP1 as gp1  # noqa: E402


def _make_pod(side=1):
    canes = bb.Canes(
        gp1.CANES,
        lambda x, s=side: s * gp1.CANE_TWIST * x,
        start=0.15 if side > 0 else 0.4,
        seed=1.3 if side > 0 else 4.1,
        swell=0.38,
        fill=gp1.CANE_FILL,
        calm=lambda x: np.maximum(
            bb.ease((x - (gp1.XB - 2.4)) / 2.0),
            0.7 * bb.ease(((gp1.XS + 1.6) - x) / 1.4),
        ),
    )
    return bb.Pod(
        side * gp1.YP, 0.0, gp1.radius, gp1.XS, gp1.XB, canes,
        (5.9, side * gp1.YP, 0.0, gp1.RAKE, gp1.MOUTH_R),
        gp1.LANCE_R, lance_from=gp1.XB - 1.7, crest=gp1.CREST, cove=gp1.COVE,
    )


def check_meridian_continuity(pod):
    xm = np.linspace(gp1.XS + 0.1, gp1.XB - 0.1, 1000)
    rm = pod.base_r(xm)
    sq = pod.squash + (1.0 - pod.squash) * bb.ease((xm - pod.lance_from) / 1.2)
    for dr in (-0.10, 0.0, 0.04):
        rr = rm + dr
        ap = np.full_like(xm, math.pi - 1e-7)
        am = np.full_like(xm, -math.pi + 1e-7)
        Pp = np.column_stack([xm, pod.yc + rr * np.cos(ap), pod.zc + sq * rr * np.sin(ap)])
        Pm = np.column_stack([xm, pod.yc + rr * np.cos(am), pod.zc + sq * rr * np.sin(am)])
        df = float(np.abs(pod.field(Pp) - pod.field(Pm)).max())
        dl = float(np.abs(pod.lip_signed(Pp) - pod.lip_signed(Pm)).max())
        if df > 1e-5 or dl > 1e-5:
            raise AssertionError(f'meridian wrap jump at dr={dr}: field={df:.2e}, lip={dl:.2e}')
    print('PASS meridian wrap continuity (11 canes, max jump < 1e-5)')


def check_cove_lips_and_taper(pod):
    verts, quads = bb.mesh_gather(
        pod.field,
        (0.0, pod.yc - gp1.R - 0.3, -gp1.R - 0.2),
        (1.0, pod.yc + gp1.R + 0.3, gp1.R + 0.2),
        gp1.NET,
    )
    lip = pod.lip_signed(verts)
    mos = lip < -gp1.LIP_MARGIN
    if not mos.any():
        raise AssertionError('no mosaic vertices on mid-pod slice')
    rho, a = pod.polar(verts)
    r = pod.base_r(verts[:, 0])
    sc = np.clip(r / 0.75, 0.3, 1.0)
    h_above = rho - (r - sc * gp1.COVE)
    _, depth, span = pod.canes.gap(verts[:, 0], a)
    dep0 = int((depth[mos] == 0.0).sum())
    h_max = float(h_above[mos].max())
    h_p95 = float(np.percentile(h_above[mos], 95))
    dep_min = float(depth[mos].min())
    if dep0 != 0:
        raise AssertionError(f'{dep0} mosaic vertices sit on cane lip (depth == 0)')
    if h_max > 0.010 or h_p95 > 0.005:
        raise AssertionError(f'mosaic climbs cane wall: h_max={h_max:.4f}, h_p95={h_p95:.4f}')
    print(f'PASS cove-lip placement: mos_frac={mos.mean():.3f}, depth0={dep0}, depth_min={dep_min:.4f}, '
          f'h_p95={h_p95:.4f}, h_max={h_max:.4f}, span_min={span[mos].min():.4f}')

    # Verify narrowing cove tips taper continuously in angular width instead of a straight x = const cutoff.
    xs = np.linspace(gp1.XS + 0.4, gp1.XB - 0.8, 300)
    aa = np.linspace(-math.pi, math.pi, 360)
    XX, AA = np.meshgrid(xs, aa)
    xf, af = XX.ravel(), AA.ravel()
    rf = pod.base_r(xf)
    scf = np.clip(rf / 0.75, 0.3, 1.0)
    r_core = rf - scf * gp1.COVE
    sq = pod.squash + (1.0 - pod.squash) * bb.ease((xf - pod.lance_from) / 1.2)
    P_floor = np.column_stack([xf, pod.yc + r_core * np.cos(af), pod.zc + sq * r_core * np.sin(af)])
    mos_grid = (pod.lip_signed(P_floor) < -gp1.LIP_MARGIN).reshape(len(aa), len(xs))
    # Count mosaic angular width at each x column: at any cove tip transition the column share changes smoothly
    col_share = mos_grid.mean(axis=0)
    max_step = float(np.abs(np.diff(col_share)).max())
    if max_step > 0.03:
        raise AssertionError(f'abrupt cove cutoff along x: max share step {max_step:.4f}')
    print(f'PASS flush cove taper: max per-station glass-share step {max_step:.4f} (no straight x = const wall)')
    return verts, quads


def check_bmesh_contour(pod, verts, quads):
    try:
        import bmesh  # noqa: F401
    except ImportError:
        print('SKIP cut_contour bmesh check (not running under Blender)')
        return
    bm = bb.to_bmesh(verts, quads)
    made = bb.cut_contour(bm, pod.lip_signed, -gp1.LIP_MARGIN, layer='gw_cove')
    tag = bm.faces.layers.int['gw_cove']
    co = np.array([tuple(v.co) for v in bm.verts])
    val = dict(zip(bm.verts, (pod.lip_signed(co) + gp1.LIP_MARGIN).tolist()))
    # Check straddling faces (excluding vertices on the cut within 2e-3 due to curved edge split)
    straddle = sum(
        1 for f in bm.faces
        if any(val[v] > 2e-3 for v in f.verts) and any(val[v] < -2e-3 for v in f.verts)
    )
    cove_faces = sum(1 for f in bm.faces if f[tag] == 1)
    if made == 0 or cove_faces == 0:
        raise AssertionError(f'empty contour cut: made={made}, cove_faces={cove_faces}')
    if straddle != 0:
        raise AssertionError(f'{straddle} faces still straddle the cut contour')
    bm.free()
    print(f'PASS cut_contour bmesh: {made} split verts, {cove_faces} cove faces, 0 straddling faces')


def main():
    pod = _make_pod(1)
    check_meridian_continuity(pod)
    verts, quads = check_cove_lips_and_taper(pod)
    check_bmesh_contour(pod, verts, quads)


if __name__ == '__main__':
    main()
