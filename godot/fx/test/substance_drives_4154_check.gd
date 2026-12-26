extends SceneTree
# Issue 4154: what a hit throws off each hull, and how each fleet's drives and thrusters burn.
#   1. six substances, one row a faction, each with its own baked splinter card in that faction's atlas bucket
#   2. fx.motes() throws those cards; nothing in the game calls the straight-line fx.spark() any more
#   3. the effects random stream ends where it did before, so the same battle still plays the same way
#   4. Eclipse throws no thin line threads
#   5. six four-stop drive ramps, hot at the bell and dark at the tip, and each fleet's own burn
#   6. a parked drive keeps a throat glow with a size floor at the battle camera, the Hullbreakers the strongest
#   7. every recoil jet leaves through the one shared thruster emitter

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const SUBSTANCE := preload("res://fx/fx_substance.gd")
const COMBAT_VFX := preload("res://fx/fx_combat_vfx.gd")
const ATLAS_STOCK := preload("res://fx/fx_atlas_stock.gd")
const THRUST := preload("res://fx/thrust_profile.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const BEATS := preload("res://fx/fx_death_beats.gd")
const SH := preload("res://fx/fx_shaders.gd")
const FACTIONS := ["sunward", "hullbreakers", "meridian", "glasswrights", "eclipse", "chorus"]
const SUBSTANCES := {"sunward": "forged_iron", "hullbreakers": "scrap", "meridian": "machined_steel",
	"glasswrights": "crystal", "eclipse": "obsidian", "chorus": "tissue"}
const ROW_KEYS := ["response", "motes", "kinetic_core", "molten_fire", "takes_slag", "dry_muzzle", "glass", "contact_card", "exit_jet"]
# What each ship event took from the effects stream when it threw streaks (counted on main at 9975f4d61).
const SHIP_DRAWS := {"_gen_crackle": 10, "_stern_sparks": 15}
# What a slug's exit wound took on main at the low setting: the jet's one draw, or none on metal. Higher settings: one.
const LOW_EXIT_DRAWS := {"sunward": 0, "hullbreakers": 0, "meridian": 0, "glasswrights": 1, "eclipse": 1, "chorus": 1}

var checks := 0
var failures := 0


func _init() -> void:
	GUARD.arm(self, "substance_drives_4154_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: " + what)


func _run() -> void:
	_rows()
	_no_old_paths()
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "unit": 1.0, "shake": 0.0, "seed": 4154})
	fx.now = 3.0
	for faction: String in FACTIONS:
		var s = _ship(world, fx, faction)
		_motes(fx, faction)
		_hits(fx, s)
		_drive(fx, s)
		_recoil(fx, s)
		_ship_events(fx, s)
		_gauss_exit_draws(fx, s)
	_parked_floor()
	fx.release()
	world.free()
	FX.clear_static()
	print("SUBSTANCE_DRIVES_4154 %s: %d checks, %d failures" % ["PASS" if failures == 0 else "FAIL", checks, failures])
	quit(0 if failures == 0 else 1)


func _ship(world: Node3D, fx: FX, faction: String):
	var body := Node3D.new()
	world.add_child(body)
	var hull := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(12, 3, 4)
	hull.mesh = box
	body.add_child(hull)
	var core := Marker3D.new()
	core.name = "hp_core"
	body.add_child(core)
	fx.add_ship(faction, body, {"cls": "Cruiser", "faction": faction, "size": 1.0, "meshes": [hull], "cut_on_arrival": false})
	return fx.ship(faction)


func _rows() -> void:
	var seen := SUBSTANCE.factions()
	_check(seen.size() == 6, "six substances (%s)" % str(seen))
	for faction: String in FACTIONS:
		var row := SUBSTANCE.of(faction)
		_check(row["id"] == SUBSTANCES[faction] and row["faction"] == faction, "%s is made of %s" % [faction, SUBSTANCES[faction]])
		for key in ROW_KEYS:
			_check(row.has(key), "%s names its %s" % [row["id"], key])
		var contact := str(row["contact_card"])
		_check(not contact.contains("threads"), "%s throws no baked line threads on contact" % row["id"])
		var card := SUBSTANCE.card(faction)
		if faction == "sunward":
			_check(card.is_empty(), "forged iron keeps the approved droplet pilot")
			continue
		_check(COMBAT_VFX.SPECS.has(card) and COMBAT_VFX.has_asset(card), "%s has its baked card %s" % [row["id"], card])
		var warmed := COMBAT_VFX.warm_paths_for(null, [faction])
		for channel in ["color", "flow", "thickness"]:
			var path := COMBAT_VFX.atlas_path(card, channel)
			_check(ResourceLoader.exists(path, "Texture2D") and warmed.get(path) == faction,
				"%s loads with the %s fleet, not for everyone" % [path.get_file(), faction])
			var tex := load(path) as Texture2D
			_check(tex != null and tex.get_size() == Vector2(1024, 1024), path.get_file() + " is a 1024 atlas")
	var ids := {}
	for faction: String in FACTIONS:
		ids[SUBSTANCE.card(faction)] = true
	_check(ids.size() == 6, "no two fleets share a splinter card")


# The streak emitter stays only for the idle drive grit and the old warp and Nova kinds in fx.gd itself.
func _no_old_paths() -> void:
	var old := RegEx.create_from_string("\\bfx\\.spark\\s*\\(|_metal_hit|_metal_motes|IMPACT_RESPONSE|NO_FLAME|use_unified_rcs")
	for folder in ["res://fx", "res://fx/layers", "res://render", "res://scenes/battle"]:
		for file in DirAccess.get_files_at(folder):
			if file.get_extension() != "gd":
				continue
			var lines := FileAccess.get_file_as_string(folder.path_join(file)).split("\n")
			for i in lines.size():
				_check_line(old, folder.path_join(file), i, lines[i].get_slice("#", 0))
	_check(not str(BEATS.THREAD_KIND["eclipse"]).contains("threads"), "an Eclipse death throws no line threads")


func _check_line(old: RegEx, path: String, i: int, line: String) -> void:
	if old.search(line) != null:
		_check(false, "%s:%d still uses a retired path: %s" % [path, i + 1, line.strip_edges()])


func _live(fx: FX, card: String) -> int:
	var n := 0
	for child in fx.get_children():
		if card.is_empty():
			n += int(child.has_meta("metal_hit_ejecta") and child.get_meta("metal_hit_ejecta") == "droplets" and child.visible)
		else:
			n += int(child.has_meta("combat_vfx_asset") and child.get_meta("combat_vfx_asset") == card and child.visible)
	return n


func _streaks(fx: FX) -> int:
	return fx.pools["stk"].emitted + fx.pools["lsp"].emitted if fx.pools.has("lsp") else fx.pools["stk"].emitted


func _motes(fx: FX, faction: String) -> void:
	var card := SUBSTANCE.card(faction)
	var before := _live(fx, card)
	var streaks := _streaks(fx)
	var state: int = fx.rng.state
	_check(fx.motes(Vector3(0, 4, 0), Vector3.UP, fx.now, faction, 2.0, 0.6), faction + " motes are drawn")
	fx._run_later()
	_check(_live(fx, card) == before + 1, faction + " motes are one authored card")
	_check(fx.rng.state == state and _streaks(fx) == streaks, faction + " motes take no random draw and throw no streak")
	_check(fx.motes(Vector3(INF, 0, 0), Vector3.UP, fx.now, faction, 2.0, 0.6) and _live(fx, card) == before + 1,
		faction + " motes skip a bad point quietly")


func _hits(fx: FX, s) -> void:
	var faction: String = s.faction
	var card := SUBSTANCE.card(faction)
	fx.dstate["impact_layer_log"] = []
	for look in ["macro", "gauss", "las", "plasma", "lance"]:
		var streaks := _streaks(fx)
		var before := _live(fx, card)
		WEAP._impact(fx, look, 3, s, {"p": Vector3(0, 1.5, 0), "n": Vector3.UP}, fx.now, Color(0.6, 0.7, 1.0),
			Vector3(0.6, -0.8, 0.0), {"hull": 12.0}, 1.0, 0.3)
		fx.step(0.02)
		fx.step(0.1)
		if not (look == "lance" and faction == "chorus"):   # a beam cooks flesh: steam and ichor, no pieces
			_check(_live(fx, card) > before, "%s on %s throws %s" % [look, faction, SUBSTANCES[faction]])
		_check(_streaks(fx) == streaks, "%s on %s draws no straight line sparks" % [look, faction])
		for i in 12:
			fx.step(0.1)
	for row: Array in fx.dstate["impact_layer_log"]:
		_check(not str(row[0]).contains("threads"), "%s hit draws %s, not line threads" % [faction, row[0]])
	for child in fx.get_children():
		if faction == "eclipse" and child is MeshInstance3D:
			_check(not String(child.name).contains("lw_impact_threads"), "an Eclipse hit leaves no thread card (%s)" % child.name)


func _drive(fx: FX, s) -> void:
	var faction: String = s.faction
	var stops: Array = THRUST.DRIVE_RAMP[faction]["stops"]
	_check(stops.size() == 4, faction + " drive ramp has four stops")
	for i in range(1, stops.size()):
		var hot: Color = stops[i - 1][0]
		var cool: Color = stops[i][0]
		_check(stops[i][1] > stops[i - 1][1] and cool.get_luminance() < hot.get_luminance(), "%s cools from stop %d to %d" % [faction, i, i + 1])
		if faction == "eclipse":
			_check(cool.b > cool.r and cool.r > cool.g, "the Eclipse burn is violet at stop %d (R372)" % (i + 1))
	var mat: ShaderMaterial = s._eng_rib_mat
	_check(mat.shader.code.contains("uniform vec4 plume_ramp[4]") and mat.get_shader_parameter("plume_ramp") == THRUST.drive_stops(faction),
		faction + " live drive carries its ramp")
	var path := THRUST.drive_fields(faction)
	var fields := mat.get_shader_parameter("plume_fields") as Texture2D
	_check(ResourceLoader.exists(path, "Texture2D") and fields != null and fields.resource_path == path, faction + " live drive burns " + path.get_file())
	_check(path.contains(faction) == (faction in THRUST.OWN_FIELDS), faction + " burns its own flame only if it has no metal bell")
	var burst := THRUST.rcs_fields(faction)
	if not burst.is_empty():
		var warm := THRUST.warm_paths_for([faction])
		_check(ResourceLoader.exists(burst, "Texture2D") and warm == {path: faction, burst: faction},
			faction + " drive and thruster atlases load with its fleet")
		_check((load(burst) as Texture2D).get_size() == Vector2(2048, 2048), burst.get_file() + " is a 2048 atlas")
	# parked: a lit throat with a floor, and nothing outside the bell
	fx.set_engine(faction, 0.3)
	for i in 30:
		fx.step(0.05)
	var throat: ShaderMaterial = s._eng_mat
	_check(throat.get_shader_parameter("throat_parked") == THRUST.throat_palette(faction)["parked_far"]
		and is_zero_approx(throat.get_shader_parameter("throat_burn")) and throat.get_shader_parameter("gate") > 0.35
		and is_zero_approx(mat.get_shader_parameter("gate")), faction + " parks with a lit throat and no plume")


func _parked_floor() -> void:
	var hull: Vector2 = THRUST.throat_palette("hullbreakers")["parked_far"]
	for faction: String in FACTIONS:
		var own: Vector2 = THRUST.throat_palette(faction)["parked_far"]
		_check(own.x >= 6.0 and own.y > 1.0, faction + " parked throat has a size and light floor (%s)" % str(own))
		if faction != "hullbreakers":
			_check(hull.x > own.x and hull.y > own.y, "the Hullbreakers' sooty throat gets more help than " + faction)
	_check(SH.SPRITE.contains("mix(throat_parked.x, 2.0, throat_burn)") and SH.SPRITE.contains("boost = mix(boost, throat_parked.y, throat_far)")
		and SH.SPRITE.contains("c += ax * (size * 0.40 * throat_far)"),
		"the throat floor fades out as the drive lights")


func _recoil(fx: FX, s) -> void:
	var sprites: int = fx.pools["spr"].emitted + fx.pools["smk"].emitted + fx.pools["rng"].emitted
	var before: int = s.recoil_rcs_count
	s._rcs_next = 0.0
	s._rv = Vector3(0.07, 0.0, 0.0)
	s._rcs(fx)
	var fired: int = s.recoil_rcs_count - before
	_check(fired == (0 if s.faction == "chorus" else 2) and fx.pools["spr"].emitted + fx.pools["smk"].emitted + fx.pools["rng"].emitted == sprites,
		"%s recoil leaves through the shared emitter, no sprite or ring (%d)" % [s.faction, fired])
	s._rv = Vector3.ZERO


func _ship_events(fx: FX, s) -> void:
	if s.faction == "chorus":
		return   # flesh coughs spores here, never pieces
	s.dead_nozzles = [0]
	for event: String in SHIP_DRAWS:
		var streaks := _streaks(fx)
		fx.rng.seed = 4154
		s.call(event, fx)
		var after: int = fx.rng.state
		fx.rng.seed = 4154
		for i in SHIP_DRAWS[event]:
			fx.rng.randf()
		_check(fx.rng.state == after and _streaks(fx) == streaks, "%s %s keeps its %d random draws and throws no streak" % [s.faction, event, SHIP_DRAWS[event]])
	s.dead_nozzles = []


# The exit wound starts 0.05 s after the hit, outside contact()'s saved random state, so its draws reach the stream. Step
# at frame pace: one long step would run it inside the hit and hide a lost draw.
func _gauss_exit_draws(fx: FX, s) -> void:
	var kept: String = fx.quality
	for quality: String in ["low", "high", "max"]:
		fx.quality = quality
		var tg := {"exit": {"p": Vector3(1, -1.5, 0), "n": Vector3.DOWN, "lp": Vector3(1, -1.5, 0), "ln": Vector3.DOWN,
			"surface_frame": Transform3D.IDENTITY}}
		fx.rng.seed = 4154
		var before: int = fx.rng.state
		WEAP.LAYERS.mod("impact")._gauss_exit(fx, WEAP, s, tg, fx.now, 1.0, 1.0, Vector3(0.6, -0.8, 0.0), Color(0.6, 0.4, 1.0), 1.0)
		_check(fx.rng.state == before, "%s gauss exit waits for its own beat at %s" % [s.faction, quality])
		for i in 6:
			fx.step(1.0 / 60.0)
		var after: int = fx.rng.state
		var want: int = LOW_EXIT_DRAWS[s.faction] if quality == "low" else 1
		fx.rng.seed = 4154
		for i in want:
			fx.rng.randf()
		_check(fx.rng.state == after, "%s gauss exit takes %d random draw at %s, as on main" % [s.faction, want, quality])
	fx.quality = kept
