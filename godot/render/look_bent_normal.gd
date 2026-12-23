extends RefCounted
# Issue 4341 (Refs #4255): optional Godot 4.5+ tangent-space bent normal map loader for intact hull materials.
#
# Resolves optional `*_bent_normal.png` maps for both:
#   1. Shipped pooled `.scn` hulls whose textures live in `res://gen/tex/<hash>_c.res` (resolved by
#      `(hull_code, material_name)` after stripping Blender's trailing `.001`/`.002` numeric suffixes,
#      classifying `hull` vs `parts`, and checking `VS_BENT_NORMAL_DIR`, `res://assets/ships/<code>/`,
#      `res://assets/ships/bent_normals/`, and `res://gen/ships/<code>/`).
#   2. Unpooled fixtures whose AO/ORM/normal texture path is `*_orm.png` / `*_ao.png` / `*_normal.png`
#      (resolved via sibling `*_bent_normal.png` derivation), plus explicit `bent_normal_path` metadata.
#
# Strictly a graceful no-op when absent, unimported, or disabled via `VS_BENT_NORMALS=0` so all 51
# existing ships keep identical visuals and zero `No loader found` errors. Stateless by design so it
# holds zero GPU statics and requires no static_caches.gd teardown hook.

const ENV_TOGGLE := "VS_BENT_NORMALS"
const ENV_DIR := "VS_BENT_NORMAL_DIR"
const META_PATH := "look_bent_normal_path"
const META_OVERRIDE := "bent_normal_path"
const META_LOADER_OWNED := "look_bent_normal_loader_owned"
const META_CONTEXT := "look_bent_normal_context"
const POOLED_TEX_PREFIX := "res://gen/tex/"
const SUFFIX := "_bent_normal.png"
const STRIP_SUFFIXES := ["_bent_normal", "_occlusion", "_normal", "_orm", "_ao"]


static func enabled() -> bool:
	return OS.get_environment(ENV_TOGGLE) != "0"


# Strip a trailing Blender duplicate suffix such as `.001` or `.002` (e.g. `C14s_23_parts.001` -> `C14s_23_parts`).
static func strip_numeric_suffix(name: String) -> String:
	var trimmed := name.strip_edges()
	var dot := trimmed.rfind(".")
	if dot <= 0 or dot >= trimmed.length() - 1:
		return trimmed
	var tail := trimmed.substr(dot + 1)
	if tail.length() >= 3 and tail.is_valid_int():
		return trimmed.left(dot)
	return trimmed


# Classify a material name as "hull", "parts", or "" (ignoring interior rooms and glow fittings).
static func classify_material_role(mat_name: String, hull_code := "") -> String:
	var base := strip_numeric_suffix(mat_name)
	if base.is_empty():
		return ""
	var lower := base.to_lower()
	if lower.contains("_inside_") or lower.begins_with("in_") or lower.contains("interior") \
			or lower.ends_with("_glow") or lower.begins_with("p3_glow"):
		return ""
	var code_l := hull_code.strip_edges().to_lower()
	if not code_l.is_empty():
		if lower == code_l + "_hull" or lower == code_l or lower == code_l + "_hull_mat":
			return "hull"
		if lower == code_l + "_parts" or lower == code_l + "_parts_mat":
			return "parts"
	if lower.ends_with("_hull") or lower.ends_with("_hull_mat"):
		return "hull"
	if lower.ends_with("_parts") or lower.ends_with("_parts_mat"):
		return "parts"
	return ""


# Infer ship code prefix from a material name such as `V15_37_hull` or `C14s_23_parts.001`.
static func infer_code_from_material(mat_name: String) -> String:
	var base := strip_numeric_suffix(mat_name)
	var lower := base.to_lower()
	for tail in ["_hull_mat", "_parts_mat", "_hull", "_parts"]:
		if lower.ends_with(tail) and base.length() > tail.length():
			return base.left(base.length() - tail.length())
	return ""


# Derive the sibling `*_bent_normal.png` path beside an unpooled hull map path (`*_orm.png`,
# `*_parts_orm.png`, `*_ao.png`, `*_occlusion.png`, `*_normal.png`, or a plain stem).
# Returns "" for empty, embedded sub-resource (`::`), or pooled `res://gen/tex/` paths.
static func candidate_path(source_path: String) -> String:
	var trimmed := source_path.strip_edges()
	if trimmed.is_empty() or trimmed.contains("::") or trimmed.begins_with(POOLED_TEX_PREFIX):
		return ""
	var dir := trimmed.get_base_dir()
	var file := trimmed.get_file()
	if file.is_empty():
		return ""
	var stem := file.get_basename()
	var lower := stem.to_lower()
	for suffix in STRIP_SUFFIXES:
		if lower.ends_with(suffix):
			stem = stem.left(stem.length() - suffix.length())
			break
	if stem.is_empty():
		return ""
	var target := stem + SUFFIX
	return dir.path_join(target) if not dir.is_empty() else target


# Inspect a BaseMaterial3D for the best anchor texture path (AO, ORM, roughness, metallic, then normal).
static func source_texture_path(mat: Material) -> String:
	var m := mat as BaseMaterial3D
	if m == null:
		return ""
	var candidates: Array[Texture2D] = []
	if m.ao_enabled and m.ao_texture != null:
		candidates.append(m.ao_texture)
	if m is ORMMaterial3D:
		var orm_tex := (m as ORMMaterial3D).orm_texture
		if orm_tex != null:
			candidates.append(orm_tex)
	elif m is StandardMaterial3D:
		var sm := m as StandardMaterial3D
		if sm.roughness_texture != null:
			candidates.append(sm.roughness_texture)
		if sm.metallic_texture != null:
			candidates.append(sm.metallic_texture)
	if m.normal_enabled and m.normal_texture != null:
		candidates.append(m.normal_texture)
	for tex in candidates:
		var p := tex.resource_path
		if not p.is_empty() and not p.contains("::"):
			return p
	return ""


static func _append_unique(out: PackedStringArray, candidate: String) -> void:
	var c := candidate.strip_edges()
	if c.is_empty() or c.begins_with("user://"):
		return
	if not out.has(c):
		out.append(c)


# Ordered candidate bent-normal paths for `mat` (supporting explicit override, unpooled sibling maps,
# optional VS_BENT_NORMAL_DIR trial staging dir, and shipped pooled `.scn` lookup by hull_code + material_name).
static func candidate_paths(mat: Material, hull_code := "", extra_roots: PackedStringArray = PackedStringArray()) -> PackedStringArray:
	var out := PackedStringArray()
	if mat == null:
		return out
	if mat.has_meta(META_OVERRIDE):
		_append_unique(out, str(mat.get_meta(META_OVERRIDE)))
	var src_path := source_texture_path(mat)
	var sibling := candidate_path(src_path)
	if not sibling.is_empty():
		_append_unique(out, sibling)
	var role := classify_material_role(mat.resource_name, hull_code)
	var resolved_code := hull_code.strip_edges()
	if resolved_code.is_empty():
		resolved_code = infer_code_from_material(mat.resource_name)
	if not resolved_code.is_empty() and role in ["hull", "parts"]:
		var fname := resolved_code + ("_parts_bent_normal.png" if role == "parts" else "_bent_normal.png")
		for root_dir in extra_roots:
			var r := root_dir.strip_edges()
			if not r.is_empty() and not r.begins_with("user://"):
				_append_unique(out, r.path_join(resolved_code).path_join(fname))
				_append_unique(out, r.path_join(fname))
		var env_dir := OS.get_environment(ENV_DIR).strip_edges()
		if not env_dir.is_empty() and not env_dir.begins_with("user://"):
			_append_unique(out, env_dir.path_join(resolved_code).path_join(fname))
			_append_unique(out, env_dir.path_join(fname))
		_append_unique(out, "res://assets/ships/%s/%s" % [resolved_code, fname])
		_append_unique(out, "res://assets/ships/bent_normals/%s" % fname)
		_append_unique(out, "res://assets/ships/bent_normals/%s/%s" % [resolved_code, fname])
		_append_unique(out, "res://gen/ships/%s/%s" % [resolved_code, fname])
	return out


# Primary expected bent-normal path for `mat` (returns first candidate or "" if none).
static func resolve_path(mat: Material, hull_code := "") -> String:
	var paths := candidate_paths(mat, hull_code)
	return paths[0] if not paths.is_empty() else ""


# PCK-safe optional Texture2D load. For `res://` paths, always gate on ResourceLoader.exists(..., "Texture2D")
# so missing or unimported PNGs return null silently with zero `No loader found` errors. For explicit external
# filesystem paths (trial staging dirs or temp-dir checks, never `user://`), load via Image.load_from_file().
static func load_texture(path: String) -> Texture2D:
	var trimmed := path.strip_edges()
	if trimmed.is_empty() or trimmed.contains("::"):
		return null
	if trimmed.begins_with("res://"):
		if not ResourceLoader.exists(trimmed, "Texture2D"):
			return null
		return ResourceLoader.load(trimmed, "Texture2D") as Texture2D
	if trimmed.begins_with("user://"):
		return null
	if not FileAccess.file_exists(trimmed):
		return null
	var img := Image.load_from_file(trimmed)
	if img == null or img.is_empty():
		return null
	return ImageTexture.create_from_image(img)


# Bind a tangent-space bent normal Texture2D onto a StandardMaterial3D or ORMMaterial3D.
# Godot 4.5+ always evaluates BENT_NORMAL_MAP in OpenGL tangent space (+X right, +Y up, +Z out)
# alongside the material's AO channel; existing AO / LOOK.ao_floor settings stay untouched.
# Direct calls default to loader_owned=false (authored binding, preserved across directory switches).
static func bind(mat: Material, tex: Texture2D, source_path := "", loader_owned := false) -> bool:
	var m := mat as BaseMaterial3D
	if m == null or tex == null:
		return false
	m.bent_normal_texture = tex
	m.bent_normal_enabled = true
	var recorded := source_path if not source_path.is_empty() else tex.resource_path
	if not recorded.is_empty():
		m.set_meta(META_PATH, recorded)
	elif m.has_meta(META_PATH):
		m.remove_meta(META_PATH)
	if loader_owned:
		m.set_meta(META_LOADER_OWNED, true)
	else:
		if m.has_meta(META_LOADER_OWNED):
			m.remove_meta(META_LOADER_OWNED)
		if m.has_meta(META_CONTEXT):
			m.remove_meta(META_CONTEXT)
	return true


static func is_bound(mat: Material) -> bool:
	var m := mat as BaseMaterial3D
	return m != null and m.bent_normal_enabled and m.bent_normal_texture != null


static func is_loader_owned(mat: Material) -> bool:
	return mat != null and mat.has_meta(META_LOADER_OWNED) and bool(mat.get_meta(META_LOADER_OWNED))


# Stable identity key for downstream material caches (such as ShipView._look_cache) distinguishing
# unbound/disabled state ("") from each bound bent normal texture instance and resolved path.
static func cache_key(mat: Material) -> String:
	if not is_bound(mat):
		return ""
	var m := mat as BaseMaterial3D
	var recorded := str(m.get_meta(META_PATH, m.bent_normal_texture.resource_path))
	return "%d|%s" % [m.bent_normal_texture.get_instance_id(), recorded]


static func clear(mat: Material) -> void:
	var m := mat as BaseMaterial3D
	if m == null:
		return
	m.bent_normal_enabled = false
	m.bent_normal_texture = null
	for meta in [META_PATH, META_LOADER_OWNED, META_CONTEXT]:
		if m.has_meta(meta):
			m.remove_meta(meta)


static func _search_context(hull_code: String, extra_roots: PackedStringArray) -> String:
	return "%s|%s|%s" % [hull_code.strip_edges(), OS.get_environment(ENV_DIR).strip_edges(), ",".join(extra_roots)]


# Detect and bind an optional bent normal texture onto `mat`. Returns true if bent normals are active
# on `mat` after the call, false on a graceful no-op.
# - Authored (non-loader) bindings are preserved untouched when enabled.
# - Loader-owned bindings re-resolve whenever the search context (hull_code, VS_BENT_NORMAL_DIR, or
#   extra_roots) changes, rebinding on a hit or clearing cleanly on a miss.
# - When VS_BENT_NORMALS=0, clears any loader-owned binding so A/B control captures stay clean.
static func apply(mat: Material, hull_code := "", extra_roots: PackedStringArray = PackedStringArray()) -> bool:
	var m := mat as BaseMaterial3D
	if m == null:
		return false
	var owned := is_loader_owned(m)
	if not enabled():
		if owned:
			clear(m)
		return false
	if is_bound(m) and not owned:
		return true
	var ctx := _search_context(hull_code, extra_roots)
	if owned and is_bound(m) and str(m.get_meta(META_CONTEXT, "")) == ctx:
		return true
	for bn_path in candidate_paths(m, hull_code, extra_roots):
		var tex := load_texture(bn_path)
		if tex != null:
			bind(m, tex, bn_path, true)
			m.set_meta(META_CONTEXT, ctx)
			return true
	if owned:
		clear(m)
	return false


# Production intact-hull hook (called by ship_view.gd before LOOK/damage preparation) and trial harness helper.
# Walks every MeshInstance3D under `root`, resolves optional bent normal maps by `(hull_code, material_name)`
# or unpooled sibling path, honors VS_BENT_NORMALS=0 cleanly, and returns the count of bound unique materials.
static func apply_hull_tree(root: Node, hull_code := "", extra_roots: PackedStringArray = PackedStringArray()) -> int:
	if root == null:
		return 0
	var seen := {}
	var bound := 0
	var nodes: Array = [root]
	nodes.append_array(root.find_children("*", "MeshInstance3D", true, false))
	for nd in nodes:
		if not (nd is MeshInstance3D):
			continue
		var mi := nd as MeshInstance3D
		if mi.mesh == null:
			continue
		for si in mi.mesh.get_surface_count():
			var mat := mi.get_active_material(si)
			if mat == null:
				continue
			var id := mat.get_instance_id()
			if seen.has(id):
				continue
			seen[id] = true
			if apply(mat, hull_code, extra_roots):
				bound += 1
	return bound


static func apply_tree(root: Node, hull_code := "") -> int:
	return apply_hull_tree(root, hull_code)
