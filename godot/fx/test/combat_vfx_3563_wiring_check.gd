extends SceneTree
# Issue 3563 / Issue 3569 (Combat VFX Stage 2): verify all 7 signed-off RTX 5080 Cycles
# flipbook atlases and manifest exist, load cleanly as 2048x2048 Texture2D resources with
# non-empty fills, warm up with zero late shaders, wire into all 7 live combat playback
# paths with the intended blend modes (alpha volumetric vs additive HDR) and normal maps,
# and tear down cleanly with clear_static().

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const HULL := preload("res://fx/fx_hull.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const COMBAT_VFX := preload("res://fx/fx_combat_vfx.gd")

var failures := 0


func _init() -> void:
	GUARD.arm(self, "combat_vfx_3563_wiring_check")
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: " + msg)
	else:
		print("  ok: " + msg)


func _box_ship(world: Node3D, fx: FX, sid: String, faction: String, pos: Vector3, shielded := false):
	var body := Node3D.new()
	world.add_child(body)
	body.position = pos
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(18.0, 4.0, 6.0)
	mi.mesh = bm
	body.add_child(mi)
	fx.add_ship(sid, body, {"faction": faction, "cls": "Cruiser", "size": 0.9, "meshes": [mi], "shielded": shielded})
	return fx.ship(sid)


func _collect_combat_nodes(root_node: Node, out: Dictionary) -> void:
	for child in root_node.get_children():
		if child is MeshInstance3D and child.visible and child.has_meta("combat_vfx_asset"):
			var aid := String(child.get_meta("combat_vfx_asset"))
			var m := child.material_override as ShaderMaterial
			if m != null and m.shader != null:
				var unm: Variant = m.get_shader_parameter("use_normal_map")
				out[aid] = {
					"name": String(child.name),
					"blend": String(child.get_meta("combat_vfx_blend", "")),
					"is_add": m.shader.code.contains("blend_add"),
					"has_cell_uv": m.shader.code.contains("cell_uv("),
					"atlas": m.get_shader_parameter("atlas") as Texture2D,
					"motion": m.get_shader_parameter("motion") as Texture2D,
					"thickness": m.get_shader_parameter("thickness") as Texture2D,
					"normal_atlas": m.get_shader_parameter("normal_atlas") as Texture2D,
					"use_normal_map": float(unm) if unm != null else -1.0,
				}
		_collect_combat_nodes(child, out)


func _check_manifest_and_atlases() -> void:
	_check(FileAccess.file_exists(COMBAT_VFX.MANIFEST_PATH), "Stage 2 combat manifest exists")
	var raw := FileAccess.get_file_as_string(COMBAT_VFX.MANIFEST_PATH)
	var parsed: Variant = JSON.parse_string(raw)
	_check(parsed is Dictionary, "Stage 2 combat manifest parses as JSON object")
	if not (parsed is Dictionary):
		return
	var manifest: Dictionary = parsed
	_check(String(manifest.get("mode", "")) == "rtx-5080-cycles", "manifest records mode=rtx-5080-cycles")
	_check(String(manifest.get("render_backend", "")) == "OPTIX", "manifest records render_backend=OPTIX")
	var devices: Array = manifest.get("render_devices", [])
	_check(devices.has("NVIDIA GeForce RTX 5080"), "manifest records NVIDIA GeForce RTX 5080")
	var assets: Dictionary = manifest.get("assets", {})
	_check(assets.size() == 7, "manifest lists all 7 Stage 2 combat VFX assets")

	for asset_id in COMBAT_VFX.ASSET_IDS:
		_check(COMBAT_VFX.has_asset(asset_id), asset_id + " passes COMBAT_VFX.has_asset()")
		var spec: Dictionary = COMBAT_VFX.SPECS[asset_id]
		var channels: Array = ["color", "flow", "thickness"]
		if bool(spec["has_normal"]):
			channels.append("normal")
		for ch in channels:
			var path := COMBAT_VFX.atlas_path(asset_id, ch)
			var tex := load(path) as Texture2D
			_check(tex != null and tex.get_width() == 2048 and tex.get_height() == 2048,
				"%s %s loads as 2048x2048 Texture2D" % [asset_id, ch])
		var color_abs := ProjectSettings.globalize_path(COMBAT_VFX.atlas_path(asset_id, "color"))
		var img := Image.load_from_file(color_abs)
		var filled := 0
		var active_tiles := 0
		if img != null and not img.is_empty():
			img.convert(Image.FORMAT_RGBA8)
			var data := img.get_data()
			var w := img.get_width()
			var tile := w / 4
			for f in 16:
				var ox := (f % 4) * tile
				var oy := (f / 4) * tile
				var tile_hit := 0
				for y in range(0, tile, 8):
					var row := ((oy + y) * w + ox) * 4
					for x in range(0, tile, 8):
						if data[row + x * 4 + 3] > 10:
							tile_hit += 1
				filled += tile_hit
				if tile_hit >= 40:
					active_tiles += 1
		_check(filled > 1000 and active_tiles >= 10,
			"%s color atlas has non-empty 4x4 fill (samples=%d, active_tiles=%d/16)" % [asset_id, filled, active_tiles])


func _run() -> void:
	_check_manifest_and_atlases()

	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	cam.fov = 45.0
	world.add_child(cam)
	cam.look_at_from_position(Vector3(0.0, 95.0, 105.0), Vector3.ZERO)
	cam.current = true

	HULL.reset_late()
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": "high", "shake": 0.0, "seed": 3563, "director": false})
	await fx.warmup(cam, 0)
	_check(HULL.late_watch and HULL.late_shader_count() == 0, "warmup primes Stage 2 combat VFX shaders with 0 late shaders")

	var att_sun = _box_ship(world, fx, "att_sun", "voidsworn", Vector3(-42.0, 0.0, 0.0), false)
	var att_cor = _box_ship(world, fx, "att_cor", "corsair", Vector3(-42.0, 0.0, 26.0), false)
	var tgt_hull = _box_ship(world, fx, "tgt_hull", "voidsworn", Vector3(14.0, 0.0, 0.0), false)
	var tgt_shield = _box_ship(world, fx, "tgt_shield", "hegemony", Vector3(14.0, 0.0, 26.0), true)

	var seen := {}

	# 1. Heavy macro volley on hull -> exercises wpn_muzzle_flash_heavy + wpn_impact_kinetic_core + heavy_hit_breach_plume
	fx.volley("att_sun", "battery", "tgt_hull", {
		"weapon_id": "hbattery",
		"shots": [true, true],
		"hits": [
			{"shield": 0, "hull": 14, "section": "mid", "crit": true},
			{"shield": 0, "hull": 10, "section": "fore", "crit": false},
		],
	})

	# 2. Plasma + lance volleys on hull -> exercises wpn_impact_energy_core
	fx.volley("att_sun", "battery", "tgt_hull", {
		"weapon_id": "hturbo",
		"shots": [true],
		"hits": [{"shield": 0, "hull": 9, "section": "mid", "crit": false}],
	})
	fx.volley("att_sun", "lance", "tgt_hull", {
		"weapon_id": "lance",
		"shots": [true],
		"hits": [{"shield": 0, "hull": 12, "section": "aft", "crit": false}],
	})

	# 3. Torpedo + rocket volleys -> exercises wpn_trail_exhaust_plume + heavy_hit_breach_plume
	fx.volley("att_cor", "torp", "tgt_hull", {
		"weapon_id": "htorp",
		"shots": [true],
		"hits": [{"shield": 0, "hull": 12, "section": "mid", "crit": false}],
	})
	fx.volley("att_sun", "torp", "tgt_hull", {
		"weapon_id": "torp",
		"shots": [true],
		"hits": [{"shield": 0, "hull": 16, "section": "mid", "crit": false}],
	})

	# 4. Shield hit + shield break -> exercises shield_impact_ripple + shield_break_shatter
	var spt: Dictionary = tgt_shield.shield_point(tgt_shield.root.global_position + Vector3(-35.0, 2.0, 0.0))
	var spr0: int = fx.pools["spr"].emitted
	var stk0: int = fx.pools["stk"].emitted
	var rib0: int = fx.pools["rib"].emitted
	WEAP._shield_impact(fx, "macro", 3, tgt_shield, spt.duplicate(), fx.now + 0.04, Vector3.RIGHT, 1.0, 0.0, false, false, false, false, Color.WHITE, 0.35, false)
	tgt_shield.shield_break(fx, 1, spt["local"])
	_check(fx.pools["spr"].emitted == spr0 and fx.pools["stk"].emitted == stk0 and fx.pools["rib"].emitted == rib0,
		"shield impact and shield break emit zero legacy code sprites, streaks or ribbons")

	for _step in 160:
		fx.step(0.025)
		_collect_combat_nodes(world, seen)

	_check(HULL.late_shader_count() == 0, "all 7 live Stage 2 combat VFX paths create 0 late shaders (got %d)" % HULL.late_shader_count())

	for asset_id in COMBAT_VFX.ASSET_IDS:
		var spec: Dictionary = COMBAT_VFX.SPECS[asset_id]
		var want_add := String(spec["blend"]) == "add"
		var want_norm := bool(spec["has_normal"])
		var rec: Dictionary = seen.get(asset_id, {})
		_check(not rec.is_empty(), "live combat path spawned Stage 2 flipbook " + asset_id)
		if rec.is_empty():
			continue
		_check(bool(rec["has_cell_uv"]), asset_id + " uses 4x4 cell_uv flipbook stepping")
		_check(bool(rec["is_add"]) == want_add,
			"%s uses expected blend mode (%s)" % [asset_id, "blend_add" if want_add else "blend_mix volumetric"])
		var atex: Texture2D = rec["atlas"]
		var mtex: Texture2D = rec["motion"]
		var ttex: Texture2D = rec["thickness"]
		var ntex: Texture2D = rec["normal_atlas"]
		_check(atex != null and atex.resource_path == COMBAT_VFX.atlas_path(asset_id, "color"),
			asset_id + " binds canonical color atlas")
		_check(mtex != null and mtex.resource_path == COMBAT_VFX.atlas_path(asset_id, "flow"),
			asset_id + " binds canonical optical-flow atlas")
		_check(ttex != null and ttex.resource_path == COMBAT_VFX.atlas_path(asset_id, "thickness"),
			asset_id + " binds canonical thickness atlas")
		if want_norm:
			_check(ntex != null and ntex.resource_path == COMBAT_VFX.atlas_path(asset_id, "normal")
				and is_equal_approx(float(rec["use_normal_map"]), 1.0),
				asset_id + " binds canonical normal atlas with use_normal_map=1.0")
		else:
			_check(ntex != null and is_equal_approx(float(rec["use_normal_map"]), 0.0),
				asset_id + " disables normal_atlas sampling cleanly (use_normal_map=0.0)")

	# 5. Pool reuse test: recycle a normal-mapped combat flipbook and verify non-texture uniforms are re-applied.
	var reuse_t: float = fx.now + 0.02
	COMBAT_VFX.shield_break(fx, Vector3(0.0, 4.0, 0.0), Vector3.UP, reuse_t, 1.0, Color(0.4, 0.8, 1.0), 3.0, 0.50)
	var reused_seen := {}
	for _rstep in 8:
		fx.step(0.025)
		_collect_combat_nodes(world, reused_seen)
	var rrec: Dictionary = reused_seen.get("shield_break_shatter", {})
	_check(not rrec.is_empty() and is_equal_approx(float(rrec.get("use_normal_map", -1.0)), 1.0),
		"recycled pooled shield_break_shatter re-applies use_normal_map=1.0 cleanly")

	# Unused reference suppressions for test clarity
	_check(att_sun != null and att_cor != null and tgt_hull != null, "combat test hulls stayed valid through volley window")

	fx.release()
	world.queue_free()
	await process_frame
	FX.clear_static()
	COMBAT_VFX.clear_static()
	HULL.reset_late()
	print("COMBAT_VFX_3563_WIRING %s: %d/7 assets verified, %d failures" % [
		"PASS" if failures == 0 else "FAIL", seen.size(), failures])
	quit(1 if failures > 0 else 0)
