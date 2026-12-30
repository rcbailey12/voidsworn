extends SceneTree
# Issue 5163 / Pack F Axis 2: same-height ultrawide HUD resize layout + rescaled regression and 7-swing 4K / 21:9 /
# 1280x800 viewport resize + UI scale (0.85..1.40) thrashing across Title, CampaignUI, Battle HUD and Pause Menu.
# Run: godot --headless --path godot --script res://ui/test/chaos_resize_thrash_check.gd
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")

const GUARD := preload("res://tools/ci/check_guard.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const Title := preload("res://main/title.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Hud := preload("res://ui/battle/hud.gd")
const PauseMenu := preload("res://ui/pause_menu.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const Caches := preload("res://render/static_caches.gd")
const SWINGS: Array = [[Vector2i(3840, 2160), 1.40], [Vector2i(1280, 800), 0.85], [Vector2i(3440, 1440), 1.30],
	[Vector2i(2560, 1080), 1.00], [Vector2i(1280, 800), 1.40], [Vector2i(3840, 2160), 0.85], [Vector2i(1920, 1080), 1.15]]

class ErrorSink extends Logger:
	var lock := Mutex.new()
	var rows: Array[String] = []
	func _log_error(fn: String, file: String, line: int, code: String, why: String, _ed: bool, kind: int, _bt: Array[ScriptBacktrace]) -> void:
		if kind == Logger.ERROR_TYPE_WARNING: return
		var msg: String = why if why != "" else code
		if not msg.contains("placeholder hull:"): lock.lock(); rows.append("%s:%d %s: %s" % [file.get_file(), line, fn, msg]); lock.unlock()
	func _log_message(_m: String, _err: bool) -> void: pass

class StandInMain extends Node:
	var settings: Dictionary = {"reduce_motion": true, "reduce_flashing": true, "quality": "low", "volume": 0.7, "sound": false, "ui_scale": 1.0}
	var playtest_notes: Variant = null
	func has_campaign() -> bool: return false
	func save_settings() -> void: pass
	func apply_volumes() -> void: pass
	func _note_up() -> bool: return false
	func world_bc7_available() -> bool: return false

var sink := ErrorSink.new()
var fails := 0
var checks := 0

func _init() -> void: GUARD.arm(self, "chaos_resize_thrash_check", 90.0); OS.add_logger(sink); _run.call_deferred()
func _check(ok: bool, what: String) -> void:
	checks += 1
	if not ok: fails += 1; printerr("FAIL: " + what)
func _frames(n := 2) -> void:
	for _i in n: await process_frame
func _audit_tree(node: Node, vp: Rect2, tag: String, in_scroll := false) -> void:
	if node == null or not is_instance_valid(node) or node.is_queued_for_deletion(): return
	if node is Control:
		var ctrl := node as Control
		if not ctrl.visible or not ctrl.is_visible_in_tree(): return
		var r := ctrl.get_global_rect()
		if not (r.position.is_finite() and r.size.is_finite() and r.size.x >= 0.0 and r.size.y >= 0.0):
			_check(false, "%s: non-finite rect on %s (%s)" % [tag, ctrl.name, str(r)]); return
		if not in_scroll and r.size.x > 1.0 and r.size.y > 1.0 and (ctrl is BaseButton or ctrl is PanelContainer or ctrl is ScrollContainer):
			if not vp.grow(4.0).encloses(r):
				_check(false, "%s: out-of-bounds %s rect=%s vp=%s" % [tag, ctrl.name, str(r), str(vp)])
	var child_scroll := in_scroll or node is ScrollContainer
	for ch: Node in node.get_children(): _audit_tree(ch, vp, tag, child_scroll)

func _thrash_title(shell: StandInMain) -> void:
	var t := Title.new(); t.main = shell; shell.add_child(t); await _frames(3)
	for step: Array in SWINGS:
		var sz: Vector2i = step[0]; var sc: float = float(step[1])
		root.size = sz; UiScale.set_player(sc); shell.settings["ui_scale"] = sc; t._rebuild(); await _frames(3)
		_audit_tree(t.root, Rect2(Vector2.ZERO, Vector2(sz)), "Title %dx%d@%.2f" % [sz.x, sz.y, sc])
	t.queue_free(); await _frames(3); _check(true, "Title survived %d swings" % SWINGS.size())
func _thrash_campaign() -> void:
	var c := Campaign.new(); _check(c.load_tables() == "", "campaign tables load")
	c.persist_on = false; c.fixed_clock = true; c.teaching_tips = false
	c.META = c.migrateMeta(c.defaultMeta()); c.META["admirals"]["vex"] = true
	c.rng.rnd_seed(5142); c.newRun("vex", "sunward"); c.RUN["credits"] = 900.0
	var ui := CampaignUI.new(); ui.use_3d_map = false; root.add_child(ui); ui.bind(c); ui.teaching.disabled = true
	var cols: Array = c.RUN["map"]["cols"]; var col1: Array = cols[1]; var stop: Dictionary = col1[0]
	var screens: Array = [
		["Map", func() -> void: c.modal_d = null; c.mapScreen()],
		["Shipyard", func() -> void: c.modal_d = null; stop["type"] = "shipyard"; c.RUN["pos"] = stop["id"]; c.shipyardScreen(stop)],
		["RewardPick", func() -> void:
			c.modal_d = null; c.mapScreen(); c.ensurePatrons(); stop["type"] = "battle"; stop["done"] = false
			stop["rw"] = {"k": "boon", "p": c.RUN["patrons"][0]}; c.RUN["pos"] = stop["id"]; c.RUN["curNode"] = stop["id"]
			c.rewardFlow({"cfg": {"kind": "battle", "node": stop["id"], "col": stop["col"]}, "kills": 2, "rounds": 4, "lost": [], "xp": []}); c.act("rewardNext")],
	]
	for entry: Array in screens:
		var screen_name: String = str(entry[0]); var open_fn: Callable = entry[1]
		open_fn.call(); ui._rescale(); ui._dirty = false; ui.render(); await _frames(3)
		for step: Array in SWINGS:
			var sz: Vector2i = step[0]; var sc: float = float(step[1])
			root.size = sz; UiScale.set_player(sc); ui._rescale(); ui._dirty = false; ui.render(); await _frames(3)
			_audit_tree(ui.root, Rect2(Vector2.ZERO, Vector2(sz)), "%s %dx%d@%.2f" % [screen_name, sz.x, sz.y, sc])
		_check(true, "Campaign %s survived %d swings" % [screen_name, SWINGS.size()])
	ui.queue_free(); await _frames(3)
func _thrash_battle_hud() -> void:
	var h := Hud.new(); root.add_child(h); await _frames(2)
	h.set_top(2, "Your turn", "Destroy the enemy fleet.", "End ship", true, false, false)
	h.set_info({"foe_name": "Meridian Directorate", "foe_ships": 4, "heat": -1, "heat_tip": ""})
	h.set_roster([
		{"id": "p0", "name": "Vigil", "cls": "Cruiser", "hp": 120.0, "maxHp": 120.0, "sh": [10, 10, 10, 10], "shMax": 40.0, "status": "Up", "sel": true, "done": false},
		{"id": "p1", "name": "Penitent", "cls": "Frigate", "hp": 80.0, "maxHp": 90.0, "sh": [8, 8, 8, 8], "shMax": 32.0, "status": "Ready", "sel": false, "done": false},
	])
	h.set_legend("Relay", "Hold the relay.", [["Nebula", "#b07cff", "Cover."]]); h.toggle_log()
	# BUG-A2-02 regression: same-height 2560x1440 -> 3440x1440 resize via normal _process() ticks (no manual _layout()).
	root.size = Vector2i(2560, 1440); UiScale.set_player(1.0)
	for _t in 10: h._process(0.02)
	await _frames(2)
	var k0: float = h.k; var log0: float = h.log_panel.get_global_rect().end.x
	var leg0: float = h.legend.get_global_rect().end.x; var foe0: float = h.ledger.foe_r.end.x
	var hits: Array[int] = [0]; var sig_log: Array[float] = [0.0]
	var on_rescaled := func() -> void:
		hits[0] += 1; sig_log[0] = h.log_panel.get_global_rect().end.x
	h.rescaled.connect(on_rescaled); root.size = Vector2i(3440, 1440)
	for _t in 10: h._process(0.02)
	await _frames(2)
	_check(h._built_vs == Vector2(3440, 1440) and absf(h.k - k0) < 0.004, "same-height ultrawide kept scale (k=%.3f -> %.3f)" % [k0, h.k])
	_check(hits[0] == 1 and sig_log[0] > log0 + 400.0, "same-height resize emitted rescaled after layout (hits=%d log %.1f->%.1f)" % [hits[0], log0, sig_log[0]])
	_check(h.log_panel.get_global_rect().end.x > log0 + 400.0 and h.legend.get_global_rect().end.x > leg0 + 400.0 and h.ledger.foe_r.end.x > foe0 + 400.0,
		"same-height resize shifted right panels (log %.1f->%.1f leg %.1f->%.1f foe %.1f->%.1f)" % [log0, h.log_panel.get_global_rect().end.x, leg0, h.legend.get_global_rect().end.x, foe0, h.ledger.foe_r.end.x])
	# Reverse 3440x1440 -> 2560x1440 via direct _rebuild() (no _process/_layout) proves _rebuild() itself relayouts and emits.
	root.size = Vector2i(2560, 1440); h._rebuild()
	_check(hits[0] == 2 and absf(h.log_panel.get_global_rect().end.x - log0) <= 2.0 and absf(h.legend.get_global_rect().end.x - leg0) <= 2.0,
		"same-height reverse _rebuild relayouts right panels and emits rescaled (hits=%d log=%.1f leg=%.1f)" % [hits[0], h.log_panel.get_global_rect().end.x, h.legend.get_global_rect().end.x])
	h.rescaled.disconnect(on_rescaled); h.toggle_log(); h.set_legend("", "", [])
	for step: Array in SWINGS:
		var sz: Vector2i = step[0]; var sc: float = float(step[1])
		root.size = sz; UiScale.set_player(sc); h._rebuild(); await _frames(2)
		_audit_tree(h.root, Rect2(Vector2.ZERO, Vector2(sz)), "BattleHUD %dx%d@%.2f" % [sz.x, sz.y, sc])
	h.queue_free(); await _frames(3); _check(true, "Battle HUD survived same-height regression + %d swings" % SWINGS.size())
func _thrash_pause_menu(shell: StandInMain) -> void:
	var pm: PauseMenu = PauseMenu.open(shell, {"pause": false, "exits": [["Save and Quit", "", func() -> void: pass]]}) as PauseMenu; await _frames(3)
	for step: Array in SWINGS:
		var sz: Vector2i = step[0]; var sc: float = float(step[1]); var prev_vs: Vector2 = pm._built_vs
		UiScale.set_player(sc); shell.settings["ui_scale"] = sc; root.size = sz
		if Vector2(sz) == prev_vs: pm.rebuild()
		await _frames(3)
		_audit_tree(pm.root, Rect2(Vector2.ZERO, Vector2(sz)), "PauseMenu %dx%d@%.2f" % [sz.x, sz.y, sc])
	pm.open_help(""); await _frames(3); UiScale.set_player(1.40); shell.settings["ui_scale"] = 1.40; root.size = Vector2i(1280, 800); await _frames(3)
	_check(pm._built_vs == Vector2(1280, 800) and is_instance_valid(pm.help_panel), "PauseHelp rebuilt at 1280x800@1.40")
	_audit_tree(pm.root, Rect2(Vector2.ZERO, Vector2(1280, 800)), "PauseHelp 1280x800@1.40")
	pm.close(); await _frames(3); _check(true, "Pause Menu survived %d swings + compact Help" % SWINGS.size())

func _run() -> void:
	root.content_scale_size = Vector2i.ZERO; root.size = Vector2i(1920, 1080); UiScale.set_player(1.0); await _frames(2)
	var base_orphans := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var shell := StandInMain.new(); shell.name = "Main"; root.add_child(shell)
	await _thrash_title(shell); await _thrash_campaign(); await _thrash_battle_hud(); await _thrash_pause_menu(shell)
	shell.queue_free(); UiScale.set_player(1.0); root.size = Vector2i(1920, 1080); await _frames(4)
	T3.clear_static(); Caches.clear_all(); await _frames(2)
	var end_orphans := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	_check(end_orphans <= base_orphans, "zero orphan node leaks (%d -> %d)" % [base_orphans, end_orphans])
	OS.remove_logger(sink)
	_check(sink.rows.is_empty(), "zero engine errors (%d: %s)" % [sink.rows.size(), sink.rows.slice(0, 3)])
	print("chaos_resize_thrash_check: %d checks, %d failed" % [checks, fails]); quit(1 if fails > 0 else 0)
