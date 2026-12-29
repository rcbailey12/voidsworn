extends SceneTree
## Issue 5057 (STAGE5C-ULTRAWIDE-4K-UI-POLISH): headless verification of:
## 1. map3d.gd (UW-01): sheet_veil anchors to design rail width instead of stretching 43% on 21:9/32:9.
## 2. title.gd (UW-02): veil_w caps at 1200 design px on 21:9/32:9 while keeping 16:9 identical.
## 3. fleet_manifest.gd (UW-03): PAGE_W centers the 3 columns on 21:9/32:9 while keeping 16:9 identical at all scales.
## 4. killmail.gd (UW-04): beside_report clears the centered Victory/Defeat modal on 21:9/32:9 without overlap.
## 5. flagship_podium.gd (LY-04): fallback silhouette and outline insets scale by live UiScale.k_for().
## 6. crest.gd (LY-06): default custom_minimum_size scales by UiScale without clobbering explicit caller sizes.

const Guard := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const UI := preload("res://ui/campaign/campaign_ui.gd")
const Story := preload("res://story/story.gd")
const Map3D := preload("res://ui/campaign/map3d.gd")
const Title := preload("res://main/title.gd")
const FleetManifest := preload("res://ui/campaign/fleet_manifest.gd")
const Killmail := preload("res://ui/campaign/killmail.gd")
const Podium := preload("res://ui/campaign/flagship_podium.gd")
const Crest := preload("res://ui/career/crest.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const StaticCaches := preload("res://render/static_caches.gd")


class ErrorCapture extends Logger:
	var lines: Array[String] = []

	func _log_error(fn: String, _file: String, _line: int, code: String, rationale: String, _ed: bool, kind: int, _bt: Array[ScriptBacktrace]) -> void:
		var msg := rationale if rationale != "" else code
		if kind != Logger.ERROR_TYPE_WARNING and not msg.begins_with("placeholder hull: "):
			lines.append("%s: %s" % [fn, msg])


class TitleShell extends Node:
	var settings := {"reduce_motion": true, "volume": 0.7}
	func has_campaign() -> bool: return false
	func save_settings() -> void: pass


var errors := ErrorCapture.new()
var C: Campaign
var ui: UI
var story: Story
var checks := 0
var fails := 0


func _init() -> void:
	OS.add_logger(errors)
	Guard.arm(self, "ultrawide_4k_polish_check", 90.0)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		fails += 1
		printerr("FAIL: " + what)


func _frames(n := 4) -> void:
	for _i in n:
		await process_frame


func _orphans() -> int:
	return int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))


func _run() -> void:
	root.content_scale_size = Vector2i.ZERO
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	C = Campaign.new()
	var err: String = C.load_tables()
	check(err == "", "campaign tables load (%s)" % err)
	if err != "":
		OS.remove_logger(errors)
		quit(1)
		return
	C.persist_on = false
	C.fixed_clock = true
	C.teaching_tips = false
	story = Story.new()
	story.name = "Story"
	story.C = C
	story.career.persist = false
	root.add_child(story)
	ui = UI.new()
	ui.use_3d_map = false
	root.add_child(ui)
	ui.bind(C)
	ui.teaching.disabled = true
	await _frames(3)
	var base_orphans := _orphans()

	await _check_fleet_manifest_ultrawide()
	await _check_killmail_clearance()

	UiScale.set_player(1.0)
	root.size = Vector2i(1920, 1080)
	ui.queue_free()
	story.queue_free()
	await _frames(5)

	await _check_map3d_veil()
	await _check_title_veil()
	await _check_flagship_podium_fallback()
	await _check_crest_default_scaling()

	UiScale.set_player(1.0)
	root.size = Vector2i(1920, 1080)
	T3.clear_static()
	StaticCaches.clear_all()
	await _frames(3)
	var end_orphans := _orphans()
	check(end_orphans <= base_orphans, "zero orphan node leaks (%d -> %d)" % [base_orphans, end_orphans])
	check(errors.lines.is_empty(), "zero engine errors (%d: %s)" % [errors.lines.size(), "; ".join(errors.lines.slice(0, 3))])
	OS.remove_logger(errors)
	print("ultrawide_4k_polish_check: %d checks, %d failed" % [checks, fails])
	quit(1 if fails > 0 else 0)


func _check_map3d_veil() -> void:
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	var chart := Map3D.new()
	root.add_child(chart)
	await _frames(3)

	var cases: Array = [
		[Vector2i(1920, 1080), 0.9, false],
		[Vector2i(1920, 1080), 1.0, false],
		[Vector2i(2560, 1440), 1.0, false],
		[Vector2i(3840, 2160), 1.0, false],
		[Vector2i(3440, 1440), 1.0, true],
		[Vector2i(5120, 1440), 1.0, true],
		[Vector2i(1920, 1080), 1.3, false],
		[Vector2i(600, 1080), 1.0, false],
	]
	for item: Variant in cases:
		var cfg: Array = item as Array
		var sz: Vector2i = cfg[0] as Vector2i
		var sc: float = float(cfg[1])
		var wide: bool = bool(cfg[2])
		root.size = sz
		UiScale.set_player(sc)
		await _frames(2)
		chart.sync()
		await _frames(2)
		var k: float = UiScale.k_for(Vector2(sz))
		var vw: float = float(sz.x)
		var cap: float = minf(vw, float(UiScale.px(Map3D.VEIL_W, k)))
		var capped: bool = vw > float(sz.y) * 2.0 and vw * 0.43 > cap
		var expect_w: float = cap if capped else vw * 0.43
		var tag := "UW-01 map3d %dx%d@%.1fx" % [sz.x, sz.y, sc]
		if capped:
			check(is_zero_approx(chart.sheet_veil.anchor_right) and is_equal_approx(chart.sheet_veil.offset_right, cap),
				"%s: ultrawide sheet_veil caps at design width %.1f (got anchor=%.2f offset=%.1f)" % [tag, cap, chart.sheet_veil.anchor_right, chart.sheet_veil.offset_right])
		else:
			check(is_equal_approx(chart.sheet_veil.anchor_right, 0.43) and is_zero_approx(chart.sheet_veil.offset_right),
				"%s: non-ultrawide sheet_veil keeps 0.43 anchor (got anchor=%.2f offset=%.1f)" % [tag, chart.sheet_veil.anchor_right, chart.sheet_veil.offset_right])
		check(absf(chart.sheet_veil.size.x - expect_w) <= 1.5 and chart.sheet_veil.size.x <= vw + 0.5,
			"%s: sheet_veil rendered width %.1f matches %.1f within viewport" % [tag, chart.sheet_veil.size.x, expect_w])
		if wide:
			check(chart.sheet_veil.size.x < vw * 0.43 - 300.0,
				"%s: ultrawide veil %.1f avoids 43%% over-darkening (old %.1f)" % [tag, chart.sheet_veil.size.x, vw * 0.43])
		elif sz.x * 9 == sz.y * 16:
			check(absf(chart.sheet_veil.size.x - vw * 0.43) <= 1.5,
				"%s: 16:9 veil %.1f matches legacy 43%% (%.1f)" % [tag, chart.sheet_veil.size.x, vw * 0.43])

	chart.queue_free()
	await _frames(3)


func _check_title_veil() -> void:
	var cases: Array = [
		[Vector2i(1920, 1080), 0.9, false],
		[Vector2i(1920, 1080), 1.0, false],
		[Vector2i(2560, 1440), 1.0, false],
		[Vector2i(3840, 2160), 1.0, false],
		[Vector2i(3440, 1440), 1.0, true],
		[Vector2i(5120, 1440), 1.0, true],
		[Vector2i(800, 900), 1.3, false],
	]
	for item: Variant in cases:
		var cfg: Array = item as Array
		var sz: Vector2i = cfg[0] as Vector2i
		var sc: float = float(cfg[1])
		var wide: bool = bool(cfg[2])
		root.size = sz
		UiScale.set_player(sc)
		await _frames(1)
		var shell := TitleShell.new()
		root.add_child(shell)
		var t := Title.new()
		t.main = shell
		shell.add_child(t)
		await _frames(4)
		var tag := "UW-02 title %dx%d@%.1fx" % [sz.x, sz.y, sc]
		var vw: float = float(sz.x)
		var cap: float = minf(vw, float(t.s(1200))) if vw > float(sz.y) * 2.0 else vw
		var expect_w: float = clampf(vw * 0.62, minf(cap, float(t.s(900))), cap)
		check(is_instance_valid(t._veil) and is_equal_approx(t._veil.offset_right, expect_w),
			"%s: veil_w %.1f matches expected %.1f" % [tag, t._veil.offset_right if is_instance_valid(t._veil) else -1.0, expect_w])
		if is_instance_valid(t._veil):
			if wide:
				check(t._veil.offset_right <= float(t.s(1200)) + 0.5 and t._veil.offset_right < vw * 0.62 - 500.0,
					"%s: ultrawide veil capped at 1200 design px (got %.1f vs old %.1f)" % [tag, t._veil.offset_right, vw * 0.62])
			elif sz.x * 9 == sz.y * 16:
				check(is_equal_approx(t._veil.offset_right, vw * 0.62),
					"%s: 16:9 veil stays identical at 62%% (%.1f)" % [tag, t._veil.offset_right])
		shell.queue_free()
		await _frames(3)


func _check_fleet_manifest_ultrawide() -> void:
	C.RUN = null
	C.META = C.migrateMeta(C.defaultMeta())
	C.META["admirals"]["vex"] = true
	C.rng.rnd_seed(5057)
	C.newRun("vex", "sunward")
	C.modal_d = null
	while C.RUN["fleet"].size() < 6:
		C.RUN["fleet"].append(C.newShip("penitent"))

	var cases: Array = [
		[Vector2i(1920, 1080), 1.0, false],
		[Vector2i(1920, 1080), 0.8, false],
		[Vector2i(1920, 1080), 1.3, false],
		[Vector2i(2560, 1440), 1.0, false],
		[Vector2i(3840, 2160), 1.0, false],
		[Vector2i(3440, 1440), 1.0, true],
		[Vector2i(3440, 1440), 1.15, true],
		[Vector2i(3440, 1440), 1.3, true],
		[Vector2i(5120, 1440), 1.0, true],
		[Vector2i(2560, 1080), 1.4, true],
	]
	for item: Variant in cases:
		var cfg: Array = item as Array
		var sz: Vector2i = cfg[0] as Vector2i
		var sc: float = float(cfg[1])
		var wide: bool = bool(cfg[2])
		root.size = sz
		UiScale.set_player(sc)
		ui._rescale()
		C.fleetScreen("")
		await _frames(4)
		var fm: FleetManifest = ui.fleet_manifest as FleetManifest
		var tag := "UW-03 FL5 %dx%d@%.2fx" % [sz.x, sz.y, sc]
		check(fm != null and fm.workspace != null and fm.detail != null and fm.primary != null, tag + ": manifest built")
		if fm == null:
			continue
		var usable: float = fm.manifest_w + fm.middle_w + fm.sheet_w
		check(is_equal_approx(fm.manifest_w / usable, 0.32) and is_equal_approx(fm.middle_w / usable, 0.42) and is_equal_approx(fm.sheet_w / usable, 0.26),
			"%s: preserves 32/42/26 column proportions" % tag)
		var expect_pw: float = minf(fm.width, FleetManifest.PAGE_W) if wide else fm.width
		var expect_px: float = (fm.width - expect_pw) * 0.5 + 72.0
		check(is_equal_approx(fm.page_w, expect_pw) and is_equal_approx(fm.page_x, expect_px),
			"%s: page_w=%.1f (expect %.1f), page_x=%.1f (expect %.1f)" % [tag, fm.page_w, expect_pw, fm.page_x, expect_px])
		var right_margin: float = fm.width - (fm.sheet_x + fm.sheet_w)
		check(absf(fm.page_x - right_margin) <= 1.0,
			"%s: symmetric horizontal centering (left=%.1f right=%.1f)" % [tag, fm.page_x, right_margin])
		if wide and fm.width > FleetManifest.PAGE_W + 1.0:
			check(fm.page_w <= FleetManifest.PAGE_W + 0.1 and fm.page_x > 72.5,
				"%s: ultrawide caps page_w at %.0f and centers columns" % [tag, FleetManifest.PAGE_W])
		else:
			check(is_equal_approx(fm.page_x, 72.0), "%s: non-ultrawide or narrow keeps 72 px left edge" % tag)
		var view_rect := Rect2(Vector2.ZERO, Vector2(sz)).grow(1.5)
		check(view_rect.encloses(fm.manifest_scroll.get_global_rect()) and view_rect.encloses(fm.workspace.get_global_rect())
			and view_rect.encloses(fm.detail.get_global_rect()) and view_rect.encloses(fm.primary.get_global_rect()),
			"%s: all columns and DONE button stay inside viewport" % tag)
		var scroll_x: float = fm.manifest_scroll.get_global_rect().position.x
		check(absf(scroll_x - (fm.page_x - 22.0) * fm.k) <= 1.5,
			"%s: ship list scroll left edge %.1f matches (page_x-22)*k %.1f" % [tag, scroll_x, (fm.page_x - 22.0) * fm.k])
		var list_box: Node = fm.manifest_scroll.get_child(0) if fm.manifest_scroll.get_child_count() > 0 else null
		var first_head: Node = list_box.get_child(0) if list_box != null and list_box.get_child_count() > 0 else null
		var head_lbl: Label = first_head.get_child(0) as Label if first_head != null and first_head.get_child_count() > 0 else null
		check(head_lbl != null and absf(head_lbl.get_global_rect().position.x - fm.page_x * fm.k) <= 1.5,
			"%s: ship list drawn left edge %.1f matches page_x*k %.1f" % [tag, head_lbl.get_global_rect().position.x if head_lbl != null else -1.0, fm.page_x * fm.k])


func _sample_loss_record() -> Dictionary:
	return {
		"captain": {"full_name": "Captain Orin Vale", "callsign": "Ash", "portrait_id": ""},
		"ship_name": "Vigilant Ash",
		"ship_class": "Frigate",
		"hazard_name": "",
		"killer_ship_name": "Iron Vanguard",
		"killer_ship_class": "Cruiser",
		"weapon_name": "Lance battery",
		"battle": 2,
		"round": 4,
		"final_damage": 64.0,
		"assists": [{"ship_name": "Picket Two", "ship_class": "Corvette", "damage_share": 0.25}],
	}


func _check_killmail_clearance() -> void:
	C.RUN = null
	C.META = C.migrateMeta(C.defaultMeta())
	C.META["admirals"]["vex"] = true
	C.rng.rnd_seed(5058)
	C.newRun("vex", "sunward")
	C.mapScreen()
	var stop: Dictionary = C.RUN["map"]["cols"][0][0]
	stop["rw"] = {"k": "cred"}
	C.RUN["pos"] = stop["id"]
	C.RUN["curNode"] = stop["id"]
	var record := _sample_loss_record()

	var cases: Array = [
		[Vector2i(1920, 1080), 0.9, "legacy"],
		[Vector2i(1920, 1080), 1.0, "legacy"],
		[Vector2i(2560, 1440), 1.0, "legacy"],
		[Vector2i(3840, 2160), 1.0, "legacy"],
		[Vector2i(3440, 1440), 1.0, "clear"],
		[Vector2i(3440, 1440), 1.15, "clear"],
		[Vector2i(3440, 1440), 1.3, "clear"],
		[Vector2i(3440, 1440), 1.4, "solo"],
		[Vector2i(5120, 1440), 1.0, "clear"],
	]
	for item: Variant in cases:
		var cfg: Array = item as Array
		var sz: Vector2i = cfg[0] as Vector2i
		var sc: float = float(cfg[1])
		var mode: String = str(cfg[2])
		root.size = sz
		UiScale.set_player(sc)
		ui._rescale()
		stop["done"] = false
		C.RUN["pos"] = stop["id"]
		C.RUN["curNode"] = stop["id"]
		var summary := {"cfg": {"kind": "battle", "node": stop["id"], "winCred": 80}, "kills": 2, "rounds": 4, "lost": [], "xp": [], "wrecks": []}
		C.rewardFlow(summary)
		await _frames(4)
		var dlg: Control = ui.modal_box.find_child("CampaignDialog", true, false) as Control
		var tag := "UW-04 killmail %dx%d@%.2fx" % [sz.x, sz.y, sc]
		check(dlg != null, tag + ": Victory CampaignDialog opened")
		Killmail.open(ui.modal_box, record, ui.k, C.clsName, true)
		await _frames(4)
		var mail: Control = ui.modal_box.get_node_or_null("Killmail") as Control
		var card: Control = mail.find_child("KillmailCard", true, false) as Control if mail != null else null
		check(mail != null and card != null, tag + ": KillmailCard opened beside report")
		if dlg != null and card != null:
			var dlg_r := dlg.get_global_rect()
			var card_r := card.get_global_rect()
			var view_rect := Rect2(Vector2.ZERO, Vector2(sz)).grow(1.5)
			check(view_rect.encloses(card_r), "%s: KillmailCard stays inside viewport (%s)" % [tag, str(card_r)])
			if mode == "clear":
				var min_gap := float(UiScale.px(Killmail.CLEAR_GAP, ui.k)) - 1.5
				check(not dlg_r.intersects(card_r) and card_r.position.x >= dlg_r.end.x + min_gap,
					"%s: Killmail clears report modal cleanly (card.x=%.1f, dlg.end.x=%.1f)" % [tag, card_r.position.x, dlg_r.end.x])
				check(card_r.position.x - dlg_r.end.x <= float(UiScale.px(80.0, ui.k)),
					"%s: Killmail stays near report modal without bezel drift (gap=%.1f)" % [tag, card_r.position.x - dlg_r.end.x])
			elif mode == "solo":
				check(absf(card_r.get_center().x - float(sz.x) * 0.5) <= 2.0,
					"%s: ultrawide over-tight scale falls back to centered solo modal (center=%.1f vs %.1f)" % [tag, card_r.get_center().x, float(sz.x) * 0.5])
			else:
				var center: CenterContainer = mail.get_child(1) as CenterContainer
				check(center != null and is_equal_approx(center.anchor_left, 0.34) and is_equal_approx(center.anchor_top, 0.12),
					"%s: 16:9 preserves legacy beside_report anchor placement" % tag)
		if mail != null:
			mail._close()
		C.close_modal()
		await _frames(3)

	# Non-beside Killmail stays centered even on 21:9 ultrawide (wait for viewport size_changed render flush first).
	root.size = Vector2i(3440, 1440)
	UiScale.set_player(1.0)
	ui._rescale()
	await _frames(3)
	Killmail.open(ui.modal_box, record, ui.k, C.clsName, false)
	await _frames(4)
	var solo: Control = ui.modal_box.get_node_or_null("Killmail") as Control
	var solo_card: Control = solo.find_child("KillmailCard", true, false) as Control if solo != null else null
	var solo_cx: float = solo_card.get_global_rect().get_center().x if solo_card != null else -1.0
	check(solo_card != null and absf(solo_cx - 1720.0) <= 2.0,
		"UW-04 non-beside killmail stays centered on 3440x1440 (solo=%s cx=%.1f)" % [str(solo != null), solo_cx])
	if solo != null:
		solo._close()
	await _frames(3)


func _check_flagship_podium_fallback() -> void:
	# 1. Gantry outline fallback offsets scale by live UiScale.k_for() across 1080p, 1440p, 4K, 4K@1.3x, and 21:9.
	var p := Podium.new()
	p.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var box := Control.new()
	p.add_child(box)
	p._vp = SubViewport.new()
	box.add_child(p._vp)
	p.resized.connect(p._frame)
	root.size = Vector2i(3840, 2160)
	UiScale.set_player(1.0)
	p._add_outline("sunward", "Cruiser", Color.ORANGE)
	root.add_child(p)
	await _frames(3)
	var ol: float = p._outline.offset_left if is_instance_valid(p._outline) else -1.0
	var ot: float = p._outline.offset_top if is_instance_valid(p._outline) else -1.0
	check(is_instance_valid(p._outline) and is_equal_approx(ol, 48.0)
		and is_equal_approx(p._outline.offset_right, -48.0) and is_equal_approx(ot, 80.0)
		and is_equal_approx(p._outline.offset_bottom, -80.0),
		"LY-04 off-tree outline snaps to 4K offsets on tree entry (%.1f, %.1f)" % [ol, ot])

	for item: Variant in [
		[Vector2i(1920, 1080), 1.0],
		[Vector2i(2560, 1440), 1.0],
		[Vector2i(3840, 2160), 1.0],
		[Vector2i(3840, 2160), 1.3],
		[Vector2i(3440, 1440), 1.0],
	]:
		var cfg: Array = item as Array
		var sz: Vector2i = cfg[0] as Vector2i
		var sc: float = float(cfg[1])
		root.size = sz
		UiScale.set_player(sc)
		await _frames(2)
		p._frame()
		var k: float = UiScale.k_for(Vector2(sz))
		var ox: float = float(UiScale.px(24.0, k))
		var oy: float = float(UiScale.px(40.0, k))
		var tag := "LY-04 outline %dx%d@%.1fx" % [sz.x, sz.y, sc]
		check(is_equal_approx(p._outline.offset_left, ox) and is_equal_approx(p._outline.offset_right, -ox)
			and is_equal_approx(p._outline.offset_top, oy) and is_equal_approx(p._outline.offset_bottom, -oy),
			"%s: offsets (%.1f, %.1f, %.1f, %.1f) match scaled (%.1f, %.1f)" % [tag, p._outline.offset_left, p._outline.offset_right, p._outline.offset_top, p._outline.offset_bottom, ox, oy])

	# 2. Podium silhouette fallback inset scales by live UiScale.k_for() too.
	p._camera = Camera3D.new()
	p._vp.add_child(p._camera)
	p._fit_horizontal = 0.4
	p._fit_vertical = 0.23
	p._fit_depth = 10.0
	root.size = Vector2i(3840, 2160)
	UiScale.set_player(1.0)
	await _frames(2)
	p._show_silhouette("V16_37", Color.ORANGE)
	p._fit_camera()
	check(is_instance_valid(p._silhouette) and is_equal_approx(p._silhouette.offset_left, 48.0)
		and is_equal_approx(p._silhouette.offset_right, -48.0),
		"LY-04 podium silhouette inset scales to 48 px at 4K (got %.1f, %.1f)" % [p._silhouette.offset_left if is_instance_valid(p._silhouette) else -1.0, p._silhouette.offset_right if is_instance_valid(p._silhouette) else 1.0])

	p.queue_free()
	await _frames(3)


func _check_crest_default_scaling() -> void:
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	await _frames(2)

	var c_def := Crest.new()
	c_def.fac = "sunward"
	root.add_child(c_def)
	var c_pre := Crest.new()
	c_pre.fac = "meridian"
	c_pre.custom_minimum_size = Vector2(64.0, 64.0)
	root.add_child(c_pre)
	var c_post := Crest.new()
	c_post.fac = "eclipse"
	root.add_child(c_post)
	await _frames(2)
	check(c_def.custom_minimum_size == Vector2(56.0, 56.0), "LY-06 default crest is 56x56 at 1080p")
	check(c_pre.custom_minimum_size == Vector2(64.0, 64.0), "LY-06 pre-set caller size 64x64 is preserved")
	c_post.custom_minimum_size = Vector2(88.0, 88.0)

	for item: Variant in [
		[Vector2i(2560, 1440), 1.0],
		[Vector2i(3840, 2160), 1.0],
		[Vector2i(3440, 1440), 1.0],
	]:
		var cfg: Array = item as Array
		var sz: Vector2i = cfg[0] as Vector2i
		var sc: float = float(cfg[1])
		root.size = sz
		UiScale.set_player(sc)
		await _frames(2)
		var side: float = float(UiScale.px(Crest.DEFAULT_SIZE, UiScale.k_for(Vector2(sz))))
		var tag := "LY-06 crest %dx%d@%.1fx" % [sz.x, sz.y, sc]
		check(c_def.custom_minimum_size == Vector2(side, side),
			"%s: default crest resizes to %.0fx%.0f (got %s)" % [tag, side, side, str(c_def.custom_minimum_size)])
		check(c_pre.custom_minimum_size == Vector2(64.0, 64.0), "%s: pre-set explicit size unchanged" % tag)
		check(c_post.custom_minimum_size == Vector2(88.0, 88.0), "%s: post-ready explicit size unchanged" % tag)

	root.size = Vector2i(3840, 2160)
	UiScale.set_player(1.3)
	await _frames(2)
	var c_4k := Crest.new()
	c_4k.fac = "glasswrights"
	root.add_child(c_4k)
	await _frames(2)
	var side_4k: float = float(UiScale.px(Crest.DEFAULT_SIZE, UiScale.k_for(Vector2(3840, 2160))))
	check(c_4k.custom_minimum_size == Vector2(side_4k, side_4k),
		"LY-06 fresh crest at 4K@1.3x initializes to %.0fx%.0f (got %s)" % [side_4k, side_4k, str(c_4k.custom_minimum_size)])

	for node: Node in [c_def, c_pre, c_post, c_4k]:
		node.queue_free()
	await _frames(3)
