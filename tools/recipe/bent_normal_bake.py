"""Bake OpenGL tangent-space bent normal maps for Voidsworn ship hulls using Blender 4.5 Cycles CPU.

Issue 4341 (Refs #4255): 2-hull trial pipeline for Sunward V15_37 (voidsworn_S11) and Hullbreaker
C14s_23 (corsair_A19). Produces sibling `*_bent_normal.png` maps beside existing `*_orm.png` atlases
without modifying `build\\godot` unless explicitly requested.

Method (physically exact cosine-weighted sky bent normal in tangent space):
  1. Isolate the target atlas mesh (hull or parts, stripping Blender `.001`/`.002` duplicate suffixes
     so split turret materials like `C14s_23_parts.001` are baked with their atlas) while keeping all
     other exterior meshes visible as Cycles ray occluders, excluding interior rooms.
  2. Compute MikkTSpace tangents (`mesh.calc_tangents`) on a triangulated bake copy and store
     per-corner `bitangent_sign` (+1/-1) in a CORNER float attribute (`bn_bsign`).
  3. Bake two direct-only Cycles diffuse passes (`max_bounces = 0`, zero scene lights, CPU by default)
     against positive and negative world-direction sky environments (`max(w, 0)` and `max(-w, 0)`).
     Their difference `B_world = pos - neg` equals the cosine-weighted average unoccluded sky vector.
  4. Bake 1-sample EMIT tangent-frame passes for world normal `N`, UV tangent `T`, and UV coverage +
     `bn_bsign`. Orthonormalize `(T, B_tan, N)` with `B_tan = bsign * cross(N, T)` (OpenGL +Y up,
     matching Blender `POS_Y` and Godot 4.5+ `BENT_NORMAL_MAP`), project `B_world`, clamp `Z > 0`,
     re-normalize to unit length, and fill UV gutters via push-pull dilation.
  5. Save 8-bit Non-Color PNGs (`<CODE>_bent_normal.png` and `<CODE>_parts_bent_normal.png`) plus a
     JSON quality and material-audit report (`<CODE>_bent_normal_report.json`).

Usage (Windows PowerShell / cmd, Blender 4.5.14 CPU):
  blender.exe -b --python-exit-code 1 -P tools/recipe/bent_normal_bake.py -- ^
      --input C:\\Users\\rcbai\\Downloads\\voidsworn_test\\build\\godot\\assets\\ships\\V15_37\\V15_37.glb ^
      --out C:\\Users\\rcbai\\Downloads\\voidsworn_test\\bent_normal_trial\\V15_37 ^
      --samples 64 --res 2048
"""

import argparse
from fractions import Fraction
import json
import re
import sys
import time
from pathlib import Path

_SAFE_CODE_RE = re.compile(r"^[A-Za-z0-9_]+$")
_BLENDER_SUFFIX_RE = re.compile(r"\.\d{3,}$")
_EXCLUDED_COLLECTION_NAMES = frozenset({"gltf_not_exported"})
MAX_FALLBACK_PCT = 75.0


def parse_args(argv):
    if "--" in argv:
        argv = argv[argv.index("--") + 1 :]
    else:
        argv = []
    parser = argparse.ArgumentParser(
        description="Bake OpenGL tangent-space bent normal maps for a Voidsworn ship .glb or .blend."
    )
    parser.add_argument(
        "--input",
        required=True,
        type=Path,
        help="Path to ship .glb (preferred: exact exported UVs) or stage-5 .blend.",
    )
    parser.add_argument(
        "--out",
        required=True,
        type=Path,
        help="Output folder for *_bent_normal.png maps and JSON report (kept outside build/godot by default).",
    )
    parser.add_argument(
        "--code",
        default="",
        help="Ship code prefix matching ^[A-Za-z0-9_]+$ (e.g. V15_37 or C14s_23). Defaults to input stem.",
    )
    parser.add_argument(
        "--targets",
        default="hull,parts",
        help="Comma-separated atlas targets to bake: hull, parts (default: hull,parts).",
    )
    parser.add_argument(
        "--res",
        type=int,
        default=0,
        help="Bake resolution in pixels (0 = match sibling *_orm.png size up to --max-res, else 2048).",
    )
    parser.add_argument(
        "--max-res",
        type=int,
        default=4096,
        help="Maximum auto-detected bake resolution when --res 0 (default: 4096).",
    )
    parser.add_argument(
        "--samples",
        type=int,
        default=64,
        help="Cycles sky-direction samples per pass (default: 64; 32 for quick trials, 128 for final).",
    )
    parser.add_argument(
        "--device",
        choices=("CPU", "GPU"),
        default="CPU",
        help="Cycles compute device (default: CPU so RTX 5080 stays free during playtests).",
    )
    parser.add_argument(
        "--flip-y",
        action="store_true",
        help="Invert green channel (DirectX -Y). Leave off for Godot 4.5+ OpenGL +Y tangent space.",
    )
    parser.add_argument(
        "--allow-in-place",
        action="store_true",
        help="Allow writing directly into a build/godot folder (blocked by default for safety).",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Inspect scene targets and print planned outputs without running Cycles.",
    )
    return parser.parse_args(argv)


def validate_code(code):
    """Enforce a safe filename stem with no path separators, dots, or traversal segments."""
    if not code or not _SAFE_CODE_RE.match(code):
        raise ValueError(
            f"invalid --code {code!r}: expected a safe filename stem matching ^[A-Za-z0-9_]+$"
        )
    return code


def strip_blender_suffix(name):
    """Strip Blender duplicate numeric suffixes such as .001 or .002."""
    return _BLENDER_SUFFIX_RE.sub("", (name or "").strip())


def _is_build_godot_path(path_obj):
    parts = [p.lower() for p in path_obj.resolve().parts]
    for i in range(len(parts) - 1):
        if parts[i] == "build" and parts[i + 1] == "godot":
            return True
    return False


def validate_output_path(dest_path, out_dir, allow_in_place=False):
    """Verify every resolved PNG/report path stays inside out_dir and outside build/godot."""
    resolved_out = out_dir.resolve()
    resolved_dest = dest_path.resolve()
    if resolved_dest.parent != resolved_out:
        raise ValueError(
            f"destination {resolved_dest} escapes --out directory {resolved_out}"
        )
    if _is_build_godot_path(resolved_dest) and not allow_in_place:
        raise ValueError(
            f"destination {resolved_dest} resolves inside build/godot; pass --allow-in-place explicitly"
        )
    return resolved_dest


def _detect_sibling_res(input_path, code, target_key, fallback, max_res):
    suffix = "_orm.png" if target_key == "hull" else "_parts_orm.png"
    orm_path = input_path.parent / f"{code}{suffix}"
    if orm_path.is_file():
        try:
            from PIL import Image

            with Image.open(orm_path) as im:
                size = max(im.size)
                if size > 0:
                    return min(size, max_res)
        except Exception:
            pass
    return fallback


def _is_interior_name(name):
    lower = strip_blender_suffix(name).lower()
    return "_inside_" in lower or lower.startswith("in_") or "interior" in lower


def _is_interior_material(mat):
    if mat is None:
        return False
    if _is_interior_name(mat.name):
        return True
    return bool(mat.get("interior_role"))


def classify_material_name(mat_name, code, obj_role="", p3_textured=False, interior_role=False):
    """Classify a material name (stripping Blender .NNN suffixes) into hull, parts, interior, or occluder."""
    if interior_role or obj_role == "interior" or _is_interior_name(mat_name):
        return "interior"
    base = strip_blender_suffix(mat_name)
    lower = base.lower()
    code_l = code.lower()
    if lower in (f"{code_l}_hull", f"{code_l}_hull_mat") or (obj_role == "hull" and p3_textured):
        return "hull"
    if lower in (f"{code_l}_parts", f"{code_l}_parts_mat") or (
        obj_role not in ("hull", "interior", "") and p3_textured
    ):
        return "parts"
    return "occluder"


def _classify_material(mat, code, obj_role):
    name = mat.name if mat is not None else ""
    p3_tex = bool(mat.get("p3_textured")) if mat is not None else False
    int_role = bool(mat.get("interior_role")) if mat is not None else False
    return classify_material_name(name, code, obj_role=obj_role, p3_textured=p3_tex, interior_role=int_role)


def _import_gltf(bpy, input_path):
    """Import a glTF/GLB with disable_bone_shape=True when Blender's importer supports it."""
    gltf_op = bpy.ops.import_scene.gltf
    kwargs = {"filepath": str(input_path), "merge_vertices": False}
    supports_disable = None
    try:
        supports_disable = "disable_bone_shape" in gltf_op.get_rna_type().properties
    except Exception:
        supports_disable = None

    if supports_disable is True:
        kwargs["disable_bone_shape"] = True
        gltf_op(**kwargs)
    elif supports_disable is False:
        gltf_op(**kwargs)
    else:
        try:
            gltf_op(**kwargs, disable_bone_shape=True)
        except TypeError as err:
            if "disable_bone_shape" not in str(err):
                raise
            gltf_op(**kwargs)


def _load_scene(bpy, input_path):
    ext = input_path.suffix.lower()
    if ext in (".glb", ".gltf"):
        bpy.ops.wm.read_factory_settings(use_empty=True)
        _import_gltf(bpy, input_path)
    elif ext == ".blend":
        bpy.ops.wm.open_mainfile(filepath=str(input_path))
    else:
        raise ValueError(f"Unsupported input format: {input_path.suffix} (expected .glb, .gltf, or .blend)")


def is_excluded_collection_name(name):
    """Return True for Blender glTF helper collections such as glTF_not_exported(.001)."""
    return strip_blender_suffix(name).lower() in _EXCLUDED_COLLECTION_NAMES


def _collection_key(col):
    as_ptr = getattr(col, "as_pointer", None)
    if callable(as_ptr):
        return ("ptr", as_ptr())
    return ("id", id(col))


def collect_collection_visibility(layer_collection):
    """Walk a view-layer LayerCollection tree and return (active_keys, not_exported_keys).

    active_keys: collection keys reachable through at least one non-excluded, non-hidden path.
    not_exported_keys: collection keys named glTF_not_exported or nested under one.
    """
    active_keys = set()
    not_exported_keys = set()
    if layer_collection is None:
        return active_keys, not_exported_keys

    def _walk(lc, ancestor_hidden, ancestor_not_exported):
        col = lc.collection
        key = _collection_key(col)
        col_not_exported = ancestor_not_exported or is_excluded_collection_name(getattr(col, "name", ""))
        col_hidden_inherited = (
            ancestor_hidden
            or bool(getattr(lc, "hide_viewport", False))
            or bool(getattr(col, "hide_render", False))
            or bool(getattr(col, "hide_viewport", False))
        )
        col_excluded = bool(getattr(lc, "exclude", False))
        if col_not_exported:
            not_exported_keys.add(key)
        elif not col_hidden_inherited and not col_excluded:
            active_keys.add(key)
        for child in getattr(lc, "children", ()):
            _walk(child, col_hidden_inherited, col_not_exported)

    _walk(layer_collection, False, False)
    return active_keys, not_exported_keys


def should_include_mesh_object(obj, layer_collection=None, visibility=None):
    """Return (include, reason) deciding if a scene object should enter the bent-normal scene."""
    if getattr(obj, "type", "") != "MESH":
        return False, "not_mesh"
    if bool(getattr(obj, "hide_render", False)):
        return False, "hide_render"
    if hasattr(obj, "get") and obj.get("proxy"):
        return False, "proxy"

    cols = tuple(getattr(obj, "users_collection", ()) or ())
    if visibility is None and layer_collection is not None:
        visibility = collect_collection_visibility(layer_collection)

    if visibility is not None:
        active_keys, not_exported_keys = visibility
        for col in cols:
            key = _collection_key(col)
            if is_excluded_collection_name(getattr(col, "name", "")) or key in not_exported_keys:
                return False, "gltf_not_exported"
        if cols and not any(_collection_key(col) in active_keys for col in cols):
            return False, "hidden_or_excluded_collection"
    else:
        for col in cols:
            if is_excluded_collection_name(getattr(col, "name", "")):
                return False, "gltf_not_exported"
        if cols:
            has_visible = any(
                not bool(getattr(col, "hide_render", False))
                and not bool(getattr(col, "hide_viewport", False))
                and not bool(getattr(col, "exclude", False))
                for col in cols
            )
            if not has_visible:
                return False, "hidden_or_excluded_collection"

    return True, "included"


def filter_scene_mesh_objects(objects, layer_collection=None):
    """Filter scene objects into (included_meshes, skipped_meshes) using collection visibility rules."""
    visibility = collect_collection_visibility(layer_collection) if layer_collection is not None else None
    included = []
    skipped = []
    for obj in objects:
        ok, reason = should_include_mesh_object(obj, layer_collection=layer_collection, visibility=visibility)
        if ok:
            included.append(obj)
        elif reason != "not_mesh":
            skipped.append(
                {
                    "name": getattr(obj, "name", ""),
                    "reason": reason,
                    "collections": sorted(
                        getattr(c, "name", "") for c in (getattr(obj, "users_collection", ()) or ())
                    ),
                }
            )
    return included, skipped


def classify_mesh_polygons(obj_name, obj_role, materials, poly_material_indices, code):
    """Classify polygon indices into hull/parts/occluder and record material audit entries.

    Any polygon with no assigned material (empty material list, None slot, or out-of-range
    material index) is explicitly recorded as '<no_material:<obj_name>>' and flagged in
    has_no_material so material-less occluders are never silently dropped from the audit.
    """
    per_bucket = {"hull": [], "parts": [], "occluder": []}
    seen = {"hull": set(), "parts": set(), "occluder": set(), "interior": set()}
    mat_count = len(materials)
    slot_info = [
        (None, None) if m is None else (_classify_material(m, code, obj_role), m.name)
        for m in materials
    ]
    none_cls = _classify_material(None, code, obj_role)
    used_slots = set()
    has_no_material = False

    for poly_idx, mat_idx in enumerate(poly_material_indices):
        if 0 <= mat_idx < mat_count and slot_info[mat_idx][0] is not None:
            cls = slot_info[mat_idx][0]
            used_slots.add(mat_idx)
        else:
            cls = none_cls
            has_no_material = True
        if cls == "interior":
            continue
        per_bucket[cls].append(poly_idx)

    for idx in used_slots:
        cls, name = slot_info[idx]
        seen[cls].add(name)
    if has_no_material:
        seen[none_cls].add(f"<no_material:{obj_name}>")

    return per_bucket, seen, has_no_material


def build_material_audit(
    seen_mats,
    no_material_meshes,
    code,
    skipped_objects=None,
    no_material_interior_meshes=None,
):
    """Build the JSON-serializable material and scene-filter audit dictionary."""
    code_l = code.lower()
    unmatched = []
    for raw_name in sorted(seen_mats["occluder"]):
        stripped = strip_blender_suffix(raw_name).lower()
        if stripped.startswith(f"{code_l}_") and stripped != f"{code_l}_glow":
            unmatched.append(raw_name)
    interior_no_mat = set(no_material_interior_meshes or ())
    all_no_mat = set(no_material_meshes or ()) | interior_no_mat
    return {
        "hull": sorted(seen_mats["hull"]),
        "parts": sorted(seen_mats["parts"]),
        "occluder": sorted(seen_mats["occluder"]),
        "interior": sorted(seen_mats["interior"]),
        "unmatched_code_materials": unmatched,
        "no_material_meshes": sorted(all_no_mat),
        "no_material_interior_meshes": sorted(interior_no_mat),
        "skipped_objects": sorted(
            list(skipped_objects or ()),
            key=lambda item: (item.get("name", ""), item.get("reason", "")),
        ),
    }


def _target_exceeds_fallback_limit(metrics, max_fallback_pct):
    """Evaluate fallback_pct > max_fallback_pct using exact texel counts before rounding when present."""
    if "fallback_texels" in metrics and "sky_visible_texels" in metrics:
        fallback_count = int(metrics["fallback_texels"])
        sky_count = int(metrics["sky_visible_texels"])
        valid_count = fallback_count + sky_count
        if valid_count <= 0:
            return False, 0.0, fallback_count, valid_count
        exceeds = Fraction(fallback_count * 100, valid_count) > Fraction(str(max_fallback_pct))
        exact_pct = 100.0 * fallback_count / valid_count
        return exceeds, exact_pct, fallback_count, valid_count
    fallback_pct = float(metrics.get("fallback_pct", 0.0))
    return fallback_pct > max_fallback_pct, fallback_pct, None, None


def find_fallback_failures(results, max_fallback_pct=MAX_FALLBACK_PCT):
    """Return failure strings for any baked target whose unrounded fallback rate exceeds max_fallback_pct."""
    failures = []
    for target_name, metrics in results.items():
        exceeds, exact_pct, fallback_count, valid_count = _target_exceeds_fallback_limit(
            metrics, max_fallback_pct
        )
        if exceeds:
            if fallback_count is not None and valid_count is not None:
                pct_text = f"{exact_pct:.4f}% ({fallback_count}/{valid_count} texels)"
            else:
                pct_text = f"{exact_pct:.2f}%"
            failures.append(
                f"{target_name}: fallback_pct={pct_text} exceeds {max_fallback_pct:.2f}% "
                "(likely enclosing occluder such as glTF_not_exported bone shape)"
            )
    return failures


def enforce_fallback_gate(results, max_fallback_pct=MAX_FALLBACK_PCT):
    """Exit non-zero when any baked target exceeds max_fallback_pct."""
    failures = find_fallback_failures(results, max_fallback_pct=max_fallback_pct)
    if failures:
        raise SystemExit(f"[bent_normal_bake] FAILED: {'; '.join(failures)}")


def resolve_object_materials(obj, mesh):
    """Resolve effective per-slot materials, honoring OBJECT-linked overrides over mesh data."""
    mesh_mats = list(getattr(mesh, "materials", ()) or ())
    slots = list(getattr(obj, "material_slots", ()) or ())
    count = max(len(mesh_mats), len(slots))
    resolved = []
    for idx in range(count):
        mesh_mat = mesh_mats[idx] if idx < len(mesh_mats) else None
        if idx < len(slots):
            slot = slots[idx]
            slot_link = getattr(slot, "link", "DATA")
            slot_mat = getattr(slot, "material", None)
            if slot_link == "OBJECT":
                resolved.append(slot_mat if slot_mat is not None else mesh_mat)
            else:
                resolved.append(mesh_mat if mesh_mat is not None else slot_mat)
        else:
            resolved.append(mesh_mat)
    return resolved


def isolate_bake_scene(bpy, buckets):
    """Switch to a dedicated bake-only scene containing only the newly created bake copies.

    Isolating bake copies in a fresh scene guarantees that no original object, driver on
    hide_render, collection instancer, light, or visibility override can ever leak into Cycles.
    """
    bake_objs = [o for objs in buckets.values() for o in objs]
    win = getattr(bpy.context, "window", None)
    if win is not None:
        bake_sc = bpy.data.scenes.new("_bn_bake_scene")
        for o in bake_objs:
            bake_sc.collection.objects.link(o)
        win.scene = bake_sc
        return bake_sc

    # Defensive fallback if Blender runs without a window handle: unlink every original
    # child collection and object from the active scene, then link only bake copies.
    sc = bpy.context.scene
    for child_col in list(sc.collection.children):
        sc.collection.children.unlink(child_col)
    for obj in list(sc.collection.objects):
        sc.collection.objects.unlink(obj)
    for o in bake_objs:
        sc.collection.objects.link(o)
    return sc


def _build_split_copies(bpy, bmesh, code):
    """Build world-space triangulated copies split into hull, parts, and extra exterior occluders."""
    sc = bpy.context.scene
    dg = bpy.context.evaluated_depsgraph_get()
    layer_collection = getattr(bpy.context.view_layer, "layer_collection", None)
    original_scene_objs = list(sc.objects)
    originals, skipped_objects = filter_scene_mesh_objects(original_scene_objs, layer_collection=layer_collection)

    buckets = {"hull": [], "parts": [], "occluder": []}
    seen_mats = {"hull": set(), "parts": set(), "occluder": set(), "interior": set()}
    no_material_meshes = set()
    no_material_interior_meshes = set()
    for orig in originals:
        obj_role = str(orig.get("role", ""))
        oe = orig.evaluated_get(dg)
        me = oe.to_mesh()
        if not me.polygons:
            oe.to_mesh_clear()
            continue
        mats = resolve_object_materials(oe, me)
        per_bucket, obj_seen, has_no_material = classify_mesh_polygons(
            orig.name,
            obj_role,
            mats,
            (poly.material_index for poly in me.polygons),
            code,
        )
        for cls_key, names in obj_seen.items():
            seen_mats[cls_key].update(names)
        if has_no_material:
            no_material_meshes.add(orig.name)
            if obj_role == "interior":
                no_material_interior_meshes.add(orig.name)
        if obj_role == "interior":
            oe.to_mesh_clear()
            continue

        for cls, poly_indices in per_bucket.items():
            if not poly_indices:
                continue
            keep = set(poly_indices)
            bm = bmesh.new()
            bm.from_mesh(me)
            bm.transform(orig.matrix_world)
            drop = [f for f in bm.faces if f.index not in keep]
            if drop:
                bmesh.ops.delete(bm, geom=drop, context="FACES")
            if not bm.faces:
                bm.free()
                continue
            bmesh.ops.triangulate(bm, faces=bm.faces)
            mesh_copy = bpy.data.meshes.new(f"_bn_{cls}_{orig.name}")
            bm.to_mesh(mesh_copy)
            bm.free()
            obj_copy = bpy.data.objects.new(f"_bn_{cls}_{orig.name}", mesh_copy)
            buckets[cls].append(obj_copy)

        oe.to_mesh_clear()

    # Isolate only the newly created bake copies in a fresh bake-only scene so no original
    # objects, hide_render drivers, lights, or collection instancers can render in Cycles.
    isolate_bake_scene(bpy, buckets)

    joined = {}
    for cls, objs in buckets.items():
        if not objs:
            continue
        bpy.ops.object.select_all(action="DESELECT")
        for o in objs:
            o.hide_set(False)
            o.hide_render = False
            o.select_set(True)
        bpy.context.view_layer.objects.active = objs[0]
        if len(objs) > 1:
            bpy.ops.object.join()
        j = bpy.context.view_layer.objects.active
        j.name = f"_bn_joined_{cls}"
        joined[cls] = j

    material_audit = build_material_audit(
        seen_mats,
        no_material_meshes,
        code,
        skipped_objects=skipped_objects,
        no_material_interior_meshes=no_material_interior_meshes,
    )
    return joined, material_audit


def _stamp_bitangent_sign(obj):
    """Compute MikkTSpace tangents on active UV layer and store corner bitangent_sign (+1/-1)."""
    import numpy as np

    me = obj.data
    if not me.uv_layers:
        raise ValueError(f"Mesh {obj.name} has no UV layer for bent normal baking")
    uv_name = me.uv_layers.active.name
    me.calc_tangents(uvmap=uv_name)
    n_loops = len(me.loops)
    signs = np.empty(n_loops, dtype=np.float32)
    me.loops.foreach_get("bitangent_sign", signs)
    attr = me.attributes.get("bn_bsign")
    if attr is not None:
        me.attributes.remove(attr)
    attr = me.attributes.new("bn_bsign", "FLOAT", "CORNER")
    # Encode -1 -> 0.0, +1 -> 1.0 for safe unsigned EMIT readback.
    attr.data.foreach_set("value", np.where(signs >= 0.0, 1.0, 0.0).astype(np.float32))
    me.free_tangents()
    return uv_name


def _configure_cycles(bpy, samples, device):
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.samples = samples
    sc.cycles.use_adaptive_sampling = False
    sc.cycles.use_denoising = False
    sc.cycles.max_bounces = 0
    sc.cycles.diffuse_bounces = 0
    sc.cycles.glossy_bounces = 0
    sc.cycles.transmission_bounces = 0
    sc.cycles.volume_bounces = 0
    sc.cycles.transparent_max_bounces = 0
    sc.view_settings.view_transform = "Standard"
    sc.view_settings.look = "None"
    sc.view_settings.exposure = 0.0
    sc.view_settings.gamma = 1.0

    if device == "GPU":
        r209 = Path(__file__).resolve().parent.parent / "blender" / "r209"
        if str(r209) not in sys.path:
            sys.path.insert(0, str(r209))
        try:
            from cycles_devices import configure_cycles_device

            return configure_cycles_device(sc)
        except Exception:
            pass
    sc.cycles.device = "CPU"
    return "CPU"


def _setup_sky_direction_world(bpy, sign):
    """Configure World shader to emit max(sign * ray_dir, 0) in world space."""
    sc = bpy.context.scene
    if sc.world is None:
        sc.world = bpy.data.worlds.new("_bn_world")
    w = sc.world
    w.use_nodes = True
    nt = w.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputWorld")
    bg = nt.nodes.new("ShaderNodeBackground")
    bg.inputs["Strength"].default_value = 1.0
    tc = nt.nodes.new("ShaderNodeTexCoord")

    dir_socket = tc.outputs["Generated"]
    if sign < 0.0:
        scale = nt.nodes.new("ShaderNodeVectorMath")
        scale.operation = "SCALE"
        scale.inputs["Scale"].default_value = -1.0
        nt.links.new(dir_socket, scale.inputs[0])
        dir_socket = scale.outputs["Vector"]

    clamp_pos = nt.nodes.new("ShaderNodeVectorMath")
    clamp_pos.operation = "MAXIMUM"
    clamp_pos.inputs[1].default_value = (0.0, 0.0, 0.0)
    nt.links.new(dir_socket, clamp_pos.inputs[0])

    nt.links.new(clamp_pos.outputs["Vector"], bg.inputs["Color"])
    nt.links.new(bg.outputs["Background"], out.inputs["Surface"])


def _new_float_image(bpy, name, res):
    old = bpy.data.images.get(name)
    if old is not None:
        bpy.data.images.remove(old)
    im = bpy.data.images.new(name, res, res, alpha=False, float_buffer=True)
    im.colorspace_settings.name = "Non-Color"
    im.generated_color = (0.0, 0.0, 0.0, 1.0)
    return im


def _make_bake_material(bpy, name, mode, uv_name, target_image):
    old = bpy.data.materials.get(name)
    if old is not None:
        bpy.data.materials.remove(old)
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = target_image
    nt.nodes.active = tex

    if mode == "diffuse_sky":
        diff = nt.nodes.new("ShaderNodeBsdfDiffuse")
        diff.inputs["Color"].default_value = (1.0, 1.0, 1.0, 1.0)
        diff.inputs["Roughness"].default_value = 0.0
        nt.links.new(diff.outputs["BSDF"], out.inputs["Surface"])
    elif mode in ("world_normal", "world_tangent"):
        em = nt.nodes.new("ShaderNodeEmission")
        em.inputs["Strength"].default_value = 1.0
        if mode == "world_normal":
            src = nt.nodes.new("ShaderNodeNewGeometry").outputs["Normal"]
        else:
            tan = nt.nodes.new("ShaderNodeTangent")
            tan.direction_type = "UV_MAP"
            tan.uv_map = uv_name
            src = tan.outputs["Tangent"]
        mul = nt.nodes.new("ShaderNodeVectorMath")
        mul.operation = "MULTIPLY_ADD"
        mul.inputs[1].default_value = (0.5, 0.5, 0.5)
        mul.inputs[2].default_value = (0.5, 0.5, 0.5)
        nt.links.new(src, mul.inputs[0])
        nt.links.new(mul.outputs["Vector"], em.inputs["Color"])
        nt.links.new(em.outputs["Emission"], out.inputs["Surface"])
    elif mode == "mask_bsign":
        em = nt.nodes.new("ShaderNodeEmission")
        em.inputs["Strength"].default_value = 1.0
        attr = nt.nodes.new("ShaderNodeAttribute")
        attr.attribute_type = "GEOMETRY"
        attr.attribute_name = "bn_bsign"
        comb = nt.nodes.new("ShaderNodeCombineColor")
        comb.inputs[0].default_value = 1.0
        nt.links.new(attr.outputs["Fac"], comb.inputs[1])
        comb.inputs[2].default_value = 0.0
        nt.links.new(comb.outputs["Color"], em.inputs["Color"])
        nt.links.new(em.outputs["Emission"], out.inputs["Surface"])
    else:
        raise ValueError(f"Unknown bake material mode: {mode}")

    return mat


def _set_material(obj, mat):
    obj.data.materials.clear()
    obj.data.materials.append(mat)
    for poly in obj.data.polygons:
        poly.material_index = 0


def _read_pixels_rgb(im):
    import numpy as np

    w, h = im.size
    buf = np.empty(w * h * 4, dtype=np.float32)
    im.pixels.foreach_get(buf)
    return buf.reshape(h, w, 4)[..., :3].copy()


def _bake_pass(bpy, obj, bake_type, samples, image):
    sc = bpy.context.scene
    sc.cycles.samples = samples
    rb = sc.render.bake
    rb.use_selected_to_active = False
    rb.target = "IMAGE_TEXTURES"
    rb.margin = 0
    rb.use_clear = True
    if bake_type == "DIFFUSE":
        rb.use_pass_direct = True
        rb.use_pass_indirect = False
        rb.use_pass_color = False
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.bake(type=bake_type)
    return _read_pixels_rgb(image)


def _dilate_tangent_space(vec_ts, valid_mask):
    """Push-pull pyramid dilation in tangent space so UV gutters never bleed black into mipmaps."""
    import numpy as np

    known = valid_mask.astype(np.float32)
    if known.all() or not known.any():
        return vec_ts
    levels = [(vec_ts * known[..., None], known)]
    while min(levels[-1][1].shape) > 1:
        v, k = levels[-1]
        hh = (k.shape[0] + 1) // 2 * 2
        ww = (k.shape[1] + 1) // 2 * 2
        v = np.pad(v, ((0, hh - v.shape[0]), (0, ww - v.shape[1]), (0, 0)))
        k = np.pad(k, ((0, hh - k.shape[0]), (0, ww - k.shape[1])))
        levels.append((v.reshape(hh // 2, 2, ww // 2, 2, 3).sum((1, 3)), k.reshape(hh // 2, 2, ww // 2, 2).sum((1, 3))))
    filled = levels[-1][0] / np.maximum(levels[-1][1], 1e-9)[..., None]
    for v, k in reversed(levels[:-1]):
        up = np.repeat(np.repeat(filled, 2, 0), 2, 1)[: k.shape[0], : k.shape[1]]
        mine = v / np.maximum(k, 1e-9)[..., None]
        filled = np.where((k > 0)[..., None], mine, up)
    out = np.where(valid_mask[..., None], vec_ts, filled)
    lengths = np.linalg.norm(out, axis=2, keepdims=True)
    ok = lengths[..., 0] > 1e-6
    np.divide(out, np.where(ok[..., None], lengths, 1.0), out=out)
    out[~ok] = (0.0, 0.0, 1.0)
    return out


def _normalize_3(arr, fallback=(0.0, 0.0, 1.0)):
    import numpy as np

    lengths = np.linalg.norm(arr, axis=2, keepdims=True)
    ok = lengths[..., 0] > 1e-6
    out = np.empty_like(arr)
    np.divide(arr, np.where(ok[..., None], lengths, 1.0), out=out)
    out[~ok] = fallback
    return out, ok


def _bake_target(bpy, obj, uv_name, res, samples, flip_y, out_path):
    import numpy as np

    t0 = time.time()
    im_pos = _new_float_image(bpy, "_bn_pos", res)
    im_neg = _new_float_image(bpy, "_bn_neg", res)
    im_nrm = _new_float_image(bpy, "_bn_nrm", res)
    im_tan = _new_float_image(bpy, "_bn_tan", res)
    im_msk = _new_float_image(bpy, "_bn_msk", res)

    # 1. Sky direction passes (+ and -).
    mat_pos = _make_bake_material(bpy, "_bn_mat_pos", "diffuse_sky", uv_name, im_pos)
    _set_material(obj, mat_pos)
    _setup_sky_direction_world(bpy, +1.0)
    pos_rgb = _bake_pass(bpy, obj, "DIFFUSE", samples, im_pos)

    mat_neg = _make_bake_material(bpy, "_bn_mat_neg", "diffuse_sky", uv_name, im_neg)
    _set_material(obj, mat_neg)
    _setup_sky_direction_world(bpy, -1.0)
    neg_rgb = _bake_pass(bpy, obj, "DIFFUSE", samples, im_neg)

    # 2. Fast 1-sample tangent frame + coverage passes.
    mat_nrm = _make_bake_material(bpy, "_bn_mat_nrm", "world_normal", uv_name, im_nrm)
    _set_material(obj, mat_nrm)
    nrm_raw = _bake_pass(bpy, obj, "EMIT", 1, im_nrm)

    mat_tan = _make_bake_material(bpy, "_bn_mat_tan", "world_tangent", uv_name, im_tan)
    _set_material(obj, mat_tan)
    tan_raw = _bake_pass(bpy, obj, "EMIT", 1, im_tan)

    mat_msk = _make_bake_material(bpy, "_bn_mat_msk", "mask_bsign", uv_name, im_msk)
    _set_material(obj, mat_msk)
    msk_raw = _bake_pass(bpy, obj, "EMIT", 1, im_msk)

    # 3. Project world-space bent normal into OpenGL tangent space.
    valid = msk_raw[..., 0] > 0.5
    bsign = np.where(msk_raw[..., 1] >= 0.5, 1.0, -1.0).astype(np.float32)

    n_vec, _ = _normalize_3(nrm_raw * 2.0 - 1.0, fallback=(0.0, 0.0, 1.0))
    t_raw = tan_raw * 2.0 - 1.0
    # Gram-Schmidt orthonormalization of tangent against shading normal.
    t_dot_n = np.sum(t_raw * n_vec, axis=2, keepdims=True)
    t_vec, _ = _normalize_3(t_raw - n_vec * t_dot_n, fallback=(1.0, 0.0, 0.0))
    b_vec, _ = _normalize_3(np.cross(n_vec, t_vec) * bsign[..., None], fallback=(0.0, 1.0, 0.0))

    bent_world = pos_rgb - neg_rgb
    bent_len = np.linalg.norm(bent_world, axis=2)
    has_sky = valid & (bent_len > 1e-5)

    bx = np.sum(bent_world * t_vec, axis=2)
    by = np.sum(bent_world * b_vec, axis=2)
    bz = np.sum(bent_world * n_vec, axis=2)
    if flip_y:
        by = -by

    # Keep bent normal in upper tangent hemisphere so Godot RG-to-Z reconstruction never flips sign.
    bz = np.maximum(bz, 1e-4)
    bent_ts = np.stack((bx, by, bz), axis=2).astype(np.float32)
    bent_ts, _ = _normalize_3(bent_ts, fallback=(0.0, 0.0, 1.0))
    bent_ts[~has_sky] = (0.0, 0.0, 1.0)

    # Quality metrics before gutter dilation.
    valid_count = int(valid.sum())
    sky_count = int(has_sky.sum())
    fallback_count = valid_count - sky_count
    fallback_pct = round(100.0 * fallback_count / max(valid_count, 1), 2)
    if sky_count > 0:
        cos_ang = np.clip(bent_ts[..., 2][has_sky], -1.0, 1.0)
        angles_deg = np.degrees(np.arccos(cos_ang))
        mean_tilt = float(angles_deg.mean())
        p95_tilt = float(np.percentile(angles_deg, 95))
        max_tilt = float(angles_deg.max())
    else:
        mean_tilt = p95_tilt = max_tilt = 0.0

    # 4. Dilate UV gutters in tangent space and write 8-bit Non-Color PNG.
    dilated = _dilate_tangent_space(bent_ts, valid)
    rgb = np.clip(dilated * 0.5 + 0.5, 0.0, 1.0)
    rgba = np.ones((res, res, 4), dtype=np.float32)
    rgba[..., :3] = rgb

    out_im = bpy.data.images.new("_bn_out", res, res, alpha=False, float_buffer=False)
    out_im.colorspace_settings.name = "Non-Color"
    out_im.pixels.foreach_set(rgba.ravel())
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_im.filepath_raw = str(out_path)
    out_im.file_format = "PNG"
    out_im.save()

    for im in (im_pos, im_neg, im_nrm, im_tan, im_msk, out_im):
        bpy.data.images.remove(im)
    for m in (mat_pos, mat_neg, mat_nrm, mat_tan, mat_msk):
        bpy.data.materials.remove(m)

    elapsed = round(time.time() - t0, 2)
    return {
        "output": str(out_path),
        "res": res,
        "samples": samples,
        "coverage_pct": round(100.0 * valid_count / max(res * res, 1), 2),
        "sky_visible_texels": sky_count,
        "fallback_texels": fallback_count,
        "fallback_pct": fallback_pct,
        "mean_tilt_deg": round(mean_tilt, 2),
        "p95_tilt_deg": round(p95_tilt, 2),
        "max_tilt_deg": round(max_tilt, 2),
        "seconds": elapsed,
    }


def main():
    args = parse_args(sys.argv)
    input_path = args.input.resolve()
    out_dir = args.out.resolve()
    if _is_build_godot_path(out_dir) and not args.allow_in_place:
        raise SystemExit(
            f"[bent_normal_bake] REFUSED: --out {out_dir} is inside build/godot. "
            "Bake to a trial staging directory or pass --allow-in-place explicitly."
        )

    raw_code = args.code or input_path.stem
    try:
        code = validate_code(raw_code)
    except ValueError as err:
        raise SystemExit(f"[bent_normal_bake] REFUSED: {err}")

    if not input_path.is_file():
        raise SystemExit(f"[bent_normal_bake] FAILED: input file not found: {input_path}")

    requested = [t.strip().lower() for t in args.targets.split(",") if t.strip()]
    for t in requested:
        if t not in ("hull", "parts"):
            raise SystemExit(f"[bent_normal_bake] FAILED: unsupported target {t!r} (expected hull or parts)")

    # Validate report destination before loading Blender scene.
    try:
        report_path = validate_output_path(out_dir / f"{code}_bent_normal_report.json", out_dir, args.allow_in_place)
    except ValueError as err:
        raise SystemExit(f"[bent_normal_bake] REFUSED: {err}")

    import bpy
    import bmesh

    _load_scene(bpy, input_path)
    joined, material_audit = _build_split_copies(bpy, bmesh, code)
    available = [t for t in requested if t in joined]
    if not available:
        raise SystemExit(
            f"[bent_normal_bake] FAILED: none of requested targets {requested} found in {input_path} "
            f"(available buckets: {sorted(joined.keys())}, audit: {material_audit})"
        )

    plan = []
    for t in available:
        target_res = args.res if args.res > 0 else _detect_sibling_res(input_path, code, t, 2048, args.max_res)
        filename = f"{code}_bent_normal.png" if t == "hull" else f"{code}_parts_bent_normal.png"
        try:
            dest_png = validate_output_path(out_dir / filename, out_dir, args.allow_in_place)
        except ValueError as err:
            raise SystemExit(f"[bent_normal_bake] REFUSED: {err}")
        plan.append((t, target_res, dest_png))

    if material_audit["unmatched_code_materials"]:
        print(
            f"[bent_normal_bake] WARNING: unmatched code-prefixed materials kept as occluders: "
            f"{material_audit['unmatched_code_materials']}",
            flush=True,
        )
    interior_no_mat = set(material_audit.get("no_material_interior_meshes", ()))
    occluder_no_mat = [m for m in material_audit["no_material_meshes"] if m not in interior_no_mat]
    if occluder_no_mat:
        print(
            f"[bent_normal_bake] WARNING: meshes with no material included as occluders: "
            f"{occluder_no_mat}",
            flush=True,
        )
    if material_audit.get("no_material_interior_meshes"):
        print(
            f"[bent_normal_bake] WARNING: interior meshes with no material (excluded from bake): "
            f"{material_audit['no_material_interior_meshes']}",
            flush=True,
        )
    if material_audit["skipped_objects"]:
        print(
            f"[bent_normal_bake] INFO: skipped non-renderable/helper mesh objects: "
            f"{material_audit['skipped_objects']}",
            flush=True,
        )

    if args.dry_run:
        print(
            json.dumps(
                {
                    "code": code,
                    "input": str(input_path),
                    "device": args.device,
                    "samples": args.samples,
                    "flip_y": args.flip_y,
                    "material_audit": material_audit,
                    "report": str(report_path),
                    "plan": [{"target": t, "res": r, "output": str(p)} for t, r, p in plan],
                },
                indent=2,
            ),
            flush=True,
        )
        return

    actual_device = _configure_cycles(bpy, args.samples, args.device)
    print(f"[bent_normal_bake] {code}: device={actual_device} samples={args.samples} targets={available}", flush=True)

    # Restore neutral occluder material on all buckets before baking each target.
    occ_mat = bpy.data.materials.new("_bn_occluder")
    occ_mat.use_nodes = True
    for o in joined.values():
        _set_material(o, occ_mat)

    results = {}
    for t, target_res, out_path in plan:
        obj = joined[t]
        uv_name = _stamp_bitangent_sign(obj)
        results[t] = _bake_target(bpy, obj, uv_name, target_res, args.samples, args.flip_y, out_path)
        _set_material(obj, occ_mat)
        print(f"[bent_normal_bake] wrote {out_path.name}: {results[t]}", flush=True)

    quality_failures = find_fallback_failures(results)
    report = {
        "code": code,
        "input": str(input_path),
        "device": actual_device,
        "samples": args.samples,
        "flip_y": args.flip_y,
        "material_audit": material_audit,
        "targets": results,
        "quality_failures": quality_failures,
    }
    out_dir.mkdir(parents=True, exist_ok=True)
    report_path.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    if quality_failures:
        enforce_fallback_gate(results)
    print(f"[bent_normal_bake] DONE {report_path}", flush=True)


if __name__ == "__main__":
    main()
