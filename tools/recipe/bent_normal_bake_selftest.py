"""Selftest for tools/recipe/bent_normal_bake.py (Issue 4384, Refs #4366).

Usage:
  python tools/recipe/bent_normal_bake_selftest.py
      Runs all pure-Python unit tests without requiring bpy, numpy, or Blender (CI-safe).

  blender -b --factory-startup --python-exit-code 1 -P tools/recipe/bent_normal_bake_selftest.py
      Runs all pure-Python tests plus real Blender Cycles CPU end-to-end checks on a
      synthetic skinned cube with an enclosing glTF_not_exported bone-shape icosphere
      (passing with the fix and failing non-zero when the enclosing sphere is planted visible).
"""

import json
import subprocess
import sys
import tempfile
from pathlib import Path
from types import SimpleNamespace

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))

import bent_normal_bake as BNB  # noqa: E402

TOOL = HERE / "bent_normal_bake.py"

FAILS = []
COUNT = [0]


def check(ok, label):
    COUNT[0] += 1
    status = "  ok  " if ok else "  FAIL"
    print(f"{status} {label}", flush=True)
    if not ok:
        FAILS.append(label)


class FakeMat:
    def __init__(self, name, **props):
        self.name = name
        self._props = dict(props)

    def get(self, key, default=None):
        return self._props.get(key, default)


class FakeCollection:
    def __init__(self, name, hide_render=False, hide_viewport=False, exclude=False):
        self.name = name
        self.hide_render = hide_render
        self.hide_viewport = hide_viewport
        self.exclude = exclude


class FakeLayerCollection:
    def __init__(self, collection, children=(), exclude=False, hide_viewport=False):
        self.collection = collection
        self.children = list(children)
        self.exclude = exclude
        self.hide_viewport = hide_viewport


class FakeObject:
    def __init__(
        self,
        name,
        obj_type="MESH",
        hide_render=False,
        collections=(),
        materials=(),
        poly_mat_indices=(),
        bbox=None,
        **props,
    ):
        self.name = name
        self.type = obj_type
        self.hide_render = hide_render
        self.users_collection = tuple(collections)
        self.materials = list(materials)
        self.poly_mat_indices = list(poly_mat_indices)
        self.bbox = bbox
        self._props = dict(props)

    def get(self, key, default=None):
        return self._props.get(key, default)


# --------------------------------------------------------------------------- pure-Python tests


def test_gltf_import_helper():
    print("gltf import helper:", flush=True)

    # Case 1: Blender 4.x/5.x RNA advertises disable_bone_shape.
    calls = []

    class OpWithProp:
        def get_rna_type(self):
            return SimpleNamespace(properties={"filepath": None, "merge_vertices": None, "disable_bone_shape": None})

        def __call__(self, **kwargs):
            calls.append(kwargs)

    fake_bpy = SimpleNamespace(ops=SimpleNamespace(import_scene=SimpleNamespace(gltf=OpWithProp())))
    BNB._import_gltf(fake_bpy, Path("I15_11.glb"))
    check(
        len(calls) == 1 and calls[0].get("disable_bone_shape") is True and calls[0].get("merge_vertices") is False,
        "passes disable_bone_shape=True when RNA advertises it",
    )

    # Case 2: Older Blender RNA lacks disable_bone_shape.
    calls.clear()

    class OpWithoutProp:
        def get_rna_type(self):
            return SimpleNamespace(properties={"filepath": None, "merge_vertices": None})

        def __call__(self, **kwargs):
            calls.append(kwargs)

    fake_bpy = SimpleNamespace(ops=SimpleNamespace(import_scene=SimpleNamespace(gltf=OpWithoutProp())))
    BNB._import_gltf(fake_bpy, Path("I15_11.glb"))
    check(
        len(calls) == 1 and "disable_bone_shape" not in calls[0] and calls[0].get("merge_vertices") is False,
        "omits disable_bone_shape cleanly when RNA lacks it",
    )

    # Case 3: RNA introspection unavailable, op rejects disable_bone_shape with TypeError.
    calls.clear()

    class OpFallback:
        def __call__(self, **kwargs):
            calls.append(dict(kwargs))
            if "disable_bone_shape" in kwargs:
                raise TypeError("unexpected keyword argument 'disable_bone_shape'")

    fake_bpy = SimpleNamespace(ops=SimpleNamespace(import_scene=SimpleNamespace(gltf=OpFallback())))
    BNB._import_gltf(fake_bpy, Path("I15_11.glb"))
    check(
        len(calls) == 2 and calls[0].get("disable_bone_shape") is True and "disable_bone_shape" not in calls[1],
        "falls back cleanly if RNA introspection is unavailable and keyword is unsupported",
    )

    # Case 4: Unrelated TypeError is never swallowed.
    class OpBroken:
        def __call__(self, **kwargs):
            raise TypeError("unrelated internal error")

    fake_bpy = SimpleNamespace(ops=SimpleNamespace(import_scene=SimpleNamespace(gltf=OpBroken())))
    raised_unrelated = False
    try:
        BNB._import_gltf(fake_bpy, Path("I15_11.glb"))
    except TypeError as err:
        raised_unrelated = "unrelated internal error" in str(err)
    check(raised_unrelated, "re-raises unrelated TypeError instead of masking it")


def test_collection_filter():
    print("collection filter:", flush=True)

    check(BNB.is_excluded_collection_name("glTF_not_exported"), "matches exact glTF_not_exported")
    check(BNB.is_excluded_collection_name("glTF_not_exported.001"), "matches suffixed glTF_not_exported.001")
    check(BNB.is_excluded_collection_name("GLTF_NOT_EXPORTED"), "matches case-insensitive GLTF_NOT_EXPORTED")
    check(not BNB.is_excluded_collection_name("Scene Collection"), "allows Scene Collection")
    check(not BNB.is_excluded_collection_name("glTF_exported"), "allows unrelated glTF_exported")

    # Build a view-layer hierarchy mirroring Blender's glTF import plus hidden/excluded collections.
    c_root = FakeCollection("Scene Collection")
    c_not_exp = FakeCollection("glTF_not_exported", hide_render=True, hide_viewport=True)
    c_not_exp_unhidden = FakeCollection("glTF_not_exported.001", hide_render=False, hide_viewport=False)
    c_not_exp_child = FakeCollection("BoneShapesChild", hide_render=False, hide_viewport=False)
    c_excluded_vl = FakeCollection("ExcludedVL", hide_render=False, hide_viewport=False)
    c_hidden_render = FakeCollection("HiddenRender", hide_render=True, hide_viewport=False)
    c_hidden_vp = FakeCollection("HiddenViewport", hide_render=False, hide_viewport=True)
    c_hidden_vl_vp = FakeCollection("HiddenLayerVP", hide_render=False, hide_viewport=False)
    c_nested_under_hidden = FakeCollection("NestedUnderHidden", hide_render=False, hide_viewport=False)
    c_visible = FakeCollection("HullParts", hide_render=False, hide_viewport=False)

    lc_root = FakeLayerCollection(
        c_root,
        children=[
            FakeLayerCollection(c_not_exp, children=[FakeLayerCollection(c_not_exp_child)]),
            FakeLayerCollection(c_not_exp_unhidden),
            FakeLayerCollection(c_excluded_vl, exclude=True),
            FakeLayerCollection(c_hidden_render, children=[FakeLayerCollection(c_nested_under_hidden)]),
            FakeLayerCollection(c_hidden_vp),
            FakeLayerCollection(c_hidden_vl_vp, hide_viewport=True),
            FakeLayerCollection(c_visible),
        ],
    )

    objs = [
        FakeObject("I15_11", collections=(c_root,)),
        FakeObject("turret_0_turn", collections=(c_visible,)),
        FakeObject("Armature", obj_type="ARMATURE", collections=(c_root,)),
        FakeObject("Icosphere", hide_render=False, collections=(c_not_exp,)),
        FakeObject("IcosphereUnhidden", hide_render=False, collections=(c_not_exp_unhidden,)),
        FakeObject("NestedBoneShape", hide_render=False, collections=(c_not_exp_child,)),
        FakeObject("DualLinkedBoneShape", hide_render=False, collections=(c_root, c_not_exp)),
        FakeObject("ExcludedCage", hide_render=False, collections=(c_excluded_vl,)),
        FakeObject("HiddenRenderCage", hide_render=False, collections=(c_hidden_render,)),
        FakeObject("HiddenViewportCage", hide_render=False, collections=(c_hidden_vp,)),
        FakeObject("HiddenLayerVPCage", hide_render=False, collections=(c_hidden_vl_vp,)),
        FakeObject("NestedHiddenCage", hide_render=False, collections=(c_nested_under_hidden,)),
        FakeObject("SharedVisibleMesh", hide_render=False, collections=(c_visible, c_hidden_render)),
        FakeObject("DirectHideRender", hide_render=True, collections=(c_root,)),
        FakeObject("ProxyMesh", hide_render=False, collections=(c_root,), proxy=True),
    ]

    included, skipped = BNB.filter_scene_mesh_objects(objs, layer_collection=lc_root)
    included_names = [o.name for o in included]
    skipped_by_name = {row["name"]: row["reason"] for row in skipped}

    check(
        included_names == ["I15_11", "turret_0_turn", "SharedVisibleMesh"],
        f"keeps only active visible ship meshes (got {included_names})",
    )
    check("Armature" not in skipped_by_name, "non-mesh Armature ignored without polluting skipped_objects")
    check(skipped_by_name.get("Icosphere") == "gltf_not_exported", "skips glTF_not_exported Icosphere")
    check(
        skipped_by_name.get("IcosphereUnhidden") == "gltf_not_exported",
        "skips glTF_not_exported.001 even if collection flags are unhidden",
    )
    check(
        skipped_by_name.get("NestedBoneShape") == "gltf_not_exported",
        "skips child collection nested under glTF_not_exported",
    )
    check(
        skipped_by_name.get("DualLinkedBoneShape") == "gltf_not_exported",
        "skips object linked into both Scene Collection and glTF_not_exported",
    )
    check(
        skipped_by_name.get("ExcludedCage") == "hidden_or_excluded_collection",
        "skips view-layer excluded collection (lc.exclude=True)",
    )
    check(
        skipped_by_name.get("HiddenRenderCage") == "hidden_or_excluded_collection",
        "skips collection with hide_render=True",
    )
    check(
        skipped_by_name.get("HiddenViewportCage") == "hidden_or_excluded_collection",
        "skips collection with hide_viewport=True",
    )
    check(
        skipped_by_name.get("HiddenLayerVPCage") == "hidden_or_excluded_collection",
        "skips layer collection with lc.hide_viewport=True",
    )
    check(
        skipped_by_name.get("NestedHiddenCage") == "hidden_or_excluded_collection",
        "skips child collection under hidden parent collection",
    )
    check(skipped_by_name.get("DirectHideRender") == "hide_render", "skips object with hide_render=True")
    check(skipped_by_name.get("ProxyMesh") == "proxy", "skips proxy mesh")

    # Also verify collection filtering when layer_collection is None (direct collection fallback).
    inc_no_lc, skip_no_lc = BNB.filter_scene_mesh_objects(
        [
            FakeObject("Hull", collections=(FakeCollection("Scene Collection"),)),
            FakeObject("BoneIco", collections=(FakeCollection("glTF_not_exported"),)),
            FakeObject("HiddenColObj", collections=(FakeCollection("Cage", hide_render=True),)),
        ],
        layer_collection=None,
    )
    check(
        [o.name for o in inc_no_lc] == ["Hull"] and len(skip_no_lc) == 2,
        "direct collection fallback without layer_collection still filters glTF_not_exported and hidden collections",
    )

    # Re-enabled child collection (exclude=False) under an excluded parent (exclude=True) stays active,
    # matching Blender 4.5+ LayerCollection behavior, while the excluded parent itself is skipped.
    c_excl_parent = FakeCollection("ExcludedParent")
    c_reenabled_child = FakeCollection("ReenabledChild")
    lc_excl_tree = FakeLayerCollection(
        FakeCollection("Scene Collection"),
        children=[
            FakeLayerCollection(
                c_excl_parent,
                exclude=True,
                children=[FakeLayerCollection(c_reenabled_child, exclude=False)],
            )
        ],
    )
    inc_reen, skip_reen = BNB.filter_scene_mesh_objects(
        [
            FakeObject("ParentMesh", collections=(c_excl_parent,)),
            FakeObject("ChildMesh", collections=(c_reenabled_child,)),
        ],
        layer_collection=lc_excl_tree,
    )
    check(
        [o.name for o in inc_reen] == ["ChildMesh"]
        and len(skip_reen) == 1
        and skip_reen[0]["name"] == "ParentMesh"
        and skip_reen[0]["reason"] == "hidden_or_excluded_collection",
        "re-enabled child under excluded parent stays included while excluded parent is skipped",
    )


def test_no_material_audit():
    print("no-material audit:", flush=True)

    # 1. Clean ship mesh -> zero no-material meshes.
    hull_mat = FakeMat("I15_11_hull")
    parts_mat = FakeMat("I15_11_parts.001")
    inside_mat = FakeMat("I15_11_inside_0")
    glow_mat = FakeMat("ithar_glow_gw_crystal")
    per_bucket, seen, has_none = BNB.classify_mesh_polygons(
        "I15_11", "", [hull_mat, parts_mat, inside_mat, glow_mat], [0, 0, 1, 2, 3], "I15_11"
    )
    check(
        per_bucket == {"hull": [0, 1], "parts": [2], "occluder": [4]} and not has_none,
        "clean mesh splits hull/parts/occluder/interior with has_no_material=False",
    )

    # 2. Material-less mesh (empty material list, e.g. bone-shape Icosphere).
    ico_bucket, ico_seen, ico_none = BNB.classify_mesh_polygons("Icosphere", "", [], [0, 0, 0], "I15_11")
    check(
        ico_bucket == {"hull": [], "parts": [], "occluder": [0, 1, 2]}
        and ico_none is True
        and "<no_material:Icosphere>" in ico_seen["occluder"],
        "empty-material mesh is explicitly flagged and recorded in occluder audit",
    )

    # 3. Mesh with None material slot or out-of-range material_index.
    mix_bucket, mix_seen, mix_none = BNB.classify_mesh_polygons(
        "MixedHull", "", [hull_mat, None], [0, 1, 4], "I15_11"
    )
    check(
        mix_bucket == {"hull": [0], "parts": [], "occluder": [1, 2]}
        and mix_none is True
        and "<no_material:MixedHull>" in mix_seen["occluder"],
        "None slot and out-of-range material_index are recorded in no-material audit",
    )

    # 4. Combined build_material_audit report.
    combined_seen = {"hull": set(), "parts": set(), "occluder": set(), "interior": set()}
    for part in (seen, ico_seen, mix_seen):
        for k, vals in part.items():
            combined_seen[k].update(vals)
    combined_seen["occluder"].add("I15_11_mystery_trim")
    audit = BNB.build_material_audit(
        combined_seen,
        {"Icosphere", "MixedHull"},
        "I15_11",
        skipped_objects=[{"name": "SkippedIco", "reason": "gltf_not_exported", "collections": ["glTF_not_exported"]}],
    )
    check(
        audit["no_material_meshes"] == ["Icosphere", "MixedHull"],
        f"audit lists sorted no_material_meshes ({audit['no_material_meshes']})",
    )
    check(
        "<no_material:Icosphere>" in audit["occluder"] and "<no_material:MixedHull>" in audit["occluder"],
        "audit['occluder'] explicitly shows <no_material:...> entries instead of hiding them",
    )
    check(
        audit["unmatched_code_materials"] == ["I15_11_mystery_trim"],
        "sentinel <no_material:...> does not falsely trigger unmatched_code_materials",
    )
    check(
        len(audit["skipped_objects"]) == 1 and audit["skipped_objects"][0]["name"] == "SkippedIco",
        "audit records skipped_objects cleanly",
    )

    # 5. Material-less interior mesh is audited without entering bake/occluder buckets.
    int_bucket, int_seen, int_none = BNB.classify_mesh_polygons("RoomShell", "interior", [], [0] * 6, "I15_11")
    check(
        int_bucket == {"hull": [], "parts": [], "occluder": []}
        and int_none is True
        and "<no_material:RoomShell>" in int_seen["interior"]
        and "<no_material:RoomShell>" not in int_seen["occluder"],
        "material-less role=interior mesh stays out of bake buckets and records <no_material:...> under interior",
    )
    int_audit = BNB.build_material_audit(
        int_seen,
        {"RoomShell"},
        "I15_11",
        no_material_interior_meshes={"RoomShell"},
    )
    check(
        int_audit["no_material_meshes"] == ["RoomShell"]
        and int_audit["no_material_interior_meshes"] == ["RoomShell"],
        "audit distinguishes no_material_interior_meshes while reporting them in no_material_meshes",
    )


def test_fallback_gate_and_planted_pure_python():
    print("fallback gate and planted enclosing-icosphere (pure Python):", flush=True)

    # Boundary tests for fallback_pct > 75.0.
    for pct in (0.0, 48.0, 75.0):
        fails = BNB.find_fallback_failures({"hull": {"fallback_pct": pct}})
        check(fails == [], f"fallback_pct={pct}% passes gate (<= 75.0)")
        BNB.enforce_fallback_gate({"hull": {"fallback_pct": pct}})

    for pct in (75.01, 99.5, 100.0):
        fails = BNB.find_fallback_failures({"hull": {"fallback_pct": pct}})
        check(len(fails) == 1 and "hull" in fails[0], f"fallback_pct={pct}% detected by find_fallback_failures")
        exited_nonzero = False
        try:
            BNB.enforce_fallback_gate({"hull": {"fallback_pct": pct}})
        except SystemExit as err:
            exited_nonzero = bool(err.code) and "FAILED" in str(err.code) and "hull" in str(err.code)
        check(exited_nonzero, f"fallback_pct={pct}% raises non-zero SystemExit")

    multi_fails = BNB.find_fallback_failures(
        {"hull": {"fallback_pct": 48.2}, "parts": {"fallback_pct": 92.5}}
    )
    check(
        len(multi_fails) == 1 and "parts" in multi_fails[0],
        "multi-target bake fails when only parts exceeds 75%",
    )

    # Exact unrounded texel-count boundary: 49,153 / 65,536 = 75.00153% rounds to 75.00 but MUST FAIL.
    one_over = {
        "hull": {
            "sky_visible_texels": 65536 - 49153,
            "fallback_texels": 49153,
            "fallback_pct": round(100.0 * 49153 / 65536, 2),
        }
    }
    one_over_fails = BNB.find_fallback_failures(one_over)
    check(
        one_over["hull"]["fallback_pct"] == 75.0
        and len(one_over_fails) == 1
        and "49153/65536" in one_over_fails[0],
        "49,153 of 65,536 fallback texels (rounds to 75.00%) fails exact unrounded gate",
    )
    one_over_exited = False
    try:
        BNB.enforce_fallback_gate(one_over)
    except SystemExit as err:
        one_over_exited = bool(err.code) and "49153/65536" in str(err.code)
    check(one_over_exited, "49,153 of 65,536 fallback texels raises non-zero SystemExit")

    exact_75 = {
        "hull": {
            "sky_visible_texels": 65536 - 49152,
            "fallback_texels": 49152,
            "fallback_pct": 75.0,
        }
    }
    check(
        BNB.find_fallback_failures(exact_75) == [],
        "exact 49,152 of 65,536 fallback texels (75.0000%) passes gate",
    )
    BNB.enforce_fallback_gate(exact_75)
    check(
        BNB.find_fallback_failures({"hull": {"sky_visible_texels": 0, "fallback_texels": 0, "fallback_pct": 0.0}}) == [],
        "zero valid texels does not divide by zero or falsely fail",
    )

    # Pure-Python planted-failure simulation:
    # A skinned hull box [-0.3, 0.3]^3 sits inside a radius-1 bone-shape enclosing shell [-1.0, 1.0]^3.
    # For each of the 6 hull face centers, cast an outward ray along the face normal and check if
    # any included occluder box encloses the hull (blocking all sky rays -> fallback_pct = 100%).
    def ray_hits_enclosing_box(origin, direction, box_min, box_max):
        # Slab intersection for t > 1e-4; an enclosing shell around origin always intersects at t > 0.
        tmin, tmax = -1e9, 1e9
        for axis in range(3):
            d = direction[axis]
            if abs(d) < 1e-9:
                if origin[axis] < box_min[axis] or origin[axis] > box_max[axis]:
                    return False
            else:
                t1 = (box_min[axis] - origin[axis]) / d
                t2 = (box_max[axis] - origin[axis]) / d
                if t1 > t2:
                    t1, t2 = t2, t1
                tmin = max(tmin, t1)
                tmax = min(tmax, t2)
        return tmax > 1e-4 and tmax >= tmin

    def simulate_scene(sphere_in_hidden_collection):
        c_scene = FakeCollection("Scene Collection")
        c_not_exp = FakeCollection("glTF_not_exported", hide_render=True, hide_viewport=True)
        lc_root = FakeLayerCollection(c_scene, children=[FakeLayerCollection(c_not_exp)])

        hull_obj = FakeObject(
            "I15_11",
            collections=(c_scene,),
            materials=[FakeMat("I15_11_hull")],
            poly_mat_indices=[0] * 6,
            bbox=((-0.3, -0.3, -0.3), (0.3, 0.3, 0.3)),
        )
        ico_obj = FakeObject(
            "Icosphere",
            hide_render=False,
            collections=(c_not_exp if sphere_in_hidden_collection else c_scene,),
            materials=[],
            poly_mat_indices=[0] * 80,
            bbox=((-1.0, -1.0, -1.0), (1.0, 1.0, 1.0)),
        )

        included, skipped = BNB.filter_scene_mesh_objects([hull_obj, ico_obj], layer_collection=lc_root)
        seen = {"hull": set(), "parts": set(), "occluder": set(), "interior": set()}
        no_mat = set()
        occluder_boxes = []
        for o in included:
            buckets, obj_seen, has_none = BNB.classify_mesh_polygons(
                o.name, "", o.materials, o.poly_mat_indices, "I15_11"
            )
            for k, v in obj_seen.items():
                seen[k].update(v)
            if has_none:
                no_mat.add(o.name)
            if buckets["occluder"]:
                occluder_boxes.append(o.bbox)

        audit = BNB.build_material_audit(seen, no_mat, "I15_11", skipped_objects=skipped)

        # Cast 6 outward normal rays from the 6 hull faces.
        face_samples = [
            ((0.3, 0.0, 0.0), (1.0, 0.0, 0.0)),
            ((-0.3, 0.0, 0.0), (-1.0, 0.0, 0.0)),
            ((0.0, 0.3, 0.0), (0.0, 1.0, 0.0)),
            ((0.0, -0.3, 0.0), (0.0, -1.0, 0.0)),
            ((0.0, 0.0, 0.3), (0.0, 0.0, 1.0)),
            ((0.0, 0.0, -0.3), (0.0, 0.0, -1.0)),
        ]
        buried = 0
        for origin, normal in face_samples:
            if any(ray_hits_enclosing_box(origin, normal, bmin, bmax) for bmin, bmax in occluder_boxes):
                buried += 1
        fallback_pct = round(100.0 * buried / len(face_samples), 2)
        return audit, {"hull": {"fallback_pct": fallback_pct}}

    # Fixed path: sphere is inside glTF_not_exported -> filtered out -> 0% fallback -> PASS.
    audit_ok, res_ok = simulate_scene(sphere_in_hidden_collection=True)
    check(
        res_ok["hull"]["fallback_pct"] == 0.0
        and audit_ok["no_material_meshes"] == []
        and any(s["name"] == "Icosphere" and s["reason"] == "gltf_not_exported" for s in audit_ok["skipped_objects"]),
        "filtered glTF_not_exported enclosing icosphere gives 0% fallback and clean audit",
    )
    BNB.enforce_fallback_gate(res_ok)
    check(True, "filtered skinned hull passes enforce_fallback_gate")

    # Planted failure: sphere enters visible raycast scene -> audited as no-material + 100% fallback -> FAIL.
    audit_bad, res_bad = simulate_scene(sphere_in_hidden_collection=False)
    check(
        res_bad["hull"]["fallback_pct"] == 100.0
        and audit_bad["no_material_meshes"] == ["Icosphere"]
        and "<no_material:Icosphere>" in audit_bad["occluder"],
        "planted enclosing icosphere is audited in no_material_meshes and reaches 100% fallback",
    )
    planted_failed = False
    try:
        BNB.enforce_fallback_gate(res_bad)
    except SystemExit as err:
        planted_failed = bool(err.code) and "100.00%" in str(err.code)
    check(planted_failed, "planted enclosing icosphere fails enforce_fallback_gate non-zero")


def test_scene_isolation_and_object_material_overrides():
    print("bake-only scene isolation and OBJECT-linked material overrides:", flush=True)

    # 1. Dedicated bake-only scene isolates bake copies from all original objects, drivers, and instancers.
    class FakeLinkList(list):
        def link(self, item):
            self.append(item)

        def unlink(self, item):
            self.remove(item)

    def make_fake_scene(name):
        return SimpleNamespace(
            name=name,
            collection=SimpleNamespace(objects=FakeLinkList(), children=FakeLinkList()),
        )

    orig_sc = make_fake_scene("Scene")
    orig_sc.collection.objects.extend(
        [
            FakeObject("_bn_DrivenSphere", obj_type="MESH"),
            FakeObject("_bn_Instancer", obj_type="EMPTY"),
            FakeObject("BoneCurve", obj_type="CURVE"),
        ]
    )
    orig_sc.collection.children.append(FakeCollection("glTF_not_exported"))
    created_scenes = []

    def new_scene(name):
        sc = make_fake_scene(name)
        created_scenes.append(sc)
        return sc

    bake_hull = FakeObject("_bn_hull_TESTCUBE", obj_type="MESH")
    bake_occ = FakeObject("_bn_occluder_Glow", obj_type="MESH")
    fake_win = SimpleNamespace(scene=orig_sc)
    fake_bpy_win = SimpleNamespace(
        context=SimpleNamespace(scene=orig_sc, window=fake_win),
        data=SimpleNamespace(scenes=SimpleNamespace(new=new_scene)),
    )
    bake_sc = BNB.isolate_bake_scene(fake_bpy_win, {"hull": [bake_hull], "parts": [], "occluder": [bake_occ]})
    check(
        bake_sc is created_scenes[0]
        and fake_win.scene is bake_sc
        and list(bake_sc.collection.objects) == [bake_hull, bake_occ]
        and len(bake_sc.collection.children) == 0,
        "isolate_bake_scene switches to fresh bake-only scene containing only bake copies",
    )

    # Fallback when bpy.context.window is None: unlinks all original child collections and objects.
    fallback_sc = make_fake_scene("HeadlessNoWindow")
    fallback_sc.collection.objects.append(FakeObject("_bn_DrivenSphere", obj_type="MESH"))
    fallback_sc.collection.children.append(FakeCollection("glTF_not_exported"))
    fake_bpy_nowin = SimpleNamespace(
        context=SimpleNamespace(scene=fallback_sc, window=None),
        data=SimpleNamespace(scenes=SimpleNamespace(new=new_scene)),
    )
    res_sc = BNB.isolate_bake_scene(fake_bpy_nowin, {"hull": [bake_hull], "parts": [], "occluder": []})
    check(
        res_sc is fallback_sc
        and list(fallback_sc.collection.objects) == [bake_hull]
        and len(fallback_sc.collection.children) == 0,
        "isolate_bake_scene windowless fallback unlinks original collections and objects",
    )

    # 2. OBJECT-linked material override on a [None] mesh slot resolves to TEST_hull (not no-material).
    hull_mat = FakeMat("TEST_hull")
    parts_mat = FakeMat("TEST_parts")
    data_mat = FakeMat("DATA_unused")

    obj_override = SimpleNamespace(
        material_slots=[SimpleNamespace(link="OBJECT", material=hull_mat)],
    )
    mesh_empty_slot = SimpleNamespace(materials=[None])
    resolved_override = BNB.resolve_object_materials(obj_override, mesh_empty_slot)
    check(
        resolved_override == [hull_mat],
        "OBJECT-linked TEST_hull overrides [None] mesh slot",
    )
    ov_buckets, ov_seen, ov_none = BNB.classify_mesh_polygons(
        "OBJLINK_CUBE", "", resolved_override, [0, 0, 0, 0], "TEST"
    )
    check(
        ov_buckets["hull"] == [0, 1, 2, 3]
        and ov_buckets["occluder"] == []
        and ov_none is False
        and ov_seen["hull"] == {"TEST_hull"},
        "OBJECT-linked TEST_hull classifies as hull with has_no_material=False",
    )

    # 3. OBJECT-linked override beats non-None DATA material on the same slot.
    obj_beats_data = SimpleNamespace(
        material_slots=[SimpleNamespace(link="OBJECT", material=parts_mat)],
    )
    mesh_data_slot = SimpleNamespace(materials=[data_mat])
    check(
        BNB.resolve_object_materials(obj_beats_data, mesh_data_slot) == [parts_mat],
        "OBJECT-linked slot overrides existing DATA material",
    )

    # 4. Genuinely empty slots (OBJECT None over [None], DATA None over [None], or no slots) stay None.
    obj_empty_obj_link = SimpleNamespace(
        material_slots=[SimpleNamespace(link="OBJECT", material=None)],
    )
    obj_empty_data_link = SimpleNamespace(
        material_slots=[SimpleNamespace(link="DATA", material=None)],
    )
    res_empty_obj = BNB.resolve_object_materials(obj_empty_obj_link, mesh_empty_slot)
    res_empty_data = BNB.resolve_object_materials(obj_empty_data_link, mesh_empty_slot)
    check(
        res_empty_obj == [None] and res_empty_data == [None],
        "genuinely empty OBJECT and DATA slots resolve to [None]",
    )
    em_buckets, em_seen, em_none = BNB.classify_mesh_polygons(
        "EMPTY_SLOT_BOX", "", res_empty_obj, [0, 0], "TEST"
    )
    check(
        em_buckets["occluder"] == [0, 1]
        and em_none is True
        and "<no_material:EMPTY_SLOT_BOX>" in em_seen["occluder"],
        "genuinely empty slot is audited in no-material occluder list",
    )

    # 5. Extra evaluated mesh materials beyond len(material_slots) are preserved.
    obj_fewer_slots = SimpleNamespace(
        material_slots=[SimpleNamespace(link="DATA", material=hull_mat)],
    )
    mesh_extra = SimpleNamespace(materials=[hull_mat, parts_mat])
    check(
        BNB.resolve_object_materials(obj_fewer_slots, mesh_extra) == [hull_mat, parts_mat],
        "extra evaluated mesh material slots beyond material_slots are preserved",
    )


# --------------------------------------------------------------------------- Blender end-to-end tests


def _build_skinned_cube_glb(bpy, glb_path):
    """Build a small skinned cube (half-extent 0.35, inside radius-1 bone icosphere) and export GLB."""
    bpy.ops.wm.read_factory_settings(use_empty=True)

    # Create a 2-bone armature so Blender's glTF importer creates the glTF_not_exported Icosphere bone shape.
    arm_data = bpy.data.armatures.new("Rig")
    arm_obj = bpy.data.objects.new("Rig", arm_data)
    bpy.context.scene.collection.objects.link(arm_obj)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode="EDIT")
    root_b = arm_data.edit_bones.new("root")
    root_b.head = (0.0, 0.0, 0.0)
    root_b.tail = (0.0, 0.0, 0.2)
    tip_b = arm_data.edit_bones.new("tip")
    tip_b.head = (0.0, 0.0, 0.2)
    tip_b.tail = (0.0, 0.0, 0.4)
    tip_b.parent = root_b
    bpy.ops.object.mode_set(mode="OBJECT")

    # Create a UV-unwrapped cube completely enclosed by a unit-radius sphere.
    bpy.ops.mesh.primitive_cube_add(size=0.7, location=(0.0, 0.0, 0.0))
    cube = bpy.context.active_object
    cube.name = "TESTCUBE"
    mat = bpy.data.materials.new("TESTCUBE_hull")
    mat.use_nodes = True
    cube.data.materials.append(mat)

    vg = cube.vertex_groups.new(name="root")
    vg.add([v.index for v in cube.data.vertices], 1.0, "REPLACE")
    mod = cube.modifiers.new(name="Armature", type="ARMATURE")
    mod.object = arm_obj
    cube.parent = arm_obj

    bpy.ops.export_scene.gltf(filepath=str(glb_path), export_format="GLB")


def _run_bake_subprocess(blender_bin, input_path, out_dir, code="TESTCUBE"):
    cmd = [
        blender_bin,
        "-b",
        "--factory-startup",
        "--python-exit-code",
        "1",
        "-P",
        str(TOOL),
        "--",
        "--input",
        str(input_path),
        "--out",
        str(out_dir),
        "--code",
        code,
        "--targets",
        "hull",
        "--res",
        "64",
        "--samples",
        "8",
        "--device",
        "CPU",
    ]
    return subprocess.run(cmd, capture_output=True, text=True, check=False)


def test_blender_end_to_end():
    import bpy

    print("end-to-end (Blender Cycles CPU):", flush=True)
    blender_bin = bpy.app.binary_path

    with tempfile.TemporaryDirectory(prefix="bn_selftest_") as tmp_str:
        tmp = Path(tmp_str)
        glb_path = tmp / "TESTCUBE.glb"
        _build_skinned_cube_glb(bpy, glb_path)

        # B1: Confirm Blender's glTF importer without disable_bone_shape creates the enclosing Icosphere bug.
        bpy.ops.wm.read_factory_settings(use_empty=True)
        bpy.ops.import_scene.gltf(filepath=str(glb_path), merge_vertices=False, disable_bone_shape=False)
        icos = [
            o
            for o in bpy.context.scene.objects
            if o.type == "MESH"
            and any(BNB.is_excluded_collection_name(c.name) for c in o.users_collection)
        ]
        check(
            len(icos) >= 1 and not icos[0].hide_render and len(icos[0].data.materials) == 0,
            f"reproduced Blender glTF_not_exported bone-shape occluder ({[o.name for o in icos]})",
        )

        # Save defense-in-depth .blend while Icosphere is still in hidden glTF_not_exported collection.
        blend_hidden = tmp / "TESTCUBE_hidden_ico.blend"
        bpy.ops.wm.save_as_mainfile(filepath=str(blend_hidden))

        # Move Icosphere into visible Scene Collection for planted failure .blend.
        ico = icos[0]
        bpy.context.scene.collection.objects.link(ico)
        for col in list(ico.users_collection):
            if col != bpy.context.scene.collection:
                col.objects.unlink(ico)
        blend_planted = tmp / "TESTCUBE_planted_fail.blend"
        bpy.ops.wm.save_as_mainfile(filepath=str(blend_planted))

        # B2: Run bent_normal_bake.py on TESTCUBE.glb (disable_bone_shape=True + collection filter).
        out_glb = tmp / "out_glb"
        r_glb = _run_bake_subprocess(blender_bin, glb_path, out_glb)
        rep_glb_path = out_glb / "TESTCUBE_bent_normal_report.json"
        rep_glb = json.loads(rep_glb_path.read_text(encoding="utf-8")) if rep_glb_path.is_file() else {}
        glb_fb = rep_glb.get("targets", {}).get("hull", {}).get("fallback_pct", 100.0)
        check(
            r_glb.returncode == 0
            and (out_glb / "TESTCUBE_bent_normal.png").is_file()
            and glb_fb < 5.0
            and rep_glb.get("material_audit", {}).get("no_material_meshes") == []
            and rep_glb.get("quality_failures") == [],
            f"GLB bake passes cleanly (rc={r_glb.returncode}, fallback_pct={glb_fb}%)",
        )

        # B3: Run bent_normal_bake.py on TESTCUBE_hidden_ico.blend (collection filter defense-in-depth).
        out_hid = tmp / "out_hidden"
        r_hid = _run_bake_subprocess(blender_bin, blend_hidden, out_hid)
        rep_hid_path = out_hid / "TESTCUBE_bent_normal_report.json"
        rep_hid = json.loads(rep_hid_path.read_text(encoding="utf-8")) if rep_hid_path.is_file() else {}
        hid_fb = rep_hid.get("targets", {}).get("hull", {}).get("fallback_pct", 100.0)
        hid_skipped = rep_hid.get("material_audit", {}).get("skipped_objects", [])
        check(
            r_hid.returncode == 0
            and hid_fb < 5.0
            and rep_hid.get("material_audit", {}).get("no_material_meshes") == []
            and any(s.get("reason") == "gltf_not_exported" for s in hid_skipped),
            f".blend defense-in-depth skips glTF_not_exported Icosphere (rc={r_hid.returncode}, fallback_pct={hid_fb}%)",
        )

        # B4: Run bent_normal_bake.py on TESTCUBE_planted_fail.blend (enclosing visible Icosphere MUST fail!).
        out_bad = tmp / "out_planted"
        r_bad = _run_bake_subprocess(blender_bin, blend_planted, out_bad)
        rep_bad_path = out_bad / "TESTCUBE_bent_normal_report.json"
        rep_bad = json.loads(rep_bad_path.read_text(encoding="utf-8")) if rep_bad_path.is_file() else {}
        bad_fb = rep_bad.get("targets", {}).get("hull", {}).get("fallback_pct", 0.0)
        bad_nomat = rep_bad.get("material_audit", {}).get("no_material_meshes", [])
        bad_occ = rep_bad.get("material_audit", {}).get("occluder", [])
        bad_qfail = rep_bad.get("quality_failures", [])
        check(
            r_bad.returncode != 0
            and bad_fb > 75.0
            and ico.name in bad_nomat
            and f"<no_material:{ico.name}>" in bad_occ
            and len(bad_qfail) == 1,
            f"planted enclosing Icosphere exits non-zero and audits no-material mesh "
            f"(rc={r_bad.returncode}, fallback_pct={bad_fb}%, no_material={bad_nomat})",
        )

        # B5: Regression for skipped original named "_bn_*" inside an unhidden glTF_not_exported subtree.
        bpy.ops.wm.open_mainfile(filepath=str(blend_hidden))
        not_exp_col = next(c for c in bpy.data.collections if BNB.is_excluded_collection_name(c.name))
        not_exp_col.hide_render = False
        not_exp_col.hide_viewport = False
        nested_col = bpy.data.collections.new("NestedBoneShapes")
        nested_col.hide_render = False
        nested_col.hide_viewport = False
        not_exp_col.children.link(nested_col)
        bn_ico = next(o for o in bpy.context.scene.objects if o.type == "MESH" and o.name != "TESTCUBE")
        bn_ico.name = "_bn_Icosphere"
        nested_col.objects.link(bn_ico)
        for col in list(bn_ico.users_collection):
            if col != nested_col:
                col.objects.unlink(bn_ico)
        blend_bn_center = tmp / "TESTCUBE_bn_prefixed_centered.blend"
        bpy.ops.wm.save_as_mainfile(filepath=str(blend_bn_center))

        bn_ico.location = (0.9, 0.0, 0.0)
        blend_bn_offset = tmp / "TESTCUBE_bn_prefixed_offset.blend"
        bpy.ops.wm.save_as_mainfile(filepath=str(blend_bn_offset))

        for label, blend_path, out_name in (
            ("centered", blend_bn_center, "out_bn_center"),
            ("offset X=0.9", blend_bn_offset, "out_bn_offset"),
        ):
            out_bn = tmp / out_name
            r_bn = _run_bake_subprocess(blender_bin, blend_path, out_bn)
            rep_bn_path = out_bn / "TESTCUBE_bent_normal_report.json"
            rep_bn = json.loads(rep_bn_path.read_text(encoding="utf-8")) if rep_bn_path.is_file() else {}
            bn_fb = rep_bn.get("targets", {}).get("hull", {}).get("fallback_pct", 100.0)
            bn_skipped = rep_bn.get("material_audit", {}).get("skipped_objects", [])
            check(
                r_bn.returncode == 0
                and bn_fb < 5.0
                and rep_bn.get("material_audit", {}).get("no_material_meshes") == []
                and any(
                    s.get("name") == "_bn_Icosphere" and s.get("reason") == "gltf_not_exported"
                    for s in bn_skipped
                ),
                f"skipped _bn_Icosphere ({label}) is hidden by identity (rc={r_bn.returncode}, fallback_pct={bn_fb}%)",
            )

        # B6: Regression for OBJECT-linked material override over [None] mesh slot vs genuinely empty slot.
        bpy.ops.wm.read_factory_settings(use_empty=True)
        bpy.ops.mesh.primitive_cube_add(size=0.7, location=(0.0, 0.0, 0.0))
        ov_cube = bpy.context.active_object
        ov_cube.name = "OBJLINK_CUBE"
        ov_cube.data.materials.append(None)
        mat_test_hull = bpy.data.materials.new("TEST_hull")
        mat_test_hull.use_nodes = True
        ov_cube.material_slots[0].link = "OBJECT"
        ov_cube.material_slots[0].material = mat_test_hull

        bpy.ops.mesh.primitive_cube_add(size=0.4, location=(5.0, 0.0, 0.0))
        empty_box = bpy.context.active_object
        empty_box.name = "EMPTY_SLOT_BOX"
        empty_box.data.materials.append(None)

        blend_obj_link = tmp / "TEST_obj_link_materials.blend"
        bpy.ops.wm.save_as_mainfile(filepath=str(blend_obj_link))

        out_ov = tmp / "out_obj_link"
        r_ov = _run_bake_subprocess(blender_bin, blend_obj_link, out_ov, code="TEST")
        rep_ov_path = out_ov / "TEST_bent_normal_report.json"
        rep_ov = json.loads(rep_ov_path.read_text(encoding="utf-8")) if rep_ov_path.is_file() else {}
        ov_fb = rep_ov.get("targets", {}).get("hull", {}).get("fallback_pct", 100.0)
        ov_audit = rep_ov.get("material_audit", {})
        check(
            r_ov.returncode == 0
            and ov_fb < 5.0
            and ov_audit.get("hull") == ["TEST_hull"]
            and ov_audit.get("no_material_meshes") == ["EMPTY_SLOT_BOX"]
            and "<no_material:EMPTY_SLOT_BOX>" in ov_audit.get("occluder", [])
            and "OBJLINK_CUBE" not in ov_audit.get("no_material_meshes", []),
            f"OBJECT-linked TEST_hull override bakes as hull while EMPTY_SLOT_BOX is audited "
            f"(rc={r_ov.returncode}, fallback_pct={ov_fb}%, no_material={ov_audit.get('no_material_meshes')})",
        )

        # B7: Regression for EMPTY collection instancer of a detached glTF_not_exported collection (offset X=0.9).
        bpy.ops.wm.read_factory_settings(use_empty=True)
        bpy.ops.mesh.primitive_cube_add(size=0.7, location=(0.0, 0.0, 0.0))
        inst_cube = bpy.context.active_object
        inst_cube.name = "TESTCUBE"
        mat_inst_hull = bpy.data.materials.new("TESTCUBE_hull")
        mat_inst_hull.use_nodes = True
        inst_cube.data.materials.append(mat_inst_hull)

        detached_col = bpy.data.collections.new("glTF_not_exported")
        bpy.ops.mesh.primitive_ico_sphere_add(radius=1.0, location=(0.0, 0.0, 0.0))
        det_ico = bpy.context.active_object
        det_ico.name = "_bn_Icosphere"
        detached_col.objects.link(det_ico)
        bpy.context.scene.collection.objects.unlink(det_ico)

        inst_empty = bpy.data.objects.new("HelperInstancer", None)
        inst_empty.instance_type = "COLLECTION"
        inst_empty.instance_collection = detached_col
        inst_empty.location = (0.9, 0.0, 0.0)
        bpy.context.scene.collection.objects.link(inst_empty)

        blend_instancer = tmp / "TESTCUBE_empty_instancer.blend"
        bpy.ops.wm.save_as_mainfile(filepath=str(blend_instancer))

        out_inst = tmp / "out_empty_instancer"
        r_inst = _run_bake_subprocess(blender_bin, blend_instancer, out_inst)
        rep_inst_path = out_inst / "TESTCUBE_bent_normal_report.json"
        rep_inst = json.loads(rep_inst_path.read_text(encoding="utf-8")) if rep_inst_path.is_file() else {}
        inst_fb = rep_inst.get("targets", {}).get("hull", {}).get("fallback_pct", 100.0)
        check(
            r_inst.returncode == 0 and inst_fb < 5.0,
            f"offset EMPTY collection instancer of detached glTF_not_exported is hidden "
            f"(rc={r_inst.returncode}, fallback_pct={inst_fb}%)",
        )

        # B8: Regression for filled extruded CURVE directly inside unhidden glTF_not_exported.007.
        bpy.ops.wm.read_factory_settings(use_empty=True)
        bpy.ops.mesh.primitive_cube_add(size=0.7, location=(0.0, 0.0, 0.0))
        curve_cube = bpy.context.active_object
        curve_cube.name = "TESTCUBE"
        mat_curve_hull = bpy.data.materials.new("TESTCUBE_hull")
        mat_curve_hull.use_nodes = True
        curve_cube.data.materials.append(mat_curve_hull)

        curve_col = bpy.data.collections.new("glTF_not_exported.007")
        curve_col.hide_render = False
        curve_col.hide_viewport = False
        bpy.context.scene.collection.children.link(curve_col)

        bpy.ops.curve.primitive_bezier_circle_add(radius=1.5, location=(0.0, 0.0, 0.0))
        curve_obj = bpy.context.active_object
        curve_obj.name = "BoneExtrudedCurve"
        curve_obj.data.dimensions = "2D"
        curve_obj.data.fill_mode = "BOTH"
        curve_obj.data.extrude = 2.0
        curve_col.objects.link(curve_obj)
        bpy.context.scene.collection.objects.unlink(curve_obj)

        blend_curve = tmp / "TESTCUBE_extruded_curve.blend"
        bpy.ops.wm.save_as_mainfile(filepath=str(blend_curve))

        out_curve = tmp / "out_extruded_curve"
        r_curve = _run_bake_subprocess(blender_bin, blend_curve, out_curve)
        rep_curve_path = out_curve / "TESTCUBE_bent_normal_report.json"
        rep_curve = json.loads(rep_curve_path.read_text(encoding="utf-8")) if rep_curve_path.is_file() else {}
        curve_fb = rep_curve.get("targets", {}).get("hull", {}).get("fallback_pct", 100.0)
        check(
            r_curve.returncode == 0 and curve_fb < 5.0,
            f"filled extruded CURVE in glTF_not_exported.007 is hidden (rc={r_curve.returncode}, fallback_pct={curve_fb}%)",
        )

        # B9: Regression for visible role=interior mesh with no material slots (audited, excluded, distinct warning).
        bpy.ops.wm.read_factory_settings(use_empty=True)
        bpy.ops.mesh.primitive_cube_add(size=0.7, location=(0.0, 0.0, 0.0))
        int_hull = bpy.context.active_object
        int_hull.name = "TESTCUBE"
        mat_int_hull = bpy.data.materials.new("TESTCUBE_hull")
        mat_int_hull.use_nodes = True
        int_hull.data.materials.append(mat_int_hull)

        # Place the material-less interior shell enclosing TESTCUBE to prove it never enters the raycast BVH.
        bpy.ops.mesh.primitive_cube_add(size=2.0, location=(0.0, 0.0, 0.0))
        int_room = bpy.context.active_object
        int_room.name = "INTERIOR_NO_MAT"
        int_room["role"] = "interior"

        blend_int = tmp / "TESTCUBE_interior_nomat.blend"
        bpy.ops.wm.save_as_mainfile(filepath=str(blend_int))

        out_int = tmp / "out_interior_nomat"
        r_int = _run_bake_subprocess(blender_bin, blend_int, out_int)
        rep_int_path = out_int / "TESTCUBE_bent_normal_report.json"
        rep_int = json.loads(rep_int_path.read_text(encoding="utf-8")) if rep_int_path.is_file() else {}
        int_fb = rep_int.get("targets", {}).get("hull", {}).get("fallback_pct", 100.0)
        int_audit = rep_int.get("material_audit", {})
        check(
            r_int.returncode == 0
            and int_fb < 5.0
            and int_audit.get("no_material_meshes") == ["INTERIOR_NO_MAT"]
            and int_audit.get("no_material_interior_meshes") == ["INTERIOR_NO_MAT"]
            and "<no_material:INTERIOR_NO_MAT>" in int_audit.get("interior", [])
            and "<no_material:INTERIOR_NO_MAT>" not in int_audit.get("occluder", [])
            and "interior meshes with no material (excluded from bake)" in r_int.stdout
            and "included as occluders" not in r_int.stdout,
            f"visible role=interior mesh with no materials is audited, warned separately, and excluded from bake "
            f"(rc={r_int.returncode}, fallback_pct={int_fb}%, audit={int_audit.get('no_material_interior_meshes')})",
        )

        # B10: Regression for original helper whose hide_render is forced False by a Blender driver (X=0.9).
        bpy.ops.wm.read_factory_settings(use_empty=True)
        bpy.ops.mesh.primitive_cube_add(size=0.7, location=(0.0, 0.0, 0.0))
        drv_cube = bpy.context.active_object
        drv_cube.name = "TESTCUBE"
        mat_drv_hull = bpy.data.materials.new("TESTCUBE_hull")
        mat_drv_hull.use_nodes = True
        drv_cube.data.materials.append(mat_drv_hull)

        drv_col = bpy.data.collections.new("glTF_not_exported")
        drv_col.hide_render = False
        drv_col.hide_viewport = False
        bpy.context.scene.collection.children.link(drv_col)

        bpy.ops.mesh.primitive_ico_sphere_add(radius=1.0, location=(0.9, 0.0, 0.0))
        drv_sphere = bpy.context.active_object
        drv_sphere.name = "_bn_DrivenSphere"
        drv_col.objects.link(drv_sphere)
        bpy.context.scene.collection.objects.unlink(drv_sphere)

        fcurve = drv_sphere.driver_add("hide_render")
        drv = fcurve.driver
        drv.type = "SCRIPTED"
        var = drv.variables.new()
        var.name = "samples"
        var.type = "SINGLE_PROP"
        var.targets[0].id_type = "SCENE"
        var.targets[0].id = bpy.context.scene
        var.targets[0].data_path = "cycles.samples"
        drv.expression = "samples < 0"

        blend_driven = tmp / "TESTCUBE_driven_hide_render.blend"
        bpy.ops.wm.save_as_mainfile(filepath=str(blend_driven))

        out_drv = tmp / "out_driven_hide_render"
        r_drv = _run_bake_subprocess(blender_bin, blend_driven, out_drv)
        rep_drv_path = out_drv / "TESTCUBE_bent_normal_report.json"
        rep_drv = json.loads(rep_drv_path.read_text(encoding="utf-8")) if rep_drv_path.is_file() else {}
        drv_fb = rep_drv.get("targets", {}).get("hull", {}).get("fallback_pct", 100.0)
        drv_skipped = rep_drv.get("material_audit", {}).get("skipped_objects", [])
        check(
            r_drv.returncode == 0
            and drv_fb == 0.0
            and rep_drv.get("material_audit", {}).get("no_material_meshes") == []
            and any(
                s.get("name") == "_bn_DrivenSphere" and s.get("reason") == "gltf_not_exported"
                for s in drv_skipped
            ),
            f"driven hide_render sphere at X=0.9 cannot leak into bake-only scene "
            f"(rc={r_drv.returncode}, fallback_pct={drv_fb}%)",
        )


def main():
    test_gltf_import_helper()
    test_collection_filter()
    test_no_material_audit()
    test_fallback_gate_and_planted_pure_python()
    test_scene_isolation_and_object_material_overrides()

    has_bpy = False
    try:
        import bpy  # noqa: F401

        has_bpy = True
    except ImportError:
        has_bpy = False

    if has_bpy:
        test_blender_end_to_end()
        mode = "pure-Python and Blender Cycles CPU cases"
    else:
        mode = "pure-Python cases (no bpy)"

    if FAILS:
        print(f"FAIL bent_normal_bake selftest: {len(FAILS)} of {COUNT[0]} checks failed", flush=True)
        return 1
    print(f"PASS bent_normal_bake selftest: {COUNT[0]} checks ({mode})", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
