extends "res://ui/campaign/test/desk_split_check.gd"
# Issue 4829, Pack 2 N3: the right half of the NRA-2 New Run desk (ui/campaign/desk_hero.gd).
#   godot --headless --path godot --script res://ui/campaign/test/desk_hero_check.gd
# All 24 admirals with both fleets at the blueprint's eight windows. A second campaign runs newRun, so every shield and hull
# figure is held against the ships a run really gets, never against the desk's own sums. The strip forms are typed from the
# blueprint. A pick, a hover, the longest earned titles and the Run options drawer move nothing. Launch works on the first frame.
const MATRIARCH := "THE MATRIARCH OF NINE THROATS"
# The strip's form for three ships and for five, at each of WINDOWS.
const STRIPS := [["numbered", "numbered"], ["numbered", "numbered"], ["numbered", "numbered"], ["numbered", "compact"],
	["numbered", "compact"], ["numbered", "single"], ["compact", "single"], ["numbered", "numbered"]]
const LEVELS := [1, 3, 4, 9, 10, 11]   # Mastery, another for each admiral and window: a flagship at Mk I, at Mk II, and with a capstone
const SUNWARD := ["vex", "malek", "ashgrove", "thale"]
const PARTS := ["StartingFleet", "AdmiralBand", "DeskFoot"]
const ROWS := 9

var oracle
var rings := 0
var tightest := INF
var outlines := {}   # a silhouette's texture to its outermost opaque pixels

func run() -> void:
	root.content_scale_size = Vector2i.ZERO
	prefs = Prefs.new(); prefs.name = "Main"; root.add_child(prefs)
	oracle = Campaign.new(); oracle.load_tables(); oracle.fixed_clock = true; oracle.teaching_tips = false; oracle.persist_on = false
	oracle.playtest_default = true
	await build(false)
	for id: String in C.ADMIRALS: C.META.admirals[id] = true
	C.META.stats.runs = 3
	for row in [["every window, admiral and fleet", check_right], ["typed figures", check_figures], ["Mastery", check_mastery],
			["the second Command", check_command], ["a fresh profile", check_new_player], ["the longest earned titles", check_long_titles],
			["looking changes nothing", check_rest], ["the drawer over a changing window", check_drawer_sizes], ["Launch", check_launch]]:
		await row[1].call()
		section(row[0])
	check(done == ROWS, "all %d sections finished (%d)" % [ROWS, done])
	Scale.set_player(1.0)
	ui.get_parent().queue_free()
	prefs.queue_free()
	await frames()
	load("res://render/static_caches.gd").clear_all()
	print("desk_hero_check: %d checks, %d failures" % [checks, fails])
	quit(0 if fails == 0 else 1)

# Mastery at a level, with the capstone chosen past level 8.
func master(id: String, level: int) -> void:
	C.META.mastery[id] = float(C.TB.LINEAGE_XP[level])
	var trees: Dictionary = C.META.get_or_add("lineage", {})
	trees[id] = {"picks": ["A:0:0", "A:1:0", "B:0:0"], "capstone": 0, "respecs": 0} if level > 8 else {}

func show_admiral(id: String, alt := false, wait := 2) -> void:
	C.picked_faction = str(C.ADMIRALS[id].fac); C.picked_admiral = id
	C.run_opt = {"alt": alt, "cmdAlt": false, "heat": []}
	C.admiralScreen()
	ui._dirty = true
	await frames(wait)

# What newRun builds: [hull id, shield, hull points] for every ship, then the flagship's hull id. The Founders' cache relic is
# rolled at launch, so no page can show it. The oracle launches without it.
func launched(id: String, alt: bool) -> Array:
	oracle.META = C.META.duplicate(true)
	oracle.META.unlocked.erase("founder")
	oracle.newRun(id, str(C.ADMIRALS[id].fac), {"alt": alt}, false)
	var ships := []
	for ship: Dictionary in oracle.RUN.fleet:
		var made: Dictionary = oracle.derive(ship)
		ships.append([str(ship.tpl), int(made.shMax), int(made.maxHp)])
	return [ships, str(oracle.flagshipOf().tpl)]

func columns() -> Array: return part("StartingFleet").find_children("ShipColumn*", "Control", true, false)

func figure(column: Control, id: String) -> int:
	var at := column.find_child(id, true, false)
	return int(at.find_children("*", "Label", true, false)[0].text) if at != null else 0

# Each figure the page shows, in fleet order.
func shown() -> Array:
	var roster: Array = part("StartingFleet").get_meta("roster", [])
	return range(roster.size()).map(func(i):
		var column: Control = part("ShipColumn%d" % i)
		return [roster[i], figure(column, "ShieldFigure"), figure(column, "HullFigure")])

func strip_words(column: Control) -> Array:
	return column.find_child("RangeStrip", true, false).get_meta("marks", []).filter(func(m): return m.kind == "words")

func strip_form(column: Control) -> String:
	var hexes: int = column.find_child("RangeStrip", true, false).get_meta("marks", []).filter(func(m): return m.kind == "in" or m.kind == "past").size()
	return "single" if hexes == 1 else ("numbered" if strip_words(column).size() == hexes else "compact")

func lineage_links() -> Array:
	return part("DeskRight").find_children("*", "Button", true, false).filter(func(b): return b.get_meta("press_act", "") == "lineage")

# The corners of a silhouette's opaque pixels, from its middle, as shares of its size. Only the outermost: a ring round them
# is round every pixel.
func outline(art: Texture2D) -> PackedVector2Array:
	if not outlines.has(art):
		var image: Image = art.get_image().duplicate()   # headless hands out the texture's own image
		if image.is_compressed(): check(image.decompress() == OK, "a silhouette's pixels can be read (%s)" % art.resource_path)
		var corners := PackedVector2Array()
		for y in image.get_height():
			var solid := range(image.get_width()).filter(func(x): return image.get_pixel(x, y).a > 0.05)
			if solid.is_empty(): continue
			for x: int in [solid[0], solid[-1] + 1]:
				for edge in 2: corners.append(Vector2(x, y + edge) / Vector2(image.get_size()) - Vector2.ONE * 0.5)
		outlines[art] = Geometry2D.convex_hull(corners)
	return outlines[art]

# How far the painted ring's inner edge clears the nearest opaque pixel. Below 0 it is drawn on the ship.
func ring_gap(cell: Control) -> float:
	var hull: TextureRect = cell.get_child(0)
	var middle := hull.position + hull.size * 0.5
	var least := INF
	for line: Dictionary in cell.get_meta("ring", []):
		for i in range(1, line.points.size()):
			var out: Vector2 = (line.points[i] - line.points[i - 1]).orthogonal().normalized()   # the ring runs clockwise, so this points away from the ship
			for pixel in outline(hull.texture): least = minf(least, out.dot(line.points[i] - middle - pixel * hull.size) - line.w * 0.5)
	return least

func right_places() -> Array:
	return (["DeskSplit", "DeskLeft", "DeskRight", "DeskHero", "LaunchButton"] + PARTS).map(rect)

func check_right_fit(tag: String, id: String) -> void:
	check_fit(tag)
	var right := rect("DeskRight").grow(1)
	check(Rect2(Vector2.ZERO, Vector2(root.size)).encloses(right.grow(-1)), tag + ": the right half is on the screen")
	for n in words_on(part("DeskRight")): check(right.encloses(n.get_global_rect()), "%s: \"%s\" stays in the right half" % [tag, n.text])
	for i in PARTS.size():
		check(right.encloses(rect(PARTS[i])), "%s: %s stays in the right half" % [tag, PARTS[i]])
		if i > 0: check(rect(PARTS[i - 1]).end.y < rect(PARTS[i]).position.y, "%s: %s stands under %s" % [tag, PARTS[i], PARTS[i - 1]])
	var face: TextureRect = part("SelectedAdmiral")
	check(face.texture == ui._face(id) and near(face.size.x, face.size.y) and face.size.x >= 88 * ui.k - 1 and face.stretch_mode == TextureRect.STRETCH_KEEP_ASPECT_CENTERED,
		"%s: the portrait is square, whole and 88 or more (%s)" % [tag, face.size / ui.k])
	var said := words_on(part("AdmiralBand")).map(func(n): return n.text)
	var command: Dictionary = C.page.data.opts.cmd2 if C.run_opt.cmdAlt else C.ADMIRALS[id].cmd
	for line: String in [ui._admiral_title(id).to_upper(), ui.desk_words(str(C.ADMIRALS[id].d)), "Command", str(command.n).to_upper(), ui._cmd_text(command, C.picked_faction)]: check(line in said, "%s: the admiral reads \"%s\" (%s)" % [tag, line, said])
	for title: Label in part("AdmiralBand").find_children("*", "Label", true, false):
		if title.text == title.text.to_upper(): check(title.get_theme_font_size("font_size") >= roundi(26 * ui.k), "%s: %s is 26 or more" % [tag, title.text])
	check(not rect("CommandWell").intersects(face.get_global_rect()) and part("CommandHex").size.x > 0, tag + ": the Command stands clear of the portrait")

func check_fleet(tag: String, id: String, alt: bool) -> void:
	var well: Control = part("StartingFleet")
	var plan: Array = C.altFleetPlan(id, C.ADMIRALS[id].fac).fleet if alt else C.ADMIRALS[id].start.map(func(hid): return C.equivHull(hid, C.ADMIRALS[id].fac))
	var ships := columns()
	check(ships.size() == plan.size() and well.get_meta("roster", []) == plan, "%s: a column for each ship of this fleet (%s, %s)" % [tag, well.get_meta("roster", []), plan])
	check(well.tooltip_text.begins_with(("Alternate starting " if alt else "Starting ") + ("bio-fleet, %d bio-ships: " if C.picked_faction == "chorus" else "fleet, %d ships: ") % plan.size()), "%s: the hover says which fleet this is (%s)" % [tag, well.tooltip_text])
	check(part("FlagshipFlag") != null and part("RangeLabel") != null, tag + ": the Flagship flag and the RANGE label are there")
	if part("FlagshipFlag") == null or part("RangeLabel") == null: return
	var flag := rect("FlagshipFlag")
	var words := words_on(part("FlagshipFlag"))
	var first: Control = ships[0]
	check(words.size() == 1 and words[0].text == "Flagship" and str(first.name) == "ShipColumn%d" % plan.find(well.get_meta("flag_hid", "")), tag + ": the flagship stands first")
	check(near(flag.get_center().x, first.get_global_rect().get_center().x, 2.0) and flag.end.y <= first.find_child("Hull", true, false).global_position.y + 1, tag + ": its flag is over it and clear of its hull")
	var label := words_on(part("RangeLabel"))
	check(label.size() == 1 and label[0].text == "RANGE" and rect("RangeLabel").end.x <= first.global_position.x + 1, "%s: RANGE names the strips" % tag)
	check(near(rect("RangeLabel").get_center().y, first.find_child("RangeStrip", true, false).get_global_rect().get_center().y, 2.0), tag + ": RANGE is on the strips' row")
	var past := well.global_position.x
	var spare := INF
	var longest := 0.0
	for column: Control in ships:
		var at := column.get_global_rect()
		var cell: Control = column.find_child("Hull", true, false)
		var hull: TextureRect = cell.get_child(0)
		var ring: Array = cell.get_meta("ring", [])
		check(at.position.x >= past - 1 and well.get_global_rect().encloses(at), "%s: %s stands in line inside the fleet" % [tag, column.name])
		check(hull.texture != null and hull.size.x >= 20 * ui.k and cell.get_global_rect().encloses(hull.get_global_rect()), "%s: %s has its whole hull (%s in %s)" % [tag, column.name, hull.size, cell.size])
		check(near(hull.size.y, hull.size.x / hull.texture.get_size().aspect(), 1.0), "%s: %s keeps its shape (%s)" % [tag, column.name, hull.size])
		check(ring.is_empty() == (figure(column, "ShieldFigure") == 0) and (ring.is_empty() or not C.picked_faction in ["chorus", "eclipse"]), "%s: %s has a shield ring only with a shield" % [tag, column.name])
		var taken := hull.size
		longest = maxf(longest, hull.size.x / ui.k)
		if not ring.is_empty():
			var gap := ring_gap(cell)
			tightest = minf(tightest, gap / ui.k); rings += 1
			check(gap >= ui.k, "%s: %s has its ring clear of every pixel of its %s (%.1f px)" % [tag, column.name, C.HULLS[well.get_meta("roster", [])[str(column.name).to_int()]].cls, gap])
			for line: Dictionary in ring:
				var bounds := Rect2(line.points[0], Vector2.ZERO)
				for spot in line.points: bounds = bounds.expand(spot)
				check(Rect2(Vector2.ZERO, cell.size).encloses(bounds.grow(line.w * 0.5)), "%s: %s has its whole ring in its place (%s in %s)" % [tag, column.name, bounds, cell.size])
				taken = taken.max(bounds.grow(line.w * 0.5).size)
		spare = minf(spare, minf(cell.size.x - taken.x, cell.size.y - taken.y) / ui.k)
		for n in words_on(column): check(at.grow(1).encloses(n.get_global_rect()), "%s: \"%s\" stays in its column" % [tag, n.text])
		var strip: Rect2 = column.find_child("RangeStrip", true, false).get_global_rect()
		var edge := 0.0
		for word: Dictionary in strip_words(column):
			var wide: float = word.font.get_string_size(word.words, HORIZONTAL_ALIGNMENT_LEFT, -1, word.size).x
			check(word.at.x >= edge - 0.5 and word.at.x + wide <= strip.size.x + 0.5 and word.size >= roundi(17 * ui.k), "%s: the strip's %s is whole and clear" % [tag, word.words])
			edge = word.at.x + wide
		past = at.end.x
	check(spare <= 30 or longest >= 270, "%s: the fleet is drawn as large as its place allows, or two ships at full size (%.1f design px to spare, longest %.0f)" % [tag, spare, longest])

# The page against newRun: every ship's shield and hull, on the page and on its hover, and the flagship.
func check_ships(tag: String, want: Array) -> void:
	check(shown() == want[0], "%s: every ship reads what newRun builds (%s, newRun %s)" % [tag, shown(), want[0]])
	check(part("StartingFleet").get_meta("flag_hid", "") == want[1], tag + ": the flag is on newRun's flagship")
	for i in want[0].size():
		var ship: Array = want[0][i]
		check(part("ShipColumn%d" % i).tooltip_text == "%s\n%sHull %d." % [C.HULLS[ship[0]].n, "Shields %d. " % ship[1] if ship[1] > 0 else "", ship[2]], "%s: the hover on ship %d is its name and its figures" % [tag, i])

func check_right() -> void:
	var seen := 0
	var changed := 0
	var bare := 0
	var fleets := {}
	for w in WINDOWS.size():
		await window(WINDOWS[w][0], WINDOWS[w][1])
		for n in C.ADMIRALS.size(): master(C.ADMIRALS.keys()[n], LEVELS[(n + w) % LEVELS.size()])
		var stood := []
		for id: String in C.ADMIRALS:
			for alt: bool in [false, true]:
				await show_admiral(id, alt)
				var tag := "%dx%d %.2f %s%s" % [root.size.x, root.size.y, WINDOWS[w][1], id, " alternate" if alt else ""]
				check_right_fit(tag, id)
				check_fleet(tag, id, alt)
				var level: int = LEVELS[(C.ADMIRALS.keys().find(id) + w) % LEVELS.size()]
				var key_of := "%s %s %d" % [id, alt, level]
				if not fleets.has(key_of): fleets[key_of] = launched(id, alt)
				check(C.masteryLevel(id) == level and (C.lineageBuild(id).capstone != null) == (level > 8), tag + ": the capstone is chosen past level 8")
				check_ships(tag, fleets[key_of])
				for ship: Array in fleets[key_of][0]:
					changed += int(ship[2] != int(C.HULLS[ship[0]].hp))
					bare += int(ship[1] == 0)
				var now := right_places() + [part("StartingFleet").get_combined_minimum_size().y]
				if stood.is_empty(): stood = now
				check(now == stood, "%s: another admiral or fleet moves nothing (%s, %s)" % [tag, now, stood])
				var size := columns().size()
				if size == 3 or size == 5:
					for column in columns(): check(strip_form(column) == STRIPS[w][0 if size == 3 else 1], "%s: %d ships have the %s strip (%s)" % [tag, size, STRIPS[w][0 if size == 3 else 1], strip_form(column)])
				if id == "matriarch":
					var title: Label = words_on(part("SelectedAdmiral").get_parent()).filter(func(n): return n.text == MATRIARCH)[0]
					check(title.get_line_count() == 1, tag + ": the longest name keeps one line")
				seen += 1
	check(seen == 384 and fleets.size() == 288, "24 admirals, two fleets, eight windows, six levels of Mastery (%d, %d)" % [seen, fleets.size()])
	print("  the closest any of %d shield rings comes to its ship is %.1f design px" % [rings, tightest])
	check(rings > 700, "the shielded fleets were all measured (%d)" % rings)
	check(changed > 300 and bare > 60, "the built figures differ from the table's often enough to tell them apart (%d), and some ships have no shield (%d)" % [changed, bare])

func check_figures() -> void:
	await window(HD, 1.0)
	master("thale", 0)
	check_ships("thale level 0", await _shown_and_launched("thale"))
	check(columns().size() == 4 and shown().all(func(ship): return absf(ship[2] / float(C.HULLS[ship[0]].hp) - 1.1) < 0.01), "Thale's ships read 10%% more hull than the table (%s)" % [shown()])
	check_ships("anuket", await _shown_and_launched("anuket"))
	check(columns().size() == 5 and shown().size() == 5, "Ostrel starts with five ships")
	# Alternate is one admiral's pick. Another admiral starts from their first fleet again.
	master("vex", 1); master("malek", 1)
	await show_admiral("vex", true)
	check_ships("vex alternate", launched("vex", true))
	C.act("pickAdmiral", "malek")
	await frames()
	check(not C.run_opt.alt and part("StartingFleet").tooltip_text.begins_with("Starting "), "the next admiral starts from their first fleet")
	check_ships("malek after vex", launched("malek", false))
	C.act("optAlt", "1")
	await frames()
	check(part("StartingFleet").tooltip_text.begins_with("Alternate starting "), "and has their own second fleet")
	check_ships("malek alternate", launched("malek", true))

func _shown_and_launched(id: String) -> Array:
	await show_admiral(id)
	return launched(id, false)

func check_mastery() -> void:
	for row in [[HD, 1.0], [HD, 1.3], [TALL, 1.3]]:
		await window(row[0], row[1])
		await show_admiral("thale")
		var stood := right_places()
		for step in [[0, "Mastery 0/11", "Next: Alternate fleet"], [3, "Mastery 3/11", "Next: Flag captain"], [8, "Mastery 8/11", "Evolution available"], [11, "Mastery 11/11", "Mastered"]]:
			master("thale", step[0])
			await show_admiral("thale")
			var tag := "%s %.2f level %d" % [row[0], row[1], step[0]]
			var said := words_on(part("Mastery")).map(func(n): return n.text)
			check(said == [step[1], step[2]], "%s: Mastery reads %s (%s)" % [tag, step.slice(1), said])
			check(not rect("Mastery").intersects(rect("LaunchButton")) and lineage_links().size() == 1, tag + ": Mastery is clear of Launch, and Lineage is there")
			check((await tip(rect("Mastery").get_center())).begins_with("Benched admirals earn 25% XP.\n"), tag + ": what a benched admiral earns is on the hover")
			check_right_fit(tag, "thale")
			check(right_places() == stood, tag + ": Mastery moves nothing")
	# Clicks on admirals at every level, whose words are longer and shorter.
	for row: Array in WINDOWS + OTHERS:
		await window(row[0], row[1])
		var stood := []
		for levels: Array in [[3, 9, 10, 11], [0, 1, 2, 4], [5, 6, 7, 8]]:
			for n in 4: master(SUNWARD[n], levels[n])
			for n in 4:
				await click(card_of(SUNWARD[n]).get_global_rect().get_center())
				var now := right_places() + places()
				if stood.is_empty(): stood = now
				check(C.picked_admiral == SUNWARD[n] and words_on(part("Mastery"))[0].text == "Mastery %d/11" % levels[n], "a click picks %s at Mastery %d" % [SUNWARD[n], levels[n]])
				check(now == stood, "%s %.2f: a click on %s at Mastery %d moves nothing (%s, %s)" % [row[0], row[1], SUNWARD[n], levels[n], now, stood])

func check_command() -> void:
	var swapped := 0
	for row in [[HD, 1.0, ["vex", "maren", "grax", "matriarch", "mirelle", "anuket"]], [TALL, 1.3, C.ADMIRALS.keys()]]:
		await window(row[0], row[1])
		for id: String in row[2]:
			master(id, 3)
			await show_admiral(id)
			var second = C.page.data.opts.cmd2
			if second == null: continue
			check(words_on(part("CommandWell")).size() == 3 and second.n != C.ADMIRALS[id].cmd.n, id + ": the second Command is another one")
			check(await tip(rect("CommandWell").get_center()) == "Gets stronger each round you hold it.", id + ": the Command's hover")
			var stood := right_places()
			C.act("optCmd", "1")
			await frames()
			check(C.run_opt.cmdAlt, id + ": the second Command is picked")
			check_right_fit(id + " second Command", id)
			check(right_places() == stood, id + ": the second Command moves nothing")
			swapped += 1
	check(swapped == 30, "every admiral's second Command was shown (%d)" % swapped)

func check_new_player() -> void:
	for row in [[HD, 1.0], [HD, 1.3], [TALL, 1.3]]:
		C.META.stats.runs = 3; C.META.mastery = {}; C.META.lineage = {}
		await window(row[0], row[1])
		await show_admiral("vex")
		var launch := rect("LaunchButton")
		check(lineage_links().size() == 1 and part("Mastery") != null, "after one run the page has Lineage and Mastery")
		C.META.stats.runs = 0
		await show_admiral("vex")
		for n in words_on(part("DeskRight")): check(not (n.text.to_lower().contains("lineage") or n.text.to_lower().contains("mastery")), "a fresh profile reads nothing of Mastery or Lineage (%s)" % n.text)
		check(lineage_links().is_empty() and part("Mastery") == null and rect("LaunchButton") == launch, "a fresh profile has no Lineage and no Mastery, and Launch stands where it will")
		check_right_fit("a fresh profile", "vex")
	C.META.stats.runs = 3

# The longest title each admiral can earn, and after it the longest an arc gives.
func check_long_titles() -> void:
	for row in [[HD, 1.3], [TALL, 1.3]]:
		await window(row[0], row[1])
		for id: String in C.ADMIRALS:
			var fac := str(C.ADMIRALS[id].fac)
			var longest := ""
			for title: Dictionary in story.career.titles_data.titles:
				if longest == "" or story.career.title_name(title.id, fac).length() > story.career.title_name(longest, fac).length(): longest = title.id
			story.career.P.admirals[id] = {"last_title": longest}
			story.career.P.arc_rewards[fac] = {"title": "Herald of the Homecoming", "admirals": C.ADMIRALS.keys()}
		var stood := []
		for id: String in C.ADMIRALS:
			await show_admiral(id)
			var tag := "%s %.2f %s titled" % [row[0], row[1], id]
			check(story.titled_name(id).length() >= str(C.ADMIRALS[id].n).length() + 32 and story.titled_name(id) == ui._admiral_title(id), tag + ": the title is on the name")
			check_right_fit(tag, id)
			if stood.is_empty(): stood = right_places()
			check(right_places() == stood, tag + ": the longest title moves nothing (%s, %s)" % [right_places(), stood])
	story.career.P.admirals = {}
	story.career.P.arc_rewards = {}

func check_rest() -> void:
	C.newRun("vex", "sunward", {}, false)
	C.admiralScreen()
	check(C.RUN is Dictionary and not C.RUN.fleet.is_empty(), "a run stands behind the page")
	var gun := RegEx.create_from_string("^[A-Z].* \\d+$")
	for row in [[HD, 1.0], [TALL, 1.3]]:
		await window(row[0], row[1])
		for id: String in (["vex", "matriarch", "anuket"] if row[1] == 1.0 else ["maren", "grax", "mirelle"]):
			master(id, 5)
			for trial: bool in [false, true]:
				C.map_trial_choice = trial
				await show_admiral(id)
				var before := state()
				var stood := right_places()
				var spots := [part("SelectedAdmiral"), part("CommandWell"), part("CommandHex"), part("Mastery"), part("LaunchButton"), part("FlagshipFlag"), part("RangeLabel")] + lineage_links() + words_on(part("DeskRight"))
				for spot: Control in spots: await point(spot.get_global_rect().get_center())
				for column in columns():
					var said := (await tip(column.find_child("RangeStrip", true, false).get_global_rect().get_center())).split("\n")
					check((said[-1] == "Longer on the large map.") == trial, "%s: the strip's hover says so only for the large map (%s)" % [id, said])
					check(Array(said).slice(0, said.size() - int(trial)).all(func(line): return gun.search(line) != null) and said.size() > int(trial), "%s: the strip's hover lists the guns and their range (%s)" % [id, said])
					check((await tip(column.find_child("HullFigure", true, false).get_global_rect().get_center())).contains("\n"), id + ": a figure's hover names its ship")
				check(await tip(rect("SelectedAdmiral").get_center()) == ui._story_text() and ui._story_text() != "", id + ": the portrait's hover is the admiral's quote")
				check(await tip(rect("RangeLabel").get_center()) == "How far the ship's longest gun reaches, in hexes.", id + ": RANGE explains itself")
				check(state() == before and right_places() == stood, id + ": resting on %d parts changes no run, profile, pick or dice, and moves nothing" % spots.size())
	C.map_trial_choice = false
	C.RUN = null

func check_drawer_sizes() -> void:
	await window(HD, 1.0)
	await show_admiral("vex")
	var stood := right_places()
	await click(rect("RunOptionsButton").get_center())
	check(part("RunOptionsDrawer") != null and right_places() == stood, "the drawer opens over a right half that stays put")
	for row in WINDOWS + [WINDOWS[1]]:
		await window(row[0], row[1])
		var drawer := part("RunOptionsDrawer")
		check(ui.desk_opts_open and drawer != null and Rect2(Vector2.ZERO, Vector2(root.size)).grow(1).encloses(drawer.get_global_rect()), "%s %.2f: the open drawer follows the window" % [row[0], row[1]])
		check_right_fit("%s %.2f under the drawer" % [row[0], row[1]], "vex")
	check(right_places() == stood, "back at the first window the page is as it was")
	await key(KEY_ESCAPE)
	check(not ui.desk_opts_open and right_places() == stood, "Esc closes the drawer and moves nothing")

# The lock-in plays as the page opens. A click on the first frame Launch is there still starts the run, with the ships shown.
func check_launch() -> void:
	await window(HD, 1.0)
	prefs.settings.reduce_motion = false
	C.META.unlocked.erase("founder")
	for id: String in ["thale", "matriarch", "khepra"]:
		master(id, 4)
		C.act("title")
		await frames()
		C.picked_faction = str(C.ADMIRALS[id].fac); C.picked_admiral = id
		C.act("newRunScreen")
		var waited := 0
		while (part("LaunchButton") == null or part("LaunchButton").size.x < 1) and waited < 5:
			waited += 1
			await frames(1)
		var ships := shown()
		check(ships.size() == C.ADMIRALS[id].start.size() and part("LaunchButton").text == "LAUNCH", "%s: the page opens with its fleet and LAUNCH" % id)
		await click(rect("LaunchButton").get_center())
		check(C.RUN is Dictionary and C.RUN.admiral == id and C.page.kind == "aspect", "%s: a click on the first frame launches (%s)" % [id, C.page.kind])
		if not C.RUN is Dictionary: continue
		var made: Array = C.RUN.fleet.map(func(ship): return [str(ship.tpl), int(C.derive(ship).shMax), int(C.derive(ship).maxHp)])
		check(made == ships, "%s: the run has the ships the page showed (%s, %s)" % [id, ships, made])
		C.act("backToSetup")
		await frames()
		check(C.RUN == null and part("DeskSplit") != null, id + ": Back returns to the page")
	prefs.settings.reduce_motion = true
