extends SceneTree
# Issue 4533 (OPUS-BURN-5 CF-4): every faction gun keeps its own look. Walks every weapon a faction can fit
# (tables.json FAC_WPOOL) and proves the hit, the wound, the beam and the splinters it draws, so no beam, rail or crystal gun
# can quietly fall back to the orange shell row. Then it proves the skipped draws are burned, so later effects keep their path.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const MISS := preload("res://fx/layers/miss.gd")
const MUZZLE := preload("res://fx/layers/muzzle.gd")
const SH := preload("res://fx/fx_shaders.gd")

const SHELL := [BREACH.S_SHELL]
const PIT := [BREACH.S_FLAK]
const BURN := [BREACH.S_BURN]
const PLASMA := [BREACH.S_PLASMA]
const BLAST := [BREACH.S_BLAST]
const ACID := [BREACH.S_ACID]
const NULL_CUT := BREACH.S_NLANCE

# "faction/weapon": [look, hit row (the hit log's family), wound marks on a Sunward hull, impact core card]
const ROUTES := {
	"sunward/autocannon": ["las", "energy", BURN, "energy"], "sunward/battery": ["macro", "shell", SHELL, "kinetic"],
	"sunward/flak": ["flak", "flak", PIT, "kinetic"], "sunward/hbattery": ["macro", "shell", SHELL, "kinetic"],
	"sunward/lance": ["lance", "lance", BURN, "energy"], "sunward/torp": ["torp", "torp", BLAST, ""],
	"sunward/turret": ["las", "energy", BURN, "energy"],
	"hullbreakers/autocannon": ["auto", "shell", PIT, "kinetic"], "hullbreakers/flak": ["flak", "flak", PIT, "kinetic"],
	"hullbreakers/htorp": ["rockets", "torp", SHELL, ""], "hullbreakers/scatter": ["scatter", "shell", PIT, "kinetic"],
	"hullbreakers/torp": ["rockets", "torp", SHELL, ""], "hullbreakers/turret": ["junk", "shell", PIT, "kinetic"],
	"meridian/flak": ["pflak", "energy", PIT, "energy"], "meridian/hturbo": ["plasma", "energy", PLASMA, "energy"],
	"meridian/ion": ["ion", "lance", [BREACH.S_ION], "energy"],
	"meridian/laser": ["plasma_cannon", "energy", PLASMA, "energy"], "meridian/torp": ["torp", "torp", BLAST, ""],
	"meridian/turbo": ["plasma", "energy", PLASMA, "energy"],
	"glasswrights/flak": ["mflak", "energy", PIT, "energy"], "glasswrights/pulsar": ["pulsar", "lance", BURN, "energy"],
	"glasswrights/shard": ["prism", "energy", [BREACH.S_PRISM], "energy"],
	"glasswrights/startorp": ["star", "torp", [BREACH.S_STAR], ""],
	"glasswrights/turret": ["needle", "lance", BURN, "energy"],
	"eclipse/doom": ["doom", "lance", [NULL_CUT], "energy"], "eclipse/flak": ["gflak", "energy", PIT, "energy"],
	"eclipse/gauss": ["gauss", "shell", [BREACH.S_GAUSS_IN, BREACH.S_GAUSS_OUT], "kinetic"],
	"eclipse/gsentry": ["gsentry", "energy", PIT, "energy"],
	"eclipse/nlance": ["nlance", "lance", [NULL_CUT, NULL_CUT, NULL_CUT], "energy"],
	"eclipse/torp": ["torp", "torp", BLAST, ""],
	"chorus/bioplasma": ["spine", "bio", ACID, ""], "chorus/sporeb": ["sporeb", "bio", ACID, ""],
	"chorus/spores": ["spores", "bio", ACID, ""], "chorus/tendril": ["tendril", "bio", ACID, ""],
	"chorus/torp": ["torp", "torp", BLAST, ""]}
# The guns whose light muzzle carries petals from class 2 (heavy muzzles, rails and beams draw their own).
const PETAL_LOOKS := ["las", "plasma", "plasma_cannon", "prism"]
const FACTIONS := ["sunward", "hullbreakers", "meridian", "glasswrights", "eclipse", "chorus"]
const SPLINTERS := {"sunward": "lw_sparks_sunward_heavy_hit", "hullbreakers": "motes_scrap", "meridian": "motes_machined_steel",
	"glasswrights": "motes_crystal", "eclipse": "motes_obsidian", "chorus": "motes_tissue"}
const METAL := ["sunward", "hullbreakers", "meridian"]
const VIOLET := Color(0.62, 0.30, 1.0)

var failures := 0
var checks := 0
var world: Node3D
var fx: FX


func _init() -> void:
	GUARD.arm(self, "weapon_parity_burn5_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL ", message)


func _open(quality: String, calm := false) -> void:
	world = Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.look_at_from_position(Vector3(0, 120, 96), Vector3.ZERO)
	cam.current = true
	fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": quality, "reduce_flashing": calm, "director": false, "seed": 4533})
	fx.dstate["hit_logging"] = true


func _close() -> void:
	fx.release()
	world.free()


func _ship(id: String, faction: String, at: Vector3):
	var body := Node3D.new()
	world.add_child(body)
	body.position = at
	var box := BoxMesh.new()
	box.size = Vector3(16, 4, 5)
	box.subdivide_width = 7
	box.subdivide_depth = 3
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	body.add_child(mi)
	fx.add_ship(id, body, {"faction": faction, "cls": "Cruiser", "size": 0.9, "meshes": [mi], "shielded": false})
	return fx.ship(id)


# What is on screen now: card or gas name to its brightest intensity. A beam tube reports its width instead.
func _see(into: Dictionary) -> void:
	for node: MeshInstance3D in fx.find_children("*", "MeshInstance3D", true, false):
		if not node.visible:
			continue
		if node.has_meta("w2_beam_kind"):
			into["tube"] = maxf(float(into.get("tube", 0.0)), float(node.get_meta("w2_sheath_diameter", 0.0)))
			continue
		var key := str(node.get_meta("combat_vfx_asset", node.get_meta("pic_key", "")))
		if key.is_empty() and String(node.name).begins_with("fx_w2_muzzle_petals"):
			key = "petals"
		var mat := node.material_override as ShaderMaterial
		if not key.is_empty() and mat != null:
			var power = mat.get_shader_parameter("intensity")
			into[key] = maxf(float(into.get(key, 0.0)), float(power) if power != null else 0.0)


func _play(seconds: float, rate := 30.0) -> Dictionary:
	var seen := {}
	for i in ceili(seconds * rate):
		fx.step(1.0 / rate)
		_see(seen)
	return seen


# How many numbers `work` takes from the effects stream.
func _spent(work: Callable) -> int:
	fx.rng.seed = 77
	var count := RandomNumberGenerator.new()
	count.state = fx.rng.state
	work.call()
	var n := 0
	while count.state != fx.rng.state and n < 5000:
		count.randf()
		n += 1
	return n if n < 5000 else -1


func _run() -> void:
	var tables: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json"))["tables"]
	await _every_weapon(tables)
	_flak_streams()
	_corona_arc()
	_bio_weight()
	_muzzles()
	_recoil()
	_bursts()
	FX.clear_static()
	print("weapon_parity_burn5_check: %s (%d checks)" % ["PASS" if failures == 0 else "FAIL (%d)" % failures, checks])
	quit(0 if failures == 0 else 1)


# One hit from every weapon in every faction's pool, on the same Sunward hull.
func _every_weapon(tables: Dictionary) -> void:
	var walked := {}
	var tubes := {}
	for faction: String in tables["FAC_WPOOL"]:
		for wid: String in tables["FAC_WPOOL"][faction]:
			var key := "%s/%s" % [faction, wid]
			walked[key] = true
			_check(ROUTES.has(key), "%s is in the pool with no expected look here. Add its row" % key)
			if not ROUTES.has(key):
				continue
			var row: Array = ROUTES[key]
			var kind: String = tables["W"][wid]["k"]
			var look := WEAP.look_of(kind, wid, faction)
			var w := WEAP.recipe_class(wid, look, WEAP.weapon_force(wid))
			_check(look == row[0], "%s fires the %s look (want %s)" % [key, look, row[0]])
			_open("high")
			_ship("A", faction, Vector3(-40, 0, 0))
			var target = _ship("T", "sunward", Vector3.ZERO)
			fx.volley("A", kind, "T", {"weapon_id": wid, "shots": [true],
				"hits": [{"hull": 8, "shield": 0, "section": "mid", "crit": false}]})
			var lights: int = fx._lev.size()
			var seen := _play(2.4, 24.0)
			var families := {}
			for note: Dictionary in fx.dstate.get("hit_log", []):
				if note["what"] in ["flash", "gas"]:
					families[note["fam"]] = true
			_check(families.keys() == [row[1]], "%s hits through the %s row (want %s)" % [key, families.keys(), row[1]])
			var marks: Array = target._marks.map(func(mark): return mark.style)
			_check(marks == row[2], "%s leaves wound marks %s (want %s)" % [key, marks, row[2]])
			for core: String in ["kinetic", "energy"]:
				_check(seen.has("wpn_impact_%s_core" % core) == (row[3] == core), "%s %s core: drawn %s (want %s)" % [key, core,
					seen.has("wpn_impact_%s_core" % core), row[3] == core])
			if look in PETAL_LOOKS:
				_check(seen.has("petals") == (w >= 2), "%s class %d muzzle petals: %s" % [key, w, seen.has("petals")])
			elif WEAP.family_of(look) == "flak" or look == "spores":
				_check(not seen.has("petals"), "%s is point defence and carries no muzzle petals" % key)
			if look == "flak":
				_check(lights == 1, "%s books one muzzle light a burst (got %d)" % [key, lights])
			if row[1] == "bio":
				_check(seen.has("motes_tissue"), "%s throws a wet card at the contact" % key)
				_check(not seen.has("wgas|lw_impact_embers"), "%s throws no molten embers (R398)" % key)
			if seen.has("tube"):
				tubes[look] = seen["tube"]
			_close()
			await process_frame
	for key: String in ROUTES:
		_check(walked.has(key), "%s is still in the weapon pool" % key)
	for look: String in ["lance", "ion", "pulsar", "nlance", "needle"]:
		_check(float(tubes.get("doom", 0.0)) > float(tubes.get(look, INF)) * 1.05, "the Corona Arc body (%.3f) is wider than the %s (%.3f)" % [
			tubes.get("doom", 0.0), look, tubes.get(look, INF)])


# The picket laser and the null shredder left the shell row. Metal flak still uses it, so it says what they must still spend.
func _flak_streams() -> void:
	for quality: String in ["low", "high", "max"]:
		_open(quality)
		var hit := {"hull": 8, "shield": 0, "section": "mid", "crit": false}
		for faction: String in FACTIONS:
			var target = _ship("T_" + faction, faction, Vector3.ZERO)
			for w: int in [1, 2, 3]:
				for gk: float in [0.75, 1.0, 1.4]:
					var spend := func(look: String) -> int:
						return _spent(func() -> void: WEAP._impact_at(fx, look, w, target, {"p": Vector3(-8, 0.5, 0), "n": Vector3.LEFT,
							"lp": Vector3(-8, 0.5, 0), "ln": Vector3.LEFT, "gk": gk}, fx.now, VIOLET, Vector3.RIGHT, hit, 1.0, 0.0, false, null))
					var shell: int = spend.call("flak")
					for look: String in ["pflak", "gflak"]:
						var clean: int = spend.call(look)
						_check(clean == shell and shell > 0, "%s %s class %d gk %.2f on %s takes %d draws (the shell row takes %d)" % [
							quality, look, w, gk, faction, clean, shell])
		var shooter = _ship("A", "meridian", Vector3(-40, 0, 0))
		var burst := func(look: String, contact: bool) -> int:
			var rhythm := RandomNumberGenerator.new()
			rhythm.seed = 5
			return _spent(func() -> void: WEAP._flak(fx, look, Vector3(-32, 0, 0), Vector3.RIGHT, Vector3.ZERO, fx.now, VIOLET, 1.0, 1.0,
				rhythm, 1.0, shooter, contact, 0.0, 1, Vector3.UP))
		# Spore flak keeps the old flash, puff and seven sparks' draws over the same four rounds.
		var old_end: int = burst.call("spores", false) - burst.call("spores", true)
		for look: String in ["pflak", "gflak"]:
			var clean_end: int = burst.call(look, false) - burst.call(look, true)
			_check(clean_end == old_end and old_end > 0, "%s %s miss ends take %d draws (want %d)" % [quality, look, clean_end, old_end])
		_close()
	# What a miss draws in empty space.
	for look: String in ["mflak", "gsentry", "pflak", "gflak", "flak"]:
		_open("high")
		WEAP._flak(fx, look, Vector3(-32, 0, 0), Vector3.RIGHT, Vector3.ZERO, fx.now, VIOLET, 1.0, 1.0, RandomNumberGenerator.new(), 1.0,
			_ship("A", "eclipse", Vector3(-40, 0, 0)), false, 0.0, 1, Vector3.UP)
		_check(fx._lev.size() == 2, "%s miss books one muzzle and one airburst light" % look)
		var seen := _play(1.0)
		_check(seen.has("wgas|lw_impact_glints") and not seen.has("wburst|cool"), "%s cracks without gas" % look)
		_close()


func _corona_arc() -> void:
	_open("high")
	var was := OS.get_environment("VS_WOUNDS_V2")
	for v2: String in ["1", "0"]:
		OS.set_environment("VS_WOUNDS_V2", v2)
		for faction: String in FACTIONS:
			var hull = (fx.ship(faction) if fx.ship(faction) != null else _ship(faction, faction, Vector3.ZERO)).hull
			var styles := {}
			var length := {}
			for look: String in ["doom", "ion", "nlance"]:
				var marks: Array = BREACH.marks_for(hull, look, 3, Vector3(0, 2, 0), Vector3.UP, Vector3.RIGHT, 0.4, faction)
				styles[look] = marks.map(func(mark): return mark.style)
				length[look] = marks.map(func(mark): return mark.hl).max()
			_check(styles["doom"] == [NULL_CUT], "V2=%s: the Corona Arc cuts one violet trench in %s (got %s)" % [v2, faction, styles["doom"]])
			_check(length["doom"] > length["nlance"] * 1.2, "V2=%s: that trench is longer than the null lance's cuts on %s (%.2f, %.2f)" % [
				v2, faction, length["doom"], length["nlance"]])
			_check(styles["ion"] == [BREACH.S_ION], "V2=%s: the ion beam keeps its blue fern on %s (got %s)" % [v2, faction, styles["ion"]])
	if was.is_empty():
		OS.unset_environment("VS_WOUNDS_V2")
	else:
		OS.set_environment("VS_WOUNDS_V2", was)
	for faction: String in FACTIONS:
		var target = fx.ship(faction)
		var own: Color = target.fac.damage_glow
		var want: Color = own if faction == "eclipse" else VIOLET
		for look: String in ["doom", "nlance"]:
			_check(WEAP._penetration_tint(target, look, VIOLET) == want, "%s vents in its own violet on %s" % [look, faction])
		if faction != "eclipse":
			_check(WEAP._penetration_tint(target, "ion", VIOLET) == SH.ION_DAMAGE, "ion still vents blue on %s" % faction)
	_close()


# A heavier Chorus gun lands a bigger splat, and it is never orange.
func _bio_weight() -> void:
	for faction: String in ["sunward", "glasswrights", "eclipse"]:
		var last_px := 0.0
		var last_light := 0.0
		for w: int in [1, 2, 3]:
			_open("high")
			var target = _ship("T", faction, Vector3.ZERO)
			var tg := {"p": Vector3(-8, 0.5, 0), "n": Vector3.LEFT, "gk": 1.0, "tk": 1.0}
			WEAP._bio_splat(fx, "spine", w, target, tg, fx.now, 1.0)
			var peak: float = fx._lev.back()[3]
			fx.step(1.0 / 60.0)
			var px := 0.0
			for node: MeshInstance3D in fx.find_children("*", "MeshInstance3D", true, false):
				var mat := node.material_override as ShaderMaterial
				if node.visible and mat != null and str(node.get_meta("pic_key", "")) == "wburst|flash":
					px = maxf(px, float(mat.get_shader_parameter("min_pixels")))
				if node.visible and mat != null and str(node.get_meta("combat_vfx_asset", "")) == "motes_tissue":
					var tint: Vector3 = mat.get_shader_parameter("tint")
					var acid: Color = target.acid_colour()
					_check(tint.is_equal_approx(Vector3(acid.r, acid.g, acid.b)), "the wet card on %s is the acid's colour, got %s" % [faction, tint])
			_check(is_equal_approx(px, WEAP.ladder_px("spine", w, tg)), "class %d splat flash on %s is %.1f px (want the ladder's %.1f)" % [
				w, faction, px, WEAP.ladder_px("spine", w, tg)])
			_check(px > last_px and peak > last_light, "class %d splat on %s outweighs class %d (%.1f px, light %.1f)" % [w, faction, w - 1, px, peak])
			last_px = px
			last_light = peak
			_close()


func _muzzles() -> void:
	for calm: bool in [false, true]:
		for w: int in [1, 2, 3]:
			for profile: int in [WEAP.MUZZLE_ENERGY, WEAP.MUZZLE_CRYSTAL, WEAP.MUZZLE_BALLISTIC, WEAP.MUZZLE_BIO]:
				_open("high", calm)
				MUZZLE.light_muzzle(fx, Vector3.ZERO, Vector3.RIGHT, fx.now, VIOLET, 1.0, 12.0, profile, null, w, Vector3.UP)
				var want: bool = w >= 2 and not calm and profile in [WEAP.MUZZLE_ENERGY, WEAP.MUZZLE_CRYSTAL]
				_check(_play(0.1).has("petals") == want, "light muzzle profile %d class %d calm %s: petals %s" % [profile, w, calm, want])
				_close()
	# Reduce Flashing softens both Eclipse charge effects.
	for effect: String in ["wgas|lw_muzzle_gather_lance", "wgas|lw_muzzle_coil_gauss"]:
		var power := {}
		for calm: bool in [false, true]:
			_open("high", calm)
			if effect.ends_with("coil_gauss"):
				MUZZLE.gauss(fx, Vector3.ZERO, Vector3.RIGHT, fx.now + 0.4, 0.4, VIOLET, 1.0, 1.0, false, Vector3.UP)
			else:
				MUZZLE.doom_charge(fx, Vector3.ZERO, Vector3.RIGHT, Vector3.UP, fx.now + 0.35, 0.35, VIOLET, 1.0, 3)
			power[calm] = float(_play(0.12).get(effect, 0.0))
			_close()
		_check(power[true] > 0.0 and power[true] < power[false] * 0.95, "%s is softer under Reduce Flashing (%.2f, normally %.2f)" % [
			effect, power[true], power[false]])


func _recoil() -> void:
	for look: String in ["macro", "gauss", "junk", "plasma", "spine", "torp", "rockets", "star"]:
		_check(float(WEAP.SHOOTER_RECOIL.get(look, 0.0)) > 0.0 and WEAP.REACT_IMPULSE.has(look), "%s kicks its own ship" % look)
	for look: String in ["las", "lance", "doom", "prism", "flak", "pflak"]:
		_check(not WEAP.SHOOTER_RECOIL.has(look), "%s has no shell kick" % look)


# Missed torpedoes and area blasts: the core and the splinters come from what the shooter is made of, over one shared stream.
func _bursts() -> void:
	for quality: String in ["low", "high"]:
		_open(quality)
		for event: String in ["torp", "rockets", "e_spread", "chain_boom", "ram_splash"]:
			var first := -1
			for faction: String in FACTIONS:
				var what := "%s %s by %s" % [quality, event, faction]
				var draws := _spent(func() -> void:
					if event in ["torp", "rockets"]:
						MISS._detonate_ordnance(fx, WEAP, event, faction, Vector3(0, 3, 0), fx.now, VIOLET, Vector3.RIGHT, 1.0, true)
					else:
						WEAP.aoe_blast(fx, Vector3.ZERO, [Vector3(14, 0, 0), Vector3(0, 0, 9)], event, faction))
				first = draws if first < 0 else first
				_check(draws == first and draws > 0, "%s takes %d draws (the first faction took %d)" % [what, draws, first])
				var seen := _play(0.30, 60.0)
				var metal := faction in METAL
				_check(not seen.has("wpn_impact_%s_core" % ("energy" if metal else "kinetic")), "%s never draws the other core" % what)
				if quality == "high":   # Low draws no core card
					_check(seen.has("wpn_impact_%s_core" % ("kinetic" if metal else "energy")), "%s draws its own core" % what)
				_check(not seen.keys().any(func(card: String) -> bool: return "impact_threads" in card), "%s draws no orange threads" % what)
				if quality == "high" and event != "chain_boom" and not (event == "e_spread" and faction == "glasswrights"):
					_check(seen.has(SPLINTERS[faction]), "%s throws its own %s" % [what, SPLINTERS[faction]])
				if quality == "high" and event == "chain_boom":
					_check(seen.has("heavy_hit_breach_plume") == metal and seen.has("wgas|lw_impact_embers") == metal,
						"%s smokes and sheds embers only if it is burning metal" % what)
				_play(2.0, 10.0)   # clear the board for the next one
		fx.rng.seed = 77
		MISS._detonate_ordnance(fx, WEAP, "star", "glasswrights", Vector3(0, 3, 0), fx.now, VIOLET, Vector3.RIGHT, 1.0, true)
		var star := _play(0.30, 60.0)
		_check(not star.has("wpn_impact_kinetic_core") and star.has("wgas|lw_impact_fracture_star"), "%s star keeps its glass fracture" % quality)
		_close()
