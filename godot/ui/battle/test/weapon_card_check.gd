extends SceneTree
# Issue 4788: the drawn hover of a gun in battle (t3_weapon_card.gd, fed by hud_model.gd gun_spec and gun_hover).
#   LAYOUT   26 guns by every trait by range 1 to 13, at UI scale 0.6 to 2.2 and every width a screen gives it: nothing overlaps or
#            leaves the card, no words under 17 px, and the hexes and the reload marks count what the gun has
#   TAGS     every gun of every hull: a tag is up if and only if tables.json says so, in its own words
#   FIGURES  the shots by damage are the ones battle.gd _weapon_desc prints for that ship and gun
#   BEST     the bright hexes end where the rules' own distance cost stops climbing, with Steady hand and every other bonus to it
#   INK      every word and icon is 4.5 to 1 on its ground, and the ground is as light as the real box is
#   LINES    one line a gun: why it cannot fire, else what a click does, and the rounds left never pass for the full reload
#   HOVER    the real battle at four windows: the deck's rows and a pinned card's rows each show their own gun, clear of every panel
#   LIFE     the card goes on exit, a menu, a cut scene, a rebuild and the next battle, swaps with words both ways, and never shows the last ship's gun
#   ROOM     with less room the card narrows to 260, then stays away, and a wider window gives it its full width back
#   LOG      no engine or script errors
# Run: godot --headless --path godot --script res://ui/battle/test/weapon_card_check.gd
@warning_ignore_start("untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "inference_on_variant", "unsafe_property_access")

const Guard := preload("res://tools/ci/check_guard.gd")
const Feed := preload("res://scenes/battle/test/deck_feed_check.gd")   # its battle needs no ship models
const API := preload("res://rules/battle_api.gd")
const Derive := preload("res://rules/derive.gd")
const Model := preload("res://ui/battle/hud_model.gd")
const HUD := preload("res://ui/battle/hud.gd")
const Card := preload("res://ui/theme/t3/t3_weapon_card.gd")
const Kit := preload("res://ui/theme/t3_kit.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")
const UiScale := preload("res://ui/ui_scale.gd")

const SCALES := [0.6, 0.667, 0.8, 1.0, 1.15, 1.3, 1.6, 2.0, 2.2]
const ROOMS := [[312.0, false], [260.0, false], [240.0, true], [290.0, true], [340.0, true], [400.0, true]]   # the hover's two widths and the wide form's
const LINES := ["", "Click to remove", "Click to add it back", "Click to aim this gun alone", "Click to aim all guns", "Out of range",
	"Line blocked", "Folded: next attack misses", "Reloading, 11 rounds left", "Can't fire from the marked hex"]
const WINDOWS: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(2560, 1440), Vector2i(3440, 1440)]
const ORDER := ["pierce", "breach", "shield_break", "flame", "bio", "torp_intercept", "flak"]
const DOWNED := "Enemy flak can shoot rockets down"
const SEED := 4774   # a seed with room for every fleet here


# A HUD with extra panels on the screen, to take the hover's room away.
class Walled extends HUD:
	var walls: Array = []

	func hud_blockers() -> Array:
		return super() + walls


var fails := 0
var faults: Array[String] = []
var sections := 0
var checked := 0
var sink := Feed.ErrorSink.new()
var raw: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json")).tables
var tables := API.TableCache.new()
var rules               # the rules of the battle on the screen
var inks := {}          # every [ink, ground, what] any section put on a card
var icons := {}         # and every [icon, small]
var item_ms := Time.get_ticks_msec()


func _init() -> void:
	Guard.arm(self, "weapon_card_check")
	OS.add_logger(sink)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	checked += 1
	if not ok:
		faults.append(what)


func _item(id: String, what: String) -> void:
	sections += 1
	if faults.is_empty():
		print("PASS %s: %s (%d checks) [%.1f s]" % [id, what, checked, (Time.get_ticks_msec() - item_ms) / 1000.0])
	else:
		fails += 1
		print("FAIL %s: %s (%d faults; first: %s)" % [id, what, faults.size(), "; ".join(faults.slice(0, 4))])
	faults.clear()
	checked = 0
	item_ms = Time.get_ticks_msec()


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	root.notification(Node.NOTIFICATION_VP_MOUSE_ENTER)   # the pointer is over the window, so it can leave a control too
	_layouts()
	_tags_and_figures()
	_lines()
	await _hover()
	await _life()
	await _room()
	_ink()
	_check(sink.errors.is_empty(), "%s" % [sink.errors.slice(0, 3)])
	_item("LOG", "no engine or script errors")
	if sections != 10:
		fails += 1
		print("FAIL: %d of 10 sections ran" % sections)
	print("weapon card check: ", "PASS" if fails == 0 else "FAIL (%d)" % fails)
	quit(1 if fails else 0)


# ---------------------------------------------------------------- reading a card

func _of(items: Array, kind: String, role := "") -> Array:
	return items.filter(func(it): return it.kind == kind and (role == "" or it.get("role", "") == role))


func _said(items: Array, role: String) -> String:
	return " ".join(_of(items, "word", role).map(func(it): return it.t))


# The tags as they are drawn: each pill's icon with the words that stand on it.
func _tags(items: Array) -> Array:
	return _of(items, "pill").map(func(pill): return [_of(items, "icon", "tag").filter(func(it): return pill.r.encloses(it.r)).map(func(it): return it.id),
		_of(items, "word", "tag").filter(func(it): return pill.r.encloses(it.r)).map(func(it): return it.t)])


# How far a gun shoots at its best by the rules: their cost for distance climbs with each hex up to there, and no further.
func _best(R, u: Dictionary, w: Dictionary) -> int:
	return 1 + range(2, int(w.r) + 1).filter(func(d): return R.nearRangeCost(u, w, d) > R.nearRangeCost(u, w, d - 1)).size()


# The bright hexes at the near end of a card's strip.
func _bright(items: Array) -> int:
	var hexes := _of(items, "hex")
	return hexes.filter(func(it): return it.col == hexes[0].col).size()


# Everything that must hold for any card at any size.
func _sound(spec: Dictionary, art: Dictionary, k: float, room: float, what: String) -> void:
	var items: Array = art.items
	var card := Rect2(Vector2.ZERO, art.size).grow(0.5)
	_check(art.size.x <= ceilf(room * k), "%s: %.0f wide in a room of %.0f" % [what, art.size.x, room * k])
	var solid := []
	var homes := {"shots": _of(items, "plate"), "hex": _of(items, "hex"), "tag": _of(items, "pill")}   # what stands inside a shape of its own
	for it: Dictionary in items:
		var bad := ""
		var role: String = it.get("role", "")
		if not it.r.has_area() or not card.encloses(it.r):
			bad = "leaves the card"
		elif it.has("t"):
			inks[[it.col, it.on, role]] = true
			if it.fs < 17.0:
				bad = "is %.0f px" % it.fs
			elif it.t == "" or (role != "name" and (it.t.contains("PD" + " RISK") or it.t.contains("INTER" + "CEPT"))):   # one wing's guns have such a name
				bad = "is no word for a card"
		elif it.kind == "icon":
			icons[[it.id, role != "gun"]] = true
			inks[[it.col, Card.PILL if role == "tag" else Card.GROUND, "the %s icon" % it.id]] = true
		if homes.has(role):
			var ink: Rect2 = it.r.grow_individual(0.0, -it.r.size.y * 0.15, 0.0, -it.r.size.y * 0.15) if it.has("t") else it.r   # a line has air over and under its letters
			var home: Array = homes[role].filter(func(h): return h.r.grow(0.5).encloses(ink))
			if home.size() != 1:
				bad = "stands on %d shapes" % home.size()
			elif role == "hex" and it.on != home[0].col:
				bad = "says it stands on another colour"
			for other: Dictionary in items:
				if other.get("role", "") == role and not is_same(it, other) and it.r.grow(-0.5).intersects(other.r.grow(-0.5)):
					bad = "is over %s" % other
		else:
			for other: Dictionary in solid:
				if it.r.grow(-0.5).intersects(other.r.grow(-0.5)):
					bad = "is over %s" % other
			solid.append(it)
		_check(bad == "", what if bad == "" else "%s: %s %s %s" % [what, it.kind, it.get("t", it.get("id", "")), bad])
	# The strip: a hex for each place it can reach and never fewer than seven, dimmer past the best range it was handed (BEST has the right one).
	var hexes := _of(items, "hex")
	_check(hexes.size() == maxi(7, spec.range), "%s: %d hexes for range %d" % [what, hexes.size(), spec.range])
	var faces := {}
	for i in hexes.size():
		var far := "best" if i < spec.best else ("reach" if i < spec.range else "dark")
		if not faces.has(far):
			faces[far] = hexes[i].col
		if hexes[i].col != faces[far] or (i > 0 and hexes[i].r.position.x <= hexes[i - 1].r.position.x):
			_check(false, "%s: hex %d is not a %s hex" % [what, i + 1, far])
	var looks := {}
	for face: Color in faces.values():
		looks[face] = true
	_check(looks.size() == faces.size(), what + ": two kinds of hex look the same")
	var figures := _of(items, "word", "hex").map(func(it): return it.t)
	_check(figures == range(1, hexes.size() + 1).map(str) if not figures.is_empty() else _said(items, "range") == str(spec.range), "%s: the strip counts %s and says %s" % [what, figures, _said(items, "range")])
	# The reload: its icon and a diamond a round, or the figure where they are too many. Nothing at all for a gun with none.
	var pips := _of(items, "pip").size()
	var says := _said(items, "reload")
	_check((pips == spec.cd and says == "") if spec.cd <= 4 else (pips == 0 and says == str(spec.cd)), "%s: reload %d drawn as %d diamonds and '%s'" % [what, spec.cd, pips, says])
	_check(_of(items, "icon", "reload").size() == int(spec.cd > 0), "%s: the reload icon" % what)
	# Its own words: the whole name, the figures, the line it was handed, and the crossed missile's meaning where that is up.
	_check(_said(items, "name") == spec.name.to_upper(), "%s: named '%s'" % [what, _said(items, "name")])
	_check(_said(items, "shots") == "%dx%d" % [spec.shots, spec.dmg], "%s: figures %s" % [what, _said(items, "shots")])
	_check(_said(items, "line") == spec.get("line", ""), "%s: the line '%s'" % [what, _said(items, "line")])
	_check(_said(items, "stopped") == (DOWNED if spec.stop else ""), "%s: '%s'" % [what, _said(items, "stopped")])


# ---------------------------------------------------------------- LAYOUT

func _layouts() -> void:
	var api := API.new()
	_check(api.load_rules(API.TABLES_PATH, tables) == "", "rules load")
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var seen := {}
	var n := 0
	for id: String in raw.W:
		var names: Array = [raw.W[id].n]
		for fac: String in raw.FAC_WNAMES:
			if raw.FAC_WNAMES[fac].has(id):
				names.append(raw.FAC_WNAMES[fac][id])
		names.sort_custom(func(a, b): return a.length() > b.length())
		for trait_id: String in [""] + raw.WTRAITS.keys():
			for reach in range(1, 14):
				var w: Dictionary = Derive.mk_weapon(id, "F", {}, api.R.WPN)
				if trait_id != "":
					w["trait"] = trait_id
					Derive.trait_fx(trait_id, w)
				w.n = names[0] if n % 3 == 0 else names[rng.randi() % names.size()]
				w.r = reach
				w.opt = rng.randi_range(1, reach)
				w.cd = rng.randi_range(0, 6)
				var spec := Model.gun_spec(api.R, {"dmg": [1.0, 1.35, 2.4][rng.randi() % 3]}, w)
				spec.line = LINES[rng.randi() % LINES.size()]
				spec.blocked = rng.randi() % 2 == 0
				var k: float = SCALES[rng.randi() % SCALES.size()]
				var room: Array = ROOMS[rng.randi() % ROOMS.size()]
				var art := Card.layout(spec, k, room[1], room[0] * k)
				_sound(spec, art, k, room[0], "%s %s range %d reload %d at %.2f in %.0f" % [id, trait_id, reach, spec.cd, k, room[0]])
				if room[1]:
					_check(absf(art.size.x - room[0] * k) <= 1.0, "%s: the wide form is %.0f wide in %.0f" % [id, art.size.x, room[0] * k])
				for key in ["scale %s in %s" % [k, room[0]], "range %d in %s" % [reach, room[0]], "range %d reload %d" % [reach, spec.cd]]:
					seen[key] = seen.get(key, 0) + 1
				n += 1
	_check(n == 26 * 11 * 13, "%d cards, not every gun by every trait by every range" % n)
	_check(seen.size() == SCALES.size() * ROOMS.size() + 13 * ROOMS.size() + 13 * 7 and seen.values().min() >= 10, "a combination came up %d times, of %d" % [seen.values().min(), seen.size()])
	# The strip alone, for the other screens that draw one: it fits any room it is given, and prints figures only where they fit.
	for reach in range(1, 14):
		for k: float in SCALES:
			for room in range(40, 420, 7):
				var s := Card.strip(reach, room * k, k)
				var ok: bool = s.n == maxi(7, reach) and s.w >= 0.0 and s.n * s.w + (s.n - 1) * 3.0 * k <= room * k + 0.01 and (not s.figures or s.w > 17.0 * k)
				_check(ok, "" if ok else "strip of %d in %d at %.2f: %s" % [reach, room, k, s])
	_check(Card.strip(7, 290.0, 1.0).figures and Card.strip(13, 400.0, 1.0).figures and not Card.strip(13, 230.0, 1.0).figures, "figures in 7 and a wide 13, none in a narrow 13")
	_item("LAYOUT", "%d cards, and the strip in every room" % n)


# ---------------------------------------------------------------- TAGS and FIGURES

# A number as tables.json holds it: a fraction is there as the sixteen digits of its bits.
func _num(v: Variant) -> float:
	if not v is String:
		return float(v)
	var bits := PackedByteArray()
	bits.resize(8)
	bits.encode_u32(4, v.substr(3, 8).hex_to_int())
	bits.encode_u32(0, v.substr(11, 8).hex_to_int())
	return bits.decode_double(0)


# What a gun's hits do by the tables alone: its own row, and the words its faction's trait has for the player.
func _facts(id: String, fac: String) -> Array:
	var w: Dictionary = raw.W[id]
	var trait_id: String = raw.FAC_WTRAIT.get(fac, {}).get(id, "")
	var says: String = raw.WTRAITS[trait_id].d if trait_id != "" else ""
	var pierce := maxf(_num(w.get("pierce", 0)), 0.25 if says.contains("a quarter burns through shields") else 0.0)
	var up := {}
	if pierce > 0.0: up.pierce = ["PIERCE", "%d%%" % roundi(pierce * 100.0)]
	if says.contains("ignores half of armor"): up.breach = ["ARMOR", "50%"]
	if w.has("ion"): up.shield_break = ["ION", "%.1fx" % _num(w.ion)]
	if says.contains("ignite"): up.flame = ["BURN"]
	if says.contains("leave acid"): up.bio = ["ACID"]
	if says.contains("can shoot them down"): up.torp_intercept = []
	if w.k == "flak": up.flak = ["FLAK", "2"]
	return ORDER.filter(func(id_): return up.has(id_)).map(func(id_): return [[id_], up[id_]])


func _tags_and_figures() -> void:
	var b: Feed.Bare = Feed.Bare.new()
	b.api = API.new()
	_check(b.api.load_rules(API.TABLES_PATH, tables) == "", "rules load")
	b.TBL = b._api_tables()
	var hulls: Array = raw.HULLS.keys().filter(func(t): return raw.HULLS[t].cls != "Squadron")
	var seen := {}
	var guns := []
	for from in range(0, hulls.size(), 4):
		_start(b.api, hulls.slice(from, from + 4), ["d_jackal"])
		for u: Dictionary in b.api.R.B.units.filter(func(x): return x.side == "player"):
			for w: Dictionary in u.weapons:
				if raw.W.has(w.id):
					guns.append([u, w, b.api.R])
					var spec := Model.gun_spec(b.api.R, u, w)
					var got := _tags(Card.layout(spec, 1.0, false, 312.0).items)
					var want := _facts(w.id, str(u.get("fac", "")))
					_check(got == want, "%s's %s (%s) shows %s, the tables say %s" % [u.n if u.has("n") else u.id, w.n, w.id, got, want])
					for tag in want:
						seen[tag[0][0]] = seen.get(tag[0][0], 0) + 1
						seen["%s %s" % [u.get("fac"), tag[0][0]]] = 1
					seen["no tag"] = seen.get("no tag", 0) + int(want.is_empty())
					seen[w.id] = 1
					if spec.guard > 0:   # what the rules gave this very ship for the round
						_check(int(u.intercepts) == spec.guard, "%s stops %d shots a round, the card says %d" % [u.id, u.intercepts, spec.guard])
	for id: String in ORDER + ["no tag"]:
		_check(seen.get(id, 0) >= 2, "only %d guns with: %s" % [seen.get(id, 0), id])
	_check(seen.has("hullbreakers torp_intercept") and not seen.has("hullbreakers flame"), "the Hullbreakers' torpedoes are rockets, and none of their guns burns")
	_check(not seen.has("sunward torp_intercept") and not seen.has("meridian torp_intercept") and not seen.has("chorus torp_intercept") and not seen.has("glasswrights torp_intercept") and not seen.has("eclipse torp_intercept"), "ordinary torpedoes are never flagged for ship flak")
	_check(raw.W.keys().filter(func(id): return seen.has(id)).size() >= 20, "only %d kinds of gun came up" % raw.W.keys().filter(func(id): return seen.has(id)).size())
	# A lance passes every shield with the skill for it, whatever its own row says, and no other gun does. A ship's own ion counts.
	var tried := {}
	for g: Array in guns:
		var u: Dictionary = g[0].duplicate()
		var base: Array = _facts(g[1].id, str(u.get("fac", "")))
		u["fx"] = {"lanceSure": 1.0}
		var got := _tags(Card.layout(Model.gun_spec(g[2], u, g[1]), 1.0, false, 312.0).items)
		if g[1].k == "lance":
			_check(got[0] == [["pierce"], ["PIERCE", "100%"]], "a lance with the shield skill shows %s" % [got])
		else:
			_check(got == base, "the lance skill changed %s to %s" % [g[1].n, got])
		tried[g[1].k] = 1
		u["fx"] = {"ionLance": 0.5}
		got = _tags(Card.layout(Model.gun_spec(g[2], u, g[1]), 1.0, false, 312.0).items).filter(func(t): return t[0] == ["shield_break"])
		_check(got == ([[["shield_break"], ["ION", "%.1fx" % (_num(raw.W[g[1].id].get("ion", 1)) + 0.5)]]] if g[1].k == "lance" else []), "ion with a lance bonus on %s: %s" % [g[1].n, got])
		if g[1].k == "flak":
			for down in [[1, [["flak"], ["FLAK", "1"]]], [2, []], [3, []]]:
				u["treeFlakDown"] = down[0]
				_check(_tags(Card.layout(Model.gun_spec(g[2], u, g[1]), 1.0, false, 312.0).items).filter(func(t): return t[0] == ["flak"]) == ([down[1]] if down[1] != [] else []), "flak worn down by %d" % down[0])
	_check(tried.has("lance") and tried.has("flak") and tried.has("torp") and tried.has("battery"), "the skills met every kind of gun (%s)" % [tried.keys()])
	_item("TAGS", "%d guns on %d hulls, each tag as the tables have it" % [guns.size(), hulls.size()])
	# FIGURES: the words the row used to say, for the same ship and gun, with the ship's own damage in them.
	var re := RegEx.create_from_string("(\\d+)×(\\d+) damage, range (\\d+)")
	var rockets := 0
	for g: Array in guns:
		for mul: Variant in [null, 1.0, 1.1, 1.35, 0.85, 2.0]:
			var u: Dictionary = g[0].duplicate()
			u["dmg"] = mul
			var hit := re.search(b._weapon_desc(u, g[1], "Prow"))
			var art := Card.layout(Model.gun_spec(g[2], u, g[1]), 1.0, false, 312.0)
			_check(hit != null and _said(art.items, "shots") == "%sx%s" % [hit.get_string(1), hit.get_string(2)] and _of(art.items, "hex").size() == maxi(7, int(hit.get_string(3))),
				"%s at %s: %s, the words said %s" % [g[1].n, mul, _said(art.items, "shots"), hit.get_string() if hit else "nothing"])
		if g[1].get("rockets") != null:
			rockets += 1
			_check(g[1].shots == 3 * int(raw.W[g[1].id].shots) and g[1].dmg < int(raw.W[g[1].id].dmg) / 2.0, "rockets are three times the shots, each much lighter")
	_check(rockets >= 2, "only %d rocket guns came up" % rockets)
	_item("FIGURES", "%d guns at six damage levels" % guns.size())
	_best_range(guns)
	b.free()


# BEST: the bright hexes against the rules' cost for distance, for every gun and every size of the bonus, then a real captain's perk.
func _best_range(guns: Array) -> void:
	var longer := 0
	var bright := func(R, u: Dictionary, w: Dictionary) -> int: return _bright(Card.layout(Model.gun_spec(R, u, w), 1.0, false, 312.0).items)
	for g: Array in guns:
		var plain := 0
		for fx: Variant in [null, {}, {"longAim": 0}, {"longAim": 1}, {"longAim": 2.0}, {"longAim": 3}, {"longAim": int(raw.FX_CAPS.longAim)}]:
			var u: Dictionary = g[0].duplicate()
			u["fx"] = fx
			var got: int = bright.call(g[2], u, g[1])
			_check(got == _best(g[2], u, g[1]), "%s with %s is bright to hex %d, the rules say %d" % [g[1].n, fx, got, _best(g[2], u, g[1])])
			plain = got if fx == null else plain
			longer += int(got > plain)
			for blank: Dictionary in [g[1].merged({"opt": null}, true), g[1].duplicate()]:   # a gun with no best range of its own never fades
				if blank.opt != null:
					blank.erase("opt")
				_check(bright.call(g[2], u, blank) == int(g[1].r), "%s with no best range fades before %d" % [g[1].n, g[1].r])
	_check(longer >= 100, "the bonus moved the best range only %d times" % longer)
	# A Bastion's captain, before and after Steady hand: the gun batteries' best range goes from 3 to 5, the lance's from 6 to all 7.
	var R = guns[0][2]
	var ship: Dictionary = R.newShip("cathedral", null)
	var reach := []
	for perks: Array in [[], ["steady"]]:
		ship.cap.perks = perks
		var u: Dictionary = R.derive(ship)
		reach.append(u.weapons.map(func(w): return [w.id, bright.call(R, u, w)]))
	_check(reach == [[["hbattery", 3], ["hbattery", 3], ["lance", 6], ["flak", 2]], [["hbattery", 5], ["hbattery", 5], ["lance", 7], ["flak", 2]]], "a Bastion before and after Steady hand: %s" % [reach])
	_item("BEST", "%d guns with 7 bonuses, and a captain with Steady hand" % guns.size())


# ---------------------------------------------------------------- LINES

func _lines() -> void:
	var spec := {"name": "Oath lance", "kind": "lance", "shots": 1, "dmg": 20, "range": 7, "best": 6, "cd": 2}
	# [the row, what a click on it does, the line, and whether the line is a reason]. The first rows are the deck's, the rest the target card's.
	var rows := [
		[{"hit": -1, "why": "ready"}, "arm", "Click to aim this gun alone", false], [{"hit": -1, "why": "ready", "armed": true}, "arm", "Click to aim all guns", false],
		[{"hit": 82, "why": "82%"}, "arm", "Click to aim this gun alone", false], [{"hit": 82, "why": "82%", "in_volley": true}, "toggle_weapon", "Click to remove", false],
		[{"hit": 82, "why": "82%", "excluded": true}, "toggle_weapon", "Click to add it back", false], [{"hit": -1, "why": "excluded", "excluded": true}, "toggle_weapon", "Click to add it back", false],
		[{"hit": 82, "why": "82%"}, "", "", false], [{"hit": -1, "why": "ready"}, "", "", false],
		[{"hit": -1, "why": "reloading 1"}, "arm", "Reloading, 1 round left", true], [{"hit": -1, "why": "reloading 3"}, "", "Reloading, 3 rounds left", true],
		[{"hit": -1, "why": "offline"}, "arm", "Offline", true], [{"hit": -1, "why": "fired"}, "arm", "Not ready to fire", true], [{"hit": -1, "why": "braced"}, "arm", "Braced", true],
		[{"hit": -1, "why": "out of range"}, "arm", "Out of range", true], [{"hit": -1, "why": "out of arc"}, "arm", "Out of arc", true],
		[{"hit": -1, "why": "no enemy in arc"}, "arm", "No enemy in arc", true], [{"hit": -1, "why": "line blocked"}, "arm", "Line blocked", true],
		[{"hit": 0, "why": Model.fold_note({"spread": true})}, "toggle_weapon", "Folded: next attack misses", true],
		[{"hit": 54, "why": "base 82, range -6", "reason": ""}, "toggle_weapon", "Click to remove", false],
		[{"hit": 0, "why": Model.fold_note({}), "folded": true, "reason": ""}, "toggle_weapon", "Folded: next attack misses", true],
		[{"hit": -1, "why": "", "reason": "Not in volley", "excluded": true}, "toggle_weapon", "Click to add it back", false],
		[{"hit": -1, "why": "", "reason": "Reloading (2)"}, "toggle_weapon", "Reloading, 2 rounds left", true], [{"hit": -1, "why": "", "reason": "Not ready (fired)"}, "toggle_weapon", "Not ready to fire", true],
		[{"hit": -1, "why": "", "reason": "Out of range (9 hexes, range 7)"}, "toggle_weapon", "Out of range", true], [{"hit": -1, "why": "", "reason": "No line of sight"}, "", "No line of sight", true],
		[{"hit": -1, "why": "", "reason": "Aimed elsewhere"}, "toggle_weapon", "Aimed elsewhere", true], [{"hit": -1, "why": "", "reason": "Offline"}, "toggle_weapon", "Offline", true]]
	for row: Array in rows:
		var gun: Dictionary = row[0].merged({"spec": spec})
		var got := Model.gun_hover(gun, row[1])
		_check(got.line == row[2] and got.blocked == row[3], "%s says '%s'" % [row, got.line])
		_check(got.merged({"line": "", "blocked": false}, true) == spec.merged({"line": "", "blocked": false}), "%s changed the gun's own facts to %s" % [row[0], got])
	_check(not spec.has("line"), "a row's line is not written into the battle's own copy")
	# Flak aims itself: no click, no hit chance and no reason why it has no target. Only a flak gun that is out of action says so.
	for row: Array in [["wings only", "", ""], ["out of range", "", ""], ["ready", "", ""], ["offline", "Offline", ""], ["reloading 2", "Reloading, 2 rounds left", ""], ["fired", "Not ready to fire", ""],
			["Point defense", "", "toggle_weapon"]]:
		var gun := {"spec": spec.merged({"kind": "flak"}, true), "hit": -1, "why": row[0]}
		_check(Model.gun_hover(gun, row[2]).line == row[1], "flak that is '%s' says '%s'" % [row[0], Model.gun_hover(gun, row[2]).line])
	_check(Model.gun_hover({"why": "ready"}, "arm") == {} and Model.row_gun([{"i": 0}], {"wrow": 0, "act": ""}) == [] and Model.row_gun([{"i": 0, "spec": spec}], {"act": ""}) == [], "a row with no facts keeps its words")
	_item("LINES", "%d rows, and flak" % rows.size())


# ---------------------------------------------------------------- the real battle

func _start(api: API, fleet: Array, foes: Array) -> void:
	api.new_battle_scenario({"seed": SEED, "sector": 1, "admiral": "vex", "fleet": fleet, "fac": "meridian", "enemies": foes,
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "rounds": 12})
	_check(api.halted == "" and api.R.B != null, "fixture: a battle with %s (%s)" % [fleet, api.halted])


func _battle(fleet: Array) -> Feed.Bare:
	var b: Feed.Bare = Feed.Bare.new()
	b.api = API.new()
	_check(b.api.load_rules(API.TABLES_PATH, tables) == "", "rules load")
	_start(b.api, fleet, ["d_harvester", "h_vanguard"])
	rules = b.api.R
	rules.B["terrain"].clear()
	b.api.take_events()
	b.TBL = b._api_tables()
	b.PACE = b.TBL["PACE"]
	b.danger_on = false
	b.threat_on = false
	b.tips_off = true
	b.opening = true
	b.hud = HUD.new()
	b.sfx = Feed.Sfx.new()
	b.board = Feed.Battle.Board.new()
	b.cam = Feed.Battle.CamRig.new()
	for part: Node in [b.hud, b.board, b.cam]:
		b.add_child(part)
	root.add_child(b)
	b.plog = Feed.PlayLog.new()
	b._sync(b.api.view())
	b._hand_over()
	var until := Time.get_ticks_msec() + 20000
	while (b.busy or b.thinking or b._threat_busy or not b.batches.is_empty() or not b._threat_inputs.is_empty()) and Time.get_ticks_msec() < until:
		await process_frame
	_check(b._can_act() and b.sel != "", "fixture: the battle reaches your turn")
	return b


# This ship up at the middle of the board, with one enemy four hexes dead ahead.
func _face(b: Feed.Bare, tpl: int) -> Array:
	var R = b.api.R
	var ship: Dictionary = R.caps("player")[tpl]
	var foe: Dictionary = R.caps("enemy")[0]
	var n := 0
	for u: Dictionary in R.B.units:
		if not is_same(u, ship) and not is_same(u, foe):   # parked in the corners, far out of the way
			n += 1
			u.merge({"q": -9 + n, "r": 9}, true)
	ship.merge({"q": 0, "r": 0, "facing": 0}, true)
	foe.merge({"q": 4 * int(R.DIRS[0][0]), "r": 4 * int(R.DIRS[0][1]), "facing": 3}, true)
	b._sync(b.api.view())
	b._plan_clear()
	b.sel = ship.id
	b.inspect = ""
	b.armed = -1
	b.hover = Vector2i(99999, 99999)
	b._refresh_ui()
	b.hud.ledger.ensure_layout()
	return [ship, foe]


func _point(p: Vector2) -> void:
	var e := InputEventMouseMotion.new()
	e.position = p
	e.global_position = p
	root.push_input(e, true)


func _frames(n := 2) -> void:
	for i in n:
		await process_frame


func _rows(b: Feed.Bare) -> Array:
	b.hud.ledger.ensure_layout()
	return b.hud.ledger.hits.filter(func(h): return h.has("gun"))


# A place on the row that answers for the row itself, and not for a part of it with words of its own.
func _spot(hits: Array, row: Dictionary) -> Vector2:
	for i in range(2, 40):
		for up: float in [0.5, 0.2, 0.8]:
			var p := Rect2(row.r).position + Rect2(row.r).size * Vector2(i / 40.0, up)
			var under := hits.filter(func(h): return Rect2(h.r).has_point(p))
			if not under.is_empty() and is_same(under[-1], row):
				return p
	return Vector2.INF


# The gun card is up for this very gun, whole on the screen and off every panel.
func _card_is(h: HUD, ru: Dictionary, wi: int, what: String) -> void:
	var up: bool = h.dtip.is_visible_in_tree() and h.dtip_gun.visible and not h.dtip_text.visible
	_check(up, what + ": the gun's card is not up")
	if not up:
		return
	var w: Dictionary = ru.weapons[wi]
	var spec: Dictionary = h.dtip_gun.spec
	var room: float = h.dtip_gun.art.size.x / h.k
	_sound(spec, h.dtip_gun.art, h.k, ceilf(room), what)
	_check(str(spec.name).trim_suffix(", Port").trim_suffix(", Stbd") == w.n and spec.range == int(w.r) and spec.cd == int(w.get("cd", 0)) and _tags(h.dtip_gun.art.items) == _facts(w.id, str(ru.get("fac", ""))), "%s: the card shows %s for %s" % [what, spec, w.n])
	_check(_bright(h.dtip_gun.art.items) == _best(rules, ru, w), "%s: %s is bright to hex %d, the rules say %d" % [what, w.n, _bright(h.dtip_gun.art.items), _best(rules, ru, w)])
	_check(h.dtip_text.text != "" and h.dtip_gun.accessibility_description.begins_with("%s, %dx%d, range %d" % [spec.name, spec.shots, spec.dmg, spec.range]), what + ": its words stay ready behind it")
	_check(absf(room - 312.0) < 1.5 or absf(room - 260.0) < 1.5, "%s: the card is %.0f wide" % [what, room])
	var r: Rect2 = h.dtip.get_global_rect()
	_check(r.size == h.dtip_gun.art.size, "%s: the box is %s round a card of %s" % [what, r.size, h.dtip_gun.art.size])
	_check(Rect2(Vector2.ZERO, root.size).encloses(r), "%s: the card is off the screen at %s" % [what, r])
	var led = h.ledger
	for panel: Array in [["the pinned card", h.target_card.pinned_rect() if h.target_card.is_pinned() else Rect2()], ["the guns", led.weapons_r], ["the orders", led.orders_r],
			["the ship card", led.ship_r], ["the log", led.log_r], ["the fleet", led.rail_r]]:
		_check(not Rect2(panel[1]).intersects(r.grow(-1.0)), "%s: the card covers %s" % [what, panel[0]])


func _hover() -> void:
	var b := await _battle(["cathedral", "ascendant", "i_song", "h_interdictor", "d_harvester"])
	var h: HUD = b.hud
	var deck := 0
	var pinned := 0
	var beside := 0
	var kinds := {}
	for win: Vector2i in WINDOWS:
		for scale: float in [1.0, 1.3]:
			root.size = win
			UiScale.set_player(scale)
			await _frames()
			h._rebuild()
			for tpl in b.api.R.caps("player").size():
				var pair := _face(b, tpl)
				await _frames()
				var ship: Dictionary = pair[0]
				ship.fx["longAim"] = raw.PERKS.steady.fx.longAim if scale > 1.0 else 0   # half of the screens have a captain with Steady hand
				b._refresh_ui()
				var says := "%s at %.1f, %s" % [win, scale, ship.id]
				var rows := _rows(b)
				_check(rows.size() == mini(ship.weapons.size(), 6), "%s: %d gun rows for %d guns" % [says, rows.size(), ship.weapons.size()])
				for row: Dictionary in rows:
					var at := _spot(h.ledger.hits, row)
					_point(at)
					_card_is(h, ship, row.arg, "%s, deck row %d" % [says, row.arg])
					kinds[ship.weapons[row.arg].k] = kinds.get(ship.weapons[row.arg].k, 0) + 1
					deck += 1
				# The same guns on the pinned card, which gives a part of a row its own words and the rest of it the gun.
				b._target(pair[1].id)
				var info: Dictionary = b._target_info()
				_check(not info.is_empty() and info.weapon_odds.all(func(wo): return wo.has("spec")), says + ": every gun on the target card carries its facts")
				h.pin_target(info, Vector2(win) * Vector2(0.5, 0.35), Rect2(Vector2(win) * Vector2(0.5, 0.35), Vector2(80, 60)))
				await _frames()
				h.ledger.ensure_layout()
				var tc = h.target_card
				for row: Dictionary in tc.hits.filter(func(x): return x.has("wrow")):
					var at := _spot(tc.hits, row)
					if at.is_finite():
						_point(tc.pinned_card.position + at)
						_card_is(h, ship, row.wrow, "%s, target row %d" % [says, row.wrow])
						pinned += 1
				for row: Dictionary in _rows(b):   # and the deck's, where it still lists them beside the card
					_point(_spot(h.ledger.hits, row))
					_card_is(h, ship, row.arg, "%s, deck row %d beside a pinned card" % [says, row.arg])
					beside += 1
				# A key can pin a card while the pointer rests on a gun. The hover never stays where the card then stands.
				h.unpin_target()
				_face(b, tpl)
				await _frames()
				for i in _rows(b).size():
					_point(_spot(h.ledger.hits, _rows(b)[i]))
					b._target(pair[1].id)
					var card: Rect2 = h.target_card.pinned_rect()
					_check(h.target_card.is_pinned() and (not h.dtip.visible or not h.dtip.get_global_rect().intersects(card.grow(-1.0))), "%s, deck row %d: the hover stays under a card that a key pinned" % [says, i])
					h.unpin_target()
					_face(b, tpl)
				_point(Vector2(win) * 0.5)
	_check(deck >= 100 and pinned >= 40 and beside >= 20, "%d deck rows, %d target rows and %d deck rows beside a card" % [deck, pinned, beside])
	_check(kinds.get("flak", 0) >= 8 and kinds.get("lance", 0) >= 8 and kinds.get("battery", 0) >= 8, "the rows had every kind of gun (%s)" % kinds)
	_item("HOVER", "%d deck rows, %d target card rows and %d deck rows beside a card" % [deck, pinned, beside])
	b.sfx.free()
	b.free()


# ---------------------------------------------------------------- LIFE

func _life() -> void:
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	var b := await _battle(["cathedral", "i_song", "ascendant", "h_interdictor"])
	var h: HUD = b.hud
	var pair := _face(b, 0)
	var ship: Dictionary = pair[0]
	await _frames()
	var sea := Vector2(960, 420)
	var over := func(i: int) -> void: _point(_spot(h.ledger.hits, _rows(b)[i]))
	var gone := func(what: String) -> void: _check(not h.dtip.is_visible_in_tree(), what + ": the card is still up")
	over.call(1)   # the first pointing hand sends the mouse again from the headless window's corner, so that one does not count
	over.call(0)
	_card_is(h, ship, _rows(b)[0].arg, "a gun")
	_point(sea)
	gone.call("the pointer leaves")
	# Words and a gun take turns, and the box is the words' own again each time.
	var buttons: Array = h.ledger.hits.filter(func(x): return not x.has("gun") and x.act != "" and str(x.tip) != "" and h.ledger.orders_r.encloses(x.r))
	_check(buttons.size() >= 2, "the deck has buttons with words")
	_point(Rect2(buttons[0].r).get_center())
	var words_box: Vector2 = h.dtip.size
	for turn in 3:
		over.call(turn % 2)
		_card_is(h, ship, _rows(b)[turn % 2].arg, "a gun after a button")
		_point(Rect2(buttons[0].r).get_center())
		_check(h.dtip.visible and h.dtip_text.visible and not h.dtip_gun.visible and h.dtip_text.text == HUD.recol(buttons[0].tip) and h.dtip.size == words_box, "a button after a gun: the words are not back as they were (%s, was %s)" % [h.dtip.size, words_box])
	over.call(0)
	h._ledger_tip("Plain words", sea)
	_check(h.dtip_text.visible and not h.dtip_gun.visible, "words with no gun put the card away")
	# A menu, a cut scene and a new UI scale.
	for how: Array in [["a menu", func() -> void: h.show_menu("Menu", [["Resume", "menu_close"]]), h.hide_menu], ["a cut scene", h.letterbox.bind(true), h.letterbox.bind(false)],
			["a cinematic", h.set_cinematic_mode.bind(true), h.set_cinematic_mode.bind(false)], ["a new UI scale", _rescale.bind(h, 1.3), _rescale.bind(h, 1.0)]]:
		_point(sea)
		over.call(0)
		_check(h.dtip_gun.is_visible_in_tree(), "the gun's card is up before " + how[0])
		(how[1] as Callable).call()
		if how[0] == "a cut scene":   # the battle's own next word on the hover, as the pointer moves
			over.call(0)
		await _frames()
		gone.call(how[0])
		(how[2] as Callable).call()
		await _frames()
		gone.call("after " + how[0])
	# A still pointer. The row under it becomes another ship's gun, then an enemy's, then none.
	var at := Vector2.ZERO
	var now := []
	var other: Dictionary = b.api.R.caps("player")[1]
	for i in 2:   # the next ship has one gun less, so its rows start where the first ship's second gun was
		pair = _face(b, 0)
		over.call(i)
		at = h.ledger._said_at
		_card_is(h, ship, _rows(b)[i].arg, "the first ship")
		b.sel = other.id
		b._refresh_ui()
		await _frames()
		now = _rows(b).filter(func(x): return Rect2(x.r).has_point(at))
		_check(now.size() == i and (i == 0 or other.weapons[now[0].arg].n != ship.weapons[i].n), "fixture: the next ship has no gun there, then another gun")
		if now.is_empty():
			gone.call("the next ship has no gun there")
		else:
			_card_is(h, other, now[0].arg, "the turn went to the next ship")
	pair = _face(b, 0)
	b.sel = ""   # with none of yours up the deck shows the ship you clicked
	b.inspect = pair[1].id
	b._refresh_ui()
	await _frames()
	for row: Dictionary in _rows(b):
		_point(_spot(h.ledger.hits, row))
		_card_is(h, pair[1], row.arg, "an enemy's gun")
		_check(not _said(h.dtip_gun.art.items, "line").contains("Click"), "an enemy's gun has no click (%s)" % _said(h.dtip_gun.art.items, "line"))
	_check(_rows(b).size() > 0, "an inspected enemy shows its guns")
	# One gun, from ready to added back. The pointer only moves for the first of them.
	pair = _face(b, 0)
	await _frames()
	_point(sea)
	over.call(0)
	var wi: int = _rows(b)[0].arg
	var w: Dictionary = ship.weapons[wi]
	var line := func() -> String: return _said(h.dtip_gun.art.items, "line") if h.dtip_gun.is_visible_in_tree() else "no card"
	_check(line.call() == "Click to aim this gun alone", "a ready gun says '%s'" % line.call())
	w["cd"] = 3
	for state: Array in [["cdLeft", 1, "Reloading, 1 round left"], ["cdLeft", 2, "Reloading, 2 rounds left"], ["off", 2, "Offline"]]:
		w["cdLeft"] = 0
		w[state[0]] = state[1]
		b._sync(b.api.view())
		b._refresh_ui()
		await _frames()
		_check(line.call() == state[2] and _of(h.dtip_gun.art.items, "pip").size() == 3, "%s %d: '%s' with %d diamonds" % [state[0], state[1], line.call(), _of(h.dtip_gun.art.items, "pip").size()])
		_check(_of(h.dtip_gun.art.items, "word", "line").all(func(it): return it.col == Kit.colour(&"bad")), "a reason is in the bad tone")
	w["off"] = 0
	ship["braced"] = true
	b._sync(b.api.view())
	var braced: String = Model.gun_hover(b._panel_info().weapons[wi], "arm").line
	_check(braced == "Not ready to fire", "a braced ship's gun, which never fired, says '%s'" % braced)
	ship["braced"] = false
	var aimed := []
	for tpl in b.api.R.caps("player").size():   # a ship that aims two guns at once, so one of them can go
		pair = _face(b, tpl)
		b._target(pair[1].id)
		h.unpin_target()
		await _frames()
		aimed = _rows(b).filter(func(x): return x.act == "toggle_weapon")
		if aimed.size() >= 2:
			break
	_check(aimed.size() >= 2, "fixture: a ship aims two guns")
	b._pinned_uid = ""
	_point(_spot(h.ledger.hits, aimed[0]))
	_check(line.call() == "Click to remove", "an aimed gun says '%s'" % line.call())
	b._toggle_aim_weapon(aimed[0].arg)
	await _frames()
	_check(line.call() == "Click to add it back", "a gun taken out under a still pointer says '%s'" % line.call())
	# The next battle on the same HUD. A pointer that still rests where the last battle's gun was brings up no card until it moves.
	pair = _face(b, 0)
	await _frames()
	_point(sea)
	over.call(1)
	at = h.ledger._said_at
	_check(h.dtip_gun.is_visible_in_tree(), "the gun's card is up before the next battle")
	h.reset_encounter()
	gone.call("the next battle")
	b.sel = other.id
	b._refresh_ui()
	await _frames()
	gone.call("the next battle's guns under a still pointer")
	now = _rows(b).filter(func(x): return Rect2(x.r).has_point(at))
	_check(now.size() == 1, "fixture: the next battle has a gun under the pointer")
	_point(at + Vector2(1, 0))
	_card_is(h, other, now[0].arg if now else 0, "and the first move there")
	_item("LIFE", "exit, menu, cut scene, rebuild, next battle, words both ways, and a still pointer")
	b.sfx.free()
	b.free()


func _rescale(h: HUD, scale: float) -> void:
	UiScale.set_player(scale)
	h._rebuild()


# ---------------------------------------------------------------- ROOM

func _room() -> void:
	var spec := {"name": "Heavy sear flank battery", "kind": "battery", "shots": 5, "dmg": 12, "range": 8, "best": 5, "cd": 2, "pierce": 60, "plate": 0, "ion": 1.0,
		"burn": true, "acid": false, "stop": false, "guard": 0, "line": "Click to remove", "blocked": false}
	UiScale.set_player(1.0)
	root.size = Vector2i(1280, 1080)
	var h := Walled.new()
	root.add_child(h)
	await _frames()
	h._rebuild()
	var wide := func() -> float: return h.dtip.size.x if h.dtip.visible and h.dtip_gun.visible else 0.0
	# A clear column this wide, with walls to both sides of it. The card keeps 4 px off a panel.
	for gap: Array in [[330, 312.0], [321, 312.0], [310, 260.0], [269, 260.0], [260, 0.0], [120, 0.0]]:
		h.walls = [Rect2(0, 0, 400, 1080), Rect2(400 + gap[0], 0, 1280, 1080)]
		h._ledger_tip("Words", Vector2(420, 400), spec)
		_check(wide.call() == gap[1], "with %d px of room the card is %.0f wide, not %.0f" % [gap[0], wide.call(), gap[1]])
		_check(wide.call() == 0.0 or not h.walls.any(func(wall): return wall.intersects(h.dtip.get_global_rect())), "with %d px of room the card is on a panel" % gap[0])
	h.walls = []
	h._ledger_tip("Words", Vector2(420, 400), spec)
	_check(wide.call() == 312.0, "with the walls gone it has its full width")
	# A wider window at the same UI scale lays out only the hovers again, and the card with them.
	h.walls = [Rect2(0, 0, 400, 1080), Rect2(700, 0, 1280, 1080)]
	h._ledger_tip("Words", Vector2(420, 400), spec)
	var narrow: float = wide.call()
	var k := h.k
	h.walls = []
	root.size = Vector2i(1700, 1080)
	var until := Time.get_ticks_msec() + 5000
	while h._built_vs.x < 1700.0 and Time.get_ticks_msec() < until:
		await process_frame
	_check(narrow == 260.0 and h.k == k and wide.call() == 312.0, "a wider window at the same scale: from %.0f to %.0f wide" % [narrow, wide.call()])
	_sound(spec, h.dtip_gun.art, h.k, 312.0, "after the wider window")
	# The wheel belongs to words that scroll and are on the screen, never to those behind a gun's card.
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_DOWN
	wheel.pressed = true
	var long := "A long line of words. ".repeat(900)
	var moved := []
	for gun: Dictionary in [{}, spec]:
		h._ledger_tip(long, Vector2(420, 400), gun)
		await _frames()
		h.dtip_text.scroll_to_line(0)
		await _frames()
		var was: float = h.dtip_text.get_v_scroll_bar().value
		h._input(wheel)
		moved.append(h.dtip_text.get_v_scroll_bar().value > was)
	_check(moved == [true, false], "the wheel scrolls long words and passes a gun's card (%s)" % [moved])
	h.free()
	_item("ROOM", "312, 260, then none, and back")


# ---------------------------------------------------------------- INK

func _ink() -> void:
	# The box and the pill are pictures, so their real faces are read: none is lighter than the ground the card counts on.
	for face: Array in [[Kit.frame_box(Kit.UTILITY, 1.0), Card.GROUND, Vector2(64, 64)], [Kit.art_box("t3_pill", 1.0), Card.PILL, Vector2(64, 32)]]:
		var box: StyleBoxTexture = face[0]
		var img := box.texture.get_image()
		if img.is_compressed():
			img.decompress()
		var light := 0.0
		var inset := Vector2i(Vector2(img.get_size()) * box.texture_margin_left / face[2])   # past the cut corners and the lit rim, where words stand
		for y in range(inset.y, img.get_height() - inset.y):
			for x in range(inset.x, img.get_width() - inset.x):
				light = maxf(light, img.get_pixel(x, y).get_luminance())
		_check(light > 0.0 and light <= face[1].get_luminance() + 0.002, "the face is %.3f light, the card counts on %.3f" % [light, face[1].get_luminance()])
	for ink: Array in inks:
		_check(Kit.contrast(ink[0], ink[1]) >= 4.5, "%s is %.2f to 1" % [ink[2], Kit.contrast(ink[0], ink[1])])
	_check(inks.keys().any(func(x): return x[0] == Kit.colour(&"bad")) and inks.size() >= 12, "only %d inks came up" % inks.size())
	var glacier := inks.keys().filter(func(x): return x[0] == Kit.colour(&"shield")).map(func(x): return x[2])
	_check(glacier.size() == 2 and "the shield_break icon" in glacier, "Glacier is for the ion figure alone (%s)" % [glacier])
	for icon: Array in icons:
		_check(Icons.glyph(icon[0], icon[1]).get_width() > 1, "there is no picture for the %s icon" % icon[0])
	_check(icons.size() >= 14, "only %d icons came up" % icons.size())
	_item("INK", "%d inks and %d icons" % [inks.size(), icons.size()])
