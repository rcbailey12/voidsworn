"""Stage 3 Phase 0 deterministic multi-shard .npz mesh packer (pure NumPy, zero bpy)."""

import hashlib
import io
import json
import math
import os
from pathlib import Path
import re
import zipfile

try:
    import numpy as np
except Exception:
    np = None

FORMAT_VERSION = 2
TARGET_BYTES = 1_850_000
MAX_BYTES = 2_097_152
HULL_BUDGET_STANDARD = 8_000_000
HULL_BUDGET_BOSS = 12_000_000
UINT16_MAX_VERTS = 65_536
VALID_DOMAINS = ("POINT", "FACE", "CORNER")
MANIFEST_SCHEMA = "voidsworn.shard_pack.manifest.v2"
MANIFEST_SUFFIX = "shard_pack_manifest.json"
_ZIP_DATE = (2026, 1, 1, 0, 0, 0)
_ALLOWED_DTYPE_NAMES = ("bool", "uint8", "int16", "int32", "float16", "float32")
_LOWER_TO_UPPER_RE = re.compile(r"(?<=[a-z0-9])(?=[A-Z])")
_UPPER_RUN_SPLIT_RE = re.compile(r"(?<=[A-Z])(?=[A-Z][a-z]+)")
_UV_DIRECT_TOKENS = frozenset({
    "uv", "uvs", "uvw", "uvws", "st",
    "uvmap", "uvmaps", "uvlayer", "uvlayers", "uvchannel", "uvchannels",
    "uvcoord", "uvcoords", "uvcoordinate", "uvcoordinates", "uvset", "uvsets",
    "texcoord", "texcoords", "lightmap", "lightmaps", "lightmapuv", "lightmapuvs",
    "bakeuv", "bakeuvs", "bakecoord", "bakecoords", "bakecoordinate", "bakecoordinates",
    "bakexyz", "bakepos", "bakeposition", "bakepositions",
})
_BAKE_CONTEXT_TOKENS = frozenset({"bake", "baked"})
_BAKE_COORD_TOKENS = frozenset({
    "u", "v", "w", "x", "y", "z",
    "uv", "uvs", "uvw", "st", "xy", "yz", "xz", "xyz",
    "pos", "position", "positions", "point", "points", "pt", "pts", "origin", "origins",
    "coord", "coords", "coordinate", "coordinates",
    "tex", "texcoord", "texcoords", "map", "maps", "atlas", "space",
})
_TEX_CONTEXT_TOKENS = frozenset({"tex", "texture", "atlas", "lm", "light"})
_TEX_COORD_TOKENS = frozenset({
    "u", "v", "uv", "uvs", "uvw", "st", "coord", "coords", "coordinate", "coordinates",
})
_BAKE_JOINED_COORD_PREFIXES = (
    "uv", "uvw", "tex", "coord", "pos", "xyz", "xy", "yz", "xz",
    "point", "origin", "map", "atlas", "lightmap", "space",
    "stcoord", "stmap", "stset", "stlayer", "stchannel",
)
_BAKE_JOINED_EXACT_TOKENS = frozenset({
    "u", "v", "w", "x", "y", "z", "st", "pt", "pts",
})
_JOINED_UV_SUBSTRINGS = (
    "uvmap", "uvcoord", "uvlayer", "uvchannel", "uvset", "texcoord", "lightmapuv",
)


def _strip_bake_prefix(token):
    if token.startswith("baked") and len(token) > 5:
        return token[5:]
    if token.startswith("bake") and len(token) > 4:
        return token[4:]
    return None


def _has_joined_bake_coord(token):
    rest = _strip_bake_prefix(token)
    if not rest:
        return False
    rest_nodigits = re.sub(r"\d+$", "", rest)
    if rest_nodigits in _BAKE_JOINED_EXACT_TOKENS:
        return True
    return rest.startswith(_BAKE_JOINED_COORD_PREFIXES)


def _as_plain_str(value):
    return str.__str__(value) if isinstance(value, str) else str(value)


def _need_np():
    if np is None:
        raise RuntimeError("numpy is required for shard_pack array operations")
    return np


def _canonical_dtype_name(dt):
    _need_np()
    d = np.dtype(dt)
    name = d.name
    if name not in _ALLOWED_DTYPE_NAMES:
        raise ValueError(f"Unsupported field dtype {name!r}; allowed: {_ALLOWED_DTYPE_NAMES}")
    return name


def _attr_name_stems(name):
    stems = set()
    for chunk in re.split(r"[^A-Za-z0-9]+", _as_plain_str(name)):
        if not chunk:
            continue
        candidates = [chunk]
        for sub in _LOWER_TO_UPPER_RE.split(chunk):
            if sub:
                candidates.append(sub)
                for tok in _UPPER_RUN_SPLIT_RE.split(sub):
                    if tok:
                        candidates.append(tok)
        for cand in candidates:
            low = cand.lower()
            if low:
                stems.add(low)
                stripped = re.sub(r"\d+$", "", low)
                if stripped:
                    stems.add(stripped)
    return stems


def _is_uv_or_bake_coord(name, spec=None):
    if isinstance(spec, dict) and (spec.get("is_uv") or spec.get("bake_coord")):
        return True
    stems = _attr_name_stems(name)
    if stems & _UV_DIRECT_TOKENS:
        return True
    if any(s.startswith(("uv", "texcoord")) for s in stems):
        return True
    if (stems & _BAKE_CONTEXT_TOKENS) and (stems & _BAKE_COORD_TOKENS):
        return True
    if (stems & _TEX_CONTEXT_TOKENS) and (stems & _TEX_COORD_TOKENS):
        return True
    compact = re.sub(r"[^a-z0-9]+", "", _as_plain_str(name).lower())
    if _has_joined_bake_coord(compact) or any(_has_joined_bake_coord(s) for s in stems):
        return True
    if any(sub in compact for sub in _JOINED_UV_SUBSTRINGS):
        return True
    return False


def _forbids_float16_bake_vector(name, spec=None, shape=None):
    if isinstance(spec, dict) and spec.get("bake_coord") is False:
        return False
    stems = _attr_name_stems(name)
    compact = re.sub(r"[^a-z0-9]+", "", _as_plain_str(name).lower())
    has_bake = bool(
        (stems & _BAKE_CONTEXT_TOKENS)
        or compact.startswith(("bake", "baked"))
        or any(s.startswith(("bake", "baked")) for s in stems)
    )
    if not has_bake:
        return False
    if shape is None and isinstance(spec, dict):
        if "data" in spec:
            shape = np.asarray(spec["data"]).shape
        elif spec.get("shape") is not None:
            shape = tuple(spec["shape"])
    return shape is not None and len(shape) >= 2 and int(shape[-1]) >= 2


def _expected_domain_count(domain, n_verts, n_faces):
    if domain == "POINT":
        return int(n_verts)
    if domain == "FACE":
        return int(n_faces)
    if domain == "CORNER":
        return int(3 * n_faces)
    raise ValueError(f"Invalid field domain {domain!r}; expected one of {VALID_DOMAINS}")


def field_spec(data, domain, dtype, *, bake_coord=None, is_uv=False):
    """Build an explicit field descriptor carrying domain (POINT/FACE/CORNER) and exact dtype."""
    _need_np()
    if domain not in VALID_DOMAINS:
        raise ValueError(f"Invalid field domain {domain!r}; expected one of {VALID_DOMAINS}")
    dt_name = _canonical_dtype_name(dtype)
    arr = np.asarray(data)
    if arr.dtype != np.dtype(dt_name):
        raise ValueError(f"Field array dtype {arr.dtype.name!r} does not match declared dtype {dt_name!r}")
    out = {"data": arr, "domain": _as_plain_str(domain), "dtype": dt_name}
    if bake_coord is True:
        out["bake_coord"] = True
    elif bake_coord is False:
        out["bake_coord"] = False
    if is_uv:
        out["is_uv"] = True
    return out


def _public_attr_spec(data, spec):
    out = {
        "data": data,
        "domain": spec["domain"],
        "dtype": spec["dtype"],
    }
    if spec.get("bake_coord") is True:
        out["bake_coord"] = True
    elif spec.get("bake_coord") is False:
        out["bake_coord"] = False
    if spec.get("is_uv"):
        out["is_uv"] = True
    return out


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
    return out


def _require_finite(arr, label):
    if np.issubdtype(arr.dtype, np.floating) and not np.all(np.isfinite(arr)):
        raise ValueError(f"{label} contains NaN or infinite values")


def _reject_json_constant(token):
    raise ValueError(f"Non-standard JSON constant rejected: {token!r}")


def _validate_canonical_meta(value, path="meta", _seen=None):
    """Validate and canonicalize metadata to strict JSON-safe types with string-only dict keys."""
    if value is None:
        return None
    if isinstance(value, bool):
        return bool(value)
    if np is not None and isinstance(value, np.bool_):
        return bool(value)
    if isinstance(value, int):
        return int(value)
    if np is not None and isinstance(value, np.integer):
        return int(value)
    if isinstance(value, float):
        if not math.isfinite(value):
            raise ValueError(f"{path}: non-finite float {value!r} rejected")
        return float(value)
    if np is not None and isinstance(value, np.floating):
        fval = float(value)
        if not math.isfinite(fval):
            raise ValueError(f"{path}: non-finite float {value!r} rejected")
        return fval
    if isinstance(value, str):
        return str.__str__(value)
    if isinstance(value, (list, tuple)):
        seen = set() if _seen is None else _seen
        obj_id = id(value)
        if obj_id in seen:
            raise ValueError(f"{path}: circular reference rejected in metadata")
        seen.add(obj_id)
        try:
            return [
                _validate_canonical_meta(item, path=f"{path}[{idx}]", _seen=seen)
                for idx, item in enumerate(value)
            ]
        finally:
            seen.remove(obj_id)
    if isinstance(value, dict):
        seen = set() if _seen is None else _seen
        obj_id = id(value)
        if obj_id in seen:
            raise ValueError(f"{path}: circular reference rejected in metadata")
        seen.add(obj_id)
        try:
            out = {}
            for k, v in value.items():
                if not isinstance(k, str):
                    raise ValueError(
                        f"{path}: dict key {k!r} must be str, got {type(k).__name__}"
                    )
                ks = str.__str__(k)
                if ks in out:
                    raise ValueError(f"{path}: duplicate dict key {ks!r}")
                out[ks] = _validate_canonical_meta(v, path=f"{path}.{ks}", _seen=seen)
            return out
        finally:
            seen.remove(obj_id)
    raise ValueError(
        f"{path}: unsupported non-JSON-canonical metadata value of type {type(value).__name__}"
    )


def _validate_canonical_meta_dict(raw_meta, path="meta"):
    if raw_meta is None:
        return {}
    if not isinstance(raw_meta, dict):
        raise ValueError(f"{path}: must be a dict, got {type(raw_meta).__name__}")
    canon = _validate_canonical_meta(raw_meta, path=path)
    json.dumps(canon, sort_keys=True, allow_nan=False, separators=(",", ":"))
    return canon


def _require_exact_int_array(raw, label, *, expected_ndim=None, last_dim=None):
    _need_np()
    arr = np.asarray(raw)
    if expected_ndim is not None and arr.ndim != expected_ndim:
        raise ValueError(f"{label} must have ndim {expected_ndim}, got shape {arr.shape}")
    if last_dim is not None and arr.shape[-1] != last_dim:
        raise ValueError(f"{label} must have trailing dim {last_dim}, got shape {arr.shape}")
    if np.issubdtype(arr.dtype, np.bool_):
        raise ValueError(f"{label} must contain integers, got bool")
    if np.issubdtype(arr.dtype, np.integer):
        return arr.astype(np.int64, copy=False)
    if np.issubdtype(arr.dtype, np.floating):
        if not np.all(np.isfinite(arr)):
            raise ValueError(f"{label} contains NaN or infinite values")
        if not np.all(np.trunc(arr) == arr):
            raise ValueError(f"{label} contains non-integer values before casting")
        if arr.size and (float(arr.min()) < -(1 << 53) or float(arr.max()) > (1 << 53)):
            raise ValueError(f"{label} float values exceed exact integer range")
        return arr.astype(np.int64)
    raise ValueError(f"{label} must contain exact integers, got dtype {arr.dtype}")


def _quantize_normals_once(normals):
    """Single-pass quantization of finite non-zero (N, 3) normals into int16 [-32767, 32767]."""
    _need_np()
    raw = np.asarray(normals)
    if raw.ndim != 2 or raw.shape[1] != 3:
        raise ValueError(f"Expected normals shape (N, 3), got {raw.shape}")
    if not (np.issubdtype(raw.dtype, np.floating) or np.issubdtype(raw.dtype, np.integer)):
        raise ValueError(f"Expected numeric normals, got dtype {raw.dtype}")
    n = raw.astype(np.float64, copy=False)
    if not np.all(np.isfinite(n)):
        raise ValueError("Normals contain NaN or infinite values")
    if len(n) == 0:
        return np.empty((0, 3), dtype=np.int16)
    lens = np.linalg.norm(n, axis=1)
    if np.any(lens <= 1e-12):
        raise ValueError("Zero-length normal rejected before int16 encoding")
    unit = n / lens[:, None]
    q = np.round(np.clip(unit, -1.0, 1.0) * 32767.0).astype(np.int16)
    if np.any(np.all(q == 0, axis=1)):
        raise ValueError("Normal quantized to zero vector")
    return q


def quantize_normals(normals):
    """Quantize non-zero finite unit normals (N, 3) into idempotent int16 [-32767, 32767]."""
    q = _quantize_normals_once(normals)
    if len(q) == 0:
        return q
    # Stabilize to a strict fixed point of q -> _quantize_normals_once(dequantize_normals(q))
    # so write_shards -> load_shards(dequantize=True) -> write_shards is exact bit-for-bit idempotent.
    active = np.arange(len(q), dtype=np.intp)
    for _ in range(4):
        q_sub = q[active]
        q_next = _quantize_normals_once(dequantize_normals(q_sub))
        changed = np.any(q_next != q_sub, axis=1)
        if not np.any(changed):
            break
        q[active[changed]] = q_next[changed]
        active = active[changed]
    return q


def dequantize_normals(normals_i16):
    """Dequantize int16 normals back to unit float32 vectors; reject zero-length rows."""
    _need_np()
    raw = np.asarray(normals_i16)
    if raw.ndim != 2 or raw.shape[1] != 3:
        raise ValueError(f"Expected int16 normals shape (N, 3), got {raw.shape}")
    if raw.dtype != np.int16:
        raise ValueError(f"Expected int16 normals, got dtype {raw.dtype}")
    if len(raw) == 0:
        return np.empty((0, 3), dtype=np.float32)
    n = raw.astype(np.float64) / 32767.0
    lens = np.linalg.norm(n, axis=1)
    if np.any(lens <= 1e-12):
        raise ValueError("Zero-length int16 normal rejected on decode")
    return (n / lens[:, None]).astype(np.float32)


def _unpack_declared_field(spec, label, n_verts, n_faces, *, allowed_domains=VALID_DOMAINS, force_float32=False):
    _need_np()
    if not isinstance(spec, dict) or "data" not in spec or "domain" not in spec or "dtype" not in spec:
        raise ValueError(f"{label} must be a dict declaring 'data', 'domain', and 'dtype'")
    domain = _as_plain_str(spec["domain"])
    if domain not in allowed_domains:
        raise ValueError(f"{label}: invalid domain {domain!r}; allowed {allowed_domains}")
    dt_name = _canonical_dtype_name(spec["dtype"])
    if force_float32 and dt_name != "float32":
        raise ValueError(f"{label}: UV and bake coordinates must use float32; refusing {dt_name!r}")
    arr = np.asarray(spec["data"])
    if arr.dtype != np.dtype(dt_name):
        raise ValueError(f"{label}: array dtype {arr.dtype.name!r} != declared dtype {dt_name!r}")
    if force_float32 and arr.dtype != np.float32:
        raise ValueError(f"{label}: UV and bake coordinates must be float32; got {arr.dtype.name!r}")
    _require_finite(arr, label)
    expected = _expected_domain_count(domain, n_verts, n_faces)
    if arr.ndim < 1 or arr.shape[0] != expected:
        raise ValueError(f"{label}: domain {domain} requires count {expected}, got shape {arr.shape}")
    return arr, domain, dt_name


def _normalize_sharp_edges(raw_edges, n_verts, name):
    _need_np()
    if raw_edges is None:
        return np.empty((0, 2), dtype=np.int32)
    edges = _require_exact_int_array(raw_edges, f"Mesh {name!r}: sharp_edges", expected_ndim=2, last_dim=2)
    if len(edges) == 0:
        return np.empty((0, 2), dtype=np.int32)
    if int(edges.min()) < 0 or int(edges.max()) >= n_verts:
        raise ValueError(f"Mesh {name!r}: sharp_edges index out of range for {n_verts} verts")
    if np.any(edges[:, 0] == edges[:, 1]):
        raise ValueError(f"Mesh {name!r}: sharp_edges contains self-edge (u == v)")
    canon = np.sort(edges, axis=1).astype(np.int32)
    return np.unique(canon, axis=0)


def _normalize_mesh(mesh):
    _need_np()
    if not isinstance(mesh, dict):
        raise ValueError("Mesh entry must be a dict")
    name = _as_plain_str(mesh.get("name", "")).strip()
    if not name:
        raise ValueError("Mesh must have a non-empty 'name'")
    shard = _as_plain_str(mesh.get("shard", "default")).strip()
    if not shard:
        raise ValueError(f"Mesh {name!r}: 'shard' group name must be non-empty")
    part_id = _as_plain_str(mesh.get("part_id", name)).strip()
    if not part_id:
        raise ValueError(f"Mesh {name!r}: 'part_id' must be non-empty")
    parent_raw = mesh.get("parent_id", None)
    if parent_raw is None:
        parent_id = None
    else:
        parent_id = _as_plain_str(parent_raw).strip()
        if not parent_id:
            raise ValueError(f"Mesh {name!r}: 'parent_id' cannot be blank when provided")
        if parent_id == part_id:
            raise ValueError(f"Mesh {name!r}: 'parent_id' cannot equal 'part_id'")

    raw_tf = mesh.get("transform", None)
    if raw_tf is None:
        transform = np.eye(4, dtype=np.float32)
    else:
        tf_arr = np.asarray(raw_tf)
        if tf_arr.shape != (4, 4):
            raise ValueError(f"Mesh {name!r}: transform must be a finite (4, 4) matrix")
        transform = _cast_finite_float32(tf_arr, f"Mesh {name!r}: transform")

    raw_v = np.asarray(mesh["V"])
    if raw_v.ndim != 2 or raw_v.shape[1] != 3:
        raise ValueError(f"Mesh {name!r}: V must have shape (N, 3), got {raw_v.shape}")
    verts = _cast_finite_float32(raw_v, f"Mesh {name!r}: V")
    n_verts = len(verts)

    faces_i64 = _require_exact_int_array(mesh["F"], f"Mesh {name!r}: F", expected_ndim=2, last_dim=3)
    n_faces = len(faces_i64)
    if n_faces and (int(faces_i64.min()) < 0 or int(faces_i64.max()) >= n_verts):
        raise ValueError(f"Mesh {name!r}: face index out of range for {n_verts} verts")
    idx_dtype = np.uint16 if n_verts <= UINT16_MAX_VERTS else np.int32
    faces = faces_i64.astype(idx_dtype)

    raw_slots = mesh.get("material_slots", None)
    if raw_slots is None:
        material_slots = ["default"]
    else:
        material_slots = [_as_plain_str(s) for s in raw_slots]
        if any(not s.strip() for s in material_slots):
            raise ValueError(f"Mesh {name!r}: material_slots cannot contain blank names")
        if n_faces > 0 and len(material_slots) == 0:
            raise ValueError(f"Mesh {name!r}: material_slots cannot be empty when mesh has faces")

    raw_mat_idx = mesh.get("material_index", None)
    if raw_mat_idx is None:
        if n_faces > 0 and len(material_slots) > 1:
            raise ValueError(f"Mesh {name!r}: material_index is required when multiple material_slots exist")
        material_index = np.zeros(n_faces, dtype=np.int32)
    else:
        mi64 = _require_exact_int_array(raw_mat_idx, f"Mesh {name!r}: material_index", expected_ndim=1)
        if len(mi64) != n_faces:
            raise ValueError(f"Mesh {name!r}: material_index length {len(mi64)} != face count {n_faces}")
        if n_faces and (int(mi64.min()) < 0 or int(mi64.max()) >= len(material_slots)):
            raise ValueError(f"Mesh {name!r}: material_index out of range for {len(material_slots)} material_slots")
        material_index = mi64.astype(np.int32)

    raw_smooth = mesh.get("smooth", None)
    if raw_smooth is None:
        smooth = np.ones(n_faces, dtype=np.bool_)
    else:
        sm = np.asarray(raw_smooth)
        if sm.ndim != 1 or len(sm) != n_faces:
            raise ValueError(f"Mesh {name!r}: smooth length {sm.shape} != face count {n_faces}")
        if sm.dtype != np.bool_:
            raise ValueError(f"Mesh {name!r}: smooth must have dtype bool, got {sm.dtype}")
        smooth = sm.copy()

    sharp_edges = _normalize_sharp_edges(mesh.get("sharp_edges", None), n_verts, name)

    rec = {
        "name": name,
        "shard": shard,
        "part_id": part_id,
        "parent_id": parent_id,
        "transform": transform,
        "material_slots": material_slots,
        "material_index": material_index,
        "sharp_edges": sharp_edges,
        "smooth": smooth,
        "V": verts,
        "F": faces,
        "attrs": {},
        "attr_specs": {},
        "meta": _validate_canonical_meta_dict(mesh.get("meta"), path=f"Mesh {name!r}: meta"),
    }

    if mesh.get("UV") is not None:
        uv_arr, uv_dom, uv_dt = _unpack_declared_field(
            mesh["UV"], f"Mesh {name!r}: UV", n_verts, n_faces,
            allowed_domains=("POINT", "CORNER"), force_float32=True,
        )
        if uv_arr.ndim != 2 or uv_arr.shape[1] != 2:
            raise ValueError(f"Mesh {name!r}: UV must have shape (K, 2), got {uv_arr.shape}")
        rec["UV"] = np.ascontiguousarray(uv_arr, dtype=np.float32)
        rec["uv_spec"] = {"domain": uv_dom, "dtype": uv_dt, "shape": list(uv_arr.shape), "count": int(uv_arr.shape[0])}

    if mesh.get("N") is not None:
        n_arr, n_dom, n_dt = _unpack_declared_field(
            mesh["N"], f"Mesh {name!r}: N", n_verts, n_faces, allowed_domains=VALID_DOMAINS,
        )
        if n_arr.ndim != 2 or n_arr.shape[1] != 3:
            raise ValueError(f"Mesh {name!r}: N must have shape (K, 3), got {n_arr.shape}")
        if n_dt == "int16":
            if len(n_arr) and np.any(np.all(n_arr == 0, axis=1)):
                raise ValueError(f"Mesh {name!r}: N contains zero-length int16 normal")
            n_q = quantize_normals(dequantize_normals(n_arr))
        elif n_dt == "float32":
            n_q = quantize_normals(n_arr)
        else:
            raise ValueError(f"Mesh {name!r}: N dtype must be 'float32' or 'int16', got {n_dt!r}")
        rec["N"] = n_q
        rec["n_spec"] = {"domain": n_dom, "dtype": "float32", "stored_dtype": "int16", "shape": list(n_q.shape), "count": int(n_q.shape[0])}

    raw_attrs = mesh.get("attrs") or {}
    if not isinstance(raw_attrs, dict):
        raise ValueError(f"Mesh {name!r}: attrs must be a dict")
    for k, spec in sorted(raw_attrs.items(), key=lambda kv: _as_plain_str(kv[0])):
        key = _as_plain_str(k)
        if key in rec["attrs"]:
            raise ValueError(f"Mesh {name!r}: duplicate attr key {key!r}")
        force_f32 = _is_uv_or_bake_coord(key, spec)
        arr, dom, dt_name = _unpack_declared_field(
            spec, f"Mesh {name!r}: attr {key!r}", n_verts, n_faces, force_float32=force_f32,
        )
        if dt_name == "float16" and _forbids_float16_bake_vector(key, spec, shape=arr.shape):
            raise ValueError(
                f"Mesh {name!r}: attr {key!r} multi-component bake attribute refuses float16 "
                "(use float32 or set bake_coord=False explicitly)"
            )
        rec["attrs"][key] = np.ascontiguousarray(arr)
        attr_spec = {"domain": dom, "dtype": dt_name, "shape": list(arr.shape), "count": int(arr.shape[0])}
        if isinstance(spec, dict) and spec.get("bake_coord") is True:
            attr_spec["bake_coord"] = True
        elif isinstance(spec, dict) and spec.get("bake_coord") is False:
            attr_spec["bake_coord"] = False
        if isinstance(spec, dict) and spec.get("is_uv"):
            attr_spec["is_uv"] = True
        rec["attr_specs"][key] = attr_spec
    return rec


def _hash_array(h, tag, arr):
    a = np.ascontiguousarray(arr)
    if a.dtype.byteorder == ">":
        a = a.astype(a.dtype.newbyteorder("<"))
    header = f"{tag}|{a.dtype.name}|{list(a.shape)}|".encode("utf-8")
    h.update(header)
    h.update(a.tobytes())


def _mesh_arrays_digest(meshes):
    """Compute a deterministic, zlib-independent SHA-256 over canonical decoded mesh arrays."""
    h = hashlib.sha256()
    h.update(f"shard_pack_arrays_v{FORMAT_VERSION}:count={len(meshes)}\n".encode("utf-8"))
    for m in meshes:
        meta_obj = {
            "name": m["name"],
            "shard": m["shard"],
            "part_id": m["part_id"],
            "parent_id": m["parent_id"],
            "material_slots": m["material_slots"],
            "meta": _validate_canonical_meta_dict(m.get("meta"), path=f"Mesh {m['name']!r}: meta"),
            "split": m.get("split"),
            "uv_spec": m.get("uv_spec"),
            "n_spec": m.get("n_spec"),
            "attr_specs": m["attr_specs"],
        }
        h.update(json.dumps(meta_obj, sort_keys=True, allow_nan=False, separators=(",", ":")).encode("utf-8"))
        _hash_array(h, "transform", m["transform"])
        _hash_array(h, "V", m["V"])
        _hash_array(h, "F", m["F"])
        _hash_array(h, "material_index", m["material_index"])
        _hash_array(h, "smooth", m["smooth"])
        _hash_array(h, "sharp_edges", m["sharp_edges"])
        if "orig_v" in m:
            _hash_array(h, "orig_v", m["orig_v"])
        if "UV" in m:
            _hash_array(h, "UV", m["UV"])
        if "N" in m:
            _hash_array(h, "N", m["N"])
        for k in sorted(m["attrs"].keys()):
            _hash_array(h, f"attr:{k}", m["attrs"][k])
    return h.hexdigest()


def canonical_arrays_sha256(meshes):
    """Public helper returning canonical decoded-array SHA-256 for normalized or loaded meshes."""
    norm = [m if ("attr_specs" in m and "transform" in m and isinstance(m.get("F"), np.ndarray)
                  and not isinstance(m.get("UV"), dict) and not isinstance(m.get("N"), dict)
                  and not any(isinstance(v, dict) for v in (m.get("attrs") or {}).values()))
            else _normalize_mesh(m) for m in meshes]
    return _mesh_arrays_digest(norm)


def _encode_npz_bytes(meshes):
    _need_np()
    arrays = {}
    manifest = []
    for i, m in enumerate(meshes):
        p = f"m{i:04d}__"
        arrays[f"{p}transform"] = m["transform"]
        arrays[f"{p}V"] = m["V"]
        arrays[f"{p}F"] = m["F"]
        arrays[f"{p}material_index"] = m["material_index"]
        arrays[f"{p}smooth"] = m["smooth"]
        arrays[f"{p}sharp_edges"] = m["sharp_edges"]
        if "orig_v" in m:
            arrays[f"{p}orig_v"] = m["orig_v"]
        if "UV" in m:
            arrays[f"{p}UV"] = m["UV"]
        if "N" in m:
            arrays[f"{p}N"] = m["N"]
        for k, v in m["attrs"].items():
            arrays[f"{p}attr__{k}"] = v
        entry = {
            "name": m["name"],
            "shard": m["shard"],
            "part_id": m["part_id"],
            "parent_id": m["parent_id"],
            "material_slots": list(m["material_slots"]),
            "verts": int(len(m["V"])),
            "tris": int(len(m["F"])),
            "has_uv": "UV" in m,
            "uv_spec": m.get("uv_spec"),
            "has_n": "N" in m,
            "n_spec": m.get("n_spec"),
            "attrs": sorted(m["attrs"].keys()),
            "attr_specs": m["attr_specs"],
            "has_orig_v": "orig_v" in m,
            "split": m.get("split"),
            "meta": _validate_canonical_meta_dict(m.get("meta"), path=f"Mesh {m['name']!r}: meta"),
        }
        manifest.append(entry)
    meta_bytes = json.dumps(manifest, sort_keys=True, allow_nan=False, separators=(",", ":")).encode("utf-8")
    arrays["__meta__"] = np.frombuffer(meta_bytes, dtype=np.uint8).copy()
    out = io.BytesIO()
    with zipfile.ZipFile(out, mode="w", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as zf:
        for key in sorted(arrays.keys()):
            arr_buf = io.BytesIO()
            np.lib.format.write_array(arr_buf, np.ascontiguousarray(arrays[key]), allow_pickle=False)
            info = zipfile.ZipInfo(filename=f"{key}.npy", date_time=_ZIP_DATE)
            info.compress_type = zipfile.ZIP_DEFLATED
            zf.writestr(info, arr_buf.getvalue())
    return out.getvalue(), manifest, _mesh_arrays_digest(meshes)


def sha256_bytes(data):
    return hashlib.sha256(data).hexdigest()


def _slice_field(arr, spec, orig_v, f0, f1):
    dom = spec["domain"]
    if dom == "POINT":
        sliced = np.ascontiguousarray(arr[orig_v])
    elif dom == "FACE":
        sliced = np.ascontiguousarray(arr[f0:f1])
    elif dom == "CORNER":
        sliced = np.ascontiguousarray(arr[3 * f0:3 * f1])
    else:
        raise ValueError(f"Unsupported domain {dom!r}")
    new_spec = dict(spec, shape=list(sliced.shape), count=int(sliced.shape[0]))
    return sliced, new_spec


def _extract_local_sharp_edges(all_edges, orig_v, n_verts_total):
    if len(all_edges) == 0 or len(orig_v) == 0:
        return np.empty((0, 2), dtype=np.int32)
    e64 = all_edges.astype(np.int64, copy=False)
    present = np.zeros(n_verts_total, dtype=np.bool_)
    present[orig_v] = True
    both = present[e64[:, 0]] & present[e64[:, 1]]
    if not np.any(both):
        return np.empty((0, 2), dtype=np.int32)
    matched = e64[both]
    local_e = np.searchsorted(orig_v, matched).astype(np.int32)
    return np.ascontiguousarray(local_e, dtype=np.int32)


def _build_split_piece(m, f0, f1, part_idx, part_count, *, extra_verts=None):
    n_verts_total = len(m["V"])
    n_faces_total = len(m["F"])
    f_slice = m["F"][f0:f1].astype(np.int64, copy=False)
    used_v = np.unique(f_slice) if len(f_slice) else np.empty(0, dtype=np.int64)
    if extra_verts is not None and len(extra_verts):
        orig_v = np.unique(np.concatenate([used_v, np.asarray(extra_verts, dtype=np.int64)]))
    else:
        orig_v = used_v
    v_local = np.ascontiguousarray(m["V"][orig_v], dtype=np.float32)
    f_local_i64 = np.searchsorted(orig_v, f_slice) if len(f_slice) else np.empty((0, 3), dtype=np.int64)
    idx_dtype = np.uint16 if len(orig_v) <= UINT16_MAX_VERTS else np.int32
    f_local = np.ascontiguousarray(f_local_i64, dtype=idx_dtype)
    local_sharp = _extract_local_sharp_edges(m["sharp_edges"], orig_v, n_verts_total)
    piece = {
        "name": f"{m['name']}__part{part_idx:04d}",
        "shard": m["shard"],
        "part_id": m["part_id"],
        "parent_id": m["parent_id"],
        "transform": m["transform"],
        "material_slots": list(m["material_slots"]),
        "material_index": np.ascontiguousarray(m["material_index"][f0:f1], dtype=np.int32),
        "smooth": np.ascontiguousarray(m["smooth"][f0:f1], dtype=np.bool_),
        "sharp_edges": local_sharp,
        "V": v_local,
        "F": f_local,
        "orig_v": orig_v.astype(np.int32),
        "attrs": {},
        "attr_specs": {},
        "meta": _validate_canonical_meta_dict(m.get("meta"), path=f"Mesh {m['name']!r}: meta"),
        "split": {
            "parent_mesh": m["name"],
            "part_index": int(part_idx),
            "part_count": int(part_count),
            "face_start": int(f0),
            "face_end": int(f1),
            "total_verts": int(n_verts_total),
            "total_faces": int(n_faces_total),
        },
    }
    if "UV" in m:
        piece["UV"], piece["uv_spec"] = _slice_field(m["UV"], m["uv_spec"], orig_v, f0, f1)
    if "N" in m:
        piece["N"], piece["n_spec"] = _slice_field(m["N"], m["n_spec"], orig_v, f0, f1)
    for k, arr in m["attrs"].items():
        piece["attrs"][k], piece["attr_specs"][k] = _slice_field(arr, m["attr_specs"][k], orig_v, f0, f1)
    return piece


def _split_oversized_mesh(m, target_bytes, max_bytes):
    """Split one oversized solid by stable face ranges with deterministic local vertex remapping."""
    n_verts = len(m["V"])
    n_faces = len(m["F"])
    if n_faces == 0:
        raise ValueError(f"Single mesh {m['name']!r} with 0 faces exceeds target/max bytes and cannot split by faces")
    full_blob, _, _ = _encode_npz_bytes([m])
    full_size = len(full_blob)
    if full_size <= target_bytes:
        return [m]
    used_all = np.unique(m["F"].astype(np.int64, copy=False))
    all_verts = np.arange(n_verts, dtype=np.int64)
    unreferenced = np.setdiff1d(all_verts, used_all, assume_unique=True)

    ranges = []
    f0 = 0
    all_edges = m["sharp_edges"]
    while f0 < n_faces:
        rem = n_faces - f0
        est = max(1, min(rem, int(rem * (target_bytes * 0.85) / max(full_size * (rem / n_faces), 1.0))))
        # Probe current estimate (with exact local sharp_edges) and binary-search largest count <= target_bytes.
        def _fits(cnt):
            p = _build_split_piece(m, f0, f0 + cnt, 0, 1)
            b, _, _ = _encode_npz_bytes([p])
            return len(b) <= target_bytes, len(b)

        ok, sz = _fits(est)
        if ok:
            lo = est
            hi = min(rem, est * 2)
            while hi < rem and _fits(hi)[0]:
                lo = hi
                hi = min(rem, hi * 2)
            if hi == rem and _fits(rem)[0]:
                best = rem
            else:
                best = lo
                l_b, r_b = lo + 1, hi - 1
                while l_b <= r_b:
                    mid = (l_b + r_b) // 2
                    if _fits(mid)[0]:
                        best = mid
                        l_b = mid + 1
                    else:
                        r_b = mid - 1
        else:
            lo_ok, lo_sz = _fits(1)
            if not lo_ok:
                if lo_sz > max_bytes:
                    raise ValueError(f"Single face of mesh {m['name']!r} ({lo_sz} B) exceeds hard cap {max_bytes}")
                best = 1
            else:
                best = 1
                l_b, r_b = 2, est - 1
                while l_b <= r_b:
                    mid = (l_b + r_b) // 2
                    if _fits(mid)[0]:
                        best = mid
                        l_b = mid + 1
                    else:
                        r_b = mid - 1
        ranges.append((f0, f0 + best))
        f0 += best

    # Attach any unreferenced vertices to extra vertex-only tail chunk(s) if needed, or last chunk if small.
    extra_chunks = []
    if len(unreferenced):
        # Try placing unreferenced vertices on the last range first.
        lf0, lf1 = ranges[-1]
        test_last = _build_split_piece(m, lf0, lf1, len(ranges) - 1, len(ranges), extra_verts=unreferenced)
        if len(_encode_npz_bytes([test_last])[0]) <= target_bytes:
            extra_chunks = [None] * (len(ranges) - 1) + [unreferenced]
        else:
            extra_chunks = [None] * len(ranges)
            u0 = 0
            while u0 < len(unreferenced):
                step = max(1, min(len(unreferenced) - u0, int(max(target_bytes // 32, 1))))
                while step > 1:
                    tp = _build_split_piece(m, n_faces, n_faces, 0, 1, extra_verts=unreferenced[u0:u0 + step])
                    if len(_encode_npz_bytes([tp])[0]) <= target_bytes:
                        break
                    step //= 2
                ranges.append((n_faces, n_faces))
                extra_chunks.append(unreferenced[u0:u0 + step])
                u0 += step
    else:
        extra_chunks = [None] * len(ranges)

    # Ensure every sharp edge has both endpoints present together in at least one split piece (local indices).
    if len(all_edges):
        e64 = all_edges.astype(np.int64, copy=False)
        covered = np.zeros(len(e64), dtype=np.bool_)
        present = np.zeros(n_verts, dtype=np.bool_)
        for (a, b), ext_v in zip(ranges, extra_chunks):
            present.fill(False)
            if b > a:
                present[m["F"][a:b].astype(np.int64, copy=False)] = True
            if ext_v is not None and len(ext_v):
                present[np.asarray(ext_v, dtype=np.int64)] = True
            covered |= present[e64[:, 0]] & present[e64[:, 1]]
        if not np.all(covered):
            uncovered = e64[~covered]
            lf0, lf1 = ranges[-1]
            prev_ext = extra_chunks[-1]
            cand_ext = np.unique(
                np.concatenate([np.asarray(prev_ext, dtype=np.int64), uncovered.ravel()])
                if prev_ext is not None and len(prev_ext) else uncovered.ravel()
            )
            test_last = _build_split_piece(m, lf0, lf1, len(ranges) - 1, len(ranges), extra_verts=cand_ext)
            if len(_encode_npz_bytes([test_last])[0]) <= target_bytes:
                extra_chunks[-1] = cand_ext
            else:
                u0 = 0
                while u0 < len(uncovered):
                    step = max(1, min(len(uncovered) - u0, int(max(target_bytes // 64, 1))))
                    while step > 1:
                        ev = np.unique(uncovered[u0:u0 + step].ravel())
                        tp = _build_split_piece(m, n_faces, n_faces, 0, 1, extra_verts=ev)
                        if len(_encode_npz_bytes([tp])[0]) <= target_bytes:
                            break
                        step //= 2
                    ranges.append((n_faces, n_faces))
                    extra_chunks.append(np.unique(uncovered[u0:u0 + step].ravel()))
                    u0 += step

    part_count = len(ranges)
    pieces = []
    remapped_edges = []
    for idx, ((a, b), ext_v) in enumerate(zip(ranges, extra_chunks)):
        piece = _build_split_piece(m, a, b, idx, part_count, extra_verts=ext_v)
        blob, _, _ = _encode_npz_bytes([piece])
        if len(blob) > max_bytes:
            raise ValueError(f"Split piece {idx} of mesh {m['name']!r} ({len(blob)} B) exceeds hard cap {max_bytes}")
        if len(piece["sharp_edges"]):
            remapped_edges.append(piece["orig_v"][piece["sharp_edges"].astype(np.int64, copy=False)])
        pieces.append(piece)
    if len(all_edges):
        if remapped_edges:
            got_edges = np.unique(np.sort(np.vstack(remapped_edges).astype(np.int32), axis=1), axis=0)
        else:
            got_edges = np.empty((0, 2), dtype=np.int32)
        if not np.array_equal(got_edges, all_edges):
            raise ValueError(f"Split mesh {m['name']!r}: local sharp_edges failed round-trip coverage invariant")
    return pieces


def _slug_group(group):
    s = re.sub(r"[^A-Za-z0-9_-]+", "_", str(group)).strip("_")
    return s or "group"


def _manifest_filename(prefix):
    return f"{prefix}{MANIFEST_SUFFIX}"


def _is_safe_owned_shard_name(name, prefix):
    if not isinstance(name, str) or not name:
        return False
    if Path(name).name != name or any(ch in name for ch in ("/", "\\", "..")):
        return False
    return name.endswith(".npz") and name.startswith(str(prefix))


def _norm_fname(name):
    return str(name).casefold()


def _shard_name_pattern(prefix):
    return re.compile(rf"^{re.escape(str(prefix))}g\d{{3}}_p\d{{3}}_.+\.npz$", re.IGNORECASE)


def _read_owned_shards_from_manifest(manifest_path, prefix, *, require_valid=True):
    if not manifest_path.is_file():
        return set()
    try:
        data = json.loads(manifest_path.read_text(encoding="utf-8"), parse_constant=_reject_json_constant)
    except Exception as exc:
        if require_valid:
            raise ValueError(f"Unreadable shard manifest {manifest_path.name}: {exc}") from exc
        return set()
    if not isinstance(data, dict) or data.get("schema") != MANIFEST_SCHEMA:
        if require_valid:
            raise ValueError(f"Refusing to overwrite non-shard_pack file {manifest_path.name}")
        return set()
    if str(data.get("prefix", "")) != str(prefix):
        if require_valid:
            raise ValueError(
                f"Manifest {manifest_path.name} prefix {data.get('prefix')!r} != expected {prefix!r}"
            )
        return set()
    owned = set()
    raw_files = list(data.get("shard_order") or [])
    for rec in data.get("shards") or []:
        if isinstance(rec, dict) and rec.get("file"):
            raw_files.append(rec["file"])
    for fname in raw_files:
        if not _is_safe_owned_shard_name(fname, prefix):
            if require_valid:
                raise ValueError(f"Manifest {manifest_path.name} contains invalid shard name {fname!r}")
            continue
        owned.add(fname)
    return owned


def _other_manifest_owned_shards(root, exclude_manifest_name):
    owned = set()
    excl_path = root / exclude_manifest_name
    excl_exists = excl_path.is_file()
    for mp in sorted(root.glob(f"*{MANIFEST_SUFFIX}")):
        if not mp.is_file() or mp.name == exclude_manifest_name:
            continue
        if excl_exists:
            try:
                if os.path.samefile(mp, excl_path):
                    continue
            except OSError:
                pass
        try:
            data = json.loads(mp.read_text(encoding="utf-8"), parse_constant=_reject_json_constant)
        except Exception:
            continue
        if not isinstance(data, dict) or data.get("schema") != MANIFEST_SCHEMA:
            continue
        other_prefix = str(data.get("prefix", ""))
        raw_files = list(data.get("shard_order") or [])
        for rec in data.get("shards") or []:
            if isinstance(rec, dict) and rec.get("file"):
                raw_files.append(rec["file"])
        for fname in raw_files:
            if _is_safe_owned_shard_name(fname, other_prefix):
                owned.add(fname)
    return owned


def _write_norm_shard(path, norm_meshes, *, max_bytes=MAX_BYTES):
    if not norm_meshes:
        raise ValueError("Cannot write an empty shard")
    blob, manifest, arrays_sha = _encode_npz_bytes(norm_meshes)
    if len(blob) > max_bytes:
        raise ValueError(f"Shard {Path(path).name} size {len(blob)} exceeds hard cap {max_bytes} bytes")
    dest = Path(path)
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_bytes(blob)
    return {
        "file": dest.name,
        "group": norm_meshes[0]["shard"],
        "sha256": sha256_bytes(blob),
        "arrays_sha256": arrays_sha,
        "bytes": len(blob),
        "meshes": [m["name"] for m in manifest],
        "verts": sum(m["verts"] for m in manifest),
        "tris": sum(m["tris"] for m in manifest),
    }


def write_shard(path, meshes, *, max_bytes=MAX_BYTES):
    """Write one deterministic .npz shard and reject payloads over max_bytes."""
    norm = [_normalize_mesh(m) for m in meshes]
    if not norm:
        raise ValueError("Cannot write an empty shard")
    seen_names, seen_ids = set(), set()
    for m in norm:
        if m["name"] in seen_names:
            raise ValueError(f"Duplicate mesh name rejected: {m['name']!r}")
        if m["part_id"] in seen_ids:
            raise ValueError(f"Duplicate part_id rejected: {m['part_id']!r}")
        seen_names.add(m["name"])
        seen_ids.add(m["part_id"])
    return _write_norm_shard(path, norm, max_bytes=max_bytes)


def build_contract(
    shard_records,
    *,
    target_bytes=TARGET_BYTES,
    max_bytes=MAX_BYTES,
    mesh_order=None,
    arrays_sha256=None,
    prefix="",
    hull_budget_bytes=HULL_BUDGET_STANDARD,
    changed_bytes=None,
    budget_override_reason=None,
    manifest_file=None,
):
    """Build a deterministic manifest contract dict preserving exact shard and mesh input order."""
    ordered = list(shard_records)
    total_bytes = sum(int(r["bytes"]) for r in ordered)
    budget_val = int(hull_budget_bytes)
    budget_exceeded = bool(total_bytes > budget_val)
    override = budget_override_reason.strip() if isinstance(budget_override_reason, str) else ""
    budget_warning = (
        f"Hull total shard bytes {total_bytes} exceeds advisory budget {budget_val} bytes (report-only)"
        if budget_exceeded
        else None
    )
    contract = {
        "schema": MANIFEST_SCHEMA,
        "format_version": FORMAT_VERSION,
        "prefix": str(prefix),
        "manifest_file": str(manifest_file) if manifest_file is not None else _manifest_filename(prefix),
        "target_bytes": int(target_bytes),
        "max_bytes": int(max_bytes),
        "hull_budget_bytes": budget_val,
        "budget_exceeded": budget_exceeded,
        "budget_warning": budget_warning,
        "total_meshes": len(mesh_order) if mesh_order is not None else sum(len(r["meshes"]) for r in ordered),
        "total_verts": sum(int(r["verts"]) for r in ordered),
        "total_tris": sum(int(r["tris"]) for r in ordered),
        "total_bytes": total_bytes,
        "changed_bytes": total_bytes if changed_bytes is None else int(changed_bytes),
        "shard_order": [r["file"] for r in ordered],
        "mesh_order": list(mesh_order) if mesh_order is not None else [n for r in ordered for n in r["meshes"]],
        "arrays_sha256": arrays_sha256,
        "shards": ordered,
    }
    if override:
        contract["budget_override_reason"] = override
    return contract


def write_shards(
    out_dir,
    meshes,
    *,
    target_bytes=TARGET_BYTES,
    max_bytes=MAX_BYTES,
    prefix="",
    hull_budget_bytes=None,
    boss=False,
    budget_override_reason=None,
    stale_policy="clean",
    previous_contract=None,
):
    """Pack meshes into semantic .npz shards with order preservation, solid splitting, and budget checks."""
    if target_bytes <= 0 or max_bytes <= 0 or target_bytes > max_bytes:
        raise ValueError("Require 0 < target_bytes <= max_bytes")
    if stale_policy not in ("clean", "error"):
        raise ValueError(f"Invalid stale_policy {stale_policy!r}; expected 'clean' or 'error'")
    if any(ch in str(prefix) for ch in ("/", "\\", "..")):
        raise ValueError(f"Invalid shard prefix {prefix!r}")
    budget = int(hull_budget_bytes) if hull_budget_bytes is not None else (HULL_BUDGET_BOSS if boss else HULL_BUDGET_STANDARD)
    if budget <= 0:
        raise ValueError("hull_budget_bytes must be positive")

    norm = [_normalize_mesh(m) for m in meshes]
    if not norm:
        raise ValueError("No meshes provided to write_shards")

    seen_names, seen_ids = set(), set()
    for m in norm:
        if m["name"] in seen_names:
            raise ValueError(f"Duplicate mesh name rejected: {m['name']!r}")
        if m["part_id"] in seen_ids:
            raise ValueError(f"Duplicate part_id rejected: {m['part_id']!r}")
        seen_names.add(m["name"])
        seen_ids.add(m["part_id"])

    mesh_order = [m["name"] for m in norm]
    full_arrays_sha = _mesh_arrays_digest(norm)

    # Preserve exact first-encounter group order (never sort alphabetically).
    groups = {}
    for m in norm:
        groups.setdefault(m["shard"], []).append(m)

    # Plan all shard payloads in memory BEFORE touching disk so budget/cap failures stay atomic.
    planned = []
    seen_fnames = set()
    for g_idx, (group, group_meshes) in enumerate(groups.items()):
        expanded = []
        for m in group_meshes:
            single_blob, _, _ = _encode_npz_bytes([m])
            if len(single_blob) > target_bytes:
                expanded.extend(_split_oversized_mesh(m, target_bytes, max_bytes))
            else:
                expanded.append(m)
        chunks = []
        cur = []
        cur_raw_est = 0
        for item in expanded:
            item_raw = int(item["V"].nbytes + item["F"].nbytes + sum(a.nbytes for a in item["attrs"].values()))
            if not cur:
                cur = [item]
                cur_raw_est = item_raw
                continue
            # Avoid O(N^2) prefix recompression when raw sum already clearly exceeds a generous multiple.
            if cur_raw_est + item_raw > target_bytes * 8:
                chunks.append(cur)
                cur = [item]
                cur_raw_est = item_raw
                continue
            trial = cur + [item]
            blob, _, _ = _encode_npz_bytes(trial)
            if len(blob) > target_bytes:
                chunks.append(cur)
                cur = [item]
                cur_raw_est = item_raw
            else:
                cur = trial
                cur_raw_est += item_raw
        if cur:
            chunks.append(cur)

        slug = _slug_group(group)
        for p_idx, chunk in enumerate(chunks):
            fname = f"{prefix}g{g_idx:03d}_p{p_idx:03d}_{slug}.npz"
            folded = _norm_fname(fname)
            if folded in seen_fnames:
                raise ValueError(f"Shard filename collision detected: {fname!r}")
            seen_fnames.add(folded)
            blob, manifest, arrays_sha = _encode_npz_bytes(chunk)
            if len(blob) > max_bytes:
                raise ValueError(f"Shard {fname} size {len(blob)} exceeds hard cap {max_bytes} bytes")
            planned.append((fname, group, blob, manifest, arrays_sha))

    # Total hull budget is report-only telemetry (per-shard max_bytes still enforced above).
    override = budget_override_reason.strip() if isinstance(budget_override_reason, str) else ""

    root = Path(out_dir)
    root.mkdir(parents=True, exist_ok=True)
    manifest_name = _manifest_filename(prefix)
    manifest_path = root / manifest_name

    # Track stale ownership strictly from THIS hull's prior manifest (and optional previous_contract).
    # Never glob arbitrary *.npz files in a shared directory.
    prior_owned = _read_owned_shards_from_manifest(manifest_path, prefix, require_valid=True)
    if previous_contract is not None:
        if not isinstance(previous_contract, dict):
            raise ValueError("previous_contract must be a contract dict when provided")
        prev_prefix = str(previous_contract.get("prefix", prefix))
        if prev_prefix != str(prefix):
            raise ValueError(f"previous_contract prefix {prev_prefix!r} != {prefix!r}")
        raw_prev = list(previous_contract.get("shard_order") or [])
        for rec in previous_contract.get("shards") or []:
            if isinstance(rec, dict) and rec.get("file"):
                raw_prev.append(rec["file"])
        for fname in raw_prev:
            if not _is_safe_owned_shard_name(fname, prefix):
                raise ValueError(f"previous_contract contains invalid shard name {fname!r}")
            prior_owned.add(fname)

    new_names = {fname for fname, *_ in planned}
    new_folded = {_norm_fname(fname): fname for fname in new_names}

    # Reject case-insensitive shard filename collisions with other manifests sharing this directory.
    other_owned = _other_manifest_owned_shards(root, manifest_name)
    other_folded = {_norm_fname(fname): fname for fname in other_owned}
    for fname in sorted(new_names):
        clash = other_folded.get(_norm_fname(fname))
        if clash is not None:
            raise ValueError(f"Shard filename {fname!r} collides with another manifest's shard {clash!r}")

    disk_exact = {fp.name for fp in root.iterdir() if fp.is_file()} if root.is_dir() else set()
    disk_by_folded = {}
    for dname in sorted(disk_exact):
        disk_by_folded.setdefault(_norm_fname(dname), []).append(dname)
    prior_folded = {_norm_fname(name) for name in prior_owned}

    # Use case-folded subtraction so a case-only rename on Windows never enters post-write cleanup.
    stale_removed = []
    seen_stale_names = set()
    for old_name in sorted(prior_owned):
        if _norm_fname(old_name) in new_folded:
            continue
        old_path = root / old_name
        if not old_path.is_file():
            continue
        actual_name = old_name
        if old_name not in disk_exact:
            for dname in disk_by_folded.get(_norm_fname(old_name), ()):
                try:
                    if os.path.samefile(old_path, root / dname):
                        actual_name = dname
                        break
                except OSError:
                    pass
        if actual_name not in seen_stale_names:
            seen_stale_names.add(actual_name)
            stale_removed.append(actual_name)
    stale_removed.sort()
    case_renames = []
    for new_name in sorted(new_names):
        folded = _norm_fname(new_name)
        for dname in disk_by_folded.get(folded, ()):
            if dname == new_name:
                continue
            same_fs_entry = False
            if (root / new_name).exists():
                try:
                    same_fs_entry = os.path.samefile(root / dname, root / new_name)
                except OSError:
                    same_fs_entry = False
            if folded in prior_folded or same_fs_entry:
                case_renames.append((dname, new_name))

    if stale_policy == "error":
        if stale_removed and case_renames:
            leftover = sorted(stale_removed + [old_name for old_name, _ in case_renames])
            raise ValueError(f"Leftover stale shard file(s) and case-only rename conflict from prior run: {leftover}")
        if stale_removed:
            raise ValueError(f"Leftover stale shard file(s) from prior run: {stale_removed}")
        if case_renames:
            old_cases = [old_name for old_name, _ in case_renames]
            raise ValueError(
                f"Case-only shard rename conflict from prior run (use stale_policy='clean'): {old_cases}"
            )

    # Snapshot existing digests only for exact-cased files not undergoing a case-only rename.
    rename_targets = {new_name for _, new_name in case_renames}
    existing = {}
    for fname in new_names:
        if fname in disk_exact and fname not in rename_targets:
            existing[fname] = sha256_bytes((root / fname).read_bytes())

    # Rename prior case-only colliding paths BEFORE writing new shards so Windows NTFS updates
    # the directory entry to the exact new casing (and POSIX leaves no stale differently-cased file).
    for old_name, new_name in case_renames:
        old_path = root / old_name
        if old_path.is_file():
            os.replace(old_path, root / new_name)

    records = []
    changed_bytes = 0
    for fname, group, blob, manifest, arrays_sha in planned:
        digest = sha256_bytes(blob)
        if existing.get(fname) != digest:
            (root / fname).write_bytes(blob)
            changed_bytes += len(blob)
        records.append({
            "file": fname,
            "group": group,
            "sha256": digest,
            "arrays_sha256": arrays_sha,
            "bytes": len(blob),
            "meshes": [m["name"] for m in manifest],
            "verts": sum(m["verts"] for m in manifest),
            "tris": sum(m["tris"] for m in manifest),
        })

    # Post-write cleanup ONLY removes truly stale shards whose case-folded name is NOT in new_folded.
    for old_name in stale_removed:
        old_path = root / old_name
        if _norm_fname(old_name) not in new_folded and old_path.is_file():
            old_path.unlink()

    contract = build_contract(
        records,
        target_bytes=target_bytes,
        max_bytes=max_bytes,
        mesh_order=mesh_order,
        arrays_sha256=full_arrays_sha,
        prefix=prefix,
        hull_budget_bytes=budget,
        changed_bytes=changed_bytes,
        budget_override_reason=override or None,
        manifest_file=manifest_name,
    )
    manifest_doc = {
        "schema": MANIFEST_SCHEMA,
        "format_version": FORMAT_VERSION,
        "prefix": str(prefix),
        "manifest_file": manifest_name,
        "hull_budget_bytes": contract["hull_budget_bytes"],
        "total_bytes": contract["total_bytes"],
        "budget_exceeded": contract["budget_exceeded"],
        "budget_warning": contract["budget_warning"],
        "shard_order": list(contract["shard_order"]),
        "mesh_order": list(contract["mesh_order"]),
        "arrays_sha256": contract["arrays_sha256"],
        "shards": [
            {"file": r["file"], "group": r["group"], "sha256": r["sha256"], "arrays_sha256": r["arrays_sha256"]}
            for r in records
        ],
    }
    if "budget_override_reason" in contract:
        manifest_doc["budget_override_reason"] = contract["budget_override_reason"]
    manifest_text = json.dumps(manifest_doc, indent=2, sort_keys=True, allow_nan=False) + "\n"
    if not manifest_path.is_file() or manifest_path.read_text(encoding="utf-8") != manifest_text:
        manifest_path.write_text(manifest_text, encoding="utf-8")
    return contract


def _load_shard_internal(path):
    _need_np()
    with np.load(Path(path), allow_pickle=False) as z:
        manifest = json.loads(
            bytes(z["__meta__"].tobytes()).decode("utf-8"),
            parse_constant=_reject_json_constant,
        )
        out = []
        for i, m in enumerate(manifest):
            p = f"m{i:04d}__"
            rec = {
                "name": m["name"],
                "shard": m["shard"],
                "part_id": m["part_id"],
                "parent_id": m["parent_id"],
                "transform": z[f"{p}transform"].astype(np.float32, copy=False),
                "material_slots": list(m["material_slots"]),
                "material_index": z[f"{p}material_index"].astype(np.int32, copy=False),
                "smooth": z[f"{p}smooth"].astype(np.bool_, copy=False),
                "sharp_edges": z[f"{p}sharp_edges"].astype(np.int32, copy=False),
                "V": z[f"{p}V"].astype(np.float32, copy=False),
                "F": z[f"{p}F"],
                "attrs": {k: z[f"{p}attr__{k}"] for k in m["attrs"]},
                "attr_specs": {k: dict(v) for k, v in m["attr_specs"].items()},
                "meta": _validate_canonical_meta_dict(m.get("meta"), path=f"Shard mesh {m['name']!r}: meta"),
            }
            se = rec["sharp_edges"]
            if se.ndim != 2 or se.shape[1] != 2:
                raise ValueError(f"Shard mesh {m['name']!r}: invalid sharp_edges shape {se.shape}")
            if len(se):
                if int(se.min()) < 0 or int(se.max()) >= len(rec["V"]):
                    raise ValueError(
                        f"Shard mesh {m['name']!r}: sharp_edges index out of range for {len(rec['V'])} verts"
                    )
                if np.any(se[:, 0] == se[:, 1]):
                    raise ValueError(f"Shard mesh {m['name']!r}: sharp_edges contains self-edge")
            for ak, aarr in rec["attrs"].items():
                aspec = rec["attr_specs"].get(ak)
                if _is_uv_or_bake_coord(ak, aspec) and aarr.dtype != np.float32:
                    raise ValueError(
                        f"Shard mesh {m['name']!r}: attr {ak!r} UV/bake coordinate dtype must be float32, got {aarr.dtype}"
                    )
                if aarr.dtype == np.float16 and _forbids_float16_bake_vector(ak, aspec, shape=aarr.shape):
                    raise ValueError(
                        f"Shard mesh {m['name']!r}: attr {ak!r} multi-component bake attribute refuses float16"
                    )
            if m.get("has_orig_v"):
                rec["orig_v"] = z[f"{p}orig_v"].astype(np.int32, copy=False)
            if m.get("split") is not None:
                rec["split"] = dict(m["split"])
            if m.get("has_uv"):
                uv = z[f"{p}UV"]
                if uv.dtype != np.float32:
                    raise ValueError(f"Shard mesh {m['name']!r}: UV dtype must be float32, got {uv.dtype}")
                rec["UV"] = uv.astype(np.float32, copy=False)
                rec["uv_spec"] = dict(m["uv_spec"])
            if m.get("has_n"):
                n_arr = z[f"{p}N"]
                if n_arr.dtype != np.int16:
                    raise ValueError(f"Shard mesh {m['name']!r}: N stored dtype must be int16, got {n_arr.dtype}")
                if n_arr.ndim != 2 or n_arr.shape[1] != 3:
                    raise ValueError(f"Shard mesh {m['name']!r}: N must have shape (K, 3), got {n_arr.shape}")
                if len(n_arr) and np.any(np.all(n_arr == 0, axis=1)):
                    raise ValueError(f"Shard mesh {m['name']!r}: N contains zero-length int16 normal")
                rec["N"] = n_arr.astype(np.int16, copy=False)
                rec["n_spec"] = dict(m["n_spec"])
            out.append(rec)
    return out


def _to_public_mesh(rec, *, dequantize=True):
    out = {
        "name": rec["name"],
        "shard": rec["shard"],
        "part_id": rec["part_id"],
        "parent_id": rec["parent_id"],
        "transform": rec["transform"].copy(),
        "material_slots": list(rec["material_slots"]),
        "material_index": rec["material_index"].copy(),
        "smooth": rec["smooth"].copy(),
        "sharp_edges": rec["sharp_edges"].copy(),
        "V": rec["V"].copy(),
        "F": rec["F"].copy(),
        "attrs": {
            k: _public_attr_spec(rec["attrs"][k].copy(), rec["attr_specs"][k])
            for k in sorted(rec["attrs"].keys())
        },
        "meta": _validate_canonical_meta_dict(rec.get("meta"), path=f"Mesh {rec['name']!r}: meta"),
    }
    if "UV" in rec:
        out["UV"] = {"data": rec["UV"].copy(), "domain": rec["uv_spec"]["domain"], "dtype": "float32"}
    if "N" in rec:
        n_data = dequantize_normals(rec["N"]) if dequantize else rec["N"].copy()
        n_dt = "float32" if dequantize else "int16"
        out["N"] = {"data": n_data, "domain": rec["n_spec"]["domain"], "dtype": n_dt}
    return out


def _reassemble_split_group(parent_name, pieces):
    pieces = sorted(pieces, key=lambda r: int(r["split"]["part_index"]))
    part_count = int(pieces[0]["split"]["part_count"])
    if len(pieces) != part_count:
        raise ValueError(f"Split solid {parent_name!r}: expected {part_count} parts, got {len(pieces)}")
    expected_indices = list(range(part_count))
    got_indices = [int(p["split"]["part_index"]) for p in pieces]
    if got_indices != expected_indices:
        raise ValueError(f"Split solid {parent_name!r}: part indices {got_indices} != {expected_indices}")

    total_verts = int(pieces[0]["split"]["total_verts"])
    total_faces = int(pieces[0]["split"]["total_faces"])
    idx_dtype = np.uint16 if total_verts <= UINT16_MAX_VERTS else np.int32

    V = np.empty((total_verts, 3), dtype=np.float32)
    F = np.empty((total_faces, 3), dtype=idx_dtype)
    mat_idx = np.empty(total_faces, dtype=np.int32)
    smooth = np.empty(total_faces, dtype=np.bool_)
    seen_v = np.zeros(total_verts, dtype=np.bool_)

    p0 = pieces[0]
    has_uv = "UV" in p0
    has_n = "N" in p0
    uv_spec = dict(p0["uv_spec"]) if has_uv else None
    n_spec = dict(p0["n_spec"]) if has_n else None

    def _alloc_for_domain(spec, sample_arr):
        dom = spec["domain"]
        n_el = _expected_domain_count(dom, total_verts, total_faces)
        return np.empty((n_el,) + sample_arr.shape[1:], dtype=sample_arr.dtype)

    uv_full = _alloc_for_domain(uv_spec, p0["UV"]) if has_uv else None
    n_full = _alloc_for_domain(n_spec, p0["N"]) if has_n else None
    attr_keys = sorted(p0["attrs"].keys())
    attrs_full = {k: _alloc_for_domain(p0["attr_specs"][k], p0["attrs"][k]) for k in attr_keys}
    attr_specs_full = {}
    edge_chunks = []

    cursor = 0
    for pc in pieces:
        sp_meta = pc["split"]
        f0, f1 = int(sp_meta["face_start"]), int(sp_meta["face_end"])
        if f0 != cursor or f1 < f0 or f1 > total_faces:
            raise ValueError(f"Split solid {parent_name!r}: non-contiguous face range [{f0}, {f1}) at cursor {cursor}")
        cursor = f1
        orig_v = pc["orig_v"].astype(np.int64, copy=False)
        if len(orig_v) != len(pc["V"]):
            raise ValueError(f"Split solid {parent_name!r}: orig_v length mismatch")
        if len(orig_v):
            already = seen_v[orig_v]
            if np.any(already):
                dup_global = orig_v[already]
                if not np.array_equal(V[dup_global], pc["V"][already]):
                    raise ValueError(f"Split solid {parent_name!r}: conflicting shared vertex coordinates")
            V[orig_v] = pc["V"]
        else:
            already = np.empty(0, dtype=np.bool_)
        if f1 > f0:
            F[f0:f1] = orig_v[pc["F"].astype(np.int64, copy=False)].astype(idx_dtype)
            mat_idx[f0:f1] = pc["material_index"]
            smooth[f0:f1] = pc["smooth"]
        if len(pc["sharp_edges"]):
            se_local = pc["sharp_edges"].astype(np.int64, copy=False)
            if se_local.ndim != 2 or se_local.shape[1] != 2:
                raise ValueError(f"Split solid {parent_name!r}: invalid sharp_edges shape {se_local.shape}")
            if int(se_local.min()) < 0 or int(se_local.max()) >= len(orig_v):
                raise ValueError(
                    f"Split solid {parent_name!r}: split piece sharp_edges index out of local range [0, {len(orig_v)})"
                )
            se_global = orig_v[se_local]
            if np.any(se_global[:, 0] == se_global[:, 1]):
                raise ValueError(f"Split solid {parent_name!r}: remapped sharp_edges contains self-edge")
            edge_chunks.append(se_global.astype(np.int32))

        def _place_field(target, piece_arr, dom, label):
            if dom == "POINT":
                if len(orig_v):
                    if np.any(already):
                        if not np.array_equal(target[orig_v[already]], piece_arr[already]):
                            raise ValueError(f"Split solid {parent_name!r}: conflicting shared POINT {label}")
                    target[orig_v] = piece_arr
            elif dom == "FACE":
                if f1 > f0:
                    target[f0:f1] = piece_arr
            elif dom == "CORNER":
                if f1 > f0:
                    target[3 * f0:3 * f1] = piece_arr

        if has_uv:
            _place_field(uv_full, pc["UV"], uv_spec["domain"], "UV")
        if has_n:
            _place_field(n_full, pc["N"], n_spec["domain"], "N")
        for k in attr_keys:
            _place_field(attrs_full[k], pc["attrs"][k], p0["attr_specs"][k]["domain"], f"attr {k!r}")
        if len(orig_v):
            seen_v[orig_v] = True

    if cursor != total_faces:
        raise ValueError(f"Split solid {parent_name!r}: face coverage ended at {cursor} != {total_faces}")
    if not np.all(seen_v):
        raise ValueError(f"Split solid {parent_name!r}: missing vertices during reassembly")

    if edge_chunks:
        sharp_edges = np.unique(np.sort(np.vstack(edge_chunks).astype(np.int32), axis=1), axis=0)
    else:
        sharp_edges = np.empty((0, 2), dtype=np.int32)

    rec = {
        "name": parent_name,
        "shard": p0["shard"],
        "part_id": p0["part_id"],
        "parent_id": p0["parent_id"],
        "transform": p0["transform"],
        "material_slots": list(p0["material_slots"]),
        "material_index": mat_idx,
        "smooth": smooth,
        "sharp_edges": sharp_edges,
        "V": V,
        "F": F,
        "attrs": attrs_full,
        "attr_specs": {},
        "meta": _validate_canonical_meta_dict(p0.get("meta"), path=f"Split solid {parent_name!r}: meta"),
    }
    if has_uv:
        rec["UV"] = uv_full
        rec["uv_spec"] = dict(uv_spec, shape=list(uv_full.shape), count=int(uv_full.shape[0]))
    if has_n:
        rec["N"] = n_full
        rec["n_spec"] = dict(n_spec, shape=list(n_full.shape), count=int(n_full.shape[0]))
    for k in attr_keys:
        rec["attr_specs"][k] = dict(p0["attr_specs"][k], shape=list(attrs_full[k].shape), count=int(attrs_full[k].shape[0]))
    return rec


def _reassemble_and_order(raw_records, mesh_order=None):
    split_groups = {}
    whole = []
    for rec in raw_records:
        if rec.get("split") is not None:
            parent_name = rec["split"]["parent_mesh"]
            split_groups.setdefault(parent_name, []).append(rec)
        else:
            whole.append(rec)
    by_name = {}
    for rec in whole:
        if rec["name"] in by_name:
            raise ValueError(f"Duplicate mesh name on load: {rec['name']!r}")
        by_name[rec["name"]] = rec
    for parent_name, pieces in split_groups.items():
        if parent_name in by_name:
            raise ValueError(f"Split mesh name collides with whole mesh: {parent_name!r}")
        by_name[parent_name] = _reassemble_split_group(parent_name, pieces)
    if mesh_order is not None:
        if set(by_name.keys()) != set(mesh_order) or len(by_name) != len(mesh_order):
            raise ValueError("Loaded mesh names do not match contract mesh_order")
        return [by_name[n] for n in mesh_order]
    return list(by_name.values())


def verify_contract(out_dir, contract, *, max_bytes=MAX_BYTES, check_file_hash=True, reject_stale=True):
    """Verify shards exist, fit hard cap, match file and decoded-array SHA-256, order, and no stale files."""
    root = Path(out_dir)
    cap = min(int(max_bytes), int(contract.get("max_bytes", max_bytes)))
    shards = contract.get("shards") or []
    if not shards:
        raise ValueError("Contract contains no shards")
    prefix = str(contract.get("prefix", ""))
    expected_files = [r["file"] for r in shards]
    expected_folded = {_norm_fname(f): f for f in expected_files}
    if len(set(expected_files)) != len(expected_files) or len(expected_folded) != len(expected_files):
        raise ValueError("Duplicate shard filename in contract")
    if contract.get("shard_order") is not None and expected_files != list(contract["shard_order"]):
        raise ValueError(f"Reordered shards detected: {expected_files} != contract shard_order {contract['shard_order']}")
    if reject_stale:
        expected_exact = set(expected_files)
        manifest_name = str(contract.get("manifest_file") or _manifest_filename(prefix))
        manifest_path = root / manifest_name
        manifest_owned = _read_owned_shards_from_manifest(manifest_path, prefix, require_valid=False)
        manifest_owned_folded = {_norm_fname(f) for f in manifest_owned}
        other_owned = _other_manifest_owned_shards(root, manifest_name)
        other_owned_folded = {_norm_fname(f) for f in other_owned}
        pat = _shard_name_pattern(prefix)
        stale_set = set()
        if root.is_dir():
            for fp in sorted(root.iterdir()):
                if not fp.is_file():
                    continue
                name = fp.name
                folded = _norm_fname(name)
                if name in expected_exact or folded in other_owned_folded:
                    continue
                if folded in expected_folded:
                    stale_set.add(name)
                    continue
                if pat.match(name) or folded in manifest_owned_folded:
                    stale_set.add(name)
        stale = sorted(stale_set)
        if stale:
            raise ValueError(f"Stale leftover shard file(s) present in {root}: {stale}")

    total = 0
    raw_all = []
    for rec in shards:
        fpath = root / rec["file"]
        if not fpath.is_file():
            raise FileNotFoundError(f"Missing shard file: {fpath}")
        data = fpath.read_bytes()
        size = len(data)
        if size > cap:
            raise ValueError(f"Oversize shard {rec['file']}: {size} > {cap} bytes")
        if check_file_hash:
            if size != int(rec["bytes"]):
                raise ValueError(f"Byte length mismatch for {rec['file']}: {size} != {rec['bytes']}")
            digest = sha256_bytes(data)
            if digest != rec["sha256"]:
                raise ValueError(f"SHA-256 tamper detected for {rec['file']}: {digest} != {rec['sha256']}")
        loaded_shard = _load_shard_internal(fpath)
        got_arrays_sha = _mesh_arrays_digest(loaded_shard)
        if rec.get("arrays_sha256") and got_arrays_sha != rec["arrays_sha256"]:
            raise ValueError(
                f"Decoded arrays SHA-256 mismatch for {rec['file']}: {got_arrays_sha} != {rec['arrays_sha256']}"
            )
        if [m["name"] for m in loaded_shard] != list(rec["meshes"]):
            raise ValueError(f"Shard {rec['file']} mesh list does not match contract")
        raw_all.extend(loaded_shard)
        total += size

    if check_file_hash and total != int(contract.get("total_bytes", total)):
        raise ValueError(f"Contract total_bytes mismatch: {total} != {contract.get('total_bytes')}")

    # Verify shard ordering matches split piece sequence and contract mesh_order + full arrays digest.
    seen_split_order = {}
    for m in raw_all:
        if m.get("split") is not None:
            pn = m["split"]["parent_mesh"]
            pi = int(m["split"]["part_index"])
            prev = seen_split_order.get(pn, -1)
            if pi != prev + 1:
                raise ValueError(f"Reordered shard pieces for split solid {pn!r}: got part {pi} after {prev}")
            seen_split_order[pn] = pi
    # Verify non-split shard group ordering has not been permuted relative to contract mesh_order.
    mesh_order = contract.get("mesh_order")
    if mesh_order is not None:
        first_seen_groups = []
        for r in shards:
            if not first_seen_groups or first_seen_groups[-1] != r["group"]:
                if r["group"] in first_seen_groups:
                    raise ValueError(f"Reordered shards detected: group {r['group']!r} is non-contiguous")
                first_seen_groups.append(r["group"])
    reassembled = _reassemble_and_order(raw_all, mesh_order=mesh_order)
    if mesh_order is not None:
        expected_group_order = []
        for m in reassembled:
            if m["shard"] not in expected_group_order:
                expected_group_order.append(m["shard"])
        if first_seen_groups != expected_group_order:
            raise ValueError(f"Reordered shards detected: group order {first_seen_groups} != {expected_group_order}")
    full_sha = _mesh_arrays_digest(reassembled)
    if contract.get("arrays_sha256") and full_sha != contract["arrays_sha256"]:
        raise ValueError(f"Full decoded arrays SHA-256 mismatch: {full_sha} != {contract['arrays_sha256']}")
    return {
        "ok": True,
        "shards_verified": len(shards),
        "total_bytes": total,
        "arrays_sha256": full_sha,
    }


def load_shard(path, *, dequantize=True):
    """Load one .npz shard with allow_pickle=False and optional int16 normal dequantization."""
    return [_to_public_mesh(r, dequantize=dequantize) for r in _load_shard_internal(path)]


def load_shards(out_dir, contract, *, verify=True, dequantize=True, max_bytes=MAX_BYTES, check_file_hash=True, reject_stale=True):
    """Verify contract, reassemble split solids, and restore meshes in exact input order."""
    if verify:
        verify_contract(out_dir, contract, max_bytes=max_bytes, check_file_hash=check_file_hash, reject_stale=reject_stale)
    root = Path(out_dir)
    raw_all = []
    for rec in contract["shards"]:
        raw_all.extend(_load_shard_internal(root / rec["file"]))
    reassembled = _reassemble_and_order(raw_all, mesh_order=contract.get("mesh_order"))
    return [_to_public_mesh(r, dequantize=dequantize) for r in reassembled]


def mirror_mesh(mesh, *, axis=1, matrix=None, new_name=None, new_part_id=None):
    """Mirror or affine-transform a mesh: flip winding, permute every CORNER field (0, 2, 1), and apply inverse-transpose normals."""
    _need_np()
    norm = _normalize_mesh(mesh)
    if matrix is None:
        if axis not in (0, 1, 2):
            raise ValueError(f"Invalid mirror axis {axis!r}; expected 0, 1, or 2")
        M = np.eye(4, dtype=np.float64)
        M[axis, axis] = -1.0
    else:
        M = np.asarray(matrix, dtype=np.float64)
        if M.shape != (4, 4) or not np.all(np.isfinite(M)):
            raise ValueError(f"Expected finite (4, 4) transform matrix, got shape {M.shape}")
    L = M[:3, :3]
    det = float(np.linalg.det(L))
    if abs(det) <= 1e-12:
        raise ValueError("Transform matrix linear 3x3 part is singular")
    is_reflection = det < 0.0
    inv_t = np.linalg.inv(L).T

    with np.errstate(over="ignore"):
        v_trans = norm["V"].astype(np.float64) @ L.T + M[:3, 3]
    V_new = _cast_finite_float32(v_trans, "Transformed vertices")
    n_faces = len(norm["F"])
    F_new = norm["F"][:, [0, 2, 1]].copy() if is_reflection else norm["F"].copy()

    def _permute_corner(arr):
        if not is_reflection or n_faces == 0:
            return arr.copy()
        reshaped = arr.reshape((n_faces, 3) + arr.shape[1:])
        return np.ascontiguousarray(reshaped[:, [0, 2, 1], ...].reshape(arr.shape))

    out = {
        "name": _as_plain_str(new_name) if new_name is not None else norm["name"],
        "shard": norm["shard"],
        "part_id": _as_plain_str(new_part_id) if new_part_id is not None else (_as_plain_str(new_name) if new_name is not None else norm["part_id"]),
        "parent_id": norm["parent_id"],
        "transform": norm["transform"].copy(),
        "material_slots": list(norm["material_slots"]),
        "material_index": norm["material_index"].copy(),
        "smooth": norm["smooth"].copy(),
        "sharp_edges": norm["sharp_edges"].copy(),
        "V": V_new,
        "F": F_new,
        "attrs": {},
        "meta": _validate_canonical_meta_dict(norm.get("meta"), path=f"Mesh {norm['name']!r}: meta"),
    }

    if "UV" in norm:
        uv_dom = norm["uv_spec"]["domain"]
        uv_data = _permute_corner(norm["UV"]) if uv_dom == "CORNER" else norm["UV"].copy()
        out["UV"] = {"data": uv_data, "domain": uv_dom, "dtype": "float32"}

    if "N" in norm:
        n_dom = norm["n_spec"]["domain"]
        # Use raw float32 input normals when available to avoid double quantization loss during mirror.
        raw_n = np.asarray(mesh["N"]["data"])
        n_f64 = dequantize_normals(raw_n).astype(np.float64) if raw_n.dtype == np.int16 else raw_n.astype(np.float64)
        if n_dom == "CORNER":
            n_f64 = _permute_corner(n_f64)
        n_t = n_f64 @ inv_t.T
        lens = np.linalg.norm(n_t, axis=1)
        if len(n_t) and np.any(lens <= 1e-12):
            raise ValueError("Normal became zero-length under inverse-transpose transform")
        n_unit = (n_t / lens[:, None]).astype(np.float32) if len(n_t) else np.empty((0, 3), dtype=np.float32)
        out["N"] = {"data": n_unit, "domain": n_dom, "dtype": "float32"}

    for k, arr in norm["attrs"].items():
        spec = norm["attr_specs"][k]
        data = _permute_corner(arr) if spec["domain"] == "CORNER" else arr.copy()
        out["attrs"][k] = _public_attr_spec(data, spec)
    return out
