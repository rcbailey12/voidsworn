extends RefCounted
# Issue 4341 (Refs #4255): optional Godot 4.5+ tangent-space bent normal map loader for intact hull materials.
#
# Checks for a sibling `*_bent_normal.png` texture beside a hull surface's AO/ORM/normal texture and binds it
# onto StandardMaterial3D / ORMMaterial3D via BaseMaterial3D's native `bent_normal_enabled` and
# `bent_normal_texture` properties. Strictly a graceful no-op when absent, unimported, or disabled via
# VS_BENT_NORMALS=0 so all 51 existing ships keep identical visuals and zero `No loader found` errors.
#
# Stateless by design: Godot's ResourceLoader caches imported Texture2D resources, so this module holds
# zero GPU statics and requires no static_caches.gd teardown hook.

const ENV_TOGGLE := "VS_BENT_NORMALS"
const META_PATH := "look_bent_normal_path"
const META_OVERRIDE := "bent_normal_path"
const SUFFIX := "_bent_normal.png"
const STRIP_SUFFIXES := ["_bent_normal", "_occlusion", "_normal", "_orm", "_ao"]


static func enabled() -> bool:
	return OS.get_environment(ENV_TOGGLE) != "0"


# Derive the sibling `*_bent_normal.png` path beside a hull map path (`*_orm.png`, `*_parts_orm.png`,
# `*_ao.png`, `*_occlusion.png`, `*_normal.png`, or a plain stem). Returns "" for empty or embedded
# sub-resource paths (`::`).
static func candidate_path(source_path: String) -> String:
	var trimmed := source_path.strip_edges()
	if trimmed.is_empty() or trimmed.contains("::"):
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


# Inspect a BaseMaterial3D for the best anchor texture path (AO, ORM, roughness, then normal).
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


# Resolve the bent normal texture path for a material. An explicit `bent_normal_path` meta wins over
# sibling derivation so trials and tests can target an explicit map path without renaming atlases.
static func resolve_path(mat: Material) -> String:
	if mat == null:
		return ""
	if mat.has_meta(META_OVERRIDE):
		var explicit := str(mat.get_meta(META_OVERRIDE)).strip_edges()
		if not explicit.is_empty():
			return explicit
	return candidate_path(source_texture_path(mat))


# PCK-safe optional Texture2D load. For `res://` paths, always gate on ResourceLoader.exists(..., "Texture2D")
# so missing or unimported PNGs return null silently with zero `No loader found` errors. For explicit external
# filesystem paths (trial captures or temp-dir checks, never `user://`), load via Image.load_from_file().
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
	var tex := ImageTexture.create_from_image(img)
	return tex


# Bind a tangent-space bent normal Texture2D onto a StandardMaterial3D or ORMMaterial3D.
# Godot 4.5+ always evaluates BENT_NORMAL_MAP in OpenGL tangent space (+X right, +Y up, +Z out)
# alongside the material's AO channel; existing AO / LOOK.ao_floor settings stay untouched.
static func bind(mat: Material, tex: Texture2D, source_path := "") -> bool:
	var m := mat as BaseMaterial3D
	if m == null or tex == null:
		return false
	m.bent_normal_texture = tex
	m.bent_normal_enabled = true
	var recorded := source_path if not source_path.is_empty() else tex.resource_path
	if not recorded.is_empty():
		m.set_meta(META_PATH, recorded)
	return true


static func is_bound(mat: Material) -> bool:
	var m := mat as BaseMaterial3D
	return m != null and m.bent_normal_enabled and m.bent_normal_texture != null


static func clear(mat: Material) -> void:
	var m := mat as BaseMaterial3D
	if m == null:
		return
	m.bent_normal_enabled = false
	m.bent_normal_texture = null
	if m.has_meta(META_PATH):
		m.remove_meta(META_PATH)


# Detect and bind an optional sibling `*_bent_normal.png` onto `mat`. Returns true if bent normals are
# active on `mat` after the call, false on a graceful no-op (disabled, absent texture, or non-BaseMaterial3D).
static func apply(mat: Material) -> bool:
	if not enabled():
		return false
	var m := mat as BaseMaterial3D
	if m == null:
		return false
	if is_bound(m):
		return true
	var bn_path := resolve_path(m)
	if bn_path.is_empty():
		return false
	var tex := load_texture(bn_path)
	if tex == null:
		return false
	return bind(m, tex, bn_path)


# Convenience tree walker for trial harnesses (such as look_bench) to bind optional bent normals across
# all active exterior materials under `root` without modifying look.gd. Returns the count of unique
# materials that have a bent normal texture bound.
static func apply_tree(root: Node) -> int:
	if root == null or not enabled():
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
			if apply(mat):
				bound += 1
	return bound
