extends SceneTree
## R497 (Ryan, Nov 30 2026, issue 2501): top-tier ships take two hexes. One footprint rule for every ship: the stern hex is
## the pivot (u.q, u.r), the bow hex is one step ahead along the facing. This test drives the rules through battle_api and
## checks every place the brief names: footprint and picking, moving, turning (refused out loud), range and targeting from
## and at either hex, sight lines, ramming with the bow, boarding contact, deployment and the shared placement fix.
##   godot --headless --path godot --script res://rules/test/two_hex_2501_test.gd
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")

const API := preload("res://rules/battle_api.gd")
const FIXTURE := {"seed": 2501, "fac": "hegemony", "enemies": ["h_boss", "h_picket"],
	"kind": "boss", "obj": "rout", "shape": "open", "map": "open", "dep": "line", "sector": 1}
const TOP := ["ascendant", "h_boss", "c_boss", "b_boss", "i_boss", "d_boss"]
var api := API.new()
var R
var failures := 0


func _init() -> void:
	var error := api.load_rules()
	if error != "":
		printerr(error)
		quit(2)
		return
	R = api.R
	_classes()
	_deploy_every_top()
	_footprint()
	_reach()
	_turn()
	_targeting()
	_ram_and_board()
	_settle()
	print("two_hex_2501 failures: ", failures)
	quit(int(failures > 0))


func _check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok: failures += 1


func _start(fleet: Array, extra: Dictionary = {}) -> void:
	var sc := FIXTURE.duplicate()
	sc.merge({"fac_player": "voidsworn", "admiral": "vex", "fleet": fleet})
	sc.merge(extra, true)
	api.new_battle_scenario(sc)


func _clear_board() -> void:   # an empty open field with only these units on it
	R.B["terrain"] = {}
	R._ob.clear()


func _boss() -> Dictionary:
	for u in R.caps("enemy"):
		if R.hx2(u): return u
	return {}


func _classes() -> void:
	var tops := []
	for id in R.HULLS:
		if R.TWO_HEX_CLS.has(R.HULLS[id].get("cls")): tops.append(id)
	tops.sort()
	var want := TOP.duplicate(); want.sort()
	_check(tops == want, "two-hex hulls are exactly the top tier: %s" % [tops])
	_check(not R.hx2({"cls": "Battleship", "q": 0, "r": 0, "facing": 0}) and not R.hx2({"q": 0, "r": 0}), "a battleship and a plain hex stay one hex")


func _deploy_every_top() -> void:
	# every top-tier hull, on either side, deploys with both hexes on open board and no ship on its bow
	var bad := []
	for id in TOP:
		for side in ["player", "enemy"]:
			var extra := {"enemies": [id, "h_picket", "h_picket"]} if side == "enemy" else {"enemies": ["h_picket", "h_picket"]}
			_start([id, "harrow", "harrow"] if side == "player" else ["harrow", "harrow"], extra)
			for u in R.caps(side):
				if R.hx2(u) and not R.footFits(u, u["q"], u["r"], u["facing"]): bad.append("%s/%s" % [id, side])
	_check(bad.is_empty(), "every top-tier hull deploys on two open hexes, both sides %s" % [bad])


func _footprint() -> void:
	_start(["harrow"])
	_clear_board()
	var b := _boss()
	b["q"] = 10; b["r"] = 8; b["facing"] = 3
	var bow = R.bowOf(b)
	_check(int(bow.q) == 9 and int(bow.r) == 8, "facing 3 puts the bow one hex west of the stern")
	_check(R.unitAt(9, 8) == b and R.unitAt(10, 8) == b, "either hex picks the ship")
	var occ = R.occMap()
	_check(occ.get("9,8") == b and occ.get("10,8") == b, "both hexes are occupied")
	var v: Dictionary = api.view()["units"].filter(func(x): return x["id"] == b["id"])[0]
	_check(v["two_hex"] and v["foot"].size() == 2, "the view lists both hexes for the screen")
	var p = R.caps("player")[0]
	p["q"] = 7; p["r"] = 8
	_check(R.hdist(p, b) == 2.0 and R.hdist(b, p) == 2.0, "distance is to the nearest hex (bow at 9,8 is 2 from 7,8)")


func _reach() -> void:
	_start(["harrow"])
	_clear_board()
	var b := _boss()
	b["q"] = 12; b["r"] = 8; b["facing"] = 3; b["mp"] = 3; b["turnsLeft"] = 2; b["postFire"] = false
	var p = R.caps("player")[0]
	p["q"] = 10; p["r"] = 9   # sits beside the hex the bow would swing into
	for x in R.caps("enemy"):
		if not is_same(x, b): x["q"] = 2; x["r"] = 2
	var states: Array = R.computeReach(b, true).states
	var bad := 0
	for st in states:
		if not R.footFits(b, st.q, st.r, st.f): bad += 1
	_check(states.size() > 1 and bad == 0, "every reachable end state fits both hexes (%d states)" % states.size())
	# a straight run west: the bow leads, so the pivot can go no closer than one hex short of a blocker
	p["q"] = 8; p["r"] = 8
	var ends := {}
	for st in R.computeReach(b, true).states: ends[R.hkey(st.q, st.r) + "," + str(int(st.f))] = 1
	_check(not ends.has("9,8,3") and ends.has("10,8,3"), "the bow stops short of a ship in its path")


func _turn() -> void:
	_start(["harrow"])
	_clear_board()
	var b := _boss()
	b["q"] = 12; b["r"] = 8; b["facing"] = 3; b["mp"] = 3; b["turnsLeft"] = 2; b["postFire"] = false; b["braced"] = false
	var p = R.caps("player")[0]
	for x in R.caps("enemy"):
		if not is_same(x, b): x["q"] = 2; x["r"] = 2
	# facing 3 -> 2 swings the bow into DIRS[2] = (-1, 1) from 12,8: hex 11,9
	p["q"] = 11; p["r"] = 9
	_check(not R.turnRoom(b, -1), "no room when a ship sits where the bow would swing")
	_check(R.turnRoom(b, 1), "room the other way")
	R.events.clear()
	R.rotateUnit(b, -1)
	var told = R.events.any(func(e): return e.get("t") == "turn_blocked") and R.events.any(func(e): return e.get("t") == "float" and e.get("text") == "No room to turn")
	_check(int(b["facing"]) == 3 and b["mp"] == 3 and told, "a refused turn spends nothing and says so")
	R.rotateUnit(b, 1)
	_check(int(b["facing"]) == 4 and int(R.bowOf(b).q) == 12 and int(R.bowOf(b).r) == 7, "a turn swings the bow around the stern")
	var one = R.caps("player")[0]
	_check(R.turnRoom(one, 1) and R.turnRoom(one, -1), "a one-hex ship always has room to turn")
	# Artoo on PR 2508: the auto end's run of turns (_pivotFacings, PR 2470) checks the bow at every step. Back at facing 3
	# with two turns: the swing to 2 is blocked by the ship at 11,9, so neither 2 nor 1 (through 2) is a legal facing.
	b["facing"] = 3; b["mp"] = 3; b["turnsLeft"] = 2; b["pivotUsed"] = false; b.erase("treeFreeTurn")
	var fs: Array = R._pivotFacings(b)
	fs.sort()
	_check(fs == [3, 4, 5] and int(b["facing"]) == 3 and b["mp"] == 3, "a blocked middle swing makes the two-turn facings past it illegal %s" % [fs])


func _targeting() -> void:
	_start(["harrow"])
	_clear_board()
	var b := _boss()
	b["q"] = 12; b["r"] = 8; b["facing"] = 3
	var p = R.caps("player")[0]
	p["q"] = 6; p["r"] = 8; p["facing"] = 0
	for x in R.caps("enemy"):
		if not is_same(x, b): x["q"] = 2; x["r"] = 2
	var w = null
	for x in p["weapons"]:
		if x["arc"] == "F" or x["arc"] == "T": w = x; break
	_check(w != null, "the harrow has a forward or turret gun")
	if w == null: return
	w["r"] = 5
	_check(R.inReach(p, w, b), "a gun with range 5 reaches the bow at 11,8 from 6,8 (stern is 6 away)")
	# rocks that cut the line to the bow but not the line to the stern: either line is enough
	R.B["terrain"] = {"9,8": "rock", "10,8": "rock"}
	_check(not R.los({"q": 6, "r": 8}, {"q": 11, "r": 8}), "fixture: the rocks cut the straight line to the bow")
	R.B["terrain"] = {"9,8": "rock"}
	R.los({"q": 6, "r": 8}, {"q": 12, "r": 8})
	R.B["terrain"] = {"8,9": "rock"}
	_check(R.los(p, b), "a sight line to either hex is enough")
	_clear_board()
	# the shooter side: a two-hex shooter measures range from its nearest hex
	var target = p
	b["facing"] = 3; target["q"] = 6; target["r"] = 8
	var bw = null
	for x in b["weapons"]:
		if x["k"] != "flak" and (x["arc"] == "F" or x["arc"] == "T"): bw = x; break
	if bw != null:
		bw["r"] = 5
		_check(R.hdist(b, target) == 5.0 and R.inReach(b, bw, target), "a two-hex shooter fires from its bow hex")


func _ram_and_board() -> void:
	_start(["harrow"])
	_clear_board()
	var b := _boss()
	b["q"] = 12; b["r"] = 8; b["facing"] = 3; b["mp"] = 4; b["postFire"] = false; b["braced"] = false; b["rammed"] = false
	b["st"]["engine"] = 0; b["speed"] = 4
	var p = R.caps("player")[0]
	p["q"] = 8; p["r"] = 8
	for x in R.caps("enemy"):
		if not is_same(x, b): x["q"] = 2; x["r"] = 2
	var info = R.ramInfo(b)
	_check(info != null and info.t == p and info.path.size() == 2 and int(info.path[-1].q) == 10, "the bow rams: pivot ends at 10,8 with the bow at 9,8 against the target")
	# boarding contact from either hex: a ship beside the bow is in contact
	p["q"] = 10; p["r"] = 9
	_check(R.hdist(b, p) == 1.0, "a ship beside the bow is in boarding contact")


func _settle() -> void:
	_start(["harrow"])
	_clear_board()
	var b := _boss()
	var p = R.caps("player")[0]
	b["q"] = 12; b["r"] = 8; b["facing"] = 3
	p["q"] = 11; p["r"] = 8   # sits on the bow hex, as an older state could have it
	for x in R.caps("enemy"):
		if not is_same(x, b): x["q"] = 2; x["r"] = 2
	_check(not R.footFits(b, 12, 8, 3), "the old state does not fit")
	R.settleAllFeet()
	_check(R.footFits(b, b["q"], b["r"], b["facing"]) and int(b["facing"]) == 3, "the shared fix finds the nearest fit and keeps the facing")
