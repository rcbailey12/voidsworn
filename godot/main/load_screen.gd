extends CanvasLayer
# Draw the real scene under a cover so gameplay's material pipelines get warmed.

const UiScale := preload("res://ui/ui_scale.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const Portraits := preload("res://portraits/portraits.gd")
const FACTION_IDS := ["sunward", "meridian", "hullbreakers", "chorus", "glasswrights", "eclipse"]

# Optional before add_child. The live map already has both values.
var destination := ""
var faction := ""
var reduce_motion := false
var _region := "deep"
var _center: CenterContainer
var _signal: ColorRect
var _phase := 0.0
var _load_vs := Vector2.ZERO
var _map_reads: Array[String] = []
# Issue 2463 (Astra on PR 2470): the cover owns the keyboard while it is up, so nothing under it (Name your flagship, a
# slide-over, the map) reads Esc, typing or Enter. Enter and Space still reach on_confirm, the map's queued Jump (issue
# 1448), when no overlay is open under the cover.
var on_confirm: Callable
const ModalFocus := preload("res://ui/theme/modal_focus.gd")

static func pipelines() -> int:
	var count := 0
	for key in [Performance.PIPELINE_COMPILATIONS_DRAW, Performance.PIPELINE_COMPILATIONS_SPECIALIZATION, Performance.PIPELINE_COMPILATIONS_CANVAS]:
		count += int(Performance.get_monitor(key))
	return count

func _ready() -> void:
	layer = 100
	var cover := ColorRect.new()
	cover.color = UiF2.TROUGH_BG
	cover.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	cover.focus_mode = Control.FOCUS_ALL
	add_child(cover)
	ModalFocus.attach(cover, cover)
	_center = CenterContainer.new()
	_center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cover.add_child(_center)
	_read_context()
	_apply_load_size()

func _read_context() -> void:
	var chart := get_parent()
	var shell := get_tree().root.get_node_or_null("Main")
	if chart != null and chart.has_method("_reduce_motion"):
		reduce_motion = reduce_motion or chart._reduce_motion()
	elif shell != null and "settings" in shell and shell.settings is Dictionary:
		reduce_motion = reduce_motion or bool(shell.settings.get("reduce_motion", false))
	destination = destination.strip_edges()
	faction = faction.strip_edges()
	if chart == null or not chart.has_method("_C"): return
	var campaign = chart._C()
	if campaign == null or not (campaign.RUN is Dictionary): return
	var run: Dictionary = campaign.RUN
	if faction.is_empty():
		var raw_fac = run.get("fac")
		if raw_fac is String:
			faction = raw_fac.strip_edges()
	var raw_map = run.get("map")
	var map_d: Dictionary = raw_map if raw_map is Dictionary else {}
	if chart.has_method("_load_sector") and not map_d.is_empty():
		_prefetch_map_hulls(str(map_d.get("fac", "")))
	if not destination.is_empty(): return
	destination = "Sector " + campaign.roman(run.get("sector", 1))
	var region := str(map_d.get("region", ""))
	if campaign.REGIONS.has(region):
		_region = region
		destination += "   /   " + str(campaign.REGIONS[region]["n"])


# Map3D paints this cover for two frames, then builds formations and patrols
# synchronously in one pass. Overlap their common reads with those frames and
# the sky setup. Hold the tickets through the build, including repeated escorts.
func _prefetch_map_hulls(fac: String) -> void:
	if fac.is_empty() or DisplayServer.get_name() == "headless":
		return
	var view = load("res://render/ship_view.gd")
	for cls in ["Frigate", "Cruiser"]:
		var path: String = view.hull_path({"fac": fac, "cls": cls}, false)
		if path.is_empty() or path in _map_reads or ResourceLoader.has_cached(path) or not ResourceLoader.exists(path):
			continue
		if ResourceLoader.load_threaded_request(path) == OK:
			_map_reads.append(path)


func _exit_tree() -> void:
	if not _map_reads.is_empty():
		load("res://render/ship_view.gd").retire_build(_map_reads, [])
		_map_reads.clear()


func _faction_crest() -> Texture2D:
	if faction in FACTION_IDS:
		return Portraits.faction_crest(faction)
	return null

func _input(e: InputEvent) -> void:
	if not (e is InputEventKey): return
	get_viewport().set_input_as_handled()
	if not e.pressed or e.echo or not (e.keycode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]): return
	if on_confirm.is_valid() and ModalFocus.open_count() == 1: on_confirm.call()

# N3 (#282): follow a resize, as the other screens do, instead of freezing the scale at first layout
func _apply_load_size() -> void:
	_load_vs = get_viewport().get_visible_rect().size
	var k := UiScale.k_for(_load_vs)
	for child in _center.get_children():
		_center.remove_child(child)
		child.queue_free()
	var plate := PanelContainer.new()
	plate.name = "SectorPlate"
	plate.custom_minimum_size.x = minf(UiScale.px(520, k), _load_vs.x * 0.9)
	UiF2.style_panel(plate, UiF2.VAR_PANEL, k, 36, 26)
	_center.add_child(plate)
	var stack := VBoxContainer.new()
	stack.add_theme_constant_override("separation", UiScale.px(14, k))
	plate.add_child(stack)
	var crest_tex := _faction_crest()
	if crest_tex != null:
		var crest := TextureRect.new()
		crest.name = "FactionCrest"
		crest.texture = crest_tex
		crest.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		crest.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		crest.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		crest.custom_minimum_size = Vector2(UiScale.px(52, k), UiScale.px(52, k))
		crest.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		crest.mouse_filter = Control.MOUSE_FILTER_IGNORE
		stack.add_child(crest)
	else:
		var emblem := GS.region_emblem(_region, k)
		emblem.name = "RegionEmblem"
		emblem.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		stack.add_child(emblem)
	var heading := Kit.label("Sector chart" if destination.is_empty() else destination, 34, k, GS.TEXT, Kit.head_font(), true, 200)
	heading.name = "Destination"
	heading.uppercase = true
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	stack.add_child(heading)
	var rule := ColorRect.new()
	rule.color = UiF2.STEEL_BORDER
	rule.custom_minimum_size.y = maxi(2, UiScale.px(2, k))
	stack.add_child(rule)
	_signal = ColorRect.new()
	_signal.name = "Activity"
	_signal.color = UiF2.EMBER
	_signal.anchor_bottom = 1.0
	rule.add_child(_signal)
	_position_signal()
	var status := Kit.label("Preparing the sector...", 19, k, GS.TEXT2, null, false)
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	stack.add_child(status)

func _position_signal() -> void:
	# A fixed-length highlight sweeps back and forth, never implying progress.
	_signal.anchor_left = 0.42 + 0.42 * sin(_phase)
	_signal.anchor_right = _signal.anchor_left + 0.16

func _process(dt: float) -> void:
	if get_viewport().get_visible_rect().size != _load_vs: _apply_load_size()
	if not reduce_motion:
		_phase += dt * 2.4
		_position_signal()

# Issue 3990: the quiet a load waits for. A kept battle stage whose warm-up drew nothing new (warmed_new false: the
# warm-up was skipped, or its delta found nothing to draw) takes the short quiet issue 3055 set; any load that drew
# something new, a delta warm-up's new hulls and factions included, waits the full quiet.
const STAGE_QUIET_FRAMES := 4
const STAGE_QUIET_MS := 0


static func quiet_for(warmed_new: bool) -> Vector2i:
	return Vector2i(12, 500) if warmed_new else Vector2i(STAGE_QUIET_FRAMES, STAGE_QUIET_MS)


static func settle_for(tree: SceneTree, warmed_new: bool) -> void:
	var q := quiet_for(warmed_new)
	await settle(tree, q.x, q.y)


# quiet_frames and min_ms: issue 3055 asks for fewer on a battle stage that warmed nothing new (a pipeline compile still
# resets the count and holds the cover); the defaults are every other load's
static func settle(tree: SceneTree, quiet_frames := 12, min_ms := 500) -> void:
	if DisplayServer.get_name() == "headless": return
	var previous := -1
	var quiet := 0
	var since := Time.get_ticks_msec()
	var last := since
	# Hard cap (Opus review, Nov 3): on a slow PC every frame can take over 100 ms,
	# so "quiet" may never build up. The cover must lift after 12 s whatever happens.
	var start := since
	while (quiet < quiet_frames or Time.get_ticks_msec() - since < min_ms) and Time.get_ticks_msec() - start < 12000:
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_msec()
		var count := pipelines()
		if count == previous and now - last < 100:
			quiet += 1
		else:
			quiet = 0
			since = now
		previous = count
		last = now
