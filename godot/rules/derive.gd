# Issue 4099 (Tech Debt Wave 3B): canonical shared ship derivation, effect summation, and protocol effects.
# Used by both godot/rules/rules.gd and godot/campaign/campaign.gd so battle and campaign derive identical ship stats,
# weapons, and summed effects from one source. Zero preloads outside godot/rules/.
extends RefCounted

const JSM = preload("res://rules/jsm.gd")

# Issue 4049 Package 2A: one Mark step (+20% hull, shields, damage); class refit tracks merged into Mk.
const MK_STEP := 0.2


static func jt(x: Variant) -> bool:
	if x == null:
		return false
	match typeof(x):
		TYPE_BOOL:
			return x
		TYPE_INT:
			return x != 0
		TYPE_FLOAT:
			return x != 0.0 and not is_nan(x)
		TYPE_STRING:
			return x != ""
	return true


static func z0(x: Variant) -> Variant:
	return x if jt(x) else 0


static func _dict_get(d: Variant, k: Variant) -> Variant:
	return (d as Dictionary).get(k) if d is Dictionary else null


static func sum_fx(list: Array, fx_caps: Dictionary) -> Dictionary:
	var o := {}
	for fx in list:
		if not jt(fx):
			continue
		var d: Dictionary = fx
		for k in d.keys():
			o[k] = z0(o.get(k)) + d[k]
	for k in o.keys():
		if fx_caps.has(k):
			o[k] = min(o[k], fx_caps[k])
	return o


# Protocol effects (RARITY[r].m is 1.0, 1.5, 2.0, or 1.0 for legendary).
# All numeric literals are floats to match JS IEEE-754 doubles and JSON BOON_FX without int/float drift.
static func boon_fx(id: Variant, m: float, on_unknown: Callable = Callable()) -> Dictionary:
	match id:
		"i_broad": return {"broadPct": 0.2 * m}
		"i_still": return {"stillPct": 0.25 * m}
		"i_plate": return {"armor": 0.08 * m}
		"i_brace": return {"riposte": JSM.jsround(18.0 * m), "bracePlus": 0.1 * m}
		"i_line": return {"lineGuard": 0.12 * m, "lineEv": 5.0 if m >= 2.0 else 0.0}
		"s_cap": return {"shPct": 0.2 * m}
		"s_arc": return {"arcShort": JSM.jsround(9.0 * m)}
		"s_ion": return {"ionPlus": 0.22 * m}
		"s_regen": return {"stormRegen": 0.18 * m}
		"s_ev": return {"ev": JSM.jsround(6.0 * m)}
		"h_hatch": return {"hangar": 1.0, "spareWings": 2.0 if m >= 2.0 else (1.0 if m >= 1.5 else 0.0)}
		"h_wings": return {"sqPct": 0.25 * m}
		"h_chitin": return {"sqHp": 0.3 * m}
		"h_carapace": return {"hpPct": 0.08 * m}
		"h_feast": return {"feast": 0.05 * m}
		"a_lance": return {"lancePct": 0.35 * m}
		"a_aim": return {"aim": JSM.jsround(5.0 * m)}
		"a_crit": return {"crit": JSM.jsround(6.0 * m), "critMul": 0.25 * m, "critSys": 1.0}
		"a_long": return {"longAim": floor(m * 1.5), "lanceRange": 1.0 if m >= 2.0 else 0.0}
		"a_rear": return {"rearPct": 0.25 * m}
		"r_burn": return {"speed": 2.0 if m >= 2.0 else 1.0, "ev": 10.0 if m >= 2.0 else (6.0 if m >= 1.5 else 0.0)}
		"r_prow": return {"ramPct": 0.35 * m, "ramCap": 0.1 * m, "ramGuard": 0.5}
		"r_mom": return {"momPct": 0.05 * m}
		"r_jink": return {"burnEv": JSM.jsround(15.0 * m)}
		"r_shock": return {"ramSplash": 0.25 * m}
		"e_war": return {"torpPct": 0.25 * m}
		"e_reload": return {"torpCd": 1.0, "torpPct": 0.2 if m >= 2.0 else (0.1 if m >= 1.5 else 0.0)}
		"e_kindle": return {"igniteCh": 0.12 * m, "fireDmg": JSM.jsround(4.0 * m)}
		"e_chain": return {"chainBoom": JSM.jsround(20.0 * m), "chainFire": 1.0 if m >= 2.0 else 0.0}
		"e_hunt": return {"huntPct": 0.2 * m, "pyre": 1.0}
		"d_jugg": return {"ramPct": 0.5, "ramGuard": 1.0, "armor": 0.1, "juggBrace": 1.0}
		"d_bastion": return {"bastion": 1.0, "bracePlus": 0.1}
		"d_ionlance": return {"ionLance": 1.0}
		"d_burnswarm": return {"sqIgnite": 0.3}
		"d_hunter": return {"momCrit": 25.0}
		"d_inferno": return {"broadIgnite": 0.4, "fireLong": 1.0, "fireDmg": 4.0}
		"d_ironbrood": return {"lineGuard": 0.15, "hullRegenPct": 0.05}
		"d_deadlock": return {"stillCrit": 25.0, "longAim": 2.0}
		"d_arcswarm": return {"sqIon": 0.75, "arcShort": 12.0}
		"d_arcram": return {"ramArc": 20.0, "burnEv": 15.0}
		"d_arcflash": return {"breakBoom": 15.0, "fireDmg": 6.0}
		"d_predator": return {"sqCrit": 25.0, "feast": 0.06}
		"d_apexrush": return {"ramHeal": 0.12, "speed": 1.0}
		"d_solarlance": return {"lanceIgnite": 1.0, "huntPct": 0.25}
		"d_burnrun": return {"momIgnite": 0.5, "momPct": 0.05}
		"i_wall": return {"wallBrace": 1.0, "wallPlus": 0.1 * (m - 1.0)}
		"s_chain": return {"chainSh": m / 3.0}
		"h_brood": return {"broodTithe": 1.0, "broodRepair": 0.1 * (m - 1.0)}
		"a_mark": return {"markLance": m}
		"e_spread": return {"spread": 0.3 * m}
		"L_iron": return {"lastStand": 1.0, "unbreakable": 1.0}
		"L_storm": return {"stormRegen": 1.0, "stormWard": 1.0}
		"L_hunger": return {"hangar": 2.0, "endless": 1.0}
		"L_star": return {"lanceSure": 1.0}
		"L_rook": return {"ramPct": 0.5, "ramCap": 0.3, "ramGuard": 1.0}
		"L_ember": return {"chainBoom": 60.0, "chainFire": 1.0, "pyreNova": 1.0}
	if on_unknown.is_valid():
		on_unknown.call("boon " + str(id))
	return {}


static func cap_mastery(run: Variant) -> int:
	if not (run is Dictionary):
		return 0
	var lin: Variant = (run as Dictionary).get("lineage")
	if not (lin is Dictionary) or (lin as Dictionary).get("capstone") == null:
		return 0
	return int(z0((lin as Dictionary).get("mastery")))


static func admiral_fx(run: Variant, admirals: Dictionary, mastery_i_fx: Dictionary, id: Variant) -> Variant:
	if run is Dictionary and cap_mastery(run) >= 1 and (run as Dictionary).get("admiral") == id and mastery_i_fx.has(id):
		return mastery_i_fx[id]
	var adm: Dictionary = admirals[id]
	return adm.get("fx")


static func fleet_fx_list(run: Variant, relics: Dictionary, admirals: Dictionary, mastery_i_fx: Dictionary, boons: Dictionary, rarity: Array, on_unknown: Callable = Callable()) -> Array:
	var l := []
	if run is Dictionary:
		var rdict: Dictionary = run
		var run_relics: Array = rdict["relics"]
		for r in run_relics:
			if relics.has(r):
				var rrow: Dictionary = relics[r]
				if jt(rrow.get("fx")):
					l.append(rrow["fx"])
		var adm: Variant = rdict["admiral"]
		if admirals.has(adm):
			l.append(admiral_fx(rdict, admirals, mastery_i_fx, adm))
		var run_boons: Variant = rdict.get("boons")
		if run_boons is Array:
			for b in (run_boons as Array):
				var brow: Dictionary = b
				var bid: Variant = brow["id"]
				if boons.has(bid):
					var rrow: Dictionary = rarity[int(z0(brow.get("r")))]
					l.append(boon_fx(bid, float(rrow["m"]), on_unknown))
	return l


static func run_fx(run: Variant, relics: Dictionary) -> Dictionary:
	var o := {}
	if run is Dictionary:
		var run_relics: Array = (run as Dictionary)["relics"]
		for r in run_relics:
			var x: Variant = (relics[r] as Dictionary).get("run") if relics.has(r) else null
			if jt(x):
				var xd: Dictionary = x
				for k in xd.keys():
					o[k] = z0(o.get(k)) + xd[k]
	return o


static func faction_of_tpl(tpl: Variant, hulls: Dictionary, factions: Dictionary) -> String:
	var h: Variant = hulls.get(tpl)
	if h is Dictionary and jt((h as Dictionary).get("fac")):
		return str((h as Dictionary)["fac"])
	for f in factions.keys():
		var frow: Dictionary = factions[f]
		var roster: Variant = frow.get("roster")
		if (roster is Array and (roster as Array).has(tpl)) or frow.get("boss") == tpl:
			return str(f)
	return "sunward"


static func core_eat_fx(run: Variant, ship: Dictionary, hulls: Dictionary, factions: Dictionary, tb: Dictionary) -> Array:
	if not (run is Dictionary):
		return []
	var rdict: Dictionary = run
	if not jt(rdict.get("eatenCore")) or faction_of_tpl(ship["tpl"], hulls, factions) != "chorus":
		return []
	var eat_table: Dictionary = tb["CORE_EAT_FX"]
	var row: Variant = eat_table.get(rdict["eatenCore"])
	return [(row as Dictionary)["fx"]] if row is Dictionary else [{"hpPct": float(tb["CORE_EAT_HULL"])}]


# Issue 4940 (PT10 P3.2): Mk II unlocks the hull class milestone and Mk III adds the faction masterwork, oldest first. A Carrier
# with no hangar (the Gun-hulk) takes the Cruiser row. Wings and boss hulls have no class row, so they get neither.
static func mk_traits(ship: Dictionary, hulls: Dictionary, factions: Dictionary, tb: Dictionary) -> Array:
	var mk: float = float(z0(ship.get("mk")))
	if mk < 2.0:
		return []
	var table: Dictionary = tb["MK_TRAITS"]
	var h: Dictionary = hulls[ship["tpl"]]
	var cls: String = str(h.get("cls"))
	if cls == "Carrier" and not jt(h.get("hangar")):
		cls = "Cruiser"
	var by_cls: Dictionary = table["cls"]
	if not by_cls.has(cls):
		return []
	var by_fac: Dictionary = table["fac"]
	return [by_cls[cls]] if mk < 3.0 else [by_cls[cls], by_fac[faction_of_tpl(ship["tpl"], hulls, factions)]]


static func w_name(fac: Variant, id: Variant, fac_wnames: Dictionary, wpn: Dictionary) -> Variant:
	var fw: Variant = fac_wnames.get(fac) if fac != null else null
	if fw is Dictionary and jt((fw as Dictionary).get(id)):
		return (fw as Dictionary)[id]
	if wpn.has(id):
		var wrow: Dictionary = wpn[id]
		if jt(wrow.get("n")):
			return wrow["n"]
	return id


static func trait_fx(tk: String, w: Dictionary, on_unknown: Callable = Callable()) -> void:
	match tk:
		"las":
			w["fall"] = ceil(float(w["fall"]) / 2.0)
			w["acc"] = w["acc"] + 4
		"hellfire":
			w["ignite"] = 1
		"plasma":
			w["pierce"] = max(z0(w.get("pierce")), 0.25)
			w["dmg"] = w["dmg"] + 1
		"scrap":
			w["shots"] = w["shots"] + 1
			w["acc"] = w["acc"] - 12
			w["crit"] = z0(w.get("crit")) + 3
		"rockets":
			w["shots"] = w["shots"] * 3
			w["dmg"] = JSM.jsround(float(w["dmg"]) / 2.9)
			w["acc"] = w["acc"] + 2
			w["evMult"] = 1.5
			w["rockets"] = 1
		"spines":
			w["shred"] = 0.03
		"acid":
			w["acid"] = 1
		"needle":
			w["acc"] = w["acc"] + 6
			w["crit"] = z0(w.get("crit")) + 8
		"star":
			w["evMult"] = 1.2
		"gauss":
			w["armorPierce"] = 0.5
		_:
			if on_unknown.is_valid():
				on_unknown.call("weapon trait " + tk)


static func name_weapons(fac: Variant, list: Array, fac_wnames: Dictionary, fac_wtrait: Dictionary, wpn: Dictionary, wtraits: Dictionary, on_unknown: Callable = Callable()) -> Array:
	for item in list:
		var w: Dictionary = item
		var wid: Variant = w["id"]
		w["n"] = w_name(fac, wid, fac_wnames, wpn)
		var ft: Variant = fac_wtrait.get(fac) if fac != null else null
		var tk: Variant = (ft as Dictionary).get(wid) if ft is Dictionary else null
		if jt(tk) and wtraits.has(tk) and not jt(w.get("trait")):
			w["trait"] = tk
			trait_fx(str(tk), w, on_unknown)
	return list


static func mk_weapon(id: Variant, arc: Variant, fx: Dictionary, wpn: Dictionary) -> Dictionary:
	var b: Dictionary = wpn[id]
	var w := {"id": id, "arc": arc}
	for k in b.keys():
		w[k] = b[k]
	w["cd"] = z0(b.get("cd"))
	if b.get("k") == "battery" and jt(fx.get("battShots")):
		w["shots"] = w["shots"] + fx["battShots"]
	if b.get("k") == "flak" and jt(fx.get("flakPlus")):
		w["shots"] = w["shots"] + 2 * fx["flakPlus"]
		w["r"] = w["r"] + fx["flakPlus"]
		w["opt"] = w["opt"] + fx["flakPlus"]
	if b.get("k") == "torp" and jt(fx.get("torpCd")):
		w["cd"] = max(1, w["cd"] - fx["torpCd"])
	if arc == "F" and jt(fx.get("prowRange")):
		w["r"] = w["r"] + fx["prowRange"]
		w["opt"] = w["opt"] + fx["prowRange"]
	if b.get("k") == "lance" and jt(fx.get("lanceRange")):
		w["r"] = w["r"] + fx["lanceRange"]
		w["opt"] = w["opt"] + fx["lanceRange"]
	return w




static func pool_fac(fac: Variant, shield_pool_fac: Dictionary) -> float:
	return float(shield_pool_fac[fac]) if (fac != null and shield_pool_fac.has(fac)) else 1.0


static func derive(
	ship: Dictionary,
	run: Variant,
	tb: Dictionary,
	hulls: Dictionary,
	factions: Dictionary,
	modules: Dictionary,
	perks: Dictionary,
	aspects: Dictionary,
	relics: Dictionary,
	admirals: Dictionary,
	wpn: Dictionary,
	fac_wnames: Dictionary,
	fac_wtrait: Dictionary,
	rarity: Array,
	on_unknown: Callable = Callable()
) -> Dictionary:
	var t: Dictionary = hulls[ship["tpl"]]
	var asp := []
	if run is Dictionary:
		var rdict: Dictionary = run
		if jt(rdict.get("aspect")) and ship["uid"] == rdict.get("flagUid") and aspects.has(rdict["aspect"]):
			asp = [(aspects[rdict["aspect"]] as Dictionary)["fx"]]
	var lst := fleet_fx_list(run, relics, admirals, tb["MASTERY_I_FX"], tb["BOONS"], rarity, on_unknown)
	var ship_mods: Array = ship["mods"]
	for m in ship_mods:
		if modules.has(m):
			lst.append((modules[m] as Dictionary)["fx"])
	var cap: Dictionary = ship["cap"]
	var cap_perks: Array = cap["perks"]
	for p in cap_perks:
		if perks.has(p):
			lst.append((perks[p] as Dictionary)["fx"])
	lst += asp
	lst += core_eat_fx(run, ship, hulls, factions, tb)
	for row: Dictionary in mk_traits(ship, hulls, factions, tb):
		lst.append(row["fx"])
	var fx := sum_fx(lst, tb["FX_CAPS"])
	var mk_val: float = float(ship["mk"]) if jt(ship.get("mk")) else 1.0
	var mm: float = 1.0 + MK_STEP * (mk_val - 1.0)
	var max_hp: float = JSM.jsround(float(t["hp"]) * mm * (1.0 + float(z0(fx.get("hpPct")))))
	var ws := []
	var hull_w: Array = t["w"]
	for e in hull_w:
		var entry: Array = e
		ws.append(mk_weapon(entry[0], entry[1], fx, wpn))
	return {
		"maxHp": max_hp,
		"shMax": JSM.jsround(float(t["sh"]) * mm * (1.0 + float(z0(fx.get("shPct")))) * float(tb["SHIELD_POOL_MULT"]) * pool_fac(t.get("fac"), tb["SHIELD_POOL_FAC"])),
		"regen": JSM.jsround(float(t["rg"]) * mm * (1.0 + float(z0(fx.get("regenPct")))) * float(tb["SHIELD_REGEN_MULT"])),
		"armor": min(0.6, float(t["ar"]) + float(z0(fx.get("armor")))),
		"speed": float(t["sp"]) + float(z0(fx.get("speed"))),
		"turns": float(t["tn"]) + float(z0(fx.get("turns"))),
		"ev": minf(45.0, float(t["ev"]) + float(z0(fx.get("ev")))),
		"aim": z0(fx.get("aim")),
		"crit": z0(fx.get("crit")),
		"dmg": 1.0 + MK_STEP * (mk_val - 1.0) + float(z0(fx.get("dmgPct"))),
		"fx": fx,
		"hangar": (float(t["hangar"]) + float(z0(fx.get("hangar"))) + float(z0(fx.get("hive")))) if jt(t.get("hangar")) else z0(fx.get("hive")),
		"hullRegen": float(z0(fx.get("hullRegen"))) + JSM.jsround(float(z0(fx.get("hullRegenPct"))) * max_hp) + JSM.jsround(float(z0(t.get("regen"))) * mm),
		"weapons": name_weapons(t.get("fac"), ws, fac_wnames, fac_wtrait, wpn, tb["WTRAITS"], on_unknown),
	}
