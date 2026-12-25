extends SceneTree
# R546: keep the three paint and volume sources shared along the whole death path.

const FX := preload("res://fx/fx.gd")
const CORE := preload("res://fx/layers/core.gd")
const DEATH := preload("res://fx/fx_death.gd")
const GAS := preload("res://fx/fx_damage_plume.gd")
const LOOK := preload("res://fx/faction_look.gd")
const FRAGMENTS := preload("res://fx/fx_fragments.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")
const WATCH := {
	"fx/fx_death.gd": ["_core_flash_inner", "_blast_inner", "_split_vent", "_vent_split_face", "gas_puff",
		"_wing_death", "_wing_flash", "_section_cooldown", "station_fall", "_spawn_ship_debris", "_debris_rim",
		"_big_core", "_core_gas_veil", "_smoke_clump", "_drum_pop_inner", "_hulk", "_throw_frags"],
	"fx/fx_death_beats.gd": ["_wisp", "debris", "_ram", "_tether", "corkscrew", "_mini_pop", "_afterlife", "roll_end"],
	"fx/layers/core.gd": ["hit_body", "death_body"],
	"fx/layers/impact.gd": ["ordnance_smoke"],
	"fx/layers/debris.gd": ["death_cloud", "dress_plate", "death_fragment", "shed"],
	"fx/fx_damage_plume.gd": ["set_gas", "puff", "build"],
	"render/board.gd": ["_fallback_hulk"],
	"world/blocker_visuals.gd": ["hulk_fallback", "_generic_wreck_material"],
}
var failures := 0

class EngineErrors extends Logger:
	var n := 0
	func _log_error(_function: String, _file: String, _line: int, _code: String, _rationale: String, _editor_notify: bool, error_type: int, _script_backtraces: Array) -> void:
		if error_type != Logger.ERROR_TYPE_WARNING: n += 1


func _init() -> void:
	GUARD.arm(self, "shared_death_sources_check")
	_run.call_deferred()


func _check(ok: bool, name: String) -> void:
	if ok: return
	failures += 1
	printerr("FAIL: " + name)


func _colour_guard() -> void:
	var literal := RegEx.create_from_string("Color\\s*[(]\\s*(?:[.0-9]|[\\\"'])|Color\\.(?:from_string|html)\\s*[(]")
	_check(literal.search("var heat := Color(0.19, 0.5, 0.7)") != null, "guard catches RGB literals")
	_check(literal.search('var gas := Color("#abcdef")') != null, "guard catches hex literals")
	for file: String in WATCH:
		var source := FileAccess.get_file_as_string("res://" + file)
		for method: String in WATCH[file]:
			var first := source.find("func %s(" % method)
			_check(first >= 0, "%s has the guarded %s path" % [file, method])
			if first < 0: continue
			var last := source.find("\n\nfunc ", first + 1)
			var next_static := source.find("\n\nstatic func ", first + 1)
			if next_static >= 0: last = next_static if last < 0 else mini(last, next_static)
			var block := source.substr(first, last - first) if last >= 0 else source.substr(first)
			_check(literal.search(block) == null, "%s %s has no private fire, smoke or debris tint" % [file, method])
	var plate := FileAccess.get_file_as_string("res://fx/layers/debris.gd")
	_check(not plate.contains("ALBEDO = mix(vec3("), "plate albedo is always derived from the hull and interior")
	var impact := FileAccess.get_file_as_string("res://fx/layers/impact.gd")
	var smoke_layer := FileAccess.get_file_as_string("res://fx/layers/smoke.gd")
	_check(not ("WASH_GAS" in impact or "NO_SMOKE" in smoke_layer or "AMOUNT" in smoke_layer), "no duplicate smoke tables")
	var world := FileAccess.get_file_as_string("res://world/world_living.gd")
	_check(not "hot_col" in world and "use_faction_paint ? faction_paint.rgb : COLOR.rgb" in world, "prebuilt scatter uses kit vertex paint")


func _run() -> void:
	_colour_guard()
	var fx := FX.new()
	root.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "reduce_flashing": true})
	for faction: String in LOOK.table():
		var row := LOOK.of(faction)
		_check(not row.death.has("fire") and not row.death.has("fire_mid"), faction + " has no private death fire hue")
		var tint := LOOK.core(faction)
		var gas := GAS.gas(faction)
		var amount := LOOK.smoke(faction)
		_check(gas.is_equal_approx(LOOK.scorch(faction)), faction + " gas uses wound scorch")
		var card := GAS.puff(fx, faction, Vector3.ZERO, Vector3.UP, fx.now, 10.0, 1.0, amount)
		_check(is_instance_valid(card) == (amount > 0.0), faction + " smoke obeys the single amount")
		if card != null:
			var mat := card.material_override as ShaderMaterial
			var dims: Vector2 = mat.get_shader_parameter("dimensions")
			_check(is_equal_approx(dims.y, 10.0 * sqrt(amount)), faction + " smoke size uses the shared amount")
			_check(mat.get_shader_parameter("colour_sheath") == Vector3(gas.r, gas.g, gas.b), faction + " smoke tint")
			_check(mat.get_shader_parameter("core_power") == 0.0, faction + " drifting gas carries no flame")
		if faction == "chorus": continue
		CORE.hit_body(fx, null, Vector3.ZERO, Vector3.UP, fx.now, 0.4, 140.0, true, 1.0,
			tint, false, 0.0, null, "", 0.0, Vector3.ZERO, faction)
		var hit := fx.get_children().back() as MeshInstance3D
		CORE.death_body(fx, null, Vector3.ZERO, Vector3.UP, fx.now, "cruiser", true, null, 1.0, 0.40, faction)
		var cruiser := fx.get_children().back() as MeshInstance3D
		CORE.death_body(fx, null, Vector3.ZERO, Vector3.UP, fx.now, "capital", true, null, 1.0, 0.40, faction)
		var capital := fx.get_children().back() as MeshInstance3D
		var hm := hit.material_override as ShaderMaterial
		var dm := cruiser.material_override as ShaderMaterial
		var cm := capital.material_override as ShaderMaterial
		_check(hm.shader == dm.shader and dm.shader == cm.shader, faction + " hit and deaths share CORE_BODY")
		_check(hm.get_shader_parameter("mid_col") == dm.get_shader_parameter("mid_col") and
			dm.get_shader_parameter("mid_col") == Vector3(tint.r, tint.g, tint.b), faction + " shares hit and wound hue")
		_check(dm.get_shader_parameter("min_pixels") > hm.get_shader_parameter("min_pixels") and
			cm.get_shader_parameter("min_pixels") > dm.get_shader_parameter("min_pixels"), faction + " cruiser and capital scale above heavy hit")
		var mode: float = dm.get_shader_parameter("mode")
		_check((mode != CORE.FLAME) == (faction in ["ithar", "deathless", "hegemony"]), faction + " preserves the no-flame modes")
	_check(LOOK.smoke("deathless") == 0.0 and LOOK.smoke("ithar") == 0.0, "Eclipse and Glasswrights keep no smoke")
	# Issue 4579 (DEATH-SMOKE-LAYER-AUDIT): the Meridian faction share stays non-zero so hits and strike-craft puffs
	# are intact, but DEATH.dsmoke gates full non-squadron warship deaths to zero (arc discharge in vacuum).
	var meridian_holder := Node3D.new()
	root.add_child(meridian_holder)
	var meridian_mi := MeshInstance3D.new()
	var meridian_box := BoxMesh.new()
	meridian_box.size = Vector3(20, 4, 6)
	meridian_mi.mesh = meridian_box
	meridian_mi.set_surface_override_material(0, StandardMaterial3D.new())
	meridian_holder.add_child(meridian_mi)
	fx.add_ship("heg_warship_smoke_probe", meridian_holder, {"faction": "meridian", "cls": "Cruiser", "size": 1.0})
	var heg_warship = fx.ship("heg_warship_smoke_probe")
	_check(LOOK.smoke("meridian") > 0.0 and is_equal_approx(DEATH.dsmoke(heg_warship), 0.0),
		"Meridian warship rides the arc-discharge zero gate while LOOK.smoke keeps hits and wing puffs alive")
	fx.remove_ship("heg_warship_smoke_probe")
	meridian_holder.queue_free()
	await process_frame
	var bio := WEAP._response_for("chorus")
	_check(bio.tint == LOOK.ichor("chorus") and bio.mist == LOOK.scorch("chorus"), "Chorus hit uses shared muted ichor and gas")
	_check(GAS.CORE_LIFE == 0.20 and GAS.SH.DAMAGE_PLUME.contains("float t = age;"), "vent heat is one 0.20 second shot")
	await _station_and_throw(fx)
	fx.release()
	fx.queue_free()
	await process_frame
	FX.clear_static()
	await process_frame
	print("SHARED_DEATH_SOURCES " + ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(1 if failures != 0 else 0)


func _station_and_throw(fx: FX) -> void:
	var station := MeshInstance3D.new()
	var box := BoxMesh.new()
	var paint := StandardMaterial3D.new()
	paint.albedo_color = Color(0.22, 0.34, 0.48)
	paint.emission_enabled = true
	var geometry := ArrayMesh.new()
	geometry.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	geometry.surface_set_material(0, paint)
	station.mesh = geometry
	root.add_child(station)
	var sites := FRAGMENTS.station_sites(station, 3)
	_check(sites.size() == 3 and sites[0].finish.tint == paint.albedo_color.srgb_to_linear(), "fragment sampler keeps the station's authored surface")
	var pool := fx.pools["plate"] as FRAGMENTS.Pool
	var before := pool.emitted
	fx.station_fall(station, "hegemony")
	fx.station_fall(station, "hegemony")
	_check(pool.emitted == before + 12, "station falls once and throws shared fragments")
	_check(not (station.get_active_material(0) as BaseMaterial3D).emission_enabled and paint.emission_enabled,
		"severed station lights go dark without touching the source material")
	var errors := EngineErrors.new()
	OS.add_logger(errors)
	station.queue_free()
	await process_frame
	OS.remove_logger(errors)
	_check(errors.n == 0, "a fallen station frees without an engine error (issue 3171 null material)")
