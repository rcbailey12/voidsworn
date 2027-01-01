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


class SeamBarrierRegressionTests(unittest.TestCase):
    def test_respect_uv_seams_preserved_across_develop_pass(self):
        # Two coplanar flat triangles sharing diagonal (0, 2) with split existing UVs.
        xyz = np.array([[0.0, 0.0, 0.0], [1.0, 0.0, 0.0], [1.0, 1.0, 0.0], [0.0, 1.0, 0.0]], dtype=np.float64)
        tris = np.array([[0, 1, 2], [0, 2, 3]], dtype=np.int64)
        split_uv = np.array([
            [0.0, 0.0], [1.0, 0.0], [1.0, 1.0],
            [2.0, 0.0], [3.0, 1.0], [2.0, 1.0],
        ], dtype=np.float64)
        out = A.merge_charts(xyz, tris, angle_deg=60.0, existing_uv=split_uv, respect_uv_seams=True, develop_merges=True)
        self.assertEqual(out['stats']['island_count'], 2)
        self.assertNotEqual(int(out['chart_ids'][0]), int(out['chart_ids'][1]))

    def test_transitive_seam_fan_never_welds_marked_sharp_edge(self):
        # 4 coplanar triangles in a closed fan around center vertex 0; mark spoke (0, 1) between tri 0 and tri 3 sharp.
        xyz = np.array([
            [0.0, 0.0, 0.0],
            [1.0, 0.0, 0.0],
            [0.0, 1.0, 0.0],
            [-1.0, 0.0, 0.0],
            [0.0, -1.0, 0.0],
        ], dtype=np.float64)
        tris = np.array([
            [0, 1, 2],
            [0, 2, 3],
            [0, 3, 4],
            [0, 4, 1],
        ], dtype=np.int64)
        out = A.merge_charts(xyz, tris, angle_deg=60.0, sharp_edges=[(0, 1)], develop_merges=True)
        cids = out['chart_ids']
        self.assertGreaterEqual(out['stats']['island_count'], 2)
        self.assertNotEqual(int(cids[0]), int(cids[3]), 'marked sharp edge (0, 1) was transitively welded around fan')

    def test_merge_slivers_never_welds_0001_sliver_across_marked_sharp_edge(self):
        xs = (0.0, 1.0, 1.001)
        xyz = np.array([(x, y, 0.0) for x in xs for y in (0.0, 1.0)], dtype=np.float64)
        vert = [0, 2, 3, 1, 2, 4, 5, 3]
        uv = np.array([
            [0.05, 0.05], [0.35, 0.05], [0.35, 0.35], [0.05, 0.35],
            [0.45, 0.05], [0.4503, 0.05], [0.4503, 0.35], [0.45, 0.35],
        ], dtype=np.float64)
        # Without sharp edge, sliver unfolds onto plate
        net_open = A.Net([4, 4], vert, xyz, uv.copy())
        res_open = A.merge_slivers(net_open, 1024)
        self.assertEqual(res_open['merged'], 1)
        self.assertEqual(len(set(net_open.islands())), 1)
        # With marked sharp edge (2, 3), sliver must NOT weld across seam
        net_sharp = A.Net([4, 4], vert, xyz, uv.copy())
        res_sharp = A.merge_slivers(net_sharp, 1024, sharp_edges=[(2, 3)])
        self.assertEqual(res_sharp['merged'], 0)
        self.assertEqual(len(set(net_sharp.islands())), 2)


class OverlapAndFloat32GutterTests(unittest.TestCase):
    def test_intra_island_folded_square_abc_acb_detected_and_rejected(self):
        xyz = np.array([[0, 0, 0], [1, 0, 0], [1, 1, 0], [0, 1, 0]], dtype=np.float64)
        tris = np.array([[0, 1, 2], [0, 2, 3]], dtype=np.int64)
        # Two triangles mapped onto identical footprint ABC and ACB in one island
        folded_uv = np.array([
            [0.10, 0.10], [0.40, 0.10], [0.10, 0.40],
            [0.10, 0.10], [0.10, 0.40], [0.40, 0.10],
        ], dtype=np.float64)
        net = A.Net([3, 3], tris.ravel(), xyz, folded_uv)
        tel = A.measure_uv_layout(net, tex_size=4096)
        self.assertEqual(tel['island_count'], 1)
        self.assertGreaterEqual(tel['intra_overlap_count'], 1)
        self.assertGreaterEqual(tel['tri_overlap_count'], 1)
        self.assertGreaterEqual(tel['overlap_count'], 1)
        for mode in ('passthrough', 'lock', 'pack'):
            with self.subTest(mode=mode):
                with self.assertRaises(ValueError):
                    A.pack_uv_charts(
                        xyz, tris, tex_size=4096, gutter_px=16,
                        authored_uv=folded_uv, authored_mode=mode, preserve_authored_uv=True,
                    )
        # Explicit opt-in flag allows reporting without raising
        ok = A.pack_uv_charts(
            xyz, tris, tex_size=4096, gutter_px=16,
            authored_uv=folded_uv, authored_mode='passthrough', preserve_authored_uv=True,
            allow_invalid_authored=True,
        )
        self.assertGreaterEqual(ok['telemetry']['intra_overlap_count'], 1)

    def test_float32_gutter_rounding_0497_050090625_rejected_at_4k(self):
        # 0.50090625 - 0.497 == 16 / 4096 in float64, but shrinks to 15.999878 px in float32.
        xyz = np.array([
            [0, 0, 0], [1, 0, 0], [1, 1, 0], [0, 1, 0],
            [2, 0, 0], [3, 0, 0], [3, 1, 0], [2, 1, 0],
        ], dtype=np.float64)
        tris = np.array([[0, 1, 2], [0, 2, 3], [4, 5, 6], [4, 6, 7]], dtype=np.int64)
        uv = np.array([
            [0.10, 0.10], [0.497, 0.10], [0.497, 0.40],
            [0.10, 0.10], [0.497, 0.40], [0.10, 0.40],
            [0.50090625, 0.10], [0.90, 0.10], [0.90, 0.40],
            [0.50090625, 0.10], [0.90, 0.40], [0.50090625, 0.40],
        ], dtype=np.float64)
        net = A.Net([3, 3, 3, 3], tris.ravel(), xyz, uv)
        tel = A.measure_uv_layout(net, tex_size=4096)
        self.assertLess(tel['min_gutter_px'], 16.0)
        for mode in ('passthrough', 'lock'):
            with self.subTest(mode=mode):
                with self.assertRaises(ValueError):
                    A.pack_uv_charts(
                        xyz, tris, tex_size=4096, gutter_px=16,
                        authored_uv=uv, authored_mode=mode, preserve_authored_uv=True,
                    )
        # Opt-in allow_invalid_authored=True succeeds and surfaces exact sub-16 float32 gap
        ok = A.pack_uv_charts(
            xyz, tris, tex_size=4096, gutter_px=16,
            authored_uv=uv, authored_mode='passthrough', preserve_authored_uv=True,
            allow_invalid_authored=True,
        )
        self.assertLess(ok['telemetry']['min_gutter_px'], 16.0)


class ConcavePolygonTests(unittest.TestCase):
    def test_concave_u_polygon_true_area_and_uniform_density_beside_unit_square(self):
        # Concave U-shape has exact area 3*3 - 1*2 = 7.0 (naive vertex-0 fan sums to 11.0).
        u_pts = [
            (0.0, 0.0, 0.0), (3.0, 0.0, 0.0), (3.0, 3.0, 0.0), (2.0, 3.0, 0.0),
            (2.0, 1.0, 0.0), (1.0, 1.0, 0.0), (1.0, 3.0, 0.0), (0.0, 3.0, 0.0),
        ]
        sq_pts = [(5.0, 0.0, 0.0), (6.0, 0.0, 0.0), (6.0, 1.0, 0.0), (5.0, 1.0, 0.0)]
        xyz = np.array(u_pts + sq_pts, dtype=np.float64)
        faces = [list(range(8)), [8, 9, 10, 11]]
        res = A.pack_uv_charts(xyz, faces, tex_size=1024, gutter_px=16, verify_raster=True)
        net = res['net']
        tel = res['telemetry']
        # Verify exact ear-clipped 3D areas (7.0 and 1.0)
        p = net.xyz[net.vert[net.tri]]
        tri_w = np.linalg.norm(np.cross(p[:, 1] - p[:, 0], p[:, 2] - p[:, 0]), axis=1) * 0.5
        tri_f = net.face[net.tri[:, 0]]
        self.assertAlmostEqual(float(tri_w[tri_f == 0].sum()), 7.0, places=9)
        self.assertAlmostEqual(float(tri_w[tri_f == 1].sum()), 1.0, places=9)
        # Verify uniform texel density: UV area ratio U / square == 7.0 (zero fan inflation)
        uv_areas = np.abs(net.areas())
        self.assertAlmostEqual(float(uv_areas[0] / uv_areas[1]), 7.0, delta=0.02)
        self.assertLess(tel['texel_density_ratio_max_min'], 1.01)
        self.assertEqual(tel['overlap_count'], 0)
        self.assertEqual(tel['intra_overlap_count'], 0)
        self.assertEqual(tel['raster_overlap_px'], 0)
        self.assertGreaterEqual(tel['min_gutter_px'], 16.0)
        self.assertGreaterEqual(tel['raster_gap_px'], 16)


class _StubAttrData:
    def __init__(self, arr):
        self._arr = np.asarray(arr)

    def __len__(self):
        return len(self._arr)

    def foreach_get(self, name, out):
        out[:] = self._arr.ravel()

    def foreach_set(self, name, vals):
        self._arr = np.asarray(vals, dtype=self._arr.dtype).reshape(self._arr.shape)


class _StubAttr:
    def __init__(self, arr):
        self.data = _StubAttrData(arr)


class _StubAttrs:
    def __init__(self, n_poly):
        self._n_poly = n_poly
        self._map = {}

    def get(self, name):
        return self._map.get(name)

    def new(self, name, kind, domain):
        arr = np.zeros(self._n_poly, dtype=np.int32)
        at = _StubAttr(arr)
        self._map[name] = at
        return at

    def remove(self, at):
        for k, v in list(self._map.items()):
            if v is at:
                del self._map[k]


class _StubCollection:
    def __init__(self, items, fields):
        self._items = items
        self._fields = fields

    def __len__(self):
        return len(self._items)

    def __getitem__(self, idx):
        return self._items[idx]

    def __iter__(self):
        return iter(self._items)

    def foreach_get(self, name, out):
        out[:] = np.asarray(self._fields[name]).ravel()


class _StubPoly:
    def __init__(self, verts, loop_start):
        self.vertices = tuple(verts)
        self.loop_start = loop_start
        self.loop_total = len(verts)
        self.material_index = 0


class _StubUVLayer:
    def __init__(self, uv):
        self.data = _StubAttrData(np.asarray(uv, dtype=np.float32).reshape(-1, 2))


class _StubUVLayers(list):
    @property
    def active(self):
        return self[0] if self else None

    def new(self, name='UVMap'):
        layer = _StubUVLayer(np.zeros((self._n_loops, 2), dtype=np.float32))
        self.append(layer)
        return layer


class _StubMesh:
    def __init__(self, name, co, faces, uv):
        self.name = name
        co = np.asarray(co, dtype=np.float32)
        self.vertices = _StubCollection(list(range(len(co))), {'co': co})
        polys, loop_verts, loop_starts, loop_totals = [], [], [], []
        edge_set = set()
        for f in faces:
            loop_starts.append(len(loop_verts))
            loop_totals.append(len(f))
            polys.append(_StubPoly(f, loop_starts[-1]))
            loop_verts.extend(f)
            for a, b in zip(f, f[1:] + f[:1]):
                edge_set.add((a, b) if a < b else (b, a))
        edges_arr = np.array(sorted(edge_set), dtype=np.int64).reshape(-1, 2)
        self.edges = _StubCollection(list(range(len(edges_arr))), {'vertices': edges_arr})
        self.polygons = _StubCollection(polys, {'loop_start': np.array(loop_starts, dtype=np.int64),
                                                'loop_total': np.array(loop_totals, dtype=np.int64)})
        self.loops = _StubCollection(list(range(len(loop_verts))), {'vertex_index': np.array(loop_verts, dtype=np.int64)})
        tri_loops, tri_polys = [], []
        for fi, f in enumerate(faces):
            s = loop_starts[fi]
            for k in range(1, len(f) - 1):
                tri_loops.append((s, s + k, s + k + 1))
                tri_polys.append(fi)
        self.loop_triangles = _StubCollection(list(range(len(tri_loops))), {
            'loops': np.array(tri_loops, dtype=np.int64).reshape(-1, 3),
            'polygon_index': np.array(tri_polys, dtype=np.int64),
        })
        self.materials = []
        self.attributes = _StubAttrs(len(faces))
        self.uv_layers = _StubUVLayers([_StubUVLayer(uv)])
        self.uv_layers._n_loops = len(loop_verts)

    def calc_loop_triangles(self):
        return None


class _StubObj:
    def __init__(self, name, mesh, props=None):
        self.name = name
        self.data = mesh
        self.matrix_world = np.eye(4, dtype=np.float64)
        self.modifiers = []
        self._props = dict(props or {})

    def get(self, key, default=None):
        return self._props.get(key, default)


def _make_dome_rivet(n=8, r=0.003, h=0.002, offset=(0.2, 0.2, 0.05)):
    ang = np.arange(n, dtype=np.float64) * 2.0 * math.pi / n
    r0 = np.stack((r * np.cos(ang), r * np.sin(ang), np.zeros(n)), axis=1)
    r1 = np.stack((0.7 * r * np.cos(ang), 0.7 * r * np.sin(ang), np.full(n, 0.7 * h)), axis=1)
    co = np.concatenate((r0, r1, np.array([[0.0, 0.0, h]]))) + np.asarray(offset, dtype=np.float64)
    faces = [(k, (k + 1) % n, n + (k + 1) % n, n + k) for k in range(n)]
    faces += [(n + k, n + (k + 1) % n, 2 * n) for k in range(n)]
    return co, faces


class AuthoredEdgeAndStubAtlasTests(unittest.TestCase):
    def test_explicit_all_false_authored_faces_packs_normally(self):
        xyz, tris = make_subdivided_plate(1.5, 1.0, nx=3, ny=2)
        # Provide intentionally out-of-range authored_uv with an explicit all-False authored_faces mask.
        ignored_uv = np.full((len(tris) * 3, 2), 9.0, dtype=np.float64)
        mask = np.zeros(len(tris), dtype=bool)
        res = A.pack_uv_charts(
            xyz, tris, tex_size=1024, gutter_px=16,
            authored_uv=ignored_uv, authored_faces=mask, authored_mode='passthrough',
        )
        self.assertTrue(((res['uv'] > 0.0) & (res['uv'] < 1.0)).all())
        self.assertEqual(res['telemetry']['overlap_count'], 0)

    def _build_stub_hull_with_dome(self, hull_uv_box=(0.05, 0.05, 0.45, 0.45)):
        # Hull plate + one valid dome rivet fastener in one mesh object.
        plate_co = np.array([[0.0, 0.0, 0.0], [1.0, 0.0, 0.0], [1.0, 0.6, 0.0], [0.0, 0.6, 0.0]], dtype=np.float64)
        plate_faces = [(0, 1, 2, 3)]
        dome_co, dome_faces = _make_dome_rivet(offset=(0.5, 0.3, 0.02))
        base = len(plate_co)
        co = np.vstack((plate_co, dome_co))
        faces = plate_faces + [tuple(base + v for v in f) for f in dome_faces]
        # Assign clean non-overlapping authored UVs: hull in hull_uv_box, dome in [0.60, 0.80] x [0.60, 0.80]
        u0, v0, u1, v1 = hull_uv_box
        uv = [(u0, v0), (u1, v0), (u1, v1), (u0, v1)]
        got = A.fastener(dome_co, dome_faces, 1.0)
        self.assertIsNotNone(got)
        for offsets in got['uv']:
            for ox, oy in offsets:
                uv.append((0.70 + 0.08 * float(ox), 0.25 + 0.08 * float(oy)))
        mesh = _StubMesh('hull', co, faces, uv)
        obj = _StubObj('hull', mesh)
        masks = {'hull': np.zeros(len(faces), dtype=bool)}
        return obj, masks, np.asarray(uv, dtype=np.float32)

    def test_atlas_cpu_stub_passthrough_with_dome_fastener_has_zero_unwritten_studs(self):
        from unittest.mock import patch
        obj, masks, authored = self._build_stub_hull_with_dome()
        with patch.object(A, '_moving_or_inside', lambda o: False), patch.object(A, '_open', lambda s, l: 1.0):
            rep = A._atlas([obj], 1024, masks, 1.0, strip=True, authored_uv=True)
        self.assertEqual(rep['method'], 'authored_passthrough')
        self.assertIsNone(rep['strip'])
        self.assertEqual(rep['fasteners'], {'dome': 0, 'hex': 0, 'slot': 0, 'weld': 0})
        self.assertTrue((A._flags(obj.data) == 0).all(), 'no unwritten PAINTED/PARKED stud flags allowed')
        self.assertEqual(rep['overlap_px'], 0)
        self.assertEqual(rep['overlap_count'], 0)
        self.assertGreaterEqual(rep['gap_px'], 16)
        uv_after = A._get(obj.data.uv_layers.active.data, 'uv', np.float32, 2)
        np.testing.assert_array_equal(uv_after, authored)

    def test_atlas_cpu_stub_lock_with_dome_fastener_reserves_strip_and_raises_if_full(self):
        from unittest.mock import patch
        # Case 1: free space available -> dome is folded, strip reserved, UVs written, 0 overlap, >= 16 px gutter
        obj, masks, _ = self._build_stub_hull_with_dome(hull_uv_box=(0.05, 0.05, 0.45, 0.45))
        with patch.object(A, '_moving_or_inside', lambda o: False), patch.object(A, '_open', lambda s, l: 1.0):
            rep = A._atlas([obj], 1024, masks, 1.0, strip=True, authored_uv='lock')
        self.assertEqual(rep['fasteners']['dome'], 1)
        self.assertIsNotNone(rep['strip'])
        self.assertEqual(rep['overlap_px'], 0)
        self.assertGreaterEqual(rep['gap_px'], 16)
        # Verify dome fastener UVs actually landed inside the reserved dome strip cell
        cells = A.strip_cells(1024, rep['strip']['px'], rep['strip']['turned'])
        dome_center = np.array(cells['dome'])
        uv_after = A._get(obj.data.uv_layers.active.data, 'uv', np.float32, 2)
        stud_loops = np.repeat(A._flags(obj.data) > 0, A._get(obj.data.polygons, 'loop_total', np.int64))
        self.assertTrue(stud_loops.any())
        self.assertLessEqual(float(np.abs(uv_after[stud_loops] - dome_center).max()) * 1024.0, A.CELL * 0.5)
        # Case 2: locked authored hull fills [0.02, 0.98]^2 -> no room for STRIP_PX -> must raise ValueError
        obj_full, masks_full, _ = self._build_stub_hull_with_dome(hull_uv_box=(0.02, 0.02, 0.98, 0.98))
        with patch.object(A, '_moving_or_inside', lambda o: False), patch.object(A, '_open', lambda s, l: 1.0):
            with self.assertRaises(ValueError):
                A._atlas([obj_full], 1024, masks_full, 1.0, strip=True, authored_uv='lock')


class NonFiniteValidationTests(unittest.TestCase):
    def test_nan_and_inf_vertices_rejected_in_all_entry_points(self):
        base_xyz = np.array([[0.0, 0.0, 0.0], [1.0, 0.0, 0.0], [0.0, 1.0, 0.0]], dtype=np.float64)
        tris = np.array([[0, 1, 2]], dtype=np.int64)
        good_uv = np.array([[0.1, 0.1], [0.5, 0.1], [0.1, 0.5]], dtype=np.float64)
        for bad_val in (np.nan, np.inf, -np.inf):
            bad_xyz = base_xyz.copy()
            bad_xyz[1, 0] = bad_val
            with self.subTest(bad_val=bad_val):
                with self.assertRaisesRegex(ValueError, 'non-finite'):
                    A.merge_charts(bad_xyz, tris)
                with self.assertRaisesRegex(ValueError, 'non-finite'):
                    A.pack_uv_charts(bad_xyz, tris)
                net = A.Net([3], tris.ravel(), bad_xyz, good_uv.copy())
                with self.assertRaisesRegex(ValueError, 'non-finite'):
                    A.pack_net(net)
                with self.assertRaisesRegex(ValueError, 'non-finite'):
                    A.measure_uv_layout(net)
                with self.assertRaisesRegex(ValueError, 'non-finite'):
                    A.merge_charts_net(net)
                with self.assertRaisesRegex(ValueError, 'non-finite'):
                    A.develop_charts(net)
                with self.assertRaisesRegex(ValueError, 'non-finite'):
                    A.merge_slivers(net, 1024)
        # Non-finite authored_uv and Net.uv in merge_slivers must also raise upfront
        bad_uv = good_uv.copy()
        bad_uv[0, 1] = np.nan
        with self.assertRaisesRegex(ValueError, 'non-finite'):
            A.pack_uv_charts(base_xyz, tris, authored_uv=bad_uv, preserve_authored_uv=True)
        bad_uv_net = A.Net([3], tris.ravel(), base_xyz, bad_uv.copy())
        with self.assertRaisesRegex(ValueError, 'non-finite'):
            A.merge_slivers(bad_uv_net, 1024)
        with self.assertRaisesRegex(ValueError, 'non-finite'):
            A.split_folds(bad_uv_net, np.zeros(1, dtype=np.int64), 1024)


class Float32AndWarpedQuadRegressionTests(unittest.TestCase):
    def test_t_junction_90_angle_rotation_sweep_zero_false_overlaps(self):
        base_xyz = np.array([
            (0, 0, 0), (2, 0, 0), (2, 1, 0), (0, 1, 0),
            (1, 1, 0), (2, 2, 0), (1, 2, 0), (0, 2, 0),
            (3, 0, 0), (3, 1, 0), (3, 2, 0),
        ], dtype=np.float64)
        faces = [
            [0, 1, 2, 3],
            [3, 4, 6, 7],
            [4, 2, 5, 6],
            [1, 8, 9, 2],
            [2, 9, 10, 5],
        ]
        for deg in range(90):
            a = math.radians(deg)
            c, s = math.cos(a), math.sin(a)
            rot = np.array([[c, -s, 0.0], [s, c, 0.0], [0.0, 0.0, 1.0]], dtype=np.float64)
            xyz = base_xyz @ rot.T
            with self.subTest(deg=deg):
                res = A.pack_uv_charts(xyz, faces, tex_size=4096, gutter_px=16)
                tel = res['telemetry']
                self.assertEqual(tel['overlap_count'], 0)
                self.assertEqual(tel['tri_overlap_count'], 0)
                self.assertTrue(np.isfinite(res['uv']).all())

    def test_irregular_warped_8x8_quad_grids_40_seeds_zero_crashes_zero_overlaps(self):
        n = 8
        stride = n + 1
        faces = [
            [i * stride + j, (i + 1) * stride + j, (i + 1) * stride + j + 1, i * stride + j + 1]
            for i in range(n)
            for j in range(n)
        ]
        for noise in (0.02, 0.05, 0.10):
            for seed in range(40):
                rng = np.random.default_rng(1000 * int(round(noise * 100)) + seed)
                xs = np.linspace(0.0, 1.0, stride)
                ys = np.linspace(0.0, 1.0, stride)
                gx, gy = np.meshgrid(xs, ys, indexing='ij')
                # Irregular interior XY jitter (strictly keeping grid order) + Z height noise
                jx = rng.uniform(-0.03, 0.03, size=gx.shape)
                jy = rng.uniform(-0.03, 0.03, size=gy.shape)
                jx[0, :] = jx[-1, :] = 0.0
                jy[:, 0] = jy[:, -1] = 0.0
                gz = rng.normal(0.0, noise, size=gx.shape)
                xyz = np.column_stack(((gx + jx).ravel(), (gy + jy).ravel(), gz.ravel()))
                with self.subTest(noise=noise, seed=seed):
                    res = A.pack_uv_charts(xyz, faces, tex_size=2048, gutter_px=16)
                    tel = res['telemetry']
                    self.assertEqual(tel['overlap_count'], 0)
                    self.assertEqual(tel['tri_overlap_count'], 0)
                    if tel['min_gutter_px'] is not None:
                        self.assertGreaterEqual(tel['min_gutter_px'], 16.0)
                    self.assertTrue(np.isfinite(res['uv']).all())
                    self.assertTrue(((res['uv'] > 0.0) & (res['uv'] < 1.0)).all())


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
