"""Bundle A1 + geometry_guards AR calibration unit & regression tests (CPU-only, Refs #5344)."""

import ast
import contextlib
import gzip
import importlib.util
import io
import json
import math
from pathlib import Path
import struct
import sys
import tempfile
import types
import unittest
from unittest.mock import patch
import zlib

import numpy as np
from PIL import Image

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
KITS = REPO / "tools" / "blender" / "kits"
SHARED = KITS / "shared"
SHIPS = REPO / "tools" / "blender" / "build_sheets" / "ships"
VFX = REPO / "tools" / "blender" / "vfx"

for _p in (str(HERE), str(SHARED)):
    if _p not in sys.path:
        sys.path.insert(0, _p)

import check_export as CE
import detail_check as DC
import geometry_guards as guards
import interior_trim as IT
import make_micro_libs as ML
import shard_pack as sp


def _load_module(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def _write_glb(path, g, blob):
    js = json.dumps(g, separators=(",", ":")).encode("utf-8")
    js += b" " * (-len(js) % 4)
    blob = blob + b"\0" * (-len(blob) % 4)
    raw = (
        struct.pack("<4sII", b"glTF", 2, 12 + 8 + len(js) + 8 + len(blob))
        + struct.pack("<I4s", len(js), b"JSON")
        + js
        + struct.pack("<I4s", len(blob), b"BIN\0")
        + blob
    )
    Path(path).write_bytes(raw)


class TestLegacyHardCapsRemoved(unittest.TestCase):
    def test_corsair_a17_no_hard_triangle_cap_and_telemetry_on_over_200k(self):
        a17_path = SHIPS / "corsair_A17.py"
        text = a17_path.read_text(encoding="utf-8")
        self.assertNotIn("TRIANGLES = 183072", text)
        self.assertNotIn("count > 199999", text)
        self.assertNotIn("C15 face count drift", text)

        a17 = _load_module("_test_corsair_A17", a17_path)
        self.assertFalse(hasattr(a17, "TRIANGLES"))

        class _FakePropArray:
            def foreach_set(self, _attr, _vals):
                pass

        class _FakeUvLayer:
            def __init__(self):
                self.data = _FakePropArray()

        class _FakeUvLayers:
            def new(self, name="UVMap"):
                return _FakeUvLayer()

        class _FakePolygons:
            def __init__(self, n):
                self._n = n

            def __len__(self):
                return self._n

            def foreach_set(self, _attr, _vals):
                pass

        class _FakeMesh:
            def __init__(self, name):
                self.name = name
                self.polygons = _FakePolygons(0)
                self.uv_layers = _FakeUvLayers()
                self.materials = []

            def from_pydata(self, _v, _e, t):
                self.polygons = _FakePolygons(len(t))

            def update(self):
                pass

            def validate(self, **_kw):
                return False

            def normals_split_custom_set(self, _n):
                pass

        class _FakeObj(dict):
            def __init__(self, name, mesh):
                super().__init__()
                self.name = name
                self.type = "MESH"
                self.data = mesh
                self.parent = None
                self.modifiers = types.SimpleNamespace(new=lambda *_a, **_k: types.SimpleNamespace())

        class _FakeColl:
            def __init__(self):
                self.objects = _FakeCollObjects()

        class _FakeCollObjects(list):
            def link(self, obj):
                self.append(obj)

        fake_bpy = types.ModuleType("bpy")
        fake_bpy.data = types.SimpleNamespace(
            meshes=types.SimpleNamespace(new=lambda name: _FakeMesh(name)),
            objects=types.SimpleNamespace(new=lambda name, mesh: _FakeObj(name, mesh), remove=lambda *_a, **_k: None),
        )
        fake_bpy.context = types.SimpleNamespace(view_layer=types.SimpleNamespace(update=lambda: None))

        v = np.zeros((3, 3), dtype=np.float64)
        t = np.zeros((210_000, 3), dtype=np.int64)
        n = np.zeros((210_000, 3, 3), dtype=np.float64)
        uv = np.zeros((210_000, 3, 2), dtype=np.float64)

        k_stub = types.SimpleNamespace(
            coll=_FakeColl(),
            cin=_FakeColl(),
            xunits={},
            points=[],
            mass=lambda *_a, **_k: None,
            change=lambda *_a, **_k: None,
        )
        kit_stub = types.SimpleNamespace(mat=lambda _name: {})
        buf = io.StringIO()
        with (
            patch.dict(sys.modules, {"bpy": fake_bpy}),
            patch.object(a17, "streams", return_value=[(("pressure_hull", "pressure_hull", "hull", "soot2"), v, t, n, uv)]),
            contextlib.redirect_stdout(buf),
        ):
            a17.install(k_stub, kit_stub)
        self.assertIn("210000", buf.getvalue())

    def test_h9_hybrid_install_no_hard_200k_cap_and_telemetry(self):
        h9_path = SHIPS / "h9_hybrid" / "install.py"
        text = h9_path.read_text(encoding="utf-8")
        self.assertNotIn(">= 200000", text)
        self.assertNotIn("H9 budget exceeded", text)

        h9 = _load_module("_test_h9_install", h9_path)
        n_tris = 250_000

        class _FakeNpz:
            def __enter__(self):
                return {
                    "V": np.zeros((3, 3), dtype=np.float32),
                    "T": np.zeros((n_tris, 3), dtype=np.int32),
                    "keep": np.ones(n_tris, dtype=np.bool_),
                    "owner": np.zeros(n_tris, dtype=np.int32),
                    "pieces": np.array(json.dumps([{"tag": "saddle", "grp": "hull", "role": "hull", "zone": "hgrey", "gate": 30.0}])),
                }

            def __exit__(self, *_a):
                return False

        buf = io.StringIO()
        with patch.object(h9.np, "load", return_value=_FakeNpz()), contextlib.redirect_stdout(buf):
            manifest, _v, t, _owner, _meta = h9.packet("h_vanguard")
        self.assertEqual(manifest["asset"]["extras"]["game_ship"], "h_vanguard")
        self.assertEqual(len(t), n_tris)
        self.assertIn(str(n_tris), buf.getvalue())

    def test_d22_hybrid_install_no_hard_199999_cap_preserves_ship_and_triangle_integrity(self):
        d22_path = SHIPS / "d22_hybrid" / "install.py"
        text = d22_path.read_text(encoding="utf-8")
        self.assertNotIn("> 199999", text)
        self.assertIn("rows['game_ship'] != 'd_boss'", text)
        self.assertIn("lost triangles in the split", text)

        d22 = _load_module("_test_d22_install", d22_path)
        n_tris = 240_000
        per_packet = n_tris // len(d22.PACKETS)
        manifest = {
            "game_ship": "d_boss",
            "triangles": n_tris,
            "objects": {
                pkt: [{"name": f"obj_{pkt}", "count": [3, per_packet, 0]}]
                for pkt in d22.PACKETS
            },
        }
        v = np.zeros((3, 3), dtype=np.float32)
        f = np.zeros((per_packet, 4), dtype=np.int32)
        f[:, 3] = -1
        uv = np.zeros((per_packet, 4, 2), dtype=np.float32)
        e = np.empty((0, 2), dtype=np.int32)

        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            for pkt in d22.PACKETS:
                np.savez(tmp_dir / f"{pkt}.npz", V=v, F=f, UV=uv, E=e)
            (tmp_dir / "D22_23.json").write_text(json.dumps(manifest), encoding="ascii")
            with patch.object(d22, "HERE", tmp_dir):
                objs = d22.objects()
                self.assertEqual(len(objs), len(d22.PACKETS))
                self.assertEqual(sum(len(o["F"]) for o in objs), n_tris)

                # Wrong game_ship still rejected.
                bad_ship = dict(manifest, game_ship="h_vanguard")
                (tmp_dir / "D22_23.json").write_text(json.dumps(bad_ship), encoding="ascii")
                with self.assertRaisesRegex(ValueError, "not the D22 packet"):
                    d22.objects()

                # Triangle count integrity mismatch still rejected.
                bad_tris = dict(manifest, triangles=n_tris + 1)
                (tmp_dir / "D22_23.json").write_text(json.dumps(bad_tris), encoding="ascii")
                with self.assertRaisesRegex(ValueError, "lost triangles in the split"):
                    d22.objects()

    def test_debris_scraps_no_max_tris_or_max_bytes_throws(self):
        src_path = VFX / "build_debris_scraps_1362.py"
        text = src_path.read_text(encoding="utf-8")
        tree = ast.parse(text)
        top_assigns = {
            t.id
            for node in tree.body
            if isinstance(node, ast.Assign)
            for t in node.targets
            if isinstance(t, ast.Name)
        }
        self.assertIn("MIN_TRIS", top_assigns)
        self.assertNotIn("MAX_TRIS", top_assigns)
        self.assertNotIn("MAX_BYTES", top_assigns)
        self.assertNotIn("exceeds file budget", text)

        # Load build_debris_scraps_1362 with stubbed Blender/manifold3d modules (pure CPU) and verify
        # audit_glb accepts > 6000 tris and > 1.8 MB while still rejecting < MIN_TRIS.
        fake_mods = {
            "bpy": types.ModuleType("bpy"),
            "bmesh": types.ModuleType("bmesh"),
            "mathutils": types.ModuleType("mathutils"),
            "mathutils.bvhtree": types.ModuleType("mathutils.bvhtree"),
            "manifold3d": types.ModuleType("manifold3d"),
            "scipy": types.ModuleType("scipy"),
            "scipy.spatial": types.ModuleType("scipy.spatial"),
        }
        fake_mods["mathutils"].Vector = object
        fake_mods["mathutils"].Matrix = object
        fake_mods["mathutils.bvhtree"].BVHTree = object
        fake_mods["scipy.spatial"].cKDTree = object
        with patch.dict(sys.modules, fake_mods):
            mod = _load_module("_test_debris_scraps", src_path)

        png_buf = io.BytesIO()
        Image.new("RGB", (4, 4), (40, 42, 46)).save(png_buf, format="PNG")
        bc_png = png_buf.getvalue()
        orm_buf = io.BytesIO()
        Image.new("RGB", (4, 4), (200, 200, 0)).save(orm_buf, format="PNG")
        orm_png = orm_buf.getvalue()
        # Pad BIN chunk past 1.8 MB so len(glb) > 1_800_000.
        pad_bytes = b"\0" * 1_900_000
        bin_data = bc_png + orm_png + pad_bytes
        gltf = {
            "asset": {"version": "2.0"},
            "buffers": [{"byteLength": len(bin_data)}],
            "bufferViews": [
                {"buffer": 0, "byteOffset": 0, "byteLength": len(bc_png)},
                {"buffer": 0, "byteOffset": len(bc_png), "byteLength": len(orm_png)},
            ],
            "images": [
                {"bufferView": 0, "mimeType": "image/png", "name": "bc"},
                {"bufferView": 1, "mimeType": "image/png", "name": "orm"},
            ],
            "textures": [{"source": 0}, {"source": 1}],
            "materials": [
                {
                    "name": "voidsworn_armor",
                    "pbrMetallicRoughness": {
                        "metallicFactor": 0.0,
                        "roughnessFactor": 1.0,
                        "baseColorTexture": {"index": 0},
                        "metallicRoughnessTexture": {"index": 1},
                    },
                }
            ],
            "meshes": [{"primitives": [{"material": 0}]}],
        }
        with tempfile.TemporaryDirectory() as tmp:
            glb_path = Path(tmp) / "heavy_scrap.glb"
            _write_glb(glb_path, gltf, bin_data)
            self.assertGreater(glb_path.stat().st_size, 1_800_000)

            buf = io.StringIO()
            with (
                patch.object(mod, "_audit_glb_binary_topology", return_value=(12_500, 0, 0, 1)),
                contextlib.redirect_stdout(buf),
            ):
                rec = mod.audit_glb(glb_path, "voidsworn")
            self.assertEqual(rec["triangles"], 12_500)
            self.assertGreater(rec["bytes"], 1_800_000)
            self.assertIn("triangles=12500", buf.getvalue())

            # Below MIN_TRIS still fails.
            with patch.object(mod, "_audit_glb_binary_topology", return_value=(200, 0, 0, 1)):
                with self.assertRaises(RuntimeError):
                    mod.audit_glb(glb_path, "voidsworn")


class TestShardPackAndGeometryGuards(unittest.TestCase):
    def test_shard_pack_report_only_hull_budget_preserves_per_shard_cap(self):
        rng = np.random.default_rng(5344)
        mesh = {
            "name": "big_hull",
            "shard": "hull",
            "V": rng.random((900, 3), dtype=np.float32),
            "F": np.array([[0, 1, 2]], dtype=np.int32),
        }
        with tempfile.TemporaryDirectory() as d:
            c = sp.write_shards(d, [mesh], hull_budget_bytes=2048)
            self.assertTrue(c["budget_exceeded"])
            self.assertIsInstance(c["budget_warning"], str)
            self.assertTrue(sp.verify_contract(d, c)["ok"])
            # Idempotent re-write still has 0 changed bytes.
            c2 = sp.write_shards(d, [mesh], hull_budget_bytes=2048)
            self.assertEqual(c2["changed_bytes"], 0)
            self.assertEqual(c2["arrays_sha256"], c["arrays_sha256"])

            # Per-shard MAX_BYTES still enforced when a single un-splittable 0-face payload exceeds max_bytes.
            bad_zero_face = {
                "name": "unsplittable",
                "shard": "hull",
                "V": rng.random((900, 3), dtype=np.float32),
                "F": np.empty((0, 3), dtype=np.int32),
            }
            with self.assertRaises(ValueError):
                sp.write_shards(d, [bad_zero_face], target_bytes=1024, max_bytes=2048)

    def test_geometry_guards_ar_warn15_fail30_and_drawn_scale(self):
        v_ok = np.array([[0.0, 0.0, 0.0], [1.0, 0.0, 0.0], [0.5, math.sqrt(3) / 2, 0.0]], dtype=np.float64)
        v_14 = np.array([[0.0, 0.0, 0.0], [14.0, 0.0, 0.0], [7.0, 1.0, 0.0]], dtype=np.float64)
        v_15 = np.array([[0.0, 0.0, 0.0], [15.0, 0.0, 0.0], [7.5, 1.0, 0.0]], dtype=np.float64)
        v_mid = np.array([[0.0, 0.0, 0.0], [22.0, 0.0, 0.0], [11.0, 1.0, 0.0]], dtype=np.float64)
        v_30 = np.array([[0.0, 0.0, 0.0], [30.0, 0.0, 0.0], [15.0, 1.0, 0.0]], dtype=np.float64)
        v_bad = np.array([[0.0, 0.0, 0.0], [35.0, 0.0, 0.0], [17.5, 1.0, 0.0]], dtype=np.float64)
        f = np.array([[0, 1, 2]], dtype=np.int64)

        r_ok = guards.check_aspect_ratios(v_ok, f)
        self.assertTrue(r_ok["ok"] and r_ok["warn_count"] == 0 and r_ok["bad_count"] == 0)

        # Exact lower warning boundary AR == 15.0: ok=True, warn_count=1.
        r_15 = guards.check_aspect_ratios(v_15, f)
        self.assertTrue(r_15["ok"])
        self.assertEqual(r_15["worst_ar"], 15.0)
        self.assertEqual(r_15["warn_count"], 1)
        self.assertEqual(r_15["bad_count"], 0)
        self.assertIn("[15, 30)", r_15["warnings"][0])

        r_mid = guards.check_aspect_ratios(v_mid, f)
        self.assertTrue(r_mid["ok"])
        self.assertEqual(r_mid["warn_ar"], 15.0)
        self.assertEqual(r_mid["max_ar"], 30.0)
        self.assertEqual(r_mid["warn_count"], 1)
        self.assertEqual(len(r_mid["warnings"]), 1)
        self.assertEqual(r_mid["bad_count"], 0)

        # Explicit max_ar=15.0: AR == 15.0 and AR = 22.0 fail; AR < 15.0 passes.
        r_15_strict = guards.check_aspect_ratios(v_15, f, max_ar=15.0)
        self.assertFalse(r_15_strict["ok"])
        self.assertEqual(r_15_strict["details"]["fail_count"], 1)
        self.assertEqual(r_15_strict["warn_count"], 0)
        r_14_strict = guards.check_aspect_ratios(v_14, f, max_ar=15.0)
        self.assertTrue(r_14_strict["ok"])
        self.assertEqual(r_14_strict["bad_count"], 0)
        r_mid_strict = guards.check_aspect_ratios(v_mid, f, max_ar=15.0)
        self.assertFalse(r_mid_strict["ok"])
        self.assertEqual(r_mid_strict["bad_count"], 1)

        # Exact upper fail boundary AR == 30.0 and AR = 35.0 both hard-fail under defaults.
        r_30 = guards.check_aspect_ratios(v_30, f)
        self.assertFalse(r_30["ok"])
        self.assertEqual(r_30["worst_ar"], 30.0)
        self.assertEqual(r_30["details"]["fail_count"], 1)
        self.assertEqual(r_30["bad_count"], 1)
        self.assertEqual(r_30["warn_count"], 0)

        r_bad = guards.check_aspect_ratios(v_bad, f)
        self.assertFalse(r_bad["ok"])
        self.assertEqual(r_bad["bad_count"], 1)

        # drawn_scale on surface separation
        v_in = np.array([[0.0, 0.0, 0.0], [1.0, 0.0, 0.0], [0.0, 1.0, 0.0]], dtype=np.float64)
        v_out = v_in + np.array([0.0, 0.0, 0.005], dtype=np.float64)
        self.assertFalse(guards.check_surface_separation(v_out, f, v_in, f, min_dt=0.015, tag="t")["ok"])
        r_scaled = guards.check_surface_separation(v_out, f, v_in, f, min_dt=0.015, drawn_scale=4.0, tag="t")
        self.assertTrue(r_scaled["ok"])
        self.assertAlmostEqual(r_scaled["metric"], 0.020, places=6)


class TestDetailCheckR555AndNative4K(unittest.TestCase):
    def _write_atlas(self, folder, cell, size, *, mode):
        rng = np.random.default_rng(5344)
        if mode == "flat_clay":
            nrm = np.full((size, size, 3), (128, 128, 255), dtype=np.uint8)
            alb = np.full((size, size, 3), 120, dtype=np.uint8)
            orm = np.full((size, size, 3), (255, 140, 128), dtype=np.uint8)
        elif mode == "high_ceiling":
            # High-contrast alternating pattern that blows past every upper ceiling (normal, albedo, rough, grain)
            # while staying far above every lower floor.
            ys, xs = np.mgrid[0:size, 0:size]
            chk = ((xs // 2 + ys // 2) % 2).astype(np.uint8)
            nrm = np.zeros((size, size, 3), dtype=np.uint8)
            nrm[..., 0] = np.where(chk, 240, 16)
            nrm[..., 1] = np.where(chk, 240, 16)
            nrm[..., 2] = 160
            alb = np.repeat(np.where(chk[..., None], 240, 20).astype(np.uint8), 3, axis=2)
            orm = np.zeros((size, size, 3), dtype=np.uint8)
            orm[..., 0] = 255
            orm[..., 1] = np.where((xs + ys) % 2 == 0, 240, 16)
            orm[..., 2] = 128
        else:
            # Moderate detail valid 4K map.
            ys, xs = np.mgrid[0:size, 0:size]
            wave = (((xs // 4) + (ys // 4)) % 2).astype(np.uint8)
            nrm = np.zeros((size, size, 3), dtype=np.uint8)
            nrm[..., 0] = np.where(wave, 148, 108)
            nrm[..., 1] = np.where(wave, 148, 108)
            nrm[..., 2] = 250
            alb = np.repeat(np.where(wave[..., None], 160, 100).astype(np.uint8), 3, axis=2)
            orm = np.full((size, size, 3), (255, 128, 128), dtype=np.uint8)
            orm[..., 1] = np.where((xs // 16) % 2 == 0, 160, 100)
            _ = rng
        Image.fromarray(nrm).save(folder / f"{cell}_hull_normal.png")
        Image.fromarray(alb).save(folder / f"{cell}_hull_albedo.png")
        Image.fromarray(orm).save(folder / f"{cell}_hull_orm.png")

    def test_upper_ceilings_warn_only_and_lower_floors_still_fail(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            # 1) Upper ceilings exceeded -> PASS (rc=0) with WARNING lines!
            hi_dir = root / "hi"
            hi_dir.mkdir()
            self._write_atlas(hi_dir, "H1", 128, mode="high_ceiling")
            sj = hi_dir / "ship.json"
            sj.write_text(json.dumps({"faction": "sunward"}), encoding="utf-8")
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                rc = DC.main(str(hi_dir), "H1", str(sj))
            out = buf.getvalue()
            rec = json.loads((hi_dir / "detail_check.json").read_text(encoding="utf-8"))
            self.assertEqual(rc, 0, out)
            self.assertEqual(rec["verdict"], "PASS")
            self.assertEqual(rec["low"], [])
            self.assertGreaterEqual(len(rec["high"]), 3)
            self.assertEqual(len(rec["warnings"]), len(rec["high"]))
            self.assertIn("WARNING: detail check ceiling", out)
            self.assertEqual(DC.detail_verdict(out), "PASS")

            # 2) Flat clay below lower floors -> FAIL (rc=1) with MEASURED FLOOR MISS!
            lo_dir = root / "lo"
            lo_dir.mkdir()
            self._write_atlas(lo_dir, "L1", 128, mode="flat_clay")
            sj2 = lo_dir / "ship.json"
            sj2.write_text(json.dumps({"faction": "sunward"}), encoding="utf-8")
            buf2 = io.StringIO()
            with contextlib.redirect_stdout(buf2):
                rc2 = DC.main(str(lo_dir), "L1", str(sj2))
            out2 = buf2.getvalue()
            rec2 = json.loads((lo_dir / "detail_check.json").read_text(encoding="utf-8"))
            self.assertEqual(rc2, 1, out2)
            self.assertEqual(rec2["verdict"], "FAIL")
            self.assertTrue(rec2["floor_miss"])
            self.assertIn(DC.FLOOR_MISS, out2.splitlines()[0])

    def test_native_4k_not_downsampled_to_1024(self):
        self.assertGreaterEqual(DC.REF, 2048)
        im_4k = Image.new("RGB", (4096, 4096), (128, 128, 255))
        im_1k = Image.new("RGB", (1024, 1024), (128, 128, 255))
        self.assertEqual(DC._to_ref(im_4k).shape[:2], (4096, 4096))
        self.assertEqual(DC._to_ref(im_1k).shape[:2], (1024, 1024))

        with tempfile.TemporaryDirectory() as tmp:
            d4k = Path(tmp)
            self._write_atlas(d4k, "W4K", 4096, mode="moderate_4k")
            m = DC.measure(str(d4k), "W4K")
            self.assertIsNotNone(m)
            self.assertEqual(m["measured_sizes"]["hull"], [4096, 4096])
            self.assertEqual(m["texels"], 4096 * 4096)

    def test_4k_scaled_radius_preserves_accepted_c12_and_fails_flat_clay_4k(self):
        fix = HERE / "test" / "detail_fixtures" / "C12"
        m1k_masks = {a: np.load(fix / f"C12_{a}_weight.npz")["weight"] for a in ("hull", "parts")}
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            # 1) Baseline 1024 C12 control passes.
            d1k = root / "c12_1024"
            d1k.mkdir()
            for p in fix.glob("*.png"):
                (d1k / p.name).write_bytes(p.read_bytes())
            sj1k = d1k / "ship.json"
            sj1k.write_text(json.dumps({"faction": "chorus"}), encoding="utf-8")
            buf1k = io.StringIO()
            with contextlib.redirect_stdout(buf1k):
                rc1k = DC.main(str(d1k), "C12", str(sj1k), masks=m1k_masks)
            rec1k = json.loads((d1k / "detail_check.json").read_text(encoding="utf-8"))
            self.assertEqual(rc1k, 0, buf1k.getvalue())
            self.assertEqual(rec1k["verdict"], "PASS")
            self.assertEqual(rec1k["measured"]["measured_sizes"], {"hull": [1024, 1024], "parts": [1024, 1024]})

            # 2) Same C12 control upscaled 4x (bilinear) to 4096 keeps consistent contrast and PASSES at native 4K.
            d4k = root / "c12_4096"
            d4k.mkdir()
            for p in fix.glob("*.png"):
                with Image.open(p) as im:
                    im.resize((4096, 4096), Image.BILINEAR).save(d4k / p.name)
            m4k_masks = {a: np.repeat(np.repeat(w, 4, axis=0), 4, axis=1) for a, w in m1k_masks.items()}
            sj4k = d4k / "ship.json"
            sj4k.write_text(json.dumps({"faction": "chorus"}), encoding="utf-8")
            buf4k = io.StringIO()
            with contextlib.redirect_stdout(buf4k):
                rc4k = DC.main(str(d4k), "C12", str(sj4k), masks=m4k_masks)
            rec4k = json.loads((d4k / "detail_check.json").read_text(encoding="utf-8"))
            self.assertEqual(rc4k, 0, buf4k.getvalue())
            self.assertEqual(rec4k["verdict"], "PASS")
            self.assertEqual(rec4k["low"], [])
            self.assertEqual(rec4k["measured"]["measured_sizes"], {"hull": [4096, 4096], "parts": [4096, 4096]})
            # Contrast stays within a tight ratio of 1024 (no 3-4x collapse from unscaled r=3).
            self.assertGreater(rec4k["measured"]["albedo"], rec1k["measured"]["albedo"] * 0.65)
            self.assertGreater(rec4k["measured"]["normal"], rec1k["measured"]["normal"] * 0.65)

            # 3) Flat clay 4096 atlas still hard-fails MEASURED FLOOR MISS.
            clay4k = root / "clay_4096"
            clay4k.mkdir()
            self._write_atlas(clay4k, "CLAY4K", 4096, mode="flat_clay")
            sj_clay = clay4k / "ship.json"
            sj_clay.write_text(json.dumps({"faction": "sunward"}), encoding="utf-8")
            buf_clay = io.StringIO()
            with contextlib.redirect_stdout(buf_clay):
                rc_clay = DC.main(str(clay4k), "CLAY4K", str(sj_clay))
            out_clay = buf_clay.getvalue()
            rec_clay = json.loads((clay4k / "detail_check.json").read_text(encoding="utf-8"))
            self.assertEqual(rc_clay, 1, out_clay)
            self.assertEqual(rec_clay["verdict"], "FAIL")
            self.assertTrue(rec_clay["floor_miss"])
            self.assertIn(DC.FLOOR_MISS, out_clay.splitlines()[0])
            self.assertEqual(rec_clay["measured"]["measured_sizes"]["hull"], [4096, 4096])


class TestCheckExportAndMicroLibs(unittest.TestCase):
    def test_check_export_interior_tint_deviation_is_warning_only(self):
        ship_json = HERE / "ships" / "corsair_A16.json"
        grey = 128
        grey_lin = ((grey / 255.0 + 0.055) / 1.055) ** 2.4
        with tempfile.TemporaryDirectory() as tmp:
            d = Path(tmp)
            with gzip.open(REPO / "godot" / "fx" / "test" / "fixtures" / "C19_51_unbaked.glb.gz") as fh:
                raw = fh.read()
            tmp_glb = d / "_src.glb"
            tmp_glb.write_bytes(raw)
            g, blob = CE.read_glb(str(tmp_glb))
            tmp_glb.unlink()
            g["asset"]["extras"]["unbaked"] = False
            maps = ["C19_51_base.png", "C19_51_orm.png", "C19_51_normal.png"]
            trims = ["trim_base.png", "trim_orm.png", "trim_normal.png", "trim_emission.png"]
            g["images"] = [{"uri": u} for u in maps + trims]
            g["textures"] = [{"source": i} for i in range(len(g["images"]))]
            for u in maps:
                Image.new("RGB", (256, 256), (grey, grey, grey)).save(d / u)
            Image.new("RGB", (8, 8), (grey, grey, grey)).save(d / "trim_base.png")
            Image.new("RGB", (8, 8), (255, 255, 255)).save(d / "trim_orm.png")
            Image.new("RGB", (8, 8), (grey, grey, grey)).save(d / "trim_normal.png")
            Image.new("RGB", (8, 8), (255, 255, 255)).save(d / "trim_emission.png")
            root = next(n for n in g["nodes"] if n.get("name") == "C19_51")
            contract = root["extras"]["voidsworn_destruct"]
            # Albedo 0.09 stays below WALL_MAX (0.11) but deviates far (> TINT_MAX/2 + 0.08) from corsair wall table.
            for m in g["materials"]:
                if m["name"].startswith("C19_51_inside_") and m["name"] != "C19_51_inside_skin":
                    m["pbrMetallicRoughness"] = {
                        "baseColorFactor": [0.09 / grey_lin] * 3 + [1.0],
                        "baseColorTexture": {"index": 3},
                        "metallicRoughnessTexture": {"index": 4},
                        "metallicFactor": 0.0,
                        "roughnessFactor": 1.0,
                    }
                    m["normalTexture"] = {"index": 5}
                    m["occlusionTexture"] = {"index": 4}
                    m["extras"] = {"interior_role": "wall", "interior_zone": "hangar"}
                    contract["interior_roles"][m["name"]] = "wall"
                    m.pop("extensions", None)
                    m["emissiveFactor"] = [0, 0, 0]
            _write_glb(d / "C19_51.glb", g, blob)
            counts = {}
            for n in g["nodes"]:
                ex = n.get("extras") or {}
                if ex.get("kind") and str(n.get("name", "")).startswith("hp_"):
                    counts[ex["kind"]] = counts.get(ex["kind"], 0) + 1
            (d / "manifest_entry.json").write_text(
                json.dumps({"hardpoints": counts, "breaches": counts.get("breach", 0), "cls": "Battle-barge"}),
                encoding="utf-8",
            )
            (d / "C19_51_export.json").write_text(json.dumps({"maps_target": 256}), encoding="utf-8")

            buf = io.StringIO()
            old_argv = sys.argv
            sys.argv = ["check_export.py", str(ship_json), str(d)]
            try:
                with contextlib.redirect_stdout(buf):
                    try:
                        CE.main()
                        rc = 0
                    except SystemExit as exc:
                        rc = exc.code or 0
            finally:
                sys.argv = old_argv
            out = buf.getvalue()
            self.assertEqual(rc, 0, out)
            self.assertIn("WARNING: interior palette:", out)
            self.assertIn("is off the faction table", out)
            self.assertIn("PASS C19_51 game export", out)

        # Bucket C guardrail sanity: map_floor_split still catches under-floor maps and frame_faults still catches collapsed tris.
        under, over = CE.map_floor_split({"a.png": (512, 512), "b.png": (4096, 4096)}, 1024)
        self.assertEqual(under, ["a.png"])
        self.assertEqual(over, ["b.png"])

    def test_make_micro_libs_no_2mib_cap(self):
        self.assertFalse(hasattr(ML, "BIG"))
        src = (HERE / "make_micro_libs.py").read_text(encoding="utf-8")
        self.assertNotIn("over the big file limit", src)

        base = "voidsworn_0_forged_iron"
        doc = json.loads((ML.OUT / "micro_libs.json").read_text(encoding="utf-8"))
        with tempfile.TemporaryDirectory() as tmp:
            d = Path(tmp)
            for kind in "an":
                src_png = ML.OUT / f"{base}_{kind}.png"
                dst_png = d / f"{base}_{kind}.png"
                raw = src_png.read_bytes()
                if kind == "a":
                    pad_data = b"telemetry\x00" + (b"A" * (2 * 1024 * 1024 + 8192))
                    chunk = struct.pack(">I", len(pad_data)) + b"tEXt" + pad_data + struct.pack(">I", zlib.crc32(b"tEXt" + pad_data) & 0xffffffff)
                    raw = raw[:-12] + chunk + raw[-12:]
                dst_png.write_bytes(raw)
                mat = next(m for m in doc["factions"]["sunward"]["materials"] if m["slot"] == 0)
                mat["files"][kind]["sha256"] = ML.digest(dst_png)
            self.assertGreater((d / f"{base}_a.png").stat().st_size, 2 * 1024 * 1024)
            (d / "micro_libs.json").write_text(json.dumps(doc), encoding="utf-8")
            self.assertEqual(ML.check_library(d, only=[base]), [])


if __name__ == "__main__":
    unittest.main(verbosity=2)
