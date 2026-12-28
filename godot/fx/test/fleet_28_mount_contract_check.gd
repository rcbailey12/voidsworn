extends SceneTree
# Issue 4993: 28 non-Anchor combat parent hulls + 15 shared variants (43 loadouts) mount contract gate.
const GUARD := preload("res://tools/ci/check_guard.gd")
const HT := preload("res://render/hull_table.gd")
const HULL := preload("res://fx/fx_hull.gd")
const FactionIds := preload("res://rules/faction_ids.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")
const BASELINE_EXCEPTIONS := {"V1b_r_23:4": "T2 authored on slot 2; gun_slot remaps to 4", "b_razor_s:1": "B21_11 flank_sacs guard skips off-bow tendril T",
	"b_razor_e:0": "B21_11 flank_sacs guard skips off-bow bioplasma T", "i_song_w:1": "I15_11 iris + fitted_weapon slot 2 reject slot 1 turret T", "h_interdictor_e:3": "H8_23 has 0 mounts for slot 3 flak T"}
const ARC_DIRS := {"F": [Vector3(1.0, 0.0, 0.0)], "P": [Vector3(0.0, 0.0, -1.0)], "S": [Vector3(0.0, 0.0, 1.0)], "T": [Vector3(1.0, 0.0, 0.0), Vector3(-1.0, 0.0, 0.0), Vector3(0.0, 0.0, -1.0), Vector3(0.0, 0.0, 1.0)]}
var failures := 0
func _init() -> void:
	GUARD.arm(self, "fleet_28_mount_contract_check", 120.0); process_frame.connect(_run, CONNECT_ONE_SHOT)
func _check(ok: bool, msg: String) -> void:
	if not ok: failures += 1; print("FAIL: " + msg)
func _add_iris(ship: Node3D, slot: int, pos: Vector3) -> String:
	var base: Array = []; base.resize(Mesh.ARRAY_MAX); base[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO, Vector3(0.0, 0.2, 0.0), Vector3(0.2, 0.0, 0.0)]); base[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK])
	var shapes: Array[Array] = [base.duplicate()]; var am := ArrayMesh.new(); am.add_blend_shape(&"IrisOpen"); am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, base, shapes)
	var mi := MeshInstance3D.new(); mi.name = "iris_%d" % slot; mi.mesh = am; mi.position = pos; ship.add_child(mi); return String(mi.name)
func _add_turret(ship: Node3D, idx: int, pos: Vector3, fwd: Vector3, ex: Dictionary, hp_name: String, hp_ex: Dictionary, bone: String) -> int:
	var meta := {"kind": "turret", "arc_lo": -180.0, "arc_hi": 180.0}; meta.merge(ex, true)
	var mount := Node3D.new(); mount.name = "turret_%d" % idx; mount.transform = Transform3D(Basis.looking_at(fwd, Vector3.UP), pos); mount.set_meta("extras", meta)
	if not bone.is_empty():
		var rig := Skeleton3D.new(); var bi: int = rig.add_bone(bone); rig.set_bone_rest(bi, Transform3D.IDENTITY); mount.add_child(rig)
	var hp := Node3D.new(); hp.name = hp_name; hp.position = Vector3(0.0, 0.0, -0.6); hp.set_meta("extras", hp_ex); mount.add_child(hp); ship.add_child(mount); return idx + 1
func _build_rig(code: String, weapons: Array, tur_count: int) -> Dictionary:
	var ship := Node3D.new(); root.add_child(ship); var box := BoxMesh.new(); box.size = Vector3(10.0, 2.0, 4.0); var am := ArrayMesh.new(); am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	var body := MeshInstance3D.new(); body.mesh = am; ship.add_child(body); var core := Node3D.new(); core.name = "hp_core"; ship.add_child(core)
	var raw_slots := {}; var tidx := 0; var flex: Array = {"B21_11": [0, "flank_sac", 32.0], "I15_11": [2, "weapon", 180.0], "I16_11": [1, "weapon", 180.0]}.get(code, []); var irises: Array = {"I15_11": [0, 1], "I16_11": [0]}.get(code, [])
	for s in weapons.size():
		var row: Array = weapons[s]; var w := str(row[0]); var arc := str(row[1])
		if code == "V1b_r_23" and s == 4:
			var t2 := {"slot": 2, "weapon": w, "socket": "T2"}; tidx = _add_turret(ship, tidx, Vector3(0.0, 1.6, 1.2), Vector3(1.0, 0.0, 0.0), t2, "hp_w2_%s_T_1" % w, t2, ""); continue
		raw_slots[s] = true
		if not flex.is_empty() and int(flex[0]) == s and str(flex[1]) == "flank_sac":
			for i in 2: tidx = _add_turret(ship, tidx, Vector3(0.0, 0.0, -2.0 if i == 0 else 2.0), Vector3(0.0, 0.0, -1.0 if i == 0 else 1.0), {"skin_bone": "SacAim", "skin_role": "flank_sac", "skin_yaw": float(flex[2]), "flank_seat": i + 1}, "hp_w%d_%s_%s_%d" % [s, w, arc, i], {}, "SacAim")
		elif (not flex.is_empty() and int(flex[0]) == s) or (arc == "T" and tur_count > 0):
			var fitted := not flex.is_empty() and int(flex[0]) == s; var tex := {"slot": s, "weapon": w}; var hex := {}
			if fitted: tex.merge({"skin_bone": "Aim", "skin_role": "weapon", "skin_yaw": float(flex[2])})
			elif code == "V1b_r_23" and s == 2: tex["socket"] = "T1"; hex = {"slot": 2, "weapon": w, "socket": "T1"}
			tidx = _add_turret(ship, tidx, Vector3(float(s) * 0.4 - 0.8, 1.6, 0.0), Vector3(1.0, 0.0, 0.0), tex, "hp_w%d_%s_%s_0" % [s, w, arc], hex, "Aim" if fitted else "")
		elif arc == "T":
			var bases: Array[Basis] = [Basis(Vector3(0.0, 1.0, 0.0), Vector3(0.0, 0.0, -1.0), Vector3(-1.0, 0.0, 0.0)), Basis(Vector3(0.0, 1.0, 0.0), Vector3(0.0, 0.0, 1.0), Vector3(1.0, 0.0, 0.0))]
			for i in 2:
				var hp := Node3D.new(); hp.name = "hp_w%d_%s_T_%d" % [s, w, i]; hp.transform = Transform3D(bases[i], Vector3(0.0, 1.1, 0.0)); ship.add_child(hp)
		else:
			var fp: Array = {"F": [Vector3(1.0, 0.0, 0.0), Vector3(5.0, 0.0, 0.0)], "P": [Vector3(0.0, 0.0, -1.0), Vector3(0.0, 0.0, -2.0)], "S": [Vector3(0.0, 0.0, 1.0), Vector3(0.0, 0.0, 2.0)]}.get(arc, [Vector3(1.0, 0.0, 0.0), Vector3(5.0, 0.0, 0.0)])
			var pos := fp[1] as Vector3; var hp := Node3D.new(); hp.name = "hp_w%d_%s_%s_0" % [s, w, arc]; hp.transform = Transform3D(Basis.looking_at(fp[0] as Vector3, Vector3.UP), pos)
			if s in irises: hp.set_meta("extras", {"iris": _add_iris(ship, s, pos), "iris_exit": [0.0, 0.0, 0.0]})
			ship.add_child(hp)
	return {"ship": ship, "body": body, "raw_slots": raw_slots}
func _sweep(hull: HULL, tpl: String, weapons: Array, is_parent: bool, found: Dictionary) -> void:
	for s in weapons.size():
		var row: Array = weapons[s]; var w := str(row[0]); var arc := str(row[1]); var dirs: Array = ARC_DIRS.get(arc, []); var hp_hits := 0; var skips := 0
		_check(not dirs.is_empty(), "%s slot %d unknown arc %s" % [tpl, s, arc])
		for d_v in dirs:
			var shots: Array = hull.guns(s, w, (d_v as Vector3) * 40.0, 1); var m: Dictionary = shots[0] if not shots.is_empty() and shots[0] is Dictionary else {}
			if m.is_empty(): skips += 1
			elif str(m.get("src", "")) == "hp": hp_hits += 1
		if is_parent: _check(skips == 0 and hp_hits == dirs.size(), "%s slot %d (%s %s) hp=%d/%d skips=%d" % [tpl, s, w, arc, hp_hits, dirs.size(), skips])
		elif skips > 0: found["%s:%d" % [tpl, s]] = "skip (%s %s)" % [w, arc]
		elif hp_hits == 0: found["%s:%d" % [tpl, s]] = "no_hp (%s %s)" % [w, arc]
func _audit_fleet() -> Vector3i:
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json"))
	_check(raw is Dictionary and (raw as Dictionary).get("tables") is Dictionary, "tables.json parses")
	if failures > 0: return Vector3i.ZERO
	var hulls: Dictionary = ((raw as Dictionary)["tables"] as Dictionary).get("HULLS", {}); var reviewed: Dictionary = HT.reviewed_ships(); var parents := {}; var by_code := {}; var anchors := 0; var shared_n := 0
	for tpl_k in hulls:
		var tpl := str(tpl_k); var h: Dictionary = hulls[tpl]; var cls := str(h.get("cls", ""))
		if cls == "Squadron": continue
		var fac := FactionIds.canon(str(h.get("fac", ""))); var code := HT.template_code(fac, cls, tpl, reviewed)
		_check(not code.is_empty() and reviewed.has(code), "%s resolves to manifest code %s" % [tpl, code])
		if code in ["V17_37", "H10_23", "E15", "C19_51", "I8_37", "B22_11"]: anchors += 1; continue
		if h.has("variant") and not reviewed.has(tpl):
			shared_n += 1; var list: Array = by_code.get(code, []); list.append({"tpl": tpl, "h": h}); by_code[code] = list
		else: _check(not parents.has(code), "unique primary template for %s" % code); parents[code] = {"tpl": tpl, "h": h}
	_check(anchors == 6 and parents.size() == 28 and shared_n == 15, "roster 6 anchors + 28 parents + 15 shared (got %d/%d/%d)" % [anchors, parents.size(), shared_n])
	_check(HULL.gun_slot("V1b_r_23", {"socket": "T2"}, 2) == 4 and HULL.gun_slot("V1b_r_23", {"socket": "T1"}, 2) == 2 and HULL.gun_slot("V18_51", {"socket": "T2"}, 2) == 2, "V1b_r_23 slot 4 shim")
	var found := {}; var p_codes: Array = parents.keys(); p_codes.sort()
	for c_item in p_codes:
		var code := str(c_item); var pe: Dictionary = parents[code]; var tpl := str(pe["tpl"]); var h: Dictionary = pe["h"]; var m: Dictionary = reviewed[code]; var hp: Dictionary = m.get("hardpoints", {}); var weapons: Array = h.get("w", [])
		var fac := FactionIds.canon(str(h.get("fac", ""))); var cls := str(h.get("cls", ""))
		_check(FactionIds.canon(str(m.get("faction", ""))) == fac and str(m.get("cls", "")) == cls and str(m.get("game_ship", "")) == tpl and is_equal_approx(float(m.get("length_world", 0.0)), HT.length_for(code, cls)), "%s manifest identity/length" % code)
		_check(int(hp.get("core", 0)) == 1 and int(hp.get("engine", 0)) >= 1 and int(hp.get("rcs", 0)) >= 2 and int(hp.get("board", 0)) == 2 and int(hp.get("breach", 0)) >= 1 and int(hp.get("gun", 0)) >= weapons.size() and (int(h.get("hangar", 0)) == 0 or int(hp.get("bay", 0)) >= 1), "%s manifest hardpoints" % code)
		var rig := _build_rig(code, weapons, int(m.get("turrets", 0))); var ship := rig["ship"] as Node3D; var raw_slots: Dictionary = rig["raw_slots"]
		for s in weapons.size():
			if not raw_slots.has(s): found["%s:%d" % [code, s]] = "raw_missing_slot"
		var hull := HULL.new(); hull.code = code; hull.analyse(ship, [rig["body"] as MeshInstance3D], 0); _sweep(hull, tpl, weapons, true, found)
		for sv_item in (by_code.get(code, []) as Array):
			var sv: Dictionary = sv_item; var sv_h: Dictionary = sv["h"]; var sv_tpl := str(sv["tpl"])
			_check(str(sv_h.get("base", "")) == tpl and FactionIds.canon(str(sv_h.get("fac", ""))) == fac, "%s base/faction matches %s" % [sv_tpl, tpl]); _sweep(hull, sv_tpl, sv_h.get("w", []) as Array, false, found)
		hull = null; ship.free()
	for k in found: _check(BASELINE_EXCEPTIONS.has(str(k)), "unallowlisted mount break %s: %s" % [str(k), str(found[k])])
	for k in BASELINE_EXCEPTIONS: _check(found.has(str(k)), "stale allowlist entry (remove from BASELINE_EXCEPTIONS): %s" % str(k))
	return Vector3i(parents.size(), shared_n, found.size())
func _run() -> void:
	var c := _audit_fleet(); STATIC_CACHES.clear_all()
	await process_frame
	print("FLEET_28_MOUNT_CONTRACT %s: %d parents + %d shared = %d loadouts, %d baseline exceptions, %d failures" % ["PASS" if failures == 0 else "FAIL", c.x, c.y, c.x + c.y, c.z, failures]); quit(0 if failures == 0 else 1)
