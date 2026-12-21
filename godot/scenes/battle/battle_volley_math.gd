extends RefCounted
# Issue 4242 (Option B1 of issue 4239): battle.gd's volley math, moved here unchanged: when each hit of a volley lands,
# which hit breaks the shield, and which of the rules' summary floats echo what the scene already drew (issues 1211,
# 1481, 3775, 4128). Pure static functions over the event list; no scene, no clock.
#
# A leaf module: it never preloads battle.gd. battle.gd keeps static facades under the old names (hit_arrivals,
# volley_echoes, hit_echoes, section_break_hit, shield_break_hit) for its playback and the checks. The volley grouping
# itself (volley_end, volley_note, _volley_own) stays in battle.gd, where battle_feedback_1481_check.gd reads it.

# Foreground actions begin a new resolution. Hits, round ticks and wreck anchors belong to the current one.
const DEATH_GROUP_BOUNDARIES := ["fire", "round", "side", "activation", "move", "ram", "ability",
	"blink", "command", "command_warning", "order", "risen", "fled"]


# Issue 1211: the arrival time of each hit. The fx returns one time per shot, misses included; the k-th hit rides the
# k-th shot that hit. A hit with no shot of its own (more hits than true shots) takes the last arrival, or 0.3 s.
static func hit_arrivals(shots: Array, impacts: Array, n_hits: int) -> Array:
	var out: Array = []
	for i in shots.size():
		if bool(shots[i]) and out.size() < n_hits:
			out.append(float(impacts[i]) if i < impacts.size() else 0.3)
	while out.size() < n_hits:
		out.append(float(out[-1]) if not out.is_empty() else 0.3)
	return out


# Issue 3775: the rules close every volley with its own summary floats (rules.gd landVolley: "−N shield", "Shields down",
# "−N hull", "Miss" or "Near miss", "Critical"). The scene already drew each of them as the hits landed (_land_hit's
# running totals, _shield_downs, the Miss in _play_fire), so they would show twice. This returns the indexes of that
# volley's own summary floats: over its target, in the rules' colour and lane, after its fire event and before the next
# foreground action or a later hit, at most one of each kind, and a number only when it is this volley's own total.
# A float from another volley, or a real second hit of the same size, is never touched.
const VOLLEY_ECHO := {
	"shield": {"col": ["#62ccff"], "dy": -18.0},
	"down": {"col": ["#9fe2ff"], "dy": -40.0},
	"hull": {"col": ["#ffd27a", "#ffae42"], "dy": 0.0},
	"miss": {"col": ["#9a9384"], "dy": 0.0},
	"crit": {"col": ["#f0b35a"], "dy": 18.0},
}
# Issue 4128 (#003): standalone nova and Spread Pattern (e_spread) hits already float their numbers in _float_hit;
# rules.gd also emits bare nova/spread floats (including "−0" when shields absorb splash), which duplicate them.
const HIT_ECHO_EXTRA := {
	"nova_shield": {"col": ["#7fd6c8"], "dy": -18.0},
	"nova_hull": {"col": ["#ff7a6e"], "dy": 0.0},
	"spread_hull": {"col": ["#ff9f3a"], "dy": -20.0},
}


static func volley_echoes(evs: Array, i: int, j: int) -> Dictionary:
	var tgt := str(evs[i].get("target"))
	var sh := 0.0
	var hull := 0.0
	var short_hull := 0.0
	var n := 0
	var crit := false
	var down := false
	for k in range(i + 1, mini(j, evs.size())):
		var g: Dictionary = evs[k]
		if g["t"] == "hit" and str(g.get("target")) == tgt:
			if g.get("shield_short", false):
				short_hull += float(g.get("hull", 0.0))
			else:
				n += 1
				sh += float(g.get("shield", 0.0))
				hull += float(g.get("hull", 0.0))
				crit = crit or bool(g.get("crit", false))
		elif g["t"] == "shield_down" and str(g.get("unit")) == tgt:
			down = true
	var want := {}
	if n == 0:
		want["miss"] = []
	if sh > 0.0:
		want["shield"] = [sh]
	if down:
		want["down"] = []
	if hull + short_hull > 0.0:
		want["hull"] = [hull, hull + short_hull]   # the rules' total also counts an arc short's hull contact
	if crit:
		want["crit"] = []
	var out := {}
	var k := i + 1
	while k < evs.size() and not want.is_empty():
		var g: Dictionary = evs[k]
		if g["t"] in DEATH_GROUP_BOUNDARIES:
			break
		if k >= j and g["t"] == "hit" and not g.get("shield_short", false) and str(g.get("target")) == tgt:
			break   # a later hit on this ship carries its own numbers (a splash on a neighbour does not end the search:
			        # Artoo at f0b7f954, Arcs Warm sends the neighbour's hit before the target's summary)
		if g["t"] == "float" and str(g.get("unit")) == tgt:
			var kind := _echo_kind(g)
			if want.has(kind):
				var totals: Array = want[kind]
				var ok := totals.is_empty()
				for v in totals:
					ok = ok or absf(_echo_value(str(g.get("text", ""))) - float(v)) < 0.01
				if ok:
					out[k] = kind
					want.erase(kind)
		k += 1
	return out


# Issue 3775 & Issue 4128 (#003): a hit played on its own (Arcs Warm splash, nova blast, Spread Pattern burst) draws its
# numbers in _float_hit, and the rules float duplicate summary/boon numbers over that ship right after it. Returns every
# echo float index for this hit before the next hit or foreground action. A quiet hit ("float": false) draws nothing.
static func hit_echoes(evs: Array, i: int) -> Array[int]:
	var out: Array[int] = []
	var h: Dictionary = evs[i]
	var sh := float(h.get("shield", 0.0))
	var hull := float(h.get("hull", 0.0))
	if not h.get("float", true) or h.get("target") == null or (sh <= 0.0 and hull <= 0.0):
		return out
	var tgt := str(h["target"])
	var claimed := {}
	for k in range(i + 1, evs.size()):
		var g: Dictionary = evs[k]
		if g["t"] == "hit" or g["t"] in DEATH_GROUP_BOUNDARIES:
			break
		if g["t"] != "float" or str(g.get("unit")) != tgt:
			continue
		var kind := _echo_kind(g)
		if kind == "" or claimed.has(kind):
			continue
		var val := _echo_value(str(g.get("text", "")))
		if kind == "hull" and hull > 0.0 and absf(val - hull) < 0.01:
			claimed[kind] = true
			out.append(k)
		elif kind == "nova_shield" and sh > 0.0 and absf(val - sh) < 0.01:
			claimed[kind] = true
			out.append(k)
		elif kind in ["nova_hull", "spread_hull"] and absf(val - hull) < 0.01:
			claimed[kind] = true
			out.append(k)
	return out


static func hit_echo(evs: Array, i: int) -> int:
	var all := hit_echoes(evs, i)
	return all[0] if not all.is_empty() else -1


static func _echo_kind(g: Dictionary) -> String:
	var text := str(g.get("text", ""))
	var kind := ""
	if text == "Miss" or text == "Near miss":
		kind = "miss"
	elif text == "Shields down":
		kind = "down"
	elif text == "Critical":
		kind = "crit"
	elif text.begins_with("−") and text.ends_with(" shield"):
		kind = "shield"
	elif text.begins_with("−") and text.ends_with(" hull"):
		kind = "hull"
	elif text.begins_with("Spread Pattern: "):
		var tail := text.substr(16)
		if tail.begins_with("−") or tail.begins_with("-"):
			kind = "spread_hull"
	elif (text.begins_with("−") or text.begins_with("-")) and not text.contains(" "):
		var col_l := str(g.get("color", "")).to_lower()
		if col_l in HIT_ECHO_EXTRA["nova_shield"]["col"]:
			kind = "nova_shield"
		elif col_l in HIT_ECHO_EXTRA["nova_hull"]["col"]:
			kind = "nova_hull"
	if kind == "":
		return ""
	var sig: Dictionary = VOLLEY_ECHO[kind] if VOLLEY_ECHO.has(kind) else HIT_ECHO_EXTRA[kind]
	var dy = g.get("dy")
	if not (str(g.get("color", "")).to_lower() in sig["col"]) or dy == null or absf(float(dy) - float(sig["dy"])) > 0.01:
		return ""
	return kind


static func _echo_value(text: String) -> float:
	var body := text.substr(text.find(": ") + 2) if text.contains(": ") else text
	var num := body.trim_prefix("−").trim_prefix("-").get_slice(" ", 0)
	return num.to_float() if num.is_valid_float() else -1.0


# Issue 1211: the hit that empties the shield. The rules drain one pool (R246) hit by hit, so once it is empty no later
# hit is absorbed: the last hit with shield damage is the one that broke it (the last hit when none was absorbed).
# Issue 1481 review: a generator lost mid-volley (section_down, then shield_down, then more hits) breaks the shield on
# the hit that destroyed it, not on the last hit the shield absorbed. Otherwise the usual pick stands.
static func section_break_hit(grp: Array, k: int) -> int:
	var seen := 0
	for i in grp.size():
		var g: Dictionary = grp[i]
		if g["t"] == "hit":
			seen += 1
		elif g["t"] == "section_down" and str(g.get("section")) == "mid" and seen > 0 and i + 1 < grp.size() \
				and grp[i + 1]["t"] == "shield_down" and str(grp[i + 1].get("unit")) == str(g.get("unit")):
			return seen - 1   # only the break the generator loss itself sent (Artoo at 458f09e8: a prow or engine loss is not one)
	return k


static func shield_break_hit(hits: Array) -> int:
	var k := hits.size() - 1
	for i in hits.size():
		if float(hits[i]["shield"]) > 0:
			k = i
	return k
