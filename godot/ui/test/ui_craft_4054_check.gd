extends SceneTree
## Headless checks for the Wave 2 craft pass. The live battle input paths run in h5_h6b_hud_check.

const Campaign = preload("res://campaign/campaign.gd")
const UI = preload("res://ui/campaign/campaign_ui.gd")
const Wreck = preload("res://ui/campaign/wreck_ledger.gd")
const Debrief = preload("res://ui/campaign/debrief_ledger.gd")
const Hud = preload("res://ui/battle/hud.gd")
const Ledger = preload("res://ui/battle/ledger.gd")
const T3 = preload("res://ui/theme/t3_kit.gd")
const GS = preload("res://ui/theme/glass_shell.gd")

var checks := 0
var failures := 0


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: " + message)


func run() -> void:
	var hud := Hud.new()
	hud.k = 1.0
	var guides: Array[Dictionary] = [
		{"at": Vector2(40, 20), "count": 1}, {"at": Vector2(90, 20), "count": 2},
		{"at": Vector2(180, 20), "count": 1}, {"at": Vector2(290, 20), "count": 1}]
	var spaced := hud._space_guides(guides, Rect2(200, 0, 52, 110))
	check(spaced.size() == 2 and spaced[0].count == 3 and spaced[1].at == guides[3].at,
		"cluster enemy counts, exclude a disc clipping the pinned target")
	check(guides[0].count == 1, "repeating a layout cannot accumulate edge counts")
	hud.free()
	var ledger := Ledger.new()
	ledger.f_body = GS.sheet_body()
	var entry := "Brightness of the Morning opens fire with the Oath lance: 14 hull damage"
	var line := ledger._log_caption(entry, 300)
	check(line.ends_with("14 hull damage") and ledger._width(line, ledger.f_body, 17) <= 301, "long log keeps damage type")
	ledger.free()

	var campaign := Campaign.new()
	check(campaign.load_tables().is_empty(), "campaign tables load")
	campaign.persist_on = false
	campaign.RUN = {"fac": "voidsworn"}
	var ui := UI.new()
	ui.C = campaign
	ui.font_num = GS.num()
	var quote := ui._yard_repair_label([{"stat_key": "hull", "old": 5, "delta": 165, "cost": 83},
		{"stat_key": "max_hull", "old": 170}], " cr")
	check(quote == "Repair +165 hull · 83 cr", "repair shows gain, price and unit")
	for scale in [0.9, 1.0, 1.3]:
		ui.k = scale
		var bars := []
		for hp in [7, 135]:
			var row := ui._fleet_line({"hp": hp, "max_hp": hp, "frac": 1.0, "flagship": false,
				"name": "Ship", "cls": "Cruiser", "mk": "I", "captain": "", "promotion": false}, 42)
			root.add_child(row)
			row.size = Vector2(520, 62) * scale
			await process_frame
			await process_frame
			bars.append(row.get_child(2).position.x)
			row.free()
		check(bars[0] > 0 and bars[0] == bars[1], "fleet hull bars align at %s" % scale)
	ui.free()

	var report := Debrief.new()
	report.d = {"victory": false, "abandoned": false}
	report.R = {"stats": {"lost": 0}}
	check(report._headline() == "Expedition ended", "a clean run never says the fleet was lost")
	report.R.stats.lost = 2
	check(report._headline() == "The fleet is lost", "a defeat still reports the loss")
	report.free()
	var gauge := T3.level_gauge(1.0, Wreck.cp_cells(9), 7.0 / 9.0)
	check(gauge.get_child_count() == 9 and gauge.get_children().filter(func(c): return c.get_meta("t3_fill") == 1.0).size() == 7,
		"seven of nine command points lights seven cells out of nine")
	check(Wreck.cp_cells(12) == 12 and Wreck.cp_cells(13) == 10, "large gauges switch to tenths only above twelve")
	gauge.free()
	var commit := Button.new()
	commit.text = "Confirm salvage"
	T3.go(commit)
	check(commit.text == "CONFIRM SALVAGE" and commit.alignment == HORIZONTAL_ALIGNMENT_CENTER
		and commit.get_theme_font("font") == GS.sheet_name(), "primary action uses centered display caps")
	commit.free()
	print("UI craft 4054: %d checks, %d failed" % [checks, failures])
	quit(1 if failures else 0)
