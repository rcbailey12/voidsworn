extends "res://ui/battle/test/weapon_card_check.gd"
# Issue 4801: a gun's hover in the Shipyard, the wide form of t3_weapon_card.gd fed by shipyard_theme.gd weapon_summary. It extends the
# battle hover's check (issue 4788), so both screens' cards are read by the same code. That check's guard is armed in its _init.
#   CARDS    every gun of every ship a run can start with, for all six factions, at 9 widths and 9 UI scales: nothing overlaps, leaves
#            the card or is cut, no words under 17 px, and Glacier is on the shield's row and the ion tag alone
#   RANGES   every gun by every trait by range 1 to 13: the strip never reaches the damage cell
#   BARS     the shares BURN7-LOCK-1 Q6 names, then every gun of every hull against a real hit by the rules on a ship with its shield up
#   TAGS     every gun of every hull: the battle's own card has the same tags in the same order, and tables.json agrees with both
#   BEST     the bright hexes end where the rules' distance cost stops climbing, for a captain with Steady hand and a gun with no best range
#   SCREEN   the real yard at five sizes: the first card has its true size on its first frame, and gun, gun, stat tile, gun swap on the
#            pointer's own event and on Tab, with the words kept behind the drawing and no byte of the run or the profile changed
#   SPECS    the one figure the card has no words for, a gun's chance to crit with every bonus of its ship: Full Specs opened with a real key
#            at the same five sizes reads 14% for the Ion cannon of a Cordon under Vorn, whole and in sight beside the gun's name
#   PAGE     the rules page has the point defense row, with the rules' own figures
#   INK      every word and icon is 4.5 to 1 on its ground, and the panel is as dark as the card counts on
#   LOG      no engine or script errors
# Run: godot --headless --path godot --script res://ui/campaign/test/shipyard_gun_card_check.gd

const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
const SYTheme := preload("res://ui/theme/shipyard_theme.gd")
const Tips := preload("res://ui/campaign/campaign_tips.gd")
const Page := preload("res://ui/theme/rules_reference.gd")
const GLACIER := Color("#92b8e8")
const BANNED := ["PD" + " RISK", "INTER" + "CEPT"]
const OFF := Vector2(2, 2)
const VIEWS := [[Vector2i(1280, 720), 1.0], [Vector2i(1920, 1080), 1.0], [Vector2i(1920, 1080), 1.3], [Vector2i(2560, 1440), 1.0], [Vector2i(3840, 2160), 1.0]]

var C := Campaign.new()
var ui: CampaignUI
var sy := SYTheme.new()


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	_check(C.load_tables() == "", "the campaign's tables load")
	C.fixed_clock = true
	C.seed_rng(SEED)
	C.newRun("vex", "sunward")
	_cards()
	_ranges()
	_bars_and_tags()
	_best_ranges()
	await _screen()
	await _specs()
	_page()
	_faces()
	_check(sink.errors.is_empty(), "%s" % [sink.errors.slice(0, 3)])
	_item("LOG", "no engine or script errors")
	if sections != 9:
		fails += 1
		print("FAIL: %d of 9 sections ran" % sections)
	print("shipyard gun card check: ", "PASS" if fails == 0 else "FAIL (%d)" % fails)
	quit(1 if fails else 0)


# ---------------------------------------------------------------- making and reading a card

func _ship(tpl: String, perks: Array = []) -> Dictionary:
	var ship: Dictionary = C.newShip(tpl)
	ship.mods = []
	ship.cap.perks = perks
	return C.derive(ship)


func _gun(d: Dictionary, w: Dictionary) -> Dictionary:
	return SYTheme.weapon_summary(C, d, w, sy.rules())


func _card(gun: Dictionary, k := 1.0, room := 392.0) -> Array:
	return Card.layout(gun, k, true, room * k).items


# The card's bars, each with the icon and the words on its row: [icon, words, track].
func _tracks(items: Array) -> Array:
	return _of(items, "bar").map(func(bar):
		var level := func(it): return bar.r.position.y < it.r.get_center().y and it.r.get_center().y < bar.r.end.y
		return ["".join(_of(items, "icon", "bar").filter(level).map(func(it): return it.id)), " ".join(_of(items, "word", "bar").filter(level).map(func(it): return it.t)), bar])


# Everything that must hold for any gun at any size.
func _fits(gun: Dictionary, k: float, room: float, what: String) -> void:
	var art := Card.layout(gun, k, true, room * k)
	var items: Array = art.items
	var bad: Array[String] = []
	var card := Rect2(Vector2.ZERO, art.size).grow(0.5)
	if absf(art.size.x - minf(room, 392.0) * k) > 1.0:
		bad.append("%.0f wide in a room of %.0f" % [art.size.x, room * k])
	var panel: Rect2 = _of(items, "panel")[0].r
	var homes := {"hex": _of(items, "hex"), "tag": _of(items, "pill")}   # what stands inside a shape of its own
	var solid := []
	for it: Dictionary in items:
		var role: String = it.get("role", "")
		var id := "%s '%s'" % [it.kind, it.get("t", it.get("id", ""))]
		var inside: bool = panel.grow(0.5).encloses(it.r)
		if not it.r.has_area() or not card.encloses(it.r):
			bad.append(id + " leaves the card")
		if it.has("t"):
			inks[[it.col, it.on, role]] = true
			if it.fs < 17.0 or it.font.get_string_size(it.t, HORIZONTAL_ALIGNMENT_LEFT, -1, Kit.px(it.fs, k)).x > it.r.size.x + 0.1:
				bad.append(id + " is too small or cut")
			if BANNED.any(func(word): return it.t.contains(word)):
				bad.append(id + " is no word for a card")
			if role != "hex" and it.on != (Card.WELL if inside else (Card.PILL if role == "tag" else Card.GROUND)):
				bad.append(id + " says it stands on another colour")
		elif it.kind == "icon":
			icons[[it.id, role != "gun"]] = true
			inks[[it.col, Card.WELL if inside else (Card.PILL if role == "tag" else Card.GROUND), "the %s icon" % it.id]] = true
		if it.get("col") == GLACIER and not (role == "tag" and gun.ion > 1.0) and it.get("id", it.kind) != "shield" and not (it.kind == "bar" and is_same(it, _of(items, "bar")[0]) and gun.kind != "flak"):
			bad.append(id + " wears the shield's colour")
		if it.kind != "panel" and not inside and panel.grow(-0.5).intersects(it.r):
			bad.append(id + " is half in the panel")
		if homes.has(role) and it.kind != "hex":
			var home: Array = homes[role].filter(func(h): return h.r.grow(0.5).encloses(it.r.grow_individual(0.0, -it.r.size.y * 0.15, 0.0, -it.r.size.y * 0.15)))
			if home.size() != 1 or (role == "hex" and it.on != home[0].col):
				bad.append("%s stands on %d shapes" % [id, home.size()])
			if items.any(func(other): return other.get("role", "") == role and not is_same(it, other) and it.r.grow(-0.5).intersects(other.r.grow(-0.5))):
				bad.append(id + " is over its neighbour")
		elif it.kind != "panel":
			for other: Dictionary in solid:
				if it.r.grow(-0.5).intersects(other.r.grow(-0.5)):
					bad.append("%s is over %s" % [id, other])
			solid.append(it)
	# The strip ends before the damage cell, beside it or above it, and counts what the gun reaches.
	var rule: Rect2 = _of(items, "rule")[0].r
	var hexes := _of(items, "hex")
	if hexes.any(func(it): return it.r.end.x > rule.position.x if rule.size.y > rule.size.x else it.r.end.y > rule.position.y):
		bad.append("the strip runs into the damage cell")
	var figures := _of(items, "word", "hex").map(func(it): return it.t)
	if hexes.size() != maxi(7, gun.range) or _bright(items) != (gun.best if gun.best < gun.range else gun.range) or (figures != range(1, hexes.size() + 1).map(str) if not figures.is_empty() else _said(items, "range") != str(gun.range)):
		bad.append("%d hexes, %d of them bright, for range %d and best %d" % [hexes.size(), _bright(items), gun.range, gun.best])
	# Its own words, all of them and no others.
	var says := {"name": gun.name.to_upper(), "arc": gun.arc_label, "volley": "x%d" % gun.shots, "stopped": DOWNED if gun.stop else "", "line": "", "shots": "", "reload": ""}
	for role: String in says:
		if _said(items, role) != says[role]:
			bad.append("its %s says '%s'" % [role, _said(items, role)])
	if "".join(_of(items, "word", "hit").map(func(it): return it.t)) != C.numstr(snappedf(gun.per_shot, 0.1)):
		bad.append("one hit says '%s' for %.2f" % [_said(items, "hit"), gun.per_shot])
	# The bars: full length wherever the card holds one, and no fill past the end of its track.
	for row: Array in _tracks(items):
		if row[2].fill < 0.0 or row[2].fill > 1.0 or not inside_of(panel, row[2].r) or absf(row[2].r.size.x / k - 136.0) > 1.5 and row[0] != "" or row[2].r.size.x < 90.0 * k:
			bad.append("a bar %.0f long filled to %.2f" % [row[2].r.size.x, row[2].fill])
	_check(bad.is_empty(), what if bad.is_empty() else "%s: %s" % [what, "; ".join(bad.slice(0, 3))])


func inside_of(outer: Rect2, inner: Rect2) -> bool:
	return outer.grow(0.5).encloses(inner)


# ---------------------------------------------------------------- CARDS and RANGES

func _cards() -> void:
	var made := {}
	var ships := 0
	for fac: String in C.RUN_FACTIONS:
		var starts := {}
		for adm: String in C.ADMIRALS:
			for tpl in C.ADMIRALS[adm].start:
				starts[C.equivHull(tpl, fac)] = true
		_check(starts.size() >= 3 and starts.keys().all(func(tpl): return C.HULLS.has(tpl)), "%s starts with %s" % [fac, starts.keys()])
		for tpl: String in starts:
			if C.HULLS[tpl].cls == "Squadron":
				continue
			ships += 1
			var d := _ship(tpl)
			_check(not d.weapons.is_empty(), tpl + " has no guns")
			for w: Dictionary in d.weapons:
				var gun := _gun(d, w)
				made[str([gun.name, gun.arc_label, gun.dmg, gun.shots, gun.range, gun.best, gun.cd, Card.tags(gun)])] = [gun, "%s's %s" % [tpl, gun.name]]
	for row: Array in made.values():
		for room in range(240, 401, 20):
			for k: float in SCALES:
				_fits(row[0], k, room, "%s at %.2f in %d" % [row[1], k, room])
	_check(ships >= 18 and made.size() >= 30, "only %d ships and %d guns" % [ships, made.size()])
	_item("CARDS", "%d different guns of %d starting ships, at 9 widths and 9 scales" % [made.size(), ships])


func _ranges() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var seen := {}
	var n := 0
	var d := _ship("cathedral")
	for id: String in raw.W:
		if raw.W[id].k == "sq":   # a wing's guns are never on a yard's list
			continue
		var names: Array = [raw.W[id].n] + raw.FAC_WNAMES.values().filter(func(has): return has.has(id)).map(func(has): return has[id])
		for trait_id: String in [""] + raw.WTRAITS.keys():
			for reach in range(1, 14):
				var w: Dictionary = Derive.mk_weapon(id, ["F", "P", "S", "T"][rng.randi() % 4], {}, sy.rules().WPN)
				if trait_id != "":
					w["trait"] = trait_id
					Derive.trait_fx(trait_id, w)
				w.n = names[rng.randi() % names.size()]
				w.r = reach
				w.opt = rng.randi_range(1, reach)
				w.cd = rng.randi_range(0, 6)
				w.dmg = [w.dmg, 1, 188.8, 77.7][rng.randi() % 4]
				var room := rng.randi_range(240, 400)
				var k: float = SCALES[rng.randi() % SCALES.size()]
				_fits(_gun(d, w), k, room, "%s %s range %d reload %d, %s a hit, at %.2f in %d" % [id, trait_id, reach, w.cd, w.dmg, k, room])
				for key in ["range %d in %d" % [reach, (room - 240) / 33], "range %d at %s" % [reach, k], "reload %d" % w.cd]:
					seen[key] = seen.get(key, 0) + 1
				n += 1
	_check(n == 23 * 11 * 13 and seen.size() == 13 * 5 + 13 * 9 + 7 and seen.values().min() >= 10, "%d cards, a combination came up %d times, of %d" % [n, seen.values().min(), seen.size()])
	_item("RANGES", "%d guns" % n)


# ---------------------------------------------------------------- BARS and TAGS

# Where one landed hit of this gun goes by the rules, in percent of its damage and not rounded: off a shield that is up, and off the hull under it, with
# no armor in the way. For flak, what it does to a Wing.
func _lands(R, u: Dictionary, w: Dictionary, foe: Dictionary, fx: Dictionary) -> Array:
	var shot := w.merged({"dmg": 10000.0, "crit": 0}, true)
	var by := u.merged({"dmg": 1.0, "crit": 0, "fx": fx}, true)
	var t := foe.duplicate(true)
	t.merge({"armor": 0.0, "hp": 1e9, "maxHp": 1e9, "shp": 1e9, "shMax": 1e9}, true)
	if w.k == "flak":
		t.isSq = 1
		return [R.dmgMult(by, shot, t, false) / 100.0]
	R.syncShields(t)
	R.applyHit(by, shot, t, R.dmgMult(by, shot, t, false), 0)
	return [(1e9 - t.shp) / 100.0, (1e9 - t.hp) / 100.0]


# What the card's bars must be for those shares: the figure is the share, and 100% stands at 80% of the track, which nothing passes.
func _bars_are(gun: Dictionary, lands: Array, what: String) -> void:
	var rows := _tracks(_card(gun))
	var says := rows.map(func(row): return row.slice(0, 2))
	_check(rows.size() == lands.size() and rows.map(func(row): return row[0]) == (["shield", "hull"] if lands.size() == 2 else [""]), "%s: its bars are %s" % [what, says])
	for i in mini(rows.size(), lands.size()):
		var figure: String = rows[i][1].trim_prefix("Wings " if lands.size() == 1 else "")
		_check(figure == "%d%%" % figure.to_int() and absf(figure.to_int() - lands[i]) <= 0.501, "%s: the bars say %s, a hit does %s" % [what, says, lands])
		_check(absf(rows[i][2].fill - minf(lands[i] / 125.0, 1.0)) < 0.005, "%s: %d%% fills %.2f of its bar" % [what, lands[i], rows[i][2].fill])
		_check(rows[i][2].col == ([GLACIER, Kit.colour(&"hull")][i] if lands.size() == 2 else Kit.colour(&"text")), "%s: bar %d has another colour" % [what, i])


func _bars_and_tags() -> void:
	var api := API.new()
	_check(api.load_rules(API.TABLES_PATH, tables) == "", "rules load")
	var hulls: Array = raw.HULLS.keys().filter(func(t): return raw.HULLS[t].cls != "Squadron")
	# [gun, its shares by the lock, the same out of tables.json]
	var named := {"lance": [40, 60], "battery": [100, 0], "ion": [270, 0], "torp": [70, 30], "startorp": [60, 40], "flak": [300]}
	for id: String in named:
		var w: Dictionary = raw.W[id]
		var pierce := _num(w.get("pierce", 0))
		_check(named[id] == ([roundi(_num(w.vsSq) * 100.0)] if w.k == "flak" else [roundi((1.0 - pierce) * _num(w.get("ion", 1)) * 100.0), roundi(pierce * 100.0)]) and w.has("vsCap") == (w.k == "flak"), "tables.json has another %s" % id)
	var guns := []
	var seen := {}
	var tagged := {}
	for from in range(0, hulls.size(), 4):
		_start(api, hulls.slice(from, from + 4), ["h_vanguard"])
		var R = api.R
		var foe: Dictionary = R.B.units.filter(func(x): return x.side == "enemy")[0]
		for u: Dictionary in R.B.units.filter(func(x): return x.side == "player" and not x.get("isSq", false)):   # a wing has no yard
			var d := _ship(u.tpl)
			_check(d.weapons.map(func(w): return w.id) == u.weapons.filter(func(w): return raw.W.has(w.id)).map(func(w): return w.id), "%s has other guns in the yard" % u.tpl)
			for i in d.weapons.size():
				var w: Dictionary = d.weapons[i]
				var gun := _gun(d, w)
				var what := "%s's %s" % [u.tpl, w.n]
				guns.append([R, u, w, foe])
				_bars_are(gun, _lands(R, u, w, foe, {}), what)
				if named.has(w.id):
					_bars_are(gun, named[w.id], "%s (%s)" % [what, w.id])
					seen[w.id] = 1
				# TAGS: the battle's card, the yard's and the tables, one by one and in one order; only the yard says the reload in a tag.
				var got := _tags(_card(gun))
				var reload: Array = [[["reload"], ["CD", str(int(w.cd))]]] if int(w.get("cd", 0)) > 0 else []
				var battle := _tags(Card.layout(Model.gun_spec(R, u, u.weapons[i]), 1.0, false, 312.0).items)
				_check(got == battle + reload and _bright(_card(gun)) == _bright(Card.layout(Model.gun_spec(R, u, u.weapons[i]), 1.0, false, 312.0).items) and battle == _facts(w.id, str(u.get("fac", ""))), "%s: the yard's tags are %s, the battle's %s, the tables' %s" % [what, got, battle, _facts(w.id, str(u.get("fac", "")))])
				if w.get("rockets") != null:
					_check([["torp_intercept"], []] in got and _said(_card(gun), "stopped") == DOWNED, "%s: a crossed missile with no word, and its line: %s" % [what, got])
				elif w.k == "torp":
					_check(not ([["torp_intercept"], []] in got) and _said(_card(gun), "stopped") == "", "%s: ordinary torpedoes are not flagged for ship flak: %s" % [what, got])
				if w.k == "flak":
					_check(got == [[["flak"], ["FLAK", "2"]]] and int(u.intercepts) == 2, "%s: %s" % [what, got])
				for tag: Array in got:
					tagged[tag[0][0]] = tagged.get(tag[0][0], 0) + 1
	_check(seen.size() == named.size(), "of the named guns only %s came up" % [seen.keys()])
	_check((ORDER + ["reload"]).all(func(id): return tagged.get(id, 0) >= 2), "too few guns with a tag: %s" % [tagged])
	# A skill for lances, ion from a captain or a refit, and a gun that is weak or strong against ships: the bars follow the rules.
	var tried := {}
	for g: Array in guns:
		for fx: Dictionary in [{"lanceSure": 1.0}, {"ionPlus": 0.3}, {"ionLance": 0.5}]:
			for changed: Dictionary in [{}, {"vsCap": 0.5}, {"vsCap": 1.2, "pierce": 0.25}, {"vsCap": null, "ion": null}, {"ion": 1.5, "pierce": 0.4}]:
				var w: Dictionary = g[2].merged(changed, true)
				_bars_are(_gun({"dmg": 1.0, "fx": fx}, w), _lands(g[0], g[1], w, g[3], fx), "%s with %s and %s" % [w.n, fx, changed])
				tried[str([fx, changed, w.k])] = 1
	_check(tried.size() >= 15 * 4, "only %d kinds of gun and skill" % tried.size())
	_item("BARS and TAGS", "%d guns on %d hulls, and %d kinds of gun with a skill" % [guns.size(), hulls.size(), tried.size()])


# ---------------------------------------------------------------- BEST

func _best_ranges() -> void:
	var R = sy.rules()
	var reach := []
	for perks: Array in [[], ["steady"]]:
		var d := _ship("cathedral", perks)
		reach.append(d.weapons.map(func(w): return [w.id, _bright(_card(_gun(d, w)))]))
	_check(reach == [[["hbattery", 3], ["hbattery", 3], ["lance", 6], ["flak", 2]], [["hbattery", 5], ["hbattery", 5], ["lance", 7], ["flak", 2]]], "a Bastion before and after Steady hand: %s" % [reach])
	var guns := 0
	for tpl: String in raw.HULLS.keys().filter(func(t): return raw.HULLS[t].cls != "Squadron"):
		for fx: Dictionary in [{}, {"longAim": 1}, {"longAim": 2.0}, {"longAim": int(raw.FX_CAPS.longAim)}]:
			var d := _ship(tpl)
			d.fx = d.fx.merged(fx, true)
			for w: Dictionary in d.weapons:
				var gun := _gun(d, w)
				var got := _bright(_card(gun))
				_check(got == _best(R, d, w) and got == gun.opt_range, "%s's %s with %s is bright to %d, the rules say %d, its row %d" % [tpl, w.n, fx, got, _best(R, d, w), gun.opt_range])
				var blank := w.duplicate()
				blank.erase("opt")
				for never: Dictionary in [blank, w.merged({"opt": null}, true)]:   # a gun with no best range of its own never fades
					_check(_bright(_card(_gun(d, never))) == int(w.r), "%s's %s with no best range fades before %d" % [tpl, w.n, w.r])
				guns += 1
	_check(guns >= 400, "only %d guns" % guns)
	_fits(_gun({"fx": {}}, {"k": "battery", "arc": "T", "acc": 50}), 1.0, 392.0, "a gun with no shots, damage or range of its own")
	_item("BEST", "%d guns and bonuses, and a captain with Steady hand" % guns)


# ---------------------------------------------------------------- SCREEN: the real yard

func _yard() -> Yard:
	return ui.page_box.find_children("*", "MarginContainer", true, false).filter(func(node): return node is Yard and not node.is_queued_for_deletion())[0]


func _point_at(at: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = at
	motion.global_position = at
	Input.parse_input_event(motion)
	Input.flush_buffered_events()


func _press(code: Key) -> void:
	for down in [true, false]:
		var key := InputEventKey.new()
		key.keycode = code
		key.pressed = down
		Input.parse_input_event(key)
	Input.flush_buffered_events()


func _new_yard(view: Array) -> Yard:
	UiScale.set_player(view[1])
	root.size = view[0]
	ui._rescale()
	ui.render()
	for i in 8: await process_frame
	return _yard()


# Onto a control with the pointer, or with a real Tab from the one before it.
func _onto(yard: Yard, control: Control, tab: bool) -> void:
	if tab:
		_point_at(OFF)
		control.find_prev_valid_focus().grab_focus()
		_press(KEY_TAB)
	else:
		_point_at(control.get_global_rect().get_center())


# The hover as it stands this very moment, with no frame drawn since: this gun's card at its true size, or the words of a stat tile.
func _shows(yard: Yard, control: Control, what: String) -> void:
	var card: Control = yard._hover_card
	var face: Control = yard._hover_gun
	var said: Dictionary = control.get_meta("weapon_summary", {})
	_check(card.visible and yard._hover_row == control, what + ": the hover is not open for it")
	_check(face.visible == not said.is_empty() and yard._hover_head.visible == said.is_empty() and yard._hover_label.visible == said.is_empty(), "%s: a drawing %s, words %s and %s" % [what, face.visible, yard._hover_head.visible, yard._hover_label.visible])
	_check(card.size == yard._hover_measured_size and Rect2(Vector2.ZERO, root.size).encloses(card.get_global_rect()), "%s: %s, measured %s" % [what, card.get_global_rect(), yard._hover_measured_size])
	if said.is_empty():
		_check(yard._hover_head.text != "" and yard._hover_label.text != "", what + ": a stat tile without words")
		return
	_check(face.spec.merged({"arc_art": 0}, true) == said.merged({"arc_art": 0}) and face.spec.arc_art == yard.sy_theme.arc_icon(said.arc), what + ": another gun is drawn")
	_check(card.size == face.art.size and face.art == Card.layout(said, yard.k, true, yard._hover_width_limit) and card.get_combined_minimum_size() == face.art.size, "%s: the hover is %s, its drawing %s" % [what, card.size, face.art.size])
	_check("\n".join([yard._hover_head.text, yard._hover_label.text]) == said.tooltip, what + ": the words behind the drawing are not the gun's own")
	_check([said.name, said.arc_label, "%dx%s" % [said.shots, said.dmg], "range %d" % said.range].all(func(part): return face.accessibility_description.contains(part)), "%s: a screen reader hears '%s'" % [what, face.accessibility_description])


func _screen() -> void:
	C.RUN.fleet.clear()
	for tpl in ["cathedral", "h_interdictor", "harrow"]:
		C.RUN.fleet.append(C.newShip(tpl))
	C.RUN.flagUid = C.RUN.fleet[0].uid
	C.shipyardScreen({"id": "SY-4801", "type": "shipyard", "stock": {"hulls": ["warden"], "cap": [], "mods": ["prow"], "sold": []}})
	ui = CampaignUI.new()
	root.add_child(ui)
	ui.C = C
	ui.use_3d_map = false
	ui.set_process(false)
	ui.teaching = Tips.new()
	ui.teaching.disabled = true
	ui.add_child(ui.teaching)
	var before := [JSON.stringify(C.RUN), JSON.stringify(C.META)]
	var shown := {}
	for view: Array in VIEWS:
		for tab: bool in [false, true]:
			var yard := await _new_yard(view)   # its hover has never been laid out
			yard._tips.manual = true
			_point_at(OFF)
			yard._tips.advance(1.0)
			var guns: Array = yard._row_by_weapon.values()
			var tile: Control = yard._tiles["ARMOR" if yard._plan_on else "TURNS"]["tile"]
			var at := "%s at %.1f by %s" % [view[0], view[1], "Tab" if tab else "pointer"]
			_check(guns.size() == 4 and not yard._hover_gun.visible, "%s: %d guns" % [at, guns.size()])
			if view[1] > 1.0 and not tab:   # the lower rows start under the fold, where only Tab brings them up
				guns = guns.slice(0, 1)
			var other: Control = guns[mini(1, guns.size() - 1)]
			_onto(yard, other, tab)
			yard._tips.advance(Kit.TIP_INITIAL_DELAY + 0.01)
			_shows(yard, other, at + ", the first card of a new yard")
			var first: Rect2 = yard._hover_card_rect()
			for i in 5: await process_frame
			_check(yard._hover_card_rect() == first, "%s: the first card opens at %s and settles at %s" % [at, first, yard._hover_card_rect()])
			for step: Array in [[guns[0], "the next gun"], [tile, "a stat tile"], [other, "a gun after a tile"], [tile, "the tile again"], [guns[-1], "the last gun"], [guns[guns.size() / 2], "another"], [guns[0], "back to the first"]]:
				_onto(yard, step[0], tab)
				if tab:
					yard._tips.advance(Kit.TIP_INITIAL_DELAY + 0.01)
				_shows(yard, step[0], "%s, %s" % [at, step[1]])
				await process_frame
				_shows(yard, step[0], "%s, %s, a frame later" % [at, step[1]])
				shown[guns.find(step[0])] = 1
			_point_at(OFF)
			if root.gui_get_focus_owner() != null:
				root.gui_get_focus_owner().release_focus()
			_check(not yard._hover_card.visible, at + ": the hover stays with nothing under the pointer or the keyboard")
	_check(shown.size() == 5, "only the rows %s came up" % [shown.keys()])
	_check([JSON.stringify(C.RUN), JSON.stringify(C.META)] == before, "hovering changed the run or the profile")
	UiScale.set_player(1.0)
	_item("SCREEN", "five sizes, with the pointer and with Tab")


# What a player can read of each gun's chance to crit in Full Specs: [the gun, the words beside its name], each scrolled into sight first.
func _crits(yard: Yard, what: String) -> Array:
	var specs := yard._full_specs_box
	_check(not specs.is_visible_in_tree(), what + ": Full Specs is open before anyone opens it")
	yard._full_specs_btn.grab_focus()
	_press(KEY_ENTER)
	var began := Time.get_ticks_msec()
	while specs.get_parent().share < 1.0 and Time.get_ticks_msec() - began < 3000: await process_frame
	for i in 3: await process_frame
	var out := []
	for label: Label in specs.find_children("*", "Label", true, false).filter(func(l): return l.get_meta("text_role", "") == "weapon"):
		var line := label.get_parent()
		if line == specs:
			out.append([label.text, ""])
			continue
		var crit: Label = line.get_child(-1)
		var views := []
		var up: Node = line
		while up != yard:
			up = up.get_parent()
			if up is ScrollContainer:
				up.ensure_control_visible(crit)
				await process_frame
				views.append(up)
		var at := crit.get_global_rect()
		var seen: bool = crit.is_visible_in_tree() and Rect2(Vector2.ZERO, root.size).encloses(at) and views.size() >= 1 and views.all(func(scroll): return scroll.get_global_rect().grow(1.0).encloses(at))
		var need := crit.get_theme_font("font").get_string_size(crit.text, HORIZONTAL_ALIGNMENT_LEFT, -1, crit.get_theme_font_size("font_size"))
		_check(line.get_child_count() == 2 and seen and at.size.x >= need.x - 0.5 and crit.get_theme_font_size("font_size") >= int(17 * yard.k), "%s: '%s' is at %s, needs %s, and is %s" % [what, crit.text, at, need, "in sight" if seen else "out of sight"])
		_check(not label.get_global_rect().intersects(at) and label.get_visible_line_count() == label.get_line_count() and absf(label.get_global_rect().position.y - at.position.y) < at.size.y, "%s: '%s' at %s runs into '%s' at %s" % [what, crit.text, at, label.text, label.get_global_rect()])
		out.append([label.text, crit.text])
	return out


func _specs() -> void:
	# Each ship's guns by the tables: 4, 5 and 15 for the Cordon's own, 10 more from Vorn, then 10 for the captain and 10 for the refit.
	C.playtest_default = true   # every admiral is owned
	for fleet: Array in [["vorn", "meridian", "h_interdictor", [], [], ["crit 14%", "crit 15%", "crit 25%"]], ["vorn", "meridian", "h_interdictor", ["killer"], ["cogitator"], ["crit 34%", "crit 35%", "crit 45%"]],
			["vex", "sunward", "cathedral", [], [], ["crit 6%", "crit 6%", "crit 10%", ""]]]:
		C.newRun(fleet[0], fleet[1])
		var ship: Dictionary = C.newShip(fleet[2])
		ship.cap.perks = fleet[3]
		ship.mods = fleet[4]
		C.RUN.fleet = [ship]
		C.RUN.flagUid = ship.uid
		C.shipyardScreen({"id": "SY-" + str(fleet), "type": "shipyard", "stock": {"hulls": ["h_picket"], "cap": [], "mods": [], "sold": []}})
		var before := [JSON.stringify(C.RUN), JSON.stringify(C.META)]
		for view: Array in VIEWS:
			var yard := await _new_yard(view)
			var what := "%s's %s with %s at %s and %.1f" % [fleet[0], fleet[2], fleet[3] + fleet[4], view[0], view[1]]
			var got := await _crits(yard, what)
			var guns: Array = yard._row_by_weapon.values().map(func(row): return row.get_meta("weapon_summary", {}))
			_check(got.map(func(row): return row[0]) == guns.map(func(gun): return gun.name) and got.map(func(row): return row[1]) == fleet[5], "%s: Full Specs reads %s, not %s" % [what, got, fleet[5]])
			_check(fleet[2] != "h_interdictor" or got[0][0] == "Ion cannon", "%s: its first gun is the %s" % [what, got[0][0]])
			for i in guns.size():   # the same figure as the words behind the drawing, which nobody can see
				_check(guns[i].tooltip.contains("Crit chance: %s" % fleet[5][i].trim_prefix("crit ")) if fleet[5][i] != "" else not guns[i].tooltip.contains("Crit chance"), "%s: the %s's hidden words have another chance" % [what, guns[i].name])
		_check([JSON.stringify(C.RUN), JSON.stringify(C.META)] == before, "opening Full Specs changed the run or the profile")
	UiScale.set_player(1.0)
	_item("SPECS", "three ships at five sizes")


# ---------------------------------------------------------------- PAGE and INK

func _page() -> void:
	var said := []
	for section in Page.sections(sy.rules()):
		said.append(str(section))
	var all := "\n".join(said)
	_check(all.length() > 2000 and BANNED.all(func(word): return not all.contains(word)), "the rules page says a word it must not")
	var rows := []
	for section in Page.sections(sy.rules()):
		rows.append_array(section.get("rows", []).filter(func(row): return row is Array and str(row[0]).begins_with("Flak against")))
	var RS := API.RulesScript
	_check(rows.size() == 1 and rows[0][1].begins_with("%d%% " % roundi(RS.PD_INTERCEPT_CHANCE * 100.0)) and rows[0][2].contains("up to %d a round" % RS.PD_INTERCEPTS), "the point defense row: %s" % [rows])
	_item("PAGE", "one row for flak against rockets")


func _light(img: Image, inset: Vector2i, over := Color.BLACK) -> float:
	if img.is_compressed():
		img.decompress()
	var light := 0.0
	for y in range(inset.y, img.get_height() - inset.y):
		for x in range(inset.x, img.get_width() - inset.x):
			light = maxf(light, over.blend(img.get_pixel(x, y)).get_luminance())
	return light


func _faces() -> void:
	# The panel's real faces: the recess at its lightest, with the lightest line of the hex floor on it.
	for k: float in [0.6, 1.0, 2.2]:
		var box: StyleBoxTexture = Kit.art_box("t3_recess", k)
		var art := box.texture.get_image()   # painted larger than it is drawn
		var deep := _light(art, Vector2i(Vector2(box.texture_margin_left, box.texture_margin_top) * art.get_width() / box.texture.get_width()))
		var light := _light(Kit.art_texture("t3_hex_floor", k).get_image(), Vector2i.ZERO, Color(deep, deep, deep))
		_check(deep > 0.0 and light <= Card.WELL.get_luminance() + 0.002, "the panel is %.3f light at %.1f, the card counts on %.3f" % [light, k, Card.WELL.get_luminance()])
	for ink: Array in inks:
		_check(Kit.contrast(ink[0], ink[1]) >= 4.5, "%s is %.2f to 1" % [ink[2], Kit.contrast(ink[0], ink[1])])
	var glacier := inks.keys().filter(func(x): return x[0] == GLACIER).map(func(x): return x[2])
	glacier.sort()
	_check(Kit.colour(&"shield") == GLACIER and glacier == ["tag", "the shield icon", "the shield_break icon"], "Glacier is on %s" % [glacier])
	for icon: Array in icons:
		_check(Icons.glyph(icon[0], icon[1]).get_width() > 1, "there is no picture for the %s icon" % icon[0])
	_check(inks.size() >= 20 and icons.size() >= 14, "only %d inks and %d icons came up" % [inks.size(), icons.size()])
	_item("INK", "%d inks and %d icons" % [inks.size(), icons.size()])
