# Issue 4258 (Wave 2A): pure structural extraction of board generation and deployment helpers from rules.gd.
# Every static helper takes untyped R (the rules.gd instance) as its first argument so sim_battle.gd subclasses
# and existing rules.gd facades preserve exact behavior and PRNG draw order.
extends RefCounted
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "shadowed_variable", "shadowed_variable_base_class", "shadowed_global_identifier", "unused_variable", "unused_parameter", "confusable_local_declaration", "confusable_local_usage", "return_value_discarded", "incompatible_ternary")

const JSM = preload("res://rules/jsm.gd")

# Issue 1050: the optional map package from contrib/codex/map_eval_1118/sim.js and trial_rules.js.
const MAP_TRIAL_ENCOUNTERS := ["rout", "ambush", "defend", "hunt", "intercept", "break", "hold", "flagship"]
const MAP_TRIAL_HUNT_GAP := 5


static func edgeHex(R, side) -> Variant:
	var bb = R.boardBounds(); var hs = R.boardHexes(); var occ = R.occMap()
	if R.B != null and R.jt(R.B.get("approach")) and hs.size() > 0: # round and square arenas bring the fleets in at an angle, so the edge is along that angle, not the board columns
		var mine = []
		for u in R.B["units"]:
			if u["side"] == side and not R.jt(u.get("isSq")) and not R.jt(u.get("dead")) and not R.jt(u.get("treeOff")): mine.append(u)
		if mine.size() > 0:
			var cx = 0.0; var cz = 0.0
			for h in hs:
				var p = R.hexXZ(h); cx += p.x; cz += p.z
			cx /= hs.size(); cz /= hs.size()
			var mx = 0.0; var mz = 0.0
			for u in mine:
				var p = R.hexXZ(u); mx += p.x; mz += p.z
			mx /= mine.size(); mz /= mine.size()
			var ang = JSM.atan2(mz - cz, mx - cx); var dx = JSM.cos(ang); var dz = JSM.sin(ang)
			var best2: Variant = null; var bd2 = -1e9
			for h in hs:
				if R.blocks(R.terr(h.q, h.r)) or occ.has(R.hkey(h.q, h.r)): continue
				var p = R.hexXZ(h); var ux: float = p.x - cx; var uz: float = p.z - cz; var dist = JSM.hypot([ux, uz])
				if dist == 0.0: continue
				var score: float = ux * dx + uz * dz   # distance along the bearing: the free hex furthest out on the fleet's own side
				if score > bd2: bd2 = score; best2 = h
			if best2 != null: return best2
	var mr = floor((bb.r0 + bb.r1) / 2.0); var c: float = bb.c0 + 1 if side == "player" else bb.c1 - 1
	var best: Variant = null; var bd = 1e9
	for h in hs:
		var hc: float = h.q + floor(h.r / 2.0)
		if absf(hc - c) > 1 or R.blocks(R.terr(h.q, h.r)) or occ.has(R.hkey(h.q, h.r)): continue
		var d: float = absf(h.r - mr) + absf(hc - c) * 0.5
		if d < bd: bd = d; best = h
	return best


static func terrainConnected(R, T: Dictionary) -> bool:
	var all = R.boardHexes(); var bb = R.boardBounds()
	var ok = func(h): return R.onBoard(h.q, h.r) and not (T.has(R.hkey(h.q, h.r)) and R.BLOCKING.has(T[R.hkey(h.q, h.r)]))
	var col = func(h): return h.q + floor(h.r / 2.0)
	var reach = func(from: Array, goal: Callable) -> bool:
		var seen = {}
		for h in from: seen[R.hkey(h.q, h.r)] = true
		var q = from.duplicate()
		while q.size() > 0:
			var h = q.pop_back()
			if goal.call(h): return true
			for d in R.DIRS:
				var n = {"q": h.q + d[0], "r": h.r + d[1]}; var k = R.hkey(n.q, n.r)
				if not seen.has(k) and ok.call(n):
					seen[k] = true; q.append(n)
		return false
	var f1 = []
	for h in all:
		if col.call(h) == bb.c0 + 2 and ok.call(h): f1.append(h)
	var lr: bool = reach.call(f1, func(h): return col.call(h) == bb.c1 - 2)
	var band = []
	for h in all:
		if col.call(h) >= 10 + R.CX and col.call(h) <= 16 + R.CX and ok.call(h): band.append(h)
	var rs = []
	for h in band: rs.append(h.r)
	var r0 = JSM.amin(rs); var r1 = JSM.amax(rs)
	var tb = false
	if band.size() > 0:
		var f2 = []
		for h in band:
			if h.r <= r0 + 1: f2.append(h)
		tb = reach.call(f2, func(h): return h.r >= r1 - 1 and col.call(h) >= 8 + R.CX and col.call(h) <= 18 + R.CX)
	return lr and tb


static func genTerrain(R, map, shape, opt) -> Dictionary:
	if opt == null: opt = {}
	R.CUT = null; var VOID = {}; R._ob.clear()
	var cut = {}; var inner = {}
	var ph = []
	for i in range(6): ph.append(R.rnd() * 6.28)
	var nz = func(x, i): return 0.5 + 0.5 * (JSM.sin(float(x) * 0.55 + ph[i]) * 0.62 + JSM.sin(float(x) * 1.37 + ph[i + 1]) * 0.38)
	var A = R.ARENA; var round_ = A.get("kind") == "round"; var amb: bool = opt.get("enc") == "ambush" or opt.get("enc") == "intercept"
	var boss_arena: bool = R.jt(opt.get("boss"))
	var mT_eff: int = mini(A.mT, 1) if (boss_arena and not round_) else A.mT
	var mB_eff: int = mini(A.mB, 1) if (boss_arena and not round_) else A.mB
	var eT = 0 if (round_ or boss_arena) else (1 if amb else 2); var eS = 0 if (round_ or opt.get("enc") == "break") else 1; var deep = 1 if (shape == "archipelago" and not round_) else 0
	for r in range(R.BH):
		for c in range(R.BW):
			var h = R.offToAx(c, r); var out: bool = r < mT_eff or r >= R.BH - mB_eff or c < A.mL or c >= R.BW - A.mR
			if round_:
				var p = R.hexXZ(h); var cc = R.hexXZ(R.offToAx((R.BW - 1) / 2.0, (R.BH - 1) / 2.0)); var a = JSM.atan2(p.z - cc.z, p.x - cc.x)
				var rad: float = A.R * R.HEX_W * (1.0 + 0.05 * JSM.sin(a * 3.0 + ph[0]) + 0.04 * JSM.sin(a * 7.0 + ph[1]))
				out = out or JSM.hypot([(p.x - cc.x) * 0.94, p.z - cc.z]) > rad
			if out: cut[R.hkey(h.q, h.r)] = true
	var mid = floori(R.BW / 2.0); var midR = floori(R.BH / 2.0)
	for c in range(R.BW):
		var top: float = min(eT + deep, JSM.jsround(nz.call(c, 0) * (eT + deep) * 1.25)); var bot: float = min(eT + deep, JSM.jsround(nz.call(c, 2) * (eT + deep) * 1.25))
		if shape == "hourglass":
			var q = (c - mid) / 4.4
			var w = JSM.jsround(4.2 * JSM.exp(-(q * q))); top = max(top, w); bot = max(bot, w)   # Math.pow(x,2) is x*x in fdlibm
		for r in range(R.BH):
			if r < top + mT_eff or r >= R.BH - bot - mB_eff: cut[R.hkey(R.offToAx(c, r).q, R.offToAx(c, r).r)] = true
	for r in range(R.BH):
		var L: float = min(eS, JSM.jsround(nz.call(r, 1) * eS * 1.3)); var right_e: float = min(eS, JSM.jsround(nz.call(r, 3) * eS * 1.3))
		for c in range(R.BW):
			if c < L + A.mL or c >= R.BW - right_e - A.mR: cut[R.hkey(R.offToAx(c, r).q, R.offToAx(c, r).r)] = true
	if shape == "corridor" or shape == "compact":
		for r in range(R.BH):
			for c in range(R.BW):
				var h = R.offToAx(c, r)
				if (shape == "corridor" and (r < 3 + A.mT or r > R.BH - 4 - A.mB)) or (shape == "compact" and (c < 4 + R.CX or c > R.BW - 5 - R.CX or r < 2 + A.mT or r > R.BH - 3 - A.mB)): cut[R.hkey(h.q, h.r)] = true
	if shape == "deadstar":
		var a1 = R.ri(-1, 1); var a2 = R.ri(-1, 1)
		var c0 = R.offToAx(mid + a1, midR + a2); VOID["deadstar"] = {"q": c0.q, "r": c0.r}
		for r in range(R.BH):
			for c in range(R.BW):
				var h = R.offToAx(c, r); var d = R.hdist(h, c0)
				if d <= 2 or (d == 3 and nz.call(c * 3 + r, 4) > 0.62):
					cut[R.hkey(h.q, h.r)] = true; inner[R.hkey(h.q, h.r)] = true
	if shape == "rift":
		var n = 2 if R.rnd() < 0.5 else 3; var rows = []
		var k = 0
		while k < 40 and rows.size() < n:
			var r = R.ri(2, R.BH - 3); var okr = true
			for x in rows:
				if absf(x - r) < 4: okr = false
			if okr: rows.append(r)
			k += 1
		var cells = []
		for r in range(R.BH):
			var skip = false
			for x in rows:
				if absf(x - r) <= 1: skip = true
			if skip: continue
			var cx = mid - 1 + JSM.jsround(JSM.sin(r * 0.62 + ph[5]) * 1.6)
			for c in [cx, cx + 1]:
				var h = R.offToAx(c, r); cut[R.hkey(h.q, h.r)] = true; cells.append([h.q, h.r])
		VOID["rift"] = rows; VOID["riftCells"] = cells
	if shape == "shoals":
		var cs = []; var k = 0
		while k < 80 and cs.size() < 3:
			var a1 = R.ri(9, R.BW - 10); var a2 = R.ri(3, R.BH - 4); var h = R.offToAx(a1, a2); var okh = true
			for p in cs:
				if R.hdist(p, h) < 5: okh = false
			if okh: cs.append(h)
			k += 1
		for c0 in cs:
			var shoal_r = 1 if R.rnd() < 0.5 else 2
			for r in range(R.BH):
				for c in range(R.BW):
					var h = R.offToAx(c, r); var d = R.hdist(h, c0)
					if d <= shoal_r or (d == shoal_r + 1 and nz.call(c * 5 + r * 3, 4) > 0.7):
						cut[R.hkey(h.q, h.r)] = true; inner[R.hkey(h.q, h.r)] = true
	if shape == "colossus":
		var a1 = R.ri(11, R.BW - 12); var a2 = R.ri(5, R.BH - 6); var c0 = R.offToAx(a1, a2)
		for r in range(R.BH):
			for c in range(R.BW):
				var h = R.offToAx(c, r); var d = R.hdist(h, c0)
				if d <= 2 or (d == 3 and nz.call(c * 7 + r * 2, 4) > 0.55):
					cut[R.hkey(h.q, h.r)] = true; inner[R.hkey(h.q, h.r)] = true
	if cut.size() > 0: R.CUT = cut
	R._ob.clear()
	R.SOLID = null
	if cut.size() > 0:
		var seen = {}; var holes = []; var rift = {}
		for x in (VOID.get("riftCells") if VOID.has("riftCells") else []): rift[str(int(x[0])) + "," + str(int(x[1]))] = true
		for k0 in R._sorted_keys(inner):
			if seen.has(k0): continue
			var comp = []; var st = [k0]; seen[k0] = true
			while st.size() > 0:
				var k = st.pop_back(); comp.append(k); var qr = String(k).split(","); var q = float(qr[0]); var r = float(qr[1])
				for d in R.DIRS:
					var nk = str(int(q + d[0])) + "," + str(int(r + d[1]))
					if inner.has(nk) and not seen.has(nk):
						seen[nk] = true; st.append(nk)
			var allr = true
			for k in comp:
				if not rift.has(k): allr = false
			if allr: continue
			holes.append(comp)
		if holes.size() > 0:
			R.SOLID = {}
			var hl = []
			for comp in holes:
				for k in comp: R.SOLID[k] = true
				var ds: bool = VOID.has("deadstar") and comp.has(R.hkey(VOID.deadstar.q, VOID.deadstar.r))
				var cells = []
				for k in comp:
					var qr = String(k).split(","); cells.append([float(qr[0]), float(qr[1])])
				hl.append({"cells": cells, "kind": "deadstar" if ds else R.pick(opt["pieces"] if R.jt(opt.get("pieces")) else ["asteroid", "asteroid", "station", "moon", "hulk", "comet"])})
			VOID["holes"] = hl
	var T = {}; var kinds = ["belt", "station", "planet", "storm", "graveyard"]
	var m = map if kinds.has(map) else R.pick(kinds)
	R.TERRAIN_META = {"map": m}
	if R.jt(opt.get("edgeFeature")):
		var hs = R.boardHexes().filter(func(h): return R.onBoard(h.q, h.r))
		var r = hs.map(func(h): return h.r).min() + 1
		var c = R.offToAx(floori(R.BW / 2.0), r)
		var feature = "station" if opt.get("enc") == "defend" else "rock"
		for h in [c, {"q": c.q + 1, "r": c.r}, {"q": c.q, "r": c.r + 1}]:
			if R.onBoard(h.q, h.r): T[R.hkey(h.q, h.r)] = feature
		if feature == "station": R.TERRAIN_META["station"] = c; R.TERRAIN_META["stationR"] = 1
		R.TERRAIN_META["shape"] = "open"
		return T
	var put = func(h, t): _put(R, T, h, t)
	var blob = func(type, n, c0, c1, r0, r1): _blob(R, T, type, n, c0, c1, r0, r1)
	var all = R.boardHexes()
	var col = func(h): return h.q + floor(h.r / 2.0)
	var midh = R.offToAx(floori(R.BW / 2.0), floori(R.BH / 2.0))
	var xy = func(h): return {"x": col.call(h) + (0.5 if int(h.r) % 2 != 0 else 0.0), "y": h.r * 0.866}
	if m == "belt":
		var up = R.rnd() < 0.5; var Ap = {"x": R.BW * 0.28, "y": (1.0 if up else R.BH - 2.0) * 0.866}; var Bp = {"x": R.BW * 0.72, "y": (R.BH - 2.0 if up else 1.0) * 0.866}
		var dx: float = Bp.x - Ap.x; var dy: float = Bp.y - Ap.y; var L2 = dx * dx + dy * dy; var gaps = []
		for t in [0.22, 0.55, 0.85]: gaps.append({"x": Ap.x + dx * t, "y": Ap.y + dy * t})
		for h in all:
			var p = xy.call(h); var t: float = ((p.x - Ap.x) * dx + (p.y - Ap.y) * dy) / L2
			if t < -0.15 or t > 1.15: continue
			var px: float = Ap.x + dx * t; var py: float = Ap.y + dy * t; var d = JSM.hypot([p.x - px, p.y - py])
			var ingap = false
			for gp in gaps:
				if JSM.hypot([p.x - gp.x, p.y - gp.y]) < 1.6: ingap = true; break
			if ingap: continue
			if d < 1.1 and R.rnd() < 0.72: put.call(h, "rock")
			elif d < 2.4 and R.rnd() < 0.16: put.call(h, "rock")
			elif d < 3 and R.rnd() < 0.12: put.call(h, "debris")
	if m == "station":
		var want
		if R.jt(opt.get("stationAt")): want = opt["stationAt"]
		else:
			var a1 = R.ri(-1, 1); var q1: float = midh.q + a1; var a2 = R.ri(-1, 1); want = {"q": q1, "r": midh.r + a2}
		var sR: int = 1 if boss_arena else 2
		# R314: the big station blocks every hex within sR of its centre (7 hexes in boss fights for wider lanes, 19 otherwise)
		var okSite = func(h):
			for dq in range(-sR, sR + 1):
				for dr in range(max(-sR, -dq - sR), min(sR, -dq + sR) + 1):
					if not R.onBoard(h.q + dq, h.r + dr): return false
			for o in (VOID.get("holes") if VOID.has("holes") else []):
				for qr in o["cells"]:
					if R.hdist(h, {"q": qr[0], "r": qr[1]}) <= sR + 2: return false
			return true
		var c
		if okSite.call(want): c = want
		else:
			var l1 = []
			for h in all:
				if okSite.call(h): l1.append(h)
			JSM.ssort(l1, func(a, b): return R.hdist(a, want) - R.hdist(b, want))
			if l1.size() > 0: c = l1[0]
			else:
				var l2 = []
				for h in all:
					var okk = R.onBoard(h.q, h.r)
					for d in R.DIRS:
						if not R.onBoard(h.q + d[0], h.r + d[1]): okk = false
					if okk: l2.append(h)
				JSM.ssort(l2, func(a, b): return R.hdist(a, want) - R.hdist(b, want))
				c = l2[0] if l2.size() > 0 else want
		R.TERRAIN_META["station"] = c; R.TERRAIN_META["stationR"] = sR
		for h in all:
			var d = R.hdist(h, c)
			if d <= sR: T[R.hkey(h.q, h.r)] = "station"
			elif d <= sR + 2 and R.rnd() < (0.16 if boss_arena else 0.42): put.call(h, "debris")
		for i in range(1 if boss_arena else 3): blob.call("rock", R.ri(2, 4), 5, R.BW - 6, 1, R.BH - 2)
	if m == "planet":
		var top = R.rnd() < 0.5; var a1 = R.ri(-3, 3); var c = R.offToAx(floori(R.BW / 2.0) + a1, -5 if top else R.BH + 4); var planet_r = 8; var edge = R.planetEdge(planet_r); var cw = R.hexXZ(c)
		R.TERRAIN_META["planet"] = {"q": c.q, "r": c.r, "R": planet_r, "top": top}
		for h in all:
			var p = R.hexXZ(h); var d = JSM.hypot([p.x - cw.x, p.z - cw.z])
			if d <= edge + R.HEX_S * 0.45: T[R.hkey(h.q, h.r)] = "planet"
			elif d <= edge + R.HEX_S * (2.4 if boss_arena else 3.0) and R.rnd() < (0.12 if boss_arena else 0.22): put.call(h, "debris")
		for i in range(1 if boss_arena else 3): blob.call("rock", R.ri(2, 4), 5, R.BW - 6, 6 if top else 1, R.BH - 2 if top else R.BH - 7)
		R.TERRAIN_META["planetKeep"] = {"cw": cw, "edge": edge}
	if m == "storm":
		for i in range(2): blob.call("rock", R.ri(2, 4), 6, R.BW - 7, 1, R.BH - 2)
	if m == "graveyard":
		var spots = []; var k = 0
		while k < 60 and spots.size() < 7:
			var a1 = R.ri(6, R.BW - 7); var a2 = R.ri(1, R.BH - 2); var h = R.offToAx(a1, a2); var okh = true
			for p in spots:
				if R.hdist(p, h) < 3: okh = false
			if okh: spots.append(h)
			k += 1
		for h in spots:
			T[R.hkey(h.q, h.r)] = "hulk"
			for d in R.DIRS:
				if R.rnd() < 0.55: put.call({"q": h.q + d[0], "r": h.r + d[1]}, "debris")
		R.TERRAIN_META["wrecks"] = spots
		for i in range(2): blob.call("rock", R.ri(2, 4), 6, R.BW - 7, 1, R.BH - 2)
	var sc = opt.get("cond")
	var tt = sc.get("terr") if R.jt(sc) else null
	if R.jt(tt) and tt != "storm" and tt != "neb":
		for i in range(4): blob.call(tt, R.ri(4, 7), 8, R.BW - 9, 1, R.BH - 2)
	var force = func(h, t):
		var k = R.hkey(h.q, h.r)
		if R.onBoard(h.q, h.r) and not (T.has(k) and R.BLOCKING.has(T[k])): T[k] = t
	if shape == "lanes":
		var g1 = R.ri(8, 10) + R.CX; var g2 = R.ri(14, 16) + R.CX
		for c in range(7, R.BW - 7):
			if (c >= g1 and c <= g1 + 1) or (c >= g2 and c <= g2 + 1): continue
			force.call(R.offToAx(c, midR), "rock")
			if R.rnd() < 0.45 and c != g1 - 1 and c != g2 - 1 and c != g1 + 2 and c != g2 + 2: force.call(R.offToAx(c, midR - 1), "rock")
	if shape == "ring":
		for h in all:
			if not R.onBoard(h.q, h.r): continue
			var d = R.hdist(h, midh)
			if d <= 1 or (d == 2 and R.rnd() < 0.55): force.call(h, "rock")
			elif d >= 3 and d <= 4 and R.rnd() < 0.16: put.call(h, "debris")
	if shape == "dense":
		for i in range(4): blob.call("rock", R.ri(3, 5), 6, R.BW - 7, 1, R.BH - 2)
		for i in range(3): blob.call("debris", R.ri(4, 7), 5, R.BW - 6, 1, R.BH - 2)
	if shape == "archipelago":
		var cs = []; var k = 0
		while k < 120 and cs.size() < 6:
			var a1 = R.ri(8, R.BW - 9); var a2 = R.ri(2, R.BH - 3); var h = R.offToAx(a1, a2); var okh = true
			for p in cs:
				if R.hdist(p, h) < 4: okh = false
			if okh: cs.append(h)
			k += 1
		for c0 in cs:
			force.call(c0, "rock")
			for d in R.DIRS:
				if R.rnd() < 0.55: force.call({"q": c0.q + d[0], "r": c0.r + d[1]}, "rock")
			for d in R.DIRS:
				if R.rnd() < 0.3: put.call({"q": c0.q + 2 * d[0], "r": c0.r + 2 * d[1]}, "debris")
	if shape == "deadstar" and VOID.has("deadstar"):
		for h in all:
			var d = R.hdist(h, VOID.deadstar)
			if d >= 3 and d <= 4 and R.rnd() < 0.22: put.call(h, "debris")
	if shape == "rift":
		for h in all:
			if not R.onBoard(h.q, h.r): continue
			var edge = false
			for d in R.DIRS:
				if not R.onBoard(h.q + d[0], h.r + d[1]) and absf(col.call(h) - floori(R.BW / 2.0)) <= 4: edge = true; break
			if edge and R.rnd() < 0.2: put.call(h, "debris")
	if R.TERRAIN_META.has("planetKeep"):
		var cw = R.TERRAIN_META.planetKeep.cw; var edge = R.TERRAIN_META.planetKeep.edge
		for k in T.keys():
			if T[k] != "rock": continue
			var qr = String(k).split(","); var p = R.hexXZ({"q": float(qr[0]), "r": float(qr[1])})
			if JSM.hypot([p.x - cw.x, p.z - cw.z]) < edge + R.HEX_S * (3.0 if boss_arena else 1.8): T.erase(k)
		R.TERRAIN_META.erase("planetKeep")
	# Grow last so forced rocks in lanes, rings and archipelagos cannot split a bank.
	# A matching sector condition uses the narrower sector bounds for the one bank.
	if m == "belt" and tt != "neb":
		_cloud_blob(R, T, "neb", R.ri(14, 22), 5, R.BW - 6, 1, R.BH - 2)
	if m == "storm" and tt != "storm":
		_cloud_blob(R, T, "storm", R.ri(16, 24), 5, R.BW - 6, 1, R.BH - 2)
	if tt == "storm":
		_cloud_blob(R, T, "storm", R.ri(16, 24), 7, R.BW - 8, 1, R.BH - 2)
	elif tt == "neb":
		_cloud_blob(R, T, "neb", R.ri(14, 22), 7, R.BW - 8, 1, R.BH - 2)
	for k in VOID.keys(): R.TERRAIN_META[k] = VOID[k]
	R.TERRAIN_META["shape"] = shape if R.jt(shape) else "open"
	return T


static func _put(R, T: Dictionary, h, t) -> void:
	if R.onBoard(h.q, h.r) and not T.has(R.hkey(h.q, h.r)): T[R.hkey(h.q, h.r)] = t


static func _blob(R, T: Dictionary, type, n, c0, c1, r0, r1) -> void:
	var a1 = R.ri(c0, c1); var a2 = R.ri(r0, r1); var cur = R.offToAx(a1, a2)
	for k in range(int(n)):
		_put(R, T, cur, type); var d = R.pick(R.DIRS); cur = {"q": cur.q + d[0], "r": cur.r + d[1]}


static func _cloud_blob(R, T: Dictionary, type: String, target_n: int, c0: int, c1: int, r0: int, r1: int) -> void:
	# Sample only open cells, in a stable row order, even on heavily cut boards.
	var available := {}
	for r in range(r0, r1 + 1):
		for c in range(c0, c1 + 1):
			var h: Dictionary = R.offToAx(c, r)
			var key: String = R.hkey(h.q, h.r)
			if R.onBoard(h.q, h.r) and not T.has(key):
				available[Vector2i(h.q, h.r)] = key
	# Compare distinct starts on the same open board. A full bank can still be
	# strung out through a corridor, even with plenty of space elsewhere.
	var starts := available.keys()
	var best := {}
	var best_score := -INF
	for attempt in mini(10, starts.size()):
		var centre: Vector2i = starts.pop_at(int(R.ri(0, starts.size() - 1)))
		var bank := _grow_cloud(R, available, centre, target_n)
		var diameter := 0
		var degree_sum := 0
		var thin := 0
		for cell: Vector2i in bank:
			var degree := 0
			for d in R.DIRS:
				if bank.has(cell + Vector2i(d[0], d[1])): degree += 1
			degree_sum += degree
			if degree <= 2: thin += 1
			for other: Vector2i in bank:
				diameter = maxi(diameter, _cloud_distance(cell - other))
		# Prefer size first, then shared sides and a short, thick rim.
		var score := degree_sum - 2 * thin - 4 * diameter
		if bank.size() > best.size() or (bank.size() == best.size() and score > best_score):
			best = bank
			best_score = score
		if bank.size() == target_n and diameter <= 5 and degree_sum >= 3.6 * target_n and thin <= 2:
			break
	for cell in best: T[available[cell]] = type


static func _cloud_distance(delta: Vector2i) -> int:
	return maxi(maxi(absi(delta.x), absi(delta.y)), absi(delta.x + delta.y))


static func _grow_cloud(R, available: Dictionary, centre: Vector2i, target_n: int) -> Dictionary:
	var bank := {}
	var frontier := {}
	var cell := centre
	for i in target_n:
		bank[cell] = true
		frontier.erase(cell)
		if bank.size() == target_n: break
		for d in R.DIRS:
			var next := cell + Vector2i(d[0], d[1])
			if not available.has(next) or bank.has(next): continue
			# Break ties once per rim cell. Reward every shared side, but
			# favour filling close gaps over extending a narrow arm.
			if not frontier.has(next): frontier[next] = R.rnd() - _cloud_distance(next - centre)
			frontier[next] += 2.0
		if frontier.is_empty(): break
		cell = frontier.find_key(frontier.values().max())
	return bank


static func deploy(R, units: Array, side, zoneFn = null) -> void:
	var mode = R.B["deployMode"] if R.jt(R.B.get("deployMode")) else "line"; var midR = floori(R.BH / 2.0)
	var capsl = []
	for u in units:
		if not R.jt(u.get("isSq")): capsl.append(u)
	JSM.ssort(capsl, func(a, b): return b["size"] - a["size"])
	var zone: Callable; var facing: Variant = null
	var A = R.ARENA; var L0 = A.mL; var R0 = R.BW - A.mR; var T0 = A.mT; var T1 = R.BH - A.mB
	if mode == "flank":
		if side == "player":
			zone = func(h): return h.c >= L0 + 3 and h.c <= L0 + 9 and h.r >= T1 - 7
			facing = 5
		else:
			zone = func(h): return h.c >= R0 - 10 and h.c <= R0 - 4 and h.r <= T0 + 6
			facing = 2
	elif mode == "ambush":
		if side == "player":
			zone = func(h): return h.c >= L0 + 5 + R.CX and h.c <= L0 + 9 + R.CX and absf(h.r - midR) <= 3
			facing = 0
		else:
			zone = func(h): return h.c >= R0 - 14 - R.CX and h.c <= R0 - 6 and (h.r <= T0 + 2 or h.r >= T1 - 3)
	elif mode == "close_line":
		# Keep both lines near midfield, with about seven hexes between the closest ships.
		var centre_col := floori(R.BW / 2.0) + (-4 if side == "player" else 3)
		zone = func(h): return absf(h.c - centre_col) <= 1 and absf(h.r - midR) <= 5
		facing = 0 if side == "player" else 3
	else:
		if side == "player":
			zone = func(h): return h.c >= L0 + 4 and h.c <= L0 + 6 and absf(h.r - midR) <= 5
			facing = 0
		else:
			zone = func(h): return h.c >= R0 - 7 and h.c <= R0 - 5 and absf(h.r - midR) <= 5
			facing = 3
	if zoneFn != null: zone = zoneFn
	var occ = R.occMap()
	var free = func(h): return not R.blocks(R.terr(h.q, h.r)) and not occ.has(R.hkey(h.q, h.r))
	var cand = []
	for h in R.boardHexes():
		h["c"] = h.q + floor(h.r / 2.0)
		if zone.call(h) and free.call(h): cand.append(h)
	if cand.size() < capsl.size() + 1:
		zone = func(h): return h.c < R.BW / 2.0 - 1 if side == "player" else h.c >= R.BW / 2.0 + 1
		cand = []
		for h in R.boardHexes():
			h["c"] = h.q + floor(h.r / 2.0)
			if zone.call(h) and free.call(h): cand.append(h)
	if side == "player" and R._deploy_move_skill() != "":
		R.B["skillDeployZone"] = R.boardHexes().filter(func(h):
			var cell := {"q": h.q, "r": h.r, "c": h.q + floor(h.r / 2.0)}
			return zone.call(cell))
	var sq = 0.0; var sr = 0.0
	for h in cand: sq += h.q
	for h in cand: sr += h.r
	var cq = sq / cand.size(); var cr = sr / cand.size(); var centre = {"q": JSM.jsround(cq), "r": JSM.jsround(cr)}
	var target = R.offToAx(floori(R.BW / 2.0), midR); var placed = []
	var bows := {}   # R497: bow hexes of two-hex ships already placed in this deployment
	for u in capsl:
		var best: Variant = null; var bs = -1e9
		var two: bool = R._fp2(u)
		for h in cand:
			var taken = bows.has(R.hkey(h.q, h.r))
			for p in placed:
				if p.q == h.q and p.r == h.r: taken = true; break
			if taken: continue
			if two:   # the bow, ahead along the facing this ship will take here, must be open too
				var fb = facing if facing != null else _deployFacing(R, h, target)
				var bw = R.footAt(h.q, h.r, fb)[1]
				if not R.footFits(u, h.q, h.r, fb, occ) or bows.has(R.hkey(bw.q, bw.r)) or placed.any(func(p): return p.q == bw.q and p.r == bw.r): continue
			var dmin = 3.0
			if placed.size() > 0:
				var ds = []
				for p in placed: ds.append(R.hdist(p, h))
				dmin = JSM.amin(ds)
			var sc: float = min(dmin, 2.0) * 100.0 - R.hdist(h, centre) * 4.0 + R.rnd()
			if sc > bs: bs = sc; best = h
		if best == null: best = cand[0]
		placed.append(best); u["q"] = best.q; u["r"] = best.r
		if facing != null: u["facing"] = facing
		else:
			var x = R.SQRT3 * ((target.q - u.q) + (target.r - u.r) / 2.0); var y = 1.5 * (target.r - u.r)
			u["facing"] = fmod(fmod(JSM.jsround(JSM.atan2(y, x) * 180.0 / PI / 60.0), 6.0) + 6.0, 6.0)
		if two:
			var bw = R.bowOf(u); bows[R.hkey(bw.q, bw.r)] = 1


static func _deployFacing(R, h, target) -> int:   # the facing deploy gives a ship at h with no fixed facing (toward the board centre)
	var x = R.SQRT3 * ((target.q - h.q) + (target.r - h.r) / 2.0); var y = 1.5 * (target.r - h.r)
	return int(fmod(fmod(JSM.jsround(JSM.atan2(y, x) * 180.0 / PI / 60.0), 6.0) + 6.0, 6.0))


static func _map_trial_shape(R, enc: String, map, boss: bool, no_star: bool, seed: int) -> String:
	var shapes: Array = R.ENCOUNTERS[enc]["shapes"]
	var pool: Array = (["open", "ring", "archipelago", "shoals"].filter(func(s): return shapes.has(s)) if boss else shapes.duplicate())
	if pool.is_empty(): pool = ["open"]
	if no_star or map not in ["storm", "graveyard"]:
		pool = pool.filter(func(s): return s != "deadstar")
	if not boss:
		while pool.count("hourglass") < 2: pool.append("hourglass")
		if enc == "rout":
			while pool.count("corridor") < 2: pool.append("corridor")
	if map in ["belt", "graveyard"]: pool.append_array(["archipelago", "archipelago"])

	# The trial's separate shape draw leaves the battle PRNG at its original seed.
	var index := MAP_TRIAL_ENCOUNTERS.find(enc)
	if boss: index = 8 + (int(R.RUN["sector"]) - 1) * 2 + int(enc == "ambush")
	var channel := 8 * index + 2
	var x := (seed ^ (channel * 0x9e3779b9)) & 0xffffffff
	x = ((x ^ (x >> 16)) * 0x21f0aaad) & 0xffffffff
	x = ((x ^ (x >> 15)) * 0x735a2d97) & 0xffffffff
	var draw := float(x ^ (x >> 15)) / 4294967296.0
	return pool[floori(draw * pool.size())]


static func _map_trial_col(h: Dictionary) -> float:
	return h.q + floor(h.r / 2.0)


static func _map_trial_face(R, u: Dictionary, target: Dictionary) -> void:
	var x = R.SQRT3 * ((target.q - u.q) + (target.r - u.r) / 2.0)
	var y = 1.5 * (target.r - u.r)
	u["facing"] = posmod(int(JSM.jsround(JSM.atan2(y, x) / (PI / 3.0))), 6)


static func _map_trial_center(units: Array) -> Dictionary:
	var q := 0.0
	var r := 0.0
	for u in units:
		q += u.q
		r += u.r
	return {"q": q / units.size(), "r": r / units.size()}


static func _map_trial_spot(R, u: Dictionary, score: Callable, facing: int) -> void:
	var occupied: Dictionary = R.occMap()
	var best := -INF
	var spot = null
	for h in R.boardHexes():
		var occupant = occupied.get(R.hkey(h.q, h.r))
		if R.blocks(R.terr(h.q, h.r)) or (occupant != null and not is_same(occupant, u)): continue
		var value: float = score.call(h)
		if value > best:
			best = value
			spot = h
	if spot != null:
		u.q = spot.q
		u.r = spot.r
		u.facing = facing


static func _map_trial_hunt(R, player: Array, enemy: Array) -> void:
	if enemy.is_empty(): return
	var bb: Dictionary = R.boardBounds()
	JSM.ssort(enemy, Callable(R, "_byCpHp"))
	var quarry: Dictionary = enemy[0]
	var escorts := enemy.slice(1)
	var row: float = bb.r0 + 1
	for i in range(player.size()):
		var start: Dictionary = R.offToAx(bb.c0 + i % 2, bb.r1 - floor(i / 2.0))
		_map_trial_spot(R, player[i], func(h): return -R.hdist(h, start) - 4 * (_map_trial_col(h) - bb.c0), 0)
	_map_trial_spot(R, quarry, func(h): return -4 * absf(_map_trial_col(h) - (bb.c1 - 1)) - 2 * absf(h.r - row), 3)
	var quarry_col := _map_trial_col(quarry)
	for i in range(mini(2, escorts.size())):
		var target: Dictionary = R.offToAx(quarry_col + MAP_TRIAL_HUNT_GAP, quarry.r - 2 * i)
		_map_trial_spot(R, escorts[i], func(h):
			var d: float = R.hdist(h, quarry)
			return -25 * maxf(0, absf(MAP_TRIAL_HUNT_GAP - d) - 1) - 20 * maxf(0, quarry_col - _map_trial_col(h)) - R.hdist(h, target), 3)
	for i in range(maxi(0, escorts.size() - 2)):
		var target: Dictionary = R.offToAx(bb.c1 - i % 2, row - 2 * floor(i / 2.0))
		_map_trial_spot(R, escorts[i + 2], func(h): return -R.hdist(h, target) - 5 * maxf(0, quarry_col - _map_trial_col(h)), 3)
	for i in range(player.size()):
		var u: Dictionary = player[i]
		var reach := 0.0
		for w in u["weapons"]:
			if w["k"] != "flak": reach = maxf(reach, R._map_trial_scale(w["r"]))
		var gap: float = reach + ceilf(R._map_trial_scale(u["speed"]) * 6)
		var start_row: float = JSM.jsround(bb.r1 - (bb.r1 - bb.r0) * 0.3) + (i % 3 - 1) * 2
		_map_trial_spot(R, u, func(h):
			return -8 * absf(R.hdist(h, quarry) - gap) - 4 * absf(h.r - start_row) - 40 * maxf(0, _map_trial_col(h) - (bb.c0 + 13)), 0)
		_map_trial_face(R, u, quarry)
	if R._deploy_move_skill() != "":
		R.B["skillDeployZone"] = R.boardHexes().filter(func(h): return _map_trial_col(h) <= bb.c0 + 13)

	var aim: Dictionary = R.offToAx(bb.c0, JSM.jsround(bb.r0 + (bb.r1 - bb.r0) * 0.15))
	var open: Array = R.boardHexes().filter(func(h): return not R.blocks(R.terr(h.q, h.r)))
	JSM.ssort(open, func(a, b):
		var d: float = R.hdist(a, aim) - R.hdist(b, aim)
		if d != 0: return d
		var col := _map_trial_col(a) - _map_trial_col(b)
		return col if col != 0 else R.hdist(a, quarry) - R.hdist(b, quarry))
	R.B["mapTrialQuarry"] = quarry
	R.B["mapTrialBearing"] = open[0]
	for escort in escorts:
		escort["mapTrialStart"] = {"q": escort.q, "r": escort.r}


static func _map_trial_ambush(R, player: Array, enemy: Array) -> void:
	var bb: Dictionary = R.boardBounds()
	var mid: float = (bb.r0 + bb.r1) / 2.0
	var fleet := _map_trial_center(player)
	JSM.ssort(enemy, func(a, b): return b.size - a.size)
	for i in range(enemy.size()):
		var south := i % 2 == 1
		var row: float = bb.r1 - 1 if south else bb.r0 + 1
		var col: float = 17 + 2 * floor(i / 2.0)
		_map_trial_spot(R, enemy[i], func(h):
			var wrong: bool = h.r < mid + 2 if south else h.r > mid - 2
			var spacing := 2.0
			for j in range(i % 2, i, 2): spacing = minf(spacing, R.hdist(enemy[j], h))
			return -30 * int(wrong) + 3 * spacing - absf(_map_trial_col(h) - col) - 2 * absf(h.r - row), 3)
		_map_trial_face(R, enemy[i], fleet)
	for boss in enemy:
		if not R.jt(boss["t"].get("boss")): continue
		var escort = null
		for u in enemy:
			if not is_same(u, boss) and (u.r < mid) == (boss.r < mid):
				if escort == null or R.hdist(u, fleet) < R.hdist(escort, fleet): escort = u
		if escort != null:
			var target := {"q": escort.q + 4, "r": escort.r}
			_map_trial_spot(R, boss, func(h): return -R.hdist(h, target) - 30 * int((h.r < mid) != (escort.r < mid)), 3)
			_map_trial_face(R, boss, fleet)
		break


static func _map_trial_screen_boss(R, player: Array, enemy: Array) -> void:
	if enemy.size() < 3 or player.is_empty(): return
	var target = null
	for u in enemy:
		if R.jt(u["t"].get("boss")):
			target = u
			break
	if target == null:
		JSM.ssort(enemy, Callable(R, "_byCpHp"))
		target = enemy[0]
	var escorts := enemy.filter(func(u): return not is_same(u, target))
	var front := _map_trial_center(escorts)
	var hunters := _map_trial_center(player)
	var dot := func(d): return (front.q - hunters.q) * (d[0] + d[1] / 2.0) + (front.r - hunters.r) * (d[0] / 2.0 + d[1])
	var away: Array = R.DIRS[0]
	for d in R.DIRS:
		if dot.call(d) > dot.call(away): away = d
	var goal := {"q": JSM.jsround(front.q) + 4 * away[0], "r": JSM.jsround(front.r) + 4 * away[1]}
	var gap: float = R.hdist(front, hunters)
	_map_trial_spot(R, target, func(h): return -3 * R.hdist(h, goal) - 8 * maxf(0, gap + 2 - R.hdist(h, hunters)), 3)
	_map_trial_face(R, target, hunters)


static func approachDeploy(R) -> void:
	var ap = R.B["approach"]; var hs = R.boardHexes()
	if hs.size() == 0: return
	var cx = 0.0; var cz = 0.0
	for h in hs:
		var p = R.hexXZ(h); cx += p.x; cz += p.z
	cx /= hs.size(); cz /= hs.size()
	var ext = 0.0
	for h in hs:
		var p = R.hexXZ(h); ext = max(ext, JSM.hypot([p.x - cx, p.z - cz]))
	var th = ap["th"] if R.jt(ap.get("th")) else 0.0; var approach_r = ext * (0.74 if ap["k"] == "diagonal" else 0.68)
	var pt = func(a, k = null):
		var kk = k if R.jt(k) else 1.0
		return {"x": cx + JSM.cos(a) * approach_r * kk, "z": cz + JSM.sin(a) * approach_r * kk}
	var zoneAt = func(P, n):
		var rad = 2.4
		while rad < 9:
			var o = R.occMap(); var lim = rad * R.HEX_W
			var z = func(h):
				var p = R.hexXZ(h); return JSM.hypot([p.x - P.x, p.z - P.z]) <= lim
			var cnt = 0
			for h in hs:
				if z.call(h) and not R.blocks(R.terr(h.q, h.r)) and not o.has(R.hkey(h.q, h.r)): cnt += 1
			if cnt >= n + 2: return z
			rad += 0.6
		return null
	var P = []; var E = []
	for u in R.B["units"]:
		if u["side"] == "player": P.append(u)
		if u["side"] == "enemy" and not R.jt(u.get("transport")): E.append(u)
	var nP = 0
	for u in P:
		if not R.jt(u.get("isSq")): nP += 1
	var Ec = []
	for u in E:
		if not R.jt(u.get("isSq")): Ec.append(u)
	JSM.ssort(Ec, func(a, b): return b["size"] - a["size"])
	var pP = pt.call(th + PI)
	deploy(R, P, "player", zoneAt.call(pP, nP))
	if ap["k"] == "pincer" and Ec.size() >= 3:
		var g1 = []; var g2 = []
		for i in range(Ec.size()):
			if i % 2 == 0: g1.append(Ec[i])
			else: g2.append(Ec[i])
		deploy(R, g1, "enemy", zoneAt.call(pt.call(th + 0.95, 0.95), g1.size())); deploy(R, g2, "enemy", zoneAt.call(pt.call(th - 0.95, 0.95), g2.size()))
	elif ap["k"] == "cross":
		var a: float = th + PI / 2.0 * (1.0 if R.rnd() < 0.5 else -1.0); deploy(R, E, "enemy", zoneAt.call(pt.call(a, 0.95), Ec.size()))
	else: deploy(R, E, "enemy", zoneAt.call(pt.call(th), Ec.size()))
	for side in ["player", "enemy"]:
		var other = "enemy" if side == "player" else "player"; var l = []
		for u in R.B["units"]:
			if u["side"] == other and not R.jt(u.get("isSq")): l.append(u)
		var tq = 0.0; var trr = 0.0
		for u in l: tq += u.q
		for u in l: trr += u.r
		var t = {"q": tq / max(1, l.size()), "r": trr / max(1, l.size())}
		for u in R.B["units"]:
			if u["side"] != side or R.jt(u.get("isSq")): continue
			var x = R.SQRT3 * ((t.q - u.q) + (t.r - u.r) / 2.0); var y = 1.5 * (t.r - u.r)
			u["facing"] = fmod(fmod(JSM.jsround(JSM.atan2(y, x) * 180.0 / PI / 60.0), 6.0) + 6.0, 6.0)


static func clearSpawns(R) -> void:
	var T = R.B["terrain"]; var cnt = [0]
	var midR = floori(R.BH / 2.0); var mid = R.offToAx(floori(R.BW / 2.0), midR)
	# Q11 (Oct 29): clearing is shape-aware, so a shape's defining centre terrain is never deleted
	var def = func(q, r):
		if R.B.get("shape") == "ring": return R.hdist({"q": q, "r": r}, mid) <= 2
		if R.B.get("shape") == "lanes": return r == midR or r == midR - 1
		return false
	var clr = func(q, r):
		var k = R.hkey(q, r); var t = T.get(k)
		if (t == "rock" or t == "hulk") and not def.call(q, r):
			T.erase(k); cnt[0] += 1
	var near = func(h, rad):
		for dq in range(-rad, rad + 1):
			var dr: int = max(-rad, -dq - rad)
			while dr <= min(rad, -dq + rad):
				clr.call(h.q + dq, h.r + dr); dr += 1
	for side in ["player", "enemy"]:
		var mine = []; var foes = []
		for u in R.B["units"]:
			if u["side"] == side and not R.jt(u.get("isSq")) and not R.jt(u.get("transport")): mine.append(u)
			if u["side"] != side and not R.jt(u.get("isSq")): foes.append(u)
		if mine.size() == 0 or foes.size() == 0: continue
		var sq = 0.0; var sr = 0.0
		for u in foes: sq += u.q
		for u in foes: sr += u.r
		var tgt = {"q": JSM.jsround(sq / foes.size()), "r": JSM.jsround(sr / foes.size())}
		for u in mine:
			near.call(u, 2)
			var line = R.hexLine(u, tgt); var L: int = min(line.size() - 1, 6)
			for i in range(1, L + 1): near.call(line[i], 1 if i <= 3 else 0)
	if R.jt(R.B.get("map")) and R.jt(R.B["map"].get("wrecks")):
		var w = []
		for h in R.B["map"]["wrecks"]:
			if T.get(R.hkey(h.q, h.r)) == "hulk": w.append(h)
		R.B["map"]["wrecks"] = w
	R.B["spawnCleared"] = cnt[0]
