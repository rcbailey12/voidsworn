extends SceneTree
# Issue 4780 (ME-A event equations): an event choice reads as one equation, flush with its row's right edge.
#   1. The edge: every event, met and unmet, in six factions, at four windows and two scales. Every line of pills ends on its row's
#      inner right edge, and every row of the dialog on the same one. Its number is on the left and nothing stands to its right.
#   2. No dead hole: the parts of an equation are 8 px apart, no pill is stretched, and an arrow stands only from a cost to a gain.
#   3. Every effect has a pill: the effect keys in the table are counted by hand rules against the pills. A made choice for each effect
#      is read back from what its pill shows, and the ship it names is the ship the rules hit.
#   4. 1/N on the hit to one random ship and on the probe only, for fleets of 1, 2, 3 and 7.
#   5. SAFE stands alone, and only on a choice that does nothing.
#   6. The first four items of every row are main's, from a copy of main's function run beside the new one.
#   7. A label is never cut, takes two lines at most and never breaks a word.
#   8. Before the first battle the Hunter's pill is his diamond alone.
#   9. The way it is used: Tab through the pills, Enter, the piece of salvage to give up, the hovers and the contrast.
#  10. A hover never hides its own choice, a figure of another choice or the confirm button, on every event, by mouse and by Tab.
# Showing, hovering and picking change nothing in the run or in the profile, and from the first line to the last the engine logs no error.
# Run: godot --headless --path godot --script res://ui/campaign/test/event_equation_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const UI := preload("res://ui/campaign/campaign_ui.gd")
const Equation := preload("res://ui/campaign/event_equation.gd")
const Chip := preload("res://ui/campaign/explain_chip.gd")
const Gauge := preload("res://ui/theme/t3/t3_hull_gauge.gd")
const Keel := preload("res://ui/battle/icons/keel_icons.gd")
const Story := preload("res://story/story.gd")
const Scale := preload("res://ui/ui_scale.gd")
const WINDOWS := [Vector2i(1920, 1080), Vector2i(1280, 1024), Vector2i(1280, 720), Vector2i(1024, 768)]
const FACTIONS := ["sunward", "hullbreakers", "glasswrights", "eclipse", "chorus", "meridian"]
const ICONS := ["coins", "bio_cost", "refit", "crate", "xp_award", "repair", "cp_slot", "wings", "focus", "hunter_clock", "war_banner",
	"gate_skull", "crit", "chain", "command", "lock", "fleet_pill"]
const DARK := Color("#141920")    # a pill's face in the kit's art
const LIGHT := Color("#efe9dc")   # and what an event pays
const PAD := 18.0                 # design px from a row's edge to what it holds
const NOT_EFFECTS := ["vet", "costIf", "fightGrade", "weakenIf"]   # they change another effect's pill

var fails := 0
var passed := 0
var sections := 0
var errors := Errors.new()
var c := Campaign.new()
var ui := Twin.new()
var story := Story.new()
var rng := RandomNumberGenerator.new()
var icon_of := {}
var seen := {}      # what the sweep really met


class Errors extends Logger:
	var lines := PackedStringArray()

	func _log_error(_function: String, file: String, line: int, code: String, rationale: String, _notify: bool, type: int, _traces: Array[ScriptBacktrace]) -> void:
		if type != ERROR_TYPE_WARNING:
			lines.append("%s at %s:%d" % [rationale if rationale != "" else code, file, line])


# The real screen with no 3D map, and main's two functions beside its own (copied from 7f20653c3a, only their names changed).
class Twin extends UI:
	func _map() -> Control:
		return Control.new()

	func main_taught_chips(o) -> Array:
		var chips := main_outcome_chips(o)
		if int(C.RUN.get("stats", {}).get("battles", 0)) >= 1: return chips
		var out := []
		for chip in chips:
			if not str(chip[0]).begins_with("Hunter clock"): out.append(chip)
			elif str(chip[0]).begins_with("Hunter clock +"):
				out.append(["Draws the Hunter", BLOOD, BLOOD, "A hunter is tracking this fleet. This choice brings them closer. The map shows how close after your first battle."])
		return out
	func main_outcome_chips(o: Dictionary) -> Array:
		var out: Array = []
		var is_ch: bool = C != null and bool(C._is_chorus())
		var cur := "biomass" if is_ch else "credits"
		var r = o.get("r")
		var required_fac = o.get("need", {}).get("fac")
		if C.jt(required_fac) and not C.needMet({"fac": required_fac}): return out
		if r is String and r == "derelictProbe":
			out.append(["60%: Refit +40 " + cur, VERD, VERD, "A successful probe puts a random refit in the hold."])
			out.append(["40%: 1 bio-ship loses up to 25% carapace" if is_ch else "40%: 1 ship loses up to 25% hull", BLOOD, BLOOD, "The ship covering the retreat is chosen at random."])
			out.append(["40%: +20 " + cur, VERD, VERD, "You still recover this amount if a ship takes damage."])
			return out
		if r is Dictionary:
			var eff_cost: float = C.eventOptCost(o)
			var has_ship: bool = C.jt(r.get("ship")) and C.HULLS.has(r["ship"])
			var ship_tp: String = str(C.equivHull(r["ship"], C.RUN.get("fac"))) if (has_ship and C.RUN != null) else (str(r["ship"]) if has_ship else "")
			var ship_fits: bool = (not has_ship) or _ship_fits_cap(ship_tp, false)
			var ship_refunds_cost: bool = has_ship and (not ship_fits) and eff_cost > 0.0
			var funds := "You have %s %s before this choice." % [C.numstr(C.hullFunds()), cur]
			if eff_cost > 0.0 and not ship_refunds_cost:
				out.append(["-" + C.numstr(eff_cost) + " " + cur, EMBER, EMBER, funds])
			if C.jt(r.get("payMod")): out.append(["-1 Hold refit", EMBER, EMBER, "The first refit in your hold is used up."])
			if C.jt(r.get("payRelic")): out.append(["Give up salvage", EMBER, EMBER, "You lose the fleet bonus from the salvage you trade."])
			if C.jt(r.get("loseMod")):
				var trade: Dictionary = C.refitTradePreview(eff_cost, o)
				if not trade["chip"].is_empty():
					out.append([trade["chip"], EMBER, EMBER, trade["detail"]])
			if C.jt(r.get("payXp")): out.append(["Flagship loses up to " + C.numstr(r["payXp"]) + " XP", BLOOD, BLOOD, "The flagship keeps its current rank."])
			if C.jt(r.get("cred")): out.append(["+" + C.numstr(r["cred"]) + " " + cur, VERD, VERD, funds])
			if C.jt(r.get("xp")): out.append(["+" + C.numstr(r["xp"]) + (" XP bio-fleet" if is_ch else " XP fleet"), VERD, VERD, "Every ship gains experience toward its next rank."])
			if C.jt(r.get("xpLow")): out.append(["+" + C.numstr(r["xpLow"]) + " XP lowest", VERD, VERD, "The ship with the least experience gets the whole award."])
			if C.jt(r.get("xpTop")): out.append(["+" + C.numstr(r["xpTop"]) + " XP senior", VERD, VERD, "The ship with the most experience gets the whole award."])
			if C.jt(r.get("healAll")):
				var h_lbl: String = ("Full regrowth" if is_ch else "Full repair") if float(r["healAll"]) >= 1.0 else ("+" + str(C.pct(r["healAll"])) + (" regrowth" if is_ch else " repair"))
				out.append([h_lbl, VERD, VERD, "Each damaged ship recovers up to its own maximum."])
			if C.jt(r.get("repairOne")): out.append(["Full regrowth (1)" if is_ch else "Full repair (1)", VERD, VERD, "The most damaged ship gets priority. A separate upgrade goes first."])
			if C.jt(r.get("upgradeOne")):
				if _upgrade_one_gains_mk():
					out.append(["Mk upgrade + regrowth" if is_ch else "Mk upgrade + repair", VERD, VERD, "The ship with the lowest fraction of health gains a Mark and recovers fully."])
				else:
					out.append(["Full regrowth (Mk III)" if is_ch else "Full repair (Mk III)", VERD, VERD, "The most damaged ship is already at the highest Mark."])
			if C.jt(r.get("gamble")): out.append(["50% +30% " + ("regrowth" if is_ch else "repair"), EMBER, EMBER, "If the gamble fails, no ship recovers damage."])
			if C.jt(r.get("mod")): out.append(["+1 Refit", VERD, VERD, "A random refit goes into the hold. Fit it later from Fleet and refits."])
			if C.jt(r.get("modId")) and C.MODULES.has(r["modId"]): out.append(["Refit: " + T3.title_case(C.modName(r["modId"])), VERD, VERD, str(C.MODULES[r["modId"]]["d"])])
			if C.jt(r.get("relic")):
				if _has_available_relic():
					out.append(["Vault salvage", VERD, VERD, "You gain a random piece of salvage for the rest of this run."])
				else:
					out.append(["+80 " + cur, VERD, VERD, "No eligible salvage remains. You receive payment instead."])
			if has_ship:
				if ship_fits:
					var ship_lbl: String = ("+1 Veteran bio-ship" if is_ch else "+1 Veteran ship") if C.jt(r.get("vet")) else ("+1 Bio-ship" if is_ch else "+1 Ship")
					if eff_cost > 0.0 and C.HULLS.has(ship_tp): ship_lbl += ": " + str(C.HULLS[ship_tp]["n"])
					out.append([ship_lbl, VERD, VERD, str(C.HULLS[ship_tp]["n"]) + " joins your fleet immediately."])
				else:
					out.append(["No command points", EMBER, EMBER, "This ship would exceed your fleet's command limit."])
					if ship_refunds_cost:
						out.append([C.numstr(eff_cost) + " " + cur + " returned", UiF2.STEEL_LIGHT, BONE, "You keep the payment because the ship cannot join your fleet."])
			if C.jt(r.get("shipRaw")) and C.HULLS.has(r["shipRaw"]):
				if _ship_fits_cap(str(r["shipRaw"]), true):
					var raw_lbl: String = ("+1 Veteran bio-ship" if is_ch else "+1 Veteran ship") if C.jt(r.get("vet")) else ("+1 Bio-ship" if is_ch else "+1 Ship")
					out.append([raw_lbl, VERD, VERD, str(C.HULLS[r["shipRaw"]]["n"]) + " joins your fleet immediately."])
				else:
					out.append(["No command points", EMBER, EMBER, "This ship would exceed your fleet's command limit."])
					out.append(["+40 " + cur, VERD, VERD, "You receive payment in place of the ship."])
			if C.jt(r.get("wingPerk")) and C.wingPerkTarget() != null: out.append(["Wing veteran perk", VERD, VERD, str(C.wingPerkTarget()["name"]) + " gains a perk for its wings."])
			if C.jt(r.get("hunterIntel")) and C.hunterUnrevealed() != null: out.append(["Hunter weakness", VERD, VERD, "Reveal a weakness you can exploit when you fight the Hunter."])
			if C.jt(r.get("hunterClock")):
				var projected: Dictionary = C.hunterClockProjection(r["hunterClock"])
				var clk := float(projected["delta"])
				var clock := "After this choice the Hunter clock reads %s of %s." % [C.numstr(projected["value"]), C.numstr(C.HUNTER_CLOCK)]
				if clk > 0.0: out.append(["Hunter clock +" + C.numstr(clk), BLOOD, BLOOD, clock])
				elif clk < 0.0: out.append(["Hunter clock " + C.numstr(clk), VERD, VERD, clock])
				else: out.append(["Hunter clock unchanged", UiF2.STEEL_LIGHT, BONE, clock])
				if projected["strike"]: out.append(["Hunter strike", BLOOD, BLOOD, "The Hunter will intercept your fleet."])
			if C.jt(r.get("dmgFlag")): out.append(["Flagship loses up to " + C.pct(r["dmgFlag"]), BLOOD, BLOOD, "Damage comes from maximum health and cannot destroy the flagship."])
			if C.jt(r.get("dmgOne")): out.append([("1 bio-ship loses up to " if is_ch else "1 ship loses up to ") + C.pct(r["dmgOne"]), BLOOD, BLOOD, "A random ship takes damage but cannot be destroyed by this choice."])
			if C.jt(r.get("dmgBig")): out.append([("Heaviest bio-ship loses up to " if is_ch else "Heaviest loses up to ") + C.pct(r["dmgBig"]), BLOOD, BLOOD, "The ship that uses the most command points takes the damage."])
			if C.jt(r.get("dmgAll")): out.append([("Each bio-ship loses up to " if is_ch else "Each ship loses up to ") + C.pct(r["dmgAll"]) + (" carapace" if is_ch else " hull"), BLOOD, BLOOD, "Each ship takes damage based on its own maximum health. All survive."])
			if C.jt(r.get("ambush")): out.append(["Next ordinary patrol: elite ambush", BLOOD, BLOOD, "The next ordinary patrol becomes an elite fight."])
			if C.jt(r.get("fight")):
				if str(r.get("fightGrade", "")) == "boss":
					out.append(["Boss-grade battle", BLOOD, BLOOD, "This choice starts a fight against a fleet as strong as a sector boss."])
					if C.eventFightWeakened(r): out.append(["Guard weakened", VERD, VERD, "Your earlier choice reduces the strength of the defending fleet."])
				else:
					out.append(["Elite battle", BLOOD, BLOOD, "This choice starts a fight against a veteran fleet."])
				if C.jt(r.get("winCred")): out.append(["Win: salvage +" + C.numstr(r["winCred"]) + " " + cur, VERD, VERD, "You receive this payment only if you win the fight."])
				if C.jt(r.get("winMod")): out.append(["Win: salvage + refit", VERD, VERD, "You receive the refit only if you win the fight."])
				if r.get("winQueue") is Dictionary:
					var wstops := maxi(1, int(r["winQueue"].get("afterStops", 1)))
					out.append(["Win follow-up: %d %s" % [wstops, "stop" if wstops == 1 else "stops"], BLUE, BLUE, "Winning this fight unlocks another encounter along your route."])
			if r.get("queue") is Dictionary:
				var qstops := maxi(1, int(r["queue"].get("afterStops", 1)))
				var qstate = r["queue"].get("state")
				if r["queue"].get("evId") == "chain_factor_2":
					var due: String = C.numstr(C.factorRepayment(qstate)) + " " + cur
					out.append([("Shed " if is_ch else "Repay ") + due + " in %d stops" % qstops, EMBER, EMBER, "Keep enough funds in reserve for the return visit."])
				else:
					out.append(["Follow-up: %d %s" % [qstops, "stop" if qstops == 1 else "stops"], BLUE, BLUE, "This choice sets up a later encounter along your route."])
				if qstate is Dictionary and qstate.has("silenced"):
					out.append(["Vault guard weakened", VERD, VERD, "The vault will be easier to attack when you return."] if bool(qstate["silenced"]) else ["Vault guard alert", BLOOD, BLOOD, "The vault will be ready for your return."])
			if C.jt(r.get("power")): out.append(["Flagship +25% dmg", VERD, VERD, "Only the flagship's weapons gain damage for the next battle."])
			if C.jt(r.get("dmgPctUp")): out.append(["Fleet +10% dmg", VERD, VERD, "The bonus applies to the next battle only."])
			if C.jt(r.get("dmgPctDown")): out.append(["Fleet -10% dmg", BLOOD, BLOOD, "The penalty lasts for the next battle only."])
			if C.jt(r.get("syncDown")): out.append(["Sync off rd 1", BLOOD, BLOOD, "Synchronized fire returns in round two of the next battle."])
			if C.jt(r.get("core")): out.append(["Free protocol offer", VERD, VERD, "Choose one protocol without paying for it."])
		var fl = o.get("fl")
		if (fl is Dictionary and C.jt(fl.get("ch_hunger"))) or str(o.get("flag", "")) == "ch_hunger":
			out.append(["Silences Memory", BLOOD, BLOOD, "This choice changes how the Chorus remembers this encounter."])
		if out.is_empty() and r is Dictionary:
			if C.jt(r.get("hunterIntel")) and C.hunterUnrevealed() == null:
				out.append(["No new intel", UiF2.STEEL_LIGHT, BONE2, C.INTEL_EXHAUSTED])
			elif C.jt(r.get("wingPerk")) and C.wingPerkTarget() == null:
				out.append(["No eligible carrier", UiF2.STEEL_LIGHT, BONE2, "You need a carrier that can still gain a wing perk."])
			elif r.is_empty():
				out.append(["No immediate cost or gain", UiF2.STEEL_LIGHT, BONE2, "You move on without changing your fleet or funds now."])
		return out



func check(ok: bool, what: String) -> void:
	if ok:
		passed += 1
		return
	fails += 1
	if fails <= 40: print("FAIL: " + what)


func settle(n := 3) -> void:
	for i in n: await process_frame


func _initialize() -> void:
	GUARD.arm(self, "event_equation_check", 280.0)   # about 800 real dialogs
	OS.add_logger(errors)
	_run.call_deferred()


func _run() -> void:
	var error := c.load_tables()
	check(error == "", "the tables load: " + error)
	c.persist_on = false
	c.fixed_clock = true
	c.teaching_tips = false
	c.arcs_on = true
	root.content_scale_size = Vector2i.ZERO
	root.add_child(ui)
	ui.use_3d_map = false
	ui.bind(c)
	ui.teaching.disabled = true
	story.C = c
	story.career.persist = false
	root.add_child(story)
	rng.seed = 4780
	for id: String in ICONS: icon_of[Keel.glyph(id, true)] = id
	check(icon_of.size() == ICONS.size() and Keel.has_glyph("coins"), "each icon has a picture of its own")
	check(c.EVENTS.size() == 49 and c.EVENTS.reduce(func(n: int, ev: Dictionary) -> int: return n + ev["o"].size(), 0) == 147, "49 events and 147 choices")
	_view(0, 1.0)
	_same_words()
	_every_effect()
	await _made_choices()
	await _real_targets()
	await _one_of_n()
	await _safe()
	await _before_the_first_battle()
	await _by_hand()
	await _tips()
	await _sweep()
	ui.queue_free()
	story.queue_free()
	await settle()
	Scale.set_player(1.0)
	preload("res://render/static_caches.gd").clear_all()
	check(sections == 10, "all 10 sections ran to their end (%d)" % sections)
	check(errors.lines.is_empty(), "no engine error: " + "; ".join(errors.lines.slice(0, 4)))
	print("event_equation_check: %s, %d checks, %d failed" % ["PASS" if fails == 0 else "FAIL", passed + fails, fails])
	quit(1 if fails else 0)


# ---------- the fleet, the choice and what its row shows ----------

func _view(window: int, scale: float) -> void:
	root.size = WINDOWS[window]
	Scale.set_player(scale)
	ui._rescale()


# A run that can pay for and choose everything ("rich"), or nothing. Its first ship is a cruiser and the flagship.
func _start(fac: String, rich := true, ships := 0) -> void:
	c.META = c.defaultMeta()
	var admiral: String = c.ADMIRALS.keys().filter(func(id: String) -> bool: return c.ADMIRALS[id].get("fac") == fac)[0]
	c.META["admirals"][admiral] = true
	c.seed_rng(4780)
	c.newRun(admiral, fac)
	var own := func(cls: String) -> String: return c.HULLS.keys().filter(func(id: String) -> bool: return c.HULLS[id].get("fac") == fac and c.HULLS[id].get("cls") == cls)[0]
	var hulls := [own.call("Cruiser"), own.call("Destroyer"), own.call("Frigate")]
	if rich:
		hulls = c.HULLS.keys().filter(func(id: String) -> bool: return c.HULLS[id].get("fac") == fac and float(c.HULLS[id].get("cp", 0)) in [1.0, 2.0, 3.0, 4.0, 5.0])
		hulls.sort_custom(func(a: String, b: String) -> bool: return int(c.HULLS[a]["cls"] == "Cruiser") > int(c.HULLS[b]["cls"] == "Cruiser"))
	while ships > 0 and hulls.size() < ships: hulls.append(hulls[-1])
	if ships > 0: hulls.resize(ships)
	c.RUN["fleet"] = hulls.map(func(id: String) -> Dictionary: return c.newShip(id, rich))
	c.RUN["flagUid"] = c.RUN["fleet"][0]["uid"]
	c.RUN["cpCap"] = c.fleetCP() + (20.0 if rich else 0.0)
	c.RUN[c.hullKey()] = 500.0 if rich else 0.0
	c.RUN["relics"] = c.RELICS.keys().slice(0, 2) if rich else []
	c.RUN["inventory"] = c.MODULES.keys().slice(0, 2) if rich else []
	c.RUN["stats"]["battles"] = 1.0
	c.RUN["hunterClock"] = 1.0
	c.ensureHunter()["met"] = 99.0   # he will not strike, unless a case says so
	if rich:
		c.RUN["flags"]["defector"] = "enlist"
		for ship: Dictionary in c.RUN["fleet"]: ship["cap"]["rank"] = 3.0


# Every choice this faction can be shown: the table's, its own wording of it and the story's three beats.
func _events() -> Array:
	var out: Array = c.EVENTS.map(func(ev: Dictionary) -> Dictionary: return c._event_for_faction(ev))
	var run: Dictionary = c.RUN
	c.RUN = run.duplicate(true)   # the last beat is told in Sector 3 only, and the game sends another Hunter there. So it is read from a copy.
	for beat: int in [1, 2, 3]:
		if beat == 3: c.RUN["sector"] = 3.0
		out.append(story.arc_beat(beat))
		check(out[-1].get("o", []).size() > 1, "%s: story beat %d has its choices" % [run["fac"], beat])
	c.RUN = run
	return out


func _choices() -> Array:
	return _events().reduce(func(all: Array, ev: Dictionary) -> Array: return all + ev["o"], [])


func _made(r, more := {}) -> Dictionary:
	return {"id": "made", "t": "Made", "b": "A made event.", "o": [{"l": "Take it", "r": r, "s": "What it says."}.merged(more, true)]}


# One dialog with a choice for each of these effects.
func _made_all(effects: Array) -> Dictionary:
	return _made({}, {}).merged({"o": effects.map(func(r) -> Dictionary: return _made(r)["o"][0])}, true)


# What a pill draws, left to right: a mark's name, a hull, or the text of a label.
func _parts(pill: Control) -> Array:
	return pill.get_child(0).get_children().map(func(part: Control) -> String:
		if part is Equation.Mark: return part.kind
		if part is Gauge: return "hull"
		if part is TextureRect: return icon_of.get(part.texture, "unknown icon")
		return part.text)


func _light(pill: Control) -> bool:
	return pill.draw.get_connections().any(func(link: Dictionary) -> bool: return link["callable"].get_method() == "_ivory")


func _rows() -> Array:
	return ui.modal_box.find_children("*", "PanelContainer", true, false).filter(func(item: Node) -> bool: return item.get_meta("press_act", "") == "eventChoice")


func _pills(row: Node) -> Array:
	return row.find_children("*", "PanelContainer", true, false).filter(func(item: Node) -> bool: return item.has_meta("tactical_chip"))
func _wins(row: Node) -> Array:
	return row.find_children("*", "PanelContainer", true, false).filter(func(item: Node) -> bool: return item.has_meta("event_win"))


func _word(row: Node, role: String) -> Label:
	var found := row.find_children("*", "Label", true, false).filter(func(item: Node) -> bool: return item.get_meta("text_role", "") == role)
	return found[0] if not found.is_empty() else null


# [does it pay, what it draws] for each pill of a row, as shown.
func _read(row: Node) -> Array:
	return _pills(row).map(func(pill: Control) -> Array: return [_light(pill), _parts(pill)])


func _shown(ev: Dictionary) -> Array:
	c.show_event(ev)
	await settle()
	return _read(_rows()[0])


# ---------- 6: the words are main's ----------

func _same_words() -> void:
	var rows := 0
	for fac: String in FACTIONS:
		for state: String in ["rich", "poor", "full", "far", "strike", "dead", "known", "new", "no salvage", "top"]:
			_start(fac, state not in ["poor", "full"])
			if state == "full": c.RUN[c.hullKey()] = 500.0
			if state == "far": c.RUN["hunterClock"] = 0.0
			if state == "strike": c.RUN["hunterClock"] = 3.0; c.ensureHunter()["met"] = 0.0; c.RUN["sector"] = 2.0
			if state == "dead": c.ensureHunter()["dead"] = 1.0
			if state == "known": c.ensureHunter()["revealed"] = c.ensureHunter()["weak"].duplicate()
			if state == "new": c.RUN["stats"]["battles"] = 0.0
			if state == "no salvage": c.RUN["relics"] = c.RELICS.keys()
			if state == "top":
				for ship: Dictionary in c.RUN["fleet"]: ship["mk"] = 3.0
			var before := [JSON.stringify(c.RUN), JSON.stringify(c.META)]
			for o: Dictionary in _choices() + [{"r": {}}, {"r": {"core": 1}}, {"r": {"dmgFlag": 0.1}}, {"r": {"hunterClock": 0.5}}]:
				var now: Array = ui._taught_chips(o)
				var main: Array = ui.main_taught_chips(o)
				rows += now.size()
				check(now.map(func(chip: Array) -> Array: return chip.slice(0, 4)) == main, "%s %s: the words of '%s' are main's: %s against %s" % [fac, state, o.get("l", o), now, main])
				check(now.all(func(chip: Array) -> bool: return chip.size() == 5 and chip[4].get("side") in ["cost", "gain", "then", "flat"]), "%s %s: each row of '%s' has its field" % [fac, state, o.get("l", o)])
			check(before == [JSON.stringify(c.RUN), JSON.stringify(c.META)], "%s %s: reading a choice changes nothing" % [fac, state])
	check(rows > 6 * 10 * 147, "the words were read (%d rows)" % rows)
	sections += 1


# ---------- 3: every effect ----------

# How many pills a table choice must have, counted from its effect keys by hand rules. The run is rich and his clock stands at 1.
func _pills_due(o: Dictionary) -> int:
	var r = o.get("r")
	var due := 0
	if (o.get("fl") is Dictionary and c.jt(o["fl"].get("ch_hunger"))) or str(o.get("flag", "")) == "ch_hunger": due += 1
	if r is String: return due + 3   # the probe: one for its 60%, and two for its 40%
	for key: String in (r if r is Dictionary else {}):
		if key in NOT_EFFECTS or not c.jt(r[key]): continue
		due += 1
		if key == "queue" and r["queue"].get("state") is Dictionary and r["queue"]["state"].has("silenced"): due += 1   # and how it leaves the guard
		if key == "fight" and r.has("fightGrade") and c.eventFightWeakened(r): due += 1
	return maxi(1, due)   # a choice that does nothing says SAFE


func _every_effect() -> void:
	var kinds := {}
	for fac: String in FACTIONS:
		_start(fac)
		for o: Dictionary in _choices():
			var need = o.get("need", {}).get("fac")
			if c.jt(need) and not c.needMet({"fac": need}): continue   # another faction's choice says only who it is for
			var fields: Array = ui._taught_chips(o).map(func(chip: Array) -> Dictionary: return chip[4]).filter(func(field: Dictionary) -> bool: return field.size() > 1)
			check(fields.size() == _pills_due(o), "%s '%s' has %d pills for %s, not %d" % [fac, o.get("l"), fields.size(), o.get("r"), _pills_due(o)])
			if o.get("r") is Dictionary: kinds.merge(o["r"])
	check(kinds.size() >= 30, "the table's effects were met (%d)" % kinds.size())
	sections += 1


# One effect at a time, read back from the picture. What it must show is written here by hand from the issue's table.
func _made_choices() -> void:
	_start("sunward", true, 3)
	var used: float = c.fleetCP()
	var cases := [
		[{"cost": 120}, [[false, ["coins", "-120"]]]],
		[{"payMod": 1}, [[false, ["refit", "-1"]]]],
		[{"payRelic": 1}, [[false, ["crate", "-1"]]]],
		[{"payXp": 10}, [[false, ["xp_award", "flag", "-10"]]]],
		[{"cred": 40}, [[true, ["coins", "+40"]]]],
		[{"xp": 15}, [[true, ["xp_award", "fleet_pill", "x3", "+15"]]]],
		[{"xpLow": 20}, [[true, ["xp_award", "low", "hull", "+20"]]]],
		[{"xpTop": 25}, [[true, ["xp_award", "top", "hull", "+25"]]]],
		[{"healAll": 0.15}, [[true, ["repair", "15%"]]]],
		[{"healAll": 1}, [[true, ["repair", "100%"]]]],
		[{"repairOne": 1}, [[true, ["hull", "repair", "100%"]]]],
		[{"upgradeOne": 1}, [[true, ["hull", "repair", "100%", "+1 Mk"]]]],
		[{"gamble": true}, [[true, ["disc", "50%", "sep", "fleet_pill", "x3", "repair", "30%"]]]],
		[{"mod": 1}, [[true, ["refit", "+1"]]]],
		[{"modId": c.MODULES.keys()[0]}, [[true, ["refit", "+1"]]]],
		[{"relic": 1}, [[true, ["crate", "+1"]]]],
		[{"ship": "harrow", "cost": 80, "vet": 1}, [[false, ["coins", "-80"]], [true, ["hull", "+1", "Veteran"]]]],
		[{"shipRaw": "c_raider"}, [[true, ["hull", "+1"]]]],
		[{"hunterIntel": 1}, [[true, ["focus", "+1"]]]],
		[{"hunterClock": -1}, [[true, ["hunter", "-1", "pips"]]]],
		[{"dmgFlag": 0.15}, [[false, ["hull", "flag", "-15%"]]]],
		[{"dmgOne": 0.15}, [[false, ["hull", "bracket", "1/3", "-15%"]]]],
		[{"dmgBig": 0.1}, [[false, ["hull", "-10%"]]]],
		[{"dmgAll": 0.1}, [[false, ["hull", "x3", "-10%"]]]],
		[{"ambush": 1}, [[false, ["war_banner", "Later"]]]],
		[{"fight": "eclipse"}, [[false, ["war_banner", "Elite"]]]],
		[{"fight": "eclipse", "fightGrade": "boss", "winCred": 90, "winMod": 1}, [[false, ["gate_skull", "Boss"]], [true, ["coins", "+90"]], [true, ["refit", "+1"]]]],
		[{"fight": "eclipse", "winQueue": {"evId": "x", "afterStops": 1}}, [[false, ["war_banner", "Elite"]], [true, ["next"]]]],
		[{"queue": {"evId": "chain_factor_2", "afterStops": 3, "state": {}}, "cred": 60}, [[false, ["coins", "-%s" % c.numstr(c.factorRepayment({})), "in 3"]], [true, ["coins", "+60"]]]],
		[{"queue": {"evId": "x", "afterStops": 2}}, [[true, ["next"]]]],
		[{"queue": {"evId": "x", "afterStops": 2, "state": {"silenced": true}}}, [[true, ["next"]], [true, ["gate_skull", "Weaker"]]]],
		[{"queue": {"evId": "x", "afterStops": 2, "state": {"silenced": false}}}, [[false, ["gate_skull", "Alert"]], [true, ["next"]]]],
		[{"power": 1}, [[true, ["crit", "flag", "+25%"]]]],
		[{"dmgPctUp": 1}, [[true, ["crit", "+10%"]]]],
		[{"dmgPctDown": 1}, [[false, ["crit", "-10%"]]]],
		[{"syncDown": 1}, [[false, ["chain"]]]],
		[{"core": 1}, [[true, ["command", "+1"]]]],
		["derelictProbe", [[true, ["disc", "60%", "sep", "refit", "+1", "coins", "+40"]], [false, ["disc", "40%", "sep", "hull", "bracket", "1/3", "-25%"]], [true, ["coins", "+20"]]]],
		[{}, [[false, ["SAFE"]]]],
	]
	for from in range(0, cases.size(), 8):
		var some := cases.slice(from, from + 8)
		await _shown(_made_all(some.map(func(case: Array): return case[0])))
		var rows := _rows()
		for i in some.size(): check(_read(rows[i]) == some[i][1], "%s shows %s, not %s" % [some[i][0], some[i][1], _read(rows[i])])
	# A Crusade Hunter's clock goes up by half as much again and an Eclipse one's by half. What it reads after is on his pill.
	for case: Array in [["sunward", 2, "+3", [1.0, 4.0, 4.0]], ["sunward", 1, "+1.5", [1.0, 2.5, 4.0]], ["eclipse", 1, "+0.5", [1.0, 1.5, 4.0]], ["chorus", 2, "+2", [1.0, 3.0, 4.0]], ["chorus", -2, "-1", [1.0, 0.0, 4.0]]]:
		c.ensureHunter()["fac"] = case[0]
		var got: Array = await _shown(_made({"hunterClock": case[1]}))
		check(got == [[case[1] < 0, ["hunter", case[2], "pips"]]], "a %s Hunter's clock by %d: %s" % [case[0], case[1], got])
		var pips: Array = ui.modal_box.find_children("*", "Control", true, false).filter(func(item: Node) -> bool: return item is Equation.Mark and item.kind == "pips")
		check(pips.size() == 1 and pips[0].pips == case[3], "a %s Hunter's clock by %d: the diamonds read %s" % [case[0], case[1], case[3]])
	_start("chorus", true, 3)
	check(await _shown(_made({"cost": 40, "cred": 65})) == [[false, ["bio_cost", "-40"]], [true, ["bio_cost", "+65"]]], "the Chorus pay and are paid in biomass")
	check(await _shown(_made({"dmgAll": 0.1}, {"fl": {"ch_hunger": 1}})) == [[false, ["hull", "x3", "-10%"]], [false, ["Silences Memory"]]], "Silences Memory is said in words")
	# Nothing changes, so there is nothing on the row, and the label's hover says why.
	c.ensureHunter()["dead"] = 1.0
	check(await _shown(_made({"hunterClock": 2})) == [], "a dead Hunter's clock has no pill")
	check(_word(_rows()[0], "choice").get_parent().accessibility_description == "What it says. After this choice the Hunter clock reads 1 of 4.", "and the label's hover says that it stands still")
	_start("sunward", true, 3)
	c.ensureHunter()["met"] = 0.0
	c.RUN["hunterClock"] = 3.0
	c.RUN["sector"] = 2.0
	check(await _shown(_made({"hunterClock": 2})) == [[false, ["hunter", "+1", "pips"]], [false, ["hunter", "hunter_clock"]]], "a full clock brings his strike")
	c.ensureHunter()["revealed"] = c.ensureHunter()["weak"].duplicate()
	check(await _shown(_made({"hunterIntel": 1})) == [[false, ["No new intel"]]], "no weakness left to learn")
	c.RUN["relics"] = c.RELICS.keys()
	check(await _shown(_made({"relic": 1})) == [[true, ["coins", "+80"]]], "no salvage left to find")
	for ship: Dictionary in c.RUN["fleet"]: ship["mk"] = 3.0
	check(await _shown(_made({"upgradeOne": 1})) == [[true, ["hull", "repair", "100%"]]], "no Mark left to gain")
	check(await _shown(_made({"wingPerk": 1})) == [[false, ["No eligible carrier"]]], "no carrier to train")
	# No room for a ship is a fact and never a gain, and what it pays instead has no arrow.
	c.RUN["relics"] = []   # one of them adds a command point
	c.RUN["cpCap"] = used
	var full := [false, ["cp_slot", "%s/%s" % [c.numstr(c.fleetCP()), c.numstr(c.commandCap())]]]
	check(c.commandCap() - c.fleetCP() < 1.0 and await _shown(_made({"shipRaw": "c_raider"})) == [full, [true, ["coins", "+40"]]], "no room for a ship is not a gain")
	check(await _shown(_made({"ship": "harrow", "cost": 80})) == [full, [true, ["coins", "80", "Returned"]]], "the price of a ship with no room comes back")
	check(ui.modal_box.find_children("*", "Control", true, false).all(func(item: Node) -> bool: return not item.has_meta("glyph")), "and nothing was paid, so there is no arrow")
	# The price is the one the rules take, half of it after the small loan, and a fitted refit goes with its name on the row.
	_start("sunward", true, 3)
	c.RUN["flags"]["chain_factor_1"] = "small"
	var loan: Dictionary = c.EVENTS.filter(func(ev: Dictionary) -> bool: return ev["id"] == "chain_factor_2")[0]
	check((await _shown(loan))[0] == [false, ["coins", "-" + c.numstr(c.eventOptCost(loan["o"][0]))]] and c.eventOptCost(loan["o"][0]) == 75.0, "the small loan costs 75")
	c.RUN["fleet"][0]["mods"] = [c.MODULES.keys()[3]]
	var trade := [[false, ["coins", "-45"]], [false, ["refit", "-1"]], [true, ["crate", "+1"]]]
	check(await _shown(_made({"cost": 45, "loseMod": 1, "relic": 1})) == trade, "a trade takes coin and a fitted refit")
	for ship: Dictionary in c.RUN["fleet"]: ship["mods"] = []
	check(await _shown(_made({"cost": 45, "loseMod": 1, "relic": 1})) == trade, "or one from the hold")
	check(_word(_rows()[0], "consequence").text.contains(c.modName(c.RUN["inventory"][0])), "and the row names the one it takes")
	c.RUN["inventory"] = []
	check(await _shown(_made({"loseMod": 1, "relic": 1})) == [[true, ["crate", "+1"]]] and _word(_rows()[0], "consequence").text == "The keeper offers the salvage for free.", "with neither, the row says that the salvage is free")
	# Issue 5125: 1-stop follow-ups draw 2 hexes (38 design px) and 2-stop follow-ups keep 3 hexes (58 design px).
	var q1_opt := {"r": {"queue": {"evId": "x", "afterStops": 1}}}
	var q2_opt := {"r": {"queue": {"evId": "x", "afterStops": 2}}}
	var wq1_opt := {"r": {"fight": "eclipse", "winQueue": {"evId": "x", "afterStops": 1}}}
	var wq2_opt := {"r": {"fight": "eclipse", "winQueue": {"evId": "x", "afterStops": 2}}}
	check(ui._taught_chips(q1_opt)[0][4].get("next") == 1 and ui._taught_chips(q2_opt)[0][4].get("next") == 2, "queue passes exact stop count in next field")
	check(ui._taught_chips(wq1_opt)[1][4].get("next") == 1 and ui._taught_chips(wq2_opt)[1][4].get("next") == 2, "winQueue passes exact stop count in next field")
	var tender_ev: Dictionary = c.EVENTS.filter(func(ev: Dictionary) -> bool: return ev["id"] == "chain_tender_1")[0]
	check(ui._taught_chips(tender_ev["o"][0])[1][4].get("next") == 2, "Ghost carrier escort passes next: 2")
	await _shown(_made_all([q1_opt["r"], q2_opt["r"], wq1_opt["r"], wq2_opt["r"]]))
	var stop_marks: Array[Equation.Mark] = []
	for row: Node in _rows():
		var found: Array = row.find_children("*", "Control", true, false).filter(func(item: Node) -> bool: return item is Equation.Mark and (item as Equation.Mark).kind == "next")
		check(found.size() == 1, "each follow-up choice renders one next mark")
		if not found.is_empty(): stop_marks.append(found[0] as Equation.Mark)
	var w38 := float(Scale.px(38.0, ui.k))
	var w58 := float(Scale.px(58.0, ui.k))
	check(stop_marks.size() == 4 and stop_marks[0].stops == 1 and stop_marks[1].stops == 2 and stop_marks[2].stops == 1 and stop_marks[3].stops == 2, "next marks store 1 and 2 stops")
	check(stop_marks.size() == 4 and stop_marks[0].custom_minimum_size.x == w38 and stop_marks[2].custom_minimum_size.x == w38, "1-stop next marks size to 38 design px")
	check(stop_marks.size() == 4 and stop_marks[1].custom_minimum_size.x == w58 and stop_marks[3].custom_minimum_size.x == w58, "2-stop next marks preserve 58 design px width")
	check(stop_marks.size() == 4 and stop_marks[0].custom_minimum_size.x < stop_marks[1].custom_minimum_size.x and stop_marks[2].custom_minimum_size.x < stop_marks[3].custom_minimum_size.x, "1-stop next mark is narrower than 2-stop")
	var bool_pill := Equation._pill(ui, ["Follow-up", Color.WHITE, Color.WHITE, "Later encounter in 2 stops.", {"side": "gain", "next": true}], false)
	var bool_found: Array = bool_pill.find_children("*", "Control", true, false).filter(func(item: Node) -> bool: return item is Equation.Mark and (item as Equation.Mark).kind == "next")
	var bool_mark: Equation.Mark = bool_found[0] as Equation.Mark if not bool_found.is_empty() else null
	check(bool_mark != null and bool_mark.stops == 2 and bool_mark.custom_minimum_size.x == w58, "bool next falls back safely to 2 stops (58 design px)")
	bool_pill.free()
	# Issue 5125: weakened boss-grade vault fight puts Weaker on cost side with good tone and one arrow; picket silenced: true stays gain.
	c.RUN["flags"]["chain_vault_2"] = "silence"
	var vault_ev: Dictionary = c.EVENTS.filter(func(ev: Dictionary) -> bool: return ev["id"] == "chain_vault_3")[0]
	var vault_opt: Dictionary = vault_ev["o"][0]
	var vault_chips: Array = ui._taught_chips(vault_opt)
	check(c.eventFightWeakened(vault_opt["r"]) and vault_chips.size() == 3, "weakened chain_vault_3 has 3 pills")
	check(vault_chips.map(func(chip: Array) -> Array: return chip.slice(0, 4)) == ui.main_taught_chips(vault_opt), "weakened chain_vault_3 keeps main's first 4 chip entries")
	check(vault_chips[1][4] == {"side": "cost", "tone": &"good", "icon": "gate_skull", "word": "Weaker"}, "Guard weakened sits on cost side with good tone")
	check(await _shown(vault_ev) == [[false, ["gate_skull", "Boss"]], [false, ["gate_skull", "Weaker"]], [true, ["refit", "+1"]]], "weakened vault fight draws [Boss, Weaker] dark and [+1 refit] light")
	var vault_row: Control = _rows()[0]
	var vault_pills: Array = _pills(vault_row)
	var weaker_pill: Control = vault_pills[1]
	check(weaker_pill.get_meta("t3_pill_tone", &"") == &"good", "Weaker pill wears good tone on dark face")
	var vault_parts: Array = vault_row.find_child("Equation", true, false).find_children("*", "Control", true, false).filter(func(item: Node) -> bool: return item is Chip or item.has_meta("glyph") or item.has_meta("event_win"))
	vault_parts.sort_custom(func(a: Control, b: Control) -> bool: return a.global_position.x < b.global_position.x)
	var vault_order: Array = vault_parts.map(func(part: Control) -> String: return "arrow" if part.has_meta("glyph") else ("event_win" if part.has_meta("event_win") else _words_of(part)))
	check(vault_order == ["Boss-grade battle", "Guard weakened", "arrow", "event_win", "Win: salvage + refit"], "weakened vault fight draws one arrow between [Boss, Weaker] and [event_win, +1 refit]: %s" % [vault_order])
	_pill_reads(weaker_pill, vault_chips[1][4], true, "weakened vault ")
	var picket_ev: Dictionary = c.EVENTS.filter(func(ev: Dictionary) -> bool: return ev["id"] == "chain_vault_2")[0]
	var picket_weaker: Array = ui._taught_chips(picket_ev["o"][0]).filter(func(chip: Array) -> bool: return chip[4].get("word", "") == "Weaker")
	check(picket_weaker.size() == 1 and picket_weaker[0][4].get("side") == "gain", "picket silenced: true keeps Weaker on gain side")
	check(await _shown(picket_ev) == [[false, ["hull", "bracket", "1/3", "-8%"]], [true, ["next"]], [true, ["gate_skull", "Weaker"]]], "picket silence keeps next and Weaker on gain side")
	var picket_row: Control = _rows()[0]
	var picket_found: Array = picket_row.find_children("*", "Control", true, false).filter(func(item: Node) -> bool: return item is Equation.Mark and (item as Equation.Mark).kind == "next")
	var picket_mark: Equation.Mark = picket_found[0] as Equation.Mark if not picket_found.is_empty() else null
	check(picket_mark != null and picket_mark.stops == 1 and picket_mark.custom_minimum_size.x == w38, "picket 1-stop follow-up draws 38 design px next mark")
	await _p6_04()
	sections += 1


func _p6_04() -> void:
	var ev_of := func(id: String) -> Dictionary: return c.EVENTS.filter(func(ev: Dictionary) -> bool: return ev["id"] == id)[0]
	var gauges := func(row: Node) -> Array: return row.find_children("*", "Control", true, false).filter(func(item: Node) -> bool: return item is Gauge)
	_start("chorus", true, 3); c.mapScreen(); c.show_event(ev_of.call("tomb")); await settle(); check(_parts(_wins(_rows()[0])[0]) == ["bio_cost", "command", "crate"], "Chorus fight bio_cost")
	_start("sunward", true, 3); c.mapScreen(); var nd: Dictionary = c.RUN["map"]["cols"][0][0]; nd["type"] = "event"; c.RUN["curNode"] = nd["id"]; nd.erase("rw"); nd.erase("relicOffer"); nd.erase("queuedEv")
	for fid: String in ["moon", "tomb", "haven", "chain_factor_2", "chain_chart_2", "chain_vault_3"]:
		var fev: Dictionary = ev_of.call(fid); var fi: int = range(fev["o"].size()).filter(func(idx: int) -> bool: return fev["o"][idx].get("r") is Dictionary and c.jt(fev["o"][idx]["r"].get("fight")))[0]
		c.show_event(fev); await settle(); var fw: Array = _wins(_rows()[fi])
		check(fw.size() == 1 and _parts(fw[0]) == ["coins", "command", "crate"], "P6-04 fight %s win strip" % fid)
		if fid == "chain_chart_2": check(_pills(_rows()[fi]).map(_parts).filter(func(p: Array) -> bool: return "+80" in p).size() == 1 and (fw[0] as Control).global_position.x < (_pills(_rows()[fi])[1] as Control).global_position.x, "chart +80 after passive win")
	var v_ev: Dictionary = ev_of.call("chain_vault_3"); c.RUN["flags"]["chain_vault_2"] = "silence"; nd["rw"] = {"k": "repair"}; nd["relicOffer"] = ["lattice"]; nd["queuedEv"] = {"evId": "chain_vault_3", "state": {"silenced": false}}
	c.show_event(v_ev); await settle(); check(not c.eventFightWeakened(v_ev["o"][0]["r"]) and _parts(_wins(_rows()[0])[0]) == ["coins", "command", "crate"], "silenced:false priority + queued ignores node.rw")
	c.RUN["relics"] = c.RELICS.keys().filter(func(id: String) -> bool: return id != "lattice"); c.RUN["fleet"] = [c.newShip("b_razor_s")]; c.RUN["flagUid"] = c.RUN["fleet"][0]["uid"]
	c.show_event(v_ev); await settle(); check(c.relicPool().is_empty() and _parts(_wins(_rows()[0])[0]) == ["coins", "command"], "queued ignores stored offer on empty pool"); nd.erase("queuedEv")
	for pair: Array in [["boon", ["coins", "command", "crate"]], ["mod", ["coins", "refit", "crate"]], ["repair", ["coins", "repair", "crate"]], ["cred", ["coins", "crate"]], ["bogus", ["coins", "crate"]]]:
		nd["rw"] = {"k": pair[0]}; c.show_event(ev_of.call("tomb")); await settle(); check(_parts(_wins(_rows()[0])[0]) == pair[1], "node.rw %s + stored offer" % pair[0])
	nd.erase("relicOffer"); nd.erase("rw"); c.show_event(ev_of.call("tomb")); await settle(); check(_parts(_wins(_rows()[0])[0]) == ["coins", "command"], "empty pool omits crate")
	c.show_event({"id": "a_f", "arc": true, "t": "A", "b": "A.", "o": [{"l": "Engage", "r": {"fight": "eclipse"}, "s": "A."}]}); await settle(); check(_wins(_rows()[0]).is_empty(), "arc omits win strip")
	c.show_event(_made_all([{"ambush": 1}, {"fight": "eclipse", "cost": 9999}])); await settle(); check(_wins(_rows()[0]).is_empty() and _wins(_rows()[1]).size() == 1 and not _light(_wins(_rows()[1])[0]), "ambush empty + disabled fight dark win"); _pill_reads(_wins(_rows()[1])[0], {"side": "then"}, false, "off win ")
	_start("sunward", true, 3); c.mapScreen(); var snap := [JSON.stringify(c.RUN), JSON.stringify(c.META), c.rng.rng_s]
	for _rep in 2: c.show_event(v_ev); await settle()
	for ch: Control in _chips(_rows()[0]): ch._set_hover(true); await settle(1); ch._set_hover(false)
	check(snap == [JSON.stringify(c.RUN), JSON.stringify(c.META), c.rng.rng_s] and c.cur_event == v_ev, "open/hover immutable"); var r1: float = c.rnd(); _start("sunward", true, 3); c.mapScreen(); check(r1 == c.rnd(), "same seed RNG")
	for n: int in [1, 2, 3, 7]:
		_start("sunward", false, n)
		for idx in n: c.RUN["fleet"][idx]["cap"]["xp"] = float([20, 40, 20, 40][idx % 4])
		await _shown(_made_all([{"xp": 25}, {"xpLow": 10}, {"xpTop": 15}])); var rws := _rows()
		check(_read(rws[0]) == [[true, ["xp_award", "fleet_pill", "x%d" % n, "+25"]]] and _read(rws[1]) == [[true, ["xp_award", "low", "hull", "+10"] if n > 1 else ["xp_award", "hull", "+10"]]] and _read(rws[2]) == [[true, ["xp_award", "top", "hull", "+15"] if n > 1 else ["xp_award", "hull", "+15"]]], "XP n=%d" % n)
		for ik: Array in [[1, "xpLow"], [2, "xpTop"]]:
			var sv: Dictionary = c.RUN.duplicate(true); var bx: Array = c.RUN["fleet"].map(func(sh: Dictionary) -> float: return float(sh["cap"]["xp"])); c.applyOutcome({ik[1]: 10})
			var gi: int = range(n).filter(func(j: int) -> bool: return float(c.RUN["fleet"][j]["cap"]["xp"]) > bx[j])[0]; check((gauges.call(rws[ik[0]])[0] as Gauge).spec["code"] == Equation.code(c, str(c.RUN["fleet"][gi]["tpl"])), "%s n=%d clone match" % [ik[1], n]); c.RUN = sv
	c.RUN["fleet"] = [c.newShip("penitent"), c.newShip("penitent"), c.newShip("penitent")]; c.RUN["flagUid"] = c.RUN["fleet"][0]["uid"]; c.RUN["relics"] = ["logbook"]
	var px0: float = float(c.RUN["fleet"][0]["cap"]["xp"]); var svl: Dictionary = c.RUN.duplicate(true); check(await _shown(_made({"xp": 25})) == [[true, ["xp_award", "fleet_pill", "x3", "+25"]]], "Log base XP + dup hulls"); c.applyOutcome({"xp": 25}); check(float(c.RUN["fleet"][0]["cap"]["xp"]) == px0 + 33.0, "Log +33"); c.RUN = svl
	_start("sunward", false, 3); var fl3: Array = c.RUN["fleet"]
	for idx in 3: fl3[idx]["hp"] = c.jsround(float(c.derive(fl3[idx])["maxHp"]) * [0.9, 0.5, 0.7][idx])
	await _shown(_made_all([{"upgradeOne": 1, "repairOne": 1}, {"dmgOne": 0.1, "repairOne": 1}, {"healAll": 0.3}, {"queue": {"evId": "x", "afterStops": 3}}]))
	var ug: Array = gauges.call(_rows()[0]); var m3: Equation.Mark = _rows()[3].find_children("*", "Control", true, false).filter(func(item: Node) -> bool: return item is Equation.Mark and (item as Equation.Mark).kind == "next")[0] as Equation.Mark
	check(ug.size() == 2 and (ug[0] as Gauge).spec["code"] == Equation.code(c, str(fl3[2]["tpl"])) and (ug[1] as Gauge).spec["code"] == Equation.code(c, str(fl3[1]["tpl"])) and _read(_rows()[1])[1] == [true, ["repair", "x1", "100%"]] and _read(_rows()[2]) == [[true, ["repair", "30%"]]] and m3.stops == 3 and m3.custom_minimum_size.x == float(Scale.px(78.0, ui.k)), "upgrade+repair + mixed x1 + healAll + 3-stop")
	_start("sunward", false, 1); await _shown(_made({"upgradeOne": 1, "repairOne": 1})); var ug1: Array = gauges.call(_rows()[0]); check(ug1.size() == 2 and (ug1[0] as Gauge).spec["code"] == (ug1[1] as Gauge).spec["code"], "solo upgrade+repair")
	_start("sunward", false, 3); c.show_event(ev_of.call("shrine")); await settle(); check(_read(_rows()[1]) == [[true, ["disc", "50%", "sep", "fleet_pill", "x3", "repair", "30%"]]], "shrine gamble x3 undamaged"); var sw := false; var sl := false
	for sd in range(1, 30):
		var svg: Dictionary = c.RUN.duplicate(true); c.seed_rng(sd)
		for idx in 3: c.RUN["fleet"][idx]["hp"] = c.jsround(float(c.derive(c.RUN["fleet"][idx])["maxHp"]) * [0.5, 0.9, 1.0][idx])
		var pg: Array = c.RUN["fleet"].map(func(sh: Dictionary) -> float: return float(sh["hp"])); c.applyOutcome({"gamble": true}); var qg: Array = c.RUN["fleet"].map(func(sh: Dictionary) -> float: return float(sh["hp"]))
		if qg == pg: sl = true
		elif qg[0] > pg[0] and qg[1] == float(c.derive(c.RUN["fleet"][1])["maxHp"]) and qg[2] == pg[2]: sw = true
		c.RUN = svg
	var tight := MarginContainer.new(); ui.modal_box.add_child(tight); tight.add_child(Equation.head(ui, ui._plain("Tight choice", "Modals", "choice"), ui._taught_chips({"r": {"xpLow": 10}}), "", false, 350.0 * ui.k))
	await settle(); check(sw and sl and _parts(_pills(tight)[0]) == ["xp_award", "low", "+10"], "gamble branches + tight drops opt_hull"); tight.queue_free(); await settle(1)


# The ship on the pill is the ship the rules hit.
func _real_targets() -> void:
	for fac: String in FACTIONS:
		_start(fac, false)
		var fleet: Array = c.RUN["fleet"]
		var name_of := func(ship: Dictionary) -> String: return Equation.code(c, ship["tpl"])
		check(name_of.call(fleet[0]) != name_of.call(fleet[1]) and name_of.call(fleet[1]) != name_of.call(fleet[2]), fac + ": three outlines")
		for turn in 3:   # each ship leads in turn, so the flagship is the biggest, the middle one and the smallest
			c.RUN["flagUid"] = fleet[turn]["uid"]
			var other: String = name_of.call(fleet[1 if turn == 0 else 0])
			check(Equation.outline(c) == other, "%s: a random hit shows the biggest ship that is not the flagship" % fac)
			# And what each pill was given to draw: whose outline, how much of it is left and how much is striped. No two hits are the same size.
			c.RUN["cpCap"] = 99.0
			await _shown(_made_all([{"dmgOne": 0.15}, "derelictProbe", {"dmgAll": 0.1}, {"dmgFlag": 0.2}, {"dmgBig": 0.3}, {"shipRaw": fleet[2]["tpl"]}]))
			var drawn := _rows().map(func(row: Node) -> Array:
				var spec: Dictionary = row.find_children("*", "Control", true, false).filter(func(item: Node) -> bool: return item is Gauge)[0].spec
				return [spec["code"], spec.get("maybe", 0.0), spec.get("will", 0.0), spec["left"]])
			var due := [[other, 0.15, 0.0, 0.85], [other, 0.25, 0.0, 0.75], [other, 0.0, 0.1, 0.9], [name_of.call(fleet[turn]), 0.0, 0.2, 0.8], [name_of.call(fleet[0]), 0.0, 0.3, 0.7], [name_of.call(fleet[2]), 0.0, 0.0, 1.0]]
			check(str(drawn) == str(due), "%s, ship %d leads: each pill draws %s, not %s" % [fac, turn, due, drawn])
			for case: Array in [["heavy", "dmgBig"], ["flag", "dmgFlag"]]:
				var saved: Dictionary = c.RUN.duplicate(true)
				var hull := fleet.map(func(ship: Dictionary) -> float: return ship["hp"])
				if case[1] == "dmgFlag": c.applyBeat3Outcome({"dmgFlag": 0.2})
				else: c.applyOutcome({"dmgBig": 0.2})
				var hit := range(3).filter(func(i: int) -> bool: return c.RUN["fleet"][i]["hp"] < hull[i])
				check(hit.size() == 1 and name_of.call(c.RUN["fleet"][hit[0]]) == Equation.outline(c, case[0]), "%s: %s shows the ship it hits" % [fac, case[1]])
				c.RUN = saved
				fleet = c.RUN["fleet"]
	c.RUN["fleet"] = []
	check(["", "flag", "heavy"].all(func(who: String) -> bool: return Equation.outline(c, who) == "") and not ui._taught_chips({"r": {"dmgAll": 0.1, "dmgOne": 0.1}}).is_empty(), "no fleet, no outline and no error")
	sections += 1


# ---------- 4: one ship of N ----------

func _one_of_n() -> void:
	for fac: String in ["sunward", "chorus"]:
		var word := ["ship", "hull"] if fac == "sunward" else ["bio-ship", "carapace"]
		for n: int in [1, 2, 3, 7]:
			_start(fac, true, n)
			var tag := "%s, a fleet of %d: " % [fac, n]
			for o: Dictionary in _choices():
				var need = o.get("need", {}).get("fac")
				var random: bool = (not c.jt(need) or need == fac) and ((o["r"] is String and o["r"] == "derelictProbe") or (o["r"] is Dictionary and o["r"].has("dmgOne")))
				var of: Array = ui._taught_chips(o).filter(func(chip: Array) -> bool: return chip[4].has("of")).map(func(chip: Array) -> int: return chip[4]["of"])
				check(of == ([n] if random else []), tag + "'%s' picks one of %s" % [o["l"], of])
			await _shown(_made_all([{"dmgOne": 0.15}, "derelictProbe", {"dmgFlag": 0.15}, {"dmgBig": 0.15}, {"dmgAll": 0.15}]))
			var rows := _rows()
			for i in 5:
				var random: bool = i < 2 and n > 1
				var parts: Array = _pills(rows[i]).map(_parts).filter(func(some: Array) -> bool: return "hull" in some)[0]
				var at := parts.find("hull")
				if random: check(parts.slice(at, at + 3) == ["hull", "bracket", "1/%d" % n], tag + "outline, bracket and 1/%d stand together: %s" % [n, parts])
				else: check("bracket" not in parts and parts.all(func(part: String) -> bool: return not part.contains("/")), tag + "no bracket on a certain hit: %s" % [parts])
				var hull: Control = rows[i].find_children("*", "Control", true, false).filter(func(item: Node) -> bool: return item is Gauge)[0]
				check(hull.spec.has("maybe") == random and hull.spec.has("will") != random, tag + "thin stripes only for a ship picked at random: %s" % [hull.spec])
			var hover: String = _pills(rows[0])[0].get_parent().accessibility_description
			var due := "Your only %s loses up to 15%% of its full %s and cannot be destroyed." % word
			if n > 1: due = "One of your %d %ss loses up to 15%% of its full %s. The %s is picked at random and cannot be destroyed." % [n, word[0], word[1], word[0]]
			check(hover == due, tag + hover)
	sections += 1


# ---------- 5 and 8 ----------

func _safe() -> void:
	for fac: String in FACTIONS:
		for rich: bool in [true, false]:
			_start(fac, rich)
			for o: Dictionary in _choices() + [{"l": "Pass wide", "r": {"hunterClock": -1}}, {"l": "Pay", "r": {"cost": 20}}, {"l": "Hunger", "r": {}, "fl": {"ch_hunger": 1}}]:
				var said: Array = ui._taught_chips(o).filter(func(chip: Array) -> bool: return chip[4].get("word", "") == "SAFE")
				check(said.is_empty() or (ui._taught_chips(o).size() == 1 and o["r"].is_empty()), "%s: '%s' is not SAFE" % [fac, o.get("l")])
	_start("sunward")
	check(await _shown(_made({"hunterClock": -1})) == [[true, ["hunter", "-1", "pips"]]], "one gain and no cost is that pill, and not SAFE")
	check(await _shown(_made({})) == [[false, ["SAFE"]]], "nothing at all is SAFE")
	check(_pills(_rows()[0])[0].get_parent().accessibility_description == "You move on without changing your fleet or funds now.", "SAFE keeps today's words on its hover")
	sections += 1


func _before_the_first_battle() -> void:
	var met := 0
	for fac: String in FACTIONS:
		_start(fac)
		c.RUN["stats"]["battles"] = 0.0
		for o: Dictionary in _choices():
			var need = o.get("need", {}).get("fac")
			var his: Array = ui._taught_chips(o).map(func(chip: Array) -> Dictionary: return chip[4]).filter(func(field: Dictionary) -> bool: return field.get("icon") == "hunter" or field.has("pips"))
			var draws: bool = o["r"] is Dictionary and float(o["r"].get("hunterClock", 0)) > 0.0 and (not c.jt(need) or need == fac)
			check(his == ([{"side": "cost", "icon": "hunter"}] if draws else []), "%s: before the first battle '%s' shows his diamond alone: %s" % [fac, o["l"], his])
			met += int(draws)
		await _shown(_made_all([{"hunterClock": 2}, {"hunterClock": 1, "relic": 1}, {"hunterClock": -2, "cred": 40}]))
		check(_rows().map(_read) == [[[false, ["hunter"]]], [[false, ["hunter"]], [true, ["crate", "+1"]]], [[true, ["bio_cost" if fac == "chorus" else "coins", "+40"]]]], "%s: and so do the pills: %s" % [fac, _rows().map(_read)])
	check(met > 40, "his pill was met before the first battle (%d)" % met)
	sections += 1


# ---------- 9: by hand ----------

func _press(code: Key) -> void:
	for down: bool in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.pressed = down
		root.push_input(event, true)
	await settle(2)


func _by_hand() -> void:
	_start("sunward")
	c.mapScreen()
	var auction: Dictionary = c.EVENTS.filter(func(ev: Dictionary) -> bool: return ev["id"] == "auction")[0]
	c.show_event(auction)
	await settle()
	var before := [JSON.stringify(c.RUN), JSON.stringify(c.META)]
	var row: Control = _rows()[0]
	row.grab_focus()
	var stops := row.find_children("*", "PanelContainer", true, false).filter(func(item: Node) -> bool: return item is Chip)
	check(stops.size() == 5, "the bid's label and its four pills can be reached (%d)" % stops.size())
	for stop: Control in stops:
		await _press(KEY_TAB)
		check(stop.has_focus() and stop.get_node("Explanation").is_visible_in_tree(), "Tab reaches each of them in turn and shows its hover")
	check(row.selected and before == [JSON.stringify(c.RUN), JSON.stringify(c.META)], "Tab, the hovers and a pick change nothing")
	# A click on another choice's label, and on its last pill, goes through to the choice.
	for place: int in [0, -1]:
		row.grab_focus()
		var other: Control = _rows()[2]
		check(not other.selected, "the other choice is not picked yet")
		var under: Control = other.find_children("*", "PanelContainer", true, false).filter(func(item: Node) -> bool: return item is Chip)[place]
		for down: bool in [true, false]:
			var click := InputEventMouseButton.new()
			click.button_index = MOUSE_BUTTON_LEFT
			click.pressed = down
			click.position = under.get_global_rect().get_center()
			click.global_position = click.position
			root.push_input(click, true)
			await settle(2)
		check(other.selected and not row.selected, "a click on a hover inside a row picks the row")
	check(before == [JSON.stringify(c.RUN), JSON.stringify(c.META)], "and it only picks")
	stops[-1].grab_focus()
	row.chosen.emit()
	await settle(2)
	await _press(KEY_ENTER)
	check(c.hullFunds() == 380.0 and c.RUN["relics"].size() == 3, "Enter on a pill takes the choice that is picked, as on its row")
	c.show_event(auction)
	# The piece of salvage to give up is picked with the same action and no pills. Its rows stay as they were, the number on the right.
	c.relic_pick_modal(1)
	await settle()
	for pick: Control in _rows():
		var cap := pick.find_child("keycap", true, false) as Control
		check(_pills(pick).is_empty() and pick.find_child("Equation", true, false) == null, "a piece of salvage has no equation")
		check(cap != null and cap.global_position.x > _word(pick, "choice").global_position.x, "and its number stays on the right")
	sections += 1


# ---------- 10: what a hover may not hide ----------

func _chips(row: Node) -> Array:
	return row.find_children("*", "PanelContainer", true, false).filter(func(item: Node) -> bool: return item is Chip)


# The hover of this chip is in the window. It covers nothing that its choice shows, no pill of another choice and no confirm button.
func _hover_clear(row: Control, chip: Control, at: String) -> void:
	var tip := chip.get_node("Explanation") as Control
	var area := (ui._modal_scroll as Control).get_global_rect()
	var box := tip.get_global_rect()
	var shows := row.get_global_rect().intersection(area)
	seen["hover"] = seen.get("hover", 0) + 1
	var side := "above" if box.end.y <= shows.position.y else ("below" if box.position.y >= shows.end.y else "beside")
	seen["hover " + side] = seen.get("hover " + side, 0) + 1
	check(Rect2(Vector2.ZERO, root.size).encloses(box), at + "the hover is in the window: %s" % box)
	var hidden := _pills(row).filter(func(pill: Control) -> bool: return box.intersects(pill.get_global_rect().intersection(area))).map(func(pill: Control) -> String: return pill.get_meta("outcome_words", ""))
	check(hidden.is_empty(), at + "the hover hides %s" % [hidden])
	for other: Control in _rows().filter(func(one: Control) -> bool: return one != row):
		hidden = _pills(other).filter(func(pill: Control) -> bool: return box.intersects(pill.get_global_rect().intersection(area))).map(func(pill: Control) -> String: return pill.get_meta("outcome_words", ""))
		check(hidden.is_empty(), at + "the hover hides %s of another choice" % [hidden])
	check(not box.intersects(ui._pick.commit.get_global_rect()), at + "the hover %s is clear of the confirm button %s" % [box, ui._pick.commit.get_global_rect()])
	check(not box.intersects(shows), at + "the hover %s is clear of its choice %s" % [box, shows])


# Every hover of the dialog that is open, at the top of its list and at the end. The choice with the longest name is picked first, because
# the confirm button carries that name and grows with it.
func _hovers(tag: String) -> void:
	var scroll: ScrollContainer = ui._modal_scroll
	var open := _rows().filter(func(row: Control) -> bool: return row.find_child("keycap", true, false) != null)
	open.sort_custom(func(a: Control, b: Control) -> bool: return _word(a, "choice").text.length() > _word(b, "choice").text.length())
	if not open.is_empty():
		open[0].grab_focus()
		await settle(1)
		check(open[0].selected, tag + "the choice with the longest name is picked")
	for end: bool in [false, true]:
		if end:
			if scroll.get_v_scroll_bar().max_value <= scroll.get_v_scroll_bar().page + 1.0: continue
			scroll.scroll_vertical = int(scroll.get_v_scroll_bar().max_value)
			await settle(1)
		var all := _rows().map(_chips)
		for chips: Array in all:
			for chip: Control in chips: chip._set_hover(true)
		await settle(2)
		for i in all.size():
			for chip: Control in all[i]:
				if (chip.get_node("Explanation") as Control).is_visible_in_tree(): _hover_clear(_rows()[i], chip, tag + "'%s' " % chip.accessibility_description.left(40))
				chip._set_hover(false)


# The salvage bid with a strike due and the derelict probe, on small windows with Larger text, by mouse and by Tab.
func _tips() -> void:
	for window: int in [3, 1]:
		_view(window, 1.3)
		_start("chorus")   # the longest name on a confirm button in the game, over the last choice of its list
		c.mapScreen()
		c.show_event(c._event_for_faction(c.EVENTS.filter(func(ev: Dictionary) -> bool: return ev["id"] == "storm")[0]))
		await settle()
		await _hovers("storm in %s, " % WINDOWS[window])
		check(_rows()[1].selected and (ui._pick.commit as Control).size.x >= 400.0 * ui.k, "the longest name is on the confirm button")
		for id: String in ["auction", "derelict"]:
			_start("sunward")
			c.mapScreen()
			c.RUN["hunterClock"] = 3.0
			c.ensureHunter()["met"] = 0.0
			c.RUN["sector"] = 2.0
			c.show_event(c.EVENTS.filter(func(ev: Dictionary) -> bool: return ev["id"] == id)[0])
			await settle()
			for i in _rows().size():
				var row: Control = _rows()[i]
				var tag := "%s, choice %d in %s, " % [id, i + 1, WINDOWS[window]]
				if i == 0 and id == "auction": check(_pills(row).any(func(pill: Control) -> bool: return pill.get_meta("outcome_words", "") == "Hunter strike"), "a strike is due on the bid")
				row.grab_focus()
				await settle(2)
				for chip: Control in _chips(row):
					await _press(KEY_TAB)
					await settle(2)
					check(chip.has_focus() and chip.get_node("Explanation").is_visible_in_tree(), tag + "Tab shows the hover")
					_hover_clear(row, chip, tag + "by Tab, '%s' " % chip.accessibility_description.left(40))
				row.grab_focus()
				await settle(2)
				for chip: Control in _chips(row):
					var move := InputEventMouseMotion.new()
					move.position = chip.get_global_rect().intersection((ui._modal_scroll as Control).get_global_rect()).get_center()
					move.global_position = move.position
					root.push_input(move, true)
					await settle(3)
					check(chip.get_node("Explanation").is_visible_in_tree() and not chip.has_focus(), tag + "the mouse shows the hover")
					_hover_clear(row, chip, tag + "by mouse, '%s' " % chip.accessibility_description.left(40))
				var away := InputEventMouseMotion.new()
				away.position = Vector2(2, 2)
				away.global_position = away.position
				root.push_input(away, true)
				await settle(2)
	sections += 1


# ---------- 1, 2 and 7: the law, on every event ----------

func _sweep() -> void:
	for view in 8:
		_view(view % 4, 1.3 if view >= 4 else 1.0)
		for rich: bool in [true, false]:
			var runs := {}
			for i in c.EVENTS.size() + 3:
				# In every other view the table's own choices are met by the faction they need, and are not met by one with no wording of
				# its own. Otherwise the draw decides.
				var fac: String = FACTIONS[rng.randi() % 6]
				var wants := []
				var plain := FACTIONS.filter(func(one: String) -> bool: return i < c.EVENTS.size() and not c.EVENTS[i].get("v", {}).has(one))
				if i < c.EVENTS.size(): wants = c.EVENTS[i]["o"].map(func(o: Dictionary): return o.get("need", {}).get("fac")).filter(func(need) -> bool: return need is String)
				plain = plain.filter(func(one: String) -> bool: return one not in wants)
				if rich and view % 2 == 0 and not wants.is_empty(): fac = wants[0]
				if not rich and view % 2 == 0 and not plain.is_empty(): fac = plain[rng.randi() % plain.size()]
				if not runs.has(fac):
					_start(fac, rich)
					if not rich and view % 2 == 0:   # hulls with no torpedo, lance, flak, hangar or shield, so nothing that needs one is met
						c.RUN["fleet"] = [c.newShip("b_razor_s"), c.newShip("b_razor_s")]
						c.RUN["flagUid"] = c.RUN["fleet"][0]["uid"]
					c.mapScreen()   # the first look at the map writes the Hunter into the run. An event is never opened before it.
					runs[fac] = [c.RUN, c.META]
				c.RUN = runs[fac][0]
				c.META = runs[fac][1]
				if i == c.EVENTS.size() + 2: c.RUN["sector"] = 3.0   # the last card of this run is the story's last beat, told in Sector 3 only
				var ev: Dictionary = c._event_for_faction(c.EVENTS[i]) if i < c.EVENTS.size() else story.arc_beat(i - c.EVENTS.size() + 1)
				if i >= c.EVENTS.size(): seen["beat %d" % (i - c.EVENTS.size() + 1)] = seen.get("beat %d" % (i - c.EVENTS.size() + 1), 0) + int(ev.get("o", []).size() > 1)
				var before := [JSON.stringify(c.RUN), JSON.stringify(c.META)]
				c.show_event(ev)
				await settle()
				var tag := "%s %s in %s at %.1f, %s: " % [ev.get("id", "beat"), fac, WINDOWS[view % 4], Scale.player, "met" if rich else "unmet"]
				_law(ev, tag)
				await _hovers(tag)
				check(before == [JSON.stringify(c.RUN), JSON.stringify(c.META)], tag + "showing it changes nothing")
	# The longest label there is, against two costs and two gains.
	var labels := []
	for fac: String in FACTIONS:
		_start(fac)
		labels += _choices().map(func(o: Dictionary) -> String: return str(o["display"] if o.has("display") else o["l"]))
	labels.sort_custom(func(a: String, b: String) -> bool: return a.length() > b.length())
	for view in 8:
		_view(view % 4, 1.3 if view >= 4 else 1.0)
		for text: String in labels.slice(0, 3):
			var ev := _made_all([{"cost": 120, "relic": 1, "mod": 1, "hunterClock": 1}, "derelictProbe", {"dmgOne": 0.15, "dmgPctDown": 1, "cred": 40, "mod": 1}, {"cost": 120, "relic": 1, "mod": 1, "hunterClock": 1}, {"cost": 9999, "relic": 1}, {"cred": 40}])
			ev["o"][3]["need"] = {"fac": c.RUN["fac"]}
			for o: Dictionary in ev["o"]: o["l"] = text
			ev["o"][5]["s"] = "A hover too tall for the room under the last choice stands over it. ".repeat(6)
			c.show_event(ev)
			await settle()
			_law(ev, "%s at %.1f: " % [WINDOWS[view % 4], Scale.player])
			await _hovers("%s at %.1f, the longest label: " % [WINDOWS[view % 4], Scale.player])
			_rows()[3].grab_focus()   # the blue choice, picked: its frame changes and its edge does not
			await settle(2)
			check(_rows()[3].selected, "the blue choice is picked")
			_law(ev, "picked, %s at %.1f: " % [WINDOWS[view % 4], Scale.player])
	check(labels[0].length() >= 48, "the longest label has 48 letters or more (%d)" % labels[0].length())
	var table := 0
	for ev: Dictionary in c.EVENTS:
		for i in ev["o"].size():
			table += 1
			var o: Dictionary = ev["o"][i]
			check(seen.has("%s %d open" % [ev["id"], i]), "%s, choice %d was seen open" % [ev["id"], i])
			if c.jt(o.get("need")) or c.eventOptCost(o) > 0.0: check(seen.has("%s %d locked" % [ev["id"], i]), "%s, choice %d was seen locked" % [ev["id"], i])
	check(table == 147, "all 147 choices were counted")
	for beat: int in [1, 2, 3]: check(seen.get("beat %d" % beat, 0) == 16, "story beat %d was seen in every view, rich and poor (%d)" % [beat, seen.get("beat %d" % beat, 0)])
	check(seen.get("hover", 0) >= 6000 and seen.get("hover above", 0) >= 10 and seen.get("hover below", 0) >= 3000 and seen.get("hover beside", 0) >= 3000, "hovers were read above, below and beside their choice: %s" % [["hover", "hover above", "hover below", "hover beside"].map(func(what: String) -> int: return seen.get(what, 0))])
	for what: String in ["arrow", "wrapped", "locked", "blue", "two lines", "no pill"]: check(seen.get(what, 0) >= 20, "the sweep met '%s' (%d times)" % [what, seen.get(what, 0)])
	sections += 1


func _law(ev: Dictionary, tag: String) -> void:
	var k: float = ui.k
	var gap := 8.0 * k
	var rows := _rows()
	check(rows.size() == c.eventChoiceIndices(ev).size(), tag + "a row for each choice")
	var edges := []
	var starts := []
	for row: Control in rows:
		var i := int(row.get_meta("press_arg", ""))
		var o: Dictionary = ev["o"][i]
		var at := tag + "'%s': " % str(o["l"]).left(40)
		var box := row.get_global_rect()
		var inner := box.end.x - PAD * k
		var label := _word(row, "choice")
		var words := label.get_global_rect()
		var open: bool = c.eventOptOk(o)
		var fields := {}
		for chip: Array in ui._taught_chips(o):
			if chip[4].size() > 1: fields[chip[0]] = chip[4]
		seen["%s %d %s" % [ev.get("id", "beat"), i, "open" if open else "locked"]] = true
		if not open: seen["locked"] = seen.get("locked", 0) + 1
		if c.jt(o.get("need")): seen["blue"] = seen.get("blue", 0) + 1
		if fields.is_empty(): seen["no pill"] = seen.get("no pill", 0) + 1
		check(box.position.x >= 0.0 and box.end.x <= root.size.x, at + "the row is in the window")
		# 7. The label.
		starts.append(words.position.x)
		check(label.get_line_count() in [1, 2] and label.get_visible_line_count() == label.get_line_count() and words.size.y >= label.get_minimum_size().y - 0.5, at + "all of its label shows, on %d lines" % label.get_line_count())
		var font := label.get_theme_font("font")
		var tall := label.get_theme_font_size("font_size")
		check(Array(label.text.split(" ")).all(func(one: String) -> bool: return font.get_string_size(one, HORIZONTAL_ALIGNMENT_LEFT, -1, tall).x <= words.size.x), at + "no word of its label is broken")
		if label.get_line_count() == 2: seen["two lines"] = seen.get("two lines", 0) + 1
		# The number, or the lock, on the left and nothing on the right.
		var cap := row.find_child("keycap", true, false) as Control
		var lock := row.find_children("*", "TextureRect", true, false).filter(func(item: Node) -> bool: return icon_of.get(item.texture) == "lock" and not item.get_parent().get_parent().has_meta("tactical_chip"))
		check((cap != null) == open and (lock.size() == 1) != open, at + "a number when it can be picked, else a lock")
		var lead: Control = cap if open else (lock[0] if not lock.is_empty() else null)
		check(lead != null and lead.get_global_rect().end.x <= words.position.x - 0.5 and lead.get_global_rect().position.x >= box.position.x + PAD * k - 1.5, at + "it stands left of the label")
		var tags := row.find_children("*", "Label", true, false).filter(func(item: Node) -> bool: return item.text == "LOCKED")
		check(tags.size() == int(not open), at + "one Locked tag on a locked choice")
		for mark: Control in tags: check(mark.get_global_rect().end.y <= words.position.y + 0.5 and absf(mark.global_position.x - words.position.x) <= 1.0, at + "the Locked tag stands over the label")
		if not open or c.jt(o.get("need")): check(str(o.get("s", "")) == "" or _word(row, "consequence") != null, at + "a locked choice, or one that needs something, keeps its line")
		# 1 and 2. The equation.
		var sum := row.find_child("Equation", true, false) as Control
		var pills := _pills(row)
		var need_fac = o.get("need", {}).get("fac"); var want_win: bool = (not c.jt(need_fac) or c.needMet({"fac": need_fac})) and not c.jt(ev.get("arc")) and o.get("r") is Dictionary and c.jt(o["r"].get("fight"))
		var wins := _wins(row); check(wins.size() == int(want_win), at + "passive victory strip count")
		var drawn := pills.map(func(pill: Control) -> String: return pill.get_meta("outcome_words", ""))
		drawn.sort()
		var due := fields.keys()
		due.sort()
		check(drawn == due, at + "a pill for each effect: %s for %s" % [drawn, due])
		var arrows := {}
		for line: Control in sum.get_children():
			# The pills and the arrows themselves, wherever they hang, so a column round them cannot stand in for them.
			var parts := line.find_children("*", "Control", true, false).filter(func(item: Node) -> bool: return item is Chip or item.has_meta("glyph") or item.has_meta("event_win"))
			parts.sort_custom(func(a: Control, b: Control) -> bool: return a.global_position.x < b.global_position.x)
			var last := (parts[-1] as Control).get_global_rect()
			check(not parts[-1].has_meta("glyph"), at + "a line ends on a pill")
			check(absf(last.end.x - inner) <= 0.5, at + "a line ends %.2f px from its row's inner edge" % (inner - last.end.x))
			edges.append(last.end.x)
			for j in range(1, parts.size()):
				var hole: float = parts[j].get_global_rect().position.x - parts[j - 1].get_global_rect().end.x
				check(hole <= gap + 0.5 and hole >= gap - 1.0, at + "a gap of %.1f px in the equation" % hole)
			for part: Control in parts:
				check(part.size.x <= part.get_combined_minimum_size().x + 0.5, at + "no part is stretched")
				check(part.get_global_rect().position.x >= words.end.x + gap - 1.0, at + "the equation is clear of the label")
			for j in parts.size():
				if not parts[j].has_meta("glyph") or j + 1 >= parts.size(): continue
				seen["arrow"] = seen.get("arrow", 0) + 1
				var after: Dictionary = {"side": "then"} if parts[j + 1].has_meta("event_win") else fields.get(_words_of(parts[j + 1]), {})
				check(after.get("side") in ["gain", "then"], at + "an arrow points at what the choice pays")
				var on: int = after.get("line", 0)
				arrows[[on, after.get("side")]] = arrows.get([on, after.get("side")], 0) + 1
				if j == 0: seen["wrapped"] = seen.get("wrapped", 0) + 1
		var wanted := {}
		for field: Dictionary in fields.values():
			var on: int = field.get("line", 0)
			if field["side"] in ["gain", "then"] and fields.values().any(func(other: Dictionary) -> bool: return other["side"] == "cost" and other.get("line", 0) == on): wanted[[on, field["side"]]] = 1
		if want_win and fields.values().any(func(other: Dictionary) -> bool: return other["side"] == "cost" and other.get("line", 0) == 0): wanted[[0, "then"]] = 1
		check(arrows == wanted, at + "one arrow from cost to gain, and none without both: %s for %s" % [arrows, wanted])
		for pill: Control in pills: _pill_reads(pill, fields[pill.get_meta("outcome_words", "")], open, at)
		for w: Control in wins: _pill_reads(w, {"side": "then"}, open, at)
	for list: Array in [edges, starts]:
		if not list.is_empty(): check(list.max() - list.min() <= 0.5, tag + "%s share one edge: %s" % ["the equations" if is_same(list, edges) else "the labels", list])


func _words_of(part: Node) -> String:
	return part.get_child(0).get_meta("outcome_words", "") if part is Chip else ""


func _pill_reads(pill: Control, field: Dictionary, open: bool, at: String) -> void:
	var k: float = ui.k
	var face := pill.get_global_rect()
	var light := _light(pill)
	at += "'%s' " % pill.get_meta("outcome_words", "")
	check(light == (open and field["side"] in ["gain", "then"]), at + "is light only for a gain that can be had")
	check(pill.get_theme_stylebox("panel") is StyleBoxTexture and pill.has_meta("t3_e3_pill") and pill.find_children("*", "PanelContainer", true, false).is_empty(), at + "is one kit pill")
	check(not light or pill.self_modulate == Color.WHITE, at + "the light face is not tinted")
	for part: Control in pill.get_child(0).get_children():
		check(face.grow(0.5).encloses(part.get_global_rect()), at + "holds all it shows")
		var ink := Color.TRANSPARENT
		if part is Label:
			ink = part.get_theme_color("font_color")
			check(part.get_theme_font_size("font_size") >= int(17 * k), at + "has words of 17 px or more")
			check(part.get_minimum_size().x <= part.size.x + 0.5, at + "cuts no word")
		elif part is TextureRect: ink = part.self_modulate
		elif part is Equation.Mark and part.kind != "flag": ink = part.ink   # the flagship's diamond has a dark rim of its own
		if ink.a > 0.0: check(_contrast(ink, LIGHT if light else DARK) >= 4.5, at + "reads at %.2f to 1" % _contrast(ink, LIGHT if light else DARK))
	if pill.has_meta("event_win"): check(not (pill.get_parent() is Chip) and pill.mouse_filter == Control.MOUSE_FILTER_IGNORE and pill.focus_mode == Control.FOCUS_NONE and not pill.has_meta("tactical_chip") and not pill.has_meta("outcome_words"), at + "passive win ignores input"); return
	var hover: String = pill.get_parent().accessibility_description
	check(pill.get_parent() is Chip and hover.ends_with(".") and hover.length() > 12 and not hover.contains("\u00b7"), at + "has a whole sentence on its hover: " + hover)


func _contrast(a: Color, b: Color) -> float:
	var light := [a.srgb_to_linear().get_luminance(), b.srgb_to_linear().get_luminance()]
	return (maxf(light[0], light[1]) + 0.05) / (minf(light[0], light[1]) + 0.05)
