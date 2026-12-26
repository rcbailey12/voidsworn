extends SceneTree
# godot --headless --path godot --script res://fx/test/special_hits_burn5_check.gd
# Issue 4556 (OPUS-BURN-5 CF-1a, Refs 4366): the hits no gun of the volley fires, on the events the rules really send.
# 1. The nine special sources (spinal cannon, reactor blast, Pyre of Stars, ram shockwave, counter-fire, electrical short,
#    burning torpedo spread, station guns, corona splash) each take an authored look, a weight, a shove and a wound. Before
#    this fix the name in fx_look was taken for a look, so seven landed as a light shell with no wound, the station's guns as
#    a light shell with a small one, and the corona splash as a gauss punch.
# 2. A station's volley sends one authored round from the station to every ship it hits, and draws no code shape.
# 3. A crit's longer stop comes at the contact, a ram has its own row, and an area blast nudges the camera without a stop.

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const FX := preload("res://fx/fx.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const DEATH := preload("res://fx/fx_death.gd")
const SUBSTANCE := preload("res://fx/fx_substance.gd")
const WW := preload("res://fx/weapon_weight.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const DT := 1.0 / 60.0
const FACTIONS := ["sunward", "hullbreakers", "meridian", "glasswrights", "eclipse", "chorus"]

# what the rules call it: [look, weight class, force, hit row, wound style]
const SPECIALS := {
	"nova": ["torp", 3, 17.0, "torp", BREACH.S_BLAST], "chain_boom": ["torp", 3, 17.0, "torp", BREACH.S_BLAST],
	"pyre_nova": ["torp", 3, 17.0, "torp", BREACH.S_BLAST], "ram_splash": ["ram", 3, 17.0, "torp", BREACH.S_RAM],
	"riposte": ["macro", 2, 10.0, "shell", BREACH.S_SHELL], "arc_short": ["ion", 2, 12.0, "lance", BREACH.S_ION],
	"hellfire": ["torp", 3, 48.0, "torp", BREACH.S_BLAST], "battery": ["macro", 3, 15.0, "shell", BREACH.S_SHELL],
	"gauss": ["doom", 3, 46.0, "lance", BREACH.S_NLANCE]}
const ENERGY := ["arc_short", "gauss"]   # an ion or corona hit rings the hull and never shoves it
const BLAST_KINDS := ["e_spread", "chain_boom", "pyre_nova", "ram_splash", "ionpulse", "arcs_warm", "station_fire"]

var failures := 0
var checks := 0
var api
var R
var sent := {}      # fx_look -> the hit event, as the rules sent it
var blasts := {}    # kind -> the aoe_blast event
var ram_event := {}
var world: Node3D
var fx: RecFX


# The real fx layer, with every stop, punch and shake it is asked for written down.
class RecFX extends "res://fx/fx.gd":
	var stops: Array = []
	var punches: Array = []
	var shakes: Array = []
	var probe_rng_in_picture := false
	var picture_probes := 0
	func hit_pause(t: float, frames: int) -> void:
		stops.append([t, frames])
		super.hit_pause(t, frames)
	func punch(t: float, amount: float, pos := Vector3.INF) -> void:
		punches.append([t, amount])
		super.punch(t, amount, pos)
	func shake(t: float, amount: float, pos: Vector3) -> void:
		shakes.append([t, amount, pos])
		super.shake(t, amount, pos)
	func picture(key: String, make: Callable, node_name: String) -> MeshInstance3D:
		if probe_rng_in_picture:
			picture_probes += 1
			rng.randf()
		return super.picture(key, make, node_name)


func _init() -> void:
	GUARD.arm(self, "special_hits_burn5_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL ", message)


func _run() -> void:
	api = API.new()
	var err: String = api.load_rules()
	_check(err.is_empty(), "the rules load: " + err)
	if err.is_empty():
		R = api.R
		_real_events()
		_every_source()
		_routing()
		_station()
		_crits()
		_ram()
		_blast_punches()
	FX.clear_static()
	print("special_hits_burn5_check: %s (%d checks)" % ["PASS" if failures == 0 else "FAIL (%d)" % failures, checks])
	quit(0 if failures == 0 else 1)


# ---------------------------------------------------------------- the rules' own events

# A two-sided battle on an empty board. Every ship starts with no shield and a deep hull, so each source reaches plating.
func _battle(fleet: Array, player: String, enemies: Array, enemy: String) -> Array:
	api.new_battle_scenario({"seed": 7, "admiral": "vex", "fac_player": player, "fleet": fleet, "fac": enemy, "enemies": enemies,
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1})
	R.B["terrain"] = {}
	R._tc = {}
	var sides := [[], []]
	for u: Dictionary in R.B["units"]:
		if R.jt(u.get("isSq")):
			u["dead"] = true
			continue
		var side: Array = sides[0 if u["side"] == "player" else 1]
		u["q"] = 5 if u["side"] == "player" else 10
		u["r"] = 5 + 3 * side.size()
		u["facing"] = 0 if u["side"] == "player" else 3
		if u["side"] != "player":
			u["hp"] = 9999.0
			u["maxHp"] = 9999.0
			_shield(u, 0.0)
		side.append(u)
	R.events_on = true
	R.events.clear()
	return sides


func _shield(u: Dictionary, pool: float) -> void:
	u["shp"] = pool
	R.syncShields(u)


func _boon(u: Dictionary, row: Dictionary) -> void:
	var own: Dictionary = (u["fx"] as Dictionary).duplicate()
	own.merge(row, true)
	u["fx"] = own


func _keep(look: String, target: Dictionary) -> void:
	R.flush_deferred()
	for e: Dictionary in R.events:
		if e["t"] == "hit" and str(e["target"]) == str(target["id"]) and str(e.get("fx_look", "")) == look and float(e["hull"]) > 0.0:
			sent[look] = e.duplicate(true)
		elif e["t"] == "aoe_blast":
			blasts[str(e["kind"])] = e.duplicate(true)
		elif e["t"] == "ram":
			ram_event = e.duplicate(true)
	_check(sent.has(look), "the rules send a hit whose look is %s" % look)


func _gun(wid: String, faction: String) -> Dictionary:
	var w: Dictionary = R.mkWeapon(wid, "F", {})
	var own: Dictionary = R.FAC_WTRAIT.get(faction, {})
	if own.has(wid):
		w["trait"] = own[wid]
	w["fired"] = false
	w["cdLeft"] = 0
	w["off"] = 0
	return w


func _real_events() -> void:
	var sides := _battle(["ascendant"], "sunward", ["h_picket"], "meridian")
	sides[0][0]["abCd"] = 0
	R.useAbility(sides[0][0], {"hex": {"q": 10, "r": 5}})
	_keep("nova", sides[1][0])

	for pyre in [false, true]:
		sides = _battle(["penitent"], "sunward", ["h_picket", "h_picket"], "meridian")
		_boon(sides[0][0], {"chainBoom": 20, "pyreNova": 1} if pyre else {"chainBoom": 20})
		sides[1][1]["q"] = 11
		sides[1][1]["r"] = 5
		sides[1][0]["hp"] = 0
		R.killUnit(sides[1][0], sides[0][0])
		_keep("pyre_nova" if pyre else "chain_boom", sides[1][1])

	sides = _battle(["penitent"], "sunward", ["h_picket", "h_picket"], "meridian")
	_boon(sides[0][0], {"ramSplash": 0.25})
	sides[0][0]["mp"] = 4
	sides[0][0]["turnsLeft"] = 2
	sides[1][0]["q"] = 8
	sides[1][1]["q"] = 9
	sides[1][1]["r"] = 5
	R.ramUnit(sides[0][0])
	_keep("ram_splash", sides[1][1])

	sides = _battle(["penitent"], "sunward", ["h_picket"], "meridian")
	var braced: Dictionary = sides[0][0]
	var shooter: Dictionary = sides[1][0]
	shooter["q"] = 7
	braced["braced"] = true
	_boon(braced, {"riposte": 18})
	_land(shooter, _gun("battery", "meridian"), braced, 1)
	_keep("riposte", shooter)

	sides = _battle(["penitent"], "sunward", ["h_picket"], "meridian")
	_boon(sides[0][0], {"arcShort": 14})
	_shield(sides[1][0], 2.0)
	sides[0][0]["aim"] = 200
	sides[1][0]["ev"] = 0
	_land(sides[0][0], _gun("battery", "sunward"), sides[1][0], 4)
	_keep("arc_short", sides[1][0])

	# A spread and a corona splash are one more applyHit of the gun on the ship beside the target (rules.gd, Spread Pattern and the arcsWarm skill).
	for row in [["hellfire", "torp", "penitent", "sunward", "e_spread"], ["gauss", "doom", "penitent", "eclipse", "arcs_warm"]]:
		sides = _battle([row[2]], "sunward", ["h_picket"], "meridian")
		sides[0][0]["fac"] = row[3]
		R.applyHit(sides[0][0], _gun(row[1], row[3]), sides[1][0], 21.0, R.shieldQuad(sides[1][0], sides[0][0]))
		_keep(row[0], sides[1][0])

	sides = _battle(["penitent"], "sunward", ["h_picket", "h_picket"], "meridian")
	R.B["obj"] = {"type": "defend", "hex": {"q": 6, "r": 6}}
	sides[1][1]["q"] = 9
	sides[1][1]["r"] = 6
	R.stationFire([])
	_keep("battery", sides[1][0])
	_check(blasts.has("station_fire") and (blasts["station_fire"]["targets"] as Array).size() == 2, "a station fires on two ships")
	_check(blasts.keys().all(func(kind): return kind in BLAST_KINDS), "every area blast the rules sent here has its row (%s)" % str(blasts.keys()))
	_check(not ram_event.is_empty() and blasts.has("chain_boom") and blasts.has("pyre_nova") and blasts.has("ram_splash"),
		"the rules send the ram and the blast of each shockwave (%s)" % str(blasts.keys()))


func _land(a: Dictionary, w: Dictionary, t: Dictionary, shots: int) -> void:
	var landed := []
	for i in shots:
		landed.append(true)
	w["shots"] = shots
	a["weapons"] = [w]
	R.events.clear()
	R.landVolley(a, w, t, {"quad": R.shieldQuad(t, a), "shBefore": float(t["shp"]), "shots": landed, "called": null,
		"res": {"shield": 0, "hull": 0, "crits": 0, "hits": 0, "misses": 0, "sys": null}})


# ---------------------------------------------------------------- the fx stage

func _open(quality := "high", motion := false, calm := false) -> void:
	world = Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.look_at_from_position(Vector3(0, 120, 96), Vector3.ZERO)
	cam.current = true
	fx = RecFX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": quality, "reduce_flashing": calm, "director": false, "seed": 4556})
	fx.reduce_motion = motion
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


func _step(seconds: float, dt := DT) -> void:
	var until: float = fx.now + seconds
	while fx.now < until - 0.5 * dt:
		fx.step(dt)


# battle.gd _standalone_hit_impact: the rules' event, plus the firing side's faction and the null-safe numbers.
func _as_battle_sends(e: Dictionary, faction: String) -> Dictionary:
	var hit := e.duplicate()
	hit["fatal"] = false
	hit["hull"] = float(e["hull"]) if e.get("hull") != null else 0.0
	hit["shield"] = float(e["shield"]) if e.get("shield") != null else 0.0
	for key: String in {"crit": false, "armorFraction": 0.0, "shieldFraction": -1.0}:
		if hit.get(key) == null:
			hit[key] = {"crit": false, "armorFraction": 0.0, "shieldFraction": -1.0}[key]
	if not hit.has("faction"):
		hit["faction"] = faction
	return hit


# One standalone hit on a fresh hull: [the hit log's rows, wound styles, how hard the hull shook, the force its pictures take,
# the force a living hull tears by, stops, shakes]
func _strike(e: Dictionary, faction: String) -> Array:
	_open()
	var ship = _ship("T", "sunward", Vector3.ZERO)
	fx.standalone_hit("T", _as_battle_sends(e, faction), Vector3(-60, 0, 0), false)
	var force := WEAP.noted_force(fx)
	var torn := WEAP._struck_force(fx, e)   # what the living-hull branch of _impact_at asks for
	fx.step(DT)
	var shook: float = ship._shud
	_step(0.3, 1.0 / 30.0)
	var rows := {}
	for note: Dictionary in fx.dstate["hit_log"]:
		if note["what"] in ["flash", "gas"]:
			rows[note["fam"]] = true
	var out := [rows.keys(), ship._marks.map(func(mark): return mark.style), shook, force, torn, fx.stops.duplicate(), fx.shakes.duplicate()]
	_close()
	return out


# ---------------------------------------------------------------- 1

func _every_source() -> void:
	var plain := _strike({"hull": 14, "shield": 0, "quad": 0}, "sunward")
	_check(plain[0] == ["shell"], "control: a hit with no name stays a light shell (%s)" % str(plain[0]))
	for look: String in SPECIALS:
		if not sent.has(look):
			continue
		var want: Array = SPECIALS[look]
		var faction := "eclipse" if look == "gauss" else "sunward"
		_open("low")
		var target = _ship("T", "sunward", Vector3.ZERO)
		var spec := WEAP._standalone_spec(fx, target, _as_battle_sends(sent[look], faction))
		_close()
		_check(spec["look"] == want[0] and int(spec["w"]) == want[1] and is_equal_approx(float(spec["force"]), want[2]),
			"%s is drawn as %s, class %d, force %.0f (got %s, %d, %.1f)" % [look, want[0], want[1], want[2], spec["look"], spec["w"], spec["force"]])
		_check(int(spec["w"]) == WEAP.weight_class(float(spec["force"])), "%s takes its class from the one weight scale" % look)
		var got := _strike(sent[look], faction)
		_check(got[0] == [want[3]], "%s lands in the %s row (got %s)" % [look, want[3], str(got[0])])
		_check(want[4] in got[1], "%s leaves its own wound, style %d (got %s)" % [look, want[4], str(got[1])])
		_check(is_equal_approx(got[3], want[2]), "%s sizes its pictures by its own force (got %.1f)" % [look, got[3]])
		if look not in ENERGY:
			_check(got[2] > float(plain[2]) * 3.0, "%s shakes the hull harder than a light shell (%.4f against %.4f)" % [look, got[2], plain[2]])
		_check(is_equal_approx(got[4], want[2]), "%s tears a Chorus hull by its own force (got %.1f)" % [look, got[4]])


# The order: the ion family, then the gun, then the source, then a look that is really a look.
func _routing() -> void:
	_open("low")
	var target = _ship("T", "meridian", Vector3.ZERO)
	for row in [
		[{"weapon": "torp", "fx_look": "rockets", "faction": "hullbreakers"}, "rockets", 48.0, "a Hullbreaker torpedo is a rocket"],
		[{"weapon": "torp", "fx_look": "torp", "faction": "meridian"}, "torp", 48.0, "a Directorate torpedo is a torpedo"],
		[{"weapon": "startorp", "fx_look": "star", "faction": "glasswrights"}, "star", 44.0, "a star torpedo is a star"],
		[{"weapon": "hbattery", "fx_look": "las", "faction": "sunward"}, "macro", 10.0, "a gun's trait never replaces its look"],
		[{"weapon": "torp", "fx_look": "hellfire", "shield_short": true, "faction": "sunward"}, "ion", 12.0, "the short wins over the gun"],
		[{"weapon": "torp", "fx_look": "arc_short", "faction": "sunward"}, "ion", 12.0, "so does its name"],
		[{"weapon": "ion", "fx_look": "lance", "regenLock": true, "faction": "meridian"}, "ion", 16.0, "an ion gun keeps its own force"],
		[{"regenLock": true, "faction": "meridian"}, "ion", WW.FALLBACK_FORCE, "an ion lock with no name weighs what its sound does"],
		[{"weapon": "arc_short", "fx_look": "arc_short", "faction": "sunward"}, "ion", 12.0, "the short's name alone is ion"],
		[{"weapon": "", "fx_look": "ram_splash", "faction": "sunward"}, "ram", 17.0, "a shockwave with no weapon id"],
		[{"aoe": "e_spread", "faction": "glasswrights"}, "star", 44.0, "a spread with no gun named takes the fleet's torpedo"],
		[{"aoe": "e_spread", "faction": "hullbreakers"}, "rockets", 40.0, "a Hullbreaker spread with no gun named"],
		[{"kind": "arcs_warm", "faction": "eclipse"}, "doom", 46.0, "a corona splash with no gun named"],
		[{"weapon": "mirror", "fx_look": "prism", "faction": "glasswrights"}, "prism", WW.FALLBACK_FORCE, "a real look is kept"],
		[{"weapon": "boon_x", "fx_look": "no_such_look", "faction": "sunward"}, "auto", WW.FALLBACK_FORCE, "an unknown name is a light shell"],
	]:
		var hit: Dictionary = row[0]
		hit.merge({"hull": 9.0, "shield": 0.0})
		var spec := WEAP._standalone_spec(fx, target, hit)
		_check(spec["look"] == row[1] and is_equal_approx(float(spec["force"]), row[2]),
			"%s (want %s %.0f, got %s %.1f)" % [row[3], row[1], row[2], spec["look"], spec["force"]])
	_close()


# ---------------------------------------------------------------- 2

func _collect_cards(seen_ids: Dictionary, cards: Array) -> void:
	for node: Node in fx.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if not mi.visible:
			continue
		var asset := str(mi.get_meta("combat_vfx_asset", ""))
		if asset.is_empty():
			continue
		var key := "%d:%d" % [mi.get_instance_id(), int(mi.get_meta("pic_gen", -1))]
		if seen_ids.has(key):
			continue
		seen_ids[key] = true
		var mat := mi.material_override as ShaderMaterial
		var born_v: Variant = mat.get_shader_parameter("born") if mat != null else null
		cards.append({
			"asset": asset,
			"pos": mi.global_position,
			"born": float(born_v) if born_v != null else NAN,
			"step_now": fx.now,
		})


func _take_card(cards: Array, used: Dictionary, asset: String, want_born: float, want_pos: Vector3) -> Dictionary:
	var best := -1
	var best_dist := INF
	for i in cards.size():
		if used.has(i):
			continue
		var c: Dictionary = cards[i]
		if str(c["asset"]) != asset or absf(float(c["born"]) - want_born) > 1e-4:
			continue
		var d := (c["pos"] as Vector3).distance_to(want_pos)
		if d < best_dist:
			best_dist = d
			best = i
	if best < 0:
		return {}
	used[best] = true
	return cards[best]


func _station() -> void:
	if not blasts.has("station_fire"):
		return
	var event: Dictionary = blasts["station_fire"]
	var streams := {}
	for faction: String in FACTIONS:
		_open("max" if faction == "sunward" else "high")
		var ships := [_ship("A", "meridian", Vector3(60, 0, -12)), _ship("B", "meridian", Vector3(-20, 0, 58))]
		_step(0.1)
		var origin := Vector3(0, 1.6, 0)
		var points := []
		for ship in ships:
			points.append(WEAP.facing_point(ship, origin))
		fx.dstate["hit_log"] = []
		fx.rng.seed = 77
		var rng_before: int = fx.rng.state
		var drawn := _drawn()
		var from_t: float = fx.now
		WEAP.aoe_blast(fx, origin, points, str(event["kind"]), faction)
		streams[faction] = fx.rng.state
		_check(fx.rng.state == rng_before, "%s: aoe_blast leaves fx.rng.state unchanged" % faction)
		var rounds: Array = fx.dstate.get("w2_rounds", []).duplicate()
		_check(rounds.size() == (event["targets"] as Array).size(), "%s: one authored round for every ship hit (got %d)" % [faction, rounds.size()])
		for i in rounds.size():
			var shell: Dictionary = rounds[i]
			var start: Vector3 = shell["from"]
			var off := start - origin
			var way: Vector3 = (points[i] - origin).normalized()
			_check(off.length() < 20.0 and off.dot(way) > 4.0, "%s: round %d leaves the station's own wall toward its target (%s)" % [faction, i, str(off)])
			_check(_lands(shell).distance_to(points[i]) < 0.2, "%s: round %d ends on the plate (%.2f away)" % [faction, i, _lands(shell).distance_to(points[i])])
			var flight: float = float(shell["t1"]) - float(shell["t0"])
			_check(flight >= 0.08 and float(shell["t1"]) - from_t <= 0.6, "%s: round %d is seen and lands with the volley (%.2f s)" % [faction, i, flight])
		_check(_drawn() == drawn, "%s: nothing drawn by code (%s to %s)" % [faction, str(drawn), str(_drawn())])
		var seen := {}
		var seen_cards := {}
		var cards: Array = []
		# The struck ship moves while the shell flies: the round, wake cards, and hit card bend on to it.
		var shift := Vector3(0, 0, 3)
		ships[0].root.position += shift
		for i in 36:
			fx.step(DT)
			_collect_cards(seen_cards, cards)
			for node: Node in fx.find_children("*", "MeshInstance3D", true, false):
				if (node as MeshInstance3D).visible:
					seen[str(node.get_meta("combat_vfx_asset", node.get_meta("pic_key", "")))] = true
		_check(_drawn() == drawn, "%s: nothing drawn by code while the shells fly" % faction)
		_check(fx.rng.state == rng_before, "%s: deferred station wake and hit callbacks keep fx.rng.state unchanged" % faction)
		if rounds.size() == 2:
			var core_id := "wpn_impact_kinetic_core" if bool(SUBSTANCE.of(faction)["kinetic_core"]) else "wpn_impact_energy_core"
			var live_targets := [points[0] + shift, points[1]]
			_check(_lands(rounds[0]).distance_to(live_targets[0]) < 0.6, "%s: the round follows a ship that moves (%.2f away)"
				% [faction, _lands(rounds[0]).distance_to(live_targets[0])])
			var used := {}
			for g in 2:
				var shell: Dictionary = rounds[g]
				var muzzle: Vector3 = shell["from"]
				var fire: float = float(shell["t0"])
				var land: float = float(shell["t1"])
				var flight: float = land - fire
				var live_p: Vector3 = live_targets[g]
				var hit_card := _take_card(cards, used, core_id, land, live_p)
				_check(not hit_card.is_empty() and (hit_card["pos"] as Vector3).distance_to(live_p) < 0.05,
					"%s: gun %d hit card lands on live contact at booked land time (card=%s, want=%s)" % [faction, g, str(hit_card), str(live_p)])
				if g == 0 and not hit_card.is_empty():
					_check((hit_card["pos"] as Vector3).distance_to(points[0]) > 2.5,
						"%s: gun 0 hit card tracks away from booked static point" % faction)
				var wakes_ok := true
				var worst_wake := 0.0
				for j in WEAP.STATION_WAKE:
					var u := float(j + 1) / float(WEAP.STATION_WAKE + 1)
					var at := fire + flight * u
					var want_wake := muzzle + (live_p - muzzle) * u
					var wc := _take_card(cards, used, "wpn_trail_exhaust_plume", at, want_wake)
					if wc.is_empty():
						wakes_ok = false
						worst_wake = INF
					else:
						var err := (wc["pos"] as Vector3).distance_to(want_wake)
						worst_wake = maxf(worst_wake, err)
						wakes_ok = wakes_ok and err < 0.05
				_check(wakes_ok, "%s: gun %d all %d wake cards lie on muzzle-to-live line at booked times (worst=%.4f)"
					% [faction, g, WEAP.STATION_WAKE, worst_wake])
		_check(seen.has("wpn_muzzle_flash_heavy"), "%s: the station's guns flash (%s)" % [faction, str(seen.keys())])
		_check(fx.stops.is_empty(), "%s: a station volley never stops the clock" % faction)
		_check(fx.dstate["hit_log"].any(func(n): return n["what"] == "aoe_blast" and n["fam"] == "station" and n["targets"] == 2), "%s: logged as a station volley" % faction)
		_close()
	_check(streams.values().all(func(state): return state == streams["sunward"]), "the station's volley costs every faction the same draws")
	_station_tracking_edge_cases()
	# No live ship at the point, a point on the station itself, and none at all: no error, and no shell into nowhere.
	_open()
	WEAP.aoe_blast(fx, Vector3.ZERO, [], "station_fire", "sunward")
	_check(fx.dstate.get("w2_rounds", []).is_empty(), "a station with no target sends no round")
	WEAP.aoe_blast(fx, Vector3.ZERO, [Vector3.ZERO, Vector3.INF, Vector3(40, 0, 0)], "station_fire", "sunward")
	_step(0.5)
	_check(fx.round_log == null, "the round log is closed after a volley")
	_close()


func _station_tracking_edge_cases() -> void:
	var origin := Vector3(0, 1.6, 0)

	# 1. Landing-frame ship move + callback rng isolation: _update_round_tracks drops tracks at now >= until, so the
	# hit callback must refresh surface contact itself and preserve booked birth time and fx.rng.state.
	_open("high")
	var ship = _ship("L", "meridian", Vector3(60, 0, -12))
	_step(0.1)
	var pt0: Vector3 = WEAP.facing_point(ship, origin)
	fx.rng.seed = 901
	var rng_before: int = fx.rng.state
	WEAP.aoe_blast(fx, origin, [pt0], "station_fire", "sunward")
	_check(fx.rng.state == rng_before, "landing-frame case: aoe_blast preserves fx.rng.state")
	var round0: Dictionary = fx.dstate["w2_rounds"][0]
	var land0: float = float(round0["t1"])
	var seen_cards := {}
	var cards: Array = []
	fx.probe_rng_in_picture = true
	while fx.now + DT < land0:
		fx.step(DT)
		_collect_cards(seen_cards, cards)
	var late_shift := Vector3(0, 0, 4.0)
	ship.root.position += late_shift
	for i in 4:
		fx.step(DT)
		_collect_cards(seen_cards, cards)
	var used := {}
	var hit_late := _take_card(cards, used, "wpn_impact_kinetic_core", land0, pt0 + late_shift)
	_check(not hit_late.is_empty() and (hit_late["pos"] as Vector3).distance_to(pt0 + late_shift) < 0.05,
		"landing-frame move: hit card refreshes surface contact on landing step (card=%s, want=%s)" % [str(hit_late), str(pt0 + late_shift)])
	_check(not hit_late.is_empty() and absf(float(hit_late["born"]) - land0) < 1e-4 and absf(float(hit_late["step_now"]) - land0) > 0.0005,
		"landing-frame move: hit card keeps booked land birth time instead of fx.now (%s)" % str(hit_late))
	_check(fx.picture_probes >= WEAP.STATION_WAKE + 1 and fx.rng.state == rng_before,
		"deferred wake and hit callbacks save and restore fx.rng.state (probes=%d)" % fx.picture_probes)
	_close()

	# 2. Ship dying mid-flight: hit and post-death wake cards seat on last_displayed_contact_frame.
	_open("high")
	var dying = _ship("D", "meridian", Vector3(60, 0, -12))
	_step(0.1)
	var pt_d: Vector3 = WEAP.facing_point(dying, origin)
	fx.rng.seed = 902
	rng_before = fx.rng.state
	WEAP.aoe_blast(fx, origin, [dying], "station_fire", "sunward")
	var rd: Dictionary = fx.dstate["w2_rounds"][0]
	var muzzle_d: Vector3 = rd["from"]
	var fire_d: float = float(rd["t0"])
	var land_d: float = float(rd["t1"])
	var flight_d: float = land_d - fire_d
	var alive_shift := Vector3(0, 0, 3.5)
	dying.root.position += alive_shift
	seen_cards = {}
	cards = []
	for i in 2:
		fx.step(DT)
		_collect_cards(seen_cards, cards)
	DEATH._hide_ship(fx, dying)
	dying.root.position += Vector3(0, 0, 50.0)   # hidden root drifts away; last_displayed_contact_frame must win
	for i in 34:
		fx.step(DT)
		_collect_cards(seen_cards, cards)
	used = {}
	var want_dead := pt_d + alive_shift
	var hit_dead := _take_card(cards, used, "wpn_impact_kinetic_core", land_d, want_dead)
	var last_wake_u := float(WEAP.STATION_WAKE) / float(WEAP.STATION_WAKE + 1)
	var last_wake_at := fire_d + flight_d * last_wake_u
	var want_dead_wake := muzzle_d + (want_dead - muzzle_d) * last_wake_u
	var wake_dead := _take_card(cards, used, "wpn_trail_exhaust_plume", last_wake_at, want_dead_wake)
	_check(not hit_dead.is_empty() and (hit_dead["pos"] as Vector3).distance_to(want_dead) < 0.05,
		"mid-flight death: hit card seats on last_displayed_contact_frame (card=%s, want=%s)" % [str(hit_dead), str(want_dead)])
	_check(not wake_dead.is_empty() and (wake_dead["pos"] as Vector3).distance_to(want_dead_wake) < 0.05,
		"mid-flight death: post-death wake card tracks last_displayed_contact_frame (card=%s, want=%s)" % [str(wake_dead), str(want_dead_wake)])
	_check(fx.rng.state == rng_before, "mid-flight death: fx.rng.state unchanged")
	_close()

	# 3. Freed ship node mid-flight (both after a displayed frame and before any displayed frame): zero errors, finite pose.
	for had_frame in [true, false]:
		_open("high")
		var doomed = _ship("F", "meridian", Vector3(60, 0, -12))
		if had_frame:
			_step(0.1)
		var pt_f: Vector3 = WEAP.facing_point(doomed, origin)
		fx.rng.seed = 903
		rng_before = fx.rng.state
		WEAP.aoe_blast(fx, origin, [doomed], "station_fire", "sunward")
		var rf: Dictionary = fx.dstate["w2_rounds"][0]
		var land_f: float = float(rf["t1"])
		var shift_f := Vector3(0, 0, 2.5) if had_frame else Vector3.ZERO
		seen_cards = {}
		cards = []
		if had_frame:
			doomed.root.position += shift_f
			for i in 2:
				fx.step(DT)
				_collect_cards(seen_cards, cards)
		doomed.root.free()
		for i in 36:
			fx.step(DT)
			_collect_cards(seen_cards, cards)
		used = {}
		var want_f := pt_f + shift_f
		var hit_f := _take_card(cards, used, "wpn_impact_kinetic_core", land_f, want_f)
		_check(not hit_f.is_empty() and (hit_f["pos"] as Vector3).is_finite() and (hit_f["pos"] as Vector3).distance_to(want_f) < 0.05,
			"freed ship node (displayed=%s): hit card lands safely at last finite contact (%s, want=%s)" % [had_frame, str(hit_f), str(want_f)])
		_check(fx.rng.state == rng_before, "freed ship node (displayed=%s): fx.rng.state unchanged" % had_frame)
		_close()

	# 4. No ship on hex / empty aim fallback + non-finite aim fallback + _track_rounds early return.
	_open("high")
	var bare_pt := Vector3(45, 0, 12)
	fx.rng.seed = 904
	rng_before = fx.rng.state
	WEAP.aoe_blast(fx, origin, [bare_pt], "station_fire", "sunward")
	_check((fx.dstate.get("round_tracks", []) as Array).is_empty(), "no ship on hex: _track_rounds skips tracking and returns empty aim")
	var rb: Dictionary = fx.dstate["w2_rounds"][0]
	var muzzle_b: Vector3 = rb["from"]
	var fire_b: float = float(rb["t0"])
	var land_b: float = float(rb["t1"])
	var flight_b: float = land_b - fire_b
	seen_cards = {}
	cards = []
	for i in 36:
		fx.step(DT)
		_collect_cards(seen_cards, cards)
	used = {}
	var hit_bare := _take_card(cards, used, "wpn_impact_kinetic_core", land_b, bare_pt)
	var bare_wakes_ok := true
	for j in WEAP.STATION_WAKE:
		var u := float(j + 1) / float(WEAP.STATION_WAKE + 1)
		var at := fire_b + flight_b * u
		var want_w := muzzle_b + (bare_pt - muzzle_b) * u
		var wc := _take_card(cards, used, "wpn_trail_exhaust_plume", at, want_w)
		bare_wakes_ok = bare_wakes_ok and not wc.is_empty() and (wc["pos"] as Vector3).distance_to(want_w) < 0.05
	_check(not hit_bare.is_empty() and (hit_bare["pos"] as Vector3).distance_to(bare_pt) < 0.05 and bare_wakes_ok,
		"no ship on hex: wake and hit cards fall back cleanly to booked static point")
	_check(fx.rng.state == rng_before, "no ship on hex: fx.rng.state unchanged")
	fx.round_log = [{"round": {}}]
	_check(WEAP._track_rounds(fx, null, {"p": bare_pt, "n": Vector3.UP}, origin, 1.0).is_empty(),
		"_track_rounds returns empty Dictionary when no ship is present")
	fx.round_log = []
	var temp_ship = _ship("E", "meridian", Vector3(30, 0, 0))
	_check(WEAP._track_rounds(fx, temp_ship, {"p": bare_pt, "n": Vector3.UP}, origin, 1.0).is_empty(),
		"_track_rounds returns empty Dictionary when round_log is empty")
	fx.round_log = null
	_check(WEAP._station_live_point(null, {}, bare_pt, true) == bare_pt
		and WEAP._station_live_point(null, {"p": Vector3.INF}, bare_pt, false) == bare_pt
		and WEAP._station_live_point(null, {"p": Vector3(NAN, 0, 0)}, bare_pt, false) == bare_pt,
		"non-finite or empty aim falls back cleanly to booked static point")
	_close()

	# 5. Multi-gun volley with 3 distinct moving targets: zero loop aliasing across guns.
	_open("high")
	var fleet := [
		_ship("M0", "meridian", Vector3(55, 0, -15)),
		_ship("M1", "meridian", Vector3(-25, 0, 52)),
		_ship("M2", "meridian", Vector3(-48, 0, -30)),
	]
	_step(0.1)
	var pts_m: Array[Vector3] = []
	for sh in fleet:
		pts_m.append(WEAP.facing_point(sh, origin))
	fx.rng.seed = 905
	rng_before = fx.rng.state
	WEAP.aoe_blast(fx, origin, fleet, "station_fire", "sunward")
	var rounds_m: Array = fx.dstate.get("w2_rounds", []).duplicate()
	var shifts := [Vector3(0, 0, 4.0), Vector3(-3.5, 0, -2.0), Vector3(2.5, 1.5, 3.0)]
	for g in 3:
		fleet[g].root.position += shifts[g]
	seen_cards = {}
	cards = []
	for i in 45:
		fx.step(DT)
		_collect_cards(seen_cards, cards)
	used = {}
	var multi_ok := rounds_m.size() == 3
	for g in 3:
		var rm: Dictionary = rounds_m[g]
		var muzzle_m: Vector3 = rm["from"]
		var fire_m: float = float(rm["t0"])
		var land_m: float = float(rm["t1"])
		var flight_m: float = land_m - fire_m
		var live_m: Vector3 = pts_m[g] + shifts[g]
		var hm := _take_card(cards, used, "wpn_impact_kinetic_core", land_m, live_m)
		multi_ok = multi_ok and not hm.is_empty() and (hm["pos"] as Vector3).distance_to(live_m) < 0.05 \
			and (hm["pos"] as Vector3).distance_to(pts_m[g]) > 2.0
		for j in WEAP.STATION_WAKE:
			var u := float(j + 1) / float(WEAP.STATION_WAKE + 1)
			var at := fire_m + flight_m * u
			var want_wm := muzzle_m + (live_m - muzzle_m) * u
			var wm := _take_card(cards, used, "wpn_trail_exhaust_plume", at, want_wm)
			multi_ok = multi_ok and not wm.is_empty() and (wm["pos"] as Vector3).distance_to(want_wm) < 0.05
	_check(multi_ok, "multi-gun volley tracks all 3 distinct moving targets without aliasing aims or wakes")
	_check(fx.rng.state == rng_before, "multi-gun volley preserves fx.rng.state")
	_close()

	# 6. Encounter reset mid-flight drops queued wake and hit callbacks cleanly.
	_open("high")
	var reset_ship = _ship("R", "meridian", Vector3(60, 0, -12))
	_step(0.1)
	WEAP.aoe_blast(fx, origin, [reset_ship], "station_fire", "sunward")
	fx.step(DT)
	fx.reset_encounter()
	seen_cards = {}
	cards = []
	for i in 36:
		fx.step(DT)
		_collect_cards(seen_cards, cards)
	_check(cards.is_empty(), "reset_encounter mid-flight drops queued station wake and hit callbacks cleanly (%d)" % cards.size())
	_close()


func _lands(shell: Dictionary) -> Vector3:
	return (shell["from"] as Vector3) + (shell["vel"] as Vector3) * (float(shell["t1"]) - float(shell["t0"]))


func _drawn() -> Array:
	return ["rng", "stk", "spr", "rib", "arc"].map(func(pool): return fx.pools[pool].emitted if fx.pools.has(pool) else 0)


# ---------------------------------------------------------------- 3

func _impact(look: String, w: int, crit: bool, target: String) -> Array:
	_open("low")
	var ship = _ship("T", target, Vector3.ZERO)
	var hd := {"shield": 0, "hull": 20, "section": "mid", "crit": crit}
	var contact: Dictionary = WEAP._target(fx, ship, ship.to_world(ship.hull.core), Vector3(-60, 0, 0), true, hd, 0, 1.0)
	var at: float = fx.now + 0.05
	WEAP._impact(fx, look, w, ship, contact, at, Color.WHITE, Vector3.RIGHT, hd, 1.0, 0.0)
	_step(0.25)   # past the crit's own beat, 0.12 s after the contact
	var out := fx.stops.map(func(s): return [snappedf(float(s[0]) - at, 0.001), s[1]])
	_close()
	return out


func _crits() -> void:
	for row in [["torp", 3, 4, 6], ["star", 3, 4, 6], ["rockets", 2, 4, 6], ["macro", 3, 1, 3], ["gauss", 2, 1, 3]]:
		for target: String in ["sunward", "chorus"]:
			for crit in [false, true]:
				var stops := _impact(row[0], row[1], crit, target)
				var want: int = row[3] if crit else row[2]
				_check(stops == [[0.0, want]], "%s on %s, crit %s: one stop of %d frames at the contact (got %s)" % [row[0], target, crit, want, str(stops)])
	var light := _impact("auto", 1, true, "sunward")
	_check(light == [[WEAP.CRIT_BEAT, 2]], "a light gun's crit keeps its own later beat (got %s)" % str(light))


# battle.gd's ram: the rules' event through the volley door, weapon id "ram".
func _ram() -> void:
	if ram_event.is_empty():
		return
	for target: String in ["meridian", "chorus"]:
		for motion in [false, true]:
			_open("low", motion)
			_ship("A", "sunward", Vector3(-17, 0, 0))
			_ship("T", target, Vector3.ZERO)
			fx.volley("A", "torp", "T", {"weapon_id": "ram", "shots": [true], "hits": [{"shield": float(ram_event["soak"]),
				"hull": int(ram_event["dmg"]), "section": str(ram_event["section"]), "crit": false, "fatal": false}]})
			_step(0.5)
			var name := "a ram on a %s hull" % target
			_check(fx.stops.size() == 1 and fx.stops[0][1] == 6, "%s stops the clock once, six frames (%s)" % [name, str(fx.stops)])
			_check(fx.punches.size() == 1 and is_equal_approx(fx.punches[0][1], 0.018), "%s punches in 1.8 percent (%s)" % [name, str(fx.punches)])
			var jolts: Array = fx.shakes.filter(func(s): return float(s[1]) > 0.2)
			_check(jolts.size() == 2 and float(jolts[0][1]) > 0.4 and float(jolts[1][1]) < float(jolts[0][1]) and float(jolts[1][0]) > float(jolts[0][0]),
				"%s jolts harder than a torpedo, then once more lighter (%s)" % [name, str(jolts)])
			if jolts.size() == 2:
				_check((jolts[1][2] - jolts[0][2]).normalized().dot(Vector3.RIGHT) > 0.7, "%s: the second jolt is further down the ram's line" % name)
			if motion:
				_check(fx._punches.is_empty(), "%s: no zoom under Reduce motion" % name)
			_close()
	# The shockwave on a neighbour is an ordinary heavy hit, not a second ram.
	if sent.has("ram_splash"):
		var wave := _strike(sent["ram_splash"], "sunward")
		_check(wave[5].map(func(s): return s[1]) == [4] and not wave[6].any(func(s): return float(s[1]) > 0.4), "a shockwave keeps the torpedo's beat (%s)" % str(wave[5]))


func _blast_punches() -> void:
	for kind: String in BLAST_KINDS:
		var want := 0.010 if kind in ["chain_boom", "pyre_nova"] else 0.006
		var full := 0.0
		for mode: String in ["", "calm", "still"]:
			_open("low", mode == "still", mode == "calm")
			WEAP.aoe_blast(fx, Vector3.ZERO, [Vector3(18, 0, 0), Vector3(-9, 0, 15)], kind, "sunward")
			_check(fx.punches.size() == 1 and is_equal_approx(fx.punches[0][1], want), "%s nudges the camera once, %.1f percent (%s)" % [kind, want * 100.0, str(fx.punches)])
			var peak := 0.0
			for i in 12:
				fx.step(DT)
				peak = maxf(peak, fx.punch_now())
			_check(fx.stops.is_empty(), "%s adds no hit-stop" % kind)
			if mode.is_empty():
				full = peak
				_check(peak > 0.0, "%s moves the zoom (%.4f)" % [kind, peak])
			elif mode == "calm":
				_check(is_equal_approx(peak, full * 0.5), "%s: Reduce flashing halves the nudge (%.4f of %.4f)" % [kind, peak, full])
			else:
				_check(peak == 0.0, "%s: Reduce motion has no nudge (%.4f)" % [kind, peak])
			_close()
