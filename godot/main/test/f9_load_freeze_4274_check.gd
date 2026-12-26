extends SceneTree
# godot --headless --path godot --script res://main/test/f9_load_freeze_4274_check.gd
# Issue 4274 (Refs 4255): F9 opens a playtest note and pauses the tree. The load's "was this battle left?" tests asked
# can_process(), which is false for a paused tree too, so F9 during a load gave the load up: the cover stayed for good in a
# battle, and the title backdrop was left with an empty world. This presses the real F9 key through the real note box:
#   1. is_parked(): paused is not parked; switched off is parked, paused or not; out of the tree is parked;
#   2. a battle load with F9 opened and closed in every phase, and one with the note open from start to finish, both lift
#      the cover, build the same world and board as an undisturbed load, and then take a real key;
#   3. the title backdrop built the same two ways keeps its whole world;
#   4. a planet map finished during a note is still set, and the sector map's cover waits for its world;
#   5. the load watchdog: each new load phase and a window that cannot draw count as progress, a stuck load still stops.
# Headless never draws, so arrival_warm, fx_warmup and wreck_hulk_warm (windowed phases) and StageIn.warm_meshes do not run
# here. Their loops ask the same is_parked(), and the source guard in part 1 keeps can_process() out of all five files.

const GUARD := preload("res://tools/ci/check_guard.gd")
const Parked := preload("res://render/parked.gd")
const Notes := preload("res://ui/playtest_notes.gd")
const BattleScene := preload("res://scenes/battle/battle.tscn")
const BattleScript := preload("res://scenes/battle/battle.gd")
const World := preload("res://world/world.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUi := preload("res://ui/campaign/campaign_ui.gd")
const Map3D := preload("res://ui/campaign/map3d.gd")
const LoadScreen := preload("res://main/load_screen.gd")
const FX := preload("res://fx/fx.gd")
const ShipView := preload("res://render/ship_view.gd")
const StaticCaches := preload("res://render/static_caches.gd")

const LOAD_SITES := ["res://scenes/battle/battle.gd", "res://world/world.gd", "res://render/board.gd", "res://fx/fx.gd",
	"res://render/stage_in.gd"]
# the phases that always last long enough headless to press F9 in; the shorter ones are pressed when a frame shows them
const BATTLE_PHASES := ["start", "world_build", "ships", "world", "planet", "pull_back", "stage_in", "prepare_hulls",
	"camera_back"]
const TITLE_PHASES := ["start", "world_build", "ships", "world", "planet", "pull_back", "stage_in", "camera_back"]
const HOLD_FRAMES := 2   # the load wakes at least once with the note open
const LOAD_LIMIT_MS := 60000

enum { NO_NOTE, EVERY_PHASE, WHOLE_LOAD }

var fails := 0
var notes: CanvasLayer


# the watchdog alone: no scene, a window that can be "minimised", and the stop screen noted instead of drawn
class WatchedBattle extends BattleScript:
	var held := false
	var stopped := ""

	func _ready() -> void:
		pass

	func _process(_dt: float) -> void:
		pass

	func _window_held() -> bool:
		return held

	func _battle_modal_open() -> bool:
		return false

	func _show_recovery(_message: String, reason: String) -> void:
		stopped = reason


class StubApi extends RefCounted:
	var phase := "player"


# a bake service whose maps arrive when the check says so
class LateBaker extends Node:
	var ready_now := false

	func request_bake(key: String, _code: String, _params: Dictionary, _size: Vector2i, _tile := 16, _a := false, _b := false,
			_c := false, _persist := true) -> String:
		return key

	func has_cached(_key: String) -> bool:
		return true

	func evict_ephemeral(_key: String) -> void:
		pass

	func result(_key: String) -> Image:
		while not ready_now:
			await get_tree().process_frame
		return Image.create(4, 2, false, Image.FORMAT_RGBA8)


class HeldMap extends Map3D:
	func _build(sig: String) -> void:
		super._build(sig)
		sector_world.pending_bakes += 1   # headless bakes finish at once: hold the real wait_ready loop open


func _init() -> void:
	GUARD.arm(self, "f9_load_freeze_4274_check", 280)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  ok: ", what)
	else:
		fails += 1
		printerr("FAIL: ", what)


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _key(code: Key) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = true
	root.push_input(e)


func _open_note() -> void:
	root.move_child(notes, -1)   # main.gd mounts the note box last, so it hears F9 before a loading cover takes the key
	_key(KEY_F9)
	if not notes.is_modal_open() or not paused:
		_check(false, "F9 opens the note and pauses the tree")


func _close_note() -> void:
	_key(KEY_ESCAPE)
	if notes.is_modal_open() or paused:
		_check(false, "Esc closes the note and unpauses the tree")


static func _nodes(n: Node) -> int:
	var total := 1
	for c in n.get_children(true):
		total += _nodes(c)
	return total


func _run() -> void:
	notes = Notes.new()
	root.add_child(notes)
	await _frames(2)
	await _check_is_parked()
	_check_sources()
	_check_watchdog()
	await _check_battle()
	await _check_title()
	await _check_planet_map()
	await _check_sector_cover()
	notes.queue_free()
	var t0 := Time.get_ticks_msec()
	while (FX.retired_count() > 0 or ShipView.retired_build_count() > 0) and Time.get_ticks_msec() - t0 < 20000:
		await process_frame
	await process_frame
	StaticCaches.clear_all()
	print("f9_load_freeze_4274_check: %s" % ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(1 if fails > 0 else 0)


# ---------------------------------------------------------------- 1. the test itself

func _check_is_parked() -> void:
	var scene := Node3D.new()
	var part := Node3D.new()
	var leaf := Node3D.new()
	scene.add_child(part)
	part.add_child(leaf)
	_check(Parked.is_parked(null) and Parked.is_parked(leaf), "no node and a node out of the tree count as parked")
	root.add_child(scene)
	_check(not Parked.is_parked(leaf) and not Parked.is_parked(scene), "a live scene is not parked")
	_open_note()
	_check(not leaf.can_process() and not Parked.is_parked(leaf) and not Parked.is_parked(scene),
		"a scene paused by an F9 note is not parked, though can_process() is false")
	scene.process_mode = Node.PROCESS_MODE_DISABLED
	_check(Parked.is_parked(leaf) and Parked.is_parked(scene), "a scene switched off while the note is open is parked")
	_close_note()
	_check(Parked.is_parked(leaf) and Parked.is_parked(scene), "and still parked once the note closes")
	scene.process_mode = Node.PROCESS_MODE_INHERIT
	part.process_mode = Node.PROCESS_MODE_ALWAYS
	_check(not Parked.is_parked(leaf), "back on, the scene is live again")
	root.remove_child(scene)
	_check(Parked.is_parked(leaf), "taken out of the tree it is parked again")
	scene.free()
	await process_frame


func _check_sources() -> void:
	var asks_pause := RegEx.create_from_string("not\\s+(\\w+\\.)?can_process\\(\\)")
	var found: Array[String] = []
	for path in LOAD_SITES:
		var lines := FileAccess.get_file_as_string(path).split("\n")
		_check(lines.size() > 100, "read %s" % path)
		for i in lines.size():
			if asks_pause.search(lines[i].get_slice("#", 0)) != null:
				found.append("%s:%d" % [path, i + 1])
	_check(found.is_empty(), "no load loop takes a paused tree for a left battle (%s)" % ", ".join(found))


# ---------------------------------------------------------------- 5. the watchdog

func _check_watchdog() -> void:
	var b := WatchedBattle.new()
	b.api = StubApi.new()
	b.warming = true
	b.last_progress = 1.0
	b.load_phase = "ships"
	_check(b.last_progress > 1.0, "a new load phase refreshes last_progress")
	b.last_progress = 1.0
	b.load_phase = "ships"
	_check(b.last_progress == 1.0, "the same phase again does not")
	b.last_progress = 100.0
	_check(not b._watch_progress(159.0) and b.stopped == "", "59 s in one load phase is not a stall yet")
	b.held = true
	_check(not b._watch_progress(1000.0) and b.last_progress == 1000.0 and b.stopped == "",
		"a load behind a window that cannot draw is held, not stuck")
	b.held = false
	_check(not b._watch_progress(1059.0) and b.stopped == "", "the 60 s start again when the window can draw")
	_check(b._watch_progress(1061.0) and b.stopped.begins_with("softlock"), "a load stuck in one phase still stops after 60 s")
	b.stopped = ""
	b.warming = false
	b.busy = true
	b.held = true
	b.last_progress = 2000.0
	_check(not b._watch_progress(2061.0) and b.stopped == "", "a single sleep jump during a fight does not stop the battle")
	_check(not b._watch_progress(2091.0) and b._watch_progress(2122.0) and b.stopped.begins_with("softlock"),
		"a fight that stalls across frames is caught with the window minimised too")
	b.free()
	var plain := BattleScript.new()
	_check(not DisplayServer.window_can_draw() and not plain._window_held(), "headless never draws and keeps its watchdog")
	plain.free()


# ---------------------------------------------------------------- 2 and 3. real loads

# Plays one load to its end. The world and planet waits are over at once headless, so each is held open a few frames.
func _load(title: bool, how: int) -> Dictionary:
	var b = BattleScene.instantiate()
	b.external = true
	b.showcase = title
	b.title_backdrop = title
	for kv in [["seed", "1001"], ["fac", "hullbreakers"], ["map", "belt"], ["no-tips", true], ["sliced-load", true], ["quality", "high"]]:
		b.args[kv[0]] = kv[1]
	root.add_child(b)
	b.start_default()
	var out := {"battle": b, "pressed": [], "seen": [], "stale": [], "done": false}
	var what := "%s, %s" % ["title backdrop" if title else "battle", ["no note", "F9 in every phase", "note open all through"][how]]
	var last_phase := ""
	var looked_at := 0.0   # when the frame before was looked at: a phase that began since must have refreshed later than this
	var frames_in := 0
	var note_left := 0
	var t0 := Time.get_ticks_msec()
	if how == WHOLE_LOAD:
		_open_note()
	while Time.get_ticks_msec() - t0 < LOAD_LIMIT_MS:
		if b.showcase_ready if title else (int(b.cover_drop_us) > 0 and not b.warming):
			out["done"] = true
			break
		if not b.errors.is_empty():
			break
		var phase: String = b.load_phase
		frames_in += 1
		if phase != last_phase:
			if float(b.last_progress) < looked_at:
				out["stale"].append(phase)
			last_phase = phase
			frames_in = 0
			if not out["seen"].has(phase):
				out["seen"].append(phase)
		looked_at = Time.get_ticks_msec() / 1000.0
		if b.world != null and phase == "after_ships" and frames_in == 0:
			b.world.pending_bakes += 1
			b.board.planet_pending = true
			b.board.planet_t0 = Time.get_ticks_msec()
		elif phase == "world" and frames_in == 6:
			b.world.pending_bakes -= 1
		elif phase == "planet" and frames_in == 6:
			b.board.planet_pending = false
		if how == EVERY_PHASE:
			if note_left > 0:
				note_left -= 1
				if note_left == 0:
					_close_note()
			if note_left == 0 and phase != "" and not out["pressed"].has(phase):
				out["pressed"].append(phase)
				_open_note()
				note_left = HOLD_FRAMES
		await process_frame
	if not out["done"]:
		_check(false, "%s: the load finishes (stopped in phase \"%s\" after %d ms, F9 pressed in %s, errors %s)" % [what,
			b.load_phase, Time.get_ticks_msec() - t0, str(out["pressed"]), str(b.errors)])
	if paused:
		_close_note()
	out["world"] = _nodes(b.world) if b.world != null else 0
	out["board"] = _nodes(b.board)
	out["ships"] = b.views.size()
	print("  %s: %d ms, world %d nodes, board %d nodes, %d ships, pressed %s" % [what, Time.get_ticks_msec() - t0, out["world"],
		out["board"], out["ships"], str(out["pressed"])])
	return out


func _drop(b: Node) -> void:
	b.stop_build()
	b.queue_free()
	await _frames(2)


func _same_scene(got: Dictionary, want: Dictionary) -> bool:
	return got["world"] == want["world"] and got["board"] == want["board"] and got["ships"] == want["ships"]


func _check_battle() -> void:
	var plain := await _load(false, NO_NOTE)
	_check(plain["done"] and int(plain["world"]) > 20 and int(plain["ships"]) > 0, "an undisturbed battle loads")
	_check(plain["stale"].is_empty() and plain["seen"].size() >= BATTLE_PHASES.size(),
		"last_progress moves on at every load phase of a real load (%d phases, stale %s)" % [plain["seen"].size(), str(plain["stale"])])
	await _drop(plain["battle"])
	for how in [EVERY_PHASE, WHOLE_LOAD]:
		var what := "F9 in every phase" if how == EVERY_PHASE else "a note open all through the load"
		var got := await _load(false, how)
		var b = got["battle"]
		if how == EVERY_PHASE:
			var missed := BATTLE_PHASES.filter(func(p: String) -> bool: return not got["pressed"].has(p))
			_check(missed.is_empty(), "F9 was pressed in every battle load phase (missed %s)" % str(missed))
		_check(got["done"] and b.hud.load_cover == null and not b.warming and not b.is_in_group("battle_loading"), "%s: the cover lifts" % what)
		_check(_same_scene(got, plain), "%s: the same world, board and ships as an undisturbed load" % what)
		if got["done"]:
			await _check_playable(b, what)
			if how == WHOLE_LOAD:
				_check_left_while_noted(b)
		await _drop(b)


func _check_playable(b: Node, what: String) -> void:
	var t0 := Time.get_ticks_msec()
	while not b._ready_for_input() and Time.get_ticks_msec() - t0 < 30000:
		await process_frame
	await process_frame
	var before: String = b.sel
	_key(KEY_TAB)
	_check(b._ready_for_input() and b.cam.keyboard_enabled and b.sel != "" and b.sel != before,
		"%s: the battle takes orders (Tab picks \"%s\" after \"%s\")" % [what, b.sel, before])


# main.gd switches a left battle off; that must read as left with a note open too
func _check_left_while_noted(b: Node) -> void:
	var gen: int = b._build_gen
	_open_note()
	_check(not b._left(gen) and not b.world._parked() and not b.board._parked() and not b.gfx._parked(),
		"with a note open the battle, world, board and effects are not left")
	_check(b._left(gen - 1), "an older build is still left with a note open")
	b.gfx.closed = true
	_check(b.gfx._parked(), "closed effects are still left with a note open")
	b.gfx.closed = false
	b.process_mode = Node.PROCESS_MODE_DISABLED
	_check(b._left(gen) and b.world._parked() and b.board._parked() and b.gfx._parked(),
		"a battle switched off behind the note is left")
	b.process_mode = Node.PROCESS_MODE_INHERIT
	_close_note()


func _check_title() -> void:
	var plain := await _load(true, NO_NOTE)
	_check(plain["done"] and int(plain["world"]) > 20, "an undisturbed title backdrop has its world (%d nodes)" % plain["world"])
	await _drop(plain["battle"])
	for how in [EVERY_PHASE, WHOLE_LOAD]:
		var got := await _load(true, how)
		if how == EVERY_PHASE:
			var missed := TITLE_PHASES.filter(func(p: String) -> bool: return not got["pressed"].has(p))
			_check(missed.is_empty(), "F9 was pressed in every title load phase (missed %s)" % str(missed))
		_check(got["done"] and _same_scene(got, plain), "%s: the title keeps its whole world (%d of %d nodes, board %d of %d)" % [
			"F9 in every phase" if how == EVERY_PHASE else "a note open all through", got["world"], plain["world"], got["board"], plain["board"]])
		await _drop(got["battle"])


# ---------------------------------------------------------------- 4. planet maps and the sector map

func _check_planet_map() -> void:
	for left in [false, true]:
		var holder := Node3D.new()
		root.add_child(holder)
		var baker := LateBaker.new()
		root.add_child(baker)
		var w = World.new()
		holder.add_child(w)
		w._baker = baker
		var m := ShaderMaterial.new()
		var palette := {"kind": 2, "a": Vector3.ONE, "b": Vector3.ONE, "c": Vector3.ONE}
		w._bake_planet(m, "planet|4274", palette, 7, Vector2i(4, 2))
		_open_note()
		if left:
			holder.process_mode = Node.PROCESS_MODE_DISABLED
		baker.ready_now = true
		await _frames(3)
		_check(int(w.pending_bakes) == 0 and (m.get_shader_parameter("has_tex") == null) == left,
			"planet maps finished during a note are %s" % ("dropped by a world that was left" if left else "set on the planet"))
		_close_note()
		holder.free()
		baker.free()


func _check_sector_cover() -> void:
	var campaign := Campaign.new()
	var error := campaign.load_tables()
	if error != "":
		_check(false, "campaign tables load: " + error)
		return
	var ui := CampaignUi.new()
	root.add_child(ui)
	ui.bind(campaign)
	ui.set_process(false)
	var map := HeldMap.new()
	map.ui = ui
	ui.root.add_child(map)
	map.hide()
	var admiral: String = campaign.TB.STORY_BEAT3["sunward"]["spotlights"].keys()[0]
	campaign.META["admirals"][admiral] = true
	campaign.newRun(admiral, "sunward")
	map.sync()
	await _frames(5)
	_check(map.loading and map.sector_world != null, "the sector map waits for its world under a cover")
	_open_note()
	await _frames(5)
	_check(map.loading and _covers(map) == 1, "an F9 note does not lift the sector map's cover early")
	map.sector_world.pending_bakes -= 1
	await _frames(3)
	_check(not map.loading and _covers(map) == 0, "the cover lifts when the sector's maps are in, note open or not")
	_close_note()
	ui.queue_free()
	await _frames(2)


func _covers(map: Control) -> int:
	return map.get_children().filter(func(c: Node) -> bool: return c is LoadScreen and not c.is_queued_for_deletion()).size()
