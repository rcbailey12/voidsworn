extends SceneTree
## Refs #4816. Exercise the real map page and its hover targets without loading 3D ship meshes.

const Guard := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const UI := preload("res://ui/campaign/campaign_ui.gd")
const Bar := preload("res://ui/campaign/map_status_bar.gd")
const View := preload("res://campaign/campaign_view.gd")
const Scale := preload("res://ui/ui_scale.gd")
const Picture := preload("res://tools/picture_provenance.gd")
const Windows := [Vector2i(1280, 720), Vector2i(1280, 1024), Vector2i(1920, 1080), Vector2i(2560, 1440)]
var C := Campaign.new()
var ui := UI.new()
var checks := 0
var failures := 0
var tag := ""


func _init() -> void:
	Guard.arm(self, "map_status_bar_check", 180.0)
	_run.call_deferred()


func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		if failures <= 30: printerr("FAIL: %s %s" % [tag, message])


func _frames(n := 5) -> void:
	for i in n: await process_frame


func _run() -> void:
	root.content_scale_size = Vector2i.ZERO
	root.size = Windows[2]
	Scale.set_player(1.0)
	check(C.load_tables() == "", "campaign tables")
	C.persist_on = false
	C.fixed_clock = true
	C.teaching_tips = false
	UI.prefs_path = "user://map_status_bar_check.json"
	ui.use_3d_map = false
	root.add_child(ui)
	ui.bind(C)
	ui.teaching.disabled = true
	ui.map3d.intel = preload("res://ui/campaign/map_intel.gd").new(C)
	var args := OS.get_cmdline_user_args()
	if args.size() == 2 and args[0] == "--shots":
		await _proof(args[1])
	else:
		await _conditions()
		await _teaching()
		await _strike_warning()
		for window in Windows:
			for scale in [0.90, 1.00, 1.30]:
				root.size = window
				Scale.set_player(scale)
				ui._rescale()
				for chorus in [false, true]:
					_start(chorus, true, 10)
					tag = "%s %.2f %s" % [window, scale, C.RUN.fac]
					await _layout()
	Scale.set_player(1.0)
	ui.queue_free()
	await _frames()
	preload("res://render/static_caches.gd").clear_all()
	print("map_status_bar_check: %d checks, %d failed" % [checks, failures])
	quit(1 if failures else 0)


func _start(chorus := false, strike := false, count := 3) -> void:
	C.RUN = null
	C.SAVED_RUN = null
	C.META = C.defaultMeta()
	C.seed_rng(4816)
	var admiral := "matriarch" if chorus else "vex"
	C.META.admirals[admiral] = true
	C.newRun(admiral, C.ADMIRALS[admiral].fac)
	var run: Dictionary = C.RUN
	while run.fleet.size() < count: run.fleet.append(C.newShip(run.fleet[2].tpl))
	run.fleet[1].hp = floor(run.fleet[1].hp * 0.45)
	run.map.cond = "scarce"
	run["mapTrial"] = true
	run.stats.battles = 1
	run.credits = 12345
	if chorus: run.bio = 54321
	run.boons = C.BOONS.keys().slice(0, 8).map(func(id): return {"id": id, "r": 0})
	run.relics = C.RELICS.keys().slice(0, 8)
	C.ensureHunter().met = 0 if strike else run.sector
	run.hunterStrike = strike
	run.hunterClock = 2.5
	C.mapScreen()
	C.modal_d = null
	ui._store_fleet_hidden(false)


func _snapshot() -> Array:
	return [JSON.stringify(C.RUN, "", false, true), JSON.stringify(C.META, "", false, true), C.rng.rng_s]


func _draw_page() -> void:
	ui._dirty = false
	ui.render()
	await _frames()


func _shown(id: String, kind := "Control") -> Array:
	return ui.page_box.find_children(id, kind, true, false).filter(func(c): return c.is_visible_in_tree())


func _one(id: String) -> Control:
	var matches := _shown(id)
	check(matches.size() == 1, "%s appears once (%d)" % [id, matches.size()])
	return matches.front() if matches else null


func _words(c: Control) -> Array:
	return c.find_children("*", "Label", true, false).filter(func(l): return l.is_visible_in_tree()).map(func(l): return l.text)


func _hover(c: Control) -> void:
	var event := InputEventMouseMotion.new()
	event.position = c.get_global_rect().get_center()
	event.global_position = event.position
	root.push_input(event, true)
	check(root.gui_get_hovered_control() == c, "%s owns its hover" % c.name)


func _conditions() -> void:
	_start()
	var original: Dictionary = C.SECTOR_CONDS
	C.SECTOR_CONDS = original.duplicate(true)
	var table: Dictionary = C.SECTOR_CONDS
	for change in [false, true]:
		if change:
			table.dark.d = table.dark.d.replace("15", "37")
			table.wreck.d = table.wreck.d.replace("10", "29")
			table.ion.regen = 0.67
			table.wreck.cred = 0.18
			table.war.cred = 0.32
			table.scarce.merge({"price": 1.34, "repair": 0.71, "cred": 0.42}, true)
		var expected := {
			"dark": [["nebula", "focus"], ["-37" if change else "-15"]],
			"ion": [["shield"], ["-33%" if change else "-25%"]],
			"wreck": [["coins", "focus"], ["+18%", "-29"] if change else ["+15%", "-10"]],
			"war": [["war_banner", "coins"], ["+32%" if change else "+20%"]],
			"scarce": [["shop_price", "repair", "coins"], ["+34%", "-29%", "+42%"] if change else ["+20%", "-25%", "+25%"]]}
		for id in table:
			tag = "%s (changed=%s)" % [id, change]
			C.RUN.map.cond = id
			var before := _snapshot()
			await _draw_page()
			var chip := _one("SectorCondition")
			var icons := chip.find_children("*", "TextureRect", true, false)
			check(icons.map(func(c): return str(c.name)) == expected[id][0] and icons.all(func(c): return c.texture != null), "KEEL marks")
			check(_words(chip) == expected[id][1], "live figures %s vs %s" % [_words(chip), expected[id][1]])
			_hover(chip)
			await _frames(2)
			var tip: Control = chip.find_child("Explanation", true, false)
			check(tip.is_visible_in_tree() and _words(tip) == [chip.accessibility_description] and chip.accessibility_description.begins_with(View.sector_notes(C).cond_n + "\n"), "full rule on hover")
			for figure: String in expected[id][1]:
				check(figure.substr(1) in chip.accessibility_description, "hover agrees with " + figure)
			check(_snapshot() == before, "build and hover are read-only")
	C.SECTOR_CONDS = original
	C.RUN.map.cond = null
	await _draw_page()
	check(_shown("SectorCondition").is_empty(), "no empty condition")
	_start(true)
	C.RUN.map.cond = "wreck"
	await _draw_page()
	check("biomass" in _one("SectorCondition").accessibility_description, "Chorus wreck pay")


func _teaching() -> void:
	_start(false, true)
	for battles in [0, 1]:
		tag = "strike, battles %d" % battles
		C.RUN.stats.battles = battles
		await _draw_page()
		_clock(battles > 0)
	for sector in [1, 2, 3]:
		C.RUN.sector = sector
		C.ensureHunter().met = sector
		C.RUN.hunterStrike = false
		C.RUN.pos = C.RUN.map.cols[sector][0].id
		await _draw_page()
		_clock(false)
		_sector()
	C.RUN.mapTrial = false
	await _draw_page()
	check(_shown("MapTrialStatus").is_empty(), "trial label absent on ordinary maps")


func _strike_warning() -> void:
	_start()
	C.ensureHunter().met = 0
	for arms in [true, false]:
		tag = "hidden clock, arms=%s" % arms
		C.RUN.hunterClock = float(C.HUNTER_CLOCK) - 0.5 if arms else 0.0
		await _draw_page()
		check(ui._lookahead(ui.picked).arms == arms, "picked fight has the expected strike forecast")
		check(_shown("HunterClock").is_empty(), "no clock before the strike is armed")
		var tip := _one("RouteDetails").tooltip_text
		check(tip.contains("This jump fills the clock and arms his strike") == arms, "Route details warns only on the arming jump")
		check("Hunter clock" not in tip, "Route details omits the clock counts")


func _clock(expected: bool) -> void:
	var clocks := _shown("HunterClock")
	check(ui.hunter_strip_shown() == expected and clocks.size() == int(expected), "clock and teaching gate agree")
	var hunter := View.hunter(C)
	check("clock" not in _one("RouteDetails").tooltip_text.to_lower(), "no second clock on the route hover")
	if expected and clocks:
		var facts := Bar.facts(C, ui.fleet_hidden, true)
		check(facts.hunter.clock == hunter.clock and facts.hunter.clock_max == hunter.clock_max, "current and maximum ticks from View")
		check(_one("MapStatusBar").is_ancestor_of(clocks[0]) and clocks[0].tooltip_text.contains("Hunter clock %s of %s" % [C.numstr(hunter.clock), C.numstr(hunter.clock_max)]), "live clock in bar")
		_hover(clocks[0])
	if hunter.strike:
		var strip := _one("HunterStrip")
		check(_words(strip) == ["Hunter", hunter.full] and strip.find_child("Dossier", true, false) != null and strip.find_child("LookHunt", true, false) == null, "only the name and Dossier in the strip")
	else: check(_shown("HunterStrip").is_empty(), "quiet Hunter")


func _sector() -> void:
	var header := View.header(C)
	var jump := _one("SectorJump")
	check(_words(jump) == ["Sector " + header.sector_roman, "Jump", "%d / %d" % [header.jump, header.jumps]], "live sector and jump")
	check(jump.tooltip_text == "Sector %s\n%s\nJump %d of %d" % [header.sector_roman, header.region, header.jump, header.jumps], "sector title and full jump hover")
	check(_words(_one("SectorHeader")) == [header.region.to_upper(), "Held by the " + header.holder.trim_prefix("The "), "Test map package on"], "region, holder and trial alone under the bar")


func _fleet(hidden: bool) -> void:
	var bar := _one("MapStatusBar")
	var ships := View.fleet_rows(C)
	var outlines := bar.find_children("*", "Control", true, false).filter(func(c): return c is Bar.Gauge and c.is_visible_in_tree())
	check(ui.fleet_hidden == hidden and _shown("FleetScroll").size() == int(not hidden), "fleet rows follow the fold")
	check(ships.size() == 10 and outlines.size() == (ships.size() if hidden else 0), "exactly one hull per folded ship")
	for i in outlines.size():
		var spec: Dictionary = outlines[i].spec
		check(spec.code == ships[i].hull_code and spec.left == ships[i].frac and spec.flag == ships[i].flagship, "ship %d outline" % i)


func _separate(nodes: Array, bounds: Rect2) -> void:
	for i in nodes.size():
		var area: Rect2 = nodes[i].get_global_rect()
		check(area.has_area() and bounds.grow(1).encloses(area), "%s %s inside %s" % [nodes[i].name, area, bounds])
		for j in i:
			var other: Rect2 = nodes[j].get_global_rect()
			check(not area.intersects(other), "%s %s clear of %s %s" % [nodes[i].name, area, nodes[j].name, other])


func _page(hidden: bool) -> void:
	var bar := _one("MapStatusBar")
	check(_shown("MapPurse").is_empty(), "old MapPurse removed")
	check(ui.map3d.chrome.count(bar) == 1, "live bar in map3d.chrome")
	_sector()
	_clock(true)
	_fleet(hidden)
	var p := View.purse(C)
	var money := _one("MapCurrency")
	var cp := _one("MapCP")
	var amount: String = C.numstr(p.bio if p.has("bio") else p.credits)
	check(_words(money) == ["Biomass" if p.has("bio") else "Credits", amount.left(2) + "," + amount.right(3)] and amount.length() == 5, "five-figure purse")
	check(_words(cp) == ["CP", C.numstr(p.cp) + " / " + C.numstr(p.cp_cap)], "CP used and capacity")
	var cond := _one("SectorCondition")
	check(cond.accessibility_description.ends_with(View.sector_notes(C).cond_d), "full scarcity rule with faction terms")
	var sheet := _one("OrdersSheet")
	_separate([bar, _one("MapLinks"), sheet, _one("BuildStrip")], root.get_visible_rect())
	check(_one("MapKey").get_global_rect() == ui.stop_legend_rect(), "teaching clears the entire Map Key")
	_separate([_one("SectorHeader"), _one("FleetBlock"), _one("HunterStrip"), _one("RouteBlock")], sheet.get_global_rect())
	var groups := [_one("SectorJump"), cond, money, cp, _one("HunterClock")]
	if hidden: groups.append(_one("FleetOutlines"))
	for group in groups: check(bar.is_ancestor_of(group), "%s lives in the bar" % group.name)
	_separate(groups, bar.get_global_rect())
	var pieces := []
	for c: Control in bar.find_children("*", "Control", true, false):
		if not c.is_visible_in_tree() or c.top_level: continue
		if c is Label:
			var ink := c.get_theme_color("font_color").srgb_to_linear().get_luminance()
			var face := Bar.Kit.colour(&"face").srgb_to_linear().get_luminance()
			check((ink + 0.05) / (face + 0.05) >= 4.5 and c.get_theme_font_size("font_size") >= ui.px(17), "contrast and size of " + c.text)
			check(c.get_line_count() == 1 and not c.clip_text and c.size.x >= c.get_minimum_size().x, "intact " + c.text)
		if c is Label or c is TextureRect or c is Bar.Gauge: pieces.append(c)
	_separate(pieces, bar.get_global_rect())
	for target in [money, cp, _one("SectorJump")]: _hover(target)


func _layout() -> void:
	var before := _snapshot()
	await _draw_page()
	_page(false)
	if root.size == Windows[1]:
		_one("HideFleet").pressed.emit()
		_one("HideFleet").pressed.emit()
		await create_timer(0.2).timeout
		await _frames()
		_fleet(false)
	ui.set_fleet_hidden(true)
	_fleet(true)
	await _frames()
	_page(true)
	ui.set_fleet_hidden(false)
	ui.set_fleet_hidden(true)
	_fleet(true)
	await _frames()
	_one("HideFleet").pressed.emit()
	_one("HideFleet").pressed.emit()
	await create_timer(0.2).timeout
	await _frames()
	_fleet(true)
	check(before == _snapshot(), "render, hovers, route forecast and fast toggles preserve run, meta and RNG")


# Native 1080p crops. The software adapter and isolated profile are selected by the local proof runner.
func _proof(folder: String) -> void:
	var adapter := RenderingServer.get_video_adapter_name()
	print("ME-A proof on ", adapter)
	check(adapter.contains("Microsoft Basic Render") and root.size == Windows[2], "1080p software render")
	if failures: return
	var sheet := Image.create(1300, 720, false, Image.FORMAT_RGB8)
	sheet.fill(UI.INK)
	var y := 10
	var width := 0
	for i in 4:
		_start(i == 2, i == 3, 10 if i == 1 else 3)
		C.RUN.map.cond = ["dark", "wreck", "scarce", "ion"][i]
		C.RUN.mapTrial = false
		C.RUN.pos = C.RUN.map.cols[i][0].id
		C.RUN.sector = [1, 2, 2, 3][i]
		C.RUN.cpCap += 3 * (C.RUN.sector - 1)
		if i == 1:
			for j in [4, 6, 8]: C.RUN.fleet[j].hp = floor(C.RUN.fleet[j].hp * (0.14 + 0.07 * j))
		ui._store_fleet_hidden(i == 1)
		await _draw_page()
		await create_timer(0.4).timeout
		await RenderingServer.frame_post_draw
		var image := root.get_texture().get_image()
		image.convert(sheet.get_format())
		var parts := ["MapStatusBar"]
		if i < 2: parts.append("FleetBlock")
		if i == 3: parts.append("HunterStrip")
		for part in parts:
			var crop := Rect2i(_one(part).get_global_rect()).grow(4)
			sheet.blit_rect(image, crop, Vector2i(12, y))
			width = maxi(width, crop.size.x)
			y += crop.size.y
		y += 10
	check(y <= 620 and width + 24 <= sheet.get_width(), "every native crop fits")
	check(Picture.save_png(sheet.get_region(Rect2i(0, 0, width + 24, y)), folder.path_join("M3_map_bar.png"), "cloud direction check", true) == OK, "proof PNG saved")
