extends SceneTree
# Issue 3755 headless check: the campaign map's fleet marker draws each ship with its own faction's hull model.
# 1. A Sunward run with a captured Meridian h_dominion escort (Cinder yards, issue 41) resolves H10_23 for that escort,
#    not the Sunward battleship V17_37.
# 2. A plain Sunward fleet is unchanged: every marker ship resolves through the voidsworn row of the hull table.
# 3. The run faction still drives the marker's glow and light colour.
# 4. The placeholder guard still fires for a hull with no mapping (voidsworn|Battle-barge, the R1 fixture's old miss),
#    and a captured corsair c_boss on the marker resolves C19_51 with no placeholder.
# A fixture manifest maps every hull-table code to one small authored scene, so no godot/gen is needed.

const GUARD := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const HT := preload("res://render/hull_table.gd")
const ShipView := preload("res://render/ship_view.gd")
const PG := preload("res://render/placeholder_guard.gd")
const System := preload("res://ui/campaign/map3d_system.gd")

const FIXTURE_DIR := "user://check_3755_fixture"

var _fails := 0
var _checks := 0


func _init() -> void:
	GUARD.arm(self, "map_token_hull_faction_3755_check", 180.0)
	_run.call_deferred()


func _check(cond: bool, label: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + label)
	else:
		_fails += 1
		printerr("FAIL: " + label)


func _fixture() -> String:
	DirAccess.make_dir_recursive_absolute(FIXTURE_DIR)
	var root_n := Node3D.new()
	root_n.name = "TokenHullFixture"
	var bm := BoxMesh.new()
	bm.size = Vector3(1.0, 0.25, 0.35)
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, bm.get_mesh_arrays())
	var mi := MeshInstance3D.new()
	mi.name = "HullMesh"
	mi.mesh = am
	root_n.add_child(mi)
	mi.owner = root_n
	var ps := PackedScene.new()
	var hull_path := FIXTURE_DIR.path_join("hull.scn")
	var ok := ps.pack(root_n) == OK and ResourceSaver.save(ps, hull_path) == OK
	root_n.free()
	if not ok:
		return ""
	var ships := {}
	for code in HT.AI_HULLS.values():
		ships[str(code)] = {"res": hull_path}
	var manifest_path := FIXTURE_DIR.path_join("manifest.json")
	var f := FileAccess.open(manifest_path, FileAccess.WRITE)
	if f == null:
		return ""
	f.store_string(JSON.stringify({"ships": ships}))
	f.close()
	return manifest_path


func _token_codes(chart) -> Array:
	var t: Node3D = chart._make_token()
	var codes: Array = []
	for sv in chart._token_ships:
		codes.append(str(sv.code))
	var light_col: Color = chart._token_light.light_color if chart._token_light != null else Color.BLACK
	t.free()
	return [codes, light_col]


func _run() -> void:
	var manifest := _fixture()
	_check(manifest != "", "fixture manifest written")
	if manifest == "":
		_finish()
		return
	ShipView.clear_static()
	ShipView.manifest_path = manifest

	var c := Campaign.new()
	var err: String = c.load_tables()
	_check(err == "", "campaign tables load " + err)
	c.persist_on = false
	c.fixed_clock = true
	c.teaching_tips = false
	c.rng.rnd_seed(3755)
	c.newRun("vex", "voidsworn")
	c.mapScreen()
	var ui := CampaignUI.new()
	root.add_child(ui)
	ui.map_quality = "low"
	ui.bind(c)
	var chart = ui.map3d
	chart.set_quality("low")
	await process_frame
	chart.sync()
	var deadline := Time.get_ticks_msec() + 30000
	while chart.loading and Time.get_ticks_msec() < deadline:
		await process_frame
	_check(not chart.loading, "campaign map loads")

	var run_light: Color = System.look("voidsworn")["light"]

	# 2. plain Sunward fleet: every marker ship uses the voidsworn row
	var plain := _token_codes(chart)
	var plain_expected: Array = []
	var fs = c.flagshipOf()
	if fs != null:
		plain_expected.append(HT.code_for("voidsworn", str(c.HULLS[fs["tpl"]].get("cls", "Cruiser"))))
	var esc = c.RUN["fleet"].filter(func(x): return fs == null or x["uid"] != fs["uid"])
	esc = c.ssort(esc, func(a, b): return float(c.or_(c.HULLS[b["tpl"]].get("cp"), 1)) - float(c.or_(c.HULLS[a["tpl"]].get("cp"), 1)))
	for i in range(min(2, esc.size())):
		plain_expected.append(HT.code_for("voidsworn", str(c.HULLS[esc[i]["tpl"]].get("cls", "Frigate"))))
	_check(plain[0].size() > 0 and plain[0] == plain_expected,
		"plain Sunward fleet marker resolves the Sunward hulls %s (got %s)" % [str(plain_expected), str(plain[0])])
	_check(plain[1] == run_light, "plain Sunward marker light uses the run faction's colour")

	# 1. a captured Meridian h_dominion joins as the top escort
	_check(c.factionOfTpl("h_dominion") == "hegemony", "h_dominion belongs to the Meridian Directorate (hegemony)")
	_check(c.CINDER_PRIZES.has("h_dominion"), "h_dominion is a real Cinder yard prize")
	var dom: Dictionary = c.newShip("h_dominion")
	c.RUN["fleet"].append(dom)
	var cap := _token_codes(chart)
	_check(cap[0].has("H10_23"), "captured h_dominion in a Sunward fleet draws H10_23 (got %s)" % str(cap[0]))
	_check(not cap[0].has("V17_37"), "no Sunward battleship V17_37 stands in for the captured hull (got %s)" % str(cap[0]))
	_check(cap[1] == run_light, "the run faction still drives the marker light with a captured escort aboard")
	for i in range(1, cap[0].size()):
		if cap[0][i] != "H10_23":
			_check(plain[0].has(cap[0][i]), "the other marker ships keep their Sunward hulls (%s)" % cap[0][i])

	# 4. the R1 fixture's corsair c_boss on a Sunward fleet resolves the Battle-barge model, no placeholder
	c.RUN["fleet"].append(c.newShip("c_boss"))
	var pg0 := PG.count
	var boss := _token_codes(chart)
	_check(boss[0].has("C19_51"), "c_boss on a Sunward fleet draws its own corsair Battle-barge C19_51 (got %s)" % str(boss[0]))
	_check(PG.count == pg0, "no placeholder hull for c_boss once the marker uses each hull's own faction")

	# 4b. the placeholder guard still fires for a pair with no mapping
	var pg1 := PG.count
	var miss = chart._hull("voidsworn", "Battle-barge", 3.0)
	_check(PG.count == pg1 + 1 and PG.codes.has("voidsworn|Battle-barge"),
		"placeholder guard still notes voidsworn|Battle-barge (a hull with no mapping)")
	if miss != null:
		miss.free()
	# the expected guard hit is this check's own; clear it so the exit code is ours
	PG.count = 0
	PG.codes.clear()

	ui.queue_free()
	await process_frame
	_finish()


func _finish() -> void:
	DirAccess.remove_absolute(FIXTURE_DIR.path_join("hull.scn"))
	DirAccess.remove_absolute(FIXTURE_DIR.path_join("manifest.json"))
	DirAccess.remove_absolute(FIXTURE_DIR)
	ShipView.clear_static()
	print("map_token_hull_faction_3755_check: %d checks, %d failed" % [_checks, _fails])
	quit(1 if _fails > 0 else 0)
