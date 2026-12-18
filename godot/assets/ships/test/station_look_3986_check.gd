extends SceneTree
# Issue 3986 (Neon R547 on fixed_1214_station, #3245): the three station blockers. GitHub has no built station files, so
# every station here is a stand-in carrying the material names the real exports carry (production.py paint_name keeps
# the coupon zones on the five legacy family names, so plate is T2_painted_hgrey in both). It checks:
#   look.gd (blocker 1): the neutral "station" profile shows a tile as baked (no Directorate 0.4 lift, V2 diffuse 1.0) with
#     V2 on and off, keeps the Directorate's rim, specular, metal, AO and glow (the lamps Neon passed) and its brushed grain;
#     every combat faction's READ, V2 read and V2 emit numbers are unchanged (the pin below: a ruling that retunes a
#     faction updates it in the same pull request);
#   a4_props.gd (blockers 1 and 2): a PR 3684 neutral scene takes "station" and a Run 3 scene keeps "meridian"; a Run 3
#     debris field under a neutral T2 keeps "meridian" (never lifted 2.6 times); a neutral rebuild (debris.py's
#     T2_debris_neutral_ names or its station_look extra) takes "station"; one painted copy per source and profile;
#     A4P.station() on stand-in caches; debris.py and production_finish.py name the same families and prefix;
#   look_bench.gd (blocker 3): cam 26 aims at the lifted outpost's own world box centre on the real board (and at T2's,
#     its debris left out), cam 170 keeps the cruiser midpoint, the file names stay the same.

const GUARD := preload("res://tools/ci/check_guard.gd")
const LOOK := preload("res://render/look.gd")
const PROPS := preload("res://assets/ships/a4_props.gd")
const BENCH := preload("res://bench/look_bench.gd")
const BOARD := preload("res://render/board.gd")
const HS := 10.0
const KIT := "../tools/blender/kits/hegemony_station/"

# main's numbers on Dec 15 2026 (issue 3986 changes none of them)
const READ_PIN := {
	"sunward": {"lift": 1.45, "rim": 0.12, "rim_tint": 0.3, "emit": 1.0, "metal": 1.0, "spec": 0.5, "ao_light": 0.5},
	"meridian": {"lift": 0.4, "rim": 0.08, "rim_tint": 0.2, "emit": 1.0, "metal": 1.0, "spec": 0.5, "ao_light": 0.55},
	"hullbreakers": {"lift": 1.25, "rim": 0.15, "rim_tint": 0.3, "emit": 1.0, "metal": 1.0, "spec": 0.5, "ao_light": 0.45},
	"chorus": {"lift": 1.9, "rim": 0.45, "rim_tint": 0.55, "emit": 1.0, "metal": 1.0, "spec": 0.5, "ao_light": 0.35},
	"glasswrights": {"lift": 0.4, "rim": 0.1, "rim_tint": 0.25, "emit": 0.15, "metal": 0.4, "spec": 0.3, "rim_light": 0.0, "ao_light": 0.2},
	"eclipse": {"lift": 2.2, "rim": 0.4, "rim_tint": 0.5, "emit": 1.0, "metal": 0.7, "spec": 0.5, "ao_light": 0.4},
}
const V2_READ_PIN := {
	"sunward": [1.43, 0.60, 0.66, 0.72], "meridian": [0.95, 0.62, 0.72, 0.60], "hullbreakers": [1.00, 0.65, 0.74, 0.62],
	"chorus": [0.92, 0.52, 0.66, 0.68], "glasswrights": [0.52, 0.0, 0.24, 0.55], "eclipse": [1.78, 0.62, 0.65, 0.72],
}
const V2_EMIT_PIN := {"sunward": 1.6, "meridian": 1.35, "hullbreakers": 1.3, "chorus": 1.25, "glasswrights": 1.0, "eclipse": 1.45}

class StubRules extends RefCounted:
	var v := {}
	var w := {}
	func view() -> Dictionary:
		return v
	func world_info() -> Dictionary:
		return w

var failures := 0
var _keep: Array = []


func _init() -> void:
	GUARD.arm(self, "station_look_3986_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _report(ok: bool, description: String) -> void:
	print("%s: %s" % ["PASS" if ok else "FAIL", description])
	if not ok:
		failures += 1


func _run() -> void:
	_profile_checks()
	_pin_checks()
	_detect_checks()
	_contract_checks()
	_station_path_checks()
	_focus_checks()
	LOOK.v2_force = -1
	_keep.clear()
	print("station_look_3986_check: %s" % ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(0 if failures == 0 else 1)


# the linear gain hull() put on a material's albedo (red channel; the tints here are grey)
func _gain(src: BaseMaterial3D, made: BaseMaterial3D) -> float:
	return made.albedo_color.srgb_to_linear().r / maxf(src.albedo_color.srgb_to_linear().r, 1e-6)


func _tile(name: String, extras := {}) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.resource_name = name
	m.albedo_color = Color(0.145, 0.145, 0.145).linear_to_srgb()   # the neutral plate tile's value
	m.metallic = 0.6
	m.roughness = 0.5
	m.emission_enabled = true
	m.emission_energy_multiplier = 0.68
	m.set_meta("extras", extras if not extras.is_empty() else {"rim_soft": true})
	return m


# Blocker 1: the profile itself, V2 on and off
func _profile_checks() -> void:
	for v2 in [1, 0]:
		LOOK.v2_force = v2
		var src := _tile("T2_painted_hgrey")
		var st := LOOK.hull(src, "station", true) as BaseMaterial3D
		var he := LOOK.hull(src, "meridian", true) as BaseMaterial3D
		var want_he := 0.4 * (0.95 if v2 == 1 else 1.0)
		var g_st := _gain(src, st)
		var g_he := _gain(src, he)
		_report(absf(g_st - 1.0) < 1e-3 and absf(g_he - want_he) < 2e-3,
			"V2 %s: the station profile shows the tile as baked (gain %.3f), the Directorate damps it (gain %.3f, want %.3f)" % [
				"on" if v2 == 1 else "off", g_st, g_he, want_he])
		_report(is_equal_approx(st.emission_energy_multiplier, he.emission_energy_multiplier) and is_equal_approx(st.rim, he.rim)
			and is_equal_approx(st.rim_tint, he.rim_tint) and is_equal_approx(st.metallic, he.metallic)
			and is_equal_approx(st.metallic_specular, he.metallic_specular) and is_equal_approx(st.ao_light_affect, he.ao_light_affect)
			and st.rim_enabled == he.rim_enabled,
			"V2 %s: glow %.3f, rim %.3f, specular %.3f, metal %.2f and AO light %.2f match the Directorate's (lamps unchanged)" % [
				"on" if v2 == 1 else "off", st.emission_energy_multiplier, st.rim, st.metallic_specular, st.metallic, st.ao_light_affect])
		_report(str(st.get_meta("look_hull", "")) == "station" and st.has_meta("look_rim_soft") and st.disable_fog
			and str(st.get_meta("look_detail", "")) == str(he.get_meta("look_detail", "")),
			"V2 %s: the station surface joins the hull rim layers and keeps the grain it wore (detail '%s')" % [
				"on" if v2 == 1 else "off", str(st.get_meta("look_detail", ""))])
	LOOK.v2_force = 1
	# the profile is the Directorate's row but for the lift; it never makes the neutral palette brighter than baked
	var s: Dictionary = LOOK.READ["station"]
	var h: Dictionary = LOOK.READ["hegemony"]
	var same := true
	for key in ["rim", "rim_tint", "emit", "metal", "spec", "ao_light"]:
		same = same and is_equal_approx(float(s[key]), float(h[key]))
	var sr: Array = LOOK.V2["read"]["station"]
	var hr: Array = LOOK.V2["read"]["hegemony"]
	_report(same and is_equal_approx(float(s["lift"]), 1.0) and is_equal_approx(float(sr[0]), 1.0)
		and is_equal_approx(float(sr[1]), float(hr[1])) and is_equal_approx(float(sr[2]), float(hr[2]))
		and is_equal_approx(float(sr[3]), float(hr[3])) and is_equal_approx(float(LOOK.V2["emit"]["station"]), float(LOOK.V2["emit"]["hegemony"])),
		"READ and V2 station rows are the Directorate's but lift 1.0 and diffuse 1.0 (skips the 0.38 damper)")
	# steel_trim (0.58) stays under 1 linear and plate2 (0.235) keeps its place under it: shown as baked, never pushed
	var trim := _tile("T2_painted_steel_trim")
	trim.albedo_color = Color(0.58, 0.58, 0.58).linear_to_srgb()
	var t2 := LOOK.hull(trim, "station", true) as BaseMaterial3D
	_report(t2.albedo_color.srgb_to_linear().r <= 0.58 + 1e-3, "steel_trim stays at its baked 0.58 linear (%.3f), never lifted past it" % t2.albedo_color.srgb_to_linear().r)


# Blocker 1: every combat faction's numbers are main's
func _pin_checks() -> void:
	var bad: Array = []
	for fac in READ_PIN:
		var row: Dictionary = LOOK.READ.get(LOOK.FactionIds.stem(fac), {})
		var pin: Dictionary = READ_PIN[fac]
		if row.size() != pin.size():
			bad.append("%s READ has %d fields" % [fac, row.size()])
		for key in pin:
			if not row.has(key) or not is_equal_approx(float(row[key]), float(pin[key])):
				bad.append("%s READ %s" % [fac, key])
		var vr: Array = (LOOK.V2["read"] as Dictionary).get(LOOK.FactionIds.stem(fac), [])
		for i in 4:
			if vr.size() != 4 or not is_equal_approx(float(vr[i]), float(V2_READ_PIN[fac][i])):
				bad.append("%s V2 read %d" % [fac, i])
		if not is_equal_approx(float((LOOK.V2["emit"] as Dictionary).get(LOOK.FactionIds.stem(fac), -1.0)), float(V2_EMIT_PIN[fac])):
			bad.append("%s V2 emit" % fac)
	_report(bad.is_empty(), "all six combat factions keep their READ, V2 read and V2 emit numbers%s" % ["" if bad.is_empty() else ": " + ", ".join(bad)])


# a stand-in scene: a box per entry (a name, or a material), and a debris child with its own entries when any
func _scene(body: Array, debris: Array = []) -> Node3D:
	var root := Node3D.new()
	root.name = "station_stand_in"
	for e in body:
		root.add_child(_piece(e, "body"))
	if not debris.is_empty():
		var d := Node3D.new()
		d.name = PROPS.DEBRIS_NAME
		root.add_child(d)
		for e in debris:
			d.add_child(_piece(e, "T2_debris_01_plate"))
	return root


func _piece(e, name: String) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = name
	var box := BoxMesh.new()
	box.material = e if e is Material else _tile(str(e))
	mi.mesh = box
	return mi


# the look and linear gain the painted override of the first box under `n` (not under its debris unless `n` is it) took
func _painted(n: Node, debris := false) -> Array:
	for c in n.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		if not debris and PROPS.in_debris(mi, n):
			continue
		var made := mi.get_surface_override_material(0) as BaseMaterial3D
		var src := mi.mesh.surface_get_material(0) as BaseMaterial3D
		if made == null or src == null:
			return ["", 0.0]
		return [str(made.get_meta("look_hull", "")), _gain(src, made)]
	return ["", 0.0]


const LEGACY_BODY := ["T2_painted_hgrey", "T2_painted_hpanel", "T2_painted_hmetal", "T2_painted_htrim", "T2_painted_dark",
	"T2_glass_dark", "T2_glass_lit", "T2_marker_lens", "T2_painted_hgrey.001"]
const NEUTRAL_BODY := ["T2_painted_hgrey", "T2_painted_hpanel", "T2_painted_hmetal", "T2_painted_steel_trim",
	"T2_painted_gunmetal", "T2_glass_lit", "T2_dock_beacon"]


# Blockers 1 and 2: which scenes take which profile, and the debris field judged on its own
func _detect_checks() -> void:
	LOOK.v2_force = 1
	var damp := 0.4 * 0.95
	# a PR 3684 neutral T2 with a Run 3 debris field still on disk under it
	var a := _scene(NEUTRAL_BODY, ["T2_painted_hgrey", "T2_painted_hpanel", "T2_painted_hmetal", "T2_painted_dark"])
	PROPS.paint_station(a)
	var ab := _painted(a)
	var ad := _painted(a.get_node(PROPS.DEBRIS_NAME), true)
	_report(a.get_meta("station_look", "") == "station" and ab[0] == "station" and absf(float(ab[1]) - 1.0) < 1e-3,
		"a PR 3684 neutral T2 takes the station profile (gain %.3f)" % float(ab[1]))
	_report(a.get_node(PROPS.DEBRIS_NAME).get_meta("station_look", "") == "meridian" and ad[0] == "meridian" and absf(float(ad[1]) - damp) < 2e-3,
		"a Run 3 debris field under that neutral T2 keeps the Directorate damper (gain %.3f), never lifted %.1f times" % [float(ad[1]), 1.0 / damp])
	# every surface of the neutral station (glass and lamps too) takes the one profile
	var one := true
	for c in a.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		var want := "meridian" if PROPS.in_debris(mi, a) else "station"
		one = one and str((mi.get_surface_override_material(0) as Material).get_meta("look_hull", "")) == want
	_report(one, "every surface of the neutral station (glass and lamps included) takes its scene's profile, every debris surface its field's")
	# the neutral rebuild, by name and by its glTF extra alone
	var b := _scene(NEUTRAL_BODY, ["T2_debris_neutral_paint", "T2_debris_neutral_scorch"])
	PROPS.paint_station(b)
	var bd := _painted(b.get_node(PROPS.DEBRIS_NAME), true)
	var c2 := _scene(NEUTRAL_BODY, [_tile("T2_painted_hgrey.001", {"rim_soft": true, "station_look": "neutral"})])
	PROPS.paint_station(c2)
	_report(bd[0] == "station" and absf(float(bd[1]) - 1.0) < 1e-3 and c2.get_node(PROPS.DEBRIS_NAME).get_meta("station_look", "") == "station",
		"a neutral debris rebuild takes the station profile, by its T2_debris_neutral_ names (gain %.3f) or its station_look extra" % float(bd[1]))
	# a Run 3 station keeps everything as on main
	var d := _scene(LEGACY_BODY, ["T2_painted_hgrey", "T2_painted_dark"])
	PROPS.paint_station(d)
	var db := _painted(d)
	var dd := _painted(d.get_node(PROPS.DEBRIS_NAME), true)
	_report(d.get_meta("station_look", "") == "meridian" and db[0] == "meridian" and dd[0] == "meridian"
		and absf(float(db[1]) - damp) < 2e-3 and absf(float(dd[1]) - damp) < 2e-3,
		"a Run 3 station (five families, a Blender .001 copy) and its debris keep the Directorate damper (gain %.3f)" % float(db[1]))
	# the debris names never mark a body, and body names never mark a field
	var only_debris := _scene(["T2_debris_neutral_paint"])
	var only_body := _scene(["T2_painted_steel_trim"])
	_report(PROPS.station_look(only_debris) == "meridian" and PROPS.station_look(only_body, true) == "meridian"
		and PROPS.station_look(null) == "meridian",
		"a body is judged by its T2_painted_ names only and a field by its own; no scene is legacy")
	only_debris.free()
	only_body.free()
	# one painted copy per source material and profile: a material shared by a neutral body and a legacy field gets two
	var shared := _tile("T2_painted_hgrey")
	var e := _scene(NEUTRAL_BODY + [shared], [shared])
	PROPS.paint_station(e)
	var on_body: Material = null
	var on_field: Material = null
	for c in e.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		if mi.mesh.surface_get_material(0) == shared:
			if PROPS.in_debris(mi, e):
				on_field = mi.get_surface_override_material(0)
			else:
				on_body = mi.get_surface_override_material(0)
	var f := _scene(NEUTRAL_BODY + [shared])
	PROPS.paint_station(f)
	var again: Material = f.get_child(f.get_child_count() - 1).get_surface_override_material(0)
	_report(on_body != null and on_field != null and on_body != on_field and str(on_body.get_meta("look_hull")) == "station"
		and str(on_field.get_meta("look_hull")) == "meridian" and again == on_body,
		"a source shared by a neutral body and a legacy field gets one copy per profile, reused by the next station")
	for n in [a, b, c2, d, e, f]:
		_free(n)


# free a painted stand-in: its surface overrides go first (the dummy renderer logs a null material when a node outside
# the tree is freed with an override still on it)
func _free(n: Node) -> void:
	for c in n.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		if mi.mesh != null:
			for i in mi.mesh.get_surface_count():
				mi.set_surface_override_material(i, null)
	n.free()


func _text(p: String) -> String:
	return FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://").path_join(p))


# debris.py, production_finish.py and a4_props.gd name the same families and prefix (debris.py runs in Blender, not here)
func _contract_checks() -> void:
	var debris := _text(KIT + "debris.py")
	var finish := _text(KIT + "production_finish.py")
	var fam := RegEx.create_from_string("COUPONS = dict\\(([^)]*)\\)").search(finish)
	var keys: Array = []
	if fam != null:
		for part in fam.get_string(1).split(","):
			keys.append(part.strip_edges().get_slice("=", 0))
	var tuple := "LEGACY_FAMILIES = (%s)" % ", ".join(PROPS.LEGACY_FAMILIES.map(func(x): return "'%s'" % x))
	_report(not debris.is_empty() and keys == PROPS.LEGACY_FAMILIES and debris.contains(tuple)
		and debris.contains("NEUTRAL_PREFIX = '%s'" % PROPS.NEUTRAL_DEBRIS_PREFIX) and debris.contains("material['station_look'] = 'neutral'"),
		"debris.py and production_finish.py name a4_props.gd's families %s and prefix %s" % [str(keys), PROPS.NEUTRAL_DEBRIS_PREFIX])
	# the neutral field's tints are greys under 1 (debris_check.gd reads an inherited tint on every surface), no warm cream
	var block := RegEx.create_from_string("NEUTRAL_TINTS = \\{([^}]*)\\}").search(debris)
	var greys := block != null
	if block != null:
		for m in RegEx.create_from_string("\\(([0-9.]+), ([0-9.]+), ([0-9.]+)\\)").search_all(block.get_string(1)):
			var r := float(m.get_string(1))
			greys = greys and r < 0.999 and r > 0.3 and is_equal_approx(r, float(m.get_string(2))) and is_equal_approx(r, float(m.get_string(3)))
	_report(greys, "debris.py's neutral tints are equal-channel greys under 1")


func _pack(node: Node3D) -> PackedScene:
	for c in node.find_children("*", "", true, false):
		c.owner = node
	var scene := PackedScene.new()
	scene.pack(node)
	node.free()
	return scene


# A4P.station() itself: the stand-in caches (only where none is installed) carry a neutral T2 and a Run 3 field
func _station_path_checks() -> void:
	if ResourceLoader.exists(PROPS.T2_PATH) or ResourceLoader.exists(PROPS.T2_DEBRIS_PATH):
		var real := PROPS.station(46.0, 3.0 * HS)
		if real != null:
			var deb := real.get_node_or_null(PROPS.DEBRIS_NAME)
			print("  installed station: %s, debris %s" % [real.get_meta("station_look", "?"), deb.get_meta("station_look", "?") if deb else "none"])
			_free(real)
		print("  installed caches: stand-in A4P.station() case skipped")
		return
	var t2 := _scene(NEUTRAL_BODY)
	var t2s := _pack(t2)
	t2s.take_over_path(PROPS.T2_PATH)
	_keep.append(t2s)
	var field := _scene([])
	field.name = "debris_root"
	var piece := _piece("T2_painted_hgrey", "T2_debris_01_plate")
	piece.position = Vector3(0, -30, 60)
	piece.set_meta("debris_radius", 2.0)
	field.add_child(piece)
	var fs := _pack(field)
	fs.take_over_path(PROPS.T2_DEBRIS_PATH)
	_keep.append(fs)
	var st := PROPS.station(46.0, 3.0 * HS)
	var deb := st.get_node_or_null(PROPS.DEBRIS_NAME) if st != null else null
	_report(st != null and deb != null and st.get_meta("station_look", "") == "station" and deb.get_meta("station_look", "") == "meridian"
		and _painted(st)[0] == "station" and _painted(deb, true)[0] == "meridian",
		"A4P.station(): a neutral T2 cache takes the station profile, the Run 3 debris cache under it keeps the damper")
	if st != null:
		_free(st)


func _board(terrain: Dictionary, holes: Array, map: Dictionary) -> Node3D:
	var hexes := []
	for q in range(-6, 7):
		for r in range(-6, 7):
			if absi(q + r) <= 6:
				hexes.append({"q": q, "r": r})
	var m := map.duplicate()
	m["holes"] = holes
	var rules := StubRules.new()
	rules.v = {"hexes": hexes, "terrain": terrain, "units": [], "map": m}
	rules.w = {"seed": 7, "biome": {"rock": "stone", "planet": 0, "station": "rig"}}
	var board: Node3D = BOARD.new()
	root.add_child(board)
	board.build(rules)
	return board


# the world box of every mesh under `st` (debris left out), the check's own sum
func _box(st: Node3D) -> AABB:
	var box := AABB()
	var first := true
	for c in st.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		if PROPS.in_debris(mi, st):
			continue
		for i in 8:
			var p: Vector3 = mi.global_transform * mi.get_aabb().get_endpoint(i)
			if first:
				box = AABB(p, Vector3.ZERO)
				first = false
			else:
				box = box.expand(p)
	return box


# Blocker 3: the look bench's cam 26 aim follows the outpost's lift on the real board, and T2's own box
func _focus_checks() -> void:
	if not ResourceLoader.exists(PROPS.OUTPOST_PATH):
		# the outpost's size (station_size_check.gd), centred on its middle deck: the board lifts it by half its height
		var o := Node3D.new()
		var mi := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(28.4, 33.4, 18.6)
		mi.mesh = box
		o.add_child(mi)
		var os := _pack(o)
		os.take_over_path(PROPS.OUTPOST_PATH)
		_keep.append(os)
	var cases := [["ST1 3-hex cluster", {"0,0": "station", "1,0": "station", "0,1": "station"}, [], {"station": {"q": 0, "r": 0}, "stationR": 1}],
		["ST3 1-hex hole", {}, [{"kind": "station", "cells": [[0, 0]]}], {}]]
	for cs in cases:
		var board := _board(cs[1], cs[2], cs[3])
		var st: Node3D = null
		for n in board.find_children("*", "Node3D", true, false):
			if n.has_meta("station_T2"):
				st = n
				break
		var old_aim := Vector3(board.hex_world(0, 0).x, 0.0, board.hex_world(0, 0).z)
		var aim: Vector3 = BENCH.prop_focus26(board, old_aim)
		var ok := st != null and bool(st.get_meta("station_outpost", false))
		var wb := _box(st) if ok else AABB()
		var lift := PROPS.lift_outpost(st) if ok else 0.0
		ok = ok and wb.position.y > 0.0 and aim.distance_to(wb.get_center()) < 1e-2 and aim.y > 1.0 and absf(aim.y - old_aim.y) > 1.0
		_report(ok, "%s: cam 26 aims at the lifted outpost's centre y %.2f (lift %.2f, box %.2f to %.2f), not the hex plane" % [
			cs[0], aim.y, lift, wb.position.y, wb.end.y])
		board.free()
	# T2's own box, its drifting debris left out; the fallback when no station is drawn
	var t2 := _scene(["T2_painted_steel_trim"], ["T2_painted_hgrey"])
	t2.position = Vector3(5, 3, -2)
	(t2.get_node(PROPS.DEBRIS_NAME) as Node3D).position = Vector3(0, -30, 60)
	var holder := Node3D.new()
	holder.add_child(t2)
	t2.set_meta("station_T2", true)
	root.add_child(holder)
	var centre: Vector3 = BENCH.prop_focus26(holder, Vector3.ZERO)
	var empty := Node3D.new()
	var none: Vector3 = BENCH.prop_focus26(empty, Vector3(7, 0, 7))
	empty.free()
	_report(centre.is_equal_approx(Vector3(5, 3, -2)) and PROPS.visual_centre(t2).is_equal_approx(centre) and none == Vector3(7, 0, 7),
		"T2's cam 26 aim is its own box centre %s, its debris field left out; no station keeps the old aim" % str(centre))
	holder.free()
	# the bench: cam 170 keeps the cruiser midpoint, cam 26 takes prop_focus26 at its own height, file names unchanged
	var src := FileAccess.get_file_as_string("res://bench/look_bench.gd")
	_report(src.contains("await _prop_still(\"%s_%s\" % [st[0], tag], (centre + sp) * 0.5, [170])")
		and src.contains("var close := prop_focus26(board, (centre + sp) * 0.5)")
		and src.contains("await _prop_still(\"%s_%s\" % [st[0], tag], close, [26], true)")
		and src.contains("var name := \"%s__c%d.png\" % [item, int(r)]")
		and src.contains("cam.t = Vector3(focus.x, focus.y if keep_y else 0.0, focus.z)"),
		"look_bench.gd: cam 170 on the cruiser midpoint, cam 26 on the station at its height, <item>__c<cam>.png names kept")
