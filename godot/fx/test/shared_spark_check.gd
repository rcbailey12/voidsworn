extends SceneTree
# Issue 2018: prove the live spawn path, its faction data and the retired drawing paths.

const FX := preload("res://fx/fx.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const POOLS := preload("res://fx/fx_pool.gd")
const LAYERS := preload("res://fx/fx_layers.gd")   # issue 2436: the impact layer throws hull sparks into its own pool
const PILOT := preload("res://fx/layers/pilot.gd")
const FactionIds := preload("res://rules/faction_ids.gd")   # R590: faction_looks.json keeps the old stems

var failures := 0
var checks := 0


func _init() -> void:
	_run.call_deferred()


func _check(ok: bool, detail: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL shared sparks: " + detail)


func _scan(folder: String, legacy: RegEx) -> void:
	for sub in DirAccess.get_directories_at(folder):
		if sub != "test":
			_scan(folder.path_join(sub), legacy)
	for file in DirAccess.get_files_at(folder):
		if file.get_extension() not in ["gd", "gdshader"]:
			continue
		var path := folder.path_join(file)
		var lines := FileAccess.get_file_as_string(path).split("\n")
		for i in lines.size():
			lines[i] = lines[i].get_slice("#", 0) # Comments may mention migration history.
		var source := "\n".join(lines)
		var found := PackedStringArray()
		for hit in legacy.search_all(source):
			found.append(str(source.left(hit.get_start()).count("\n") + 1))
		_check(found.is_empty(), "%s:%s still uses a retired spark path" % [path, ",".join(found)])


func _run() -> void:
	# Sprite kind 19 is reserved for the existing slow coals and stationary glow.
	var legacy := RegEx.create_from_string("fx_tear_sparks|death_spark_mesh|\"style\"\\s*:\\s*\"spark\""
		+ "|\\bsprx?\\s*[(](?:[^\\n]*,[ \\t\\r]*\\n)*[^\\n]*,\\s*19\\s*[,)]")
	if legacy == null:
		printerr("FAIL shared sparks: cannot build source guard")
		quit(1)
		return
	for folder in ["res://fx", "res://render", "res://scenes/battle"]:
		_scan(folder, legacy)
	var old_layers := OS.get_environment("VS_LAYER_SPLIT")
	OS.set_environment("VS_LAYER_SPLIT", "")
	LAYERS.reset()
	_check_layer_set("default")
	var fx := FX.new()
	root.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "max", "unit": 2.0})
	var streaks: POOLS.Pool = fx.pools["stk"]
	var glow: POOLS.Pool = fx.pools["spr"]
	var rows: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://fx/faction_looks.json"))
	var p := Vector3(1.0, 2.0, 3.0)
	var v := Vector3(9.0, 0.0, -6.0)
	for faction in ["sunward", "meridian", "hullbreakers", "glasswrights", "eclipse", "chorus"]:
		var look: Dictionary = rows[FactionIds.stem(faction)]
		for role in FX.SparkRole.values():
			var before: int = streaks.emitted
			fx.spark(p, 1.5, 0.7, faction, 2.7, 0.05, 0.06, v, 1.2, 3.0, 6.0, role)
			if faction == "chorus":
				_check(streaks.emitted == before, "Chorus throws no spark in any role")
				continue
			if faction == "glasswrights" and role == FX.SparkRole.DEATH:
				_check(streaks.emitted == before, "Glasswright death light does not emit a free spark")
				continue
			var raw: Array = look["damage_glow"]
			if faction == "glasswrights" or (role == FX.SparkRole.DEATH and faction != "eclipse"):
				raw = look["death"]["spark"]
			elif faction == "eclipse" and role == FX.SparkRole.ENGINE:
				raw = look["accent"]
			elif faction != "eclipse":
				match role:
					FX.SparkRole.SHIELD: raw = look["shield"]
					FX.SparkRole.WEAPON: raw = look["weapon"]
					FX.SparkRole.ENGINE: raw = look["engine"]
			var start: int = before * POOLS.STRIDE * streaks.vpp
			var a := streaks.pending.slice(start, start + POOLS.STRIDE)
			var label := "%s role %d" % [faction, role]
			_check(streaks.emitted == before + 1 and a.size() == POOLS.STRIDE, label + " uses one pooled spark")
			if a.size() != POOLS.STRIDE:
				continue
			_check(Vector3(a[12], a[13], a[14]).is_equal_approx(Vector3(raw[0], raw[1], raw[2])), label + " keeps its JSON tint")
			_check(a[19] == FX.SPARK_KIND and a[1] == float(faction == "glasswrights"), label + " uses the shared spark and correct mask")
			_check(Vector3(a[4], a[5], a[6]).is_equal_approx(p) and Vector3(a[8], a[9], a[10]).is_equal_approx(v)
				and is_equal_approx(a[18], 1.2), label + " packs the requested origin, velocity and drag")
			_check(is_equal_approx(a[7], 1.5) and is_equal_approx(a[11], 0.7) and is_equal_approx(a[17], 0.12),
				label + " uses effect seconds and world units")
	_check(glow.emitted == 0, "shared sparks do not add a second sprite")
	_check_glass_shard_light(fx, streaks)
	_check_compatibility(fx, streaks, p, v)
	_check_hull_hits(fx, streaks, p)
	_check_chorus_wound(fx, streaks)
	var small := _shell_burst(fx, streaks, p, 0.5)
	var heavy := _shell_burst(fx, streaks, p, 1.75)
	_check(heavy.x > small.x and heavy.y > small.y and heavy.z > small.z,
		"heavier hits throw stronger, wider and longer-lived molten droplets")
	_check(_curved_spark_count(fx) == 0, "shipped default emits zero curved lsp sparks during hull and burst checks")
	_check_shield_sparks(fx, streaks, p)
	OS.set_environment("VS_LAYER_SPLIT", old_layers)
	LAYERS.reset()
	fx.free()
	FX.clear_static()
	print("SHARED_SPARK %s: %d checks, %d failures" % ["PASS" if failures == 0 else "FAIL", checks, failures])
	quit(0 if failures == 0 else 1)


func _check_glass_shard_light(fx: FX, pool: POOLS.Pool) -> void:
	var root_node := Node3D.new()
	root.add_child(root_node)
	var source := StandardMaterial3D.new()
	source.clearcoat_enabled = true
	source.clearcoat = 0.42
	var box := BoxMesh.new()
	box.size = Vector3(12.0, 3.0, 4.0)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	mesh.surface_set_material(0, source)
	var live := MeshInstance3D.new()
	live.mesh = mesh
	root_node.add_child(live)
	fx.add_ship("shard_light", root_node, {"faction": "glasswrights", "cls": "Cruiser", "meshes": [live], "cut_on_arrival": false})
	var ship := fx.ship("shard_light")
	var before: int = pool.emitted
	PILOT.prepare_scrap(fx, ship, PILOT.GLASS, Time.get_ticks_usec() + 5000000)
	var drawn := PILOT.glass_scrap(fx, ship, ship.xf(), Vector3.UP * 1.5, Vector3.UP, Vector3.ZERO)
	var cast := fx.find_child("pilot_glasswright_scrap", true, false) as PILOT.Fracture
	_check(drawn and cast != null and pool.emitted == before, "Glasswright replaces free sparks with real moving shards")
	if cast != null:
		var piece := cast.rows[0]["node"] as MeshInstance3D
		var paint := piece.get_active_material(0) as BaseMaterial3D
		_check(paint != null and paint.clearcoat_enabled and is_equal_approx(paint.clearcoat, source.clearcoat)
			and not paint.emission_enabled, "the shard catches light using the hull's coat, not a light sprite or emissive tint")
	root_node.free()


func _check_layer_set(mode: String) -> void:
	var got: Array = LAYERS.resolved()
	if mode == "off":
		_check(got.is_empty(), "layers %s: expected no active layers (got %s)" % [mode, got])
	elif mode == "default":
		_check(got == LAYERS.DEFAULT, "layers %s: expected FxLayers.DEFAULT %s (got %s)" % [mode, LAYERS.DEFAULT, got])
	else:
		var want: Array = LAYERS.LAYERS.filter(func(l): return not (l in LAYERS.NEVER_ALL))
		_check(got == want, "layers %s: expected all non-scorch layers %s (got %s)" % [mode, want, got])


func _check_shield_sparks(fx, streaks: POOLS.Pool, p: Vector3) -> void:
	var old_layers := OS.get_environment("VS_LAYER_SPLIT")
	var t0: float = fx.now
	for arm in [["off", "off"], ["", "default"], ["all", "all"]]:
		var mode: String = str(arm[1])
		OS.set_environment("VS_LAYER_SPLIT", str(arm[0]))
		LAYERS.reset()
		_check_layer_set(mode)
		# Issue 3323 (RULEBOOK 6.9a): breaking shield hits replace straight-line sparks with authored Blender
		# impact-thread flipbooks; absorbed shield crits emit no spray or break threads.
		for look in ["ion", "gauss"]:
			var label := "%s with layers %s" % [look, mode]
			var before: int = streaks.emitted
			var curved_before := _curved_spark_count(fx)
			var break_before := _authored_break_count(fx)
			var contact := {"p": p, "n": Vector3.UP, "shield": true}
			var t_abs: float = fx.now + 2.0
			WEAP._impact(fx, look, 3, null, contact, t_abs, Color.WHITE, Vector3.RIGHT, {"shield": 8, "crit": true}, 1.0, 0.15)
			fx.now = t_abs + 0.15
			fx._run_later()
			_check(streaks.emitted == before and _curved_spark_count(fx) == curved_before
				and _authored_break_count(fx) == break_before,
				label + ": a fully absorbed crit has no spark spray or break threads")
			if look == "gauss":
				var want_shield := mode != "off"
				_check(_has_visible_pic(fx, "wgas_add|lw_shield_arc_gauss") == want_shield,
					label + ": shield layer owns gauss arc=%s" % want_shield)
			contact["breaking"] = true
			var t_brk: float = fx.now + 1.0
			WEAP._impact(fx, look, 3, null, contact, t_brk, Color.WHITE, Vector3.RIGHT, {"shield": 8}, 1.0, 0.15)
			fx.now = t_brk + 0.15
			fx._run_later()
			var shared: int = streaks.emitted - before
			var curved := _curved_spark_count(fx) - curved_before
			var authored := _authored_break_count(fx) - break_before
			_check(shared == 0 and curved == 0 and authored > 0,
				"%s: a shield break throws authored flipbooks with zero legacy sparks (authored %d, shared %d, curved %d)" % [label, authored, shared, curved])
			fx.now = t_brk + 2.0
			fx._run_later()
		_check_impact_ember_layer(fx, streaks, p, mode)
		_check(not fx.dstate.has("lw_missing"), "layers %s: missing weapon layer atlases %s" % [mode, fx.dstate.get("lw_missing", {})])
	fx.now = t0
	OS.set_environment("VS_LAYER_SPLIT", old_layers)
	LAYERS.reset()


func _check_impact_ember_layer(fx, streaks: POOLS.Pool, p: Vector3, mode: String) -> void:
	var log_before: int = (fx.dstate.get("impact_layer_log", []) as Array).size()
	var streaks_before: int = streaks.emitted
	var curved_before := _curved_spark_count(fx)
	var t_emb: float = fx.now + 0.1
	WEAP._impact_embers(fx, p, Vector3.UP, t_emb, 1.0, 6, "shell", WEAP._impact_response(null), null)
	fx.now = t_emb + 0.1
	fx._run_later()
	var log_after: Array = fx.dstate.get("impact_layer_log", [])
	var want_impact := mode != "off"
	var log_ok := (log_after.size() == log_before + 1 and str(log_after[log_after.size() - 1][0]) == "lw_impact_embers") if want_impact else (log_after.size() == log_before)
	var ember_pic := _has_visible_pic(fx, "wgas|lw_impact_embers")
	_check(log_ok and ember_pic == want_impact and streaks.emitted == streaks_before
		and _curved_spark_count(fx) == curved_before,
		"layers %s: impact embers use impact layer=%s (log_ok=%s, visible=%s) with zero streak/curved sparks" % [mode, want_impact, log_ok, ember_pic])
	fx.now = t_emb + 4.0
	fx._run_later()


func _has_visible_pic(fx, pic_key: String) -> bool:
	for child in fx.get_children():
		if child is MeshInstance3D and child.visible and str(child.get_meta("pic_key", "")) == pic_key:
			return true
	return false


func _authored_break_count(fx) -> int:
	var n := 0
	for child in fx.get_children():
		if child is MeshInstance3D and child.visible:
			var nm := String(child.name)
			if nm.begins_with("fx_weapon_lw_impact_threads_") or nm.begins_with("fx_weapon_lw_impact_glints"):
				n += 1
	return n


func _curved_spark_count(fx) -> int:
	var pool: POOLS.Pool = fx.pools.get("lsp")
	return pool.emitted if pool != null else 0


func _check_compatibility(fx, pool: POOLS.Pool, p: Vector3, v: Vector3) -> void:
	var start: int = pool.pending.size()
	var col := Color(0.3, 0.5, 0.7)
	fx.stk(p, 1.5, 0.7, col, 2.0, 0.08, 0.07, 1, v)
	_check(pool.pending[start + 19] == FX.SPARK_KIND
		and Vector3(pool.pending[start + 12], pool.pending[start + 13], pool.pending[start + 14]).is_equal_approx(Vector3(col.r, col.g, col.b)),
		"legacy spark uses the shared mask and keeps its tint")
	start = pool.pending.size()
	fx.stk(p, 1.5, 0.7, col, 2.0, 4.8, 0.07, 0, v)
	_check(pool.pending[start + 19] == 0.0 and is_equal_approx(pool.pending[start + 16], 4.8),
		"legacy Nova and warp flight kind keeps its world length and mask")
	start = pool.pending.size()
	fx._thrust_spark(p, 0.5, "hullbreakers", 0.28, v)
	_check(is_equal_approx(pool.pending[start + 17], 0.28), "ShipView grit width is already in world units")


func _check_hull_hits(fx, pool: POOLS.Pool, p: Vector3) -> void:
	var contact := {"p": p, "n": Vector3.UP}
	var ship := FX.SHIP.new()
	ship.root = Node3D.new()
	root.add_child(ship.root)
	ship.fac = fx.faction_info(ship.faction)
	ship.hull = FX.SHIP.HULL.new()
	var before: int = pool.emitted
	for crit in [false, true]:
		WEAP._impact(fx, "spine", 2, ship, contact, 1.0, Color.GREEN, Vector3.RIGHT, {"hull": 8, "crit": crit}, 1.0, 0.15)
		_check(pool.emitted == before, "bio hull hit (crit=%s) has no metal spark spray" % crit)
	WEAP._energy_hit(fx, "plasma", 2, ship, contact, 2.0, Color.WHITE, Vector3.RIGHT, 1.0)
	var m := _last_droplets(fx)
	_check(pool.emitted == before and m != null and m.get_shader_parameter("metal_mote_tint") == WEAP.PLASMA_HOT,
		"plasma on metal uses compact blue slag without a streak")
	ship.root.free()


func _check_chorus_wound(fx, pool: POOLS.Pool) -> void:
	var ship := FX.SHIP.new()
	ship.root = Node3D.new()
	root.add_child(ship.root)
	ship.faction = "chorus"
	ship.wounds_v2 = false
	ship.hull = FX.SHIP.HULL.new()
	ship.hull.turrets.append({"xf": Transform3D.IDENTITY})
	ship._jammed[1] = {"k": 0, "next": fx.now}
	var sparks: int = pool.emitted
	var lights: int = fx._lev.size()
	ship._wound_step(fx)
	_check(ship._jammed[1]["next"] > fx.now and pool.emitted == sparks and fx._lev.size() == lights,
		"Chorus jammed turret throws no sparks or spark light with Wounds V2 off")
	ship.root.free()


func _shell_burst(fx, pool: POOLS.Pool, p: Vector3, scale: float) -> Vector3:
	fx.rng.seed = 2018
	var before: int = pool.emitted
	WEAP._throw_sparks(fx, p, Vector3.UP, Vector3.RIGHT, 2.0, scale, "sunward", 8, 32.0, 0.45, "shell")
	var m := _last_droplets(fx)
	_check(pool.emitted == before and m != null, "metal shell burst draws droplets, not pooled streaks")
	if m == null: return Vector3.ZERO
	return Vector3(m.get_shader_parameter("intensity"), m.get_shader_parameter("extent"), m.get_shader_parameter("lifetime"))


func _last_droplets(fx) -> ShaderMaterial:
	var children: Array = fx.get_children()
	children.reverse()
	for node in children:
		if node.get_meta("metal_hit_ejecta", "") == "droplets":
			return (node as MeshInstance3D).material_override as ShaderMaterial
	return null
