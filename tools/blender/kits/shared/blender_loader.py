"""Stage 3 Phase 0 thin bulk foreach_set Blender shard loader (zero bpy on CPU)."""

import json
from pathlib import Path
import sys

try:
    import numpy as np
except Exception:
    np = None

try:
    import bpy as _bpy_default
except Exception:
    _bpy_default = None

_SHARED_DIR = Path(__file__).resolve().parent
if str(_SHARED_DIR) not in sys.path:
    sys.path.insert(0, str(_SHARED_DIR))

import shard_pack as sp  # noqa: E402

LOADER_SCHEMA = "voidsworn.blender_loader.v1"
DEFAULT_UV_LAYER = "UVMap"
VALID_DOMAINS = sp.VALID_DOMAINS
# Blender 4.5 built-in mesh attributes that custom attributes and UV layers must never overwrite.
RESERVED_BUILTIN_ATTRIBUTES = frozenset({
    "position",
    "sharp_edge",
    "sharp_face",
    "material_index",
    "shade_smooth",
    "custom_normal",
    "crease_vert",
    "crease_edge",
    "bevel_weight_vert",
    "bevel_weight_edge",
    "uv_seam",
    ".edge_verts",
    ".corner_vert",
    ".corner_edge",
    ".hide_vert",
    ".hide_edge",
    ".hide_poly",
    ".hide_face",
    ".select_vert",
    ".select_edge",
    ".select_poly",
    ".select_face",
    ".uv_seam",
})


def _is_reserved_builtin_attr(attr_name):
    return attr_name in RESERVED_BUILTIN_ATTRIBUTES or attr_name.startswith(".")


def _validate_uv_layer_name(layer_name, mesh_name):
    if _is_reserved_builtin_attr(layer_name):
        raise ValueError(
            f"Mesh {mesh_name!r}: UV layer name {layer_name!r} collides with Blender built-in attribute"
        )


def _validate_custom_attr_name(attr_name, mesh_name, uv_layer_names):
    if _is_reserved_builtin_attr(attr_name):
        raise ValueError(
            f"Mesh {mesh_name!r}: custom attribute {attr_name!r} collides with Blender built-in attribute"
        )
    if attr_name in uv_layer_names:
        raise ValueError(
            f"Mesh {mesh_name!r}: custom attribute {attr_name!r} collides with UV layer {attr_name!r}"
        )


def _need_np():
    if np is None:
        raise RuntimeError("numpy is required for blender_loader buffer preparation")
    return np


def _resolve_bpy(bpy_mod=None):
    mod = _bpy_default if bpy_mod is None else bpy_mod
    if mod is None:
        raise RuntimeError("bpy is required to create Blender meshes (run inside Blender or pass bpy_mod=...)")
    return mod


def _as_plain_str(value):
    return str.__str__(value) if isinstance(value, str) else str(value)


def _reject_json_constant(token):
    raise ValueError(f"Non-standard JSON constant rejected: {token!r}")


def _is_safe_shard_filename(name):
    if not isinstance(name, str) or not name:
        return False
    if Path(name).name != name or any(ch in name for ch in ("/", "\\", "..")):
        return False
    return name.endswith(".npz")


def _require_exact_int_1d(raw, label):
    _need_np()
    arr = np.asarray(raw)
    if arr.ndim != 1:
        raise ValueError(f"{label} must be 1D, got shape {arr.shape}")
    if np.issubdtype(arr.dtype, np.bool_):
        raise ValueError(f"{label} must contain integers, got bool")
    if np.issubdtype(arr.dtype, np.integer):
        return arr.astype(np.int64, copy=False)
    if np.issubdtype(arr.dtype, np.floating):
        if not np.all(np.isfinite(arr)):
            raise ValueError(f"{label} contains NaN or infinite values")
        if not np.all(np.trunc(arr) == arr):
            raise ValueError(f"{label} contains non-integer values")
        if arr.size and (float(arr.min()) < -(1 << 53) or float(arr.max()) > (1 << 53)):
            raise ValueError(f"{label} exceeds exact integer range")
        return arr.astype(np.int64)
    raise ValueError(f"{label} must contain exact integers, got dtype {arr.dtype}")


def _cast_finite_float32(raw, label):
    _need_np()
    arr = np.asarray(raw)
    if np.issubdtype(arr.dtype, np.bool_) or not (
        np.issubdtype(arr.dtype, np.floating) or np.issubdtype(arr.dtype, np.integer)
    ):
        raise ValueError(f"{label} must be numeric, got dtype {arr.dtype}")
    a64 = arr.astype(np.float64, copy=False)
    if not np.all(np.isfinite(a64)):
        raise ValueError(f"{label} contains NaN or infinite values")
    f32_max = float(np.finfo(np.float32).max)
    if a64.size and float(np.max(np.abs(a64))) > f32_max:
        raise ValueError(f"{label} overflows float32 finite range")
    with np.errstate(over="ignore"):
        out = a64.astype(np.float32)
    if not np.all(np.isfinite(out)):
        raise ValueError(f"{label} overflows float32 to infinite values")
    return np.ascontiguousarray(out, dtype=np.float32)


def _prepare_loops_and_polygons(mesh_dict, n_verts, name):
    """Normalize uniform (M, K>=3) faces, ragged polygon sequences, or explicit loop buffers."""
    _need_np()
    has_explicit_loops = any(
        mesh_dict.get(k) is not None for k in ("loop_vertex_indices", "loop_start", "loop_total")
    )
    if has_explicit_loops:
        if any(mesh_dict.get(k) is None for k in ("loop_vertex_indices", "loop_start", "loop_total")):
            raise ValueError(
                f"Mesh {name!r}: loop_vertex_indices, loop_start, and loop_total must all be provided together"
            )
        lvi64 = _require_exact_int_1d(mesh_dict["loop_vertex_indices"], f"Mesh {name!r}: loop_vertex_indices")
        lstart64 = _require_exact_int_1d(mesh_dict["loop_start"], f"Mesh {name!r}: loop_start")
        ltotal64 = _require_exact_int_1d(mesh_dict["loop_total"], f"Mesh {name!r}: loop_total")
        if len(lstart64) != len(ltotal64):
            raise ValueError(
                f"Mesh {name!r}: loop_start length {len(lstart64)} != loop_total length {len(ltotal64)}"
            )
        n_polys = len(lstart64)
        n_loops = len(lvi64)
        if n_polys > 0:
            if int(ltotal64.min()) < 3:
                raise ValueError(f"Mesh {name!r}: every polygon must have loop_total >= 3")
            expected_starts = np.empty(n_polys, dtype=np.int64)
            expected_starts[0] = 0
            if n_polys > 1:
                expected_starts[1:] = np.cumsum(ltotal64[:-1])
            if not np.array_equal(lstart64, expected_starts) or int(ltotal64.sum()) != n_loops:
                raise ValueError(f"Mesh {name!r}: loop_start/loop_total are not contiguous over {n_loops} loops")
        elif n_loops != 0:
            raise ValueError(f"Mesh {name!r}: non-empty loop_vertex_indices with 0 polygons")
    else:
        if "F" not in mesh_dict or mesh_dict["F"] is None:
            raise ValueError(f"Mesh {name!r}: missing face array 'F'")
        raw_f = mesh_dict["F"]
        if isinstance(raw_f, np.ndarray) and raw_f.dtype != object:
            if raw_f.ndim != 2 or raw_f.shape[1] < 3:
                raise ValueError(f"Mesh {name!r}: F must have shape (M, K) with K >= 3, got {raw_f.shape}")
            f64 = sp._require_exact_int_array(raw_f, f"Mesh {name!r}: F", expected_ndim=2)
            n_polys, k_verts = f64.shape
            lvi64 = np.ascontiguousarray(f64, dtype=np.int64).ravel()
            ltotal64 = np.full(n_polys, k_verts, dtype=np.int64)
            lstart64 = np.arange(n_polys, dtype=np.int64) * k_verts
        else:
            # Handle Python sequences of uniform or ragged polygons (e.g. mixed tris + quads).
            if isinstance(raw_f, (str, bytes)) or not hasattr(raw_f, "__len__"):
                raise ValueError(f"Mesh {name!r}: F must be a 2D array or sequence of vertex-index polygons")
            if len(raw_f) == 0:
                lvi64 = np.empty(0, dtype=np.int64)
                lstart64 = np.empty(0, dtype=np.int64)
                ltotal64 = np.empty(0, dtype=np.int64)
            else:
                try:
                    arr_try = np.asarray(raw_f)
                except ValueError:
                    arr_try = None
                if arr_try is not None and arr_try.dtype != object and arr_try.ndim == 2:
                    if arr_try.shape[1] < 3:
                        raise ValueError(f"Mesh {name!r}: F must have K >= 3 vertices per face, got {arr_try.shape}")
                    f64 = sp._require_exact_int_array(arr_try, f"Mesh {name!r}: F", expected_ndim=2)
                    n_polys, k_verts = f64.shape
                    lvi64 = np.ascontiguousarray(f64, dtype=np.int64).ravel()
                    ltotal64 = np.full(n_polys, k_verts, dtype=np.int64)
                    lstart64 = np.arange(n_polys, dtype=np.int64) * k_verts
                else:
                    parts = []
                    totals = []
                    for poly_idx, poly in enumerate(raw_f):
                        p64 = _require_exact_int_1d(poly, f"Mesh {name!r}: F[{poly_idx}]")
                        if len(p64) < 3:
                            raise ValueError(
                                f"Mesh {name!r}: polygon {poly_idx} has {len(p64)} verts; need >= 3"
                            )
                        parts.append(p64)
                        totals.append(len(p64))
                    lvi64 = np.concatenate(parts)
                    ltotal64 = np.asarray(totals, dtype=np.int64)
                    lstart64 = np.empty(len(totals), dtype=np.int64)
                    lstart64[0] = 0
                    if len(totals) > 1:
                        lstart64[1:] = np.cumsum(ltotal64[:-1])

    n_loops = len(lvi64)
    n_polys = len(lstart64)
    if n_loops > 0:
        if n_verts <= 0:
            raise ValueError(f"Mesh {name!r}: faces reference vertices but V is empty")
        if int(lvi64.min()) < 0 or int(lvi64.max()) >= n_verts:
            raise ValueError(f"Mesh {name!r}: face vertex index out of range for {n_verts} verts")
        if int(lvi64.max()) > np.iinfo(np.int32).max:
            raise ValueError(f"Mesh {name!r}: vertex index exceeds int32 range")

    # Vectorized edge extraction and loop_edge_indices mapping (zero Python loops).
    if n_loops == 0:
        edges = np.empty((0, 2), dtype=np.int32)
        loop_edge_indices = np.empty(0, dtype=np.int32)
        edge_keys = np.empty(0, dtype=np.int64)
    else:
        next_idx = np.arange(n_loops, dtype=np.int64) + 1
        poly_ends = lstart64 + ltotal64 - 1
        next_idx[poly_ends] = lstart64
        loop_u = lvi64
        loop_v = lvi64[next_idx]
        if np.any(loop_u == loop_v):
            raise ValueError(f"Mesh {name!r}: polygon contains degenerate consecutive duplicate vertex")
        # Catch any duplicate vertex inside EVERY polygon with >= 4 corners (homogeneous or mixed-arity batches).
        # Triangles (3 corners) are already fully covered by the consecutive duplicate check above.
        if n_polys > 0 and np.any(ltotal64 >= 4):
            poly_ids = np.repeat(np.arange(n_polys, dtype=np.int64), ltotal64)
            need_check = ltotal64[poly_ids] >= 4
            p_sub = poly_ids[need_check]
            v_sub = lvi64[need_check]
            order = np.lexsort((v_sub, p_sub))
            p_sorted = p_sub[order]
            v_sorted = v_sub[order]
            if len(p_sorted) > 1 and np.any(
                (p_sorted[1:] == p_sorted[:-1]) & (v_sorted[1:] == v_sorted[:-1])
            ):
                raise ValueError(f"Mesh {name!r}: polygon contains duplicate vertices")

        e_lo = np.minimum(loop_u, loop_v)
        e_hi = np.maximum(loop_u, loop_v)
        stride = max(int(n_verts), 1)
        keys = e_lo * stride + e_hi
        edge_keys, inv = np.unique(keys, return_inverse=True)
        edges = np.column_stack((edge_keys // stride, edge_keys % stride)).astype(np.int32)
        edges = np.ascontiguousarray(edges, dtype=np.int32)
        loop_edge_indices = np.ascontiguousarray(inv, dtype=np.int32)

    return (
        np.ascontiguousarray(lvi64, dtype=np.int32),
        np.ascontiguousarray(lstart64, dtype=np.int32),
        np.ascontiguousarray(ltotal64, dtype=np.int32),
        edges,
        edge_keys,
        loop_edge_indices,
    )


def _prepare_sharp_edge_mask(mesh_dict, n_verts, edge_keys, name):
    """Build contiguous boolean mask aligned 1-to-1 with canonical sorted edges."""
    _need_np()
    n_edges = len(edge_keys)
    mask = np.zeros(n_edges, dtype=np.bool_)
    has_sharp = False

    raw_mask = mesh_dict.get("sharp_edge_mask")
    if raw_mask is not None:
        m_arr = np.asarray(raw_mask)
        if m_arr.ndim != 1 or len(m_arr) != n_edges:
            raise ValueError(
                f"Mesh {name!r}: sharp_edge_mask shape {m_arr.shape} != edge count ({n_edges},)"
            )
        if m_arr.dtype != np.bool_:
            raise ValueError(f"Mesh {name!r}: sharp_edge_mask must have dtype bool, got {m_arr.dtype}")
        mask |= m_arr
        has_sharp = has_sharp or bool(np.any(m_arr))

    raw_edges = mesh_dict.get("sharp_edges")
    if raw_edges is not None:
        se = sp._require_exact_int_array(raw_edges, f"Mesh {name!r}: sharp_edges", expected_ndim=2, last_dim=2)
        if len(se) > 0:
            if int(se.min()) < 0 or int(se.max()) >= n_verts:
                raise ValueError(f"Mesh {name!r}: sharp_edges index out of range for {n_verts} verts")
            if np.any(se[:, 0] == se[:, 1]):
                raise ValueError(f"Mesh {name!r}: sharp_edges contains self-edge (u == v)")
            if n_edges > 0:
                stride = max(int(n_verts), 1)
                s_lo = np.minimum(se[:, 0], se[:, 1])
                s_hi = np.maximum(se[:, 0], se[:, 1])
                s_keys = s_lo * stride + s_hi
                pos = np.searchsorted(edge_keys, s_keys)
                safe_pos = np.minimum(pos, n_edges - 1)
                matched = (pos < n_edges) & (edge_keys[safe_pos] == s_keys)
                if np.any(matched):
                    mask[pos[matched]] = True
                    has_sharp = True

    return np.ascontiguousarray(mask, dtype=np.bool_), has_sharp


def _expected_count_for_domain(domain, n_verts, n_polys, n_loops):
    if domain == "POINT":
        return int(n_verts)
    if domain == "FACE":
        return int(n_polys)
    if domain == "CORNER":
        return int(n_loops)
    raise ValueError(f"Invalid field domain {domain!r}; expected one of {VALID_DOMAINS}")


def _unpack_uv_spec(raw_uv, label, n_verts, n_loops, loop_vertex_indices):
    _need_np()
    if isinstance(raw_uv, dict):
        if "data" not in raw_uv or "domain" not in raw_uv or "dtype" not in raw_uv:
            raise ValueError(f"{label} must declare 'data', 'domain', and 'dtype'")
        domain = _as_plain_str(raw_uv["domain"])
        if domain not in ("POINT", "CORNER"):
            raise ValueError(f"{label}: UV domain must be 'POINT' or 'CORNER', got {domain!r}")
        dt_name = sp._canonical_dtype_name(raw_uv["dtype"])
        if dt_name != "float32":
            raise ValueError(f"{label}: UV coordinates must use float32; refusing {dt_name!r}")
        arr = np.asarray(raw_uv["data"])
        if arr.dtype != np.float32:
            raise ValueError(f"{label}: UV array dtype must be float32, got {arr.dtype.name!r}")
    else:
        arr = np.asarray(raw_uv)
        if arr.dtype != np.float32:
            raise ValueError(f"{label}: UV array dtype must be float32, got {arr.dtype.name!r}")
        if arr.ndim != 2 or arr.shape[1] != 2:
            raise ValueError(f"{label}: UV must have shape (K, 2), got {arr.shape}")
        if arr.shape[0] == n_loops:
            domain = "CORNER"
        elif arr.shape[0] == n_verts:
            domain = "POINT"
        else:
            raise ValueError(
                f"{label}: UV row count {arr.shape[0]} matches neither loops ({n_loops}) nor verts ({n_verts})"
            )

    if arr.ndim != 2 or arr.shape[1] != 2:
        raise ValueError(f"{label}: UV must have shape (K, 2), got {arr.shape}")
    if not np.all(np.isfinite(arr)):
        raise ValueError(f"{label}: UV contains NaN or infinite values")

    expected = n_verts if domain == "POINT" else n_loops
    if arr.shape[0] != expected:
        raise ValueError(f"{label}: domain {domain} requires count {expected}, got shape {arr.shape}")
    if domain == "POINT":
        corner_uv = arr[loop_vertex_indices] if n_loops > 0 else np.empty((0, 2), dtype=np.float32)
    else:
        corner_uv = arr
    return np.ascontiguousarray(corner_uv, dtype=np.float32).ravel(), domain


def _unpack_normals(raw_n, label, n_verts, n_polys, n_loops, loop_vertex_indices, loop_total):
    _need_np()
    if isinstance(raw_n, dict):
        if "data" not in raw_n or "domain" not in raw_n or "dtype" not in raw_n:
            raise ValueError(f"{label} must declare 'data', 'domain', and 'dtype'")
        domain = _as_plain_str(raw_n["domain"])
        if domain not in VALID_DOMAINS:
            raise ValueError(f"{label}: invalid normals domain {domain!r}; expected one of {VALID_DOMAINS}")
        dt_name = sp._canonical_dtype_name(raw_n["dtype"])
        arr = np.asarray(raw_n["data"])
        if arr.dtype != np.dtype(dt_name):
            raise ValueError(f"{label}: array dtype {arr.dtype.name!r} != declared dtype {dt_name!r}")
    else:
        arr = np.asarray(raw_n)
        if arr.ndim != 2 or arr.shape[1] != 3:
            raise ValueError(f"{label}: N must have shape (K, 3), got {arr.shape}")
        if arr.dtype == np.int16:
            dt_name = "int16"
        elif arr.dtype == np.float32:
            dt_name = "float32"
        else:
            raise ValueError(f"{label}: N dtype must be 'float32' or 'int16', got {arr.dtype.name!r}")
        if arr.shape[0] == n_loops:
            domain = "CORNER"
        elif arr.shape[0] == n_verts:
            domain = "POINT"
        elif arr.shape[0] == n_polys:
            domain = "FACE"
        else:
            raise ValueError(
                f"{label}: N count {arr.shape[0]} matches none of loops ({n_loops}), verts ({n_verts}), faces ({n_polys})"
            )

    if arr.ndim != 2 or arr.shape[1] != 3:
        raise ValueError(f"{label}: N must have shape (K, 3), got {arr.shape}")
    expected = _expected_count_for_domain(domain, n_verts, n_polys, n_loops)
    if arr.shape[0] != expected:
        raise ValueError(f"{label}: domain {domain} requires count {expected}, got shape {arr.shape}")

    if dt_name == "int16":
        n_unit = sp.dequantize_normals(arr)
    elif dt_name == "float32":
        n64 = arr.astype(np.float64, copy=False)
        if not np.all(np.isfinite(n64)):
            raise ValueError(f"{label}: normals contain NaN or infinite values")
        if len(n64) == 0:
            n_unit = np.empty((0, 3), dtype=np.float32)
        else:
            lens = np.linalg.norm(n64, axis=1)
            if np.any(lens <= 1e-12):
                raise ValueError(f"{label}: zero-length normal rejected")
            n_unit = (n64 / lens[:, None]).astype(np.float32)
    else:
        raise ValueError(f"{label}: N dtype must be 'float32' or 'int16', got {dt_name!r}")

    n_unit = np.ascontiguousarray(n_unit, dtype=np.float32)
    vertex_normals = n_unit if domain == "POINT" else None
    if n_loops == 0:
        corner_normals = np.empty((0, 3), dtype=np.float32)
    elif domain == "CORNER":
        corner_normals = n_unit
    elif domain == "POINT":
        corner_normals = np.ascontiguousarray(n_unit[loop_vertex_indices], dtype=np.float32)
    else:
        corner_normals = np.ascontiguousarray(np.repeat(n_unit, loop_total, axis=0), dtype=np.float32)
    return corner_normals, domain, vertex_normals


def _prepare_attribute(key, spec, label, n_verts, n_polys, n_loops):
    _need_np()
    if not isinstance(spec, dict) or "data" not in spec or "domain" not in spec or "dtype" not in spec:
        raise ValueError(f"{label} must be a dict declaring 'data', 'domain', and 'dtype'")
    domain = _as_plain_str(spec["domain"])
    if domain not in VALID_DOMAINS:
        raise ValueError(f"{label}: invalid domain {domain!r}; expected one of {VALID_DOMAINS}")
    dt_name = sp._canonical_dtype_name(spec["dtype"])
    arr = np.asarray(spec["data"])
    if arr.dtype != np.dtype(dt_name):
        raise ValueError(f"{label}: array dtype {arr.dtype.name!r} != declared dtype {dt_name!r}")

    if sp._is_uv_or_bake_coord(key, spec) and dt_name != "float32":
        raise ValueError(f"{label}: UV and bake coordinates must use float32; refusing {dt_name!r}")
    if dt_name == "float16" and sp._forbids_float16_bake_vector(key, spec, shape=arr.shape):
        raise ValueError(f"{label}: multi-component bake attribute refuses float16")

    if np.issubdtype(arr.dtype, np.floating) and not np.all(np.isfinite(arr)):
        raise ValueError(f"{label} contains NaN or infinite values")

    expected = _expected_count_for_domain(domain, n_verts, n_polys, n_loops)
    if arr.ndim < 1 or arr.shape[0] != expected:
        raise ValueError(f"{label}: domain {domain} requires count {expected}, got shape {arr.shape}")

    if arr.ndim == 1 or (arr.ndim == 2 and arr.shape[1] == 1):
        comps = 1
        flat_src = arr.reshape(expected)
        if dt_name == "bool":
            bpy_type, prop, flat = "BOOLEAN", "value", np.ascontiguousarray(flat_src, dtype=np.bool_)
        elif dt_name in ("uint8", "int16", "int32"):
            bpy_type, prop, flat = "INT", "value", np.ascontiguousarray(flat_src, dtype=np.int32)
        elif dt_name in ("float16", "float32"):
            bpy_type, prop, flat = "FLOAT", "value", np.ascontiguousarray(flat_src, dtype=np.float32)
        else:
            raise ValueError(f"{label}: unsupported scalar dtype {dt_name!r}")
    elif arr.ndim == 2 and arr.shape[1] == 2:
        comps = 2
        if dt_name not in ("float16", "float32"):
            raise ValueError(f"{label}: FLOAT2 attribute requires float dtype, got {dt_name!r}")
        bpy_type, prop = "FLOAT2", "vector"
        flat = np.ascontiguousarray(arr, dtype=np.float32).ravel()
    elif arr.ndim == 2 and arr.shape[1] == 3:
        comps = 3
        if dt_name not in ("float16", "float32"):
            raise ValueError(f"{label}: FLOAT_VECTOR attribute requires float dtype, got {dt_name!r}")
        bpy_type, prop = "FLOAT_VECTOR", "vector"
        flat = np.ascontiguousarray(arr, dtype=np.float32).ravel()
    elif arr.ndim == 2 and arr.shape[1] == 4:
        comps = 4
        if dt_name in ("float16", "float32"):
            bpy_type, prop = "FLOAT_COLOR", "color"
            flat = np.ascontiguousarray(arr, dtype=np.float32).ravel()
        elif dt_name == "uint8":
            bpy_type, prop = "FLOAT_COLOR", "color"
            flat = np.ascontiguousarray(arr.astype(np.float32) / 255.0, dtype=np.float32).ravel()
        else:
            raise ValueError(f"{label}: FLOAT_COLOR attribute requires float or uint8 dtype, got {dt_name!r}")
    else:
        raise ValueError(f"{label}: unsupported attribute shape {arr.shape}")

    return {
        "name": key,
        "domain": domain,
        "bpy_type": bpy_type,
        "prop": prop,
        "source_dtype": dt_name,
        "target_dtype": flat.dtype.name,
        "components": comps,
        "count": expected,
        "data": flat,
    }


def prepare_mesh_buffers(mesh_dict, *, name=None, uv_layer_name=DEFAULT_UV_LAYER):
    """Validate and prepare contiguous bulk foreach_set buffers with zero bpy dependency."""
    _need_np()
    if not isinstance(mesh_dict, dict):
        raise ValueError("mesh_dict must be a dict")
    mesh_name = _as_plain_str(name if name is not None else mesh_dict.get("name", "")).strip()
    if not mesh_name:
        raise ValueError("Mesh must have a non-empty 'name'")

    if "V" not in mesh_dict or mesh_dict["V"] is None:
        raise ValueError(f"Mesh {mesh_name!r}: missing vertex array 'V'")
    raw_v = np.asarray(mesh_dict["V"])
    if raw_v.ndim != 2 or raw_v.shape[1] != 3:
        raise ValueError(f"Mesh {mesh_name!r}: V must have shape (N, 3), got {raw_v.shape}")
    vertices = _cast_finite_float32(raw_v, f"Mesh {mesh_name!r}: V")
    n_verts = len(vertices)
    vertices_flat = np.ascontiguousarray(vertices, dtype=np.float32).ravel()

    (
        loop_vertex_indices,
        loop_start,
        loop_total,
        edges,
        edge_keys,
        loop_edge_indices,
    ) = _prepare_loops_and_polygons(mesh_dict, n_verts, mesh_name)
    n_loops = len(loop_vertex_indices)
    n_polys = len(loop_start)
    n_edges = len(edges)
    edges_flat = np.ascontiguousarray(edges, dtype=np.int32).ravel()

    sharp_edge_mask, has_sharp_edges = _prepare_sharp_edge_mask(mesh_dict, n_verts, edge_keys, mesh_name)

    raw_slots = mesh_dict.get("material_slots")
    if raw_slots is None:
        material_slots = ["default"] if n_polys > 0 else []
    else:
        material_slots = [_as_plain_str(s) for s in raw_slots]
        if any(not s.strip() for s in material_slots):
            raise ValueError(f"Mesh {mesh_name!r}: material_slots cannot contain blank names")
        if n_polys > 0 and len(material_slots) == 0:
            raise ValueError(f"Mesh {mesh_name!r}: material_slots cannot be empty when mesh has polygons")

    raw_mat_idx = mesh_dict.get("material_index")
    if raw_mat_idx is None:
        if n_polys > 0 and len(material_slots) > 1:
            raise ValueError(f"Mesh {mesh_name!r}: material_index is required when multiple material_slots exist")
        material_index = np.zeros(n_polys, dtype=np.int32)
    else:
        mi64 = _require_exact_int_1d(raw_mat_idx, f"Mesh {mesh_name!r}: material_index")
        if len(mi64) != n_polys:
            raise ValueError(f"Mesh {mesh_name!r}: material_index length {len(mi64)} != polygon count {n_polys}")
        if n_polys > 0 and (int(mi64.min()) < 0 or int(mi64.max()) >= len(material_slots)):
            raise ValueError(
                f"Mesh {mesh_name!r}: material_index out of range for {len(material_slots)} material_slots"
            )
        material_index = np.ascontiguousarray(mi64, dtype=np.int32)

    raw_smooth = mesh_dict.get("use_smooth") if "use_smooth" in mesh_dict else mesh_dict.get("smooth")
    if raw_smooth is None:
        use_smooth = np.ones(n_polys, dtype=np.bool_)
    else:
        sm = np.asarray(raw_smooth)
        if sm.ndim != 1 or len(sm) != n_polys:
            raise ValueError(f"Mesh {mesh_name!r}: smooth length {sm.shape} != polygon count {n_polys}")
        if sm.dtype != np.bool_:
            raise ValueError(f"Mesh {mesh_name!r}: smooth must have dtype bool, got {sm.dtype}")
        use_smooth = np.ascontiguousarray(sm, dtype=np.bool_)

    raw_tf = mesh_dict.get("transform")
    if raw_tf is None:
        transform = np.eye(4, dtype=np.float32)
    else:
        tf_arr = np.asarray(raw_tf)
        if tf_arr.shape != (4, 4):
            raise ValueError(f"Mesh {mesh_name!r}: transform must be finite (4, 4), got {tf_arr.shape}")
        transform = _cast_finite_float32(tf_arr, f"Mesh {mesh_name!r}: transform")
    transform_rows = tuple(tuple(float(v) for v in row) for row in transform.tolist())

    uv_layers = {}
    uv_flat = None
    uv_domain = None
    if mesh_dict.get("UV") is not None:
        primary_name = _as_plain_str(uv_layer_name).strip() or DEFAULT_UV_LAYER
        _validate_uv_layer_name(primary_name, mesh_name)
        uv_flat, uv_domain = _unpack_uv_spec(
            mesh_dict["UV"], f"Mesh {mesh_name!r}: UV", n_verts, n_loops, loop_vertex_indices
        )
        uv_layers[primary_name] = uv_flat

    extra_uvs = mesh_dict.get("uv_layers")
    if extra_uvs is not None:
        if not isinstance(extra_uvs, dict):
            raise ValueError(f"Mesh {mesh_name!r}: uv_layers must be a dict")
        for layer_k, layer_spec in sorted(extra_uvs.items(), key=lambda kv: _as_plain_str(kv[0])):
            lname = _as_plain_str(layer_k).strip()
            if not lname:
                raise ValueError(f"Mesh {mesh_name!r}: uv_layers contains blank layer name")
            _validate_uv_layer_name(lname, mesh_name)
            if lname in uv_layers:
                raise ValueError(f"Mesh {mesh_name!r}: duplicate UV layer name {lname!r}")
            l_flat, _ = _unpack_uv_spec(
                layer_spec, f"Mesh {mesh_name!r}: uv_layers[{lname!r}]", n_verts, n_loops, loop_vertex_indices
            )
            uv_layers[lname] = l_flat
            if uv_flat is None:
                uv_flat = l_flat

    corner_normals = None
    normals_domain = None
    vertex_normals = None
    if mesh_dict.get("N") is not None:
        corner_normals, normals_domain, vertex_normals = _unpack_normals(
            mesh_dict["N"],
            f"Mesh {mesh_name!r}: N",
            n_verts,
            n_polys,
            n_loops,
            loop_vertex_indices,
            loop_total,
        )

    raw_attrs = mesh_dict.get("attrs") or {}
    if not isinstance(raw_attrs, dict):
        raise ValueError(f"Mesh {mesh_name!r}: attrs must be a dict")
    uv_layer_names = frozenset(uv_layers.keys())
    attributes = {}
    for k, spec in sorted(raw_attrs.items(), key=lambda kv: _as_plain_str(kv[0])):
        key = _as_plain_str(k)
        if not key.strip():
            raise ValueError(f"Mesh {mesh_name!r}: attribute name cannot be blank")
        _validate_custom_attr_name(key, mesh_name, uv_layer_names)
        if key in attributes:
            raise ValueError(f"Mesh {mesh_name!r}: duplicate attribute name {key!r}")
        attributes[key] = _prepare_attribute(
            key, spec, f"Mesh {mesh_name!r}: attr {key!r}", n_verts, n_polys, n_loops
        )

    part_id = _as_plain_str(mesh_dict.get("part_id", mesh_name)).strip()
    if not part_id:
        raise ValueError(f"Mesh {mesh_name!r}: part_id must be non-empty")
    parent_raw = mesh_dict.get("parent_id")
    if parent_raw is None:
        parent_id = None
    else:
        parent_id = _as_plain_str(parent_raw).strip()
        if not parent_id:
            raise ValueError(f"Mesh {mesh_name!r}: parent_id cannot be blank when provided")
        if parent_id == part_id:
            raise ValueError(f"Mesh {mesh_name!r}: parent_id cannot equal part_id")

    shard_group = _as_plain_str(mesh_dict.get("shard", "default")).strip() or "default"
    meta = sp._validate_canonical_meta_dict(mesh_dict.get("meta"), path=f"Mesh {mesh_name!r}: meta")

    return {
        "schema": LOADER_SCHEMA,
        "name": mesh_name,
        "part_id": part_id,
        "parent_id": parent_id,
        "shard": shard_group,
        "meta": meta,
        "n_verts": n_verts,
        "n_edges": n_edges,
        "n_loops": n_loops,
        "n_polygons": n_polys,
        "vertices": vertices,
        "vertices_flat": vertices_flat,
        "edges": edges,
        "edges_flat": edges_flat,
        "loop_vertex_indices": loop_vertex_indices,
        "loop_edge_indices": loop_edge_indices,
        "loop_start": loop_start,
        "loop_total": loop_total,
        "sharp_edge_mask": sharp_edge_mask,
        "has_sharp_edges": has_sharp_edges,
        "use_smooth": use_smooth,
        "material_slots": material_slots,
        "material_index": material_index,
        "transform": transform,
        "transform_rows": transform_rows,
        "uv_flat": uv_flat,
        "uv_domain": uv_domain,
        "uv_layers": uv_layers,
        "corner_normals": corner_normals,
        "normals_domain": normals_domain,
        "vertex_normals": vertex_normals,
        "attributes": attributes,
    }


def resolve_manifest_path(shard_dir, *, prefix="", manifest_path=None):
    """Resolve (shard_dir_path, manifest_file_path) from a directory or explicit manifest path."""
    target = Path(shard_dir)
    if manifest_path is not None:
        mp = Path(manifest_path)
        root = target if target.is_dir() else mp.parent
        if not mp.is_file():
            raise FileNotFoundError(f"Shard manifest not found: {mp}")
        return root, mp
    if target.is_file() and target.suffix.lower() == ".json":
        return target.parent, target
    if not target.is_dir():
        raise FileNotFoundError(f"Shard directory not found: {target}")

    expected = target / f"{prefix}{sp.MANIFEST_SUFFIX}"
    if expected.is_file():
        return target, expected
    if not prefix:
        candidates = sorted(p for p in target.glob(f"*{sp.MANIFEST_SUFFIX}") if p.is_file())
        if len(candidates) == 1:
            return target, candidates[0]
        if len(candidates) > 1:
            names = [c.name for c in candidates]
            raise ValueError(f"Multiple shard manifests in {target}; specify prefix or manifest_path: {names}")
        for fallback in ("manifest.json", "pack.json"):
            fp = target / fallback
            if fp.is_file():
                return target, fp
    raise FileNotFoundError(f"Shard manifest {expected.name!r} not found in {target}")


def load_shard_contract(shard_dir, *, prefix="", manifest_path=None, max_bytes=sp.MAX_BYTES, check_file_hash=True):
    """Read a shard_pack manifest from disk and hydrate compact manifest entries for full verification."""
    root, mp = resolve_manifest_path(shard_dir, prefix=prefix, manifest_path=manifest_path)
    doc = json.loads(mp.read_text(encoding="utf-8"), parse_constant=_reject_json_constant)
    if not isinstance(doc, dict) or doc.get("schema") != sp.MANIFEST_SCHEMA:
        raise ValueError(f"Invalid shard manifest schema in {mp}: expected {sp.MANIFEST_SCHEMA!r}")
    if int(doc.get("format_version", -1)) != sp.FORMAT_VERSION:
        raise ValueError(
            f"Unsupported shard manifest format_version {doc.get('format_version')!r} in {mp}"
        )
    raw_shards = doc.get("shards")
    if not isinstance(raw_shards, list) or not raw_shards:
        raise ValueError(f"Shard manifest {mp} contains no shard entries")

    cap = min(int(max_bytes), int(doc.get("max_bytes", max_bytes)))
    needs_hydration = any(
        not isinstance(rec, dict) or "bytes" not in rec or "meshes" not in rec for rec in raw_shards
    )
    if not needs_hydration:
        return root, doc

    hydrated_shards = []
    total_bytes = 0
    for idx, rec in enumerate(raw_shards):
        if not isinstance(rec, dict):
            raise ValueError(f"Shard manifest {mp}: entry {idx} must be a dict")
        fname = rec.get("file")
        if not _is_safe_shard_filename(fname):
            raise ValueError(f"Shard manifest {mp}: invalid shard filename {fname!r}")
        fpath = root / fname
        if not fpath.is_file():
            raise FileNotFoundError(f"Missing shard file: {fpath}")
        data = fpath.read_bytes()
        size = len(data)
        if size > cap:
            raise ValueError(f"Oversize shard {fname}: {size} > {cap} bytes")
        if check_file_hash:
            if not rec.get("sha256"):
                raise ValueError(f"Shard manifest {mp}: entry {fname!r} missing sha256")
            digest = sp.sha256_bytes(data)
            if digest != rec["sha256"]:
                raise ValueError(f"SHA-256 tamper detected for {fname}: {digest} != {rec['sha256']}")
        loaded = sp._load_shard_internal(fpath)
        entry = dict(rec)
        entry["bytes"] = int(rec.get("bytes", size))
        entry["meshes"] = list(rec["meshes"]) if "meshes" in rec else [m["name"] for m in loaded]
        entry["verts"] = int(rec.get("verts", sum(len(m["V"]) for m in loaded)))
        entry["tris"] = int(rec.get("tris", sum(len(m["F"]) for m in loaded)))
        hydrated_shards.append(entry)
        total_bytes += size

    contract = dict(doc)
    contract["shards"] = hydrated_shards
    contract.setdefault("manifest_file", mp.name)
    contract.setdefault("max_bytes", cap)
    contract.setdefault("total_bytes", total_bytes)
    return root, contract


def load_ship_shards(
    shard_dir,
    *,
    contract=None,
    prefix="",
    manifest_path=None,
    verify=True,
    canonical=True,
    dequantize=True,
    max_bytes=sp.MAX_BYTES,
    check_file_hash=True,
    reject_stale=True,
):
    """Load canonical reassembled mesh dicts from a shard directory via shard_pack.load_shards."""
    if not canonical:
        raise ValueError("load_ship_shards requires canonical=True for deterministic mesh ordering")
    if contract is None:
        root, loaded_contract = load_shard_contract(
            shard_dir,
            prefix=prefix,
            manifest_path=manifest_path,
            max_bytes=max_bytes,
            check_file_hash=check_file_hash,
        )
    else:
        root = Path(shard_dir)
        loaded_contract = contract
    return sp.load_shards(
        root,
        loaded_contract,
        verify=verify,
        dequantize=dequantize,
        max_bytes=max_bytes,
        check_file_hash=check_file_hash,
        reject_stale=reject_stale,
    )


def _get_or_create_attr(attributes, name, bpy_type, domain):
    existing = attributes.get(name) if hasattr(attributes, "get") else None
    if existing is not None:
        return existing
    return attributes.new(name, bpy_type, domain)


def _get_or_create_material(materials, slot_name):
    existing = materials.get(slot_name) if hasattr(materials, "get") else None
    if existing is not None:
        return existing
    return materials.new(name=slot_name)


def load_mesh_to_bpy(
    mesh_dict,
    *,
    name=None,
    collection=None,
    bpy_mod=None,
    uv_layer_name=DEFAULT_UV_LAYER,
    create_materials=True,
    link_to_collection=True,
):
    """Populate a Blender Mesh and Object via bulk foreach_set calls (zero per-vertex Python loops)."""
    buffers = prepare_mesh_buffers(mesh_dict, name=name, uv_layer_name=uv_layer_name)
    b = _resolve_bpy(bpy_mod)

    mesh = b.data.meshes.new(buffers["name"])
    n_verts = buffers["n_verts"]
    n_edges = buffers["n_edges"]
    n_loops = buffers["n_loops"]
    n_polys = buffers["n_polygons"]

    if n_verts > 0:
        mesh.vertices.add(n_verts)
        mesh.vertices.foreach_set("co", buffers["vertices_flat"])
    if n_edges > 0:
        mesh.edges.add(n_edges)
        mesh.edges.foreach_set("vertices", buffers["edges_flat"])
    if n_loops > 0:
        mesh.loops.add(n_loops)
        mesh.loops.foreach_set("vertex_index", buffers["loop_vertex_indices"])
        mesh.loops.foreach_set("edge_index", buffers["loop_edge_indices"])
    if n_polys > 0:
        mesh.polygons.add(n_polys)
        # Blender 4.5 derives polygon loop_total from loop_start offsets and len(mesh.loops).
        mesh.polygons.foreach_set("loop_start", buffers["loop_start"])
        mesh.polygons.foreach_set("use_smooth", buffers["use_smooth"])
        mesh.polygons.foreach_set("material_index", buffers["material_index"])

    if create_materials and buffers["material_slots"]:
        for slot_name in buffers["material_slots"]:
            mat = _get_or_create_material(b.data.materials, slot_name)
            mesh.materials.append(mat)

    mesh.update(calc_edges=False)

    if n_edges > 0 and buffers["has_sharp_edges"]:
        sharp_attr = _get_or_create_attr(mesh.attributes, "sharp_edge", "BOOLEAN", "EDGE")
        sharp_attr.data.foreach_set("value", buffers["sharp_edge_mask"])

    for uv_name, uv_flat in buffers["uv_layers"].items():
        _validate_uv_layer_name(uv_name, buffers["name"])
        if hasattr(mesh.attributes, "get") and mesh.attributes.get(uv_name) is not None:
            raise ValueError(
                f"Mesh {buffers['name']!r}: UV layer {uv_name!r} collides with existing mesh attribute"
            )
        uv_layer = mesh.uv_layers.new(name=uv_name)
        if n_loops > 0:
            uv_layer.data.foreach_set("uv", uv_flat)

    # Atomic collision check before creating/writing any custom attribute on the Blender mesh.
    existing_uv_names = set(buffers["uv_layers"].keys())
    if hasattr(mesh.uv_layers, "keys"):
        existing_uv_names.update(mesh.uv_layers.keys())
    for attr_name in buffers["attributes"]:
        _validate_custom_attr_name(attr_name, buffers["name"], existing_uv_names)
        if hasattr(mesh.uv_layers, "get") and mesh.uv_layers.get(attr_name) is not None:
            raise ValueError(
                f"Mesh {buffers['name']!r}: custom attribute {attr_name!r} collides with existing UV layer"
            )
        if hasattr(mesh.attributes, "get") and mesh.attributes.get(attr_name) is not None:
            raise ValueError(
                f"Mesh {buffers['name']!r}: custom attribute {attr_name!r} collides with existing mesh attribute"
            )

    for attr_name, spec in buffers["attributes"].items():
        attr = mesh.attributes.new(attr_name, spec["bpy_type"], spec["domain"])
        if spec["count"] > 0:
            attr.data.foreach_set(spec["prop"], spec["data"])

    if buffers["corner_normals"] is not None and n_loops > 0:
        try:
            mesh.normals_split_custom_set(buffers["corner_normals"])
        except TypeError:
            mesh.normals_split_custom_set(buffers["corner_normals"].tolist())

    obj = b.data.objects.new(buffers["name"], mesh)
    obj.matrix_world = buffers["transform_rows"]

    if hasattr(obj, "__setitem__"):
        obj["shard_part_id"] = buffers["part_id"]
        obj["shard_group"] = buffers["shard"]
        if buffers["parent_id"] is not None:
            obj["shard_parent_id"] = buffers["parent_id"]
        if buffers["meta"]:
            obj["shard_meta_json"] = json.dumps(buffers["meta"], sort_keys=True, allow_nan=False, separators=(",", ":"))

    if link_to_collection:
        target_col = collection
        if target_col is None:
            ctx = getattr(b, "context", None)
            scene = getattr(ctx, "scene", None) if ctx is not None else None
            target_col = getattr(scene, "collection", None) if scene is not None else None
        if target_col is not None:
            target_col.objects.link(obj)

    return obj


def _wire_object_parents(objects, meshes, *, strict_hierarchy=False):
    by_part_id = {}
    for obj, m in zip(objects, meshes):
        pid = _as_plain_str(m.get("part_id", m["name"])).strip()
        by_part_id[pid] = obj

    parent_map = {}
    for m in meshes:
        pid = _as_plain_str(m.get("part_id", m["name"])).strip()
        parent_raw = m.get("parent_id")
        if parent_raw is not None:
            parent_map[pid] = _as_plain_str(parent_raw).strip()

    for pid in parent_map:
        seen = {pid}
        cur = parent_map.get(pid)
        while cur is not None:
            if cur in seen:
                raise ValueError(f"Cycle detected in shard parent_id hierarchy at {cur!r}")
            seen.add(cur)
            cur = parent_map.get(cur)

    for obj, m in zip(objects, meshes):
        parent_raw = m.get("parent_id")
        if parent_raw is None:
            continue
        parent_id = _as_plain_str(parent_raw).strip()
        parent_obj = by_part_id.get(parent_id)
        if parent_obj is None:
            if strict_hierarchy:
                raise ValueError(f"Mesh {m['name']!r}: parent_id {parent_id!r} not found in loaded shards")
            continue
        obj.parent = parent_obj


def load_ship_shards_to_bpy(
    shard_dir,
    *,
    collection=None,
    bpy_mod=None,
    contract=None,
    prefix="",
    manifest_path=None,
    verify=True,
    max_bytes=sp.MAX_BYTES,
    check_file_hash=True,
    reject_stale=True,
    uv_layer_name=DEFAULT_UV_LAYER,
    create_materials=True,
    link_to_collection=True,
    wire_parents=True,
    strict_hierarchy=False,
):
    """Load all canonical shards from shard_dir into Blender Mesh/Object hierarchies in deterministic order."""
    b = _resolve_bpy(bpy_mod)
    meshes = load_ship_shards(
        shard_dir,
        contract=contract,
        prefix=prefix,
        manifest_path=manifest_path,
        verify=verify,
        canonical=True,
        dequantize=True,
        max_bytes=max_bytes,
        check_file_hash=check_file_hash,
        reject_stale=reject_stale,
    )
    objects = [
        load_mesh_to_bpy(
            m,
            collection=collection,
            bpy_mod=b,
            uv_layer_name=uv_layer_name,
            create_materials=create_materials,
            link_to_collection=link_to_collection,
        )
        for m in meshes
    ]
    if wire_parents:
        _wire_object_parents(objects, meshes, strict_hierarchy=strict_hierarchy)
    return objects
