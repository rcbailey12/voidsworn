"""CPU-only unit tests for tools/blender/kits/shared/blender_loader.py (Refs #5349)."""

import importlib.util
import json
import math
from pathlib import Path
import sys
import tempfile
import types
import unittest
from unittest.mock import patch

import numpy as np

SHARED = Path(__file__).resolve().parent
if str(SHARED) not in sys.path:
    sys.path.insert(0, str(SHARED))

import blender_loader as bl  # noqa: E402
import shard_pack as sp  # noqa: E402


class _FakeDomainCollection:
    """Strict Blender RNA collection stand-in verifying add() + bulk foreach_set()."""

    def __init__(self, prop_strides):
        self._prop_strides = dict(prop_strides)
        self.count = 0
        self.buffers = {}
        self.foreach_calls = []

    def __len__(self):
        return self.count

    def add(self, n):
        n = int(n)
        if n < 0:
            raise ValueError("add count must be non-negative")
        self.count += n

    def foreach_set(self, prop, seq):
        if prop not in self._prop_strides:
            raise KeyError(f"Unknown property {prop!r}")
        arr = np.asarray(seq)
        if arr.ndim != 1:
            raise ValueError(f"foreach_set({prop!r}) requires 1D flat buffer, got shape {arr.shape}")
        expected = self.count * self._prop_strides[prop]
        if len(arr) != expected:
            raise ValueError(f"foreach_set({prop!r}) length {len(arr)} != expected {expected}")
        self.buffers[prop] = arr.copy()
        self.foreach_calls.append((prop, arr.dtype.name, len(arr)))


class _FakeAttrData:
    def __init__(self, count, prop, stride):
        self.count = count
        self.prop = prop
        self.stride = stride
        self.values = None
        self.calls = 0

    def __len__(self):
        return self.count

    def foreach_set(self, prop, seq):
        if prop != self.prop:
            raise KeyError(f"Attribute expected foreach_set({self.prop!r}), got {prop!r}")
        arr = np.asarray(seq)
        if arr.ndim != 1:
            raise ValueError(f"Attribute foreach_set requires 1D flat buffer, got {arr.shape}")
        expected = self.count * self.stride
        if len(arr) != expected:
            raise ValueError(f"Attribute foreach_set length {len(arr)} != expected {expected}")
        self.values = arr.copy()
        self.calls += 1


class _FakeAttribute:
    _TYPE_SPEC = {
        "BOOLEAN": ("value", 1),
        "INT": ("value", 1),
        "FLOAT": ("value", 1),
        "FLOAT2": ("vector", 2),
        "FLOAT_VECTOR": ("vector", 3),
        "FLOAT_COLOR": ("color", 4),
    }

    def __init__(self, name, data_type, domain, count):
        if data_type not in self._TYPE_SPEC:
            raise ValueError(f"Unsupported fake attribute type {data_type!r}")
        prop, stride = self._TYPE_SPEC[data_type]
        self.name = name
        self.data_type = data_type
        self.domain = domain
        self.data = _FakeAttrData(count, prop, stride)


class _FakePositionData:
    """Built-in Blender 4.5 'position' attribute backed directly by mesh.vertices['co']."""

    def __init__(self, mesh):
        self._mesh = mesh
        self.calls = 0

    def __len__(self):
        return len(self._mesh.vertices)

    @property
    def values(self):
        return self._mesh.vertices.buffers.get("co")

    def foreach_set(self, prop, seq):
        if prop != "vector":
            raise KeyError(f"Built-in position expected 'vector', got {prop!r}")
        arr = np.asarray(seq, dtype=np.float32)
        if arr.ndim != 1 or len(arr) != len(self._mesh.vertices) * 3:
            raise ValueError(f"Built-in position length mismatch: {arr.shape}")
        self._mesh.vertices.buffers["co"] = arr.copy()
        self.calls += 1


class _FakeBuiltinPositionAttr:
    def __init__(self, mesh):
        self.name = "position"
        self.data_type = "FLOAT_VECTOR"
        self.domain = "POINT"
        self.data = _FakePositionData(mesh)


class _FakeAttributes:
    def __init__(self, mesh, *, extra_builtins=()):
        self._mesh = mesh
        self._items = {"position": _FakeBuiltinPositionAttr(mesh)}
        for bname, btype, bdom in extra_builtins:
            self._items[bname] = _FakeAttribute(bname, btype, bdom, 0)
        self.order = []

    def _domain_count(self, domain):
        if domain == "POINT":
            return len(self._mesh.vertices)
        if domain == "EDGE":
            return len(self._mesh.edges)
        if domain == "FACE":
            return len(self._mesh.polygons)
        if domain == "CORNER":
            return len(self._mesh.loops)
        raise ValueError(f"Unsupported fake attribute domain {domain!r}")

    def get(self, name):
        return self._items.get(name)

    def __getitem__(self, name):
        return self._items[name]

    def __contains__(self, name):
        return name in self._items

    def new(self, name, data_type, domain):
        if name in self._items:
            raise ValueError(f"Duplicate attribute {name!r} already exists on mesh")
        attr = _FakeAttribute(name, data_type, domain, self._domain_count(domain))
        self._items[name] = attr
        self.order.append(name)
        return attr


class _FakeUVLayer:
    def __init__(self, name, n_loops):
        self.name = name
        self.data = _FakeAttrData(n_loops, "uv", 2)


class _FakeUVLayers:
    def __init__(self, mesh):
        self._mesh = mesh
        self._items = {}
        self.order = []

    def get(self, name):
        return self._items.get(name)

    def keys(self):
        return list(self._items.keys())

    def new(self, name="UVMap"):
        if name in self._items:
            raise ValueError(f"Duplicate UV layer {name!r}")
        layer = _FakeUVLayer(name, len(self._mesh.loops))
        self._items[name] = layer
        self.order.append(name)
        return layer

    def __getitem__(self, name):
        return self._items[name]

    def __contains__(self, name):
        return name in self._items


class _FakeMaterial:
    def __init__(self, name):
        self.name = name


class _FakeMaterialsStore:
    def __init__(self):
        self._items = {}

    def get(self, name):
        return self._items.get(name)

    def new(self, name):
        mat = _FakeMaterial(name)
        self._items[name] = mat
        return mat


class _FakeMesh:
    def __init__(self, name, *, reject_ndarray_normals=False, extra_builtins=()):
        self.name = name
        self.vertices = _FakeDomainCollection({"co": 3})
        self.edges = _FakeDomainCollection({"vertices": 2})
        self.loops = _FakeDomainCollection({"vertex_index": 1, "edge_index": 1})
        # Blender 4.5 derives loop_total from loop_start offsets and len(loops); loop_total is read-only.
        self.polygons = _FakeDomainCollection(
            {"loop_start": 1, "use_smooth": 1, "material_index": 1}
        )
        self.materials = []
        self.uv_layers = _FakeUVLayers(self)
        self.attributes = _FakeAttributes(self, extra_builtins=extra_builtins)
        self.update_calls = []
        self.custom_normals = None
        self._reject_ndarray_normals = reject_ndarray_normals

    def derived_loop_total(self):
        n_polys = len(self.polygons)
        if n_polys == 0:
            return np.empty(0, dtype=np.int32)
        starts = self.polygons.buffers["loop_start"].astype(np.int64)
        offsets = np.empty(n_polys + 1, dtype=np.int64)
        offsets[:-1] = starts
        offsets[-1] = len(self.loops)
        return (offsets[1:] - offsets[:-1]).astype(np.int32)

    def update(self, calc_edges=False, calc_edges_loose=False):
        self.update_calls.append((calc_edges, calc_edges_loose))

    def normals_split_custom_set(self, normals):
        if self._reject_ndarray_normals and isinstance(normals, np.ndarray):
            raise TypeError("Expected Python sequence of 3-tuples")
        arr = np.asarray(normals, dtype=np.float32)
        if arr.shape != (len(self.loops), 3):
            raise ValueError(f"Custom normals shape {arr.shape} != ({len(self.loops)}, 3)")
        self.custom_normals = arr.copy()


class _FakeObject:
    def __init__(self, name, data):
        self.name = name
        self.data = data
        self.matrix_world = None
        self.parent = None
        self.props = {}

    def __setitem__(self, key, value):
        self.props[key] = value

    def __getitem__(self, key):
        return self.props[key]


class _FakeCollectionObjects:
    def __init__(self):
        self.linked = []

    def link(self, obj):
        self.linked.append(obj)


class _FakeCollection:
    def __init__(self, name="Collection"):
        self.name = name
        self.objects = _FakeCollectionObjects()


def _make_fake_bpy(*, reject_ndarray_normals=False, extra_builtins=()):
    meshes_created = []
    objects_created = []

    class _MeshesStore:
        def new(self, name):
            m = _FakeMesh(
                name,
                reject_ndarray_normals=reject_ndarray_normals,
                extra_builtins=extra_builtins,
            )
            meshes_created.append(m)
            return m

    class _ObjectsStore:
        def new(self, name, mesh):
            o = _FakeObject(name, mesh)
            objects_created.append(o)
            return o

    col = _FakeCollection("Scene Collection")
    data = types.SimpleNamespace(
        meshes=_MeshesStore(),
        objects=_ObjectsStore(),
        materials=_FakeMaterialsStore(),
        _meshes_created=meshes_created,
        _objects_created=objects_created,
    )
    context = types.SimpleNamespace(scene=types.SimpleNamespace(collection=col))
    return types.SimpleNamespace(data=data, context=context)


def _unit_cube_tris():
    V = np.array([
        [0, 0, 0], [1, 0, 0], [1, 1, 0], [0, 1, 0],
        [0, 0, 1], [1, 0, 1], [1, 1, 1], [0, 1, 1],
    ], dtype=np.float32)
    F = np.array([
        [0, 2, 1], [0, 3, 2],
        [4, 5, 6], [4, 6, 7],
        [0, 1, 5], [0, 5, 4],
        [2, 3, 7], [2, 7, 6],
        [0, 4, 7], [0, 7, 3],
        [1, 2, 6], [1, 6, 5],
    ], dtype=np.int32)
    return V, F


def _unit_cube_quads():
    V = np.array([
        [0, 0, 0], [1, 0, 0], [1, 1, 0], [0, 1, 0],
        [0, 0, 1], [1, 0, 1], [1, 1, 1], [0, 1, 1],
    ], dtype=np.float32)
    F = np.array([
        [0, 3, 2, 1],
        [4, 5, 6, 7],
        [0, 1, 5, 4],
        [2, 3, 7, 6],
        [0, 4, 7, 3],
        [1, 2, 6, 5],
    ], dtype=np.int32)
    return V, F


def _grid_sphere(nu=28, nv=16, seed=29):
    rng = np.random.default_rng(seed)
    verts = [[0.0, 0.0, 1.0]]
    for j in range(1, nv):
        phi = math.pi * j / nv
        sp_j, cp_j = math.sin(phi), math.cos(phi)
        for i in range(nu):
            th = 2.0 * math.pi * i / nu
            r = 1.0 + float(rng.uniform(-0.04, 0.04))
            verts.append([r * sp_j * math.cos(th), r * sp_j * math.sin(th), r * cp_j])
    south = len(verts)
    verts.append([0.0, 0.0, -1.0])
    V = np.asarray(verts, dtype=np.float32)

    def _vid(j, i):
        return 1 + (j - 1) * nu + (i % nu)

    faces = []
    for i in range(nu):
        faces.append([0, _vid(1, i), _vid(1, i + 1)])
    for j in range(1, nv - 1):
        for i in range(nu):
            a, b = _vid(j, i), _vid(j, i + 1)
            c, d = _vid(j + 1, i), _vid(j + 1, i + 1)
            faces.append([a, c, d])
            faces.append([a, d, b])
    for i in range(nu):
        faces.append([south, _vid(nv - 1, i + 1), _vid(nv - 1, i)])
    return V, np.asarray(faces, dtype=np.int32)


def _assert_edge_loop_consistency(testcase, bufs):
    edges = bufs["edges"]
    lvi = bufs["loop_vertex_indices"]
    lei = bufs["loop_edge_indices"]
    starts = bufs["loop_start"]
    totals = bufs["loop_total"]
    for p_idx in range(bufs["n_polygons"]):
        s, t = int(starts[p_idx]), int(totals[p_idx])
        for k in range(t):
            l_cur = s + k
            l_nxt = s + ((k + 1) % t)
            u, v = int(lvi[l_cur]), int(lvi[l_nxt])
            e_uv = tuple(int(x) for x in edges[int(lei[l_cur])])
            testcase.assertEqual(e_uv, (min(u, v), max(u, v)))


class TestBlenderLoader(unittest.TestCase):
    def test_import_and_buffer_prep_without_bpy(self):
        spec = importlib.util.spec_from_file_location("_nobpy_blender_loader", SHARED / "blender_loader.py")
        mod = importlib.util.module_from_spec(spec)
        with patch.dict(sys.modules, {"bpy": None}):
            spec.loader.exec_module(mod)
        self.assertIsNone(mod._bpy_default)
        V, F = _unit_cube_tris()
        bufs = mod.prepare_mesh_buffers({"name": "cpu_cube", "V": V, "F": F})
        self.assertEqual(bufs["n_verts"], 8)
        self.assertEqual(bufs["n_polygons"], 12)
        self.assertEqual(bufs["n_loops"], 36)
        self.assertEqual(bufs["n_edges"], 18)
        with self.assertRaisesRegex(RuntimeError, "bpy is required"):
            mod.load_mesh_to_bpy({"name": "cpu_cube", "V": V, "F": F})

    def test_import_without_numpy_guards_cleanly(self):
        spec = importlib.util.spec_from_file_location("_nonp_blender_loader", SHARED / "blender_loader.py")
        mod = importlib.util.module_from_spec(spec)
        with patch.dict(sys.modules, {"numpy": None, "bpy": None}):
            spec.loader.exec_module(mod)
        with self.assertRaisesRegex(RuntimeError, "numpy is required"):
            mod.prepare_mesh_buffers({"name": "x", "V": [[0, 0, 0]], "F": []})

    def test_full_shard_pack_round_trip_tris_attrs_normals_uvs_hierarchy(self):
        V, F = _unit_cube_tris()
        n_v, n_f, n_l = len(V), len(F), len(F) * 3
        rng = np.random.default_rng(7)
        uv_corner = rng.uniform(0.0, 1.0, size=(n_l, 2)).astype(np.float32)
        raw_n = rng.normal(size=(n_l, 3)).astype(np.float32)
        raw_n /= np.linalg.norm(raw_n, axis=1, keepdims=True)
        sharp = np.array([[0, 1], [4, 5], [7, 3]], dtype=np.int32)
        smooth = np.array([i % 2 == 0 for i in range(n_f)], dtype=np.bool_)
        mat_idx = np.array([i % 2 for i in range(n_f)], dtype=np.int32)
        tf_hull = np.eye(4, dtype=np.float32)
        tf_hull[:3, 3] = [1.5, -2.0, 0.25]

        hull = {
            "name": "z_hull_core",
            "shard": "hull",
            "part_id": "part_hull",
            "parent_id": None,
            "transform": tf_hull,
            "material_slots": ["hull_armor", "hull_trim"],
            "material_index": mat_idx,
            "smooth": smooth,
            "sharp_edges": sharp,
            "V": V,
            "F": F,
            "UV": sp.field_spec(uv_corner, "CORNER", "float32"),
            "N": sp.field_spec(raw_n, "CORNER", "float32"),
            "attrs": {
                "gw_along": sp.field_spec(np.linspace(0.0, 1.0, n_v, dtype=np.float16), "POINT", "float16"),
                "gw_zone": sp.field_spec(np.arange(n_v, dtype=np.uint8), "POINT", "uint8"),
                "panel_id": sp.field_spec(np.arange(n_f, dtype=np.int32), "FACE", "int32"),
                "face_flag": sp.field_spec(np.array([i % 3 == 0 for i in range(n_f)], dtype=np.bool_), "FACE", "bool"),
                "bake_uv2": sp.field_spec(rng.uniform(0.0, 1.0, size=(n_l, 2)).astype(np.float32), "CORNER", "float32", is_uv=True),
                "ps_frame": sp.field_spec(rng.normal(size=(n_l, 3)).astype(np.float32), "CORNER", "float32"),
                "ps_glow": sp.field_spec(rng.uniform(0.0, 1.0, size=(n_v, 4)).astype(np.float32), "POINT", "float32"),
                "tint_rgba8": sp.field_spec(np.full((n_f, 4), 255, dtype=np.uint8), "FACE", "uint8"),
            },
            "meta": {"role": "hull", "pass": 1},
        }

        turret_n = np.tile(np.array([[0.0, 0.0, 1.0]], dtype=np.float32), (n_v, 1))
        turret = {
            "name": "a_turret_mount",
            "shard": "fittings",
            "part_id": "part_turret",
            "parent_id": "part_hull",
            "material_slots": ["hull_trim"],
            "V": V * 0.5,
            "F": F,
            "UV": sp.field_spec(rng.uniform(0.0, 1.0, size=(n_v, 2)).astype(np.float32), "POINT", "float32"),
            "N": sp.field_spec(turret_n, "POINT", "float32"),
            "attrs": {
                "mount_idx": sp.field_spec(np.full(n_f, 7, dtype=np.int16), "FACE", "int16"),
            },
        }

        with tempfile.TemporaryDirectory() as tmp:
            sp.write_shards(tmp, [hull, turret])
            fake_bpy = _make_fake_bpy()
            # Load from shard_dir using ONLY the on-disk shard_pack_manifest.json (no contract passed).
            objs = bl.load_ship_shards_to_bpy(tmp, bpy_mod=fake_bpy, strict_hierarchy=True)

        # Deterministic non-alphabetical mesh_order preserved.
        self.assertEqual([o.name for o in objs], ["z_hull_core", "a_turret_mount"])
        self.assertEqual([o.name for o in fake_bpy.context.scene.collection.objects.linked], ["z_hull_core", "a_turret_mount"])
        hull_obj, turret_obj = objs
        self.assertIsNone(hull_obj.parent)
        self.assertIs(turret_obj.parent, hull_obj)
        self.assertEqual(hull_obj["shard_part_id"], "part_hull")
        self.assertEqual(hull_obj["shard_group"], "hull")
        self.assertEqual(json.loads(hull_obj["shard_meta_json"]), {"pass": 1, "role": "hull"})
        self.assertEqual(turret_obj["shard_parent_id"], "part_hull")
        np.testing.assert_allclose(np.asarray(hull_obj.matrix_world, dtype=np.float32), tf_hull)

        # Shared material slot reused without duplication.
        self.assertEqual([m.name for m in hull_obj.data.materials], ["hull_armor", "hull_trim"])
        self.assertIs(hull_obj.data.materials[1], turret_obj.data.materials[0])

        hm = hull_obj.data
        self.assertEqual(hm.update_calls, [(False, False)])
        self.assertEqual(len(hm.vertices.foreach_calls), 1)
        self.assertEqual(len(hm.edges.foreach_calls), 1)
        self.assertEqual(len(hm.loops.foreach_calls), 2)
        self.assertEqual(len(hm.polygons.foreach_calls), 3)
        np.testing.assert_array_equal(hm.vertices.buffers["co"], V.ravel())
        np.testing.assert_array_equal(hm.loops.buffers["vertex_index"], F.ravel().astype(np.int32))
        np.testing.assert_array_equal(hm.polygons.buffers["loop_start"], np.arange(0, n_l, 3, dtype=np.int32))
        np.testing.assert_array_equal(hm.derived_loop_total(), np.full(n_f, 3, dtype=np.int32))
        np.testing.assert_array_equal(hm.polygons.buffers["use_smooth"], smooth)
        np.testing.assert_array_equal(hm.polygons.buffers["material_index"], mat_idx)

        # Sharp edges round-trip exact edge set.
        edges = hm.edges.buffers["vertices"].reshape(-1, 2)
        sharp_mask = hm.attributes["sharp_edge"].data.values
        self.assertEqual(hm.attributes["sharp_edge"].data_type, "BOOLEAN")
        self.assertEqual(hm.attributes["sharp_edge"].domain, "EDGE")
        got_sharp = {tuple(int(x) for x in e) for e in edges[sharp_mask]}
        want_sharp = {(0, 1), (3, 7), (4, 5)}
        self.assertEqual(got_sharp, want_sharp)

        # Float32 UVs bit-exact.
        uv_layer = hm.uv_layers["UVMap"]
        self.assertEqual(uv_layer.data.values.dtype, np.float32)
        np.testing.assert_array_equal(uv_layer.data.values, uv_corner.ravel())

        # POINT UV on turret expanded to CORNER via loop vertex indices.
        tm = turret_obj.data
        want_turret_uv = turret["UV"]["data"][F.ravel()]
        np.testing.assert_array_equal(tm.uv_layers["UVMap"].data.values, want_turret_uv.ravel())

        # Custom normals dequantized cleanly (int16 quantization max angle error < 1e-3 rad).
        dots = np.sum(hm.custom_normals * raw_n, axis=1)
        self.assertTrue(np.all(dots > 0.9999), f"min dot = {dots.min()}")
        np.testing.assert_allclose(tm.custom_normals, np.tile([0.0, 0.0, 1.0], (n_l, 1)), atol=1e-4)

        # Verify all Layer 0 attribute types, domains, and values.
        expected_attr_types = {
            "bake_uv2": ("FLOAT2", "CORNER", np.float32),
            "face_flag": ("BOOLEAN", "FACE", np.bool_),
            "gw_along": ("FLOAT", "POINT", np.float32),
            "gw_zone": ("INT", "POINT", np.int32),
            "panel_id": ("INT", "FACE", np.int32),
            "ps_frame": ("FLOAT_VECTOR", "CORNER", np.float32),
            "ps_glow": ("FLOAT_COLOR", "POINT", np.float32),
            "tint_rgba8": ("FLOAT_COLOR", "FACE", np.float32),
        }
        for aname, (btype, dom, dt) in expected_attr_types.items():
            attr = hm.attributes[aname]
            self.assertEqual((attr.data_type, attr.domain), (btype, dom), aname)
            self.assertEqual(attr.data.values.dtype, dt, aname)
            self.assertEqual(attr.data.calls, 1, aname)
        np.testing.assert_allclose(hm.attributes["tint_rgba8"].data.values, np.ones(n_f * 4, dtype=np.float32))
        np.testing.assert_array_equal(hm.attributes["panel_id"].data.values, np.arange(n_f, dtype=np.int32))
        np.testing.assert_array_equal(tm.attributes["mount_idx"].data.values, np.full(n_f, 7, dtype=np.int32))

    def test_normals_split_custom_set_fallback_when_ndarray_rejected(self):
        V, F = _unit_cube_tris()
        face_n = np.tile(np.array([[0.0, 1.0, 0.0]], dtype=np.float32), (len(F), 1))
        fake_bpy = _make_fake_bpy(reject_ndarray_normals=True)
        obj = bl.load_mesh_to_bpy(
            {"name": "fallback_normals", "V": V, "F": F, "N": sp.field_spec(face_n, "FACE", "float32")},
            bpy_mod=fake_bpy,
        )
        self.assertEqual(obj.data.custom_normals.shape, (len(F) * 3, 3))
        np.testing.assert_allclose(obj.data.custom_normals, np.tile([0.0, 1.0, 0.0], (len(F) * 3, 1)))

    def test_quads_ragged_ngons_and_explicit_loops(self):
        V, F_quads = _unit_cube_quads()
        n_v, n_p, n_l = len(V), len(F_quads), len(F_quads) * 4
        face_n = np.array([
            [0, 0, -1], [0, 0, 1], [0, -1, 0], [0, 1, 0], [-1, 0, 0], [1, 0, 0],
        ], dtype=np.float32)
        quad_mesh = {
            "name": "quad_cube",
            "V": V,
            "F": F_quads,
            "sharp_edges": np.array([[0, 1], [2, 6]], dtype=np.int32),
            "UV": sp.field_spec(np.zeros((n_l, 2), dtype=np.float32), "CORNER", "float32"),
            "N": sp.field_spec(face_n, "FACE", "float32"),
            "attrs": {
                "quad_id": sp.field_spec(np.arange(n_p, dtype=np.int32), "FACE", "int32"),
                "corner_w": sp.field_spec(np.linspace(0.0, 1.0, n_l, dtype=np.float32), "CORNER", "float32"),
            },
        }
        bufs = bl.prepare_mesh_buffers(quad_mesh)
        self.assertEqual((bufs["n_verts"], bufs["n_edges"], bufs["n_polygons"], bufs["n_loops"]), (8, 12, 6, 24))
        np.testing.assert_array_equal(bufs["loop_start"], np.array([0, 4, 8, 12, 16, 20], dtype=np.int32))
        np.testing.assert_array_equal(bufs["loop_total"], np.full(6, 4, dtype=np.int32))
        _assert_edge_loop_consistency(self, bufs)
        fake_bpy = _make_fake_bpy()
        obj = bl.load_mesh_to_bpy(quad_mesh, bpy_mod=fake_bpy)
        np.testing.assert_array_equal(obj.data.derived_loop_total(), np.full(6, 4, dtype=np.int32))
        np.testing.assert_allclose(obj.data.custom_normals[:4], np.tile([0.0, 0.0, -1.0], (4, 1)))
        np.testing.assert_allclose(obj.data.custom_normals[4:8], np.tile([0.0, 0.0, 1.0], (4, 1)))

        # Ragged mixed triangle + quad + pentagon polygons.
        V_rag = np.array([
            [0, 0, 0], [1, 0, 0], [1, 1, 0], [0, 1, 0],
            [2, 0, 0], [2, 1, 0], [1.5, 1.5, 0],
        ], dtype=np.float32)
        F_rag = [[0, 1, 2], [0, 2, 3, 4], [1, 4, 5, 6, 2]]
        bufs_rag = bl.prepare_mesh_buffers({"name": "mixed_ngons", "V": V_rag, "F": F_rag})
        self.assertEqual((bufs_rag["n_polygons"], bufs_rag["n_loops"]), (3, 12))
        np.testing.assert_array_equal(bufs_rag["loop_start"], np.array([0, 3, 7], dtype=np.int32))
        np.testing.assert_array_equal(bufs_rag["loop_total"], np.array([3, 4, 5], dtype=np.int32))
        _assert_edge_loop_consistency(self, bufs_rag)
        obj_rag = bl.load_mesh_to_bpy({"name": "mixed_ngons", "V": V_rag, "F": F_rag}, bpy_mod=fake_bpy)
        np.testing.assert_array_equal(obj_rag.data.derived_loop_total(), np.array([3, 4, 5], dtype=np.int32))

        # Explicit loop_vertex_indices + loop_start + loop_total matches ragged exactly.
        bufs_exp = bl.prepare_mesh_buffers({
            "name": "mixed_ngons",
            "V": V_rag,
            "loop_vertex_indices": bufs_rag["loop_vertex_indices"],
            "loop_start": bufs_rag["loop_start"],
            "loop_total": bufs_rag["loop_total"],
        })
        for key in ("loop_vertex_indices", "loop_edge_indices", "loop_start", "loop_total", "edges_flat"):
            np.testing.assert_array_equal(bufs_exp[key], bufs_rag[key], key)

    def test_split_oversized_shards_round_trip_and_prefix(self):
        V, F = _grid_sphere(nu=32, nv=20, seed=41)
        n_v, n_f, n_l = len(V), len(F), len(F) * 3
        rng = np.random.default_rng(13)
        mesh = {
            "name": "oversized_hull",
            "shard": "hull",
            "part_id": "oversized_hull",
            "V": V,
            "F": F,
            "sharp_edges": np.array([[0, 1], [1, 2], [2, 3]], dtype=np.int32),
            "UV": sp.field_spec(rng.uniform(0.0, 1.0, size=(n_l, 2)).astype(np.float32), "CORNER", "float32"),
            "N": sp.field_spec(V / np.linalg.norm(V, axis=1, keepdims=True), "POINT", "float32"),
            "attrs": {
                "scute_progress": sp.field_spec(np.linspace(0.0, 1.0, n_v, dtype=np.float16), "POINT", "float16"),
                "face_zone": sp.field_spec((np.arange(n_f) % 4).astype(np.uint8), "FACE", "uint8"),
            },
        }
        with tempfile.TemporaryDirectory() as tmp:
            contract = sp.write_shards(tmp, [mesh], target_bytes=22_000, max_bytes=64_000, prefix="shipA_")
            self.assertGreater(len(contract["shards"]), 1, "Expected oversized mesh to split across multiple shards")
            fake_bpy = _make_fake_bpy()
            objs = bl.load_ship_shards_to_bpy(tmp, prefix="shipA_", bpy_mod=fake_bpy)
        self.assertEqual(len(objs), 1)
        me = objs[0].data
        self.assertEqual(len(me.vertices), n_v)
        self.assertEqual(len(me.polygons), n_f)
        self.assertEqual(len(me.loops), n_l)
        np.testing.assert_array_equal(me.vertices.buffers["co"], V.ravel())
        np.testing.assert_array_equal(me.loops.buffers["vertex_index"], F.ravel().astype(np.int32))
        edges = me.edges.buffers["vertices"].reshape(-1, 2)
        got_sharp = {tuple(int(x) for x in e) for e in edges[me.attributes["sharp_edge"].data.values]}
        self.assertEqual(got_sharp, {(0, 1), (1, 2), (2, 3)})

    def test_tampered_and_stale_shards_rejected_on_load(self):
        V, F = _unit_cube_tris()
        mesh = {"name": "hull_a", "V": V, "F": F}
        with tempfile.TemporaryDirectory() as tmp:
            contract = sp.write_shards(tmp, [mesh])
            shard_path = Path(tmp) / contract["shards"][0]["file"]
            orig_bytes = shard_path.read_bytes()

            # Tamper one byte inside shard file -> SHA-256 check rejects.
            tampered = bytearray(orig_bytes)
            tampered[-1] ^= 0xFF
            shard_path.write_bytes(bytes(tampered))
            with self.assertRaisesRegex(ValueError, "SHA-256 tamper"):
                bl.load_ship_shards_to_bpy(tmp, bpy_mod=_make_fake_bpy())

            # Restore shard and plant a stale leftover matching shard pattern -> rejected.
            shard_path.write_bytes(orig_bytes)
            (Path(tmp) / "g099_p000_stale.npz").write_bytes(orig_bytes)
            with self.assertRaisesRegex(ValueError, "Stale leftover shard"):
                bl.load_ship_shards_to_bpy(tmp, bpy_mod=_make_fake_bpy())

    def test_malformed_inputs_and_nan_rejections(self):
        V, F = _unit_cube_tris()
        n_v, n_f, n_l = len(V), len(F), len(F) * 3

        # NaN / Inf in vertices.
        v_nan = V.copy()
        v_nan[0, 1] = np.nan
        with self.assertRaisesRegex(ValueError, "NaN or infinite"):
            bl.prepare_mesh_buffers({"name": "bad_v", "V": v_nan, "F": F})

        v_inf = V.copy()
        v_inf[0, 2] = np.inf
        with self.assertRaisesRegex(ValueError, "NaN or infinite"):
            bl.prepare_mesh_buffers({"name": "bad_v_inf", "V": v_inf, "F": F})

        # Out-of-range face index and degenerate face.
        f_oob = F.copy()
        f_oob[0, 0] = 99
        with self.assertRaisesRegex(ValueError, "out of range"):
            bl.prepare_mesh_buffers({"name": "bad_f", "V": V, "F": f_oob})

        with self.assertRaisesRegex(ValueError, "consecutive duplicate"):
            bl.prepare_mesh_buffers({"name": "deg_tri", "V": V, "F": np.array([[0, 0, 1]], dtype=np.int32)})

        with self.assertRaisesRegex(ValueError, "duplicate vertices"):
            bl.prepare_mesh_buffers({"name": "deg_quad", "V": V, "F": np.array([[0, 1, 0, 2]], dtype=np.int32)})

        # Mixed-arity batch containing a 4-loop face with opposite duplicate vertices MUST be rejected.
        with self.assertRaisesRegex(ValueError, "duplicate vertices"):
            bl.prepare_mesh_buffers({"name": "deg_mixed_quad", "V": V, "F": [[0, 1, 2], [0, 1, 0, 3]]})

        with self.assertRaisesRegex(ValueError, "duplicate vertices"):
            bl.prepare_mesh_buffers({"name": "deg_mixed_ngon", "V": V, "F": [[0, 1, 2], [0, 1, 2, 0, 4]]})

        with self.assertRaisesRegex(ValueError, "need >= 3|K >= 3"):
            bl.prepare_mesh_buffers({"name": "bad_poly", "V": V, "F": [[0, 1]]})

        # Float16 UV and float16 bake coordinate attr rejected.
        with self.assertRaisesRegex(ValueError, "float32"):
            bl.prepare_mesh_buffers({
                "name": "bad_uv16",
                "V": V,
                "F": F,
                "UV": sp.field_spec(np.zeros((n_l, 2), dtype=np.float16), "CORNER", "float16"),
            })
        with self.assertRaisesRegex(ValueError, "float32"):
            bl.prepare_mesh_buffers({
                "name": "bad_bake_uv16",
                "V": V,
                "F": F,
                "attrs": {"bake_uv": sp.field_spec(np.zeros((n_l, 2), dtype=np.float16), "CORNER", "float16")},
            })

        # NaN UV, zero-length normal, NaN attr, domain mismatch, unsupported attr width.
        uv_nan = np.zeros((n_l, 2), dtype=np.float32)
        uv_nan[0, 0] = np.nan
        with self.assertRaisesRegex(ValueError, "NaN or infinite"):
            bl.prepare_mesh_buffers({"name": "nan_uv", "V": V, "F": F, "UV": sp.field_spec(uv_nan, "CORNER", "float32")})

        n_zero = np.zeros((n_l, 3), dtype=np.float32)
        with self.assertRaisesRegex(ValueError, "zero-length normal"):
            bl.prepare_mesh_buffers({"name": "zero_n", "V": V, "F": F, "N": sp.field_spec(n_zero, "CORNER", "float32")})

        a_nan = np.zeros(n_v, dtype=np.float32)
        a_nan[2] = np.nan
        with self.assertRaisesRegex(ValueError, "NaN or infinite"):
            bl.prepare_mesh_buffers({
                "name": "nan_attr",
                "V": V,
                "F": F,
                "attrs": {"mask": sp.field_spec(a_nan, "POINT", "float32")},
            })

        with self.assertRaisesRegex(ValueError, "requires count"):
            bl.prepare_mesh_buffers({
                "name": "bad_dom",
                "V": V,
                "F": F,
                "attrs": {"bad": sp.field_spec(np.zeros(n_v + 1, dtype=np.float32), "POINT", "float32")},
            })

        with self.assertRaisesRegex(ValueError, "unsupported attribute shape"):
            bl.prepare_mesh_buffers({
                "name": "bad_shape",
                "V": V,
                "F": F,
                "attrs": {"wide": sp.field_spec(np.zeros((n_v, 5), dtype=np.float32), "POINT", "float32")},
            })

        # Sharp edge self-edge and out of range.
        with self.assertRaisesRegex(ValueError, "self-edge"):
            bl.prepare_mesh_buffers({"name": "se_self", "V": V, "F": F, "sharp_edges": np.array([[1, 1]], dtype=np.int32)})
        with self.assertRaisesRegex(ValueError, "out of range"):
            bl.prepare_mesh_buffers({"name": "se_oob", "V": V, "F": F, "sharp_edges": np.array([[0, 99]], dtype=np.int32)})

        # Cyclic parent_id hierarchy rejected.
        m1 = {"name": "m1", "part_id": "p1", "parent_id": "p2", "V": V, "F": F}
        m2 = {"name": "m2", "part_id": "p2", "parent_id": "p1", "V": V, "F": F}
        with tempfile.TemporaryDirectory() as tmp:
            sp.write_shards(tmp, [m1, m2])
            with self.assertRaisesRegex(ValueError, "Cycle detected"):
                bl.load_ship_shards_to_bpy(tmp, bpy_mod=_make_fake_bpy())

    def test_builtin_and_uv_attribute_collisions_rejected_without_corrupting_vertices(self):
        V_tri = np.array([[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]], dtype=np.float32)
        F_tri = np.array([[0, 1, 2]], dtype=np.int32)
        zero_pos = np.zeros((3, 3), dtype=np.float32)

        # Real shard_pack round-trip with a POINT float32 vector named "position" MUST be rejected
        # before touching Blender's built-in "position" attribute or collapsing vertex coordinates.
        pos_mesh = {
            "name": "tri_pos_collision",
            "V": V_tri,
            "F": F_tri,
            "attrs": {"position": sp.field_spec(zero_pos, "POINT", "float32")},
        }
        with tempfile.TemporaryDirectory() as tmp:
            sp.write_shards(tmp, [pos_mesh])
            fake_bpy = _make_fake_bpy()
            with self.assertRaisesRegex(ValueError, "collides with Blender built-in"):
                bl.load_ship_shards_to_bpy(tmp, bpy_mod=fake_bpy)
            self.assertEqual(len(fake_bpy.data._meshes_created), 0)

        # All built-in mesh attributes and dot-prefixed internal attributes rejected in prepare_mesh_buffers.
        for reserved in (
            "position",
            "sharp_edge",
            "material_index",
            "shade_smooth",
            "custom_normal",
            ".edge_verts",
            ".corner_vert",
            ".corner_edge",
            ".hide_vert",
            ".select_face",
        ):
            with self.assertRaisesRegex(ValueError, "collides with Blender built-in"):
                bl.prepare_mesh_buffers({
                    "name": "bad_builtin",
                    "V": V_tri,
                    "F": F_tri,
                    "attrs": {reserved: sp.field_spec(np.zeros(3, dtype=np.float32), "POINT", "float32")},
                })

        # Custom attribute colliding with a UV layer name rejected.
        with self.assertRaisesRegex(ValueError, "collides with UV layer"):
            bl.prepare_mesh_buffers({
                "name": "uv_collision",
                "V": V_tri,
                "F": F_tri,
                "UV": sp.field_spec(np.zeros((3, 2), dtype=np.float32), "CORNER", "float32"),
                "attrs": {"UVMap": sp.field_spec(np.zeros((3, 2), dtype=np.float32), "CORNER", "float32")},
            })

        # UV layer name colliding with a Blender built-in rejected.
        with self.assertRaisesRegex(ValueError, "collides with Blender built-in"):
            bl.prepare_mesh_buffers(
                {
                    "name": "uv_builtin",
                    "V": V_tri,
                    "F": F_tri,
                    "UV": sp.field_spec(np.zeros((3, 2), dtype=np.float32), "CORNER", "float32"),
                },
                uv_layer_name="position",
            )

        # Target Blender mesh exposing an unexpected pre-existing attribute also rejected before write,
        # leaving vertex coordinates intact.
        fake_bpy_extra = _make_fake_bpy(extra_builtins=(("host_builtin", "FLOAT", "POINT"),))
        with self.assertRaisesRegex(ValueError, "collides with existing mesh attribute"):
            bl.load_mesh_to_bpy(
                {
                    "name": "host_collision",
                    "V": V_tri,
                    "F": F_tri,
                    "attrs": {"host_builtin": sp.field_spec(np.ones(3, dtype=np.float32), "POINT", "float32")},
                },
                bpy_mod=fake_bpy_extra,
            )
        me = fake_bpy_extra.data._meshes_created[0]
        np.testing.assert_array_equal(me.vertices.buffers["co"], V_tri.ravel())
        self.assertEqual(me.attributes["position"].data.calls, 0)
        self.assertEqual(me.attributes["host_builtin"].data.calls, 0)


if __name__ == "__main__":
    unittest.main(verbosity=1)
