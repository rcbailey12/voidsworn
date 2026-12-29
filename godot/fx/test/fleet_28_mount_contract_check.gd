extends SceneTree
# Issue 4993: 28 non-Anchor combat parent hulls + 15 shared variants (43 loadouts) mount contract gate.
const GUARD := preload("res://tools/ci/check_guard.gd")
const HT := preload("res://render/hull_table.gd")
const HULL := preload("res://fx/fx_hull.gd")
const FactionIds := preload("res://rules/faction_ids.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")
# Pinned from installed combat GLBs: code -> [manifest gun count, manifest turret count, [[raw_slot, weapon, arc, kind], ...]]
# kind: f=fixed, o=fixed omni T, i=iris, t=360 turret, t1/t2=360 turret w/ socket T1/T2, tp/ts=port/stbd broadside turret, s=flank_sac, w=fitted_weapon.
const PARENT_MOUNTS := {
	"B16_23": [8, 4, [[0, "bioplasma", "F", "f"], [1, "bioplasma", "F", "f"], [2, "tendril", "T", "t"], [3, "spores", "T", "t"]]], "B19_11": [3, 1, [[0, "bioplasma", "F", "f"], [1, "tendril", "T", "t"]]],
	"B20_11": [4, 0, [[0, "bioplasma", "T", "o"], [1, "bioplasma", "F", "f"], [2, "torp", "F", "f"]]], "B21_11": [8, 6, [[0, "tendril", "T", "s"], [1, "tendril", "F", "f"], [2, "bioplasma", "F", "f"]]],
	"C13s_23": [2, 1, [[0, "autocannon", "T", "t"]]], "C14s_23": [7, 2, [[0, "torp", "F", "f"], [1, "scatter", "T", "t"]]],
	"C15s_23": [18, 6, [[0, "scatter", "P", "tp"], [1, "scatter", "S", "ts"], [2, "torp", "F", "f"], [3, "flak", "T", "t"]]], "C16s_23": [4, 2, [[0, "turret", "T", "t"], [1, "turret", "T", "t"]]],
	"D20_23": [3, 0, [[0, "nlance", "F", "f"], [1, "torp", "F", "f"]]], "D21_23": [7, 3, [[0, "gauss", "T", "t"], [1, "gauss", "T", "t"], [2, "doom", "F", "f"], [3, "gsentry", "T", "t"]]],
	"D22_23": [10, 3, [[0, "gauss", "T", "t"], [1, "gauss", "T", "t"], [2, "doom", "F", "f"], [3, "flak", "T", "t"]]], "D9_23": [2, 1, [[0, "gauss", "T", "t"]]],
	"H4_11": [9, 4, [[0, "hturbo", "P", "tp"], [1, "hturbo", "S", "ts"], [2, "turbo", "T", "t"], [3, "ion", "F", "f"], [4, "flak", "T", "t"]]], "H7_23": [5, 1, [[0, "laser", "F", "f"], [1, "flak", "T", "t"]]],
	"H8_23": [5, 1, [[0, "ion", "F", "f"], [1, "turbo", "T", "t"], [2, "torp", "F", "f"]]], "H9_23": [5, 2, [[0, "turbo", "T", "t"], [1, "turbo", "T", "t"], [2, "ion", "F", "f"]]],
	"I11_37": [4, 0, [[0, "shard", "F", "f"], [1, "startorp", "F", "f"]]], "I14_23": [3, 0, [[0, "shard", "F", "f"]]],
	"I15_11": [3, 1, [[0, "pulsar", "F", "i"], [1, "pulsar", "F", "i"], [2, "turret", "T", "w"]]], "I16_11": [2, 1, [[0, "pulsar", "F", "i"], [1, "turret", "T", "w"]]],
	"V14_23": [7, 2, [[0, "autocannon", "F", "f"], [1, "flak", "T", "t"]]], "V15_37": [4, 2, [[0, "torp", "F", "f"], [1, "turret", "T", "t"]]],
	"V16_37": [9, 0, [[0, "battery", "P", "f"], [1, "battery", "S", "f"], [2, "lance", "F", "f"]]], "V18_51": [6, 4, [[0, "turret", "T", "t"], [1, "flak", "T", "t"]]],
	"V1b_r_23": [16, 4, [[0, "hbattery", "P", "f"], [1, "hbattery", "S", "f"], [2, "turret", "T", "t1"], [2, "turret", "T", "t2"], [3, "flak", "T", "t"]]], "d_harvester_t": [5, 3, [[0, "gauss", "T", "t"], [1, "doom", "T", "t"], [2, "gsentry", "T", "t"]]],
	"d_jackal_h": [5, 1, [[0, "nlance", "F", "f"], [1, "torp", "F", "f"], [2, "gsentry", "T", "t"]]], "d_scythe_s": [4, 2, [[0, "gauss", "T", "t"], [1, "gsentry", "T", "t"]]],
}
# Exact per-bearing outcome signatures (F,A,P,S order for T): h=hp, r=ray, s=skip; plus raw_missing_slot for V1b_r_23 slot 4.
const BASELINE_EXCEPTIONS := {
	"V1b_r_23:4": "raw_missing_slot", "b_razor_e:0": "hrrr", "h_picket_i:0": "hrrr",
	"h_interdictor_e:3": "rrrr", "i_song_w:0": "hrrr", "vs_penitent_g:2": "hrhh", "vs_penitent_l:2": "hrhh",
}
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
func _build_rig(mounts: Array) -> Dictionary:
	var ship := Node3D.new(); root.add_child(ship); var box := BoxMesh.new(); box.size = Vector3(10.0, 2.0, 4.0); var am := ArrayMesh.new(); am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	var body := MeshInstance3D.new(); body.mesh = am; ship.add_child(body); var core := Node3D.new(); core.name = "hp_core"; ship.add_child(core); var tidx := 0
	for m_v in mounts:
		var spec: Array = m_v; var s := int(spec[0]); var w := str(spec[1]); var arc := str(spec[2]); var kind := str(spec[3])
		if kind == "s":
			for i in 2: tidx = _add_turret(ship, tidx, Vector3(0.0, 0.0, -2.0 if i == 0 else 2.0), Vector3(0.0, 0.0, -1.0 if i == 0 else 1.0), {"skin_bone": "SacAim", "skin_role": "flank_sac", "skin_yaw": 32.0, "flank_seat": i + 1}, "hp_w%d_%s_%s_%d" % [s, w, arc, i], {}, "SacAim")
		elif kind in ["t", "t1", "t2", "tp", "ts", "w"]:
			var tex := {"slot": s, "weapon": w}; var hex := {}; var fwd := Vector3(1.0, 0.0, 0.0)
			if kind == "w": tex.merge({"skin_bone": "Aim", "skin_role": "weapon", "skin_yaw": 180.0})
			elif kind == "tp": tex["arc_lo"] = 30.0; tex["arc_hi"] = 150.0; fwd = Vector3(0.0, 0.0, -1.0)
			elif kind == "ts": tex["arc_lo"] = -150.0; tex["arc_hi"] = -30.0; fwd = Vector3(0.0, 0.0, 1.0)
			elif kind in ["t1", "t2"]:
				var sock := kind.to_upper(); tex["socket"] = sock; hex = {"slot": s, "weapon": w, "socket": sock}
			tidx = _add_turret(ship, tidx, Vector3(float(tidx) * 0.4 - 0.8, 1.6, 0.0), fwd, tex, "hp_w%d_%s_%s_%d" % [s, w, arc, tidx], hex, "Aim" if kind == "w" else "")
		elif kind == "o":
			var bases: Array[Basis] = [Basis(Vector3(0.0, 1.0, 0.0), Vector3(0.0, 0.0, -1.0), Vector3(-1.0, 0.0, 0.0)), Basis(Vector3(0.0, 1.0, 0.0), Vector3(0.0, 0.0, 1.0), Vector3(1.0, 0.0, 0.0))]
			for i in 2:
				var hp := Node3D.new(); hp.name = "hp_w%d_%s_T_%d" % [s, w, i]; hp.transform = Transform3D(bases[i], Vector3(0.0, 1.1, 0.0)); ship.add_child(hp)
		else:
			var fp: Array = {"F": [Vector3(1.0, 0.0, 0.0), Vector3(5.0, 0.0, 0.0)], "P": [Vector3(0.0, 0.0, -1.0), Vector3(0.0, 0.0, -2.0)], "S": [Vector3(0.0, 0.0, 1.0), Vector3(0.0, 0.0, 2.0)]}.get(arc, [Vector3(1.0, 0.0, 0.0), Vector3(5.0, 0.0, 0.0)])
			var pos := fp[1] as Vector3; var hp := Node3D.new(); hp.name = "hp_w%d_%s_%s_0" % [s, w, arc]; hp.transform = Transform3D(Basis.looking_at(fp[0] as Vector3, Vector3.UP), pos)
			if kind == "i": hp.set_meta("extras", {"iris": _add_iris(ship, s, pos), "iris_exit": [0.0, 0.0, 0.0]})
			ship.add_child(hp)
	return {"ship": ship, "body": body}
func _check_glb(code: String, pin: Array) -> int:
	var glb := "res://assets/ships/%s/%s.glb" % [code, code]
	if not FileAccess.file_exists(glb): return 0
	var f := FileAccess.open(glb, FileAccess.READ)
	_check(f != null, "%s real glb opens" % code)
	if f == null: return 0
	var magic: int = f.get_32(); f.seek(12); var jlen: int = f.get_32(); var jtype: int = f.get_32()
	var g: Variant = JSON.parse_string(f.get_buffer(jlen).get_string_from_utf8()) if magic == 0x46546C67 and jtype == 0x4E4F534A else null
	_check(g is Dictionary and (g as Dictionary).get("nodes") is Array, "%s real glb json parses" % code)
	if not (g is Dictionary and (g as Dictionary).get("nodes") is Array): return 0
	var nodes: Array = (g as Dictionary)["nodes"]; var gun_re := RegEx.create_from_string("^hp_w(\\d+)_([A-Za-z0-9_]+)_([FTPS])_(\\d+)$"); var tur_re := RegEx.create_from_string("^turret_(\\d+)$")
	var parent_of := {}; var tur_ex := {}; var gun_n := 0; var glb_sigs := {}; var glb_socks := {}
	for i in nodes.size():
		var nd: Dictionary = nodes[i]; var nm := str(nd.get("name", "")); var ex: Variant = nd.get("extras", {}); var d: Dictionary = ex as Dictionary if ex is Dictionary else {}
		for c in (nd.get("children", []) as Array): parent_of[int(c)] = i
		if nm.begins_with("turret_") and (tur_re.search(nm) != null or str(d.get("kind", "")) == "turret"): tur_ex[i] = d
	for i in nodes.size():
		var nd: Dictionary = nodes[i]; var m := gun_re.search(str(nd.get("name", "")))
		if m == null: continue
		gun_n += 1; var ex: Variant = nd.get("extras", {}); var d: Dictionary = ex as Dictionary if ex is Dictionary else {}
		var p: int = int(parent_of.get(i, -1)); var td: Dictionary = {}
		while p >= 0:
			if tur_ex.has(p): td = tur_ex[p]; break
			p = int(parent_of.get(p, -1))
		var s := int(d.get("slot", int(m.get_string(1)))); var w := str(d.get("weapon", m.get_string(2))); var arc := str(d.get("arc", m.get_string(3)))
		var k := "w" if str(td.get("skin_role", "")) == "weapon" else ("s" if td.has("skin_bone") else ("tp" if not td.is_empty() and float(td.get("arc_lo", -180.0)) > 0.0 else ("ts" if not td.is_empty() and float(td.get("arc_hi", 180.0)) < 0.0 else ("t" if not td.is_empty() else ("i" if d.has("iris") and d.has("iris_exit") else ("o" if arc == "T" else "f"))))))
		glb_sigs["%d|%s|%s|%s" % [s, w, arc, k]] = true; var sock := str(d.get("socket", td.get("socket", "")))
		if not sock.is_empty(): glb_socks["%d|%s|%s|%s" % [s, w, arc, sock]] = true
	var pin_sigs := {}; var sock_ok := true
	for r_v in (pin[2] as Array):
		var r: Array = r_v; var rk := str(r[3]); var bk := "t" if rk in ["t1", "t2"] else rk
		pin_sigs["%d|%s|%s|%s" % [int(r[0]), str(r[1]), str(r[2]), bk]] = true
		if rk in ["t1", "t2"] and not glb_socks.has("%d|%s|%s|%s" % [int(r[0]), str(r[1]), str(r[2]), rk.to_upper()]): sock_ok = false
	_check(gun_n == int(pin[0]) and tur_ex.size() == int(pin[1]) and glb_sigs == pin_sigs and sock_ok, "%s real glb matches pinned PARENT_MOUNTS" % code); return 1
func _sweep(hull: HULL, tpl: String, weapons: Array, is_parent: bool, found: Dictionary) -> void:
	for s in weapons.size():
		var row: Array = weapons[s]; var w := str(row[0]); var arc := str(row[1]); var dirs: Array = ARC_DIRS.get(arc, []); var sig := ""
		_check(not dirs.is_empty(), "%s slot %d unknown arc %s" % [tpl, s, arc])
		for d_v in dirs:
			var shots: Array = hull.guns(s, w, (d_v as Vector3) * 40.0, 1); var m: Dictionary = shots[0] if not shots.is_empty() and shots[0] is Dictionary else {}
			var src := str(m.get("src", ""))
			sig += "s" if m.is_empty() else ("h" if src == "hp" else ("b" if src == "bow" else ("c" if src == "centre" else "r")))
		var want := "h".repeat(dirs.size())
		if is_parent: _check(sig == want, "%s slot %d (%s %s) bearings=%s want=%s" % [tpl, s, w, arc, sig, want])
		elif sig != want: found["%s:%d" % [tpl, s]] = sig
func _audit_fleet() -> Vector4i:
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json"))
	_check(raw is Dictionary and (raw as Dictionary).get("tables") is Dictionary, "tables.json parses")
	if failures > 0: return Vector4i.ZERO
	var hulls: Dictionary = ((raw as Dictionary)["tables"] as Dictionary).get("HULLS", {}); var reviewed: Dictionary = HT.reviewed_ships(); var parents := {}; var by_code := {}; var anchors := 0; var shared_n := 0; var glb_n := 0
	for tpl_k in hulls:
		var tpl := str(tpl_k); var h: Dictionary = hulls[tpl]; var cls := str(h.get("cls", ""))
		if cls == "Squadron": continue
		var fac := FactionIds.canon(str(h.get("fac", ""))); var code := HT.template_code(fac, cls, tpl, reviewed)
		_check(not code.is_empty() and reviewed.has(code), "%s resolves to manifest code %s" % [tpl, code])
		if code in ["V17_37", "H10_23", "E15", "C19_51", "I8_37", "B22_11"]: anchors += 1; continue
		if h.has("variant") and not reviewed.has(tpl):
			shared_n += 1; var list: Array = by_code.get(code, []); list.append({"tpl": tpl, "h": h}); by_code[code] = list
		else: _check(not parents.has(code), "unique primary template for %s" % code); parents[code] = {"tpl": tpl, "h": h}
	_check(anchors == 6 and parents.size() == 28 and shared_n == 15 and PARENT_MOUNTS.size() == 28, "roster 6 anchors + 28 parents + 15 shared (got %d/%d/%d)" % [anchors, parents.size(), shared_n])
	_check(HULL.gun_slot("V1b_r_23", {"socket": "T2"}, 2) == 4 and HULL.gun_slot("V1b_r_23", {"socket": "T1"}, 2) == 2 and HULL.gun_slot("V18_51", {"socket": "T2"}, 2) == 2, "V1b_r_23 slot 4 shim")
	var found := {}; var p_codes: Array = parents.keys(); p_codes.sort()
	for c_item in p_codes:
		var code := str(c_item); var pe: Dictionary = parents[code]; var tpl := str(pe["tpl"]); var h: Dictionary = pe["h"]; var m: Dictionary = reviewed[code]; var hp: Dictionary = m.get("hardpoints", {}); var weapons: Array = h.get("w", [])
		var fac := FactionIds.canon(str(h.get("fac", ""))); var cls := str(h.get("cls", "")); _check(PARENT_MOUNTS.has(code), "%s pinned in PARENT_MOUNTS" % code)
		if not PARENT_MOUNTS.has(code): continue
		var pin: Array = PARENT_MOUNTS[code]; var mounts: Array = pin[2]
		_check(FactionIds.canon(str(m.get("faction", ""))) == fac and str(m.get("cls", "")) == cls and str(m.get("game_ship", "")) == tpl and is_equal_approx(float(m.get("length_world", 0.0)), HT.length_for(code, cls)), "%s manifest identity/length" % code)
		_check(int(hp.get("core", 0)) == 1 and int(hp.get("engine", 0)) >= 1 and int(hp.get("rcs", 0)) >= 2 and int(hp.get("board", 0)) == 2 and int(hp.get("breach", 0)) >= 1 and int(hp.get("gun", 0)) == int(pin[0]) and int(m.get("turrets", 0)) == int(pin[1]) and (int(h.get("hangar", 0)) == 0 or int(hp.get("bay", 0)) >= 1), "%s manifest hardpoints/counts" % code)
		var raw_slots := {}; var eff_slots := {}; var rule_slots := {}
		for mv in mounts:
			var sp: Array = mv; var raw_s := int(sp[0]); var wa := "%s:%s" % [str(sp[1]), str(sp[2])]; var rk := str(sp[3])
			raw_slots[raw_s] = wa
			var eff_s: int = HULL.gun_slot(code, {"socket": rk.to_upper()} if rk in ["t1", "t2"] else {}, raw_s)
			_check(not eff_slots.has(eff_s), "%s duplicate effective slot %d" % [code, eff_s]); eff_slots[eff_s] = wa
		for s in weapons.size():
			var wr: Array = weapons[s]; var want_wa := "%s:%s" % [str(wr[0]), str(wr[1])]; rule_slots[s] = want_wa
			if not raw_slots.has(s): found["%s:%d" % [code, s]] = "raw_missing_slot"
			elif str(raw_slots[s]) != want_wa: found["%s:%d" % [code, s]] = "raw_mismatch(%s!=%s)" % [str(raw_slots[s]), want_wa]
		_check(eff_slots == rule_slots, "%s effective slots %s != rules %s" % [code, str(eff_slots), str(rule_slots)])
		glb_n += _check_glb(code, pin)
		var rig := _build_rig(mounts); var ship := rig["ship"] as Node3D; var hull := HULL.new(); hull.code = code; hull.analyse(ship, [rig["body"] as MeshInstance3D], 0); _sweep(hull, tpl, weapons, true, found)
		for sv_item in (by_code.get(code, []) as Array):
			var sv: Dictionary = sv_item; var sv_h: Dictionary = sv["h"]; var sv_tpl := str(sv["tpl"])
			_check(str(sv_h.get("base", "")) == tpl and FactionIds.canon(str(sv_h.get("fac", ""))) == fac, "%s base/faction matches %s" % [sv_tpl, tpl]); _sweep(hull, sv_tpl, sv_h.get("w", []) as Array, false, found)
		if code == "I15_11":
			hull.jam_turret(0, 0.0, 0.0, 1.0)
			_check(hull.guns(1, "turret", Vector3(-40.0, 0.0, 0.0), 1) == [{}], "i_song_w:1 jammed fitted socket skips cleanly")
		hull = null; ship.free()
	for k in found: _check(BASELINE_EXCEPTIONS.has(str(k)) and str(BASELINE_EXCEPTIONS[str(k)]) == str(found[k]), "mount break %s=%s (expected %s)" % [str(k), str(found[k]), str(BASELINE_EXCEPTIONS.get(str(k), "none"))])
	for k in BASELINE_EXCEPTIONS: _check(found.has(str(k)), "stale allowlist entry (remove from BASELINE_EXCEPTIONS): %s" % str(k))
	return Vector4i(parents.size(), shared_n, found.size(), glb_n)
func _run() -> void:
	var c := _audit_fleet(); STATIC_CACHES.clear_all()
	await process_frame
	print("FLEET_28_MOUNT_CONTRACT %s: %d parents + %d shared = %d loadouts (%d real glbs), %d baseline exceptions, %d failures" % ["PASS" if failures == 0 else "FAIL", c.x, c.y, c.x + c.y, c.w, c.z, failures]); quit(0 if failures == 0 else 1)
