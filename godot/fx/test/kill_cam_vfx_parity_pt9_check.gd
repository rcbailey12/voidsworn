extends SceneTree
# Issue 4444 (Refs 4366, Playtest 9 notes 014 and 015): the kill camera leaves room round the dying ship, and every hit and
# death core it shows is a sharp sheet in the ship's own colours.
#   framing    the drawn pose of impact_cut at 2560x1440: a hull's length spans 30 to 56 percent of the frame's height for
#              every class and both capital flags, centred, never past radius 200; calm keeps the player's own orbit
#   cores      the live hit and death cards of all six factions: maps on disk, tiles of 256 px or more, at least half the
#              tile drawn, at least 128 px of real art, no legacy death/ sheet, and the hue side of the faction's own glow
#   controls   the retired framing and the retired hit sheet both fail the same measures
# Run: godot --headless --path godot --script res://fx/test/kill_cam_vfx_parity_pt9_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const RIG := preload("res://render/camera_rig.gd")
const HT := preload("res://render/hull_table.gd")
const FX := preload("res://fx/fx.gd")
const CORE := preload("res://fx/layers/core.gd")
const LOOK := preload("res://fx/faction_look.gd")

const SCREEN := Vector2i(2560, 1440)
const CLASSES := ["Frigate", "Destroyer", "Cruiser", "Carrier", "Battleship", "Dreadnought"]
const FACTIONS := ["sunward", "hullbreakers", "glasswrights", "eclipse", "chorus", "meridian"]
const FILL_MIN := 0.30
const FILL_MAX := 0.56
const TILE_MIN := 256
const CROP_MIN := 0.50
const ART_MIN := 128
const RETIRED_HIT := "res://fx/atlases/layer_pilots/lw_core_sunward_heavy_hit/lw_core_sunward_heavy_hit_color.png"

var failures := 0
var _sheets := {}   # colour sheet path -> [widest art in one tile (px), that tile's mean colour]


func _init() -> void:
	GUARD.arm(self, "kill_cam_vfx_parity_pt9_check", 120.0)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	print(("ok: " if ok else "FAIL: ") + what)
	if not ok:
		failures += 1


func _run() -> void:
	_framing()
	_cores()
	FX.clear_static()
	await process_frame
	print("KILL_CAM_VFX_PARITY_PT9 " + ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(1 if failures else 0)


# The share of the frame's height that a length standing upright at the camera's target covers in the drawn pose.
func _fill(cam: Camera3D, length: float) -> float:
	var up := cam.global_basis.y * length * 0.5
	return absf(cam.unproject_position(cam.t + up).y - cam.unproject_position(cam.t - up).y) / float(SCREEN.y)


func _framing() -> void:
	var view := SubViewport.new()
	view.size = SCREEN
	root.add_child(view)
	var cam := RIG.new()
	view.add_child(cam)
	cam.set_process(false)
	cam.input_enabled = false
	cam.snap()
	var board: Dictionary = cam.cut_pose()
	var at := Vector3(24.0, 3.0, -12.0)
	for cls: String in CLASSES:
		var length := HT.drawn_length("", cls)
		for capital in [false, true]:
			for calm in [false, true]:
				cam.enter_cut(board)
				cam.snap()
				var pose: Dictionary = cam.impact_cut(at, length, capital, [], calm)
				cam.enter_cut(pose)
				cam.snap()
				var fill := _fill(cam, length)
				var centred := cam.unproject_position(at).distance_to(Vector2(SCREEN) * 0.5) < 1.0
				var orbit_kept: bool = not calm or pose["a"] == board["a"] and pose["b"] == board["b"]
				_check(fill >= FILL_MIN and fill <= FILL_MAX and float(pose["r"]) <= 200.0 and centred and orbit_kept,
					"%s (%.1f long, capital %s, calm %s) spans %.0f percent of the height at radius %.1f" % [
						cls, length, capital, calm, fill * 100.0, float(pose["r"])])
	cam.r = cam.min_r
	cam.snap()
	_check(_fill(cam, HT.drawn_length("", "Battleship")) > 0.65, "control: the retired radius 26 fills the frame with a battleship")
	view.free()


# The widest art any tile holds, and that tile's mean colour weighted by coverage, read from the authored PNG.
func _art(path: String) -> Array:
	if _sheets.has(path):
		return _sheets[path]
	var img := Image.new()
	if img.load_png_from_buffer(FileAccess.get_file_as_bytes(path)) != OK:
		return [0, Color.BLACK]
	img.convert(Image.FORMAT_RGBA8)
	var tile := img.get_width() / 4
	var best := 0
	var best_cell: Image
	for i in 16:
		var cell := img.get_region(Rect2i(i % 4 * tile, i / 4 * tile, tile, tile))
		var width := cell.get_used_rect().size.x
		if width > best:
			best = width
			best_cell = cell
	var mean := Color(0, 0, 0, 0)
	if best_cell != null:
		best_cell.resize(32, 32, Image.INTERPOLATE_NEAREST)
		for y in 32:
			for x in 32:
				var c := best_cell.get_pixel(x, y)
				mean += Color(c.r, c.g, c.b, 1.0) * c.a
	_sheets[path] = [best, mean / maxf(mean.a, 0.001)]
	return _sheets[path]


func _newest_card(fx: FX) -> MeshInstance3D:
	var best: MeshInstance3D
	for node in fx.get_children():
		if node is MeshInstance3D and node.has_meta("core_atlas_kind"):
			best = node
	return best


func _judge(label: String, faction: String, m: ShaderMaterial) -> void:
	var maps_ok := true
	var tile := 0
	for slot in ["atlas", "motion", "thickness"]:
		var tex := m.get_shader_parameter(slot) as Texture2D
		maps_ok = maps_ok and tex != null and ResourceLoader.exists(tex.resource_path) \
			and not tex.resource_path.contains("/atlases/death/")
		if tex != null:
			tile = tex.get_width() / 4 if tile == 0 else mini(tile, tex.get_width() / 4)
	var rect: Vector4 = m.get_shader_parameter("atlas_rect")
	var atlas := m.get_shader_parameter("atlas") as Texture2D
	var art := _art(atlas.resource_path) if atlas != null else [0, Color.BLACK]
	_check(maps_ok and tile >= TILE_MIN and minf(rect.z, rect.w) >= CROP_MIN and int(art[0]) >= ART_MIN,
		"%s draws %s: tile %d px, crop %.2f, art %d px" % [label, atlas.resource_path.get_file() if atlas != null else "nothing",
			tile, minf(rect.z, rect.w), int(art[0])])
	# A sheet baked in colour carries its own hue. The others are tinted by the faction's glow in the shader (R546).
	if bool(m.get_shader_parameter("baked_palette")):
		var glow := LOOK.core(faction)
		var seen: Color = art[1]
		_check((seen.r > seen.b) == (glow.r > glow.b), "%s keeps the warm or cool side of its own glow (%.2f %.2f %.2f)" % [
			label, seen.r, seen.g, seen.b])
	else:
		var tint := LOOK.core(faction)
		_check(m.get_shader_parameter("mid_col") == Vector3(tint.r, tint.g, tint.b), label + " is tinted by its own glow")


func _cores() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	cam.position = Vector3(0, 0, 50)
	world.add_child(cam)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": "high", "shake": 0.0, "seed": 4444})
	for faction: String in FACTIONS:
		CORE.hit_body(fx, null, Vector3.ZERO, Vector3.UP, fx.now, 0.4, 80.0, false, 3.8, Color.WHITE, false, 0.0, null, "tight",
			0.0, Vector3.ZERO, faction)
		_judge(faction + " hit", faction, _newest_card(fx).material_override)
		if faction == "chorus":   # its death ruptures through fx_death_vfx.gd, so the core layer draws no card to read
			_judge("chorus death", faction, CORE._material(fx, CORE._atlas_kind(faction, CORE._mode(faction, true), true, "cruiser")))
			continue
		var before := _newest_card(fx)
		CORE.death_body(fx, null, Vector3.ZERO, Vector3.UP, fx.now, "cruiser", false, null, 1.0, 0.4, faction)
		var card := _newest_card(fx)
		_check(card != before, faction + " death draws its own card")
		_judge(faction + " death", faction, card.material_override)
	_check(CORE._tex_path(CORE._atlas_kind("meridian", CORE.FLAME, false, ""), "color")
		!= CORE._tex_path(CORE._atlas_kind("sunward", CORE.FLAME, false, ""), "color"), "a Meridian hit never borrows Sunward's fire")
	var old := int(_art(RETIRED_HIT)[0])
	_check(old > 0 and old < ART_MIN, "control: the retired hit sheet holds only %d px of art" % old)
	fx.release()
	world.free()
