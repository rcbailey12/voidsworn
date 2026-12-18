extends SceneTree
# Issue 3323 (RULEBOOK 6.9a items 15 and 16): verify all four shielded factions use Blender-baked shield surface,
# ripple and event atlases (zero procedural Voronoi/fbm/hex/noise patterns in CAGE.SHADER and SH.SHIELD), and that
# shield impacts, ion-beam forks, shield grazes, break flashes, knots and cage break bits emit authored Blender
# flipbooks with zero legacy code sprites, straight-line shield sparks, DOOM_LIGHTNING ribbons or shield distortion.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const SH := preload("res://fx/fx_shaders.gd")
const CAGE := preload("res://fx/fx_shield_cage.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const FLOOK := preload("res://fx/faction_look.gd")

var failures := 0


func _init() -> void:
	GUARD.arm(self, "authored_shields_3323_check")
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: " + msg)
	else:
		print("  ok: " + msg)


func _box_ship(world: Node3D, fx: FX, sid: String, faction: String, pos: Vector3):
	var body := Node3D.new()
	world.add_child(body)
	body.position = pos
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(18.0, 4.0, 6.0)
	mi.mesh = bm
	body.add_child(mi)
	fx.add_ship(sid, body, {"faction": faction, "cls": "Cruiser", "size": 0.85, "meshes": [mi], "shielded": true})
	return fx.ship(sid)


func _run() -> void:
	# 1. Shader source checks: authored samplers present, procedural pattern generators removed
	for pair in [["CAGE.SHADER", CAGE.SHADER], ["SH.SHIELD", SH.SHIELD]]:
		var label: String = pair[0]
		var code: String = pair[1]
		_check(code.contains("uniform sampler2D shield_surface") and code.contains("uniform sampler2D shield_ripple")
			and code.contains("uniform sampler2D shield_events"),
			label + " declares all three authored Blender shield atlases")
		var frag: String = code.get_slice("void fragment()", 1)
		_check(not code.contains("vor3(") and not code.contains("tri_fbm(") and not code.contains("hex2(")
			and not code.contains("hexcell(") and not frag.contains("vnoise(") and not frag.contains("fbm("),
			label + " contains no procedural Voronoi, fbm, hex or noise shape math")

	# 2. Runtime atlas binding and authored impact/break checks across all four shielded factions
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	cam.fov = 45.0
	world.add_child(cam)
	cam.look_at_from_position(Vector3(0, 120, 96), Vector3.ZERO)
	cam.current = true
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": "high", "shake": 0.0})

	var factions := [
		["sunward", 0, "res://fx/atlases/shields/shield_sunward_surface.png"],
		["meridian", 1, "res://fx/atlases/shields/shield_meridian_surface.png"],
		["hullbreakers", 2, "res://fx/atlases/shields/shield_hullbreaker_surface.png"],
		["glasswrights", 3, "res://fx/atlases/shields/shield_glasswright_surface.png"],
	]
	for entry in factions:
		var fac: String = entry[0]
		var expected_tex: String = entry[2]
		var s = _box_ship(world, fx, "s_" + fac, fac, Vector3(0, 0, float(entry[1]) * 30.0))
		var mat: ShaderMaterial = s._shield_mat
		var surf := mat.get_shader_parameter("shield_surface") as Texture2D
		var rip := mat.get_shader_parameter("shield_ripple") as Texture2D
		var ev := mat.get_shader_parameter("shield_events") as Texture2D
		_check(surf != null and surf.resource_path == expected_tex, fac + " binds its authored Blender surface atlas")
		_check(rip != null and rip.resource_path == "res://fx/atlases/shields/shield_ripple_atlas.png", fac + " binds ripple flipbook")
		_check(ev != null and ev.resource_path == "res://fx/atlases/shields/shield_events_atlas.png", fac + " binds events flipbook")

		# Flush baseline pools before testing shield impact, ion beam, graze and collapse
		for key in ["spr", "stk", "rib", "dst"]:
			if fx.pools.has(key):
				fx.pools[key].flush()
		var spr0: int = fx.pools["spr"].emitted
		var stk0: int = fx.pools["stk"].emitted
		var rib0: int = fx.pools["rib"].emitted
		var dst0: int = fx.pools["dst"].emitted if fx.pools.has("dst") else 0

		var pt: Dictionary = s.shield_point(s.root.global_position + Vector3(0.0, 2.0, 40.0))
		# Breaking torpedo impact on shield (tests _shield_impact, _shield_crackle, break_sparks, break_shock)
		var tg := pt.duplicate()
		tg["breaking"] = true
		WEAP._shield_impact(fx, "torp", 3, s, tg, fx.now + 0.02, Vector3(0, 0, -1), 1.0, 0.0, true, false, false, false, Color.WHITE, 0.1, false)
		# Ion beam on shield (tests ion arc flipbooks, zero ribbon kind 6)
		WEAP._shield_impact(fx, "ion", 3, s, pt.duplicate(), fx.now + 0.04, Vector3(0, 0, -1), 1.0, 0.35, false, true, false, false, Color.WHITE, 0.5, false)
		# Shield graze (tests authored graze glint/arc, zero straight-line spark)
		WEAP._shield_graze(fx, s, pt["p"] + Vector3(-10, 0, 0.05), Vector3.RIGHT, fx.now + 0.05, 1.0)
		# Clean collapse (tests _break_collapse, _shield_flash, _cage_break_bits, knot)
		s.shield_break(fx, 1, pt["local"])
		_check(is_equal_approx(float(mat.get_shader_parameter("brk_close")), 1.225), fac + " keeps 1.225 s collapse timing")

		var seen_books := {}
		var seen_additive := {}
		var seen_combat := {}
		var seen_combat_add := {}
		var seen_contact_tint := false
		var expected_col := SH.shield_contact_color(fac, FLOOK.shield(fac))
		var expected_vec := Vector3(expected_col.r, expected_col.g, expected_col.b)
		for _step in 95:
			fx.step(0.02)
			for child in fx.get_children():
				if child is MeshInstance3D and child.visible and child.has_meta("combat_vfx_asset"):
					var aid := String(child.get_meta("combat_vfx_asset"))
					seen_combat[aid] = true
					var cm := child.material_override as ShaderMaterial
					if cm != null and cm.shader != null and cm.shader.code.contains("blend_add"):
						seen_combat_add[aid] = true
				elif child is MeshInstance3D and child.visible and String(child.name).begins_with("fx_weapon_lw_"):
					var pk := String(child.get_meta("pic_key", ""))
					var kind := pk.trim_prefix("wgas_add|").trim_prefix("wgas|")
					seen_books[kind] = true
					var cm := child.material_override as ShaderMaterial
					if cm != null and cm.shader != null and cm.shader.code.contains("blend_add"):
						seen_additive[kind] = true
					if kind.begins_with("lw_shield_arc_"):
						if cm != null and (cm.get_shader_parameter("weapon_tint") as Vector3).is_equal_approx(expected_vec):
							seen_contact_tint = true

		_check(fx.pools["spr"].emitted == spr0, fac + " emits zero legacy code sprites on shield hit/ion/graze/break")
		_check(fx.pools["stk"].emitted == stk0, fac + " emits zero legacy straight-line shield sparks")
		_check(fx.pools["rib"].emitted == rib0, fac + " emits zero legacy DOOM_LIGHTNING shield ribbons")
		var dst_now: int = fx.pools["dst"].emitted if fx.pools.has("dst") else 0
		_check(dst_now == dst0, fac + " emits zero legacy code shield distortion rings")
		_check(seen_books.has("lw_shield_arc_torp") and seen_books.has("lw_shield_arc_shell"), fac + " draws authored shield arc flipbooks")
		_check(seen_books.has("lw_shield_break_ring") and seen_books.has("lw_muzzle_pop"), fac + " draws authored shield break ring and flash flipbooks")
		_check(seen_additive.has("lw_shield_break_ring") and seen_additive.has("lw_muzzle_pop"), fac + " shades shield break ring and flash with blend_add (no blend_mix smoke disc)")
		if fac == "meridian":
			_check(seen_combat.has("shield_break_shatter") and seen_combat_add.has("shield_break_shatter") and not seen_books.has("lw_shield_break_hex"),
				"hegemony draws canonical additive Stage 2 shield_break_shatter on break (no duplicate lw_shield_break_hex)")
		if fac == "glasswrights":
			_check(seen_books.has("lw_impact_glints"), "ithar draws authored prism glint flipbook on break")
		_check(seen_contact_tint, fac + " keeps exact shield contact tint on authored shield arcs")

	# 3. Verify fitted control mode also binds authored Blender atlases
	OS.set_environment("VS_SHIELD_LOOK", "fitted")
	var old_ship = _box_ship(world, fx, "s_fitted", "meridian", Vector3(60, 0, 0))
	var old_surf := old_ship._shield_mat.get_shader_parameter("shield_surface") as Texture2D
	_check(old_surf != null and old_surf.resource_path == "res://fx/atlases/shields/shield_meridian_surface.png",
		"VS_SHIELD_LOOK=fitted binds authored Blender shield atlas")
	OS.set_environment("VS_SHIELD_LOOK", "")

	fx.release()
	world.queue_free()
	await process_frame
	FX.clear_static()
	print("authored_shields_3323_check: " + ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(1 if failures > 0 else 0)
