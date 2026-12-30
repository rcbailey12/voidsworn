# Issue 4093 (Tech Debt Wave 3A): the #271 Glass Shell HUD read model, moved out of battle.gd. What the HUD blocks show
# (the top bar, the Hunter block, the hover readout, the pinned ship card and the H6-B target card: ledger.gd, hud.gd,
# target_card.gd) is worked out here from the battle's view (V, VU), the rules reader (api.R, read only) and plain values
# battle.gd hands in, and comes back as plain dictionaries.
# Everything here is static and pure. It keeps no state, never writes to an input, never draws a random number and never
# touches a node. battle.gd keeps the interaction state (selection, aims, plan, mode), the caches that hold the last
# answer while a worker owns the rules, and every node. godot/ui/battle/test/hud_model_4093_test.gd runs these functions
# with no battle scene.
# The read-only inputs battle.gd supplies (the issue's falsifier: at most 30 inputs, no mutation): 28 values it reads
#   R tables units enemy_fac crest id u su ru foe d code parts guns shot volley armed aimed planned burn_line
#   blocked fire burning called sec reason verb cls
# plus best and no_shot, which it takes from best_hit and no_shot_tag and hands back to hover_info: 30 names in all.
# hud_model_4093_test.gd counts them from the argument lists of the functions battle.gd calls and TARGET_AIM_KEYS.
extends RefCounted

const API := preload("res://rules/battle_api.gd")
const FOLD_NOTE := "0% · Folded: next attack misses"

# the keys of target_info's aim dictionary, the one input that is a bundle (see target_info)
const FLAK_GUARD := 2   # the shots one ship's flak can stop in a round (rules.gd); weapon_card_check.gd holds it to a real battle
const TARGET_AIM_KEYS := ["id", "su", "u", "ru", "foe", "d", "code", "guns", "shot", "volley", "armed", "aimed",
	"planned", "burn_line", "blocked", "parts", "fire", "burning", "called"]
const CALLED_NAME := {"prow": "PROW", "mid": "MID", "eng": "ENG"}   # issue 4054 B2: the plate cells' names, so a called shot reads (MID)


# JS truthiness and "falsy reads 0", the same as battle.gd's _jt and _z0, so this file stands alone
static func _jt(x) -> bool:
	if x == null:
		return false
	match typeof(x):
		TYPE_BOOL: return x
		TYPE_INT: return x != 0
		TYPE_FLOAT: return x != 0.0 and not is_nan(x)
		TYPE_STRING: return x != ""
	return true


static func _z0(x) -> Variant:
	if x == null or (x is bool and not x) or ((x is int or x is float) and x == 0):
		return 0
	return x


# a hull class as the player reads it (the rules' CLS_NAME, else the class code itself)
static func class_label(tables: Dictionary, cls) -> String:
	return str(tables.get("CLS_NAME", {}).get(str(cls), cls))


static func damage_equation(shot: Dictionary) -> String:
	if shot.get("folded", false) or not shot.has("damage_trace"): return ""
	var trace: Dictionary = shot.damage_trace
	var total := roundi(shot.dmgMult)
	var sum := int(trace.base)
	var text := "DMG %d = %d" % [total, sum]
	for key in trace.amounts:
		var delta := int(trace.amounts[key])
		sum += delta
		text += " %+d %s" % [delta, key]
	return text if sum == total and trace.amounts.size() in [1, 2] else ""


static func shield_status(u: Dictionary) -> String:
	var off := int(u.get("st", {}).get("shieldOff", 0))
	if off >= 999 or (u.get("sec") is Dictionary and u.sec.get("mid", {}).get("broken", false) and u.get("shMax", 0) > 0): return "GEN LOST"
	if off > 0: return "GEN OFF"
	return "NO RECHARGE" if _jt(u.get("regenLock")) else ""


static func section_names(u: Dictionary) -> Dictionary:
	var fore := false
	var flank := false
	for gun in u.get("weapons", []):
		fore = fore or gun.arc == "F"
		flank = flank or gun.arc in ["P", "S"]
	var mid := PackedStringArray()
	if flank: mid.append("flanks")
	if u.get("shMax", 0) > 0: mid.append("shields")
	return {"prow": "Prow (fore guns)" if fore else "Prow",
		"mid": "Midship (%s)" % " and ".join(mid) if not mid.is_empty() else "Midship",
		"eng": "Engines (speed, turns, evasion)"}


static func faction_tip(u: Dictionary, R) -> String:
	if _jt(u.get("isSq")): return ""
	match u.get("fac"):
		"meridian":
			if R.syncAnchor(u.side) == null: return ""
			return "Destroy the hub to break sync" if _jt(u.get("anchor")) else "Break sync by destroying their hub"
		"sunward": return "Avoid flanks after two hexes"
		"glasswrights": return "Hit each turn to prevent refill"
		"hullbreakers": return "Stay clear of heavy rams"
		"chorus": return "Finish damaged ships before regrowth"
		"eclipse":
			if _jt(u.get("flagship")) or _jt(u.get("pflag")): return "Flagships stay down"
			return "If destroyed, may return next round" if R.legionCan(u) else ""
	return ""


static func target_defenses(u: Dictionary, R) -> Dictionary:
	var effective: Dictionary = R.effectiveDefenses(u)
	var base := roundi(float(_z0(u.get("armor"))) * 100.0)
	var arm := roundi(float(effective.armor) * 100.0)
	var ev := roundi(float(effective.ev))
	var armor := "%d%% -> %d%%" % [base, arm] if base != arm else "%d%%" % arm
	return {"arm": arm, "ev": ev, "text": "Armor %s, evasion %d" % [armor, ev]}


static func fire_note(u: Dictionary) -> String:
	var ticks := int(u.get("fire", 0))
	return "On fire: %s hull damage each turn for %d %s." % [str(u.get("fireDmg", 6)).trim_suffix(".0"), ticks, "turn" if ticks == 1 else "turns"]


static func fold_note(shot: Dictionary) -> String:
	return FOLD_NOTE + (". Spread Pattern can still splash." if shot.get("spread", false) else "")




static func section_damage_summary(parts: Array[Dictionary]) -> String:
	var dmg_items := PackedStringArray()
	for part in parts:
		var lbl := str(part.get("label", part.get("cell", ""))).to_upper()
		if bool(part.get("lost", false)):
			dmg_items.append("%s BROKEN" % lbl)
		elif float(part.get("fraction", 1.0)) < 0.999:
			var hp_i := roundi(float(part.get("hp", 0.0)))
			var mx_i := maxi(1, roundi(float(part.get("max", 1.0))))
			dmg_items.append("%s %d/%d" % [lbl, hp_i, mx_i])
	return " · ".join(dmg_items)


# the top bar: the enemy's faction (its plain name), its ships, the run's Heat level. Issue 3977: the ledger never drew a
# faction crest from this info, so it no longer carries one (the Hunter block's "tex" still has one)
static func battle_info(R, units: Array, tables: Dictionary, enemy_fac: String) -> Dictionary:
	var F = tables.get("FACTIONS", {}).get(enemy_fac, {})
	var foes := 0
	for u in units:
		if u["side"] == "enemy" and not u["dead"] and not u["squadron"]:
			foes += 1
	var heat := -1
	var tip := ""
	var RUN = R.RUN
	if RUN is Dictionary and RUN.get("heat") is Array:
		heat = 0
		var parts := PackedStringArray()
		for h in (RUN.get("heat") if RUN.get("heat") is Array else []):
			var H = tables.get("HEAT", {}).get(str(h))
			if H is Dictionary:
				heat += int(_z0(H.get("w")))
				parts.append(str(H.get("n", h)))
		tip = "Threat %d of 9: the run's difficulty level, from the optional rules chosen when the run began%s" % [heat, (": " + ", ".join(parts) + ".") if not parts.is_empty() else " (none)."]
	return {"foe_name": str(F.get("n", "")) if F is Dictionary else "", "foe_ships": foes, "heat": heat, "heat_tip": tip}


# Issue 364 / 4099: pure, side-effect-free mirror of campaign.gd hunterRead(run) so the battle HUD
# never surfaces a stale Bs["hunter"] or RUN["hunter"] copy from an earlier sector when a campaign run is active.
static func _run_hunter(run: Dictionary) -> Variant:
	if run.get("fleet") == null:
		return run.get("hunter")
	var cur = run.get("hunter")
	var a = run.get("hunterAssign")
	if not (a is Array) or a.is_empty():
		return cur
	var sec_v = run.get("sector")
	var i := int(sec_v if _jt(sec_v) else 1) - 1
	var fac = null
	var j := mini(i, a.size() - 1)
	while j >= 0:
		if _jt(a[j]):
			fac = a[j]
			break
		j -= 1
	if not _jt(fac):
		return cur
	var reg = run.get("hunters")
	if reg is Dictionary and reg.has(fac) and reg[fac] is Dictionary:
		return reg[fac]
	return cur if (_jt(cur) and str(cur.get("fac", "")) == str(fac)) else null


# The canonical Hunter for this battle: {} / null when this battle has no Hunter; otherwise resolves the active
# commander from R.RUN (matching campaign.gd hunterRead) and falls back to Bs["hunter"] only in standalone battles.
static func active_hunter(R) -> Variant:
	var Bs = R.B
	var battle_h = Bs.get("hunter") if Bs is Dictionary else null
	if not (battle_h is Dictionary):
		return null
	var run = R.RUN
	if run is Dictionary:
		var resolved = _run_hunter(run)
		if resolved is Dictionary:
			return resolved
	return battle_h


# the Hunter block: who leads the enemy, aboard what, when he runs, what he adapted to and the weaknesses you found.
# crest is the Hunter faction's crest, a plain value battle.gd loads (and caches) before the call, so nothing here calls
# back into the battle; {} when this battle has no Hunter.
static func hunter_info(R, tables: Dictionary, crest: Texture2D = null) -> Dictionary:
	var Bs = R.B
	var N = active_hunter(R)
	if not N is Dictionary:
		return {}
	var fl = null
	for u in Bs["units"]:
		if _jt(u.get("hunterFlag")):
			fl = u
			break
	var ship := ""
	var state := ""
	if fl != null:
		var T = fl.get("t")
		ship = str(T.get("n", "")) if T is Dictionary else ""
		if ship == "":
			ship = class_label(tables, fl.get("cls", ""))
		if _jt(fl.get("dead")):
			state = "fled" if _jt(fl.get("fled")) else "destroyed"
	var flee := ""
	var Rf = Bs.get("hunterFlee")
	if Rf is Dictionary and _jt(Rf.get("hull")):
		flee = "flees below %d%% hull%s" % [int(round(float(Rf["hull"]) * 100.0)), " with shields down" if _jt(Rf.get("shields")) else ""]
	var ad: Array = []
	var FA = tables.get("HUNTER_ADAPT_FAC", {}).get(str(N.get("fac", "")), {})
	for a in (N.get("adapt") if N.get("adapt") is Array else []):
		var A = tables.get("HUNTER_ADAPT", {}).get(str(a))
		var an := ""
		if A is Dictionary:
			an = str(FA.get(str(a), A.get("n", a))) if FA is Dictionary else str(A.get("n", a))
		elif FA is Dictionary and FA.get("special") is Dictionary and str(FA["special"].get("id", "")) == str(a):
			A = FA["special"]
			an = str(A.get("n", a))
		if A is Dictionary:
			ad.append([an, str(A.get("d", "")), str(A.get("why", ""))])
	var wk: Array = []
	var weak: Array = N["weak"] if N.get("weak") is Array else []
	var seen_w: Array = []
	for w in (N.get("revealed") if N.get("revealed") is Array else []):
		if w in weak and not (w in seen_w):
			seen_w.append(w)
	var battle_h = Bs.get("hunter") if Bs is Dictionary else null
	if battle_h is Dictionary and (is_same(N, battle_h) or (str(N.get("fac", "")) == str(battle_h.get("fac", "")) and str(battle_h.get("name", "")).begins_with(str(N.get("name", ""))))):
		for w in (Bs.get("hunterFound") if Bs.get("hunterFound") is Array else []):
			if w in weak and not (w in seen_w):
				seen_w.append(w)
	for w in seen_w:
		var W = API.hunter_entry(tables.get("HUNTER_WEAK", {}), str(w), N.get("fac"))
		if W is Dictionary:
			wk.append([str(W.get("n", w)), str(W.get("d", ""))])
	var full_name := ("%s %s%s" % [str(N.get("title", "")), str(N.get("name", "")), (" " + str(N.get("epithet"))) if _jt(N.get("epithet")) else ""]).strip_edges()
	return {"name": full_name, "ship": ship, "flee": flee,
		"adapted": ad, "weak": wk, "state": state, "tex": crest}


# the best hit chance among the shown guns in their volley preview; -1 when none of them can fire
static func best_hit(guns: Array, volley: Dictionary) -> int:
	var best := -1
	for i in guns:
		best = maxi(best, int((volley.get(i, {}) as Dictionary).get("hit", -1)))
	return best


# the hover readout's short tag for why this ship cannot be shot now, from battle.gd's _cant_fire_reason words
static func no_shot_tag(reason: String) -> String:
	var r := reason.to_lower()
	if "fired" in r or "reloading" in r or "braced" in r:
		return "NOT READY"
	if "block" in r or "sight" in r:
		return "NO LOS"
	if "arc" in r:
		return "OUT OF ARC"
	if "range" in r or "reach" in r:
		return "OUT OF RANGE"
	return "NO SHOT"


# the small hover readout of one ship (u, its VU entry; d, as drawn): its bars, its best hit chance or why there is none,
# and what a click on it does (verb)
static func hover_info(id: String, u: Dictionary, d: Dictionary, best: int, no_shot: String, verb: String) -> Dictionary:
	return {
		"id": id,
		"name": str(u["name"]),
		"side": str(u["side"]),
		"hunter": bool(u.get("hunter", false)),
		"hp": float(d["hp"]),
		"maxHp": float(u["maxHp"]),
		"shp": float(d.get("shp", _z0(u.get("shp")))),
		"shMax": float(u["shMax"]),
		"best_hit": best,
		"no_shot": no_shot,
		"verb": verb,
	}


# Issue 4129 (#020) / 5151: active hull regeneration and Eclipse reassembly status derived purely from read-only rules data.
static func regen_cue(R, ru, u: Dictionary) -> Dictionary:
	var hull_regen := 0
	var reassembly := false
	var regen_locked := false
	if ru is Dictionary and not _jt(ru.get("dead")) and not _jt(ru.get("isSq")) and not _jt(ru.get("pyre")):
		var base_rate := float(_z0(ru.get("hullRegen")))
		if base_rate > 0.0:
			var mul := float(R.treeRoleMul(ru)) if R != null and R.has_method("treeRoleMul") else 1.0
			var rate := int(round(base_rate * mul)) if mul != 1.0 else int(round(base_rate))
			if rate > 0:
				# rules.gd:1505 skips passive hull repair while regenLock is active; never promise +N/rd while locked.
				if _jt(ru.get("regenLock")) or _jt(u.get("regenLock")):
					regen_locked = true
				else:
					hull_regen = rate
		if R != null and R.has_method("legionCan"):
			reassembly = bool(R.legionCan(ru))
		elif str(ru.get("fac", "")) == "eclipse" and not _jt(ru.get("ripped")) \
				and not _jt(ru.get("reanimated")) and not _jt(ru.get("boss")) \
				and not _jt(ru.get("pflag")) and not _jt(ru.get("flagship")) and not _jt(ru.get("transport")):
			var tpl_re := ru.get("t") is Dictionary and _jt((ru["t"] as Dictionary).get("reanimate"))
			reassembly = tpl_re or _jt(ru.get("reanimate"))
	if u.get("rising") != null:
		reassembly = true
	var tag := ""
	if hull_regen > 0 and reassembly:
		tag = "+%d/rd · RISES" % hull_regen
	elif hull_regen > 0:
		tag = "+%d/rd" % hull_regen
	elif reassembly:
		tag = "RISES"
	var tips := PackedStringArray()
	if hull_regen > 0:
		tips.append("Hull regeneration: restores %d hull at the start of each round." % hull_regen)
	if reassembly:
		tips.append("Eclipse reassembly: if destroyed, this hull reassembles from its wreck next round.")
	return {"hull_regen": hull_regen, "reassembly": reassembly, "regen_locked": regen_locked, "tag": tag, "tip": "\n".join(tips)}


# the pinned card of one of your own ships: u its VU entry, ru its rules unit, d as drawn, code its ShipView code, parts
# its plate sections
static func ship_card_info(id: String, u: Dictionary, ru: Dictionary, d: Dictionary, code: String, parts: Array[Dictionary], tables: Dictionary, R) -> Dictionary:
	var defenses := target_defenses(ru, R)
	var rc := regen_cue(R, ru, u)
	return {
		"id": id,
		"name": str(u["name"]),
		"side": "player",
		"cls": class_label(tables, u["cls"]),
		"code": code,
		"flag": u["flagship"],
		"hunter": false,
		"hp": float(d["hp"]),
		"maxHp": float(u["maxHp"]),
		"sh": d["sh"],
		"shMax": float(u["shMax"]),
		"shp": float(d.get("shp", _z0(u.get("shp")))),
		"arm": defenses.arm, "ev": defenses.ev,
		"sections": parts,
		"damage_summary": section_damage_summary(parts),
		"defenses": defenses.text, "shield_status": shield_status(ru), "section_names": section_names(ru),
		"hull_regen": int(rc["hull_regen"]),
		"reassembly": bool(rc["reassembly"]),
		"regen_locked": bool(rc["regen_locked"]),
		"regen_tag": str(rc["tag"]),
		"regen_tip": str(rc["tip"]),
		"called": {},
		"weapon_odds": [],
		"bearing": 0,
		"can_call": false,
	}


# The aimed enemy's H6-B card: what the bearing guns are expected to take from its shield pool and hull, each gun's row
# (its odds or the reason it cannot fire), the side struck, the line under the card, the Fire call and RETURNS FIRE.
# aim holds what battle.gd knows of the player's aim on it:
#   id the target; u and su the target's and the selected ship's VU entries; foe and ru their rules units; d the target
#   as drawn (hp, sh); code its ShipView code; parts its plate sections; guns the shown volley (_shown_set); shot the
#   planned state or null; volley the volley preview of guns; armed the armed gun (-1 for none); aimed every gun index
#   aimed at any target; planned (a move is planned); burn_line the attack-move summary ("" for none); blocked {reason,
#   text} when no gun bears (the blocker words), else {}; fire the Fire call to action; burning (an attack-move is
#   rehearsed); called the priority pick (called_info)
static func target_info(R, tables: Dictionary, aim: Dictionary) -> Dictionary:
	var tid: String = aim["id"]
	var su: Dictionary = aim["su"]
	var tu: Dictionary = aim["u"]
	var ru = aim["ru"]
	var foe = aim["foe"]
	var d: Dictionary = aim["d"]
	var set: Array = aim["guns"]
	var shot = aim["shot"]
	var volley: Dictionary = aim["volley"]
	var armed: int = aim["armed"]
	var aimed: Array = aim["aimed"]
	var burn_line: String = aim["burn_line"]
	# with a move planned, the odds are read as the ship would stand at the planned hex (the Fire block does the same)
	var gsrc = R.stateView(ru, shot) if shot != null else ru
	var es := 0.0
	var eh := 0.0
	var best := -1
	var best_index := -1
	var gun := ""
	var kind := ""
	var weapon_odds: Array = []
	var lo := 101   # issue 3111 run 2 (Dec 5 verified list item 10): the lowest gun too, and each gun's own chance
	var per_gun: Array = []
	# every gun in the shown volley gets its row (the committed aim can hold more guns than the one armed now), plus
	# the armed gun; with nothing armed, every gun shows its odds or its reason
	var idx: Array = range(su["weapons"].size())
	if armed >= 0:
		idx = set.duplicate()
		if not armed in idx:
			idx.append(armed)
		idx.sort()
	var any_los_block := false
	for i in idx:
		var vw: Dictionary = su["weapons"][i]
		var rw: Dictionary = ru["weapons"][i]
		if i in set and volley.has(i):
			var p: Dictionary = volley[i]
			var w_sh := float(p.get("shield", 0))
			var w_hl := float(p.get("hull", 0))
			es += w_sh
			eh += w_hl
			var w_hit := int(p.get("hit", 0))
			lo = mini(lo, w_hit)
			per_gun.append([str(vw["name"]), w_hit])
			var folded := bool(p.get("folded", false))
			var why_txt := fold_note(p) if folded else str(R.hitWhyText(gsrc, rw, foe, float(w_hit)))
			var gm := gun_marks(R, gsrc, rw, foe, bool(p.get("rear", false)))
			weapon_odds.append({
				"i": int(i),
				"name": str(vw["name"]),
				"kind": str(vw["kind"]),
				"arc": str(vw["arc"]),
				"ready_fire": true,
				"hit": w_hit, "folded": folded,
				"dmg": int(round(w_sh + w_hl)),
				"shots": int(rw["shots"]),
				"dmg_mult": roundi(p["dmgMult"]),
				"why": why_txt, "equation": damage_equation(p),
				"reason": "", "spec": gun_spec(R, gsrc, rw),
				"armed": int(i) == armed,
				"best": false,
				# issue 3999: the card's forecast and marks (target_card.gd forecast_for, the SH and ARM columns)
				"sh_take": w_sh, "hl_take": w_hl,
				"sh_mark": gm.sh, "arm_mark": gm.arm, "sh_tip": gm.sh_tip, "arm_tip": gm.arm_tip,
			})
			if w_hit > best:
				best = w_hit
				best_index = int(i)
				gun = str(vw["name"])
				kind = str(vw["kind"])
		else:
			var reason := ""
			var excluded := false
			var w_range := int(vw["range"])
			var dist := int(round(float(R.hdist(gsrc, foe))))
			if float(_z0(vw.get("off"))) > 0:
				reason = "Offline"
			elif float(_z0(vw.get("cd"))) > 0:
				reason = "Reloading (%d)" % int(vw["cd"])
			elif not vw["ready"]:
				reason = "Not ready (fired)"
			elif vw["kind"] == "flak":
				reason = "Point defense"
			elif bool(su.get("brace_blocks_fire", su.get("braced", false))):
				reason = "Braced"
			elif int(i) in aimed:
				reason = "Aimed elsewhere"
			elif dist > w_range or dist < 1:
				reason = "Out of range (%d hexes, range %d)" % [dist, w_range]
			elif not R.inArc(gsrc, foe, rw["arc"]) and not R.chaserArc(gsrc, rw, foe):
				reason = "Out of arc"
			elif not R.los(gsrc, foe):
				reason = "No line of sight"
				any_los_block = true
			elif not set.is_empty() and not bool(aim.get("burning", false)) and R.canFire(gsrc, rw, foe):
				reason = "Not in volley"
				excluded = true
			else:
				reason = "Cannot fire"
			weapon_odds.append({
				"i": int(i),
				"name": str(vw["name"]),
				"kind": str(vw["kind"]),
				"arc": str(vw["arc"]),
				"ready_fire": false,
				"excluded": excluded,
				"hit": -1,
				"dmg": 0,
				"why": "",
				"reason": reason, "spec": gun_spec(R, gsrc, rw),
				"armed": int(i) == armed,
				"best": false,
			})
	for wo in weapon_odds:
		if bool(wo.get("ready_fire", false)) and int(wo["i"]) == best_index:
			wo["best"] = true
	var shields := int(round(es))
	var hull := int(round(eh))
	var total := shields + hull
	var quad := int(volley[best_index].get("quad", -1)) if best_index >= 0 and volley.has(best_index) else -1
	if quad < 0:
		quad = int(R.shieldQuad(foe, gsrc))
	var line := ""
	var los_blocked := false
	var los_text := ""
	if set.is_empty():
		var blocked: Dictionary = aim["blocked"]
		var raw_reason := str(blocked.get("reason", ""))   # main's wording (issue 3111): blockers read from the planned hex too
		line = "[color=#a7b09d]0 damage. %s[/color]" % raw_reason
		los_blocked = any_los_block or bool(blocked.get("any", false))
		los_text = str(blocked.get("text", "")) if los_blocked else raw_reason
	else:
		if set.size() == 1 and volley[set[0]].get("folded", false):
			line = fold_note(volley[set[0]])
		elif burn_line != "":
			line = "In reach after a " + burn_line + "."
		else:
			var who := ("Both guns in arc" if set.size() == 2 else ("%d guns in arc" % set.size() if set.size() > 2 else "The gun in arc"))
			line = "%s%s: about %d damage" % [who, " from the planned hex" if bool(aim["planned"]) else "", total]
			line += ": %d to shields, %d to hull." % [shields, hull] if shields > 0 else ", all to hull."
	var parts: Array[Dictionary] = aim["parts"]
	var fire: Dictionary = aim["fire"]
	var defenses := target_defenses(foe, R)
	var rc := regen_cue(R, foe, tu)
	return {"id": tid, "side": "enemy", "cls": class_label(tables, tu["cls"]), "code": aim["code"],
		"name": str(tu["name"]), "flag": tu["flagship"], "hunter": bool(tu.get("hunter", false)),
		"hp": float(d["hp"]), "maxHp": float(tu["maxHp"]), "sh": d["sh"], "shMax": float(tu["shMax"]), "shp": float(_z0(tu.get("shp"))),
		"arm": defenses.arm, "ev": defenses.ev, "sections": parts,
		"damage_summary": section_damage_summary(parts),
		"shield_status": shield_status(foe), "section_names": section_names(foe), "trait": faction_tip(foe, R),
		"defenses": defenses.text, "exp_hull": hull, "exp_shields": shields, "line": line, "burn_line": burn_line,
		"los_blocked": los_blocked, "los_text": los_text, "weapon_odds": weapon_odds,
		"fire": fire, "can_call": not fire.is_empty() and not bool(aim["burning"]),
		"planned": bool(aim["planned"]), "bearing": set.size(), "hit": best, "hit_lo": lo if lo <= 100 else best, "per_gun": per_gun,
		"gun_index": best_index, "gun": gun, "kind": kind,
		"quad": quad, "called": aim["called"],
		"hull_regen": int(rc["hull_regen"]), "reassembly": bool(rc["reassembly"]), "regen_locked": bool(rc["regen_locked"]),
		"regen_tag": str(rc["tag"]), "regen_tip": str(rc["tip"]),
		"returns": returns_fire(R, foe, ru, shot, tu)}


# Issue 3999: how one gun does against this target's shield and against its armour, as the H6-B card's shape marks
# (full, part or stop: t3_kit.gd MARK_*) and the words for the row's tips, each a clause target_card.gd joins into a sentence.
#   vs shield  full: no shield is up, or the gun mostly passes it (pierce 50% or more) or ion strips it (x2 or more);
#              part: some passes (any pierce, or ion); stop: the pool catches the hull damage until it is down.
#   vs armour  the plate's cut from a hull hit, halved from the rear: full under 10%, part under 25%, stop from 25%.
# Read-only rules reads (the same ones the volley preview makes).
static func gun_marks(R, src, w: Dictionary, foe, rear: bool) -> Dictionary:
	var out := {}
	var pierce := clampf(float(R._expected_pierce(src, w)), 0.0, 1.0)
	var ion := float(R.ionVs(src, w, foe))
	if float(_z0(foe.get("shp"))) <= 0.0:
		out["sh"] = &"full"
		out["sh_tip"] = "no shield is up"
	elif pierce >= 0.5 or ion >= 2.0:
		out["sh"] = &"full"
		out["sh_tip"] = ("%d%% of its damage passes the shield" % roundi(pierce * 100.0)) if pierce >= 0.5 else ("ion hits the shield at x%.1f" % ion)
	elif pierce > 0.0 or ion > 1.0:
		out["sh"] = &"part"
		out["sh_tip"] = ("%d%% of its damage passes the shield" % roundi(pierce * 100.0)) if pierce > 0.0 else ("ion hits the shield at x%.1f" % ion)
	else:
		out["sh"] = &"stop"
		out["sh_tip"] = "the shield catches it until it breaks"
	var a := clampf(float(R.hitArmor(src, w, foe)) * (0.5 if rear else 1.0), 0.0, 1.0)
	out["arm"] = &"full" if a < 0.10 else (&"part" if a < 0.25 else &"stop")
	out["arm_tip"] = "armor cuts %d%% of each hull hit%s" % [roundi(a * 100.0), " (halved from the rear)" if rear else ""]
	return out


# One gun as the hover draws it, with this ship's own changes in it. Reads the rules, changes nothing.
static func gun_spec(R, src, w: Dictionary) -> Dictionary:
	var mul := float(src["dmg"]) if _jt(src.get("dmg")) else 1.0
	var best := float(w["r"] if w.get("opt") == null else w["opt"]) + float(_z0(R.g(src.get("fx"), "longAim")))   # as rules.gd nearRangeCost
	return {"name": str(w.get("n", "")), "kind": str(w.get("k", "")), "arc": str(w.get("arc", "T")),
		"shots": int(w["shots"]), "dmg": roundi(float(w["dmg"]) * mul),
		"range": int(w["r"]), "best": clampi(roundi(best), 1, int(w["r"])),
		"cd": int(_z0(w.get("cd"))), "pierce": roundi(float(R._expected_pierce(src, w)) * 100.0),
		"plate": roundi(float(R.gunPierce(src, w)) * 100.0), "ion": float(R.ionOf(src, w)),
		"burn": _jt(w.get("ignite")), "acid": _jt(w.get("acid")), "stop": _jt(w.get("rockets")),
		"guard": maxi(0, FLAK_GUARD - int(_z0(src.get("treeFlakDown")))) if str(w.get("k", "")) == "flak" else 0}


# A gun's row (the Orders deck's or the target card's) as its hover: the spec and one line, why the gun cannot fire ("blocked") or
# else what a click on the row does. Empty for a row with no spec.
static func gun_hover(gun: Dictionary, act: String) -> Dictionary:
	if not gun.has("spec"):
		return {}
	var out_of_volley := bool(gun.get("excluded", false))
	var flak: bool = gun.spec.kind == "flak"
	var why := str(gun.get("reason", gun.get("why", "")))
	var stop := why.get_slice(" (", 0).to_lower()
	if str(gun.get("why", "")).begins_with(FOLD_NOTE):
		stop = FOLD_NOTE.get_slice(" · ", 1)
	elif stop.begins_with("reloading"):   # the rounds left, which are not the full reload the spec draws
		stop = "reloading, %d round%s left" % [why.to_int(), "" if why.to_int() == 1 else "s"]
	elif stop in ["fired", "not ready"]:   # the battle says this of a braced or disarmed ship too, whose guns never fired
		stop = "not ready to fire"
	elif stop != "offline" and (flak or out_of_volley or int(gun.get("hit", -1)) >= 0 or stop in ["", "ready"]):
		stop = ""
	var clicks := {"arm": "Click to aim all guns" if gun.get("armed", false) else "Click to aim this gun alone",
		"toggle_weapon": "Click to add it back" if out_of_volley else "Click to remove"}
	var line: String = "" if flak and stop == "" else (clicks.get(act, "") if stop == "" else stop.left(1).to_upper() + stop.substr(1))
	return gun.spec.merged({"line": line, "blocked": stop != ""})


# The gun under a part of the target card, as the last argument of its hover_tip: none where that part is not a gun's row.
static func row_gun(rows: Array, hit: Dictionary) -> Array:
	return rows.filter(func(wo: Dictionary) -> bool: return wo.has("spec") and wo.i == hit.get("wrow")).map(func(wo: Dictionary) -> Dictionary: return gun_hover(wo, hit.act))


# Issue 3999: RETURNS FIRE on the H6-B card. The target's own guns that will be ready on its next turn (the threat map's
# test: not flak, offline and reload at most 1) and that reach where your ship will stand (the planned spot, else where it
# is) from where the target stands now (range, arc, line of sight: rules inReach): the best by hit chance, its expected
# damage there (previewVolley), and how many bear. Empty when none does. tv is the target's VU entry (its gun names).
# Read-only rules reads.
static func returns_fire(R, foe, ru, st, tv: Dictionary) -> Dictionary:
	if foe == null or ru == null or bool(_z0(foe.get("dead"))):
		return {}
	var me = R.stateView(ru, st) if st != null else ru
	var best_wi := -1
	var best_hit := -1.0
	var n := 0
	var ws: Array = foe["weapons"]
	for wi in ws.size():
		var w: Dictionary = ws[wi]
		if str(w.get("k", "")) == "flak" or not R.le(w.get("off"), 1) or not R.le(w.get("cdLeft"), 1):
			continue
		if not R.inReach(foe, w, me):
			continue
		n += 1
		var h := float(R.hitChance(foe, w, me))
		if h > best_hit:
			best_hit = h
			best_wi = wi
	if best_wi < 0:
		return {}
	var pv: Dictionary = R.previewVolley(foe, [best_wi], me)
	var shot: Dictionary = pv.get(best_wi, {})
	var dmg := float(shot.get("shield", 0.0)) + float(shot.get("hull", 0.0))
	var gname := str(ws[best_wi].get("n", ws[best_wi].get("name", "")))
	if tv.has("weapons") and best_wi < (tv["weapons"] as Array).size():
		gname = str(tv["weapons"][best_wi].get("name", gname))
	return {"wi": best_wi, "gun": gname, "hit": roundi(float(shot.get("hit", best_hit))), "dmg": roundi(dmg), "guns": n}


# Issue 2033: what the target bar's priority pick shows: the pick (sec), each section and whether it can still be called,
# and the aim cost and crit bonus from the rules' table. Empty when the target has no sections (strike craft).
static func called_info(R, foe, sec: String) -> Dictionary:
	if foe == null or _jt(foe.get("isSq")) or not (foe.get("sec") is Dictionary):
		return {}
	var secs: Array = []
	for k in R.CALLED_SECS:
		secs.append({"id": k, "name": CALLED_NAME[k], "ok": R.calledOk(foe, k)})
	return {"sec": sec, "secs": secs, "aim": int(R.calledAim()), "crit": R.calledCrit()}
