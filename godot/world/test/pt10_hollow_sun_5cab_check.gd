extends SceneTree

const API := preload("res://rules/battle_api.gd")
const MapGen := preload("res://rules/map_gen.gd")
const Battle := preload("res://scenes/battle/battle.tscn")
const Rig := preload("res://render/camera_rig.gd")
const World := preload("res://world/world.gd")
const Living := preload("res://world/world_living.gd")
const Board := preload("res://render/board.gd")
const LS := preload("res://render/line_style.gd")
const Look := preload("res://render/look.gd")
const Guard := preload("res://tools/ci/check_guard.gd")
const SEEDS := 102
var failures := 0

class ClipRules extends RefCounted:
	var v: Dictionary
	func view() -> Dictionary: return v


func _init() -> void:
	Guard.arm(self, "pt10_hollow_sun_5cab_check", 150.0)
	OS.set_environment("VS_WORLD_PREVIEW", "1")
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	if not ok:
		if failures < 18: printerr("FAIL ", label)
		failures += 1


func _scenario(sd: int, sector: int, arena: String) -> Dictionary:
	return {"seed": sd, "sector": sector, "admiral": "vex", "fleet": ["penitent", "harrow", "warden"],
		"fac": "meridian", "kind": "fight", "obj": "rout", "shape": "deadstar", "map": "open",
		"dep": "line", "arena": arena}


func _maps() -> void:
	var api := API.new()
	_check(api.load_rules() == "", "load rules")
	var r = api.R
	for arena in ["strip", "square", "round"]:
		var offsets := {}
		var before := failures
		for i in SEEDS:
			var cfg := _scenario(4100 + i, 2 + i % 2, arena)
			api.new_battle_scenario(cfg)
			var label := "%s seed %s" % [arena, cfg.seed]
			if r.B == null or r.B.map.id != "12" or r.B.map.arena != arena:
				_check(false, label + " missing requested well or arena")
				continue
			var m: Dictionary = r.B.map
			var p := MapGen._cell(m.deadstar)
			offsets[p] = true
			_check(MapGen._cloud_distance(p - MapGen.CENTER) == 2 and r.B.well == m.deadstar, label + " off-center gravity")
			var holes: Array = m.holes.filter(func(h): return h.kind == "deadstar")
			var valid: bool = holes.size() == 1 and holes[0].cells.size() == 19
			for d in MapGen._disk(2):
				var h := p + d
				valid = valid and [h.x, h.y] in holes[0].cells and r.SOLID.has(MapGen._key(r, h))
			for d in MapGen._disk(3):
				if MapGen._cloud_distance(d) == 3:
					valid = valid and r.onBoard(p.x + d.x, p.y + d.y)
			_check(valid, label + " exact hole surrounded by navigable hexes")
			for u in r.alive():
				_check(r.jt(u.get("isSq")) or r.hdist(u, m.deadstar) > r.WELL_PULL, label + " outside opening pull")
				for h in r.footOf(u):
					_check(r.hdist(h, m.deadstar) >= 5, label + " two clear rings around each deployed foot")
			_check(r.B.spawnCleared == 0 and MapGen.validate(r), label + " pads, sanctuaries and both capital routes")
			if i == 0:
				api.new_battle_scenario(cfg)
				_check(r.B.map.get("deadstar") == m.deadstar, label + " repeatable")
		_check(offsets.size() > 1, arena + " varies with seed")
		print(arena, " ", SEEDS, " seeds, ", offsets.size(), " positions, failures ", failures - before)


func _ripple_mask(eye: Vector3, lens_c: Vector3, lens_r: float, ray: Vector3) -> float:
	if lens_r <= 0.0: return 1.0
	var v := lens_c - eye
	return smoothstep(1.70, 1.95, v.cross(ray).length() / lens_r) if v.dot(ray) > 0.0 else 1.0


func _edge_counts(edges: MeshInstance3D) -> Dictionary:
	var out := {"rim": 0, "pull": 0, "assist": 0}
	if edges == null or edges.mesh == null: return out
	var cols: PackedColorArray = edges.mesh.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
	for i in range(0, cols.size(), 6):
		var c := cols[i]
		for k in out:
			var ref: Color = LS.ROLE["edge_" + k]
			if absf(c.r - ref.r) < 0.01 and absf(c.g - ref.g) < 0.01 and absf(c.b - ref.b) < 0.01 and absf(c.a - ref.a) < 0.01:
				out[k] += 1
	return out


func _clipped_edges() -> void:
	var hexes: Array = []
	var ds_hole: Array = []
	var real := {}
	for r in range(-4, 5):
		for q in range(-4, 5):
			var k := "%d,%d" % [q, r]
			real[k] = true
			if Board._hdist(q, r, 2, 2) <= 2: ds_hole.append([q, r])
			else: hexes.append({"q": q, "r": r})
	var stub := ClipRules.new()
	stub.v = {"hexes": hexes, "terrain": {}, "map": {"deadstar": {"q": 2, "r": 2}, "holes": [{"kind": "deadstar", "cells": ds_hole}]}}
	var board := Board.new()
	root.add_child(board)
	board.build(stub)
	var expect := 0
	for k: String in real:
		var qr := k.split(",")
		var q := int(qr[0]); var r := int(qr[1])
		if Board._hdist(q, r, 2, 2) > 6: continue
		for d in [[1, 0], [-1, 0], [0, 1], [0, -1], [1, -1], [-1, 1]]:
			var nk := "%d,%d" % [q + int(d[0]), r + int(d[1])]
			if not real.has(nk) or Board._hdist(q + int(d[0]), r + int(d[1]), 2, 2) > 6: expect += 1
	var counts := _edge_counts(board.edges)
	var verts: PackedVector3Array = board.edges.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var all_real := not verts.is_empty()
	for i in range(0, verts.size(), 6):
		var cell := board.world_hex((verts[i] + verts[i + 2]) * 0.5)
		if not real.has("%d,%d" % [cell.x, cell.y]): all_real = false; break
	_check(counts.assist == expect and expect < 78 and all_real, "clipped map edges include only real cells (%d vs %d)" % [counts.assist, expect])
	board.free()


func _opening(b) -> void:
	var cam: Camera3D = b.cam
	var frame: Dictionary = b.hud.battle_frame(true)
	var size := root.get_visible_rect().size
	var bounds := Rect2(size * Vector2(0.16, 0.13), size * Vector2(0.64, 0.67)).intersection(frame.area)
	var clear := Rig.clear_regions(bounds, frame.covers)
	var c: Vector3 = b.world.well_position()
	var uv := (cam.unproject_position(c) - bounds.position) / bounds.size
	print("Opening ", uv, " radius ", b.cam.r, " at ", size)
	_check(b.opening and b.opening_framed and b._fits_open(b._opening_points(), clear), "opening keeps both fleets and objectives clear")
	_check(absf(absf(uv.x - 0.5) - 1.0 / 6.0) < 0.065, "well near a tactical third")
	var body: Dictionary = b.world._dead_star_body
	var draw_c: Vector3 = body.core.global_position
	var draw_r: float = float(b.world._well_draw.get("r", body.core_r))
	var fits := true
	for i in 48:
		var ray := Vector3.RIGHT.rotated(Vector3.UP, TAU * i / 48.0)
		for mesh in body.tilt.get_children():
			var edge := float(mesh.material_override.get_shader_parameter("r_out"))
			fits = fits and cam.sees_clear(mesh.to_global(ray * edge), clear)
		fits = fits and cam.sees_clear(draw_c + cam.global_basis * Vector3(ray.x, ray.z, 0) * draw_r * 1.62, clear)
	_check(fits, "disc, haze lips, photon ring and lensed arcs inside HUD margins")


func _battle(sector: int, star: bool) -> float:
	var b = Battle.instantiate()
	b.external = true
	b.tips_off = true
	b.args.merge({"quality": "high", "nofx": true})
	root.add_child(b)
	var cfg := _scenario(4110, sector, "round")
	if not star:
		cfg.shape = "open"
		cfg.noStar = true
	b.start_scenario(cfg)
	while b.warming or b.busy:
		await process_frame
	var w = b.world
	var sky: ShaderMaterial = w._sky_mat
	var enabled := float(sky.get_shader_parameter("hs_enabled"))
	print("Sector ", sector, " well ", star, " hs_enabled ", enabled, " core ", w.well_radius())
	_check(enabled == (0.0 if star and sector == 3 else 1.0), "sky twin / horizon progression")
	_check(w.has_player_sky() and int(sky.get_shader_parameter("hs_stage")) == sector, "live player sky retains the sector")
	var radius: float = w.well_radius()
	if star:
		var disc: OmniLight3D = w._disc_light
		var body: Dictionary = w._dead_star_body
		var mats: Dictionary = body.materials
		var local := sector == 2
		var well: Vector3 = w.well_position()
		_check(well.is_equal_approx(b.board.well_c) and is_zero_approx(well.y), "anchor A equals board.well_c at Y=0")
		_check(disc.global_position.is_equal_approx(w._well) and disc.light_energy > 0.0, "live well light fixed at _well")
		for light in [disc, b.get_node("LookDiscKey"), b.get_node("LookRim")]:
			var col: Color = light.light_color
			_check(col.b > col.r if local else col.r > col.b, "sector %d light %s" % [sector, light.name])
		for mat in [mats.disc, mats.disc_soft, mats.lens] + mats.haze:
			if mat == null: continue
			_check(mat.get_shader_parameter("remnant") == local, "sector %d plasma palette" % sector)
		if mats.lens != null:
			_check(mats.lens.get_shader_parameter("hull_floor") == -10.0, "lens excludes pixels at hull height")
			if local:
				var ring = mats.lens.get_shader_parameter("ring_col")
				_check(ring is Vector3 and ring.z > ring.x, "blue photon ring")
		var expected := 27.0 if local else 42.0
		_check(is_equal_approx(radius, expected) and is_equal_approx(body.core.mesh.radius, expected), "sector size versus legacy")
		_check(is_equal_approx(w._well.y, -40.35 if local else -56.1), "fixed well depth")
		_check(body.tilt.rotation_degrees.is_equal_approx(Vector3(-12, 0, 6)), "playable disc tilt")
		_check(is_equal_approx(mats.disc.get_shader_parameter("r_out"), expected * 3.8), "disc scales with the core")
		_opening(b)
		var counts := _edge_counts(b.board.edges)
		_check(b.board.hatch_keys.size() == 19 and counts == {"rim": 42, "pull": 66, "assist": 78}, "19 hatches and 42/66/78 hex union sides (%s)" % str(counts))
		_check(is_zero_approx(((b.board.rings.material_override as ShaderMaterial).get_shader_parameter("well") as Vector4).w) and Board.hatch_code().contains("p.y <= -10.0"), "flat grid funnel and Y<=-10 star hatch guard")
		var infall: MultiMeshInstance3D = w._living.get_node_or_null("WellInfall") as MultiMeshInstance3D if w._living != null else null
		_check(infall != null and infall.multimesh.instance_count == 182 and ((infall.material_override as ShaderMaterial).get_shader_parameter("well") as Vector3).is_equal_approx(well)
			and infall.custom_aabb.encloses(AABB(well + Vector3(-89.7, -3.85, -89.7), Vector3(179.4, 5.7, 179.4))), "infall centered on A inside bounds")
		_check(Living.WELL_SHADER.contains("if (arch_mask <= 0.0) { discard; }") and Living.WELL_SHADER.contains("float rim = 0.0;")
			and Living.WELL_SHADER.contains("* k * arch_mask;") and Living.INFALL_SHADER.contains("-1.20 + 0.40 * INSTANCE_CUSTOM.w"), "ripple mask and infall shader contracts")
		var top_lim := -20.24 if local else -20.37
		for zr in [170.0, 220.0, 60.0, 26.0]:
			b.cam.t = well; b.cam.b = 0.98; b.cam.r = zr; b.cam.snap()
			if zr == 26.0: b.cam.snap()
			var eye: Vector3 = b.cam.get_camera_transform().origin
			var h := eye.y - well.y
			var f_val := minf(9.75, 0.70 * h) * expected / 42.0
			var k_val := maxf(1.70, maxf(1.0 + (20.0 + 1.05 * expected) / h, (h + 20.0) / (h - 1.05 * f_val)))
			var s_val := maxf(1.0, k_val * f_val / expected)
			var rd := expected * s_val
			var expect_c := eye + k_val * (well - eye)
			var px_a: Vector2 = b.cam.unproject_position(well)
			for node in [body.core, body.tilt, body.lens]:
				if node != null: _check(not b.cam.is_position_behind(node.global_position) and b.cam.unproject_position(node.global_position).distance_to(px_a) <= 1.0, "S%d cam%.0f %s aligns within 1 px" % [sector, zr, node.name])
			_check(rd / k_val >= f_val - 1e-4 and is_equal_approx(body.core.scale.x, s_val) and is_equal_approx(body.tilt.scale.x, s_val), "S%d cam%.0f apparent floor and non-compounding scale" % [sector, zr])
			if body.lens != null:
				var db: Basis = mats.lens.get_shader_parameter("disc_basis")
				_check(is_equal_approx(body.lens.scale.x, 5.0 * rd) and is_equal_approx(body.lens.extra_cull_margin, 20.0 * rd)
					and is_equal_approx(float(mats.lens.get_shader_parameter("disc_r_mid")), 2.2 * rd)
					and is_equal_approx(float(mats.lens.get_shader_parameter("disc_reach")), 4.2 * rd)
					and is_equal_approx(float(mats.lens.get_shader_parameter("disc_r_solid")), 2.864 * rd)
					and is_equal_approx(db.x.length(), 1.0) and is_equal_approx(db.y.length(), 1.0) and is_equal_approx(db.z.length(), 1.0),
					"S%d cam%.0f scaled lens lengths and orthonormal disc_basis" % [sector, zr])
			_check(body.core.global_position.y + rd < -20.0, "S%d cam%.0f core top below -20" % [sector, zr])
			for mesh in body.tilt.get_children():
				var edge := float(mesh.material_override.get_shader_parameter("r_out"))
				var basis: Basis = mesh.global_basis
				var top: float = mesh.global_position.y + edge * Vector2(basis.x.y, basis.z.y).length()
				_check(top < -20.0 and top <= top_lim + 0.005, "S%d cam%.0f mesh top %.4f <= %.3f" % [sector, zr, top, top_lim])
			var rmat: ShaderMaterial = w._living._well_mat if w._living != null else null
			_check(rmat != null, "S%d cam%.0f ripple material present" % [sector, zr])
			if rmat != null:
				var rc: Vector3 = rmat.get_shader_parameter("lens_c")
				var rr := float(rmat.get_shader_parameter("lens_r"))
				_check(rc.is_equal_approx(expect_c) and is_equal_approx(rr, rd), "S%d cam%.0f ripple material tracks (C, Rd)" % [sector, zr])
				var v_dir := (rc - eye).normalized()
				var ax_u: Vector3 = b.cam.global_basis.x
				var ax_v: Vector3 = ax_u.cross(v_dir).normalized()
				var arch_clear := true
				for i in 48:
					var ang := PI * float(i) / 47.0
					var ray: Vector3 = (rc + (ax_u * cos(ang) + ax_v * sin(ang)) * (1.62 * rr) - eye).normalized()
					arch_clear = arch_clear and _ripple_mask(eye, rc, rr, ray) == 0.0
				var sin_out := minf(0.95, 2.05 * rr / (rc - eye).length())
				var out_ray: Vector3 = (v_dir * sqrt(1.0 - sin_out * sin_out) + ax_u * sin_out).normalized()
				_check(arch_clear and is_equal_approx(_ripple_mask(eye, rc, rr, out_ray), 1.0), "S%d cam%.0f 48 upper-arch rays masked and outer control full" % [sector, zr])
		if not local and w._living != null:
			w._living.free(); w._living = null
			b.cam.r = 60.0; b.cam.snap()
			w.set_sky_accessibility(true, true, 3.0)
			await w.set_look()
			_check((w._living._well_mat.get_shader_parameter("lens_c") as Vector3).is_equal_approx(body.core.global_position)
				and is_equal_approx(float(w._living._well_mat.get_shader_parameter("lens_r")), float(w._well_draw["r"])), "late living creation binds current (C, Rd)")
			for sm: ShaderMaterial in [w._living._well_mat, w._living._infall_mat]:
				_check(is_zero_approx(float(sm.get_shader_parameter("time_rate"))) and is_zero_approx(float(sm.get_shader_parameter("flash_k"))), "accessibility applied at creation")
			w.set_sky_accessibility(false, false, 9.0)
			var phs := [float(w._living._well_mat.get_shader_parameter("time_phase")), float(w._living._infall_mat.get_shader_parameter("time_phase"))]
			w.set_sky_accessibility(true, true, 14.0)
			for idx in 2:
				var sm: ShaderMaterial = [w._living._well_mat, w._living._infall_mat][idx]
				_check(is_zero_approx(float(sm.get_shader_parameter("time_rate"))) and is_zero_approx(float(sm.get_shader_parameter("flash_k")))
					and is_equal_approx(float(sm.get_shader_parameter("time_phase")), float(phs[idx]) + 14.0), "accessibility live toggle preserves phase")
			w.set_sky_accessibility(false, false, 14.0)
			b.cam.global_position.y = -5.0; w._sync_well_pose()
			_check(body.core.global_position.is_equal_approx(w._well) and is_equal_approx(body.core.scale.x, 1.0), "invalid h falls back to stock")
			if body.lens != null:
				body.lens.visible = false; w._sync_living_well()
				_check(is_zero_approx(float(w._living._well_mat.get_shader_parameter("lens_r"))), "no-lens fallback disables ripple mask")
			var conns: int = b.cam.pose_applied.get_connections().size()
			b.world = null; w.queue_free(); await process_frame
			_check(b.cam.pose_applied.get_connections().size() == conns - 1, "retired world disconnects pose_applied")
	else:
		_check(radius == 0.0, "ordinary board has no local well")
	b.queue_free()
	await process_frame
	return radius


# The look bench and standalone probes build the world without a campaign sector.
func _direct_build(star: bool, stage: int, overrides: Dictionary) -> void:
	var rig := Node3D.new()
	root.add_child(rig)
	var key := DirectionalLight3D.new()
	var fill := DirectionalLight3D.new()
	rig.add_child(key)
	rig.add_child(fill)
	var env := Environment.new()
	Look.apply(env, key, fill)
	# Supply the fog light even on headless renderers without volumetric fog.
	var fog := DirectionalLight3D.new()
	fog.name = "LookFogKey"
	rig.add_child(fog)
	var w := World.new()
	rig.add_child(w)
	var hw := func(q: int, r: int) -> Vector3: return Vector3(q * 17.32 + r * 8.66, 0, r * 15)
	var opts := {"hex_world": hw, "environment": env, "key_light": key, "seed": 7}
	opts.merge(overrides)
	var map := {"deadstar": {"q": 1, "r": 0}} if star else {}
	await w.build({"map": map}, opts)
	var sky: ShaderMaterial = w._sky_mat
	var enabled := float(sky.get_shader_parameter("hs_enabled"))
	var label := "direct build %s well %s" % [overrides, star]
	print(label, " sky stage ", sky.get_shader_parameter("hs_stage"), " hs_enabled ", enabled, " core ", w.well_radius())
	_check(w.has_player_sky() and sky.get_shader_parameter("hs_stage") == stage, label + " sky stage")
	_check(enabled == (0.0 if star and stage == 3 else 1.0), label + " horizon")
	var kind := w._rock_kind
	var rocks := {"rock": w._mat(kind), "hero rock": w._hero_mat(kind)}
	for role in rocks:
		var mat: ShaderMaterial = rocks[role]
		var rock_label := "%s %s" % [label, role]
		var strength = mat.get_shader_parameter("rim_k")
		# Headless builds can return null for unset uniforms. Check the shader default too.
		if not star:
			_check(strength in [null, 0.0] and mat.shader.code.contains("uniform float rim_k = 0.0;"),
				rock_label + " well rim off")
			continue
		var pos = mat.get_shader_parameter("rim_pos")
		_check(pos is Vector3 and pos.is_equal_approx(w.well_position()), rock_label + " rim position")
		_check(strength is float and is_equal_approx(strength, 1.6), rock_label + " rim strength")
		var rim = mat.get_shader_parameter("rim_col")
		if stage == 2:
			var blue := World.REMNANT_LIGHT
			_check(rim is Vector3 and rim.is_equal_approx(Vector3(blue.r, blue.g, blue.b))
				and rim == sky.get_shader_parameter("refl_well_col"), rock_label + " remnant rim matches reflection")
		else:
			_check(rim in [null, Vector3(1.0, 0.6, 0.3)]
				and mat.shader.code.contains("uniform vec3 rim_col = vec3(1.0, 0.6, 0.3);"),
				rock_label + " amber rim default")
	if star:
		var cool := stage == 2
		_check(is_equal_approx(w.well_radius(), 27.0 if cool else 42.0), label + " core radius")
		_check(w._dead_star_body.materials.disc.get_shader_parameter("remnant") == cool, label + " disc palette")
		for light in [w._disc_light, rig.get_node("LookDiscKey"), rig.get_node("LookRim"),
				rig.get_node("LookRimSoft"), rig.get_node("LookFront"), fog]:
			var col: Color = light.light_color
			_check(col.b > col.r if cool else col.r > col.b, label + " light " + str(light.name))
		var reflection: Vector3 = sky.get_shader_parameter("refl_well_col")
		_check(reflection.z > reflection.x if cool else reflection.x > reflection.z, label + " reflection")
		if cool:
			w._disc_light = null
			w._landmark_light(map, hw, true, opts.seed, true)
			_check(fog.light_color.is_equal_approx(World.REMNANT_LIGHT), label + " fog without disc light")
	else:
		_check(w.well_radius() == 0.0, label + " no well")
	rig.queue_free()
	await process_frame


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	await _direct_build(true, 3, {})
	await _direct_build(true, 2, {"sky_stage": 2})
	await _direct_build(false, 1, {})
	var sun := await _battle(3, true)
	var remnant := await _battle(2, true)
	_check(sun > remnant, "the Hollow Sun dwarfs the local remnant")
	await _battle(3, false)
	_clipped_edges()
	_maps()
	print("PT10 Hollow Sun 5CAB failures ", failures)
	quit(int(failures > 0))
