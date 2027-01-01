"""Pure-NumPy unit and property tests for atlas_v2.py Bundle B2 upgrade (Issue #5345).

Verifies:
  1. Chart-merge (coplanar + smooth/developable creases) collapses beveled hulls and
     cylinders into low-split cohesive charts while honoring sharp edges, UV seams, and groups.
  2. Uniform multi-angle rect packer hits >= 60% UV occupancy on dense multi-thousand-triangle
     meshes with strict >= 16 px gutters at 4096, 0% overlap, finite float32 UVs in [0, 1],
     and uniform physical texel density (zero tube/small-part UV bloat).
  3. authored_uv pass-through, pack, and lock modes preserve pre-authored continuous charts.
  4. Exact determinism across repeated runs and between Python 3.12 and Blender Python 3.11.
"""
import hashlib
import math
from pathlib import Path
import sys
import unittest

import numpy as np

sys.dont_write_bytecode = True
HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))

import atlas_v2 as A  # noqa: E402


# ---------------------------------------------------------------------------------------------------------- synthetic mesh builders
def make_subdivided_plate(w, h, nx, ny, origin=(0.0, 0.0, 0.0), rot_deg=0.0):
    """Flat subdivided rectangular plate (2 * nx * ny triangles), optionally rotated in 3D."""
    xs = np.linspace(0.0, w, nx + 1)
    ys = np.linspace(0.0, h, ny + 1)
    gx, gy = np.meshgrid(xs, ys, indexing='ij')
    pts = np.column_stack((gx.ravel(), gy.ravel(), np.zeros(gx.size, dtype=np.float64)))
    if rot_deg:
        a = math.radians(rot_deg)
        c, s = math.cos(a), math.sin(a)
        rot = np.array([[c, -s, 0.0], [s, c, 0.0], [0.0, 0.0, 1.0]], dtype=np.float64)
        pts = pts @ rot.T
    pts += np.asarray(origin, dtype=np.float64)
    tris = []
    stride = ny + 1
    for i in range(nx):
        for j in range(ny):
            v00 = i * stride + j
            v10 = (i + 1) * stride + j
            v11 = (i + 1) * stride + j + 1
            v01 = i * stride + j + 1
            tris.append((v00, v10, v11))
            tris.append((v00, v11, v01))
    return pts, np.array(tris, dtype=np.int64)


def make_beveled_panel(w, h, bevel=0.06, depth=0.04, nx=6, ny=4, origin=(0.0, 0.0, 0.0)):
    """Subdivided hull plate surrounded by 4 smooth-creased chamfered skirt walls (~33 deg bend)."""
    pts_top, tris_top = make_subdivided_plate(w, h, nx, ny, origin=(0.0, 0.0, depth))
    stride = ny + 1
    # Perimeter ring of top vertices in CCW order
    ring = (
        [i * stride + 0 for i in range(nx)]
        + [nx * stride + j for j in range(ny)]
        + [i * stride + ny for i in range(nx, 0, -1)]
        + [0 * stride + j for j in range(ny, 0, -1)]
    )
    outer = []
    cx, cy = 0.5 * w, 0.5 * h
    for vid in ring:
        x, y, _ = pts_top[vid]
        ox = x + (bevel if x > cx else -bevel) if (abs(x) < 1e-9 or abs(x - w) < 1e-9) else x
        oy = y + (bevel if y > cy else -bevel) if (abs(y) < 1e-9 or abs(y - h) < 1e-9) else y
        outer.append((ox, oy, 0.0))
    base = len(pts_top)
    pts = np.vstack((pts_top, np.array(outer, dtype=np.float64)))
    pts += np.asarray(origin, dtype=np.float64)
    skirt = []
    m = len(ring)
    for k in range(m):
        a0, a1 = ring[k], ring[(k + 1) % m]
        b0, b1 = base + k, base + (k + 1) % m
        skirt.append((a0, b0, b1))
        skirt.append((a0, b1, a1))
    tris = np.vstack((tris_top, np.array(skirt, dtype=np.int64)))
    return pts, tris


def make_cylinder(radius=0.05, length=0.6, segs=24, rings=8, capped=True, origin=(0.0, 0.0, 0.0)):
    """Smooth subdivided cylindrical tube/pipe with optional flat end caps."""
    ang = np.arange(segs, dtype=np.float64) * (2.0 * math.pi / segs)
    zs = np.linspace(0.0, length, rings + 1)
    verts = []
    for z in zs:
        for a in ang:
            verts.append((radius * math.cos(a), radius * math.sin(a), z))
    tris = []
    for r in range(rings):
        row0, row1 = r * segs, (r + 1) * segs
        for s in range(segs):
            sn = (s + 1) % segs
            tris.append((row0 + s, row0 + sn, row1 + sn))
            tris.append((row0 + s, row1 + sn, row1 + s))
    if capped:
        c0 = len(verts)
        verts.append((0.0, 0.0, 0.0))
        c1 = len(verts)
        verts.append((0.0, 0.0, length))
        top_row = rings * segs
        for s in range(segs):
            sn = (s + 1) % segs
            tris.append((c0, sn, s))
            tris.append((c1, top_row + s, top_row + sn))
    pts = np.array(verts, dtype=np.float64) + np.asarray(origin, dtype=np.float64)
    return pts, np.array(tris, dtype=np.int64)


def merge_meshes(parts):
    """Concatenate list of (xyz, tris, tag) into one combined mesh (xyz, tris, tags)."""
    xs, fs, ts = [], [], []
    base = 0
    for xyz, tris, tag in parts:
        xs.append(np.asarray(xyz, dtype=np.float64))
        fs.append(np.asarray(tris, dtype=np.int64) + base)
        ts.append(np.full(len(tris), int(tag), dtype=np.int64))
        base += len(xyz)
    return np.vstack(xs), np.vstack(fs), np.concatenate(ts)


def build_warship_stress_mesh():
    """Dense multi-thousand-triangle hull mesh: 24 beveled armor plates + 36 small tubes/pipes."""
    parts = []
    # Tag 0: large beveled hull armor plates (mixed aspect ratios, 6x4 subdivisions + bevel skirts)
    plate_specs = [
        (2.4, 1.3), (2.2, 1.1), (1.9, 1.2), (1.7, 0.9),
        (2.5, 0.8), (1.6, 1.4), (2.1, 1.0), (1.8, 1.1),
        (1.5, 0.9), (2.3, 1.2), (1.4, 1.1), (2.0, 0.95),
        (1.65, 0.85), (1.95, 1.05), (1.35, 0.95), (2.15, 0.9),
        (1.75, 1.15), (1.55, 0.8), (1.85, 0.9), (1.45, 1.0),
        (1.25, 0.85), (1.6, 0.75), (1.9, 0.8), (1.3, 0.9),
    ]
    for idx, (pw, ph) in enumerate(plate_specs):
        xyz, tris = make_beveled_panel(pw, ph, bevel=0.06, depth=0.035, nx=6, ny=4, origin=(idx * 4.0, 0.0, 0.0))
        parts.append((xyz, tris, 0))
    # Tag 1: 36 small subdivided conduits/tubes (12 segs x 6 rings = 144 tris each, > 5000 tube tris)
    for idx in range(36):
        r = 0.035 + 0.008 * (idx % 4)
        length = 0.35 + 0.07 * (idx % 5)
        xyz, tris = make_cylinder(radius=r, length=length, segs=12, rings=6, capped=False, origin=(idx * 0.5, 10.0, 0.0))
        parts.append((xyz, tris, 1))
    return merge_meshes(parts)


# ---------------------------------------------------------------------------------------------------------- tests
class ChartMergeTests(unittest.TestCase):
    def test_beveled_hull_collapses_fragmentation_and_low_raw_split(self):
        xyz, tris = make_beveled_panel(2.0, 1.2, bevel=0.08, depth=0.04, nx=12, ny=8)
        # 12*8*2 + 40*2 = 272 triangles, 33 deg bevel angle
        self.assertGreater(len(tris), 250)
        out = A.merge_charts(xyz, tris, angle_deg=45.0, max_cone_deg=55.0)
        stats = out['stats']
        self.assertEqual(stats['island_count'], 1, f'expected 1 merged chart, got {stats}')
        self.assertEqual(stats['raw_split_pct'], 0.0)

    def test_smooth_cylinder_unrolls_without_folding(self):
        xyz, tris = make_cylinder(radius=0.1, length=1.0, segs=32, rings=12, capped=True)
        # 32*12*2 + 64 = 832 triangles; 11.25 deg steps on barrel, 90 deg at caps
        res = A.pack_uv_charts(xyz, tris, tex_size=2048, gutter_px=16, angle_deg=45.0, verify_raster=True)
        tel = res['telemetry']
        self.assertLessEqual(tel['island_count'], 8, f'cylinder fragmented into {tel["island_count"]} islands')
        self.assertLess(tel['raw_split_pct'], 8.0)
        self.assertEqual(tel['overlap_count'], 0)
        self.assertEqual(tel['raster_overlap_px'], 0)
        self.assertGreaterEqual(tel['min_gutter_px'], 16.0)
        self.assertGreaterEqual(tel['raster_gap_px'], 16)

    def test_sharp_edges_and_uv_seams_are_strictly_honored(self):
        xyz, tris = make_subdivided_plate(2.0, 1.0, nx=4, ny=2)
        # Cut vertically down the middle column i=2 (vertices 2*3 + j for j=0,1,2)
        seam_edges = [(2 * 3 + 0, 2 * 3 + 1), (2 * 3 + 1, 2 * 3 + 2)]
        unsplit = A.merge_charts(xyz, tris, angle_deg=45.0)
        with_sharp = A.merge_charts(xyz, tris, angle_deg=45.0, sharp_edges=seam_edges)
        with_seam = A.merge_charts(xyz, tris, angle_deg=45.0, uv_seams=seam_edges)
        self.assertEqual(unsplit['stats']['island_count'], 1)
        self.assertEqual(with_sharp['stats']['island_count'], 2)
        self.assertEqual(with_seam['stats']['island_count'], 2)

    def test_groups_material_tags_never_merge_across_boundaries(self):
        xyz, tris = make_subdivided_plate(2.0, 1.0, nx=4, ny=2)
        # Left half group 0, right half group 1
        centers_x = xyz[tris].mean(axis=1)[:, 0]
        groups = (centers_x >= 1.0).astype(np.int64)
        out = A.merge_charts(xyz, tris, angle_deg=60.0, groups=groups)
        self.assertEqual(out['stats']['island_count'], 2)
        cids = out['chart_ids']
        self.assertTrue(set(cids[groups == 0]).isdisjoint(set(cids[groups == 1])))

    def test_angle_threshold_controls_crease_merging(self):
        # Two quads meeting at a 35-degree dihedral angle
        a = math.radians(35.0)
        xyz = np.array([
            [0.0, 0.0, 0.0], [1.0, 0.0, 0.0], [1.0, 1.0, 0.0], [0.0, 1.0, 0.0],
            [1.0 + math.cos(a), 0.0, math.sin(a)], [1.0 + math.cos(a), 1.0, math.sin(a)],
        ], dtype=np.float64)
        tris = np.array([[0, 1, 2], [0, 2, 3], [1, 4, 5], [1, 5, 2]], dtype=np.int64)
        tight = A.merge_charts(xyz, tris, angle_deg=20.0)
        wide = A.merge_charts(xyz, tris, angle_deg=45.0)
        self.assertEqual(tight['stats']['island_count'], 2)
        self.assertEqual(wide['stats']['island_count'], 1)

    def test_stacked_overhang_splits_self_overlap(self):
        # Two parallel layers connected by a thin bridge with the same +Z normal: projecting both onto XY would overlap.
        xyz = np.array([
            [0.0, 0.0, 0.0], [1.0, 0.0, 0.0], [1.0, 1.0, 0.0], [0.0, 1.0, 0.0],
            [0.2, 0.2, 0.5], [1.2, 0.2, 0.5], [1.2, 1.2, 0.5], [0.2, 1.2, 0.5],
        ], dtype=np.float64)
        # Share edge (1, 2) with a coplanar-normal face folded back over layer 0
        tris = np.array([
            [0, 1, 2], [0, 2, 3],
            [1, 2, 6],  # bridge
            [4, 5, 6], [4, 6, 7],
        ], dtype=np.int64)
        res = A.pack_uv_charts(xyz, tris, tex_size=1024, gutter_px=16, angle_deg=80.0, verify_raster=True)
        self.assertEqual(res['telemetry']['overlap_count'], 0)
        self.assertEqual(res['telemetry']['raster_overlap_px'], 0)


class UniformRectPackerTests(unittest.TestCase):
    def test_dense_warship_mesh_hits_60pct_occupancy_16px_gutter_zero_tube_bloat(self):
        xyz, tris, tags = build_warship_stress_mesh()
        self.assertGreater(len(tris), 6000, 'stress mesh must exceed 6000 triangles')

        res = A.pack_uv_charts(
            xyz, tris, tex_size=4096, gutter_px=16, angle_deg=50.0, groups=tags, verify_raster=False
        )
        tel = res['telemetry']
        uv = res['uv']

        # Bucket C invariants
        self.assertEqual(uv.dtype, np.float32)
        self.assertTrue(np.isfinite(uv).all())
        self.assertGreater(float(uv.min()), 0.0)
        self.assertLess(float(uv.max()), 1.0)
        self.assertEqual(tel['overlap_count'], 0)
        self.assertGreaterEqual(tel['min_gutter_px'], 16.0)
        self.assertGreaterEqual(tel['border_margin_px'], 8.0)
        self.assertGreaterEqual(tel['occupancy_pct'], 60.0, f'expected >= 60% occupancy, got {tel}')
        self.assertLess(tel['raw_split_pct'], 10.0)

        # Uniform physical texel density: tubes MUST NOT steal UV area from hull plates!
        p = xyz[tris]
        world = np.linalg.norm(np.cross(p[:, 1] - p[:, 0], p[:, 2] - p[:, 0]), axis=1) * 0.5
        tuv = uv.reshape(-1, 3, 2).astype(np.float64)
        uv_area = np.abs(
            (tuv[:, 1, 0] - tuv[:, 0, 0]) * (tuv[:, 2, 1] - tuv[:, 0, 1])
            - (tuv[:, 1, 1] - tuv[:, 0, 1]) * (tuv[:, 2, 0] - tuv[:, 0, 0])
        ) * 0.5
        plate_density = math.sqrt(uv_area[tags == 0].sum() / world[tags == 0].sum()) * 4096.0
        tube_density = math.sqrt(uv_area[tags == 1].sum() / world[tags == 1].sum()) * 4096.0
        ratio = tube_density / plate_density
        self.assertAlmostEqual(ratio, 1.0, delta=0.02, msg=f'tube bloat detected: tube/plate density={ratio:.4f}')
        self.assertLess(tel['texel_density_ratio_max_min'], 1.02)

    def test_explicit_tag_weights_scale_only_requested_tags(self):
        parts = [
            (*make_subdivided_plate(2.0, 1.0, 4, 2, origin=(0.0, 0.0, 0.0)), 0),
            (*make_subdivided_plate(2.0, 1.0, 4, 2, origin=(3.0, 0.0, 0.0)), 1),
        ]
        xyz, tris, tags = merge_meshes(parts)
        res = A.pack_uv_charts(xyz, tris, tex_size=2048, gutter_px=16, groups=tags, tag_weights={1: A.BREAK_SCALE})
        tuv = res['uv'].reshape(-1, 3, 2).astype(np.float64)
        uv_area = np.abs(
            (tuv[:, 1, 0] - tuv[:, 0, 0]) * (tuv[:, 2, 1] - tuv[:, 0, 1])
            - (tuv[:, 1, 1] - tuv[:, 0, 1]) * (tuv[:, 2, 0] - tuv[:, 0, 0])
        ) * 0.5
        ratio = math.sqrt(uv_area[tags == 1].sum() / uv_area[tags == 0].sum())
        self.assertAlmostEqual(ratio, A.BREAK_SCALE, delta=0.01)

    def test_multi_angle_search_beats_axis_aligned_on_diagonal_plates(self):
        parts = [
            (*make_subdivided_plate(3.0, 0.4, 6, 2, origin=(i * 4.0, 0.0, 0.0), rot_deg=37.0), i)
            for i in range(12)
        ]
        xyz, tris, tags = merge_meshes(parts)
        aligned = A.pack_uv_charts(xyz, tris, tex_size=2048, gutter_px=16, groups=tags, angle_step_deg=90)
        multi = A.pack_uv_charts(xyz, tris, tex_size=2048, gutter_px=16, groups=tags, angle_step_deg=3)
        self.assertGreater(multi['telemetry']['occupancy_pct'], aligned['telemetry']['occupancy_pct'] + 15.0)
        self.assertEqual(multi['telemetry']['overlap_count'], 0)
        self.assertGreaterEqual(multi['telemetry']['min_gutter_px'], 16.0)

    def test_configurable_tex_size_and_odd_even_gutters_with_raster_proof(self):
        parts = [(*make_subdivided_plate(1.0 + 0.1 * i, 0.7, 2, 2, origin=(i * 2.0, 0.0, 0.0)), i) for i in range(10)]
        xyz, tris, tags = merge_meshes(parts)
        for tex_size, gutter in ((1024, 8), (1024, 15), (1024, 16), (2048, 24)):
            with self.subTest(tex_size=tex_size, gutter=gutter):
                res = A.pack_uv_charts(xyz, tris, tex_size=tex_size, gutter_px=gutter, groups=tags, verify_raster=True)
                tel = res['telemetry']
                self.assertEqual(tel['overlap_count'], 0)
                self.assertEqual(tel['raster_overlap_px'], 0)
                self.assertGreaterEqual(tel['min_gutter_px'], float(gutter))
                self.assertGreaterEqual(tel['raster_gap_px'], gutter)

    def test_fastener_strip_reservation_keeps_strict_16px_gutter(self):
        parts = [(*make_subdivided_plate(1.0, 0.8, 2, 2, origin=(i * 1.5, 0.0, 0.0)), i) for i in range(16)]
        xyz, tris, tags = merge_meshes(parts)
        net = A.Net(np.full(len(tris), 3, dtype=np.int64), tris.ravel(), xyz, np.zeros((len(tris) * 3, 2)), kind=tags)
        A.merge_charts_net(net, tex_size=1024, gutter_px=16)
        spot, tel = A.pack_net(net, tex_size=1024, gutter_px=16, reserve_strip=True)
        self.assertIsNotNone(spot)
        origin, turned, packs = spot
        self.assertEqual(packs, 1)
        # Rasterize islands + fastener strip cells together and prove 0 overlap and >= 16 px gutter
        island = net.islands()
        cell_tris = [
            (np.array(c) + (np.array(q) - 0.5) * A.CELL / 1024.0)
            for c in A.strip_cells(1024, origin, turned).values()
            for q in (((0, 0), (1, 0), (1, 1)), ((0, 0), (1, 1), (0, 1)))
        ]
        all_uv = np.concatenate((net.uv[net.tri], np.array(cell_tris)))
        all_lbl = np.concatenate((island[net.face[net.tri[:, 0]]], len(net.total) + np.repeat(np.arange(len(A.SHAPES)), 2)))
        grid, shared = A.raster(all_uv, all_lbl, (1024, 1024))
        self.assertEqual(shared, 0)
        self.assertGreaterEqual(A.nearest_gap(grid), 16)
        self.assertEqual(tel['overlap_count'], 0)


class AuthoredUVHookTests(unittest.TestCase):
    def test_full_authored_passthrough_keeps_exact_uvs_and_topology(self):
        # Simulate a continuous ribbed Glasswrights / growth-ring Chorus strip with pre-authored UVs
        xyz, tris = make_subdivided_plate(2.0, 0.8, nx=8, ny=3)
        # Pre-authored curved harmonic-like UV layout inside [0.08, 0.92]
        u = 0.08 + 0.84 * (xyz[:, 0] / 2.0)
        v = 0.12 + 0.72 * (xyz[:, 1] / 0.8) + 0.02 * np.sin(math.pi * xyz[:, 0])
        authored_v = np.column_stack((u, v)).astype(np.float32)
        expected_loops = authored_v[tris.ravel()]

        res = A.pack_uv_charts(
            xyz, tris, tex_size=2048, gutter_px=16,
            authored_uv=authored_v, authored_mode='passthrough', preserve_authored_uv=True,
        )
        np.testing.assert_array_equal(res['uv'], expected_loops)
        self.assertEqual(res['telemetry']['island_count'], 1)
        self.assertEqual(res['telemetry']['overlap_count'], 0)

    def test_mixed_authored_pack_preserves_orientation_and_topology_alongside_auto_charts(self):
        # Part 0: authored continuous strip (elongated along U; rotated 30 deg in 3D, authored UVs axis-aligned)
        xyz0, tris0 = make_subdivided_plate(2.0, 0.5, nx=6, ny=2, origin=(0.0, 0.0, 0.0), rot_deg=30.0)
        # Part 1-4: non-authored hull plates
        parts = [(xyz0, tris0, 0)] + [
            (*make_beveled_panel(1.4, 0.9, nx=4, ny=3, origin=(3.0 + i * 2.5, 0.0, 0.0)), i + 1)
            for i in range(4)
        ]
        xyz, tris, tags = merge_meshes(parts)
        authored_mask = tags == 0
        # Build pre-authored UVs for part 0 (strictly axis-aligned: horizontal edges along +U, vertical along +V)
        uv_init = np.zeros((len(tris) * 3, 2), dtype=np.float64)
        n0 = len(tris0)
        # Undo 30-deg rotation on xyz0 to get canonical continuous strip UVs
        a = math.radians(-30.0)
        c, s = math.cos(a), math.sin(a)
        canon = np.column_stack((c * xyz0[:, 0] - s * xyz0[:, 1], s * xyz0[:, 0] + c * xyz0[:, 1]))
        uv_init[: n0 * 3] = canon[tris0.ravel()]

        res = A.pack_uv_charts(
            xyz, tris, tex_size=2048, gutter_px=16, groups=tags,
            authored_uv=uv_init, authored_faces=authored_mask, authored_mode='pack', verify_raster=True,
        )
        tel = res['telemetry']
        self.assertEqual(tel['overlap_count'], 0)
        self.assertEqual(tel['raster_overlap_px'], 0)
        self.assertGreaterEqual(tel['min_gutter_px'], 16.0)
        self.assertGreaterEqual(tel['raster_gap_px'], 16)

        # Authored chart MUST keep exact 0-deg orientation (wide along U, narrow along V, zero tilt)
        auth_uv = res['uv'][: n0 * 3]
        span_u, span_v = np.ptp(auth_uv, axis=0)
        self.assertGreater(span_u, span_v * 3.5, 'authored strip was unexpectedly rotated 90 deg or skewed')
        # First triangle horizontal base edge (v0 -> v1) must stay parallel to +U axis
        edge_vec = auth_uv[1] - auth_uv[0]
        self.assertGreater(edge_vec[0], 0.0)
        self.assertAlmostEqual(float(edge_vec[1]), 0.0, delta=1e-5)

    def test_mixed_authored_lock_pins_authored_pixels_and_packs_rest_around(self):
        xyz0, tris0 = make_subdivided_plate(1.5, 0.6, nx=4, ny=2, origin=(0.0, 0.0, 0.0))
        parts = [(xyz0, tris0, 0)] + [
            (*make_subdivided_plate(1.0, 0.7, 3, 2, origin=(2.5 + i * 1.5, 0.0, 0.0)), i + 1)
            for i in range(6)
        ]
        xyz, tris, tags = merge_meshes(parts)
        authored_mask = tags == 0
        n0 = len(tris0)
        uv_init = np.zeros((len(tris) * 3, 2), dtype=np.float64)
        # Pin authored chart directly to [0.05, 0.45] x [0.05, 0.25]
        u0 = 0.05 + 0.40 * (xyz0[:, 0] / 1.5)
        v0 = 0.05 + 0.20 * (xyz0[:, 1] / 0.6)
        pinned = np.column_stack((u0, v0))[tris0.ravel()].astype(np.float32)
        uv_init[: n0 * 3] = pinned

        res = A.pack_uv_charts(
            xyz, tris, tex_size=1024, gutter_px=16, groups=tags,
            authored_uv=uv_init, authored_faces=authored_mask, authored_mode='lock', verify_raster=True,
        )
        tel = res['telemetry']
        # Pinned authored UVs must be bit-for-bit identical!
        np.testing.assert_array_equal(res['uv'][: n0 * 3], pinned)
        self.assertEqual(tel['overlap_count'], 0)
        self.assertEqual(tel['raster_overlap_px'], 0)
        self.assertGreaterEqual(tel['min_gutter_px'], 16.0)
        self.assertGreaterEqual(tel['raster_gap_px'], 16)

    def test_callable_authored_uv_hook_routes_through_atlas(self):
        called = []

        def hook(objs, res, masks, length, strip):
            called.append((objs, res, strip))
            return dict(faces=42, method='custom_authored_hook', overlap_px=0, gap_px=16)

        rep = A._atlas(['mesh_a'], 4096, {}, 10.0, True, authored_uv=hook)
        self.assertEqual(rep['method'], 'custom_authored_hook')
        self.assertEqual(called, [(['mesh_a'], 4096, True)])


class DeterminismAndPropertyTests(unittest.TestCase):
    def test_repeated_runs_are_bit_identical(self):
        xyz, tris, tags = build_warship_stress_mesh()
        r1 = A.pack_uv_charts(xyz, tris, tex_size=4096, gutter_px=16, groups=tags)
        r2 = A.pack_uv_charts(xyz, tris, tex_size=4096, gutter_px=16, groups=tags)
        np.testing.assert_array_equal(r1['uv'], r2['uv'])
        np.testing.assert_array_equal(r1['chart_ids'], r2['chart_ids'])
        self.assertEqual(r1['telemetry'], r2['telemetry'])

    def test_property_randomized_multi_part_meshes_hold_all_invariants(self):
        for seed in (101, 202, 303, 404):
            rng = np.random.default_rng(seed)
            parts = []
            n_plates = int(rng.integers(8, 16))
            for i in range(n_plates):
                pw = float(rng.uniform(0.6, 2.2))
                ph = float(rng.uniform(0.4, 1.5))
                rot = float(rng.uniform(0.0, 90.0))
                xyz_p, tris_p = make_subdivided_plate(pw, ph, 3, 2, origin=(i * 3.0, 0.0, 0.0), rot_deg=rot)
                parts.append((xyz_p, tris_p, i))
            n_tubes = int(rng.integers(6, 14))
            for j in range(n_tubes):
                rad = float(rng.uniform(0.025, 0.09))
                ln = float(rng.uniform(0.25, 0.85))
                xyz_t, tris_t = make_cylinder(radius=rad, length=ln, segs=10, rings=4, capped=False, origin=(j * 0.5, 8.0, 0.0))
                parts.append((xyz_t, tris_t, n_plates + j))
            xyz, tris, tags = merge_meshes(parts)
            res = A.pack_uv_charts(xyz, tris, tex_size=4096, gutter_px=16, groups=tags)
            tel = res['telemetry']
            with self.subTest(seed=seed):
                self.assertEqual(tel['overlap_count'], 0)
                self.assertGreaterEqual(tel['min_gutter_px'], 16.0)
                self.assertGreaterEqual(tel['border_margin_px'], 8.0)
                self.assertGreaterEqual(tel['occupancy_pct'], 60.0, f'seed {seed}: {tel}')
                self.assertLess(tel['texel_density_ratio_max_min'], 1.02)
                self.assertTrue(np.isfinite(res['uv']).all())
                self.assertTrue(((res['uv'] > 0.0) & (res['uv'] < 1.0)).all())


def canonical_digest():
    """Return SHA-256 hashes of packed float32 UVs and chart_ids for cross-Python determinism check."""
    xyz, tris, tags = build_warship_stress_mesh()
    res = A.pack_uv_charts(xyz, tris, tex_size=4096, gutter_px=16, groups=tags)
    uv_hash = hashlib.sha256(np.ascontiguousarray(res['uv'], dtype='<f4').tobytes()).hexdigest()
    cid_hash = hashlib.sha256(np.ascontiguousarray(res['chart_ids'], dtype='<i8').tobytes()).hexdigest()
    return uv_hash, cid_hash, res['telemetry']


if __name__ == '__main__':
    if '--print-hash' in sys.argv:
        uv_h, cid_h, tel = canonical_digest()
        print(f'UV_SHA256={uv_h}')
        print(f'CID_SHA256={cid_h}')
        print(f'TELEMETRY={tel}')
        raise SystemExit(0)
    unittest.main(verbosity=2)
