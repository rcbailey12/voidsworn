# Issue 5183 (P6-03, Slice M1): read-only Bio-fleet regrowth recipient facts for The Ninefold Maw.
extends RefCounted
const JSM := preload("res://rules/jsm.gd")

static func read(R, foe: Variant, plan: Dictionary = {}) -> Dictionary:
	if R == null or not (R.B is Dictionary) or R.jt(R.B.get("over")) or not (foe is Dictionary): return {}
	var b: Dictionary = R.B; var boss: Dictionary = foe
	var boss_id := str(boss["id"]) if boss.get("id") is String else ""
	if not (b.get("units") is Array) or boss_id.is_empty(): return {}
	if not plan.is_empty() and (not (plan.get("kind") is StringName and plan["kind"] == &"boss") or str(plan.get("unit", "")) != boss_id): return {}
	if str(boss.get("tpl", "")) != "b_boss" or str(boss.get("fac", "")) != "chorus" or str(boss.get("side", "")) != "enemy": return {}
	if not R.jt(R.g(boss.get("t"), "boss")) or not R.jt(boss.get("boss")) or R.jt(boss.get("dead")) or R.jt(boss.get("fled")) or R.jt(boss.get("treeOff")) or R.jt(boss.get("isSq")) or R.jt(boss.get("hunterFlag")): return {}
	var owner: Variant = null
	for raw_u: Variant in b["units"]:
		if not (raw_u is Dictionary): return {}
		var ru: Dictionary = raw_u
		if not (ru.get("id") is String) or str(ru["id"]).is_empty() or not (ru.get("side") is String): return {}
		if owner == null and str(ru["side"]) == "enemy" and R.jt(R.g(ru.get("t"), "boss")) and not R.jt(ru.get("dead")): owner = ru
	if not is_same(owner, boss) or _foot(R, boss).is_empty(): return {}
	if not (R.BOSS_CMD is Dictionary) or not (R.CMD_POW is Dictionary) or str(R.g(R.BOSS_CMD.get("chorus"), "id")) != "restore" or not _whole(b.get("cmdENext"), 1.0) or not _whole(b.get("round"), 1.0) or R.jt(b.get("cmdEUsed")): return {}
	var pows: Variant = R.CMD_POW.get("restore")
	if not (pows is Array) or (pows as Array).size() <= 1 or not _num((pows as Array)[1]): return {}
	var rp := float(R.cmdPow("restore", 1)); if rp <= 0.0: return {}
	var recipients: Array = []
	for u_var: Variant in R.caps("enemy"):
		var u: Dictionary = u_var; if R.jt(u.get("fled")): continue
		var burn_v: Variant = u.get("burning")
		if not _num(u.get("hp")) or not _num(u.get("maxHp")) or (burn_v != null and not (burn_v is bool)): return {}
		var hp := float(u["hp"]); var mhp := float(u["maxHp"]); if mhp <= 0.0 or hp <= 0.0: return {}
		if (burn_v is bool and burn_v) or hp >= mhp: continue
		var heal := int(JSM.jsround(minf(mhp - hp, JSM.jsround(mhp * rp)))); if heal <= 0: continue
		var foot := _foot(R, u); if foot.is_empty(): return {}
		recipients.append(_ro({"id": str(u["id"]), "kind": &"boss" if is_same(u, boss) else &"capital", "foot": foot, "heal": heal}))
	recipients.make_read_only(); return _ro({"unit": boss_id, "fac": "chorus", "tpl": "b_boss", "order": &"restore", "recipients": recipients})
static func _ro(d: Dictionary) -> Dictionary: d.make_read_only(); return d
static func _num(v: Variant) -> bool: return (v is int or v is float) and is_finite(float(v))
static func _whole(v: Variant, least: float = -INF) -> bool: return _num(v) and floor(float(v)) == float(v) and float(v) >= least
static func _foot(R, u: Dictionary) -> Array:
	if not _whole(u.get("q")) or not _whole(u.get("r")) or (R.hx2(u) and not _whole(u.get("facing"))): return []
	var out: Array = []
	for h_var: Variant in R.footOf(u):
		if not (h_var is Dictionary): return []
		var h: Dictionary = h_var
		if not _whole(h.get("q")) or not _whole(h.get("r")) or not R._onBoard_raw(int(h["q"]), int(h["r"])): return []
		out.append(_ro({"q": int(h["q"]), "r": int(h["r"])}))
	out.make_read_only(); return out
