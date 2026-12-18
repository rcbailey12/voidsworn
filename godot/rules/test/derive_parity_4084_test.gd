# Issue 4084 (Tech Debt Wave 1B): derive() parity sweep. rules.gd (the battle) and campaign.gd (the run) each keep their
# own derive(): a ship's hull, shields, armour, speed, guns and summed effects from its hull, Mark, modules, captain perks,
# the flagship Aspect, relics, the admiral (and capstone Mastery), protocols (boons) at each rarity and an eaten core.
# Wave 3 plans to merge them into one rules/derive.gd; this check is the ground truth for that merge.
#   godot --headless --path godot --script res://rules/test/derive_parity_4084_test.gd
# It compares C.derive and R.derive field by field on the same run and ship. Its coverage is deterministic:
#   A. one input at a time, on every hull: Mark 1 to 3 and a missing Mark; each module; each perk; each Aspect on the
#      flagship and on another ship; each relic; each admiral at Mastery 0, I and III; each protocol at each rarity; each
#      eaten core and a core with no CORE_EAT_FX row. So every hull meets every module, perk, Aspect, protocol x rarity, ...
#   P. pairs inside the families a ship or run holds more than one of: every pair of modules, of perks and of relics on
#      every hull (136 + 91 + 276 pairs on 52 hulls), and every pair of two different protocols at any two rarities (17296
#      pairs, the hull turning with the pair)
#   B. pairwise: one row per hull x protocol x rarity (52 x 188), each also carrying a Mark, module, perk, Aspect (on or
#      off the flagship), relic, admiral, Mastery level and eaten core, spread so that any two values from any two of those
#      ten families meet in at least one row (45 family pairs, 40242 value pairs today). The run counts the pairs that met
#      and fails if one is missing. Each row adds a second module, perk, relic and protocol for depth.
#   C. every hull x rarity x Aspect with every module, perk, relic and protocol at once, one copy of each; the run reports
#      how many FX_CAPS caps the summed effects reach there: 29 of 76 on main 0e1414b25, 11 of them passed so the cap
#      changes the value. The other 47 are not reached by one copy of everything, so stacked copies are needed to test them
#   D. 3000 seeded random ships and runs (RandomNumberGenerator seed 4084): up to 4 modules, 3 perks, 6 relics, 8 protocols
#   R. hand-picked mid-campaign loadouts of four to seven inputs besides the hull, none summing an effect to its FX_CAPS
#      cap (REGRESSION below)
#   E. the helpers derive stands on: protocol effects (boon_fx against the BOON_FX table) for every protocol and rarity,
#      fleetFxList, runFx, coreEatFx, factionOfTpl, wName, nameWeapons, mkWeapon and lockerSpeed
# Why not every combination: one value per family alone is 52 x 4 x 17 x 14 x 12 x 24 x 24 x 4 x 188 x 8, about 2 x 10^12
# ships, before sets of modules, perks, relics and protocols. derive() sums each input's effects and caps the sums, so a
# divergence comes from one input (A), from two inputs meeting (P, B) or from the caps under load (C); D samples deeper
# mixes and R pins mid-campaign ships where no cap can hide a small delta. The whole check runs in about 19 s on Ryan's PC and must stay under 45 s (it prints its time by section).
# Equality is strict: the same keys on both sides (a key holding null on one side only is a difference), the same type and
# the same value, all the way down. The one reviewed exception is INT_FLOAT_ALLOWED below.
# ALLOWED is the reviewed baseline of intentional divergences, keyed "<input>|<field>" with a reason each. It is empty:
# the sweep found no divergence on main 0e1414b25. A divergence it does not cover fails, an entry that no case needs
# fails as stale, and a case whose divergence an entry covers must agree again once that input is taken out, so an entry
# can never hide a second, unreviewed difference. A hull cannot be taken out of a case, so a hull:<id> entry is checked
# against the bare hull instead: the field must differ there too, along the same paths. A self-test plants divergences
# first and fails the run if the sweep misses one.
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "unused_variable", "return_value_discarded", "integer_division")
const RulesScript = preload("res://rules/rules.gd")
const CampaignScript = preload("res://campaign/campaign.gd")
const JSM = preload("res://rules/jsm.gd")
const SEED := 4084
const RANDOM_CASES := 3000
# "<input>|<field>" -> reason. Inputs are named as the failure lines list them: hull:<id>, mk:<n>, mod:<id>, perk:<id>,
# aspect:<id> (on the flagship), aspect_off:<id>, relic:<id>, adm:<id>:m<0 to 3>, boon:<id>:<rarity>, core:<id>;
# a helper row's input is its label, helper:<name>:<argument>. Fields are derive()'s keys (maxHp, shMax, fx, weapons, ...).
const ALLOWED := {}
# Reviewed int against float: rules.gd boon_fx() writes these protocol effects as GDScript int literals; campaign.gd reads
# the same protocols from campaign_tables.json BOON_FX (JSON numbers are floats) and its sumFx casts to float. A key some
# float source also feeds (a module, another protocol) sums to a float in both, so the gap shows only where these protocols
# are its sole source. Here, and only here, an int in rules.gd against a float of the same value in campaign.gd passes;
# the other direction, another value or any other path fails. Paths are "fx.<key>", in derive()'s fx and in every helper
# that returns effects. An entry no case needs fails as stale.
const INT_FLOAT_ALLOWED := {
	"fx.bastion": "d_bastion writes bastion 1 as an int literal in rules.gd boon_fx()",
	"fx.broodTithe": "h_brood writes broodTithe 1 as an int literal in rules.gd boon_fx()",
	"fx.chainBoom": "L_ember writes chainBoom 40 as an int literal in rules.gd boon_fx() (e_chain's jsround is a float)",
	"fx.chainFire": "e_chain writes chainFire 1 or 0 as an int literal in rules.gd boon_fx()",
	"fx.critSys": "a_crit writes critSys 1 as an int literal in rules.gd boon_fx()",
	"fx.endless": "L_hunger writes endless 1 as an int literal in rules.gd boon_fx()",
	"fx.ev": "r_burn writes ev 10, 6 or 0 as an int literal in rules.gd boon_fx() (s_ev's jsround is a float)",
	"fx.fireDmg": "d_inferno writes fireDmg 4 as an int literal in rules.gd boon_fx() (e_kindle's jsround is a float)",
	"fx.fireLong": "d_inferno writes fireLong 1 as an int literal in rules.gd boon_fx()",
	"fx.hangar": "h_hatch and L_hunger write hangar 1 and 2 as int literals in rules.gd boon_fx()",
	"fx.ionLance": "d_ionlance writes ionLance 1 as an int literal in rules.gd boon_fx()",
	"fx.lanceRange": "a_long writes lanceRange 1 or 0 as an int literal in rules.gd boon_fx()",
	"fx.lanceSure": "L_star writes lanceSure 1 as an int literal in rules.gd boon_fx()",
	"fx.lastStand": "L_iron writes lastStand 1 as an int literal in rules.gd boon_fx()",
	"fx.lineEv": "i_line writes lineEv 5 or 0 as an int literal in rules.gd boon_fx()",
	"fx.momCrit": "d_hunter writes momCrit 25 as an int literal in rules.gd boon_fx()",
	"fx.pyre": "e_hunt writes pyre 1 as an int literal in rules.gd boon_fx()",
	"fx.ramGuard": "d_jugg and L_rook write ramGuard 1 as an int literal in rules.gd boon_fx() (r_prow's 0.5 is a float)",
	"fx.spareWings": "h_hatch writes spareWings 2, 1 or 0 as an int literal in rules.gd boon_fx()",
	"fx.speed": "r_burn writes speed 2 or 1 as an int literal in rules.gd boon_fx()",
	"fx.stormRegen": "L_storm writes stormRegen 1 as an int literal in rules.gd boon_fx() (s_regen's is a float)",
	"fx.torpCd": "e_reload writes torpCd 1 as an int literal in rules.gd boon_fx()",
	"fx.torpPct": "e_reload writes torpPct 0 as an int literal below rarity 1.5 in rules.gd boon_fx() (e_war's is a float)",
	"fx.wallBrace": "i_wall writes wallBrace 1 as an int literal in rules.gd boon_fx()",
}
# Section R (review round 3, issue 4084): mid-campaign ships whose effect sums stay under every FX_CAPS cap, so a small
# delta in a sum cannot hide behind a cap as it can in section C. The first is the review's own: penitent with auspex,
# the broad perk, the admiral Aspect on the flagship and i_broad at rarity 0. Before it, only section C's everything-at-once
# row held all five, so a delta keyed to this exact loadout (the review planted aim 20 against 21) went unseen. The rest
# are one per faction. The run fails if an id here is missing from the tables, or if two or more of a loadout's inputs
# ever sum an effect to its cap.
const REGRESSION := [
	{"tpl": "penitent", "mods": ["auspex"], "perks": ["broad"], "aspect": "admiral", "flag": true, "boons": [["i_broad", 0]]},
	{"tpl": "harrow", "mk": 2, "mods": ["auspex", "loaders"], "perks": ["gunnery"], "admiral": "vex", "mastery": 1,
		"boons": [["i_broad", 1], ["a_aim", 0]]},
	{"tpl": "h_interdictor", "mk": 2, "mods": ["capacitor"], "perks": ["deflector"], "aspect": "storm", "flag": true,
		"admiral": "vorn", "boons": [["s_cap", 1]]},
	{"tpl": "c_reaver", "mk": 2, "mods": ["prow"], "perks": ["ironhull"], "aspect": "ram", "flag": true, "admiral": "grax",
		"relics": ["ram"], "boons": [["r_mom", 0]]},
	{"tpl": "b_brood", "mods": ["hangar"], "perks": ["wing"], "aspect": "hive", "flag": true, "admiral": "matriarch",
		"boons": [["h_chitin", 1]], "core": "hunger"},
	{"tpl": "i_song", "mk": 2, "mods": ["crystal"], "perks": ["lanceadept"], "aspect": "lancer", "flag": true,
		"admiral": "vaelen", "mastery": 1, "boons": [["a_lance", 0]]},
	{"tpl": "d_harvester", "mk": 3, "mods": ["regen"], "perks": ["stubborn"], "aspect": "bulwark", "flag": false,
		"admiral": "nekhet", "relics": ["phylactery"], "boons": [["e_war", 0]]},
]
# Section B: each family's value in a row is (hull index + _mix(row, salt)) % family size. The salts were searched so that
# every pair of values meets; the run counts the pairs again, so a table change that breaks the cover fails loudly (raise
# the failing family's salt until it passes).
const B_FAMILIES := ["hull", "boon", "mk", "mod", "perk", "aspect", "relic", "adm", "mastery", "core"]
const B_SALTS := {"mk": 1, "mod": 2, "perk": 3, "aspect": 4, "relic": 5, "adm": 6, "mastery": 7, "core": 8,
	"mod2": 9, "perk2": 10, "relic2": 11, "boon2": 12}

var R
var C
var allowed: Dictionary = ALLOWED.duplicate()
var used := {}            # allowlist key -> cases it explained
var int_float_used := {}  # INT_FLOAT_ALLOWED path -> comparisons it passed
var failures: Array = []  # unexplained divergences, as printable lines
var cases := 0
var helper_checks := 0
var b_pairs := [0, 0]     # section B: value pairs met, value pairs needed
var caps_reached := {}    # section C: FX_CAPS keys the summed effects reach (measurement only)
var caps_passed := {}     # section C: FX_CAPS keys the summed effects pass, so the cap changes the value
var L := {}               # sorted id lists: hulls, mods, perks, asps, relics, adms, boons, cores


func _show(v) -> String:
	return JSM.canon(v, "", {}, true).substr(0, 80)


# 32-bit integer mix for section B. Every product stays under 2^53, so it gives the same numbers on every platform and
# in the Node search that chose the salts (_init checks three known values).
static func _mix(j: int, salt: int) -> int:
	var h := ((j * 64 + salt) * 2654435761) % 4294967296
	h = h ^ (h >> 16)
	h = (h * 40503) % 4294967296
	return h ^ (h >> 13)


# ---------------------------------------------------------------- strict comparison (rules.gd value first)
# Records path -> what differs: a key only one side has (even when it holds null), a different length, a different type
# (an int against an equal float passes only on an INT_FLOAT_ALLOWED path, rules.gd int and campaign.gd float) or a
# different value.
func _strict(path: String, a, b, found: Dictionary) -> void:
	var ta := typeof(a); var tb := typeof(b)
	if ta == TYPE_DICTIONARY and tb == TYPE_DICTIONARY:
		for k in a:
			if b.has(k): _strict(path + "." + str(k), a[k], b[k], found)
			else: found[path + "." + str(k)] = "only rules.gd has the key (%s)" % _show(a[k])
		for k in b:
			if not a.has(k): found[path + "." + str(k)] = "only campaign.gd has the key (%s)" % _show(b[k])
		return
	if ta == TYPE_ARRAY and tb == TYPE_ARRAY:
		if a.size() != b.size():
			found[path] = "%d entries against %d" % [a.size(), b.size()]
			return
		for i in a.size(): _strict("%s[%d]" % [path, i], a[i], b[i], found)
		return
	if ta != tb:
		if ta == TYPE_INT and tb == TYPE_FLOAT and float(a) == b and INT_FLOAT_ALLOWED.has(path):
			int_float_used[path] = int(int_float_used.get(path, 0)) + 1
			return
		found[path] = "%s %s against %s %s" % [type_string(ta), _show(a), type_string(tb), _show(b)]
		return
	if a != b: found[path] = "%s against %s" % [_show(a), _show(b)]


func _say(found: Dictionary, paths: Array) -> String:
	var parts := PackedStringArray()
	for p in paths.slice(0, 3): parts.append("%s: %s" % [p, found[p]])
	return "; ".join(parts) + (" (and %d more)" % (paths.size() - 3) if paths.size() > 3 else "")


# field -> [detail, sorted paths] for every top-level field the two results do not share strictly
func _compare(a: Dictionary, b: Dictionary) -> Dictionary:
	var out := {}
	var keys := {}
	for k in a: keys[k] = true
	for k in b: keys[k] = true
	for k in keys:
		var found := {}
		if a.has(k) and b.has(k): _strict(str(k), a[k], b[k], found)
		else: found[str(k)] = "only %s has the field" % ("rules.gd" if a.has(k) else "campaign.gd")
		if not found.is_empty():
			var paths: Array = found.keys(); paths.sort()
			out[k] = [_say(found, paths), paths]
	return out


# ---------------------------------------------------------------- one case: a spec of inputs, turned into a run and a ship
func _spec(tpl: String) -> Dictionary:
	return {"tpl": tpl, "mk": 1, "mods": [], "perks": [], "aspect": null, "flag": false, "relics": [], "admiral": "",
		"mastery": 0, "boons": [], "core": null}


func _run_of(sp: Dictionary) -> Dictionary:
	var boons := []
	for b in sp["boons"]: boons.append({"id": b[0], "r": b[1]})
	return {"relics": sp["relics"].duplicate(), "admiral": sp["admiral"], "boons": boons, "aspect": sp["aspect"],
		"flagUid": "s1" if sp["flag"] else "s2", "eatenCore": sp["core"],
		"lineage": {"capstone": 0, "mastery": sp["mastery"]} if sp["mastery"] > 0 else null}


func _ship_of(sp: Dictionary) -> Dictionary:
	var s := {"uid": "s1", "tpl": sp["tpl"], "mods": sp["mods"].duplicate(), "cap": {"perks": sp["perks"].duplicate()}}
	if sp["mk"] != null: s["mk"] = sp["mk"]
	return s


func _inputs(sp: Dictionary) -> Array:
	var o := ["hull:" + sp["tpl"]]
	if sp["mk"] != 1: o.append("mk:" + ("none" if sp["mk"] == null else str(sp["mk"])))
	for m in sp["mods"]: o.append("mod:" + m)
	for p in sp["perks"]: o.append("perk:" + p)
	if sp["aspect"] != null: o.append(("aspect:" if sp["flag"] else "aspect_off:") + sp["aspect"])
	for r in sp["relics"]: o.append("relic:" + r)
	if sp["admiral"] != "": o.append("adm:%s:m%d" % [sp["admiral"], sp["mastery"]])
	for b in sp["boons"]: o.append("boon:%s:%d" % [b[0], b[1]])
	if sp["core"] != null: o.append("core:" + sp["core"])
	return o


# The spec with one input taken out. A hull is never passed here: there is no ship without one, so _judge checks a
# hull:<id> entry against the bare hull instead.
func _without(sp: Dictionary, input: String) -> Dictionary:
	var o := sp.duplicate(true)
	var kind := input.split(":")[0]
	var id := input.split(":")[1] if input.contains(":") else ""
	match kind:
		"hull": push_error("derive parity: _without cannot take a hull out (%s)" % input)
		"mk": o["mk"] = 1
		"mod": o["mods"].erase(id)
		"perk": o["perks"].erase(id)
		"aspect", "aspect_off": o["aspect"] = null; o["flag"] = false
		"relic": o["relics"].erase(id)
		"adm": o["admiral"] = ""; o["mastery"] = 0
		"boon": o["boons"] = o["boons"].filter(func(b): return "boon:%s:%d" % [b[0], b[1]] != input)
		"core": o["core"] = null
	return o


func _diff(sp: Dictionary) -> Dictionary:
	R.RUN = _run_of(sp); C.RUN = _run_of(sp)
	return _compare(R.derive(_ship_of(sp)), C.derive(_ship_of(sp)))


func _subset(paths: Array, of: Array) -> bool:
	for p in paths:
		if not of.has(p): return false
	return true


# Compare one case. Each divergent field must be covered by an ALLOWED entry for one of the case's inputs, and the case
# with every covering input taken out must agree, so an entry never covers a second difference. Returns unexplained lines.
func _judge(label: String, sp: Dictionary) -> Array:
	cases += 1
	var diffs := _diff(sp)
	if diffs.is_empty(): return []
	var bad: Array = []
	var cover := {}   # covering input -> the fields its entries cover
	var ins := _inputs(sp)
	for field in diffs:
		var hit := ""
		for input in ins:
			if allowed.has(input + "|" + field): hit = input; break
		if hit == "":
			var named := ", ".join(ins.slice(0, 12)) + (", ..." if ins.size() > 12 else "")
			bad.append("%s [inputs %s]: %s differs: %s" % [label, named, field, diffs[field][0]])
		else:
			if not cover.has(hit): cover[hit] = []
			cover[hit].append(field)
			used[hit + "|" + field] = int(used.get(hit + "|" + field, 0)) + 1
	if not bad.is_empty() or cover.is_empty(): return bad
	var clean := sp
	var hull_fields := {}
	for input in cover:
		if str(input).begins_with("hull:"):
			for f in cover[input]: hull_fields[f] = true
		else:
			clean = _without(clean, input)
	var bare := _diff(_spec(sp["tpl"])) if not hull_fields.is_empty() else {}
	for field in hull_fields:
		if not bare.has(field):
			bad.append("%s: ALLOWED hull:%s|%s covers a difference the bare hull does not make" % [label, sp["tpl"], field])
	var rest := _diff(clean)
	for field in rest:
		if hull_fields.has(field) and bare.has(field) and _subset(rest[field][1], bare[field][1]): continue
		bad.append("%s: %s still differs with %s taken out (%s), so an ALLOWED entry is hiding another difference" % [
			label, field, ", ".join(cover.keys()), rest[field][0]])
	return bad


func _case(label: String, sp: Dictionary) -> void:
	failures.append_array(_judge(label, sp))


# ---------------------------------------------------------------- the sweep
func _section_a() -> void:
	for h in L.hulls:
		_case("A " + h, _spec(h))
		for mk in [null, 2, 3]:
			var sp := _spec(h); sp["mk"] = mk; _case("A %s mk %s" % [h, str(mk)], sp)
		for m in L.mods:
			var sp := _spec(h); sp["mods"] = [m]; _case("A %s mod %s" % [h, m], sp)
		for p in L.perks:
			var sp := _spec(h); sp["perks"] = [p]; _case("A %s perk %s" % [h, p], sp)
		for a in L.asps:
			for flag in [true, false]:
				var sp := _spec(h); sp["aspect"] = a; sp["flag"] = flag; _case("A %s aspect %s flag %s" % [h, a, str(flag)], sp)
		for rl in L.relics:
			var sp := _spec(h); sp["relics"] = [rl]; _case("A %s relic %s" % [h, rl], sp)
		for ad in L.adms:
			for ms in [0, 1, 3]:
				var sp := _spec(h); sp["admiral"] = ad; sp["mastery"] = ms; _case("A %s admiral %s mastery %d" % [h, ad, ms], sp)
		for b in L.boons:
			for r in 4:
				var sp := _spec(h); sp["boons"] = [[b, r]]; _case("A %s boon %s r%d" % [h, b, r], sp)
		for c in L.cores + ["no_row"]:
			var sp := _spec(h); sp["core"] = c; _case("A %s core %s" % [h, c], sp)


func _section_p() -> void:
	for h in L.hulls:
		for fam in [["mods", L.mods], ["perks", L.perks], ["relics", L.relics]]:
			var list: Array = fam[1]
			for x in list.size():
				for y in range(x + 1, list.size()):
					var sp := _spec(h); sp[fam[0]] = [list[x], list[y]]
					_case("P %s %s %s %s" % [h, fam[0], list[x], list[y]], sp)
	var nbr: int = L.boons.size() * 4
	var k := 0
	for x in nbr:
		for y in range(x + 1, nbr):
			if x / 4 == y / 4: continue   # one protocol twice is not a run
			var sp := _spec(L.hulls[k % L.hulls.size()]); k += 1
			sp["boons"] = [[L.boons[x / 4], x % 4], [L.boons[y / 4], y % 4]]
			_case("P %s protocols %s r%d %s r%d" % [sp["tpl"], L.boons[x / 4], x % 4, L.boons[y / 4], y % 4], sp)


func _section_b() -> void:
	var asp_flag: Array = []
	for a in L.asps:
		asp_flag.append([a, true]); asp_flag.append([a, false])
	var vals := {"hull": L.hulls, "boon": range(L.boons.size() * 4), "mk": [null, 1, 2, 3], "mod": L.mods, "perk": L.perks,
		"aspect": asp_flag, "relic": L.relics, "adm": L.adms, "mastery": [0, 1, 2, 3], "core": L.cores + [null, "no_row"]}
	var n := {}
	for f in vals: n[f] = vals[f].size()
	var nf := B_FAMILIES.size()
	var met := {}
	var v := []; v.resize(nf)
	for hi in n["hull"]:
		for j in n["boon"]:
			v[0] = hi; v[1] = j
			for x in range(2, nf): v[x] = (hi + _mix(j, B_SALTS[B_FAMILIES[x]])) % n[B_FAMILIES[x]]
			for x in nf:
				for y in range(x + 1, nf): met[((x * 16 + y) * 256 + v[x]) * 256 + v[y]] = true
			var boon: String = L.boons[int(j) / 4]; var r: int = int(j) % 4
			var sp := _spec(L.hulls[hi])
			sp["mk"] = vals["mk"][v[2]]
			sp["mods"] = [L.mods[v[3]]]
			sp["perks"] = [L.perks[v[4]]]
			sp["aspect"] = asp_flag[v[5]][0]; sp["flag"] = asp_flag[v[5]][1]
			sp["relics"] = [L.relics[v[6]]]
			sp["admiral"] = L.adms[v[7]]; sp["mastery"] = vals["mastery"][v[8]]
			sp["core"] = vals["core"][v[9]]
			sp["boons"] = [[boon, r]]
			# a second module, perk, relic and protocol, for depth (not part of the pair count)
			var m2: String = L.mods[(hi + _mix(j, B_SALTS["mod2"])) % n["mod"]]
			if not sp["mods"].has(m2): sp["mods"].append(m2)
			var p2: String = L.perks[(hi + _mix(j, B_SALTS["perk2"])) % n["perk"]]
			if not sp["perks"].has(p2): sp["perks"].append(p2)
			var r2: String = L.relics[(hi + _mix(j, B_SALTS["relic2"])) % n["relic"]]
			if not sp["relics"].has(r2): sp["relics"].append(r2)
			var b2: String = L.boons[_mix(j, B_SALTS["boon2"]) % L.boons.size()]
			if b2 != boon: sp["boons"].append([b2, (r + 1) % 4])
			_case("B %s boon %s r%d" % [L.hulls[hi], boon, r], sp)
	var need := 0
	for x in nf:
		for y in range(x + 1, nf): need += int(n[B_FAMILIES[x]]) * int(n[B_FAMILIES[y]])
	b_pairs = [met.size(), need]
	if met.size() == need: return
	for x in nf:
		for y in range(x + 1, nf):
			for a in n[B_FAMILIES[x]]:
				for b in n[B_FAMILIES[y]]:
					if not met.has(((x * 16 + y) * 256 + a) * 256 + b):
						failures.append("B: %d of %d value pairs met; first missing: %s %s with %s %s (raise B_SALTS for %s)" % [
							met.size(), need, B_FAMILIES[x], str(vals[B_FAMILIES[x]][a]), B_FAMILIES[y], str(vals[B_FAMILIES[y]][b]),
							B_FAMILIES[y]])
						return


# derive()'s summed effects for a spec with the FX_CAPS caps lifted (rules.gd; both ports cap with the same min())
func _raw_fx(sp: Dictionary) -> Dictionary:
	var caps: Dictionary = R.TB.FX_CAPS
	R.RUN = _run_of(sp); R.TB.FX_CAPS = {}
	var raw: Dictionary = R.derive(_ship_of(sp))["fx"]
	R.TB.FX_CAPS = caps
	return raw


func _section_c() -> void:
	var caps: Dictionary = R.TB.FX_CAPS
	for hi in L.hulls.size():
		for r in 4:
			for a in L.asps:
				var sp := _spec(L.hulls[hi])
				sp["mk"] = 3; sp["mods"] = L.mods.duplicate(); sp["perks"] = L.perks.duplicate()
				sp["aspect"] = a; sp["flag"] = true; sp["relics"] = L.relics.duplicate()
				sp["admiral"] = L.adms[hi % L.adms.size()]; sp["mastery"] = 3
				sp["boons"] = L.boons.map(func(b): return [b, r])
				sp["core"] = L.cores[hi % L.cores.size()]
				_case("C %s every input r%d aspect %s" % [L.hulls[hi], r, a], sp)
				# measurement only: the same ship with the caps lifted shows which caps the summed effects reach
				var raw := _raw_fx(sp)
				for k in caps:
					if raw.has(k) and float(raw[k]) >= float(caps[k]): caps_reached[k] = true
					if raw.has(k) and float(raw[k]) > float(caps[k]): caps_passed[k] = true


func _pick_some(rng: RandomNumberGenerator, list: Array, most: int) -> Array:
	var out: Array = []
	for n in rng.randi_range(0, most):
		var x = list[rng.randi_range(0, list.size() - 1)]
		if not out.has(x): out.append(x)
	return out


func _section_d() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	for n in RANDOM_CASES:
		var sp := _spec(L.hulls[rng.randi_range(0, L.hulls.size() - 1)])
		sp["mk"] = [null, 1, 2, 3][rng.randi_range(0, 3)]
		sp["mods"] = _pick_some(rng, L.mods, 4)
		sp["perks"] = _pick_some(rng, L.perks, 3)
		if rng.randf() < 0.6: sp["aspect"] = L.asps[rng.randi_range(0, L.asps.size() - 1)]; sp["flag"] = rng.randf() < 0.7
		sp["relics"] = _pick_some(rng, L.relics, 6)
		if rng.randf() < 0.85: sp["admiral"] = L.adms[rng.randi_range(0, L.adms.size() - 1)]; sp["mastery"] = [0, 1, 2, 3][rng.randi_range(0, 3)]
		for b in _pick_some(rng, L.boons, 8): sp["boons"].append([b, rng.randi_range(0, 3)])
		if rng.randf() < 0.4: sp["core"] = (L.cores + ["no_row"])[rng.randi_range(0, L.cores.size())]
		_case("D random %d (%s)" % [n, sp["tpl"]], sp)


func _section_r() -> void:
	var caps: Dictionary = R.TB.FX_CAPS
	for i in REGRESSION.size():
		var sp := _spec(REGRESSION[i]["tpl"])
		for k in REGRESSION[i]: sp[k] = REGRESSION[i][k].duplicate(true) if REGRESSION[i][k] is Array else REGRESSION[i][k]
		var ids := [["hull", L.hulls, [sp["tpl"]]], ["module", L.mods, sp["mods"]], ["perk", L.perks, sp["perks"]],
			["Aspect", L.asps, [] if sp["aspect"] == null else [sp["aspect"]]], ["relic", L.relics, sp["relics"]],
			["admiral", L.adms, [] if sp["admiral"] == "" else [sp["admiral"]]], ["protocol", L.boons, sp["boons"].map(func(b): return b[0])],
			["core", L.cores, [] if sp["core"] == null else [sp["core"]]]]
		var missing: Array = []
		for kind in ids:
			for id in kind[2]:
				if not kind[1].has(id): missing.append("%s %s" % [kind[0], id])
		if not missing.is_empty():
			failures.append("setup: REGRESSION %d names %s, which the tables do not hold" % [i, ", ".join(missing)])
		_case("R %d %s" % [i, ", ".join(_inputs(sp))], sp)
		# With the caps lifted, no effect two or more of these inputs add up to may reach its cap, or a delta there could
		# hide. A key one input supplies alone is a switch (cmdTier 1 from the admiral Aspect, hive 1 from the hive
		# Aspect): its value is that input's own, which section A compares, so it may sit at its cap.
		var raw := _raw_fx(sp)
		var ins := _inputs(sp).slice(1)   # every input but the hull
		var alone := {}                   # key -> the largest value one input gives on this hull
		for inp in ins:
			var one := sp
			for other in ins:
				if other != inp: one = _without(one, other)
			var r1 := _raw_fx(one)
			for k in r1: alone[k] = maxf(float(alone.get(k, -INF)), float(r1[k]))
		for k in caps:
			if raw.has(k) and float(raw[k]) >= float(caps[k]) and float(raw[k]) > float(alone.get(k, -INF)):
				failures.append("setup: REGRESSION %d sums %s to its cap (%s of %s), so a delta there could hide; change the loadout" % [
					i, k, str(raw[k]), str(caps[k])])


# ---------------------------------------------------------------- E. the helpers, compared directly
# root names the compared value in paths: "fx" for an effects dictionary (so INT_FLOAT_ALLOWED applies), "fx[]" for a
# list of effects dictionaries, else the field
func _helper(label: String, field: String, a, b, root := "") -> void:
	helper_checks += 1
	var found := {}
	if root == "fx[]":
		if not (a is Array and b is Array): found[field] = "%s against %s" % [type_string(typeof(a)), type_string(typeof(b))]
		elif a.size() != b.size(): found[field] = "%d entries against %d" % [a.size(), b.size()]
		else:
			for i in a.size(): _strict("fx", a[i], b[i], found)
	else:
		_strict(root if root != "" else field, a, b, found)
	if found.is_empty(): return
	var key := label + "|" + field
	if allowed.has(key):
		used[key] = int(used.get(key, 0)) + 1
		return
	var paths: Array = found.keys(); paths.sort()
	failures.append("%s: %s differs: %s" % [label, field, _say(found, paths)])


func _section_e() -> void:
	for b in L.boons:
		for r in 4:
			_helper("helper:boon_fx:%s:%d" % [b, r], "fx", R.boon_fx(b, float(R.RARITY[r]["m"])), C.BOON_FX[b][r], "fx")
	var runs := [_spec(L.hulls[0])]
	for rl in L.relics:
		var sp := _spec(L.hulls[0]); sp["relics"] = [rl]; runs.append(sp)
	var every := _spec(L.hulls[0]); every["relics"] = L.relics.duplicate(); runs.append(every)
	for ad in L.adms:
		for ms in [0, 1, 3]:
			var sp := _spec(L.hulls[0]); sp["admiral"] = ad; sp["mastery"] = ms; runs.append(sp)
	for b in L.boons:
		for r in 4:
			var sp := _spec(L.hulls[0]); sp["boons"] = [[b, r]]; runs.append(sp)
	for sp in runs:
		R.RUN = _run_of(sp); C.RUN = _run_of(sp); R._runfx = null
		var label := "helper:run:" + ",".join(_inputs(sp))
		_helper(label, "fleetFxList", R.fleetFxList(), C.fleetFxList(), "fx[]")
		_helper(label, "runFx", R.runFx(), C.runFx(), "fx")
	R.RUN = null; C.RUN = null; R._runfx = null
	_helper("helper:runFx:no_run", "runFx", R.runFx(), C.runFx(), "fx")
	_helper("helper:fleetFxList:no_run", "fleetFxList", R.fleetFxList(), C.fleetFxList(), "fx[]")
	for h in L.hulls:
		_helper("helper:factionOfTpl:" + h, "faction", R.factionOfTpl(h), C.factionOfTpl(h))
		for c in L.cores + ["no_row", null]:
			var sp := _spec(h); sp["core"] = c
			R.RUN = _run_of(sp); C.RUN = _run_of(sp)
			_helper("helper:coreEatFx:%s:%s" % [h, str(c)], "fx", R.coreEatFx(_ship_of(sp)), C.coreEatFx(_ship_of(sp)), "fx")
	R.RUN = null; C.RUN = null
	_helper("helper:factionOfTpl:unknown_hull", "faction", R.factionOfTpl("no_such_hull"), C.factionOfTpl("no_such_hull"))
	var weapons: Array = R.WPN.keys(); weapons.sort()
	var facs: Array = R.FACTIONS.keys(); facs.sort()
	for f in facs + [null]:
		for w in weapons:
			_helper("helper:wName:%s:%s" % [str(f), w], "name", R.wName(f, w), C.wName(f, w))
		var ra: Array = []; var ca: Array = []
		for w in weapons:
			ra.append(R.mkWeapon(w, "F", {})); ca.append(C.mkWeapon(w, "F", {}))
		_helper("helper:nameWeapons:" + str(f), "weapons", R.nameWeapons(f, ra), C.nameWeapons(f, ca))
	var fxs := [{}, {"battShots": 1}, {"flakPlus": 1}, {"flakPlus": 2}, {"torpCd": 1}, {"torpCd": 3}, {"prowRange": 1},
		{"lanceRange": 1}, {"battShots": 2, "flakPlus": 1, "torpCd": 1, "prowRange": 1, "lanceRange": 1}]
	for w in weapons:
		for arc in ["F", "S", "P", "A", "T"]:
			for i in fxs.size():
				_helper("helper:mkWeapon:%s:%s:%d" % [w, arc, i], "weapon", R.mkWeapon(w, arc, fxs[i]), C.mkWeapon(w, arc, fxs[i]))
	for slow in [{}, {"lockerSlow": 1}]:
		for half in 25:
			var sp := float(half) * 0.5
			_helper("helper:lockerSpeed:%s:%s" % [str(sp), str(slow.size())], "speed", R.lockerSpeed(sp, slow), C.lockerSpeed(sp, slow))


# ---------------------------------------------------------------- self-test: the sweep must catch planted divergences
func _self_test() -> Array:
	var bad: Array = []
	# the strict comparison itself: a null-valued key on one side only, an int where a float belongs, the reviewed
	# int-float direction only, and an int against a float of another value
	if not _compare({"fx": {"aim": 10.0}}, {"fx": {"aim": 10.0, "ghost": null}}).has("fx"):
		bad.append("self-test: a planted null-valued fx key on one side only was not reported")
	if not _compare({"maxHp": 100.0}, {"maxHp": 100.0, "extra": null}).has("extra"):
		bad.append("self-test: a planted null-valued field on one side only was not reported")
	if not _compare({"maxHp": 100}, {"maxHp": 100.0}).has("maxHp"):
		bad.append("self-test: an int against an equal float outside INT_FLOAT_ALLOWED was not reported")
	if not _compare({"fx": {"bastion": 1}}, {"fx": {"bastion": 1.0}}).is_empty():
		bad.append("self-test: a reviewed INT_FLOAT_ALLOWED path (rules.gd int, campaign.gd float) was reported")
	if not _compare({"fx": {"bastion": 1.0}}, {"fx": {"bastion": 1}}).has("fx"):
		bad.append("self-test: an INT_FLOAT_ALLOWED path in the other direction (rules.gd float, campaign.gd int) passed")
	if not _compare({"fx": {"bastion": 2}}, {"fx": {"bastion": 1.0}}).has("fx"):
		bad.append("self-test: an int against a float of another value passed")
	if not _compare({"weapons": [{"dmg": 4.0}]}, {"weapons": [{"dmg": 4.0}, {"dmg": 4.0}]}).has("weapons"):
		bad.append("self-test: lists of different length passed")
	var saved_fx = C.BOON_FX
	var saved_mods = C.MODULES
	var saved_rmods = R.MODULES
	var h: String = L.hulls[0]
	var mod: String = L.mods[0]
	var boon := "e_spread" if C.BOON_FX.has("e_spread") else str(L.boons[0])
	# a planted int conversion through derive(): one module effect becomes an int in rules.gd alone
	var int_key := ""
	for k in saved_rmods[mod]["fx"]:
		var x = saved_rmods[mod]["fx"][k]
		if typeof(x) == TYPE_FLOAT and x == floor(x) and not INT_FLOAT_ALLOWED.has("fx." + str(k)): int_key = str(k); break
	if int_key == "":
		bad.append("self-test: module %s has no whole-number effect to plant an int on" % mod)
	else:
		var planted_r: Dictionary = saved_rmods.duplicate(true)
		planted_r[mod]["fx"][int_key] = int(planted_r[mod]["fx"][int_key])
		R.MODULES = planted_r
		var isp := _spec(h); isp["mods"] = [mod]
		var got := _judge("self-test", isp)
		if not got.any(func(x): return str(x).contains("fx." + int_key + ": int ")):
			bad.append("self-test: a planted int for module %s %s in rules.gd was not reported (%s)" % [mod, int_key, str(got)])
		R.MODULES = saved_rmods
	var planted: Dictionary = saved_fx.duplicate(true)
	planted[boon][1] = {"spread": 0.0123}   # a one-copy table edit, like TREE_FX["khepra:A:0:0"]
	C.BOON_FX = planted
	var sp := _spec(h); sp["boons"] = [[boon, 1]]
	var caught := _judge("self-test", sp)
	if caught.is_empty() or not str(caught[0]).contains("fx differs"):
		bad.append("self-test: a planted BOON_FX difference was not reported (%s)" % str(caught))
	sp["boons"] = [[boon, 0]]
	if not _judge("self-test", sp).is_empty(): bad.append("self-test: an untouched rarity was reported")
	# an ALLOWED entry covers its own input and field only...
	allowed["boon:%s:1|fx" % boon] = "self-test"
	sp["boons"] = [[boon, 1]]
	if not _judge("self-test", sp).is_empty(): bad.append("self-test: an ALLOWED entry did not cover its input")
	# ...and cannot hide a second, unreviewed difference in the same case: one in a field the entry does not name...
	var planted_mods: Dictionary = saved_mods.duplicate(true)
	var mod_fx: Dictionary = planted_mods[mod]["fx"]
	mod_fx["hpPct"] = float(saved_mods[mod]["fx"].get("hpPct", 0.0)) + 0.0456
	C.MODULES = planted_mods
	sp["mods"] = [mod]
	var hidden := _judge("self-test", sp)
	if not hidden.any(func(x): return str(x).contains("maxHp differs")):
		bad.append("self-test: an ALLOWED entry hid an unreviewed module hull difference (%s)" % str(hidden))
	# ...or one in the same field, found by taking the covered input out and comparing again
	mod_fx.erase("hpPct")
	if saved_mods[mod]["fx"].has("hpPct"): mod_fx["hpPct"] = saved_mods[mod]["fx"]["hpPct"]
	mod_fx["feast"] = float(saved_mods[mod]["fx"].get("feast", 0.0)) + 0.0456   # feast reaches only the fx field
	hidden = _judge("self-test", sp)
	if not hidden.any(func(x): return str(x).contains("still differs with boon:")):
		bad.append("self-test: an ALLOWED entry hid an unreviewed module effect difference (%s)" % str(hidden))
	allowed.erase("boon:%s:1|fx" % boon)
	used.erase("boon:%s:1|fx" % boon)
	# a hull:<id> entry cannot cover a difference the bare hull does not make (here the planted module effect)
	C.BOON_FX = saved_fx
	allowed["hull:%s|fx" % h] = "self-test"
	var hsp := _spec(h); hsp["mods"] = [mod]
	var hull_hid := _judge("self-test", hsp)
	if not hull_hid.any(func(x): return str(x).contains("covers a difference the bare hull does not make")):
		bad.append("self-test: a hull entry covered a module difference (%s)" % str(hull_hid))
	allowed.erase("hull:%s|fx" % h)
	used.erase("hull:%s|fx" % h)
	C.MODULES = saved_mods
	sp = _spec(h); sp["boons"] = [[boon, 1]]; sp["mods"] = [mod]
	if not _judge("self-test", sp).is_empty(): bad.append("self-test: the restored tables still differ")
	cases = 0
	int_float_used.clear()
	return bad


func _sorted(d: Dictionary) -> Array:
	var k: Array = d.keys(); k.sort(); return k


func _init() -> void:
	var t0 := Time.get_ticks_msec()
	R = RulesScript.new()
	C = CampaignScript.new()
	var err: String = R.load_tables(RulesScript.TABLES_PATH)
	if err == "": err = C.load_tables()
	if err != "":
		printerr("FAIL: derive parity: ", err); quit(1); return
	C.persist_on = false
	L = {"hulls": _sorted(R.HULLS), "mods": _sorted(R.MODULES), "perks": _sorted(R.PERKS), "asps": _sorted(R.ASPECTS),
		"relics": _sorted(R.RELICS), "adms": _sorted(R.ADMIRALS), "boons": _sorted(R.TB.BOONS), "cores": _sorted(R.TB.CORE_EAT_FX)}
	for k in L:
		if L[k].is_empty(): failures.append("setup: no %s to sweep" % k)
	if _mix(0, 1) != 2128905969 or _mix(5, 7) != 1621426605 or _mix(187, 300) != 2415558465:
		failures.append("setup: _mix gives different numbers here, so section B's pair cover is not the one searched")
	for k in ALLOWED:
		if str(ALLOWED[k]).strip_edges().length() < 20: failures.append("ALLOWED %s needs a real reason" % k)
	for k in INT_FLOAT_ALLOWED:
		if str(INT_FLOAT_ALLOWED[k]).strip_edges().length() < 20: failures.append("INT_FLOAT_ALLOWED %s needs a real reason" % k)
	var st := _self_test()
	failures.append_array(st)
	var counts := {}
	var ms := {}
	var t := Time.get_ticks_msec()
	var before := 0
	for s in ["A", "P", "B", "C", "D", "R"]:
		match s:
			"A": _section_a()
			"P": _section_p()
			"B": _section_b()
			"C": _section_c()
			"D": _section_d()
			"R": _section_r()
		counts[s] = cases - before; before = cases
		ms[s] = Time.get_ticks_msec() - t; t = Time.get_ticks_msec()
	_section_e()
	ms["E"] = Time.get_ticks_msec() - t
	for k in ALLOWED:
		if not used.has(k): failures.append("ALLOWED %s is stale: no case needed it, so remove it" % k)
	for k in INT_FLOAT_ALLOWED:
		if not int_float_used.has(k): failures.append("INT_FLOAT_ALLOWED %s is stale: no comparison needed it, so remove it" % k)
	print("derive parity: %d hulls, %d modules, %d perks, %d Aspects, %d relics, %d admirals, %d protocols x 4 rarities, %d cores" % [
		L.hulls.size(), L.mods.size(), L.perks.size(), L.asps.size(), L.relics.size(), L.adms.size(), L.boons.size(), L.cores.size()])
	print("derive parity: cases A %d, P %d, B %d, C %d, D %d, R %d (%d in all), %d helper comparisons, self-test %s" % [
		counts["A"], counts["P"], counts["B"], counts["C"], counts["D"], counts["R"], cases, helper_checks, "PASS" if st.is_empty() else "FAIL"])
	print("derive parity: section B met %d of %d value pairs across %d family pairs" % [
		b_pairs[0], b_pairs[1], B_FAMILIES.size() * (B_FAMILIES.size() - 1) / 2])
	print("derive parity: section C reaches %d of %d FX_CAPS caps (%d passed, so the cap changes the value): %s" % [
		caps_reached.size(), R.TB.FX_CAPS.size(), caps_passed.size(), ", ".join(_sorted(caps_reached))])
	var passes := PackedStringArray()
	var passes_n := 0
	for k in _sorted(int_float_used):
		passes.append("%s %d" % [str(k).trim_prefix("fx."), int_float_used[k]]); passes_n += int(int_float_used[k])
	print("derive parity: %d reviewed int-against-float comparisons passed on %d INT_FLOAT_ALLOWED paths: %s" % [
		passes_n, int_float_used.size(), ", ".join(passes)])
	print("derive parity: ms by section: A %d, P %d, B %d, C %d, D %d, R %d, E %d" % [ms["A"], ms["P"], ms["B"], ms["C"], ms["D"], ms["R"], ms["E"]])
	# setup, self-test, pair cover, reason and stale problems always print; case divergences print their first 40
	var head := failures.filter(func(x): return str(x).begins_with("setup") or str(x).begins_with("self-test") \
		or str(x).begins_with("B: ") or str(x).contains(" is stale") or str(x).contains("needs a real reason"))
	var rest := failures.filter(func(x): return not head.has(x))
	for line in head: printerr("FAIL: ", line)
	for line in rest.slice(0, 40): printerr("FAIL: ", line)
	if rest.size() > 40: printerr("FAIL: ... and %d more" % (rest.size() - 40))
	var allowed_n := 0
	for k in used: allowed_n += int(used[k])
	print("CI_CHECK_REPORT: derive parity: %d cases and %d helper comparisons, strict (keys, types, values), %d divergences, %d covered by %d ALLOWED entries, %d int-float passes on %d reviewed paths, B pairs %d/%d" % [
		cases, helper_checks, failures.size(), allowed_n, ALLOWED.size(), passes_n, INT_FLOAT_ALLOWED.size(), b_pairs[0], b_pairs[1]])
	print("derive parity: %s in %d ms" % ["PASS" if failures.is_empty() else "FAIL (%d)" % failures.size(), Time.get_ticks_msec() - t0])
	quit(1 if not failures.is_empty() else 0)
