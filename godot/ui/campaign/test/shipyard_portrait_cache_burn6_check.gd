extends SceneTree
## Issue 4588 (BURN-6 Tier 1 Fix 3): a ship picture that is already made, or is being made, costs no scene load.
##   1. Control: the counting loader below sees every read of a hull file, and nothing else keeps a hull loaded.
##   2. Ready: five more asks for a card, top-down or fleet picture return the kept picture with 0 loads.
##   3. Pending: a second ask in the same frame shares the running capture with 0 loads.
##   4. New: a picture not made yet still draws the real hull, and reads its file once, not twice.
##   5. Broken or missing: still no picture, so the caller falls back to its silhouette.
##   6. The real Shipyard page: rebuilding it, as every yard press does, loads no hull that is on sale.
## Headless makes no yard pictures, so 2 and 3 put one in the shared cache first. In a window 2 to 4 and 6 use real captures.

const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Tips := preload("res://ui/campaign/campaign_tips.gd")
const YardPage := preload("res://ui/campaign/shipyard.gd")
const Yard := preload("res://ui/campaign/shipyard_portrait.gd")
const Fleet := preload("res://ui/campaign/fleet_portrait.gd")
const ShipView := preload("res://render/ship_view.gd")
const HullTable := preload("res://render/hull_table.gd")
const StaticCaches := preload("res://render/static_caches.gd")

const PIXELS := Vector2i(280, 80)
const KINDS := ["card", "topdown", "fleet"]
const FLEET_TPLS := ["warden", "ascendant"]
const SALE_TPLS := ["penitent", "harrow", "cathedral"]

var C := Campaign.new()
var fails := 0
var spy := LoadSpy.new()
var windowed := DisplayServer.get_name() != "headless"


## Stands first in Godot's loader list, counts each read of a watched file, then hands it on to the normal loader.
class LoadSpy extends ResourceFormatLoader:
	var reads := {}   # watched path -> number of reads from disk

	func total() -> int:
		return reads.values().reduce(func(sum: int, n: int) -> int: return sum + n, 0)

	func reset() -> void:
		for path in reads:
			reads[path] = 0

	func _get_recognized_extensions() -> PackedStringArray: return PackedStringArray(["scn"])
	func _handles_type(_type: StringName) -> bool: return true
	func _recognize_path(path: String, _type: StringName) -> bool: return reads.has(path)
	func _exists(path: String) -> bool: return FileAccess.file_exists(path)
	func _load(path: String, _original: String, _threads: bool, _cache_mode: int) -> Variant:
		reads[path] += 1
		return null


func _initialize() -> void: _run.call_deferred()


func _run() -> void:
	var err := C.load_tables()
	if not err.is_empty(): printerr(err); quit(1); return
	C.fixed_clock = true
	C.seed_rng(4588)
	C.newRun("vex", "sunward")
	var manifest := ShipView.manifest()
	var saved := manifest.duplicate(true)
	manifest.clear()
	manifest["ships"] = {}
	for tpl: String in FLEET_TPLS + SALE_TPLS:
		var code := _code(tpl)
		if not manifest["ships"].has(code):
			manifest["ships"][code] = {"res": _hull_file(code), "src": "burn6 fixture " + code}
			spy.reads[_path(code)] = 0
	ResourceLoader.add_resource_format_loader(spy, true)

	_check_control()
	await _check_new()
	_check_ready()
	_check_broken()
	await _check_page()

	ResourceLoader.remove_resource_format_loader(spy)
	for path: String in spy.reads:
		DirAccess.remove_absolute(path)
	manifest.clear()
	manifest.merge(saved)
	StaticCaches.clear_all()
	print("Shipyard portrait cache burn6: " + ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(1 if fails > 0 else 0)


func _check_control() -> void:
	var path := _path(_code("warden"))
	for i in 2:
		check(load(path) is PackedScene, "control read %d opens the hull" % (i + 1))
	check(spy.reads[path] == 2, "control: an unheld hull is read from disk on every load (%d of 2)" % spy.reads[path])


func _check_new() -> void:
	_forget()
	for kind: String in (KINDS if windowed else ["fleet"]):
		var ship: Dictionary = C.newShip("warden")
		var path := _path(_code("warden"))
		spy.reset()
		var art := _ask(kind, ship)
		check(art["installed"] and not bool(art["cached"]) and art["viewport"] is SubViewport, kind + " new picture draws live")
		check(spy.reads[path] == 1, "%s new picture reads its hull once (%d)" % [kind, spy.reads[path]])
		var view := (art["viewport"] as Node).find_child("hull_pivot", true, false).get_parent() as ShipView
		check(view.hull_res == path and not view.meshes.is_empty(), kind + " new picture shows the installed hull")
		if windowed:
			for i in 6: await process_frame
			var again := _ask(kind, ship)
			var img: Image = (again["texture"] as Texture2D).get_image()
			check(bool(again["cached"]) and img.get_pixelv(PIXELS / 2) != img.get_pixel(0, 0), kind + " picture is captured with the ship in it")
			check(spy.reads[path] == 1, kind + " captured picture needs no second read")


func _check_ready() -> void:
	for kind: String in KINDS:
		_forget()
		var arts := {}
		for tpl: String in FLEET_TPLS + SALE_TPLS:
			var img := Image.create_empty(4, 4, false, Image.FORMAT_RGBA8)
			arts[tpl] = ImageTexture.create_from_image(img)
			Yard.put_cached(Yard.cache_key(kind, tpl, _code(tpl), PIXELS), arts[tpl])
		spy.reset()
		var same := true
		for press in 5:
			for tpl: String in arts:
				var art := _ask(kind, C.newShip(tpl))
				same = same and art["installed"] and art["texture"] == arts[tpl] and bool(art.get("cached", false)) and art["code"] == _code(tpl)
		check(same, kind + " ready pictures come back unchanged")
		check(spy.total() == 0, "%s: 5 presses with ready pictures load 0 scenes (%d)" % [kind, spy.total()])

		_forget()
		var vp := SubViewport.new()
		root.add_child(vp)
		var first := {"code": _code("warden"), "installed": true, "texture": vp.get_texture(), "viewport": vp, "cached": false}
		Yard._schedule_snapshot(Yard.cache_key(kind, "warden", _code("warden"), PIXELS), vp, first)
		spy.reset()
		var shared := _ask(kind, C.newShip("warden"))
		check(shared["installed"] and shared.get("viewport") == vp and Yard.pending_count() == 1, kind + " second ask shares the running capture")
		check(spy.total() == 0, "%s: sharing a running capture loads 0 scenes (%d)" % [kind, spy.total()])
		_forget()


func _check_broken() -> void:
	_forget()
	var ships: Dictionary = ShipView.manifest()["ships"]
	var code := _code("warden")
	var good: Dictionary = ships[code]
	var broken := "user://burn6_4588_broken.scn"
	var file := FileAccess.open(broken, FileAccess.WRITE)
	file.store_string("not a scene")
	file.close()
	for path: String in [broken, "user://burn6_4588_absent.scn"]:
		ships[code] = {"res": path, "src": path}
		for kind: String in KINDS:
			Engine.print_error_messages = false   # the unreadable file is the point of this case
			var art := _ask(kind, C.newShip("warden"))
			Engine.print_error_messages = true
			check(not art["installed"] and art["texture"] == null and art["code"] == code, "%s has no picture for %s" % [kind, path.get_file()])
	check(Yard.cache_size() == 0 and Yard.pending_count() == 0, "a hull that cannot load leaves nothing in the picture cache")
	ships[code] = good
	DirAccess.remove_absolute(broken)


func _check_page() -> void:
	_forget()
	C.RUN["fleet"] = FLEET_TPLS.map(func(tpl): return C.newShip(tpl))
	C.ensureFlagship()
	C.RUN["credits"] = 900
	C.modal_d = null
	C.shipyardScreen({"id": "SY-4588", "type": "shipyard", "stock": {"hulls": SALE_TPLS.duplicate(), "cap": [], "mods": [], "sold": []}})
	var ui := CampaignUI.new()
	root.add_child(ui)
	ui.C = C
	ui.use_3d_map = false
	ui.set_process(false)
	ui.teaching = Tips.new()
	ui.teaching.disabled = true
	ui.add_child(ui.teaching)
	ui.render()
	for i in 8: await process_frame
	for press in 3:
		var held := SALE_TPLS.filter(func(tpl): return ResourceLoader.has_cached(_path(_code(tpl))))
		check(held.is_empty(), "press %d starts with no sale hull in memory, so a load would be a file read %s" % [press + 1, held])
		spy.reset()
		var before := _yard_page(ui)
		ui.render()
		for i in 4: await process_frame
		check(_yard_page(ui) != null and _yard_page(ui) != before, "press %d rebuilds the yard" % (press + 1))
		var on_sale := 0
		for tpl: String in SALE_TPLS:
			on_sale += int(spy.reads[_path(_code(tpl))])
		check(on_sale == 0, "press %d loads 0 hulls on sale (%d)" % [press + 1, on_sale])
		print("  press %d hull reads: %s" % [press + 1, spy.reads])
	ui.queue_free()
	for i in 4: await process_frame


## Empties the picture cache and frees every live picture: a ship view left behind keeps its hull loaded and hides a reload.
func _forget() -> void:
	Yard.clear_static()
	for child in root.get_children():
		if child is SubViewport:
			child.free()


func _yard_page(ui: CampaignUI) -> Node:
	for child in ui.page_box.get_children():
		if child is YardPage and not child.is_queued_for_deletion():
			return child
	return null


func _ask(kind: String, ship: Dictionary) -> Dictionary:
	match kind:
		"card": return Yard.make_card_portrait(root, C, ship, PIXELS)
		"topdown": return Yard.make_topdown(root, C, ship, PIXELS)
	return Fleet.make(root, C, ship, PIXELS)


func _code(tpl: String) -> String:
	return HullTable.code_for(C.factionOfTpl(tpl), C.HULLS[tpl]["cls"])


func _path(code: String) -> String:
	return "user://burn6_4588_%s.scn" % code


func _hull_file(code: String) -> String:
	var shape := BoxMesh.new()
	shape.size = Vector3(10.0, 2.0, 3.0)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, shape.get_mesh_arrays())
	var model := Node3D.new()
	var part := MeshInstance3D.new()
	part.mesh = mesh
	model.add_child(part)
	part.owner = model
	var packed := PackedScene.new()
	check(packed.pack(model) == OK and ResourceSaver.save(packed, _path(code)) == OK, code + " hull fixture")
	model.free()
	return _path(code)


func check(ok: bool, what: String) -> void:
	if ok:
		print("  ok " + what)
	else:
		fails += 1
		printerr("FAIL " + what)
